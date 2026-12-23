--[[
	Headless test of 論劍 Duels (run with Lune from the repo root):

	  lune run tools/verify/duels.luau

	Loads the real modules from source and runs the real src/ServerScriptService/Duels.server.luau against
	fake services: a fake clock, a fake arena bridge and fake data stores that can be made to fail. Checks:

	  * config: day id and reset, tiers, the power band, shadows, the rival window, team sanitizing;
	  * save: defaults, sanitize, daily and weekly rollover, old profiles through ProfileSchema.migrate;
	  * the server: locked under UNLOCK_STAGE; with empty or failing stores the rivals are three shadows of
	    the player's own team; the player's defense and power are published, throttled; real rivals inside
	    the power band are offered and their stored team is what the arena fights; the player is never their
	    own rival; a win pays the tier's points and Gems once and reports the week's points to Rankings; a
	    loss spends the attempt and pays nothing; the daily limit and both cooldowns are the server's; a
	    slot the client makes up is ignored; a defender's stored data is never written by a duel.

	The panel and the live remotes are covered by smoke.luau.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local serde = require("@lune/serde")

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
local gemsRefused = false
local duringFight: (() -> ())? = nil
do
	local arena = child("Folder", "ArenaBattleBridge", ServerStorage)
	local run = child("BindableFunction", "RunStoryline", arena)
	run.OnInvoke = function(player: any, stage: any, name: any, enemies: any): (any, number)
		table.insert(fights, { player = player, stage = stage, name = name, enemies = enemies })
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
		if gemsRefused then
			return false
		end
		granted.gems += amount
		return true
	end
	local summoning = child("Folder", "SummoningBridge", ServerStorage)
	child("BindableEvent", "GrantEdicts", summoning).Event:Connect(function(_, amount: number)
		granted.edicts += amount
	end)
end

local services = {
	ReplicatedStorage = ReplicatedStorage,
	ServerStorage = ServerStorage,
	Players = Players,
	HttpService = {
		JSONDecode = function(_, source: string)
			return serde.decode("json", source)
		end,
	},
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

local reports: { any } = {}
local warnings: { string } = {}
-- Stand-ins for the server modules the Duels script calls into; everything else is the real source.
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
	["src/ServerScriptService/Leaderboards/LeaderboardScores.luau"] = {
		report = function(player: any, boardId: string, score: number)
			table.insert(reports, { player = player, board = boardId, score = score })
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

local Duel = load(ReplicatedStorage.Shared.DuelConfig)
local Remotes = load(ReplicatedStorage.Shared.DuelRemotes)
local Tower = load(ReplicatedStorage.Shared.TowerConfig)
local Storyline = load(ReplicatedStorage.Shared.StorylineConfig)
local Battle = load(ReplicatedStorage.BattleConfig)
local Leaderboards = load(ReplicatedStorage.Shared.LeaderboardConfig)
local Schema = load(ServerScriptService.Persistence.ProfileSchema)
local ProgressionStores = load(ServerScriptService.Persistence.ProgressionStores)

local DAY = 86400
-- Wednesday 2026-12-09 12:00:00 UTC.
local NOW = 1796817600
local TODAY = Duel.getDayId(NOW)
local WEEK = Tower.getWeekId(NOW)
local RIVALS = Duel.RIVAL_COUNT

-- Fake data stores -------------------------------------------------------------------------------------------
local stores: { [string]: { [string]: any } } = {}
local storeCalls = { set = 0, get = 0, sorted = 0, update = 0 }
local storesFail = false
local lastSorted: any = nil
local function storeData(name: string): { [string]: any }
	stores[name] = stores[name] or {}
	return stores[name]
end
local openedStores: { [string]: boolean } = {}
local function fakeStore(name: string, ordered: boolean): any
	openedStores[name] = true
	local data = storeData(name)
	local store = {}
	function store.SetAsync(_, key: string, value: any)
		if storesFail then
			error("store down")
		end
		storeCalls.set += 1
		data[key] = value
	end
	function store.UpdateAsync(_, key: string, transform: (any) -> any): any
		if storesFail then
			error("store down")
		end
		storeCalls.update += 1
		data[key] = transform(data[key])
		return data[key]
	end
	function store.GetAsync(_, key: string): any
		if storesFail then
			error("store down")
		end
		storeCalls.get += 1
		return data[key]
	end
	if ordered then
		function store.GetSortedAsync(_, ascending: boolean, size: number, low: number?, high: number?): any
			if storesFail then
				error("store down")
			end
			storeCalls.sorted += 1
			lastSorted = { ascending = ascending, size = size, low = low, high = high }
			local items = {}
			for key, value in data do
				if (not low or value >= low) and (not high or value <= high) then
					table.insert(items, { key = key, value = value })
				end
			end
			table.sort(items, function(a: any, b: any): boolean
				if a.value ~= b.value then
					return if ascending then a.value < b.value else a.value > b.value
				end
				return a.key < b.key
			end)
			local page = {}
			for index = 1, math.min(size, #items) do
				page[index] = items[index]
			end
			return {
				GetCurrentPage = function(): { any }
					return page
				end,
			}
		end
	end
	return store
end
services.DataStoreService = {
	GetDataStore = function(_, name: string): any
		return fakeStore(name, false)
	end,
	GetOrderedDataStore = function(_, name: string): any
		return fakeStore(name, true)
	end,
}

-- Day id and constants --------------------------------------------------------------------------------------
equal(Duel.getDayId(0), 0, "day id at the epoch")
equal(Duel.getDayId(DAY - 1), 0, "day id one second before the first reset")
equal(Duel.getDayId(DAY), 1, "day id at the first reset")
equal(TODAY, NOW // DAY, "day id now")
equal(Duel.getResetTime(NOW), (TODAY + 1) * DAY, "reset time")
equal(os.date("!%H:%M:%S", Duel.getResetTime(NOW)), "00:00:00", "the reset is at midnight UTC")
for _, list in { "TIER_POINTS", "TIER_GEMS", "TIER_NAMES", "SHADOW_SCALE", "SHADOW_NAMES" } do
	equal(#Duel[list], 3, `{list} length`)
end
equal(#Duel.SHADOW_SCALE, RIVALS, "one shadow per rival place")
for tier = 2, 3 do
	check(Duel.TIER_POINTS[tier] > Duel.TIER_POINTS[tier - 1], `tier {tier}: points do not rise`)
	check(Duel.TIER_GEMS[tier] > Duel.TIER_GEMS[tier - 1], `tier {tier}: Gems do not rise`)
end
check(Duel.BAND_LOW < 1 and Duel.BAND_HIGH > 1, "the power band does not include the challenger")
check(Duel.DAILY_ATTEMPTS * Duel.TIER_GEMS[3] <= 100, "a day of duels pays over 100 Gems")
equal(Duel.isUnlocked(Duel.UNLOCK_STAGE - 1), false, "unlocked one stage early")
equal(Duel.isUnlocked(Duel.UNLOCK_STAGE), true, "locked at the unlock stage")
for _, odd in { 0 / 0, "50", {}, false } :: { any } do
	equal(Duel.isUnlocked(odd), false, `isUnlocked({tostring(odd)})`)
end
do
	local board = Leaderboards.get(Duel.BOARD_ID)
	check(board ~= nil, "no Rankings board for Duels")
	equal(board and board.weekly, true, "the Duels board is not weekly")
	equal(board and board.store, "RankDuelV1", "the Duels board's store")
	equal(Leaderboards.Boards[4].id, Duel.BOARD_ID, "the Duels board moved")
	equal(Leaderboards.Boards[1].store, "RankStageV1", "an existing board's store changed")
	equal(Leaderboards.Boards[2].store, "RankTowerV1", "an existing board's store changed")
	equal(Leaderboards.Boards[3].store, "RankRebirthV1", "an existing board's store changed")
end
equal(Duel.POWER_STORE, "DuelPowerV1", "POWER_STORE")
equal(Duel.DEFENSE_STORE, "DuelDefenseV1", "DEFENSE_STORE")

-- Tiers, band, window ---------------------------------------------------------------------------------------
equal(Duel.tier(1000, 800), 1, "tier of a weaker rival")
equal(Duel.tier(1000, 949), 1, "tier just under even")
equal(Duel.tier(1000, 950), 2, "tier at the low edge of even")
equal(Duel.tier(1000, 1000), 2, "tier of an equal rival")
equal(Duel.tier(1000, 1050), 2, "tier at the high edge of even")
equal(Duel.tier(1000, 1051), 3, "tier just over even")
equal(Duel.tier(0, 500), 2, "tier with no own power")
do
	local low, high = Duel.band(1000)
	equal(low, 800, "band low")
	equal(high, 1200, "band high")
	low, high = Duel.band(0)
	check(low == 0 and high == 0, "band of zero power")
end
do
	local keys = { "1", "2", "3", "4", "5", "6", "7" }
	local first = Duel.pickRivals(keys, "3", 0, 3)
	equal(table.concat(first, ","), "1,2,4", "window 0 skips self")
	equal(table.concat(Duel.pickRivals(keys, "3", 1, 3), ","), "5,6,7", "window 1")
	equal(table.concat(Duel.pickRivals(keys, "3", 2, 3), ","), "1,2,4", "window 2 wraps")
	equal(#Duel.pickRivals({ "3" }, "3", 0, 3), 0, "only self in the list")
	equal(#Duel.pickRivals({}, "3", 5, 3), 0, "an empty list")
	equal(table.concat(Duel.pickRivals({ "9", "3", "8" }, "3", 4, 3), ","), "9,8", "fewer candidates than places")
	equal(table.concat(Duel.pickRivals({ "9", "9", "8" }, "3", 0, 3), ","), "9,8", "a repeated key")
	for roll = 0, 20 do
		local picked = Duel.pickRivals(keys, "3", roll, 3)
		equal(#picked, 3, `window {roll}: size`)
		check(not table.find(picked, "3"), `window {roll} offers the challenger`)
		check(picked[1] ~= picked[2] and picked[2] ~= picked[3] and picked[1] ~= picked[3], `window {roll} repeats`)
	end
end

-- Teams -----------------------------------------------------------------------------------------------------
do
	local good = {
		id = "lin_mei",
		name = "Lin Mei",
		faction = "Wudang",
		weapon = "sword",
		role = "striker",
		hp = 900,
		atk = 120,
		def = 30,
		spd = 110,
	}
	local template = Duel.sanitizeTemplate(good)
	check(template ~= nil, "a valid template")
	for key, value in good do
		equal(template[key], value, `template {key}`)
	end
	for _, bad in
		{
			5,
			"x",
			{},
			{ name = "A", hp = 0, atk = 5 },
			{ name = "A", hp = 5, atk = -1 },
			{ name = "A", hp = 0 / 0, atk = 5 },
			{ name = "A", hp = math.huge, atk = 5 },
			{ name = "A", hp = Battle.MAX_TEMPLATE_STAT, atk = 5 },
			{ name = "", hp = 5, atk = 5 },
			{ name = 7, hp = 5, atk = 5 },
			{ hp = 5, atk = 5 },
		} :: { any }
	do
		equal(Duel.sanitizeTemplate(bad), nil, "a malformed template")
	end
	local loose = Duel.sanitizeTemplate({
		name = string.rep("n", 80),
		hp = 10,
		atk = 2,
		weapon = "laser",
		role = "boss",
		def = "x",
	})
	equal(#loose.name, Duel.MAX_NAME_LENGTH, "a long fighter name")
	equal(loose.weapon, "sword", "an unknown weapon")
	equal(loose.role, "striker", "an unknown role (a stored team cannot field a boss)")
	equal(loose.def, 0, "a malformed def")
	equal(loose.spd, 100, "a missing spd")

	local many = {}
	for index = 1, 12 do
		many[index] = if index == 2 then "junk" else good
	end
	equal(#Duel.sanitizeLineup(many), Battle.MAX_SQUAD, "a lineup over the squad size")
	equal(#Duel.sanitizeLineup("x"), 0, "a lineup that is not a table")
	equal(Duel.sanitizeLevel(0 / 0), 1, "a NaN level")
	equal(Duel.sanitizeLevel(1e12), Duel.MAX_LEVEL, "a huge level")
	equal(Duel.sanitizeLevel(12.7), 12, "a fractional level")

	equal(Duel.sanitizeDefense(nil), nil, "a missing defense")
	local legacy = { name = "A", level = 3, lineup = { good } }
	check(Duel.sanitizeDefense(legacy) ~= nil, "legacy defense data is still parseable")
	equal(Duel.sanitizePublishedDefense(legacy), nil, "untagged gear-era stats cannot enter the arena")
	equal(
		Duel.sanitizePublishedDefense({
			name = legacy.name,
			level = legacy.level,
			lineup = legacy.lineup,
			statsVersion = Duel.DEFENSE_STATS_VERSION - 1,
		}),
		nil,
		"an older generation cannot enter the arena"
	)
	check(Duel.sanitizePublishedDefense({
		name = legacy.name,
		level = legacy.level,
		lineup = legacy.lineup,
		statsVersion = Duel.DEFENSE_STATS_VERSION,
	}) ~= nil, "current stats can enter the arena")
	equal(Duel.sanitizeDefense({ name = "A", level = 3, lineup = {} }), nil, "a defense with no fighters")
	equal(Duel.sanitizeDefense({ level = 3, lineup = { good } }), nil, "a defense with no name")
	local defense =
		Duel.sanitizeDefense({ name = string.rep("p", 60), level = 7.9, lineup = { good, "junk", good }, extra = 1 })
	equal(#defense.name, Duel.MAX_NAME_LENGTH, "a long defender name")
	equal(defense.level, 7, "defense level")
	equal(#defense.lineup, 2, "defense fighters")

	local units = Duel.buildUnits(defense)
	equal(#units, 2, "units built")
	local power = 0
	for slot, unit in units do
		equal(unit.side, "enemy", "unit side")
		equal(unit.uid, `e{slot}`, "unit uid")
		check(unit.isBoss ~= true, "a stored team fields a boss")
		power += Battle.unitPower(unit)
	end
	equal(Duel.power(defense), math.floor(power), "power")

	local levelOne = table.clone(defense)
	local levelFifty = table.clone(defense)
	levelOne.level, levelFifty.level = 1, 50
	equal(Duel.power(levelFifty), Duel.power(levelOne), "a legacy level adds no defense power")
	local baseUnits, legacyUnits = Duel.buildUnits(levelOne), Duel.buildUnits(levelFifty)
	equal(#legacyUnits, #baseUnits, "legacy defense size")
	for slot, unit in baseUnits do
		for key, value in unit do
			equal(legacyUnits[slot][key], value, `legacy defense fighter {slot}: {key}`)
		end
	end

	for index = 1, RIVALS do
		local shadow = Duel.shadow(defense, index)
		equal(shadow.name, Duel.SHADOW_NAMES[index], `shadow {index}: name`)
		equal(shadow.level, defense.level, `shadow {index}: level`)
		equal(shadow.lineup[1].hp, math.floor(good.hp * Duel.SHADOW_SCALE[index]), `shadow {index}: hp`)
		equal(shadow.lineup[1].atk, math.floor(good.atk * Duel.SHADOW_SCALE[index]), `shadow {index}: atk`)
		equal(shadow.lineup[1].def, good.def, `shadow {index}: def`)
		local low, high = Duel.band(Duel.power(defense))
		check(Duel.power(shadow) >= low and Duel.power(shadow) <= high, `shadow {index} is outside the band`)
	end
	equal(defense.lineup[1].hp, good.hp, "a shadow changed the team it copies")
	equal(Duel.tier(Duel.power(defense), Duel.power(Duel.shadow(defense, 1))), 1, "shadow 1 tier")
	equal(Duel.tier(Duel.power(defense), Duel.power(Duel.shadow(defense, 2))), 2, "shadow 2 tier")
	equal(Duel.tier(Duel.power(defense), Duel.power(Duel.shadow(defense, 3))), 3, "shadow 3 tier")
end

do
	equal(Battle.levelMultiplier(50), 1, "legacy squad multiplier")
	local baseUnits = Battle.buildSquad(Battle.StarterSquad, 1)
	local legacyUnits = Battle.buildSquad(Battle.StarterSquad, 50)
	equal(#legacyUnits, #baseUnits, "legacy squad size")
	for slot, unit in baseUnits do
		for _, stat in { "hp", "atk", "def", "spd" } do
			equal(legacyUnits[slot][stat], unit[stat], `fighter {slot}: retired level leaves {stat} unchanged`)
		end
	end
end

-- Save ------------------------------------------------------------------------------------------------------
local function isDefault(save: any): boolean
	return save.dayId == 0 and save.attempts == 0 and save.weekId == 0 and save.points == 0
end
do
	check(isDefault(Duel.defaultSave()), "defaultSave")
	for _, bad in { false, "x", 5, {}, { dayId = "a", attempts = 1, weekId = {}, points = 1 } } :: { any } do
		check(isDefault(Duel.sanitize(bad, NOW)), "a malformed save is not the defaults")
	end
	local good = Duel.sanitize({ dayId = TODAY, attempts = 3, weekId = WEEK, points = 45 }, NOW)
	check(good.dayId == TODAY and good.attempts == 3 and good.weekId == WEEK and good.points == 45, "a valid save")
	equal(Duel.sanitize({ dayId = TODAY, attempts = 99 }, NOW).attempts, Duel.DAILY_ATTEMPTS, "attempts clamp high")
	equal(Duel.sanitize({ dayId = TODAY, attempts = -4 }, NOW).attempts, 0, "attempts clamp low")
	equal(Duel.sanitize({ dayId = TODAY + 1, attempts = 2 }, NOW).attempts, 0, "a day in the future")
	equal(Duel.sanitize({ dayId = TODAY + 0.5, attempts = 2 }, NOW).attempts, 0, "a fractional day")
	equal(Duel.sanitize({ weekId = WEEK + 1, points = 50 }, NOW).points, 0, "a week in the future")
	equal(Duel.sanitize({ weekId = WEEK, points = math.huge }, NOW).points, 0, "infinite points")
	equal(Duel.sanitize({ weekId = WEEK, points = 1e12 }, NOW).points, Duel.MAX_POINTS, "points clamp high")
	equal(Duel.sanitize({ weekId = WEEK, points = -5 }, NOW).points, 0, "points clamp low")
	-- The halves are independent.
	local half = Duel.sanitize({ dayId = "x", attempts = 2, weekId = WEEK, points = 30 }, NOW)
	check(half.dayId == 0 and half.attempts == 0 and half.points == 30, "a bad day half drops the points")

	local save = { dayId = TODAY, attempts = 4, weekId = WEEK, points = 60 }
	equal(Duel.rollover(save, NOW), false, "rollover on the same day")
	equal(Duel.rollover(save, Duel.getResetTime(NOW)), true, "rollover at midnight")
	check(save.attempts == 0 and save.dayId == TODAY + 1, "a new day did not give the attempts back")
	equal(save.points, 60, "a new day in the same week zeroed the points")
	equal(Duel.rollover(save, Tower.getResetTime(NOW)), true, "rollover at the weekly reset")
	check(save.points == 0 and save.weekId == WEEK + 1, "a new week did not zero the points")

	-- 段位 Ranks.
	local ranks = Duel.RANKS
	check(#ranks >= 3, "at least three ranks")
	check(ranks[1].points == 0 and ranks[1].gems == 0, "rank 1 is where the week starts and pays nothing")
	local weekGems = 0
	for index = 2, #ranks do
		check(ranks[index].points > ranks[index - 1].points, `rank {index}: points do not rise`)
		check(ranks[index].gems > ranks[index - 1].gems, `rank {index}: Gems do not rise`)
		check(ranks[index].name ~= "" and #ranks[index].name <= 14, `rank {index}: name`)
		equal(Duel.rank(ranks[index].points - 1), index - 1, `one point under rank {index}`)
		equal(Duel.rank(ranks[index].points), index, `the points of rank {index}`)
		weekGems += ranks[index].gems
	end
	check(
		ranks[#ranks].points <= Duel.DAILY_ATTEMPTS * 7 * Duel.TIER_POINTS[2],
		"the highest rank must be within a week of even wins"
	)
	equal(Duel.rankGems(1, #ranks), weekGems, "Gems for every rank")
	equal(Duel.rankGems(1, 1), 0, "Gems for no new rank")
	equal(Duel.rankGems(2, 3), ranks[3].gems, "Gems for one rank")
	equal(Duel.rankGems(1, 99), weekGems, "Gems past the last rank")
	for _, junk in { -5, 0 / 0, "x", false } :: { any } do
		equal(Duel.rank(junk), 1, `rank of {tostring(junk)}`)
	end
	equal(Duel.rank(math.huge), 1, "rank of infinite points")
	equal(Duel.rank(1e9), #ranks, "rank of the most points")
	equal(Duel.nextRank(0), ranks[2], "the rank after the first")
	equal(Duel.nextRank(ranks[#ranks].points), nil, "the rank after the last")
	equal(Duel.describeRank(0), `{ranks[1].name} · {ranks[2].name} at {ranks[2].points}`, "describeRank at 0")
	equal(Duel.describeRank(1e9), ranks[#ranks].name, "describeRank at the top")
	equal(Duel.defaultSave().rank, 1, "the default rank")
	-- 心魔
	equal(Duel.defaultSave().demonDay, 0, "the default demon day")
	equal(Duel.sanitize({ dayId = TODAY, attempts = 0 }, NOW).demonDay, 0, "a save from before the demon")
	equal(Duel.sanitize({ demonDay = TODAY }, NOW).demonDay, TODAY, "a demon beaten today")
	equal(Duel.sanitize({ demonDay = TODAY - 3 }, NOW).demonDay, TODAY - 3, "a demon beaten days ago")
	for _, junk in { TODAY + 1, 0, -1, 1.5, 0 / 0, math.huge, "x", {} } :: { any } do
		equal(Duel.sanitize({ demonDay = junk }, NOW).demonDay, 0, `demon day {tostring(junk)}`)
	end
	check(Duel.demonReady(Duel.defaultSave(), NOW), "the demon on a new save")
	check(not Duel.demonReady(Duel.sanitize({ demonDay = TODAY }, NOW), NOW), "the demon beaten today")
	check(Duel.demonReady(Duel.sanitize({ demonDay = TODAY }, NOW), Duel.getResetTime(NOW)), "the demon tomorrow")
	check(Duel.DEMON_GEMS > 0 and Duel.DEMON_GEMS % 1 == 0, "the demon's Gems")
	check(#Duel.DEMON_NAME > 0 and #Duel.DEMON_NAME <= Duel.MAX_NAME_LENGTH, "the demon's name")
	equal(Duel.sanitize({ weekId = WEEK, points = ranks[3].points }, NOW).rank, 1, "a save from before ranks")
	equal(Duel.sanitize({ weekId = WEEK, points = ranks[3].points, rank = 3 }, NOW).rank, 3, "a paid rank")
	equal(Duel.sanitize({ weekId = WEEK, points = ranks[2].points, rank = 5 }, NOW).rank, 2, "a rank never earned")
	equal(Duel.sanitize({ weekId = WEEK, points = 500, rank = -3 }, NOW).rank, 1, "a rank under the first")
	equal(Duel.sanitize({ weekId = WEEK, points = 500, rank = 0 / 0 }, NOW).rank, 1, "a rank that is no number")
	equal(Duel.sanitize({ weekId = WEEK + 1, points = 500, rank = 4 }, NOW).rank, 1, "a rank from a future week")
	local ranked = { dayId = TODAY, attempts = 0, weekId = WEEK, points = 200, holds = 0, holdAt = 0, rank = 3 }
	Duel.rollover(ranked, Duel.getResetTime(NOW))
	equal(ranked.rank, if Tower.getWeekId(Duel.getResetTime(NOW)) == WEEK then 3 else 1, "the rank over midnight")
	Duel.rollover(ranked, Tower.getResetTime(NOW))
	equal(ranked.rank, 1, "the rank after the weekly reset")

	local plan = { dayId = TODAY, attempts = 0, weekId = WEEK, points = 0 }
	equal(Duel.planAttempt(plan, Duel.UNLOCK_STAGE - 1, nil, NOW), "locked", "an attempt under the unlock stage")
	equal(Duel.planAttempt(plan, 50, nil, NOW), nil, "the first attempt")
	equal(Duel.planAttempt(plan, 50, NOW - 1, NOW), "cooldown", "an attempt inside the cooldown")
	equal(Duel.planAttempt(plan, 50, NOW - Duel.ATTEMPT_COOLDOWN_SECONDS, NOW), nil, "an attempt as the cooldown ends")
	plan.attempts = Duel.DAILY_ATTEMPTS
	equal(Duel.planAttempt(plan, 50, nil, NOW), "spent", "an attempt past the daily limit")
	equal(Duel.attemptsLeft(plan), 0, "attemptsLeft at the limit")

	clock = NOW
	local default = Schema.createDefault()
	check(isDefault(default.duels), "createDefault has no default duels")
	local old = Schema.createDefault()
	old.duels = nil
	local migrated = Schema.migrate(old)
	check(migrated.duels ~= nil and isDefault(migrated.duels), "a profile with no duels key")
	equal(migrated.version, default.version, "the profile version changed")
	local kept = Schema.createDefault()
	kept.duels = { dayId = TODAY, attempts = 2, weekId = WEEK, points = 35 }
	equal(Schema.migrate(kept).duels.points, 35, "a valid duels key is not kept")
end

do
	local StageConfig = load(ReplicatedStorage.StageConfig)
	for label, legacy in
		{
			valid = { squadLevel = 42, squadXp = 999 },
			extreme = { squadLevel = 1e30, squadXp = math.huge },
			malformed = { squadLevel = "42", squadXp = {} },
			missing = {},
		}
	do
		local bank = { seconds = 512, coins = 300.5, xp = 49.25, ironCaches = 2 }
		local saved = table.clone(legacy)
		saved.highestCleared = 17
		saved.idleMark = NOW - 900
		saved.bank = bank
		saved.swiftDay = TODAY - 1
		saved.fateDay = TODAY - 2
		local profile, writable = Schema.migrate({ version = Schema.createDefault().version, stages = saved })
		equal(writable, true, `{label} profile is writable`)
		for path, stages in { sanitize = StageConfig.sanitize(saved), migrate = profile.stages } do
			for _, key in { "highestCleared", "idleMark", "swiftDay", "fateDay" } do
				equal(stages[key], saved[key], `{label} {path} keeps {key}`)
			end
			for key, value in bank do
				equal(stages.bank[key], value, `{label} {path} keeps bank.{key}`)
			end
			if label == "valid" then
				equal(stages.squadLevel, saved.squadLevel, `{path} archives the former level`)
				equal(stages.squadXp, saved.squadXp, `{path} archives the former XP`)
			end
		end
	end
end

-- The real server script ------------------------------------------------------------------------------------
do
	local source = fs.readFile("src/ServerScriptService/Duels.server.luau")
	for _, banned in { "MarketplaceService", "GamePass", "DeveloperProduct", "ProcessReceipt", "Robux" } do
		check(string.find(source, banned, 1, true) == nil, `Duels.server.luau mentions {banned}`)
	end
	check(string.find(source, "while true", 1, true) == nil, "Duels.server.luau has a loop")
	check(string.find(source, "UpdateAsync", 1, true) == nil, "Duels.server.luau updates a store in place")
	do
		-- The one write made for a defender is the challenge log's, and only to its own store.
		local logSource = fs.readFile("src/ServerScriptService/DuelLog.luau")
		local _, storesNamed = string.gsub(logSource, "GetDataStore%(", "")
		local _, logStores = string.gsub(logSource, "GetDataStore%(LOG_STORE%)", "")
		equal(storesNamed, logStores, "DuelLog opens a store other than the log's")
		check(
			string.find(logSource, "ProgressionStores.current(DuelConfig.LOG_STORE)", 1, true) ~= nil,
			"DuelLog must use the active release namespace"
		)
		check(storesNamed == 2, "DuelLog store calls")
		check(string.find(logSource, "SetAsync", 1, true) == nil, "DuelLog overwrites a list")
		for _, banned in { "GrantGems", "StoryEconomyBridge", "PlayerData" } do
			check(string.find(logSource, banned, 1, true) == nil, `DuelLog mentions {banned}`)
		end
		check(Duel.LOG_STORE ~= Duel.DEFENSE_STORE and Duel.LOG_STORE ~= Duel.POWER_STORE, "the log shares a store")
	end
	check(string.find(source, "RemoveAsync", 1, true) == nil, "Duels.server.luau removes from a store")

	clock, ticks = NOW, 100
	luau.load(source, {
		debugName = "Duels.server",
		environment = {
			script = { Parent = ServerScriptService },
			require = load,
			game = game,
			os = fakeOs,
			Instance = Instance,
			task = {
				spawn = function(callback: (...any) -> (), ...: any)
					callback(...)
				end,
			},
			warn = function(...: any)
				table.insert(warnings, table.concat({ ... }, " "))
			end,
		},
	})()

	local folder = ReplicatedStorage[Remotes.FOLDER_NAME]
	local action = folder and folder:FindFirstChild(Remotes.ACTION)
	local sync = folder and folder:FindFirstChild(Remotes.SYNC)
	check(action and action:IsA("RemoteEvent"), "DuelAction is not a RemoteEvent")
	check(sync and sync:IsA("RemoteEvent"), "DuelSync is not a RemoteEvent")
	check(type(sectionWriters.duels) == "function", "the server did not register the `duels` save section")

	local nextUserId = 100
	local function join(name: string, highest: number, level: number, duels: any): any
		nextUserId += 1
		local player = { Name = name, UserId = nextUserId, Parent = Players, highest = highest, level = level }
		function player.GetAttribute(self: any, attribute: string): any
			if attribute == Storyline.STAGE_ATTRIBUTE then
				return self.highest
			elseif attribute == "BattleSquadLevel" then
				return self.level
			elseif attribute == "MurimLineup" then
				return self.lineup
			end
			return nil
		end
		local profile = Schema.createDefault()
		profile.duels = duels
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
		sectionWriters.duels(player, profile)
		return profile.duels
	end
	local starterDefense = { name = "x", level = 1, lineup = Battle.StarterSquad }
	local own = Duel.power(starterDefense)
	local function scaledLineup(scale: number)
		local lineup = {}
		for slot, template in Battle.StarterSquad do
			local fighter = table.clone(template)
			fighter.hp = math.floor(fighter.hp * scale)
			fighter.atk = math.floor(fighter.atk * scale)
			fighter.def = math.floor(fighter.def * scale)
			lineup[slot] = fighter
		end
		return lineup
	end
	local Actions = Remotes.Actions
	local COOLDOWN = Duel.ATTEMPT_COOLDOWN_SECONDS
	local powerStore = storeData(ProgressionStores.current(Duel.POWER_STORE))
	local defenseStore = storeData(ProgressionStores.current(Duel.DEFENSE_STORE))

	-- Locked: no rivals, no store traffic, no fight.
	local novice = join("novice", Duel.UNLOCK_STAGE - 1, 5, nil)
	equal(last(novice).unlocked, false, "novice: unlocked")
	send(novice, Actions.Refresh)
	send(novice, Actions.Reroll)
	send(novice, Actions.Attempt, 1)
	equal(#last(novice).rivals, 0, "a locked player was offered rivals")
	equal(#fights, 0, "a locked player fought")
	equal(storeCalls.set + storeCalls.get + storeCalls.sorted, 0, "a locked player touched the stores")

	-- Stores down: three shadows of the player's own team, and Duels still work.
	storesFail = true
	local hero = join("hero", 40, 20, nil)
	equal(#last(hero).rivals, 0, "rivals were rolled before the panel asked")
	send(hero, Actions.Refresh)
	do
		local snapshot = last(hero)
		equal(snapshot.unlocked, true, "hero: unlocked")
		equal(snapshot.attemptsLeft, Duel.DAILY_ATTEMPTS, "hero: attempts left")
		equal(snapshot.points, 0, "hero: points")
		equal(snapshot.power, own, "hero: power")
		equal(snapshot.resetsAt, Duel.getResetTime(NOW), "hero: reset time")
		equal(#snapshot.rivals, RIVALS, "rivals with the stores down")
		for slot, rival in snapshot.rivals do
			equal(rival.name, Duel.SHADOW_NAMES[slot], `shadow {slot}: name`)
			equal(rival.tier, slot, `shadow {slot}: tier`)
			equal(rival.beaten, false, `shadow {slot}: beaten`)
			check(slot == 1 or rival.power > snapshot.rivals[slot - 1].power, `shadow {slot}: not sorted by power`)
			for key in rival do
				check(key ~= "defense" and key ~= "lineup", `the snapshot leaks a rival's {key}`)
			end
		end
		check(#warnings >= 1, "a store failure was not warned about")
		check(#warnings <= 2, "a store failure warns more than once per kind")
	end
	storesFail = false

	-- A made-up slot is ignored.
	for _, bad in { 0, 4, -1, 1.5, "1", 0 / 0, math.huge, {} } :: { any } do
		send(hero, Actions.Attempt, bad)
		equal(#fights, 0, `slot {tostring(bad)} fought`)
	end
	send(hero, Actions.Attempt)
	equal(#fights, 0, "an attempt with no slot fought")
	equal(last(hero).attemptsLeft, Duel.DAILY_ATTEMPTS, "an ignored slot spent an attempt")

	-- A loss spends the attempt and pays nothing.
	nextOutcome = "defeat"
	send(hero, Actions.Attempt, 3)
	equal(#fights, 1, "the first duel did not fight")
	do
		local fight = fights[1]
		equal(fight.player, hero, "the fight is the caller's")
		local power = 0
		for _, unit in fight.enemies do
			equal(unit.side, "enemy", "enemy side")
			power += Battle.unitPower(unit)
		end
		equal(math.floor(power), last(hero).rivals[3].power, "the team sent to the arena is the rival offered")
		check(string.find(fight.name, Duel.SHADOW_NAMES[3], 1, true) ~= nil, "the fight is not named after the rival")
		local snapshot, notice = last(hero)
		equal(snapshot.attemptsLeft, Duel.DAILY_ATTEMPTS - 1, "a loss did not spend the attempt")
		equal(snapshot.points, 0, "a loss paid points")
		equal(snapshot.rivals[3].beaten, false, "a loss marked the rival beaten")
		equal(snapshot.cooldownEndsAt, clock + COOLDOWN, "cooldown after a duel")
		check(notice and notice.ok == false, "a loss has no notice")
		equal(granted.gems, 0, "a loss paid Gems")
		equal(#reports, 0, "a loss reported to Rankings")
	end

	-- The cooldown is the server's.
	nextOutcome = "victory"
	send(hero, Actions.Attempt, 1)
	equal(#fights, 1, "a duel inside the cooldown fought")
	clock += COOLDOWN

	-- A win pays the tier once; a beaten rival cannot be fought again.
	send(hero, Actions.Attempt, 1)
	equal(#fights, 2, "a duel after the cooldown did not fight")
	do
		local snapshot, notice = last(hero)
		equal(snapshot.points, Duel.TIER_POINTS[1], "points after a tier 1 win")
		equal(granted.gems, Duel.TIER_GEMS[1], "Gems after a tier 1 win")
		equal(snapshot.rivals[1].beaten, true, "the rival is not marked beaten")
		equal(snapshot.attemptsLeft, Duel.DAILY_ATTEMPTS - 2, "attempts after two duels")
		check(notice and notice.ok == true, "a win has no notice")
		equal(#reports, 1, "a win did not report to Rankings")
		equal(reports[1].board, Duel.BOARD_ID, "the report's board")
		equal(reports[1].score, Duel.TIER_POINTS[1], "the report's score")
		equal(reports[1].player, hero, "the report's player")
		equal(granted.coins + granted.edicts + granted.spiritIron, 0, "a duel paid something other than Gems")
		clock += COOLDOWN
		send(hero, Actions.Attempt, 1)
		equal(#fights, 2, "a beaten rival was fought again")
		equal(last(hero).points, Duel.TIER_POINTS[1], "a beaten rival paid again")
	end

	-- The player's own defense was published once the stores came back, and is throttled after that.
	do
		clock += Duel.REROLL_COOLDOWN_SECONDS
		local sets = storeCalls.set
		send(hero, Actions.Reroll)
		local key = tostring(hero.UserId)
		check(defenseStore[key] ~= nil, "the player's defense was not published")
		equal(powerStore[key], own, "the player's power was not published")
		local stored = Duel.sanitizePublishedDefense(defenseStore[key])
		equal(stored and stored.name, "hero", "published name")
		equal(stored and stored.level, 1, "published level ignores the legacy attribute")
		equal(stored and #stored.lineup, #Battle.StarterSquad, "published fighters")
		equal(#last(hero).rivals, RIVALS, "rivals after a reroll")
		equal(last(hero).rivals[1].name, Duel.SHADOW_NAMES[1], "the player is their own rival")
		equal(last(hero).rerollEndsAt, clock + Duel.REROLL_COOLDOWN_SECONDS, "reroll cooldown")
		check(storeCalls.set > sets, "nothing was written")
		sets = storeCalls.set
		-- A reroll inside its cooldown does nothing.
		local sorted = storeCalls.sorted
		send(hero, Actions.Reroll)
		equal(storeCalls.sorted, sorted, "a reroll inside the cooldown read the store")
		clock += Duel.REROLL_COOLDOWN_SECONDS
		send(hero, Actions.Reroll)
		equal(storeCalls.sorted, sorted + 1, "a reroll after the cooldown did not read the store")
		equal(storeCalls.set, sets, "the defense was published again inside PUBLISH_SECONDS")
		local low, high = Duel.band(own)
		check(lastSorted.low == low and lastSorted.high == high, "the store was not read inside the power band")
		equal(lastSorted.size, Duel.CANDIDATE_COUNT, "candidates read")
	end

	-- Real rivals: stored teams inside the band are offered, those outside are not.
	local function publishRival(userId: number, name: string, scale: number): number
		local defense =
			{ name = name, level = 50, lineup = scaledLineup(scale), statsVersion = Duel.DEFENSE_STATS_VERSION }
		defenseStore[tostring(userId)] = defense
		local power = Duel.power(defense)
		powerStore[tostring(userId)] = power
		return power
	end
	local weakPower = publishRival(9001, "Weak Wei", 0.9)
	local evenPower = publishRival(9002, "Even Yan", 1)
	local strongPower = publishRival(9003, "Strong Shu", 1.1)
	publishRival(9004, "Far Above", 2)
	publishRival(9005, "Far Below", 0.25)
	do
		local low, high = Duel.band(own)
		check(weakPower >= low and strongPower <= high, "the test rivals are not inside the band")
	end
	local before = { power = table.clone(powerStore), defense = table.clone(defenseStore) }
	clock += Duel.REROLL_COOLDOWN_SECONDS
	send(hero, Actions.Reroll)
	do
		local snapshot = last(hero)
		equal(#snapshot.rivals, RIVALS, "real rivals offered")
		local names = {}
		for slot, rival in snapshot.rivals do
			names[rival.name] = rival
			check(slot == 1 or rival.power >= snapshot.rivals[slot - 1].power, "real rivals are not sorted by power")
		end
		check(names["Far Above"] == nil and names["Far Below"] == nil, "a rival outside the band was offered")
		check(names["hero"] == nil, "the player was offered themselves")
		local real = 0
		for _, name in { "Weak Wei", "Even Yan", "Strong Shu" } do
			real += if names[name] then 1 else 0
		end
		-- The player is in the band too and takes one of the candidate places.
		check(real >= 2, `only {real} real rivals were offered`)
		if names["Even Yan"] then
			equal(names["Even Yan"].power, evenPower, "a real rival's power is its stored team's")
			equal(names["Even Yan"].tier, 2, "a real rival's tier")
		end
	end

	-- Fighting a real rival fights its stored team and never writes to it.
	do
		local snapshot = last(hero)
		local slot = 1
		for index, rival in snapshot.rivals do
			if rival.name == "Strong Shu" or rival.name == "Weak Wei" then
				slot = index
			end
		end
		local rival = snapshot.rivals[slot]
		local points, gems, fought = snapshot.points, granted.gems, #fights
		clock += COOLDOWN
		send(hero, Actions.Attempt, slot)
		equal(#fights, fought + 1, "a real rival was not fought")
		local power = 0
		for _, unit in fights[#fights].enemies do
			power += Battle.unitPower(unit)
		end
		equal(math.floor(power), rival.power, "the arena did not fight the stored team")
		equal(last(hero).points, points + Duel.TIER_POINTS[rival.tier], "points after a real win")
		equal(granted.gems, gems + Duel.TIER_GEMS[rival.tier], "Gems after a real win")
		equal(reports[#reports].score, last(hero).points, "the report after a real win")
		for key, value in before.power do
			equal(powerStore[key], value, `a duel changed {key}'s stored power`)
		end
		for key, value in before.defense do
			equal(defenseStore[key], value, `a duel changed {key}'s stored defense`)
		end

		-- 戰書 The defender gets one line in their challenge log; the challenger's own log is untouched.
		local logStore = storeData(ProgressionStores.current(Duel.LOG_STORE))
		local defenderKey = if rival.name == "Strong Shu" then "9003" else "9001"
		local written = logStore[defenderKey]
		equal(written and #written, 1, "the defender's log after one duel")
		equal(written and written[1].name, "hero", "the log names the challenger")
		equal(written and written[1].won, true, "the log's result")
		equal(written and written[1].at, clock, "the log's time")
		equal(written and written[1].key, tostring(hero.UserId), "the log's challenger key")
		equal(logStore[tostring(hero.UserId)], nil, "the challenger's own log was written")
		local entries = 0
		for _ in logStore do
			entries += 1
		end
		equal(entries, 1, "a duel wrote more than one log")

		-- The defender reads it on their own server, at most once every LOG_READ_SECONDS.
		local reader = join("reader", 30, 20, nil)
		logStore[tostring(reader.UserId)] = {
			{ name = "Second", won = false, at = clock - 50 },
			{ name = "First", won = true, at = clock - 10 },
			{ name = "Third", won = true, at = clock - 90 },
			{ name = "Fourth", won = true, at = clock - 900 },
		}
		equal(#last(reader).log, 0, "a log before the board asked for it")
		send(reader, Actions.Refresh)
		local shown = last(reader).log
		equal(#shown, Duel.LOG_SHOWN, "log lines shown")
		equal(shown[1].name, "First", "the newest challenge is shown first")
		equal(shown[2].name, "Second", "the second newest challenge")
		equal(shown[1].won, true, "a shown result")
		local gets = storeCalls.get
		logStore[tostring(reader.UserId)] = { { name = "Later", won = true, at = clock } }
		send(reader, Actions.Refresh)
		equal(storeCalls.get, gets, "the log was read again inside its interval")
		equal(last(reader).log[1].name, "First", "the log changed inside its interval")
		clock += Duel.LOG_READ_SECONDS
		send(reader, Actions.Refresh)
		equal(last(reader).log[1].name, "Later", "the log was not read again after its interval")
		-- A store failure keeps what was read; a locked player's log is not read.
		clock += Duel.LOG_READ_SECONDS
		storesFail = true
		local warnedBefore = #warnings
		send(reader, Actions.Refresh)
		storesFail = false

		equal(last(reader).log[1].name, "Later", "a failed read emptied the log")
		while #warnings > warnedBefore do
			table.remove(warnings)
		end
		local locked = join("locked reader", Duel.UNLOCK_STAGE - 1, 20, nil)
		logStore[tostring(locked.UserId)] = { { name = "Any", won = true, at = clock } }
		gets = storeCalls.get
		send(locked, Actions.Refresh)
		equal(storeCalls.get, gets, "a locked player's log was read")
		equal(#last(locked).log, 0, "a locked player's log")

		-- 守擂 Holds: the server counts the held challenges in the log it read and pays each once.
		do
			clock += Duel.LOG_READ_SECONDS
			logStore[tostring(reader.UserId)] = {
				{ name = "A", won = false, at = clock - 40 },
				{ name = "B", won = true, at = clock - 30 },
				{ name = "C", won = false, at = clock - 20 },
				{ name = "D", won = false, at = clock - 10 },
				{ name = "E", won = false, at = clock - 5 },
			}
			send(reader, Actions.Refresh)
			equal(last(reader).holds, Duel.HOLD_DAILY, "holds to claim")
			local gems = granted.gems
			-- A wallet that refuses the Gems leaves the holds to claim.
			gemsRefused = true
			send(reader, Actions.ClaimHolds)
			gemsRefused = false
			equal(last(reader).holds, Duel.HOLD_DAILY, "holds after a refused payment")
			equal(saved(reader).holds, 0, "holds saved after a refused payment")
			equal(saved(reader).holdAt, 0, "holdAt saved after a refused payment")
			send(reader, Actions.ClaimHolds, 99)
			equal(granted.gems, gems + Duel.HOLD_DAILY * Duel.HOLD_GEMS, "Gems for holds")
			equal(last(reader).holds, 0, "holds left after the day's limit")
			equal(saved(reader).holds, Duel.HOLD_DAILY, "holds saved")
			equal(saved(reader).holdAt, clock - 10, "the newest paid hold saved")
			send(reader, Actions.ClaimHolds)
			equal(granted.gems, gems + Duel.HOLD_DAILY * Duel.HOLD_GEMS, "holds were paid twice")
			-- The fourth hold waits for the next day (the hold rules below cover the day change).
			send(reader, Actions.Refresh)
			equal(last(reader).holds, 0, "a hold past the day's limit can be claimed")
			-- A locked player is paid nothing.
			logStore[tostring(locked.UserId)] = { { name = "Any", won = false, at = clock } }
			send(locked, Actions.Refresh)
			send(locked, Actions.ClaimHolds)
			equal(last(locked).holds, 0, "a locked player's holds")
			equal(granted.gems, gems + Duel.HOLD_DAILY * Duel.HOLD_GEMS, "a locked player was paid for holds")
		end

		-- 雪恥 Avenge: only a lost challenge whose challenger is known can be duelled back.
		clock += Duel.LOG_READ_SECONDS
		logStore[tostring(reader.UserId)] = {
			{ name = "Nameless", won = true, at = clock - 1 },
			{ name = "Loser", won = false, at = clock - 2, key = "9001" },
			{ name = "Even Yan", won = true, at = clock - 3, key = "9002" },
		}
		send(reader, Actions.Refresh)
		local lines = last(reader).log
		equal(lines[1].canAvenge, false, "a challenge without a key can be avenged")
		equal(lines[2].canAvenge, false, "a challenge the team held can be avenged")
		equal(lines[3].canAvenge, true, "a lost challenge cannot be avenged")
		equal((lines[3] :: any).key, nil, "the challenger's key was sent to the client")
		local fought, attempts = #fights, last(reader).attemptsLeft
		for _, line in { 1, 2, 0, 4, 1.5, "3", 0 / 0 } do
			send(reader, Actions.Avenge, line, if type(line) == "number" and lines[line] then lines[line].at else clock)
		end
		-- The line must still be the challenge the board showed.
		send(reader, Actions.Avenge, 3)
		send(reader, Actions.Avenge, 3, lines[3].at + 1)
		send(reader, Actions.Avenge, 3, tostring(lines[3].at))
		equal(#fights, fought, "a line that cannot be avenged was fought")
		-- It fights the challenger's stored team, spends a duel and pays by tier, like any duel.
		local points, gems = last(reader).points, granted.gems
		nextOutcome = "defeat"
		send(reader, Actions.Avenge, 3, lines[3].at)
		nextOutcome = "victory"
		equal(#fights, fought + 1, "an avenge was not fought")
		equal(last(reader).attemptsLeft, attempts - 1, "duels left after a lost avenge")
		equal(last(reader).points, points, "a lost avenge paid points")
		equal(last(reader).log[3].canAvenge, true, "a lost avenge cannot be tried again")
		send(reader, Actions.Avenge, 3, lines[3].at)
		equal(#fights, fought + 1, "an avenge ignored the cooldown")
		clock += COOLDOWN
		send(reader, Actions.Avenge, 3, lines[3].at)
		equal(#fights, fought + 2, "a second avenge was not fought")
		local power = 0
		for _, unit in fights[#fights].enemies do
			power += Battle.unitPower(unit)
		end
		equal(
			math.floor(power),
			Duel.power(Duel.sanitizeDefense(defenseStore["9002"]) :: any),
			"avenge fought another team"
		)
		local tier =
			Duel.tier(Duel.power(Duel.sanitizeDefense(defenseStore[tostring(reader.UserId)]) :: any), math.floor(power))
		equal(last(reader).points, points + Duel.TIER_POINTS[tier], "points after an avenge")
		equal(granted.gems, gems + Duel.TIER_GEMS[tier], "Gems after an avenge")
		equal(last(reader).attemptsLeft, attempts - 2, "duels left after an avenge")
		equal(last(reader).log[3].canAvenge, false, "a challenge can be avenged twice")
		local theirs = logStore["9002"]
		equal(theirs and theirs[1].name, "reader", "the avenged challenger's log")
		equal(theirs and theirs[1].key, tostring(reader.UserId), "the avenged challenger's log key")
		clock += COOLDOWN
		send(reader, Actions.Avenge, 3, lines[3].at)
		equal(#fights, fought + 2, "an avenged challenge was fought again")
		-- A challenger whose team is gone is refused without spending a duel.
		clock += Duel.LOG_READ_SECONDS
		logStore[tostring(reader.UserId)] = { { name = "Gone", won = true, at = clock - 1, key = "424242" } }
		send(reader, Actions.Refresh)
		send(reader, Actions.Avenge, 1, clock - 1)
		equal(#fights, fought + 2, "a missing team was fought")
		equal(last(reader).attemptsLeft, attempts - 2, "a missing team spent a duel")
		equal(last(reader).log[1].canAvenge, true, "a missing team was marked avenged")
	end

	-- Invalid and older stored teams fall back to shadows without altering the originals.
	do
		defenseStore["9001"] = "junk"
		defenseStore["9002"] = { name = "Even Yan", level = 20, lineup = {} }
		local older = { name = "Strong Shu", level = 21, lineup = Battle.StarterSquad }
		defenseStore["9003"] = older
		clock += Duel.REROLL_COOLDOWN_SECONDS
		send(hero, Actions.Reroll)
		local snapshot = last(hero)
		equal(#snapshot.rivals, RIVALS, "shadows fill the spots left by stale and invalid records")
		equal(defenseStore["9003"], older, "refresh did not alter the old defense")
		for _, rival in snapshot.rivals do
			check(table.find(Duel.SHADOW_NAMES, rival.name) ~= nil, `junk was offered as rival {rival.name}`)
		end
	end

	-- The daily limit: the last attempts are used, then nothing fights until midnight UTC.
	do
		local left = last(hero).attemptsLeft
		check(left > 0, "no attempts left to test the limit with")
		nextOutcome = "defeat"
		for _ = 1, left do
			clock += COOLDOWN
			send(hero, Actions.Attempt, 2)
		end
		equal(last(hero).attemptsLeft, 0, "attempts after the daily limit")
		equal(saved(hero).attempts, Duel.DAILY_ATTEMPTS, "saved attempts")
		local fought = #fights
		clock += COOLDOWN
		send(hero, Actions.Attempt, 2)
		equal(#fights, fought, "a duel past the daily limit fought")
		local _, notice = last(hero)
		check(notice and notice.ok == false, "no refusal past the daily limit")

		local points = last(hero).points
		check(points > 0, "no points to carry over midnight")
		clock = Duel.getResetTime(clock) + 5
		send(hero, Actions.Refresh)
		equal(last(hero).attemptsLeft, Duel.DAILY_ATTEMPTS, "attempts after midnight")
		equal(last(hero).points, points, "midnight inside the week zeroed the points")
		clock = Tower.getResetTime(clock) + 5
		send(hero, Actions.Refresh)
		equal(last(hero).points, 0, "points after the weekly reset")
		equal(saved(hero).points, 0, "saved points after the weekly reset")
	end

	-- 心魔 Inner Demon: the player's own team, once a day, for Gems and no duel.
	do
		local today = Duel.getDayId(clock)
		local seeker =
			join("seeker", 60, 30, { dayId = today, attempts = 0, weekId = Tower.getWeekId(clock), points = 0 })
		send(seeker, Actions.Refresh)
		equal(last(seeker).demonReady, true, "the demon on a save from before it")
		local fought, gems = #fights, granted.gems
		nextOutcome = "defeat"
		clock += COOLDOWN
		send(seeker, Actions.Demon)
		equal(#fights, fought + 1, "the demon was not fought")
		equal(last(seeker).demonReady, true, "a lost demon fight ended the day's demon")
		equal(granted.gems, gems, "a lost demon fight paid")
		equal(last(seeker).attemptsLeft, Duel.DAILY_ATTEMPTS, "the demon spent a duel")
		clock += 1
		send(seeker, Actions.Demon)
		equal(#fights, fought + 1, "the demon ignored the duel cooldown")
		nextOutcome = "victory"
		clock += COOLDOWN
		send(seeker, Actions.Demon)
		equal(#fights, fought + 2, "the demon was not fought again")
		local won, wonNotice = last(seeker)
		equal(won.demonReady, false, "the demon after it was beaten")
		equal(granted.gems, gems + Duel.DEMON_GEMS, "Gems for the demon")
		check(wonNotice and wonNotice.ok == true, "no notice for the beaten demon")
		equal(won.points, 0, "the demon paid points")
		equal(won.attemptsLeft, Duel.DAILY_ATTEMPTS, "the beaten demon spent a duel")
		equal(saved(seeker).demonDay, today, "the saved demon day")
		clock += COOLDOWN
		send(seeker, Actions.Demon)
		equal(#fights, fought + 2, "the demon was fought twice in a day")
		equal(granted.gems, gems + Duel.DEMON_GEMS, "the demon paid twice")
		clock = Duel.getResetTime(clock) + 5
		send(seeker, Actions.Refresh)
		equal(last(seeker).demonReady, true, "the demon after midnight")
		local locked = join("demonLocked", Duel.UNLOCK_STAGE - 1, 5, nil)
		clock += COOLDOWN
		send(locked, Actions.Demon)
		equal(#fights, fought + 2, "a locked player fought the demon")
		equal(last(locked).demonReady, false, "the demon while Duels are locked")
	end

	-- Beating all three rolls new rivals without a request.
	do
		nextOutcome = "victory"
		local champion = join(
			"champion",
			60,
			30,
			{ dayId = Duel.getDayId(clock), attempts = 0, weekId = Tower.getWeekId(clock), points = 100 }
		)
		equal(last(champion).points, 100, "saved points on load")
		-- 段位 A save from before ranks is paid for the rank its points hold, once, when the board opens.
		local before = granted.gems
		send(champion, Actions.Refresh)
		local opened, openNotice = last(champion)
		equal(opened.rank, Duel.rank(100), "the rank on the board")
		equal(granted.gems, before + Duel.rankGems(1, Duel.rank(100)), "Gems for the rank already held")
		check(openNotice and openNotice.ok == true, "no notice for the rank already held")
		equal(saved(champion).rank, Duel.rank(100), "the saved rank")
		clock += 1
		send(champion, Actions.Refresh)
		equal(granted.gems, before + Duel.rankGems(1, Duel.rank(100)), "a rank was paid twice")
		local total = 100
		for slot = 1, RIVALS do
			total += Duel.TIER_POINTS[last(champion).rivals[slot].tier]
			clock += COOLDOWN
			send(champion, Actions.Attempt, slot)
		end
		local snapshot = last(champion)
		equal(snapshot.points, total, "points after beating all three")
		equal(snapshot.rank, Duel.rank(total), "the rank after beating all three")
		equal(saved(champion).rank, Duel.rank(total), "the saved rank after beating all three")
		equal(#snapshot.rivals, RIVALS, "rivals after beating all three")
		for slot, rival in snapshot.rivals do
			equal(rival.beaten, false, `new rival {slot} starts beaten`)
		end
		equal(snapshot.attemptsLeft, Duel.DAILY_ATTEMPTS - RIVALS, "attempts after beating all three")
	end

	-- 段位 A win that crosses a rank pays that rank's Gems with the duel's, and says so.
	do
		nextOutcome = "victory"
		local riser = join("riser", 60, 30, {
			dayId = Duel.getDayId(clock),
			attempts = 0,
			weekId = Tower.getWeekId(clock),
			points = Duel.RANKS[2].points - 1,
			rank = 1,
		})
		send(riser, Actions.Refresh)
		local tier = last(riser).rivals[1].tier
		local gems = granted.gems
		clock += COOLDOWN
		send(riser, Actions.Attempt, 1)
		local snapshot, notice = last(riser)
		equal(snapshot.rank, 2, "the rank after crossing")
		equal(granted.gems, gems + Duel.TIER_GEMS[tier] + Duel.RANKS[2].gems, "Gems after crossing a rank")
		check(
			notice and string.find(notice.message, `Rank reached: {Duel.RANKS[2].name}`, 1, true) ~= nil,
			"the notice must name the rank reached"
		)
		equal(saved(riser).rank, 2, "the saved rank after crossing")
	end

	-- The arena cannot run the fight: the attempt is not spent.
	do
		local waiting = join("waiting", 40, 20, nil)
		send(waiting, Actions.Refresh)
		nextOutcome = nil
		send(waiting, Actions.Attempt, 1)
		local snapshot, notice = last(waiting)
		equal(snapshot.attemptsLeft, Duel.DAILY_ATTEMPTS, "an unfought duel spent an attempt")
		equal(snapshot.cooldownEndsAt, 0, "an unfought duel spent the cooldown")
		equal(snapshot.fighting, false, "an unfought duel left the player fighting")
		check(notice and notice.ok == false, "an unfought duel has no notice")
		nextOutcome = "victory"
		send(waiting, Actions.Attempt, 1)
		equal(last(waiting).attemptsLeft, Duel.DAILY_ATTEMPTS - 1, "the duel after an unfought one")
	end

	-- A second request while a duel runs is ignored, and the snapshot says so.
	do
		local busy = join("busy", 40, 20, nil)
		send(busy, Actions.Refresh)
		local fought = #fights
		local seenFighting = false
		duringFight = function()
			duringFight = nil
			seenFighting = last(busy).fighting == true
			send(busy, Actions.Attempt, 2)
			send(busy, Actions.Reroll)
		end
		send(busy, Actions.Attempt, 1)
		equal(#fights, fought + 1, "a second duel ran during a duel")
		check(seenFighting, "the snapshot during a duel does not say fighting")
		equal(last(busy).fighting, false, "still fighting after the duel")
		equal(last(busy).rerollEndsAt, 0, "a reroll ran during a duel")
	end

	-- Rivals rolled for a weak team do not pay as stronger rivals once the team is strong again.
	do
		local swapper = join("swapper", 40, 10, nil)
		local beforeRead = table.clone(powerStore)
		table.clear(powerStore)
		send(swapper, Actions.Refresh)
		equal(last(swapper).rivals[3].tier, 3, "swapper: the rolled tier")
		local trainedLineup = scaledLineup(2)
		swapper.lineup = serde.encode("json", trainedLineup)
		local gems, fought = granted.gems, #fights
		nextOutcome = "victory"
		send(swapper, Actions.Attempt, 3)
		equal(#fights, fought + 1, "swapper did not fight")
		local snapshot = last(swapper)
		equal(
			snapshot.power,
			Duel.power({ name = "swapper", level = 1, lineup = trainedLineup }),
			"the power is not the fighting team's"
		)
		equal(snapshot.rivals[3].tier, 1, "the tier was not set against the fighting team")
		equal(snapshot.points, Duel.TIER_POINTS[1], "a stale tier paid points")
		equal(granted.gems, gems + Duel.TIER_GEMS[1], "a stale tier paid Gems")
		for key, power in beforeRead do
			powerStore[key] = power
		end
	end

	-- Leaving releases the save section and clears the state.
	do
		local count = #released
		Players.PlayerRemoving.fire(hero)
		equal(#released, count + 1, "leaving did not release the save section")
		equal(released[#released], "duels", "released section")
		local profile = Schema.createDefault()
		profile.duels = "untouched"
		sectionWriters.duels(hero, profile)
		equal(profile.duels, "untouched", "the writer wrote for a player who left")
		local fought = #fights
		send(hero, Actions.Attempt, 1)
		equal(#fights, fought, "a player who left can still fight")
	end
end

-- 戰書 Challenge log: rules ---------------------------------------------------------------------------------
do
	local MAX = Duel.LOG_MAX
	check(Duel.LOG_SHOWN >= 1 and Duel.LOG_SHOWN <= MAX, "more log lines are shown than kept")
	check(Duel.LOG_READ_SECONDS >= 60, "the log is read too often for the data store budget")
	for _, bad in { false, 5, "log", {}, { 1, 2 }, { { name = "x" } } } :: { any } do
		equal(#Duel.sanitizeLog(bad, NOW), 0, "a malformed log")
	end
	local long = string.rep("n", Duel.MAX_NAME_LENGTH + 9)
	local log = Duel.sanitizeLog({
		{ name = "Old", won = true, at = NOW - 500 },
		{ name = "", won = true, at = NOW - 1 },
		{ name = "NoResult", at = NOW - 1 },
		{ name = "Future", won = false, at = NOW + Duel.LOG_CLOCK_SLACK_SECONDS + 1 },
		{ name = "Zero", won = false, at = 0 },
		{ name = "NaN", won = false, at = 0 / 0 },
		{ name = 7, won = false, at = NOW - 1 },
		{ name = long, won = false, at = NOW - 20.5 },
		"junk",
	}, NOW)
	equal(#log, 2, "well-formed entries kept")
	equal(log[1].name, string.sub(long, 1, Duel.MAX_NAME_LENGTH), "newest first, name cut to length")
	equal(log[1].at, NOW - 21, "times are whole seconds")
	equal(log[1].won, false, "result kept")
	equal(log[2].name, "Old", "older entry second")

	local stored: any = nil
	for index = 1, MAX + 5 do
		stored = Duel.appendLog(stored, { name = `c{index}`, won = index % 2 == 0, at = NOW + index }, NOW + index)
	end
	equal(#stored, MAX, "the log is capped")
	equal(stored[1].name, `c{MAX + 5}`, "the newest challenge is first")
	equal(stored[MAX].name, "c6", "the oldest kept challenge")
	equal(#Duel.appendLog(stored, { name = "x" }, NOW + 99), MAX, "a malformed entry changed the log's length")
	equal(Duel.appendLog(stored, "junk", NOW + 99)[1].name, `c{MAX + 5}`, "a malformed entry was added")
	equal(#Duel.appendLog("broken", { name = "a", won = true, at = NOW }, NOW), 1, "a broken stored log is replaced")

	equal(Duel.formatAge(0), "just now", "age: now")
	equal(Duel.formatAge(-50), "just now", "age: a fast clock")
	equal(Duel.formatAge(59), "just now", "age: under a minute")
	equal(Duel.formatAge(60), "1m ago", "age: a minute")
	equal(Duel.formatAge(3599), "59m ago", "age: under an hour")
	equal(Duel.formatAge(7200), "2h ago", "age: hours")
	equal(Duel.formatAge(3 * 86400 + 5), "3d ago", "age: days")
	equal(
		Duel.logLine({ name = "Wei", won = true, at = NOW - 7200 }, NOW),
		"Wei beat your team · 2h ago",
		"a loss line"
	)
	equal(
		Duel.logLine({ name = "Wei", won = false, at = NOW - 120 }, NOW),
		"Your team held against Wei · 2m ago",
		"a held line"
	)
end

-- The panel -------------------------------------------------------------------------------------------------
do
	local panel = fs.readFile("src/StarterPlayer/StarterPlayerScripts/DuelUI.client.luau")
	check(string.find(panel, "ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets", 1, true) ~= nil, "panel: safe insets")
	check(
		string.find(panel, "actionRemote:FireServer(Actions.Attempt, slot)", 1, true) ~= nil,
		"panel: attempt payload"
	)
	check(string.find(panel, "actionRemote:FireServer(Actions.Reroll)", 1, true) ~= nil, "panel: reroll payload")
	local _, fires = string.gsub(panel, "FireServer%(", "")
	local _, named = string.gsub(panel, "actionRemote:FireServer%(Actions%.%a+[,%)]", "")
	equal(fires, named, "panel: a FireServer call does not start with an action name")
	local tower = fs.readFile("src/StarterPlayer/StarterPlayerScripts/TowerUI.client.luau")
	check(string.find(tower, 'PanelRouter.opener(duelButton, "Duels")', 1, true) ~= nil, "no Duels opener")
	equal(Remotes.PANEL_NAME, "Duels", "panel name")
	local boards = fs.readFile("src/ServerScriptService/Leaderboards/Leaderboards.server.luau")
	check(
		string.find(boards, "service.report(userId, DuelConfig.BOARD_ID, duels.points)", 1, true) ~= nil,
		"the week's points are not reported on join"
	)
end

-- 守擂 Hold rules.
do
	local save = Duel.defaultSave()
	equal(save.holds, 0, "default holds")
	equal(save.holdAt, 0, "default holdAt")
	local log = {
		{ name = "a", won = false, at = 500 },
		{ name = "b", won = true, at = 400 },
		{ name = "c", won = false, at = 300 },
		{ name = "d", won = false, at = 200 },
		{ name = "e", won = false, at = 100 },
	}
	local count, at = Duel.planHolds(save, log)
	equal(count, Duel.HOLD_DAILY, "planHolds count at the daily limit")
	equal(at, 300, "planHolds pays the oldest first")
	save.holds, save.holdAt = 2, 100
	count, at = Duel.planHolds(save, log)
	equal(count, 1, "planHolds with one left today")
	equal(at, 200, "planHolds newest time with one left")
	save.holds = Duel.HOLD_DAILY
	count, at = Duel.planHolds(save, log)
	equal(count, 0, "planHolds past the daily limit")
	equal(at, 100, "planHolds keeps holdAt when nothing is paid")
	save.holds, save.holdAt = 0, 500
	equal((Duel.planHolds(save, log)), 0, "planHolds paid an old hold")
	equal((Duel.planHolds(Duel.defaultSave(), {})), 0, "planHolds on an empty log")
	equal(
		(Duel.planHolds(Duel.defaultSave(), { { name = "b", won = true, at = 400 } })),
		0,
		"a lost challenge is a hold"
	)

	local now = 1_800_000_000
	local day = Duel.getDayId(now)
	local kept = Duel.sanitize({ dayId = day, attempts = 1, holds = 2, holdAt = now - 5 }, now)
	equal(kept.holds, 2, "sanitize keeps holds")
	equal(kept.holdAt, now - 5, "sanitize keeps holdAt")
	equal(
		Duel.sanitize({ dayId = day, attempts = 1, holds = 99, holdAt = -5 }, now).holds,
		Duel.HOLD_DAILY,
		"holds clamp"
	)
	equal(Duel.sanitize({ dayId = day, attempts = 1, holds = 99, holdAt = -5 }, now).holdAt, 0, "holdAt floor")
	equal(Duel.sanitize({ holds = 2 }, now).holds, 0, "holds without a day")
	equal(
		Duel.sanitize({ holdAt = now * 2 }, now).holdAt,
		now + Duel.LOG_CLOCK_SLACK_SECONDS,
		"holdAt ahead of the clock"
	)
	equal(Duel.sanitize({ holds = "x", holdAt = 0 / 0 }, now).holdAt, 0, "junk holdAt")
	Duel.rollover(kept, now + 86400)
	equal(kept.holds, 0, "a new day gives the holds back")
	equal(kept.holdAt, now - 5, "a new day keeps holdAt")
	local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/DuelUI.client.luau")
	check(string.find(ui, "Actions.ClaimHolds", 1, true) ~= nil, "DuelUI does not send ClaimHolds")
	check(string.find(ui, "Actions.Demon", 1, true) ~= nil, "DuelUI does not send Demon")
	check(string.find(ui, "holds * DuelConfig.HOLD_GEMS", 1, true) ~= nil, "DuelUI does not show the hold reward")
end

-- 雪恥 Avenge rules.
do
	local entry = { name = "Wei", won = true, at = 1000, key = "77" }
	equal(Duel.canAvenge(entry), true, "canAvenge for a lost challenge")
	equal(Duel.canAvenge({ name = "Wei", won = false, at = 1000, key = "77" }), false, "canAvenge for a held challenge")
	equal(Duel.canAvenge({ name = "Wei", won = true, at = 1000 }), false, "canAvenge without a key")
	equal(Duel.logId(entry), "77:1000", "logId")
	for _, bad in { 77, "", "7a", "-7", string.rep("7", 21), {}, true } do
		local kept = Duel.sanitizeLog({ { name = "Wei", won = true, at = 1000, key = bad } }, 2000)
		equal(#kept, 1, "an entry with a bad key was dropped")
		equal(kept[1].key, nil, `a bad challenger key was kept: {tostring(bad)}`)
	end
	equal(Duel.sanitizeLog({ entry }, 2000)[1].key, "77", "a challenger key was lost")
	equal(Duel.appendLog({}, entry, 2000)[1].key, "77", "appendLog lost the challenger key")
	local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/DuelUI.client.luau")
	check(string.find(ui, "Actions.Avenge", 1, true) ~= nil, "DuelUI does not send Avenge")
end

-- DuelLog warns once, the first time a store call fails; the store-failure cases above make it do so.
do
	local logWarnings = 0
	for index = #failures, 1, -1 do
		if string.find(failures[index], "challenge log failed", 1, true) then
			table.remove(failures, index)
			logWarnings += 1
		end
	end
	equal(logWarnings, 1, "DuelLog warnings for failed store calls")
end

for _, archived in { Duel.POWER_STORE, Duel.DEFENSE_STORE, Duel.LOG_STORE } do
	equal(openedStores[archived], nil, `archived duel store {archived} must not be accessed`)
	equal(openedStores[ProgressionStores.current(archived)], true, `release duel store for {archived} was not used`)
end

if #failures > 0 then
	for index, failure in failures do
		if index > 40 then
			break
		end
		print("FAIL " .. failure)
	end
	print(`duels: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(
	`duels: {Duel.DAILY_ATTEMPTS} duels a day against {RIVALS} rivals within {Duel.BAND_LOW}-{Duel.BAND_HIGH}x power, {checks} checks`
)
print("duels: OK")
