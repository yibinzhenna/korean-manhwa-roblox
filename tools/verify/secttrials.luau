--[[
	Headless test of 門派試煉 Sect Trials (run with Lune from the repo root):

	  lune run tools/verify/secttrials.luau

	Loads the real modules from source (SectTrialConfig, SectTrialRemotes, TowerConfig, BattleConfig,
	ProfileSchema and everything they require) and runs the real src/ServerScriptService/SectTrial.server.luau
	against fake services, a fake clock and a fake arena bridge. Checks:

	  * trials: one per hero sect, in roster order, each on the battle faction that sect's heroes fight as;
	  * floors: every floor is a Tower floor, later floors are stronger, the Coins and Spirit Iron are that
	    Tower floor's, Gems and Edicts come on the stated floors, and the one-time totals are as documented;
	  * the rule: BattleConfig.boostSquad leaves the trial's sect alone, scales everyone else, and still does
	    what the Secret Realm's relic boost needs;
	  * save: defaults, sanitize, lazy daily rollover, old profiles through the real ProfileSchema.migrate;
	  * the server: locked under UNLOCK_STAGE, always fights the named trial's floor cleared + 1, pays only on
	    a win and once per floor, stops at DAILY_WINS per trial per day, enforces the cooldown, passes the
	    trial's rule to the arena and never spends an attempt on a fight that did not happen.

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

-- Stand-ins for the two server modules the Sect Trial script calls into; everything else is the real source.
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

local Trials = load(ReplicatedStorage.Shared.SectTrialConfig)
local Remotes = load(ReplicatedStorage.Shared.SectTrialRemotes)
local Tower = load(ReplicatedStorage.Shared.TowerConfig)
local Storyline = load(ReplicatedStorage.Shared.StorylineConfig)
local Battle = load(ReplicatedStorage.BattleConfig)
local Roster = load(ReplicatedStorage.HeroRoster)
local Schema = load(ServerScriptService.Persistence.ProfileSchema)

local DAY = 86400
-- Wednesday 2026-12-09 12:00:00 UTC.
local NOW = 1796817600
local TODAY = Trials.getDayId(NOW)
local FLOORS = Trials.FLOOR_COUNT
local WINS = Trials.DAILY_WINS

local function has(source: string, text: string): boolean
	return string.find(source, text, 1, true) ~= nil
end

-- Day -------------------------------------------------------------------------------------------------------
equal(Trials.getDayId(0), 0, "day at the epoch")
equal(Trials.getDayId(DAY - 1), 0, "day one second before midnight")
equal(Trials.getDayId(DAY), 1, "day at midnight")
equal(Trials.getResetTime(NOW) % DAY, 0, "the reset is not at midnight UTC")
check(Trials.getResetTime(NOW) > NOW and Trials.getResetTime(NOW) - NOW <= DAY, "the reset is not within a day")

-- Trials ----------------------------------------------------------------------------------------------------
equal(#Trials.Trials, #Roster.FactionOrder, "one trial per hero sect")
do
	local palette = fs.readFile("src/ServerScriptService/Lineup/LineupBattleSquad.luau")
	local seen = {}
	for index, trial in Trials.Trials do
		equal(trial.id, Roster.FactionOrder[index], `trial {index} follows the roster's sect order`)
		local sect = Roster.Factions[trial.id]
		check(sect ~= nil, `trial {trial.id} is not a hero sect`)
		if sect then
			equal(trial.name, sect.short, `trial {trial.id} name`)
			equal(trial.hanzi, sect.hanzi, `trial {trial.id} hanzi`)
		end
		equal(Battle.SECT_NAMES[trial.faction], trial.name, `trial {trial.id} battle faction`)
		check(
			has(palette, `{trial.id} = "{trial.faction}"`),
			`trial {trial.id}: heroes of the sect do not fight as {trial.faction}`
		)
		check(not seen[trial.faction], `two trials on {trial.faction}`)
		seen[trial.faction] = true
		equal(Trials.getTrial(trial.id), trial, `getTrial {trial.id}`)
		local boost = Trials.boost(trial)
		equal(boost.atk, 1, "trial boost atk")
		equal(boost.hp, 1, "trial boost hp")
		equal(boost.def, 1, "trial boost def")
		equal(boost.faction, trial.faction, "trial boost faction")
		equal(boost.outsider, Trials.OUTSIDER_SCALE, "trial boost outsider")
	end
	for _, bad in { "", "jade", "mounthua", 1, true, {} } :: { any } do
		equal(Trials.getTrial(bad), nil, `getTrial {tostring(bad)}`)
	end
	equal(Trials.getTrial(nil), nil, "getTrial nil")
end

-- Constants -------------------------------------------------------------------------------------------------
check(Trials.OUTSIDER_SCALE > 0 and Trials.OUTSIDER_SCALE < 1, "outsiders are not weakened")
check(
	Trials.UNLOCK_STAGE >= 1 and Trials.UNLOCK_STAGE <= Storyline.STAGE_COUNT,
	"the unlock stage is outside the story"
)
check(FLOORS * Trials.TOWER_STEP <= Tower.FLOOR_COUNT, "the trial floors run past the Tower")
check(WINS >= 1 and WINS == math.floor(WINS), "DAILY_WINS")
equal(FLOORS % Trials.EDICT_EVERY, 0, "the last floor pays an Edict")
equal(FLOORS % Trials.GEM_EVERY, 0, "the last floor pays Gems")
-- The first floor is not beyond a player who just unlocked the trials.
check(
	Tower.comparableStage(Trials.TOWER_STEP) <= Trials.UNLOCK_STAGE,
	"floor 1 is matched to a story stage past the unlock stage"
)

-- Floors and rewards ----------------------------------------------------------------------------------------
do
	local previous = 0
	local gems, edicts = 0, 0
	for index = 1, FLOORS do
		local floor = Trials.getFloor(index)
		local towerFloor = index * Trials.TOWER_STEP
		equal(floor.floor, index, `floor {index} index`)
		equal(floor.towerFloor, towerFloor, `floor {index} tower floor`)
		local enemy = Tower.floorEnemy(towerFloor)
		equal(floor.power, enemy.power, `floor {index} power`)
		equal(#floor.templates, #enemy.templates, `floor {index} squad size`)
		check(#floor.templates >= 1 and #floor.templates <= Battle.MAX_SQUAD, `floor {index} squad size is off`)
		check(floor.power > previous, `floor {index} is not stronger than floor {index - 1}`)
		previous = floor.power
		local paid = Tower.floorReward(towerFloor)
		local cap = Tower.storyReward(Tower.comparableStage(towerFloor))
		equal(floor.reward.coins, paid.coins, `floor {index} Coins`)
		equal(floor.reward.spiritIron, paid.spiritIron, `floor {index} Spirit Iron`)
		check(floor.reward.coins <= cap.coins, `floor {index} pays more Coins than its story stage`)
		check(floor.reward.spiritIron <= cap.spiritIron, `floor {index} pays more Spirit Iron than its story stage`)
		check(floor.reward.coins > 0, `floor {index} pays no Coins`)
		equal(floor.reward.gems, if index % Trials.GEM_EVERY == 0 then Trials.GEMS else 0, `floor {index} Gems`)
		equal(floor.reward.edicts, if index % Trials.EDICT_EVERY == 0 then 1 else 0, `floor {index} Edicts`)
		for _, amount in floor.reward do
			check(amount >= 0 and amount == math.floor(amount), `floor {index} pays a fraction`)
		end
		check(#Trials.formatReward(floor.reward) > 0, `floor {index} reward text`)
		gems += floor.reward.gems
		edicts += floor.reward.edicts
	end
	-- The whole feature's one-time premium budget, as the PR states it.
	equal(gems * #Trials.Trials, 640, "Gems across all four trials")
	equal(edicts * #Trials.Trials, 16, "Edicts across all four trials")
	for _, bad in { 0, -3, 0 / 0, "x" } :: { any } do
		equal(Trials.getFloor(bad).floor, 1, `getFloor {tostring(bad)}`)
	end
	equal(Trials.getFloor(FLOORS + 9).floor, FLOORS, "getFloor past the top")
	equal(Trials.getFloor(2.9).floor, 2, "getFloor fraction")
end

-- The rule: boostSquad --------------------------------------------------------------------------------------
do
	local function squad(): { any }
		return {
			{ faction = "jade", atk = 101, def = 51, maxHp = 1001, hp = 3 },
			{ faction = "azure", atk = 101, def = 51, maxHp = 1001, hp = 3 },
			{ faction = "blood", atk = 1, def = 0, maxHp = 1, hp = 1 },
		}
	end
	local units = squad()
	Battle.boostSquad(units, Trials.boost(Trials.getTrial("MountHua")))
	equal(units[1].atk, 101, "own sect atk")
	equal(units[1].def, 51, "own sect def")
	equal(units[1].maxHp, 1001, "own sect hp")
	equal(units[1].hp, 1001, "own sect starts at full life")
	equal(units[2].atk, math.floor(101 * Trials.OUTSIDER_SCALE), "outsider atk")
	equal(units[2].def, math.floor(51 * Trials.OUTSIDER_SCALE), "outsider def")
	equal(units[2].maxHp, math.floor(1001 * Trials.OUTSIDER_SCALE), "outsider hp")
	equal(units[2].hp, units[2].maxHp, "outsider starts at full life")
	equal(units[3].atk, 1, "a weak outsider keeps 1 atk")
	equal(units[3].maxHp, 1, "a weak outsider keeps 1 hp")
	equal(units[3].def, 0, "a weak outsider's def")
	-- Each trial favours exactly its own faction.
	for _, trial in Trials.Trials do
		local all = {}
		for _, other in Trials.Trials do
			table.insert(all, { faction = other.faction, atk = 200, def = 100, maxHp = 2000, hp = 2000 })
		end
		Battle.boostSquad(all, Trials.boost(trial))
		for index, other in Trials.Trials do
			local share = if other.id == trial.id then 1 else Trials.OUTSIDER_SCALE
			equal(all[index].atk, 200 * share, `{trial.id} trial, {other.id} hero atk`)
			equal(all[index].maxHp, 2000 * share, `{trial.id} trial, {other.id} hero hp`)
			equal(all[index].def, 100 * share, `{trial.id} trial, {other.id} hero def`)
		end
	end
	-- A boost without a faction (the Secret Realm's relics) treats every unit alike, as before.
	local plain = squad()
	Battle.boostSquad(plain, { atk = 1.5, hp = 2, def = 1.2 })
	for index = 1, 2 do
		equal(plain[index].atk, math.floor(101 * 1.5), `plain boost atk {index}`)
		equal(plain[index].def, math.floor(51 * 1.2), `plain boost def {index}`)
		equal(plain[index].maxHp, 2002, `plain boost hp {index}`)
	end
	-- A faction with no outsider share changes nothing.
	local same = squad()
	Battle.boostSquad(same, { atk = 1, hp = 1, def = 1, faction = "jade" })
	equal(same[2].atk, 101, "faction without outsider share")
	-- The arena hands the encounter's boost to boostSquad for that fight only.
	local arena = fs.readFile("src/ServerScriptService/AutoBattleService.server.luau")
	check(
		has(arena, "BattleConfig.boostSquad(allies, encounter.boost)"),
		"the arena does not apply an encounter's boost"
	)
end

-- Save: defaults, sanitize, rollover ------------------------------------------------------------------------
local function isDefault(save: any): boolean
	if save.dayId ~= 0 then
		return false
	end
	for _, trial in Trials.Trials do
		if save.cleared[trial.id] ~= 0 or save.wins[trial.id] ~= 0 then
			return false
		end
	end
	return true
end
do
	check(isDefault(Trials.defaultSave()), "defaultSave")
	check(Trials.defaultSave().cleared ~= Trials.defaultSave().cleared, "defaultSave shares a table")
	for _, bad in { 1, "x", true, {}, { cleared = 3 }, { cleared = {}, dayId = "x", wins = {} } } :: { any } do
		check(isDefault(Trials.sanitize(bad, NOW)), `sanitize of junk {tostring(bad)}`)
	end
	check(isDefault(Trials.sanitize(nil, NOW)), "sanitize nil")

	local good = Trials.sanitize(
		{
			cleared = { MountHua = 7, Wudang = 40, Tang = 2.9, Blood = 0 },
			dayId = TODAY,
			wins = { MountHua = 2, Wudang = 1 },
		},
		NOW
	)
	equal(good.cleared.MountHua, 7, "sanitize keeps floors")
	equal(good.cleared.Wudang, 40, "sanitize keeps the top floor")
	equal(good.cleared.Tang, 2, "sanitize floors a fraction")
	equal(good.cleared.Blood, 0, "sanitize keeps zero")
	equal(good.dayId, TODAY, "sanitize keeps the day")
	equal(good.wins.MountHua, 2, "sanitize keeps wins")
	equal(good.wins.Tang, 0, "sanitize fills missing wins")

	local wild = Trials.sanitize({
		cleared = { MountHua = 1e9, Wudang = -4, Tang = 0 / 0, Blood = "9", Shaolin = 12 },
		dayId = TODAY,
		wins = { MountHua = 99, Wudang = -1, Tang = math.huge, Blood = {} },
	}, NOW)
	equal(wild.cleared.MountHua, FLOORS, "sanitize clamps floors")
	equal(wild.cleared.Wudang, 0, "sanitize clamps negative floors")
	equal(wild.cleared.Tang, 0, "sanitize drops NaN floors")
	equal(wild.cleared.Blood, 0, "sanitize drops text floors")
	equal(wild.cleared.Shaolin, nil, "sanitize drops an unknown trial")
	equal(wild.wins.MountHua, WINS, "sanitize clamps wins")
	equal(wild.wins.Wudang, 0, "sanitize clamps negative wins")
	equal(wild.wins.Tang, 0, "sanitize drops infinite wins")
	equal(wild.wins.Blood, 0, "sanitize drops table wins")

	-- A day stamp from the future, or a broken one, loses the day's wins but never the floors.
	for _, dayId in { TODAY + 1, 0, -2, 1.5, 0 / 0, math.huge, Trials.MAX_DAY_ID + 1 } :: { any } do
		local save = Trials.sanitize({ cleared = { Tang = 9 }, dayId = dayId, wins = { Tang = 3 } }, NOW)
		equal(save.cleared.Tang, 9, `day {tostring(dayId)}: floors kept`)
		equal(save.dayId, 0, `day {tostring(dayId)}: stamp dropped`)
		equal(save.wins.Tang, 0, `day {tostring(dayId)}: wins dropped`)
	end

	-- Rollover.
	local save = Trials.sanitize({ cleared = { Tang = 9 }, dayId = TODAY - 1, wins = { Tang = 3 } }, NOW)
	equal(save.wins.Tang, 3, "yesterday's wins survive sanitize")
	equal(Trials.winsLeft(save, "Tang"), 0, "yesterday's wins before rollover")
	equal(Trials.rollover(save, NOW), true, "rollover on a new day")
	equal(save.dayId, TODAY, "rollover stamps today")
	equal(save.wins.Tang, 0, "rollover clears the wins")
	equal(save.cleared.Tang, 9, "rollover keeps the floors")
	equal(Trials.rollover(save, NOW + 100), false, "rollover on the same day")
	equal(Trials.winsLeft(save, "Tang"), WINS, "wins after rollover")

	-- Old profiles gain the key through the real migrate.
	clock = NOW
	local profile = Schema.createDefault()
	check(isDefault(profile.sectTrials), "a new profile's sectTrials")
	profile.sectTrials = nil
	check(isDefault(Schema.migrate(profile).sectTrials), "an old profile's sectTrials after migrate")
	profile.sectTrials = { cleared = { Blood = 5 }, dayId = TODAY, wins = { Blood = 1 } }
	local migrated = Schema.migrate(profile).sectTrials
	equal(migrated.cleared.Blood, 5, "migrate keeps floors")
	equal(migrated.wins.Blood, 1, "migrate keeps wins")
end

-- planAttempt, recordWin, openTrials ------------------------------------------------------------------------
do
	local save = Trials.defaultSave()
	Trials.rollover(save, NOW)
	local floor, refusal = Trials.planAttempt(save, "Tang", Trials.UNLOCK_STAGE - 1, nil, NOW)
	equal(floor, nil, "locked: no floor")
	equal(refusal, "locked", "locked refusal")
	for _, bad in { nil, "", "jade", 3, {} } :: { any } do
		local f, r = Trials.planAttempt(save, bad, 60, nil, NOW)
		equal(f, nil, `trial {tostring(bad)}: no floor`)
		equal(r, "trial", `trial {tostring(bad)} refusal`)
	end
	equal(Trials.planAttempt(save, "Tang", 60, nil, NOW), 1, "first floor")
	local f, r = Trials.planAttempt(save, "Tang", 60, NOW - 1, NOW)
	equal(f, nil, "cooldown: no floor")
	equal(r, "cooldown", "cooldown refusal")
	equal(Trials.planAttempt(save, "Tang", 60, NOW - Trials.ATTEMPT_COOLDOWN_SECONDS, NOW), 1, "after the cooldown")
	equal(Trials.cooldownRemaining(nil, NOW), 0, "no cooldown before any attempt")
	equal(Trials.cooldownRemaining(NOW, NOW), Trials.ATTEMPT_COOLDOWN_SECONDS, "full cooldown")
	equal(Trials.cooldownRemaining(NOW + 500, NOW), Trials.ATTEMPT_COOLDOWN_SECONDS, "a clock that went back")

	equal(Trials.recordWin(save, "Tang", 2), false, "a win on the wrong floor")
	equal(save.cleared.Tang, 0, "a refused win changes nothing")
	for win = 1, WINS do
		equal(Trials.recordWin(save, "Tang", win), true, `win {win}`)
	end
	equal(save.cleared.Tang, WINS, "floors after the day's wins")
	equal(Trials.winsLeft(save, "Tang"), 0, "no wins left")
	equal(Trials.recordWin(save, "Tang", WINS + 1), false, "a win past the daily limit")
	f, r = Trials.planAttempt(save, "Tang", 60, nil, NOW)
	equal(r, "spent", "spent refusal")
	equal(Trials.planAttempt(save, "Blood", 60, nil, NOW), 1, "another trial is not spent")
	equal(Trials.openTrials(save, 60), #Trials.Trials - 1, "open trials after one is spent")
	equal(Trials.openTrials(save, Trials.UNLOCK_STAGE - 1), 0, "open trials while locked")

	save.cleared.Wudang = FLOORS
	f, r = Trials.planAttempt(save, "Wudang", 60, nil, NOW)
	equal(f, nil, "conquered: no floor")
	equal(r, "done", "conquered refusal")
	equal(Trials.nextFloor(save, "Wudang"), nil, "nextFloor of a conquered trial")
	equal(Trials.openTrials(save, 60), #Trials.Trials - 2, "open trials after one is conquered")

	-- A whole trial takes FLOORS / DAILY_WINS days and never pays a floor twice.
	local climb = Trials.defaultSave()
	local days, won = 0, 0
	local time = NOW
	while Trials.nextFloor(climb, "MountHua") and days < 1000 do
		Trials.rollover(climb, time)
		while true do
			local nextFloor = Trials.planAttempt(climb, "MountHua", 60, nil, time)
			if not nextFloor then
				break
			end
			equal(nextFloor, won + 1, "the climb skips or repeats a floor")
			check(Trials.recordWin(climb, "MountHua", nextFloor), "a planned win is refused")
			won += 1
		end
		days += 1
		time += DAY
	end
	equal(won, FLOORS, "floors won over a whole climb")
	equal(days, math.ceil(FLOORS / WINS), "days a whole climb takes")
end

-- The server ------------------------------------------------------------------------------------------------
do
	local source = fs.readFile("src/ServerScriptService/SectTrial.server.luau")
	for _, banned in { "MarketplaceService", "GamePass", "DeveloperProduct", "ProcessReceipt", "Robux" } do
		check(not has(source, banned), `SectTrial.server.luau mentions {banned}`)
	end
	check(not has(source, "task.wait"), "SectTrial.server.luau has a timed loop")
	check(not has(source, "SetAttribute"), "SectTrial.server.luau writes an attribute")
	check(not has(source, "BattleHighestStage"), "SectTrial.server.luau reads arena progress")
	check(
		has(source, "STAGE_ATTRIBUTE = StorylineConfig.STAGE_ATTRIBUTE"),
		"SectTrial.server.luau does not read Storyline progress"
	)
	check(has(source, 'AnalyticsHook.record(player, "SectTrialFloor", index)'), "a won floor is not recorded")
	check(
		has(fs.readFile("src/ReplicatedStorage/Shared/AnalyticsFunnel.luau"), 'SectTrialFloor = "SectTrialFloor"'),
		"SectTrialFloor is not an analytics event"
	)

	clock, ticks = NOW, 100
	luau.load(source, {
		debugName = "SectTrial.server",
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
	check(folder ~= nil, "the server did not create the SectTrialRemotes folder")
	local action = folder and folder:FindFirstChild(Remotes.ACTION)
	local sync = folder and folder:FindFirstChild(Remotes.SYNC)
	check(action and action:IsA("RemoteEvent"), "SectTrialAction is not a RemoteEvent")
	check(sync and sync:IsA("RemoteEvent"), "SectTrialSync is not a RemoteEvent")
	check(type(sectionWriters.sectTrials) == "function", "the server did not register the `sectTrials` save section")

	local nextUser = 4242
	local function join(name: string, highest: number, trials: any): any
		local player = { Name = name, Parent = Players, highest = highest, UserId = nextUser }
		nextUser += 1
		function player.GetAttribute(self: any, attribute: string): any
			return if attribute == Storyline.STAGE_ATTRIBUTE then self.highest else nil
		end
		local profile = Schema.createDefault()
		profile.sectTrials = trials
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
		sectionWriters.sectTrials(player, profile)
		return profile.sectTrials
	end
	local function totalGranted(): number
		return granted.coins + granted.gems + granted.edicts + granted.spiritIron
	end
	local COOLDOWN = Trials.ATTEMPT_COOLDOWN_SECONDS
	local Actions = Remotes.Actions

	-- Load.
	local hero = join("hero", 60, nil)
	local snapshot = last(hero)
	check(snapshot ~= nil, "no sync after an old save loaded")
	equal(snapshot.dayId, TODAY, "old save on load: day")
	equal(snapshot.highestStage, 60, "old save on load: highest stage")
	equal(snapshot.resetsAt, Trials.getResetTime(NOW), "old save on load: reset time")
	equal(snapshot.fighting, false, "old save on load: fighting")
	equal(snapshot.cooldownEndsAt, 0, "old save on load: cooldown")
	for _, trial in Trials.Trials do
		equal(snapshot.cleared[trial.id], 0, `old save on load: {trial.id} floors`)
		equal(snapshot.wins[trial.id], 0, `old save on load: {trial.id} wins`)
	end
	local stale = join("stale", 60, { cleared = { Tang = 5 }, dayId = TODAY - 1, wins = { Tang = WINS } })
	equal(last(stale).cleared.Tang, 5, "yesterday's save on load: floors")
	equal(last(stale).wins.Tang, 0, "yesterday's save on load: wins")

	-- Locked under the unlock stage.
	local novice = join("novice", Trials.UNLOCK_STAGE - 1, nil)
	send(novice, Actions.Attempt, "Tang")
	local _, notice = last(novice)
	equal(notice and notice.ok, false, "locked attempt is refused")
	check(notice and has(notice.message, tostring(Trials.UNLOCK_STAGE)), "the locked message names the stage")
	equal(#fights, 0, "a locked attempt fought")
	equal(totalGranted(), 0, "a locked attempt paid")

	-- Junk actions and trial names do nothing harmful.
	for _, junk in { 1, true, {}, "sweep", "Attempt" } :: { any } do
		send(hero, junk, "Tang")
	end
	equal(#fights, 0, "a junk action fought")
	for _, junk in { 1, true, {}, "jade", "", "MOUNTHUA" } :: { any } do
		clock += COOLDOWN
		send(hero, Actions.Attempt, junk)
		_, notice = last(hero)
		equal(notice and notice.ok, false, `trial {tostring(junk)} is refused`)
	end
	send(hero, Actions.Attempt)
	equal(#fights, 0, "an unknown trial fought")
	equal(totalGranted(), 0, "an unknown trial paid")

	-- A win: the named trial's floor 1, under that trial's rule, paid once.
	clock += COOLDOWN
	local seenFighting = false
	duringFight = function()
		seenFighting = last(hero).fighting == true
		-- A second request while the fight runs is ignored.
		send(hero, Actions.Attempt, "Wudang")
	end
	send(hero, Actions.Attempt, "Tang")
	duringFight = nil
	equal(#fights, 1, "one fight for one attempt")
	equal(seenFighting, true, "the client is not told the fight began")
	local fought = fights[1] :: any
	equal(fought.player, hero, "the fight's player")
	equal(fought.stage, 1, "the fight's floor")
	equal(fought.name, "Tang Trial", "the fight's name")
	equal(#fought.enemies, #Trials.getFloor(1).templates, "the fight's squad size")
	for slot, unit in fought.enemies do
		equal(unit.side, "enemy", `enemy {slot} side`)
		equal(unit.uid, `e{slot}`, `enemy {slot} uid`)
		equal(unit.isBoss, false, `enemy {slot} boss flag`)
	end
	equal(fought.boost.faction, "crimson", "the fight's favoured faction")
	equal(fought.boost.outsider, Trials.OUTSIDER_SCALE, "the fight's outsider share")
	snapshot, notice = last(hero)
	equal(notice and notice.ok, true, "the win is announced")
	check(notice and has(notice.message, Trials.formatReward(Trials.getFloor(1).reward)), "the win names its reward")
	equal(snapshot.cleared.Tang, 1, "floors after a win")
	equal(snapshot.wins.Tang, 1, "wins after a win")
	equal(snapshot.cleared.Wudang, 0, "another trial after a win")
	equal(snapshot.fighting, false, "fighting after the fight")
	equal(snapshot.cooldownEndsAt, clock + COOLDOWN, "cooldown after a win")
	local first = Trials.getFloor(1).reward
	equal(granted.coins, first.coins, "Coins after floor 1")
	equal(granted.spiritIron, first.spiritIron, "Spirit Iron after floor 1")
	equal(granted.gems, first.gems, "Gems after floor 1")
	equal(granted.edicts, first.edicts, "Edicts after floor 1")

	-- The cooldown is shared by the four trials.
	send(hero, Actions.Attempt, "Blood")
	_, notice = last(hero)
	equal(notice and notice.ok, false, "an attempt inside the cooldown is refused")
	equal(#fights, 1, "an attempt inside the cooldown fought")

	-- A loss pays nothing and spends no win.
	clock += COOLDOWN
	nextOutcome = "defeat"
	local before = totalGranted()
	send(hero, Actions.Attempt, "Tang")
	snapshot, notice = last(hero)
	equal(#fights, 2, "the lost fight")
	equal((fights[2] :: any).stage, 2, "the lost fight's floor")
	equal(notice and notice.ok, false, "the loss is announced")
	equal(snapshot.cleared.Tang, 1, "floors after a loss")
	equal(snapshot.wins.Tang, 1, "wins after a loss")
	equal(totalGranted(), before, "a loss paid")
	clock += COOLDOWN
	nextOutcome = "timeout"
	send(hero, Actions.Attempt, "Tang")
	equal(last(hero).cleared.Tang, 1, "floors after a timeout")
	equal(totalGranted(), before, "a timeout paid")

	-- A fight that never happened spends neither the attempt nor the cooldown.
	clock += COOLDOWN
	nextOutcome = nil
	send(hero, Actions.Attempt, "Tang")
	snapshot, notice = last(hero)
	equal(notice and notice.ok, false, "a busy arena is announced")
	equal(snapshot.cleared.Tang, 1, "floors after a busy arena")
	equal(totalGranted(), before, "a busy arena paid")
	nextOutcome = "victory"
	send(hero, Actions.Attempt, "Tang")
	equal(last(hero).cleared.Tang, 2, "a busy arena spent the cooldown")

	-- The daily limit: DAILY_WINS wins per trial, each trial on its own count.
	for win = 3, WINS do
		clock += COOLDOWN
		send(hero, Actions.Attempt, "Tang")
		equal(last(hero).cleared.Tang, win, `win {win} of the day`)
	end
	equal(last(hero).wins.Tang, WINS, "wins at the daily limit")
	clock += COOLDOWN
	local fightsBefore = #fights
	before = totalGranted()
	send(hero, Actions.Attempt, "Tang")
	snapshot, notice = last(hero)
	equal(notice and notice.ok, false, "an attempt past the daily limit is refused")
	equal(#fights, fightsBefore, "an attempt past the daily limit fought")
	equal(totalGranted(), before, "an attempt past the daily limit paid")
	send(hero, Actions.Attempt, "MountHua")
	equal(last(hero).cleared.MountHua, 1, "another trial is still open")
	equal((fights[#fights] :: any).boost.faction, "jade", "the other trial's favoured faction")
	equal((fights[#fights] :: any).name, "Mount Hua Trial", "the other trial's name")

	-- What is saved.
	local stored = saved(hero)
	equal(stored.cleared.Tang, WINS, "saved floors")
	equal(stored.wins.Tang, WINS, "saved wins")
	equal(stored.dayId, TODAY, "saved day")
	equal(stored.cleared.MountHua, 1, "saved floors of the other trial")

	-- The next day the wins are back and the floors stay.
	clock = Trials.getResetTime(clock) + 5
	send(hero, Actions.Refresh)
	snapshot = last(hero)
	equal(snapshot.dayId, TODAY + 1, "the day after: day")
	equal(snapshot.wins.Tang, 0, "the day after: wins")
	equal(snapshot.cleared.Tang, WINS, "the day after: floors")
	clock += COOLDOWN
	send(hero, Actions.Attempt, "Tang")
	equal(last(hero).cleared.Tang, WINS + 1, "the day after: a new win")
	equal((fights[#fights] :: any).stage, WINS + 1, "the day after: the floor fought")

	-- A fight that ends after midnight counts for the new day.
	local owl =
		join("owl", 60, { cleared = { Blood = 4 }, dayId = Trials.getDayId(clock), wins = { Blood = WINS - 1 } })
	local midnight = Trials.getResetTime(clock)
	clock = midnight - 2
	duringFight = function()
		clock = midnight + 3
	end
	send(owl, Actions.Attempt, "Blood")
	duringFight = nil
	snapshot = last(owl)
	equal(snapshot.cleared.Blood, 5, "a win across midnight: floors")
	equal(snapshot.dayId, Trials.getDayId(midnight), "a win across midnight: day")
	equal(snapshot.wins.Blood, 1, "a win across midnight: wins")

	-- Gems and Edicts on the stated floors; the top floor ends the trial.
	local elder = join("elder", 125, { cleared = { Wudang = FLOORS - 1 }, dayId = 0, wins = {} })
	local gemsBefore, edictsBefore = granted.gems, granted.edicts
	clock += COOLDOWN
	send(elder, Actions.Attempt, "Wudang")
	equal(last(elder).cleared.Wudang, FLOORS, "the top floor")
	equal(granted.gems - gemsBefore, Trials.GEMS, "Gems for the top floor")
	equal(granted.edicts - edictsBefore, 1, "Edict for the top floor")
	clock += COOLDOWN
	fightsBefore = #fights
	send(elder, Actions.Attempt, "Wudang")
	_, notice = last(elder)
	equal(notice and notice.ok, false, "a conquered trial is refused")
	equal(#fights, fightsBefore, "a conquered trial fought")

	-- Leaving mid-fight: nothing is paid to, or written for, a player who is gone.
	local ghost = join("ghost", 60, nil)
	before = totalGranted()
	local sentBefore = #sync.sent
	duringFight = function()
		sentBefore = #sync.sent
		Players.PlayerRemoving.fire(ghost)
	end
	clock += COOLDOWN
	send(ghost, Actions.Attempt, "Tang")
	duringFight = nil
	equal(totalGranted(), before, "a player who left was paid")
	equal(#sync.sent, sentBefore, "a player who left was synced")
	check(table.find(released, "sectTrials") ~= nil, "the save section is not released on leaving")
	send(ghost, Actions.Refresh)
	equal(#sync.sent, sentBefore, "a player who left can still act")

	-- The rate limit: two actions in the same instant run once.
	local quick = join("quick", 60, nil)
	clock += COOLDOWN
	fightsBefore = #fights
	ticks += 1
	action.OnServerEvent.fire(quick, Actions.Attempt, "Tang")
	action.OnServerEvent.fire(quick, Actions.Attempt, "Blood")
	equal(#fights, fightsBefore + 1, "two actions in one instant")
end

-- The panel and its wiring ----------------------------------------------------------------------------------
do
	local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/SectTrialUI.client.luau")
	check(has(ui, "actionRemote:FireServer(Actions.Attempt, trial.id)"), "the panel does not name the trial it fights")
	check(not has(ui, "recordWin"), "the panel decides a win")
	check(has(ui, "PhoneSheet.attach"), "the panel has no phone sheet")
	check(has(ui, 'InfoTip.attachBeside(closeButton, "SectTrials")'), "the panel has no help tip")
	equal(Remotes.PANEL_NAME, "SectTrials", "panel name")
	local tower = fs.readFile("src/StarterPlayer/StarterPlayerScripts/TowerUI.client.luau")
	check(has(tower, 'PanelRouter.opener(trialButton, "SectTrials")'), "the Tower board does not open the panel")
	local info = fs.readFile("src/ReplicatedStorage/Shared/InfoContent.luau")
	check(has(info, 'define("SectTrials"'), "no help entry")
	local agenda = load(ReplicatedStorage.Shared.AgendaConfig)
	local line = agenda.unlockNotice(Trials.UNLOCK_STAGE)
	check(line ~= nil and has(line, "Sect Trials"), "clearing the unlock stage does not announce the trials")
end

print(`secttrials: {#Trials.Trials} trials of {FLOORS} floors, {WINS} wins a day each, {checks} checks`)
if #failures > 0 then
	for index = 1, math.min(#failures, 40) do
		print(`  FAIL {failures[index]}`)
	end
	process.exit(1)
end
print("secttrials: OK")
