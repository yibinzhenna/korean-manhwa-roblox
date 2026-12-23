--[[
	Headless test of 秘境 Secret Realm (run with Lune from the repo root):

	  lune run tools/verify/realm.luau

	Loads the real modules from source (RealmConfig, RealmRemotes, StorylineConfig, BattleConfig,
	ProfileSchema and everything they require) and runs the real src/ServerScriptService/Realm.server.luau
	against fake services, a fake clock and a fake arena bridge. Checks:

	  * period: PERIOD_DAYS-day periods anchored at 00:00 UTC, reset time;
	  * floors: for every unlocked progress each floor is a stage the player has cleared, later floors are
	    later stages and stronger, the last floor is the newest clear, and a whole run pays less Coins and
	    Spirit Iron than one first clear of the player's highest stage;
	  * relics: unique ids, every relic adds something, offers are OFFER_COUNT different relics, the same for
	    the same period, floor and player, and every relic is offered somewhere; boosts add up;
	    BattleConfig.boostSquad scales a squad and the arena applies it to a realm fight only;
	  * save: defaults, sanitize, lazy rollover, old profiles through the real ProfileSchema.migrate;
	  * the server: locked under UNLOCK_STAGE, always fights floor cleared + 1, pays only on a win and once
	    per floor, will not fight while a relic waits, takes only an offered relic and only once, passes the
	    relics held to the arena, enforces the cooldown and drops a win when the period turned mid-fight.

	The panel and the live remotes are covered by smoke.luau.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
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
local clock = 0 -- os.time()
local ticks = 0 -- os.clock()
local fakeOs = setmetatable({
	time = function(): number
		return clock
	end,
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
	elseif className == "BindableEvent" then
		self.Event = signal()
		self.__methods.Fire = function(_, ...: any)
			self.Event.fire(...)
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

-- The currency services and the arena, as the bridges the real ones publish.
local granted = { coins = 0, gems = 0, edicts = 0, spiritIron = 0 }
local fights: { { player: any, stage: any, name: any, enemies: any } } = {}
local nextOutcome: any = "victory"
local duringFight: (() -> ())? = nil
do
	local arena = child("Folder", "ArenaBattleBridge", ServerStorage)
	local run = child("BindableFunction", "RunStoryline", arena)
	run.OnInvoke = function(player: any, stage: any, name: any, enemies: any, boost: any): (any, number)
		table.insert(fights, { player = player, stage = stage, name = name, enemies = enemies, boost = boost })
		if duringFight then
			duringFight()
		end
		return nextOutcome, 7
	end
	local economy = child("Folder", "StoryEconomyBridge", ServerStorage)
	child("BindableFunction", "GrantCoins", economy).OnInvoke = function(_, amount: number): boolean
		granted.coins += amount
		return true
	end
	child("BindableFunction", "GrantGems", economy).OnInvoke = function(_, amount: number): boolean
		granted.gems += amount
		return true
	end
	local summoning = child("Folder", "SummoningBridge", ServerStorage)
	child("BindableEvent", "GrantEdicts", summoning).Event:Connect(function(_, amount: number)
		granted.edicts += amount
	end)
end

local services = { ReplicatedStorage = ReplicatedStorage, ServerStorage = ServerStorage, Players = Players }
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

-- Stand-ins for the two server modules the Secret Realm script calls into; everything else is the real source.
local profiles: { [any]: any } = {}
local sectionWriters: { [string]: (any, any) -> () } = {}
local released: { string } = {}
local overrides: { [string]: any } = {
	["src/ServerScriptService/Gear/GearService.luau"] = {
		grantSpiritIron = function(_, amount: number): boolean
			granted.spiritIron += amount
			return true
		end,
	},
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

local Realm = load(ReplicatedStorage.Shared.RealmConfig)
local Remotes = load(ReplicatedStorage.Shared.RealmRemotes)
local Storyline = load(ReplicatedStorage.Shared.StorylineConfig)
local Battle = load(ReplicatedStorage.BattleConfig)
local Schema = load(ServerScriptService.Persistence.ProfileSchema)

local DAY = 86400
-- Wednesday 2026-12-09 12:00:00 UTC.
local NOW = 1796817600
local PERIOD = Realm.PERIOD_DAYS * DAY
local THIS = Realm.getPeriodId(NOW)
local FLOORS = Realm.FLOOR_COUNT
local USER = 4242

local function has(source: string, text: string): boolean
	return string.find(source, text, 1, true) ~= nil
end

-- Period ----------------------------------------------------------------------------------------------------
equal(Realm.getPeriodId(0), 0, "period at the epoch")
equal(Realm.getPeriodId(PERIOD - 1), 0, "period one second before the first reset")
equal(Realm.getPeriodId(PERIOD), 1, "period at the first reset")
equal(Realm.getPeriodId(-5), 0, "period before the epoch")
equal(THIS, NOW // PERIOD, "period now")
equal(os.date("!%H:%M:%S", Realm.getResetTime(NOW)), "00:00:00", "the reset is at midnight UTC")
equal(Realm.getPeriodId(Realm.getResetTime(NOW)), THIS + 1, "period at the reset time")
equal(Realm.getPeriodId(Realm.getResetTime(NOW) - 1), THIS, "period one second before the reset")
check(Realm.getResetTime(NOW) - NOW <= PERIOD, "the reset is more than a period away")

-- Constants -------------------------------------------------------------------------------------------------
check(Realm.UNLOCK_STAGE >= FLOORS, "the floors reach below stage 1 at the unlock stage")
check(Realm.UNLOCK_STAGE <= Storyline.STAGE_COUNT, "the unlock stage is past the story")
equal(#Realm.FLOOR_GEMS, FLOORS, "FLOOR_GEMS length")
equal(#Realm.FLOOR_EDICTS, FLOORS, "FLOOR_EDICTS length")
check(Realm.REWARD_SHARE * FLOORS <= 1, "a run's reward shares add up to over one first clear")
check(Realm.FLOOR_GEMS[FLOORS] > 0 and Realm.FLOOR_EDICTS[FLOORS] > 0, "the last floor pays no Gems or Edict")
equal(Realm.isUnlocked(Realm.UNLOCK_STAGE - 1), false, "unlocked one stage early")
equal(Realm.isUnlocked(Realm.UNLOCK_STAGE), true, "locked at the unlock stage")
for _, odd in { 0 / 0, math.huge, -1, "50", {} } do
	equal(Realm.isUnlocked(odd), false, `isUnlocked({tostring(odd)})`)
end

-- Floors and rewards ----------------------------------------------------------------------------------------
for highest = Realm.UNLOCK_STAGE, Storyline.STAGE_COUNT do
	local top = Storyline.getStage(highest).rewards
	local coins, iron = 0, 0
	local previousStage, previousScale = 0, 0
	for floor = 1, FLOORS do
		local row = Realm.getFloor(floor, highest)
		local what = `highest {highest} floor {floor}`
		equal(row.floor, floor, `{what}: floor`)
		check(row.stage >= 1 and row.stage <= highest, `{what}: stage {row.stage} is not a cleared stage`)
		check(row.stage > previousStage, `{what}: stage does not rise`)
		check(Realm.floorScale(floor) > previousScale, `{what}: scale does not rise`)
		previousStage, previousScale = row.stage, Realm.floorScale(floor)
		local story = Storyline.getStage(row.stage)
		equal(row.bossName, story.boss.name, `{what}: guardian`)
		local base = Storyline.buildEnemyTemplates(row.stage)
		equal(#row.templates, #base, `{what}: squad size`)
		local power = 0
		for slot, template in row.templates do
			equal(template.hp, math.floor(base[slot].hp * Realm.floorScale(floor)), `{what} slot {slot}: hp`)
			equal(template.atk, math.floor(base[slot].atk * Realm.floorScale(floor)), `{what} slot {slot}: atk`)
			equal(template.def, base[slot].def, `{what} slot {slot}: def`)
			power += Battle.unitPower(template)
		end
		equal(row.power, power, `{what}: power`)
		check(row.power >= Storyline.recommendedPower(row.stage), `{what}: weaker than the story fight`)
		equal(row.reward.coins, math.floor((story.rewards.coins or 0) * Realm.REWARD_SHARE), `{what}: coins`)
		equal(row.reward.gems, Realm.FLOOR_GEMS[floor], `{what}: gems`)
		equal(row.reward.edicts, Realm.FLOOR_EDICTS[floor], `{what}: edicts`)
		coins += row.reward.coins
		iron += row.reward.spiritIron
	end
	equal(previousStage, highest, `highest {highest}: the last floor is not the newest clear`)
	check(coins <= (top.coins or 0), `highest {highest}: a run pays {coins} Coins, over one first clear`)
	check(iron <= (top.spiritIron or 0), `highest {highest}: a run pays {iron} Spirit Iron, over one first clear`)
end
equal(Realm.floorScale(1), Realm.FLOOR_SCALE_BASE, "floor 1 scale")
for _, highest in { 0, 3, -4, 0 / 0, math.huge } do
	for floor = 1, FLOORS do
		check(
			Storyline.getStage(Realm.floorStage(floor, highest)) ~= nil,
			`floorStage with highest {tostring(highest)}`
		)
	end
end
equal(Realm.getFloor(99, 50).floor, FLOORS, "a floor past the last clamps to it")
equal(Realm.getFloor(0 / 0, 50).floor, 1, "a NaN floor clamps to 1")
equal(
	Realm.formatReward({ coins = 600, gems = 15, edicts = 1, spiritIron = 45 }),
	"600 Coins · 15 Gems · 1 Ticket",
	"formatReward"
)

-- Relics ----------------------------------------------------------------------------------------------------
do
	local ids = {}
	check(#Realm.RELICS > Realm.OFFER_COUNT, "fewer relics than one offer needs a choice from")
	for _, relic in Realm.RELICS do
		check(ids[relic.id] == nil, `relic id {relic.id} is used twice`)
		ids[relic.id] = true
		check(relic.atk >= 0 and relic.hp >= 0 and relic.def >= 0, `{relic.id}: a negative bonus`)
		check(relic.atk + relic.hp + relic.def > 0, `{relic.id}: adds nothing`)
		check(relic.atk + relic.hp + relic.def <= 0.25, `{relic.id}: adds over 25%`)
		equal(Realm.getRelic(relic.id), relic, `getRelic({relic.id})`)
		check(Realm.describeRelic(relic) ~= "", `{relic.id}: no description`)
		check(#relic.name > 0 and #relic.name <= 24, `{relic.id}: name length`)
	end
	equal(Realm.getRelic("nope"), nil, "getRelic of an unknown id")
	equal(Realm.getRelic(5), nil, "getRelic of a number")
	equal(
		Realm.describeRelic({ id = "x", name = "x", atk = 0.08, hp = 0.08, def = 0 }),
		"ATK +8% · HP +8%",
		"describeRelic"
	)

	local offered = {}
	local differs = false
	for period = THIS, THIS + 40 do
		for floor = 1, FLOORS - 1 do
			local offer = Realm.offers(period, floor, USER)
			equal(#offer, Realm.OFFER_COUNT, `period {period} floor {floor}: offer size`)
			local seen = {}
			for _, relic in offer do
				check(Realm.getRelic(relic.id) == relic, `period {period} floor {floor}: not a relic`)
				check(not seen[relic.id], `period {period} floor {floor}: {relic.id} offered twice`)
				seen[relic.id] = true
				offered[relic.id] = true
			end
			local again = Realm.offers(period, floor, USER)
			for index, relic in offer do
				equal(again[index], relic, `period {period} floor {floor}: the offer changed when asked again`)
			end
			local other = Realm.offers(period, floor, USER + 1)
			for index, relic in offer do
				differs = differs or other[index] ~= relic
			end
		end
	end
	for _, relic in Realm.RELICS do
		check(offered[relic.id], `{relic.id} is never offered`)
	end
	check(differs, "two players are always offered the same relics")
	for _, odd in { 0 / 0, math.huge, -3, 2 ^ 60 } do
		equal(#Realm.offers(odd, odd, odd), Realm.OFFER_COUNT, `offers with {tostring(odd)}`)
	end
	equal(#Realm.RELICS, 9, "the offer shuffle changed the relic list")

	local none = Realm.boost({})
	check(none.atk == 1 and none.hp == 1 and none.def == 1, "boost of no relics")
	local sum = Realm.boost({ "tigerWine", "tigerWine", "nineSuns", "gone" })
	check(
		math.abs(sum.atk - 1.26) < 1e-9 and math.abs(sum.hp - 1.06) < 1e-9 and math.abs(sum.def - 1.06) < 1e-9,
		"boost adds up"
	)
	equal(Realm.describeBoost({}), "No relics yet", "describeBoost of none")
	equal(Realm.describeBoost({ "tigerWine", "nineSuns" }), "ATK +16% · HP +6% · DEF +6%", "describeBoost")

	-- The arena side.
	local squad = Battle.buildSquad(Storyline.buildEnemyTemplates(20), 1)
	local before = {}
	for slot, unit in squad do
		before[slot] = { atk = unit.atk, def = unit.def, maxHp = unit.maxHp }
	end
	Battle.boostSquad(squad, { atk = 1.5, hp = 2, def = 1 })
	for slot, unit in squad do
		equal(unit.atk, math.floor(before[slot].atk * 1.5), `boostSquad slot {slot}: atk`)
		equal(unit.maxHp, before[slot].maxHp * 2, `boostSquad slot {slot}: maxHp`)
		equal(unit.hp, unit.maxHp, `boostSquad slot {slot}: hp`)
		equal(unit.def, before[slot].def, `boostSquad slot {slot}: def`)
	end
	local arena = fs.readFile("src/ServerScriptService/AutoBattleService.server.luau")
	check(
		has(arena, "if encounter and encounter.boost then\n\t\tBattleConfig.boostSquad(allies, encounter.boost)"),
		"the arena does not apply an encounter's boost to the allies"
	)
	check(has(arena, "boost = boost,"), "RunStoryline does not pass the boost on")
	local _, uses = string.gsub(arena, "boostSquad%(", "")
	equal(uses, 1, "boostSquad calls in the arena (idle and story fights must not be boosted)")
end

-- Save: defaults, sanitize, rollover, run -------------------------------------------------------------------
local function isDefault(save: any): boolean
	return save.periodId == 0 and save.cleared == 0 and #save.relics == 0
end
do
	check(isDefault(Realm.defaultSave()), "defaultSave")
	for _, bad in
		{
			false,
			"x",
			5,
			{},
			{ periodId = THIS },
			{ cleared = 1 },
			{ periodId = "a", cleared = 1 },
			{ periodId = 0 / 0, cleared = 1 },
			{ periodId = THIS, cleared = math.huge },
			{ periodId = THIS + 0.5, cleared = 1 },
			{ periodId = 0, cleared = 1 },
			{ periodId = THIS + 1, cleared = 1 },
			{ periodId = -THIS, cleared = 1 },
		}
	do
		check(isDefault(Realm.sanitize(bad, NOW)), "a malformed save is not the default")
	end
	local kept = Realm.sanitize({ periodId = THIS, cleared = 3.9, relics = { "tigerWine", "ginseng" } }, NOW)
	equal(kept.cleared, 3, "sanitize floors cleared")
	equal(#kept.relics, 2, "sanitize keeps relics")
	equal(
		Realm.sanitize({ periodId = THIS, cleared = 99, relics = {} }, NOW).cleared,
		FLOORS,
		"sanitize clamps cleared"
	)
	equal(
		#Realm.sanitize({ periodId = THIS, cleared = 1, relics = { "tigerWine", "ginseng" } }, NOW).relics,
		1,
		"more relics than floors"
	)
	equal(
		#Realm.sanitize({ periodId = THIS, cleared = 3, relics = { "tigerWine", "fake", "ginseng" } }, NOW).relics,
		1,
		"an unknown relic"
	)
	equal(#Realm.sanitize({ periodId = THIS, cleared = 3, relics = "x" }, NOW).relics, 0, "relics not a table")
	local full = {}
	for _ = 1, FLOORS + 3 do
		table.insert(full, "nineSuns")
	end
	equal(
		#Realm.sanitize({ periodId = THIS, cleared = FLOORS, relics = full }, NOW).relics,
		FLOORS - 1,
		"relics after the last floor"
	)
	local source = { periodId = THIS, cleared = 2, relics = { "tigerWine" } }
	local copy = Realm.sanitize(source, NOW)
	table.insert(copy.relics, "ginseng")
	equal(#source.relics, 1, "sanitize shares the relic list")

	local save = { periodId = THIS, cleared = 4, relics = { "tigerWine" } }
	equal(Realm.rollover(save, NOW), false, "rollover in the same period")
	equal(save.cleared, 4, "rollover in the same period: cleared")
	equal(Realm.rollover(save, NOW + PERIOD), true, "rollover in the next period")
	check(save.periodId == THIS + 1 and save.cleared == 0 and #save.relics == 0, "rollover empties the run")

	-- Choices.
	local run = { periodId = THIS, cleared = 0, relics = {} }
	equal(Realm.pendingChoice(run), nil, "a choice before any floor")
	equal(Realm.choose(run, 1, USER), nil, "a relic before any floor")
	equal((Realm.planAttempt(run, Realm.UNLOCK_STAGE - 1, nil, NOW)), nil, "plan while locked")
	equal(select(2, Realm.planAttempt(run, Realm.UNLOCK_STAGE - 1, nil, NOW)), "locked", "refusal while locked")
	equal((Realm.planAttempt(run, 60, nil, NOW)), 1, "plan of the first floor")
	equal(select(2, Realm.planAttempt(run, 60, NOW - 1, NOW)), "cooldown", "refusal in the cooldown")
	run.cleared = 1
	equal(Realm.pendingChoice(run), 1, "the choice after floor 1")
	equal(select(2, Realm.planAttempt(run, 60, nil, NOW)), "choose", "refusal while a relic waits")
	for _, odd in { 0, 4, 1.5, -1, 0 / 0, "1", {} } do
		equal(Realm.choose(run, odd, USER), nil, `choose({tostring(odd)})`)
	end
	equal(#run.relics, 0, "a refused choice took a relic")
	local relic = Realm.choose(run, 2, USER)
	equal(relic, Realm.offers(THIS, 1, USER)[2], "the relic chosen")
	equal(run.relics[1], relic.id, "the relic held")
	equal(Realm.choose(run, 1, USER), nil, "a second relic for one floor")
	equal((Realm.planAttempt(run, 60, nil, NOW)), 2, "plan after the choice")
	run.cleared = FLOORS
	for _ = 2, FLOORS - 1 do
		check(Realm.choose(run, 1, USER) ~= nil, "choices owed after skipping ahead")
	end
	equal(Realm.pendingChoice(run), nil, "a choice after the last floor")
	equal(select(2, Realm.planAttempt(run, 60, nil, NOW)), "done", "refusal after the last floor")

	-- Old profiles.
	local profile = Schema.createDefault()
	check(isDefault(profile.secretRealm), "a new profile's realm")
	profile.secretRealm = nil
	check(isDefault(Schema.migrate(profile).secretRealm), "an old profile's realm")
end

-- The server ------------------------------------------------------------------------------------------------
do
	local source = fs.readFile("src/ServerScriptService/Realm.server.luau")
	for _, banned in { "MarketplaceService", "GamePass", "DeveloperProduct", "ProcessReceipt", "Robux" } do
		check(not has(source, banned), `Realm.server.luau mentions {banned}`)
	end
	check(not has(source, "task.wait"), "Realm.server.luau has a timed loop")
	check(not has(source, "SetAttribute"), "Realm.server.luau writes an attribute")
	check(not has(source, "BattleHighestStage"), "Realm.server.luau reads arena progress")
	check(
		has(source, "STAGE_ATTRIBUTE = StorylineConfig.STAGE_ATTRIBUTE"),
		"Realm.server.luau does not read Storyline progress"
	)
	check(has(source, 'AnalyticsHook.record(player, "RealmFloor", index)'), "a won floor is not recorded")
	check(
		has(fs.readFile("src/ReplicatedStorage/Shared/AnalyticsFunnel.luau"), 'RealmFloor = "RealmFloor"'),
		"RealmFloor is not an analytics event"
	)

	clock, ticks = NOW, 100
	luau.load(source, {
		debugName = "Realm.server",
		environment = {
			script = { Parent = ServerScriptService },
			require = load,
			game = game,
			os = fakeOs,
			Instance = Instance,
			table = table,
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

	local folder = ReplicatedStorage[Remotes.FOLDER_NAME]
	check(folder ~= nil, "the server did not create the RealmRemotes folder")
	local action = folder and folder:FindFirstChild(Remotes.ACTION)
	local sync = folder and folder:FindFirstChild(Remotes.SYNC)
	check(action and action:IsA("RemoteEvent"), "RealmAction is not a RemoteEvent")
	check(sync and sync:IsA("RemoteEvent"), "RealmSync is not a RemoteEvent")
	check(type(sectionWriters.secretRealm) == "function", "the server did not register the `secretRealm` save section")

	local nextUser = USER
	local function join(name: string, highest: number, realm: any): any
		local player = { Name = name, Parent = Players, highest = highest, UserId = nextUser }
		nextUser += 1
		function player.GetAttribute(self: any, attribute: string): any
			return if attribute == Storyline.STAGE_ATTRIBUTE then self.highest else nil
		end
		local profile = Schema.createDefault()
		profile.secretRealm = realm
		profiles[player] = (Schema.migrate(profile))
		Players.PlayerAdded.fire(player)
		return player
	end
	local function last(player: any): (any, any)
		for index = #sync.sent, 1, -1 do
			if sync.sent[index].player == player then
				return sync.sent[index].args[1], sync.sent[index].args[2]
			end
		end
		return nil, nil
	end
	local function send(player: any, ...: any)
		ticks += 1 -- past the 0.5s remote rate limit
		action.OnServerEvent.fire(player, ...)
	end
	local function saved(player: any): any
		local profile = Schema.createDefault()
		sectionWriters.secretRealm(player, profile)
		return profile.secretRealm
	end
	local function totalGranted(): number
		return granted.coins + granted.gems + granted.edicts + granted.spiritIron
	end
	local COOLDOWN = Realm.ATTEMPT_COOLDOWN_SECONDS
	local Actions = Remotes.Actions

	-- Load.
	local hero = join("hero", 60, nil)
	local snapshot = last(hero)
	check(snapshot ~= nil, "no sync after an old save loaded")
	equal(snapshot.periodId, THIS, "old save on load: period")
	equal(snapshot.cleared, 0, "old save on load: floors")
	equal(#snapshot.relics, 0, "old save on load: relics")
	equal(snapshot.highestStage, 60, "old save on load: highest stage")
	equal(snapshot.resetsAt, Realm.getResetTime(NOW), "old save on load: reset time")
	equal(snapshot.fighting, false, "old save on load: fighting")
	local stale = join("stale", 60, { periodId = THIS - 1, cleared = 5, relics = { "tigerWine" } })
	equal(last(stale).cleared, 0, "last period's save on load: floors")
	equal(#last(stale).relics, 0, "last period's save on load: relics")

	-- Locked under the unlock stage.
	local novice = join("novice", Realm.UNLOCK_STAGE - 1, nil)
	send(novice, Actions.Attempt)
	equal(#fights, 0, "a locked player fought")
	local _, lockedNotice = last(novice)
	check(lockedNotice and lockedNotice.ok == false, "a locked attempt has no refusal notice")

	for _, odd in { "win", "", 5, {}, true } do
		send(hero, odd)
	end
	equal(#fights, 0, "an unknown action fought")

	-- A loss pays nothing and keeps the floor.
	nextOutcome = "defeat"
	send(hero, Actions.Attempt, 9, { floor = 9 })
	equal(#fights, 1, "the first attempt did not fight")
	do
		local expected = Realm.getFloor(1, 60)
		local fight = fights[1]
		equal(fight.stage, expected.stage, "floor 1: stage fought")
		local power = 0
		for slot, unit in fight.enemies do
			equal(unit.side, "enemy", "enemy side")
			equal(unit.isBoss, slot == 1, `slot {slot}: isBoss`)
			power += Battle.unitPower(unit)
		end
		equal(power, expected.power, "floor 1: power sent to the arena")
		check(fight.boost.atk == 1 and fight.boost.hp == 1 and fight.boost.def == 1, "floor 1: boost with no relics")
	end
	equal(last(hero).cleared, 0, "a loss advanced the run")
	equal(totalGranted(), 0, "a loss paid")
	send(hero, Actions.Choose, 1)
	equal(#last(hero).relics, 0, "a relic was taken before any floor was cleared")

	-- The cooldown is the server's.
	nextOutcome = "victory"
	do
		send(hero, Actions.Attempt)
		equal(#fights, 1, "an attempt inside the cooldown fought")
		clock += COOLDOWN
	end

	-- The whole run: each floor once, in order, a relic after each but the last.
	local expectedTotal = { coins = 0, gems = 0, edicts = 0, spiritIron = 0 }
	local held: { string } = {}
	for floor = 1, FLOORS do
		local expected = Realm.getFloor(floor, 60)
		local fought = #fights
		send(hero, Actions.Attempt)
		equal(#fights, fought + 1, `floor {floor}: fights`)
		equal(fights[#fights].stage, expected.stage, `floor {floor}: stage fought`)
		local want = Realm.boost(held)
		local got = fights[#fights].boost
		check(
			got.atk == want.atk and got.hp == want.hp and got.def == want.def,
			`floor {floor}: boost sent to the arena`
		)
		local state, notice = last(hero)
		equal(state.cleared, floor, `floor {floor}: cleared`)
		check(notice and notice.ok == true, `floor {floor}: no win notice`)
		for currency, amount in expected.reward do
			expectedTotal[currency] += if currency == "spiritIron" then 0 else amount
		end
		for currency, amount in expectedTotal do
			equal(granted[currency], amount, `after floor {floor}: {currency} granted`)
		end
		clock += COOLDOWN
		if floor < FLOORS then
			-- No fight while the relic waits.
			send(hero, Actions.Attempt)
			equal(#fights, fought + 1, `floor {floor}: fought with a relic waiting`)
			for _, odd in { 0, 4, "2", 0 / 0 } do
				send(hero, Actions.Choose, odd)
			end
			equal(#last(hero).relics, floor - 1, `floor {floor}: an odd choice took a relic`)
			local pick = floor % Realm.OFFER_COUNT + 1
			send(hero, Actions.Choose, pick)
			local relic = Realm.offers(THIS, floor, hero.UserId)[pick]
			table.insert(held, relic.id)
			local after, taken = last(hero)
			equal(after.relics[floor], relic.id, `floor {floor}: relic held`)
			check(taken and taken.ok == true, `floor {floor}: no relic notice`)
			send(hero, Actions.Choose, pick)
			equal(#last(hero).relics, floor, `floor {floor}: a second relic`)
			equal(#saved(hero).relics, floor, `floor {floor}: relics saved`)
		end
		equal(saved(hero).cleared, floor, `floor {floor}: saved`)
	end
	check(
		expectedTotal.edicts >= 1 and expectedTotal.gems > 0 and expectedTotal.coins > 0,
		"a full run pays too little"
	)
	equal(#last(hero).relics, FLOORS - 1, "relics after the run")

	-- Conquered until the reset.
	do
		local fought, paid = #fights, totalGranted()
		send(hero, Actions.Attempt)
		send(hero, Actions.Choose, 1)
		equal(#fights, fought, "an attempt after the last floor fought")
		equal(totalGranted(), paid, "an attempt after the last floor paid")
		equal(#last(hero).relics, FLOORS - 1, "a relic after the last floor")
	end

	-- The next period: a new run, lazily, without relics.
	clock = Realm.getResetTime(NOW) + 5
	do
		send(hero, Actions.Refresh)
		local state = last(hero)
		equal(state.periodId, THIS + 1, "next period: period")
		equal(state.cleared, 0, "next period: floors")
		equal(#state.relics, 0, "next period: relics")
		local fought = #fights
		send(hero, Actions.Attempt)
		equal(#fights, fought + 1, "next period: no fight")
		equal(fights[#fights].boost.atk, 1, "next period: the old relics still boost")
	end

	-- A second request while a fight runs is ignored.
	do
		local busy = join("busy", 60, nil)
		local fought = #fights
		local seenFighting = false
		duringFight = function()
			duringFight = nil
			seenFighting = last(busy).fighting == true
			send(busy, Actions.Attempt)
			send(busy, Actions.Choose, 1)
		end
		send(busy, Actions.Attempt)
		equal(#fights, fought + 1, "a second attempt ran during a fight")
		check(seenFighting, "the snapshot during a fight does not say fighting")
		equal(last(busy).cleared, 1, "the fight during which a second attempt came")
		equal(#last(busy).relics, 0, "a relic was taken during a fight")
	end

	-- The period turns during a fight: the win is dropped and nothing is paid.
	do
		local late = join("late", 60, { periodId = THIS + 1, cleared = 1, relics = { "tigerWine" } })
		local paid = totalGranted()
		duringFight = function()
			duringFight = nil
			clock = Realm.getResetTime(clock) + 1
		end
		send(late, Actions.Attempt)
		local state, notice = last(late)
		equal(state.cleared, 0, "a win across the reset: floors")
		equal(#state.relics, 0, "a win across the reset: relics")
		equal(state.periodId, THIS + 2, "a win across the reset: period")
		check(notice and notice.ok == false, "a win across the reset: notice")
		equal(totalGranted(), paid, "a win across the reset paid")
	end

	-- The arena cannot run the fight: the attempt is not spent.
	do
		local waiting = join("waiting", 60, nil)
		nextOutcome = nil
		send(waiting, Actions.Attempt)
		local state, notice = last(waiting)
		equal(state.cleared, 0, "an unfought attempt advanced")
		equal(state.cooldownEndsAt, 0, "an unfought attempt spent the cooldown")
		check(notice and notice.ok == false, "an unfought attempt has no notice")
		nextOutcome = "victory"
	end

	-- Leaving releases the save section and clears the state.
	do
		local count = #released
		Players.PlayerRemoving.fire(hero)
		equal(#released, count + 1, "leaving did not release the save section")
		equal(released[#released], "secretRealm", "released section")
		local fought = #fights
		send(hero, Actions.Attempt)
		equal(#fights, fought, "a player who left can still fight")
	end
end

-- The panel -------------------------------------------------------------------------------------------------
do
	local panel = fs.readFile("src/StarterPlayer/StarterPlayerScripts/RealmUI.client.luau")
	check(has(panel, "ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets"), "panel: safe insets")
	check(has(panel, "actionRemote:FireServer(Actions.Attempt)"), "panel: attempt payload")
	check(has(panel, "actionRemote:FireServer(Actions.Choose, index)"), "panel: choose payload")
	check(has(panel, "RealmConfig.offers(s.periodId, choice, player.UserId)"), "panel: offers are not the server's")
	check(
		has(panel, "RealmConfig.getFloor(index or RealmConfig.FLOOR_COUNT, s.highestStage)"),
		"panel: floor is not from the snapshot"
	)
	check(has(panel, 'InfoTip.attachBeside(closeButton, "Realm")'), "panel: no help seal")
	local tower = fs.readFile("src/StarterPlayer/StarterPlayerScripts/TowerUI.client.luau")
	check(has(tower, 'PanelRouter.opener(realmButton, "Realm")'), "no Secret Realm opener")
	equal(Remotes.PANEL_NAME, "Realm", "panel name")
end

if #failures > 0 then
	for index, failure in failures do
		if index > 40 then
			break
		end
		print("FAIL " .. failure)
	end
	print(`realm: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`realm: {FLOORS} floors every {Realm.PERIOD_DAYS} days, {#Realm.RELICS} relics, {checks} checks`)
print("realm: OK")
