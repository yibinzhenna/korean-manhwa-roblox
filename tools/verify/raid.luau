--!strict

-- Demon Raid verifier (`lune run tools/verify/raid.luau`).
--
-- Loads Shared/RaidConfig and the real Raid server script against fake Roblox services, a fake clock and a
-- fake arena bridge. Checks:
--   * the boss: the player's own highest cleared stage boss, alone, HP_SCALE times its life, no Defense,
--     far more life than a story fight can remove, and a reward that is a share of that stage's;
--   * the save: defaults, sanitising, daily and weekly rollover, attempts and recorded damage;
--   * the server: reads nothing from the client but the action name, fights at most ATTEMPTS_PER_DAY times
--     a day with a cooldown and never twice at once, takes the damage from the arena (clamped to the
--     boss's life), pays every fought raid, reports the weekly total to the "raid" board, and does not
--     spend an attempt on a fight that never ran;
--   * the arena returns the damage, the Rankings board exists, and the profile and panel are wired.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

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
local nextOutcome: any = "defeat"
local nextDamage: any = 0
local duringFight: (() -> ())? = nil
do
	local arena = child("Folder", "ArenaBattleBridge", ServerStorage)
	local run = child("BindableFunction", "RunStoryline", arena)
	run.OnInvoke = function(player: any, stage: any, name: any, enemies: any): (any, number, any)
		table.insert(fights, { player = player, stage = stage, name = name, enemies = enemies })
		if duringFight then
			duringFight()
		end
		return nextOutcome, 7, nextDamage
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

-- The data store behind the week's shared raid count; `storeDown` makes every call fail.
local worldStore: { [string]: any } = {}
local storeDown = false
local storeCalls = { get = 0, update = 0 }
-- Runs in the middle of the next UpdateAsync, before it writes: a second round overlapping the first.
local duringUpdate: (() -> ())? = nil
local fakeStore = {
	GetAsync = function(_, key: string): any
		storeCalls.get += 1
		assert(not storeDown, "store down")
		return worldStore[key]
	end,
	UpdateAsync = function(_, key: string, transform: (any) -> any): any
		storeCalls.update += 1
		assert(not storeDown, "store down")
		local overlap = duringUpdate
		duringUpdate = nil
		if overlap then
			overlap()
		end
		worldStore[key] = transform(worldStore[key])
		return worldStore[key]
	end,
}
local storeNames: { string } = {}
local DataStoreService = {
	GetDataStore = function(_, name: string): any
		table.insert(storeNames, name)
		return fakeStore
	end,
}
local services = {
	ReplicatedStorage = ReplicatedStorage,
	ServerStorage = ServerStorage,
	Players = Players,
	DataStoreService = DataStoreService,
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

-- Stand-ins for the server modules the Raid script calls into; everything else is the real source.
local reports: { { player: any, board: string, score: number } } = {}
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

local Raid = load(ReplicatedStorage.Shared.RaidConfig)
local Battle = load(ReplicatedStorage.BattleConfig)
local Heroes = load(ReplicatedStorage.HeroRoster)
local Sprites = load(ReplicatedStorage.HeroSpriteAssets)
local Techniques = load(ReplicatedStorage.Shared.Techniques)
local Remotes = load(ReplicatedStorage.Shared.RaidRemotes)
local Storyline = load(ReplicatedStorage.Shared.StorylineConfig)
local Tower = load(ReplicatedStorage.Shared.TowerConfig)
local TowerCampaign = load(ReplicatedStorage.Shared.TowerCampaignConfig)
local Leaderboards = load(ReplicatedStorage.Shared.LeaderboardConfig)
local Schema = load(ServerScriptService.Persistence.ProfileSchema)
local ProgressionStores = load(ServerScriptService.Persistence.ProgressionStores)

-- The real shared count, driven by hand: its periodic loop is not started here.
local World = load(ServerScriptService.RaidWorld)
local worldStarts = 0
World.start = function()
	worldStarts += 1
end

local DAY = 86400
-- Wednesday 2026-12-09 12:00:00 UTC.
local NOW = 1796817600
local TODAY = Raid.getDayId(NOW)
local THIS_WEEK = Tower.getWeekId(NOW)
local PER_DAY = Raid.ATTEMPTS_PER_DAY
local STAGES = Storyline.STAGE_COUNT

-- Clock -----------------------------------------------------------------------------------------------------
equal(Raid.getDayId(DAY - 1), 0, "day id one second before the first reset")
equal(Raid.getDayId(DAY), 1, "day id at the first reset")
equal(Raid.getDayId(-5), 0, "day id before the epoch")
equal(Raid.getResetTime(NOW), (TODAY + 1) * DAY, "reset time")
equal(os.date("!%H:%M:%S", Raid.getResetTime(NOW)), "00:00:00", "the reset is at midnight UTC")

-- Constants and the board -----------------------------------------------------------------------------------
check(Raid.UNLOCK_STAGE >= 1 and Raid.UNLOCK_STAGE <= STAGES, "the unlock stage is outside the story")
check(PER_DAY >= 1 and PER_DAY <= 5, "attempts per day")
check(Raid.REWARD_SHARE > 0 and Raid.REWARD_SHARE * PER_DAY <= 1, "a day's raids pay more than one first clear")
check(Raid.ATTEMPT_GEMS > 0 and Raid.ATTEMPT_GEMS * PER_DAY <= 30, "a day's raids pay over 30 Gems")
check(Raid.MAX_DAMAGE <= 2 ^ 53, "MAX_DAMAGE is not exact in a double")
check(Leaderboards.logScore(Raid.MAX_DAMAGE) < Leaderboards.MAX_SCORE, "the largest damage does not fit the board")
do
	local board = Leaderboards.get(Raid.BOARD_ID)
	check(board ~= nil, "no Rankings board for the raid")
	equal(board and board.weekly, true, "the raid board is not weekly")
	equal(board and board.store, "RankRaidV1", "the raid board's store")
	equal(board and board.log, true, "the raid board is not on a log scale")
	for _, other in Leaderboards.Boards do
		check(
			other.id == Raid.BOARD_ID or other.id == "power" or not other.log,
			`board {other.id} moved to a log scale`
		)
	end
	-- The log score keeps the order of any two totals that differ by 1 part in a million, and reads back.
	local previous = -1
	local value = 1e5
	while value <= Raid.MAX_DAMAGE do
		local score = Raid.boardScore(math.floor(value))
		check(score > previous, `log score does not rise at {value}`)
		check(
			score == math.floor(score) and score <= Leaderboards.MAX_SCORE,
			`log score at {value} is not a board score`
		)
		local back = Leaderboards.fromLogScore(score)
		check(
			math.abs(back - math.floor(value)) <= math.floor(value) * 1e-6,
			`log score at {value} reads back as {back}`
		)
		previous = score
		value *= 1.000001 ^ 40000
	end
	for whole = 0, 2000 do
		equal(Leaderboards.fromLogScore(Raid.boardScore(whole)), whole, `log score of {whole} reads back`)
	end
	equal(Raid.boardScore(0), 0, "log score of 0")
	for _, odd in { 0 / 0, -5, "9", nil } :: { any } do
		equal(Leaderboards.logScore(odd), 0, `logScore({tostring(odd)})`)
	end
	check(Leaderboards.logScore(math.huge) <= Leaderboards.MAX_SCORE, "logScore(huge)")
	equal(Leaderboards.formatScore(board, Raid.boardScore(123456)), "123,456", "board text of a small total")
	equal(Leaderboards.formatScore(board, Raid.boardScore(4560000000)), "4.56B", "board text of a large total")
	equal(Leaderboards.formatScore(board, 0), "0", "board text of no damage")
	equal(Leaderboards.Boards[5].id, Raid.BOARD_ID, "the raid board is not the fifth board")
	local stores = { "RankStageV1", "RankTowerV1", "RankRebirthV1", "RankDuelV1" }
	for index, store in stores do
		equal(Leaderboards.Boards[index].store, store, `board {index}: an existing store changed`)
	end
end

-- Boss ------------------------------------------------------------------------------------------------------
for _, odd in { 0 / 0, math.huge, -1, "12", {}, true } :: { any } do
	equal(Raid.readHighest(odd), 0, `readHighest({tostring(odd)})`)
	equal(Raid.isUnlocked(odd), false, `isUnlocked({tostring(odd)})`)
end
equal(Raid.readHighest(nil), 0, "readHighest(nil)")
equal(Raid.readHighest(STAGES + 50), STAGES, "readHighest past the story")
equal(Raid.readHighest(33.9), 33, "readHighest of a fraction")
equal(Raid.isUnlocked(Raid.UNLOCK_STAGE - 1), false, "unlocked one stage early")
equal(Raid.isUnlocked(Raid.UNLOCK_STAGE), true, "locked at the unlock stage")

for highest = 0, STAGES do
	local boss = Raid.getBoss(highest)
	local stage = math.max(highest, Raid.UNLOCK_STAGE)
	local what = `highest {highest}`
	equal(boss.stage, stage, `{what}: boss stage`)
	local story = Storyline.getStage(stage)
	local templates = Storyline.buildEnemyTemplates(stage)
	equal(boss.bossName, story.boss.name, `{what}: boss name`)
	equal(#boss.templates, 1, `{what}: the boss fights alone`)
	local unit = boss.templates[1]
	equal(unit.id, templates[1].id, `{what}: boss id (its technique goes by id)`)
	equal(unit.role, "boss", `{what}: role`)
	equal(unit.def, 0, `{what}: Defense`)
	equal(unit.atk, templates[1].atk, `{what}: Attack`)
	equal(unit.spd, templates[1].spd, `{what}: Speed`)
	equal(unit.hp, math.min(templates[1].hp * Raid.HP_SCALE, Raid.MAX_DAMAGE), `{what}: life`)
	equal(boss.hp, unit.hp, `{what}: boss.hp`)
	-- A story fight removes at most the whole squad's life in the round cap; the raid boss must outlast it.
	local squad = 0
	for _, template in templates do
		squad += template.hp
	end
	check(
		boss.hp >= 10 * squad or boss.hp == Raid.MAX_DAMAGE,
		`{what}: life {boss.hp} is under 10 story squads ({squad})`
	)
	equal(boss.reward.coins, math.floor(story.rewards.coins * Raid.REWARD_SHARE), `{what}: Coins`)
	equal(
		boss.reward.spiritIron,
		math.floor((story.rewards.spiritIron or 0) * Raid.REWARD_SHARE),
		`{what}: Spirit Iron`
	)
	equal(boss.reward.gems, Raid.ATTEMPT_GEMS, `{what}: Gems`)
	equal(boss.reward.edicts, 0, `{what}: Edicts`)
	check(#Raid.formatReward(boss.reward) > 0, `{what}: reward text`)
	-- getBoss returns fresh tables: scaling one must not leak into the story's own templates.
	unit.hp = 1
	equal(
		Raid.getBoss(highest).hp,
		math.min(templates[1].hp * Raid.HP_SCALE, Raid.MAX_DAMAGE),
		`{what}: shared template`
	)
	equal(Storyline.buildEnemyTemplates(stage)[1].def, templates[1].def, `{what}: the story boss lost its Defense`)
end
do
	local boss = Raid.getBoss(40)
	equal(Raid.readDamage(123.9, boss), 123, "readDamage of a fraction")
	equal(Raid.readDamage(boss.hp * 5, boss), boss.hp, "readDamage over the boss's life")
	for _, odd in { 0 / 0, math.huge, -math.huge, -50, "900", {}, true } :: { any } do
		equal(Raid.readDamage(odd, boss), if odd == math.huge then 0 else 0, `readDamage({tostring(odd)})`)
	end
	equal(Raid.readDamage(nil, boss), 0, "readDamage(nil)")
	equal(Raid.formatDamage(0), "0", "formatDamage 0")
	equal(Raid.formatDamage(999), "999", "formatDamage 999")
	equal(Raid.formatDamage(1234567), "1.23M", "formatDamage 1234567")
	equal(Raid.formatDamage(100000), "100,000", "formatDamage 100000")
	equal(Raid.formatDamage(999999), "999,999", "formatDamage 999999")
	equal(Raid.formatDamage(1000000), "1.00M", "formatDamage 1e6")
	equal(Raid.formatDamage(12345678), "12.3M", "formatDamage 12345678")
	equal(Raid.formatDamage(999999999), "1.00B", "formatDamage 999999999")
	equal(Raid.formatDamage(999400000), "999M", "formatDamage 999400000")
	equal(Raid.formatDamage(99960000), "100M", "formatDamage 99960000")
	equal(Raid.formatDamage(1e9), "1.00B", "formatDamage 1e9")
	equal(Raid.formatDamage(7.89e14), "789T", "formatDamage 7.89e14")
	equal(Raid.formatDamage(1e15), "1.00Qa", "formatDamage 1e15")
end

-- Save ------------------------------------------------------------------------------------------------------
local function same(save: any, weekId: number, damage: number, best: number, dayId: number, used: number, what: string)
	equal(save.weekId, weekId, `{what}: weekId`)
	equal(save.damage, damage, `{what}: damage`)
	equal(save.best, best, `{what}: best`)
	equal(save.dayId, dayId, `{what}: dayId`)
	equal(save.used, used, `{what}: used`)
end
same(Raid.defaultSave(), 0, 0, 0, 0, 0, "default save")
for _, bad in
	{
		false,
		"raid",
		7,
		{},
		{ weekId = THIS_WEEK },
		{ dayId = TODAY },
		{ weekId = "1", dayId = TODAY, damage = 5 },
		{ weekId = THIS_WEEK + 1, dayId = TODAY, damage = 5 },
		{ weekId = THIS_WEEK, dayId = TODAY + 1, damage = 5 },
		{ weekId = THIS_WEEK + 0.5, dayId = TODAY, damage = 5 },
		{ weekId = 0, dayId = TODAY, damage = 5 },
		{ weekId = THIS_WEEK, dayId = 0 / 0, damage = 5 },
		{ weekId = math.huge, dayId = TODAY, damage = 5 },
	} :: { any }
do
	same(Raid.sanitize(bad, NOW), 0, 0, 0, 0, 0, "malformed save")
end
same(Raid.sanitize(nil, NOW), 0, 0, 0, 0, 0, "missing save")
same(
	Raid.sanitize({ weekId = THIS_WEEK, dayId = TODAY, damage = 900.7, best = 500, used = 1 }, NOW),
	THIS_WEEK,
	900,
	500,
	TODAY,
	1,
	"good save"
)
same(
	Raid.sanitize({ weekId = THIS_WEEK, dayId = TODAY, damage = -4, best = 1e17, used = 99 }, NOW),
	THIS_WEEK,
	0,
	0,
	TODAY,
	PER_DAY,
	"out-of-range save"
)
same(
	Raid.sanitize({ weekId = THIS_WEEK, dayId = TODAY, damage = 1e19, best = "x", used = 0 / 0 }, NOW),
	THIS_WEEK,
	Raid.MAX_DAMAGE,
	0,
	TODAY,
	0,
	"oversized save"
)
do
	local save = { weekId = THIS_WEEK, damage = 700, best = 400, dayId = TODAY, used = 2 }
	equal(Raid.rollover(save, NOW), false, "rollover on the same day")
	same(save, THIS_WEEK, 700, 400, TODAY, 2, "same day")
	equal(Raid.rollover(save, NOW + DAY), true, "rollover on the next day")
	same(save, THIS_WEEK, 700, 400, TODAY + 1, 0, "next day, same week")
	save.used = 1
	local nextWeek = Tower.getResetTime(NOW)
	equal(Raid.rollover(save, nextWeek), true, "rollover on the next week")
	same(save, THIS_WEEK + 1, 0, 0, Raid.getDayId(nextWeek), 0, "next week")
	equal(Raid.rollover(save, nextWeek + 5), false, "rollover twice")

	local fresh = Raid.defaultSave()
	equal(Raid.rollover(fresh, NOW), true, "rollover of a default save")
	same(fresh, THIS_WEEK, 0, 0, TODAY, 0, "default save rolled over")
	equal(Raid.attemptsLeft(fresh), PER_DAY, "attempts on a fresh day")
	equal(Raid.planAttempt(fresh, Raid.UNLOCK_STAGE - 1, nil, NOW), "locked", "plan while locked")
	equal(Raid.planAttempt(fresh, Raid.UNLOCK_STAGE, nil, NOW), nil, "plan when ready")
	equal(Raid.planAttempt(fresh, 50, NOW - 1, NOW), "cooldown", "plan on cooldown")
	equal(Raid.planAttempt(fresh, 50, NOW - Raid.ATTEMPT_COOLDOWN_SECONDS, NOW), nil, "plan after the cooldown")
	equal(Raid.cooldownRemaining(NOW + 500, NOW), Raid.ATTEMPT_COOLDOWN_SECONDS, "cooldown from a future stamp")
	Raid.record(fresh, 300)
	Raid.record(fresh, 200)
	same(fresh, THIS_WEEK, 500, 300, TODAY, math.min(2, PER_DAY), "two recorded raids")
	fresh.used = PER_DAY
	equal(Raid.attemptsLeft(fresh), 0, "attempts when spent")
	equal(Raid.planAttempt(fresh, 50, nil, NOW), "done", "plan when spent")
	Raid.record(fresh, Raid.MAX_DAMAGE)
	equal(fresh.damage, Raid.MAX_DAMAGE, "damage is capped")
	equal(fresh.used, PER_DAY, "used is capped")
end

-- Profile ---------------------------------------------------------------------------------------------------
do
	local profile = Schema.createDefault()
	same(profile.raid, 0, 0, 0, 0, 0, "default profile")
	local old = Schema.createDefault()
	old.raid = nil
	same((Schema.migrate(old)).raid, 0, 0, 0, 0, 0, "old profile without the key")
	local version = Schema.createDefault().version
	equal((Schema.migrate(old)).version, version, "the schema version changed")
end

-- Server ----------------------------------------------------------------------------------------------------
clock = NOW
ticks = 100
luau.load(fs.readFile("src/ServerScriptService/Raid.server.luau"), {
	debugName = "Raid.server",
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
			table.insert(failures, "warn: " .. table.concat({ ... }, " "))
		end,
	},
})()
local folder = ReplicatedStorage[Remotes.FOLDER_NAME]
check(folder ~= nil, "no remotes folder")
local action = folder[Remotes.ACTION]
local sync = folder[Remotes.SYNC]
check(sectionWriters.raid ~= nil, "the raid section is not registered")

local function join(name: string, highest: any, raid: any, progress: any?): any
	local player: any = { Name = name, Parent = Players, attributes = { StorylineHighestStage = highest } }
	player.GetAttribute = function(self: any, key: string): any
		return self.attributes[key]
	end
	player.GetAttributeChangedSignal = function(self: any, name: string): any
		equal(name, TowerCampaign.CLEARED_THROUGH_ATTRIBUTE, "Raid listens to server-owned Manhwa progress")
		return {
			Connect = function(_, callback)
				self.onProgressChanged = callback
				return {
					Disconnect = function()
						self.onProgressChanged = nil
					end,
				}
			end,
		}
	end
	local profile = Schema.createDefault()
	profile.raid = raid
	profile.towerCampaign = progress
	local migrated = Schema.migrate(profile)
	profiles[player] = migrated
	if progress then
		player.attributes[TowerCampaign.CLEARED_THROUGH_ATTRIBUTE] =
			TowerCampaign.clearedThrough(migrated.towerCampaign)
	end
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
	ticks += 1 -- past the remote rate limit
	action.OnServerEvent.fire(player, ...)
end
local function saved(player: any): any
	local profile = Schema.createDefault()
	sectionWriters.raid(player, profile)
	return profile.raid
end
local function totalGranted(): number
	return granted.coins + granted.gems + granted.edicts + granted.spiritIron
end
local COOLDOWN = Raid.ATTEMPT_COOLDOWN_SECONDS
equal(Storyline.STAGE_ATTRIBUTE, "StorylineHighestStage", "the stage attribute's name")
equal(Raid.MANHWA_UNLOCK_STAGE, 20, "Eleceed Act 2 is at global order 20")
for _, invalid in { "20", 19, 20.5, 43, math.huge, 0 / 0 } do
	equal(Raid.rotationHighest(19, invalid), 19, "invalid or incomplete Manhwa progress does not unlock Raid")
end

-- Load.
do
	local player = join("new", 40, nil)
	local snapshot = last(player)
	check(snapshot ~= nil, "no sync on load")
	equal(snapshot.damage, 0, "new player: damage")
	equal(snapshot.used, 0, "new player: used")
	equal(snapshot.highestStage, 40, "new player: highest stage")
	equal(snapshot.fighting, false, "new player: fighting")
	equal(snapshot.resetsAt, Raid.getResetTime(NOW), "new player: daily reset")
	equal(snapshot.weekResetsAt, Tower.getResetTime(NOW), "new player: weekly reset")
	same(saved(player), THIS_WEEK, 0, 0, TODAY, 0, "new player saved")

	local yesterday =
		join("yesterday", 40, { weekId = THIS_WEEK, dayId = TODAY - 1, damage = 800, best = 500, used = PER_DAY })
	equal(last(yesterday).used, 0, "a save from yesterday: used")
	equal(last(yesterday).damage, 800, "a save from yesterday: damage")
	local lastWeek =
		join("last week", 40, { weekId = THIS_WEEK - 1, dayId = TODAY - 7, damage = 800, best = 500, used = 1 })
	equal(last(lastWeek).damage, 0, "a save from last week: damage")
	equal(last(lastWeek).best, 0, "a save from last week: best")
end

-- Locked.
do
	local player = join("locked", Raid.UNLOCK_STAGE - 1, nil)
	local fought, before = #fights, totalGranted()
	send(player, Remotes.Actions.Attempt, nil, { highestStage = 40, manhwaClearedThrough = 42 })
	local _, notice = last(player)
	equal(#fights, fought, "a locked player fought")
	equal(notice and notice.ok, false, "locked notice")
	equal(notice and notice.message, Raid.UNLOCK_HINT, "locked attempts explain both routes")
	equal(totalGranted(), before, "a locked player was paid")
	equal(saved(player).used, 0, "a locked attempt was spent")
end

-- A day of raids: the boss, the damage, the reward, the report, the cap.
do
	clock = NOW
	local player = join("raider", 57, nil)
	local boss = Raid.getBoss(57)
	local total = 0
	for attempt = 1, PER_DAY do
		local fought, reported = #fights, #reports
		local before = table.clone(granted)
		nextOutcome = if attempt == 1 then "defeat" else "timeout"
		nextDamage = 1000 * attempt + 0.5
		-- The week confirms the preview. Client data after it does not set the tier or damage.
		send(player, Remotes.Actions.Attempt, Tower.getWeekId(clock), { highestStage = 125, damage = 1e9 })
		equal(#fights, fought + 1, `raid {attempt}: fights`)
		local fightRecord = fights[#fights]
		equal(fightRecord.player, player, `raid {attempt}: player`)
		equal(fightRecord.stage, boss.stage, `raid {attempt}: stage`)
		equal(#fightRecord.enemies, 1, `raid {attempt}: enemies`)
		local unit = fightRecord.enemies[1]
		equal(unit.side, "enemy", `raid {attempt}: side`)
		equal(unit.isBoss, true, `raid {attempt}: isBoss`)
		equal(unit.id, boss.templates[1].id, `raid {attempt}: boss id`)
		equal(unit.hp, boss.hp, `raid {attempt}: life`)
		equal(unit.maxHp, boss.hp, `raid {attempt}: max life`)
		equal(unit.def, 0, `raid {attempt}: Defense`)
		total += 1000 * attempt
		local snapshot, notice = last(player)
		equal(snapshot.damage, total, `raid {attempt}: weekly damage`)
		equal(snapshot.best, 1000 * attempt, `raid {attempt}: best`)
		equal(snapshot.used, attempt, `raid {attempt}: used`)
		equal(snapshot.fighting, false, `raid {attempt}: fighting after`)
		equal(snapshot.cooldownEndsAt, clock + COOLDOWN, `raid {attempt}: cooldown`)
		equal(notice and notice.ok, true, `raid {attempt}: notice`)
		check(
			notice and string.find(notice.message, Raid.formatDamage(1000 * attempt), 1, true) ~= nil,
			`raid {attempt}: the notice does not name the damage`
		)
		for currency, amount in boss.reward do
			equal(
				granted[currency] - before[currency],
				if currency == "spiritIron" then 0 else amount,
				`raid {attempt}: {currency}`
			)
		end
		equal(#reports, reported + 1, `raid {attempt}: reports`)
		equal(reports[#reports].board, Raid.BOARD_ID, `raid {attempt}: board`)
		equal(reports[#reports].score, Raid.boardScore(total), `raid {attempt}: reported score`)
		equal(reports[#reports].player, player, `raid {attempt}: reported player`)

		-- Cooldown: an immediate retry is refused without a fight.
		if attempt < PER_DAY then
			local again = #fights
			send(player, Remotes.Actions.Attempt)
			equal(#fights, again, `raid {attempt}: fought during the cooldown`)
			local _, refusal = last(player)
			equal(refusal and refusal.ok, false, `raid {attempt}: cooldown notice`)
		end
		clock += COOLDOWN
	end
	check(boss.reward.coins > 0, "stage 57 pays no Coins; the Coins path is untested")
	same(saved(player), THIS_WEEK, total, 1000 * PER_DAY, TODAY, PER_DAY, "after a day of raids")

	-- Spent.
	local fought, before, reported = #fights, totalGranted(), #reports
	send(player, Remotes.Actions.Attempt)
	equal(#fights, fought, "fought past the daily cap")
	equal(totalGranted(), before, "paid past the daily cap")
	equal(#reports, reported, "reported past the daily cap")
	local _, notice = last(player)
	equal(notice and notice.ok, false, "spent notice")

	-- The next day the attempts return and the damage keeps adding up.
	clock = Raid.getResetTime(NOW) + 5
	if Tower.getWeekId(clock) == THIS_WEEK then
		nextDamage = 50
		send(player, Remotes.Actions.Attempt)
		equal(#fights, fought + 1, "no fight on the next day")
		equal(last(player).used, 1, "used on the next day")
		equal(last(player).damage, total + 50, "damage on the next day")
		equal(last(player).best, 1000 * PER_DAY, "best on the next day")
	else
		table.insert(failures, "the fixture's next day is in another week")
	end

	-- The next week the damage starts over.
	clock = Tower.getResetTime(NOW) + 5
	send(player, Remotes.Actions.Refresh)
	equal(last(player).damage, 0, "damage in a new week")
	equal(last(player).best, 0, "best in a new week")
	equal(last(player).used, 0, "used in a new week")
	equal(last(player).weekResetsAt, Tower.getResetTime(clock), "weekly reset in a new week")
	clock = NOW
end

-- The damage is the arena's, clamped to the boss's life; a victory counts like any other fight.
do
	clock = NOW
	for _, case in
		{
			{ damage = math.huge, expect = 0 },
			{ damage = 0 / 0, expect = 0 },
			{ damage = -500, expect = 0 },
			{ damage = "900", expect = 0 },
			{ damage = nil, expect = 0 },
			{ damage = 1e18, expect = Raid.getBoss(30).hp },
		} :: { any }
	do
		local player = join("odd damage", 30, nil)
		nextOutcome = "victory"
		nextDamage = case.damage
		local before = granted.gems
		send(player, Remotes.Actions.Attempt)
		equal(last(player).damage, case.expect, `arena damage {tostring(case.damage)}: counted`)
		equal(last(player).used, 1, `arena damage {tostring(case.damage)}: used`)
		equal(granted.gems - before, Raid.ATTEMPT_GEMS, `arena damage {tostring(case.damage)}: Gems`)
	end
end

-- A fight that never ran spends nothing.
do
	clock = NOW
	local player = join("busy arena", 30, nil)
	local before, reported = totalGranted(), #reports
	for _, outcome in { false, "interrupted", 7 } :: { any } do
		nextOutcome = if outcome == false then nil else outcome
		nextDamage = 5000
		send(player, Remotes.Actions.Attempt)
		local snapshot, notice = last(player)
		equal(snapshot.used, 0, `outcome {tostring(outcome)}: used`)
		equal(snapshot.damage, 0, `outcome {tostring(outcome)}: damage`)
		equal(snapshot.cooldownEndsAt, 0, `outcome {tostring(outcome)}: cooldown`)
		equal(snapshot.fighting, false, `outcome {tostring(outcome)}: fighting`)
		equal(notice and notice.ok, false, `outcome {tostring(outcome)}: notice`)
	end
	equal(totalGranted(), before, "an unfought raid was paid")
	equal(#reports, reported, "an unfought raid was reported")
	nextOutcome = "defeat"
end

-- One fight at a time; the snapshot says so while it runs.
do
	clock = NOW
	local player = join("re-entrant", 30, nil)
	local fought = #fights
	local sawFighting = false
	nextDamage = 100
	duringFight = function()
		duringFight = nil
		sawFighting = last(player).fighting == true
		send(player, Remotes.Actions.Attempt)
		send(player, Remotes.Actions.Refresh)
	end
	send(player, Remotes.Actions.Attempt)
	duringFight = nil
	check(sawFighting, "the snapshot during a fight does not say fighting")
	equal(#fights, fought + 1, "a second fight started during the first")
	equal(last(player).used, 1, "used after a re-entrant attempt")
	equal(last(player).damage, 100, "damage after a re-entrant attempt")
end

-- A player who leaves mid-fight is neither paid nor recorded.
do
	clock = NOW
	local player = join("leaver", 30, nil)
	local before, reported = totalGranted(), #reports
	duringFight = function()
		duringFight = nil
		Players.PlayerRemoving.fire(player)
	end
	nextDamage = 100
	send(player, Remotes.Actions.Attempt)
	duringFight = nil
	equal(totalGranted(), before, "a player who left was paid")
	equal(#reports, reported, "a player who left was reported")
	check(table.find(released, "raid") ~= nil, "the raid section is not released on leave")
end

-- A fight that runs past midnight counts for the day it ended in.
do
	clock = NOW
	local player =
		join("midnight", 30, { weekId = THIS_WEEK, dayId = TODAY, damage = 400, best = 400, used = PER_DAY - 1 })
	duringFight = function()
		duringFight = nil
		clock = Raid.getResetTime(NOW) + 1
	end
	nextDamage = 100
	send(player, Remotes.Actions.Attempt)
	duringFight = nil
	equal(last(player).used, 1, "used after a fight across midnight")
	equal(last(player).damage, 500, "damage after a fight across midnight")
	clock = NOW
end

-- Bad input is dropped.
do
	local player = join("bad input", 30, nil)
	local fought, sent = #fights, #sync.sent
	for _, bad in { 5, true, {}, "Attempt", "attempt ", "Claim", "" } :: { any } do
		send(player, bad)
	end
	send(player)
	send({ Name = "stranger", Parent = Players }, Remotes.Actions.Attempt)
	equal(#fights, fought, "bad input started a fight")
	equal(#sync.sent, sent, "bad input was answered")
end

-- Joint Subjugation: goals and claims -------------------------------------------------------------------------
do
	local goals = Raid.WORLD_GOALS
	check(#goals >= 2, "too few joint goals")
	local previous = 0
	local allGems = 0
	for index, goal in goals do
		check(goal.raids > previous and goal.raids % 1 == 0, `joint goal {index}: raids do not rise`)
		check(goal.gems > 0 and goal.gems % 1 == 0, `joint goal {index}: gems`)
		previous = goal.raids
		allGems += goal.gems
		equal(Raid.worldReached(goal.raids - 1), index - 1, `joint goal {index}: one short`)
		equal(Raid.worldReached(goal.raids), index, `joint goal {index}: reached`)
	end
	check(allGems <= 150, "the joint goals pay more than 150 Gems a week")
	check(goals[#goals].raids <= Raid.WORLD_MAX, "the last goal is past the count's ceiling")
	for _, bad in { false, "9", -5, 0 / 0, {} } :: { any } do
		equal(Raid.readWorldTotal(bad), 0, "a malformed count")
		equal(Raid.worldReached(bad), 0, "a malformed count reaches no goal")
	end
	equal(Raid.readWorldTotal(math.huge), 0, "an infinite count")
	equal(Raid.readWorldTotal(1e12), Raid.WORLD_MAX, "an oversized count")
	equal(Raid.readWorldTotal(12.9), 12, "a fractional count")
	equal(Raid.nextWorldGoal(0), goals[1], "the first goal")
	equal(Raid.nextWorldGoal(goals[1].raids), goals[2], "the second goal")
	equal(Raid.nextWorldGoal(goals[#goals].raids), nil, "no goal after the last")

	local save = Raid.defaultSave()
	equal(save.fights, 0, "default fights")
	equal(save.claimed, 0, "default claimed")
	local gems, claimed = Raid.worldClaim(save, goals[#goals].raids)
	equal(gems, 0, "a player who has not raided claims nothing")
	equal(claimed, 0, "a player who has not raided: claimed")
	save.fights = 1
	gems, claimed = Raid.worldClaim(save, goals[2].raids)
	equal(gems, goals[1].gems + goals[2].gems, "two goals at once")
	equal(claimed, 2, "two goals at once: claimed")
	save.claimed = 2
	gems, claimed = Raid.worldClaim(save, goals[2].raids)
	equal(gems, 0, "nothing new to claim")
	equal(claimed, 2, "nothing new: claimed")
	gems, claimed = Raid.worldClaim(save, goals[#goals].raids * 5)
	equal(claimed, #goals, "every goal: claimed")
	equal(gems, allGems - goals[1].gems - goals[2].gems, "every goal: the rest")

	-- The save: sanitised, and the week ends both numbers.
	local read = Raid.sanitize(
		{ weekId = THIS_WEEK, dayId = TODAY, damage = 5, best = 5, used = 1, fights = 3.7, claimed = 99 },
		NOW
	)
	equal(read.fights, 3, "saved fights")
	equal(read.claimed, #goals, "saved claimed is capped")
	read = Raid.sanitize({ weekId = THIS_WEEK, dayId = TODAY, damage = 5, best = 5, used = 1 }, NOW)
	equal(read.fights, 0, "a save from before the joint goals: fights")
	equal(read.claimed, 0, "a save from before the joint goals: claimed")
	read = Raid.sanitize({ weekId = THIS_WEEK, dayId = TODAY, fights = 1e9, claimed = -1 }, NOW)
	equal(read.fights, Raid.MAX_WEEK_FIGHTS, "oversized fights")
	equal(read.claimed, 0, "negative claimed")
	local rolled = { weekId = THIS_WEEK, damage = 9, best = 9, dayId = TODAY, used = 1, fights = 4, claimed = 2 }
	Raid.rollover(rolled, NOW + DAY)
	equal(rolled.fights, 4, "a new day keeps the week's fights")
	equal(rolled.claimed, 2, "a new day keeps the claims")
	Raid.rollover(rolled, NOW + 7 * DAY)
	equal(rolled.fights, 0, "a new week: fights")
	equal(rolled.claimed, 0, "a new week: claimed")
	Raid.record(rolled, 5)
	equal(rolled.fights, 1, "a recorded raid counts as a fight")
end

-- Joint Subjugation: the shared count and the server --------------------------------------------------------
do
	clock = NOW
	local goals = Raid.WORLD_GOALS
	local key = tostring(THIS_WEEK)
	equal(worldStarts, 1, "the Raid service did not start the shared count once")
	-- Raids fought above are unsent; nothing has touched the store yet.
	local unsent = World.total(NOW)
	check(unsent > 0, "earlier raids were not counted")
	equal(storeCalls.get + storeCalls.update, 0, "the store was called before a round")
	World.sync(NOW)
	equal(storeNames[1], ProgressionStores.current(Raid.WORLD_STORE), "the active release's store")
	equal(worldStore[key], unsent, "the unsent raids were not added")
	equal(World.total(NOW), unsent, "the total after sending")
	-- Nothing to send: a read, which picks up other servers' raids.
	local updates = storeCalls.update
	worldStore[key] = unsent + 4
	World.sync(NOW)
	equal(storeCalls.update, updates, "a round with nothing to send wrote")
	equal(World.total(NOW), unsent + 4, "another server's raids")
	-- A failed round keeps the unsent raids for the next one.
	World.add(NOW)
	storeDown = true
	World.sync(NOW)
	storeDown = false
	equal(World.total(NOW), unsent + 5, "a failed round lost a raid")
	equal(worldStore[key], unsent + 4, "a failed round wrote")
	World.sync(NOW)
	equal(worldStore[key], unsent + 5, "the retried raid")
	equal(World.total(NOW), unsent + 5, "the retried raid was counted twice")
	-- A round that starts while another is out (shutdown during a periodic write) sends nothing twice.
	World.add(NOW)
	World.add(NOW)
	duringUpdate = function()
		equal(World.total(NOW), unsent + 7, "raids being sent left the total")
		World.sync(NOW)
	end
	World.sync(NOW)
	equal(worldStore[key], unsent + 7, "overlapping rounds sent the same raids twice")
	equal(World.total(NOW), unsent + 7, "the total after overlapping rounds")
	-- A raid fought while a round is out is sent by the next one.
	World.add(NOW)
	duringUpdate = function()
		World.add(NOW)
	end
	World.sync(NOW)
	equal(worldStore[key], unsent + 8, "the round sent a raid fought after it began")
	equal(World.total(NOW), unsent + 9, "a raid fought during a round was lost")
	World.sync(NOW)
	equal(worldStore[key], unsent + 9, "the raid fought during a round was not sent")
	worldStore[key] = unsent + 5
	World.sync(NOW)
	-- A malformed or lower stored value never lowers what this server shows.
	worldStore[key] = "broken"
	World.sync(NOW)
	equal(World.total(NOW), unsent + 9, "a malformed stored count")
	-- The store's ceiling.
	worldStore[key] = Raid.WORLD_MAX - 1
	World.add(NOW)
	World.add(NOW)
	World.sync(NOW)
	equal(worldStore[key], Raid.WORLD_MAX, "the count passed its ceiling")
	equal(World.total(NOW), Raid.WORLD_MAX, "the total passed its ceiling")
	-- A new week starts from nothing, under its own key.
	equal(World.total(NOW + 7 * DAY), 0, "a new week's count")
	World.add(NOW + 7 * DAY)
	World.sync(NOW + 7 * DAY)
	equal(worldStore[tostring(THIS_WEEK + 1)], 1, "a new week's key")
	equal(worldStore[key], Raid.WORLD_MAX, "the old week's key was rewritten")

	-- Back in this week, with a known count just short of the first goal.
	worldStore[key] = goals[1].raids - 1
	World.total(NOW)
	World.sync(NOW)
	equal(World.total(NOW), goals[1].raids - 1, "the count for the claim tests")

	-- A player who has not raided this week cannot claim, whatever the count.
	local idle = join("idle", 40, nil)
	equal(last(idle).worldTotal, goals[1].raids - 1, "snapshot: the shared count")
	equal(last(idle).fights, 0, "snapshot: fights")
	equal(last(idle).claimed, 0, "snapshot: claimed")
	local before = granted.gems
	send(idle, Remotes.Actions.Claim)
	local _, notice = last(idle)
	equal(notice and notice.ok, false, "an idle claim's notice")
	equal(granted.gems, before, "an idle claim paid")

	-- A raid takes the count to the first goal; the claim pays it once.
	local player = join("joint", 40, nil)
	nextOutcome, nextDamage = "defeat", 100
	send(player, Remotes.Actions.Attempt)
	equal(last(player).fights, 1, "a raid: fights")
	equal(last(player).worldTotal, goals[1].raids, "a raid adds to the shared count")
	before = granted.gems
	send(player, Remotes.Actions.Claim, 9999, { gems = 1e6 })
	local snapshot
	snapshot, notice = last(player)
	equal(notice and notice.ok, true, "a claim's notice")
	equal(granted.gems - before, goals[1].gems, "the first goal's Gems")
	equal(snapshot.claimed, 1, "a claim: claimed")
	equal(saved(player).claimed, 1, "a claim is saved")
	equal(saved(player).fights, 1, "the week's fights are saved")
	send(player, Remotes.Actions.Claim)
	_, notice = last(player)
	equal(notice and notice.ok, false, "a second claim's notice")
	equal(granted.gems - before, goals[1].gems, "a second claim paid")

	-- The idle player still gets nothing; after a raid they get the goal too.
	send(idle, Remotes.Actions.Claim)
	equal(granted.gems - before, goals[1].gems, "an idle player was paid after the goal")

	-- Two more goals reached at once are paid together.
	World.sync(NOW)
	worldStore[key] = goals[3].raids
	World.sync(NOW)
	before = granted.gems
	send(player, Remotes.Actions.Claim)
	equal(granted.gems - before, goals[2].gems + goals[3].gems, "two goals paid together")
	equal(last(player).claimed, 3, "two goals: claimed")

	-- A wallet that refuses leaves the goal unclaimed.
	worldStore[key] = goals[#goals].raids
	World.sync(NOW)
	local economy = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grant = economy:FindFirstChild("GrantGems")
	local real = grant.OnInvoke
	grant.OnInvoke = function(): boolean
		return false
	end
	local warned = #failures
	send(player, Remotes.Actions.Claim)
	grant.OnInvoke = real
	check(#failures > warned, "a refused joint reward did not warn")
	while #failures > warned do
		table.remove(failures)
	end
	_, notice = last(player)
	equal(notice and notice.ok, false, "a refused claim's notice")
	equal(last(player).claimed, 3, "a refused claim was marked claimed")
	before = granted.gems
	send(player, Remotes.Actions.Claim)
	equal(granted.gems - before, goals[#goals].gems, "the retried claim")
	equal(last(player).claimed, #goals, "every goal claimed")

	-- Next week nothing carries over.
	clock = NOW + 7 * DAY
	before = granted.gems
	send(player, Remotes.Actions.Claim)
	equal(granted.gems, before, "a claim in a new week paid")
	equal(last(player).claimed, 0, "a new week: snapshot claimed")
	equal(last(player).fights, 0, "a new week: snapshot fights")
	equal(last(player).worldTotal, 0, "a new week: snapshot count")
	clock = NOW

	local world = fs.readFile("src/ServerScriptService/RaidWorld.luau")
	check(string.find(world, "UpdateAsync", 1, true) ~= nil, "the shared count is not added atomically")
	check(string.find(world, "SetAsync", 1, true) == nil, "the shared count is overwritten")
	check(string.find(world, "BindToClose", 1, true) ~= nil, "unsent raids are not sent at shutdown")
	check(
		string.find(world, "while inFlight > 0 and os.clock() < deadline do", 1, true) ~= nil,
		"shutdown does not wait for a round that is still out"
	)
	check(Raid.WORLD_SYNC_SECONDS >= 30, "the shared count is synced too often for the data store budget")
end

-- The new Manhwa entry uses the same legacy raid and weekly accounting.
do
	local progress = TowerCampaign.createDefault()
	for index = 1, Raid.MANHWA_UNLOCK_STAGE do
		progress.clearedStages[TowerCampaign.Stages[index].id] = true
	end
	local incomplete = TowerCampaign.createDefault()
	incomplete.clearedStages = table.clone(progress.clearedStages)
	incomplete.clearedStages.world_eleceed_2 = nil
	local live = join("just below Manhwa entry", 0, nil, incomplete)
	equal(last(live).highestStage, 0, "Eleceed Act 1 does not unlock")
	incomplete.clearedStages.world_eleceed_2 = true
	incomplete.clearedStages.world_boxer_3 = nil
	local sparse = join("missing earlier Normal act", 19, nil, incomplete)
	local fought = #fights
	send(sparse, Remotes.Actions.Attempt)
	equal(#fights, fought, "an isolated Eleceed Act 2 clear does not unlock")
	live.attributes[TowerCampaign.CLEARED_THROUGH_ATTRIBUTE] = Raid.MANHWA_UNLOCK_STAGE
	live.onProgressChanged()
	equal(last(live).highestStage, Raid.UNLOCK_STAGE, "live Normal milestone pushes the unlocked board")

	local old = join("old Stage 20 player", 20, nil)
	local mixed = join("advanced legacy with Manhwa", 37, nil, progress)
	equal(last(old).highestStage, 20, "legacy Stage 20 still unlocks without Manhwa")
	equal(last(mixed).highestStage, 37, "the previous legacy rotation takes precedence")

	local past = { weekId = THIS_WEEK, dayId = TODAY, used = 1, fights = 1, damage = 300, best = 300 }
	local entry = join("saved Manhwa entrant", 0, past, progress)
	local snapshot = last(entry)
	equal(snapshot.highestStage, Raid.UNLOCK_STAGE, "Manhwa join uses the Stage 20 raid")
	equal(snapshot.used, 1, "unlock preserves an already used attempt")
	equal(entry.attributes[Storyline.STAGE_ATTRIBUTE], 0, "Raid does not write real legacy progress")
	local fields = 0
	for _ in snapshot do
		fields += 1
	end
	equal(fields, 11, "raid snapshot keeps the existing shape")

	local boss = Raid.getBoss(20)
	local grants, worldTotal = table.clone(granted), snapshot.worldTotal
	nextOutcome = "interrupted"
	send(entry, Remotes.Actions.Attempt)
	equal(last(entry).used, 1, "interruption does not spend the attempt")
	equal(last(entry).damage, 300, "interruption does not change weekly damage")
	equal(last(entry).cooldownEndsAt, 0, "interruption does not spend the cooldown")
	equal(last(entry).worldTotal, worldTotal, "interruption does not count toward the world total")
	for currency, amount in grants do
		equal(granted[currency], amount, `interruption does not pay {currency}`)
	end

	nextOutcome, nextDamage = "timeout", 555
	send(entry, Remotes.Actions.Attempt, Tower.getWeekId(clock), { bossStage = 125, damage = boss.hp })
	equal(#fights, fought + 2, "only the Manhwa entrant's eligible attempts reach the arena")
	local encounter = fights[#fights]
	local enemy = encounter.enemies[1]
	equal(encounter.stage, 20, "Manhwa entry fights the existing Stage 20 encounter")
	equal(enemy.id, boss.templates[1].id, "Manhwa entry keeps the legacy boss")
	equal(enemy.maxHp, boss.hp, "Manhwa entry keeps the legacy life")
	equal(enemy.def, 0, "Manhwa entry keeps zero Defense")
	equal(#encounter.enemies, 1, "Manhwa entry does not add escorts")
	snapshot = last(entry)
	equal(snapshot.damage, 855, "the arena damage adds to the original weekly total")
	equal(snapshot.best, 555, "best damage still comes from the arena")
	equal(snapshot.used, PER_DAY, "same daily cap after the retry")
	equal(snapshot.cooldownEndsAt, clock + COOLDOWN, "same cooldown after the retry")
	equal(snapshot.worldTotal, worldTotal + 1, "same one-raid contribution to the world total")
	equal(reports[#reports].board, Raid.BOARD_ID, "same Raid board")
	equal(reports[#reports].score, Raid.boardScore(855), "same weekly damage score")
	for currency, amount in boss.reward do
		equal(
			granted[currency] - grants[currency],
			if currency == "spiritIron" then 0 else amount,
			`same Stage 20 payout for {currency}`
		)
	end

	local savedRaid = saved(entry)
	Players.PlayerRemoving.fire(entry)
	equal(entry.onProgressChanged, nil, "Raid disconnects live progress tracking on leave")
	local rejoin = join("Manhwa entrant reconnects", 0, savedRaid, progress)
	equal(last(rejoin).highestStage, 20, "saved Manhwa progress restores eligibility on rejoin")
	equal(last(rejoin).used, PER_DAY, "reconnect does not reset spent attempts")
	equal(last(rejoin).damage, 855, "reconnect preserves weekly damage")
end

-- Weekly identities retain the exact tier combat and reward inputs across versions.
do
	local appearances = {}
	for week = THIS_WEEK, THIS_WEEK + 6 do
		local variant = Raid.getBoss(20, week)
		local key = Sprites.GetExactKey(variant.bossName)
		check(key ~= nil and Sprites.Sprites[key] ~= nil, "weekly variant resolves to uploaded roster art")
		check(
			variant.variantWorld ~= nil and not appearances[variant.bossName],
			"each of the seven weeks has a distinct world roster identity"
		)
		appearances[variant.bossName] = true
		equal(Raid.getBoss(20, week + 7).bossName, variant.bossName, "the weekly rotation repeats")
		for _, stage in { 20, 35, 75, Storyline.STAGE_COUNT } do
			local legacy = Raid.getBoss(stage)
			local updated = Raid.getBoss(stage, week)
			local before, after = legacy.templates[1], updated.templates[1]
			equal(updated.bossName, variant.bossName, "all eligible tiers share the same identity for a week")
			equal(after.name, variant.bossName, "the Arena receives the weekly identity")
			equal(updated.hp, legacy.hp, "weekly variant has the same Raid HP")
			equal(updated.weakness, legacy.weakness, "weekly variant has the same combat counter")
			for key, value in before do
				if key ~= "name" then
					equal(after[key], value, `stage {stage} week {week}: unchanged combat {key}`)
				end
			end
			equal(Techniques.get(after.id, true), Techniques.get(before.id, true), "boss technique is identical")
			for currency, value in legacy.reward do
				equal(updated.reward[currency], value, `stage {stage}: unchanged {currency} payout`)
			end
		end
	end

	local CombatPassives = load(ReplicatedStorage.Shared.HeroPassives)
	local LineupBattleSquad = load(ServerScriptService.Lineup.LineupBattleSquad)
	local function fightVariant(template, squad, arenaLevel, seed)
		local allies = Battle.buildSquad(squad, arenaLevel)
		local enemies = Battle.buildSquad({ template }, 1)
		local enemy = enemies[1]
		enemy.side, enemy.uid, enemy.isBoss = "enemy", "e1", true
		local battle = Battle.newBattle(allies, enemies)
		local passives = CombatPassives.applyToSquad(allies, {}, arenaLevel)
		CombatPassives.attach(battle, passives)
		local randomState = seed
		local function random()
			randomState = (randomState * 48271) % 2147483647
			return randomState / 2147483647
		end
		for round = 1, Battle.STORY_ROUND_CAP do
			battle.round = round
			CombatPassives.onRoundStart(battle, passives)
			for _, actor in Battle.turnOrder(battle) do
				local skip, _, beforeHp = CombatPassives.beforeAct(battle, passives, actor)
				if not skip then
					local action = Battle.act(battle, actor, random)
					if action then
						local extra = CombatPassives.afterAct(battle, passives, actor, action, beforeHp)
						for _ = 1, CombatPassives.MAX_EXTRA_ACTIONS_PER_TURN do
							if not extra or Battle.outcome(battle) or actor.hp <= 0 then
								break
							end
							local bonusHp = {}
							for _, unit in battle.units do
								bonusHp[unit.uid] = unit.hp
							end
							local bonus = Battle.act(battle, actor, random)
							if not bonus then
								break
							end
							extra = CombatPassives.afterAct(battle, passives, actor, bonus, bonusHp)
						end
					end
				end
				if Battle.outcome(battle) then
					break
				end
			end
			if Battle.outcome(battle) then
				break
			end
		end
		return enemy.maxHp - math.max(enemy.hp, 0), Battle.outcome(battle) or "timeout", battle.round
	end
	for _, ids in { Heroes.STARTERS, Heroes.RIFT_STARTERS } do
		local heroStats = {}
		for _, id in ids do
			heroStats[id] = Heroes.computeStats(id, 1, 1)
		end
		local squad = LineupBattleSquad.build(ids, heroStats)
		local basePower = 0
		for _, unit in Battle.buildSquad(squad, 1) do
			basePower += Battle.unitPower(unit)
		end
		for _, stage in { 20, 35, 75 } do
			local power = Storyline.recommendedPower(stage)
			local level = math.max(1, math.floor(math.log(power / basePower) / math.log(Battle.LEVEL_STAT_GROWTH)) + 1)
			for _, seed in { 7919, 15838, 23757 } do
				local damage, outcome, rounds = fightVariant(Raid.getBoss(stage).templates[1], squad, level, seed)
				for week = THIS_WEEK, THIS_WEEK + 6 do
					local variant = Raid.getBoss(stage, week).templates[1]
					local newDamage, newOutcome, newRounds = fightVariant(variant, squad, level, seed)
					equal(newDamage, damage, "weekly appearance preserves raw ranked damage for the same fight")
					equal(newOutcome, outcome, "weekly appearance preserves the seeded outcome")
					equal(newRounds, rounds, "weekly appearance preserves the seeded round count")
				end
			end
		end
	end
end

-- A fight retains its start-week variant even when its score is credited after the weekly reset.
do
	local boundary = Tower.getResetTime(NOW)
	clock = boundary - 1
	local entrant = join("weekly variant rolls while fighting", 20, nil)
	local startWeek = Tower.getWeekId(clock)
	local newWeek = Tower.getWeekId(boundary)
	local original = Raid.getBoss(20, startWeek).bossName
	local newBoss = Raid.getBoss(20, newWeek).bossName
	check(original ~= newBoss, "weekly boundary chooses a different boss identity")
	duringFight = function()
		duringFight = nil
		local run = fights[#fights]
		equal(run.enemies[1].name, original, "fight starts with the scheduled weekly variant")
		equal(last(entrant).weekResetsAt, boundary, "in-flight snapshot gives the server reset")
		clock = boundary + 1
		equal(run.enemies[1].name, original, "the live enemy keeps its identity at rollover")
	end
	nextOutcome, nextDamage = "timeout", 321
	send(entrant, Remotes.Actions.Attempt, startWeek)
	equal(last(entrant).damage, 321, "completed fight contributes in its ending week")
	equal(last(entrant).used, 1, "completed fight spends one attempt in its ending day")
	equal(last(entrant).weekResetsAt, Tower.getResetTime(clock), "new snapshot identifies the next weekly variant")
	clock += COOLDOWN
	local reportsBefore, fightsBefore, grantsBefore = #reports, #fights, totalGranted()
	local current = last(entrant)
	for _, invalid in { startWeek, newWeek + 1, newWeek + 0.5, tostring(newWeek), false, {}, math.huge, 0 / 0 } do
		send(entrant, Remotes.Actions.Attempt, invalid)
		local refreshed, notice = last(entrant)
		check(notice and notice.ok == false, "stale or malformed expected week returns a refusal")
		equal(refreshed.weekResetsAt, Tower.getResetTime(clock), "refusal includes the new server reset")
		equal(refreshed.used, current.used, "the refused attempt is still available")
		equal(refreshed.cooldownEndsAt, current.cooldownEndsAt, "the refusal preserves the cooldown")
		equal(refreshed.damage, current.damage, "the refusal preserves weekly damage")
		equal(refreshed.worldTotal, current.worldTotal, "the refusal preserves community contribution")
		equal(#fights, fightsBefore, "the refused attempt never enters the arena")
		equal(#reports, reportsBefore, "the refused attempt never updates rank")
		equal(totalGranted(), grantsBefore, "the refused attempt never pays")
	end
	send(entrant, Remotes.Actions.Attempt, newWeek)
	equal(#fights, fightsBefore + 1, "refresh and confirmation allow the immediate retry")
	equal(fights[#fights].enemies[1].name, newBoss, "the current week's confirmation gets the new variant")
	local legacy = join("action-only client after weekly boundary", 20, nil)
	send(legacy, Remotes.Actions.Attempt)
	equal(#fights, fightsBefore + 2, "action-only clients can still start a raid")
	equal(fights[#fights].enemies[1].name, newBoss, "action-only clients receive the server's current variant")
	clock = NOW
end

-- Wiring ----------------------------------------------------------------------------------------------------
do
	local arena = fs.readFile("src/ServerScriptService/AutoBattleService.server.luau")
	check(
		string.find(arena, "encounter%.done%(%s*result%s*,%s*rounds%s*,%s*damage%s*[,)]") ~= nil,
		"the arena does not report damage"
	)
	check(string.find(arena, "return outcome, endedOn, dealt", 1, true) ~= nil, "RunStoryline does not return damage")
	check(
		string.find(arena, "damage += math.max(enemy.maxHp - math.max(enemy.hp, 0), 0)", 1, true) ~= nil,
		"the arena's damage is not the life the enemies lost"
	)
	local boards = fs.readFile("src/ServerScriptService/Leaderboards/Leaderboards.server.luau")
	check(
		string.find(boards, "service.report(userId, RaidConfig.BOARD_ID, RaidConfig.boardScore(raid.damage))", 1, true)
			~= nil,
		"the raid board is not refilled from the profile on join"
	)
	local panel = fs.readFile("src/StarterPlayer/StarterPlayerScripts/RaidUI.client.luau")
	local _, fires = string.gsub(panel, "actionRemote:FireServer%(", "")
	local _, refreshes = string.gsub(panel, "actionRemote:FireServer%(Actions%.Refresh%)", "")
	local _, attempts = string.gsub(panel, "actionRemote:FireServer%(Actions%.Attempt, previewWeek%(s%)%)", "")
	local _, claims = string.gsub(panel, "actionRemote:FireServer%(Actions%.Claim%)", "")
	equal(fires, refreshes + attempts + claims, "the panel only sends documented raid arguments")
	equal(claims, 1, "panel claim calls")
	equal(attempts, 1, "panel attempt calls")
	check(string.find(panel, 'InfoTip.attachBeside(closeButton, "Raid")', 1, true) ~= nil, "the panel has no info seal")
	local bossStyle = "CombatVFXConfig.resolveStyle(template.faction, template.id, template.name).arc"
	check(
		string.find(panel, "RaidConfig.getBoss(s.highestStage, previewWeek(s))", 1, true) ~= nil
			and string.find(panel, "local template = boss.templates[1]", 1, true) ~= nil
			and string.find(panel, bossStyle, 1, true) ~= nil,
		"the board does not use the selected boss's arena color"
	)
	check(
		string.find(panel, "Weekly Raid variant · Tier {boss.stage}", 1, true) ~= nil
			and string.find(panel, "bossBorder.Color = accent", 1, true) ~= nil
			and string.find(panel, "RaidConfig.formatReward(boss.reward)", 1, true) ~= nil,
		"the boss stage, color and reward do not reach the board"
	)
	local tower = fs.readFile("src/StarterPlayer/StarterPlayerScripts/TowerUI.client.luau")
	check(
		string.find(tower, 'PanelRouter.opener(raidButton, "Raid")', 1, true) ~= nil,
		"the Tower board does not open the raid"
	)
	equal(Remotes.PANEL_NAME, "Raid", "panel name")

	local start = assert(string.find(panel, "local BOARD_SIZE", 1, true))
	local finish = assert(string.find(panel, "local function showNotice", start, true))
	local attemptStart = assert(string.find(panel, "attemptButton.Activated:Connect(function()", finish, true))
	local attemptEnd = assert(string.find(panel, "syncRemote.OnClientEvent:Connect", attemptStart, true))
	local clickSource = string.sub(panel, attemptStart, attemptEnd - 1)
	clickSource = string.gsub(clickSource, "attemptButton%.Activated:Connect", "captureAttempt", 1)
	local activate
	local sent = {}
	local phone, safe = true, roblox.Vector2.new(320, 435)
	local viewNow = NOW
	local raidView = luau.load(string.sub(panel, start, finish - 1) .. clickSource .. [[
		return {
			measure = measureRaid,
			render = function(state)
				snapshot = state
				render()
			end,
			board = board,
			content = content,
			bossName = bossName,
			bossStage = bossStage,
			bossDetail = bossDetail,
			bossReward = bossReward,
			attempt = attemptButton,
			close = closeButton,
			claim = claimButton,
			damage = damageValue,
			joint = jointValue,
		}
	]], {
		debugName = "Raid presentation",
		environment = {
			Color3 = roblox.Color3,
			UDim = roblox.UDim,
			UDim2 = roblox.UDim2,
			Vector2 = roblox.Vector2,
			Enum = roblox.Enum,
			Instance = {
				new = function()
					return {}
				end,
			},
			Colors = {},
			Faces = {},
			TextSize = {},
			UITheme = { Glyphs = { Close = "Close" } },
			Viewport = {
				TOUCH_MIN = 44,
				GAP_MIN = 8,
				isPhone = function()
					return phone
				end,
				safeSize = function()
					return safe
				end,
			},
			Workspace = {
				GetServerTimeNow = function()
					return viewNow
				end,
			},
			RaidConfig = Raid,
			TowerConfig = Tower,
			Actions = Remotes.Actions,
			actionRemote = {
				FireServer = function(_, ...)
					table.insert(sent, { ... })
				end,
			},
			captureAttempt = function(listener)
				activate = listener
			end,
			PANEL_TITLE = "Demon Raid",
			InfoTip = { attachBeside = function() end },
			PanelRouter = {
				backdrop = function()
					return {}
				end,
				hide = function() end,
				isOpen = function()
					return true
				end,
			},
			CombatVFXConfig = {
				resolveStyle = function()
					return { arc = roblox.Color3.new(0, 1, 1) }
				end,
			},
			WebtoonPanel = {
				dress = function()
					return {}
				end,
				button = function() end,
			},
		},
	})()
	for _, fixture in
		{
			{ true, roblox.Vector2.new(320, 435) },
			{ true, roblox.Vector2.new(366, 788) },
			{ true, roblox.Vector2.new(750, 369) },
			{ false, roblox.Vector2.new(800, 600) },
		}
	do
		phone, safe = table.unpack(fixture)
		local room = safe - (if phone then roblox.Vector2.new(16, 88) else roblox.Vector2.new(24, 24))
		local size = raidView.measure(room)
		check(size.X <= room.X and size.Y <= room.Y, "Raid fits in its safe sheet")
		local contentHeight = size.Y + raidView.content.Size.Y.Offset
		check(contentHeight >= 160, "Raid detail list has usable height")
		for _, button in { raidView.attempt, raidView.claim } do
			local width = size.X + raidView.content.Size.X.Offset + button.Parent.Size.X.Offset
			check(width + button.Size.X.Offset >= 44, "Raid action has touch width")
			equal(button.Size.Y.Offset, 44, "Raid action has touch height")
			check(
				button.Position.Y.Offset + button.Size.Y.Offset <= button.Parent.Size.Y.Offset,
				"Raid action fits its card"
			)
		end
		equal(raidView.close.Size.Y.Offset, 44, "Raid Close has touch height")
	end

	raidView.render(nil)
	check(not raidView.attempt.Active and not raidView.claim.Active, "loading raid does not enable either action")
	local viewState = {
		highestStage = Raid.UNLOCK_STAGE - 1,
		damage = 1e5,
		best = 40000,
		used = 0,
		fights = 0,
		claimed = 0,
		worldTotal = Raid.WORLD_GOALS[2].raids,
		cooldownEndsAt = 0,
		resetsAt = Raid.getResetTime(NOW),
		weekResetsAt = Tower.getResetTime(NOW),
		fighting = false,
	}
	raidView.render(viewState)
	check(
		not raidView.attempt.Active and not raidView.claim.Active,
		"locked Raid and unearned community goals are inactive"
	)
	equal(
		raidView.bossDetail.Text,
		`Clear Eleceed Act 2 or Legacy Campaign Stage {Raid.UNLOCK_STAGE}`,
		"locked Raid board explains both paths with player-facing campaign names"
	)
	viewState.highestStage = Raid.UNLOCK_STAGE
	viewState.fights = 1
	raidView.render(viewState)
	local boss = Raid.getBoss(viewState.highestStage, Tower.getWeekId(viewState.weekResetsAt - 1))
	equal(raidView.bossName.Text, boss.bossName, "real boss name reaches the preview")
	equal(raidView.bossStage.Text, "Weekly Raid variant · Tier 20", "weekly identity is presented as a Raid variant")
	check(
		string.find(raidView.bossDetail.Text, Raid.formatDamage(boss.hp), 1, true) ~= nil,
		"personal boss HP is shown"
	)
	check(
		string.find(raidView.bossReward.Text, Raid.formatReward(boss.reward), 1, true) ~= nil,
		"per-attempt payout is shown"
	)
	equal(raidView.damage.Text, Raid.formatDamage(viewState.damage), "weekly damage remains personal")
	check(
		string.find(raidView.joint.Text, tostring(viewState.worldTotal), 1, true) ~= nil,
		"community card uses server fight count"
	)
	check(raidView.attempt.Selectable and raidView.claim.Selectable, "eligible actions are keyboard/gamepad selectable")
	local originalBoundary = viewState.weekResetsAt
	assert(activate)()
	equal(#sent, 1, "an eligible activation sends one request")
	equal(sent[1][1], Remotes.Actions.Attempt, "an eligible activation sends the Attempt action")
	equal(sent[1][2], Tower.getWeekId(originalBoundary - 1), "an eligible activation confirms the displayed week")
	viewNow = originalBoundary
	assert(activate)()
	equal(#sent, 1, "a click between heartbeats at reset sends no stale attempt")
	raidView.render(viewState)
	equal(raidView.bossName.Text, boss.bossName, "client waits for the authoritative reset snapshot")
	equal(raidView.attempt.Text, "Updating raid boss…", "expired preview explains the disabled attempt")
	check(
		not raidView.attempt.Active and not raidView.attempt.Selectable,
		"expired attempt is disabled for touch and focus"
	)
	viewState.weekResetsAt = Tower.getResetTime(viewNow)
	raidView.render(viewState)
	equal(
		raidView.bossName.Text,
		Raid.getBoss(20, Tower.getWeekId(viewNow)).bossName,
		"new server snapshot advances the preview"
	)
	check(raidView.attempt.Active and raidView.attempt.Selectable, "refreshed preview restores touch and focus")
	assert(activate)()
	equal(#sent, 2, "the new week can be attempted after the server responds")
	equal(sent[2][2], Tower.getWeekId(viewNow), "the new attempt confirms the freshly displayed week")
	viewNow, viewState.weekResetsAt = NOW, originalBoundary
	viewState.fighting = true
	raidView.render(viewState)
	check(not raidView.attempt.Active and not raidView.claim.Active, "in-progress raid disables both actions")
	viewState.fighting = false
	viewState.used = Raid.ATTEMPTS_PER_DAY
	viewState.claimed = 2
	raidView.render(viewState)
	check(
		not raidView.attempt.Selectable and not raidView.claim.Selectable,
		"spent and already claimed actions leave focus"
	)
end

if #failures > 0 then
	for index, failure in failures do
		if index > 40 then
			break
		end
		print("FAIL " .. failure)
	end
	print(`raid: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`raid: {PER_DAY} raids a day against a boss with {Raid.HP_SCALE}x life, {checks} checks`)
print("raid: OK")
