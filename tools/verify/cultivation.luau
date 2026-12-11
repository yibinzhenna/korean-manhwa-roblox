--[[
	Headless test of 經脈 meridians and 武學秘笈 manuals (run with Lune from the repo root):

	  lune run tools/verify/cultivation.luau            checks (exit 1 on any failure)
	  lune run tools/verify/cultivation.luau --balance  measured balance table (full chart + all manuals maxed)

	Loads the real modules from source (MeridianConfig, ManualConfig, CultivationRemotes, HeroPassives,
	BattleConfig, ProfileSchema and everything they require) and runs the real
	src/ServerScriptService/Cultivation.server.luau against fake services, a fake Coins bridge and a fake
	hero-ownership bridge. Checks:

	  * config: ids unique, prerequisites exist and come earlier (no cycles), tiers in the fixed order, costs
	    positive whole numbers, every manual names a roster hero with a technique, the currency is a key of
	    the saved profile;
	  * old saves: a profile with no `meridians` / `manualTiers` key, or malformed ones, comes out of the real
	    ProfileSchema.migrate as empty defaults with the version and every existing key (including the Qi
	    manuals in `manuals`) unchanged;
	  * the server refuses bad types, unknown ids, a missing prerequisite, an unowned hero, an open node, a
	    Heavenly manual and too few Coins, spending nothing; a success spends exactly the configured cost;
	  * the bonus reaches stats and team power through HeroPassives.applyToSquad only, and a full chart with
	    every manual maxed stays under the MAX_TOTAL_*_PCT caps below.

	The panel and the live remotes are covered by smoke.luau.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local serde = require("@lune/serde")

-- The most a full chart plus one hero's Heavenly manual may add to that hero, per stat.
local MAX_TOTAL_ATK_PCT = 0.025
local MAX_TOTAL_HP_PCT = 0.025
local MAX_TOTAL_DEF_PCT = 0.025
local MAX_TOTAL_SPD_PCT = 0.025
local MAX_TOTAL: { [string]: number } =
	{ atk = MAX_TOTAL_ATK_PCT, hp = MAX_TOTAL_HP_PCT, def = MAX_TOTAL_DEF_PCT, spd = MAX_TOTAL_SPD_PCT }
-- Team power (BattleConfig.unitPower summed) may rise by at most this much.
local MAX_TEAM_POWER_PCT = 0.02

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end
local function near(actual: any, expected: number, what: string)
	check(
		type(actual) == "number" and math.abs(actual - expected) < 1e-9,
		`{what}: got {tostring(actual)}, expected {expected}`
	)
end
local function equal(actual: any, expected: any, what: string)
	check(actual == expected, `{what}: got {tostring(actual)}, expected {tostring(expected)}`)
end

-- Source tree as script-like nodes ------------------------------------------------------------------------
local function node(name: string, parent: any, path: string?): any
	local self = { Name = name, Parent = parent, __path = path }
	if parent then
		parent[name] = self
	end
	return self
end
local function mount(dir: string, parent: any)
	for _, entry in fs.readDir(dir) do
		local path = `{dir}/{entry}`
		if fs.isDir(path) then
			mount(path, node(entry, parent))
		else
			local stem = string.match(entry, "^(.+)%.luau$")
			if stem and not string.find(stem, "%.") then
				node(stem, parent, path)
			end
		end
	end
end
local ReplicatedStorage = node("ReplicatedStorage", nil)
local ServerScriptService = node("ServerScriptService", nil)
mount("src/ReplicatedStorage", ReplicatedStorage)
mount("src/ServerScriptService", ServerScriptService)

-- Fake world ------------------------------------------------------------------------------------------------
local ticks = 0 -- os.clock()
local fakeOs = setmetatable({
	clock = function(): number
		return ticks
	end,
}, { __index = os })

local function signal(): any
	local listeners = {}
	return {
		Connect = function(_, listener: (...any) -> ())
			table.insert(listeners, listener)
		end,
		fire = function(...: any)
			for _, listener in listeners do
				listener(...)
			end
		end,
	}
end

local Instance = {}
local instanceMeta = {}
instanceMeta.__index = function(self: any, key: string): any
	return rawget(self, "__methods")[key] or rawget(self, "__children")[key]
end
instanceMeta.__newindex = function(self: any, key: string, value: any)
	if key == "Parent" and value then
		local children = rawget(value, "__children")
		if children then
			children[rawget(self, "Name")] = self
		else
			value[rawget(self, "Name")] = self
		end
	end
	rawset(self, key, value)
end
function Instance.new(className: string): any
	local self: any = { ClassName = className, Name = className, __children = {} }
	self.__methods = {
		IsA = function(_, name: string): boolean
			return name == className
		end,
		FindFirstChild = function(_, name: string): any
			return self.__children[name]
		end,
		WaitForChild = function(_, name: string): any
			return self.__children[name]
		end,
	}
	if className == "RemoteEvent" then
		self.OnServerEvent = signal()
		self.sent = {}
		self.__methods.FireClient = function(_, player: any, ...: any)
			table.insert(self.sent, { player = player, args = { ... } })
		end
	elseif className == "BindableFunction" then
		self.__methods.Invoke = function(_, ...: any): ...any
			return self.OnInvoke(...)
		end
	end
	return setmetatable(self, instanceMeta)
end
local function child(className: string, name: string, parent: any): any
	local instance = Instance.new(className)
	instance.Name = name
	instance.Parent = parent
	return instance
end

ReplicatedStorage.FindFirstChild = function(self: any, name: string): any
	return rawget(self, name)
end
ReplicatedStorage.WaitForChild = ReplicatedStorage.FindFirstChild

local ServerStorage = Instance.new("ServerStorage")
local Players = { PlayerAdded = signal(), PlayerRemoving = signal() }
function Players.GetPlayers(): { any }
	return {}
end
local HttpService = {
	JSONEncode = function(_, value: any): string
		return serde.encode("json", value)
	end,
	JSONDecode = function(_, text: string): any
		return serde.decode("json", text)
	end,
}

-- The Coins service and the hero roster, as the bridges the real ones publish.
local wallet: { [any]: number } = {}
local owned: { [any]: { [string]: number }? } = {}
local spends: { number } = {}
local coinsDown = false
do
	local economy = child("Folder", "StoryEconomyBridge", ServerStorage)
	child("BindableFunction", "SpendCoins", economy).OnInvoke = function(player: any, amount: number): boolean
		if coinsDown then
			error("coins service down")
		end
		if (wallet[player] or 0) < amount then
			return false
		end
		wallet[player] -= amount
		table.insert(spends, amount)
		return true
	end
	local lineup = child("Folder", "HeroLineupBridge", ServerStorage)
	child("BindableFunction", "GetHeroLevels", lineup).OnInvoke = function(player: any): any
		return owned[player]
	end
end

local services = {
	ReplicatedStorage = ReplicatedStorage,
	ServerStorage = ServerStorage,
	Players = Players,
	HttpService = HttpService,
}
local game = {
	GetService = function(_, name: string): any
		return services[name] or {}
	end,
}
local Color3 = {
	fromRGB = function(r: number, g: number, b: number): any
		return { R = r, G = g, B = b }
	end,
	fromHex = function(hex: string): any
		return { hex = hex }
	end,
	new = function(r: number, g: number, b: number): any
		return { R = r, G = g, B = b }
	end,
}

local profiles: { [any]: any } = {}
local sectionWriters: { [string]: (any, any) -> () } = {}
local released: { string } = {}
local overrides: { [string]: any } = {
	["src/ServerScriptService/Persistence/PlayerData.luau"] = {
		registerSection = function(name: string, writer: (any, any) -> ())
			sectionWriters[name] = writer
		end,
		waitForProfile = function(player: any): any
			return profiles[player]
		end,
		releaseSection = function(_, name: string)
			table.insert(released, name)
		end,
	},
}

local loaded: { [string]: any } = {}
local function load(target: any): any
	local path = target.__path
	assert(path, "require of something that is not a module")
	if overrides[path] ~= nil then
		return overrides[path]
	end
	if loaded[path] == nil then
		loaded[path] = luau.load(fs.readFile(path), {
			debugName = path,
			environment = {
				script = target,
				require = load,
				game = game,
				os = fakeOs,
				Color3 = Color3,
				Instance = Instance,
				task = {
					spawn = function(callback: (...any) -> (), ...: any)
						callback(...)
					end,
				},
				warn = function(...: any)
					table.insert(failures, "warn: " .. table.concat({ ... }, " "))
				end,
			},
		})()
	end
	return loaded[path]
end

local Meridians = load(ReplicatedStorage.Shared.MeridianConfig)
local Manuals = load(ReplicatedStorage.Shared.ManualConfig)
local Remotes = load(ReplicatedStorage.Shared.CultivationRemotes)
local HeroPassives = load(ReplicatedStorage.Shared.HeroPassives)
local HeroRoster = load(ReplicatedStorage.HeroRoster)
local Techniques = load(ReplicatedStorage.Shared.Techniques)
local Battle = load(ReplicatedStorage.BattleConfig)
local Storyline = load(ReplicatedStorage.Shared.StorylineConfig)
local BondConfig = load(ReplicatedStorage.BondConfig)
local LineupBattleSquad = load(ServerScriptService.Lineup.LineupBattleSquad)
local Schema = load(ServerScriptService.Persistence.ProfileSchema)

local STATS = { "atk", "hp", "def", "spd" }

-- The bonus the server would publish for a full chart and every manual at Heavenly.
local function fullBonus(): any
	return HeroPassives.sanitizeBonus({
		team = Meridians.totalBonus(Meridians.fullChart()),
		byHero = Manuals.bonuses(Manuals.allMaxed()),
	})
end

local function starterParty(heroLevel: number): ({ any }, { [string]: number })
	local team = HeroRoster.STARTERS
	local entries: { any } = {}
	local heroLevels: { [string]: number } = {}
	for _, heroId in team do
		table.insert(entries, {
			heroId = heroId,
			level = heroLevel,
			stars = 5,
			gear = { weapon = 0, robe = 0, talisman = 0 },
		})
		heroLevels[heroId] = heroLevel
	end
	return LineupBattleSquad.build(team, BondConfig.computeTeam(entries).heroStats), heroLevels
end

local function teamPower(squad: { any }): number
	local total = 0
	for _, unit in squad do
		total += Battle.unitPower(unit)
	end
	return total
end

-- Balance (--balance) ---------------------------------------------------------------------------------------
-- The same seeded story fight as `tools/verify/passives.luau --balance` (same party, fixtures, seeds and
-- loop), with hero passives ON in both arms; the only difference is the cultivation bonus.
if table.find(process.args, "--balance") then
	local SEEDS = 100
	local FIXTURES = {
		{ label = "Early (Lv25 tier)", stage = 10, heroLevel = 25, squadLevel = 2 },
		{ label = "Mid (Lv100 tier)", stage = 60, heroLevel = 100, squadLevel = 74 },
		{ label = "Late (Lv200 tier)", stage = 115, heroLevel = 200, squadLevel = 155 },
		{ label = "Mid (realistic Lv80)", stage = 60, heroLevel = 80, squadLevel = 76 },
		{ label = "Late (realistic Lv165)", stage = 115, heroLevel = 165, squadLevel = 157 },
	}
	local bonus = fullBonus()

	local function build(fx: any, withBonus: boolean): ({ any }, any)
		local squad, heroLevels = starterParty(fx.heroLevel)
		local allies = Battle.buildSquad(squad, fx.squadLevel)
		local pstate = HeroPassives.applyToSquad(allies, heroLevels, fx.squadLevel, if withBonus then bonus else nil)
		return allies, pstate
	end

	local function runSim(fx: any, seed: number, withBonus: boolean): boolean
		local rngState = seed
		local function rand(): number
			rngState = (rngState * 1103515245 + 12345) % 2147483648
			return rngState / 2147483648
		end
		local allies, pstate = build(fx, withBonus)
		local enemies = Battle.buildSquad(Storyline.buildEnemyTemplates(fx.stage), 1)
		for slot, unit in enemies do
			unit.side = "enemy"
			unit.uid = `e{slot}`
			unit.isBoss = slot == 1
		end
		local battle = Battle.newBattle(allies, enemies)
		HeroPassives.attach(battle, pstate)
		for round = 1, Battle.STORY_ROUND_CAP do
			battle.round = round
			HeroPassives.onRoundStart(battle, pstate)
			for _, actor in Battle.turnOrder(battle) do
				local skip, _, preHp = HeroPassives.beforeAct(battle, pstate, actor)
				if not skip then
					local act = Battle.act(battle, actor, rand)
					if act then
						local extraTurn = HeroPassives.afterAct(battle, pstate, actor, act, preHp)
						local chain = 0
						while
							extraTurn
							and chain < HeroPassives.MAX_EXTRA_ACTIONS_PER_TURN
							and not Battle.outcome(battle)
							and actor.hp > 0
						do
							chain += 1
							local bonusPreHp: { [string]: number } = {}
							for _, u in battle.units do
								bonusPreHp[u.uid] = u.hp
							end
							local bonusAct = Battle.act(battle, actor, rand)
							if not bonusAct then
								break
							end
							extraTurn = HeroPassives.afterAct(battle, pstate, actor, bonusAct, bonusPreHp)
						end
					end
				end
				local outcome = Battle.outcome(battle)
				if outcome then
					return outcome == "victory"
				end
			end
		end
		return false
	end

	print("full chart, squad-wide (MeridianConfig):")
	for _, stat in STATS do
		print(string.format("  %-3s +%.2f%%", stat, bonus.team[stat] * 100))
	end
	print(`every manual Heavenly, per hero (ManualConfig), party = HeroRoster.STARTERS:`)
	for _, heroId in HeroRoster.STARTERS do
		local entry = bonus.byHero[heroId]
		for _, stat in STATS do
			if entry and entry[stat] > 0 then
				print(string.format("  %-12s %-3s +%.2f%%", heroId, stat, entry[stat] * 100))
			end
		end
	end
	print(`\n{SEEDS} seeded fights/stage, hero passives on in both columns`)
	print(
		"band                    stage  heroLv  squadLv    powerBefore     powerAfter  power%  beforeWin%  afterWin%  delta"
	)
	for _, fx in FIXTURES do
		local before = teamPower((build(fx, false)))
		local after = teamPower((build(fx, true)))
		local bWins, aWins = 0, 0
		for seed = 1, SEEDS do
			local s = seed * 7919 + fx.stage
			if runSim(fx, s, false) then
				bWins += 1
			end
			if runSim(fx, s, true) then
				aWins += 1
			end
		end
		print(
			string.format(
				"%-22s  %5d  %6d  %7d  %13d  %13d  %+5.2f%%  %9.1f%%  %8.1f%%  %+5.1f",
				fx.label,
				fx.stage,
				fx.heroLevel,
				fx.squadLevel,
				before,
				after,
				(after / before - 1) * 100,
				bWins / SEEDS * 100,
				aWins / SEEDS * 100,
				(aWins - bWins) / SEEDS * 100
			)
		)
	end
	process.exit(0)
end

-- Config ----------------------------------------------------------------------------------------------------
do
	for _, problem in Meridians.validate() do
		check(false, `MeridianConfig: {problem}`)
	end
	check(#Meridians.Nodes > 0, "MeridianConfig has no nodes")
	local ids: { [string]: boolean } = {}
	for _, entry in Meridians.Nodes do
		check(type(entry.id) == "string" and entry.id ~= "", "node without an id")
		check(not ids[entry.id], `duplicate node id {entry.id}`)
		ids[entry.id] = true
		equal(Meridians.get(entry.id), entry, `MeridianConfig.get({entry.id})`)
		check(entry.cost > 0 and entry.cost % 1 == 0, `{entry.id}: cost is not a positive whole number`)
		check(entry.pct > 0 and entry.pct <= 0.01, `{entry.id}: bonus is not small and positive`)
		check(table.find(STATS, entry.stat) ~= nil, `{entry.id}: unknown stat`)
	end
	-- No cycles: walking prerequisites from any node ends, and never returns to it.
	for _, entry in Meridians.Nodes do
		local visited: { [string]: boolean } = {}
		local function walk(id: string, depth: number)
			local current = Meridians.get(id)
			check(current ~= nil, `{entry.id}: prerequisite {id} does not exist`)
			check(depth <= #Meridians.Nodes, `{entry.id}: prerequisite chain does not end`)
			if not current or depth > #Meridians.Nodes or visited[id] then
				return
			end
			visited[id] = true
			for _, prerequisite in current.prerequisites do
				check(prerequisite ~= entry.id, `{entry.id} is its own prerequisite (cycle)`)
				walk(prerequisite, depth + 1)
			end
		end
		walk(entry.id, 1)
	end

	local TIER_ORDER = { "Common", "Uncommon", "Rare", "Epic", "Legendary", "Heavenly" }
	equal(#Manuals.Tiers, #TIER_ORDER, "tier count")
	equal(Manuals.MAX_TIER, #TIER_ORDER, "MAX_TIER")
	local previousCost = 0
	for index, name in TIER_ORDER do
		local tier = Manuals.Tiers[index]
		equal(tier and tier.name, name, `tier {index}`)
		if tier then
			check(tier.cost > 0 and tier.cost % 1 == 0, `tier {name}: cost is not a positive whole number`)
			check(tier.cost > previousCost, `tier {name}: cost does not rise`)
			check(tier.pct > 0 and tier.pct <= 0.01, `tier {name}: bonus is not small and positive`)
			previousCost = tier.cost
		end
	end
	check(#Manuals.Manuals > 0, "ManualConfig has no manuals")
	local manualIds: { [string]: boolean } = {}
	for _, manual in Manuals.Manuals do
		check(not manualIds[manual.id], `duplicate manual id {manual.id}`)
		manualIds[manual.id] = true
		equal(Manuals.get(manual.id), manual, `ManualConfig.get({manual.id})`)
		check(HeroRoster.isHero(manual.heroId), `manual {manual.id}: {manual.heroId} is not a roster hero`)
		local technique = Techniques.get(manual.heroId, false)
		check(technique ~= nil, `manual {manual.id}: hero has no technique`)
		equal(manual.name, technique and technique.english, `manual {manual.id}: name`)
		check(table.find(STATS, manual.stat) ~= nil, `manual {manual.id}: unknown stat`)
	end
	for _, hero in HeroRoster.Heroes do
		check(manualIds[hero.id], `roster hero {hero.id} has no manual`)
	end

	-- Currency: an existing numeric key of the saved profile, not a new one.
	equal(Meridians.CURRENCY, "coins", "MeridianConfig.CURRENCY")
	equal(Manuals.CURRENCY, "coins", "ManualConfig.CURRENCY")
	equal(type(Schema.createDefault()[Meridians.CURRENCY]), "number", "the currency is a saved profile key")
	check(
		string.find(fs.readFile("src/ServerScriptService/Cultivation.server.luau"), '"SpendCoins"', 1, true) ~= nil,
		"the server does not spend through StoryEconomyBridge.SpendCoins"
	)
end

-- Save: defaults, sanitize, old saves -------------------------------------------------------------------
local function isEmpty(value: any): boolean
	return type(value) == "table" and next(value) == nil
end
local function isDefaultMeridians(save: any): boolean
	if type(save) ~= "table" or not isEmpty(save.opened) then
		return false
	end
	local keys = 0
	for _ in save do
		keys += 1
	end
	return keys == 1
end
do
	check(isDefaultMeridians(Meridians.createDefault()), "MeridianConfig.createDefault is not { opened = {} }")
	check(isEmpty(Manuals.createDefault()), "ManualConfig.createDefault is not {}")
	check(Meridians.createDefault() ~= Meridians.createDefault(), "createDefault returns a shared table")

	local MALFORMED: { any } = { false, true, 0, "x", {}, { 1, 2 }, { opened = 5 }, { opened = "lung" } }
	check(isDefaultMeridians(Meridians.sanitize(nil)), "sanitize(nil) meridians")
	check(isEmpty(Manuals.sanitize(nil)), "sanitize(nil) manuals")
	for index, bad in MALFORMED do
		check(isDefaultMeridians(Meridians.sanitize(bad)), `meridians: malformed value {index}`)
		if type(bad) ~= "table" then
			check(isEmpty(Manuals.sanitize(bad)), `manuals: malformed value {index}`)
		end
	end
	local kept = Meridians.sanitize({ opened = { lung = true, stomach = true, liver = true, ghost = true, heart = 1 } })
	equal(kept.opened.lung, true, "sanitize keeps an open node")
	equal(kept.opened.stomach, true, "sanitize keeps a node whose prerequisite is open")
	equal(kept.opened.liver, nil, "sanitize drops a node whose prerequisites are not open")
	equal(kept.opened.ghost, nil, "sanitize drops an unknown node")
	equal(kept.opened.heart, nil, "sanitize drops a non-boolean")
	local first = Manuals.Manuals[1].id
	local tiers =
		Manuals.sanitize({ [first] = 3.7, ghost = 2, [Manuals.Manuals[2].id] = 99, [Manuals.Manuals[3].id] = 0 })
	equal(tiers[first], 3, "sanitize floors a tier")
	equal(tiers.ghost, nil, "sanitize drops an unknown manual")
	equal(tiers[Manuals.Manuals[2].id], Manuals.MAX_TIER, "sanitize clamps a tier past the top")
	equal(tiers[Manuals.Manuals[3].id], nil, "sanitize drops tier 0")
	check(isEmpty(Manuals.sanitize({ [first] = 0 / 0 })), "sanitize drops NaN")

	-- A full profile from before this feature: no `meridians`, no `manualTiers`, Qi manuals in `manuals`.
	equal(Schema.VERSION, 1, "ProfileSchema.VERSION (no version bump)")
	local qiManual: string? = nil
	for id in load(ReplicatedStorage.Shared.Summons).Manuals or {} do
		qiManual = if type(id) == "string" then id else nil
		break
	end
	local oldSave = Schema.createDefault()
	oldSave.meridians = nil
	oldSave.manualTiers = nil
	oldSave.coins = 4321
	local before = serde.encode("json", oldSave)
	local migrated, writable = Schema.migrate(oldSave)
	equal(writable, true, "old save is writable")
	equal(migrated.version, Schema.VERSION, "old save: version")
	check(isDefaultMeridians(migrated.meridians), "old save without `meridians` did not load as { opened = {} }")
	check(isEmpty(migrated.manualTiers), "old save without `manualTiers` did not load as {}")
	equal(serde.encode("json", oldSave), before, "migrate changed the stored table")
	for key in oldSave do
		check(migrated[key] ~= nil, `old save: key {key} was lost`)
	end
	local rest = Schema.clone(migrated)
	rest.meridians = nil
	rest.manualTiers = nil
	equal(serde.encode("json", rest), before, "old save: existing keys after migrate")
	for key in migrated do
		check(key == "meridians" or key == "manualTiers" or oldSave[key] ~= nil, `old save: unexpected new key {key}`)
	end
	check(isDefaultMeridians((Schema.migrate({})).meridians), "an empty stored profile: meridians")
	check(isEmpty((Schema.migrate({})).manualTiers), "an empty stored profile: manualTiers")
	check(isDefaultMeridians((Schema.migrate(nil)).meridians), "a missing stored profile: meridians")

	-- The existing `manuals` key keeps its meaning (Qi manuals) and is not read as tiers.
	local mixed = Schema.createDefault()
	mixed.manuals = { [first] = 4 }
	if qiManual then
		mixed.manuals[qiManual] = 2
	end
	local result = Schema.migrate(mixed)
	check(isEmpty(result.manualTiers), "`manuals` leaked into `manualTiers`")
	if qiManual then
		equal(result.manuals[qiManual], 2, "existing Qi manual count")
	end

	-- A saved chart survives a round trip.
	local saved = Schema.createDefault()
	saved.meridians = { opened = { lung = true } }
	saved.manualTiers = { [first] = 2 }
	local again = Schema.migrate(serde.decode("json", serde.encode("json", saved)))
	equal(again.meridians.opened.lung, true, "saved meridian after a round trip")
	equal(again.manualTiers[first], 2, "saved manual tier after a round trip")
end

-- The real server script ------------------------------------------------------------------------------------
load(ServerScriptService["Cultivation.server"] or (function(): any
	return node("Cultivation.server", ServerScriptService, "src/ServerScriptService/Cultivation.server.luau")
end)())

local folder = rawget(ReplicatedStorage, Remotes.FOLDER_NAME)
check(folder ~= nil, "the server did not create the remotes folder")
local actionRemote = folder and folder:FindFirstChild(Remotes.ACTION)
local syncRemote = folder and folder:FindFirstChild(Remotes.SYNC)
check(actionRemote and syncRemote, "the server did not create both remotes")
check(sectionWriters.meridians ~= nil, "the server did not register its PlayerData section")
if not (actionRemote and syncRemote and sectionWriters.meridians) then
	print(table.concat(failures, "\n"))
	process.exit(1)
end

local function newPlayer(name: string, profile: any, coins: number, heroes: { [string]: number }?): any
	local attributes: { [string]: any } = {}
	local player = {
		Name = name,
		Parent = Players,
		SetAttribute = function(_, key: string, value: any)
			attributes[key] = value
		end,
		GetAttribute = function(_, key: string): any
			return attributes[key]
		end,
	}
	profiles[player] = profile
	wallet[player] = coins
	owned[player] = heroes
	Players.PlayerAdded.fire(player)
	return player
end

-- Sends one request and returns the notice it produced (nil when the server stayed silent).
local function request(player: any, ...: any): any
	ticks += 1
	local before = #syncRemote.sent
	actionRemote.OnServerEvent.fire(player, ...)
	local last = syncRemote.sent[#syncRemote.sent]
	if #syncRemote.sent == before or last.player ~= player then
		return nil
	end
	return last.args[2], last.args[1]
end

local function exported(player: any): any
	local profile = Schema.createDefault()
	sectionWriters.meridians(player, profile)
	return profile
end

local function publishedBonus(player: any): any
	local raw = player:GetAttribute(HeroPassives.BONUS_ATTRIBUTE)
	return HeroPassives.sanitizeBonus(if type(raw) == "string" then serde.decode("json", raw) else nil)
end

local heroA = Manuals.Manuals[1]
local heroB = Manuals.Manuals[2]
local lung = Meridians.get("lung")
local stomach = Meridians.get("stomach")

-- Refused requests leave the save and the Coins exactly as they were.
local function refused(player: any, reason: string, what: string, ...: any)
	local coins, spent = wallet[player], #spends
	local snapshot = serde.encode("json", exported(player))
	local notice = request(player, ...)
	check(notice ~= nil, `{what}: no reply`)
	if notice then
		equal(notice.ok, false, `{what}: ok`)
		equal(notice.reason, reason, `{what}: reason`)
		check(type(notice.text) == "string" and notice.text ~= "", `{what}: no text for the player`)
	end
	equal(wallet[player], coins, `{what}: Coins`)
	equal(#spends, spent, `{what}: spend calls`)
	equal(serde.encode("json", exported(player)), snapshot, `{what}: save changed`)
end

do
	-- An old save (no keys at all) loads cleanly into the server.
	local oldProfile = Schema.createDefault()
	oldProfile.meridians = nil
	oldProfile.manualTiers = nil
	local player = newPlayer("old", oldProfile, 1e6, { [heroA.heroId] = 1 })
	check(isDefaultMeridians(exported(player).meridians), "old save: server state is not an empty chart")
	check(isEmpty(exported(player).manualTiers), "old save: server state has manual tiers")
	equal(syncRemote.sent[#syncRemote.sent].player, player, "the server syncs a joining player")
	local zero = publishedBonus(player)
	for _, stat in STATS do
		equal(zero.team[stat], 0, `empty chart bonus {stat}`)
	end
	check(next(zero.byHero) == nil, "empty manuals publish a hero bonus")

	-- Bad types and unknown actions.
	for index, bad in { false, 7, {}, { "lung" }, 0 / 0 } :: { any } do
		refused(player, "bad_request", `openNode bad type {index}`, Remotes.Actions.OpenNode, bad)
		refused(player, "bad_request", `raiseManual bad type {index}`, Remotes.Actions.RaiseManual, bad)
	end
	refused(player, "bad_request", "openNode nil", Remotes.Actions.OpenNode, nil)
	refused(player, "bad_request", "raiseManual nil", Remotes.Actions.RaiseManual)
	for index, bad in { nil, 5, {}, "grantEverything", "OpenNode" } :: { any } do
		local coins = wallet[player]
		equal(request(player, bad, "lung"), nil, `unknown action {index} got a reply`)
		equal(wallet[player], coins, `unknown action {index}: Coins`)
	end
	check(isDefaultMeridians(exported(player).meridians), "bad requests changed the chart")

	-- Unknown ids.
	refused(player, "unknown_node", "unknown node", Remotes.Actions.OpenNode, "ghost")
	refused(player, "unknown_node", "manual id as a node", Remotes.Actions.OpenNode, heroA.id)
	refused(player, "unknown_manual", "unknown manual", Remotes.Actions.RaiseManual, "ghost")
	refused(player, "unknown_manual", "node id as a manual", Remotes.Actions.RaiseManual, "lung")

	-- Prerequisites.
	refused(player, "missing_prerequisite", "node before its prerequisite", Remotes.Actions.OpenNode, "stomach")
	refused(player, "missing_prerequisite", "last node first", Remotes.Actions.OpenNode, "liver")

	-- Ownership.
	refused(player, "hero_not_owned", "manual of an unowned hero", Remotes.Actions.RaiseManual, heroB.id)

	-- Success: exactly the configured cost, once.
	local coins = wallet[player]
	local notice, snapshot = request(player, Remotes.Actions.OpenNode, "lung")
	equal(notice and notice.ok, true, "open lung: ok")
	equal(notice and notice.reason, "ok", "open lung: reason")
	equal(wallet[player], coins - lung.cost, "open lung: Coins spent")
	equal(spends[#spends], lung.cost, "open lung: spend amount")
	equal(snapshot and snapshot.opened.lung, true, "open lung: snapshot")
	equal(exported(player).meridians.opened.lung, true, "open lung: saved")
	near(publishedBonus(player).team[lung.stat], lung.pct, "open lung: published bonus")
	-- The success notice tells the player the running total, not just the tiny step.
	check(
		notice ~= nil
			and string.find(
					notice.text,
					`{Meridians.formatPct(lung.pct)} {Meridians.StatNames[lung.stat]} squad-wide`,
					1,
					true
				)
				~= nil,
		`open lung: notice has no running total: {notice and notice.text}`
	)
	equal(Meridians.formatPct(0), "+0%", "formatPct(0)")
	equal(Meridians.formatPct(0.0025), "+0.25%", "formatPct(0.0025)")
	equal(Meridians.formatPct(0.015), "+1.5%", "formatPct(0.015)")
	equal(Meridians.formatPct(0.1), "+10%", "formatPct(0.1)")

	refused(player, "already_open", "open lung twice", Remotes.Actions.OpenNode, "lung")

	coins = wallet[player]
	notice = request(player, Remotes.Actions.OpenNode, "stomach")
	equal(notice and notice.ok, true, "open stomach after lung")
	equal(wallet[player], coins - stomach.cost, "open stomach: Coins spent")
	refused(player, "missing_prerequisite", "liver with one branch open", Remotes.Actions.OpenNode, "liver")

	-- Manual tiers: one at a time, each at its own cost, then refused at the top.
	for index, tier in Manuals.Tiers do
		coins = wallet[player]
		local raised, state = request(player, Remotes.Actions.RaiseManual, heroA.id)
		equal(raised and raised.ok, true, `raise to {tier.name}: ok`)
		equal(wallet[player], coins - tier.cost, `raise to {tier.name}: Coins spent`)
		equal(state and state.manuals[heroA.id], index, `raise to {tier.name}: snapshot`)
		equal(exported(player).manualTiers[heroA.id], index, `raise to {tier.name}: saved`)
		near(
			publishedBonus(player).byHero[heroA.heroId][heroA.stat],
			Manuals.tierBonus(index),
			`raise to {tier.name}: published bonus`
		)
	end
	refused(player, "max_tier", "raise past Heavenly", Remotes.Actions.RaiseManual, heroA.id)
	equal(exported(player).manuals[heroA.id], nil, "manual tiers were written into the Qi `manuals` key")

	-- The Coins service failing or missing ownership data spends and grants nothing.
	coinsDown = true
	refused(player, "unavailable", "Coins service down", Remotes.Actions.OpenNode, "spleen")
	coinsDown = false
	owned[player] = nil
	refused(player, "unavailable", "roster not loaded", Remotes.Actions.RaiseManual, heroB.id)

	-- Rate limit: a second request in the same instant is dropped.
	ticks += 1
	local sent = #syncRemote.sent
	actionRemote.OnServerEvent.fire(player, Remotes.Actions.Sync)
	actionRemote.OnServerEvent.fire(player, Remotes.Actions.OpenNode, "spleen")
	equal(#syncRemote.sent, sent + 1, "a request inside the cooldown was answered")
	equal(exported(player).meridians.opened.spleen, nil, "a request inside the cooldown was granted")

	Players.PlayerRemoving.fire(player)
	equal(released[#released], "meridians", "leaving releases the PlayerData section")
	equal(request(player, Remotes.Actions.OpenNode, "spleen"), nil, "a player who left got a reply")
end

do
	-- Too few Coins: nothing is spent and nothing is granted.
	local player = newPlayer("poor", Schema.createDefault(), lung.cost - 1, { [heroA.heroId] = 1 })
	refused(player, "insufficient_coins", "node with too few Coins", Remotes.Actions.OpenNode, "lung")
	wallet[player] = Manuals.Tiers[1].cost - 1
	refused(player, "insufficient_coins", "manual with too few Coins", Remotes.Actions.RaiseManual, heroA.id)
	wallet[player] = lung.cost
	local notice = request(player, Remotes.Actions.OpenNode, "lung")
	equal(notice and notice.ok, true, "node with exactly enough Coins")
	equal(wallet[player], 0, "exact spend leaves 0 Coins")

	-- A saved chart loads back into the server.
	local profile = Schema.createDefault()
	profile.meridians = { opened = { lung = true, stomach = true } }
	profile.manualTiers = { [heroB.id] = 3 }
	local returning = newPlayer("returning", profile, 0, { [heroB.heroId] = 1 })
	equal(exported(returning).meridians.opened.stomach, true, "saved chart loads")
	equal(exported(returning).manualTiers[heroB.id], 3, "saved manual tier loads")
	near(publishedBonus(returning).byHero[heroB.heroId][heroB.stat], Manuals.tierBonus(3), "saved tier is published")
end

-- Stats: one path, capped ---------------------------------------------------------------------------------
do
	local bonus = fullBonus()
	-- Cap: full chart + a hero's own Heavenly manual, per stat, for every hero.
	for _, manual in Manuals.Manuals do
		for _, stat in STATS do
			local total = bonus.team[stat] + bonus.byHero[manual.heroId][stat]
			check(
				total <= MAX_TOTAL[stat] + 1e-9,
				`{manual.heroId}: full {stat} bonus {total * 100}% is over the {MAX_TOTAL[stat] * 100}% cap`
			)
		end
	end
	for _, stat in STATS do
		check(bonus.team[stat] > 0, `a full chart adds no {stat}`)
		check(MAX_TOTAL[stat] <= HeroPassives.MAX_BONUS_PCT, `cap for {stat} is over HeroPassives.MAX_BONUS_PCT`)
	end

	-- HeroPassives.applyToSquad is where it lands: same squad, with and without the bonus.
	for _, fx in { { 25, 2 }, { 100, 74 }, { 200, 155 } } do
		local squad, heroLevels = starterParty(fx[1])
		local plain = Battle.buildSquad(squad, fx[2])
		local boosted = Battle.buildSquad(squad, fx[2])
		local untouched = Battle.buildSquad(squad, fx[2])
		HeroPassives.applyToSquad(plain, heroLevels, fx[2])
		HeroPassives.applyToSquad(untouched, heroLevels, fx[2], HeroPassives.sanitizeBonus(nil))
		HeroPassives.applyToSquad(boosted, heroLevels, fx[2], bonus)
		equal(teamPower(untouched), teamPower(plain), `Lv{fx[1]}: an empty bonus changes team power`)
		local before, after = teamPower(plain), teamPower(boosted)
		check(after > before, `Lv{fx[1]}: team power does not rise with the bonus`)
		check(
			after <= before * (1 + MAX_TEAM_POWER_PCT),
			`Lv{fx[1]}: team power rises {(after / before - 1) * 100}%, over the {MAX_TEAM_POWER_PCT * 100}% cap`
		)
		for index, unit in boosted do
			local base = plain[index]
			check(unit.atk >= base.atk and unit.atk <= base.atk * (1 + MAX_TOTAL_ATK_PCT) + 1, `{unit.id}: atk`)
			check(unit.maxHp >= base.maxHp and unit.maxHp <= base.maxHp * (1 + MAX_TOTAL_HP_PCT) + 1, `{unit.id}: hp`)
			check(unit.def >= base.def and unit.def <= base.def * (1 + MAX_TOTAL_DEF_PCT) + 1, `{unit.id}: def`)
			check(unit.spd >= base.spd and unit.spd <= base.spd * (1 + MAX_TOTAL_SPD_PCT) + 1, `{unit.id}: spd`)
		end
	end

	-- A forged or broken attribute can never exceed the clamp.
	local forged =
		HeroPassives.sanitizeBonus({ team = { atk = 99, hp = -5, def = "x", spd = 0 / 0 }, byHero = { a = 7 } })
	equal(forged.team.atk, HeroPassives.MAX_BONUS_PCT, "sanitizeBonus clamps a huge value")
	equal(forged.team.hp, 0, "sanitizeBonus clamps a negative value")
	equal(forged.team.def, 0, "sanitizeBonus drops a non-number")
	equal(forged.team.spd, 0, "sanitizeBonus drops NaN")
	equal(forged.byHero.a.atk, 0, "sanitizeBonus drops a malformed hero entry")

	-- The arena reads the bonus and hands it to the one stat path; nothing else applies it.
	local arena = fs.readFile("src/ServerScriptService/AutoBattleService.server.luau")
	check(
		string.find(arena, "readCultivationBonus(player))", 1, true) ~= nil
			and string.find(arena, "HeroPassives.applyToSquad(", 1, true) ~= nil,
		"AutoBattleService does not pass the cultivation bonus to HeroPassives.applyToSquad"
	)
	check(
		string.find(arena, "GetAttributeChangedSignal(HeroPassives.BONUS_ATTRIBUTE)", 1, true) ~= nil,
		"AutoBattleService does not refresh BattleTeamPower when the bonus changes"
	)
end

if #failures > 0 then
	print(`cultivation: {#failures} of {checks} checks failed`)
	for _, failure in failures do
		print("  " .. failure)
	end
	process.exit(1)
end
print(`cultivation: {#Meridians.Nodes} meridian nodes, {#Manuals.Manuals} manuals x {Manuals.MAX_TIER} tiers`)
print(`cultivation: {checks} checks passed`)
