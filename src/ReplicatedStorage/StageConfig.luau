--!strict

-- Story Stage progression and idle spoils tuning. StageService (server) owns the saved state and every grant;
-- clients only use these helpers to preview the pot between syncs.
--
-- Idle spoils: while the squad farms its current stage (highestCleared + 1), one mob cycle every
-- CYCLE_SECONDS adds Coins and Hero (squad) XP, and every IRON_CYCLES_PER_CACHE cycles adds one Spirit Iron
-- cache worth one idle-wave Spirit Iron drop. Accrual runs from a saved os.time() mark, so time offline counts,
-- and the whole uncollected pot is capped at IDLE_CAP_SECONDS.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BattleConfig = require(ReplicatedStorage.BattleConfig)
local EconomyConfig = require(ReplicatedStorage.EconomyConfig)

-- Uncollected spoils. Amounts are fractional; collection grants whole units and carries the remainder.
export type Pot = {
	seconds: number,
	coins: number,
	xp: number,
	ironCaches: number,
}

-- Saved as the optional profile key `stages`.
export type SaveData = {
	highestCleared: number,
	squadLevel: number,
	squadXp: number,
	idleMark: number, -- os.time() the live accrual runs from; 0 = not started yet
	bank: Pot, -- spoils accrued at earlier stages (settled whenever the farm stage advances)
	swiftDay: number, -- UTC day of the last Swift Hunt; 0 = never
	fateDay: number, -- 奇遇 UTC day of the last chance encounter; 0 = never
}

-- 奇遇 One chance encounter: `minutes` of the farm stage's Coins, and some Gems for the rarer ones.
export type Encounter = { name: string, minutes: number, gems: number }

export type Rewards = {
	coins: number,
	xp: number,
	ironCaches: number,
	spiritIron: number,
}

local StageConfig = {
	IDLE_CAP_SECONDS = 8 * 60 * 60,
	-- The most the Dao Tree may raise the cap to; stored pots are clamped to it.
	MAX_IDLE_CAP_SECONDS = 24 * 60 * 60,
	CYCLE_SECONDS = 60,
	IRON_CYCLES_PER_CACHE = 10,
	MIN_COLLECT_SECONDS = 60,
	-- The most one chest holds. StoryEconomyBridge.GrantCoins refuses a grant over 1e12, and a refused grant
	-- leaves the whole chest uncollected, so the chest stops filling at that amount instead.
	MAX_POT_COINS = 1e12,
	-- Caches are granted in one call, so this only has to keep the number exact; it is far above 8h of caches
	-- at the largest Dao Seal multiplier (about 5e8).
	MAX_POT_IRON_CACHES = 1e12,
	-- 速戰 Swift Hunt: once a UTC day the chest gains this much farming at once, over its limit.
	SWIFT_SECONDS = 2 * 60 * 60,
	SECONDS_PER_DAY = 86400,
	-- 奇遇 Chance encounter: the first chest of a UTC day that holds this much time also pays one of the
	-- ENCOUNTERS, picked by `encounterFor`.
	ENCOUNTER_MIN_SECONDS = 30 * 60,
	ENCOUNTERS = {
		{ name = "Old Beggar's Palm", minutes = 120, gems = 0 },
		{ name = "Escort's Gratitude", minutes = 180, gems = 0 },
		{ name = "Hidden Cave Cache", minutes = 240, gems = 0 },
		{ name = "Wandering Physician", minutes = 150, gems = 0 },
		{ name = "Cliffside Manual", minutes = 60, gems = 5 },
		{ name = "Hermit's Pointer", minutes = 60, gems = 5 },
		{ name = "Spirit Spring", minutes = 60, gems = 8 },
		{ name = "Thousand-Year Ginseng", minutes = 60, gems = 10 },
	} :: { Encounter },
	-- Share of one live idle wave's XP earned per idle cycle.
	XP_SHARE = 0.25,

	MAX_STAGE = 1e6,
	MAX_LEVEL = 1e4,
	MAX_AMOUNT = 1e15,
}

function StageConfig.farmStage(highestCleared: number): number
	return math.max(0, math.floor(highestCleared)) + 1
end

function StageConfig.coinsPerCycle(stage: number): number
	return 2 + math.max(1, math.floor(stage))
end

function StageConfig.xpPerCycle(stage: number): number
	return BattleConfig.idleWaveRewards(math.max(1, math.floor(stage)), 1).xp * StageConfig.XP_SHARE
end

function StageConfig.spiritIronPerCache(stage: number): number
	return EconomyConfig.getWaveReward(stage)
end

function StageConfig.emptyPot(): Pot
	return { seconds = 0, coins = 0, xp = 0, ironCaches = 0 }
end

function StageConfig.capSeconds(extraSeconds: number?): number
	local extra = if extraSeconds and extraSeconds == extraSeconds then math.max(0, extraSeconds) else 0
	return math.min(StageConfig.IDLE_CAP_SECONDS + extra, StageConfig.MAX_IDLE_CAP_SECONDS)
end

-- `pot` plus `seconds` more farming at `stage`, stopping once the pot holds the cap: IDLE_CAP_SECONDS plus
-- `extraCapSeconds` (Dao Tree). `multiplier` (Dao Seals, default 1) scales what the new seconds earn.
function StageConfig.extendPot(
	pot: Pot,
	stage: number,
	seconds: number,
	multiplier: number?,
	extraCapSeconds: number?
): Pot
	local live = math.clamp(seconds, 0, math.max(0, StageConfig.capSeconds(extraCapSeconds) - pot.seconds))
	local cycles = live / StageConfig.CYCLE_SECONDS * math.max(1, multiplier or 1)
	return {
		seconds = pot.seconds + live,
		coins = math.min(pot.coins + cycles * StageConfig.coinsPerCycle(stage), StageConfig.MAX_POT_COINS),
		xp = pot.xp + cycles * StageConfig.xpPerCycle(stage),
		ironCaches = math.min(
			pot.ironCaches + cycles / StageConfig.IRON_CYCLES_PER_CACHE,
			StageConfig.MAX_POT_IRON_CACHES
		),
	}
end

function StageConfig.dayId(now: unknown): number
	if type(now) ~= "number" or now ~= now or now < 0 or now == math.huge then
		return 0
	end
	return math.floor(now / StageConfig.SECONDS_PER_DAY)
end

-- True when the day's Swift Hunt is still unused. A hunt made on a server already past midnight counts
-- for that day on a server still before it.
function StageConfig.swiftReady(save: SaveData, now: number): boolean
	local today = StageConfig.dayId(now)
	return today > 0 and save.swiftDay < today
end

-- 奇遇 True when a chest holding `seconds` of spoils, collected at `now`, meets the day's chance encounter.
function StageConfig.encounterReady(save: SaveData, seconds: number, now: number): boolean
	local today = StageConfig.dayId(now)
	return today > 0 and save.fateDay < today and seconds >= StageConfig.ENCOUNTER_MIN_SECONDS
end

-- 奇遇 The encounter a player meets on a day: the same for one player all day, different between players.
function StageConfig.encounterFor(userId: unknown, now: number): Encounter
	local id = if type(userId) == "number"
			and userId == userId
			and math.abs(userId) < 1e15
		then math.floor(math.abs(userId))
		else 0
	local index = (StageConfig.dayId(now) * 7 + id) % #StageConfig.ENCOUNTERS
	return StageConfig.ENCOUNTERS[index + 1]
end

-- 奇遇 The Coins an encounter pays at `stage`: its minutes of that stage's idle Coins.
function StageConfig.encounterCoins(encounter: Encounter, stage: number): number
	return math.floor(encounter.minutes * 60 / StageConfig.CYCLE_SECONDS) * StageConfig.coinsPerCycle(stage)
end

-- `pot` plus SWIFT_SECONDS of farming at `stage`. The chest's time does not move (past the least a chest
-- needs to be collected), so its limit does not cut the hunt short and the chest fills on as before.
function StageConfig.swiftPot(pot: Pot, stage: number, multiplier: number?): Pot
	local cycles = StageConfig.SWIFT_SECONDS / StageConfig.CYCLE_SECONDS * math.max(1, multiplier or 1)
	return {
		seconds = math.max(pot.seconds, StageConfig.MIN_COLLECT_SECONDS),
		coins = math.min(pot.coins + cycles * StageConfig.coinsPerCycle(stage), StageConfig.MAX_POT_COINS),
		xp = pot.xp + cycles * StageConfig.xpPerCycle(stage),
		ironCaches = math.min(
			pot.ironCaches + cycles / StageConfig.IRON_CYCLES_PER_CACHE,
			StageConfig.MAX_POT_IRON_CACHES
		),
	}
end

-- The full uncollected pot at `now` (os.time()).
function StageConfig.computePot(save: SaveData, now: number, multiplier: number?, extraCapSeconds: number?): Pot
	local elapsed = if save.idleMark > 0 then now - save.idleMark else 0
	local stage = StageConfig.farmStage(save.highestCleared)
	return StageConfig.extendPot(save.bank, stage, elapsed, multiplier, extraCapSeconds)
end

-- Whole-unit rewards for a pot; Spirit Iron caches pay out at `stage`'s idle-wave rate.
function StageConfig.toRewards(pot: Pot, stage: number): Rewards
	local caches = math.floor(pot.ironCaches + 1e-6)
	return {
		coins = math.floor(pot.coins + 1e-6),
		xp = math.floor(pot.xp + 1e-6),
		ironCaches = caches,
		spiritIron = caches * StageConfig.spiritIronPerCache(stage),
	}
end

function StageConfig.isCapped(pot: Pot): boolean
	return pot.seconds >= StageConfig.IDLE_CAP_SECONDS
end

function StageConfig.createDefault(): SaveData
	return {
		highestCleared = 0,
		squadLevel = 1,
		squadXp = 0,
		idleMark = 0,
		bank = StageConfig.emptyPot(),
		swiftDay = 0,
		fateDay = 0,
	}
end

local function readNumber(value: unknown, fallback: number, minValue: number, maxValue: number): number
	if typeof(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		return fallback
	end
	return math.clamp(value :: number, minValue, maxValue)
end

local function readInteger(value: unknown, fallback: number, minValue: number, maxValue: number): number
	return math.floor(readNumber(value, fallback, minValue, maxValue))
end

function StageConfig.sanitizePot(raw: unknown): Pot
	local data: { [string]: unknown } = if typeof(raw) == "table" then raw :: any else {}
	return {
		seconds = readNumber(data.seconds, 0, 0, StageConfig.MAX_IDLE_CAP_SECONDS),
		coins = readNumber(data.coins, 0, 0, StageConfig.MAX_POT_COINS),
		xp = readNumber(data.xp, 0, 0, StageConfig.MAX_AMOUNT),
		ironCaches = readNumber(data.ironCaches, 0, 0, StageConfig.MAX_POT_IRON_CACHES),
	}
end

function StageConfig.sanitize(raw: unknown): SaveData
	local data: { [string]: unknown } = if typeof(raw) == "table" then raw :: any else {}
	return {
		highestCleared = readInteger(data.highestCleared, 0, 0, StageConfig.MAX_STAGE),
		squadLevel = readInteger(data.squadLevel, 1, 1, StageConfig.MAX_LEVEL),
		squadXp = readNumber(data.squadXp, 0, 0, StageConfig.MAX_AMOUNT),
		idleMark = readInteger(data.idleMark, 0, 0, StageConfig.MAX_AMOUNT),
		bank = StageConfig.sanitizePot(data.bank),
		swiftDay = readInteger(data.swiftDay, 0, 0, StageConfig.MAX_AMOUNT),
		fateDay = readInteger(data.fateDay, 0, 0, StageConfig.MAX_AMOUNT),
	}
end

return StageConfig
