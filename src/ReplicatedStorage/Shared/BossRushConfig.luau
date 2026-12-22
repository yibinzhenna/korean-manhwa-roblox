--!strict

-- Boss Rush: a daily gauntlet of RUNG_COUNT legacy story bosses, each stronger than it was in the story.
-- The Boss Rush service (server) owns the saved state, the cooldown, the fights and
-- every grant; clients only read these definitions to render the panel.
--
-- The day: `getDayId(now)` is the whole number of UTC days since the Unix epoch, from the server's os.time().
-- There is no reset job: `rollover` is applied lazily, on load and on every request.
--
-- The bosses: the last WINDOW story stages at the player's rotation level are cut into RUNG_COUNT equal bands, oldest
-- first. Rung r fights one stage from band r, picked by the day id, so the three bosses change from day to
-- day and the last rung is always among the player's newest clears. The squad is the story stage's own
-- (StorylineConfig.buildEnemyTemplates) with HP and ATK x RUNG_SCALE[r].
--
-- The reward: REWARD_SHARE[r] of that stage's first-clear Coins and Spirit Iron, plus fixed Gems and Edicts
-- per rung (RUNG_GEMS, RUNG_EDICTS). tools/verify/bossrush.luau holds a whole day's rush under one first
-- clear of the player's highest stage in Coins and Spirit Iron.

local BattleConfig = require(script.Parent.Parent.BattleConfig)
local StorylineConfig = require(script.Parent.StorylineConfig)
local TowerCampaignConfig = require(script.Parent.TowerCampaignConfig)

local LEGACY_UNLOCK_STAGE = 10
local MANHWA_UNLOCK_STAGE = assert(TowerCampaignConfig.getStage("world_lookism_6"))

export type Reward = {
	coins: number,
	gems: number,
	edicts: number,
	spiritIron: number,
}

export type Rung = {
	rung: number,
	-- The Storyline stage whose boss and squad are fought.
	stage: number,
	bossName: string,
	-- 相剋 "Weak: Mount Hua": the sect that counters the boss (BattleConfig.counterHint); nil when none does.
	weakness: string?,
	-- Sum of BattleConfig.unitPower over `templates`.
	power: number,
	templates: { BattleConfig.UnitTemplate },
	reward: Reward,
}

-- Saved as the optional profile key `bossRush`.
export type SaveData = {
	dayId: number, -- 0 = never played
	cleared: number, -- rungs won today, 0..RUNG_COUNT
}

local BossRushConfig = {
	SECONDS_PER_DAY = 86400,
	RUNG_COUNT = 3,
	UNLOCK_STAGE = LEGACY_UNLOCK_STAGE,
	MANHWA_UNLOCK_STAGE = MANHWA_UNLOCK_STAGE.globalOrder,
	UNLOCK_HINT = `Clear Lookism Act {MANHWA_UNLOCK_STAGE.actNumber} or Murim Chronicles Stage {LEGACY_UNLOCK_STAGE}`,
	-- How many legacy stages the boss rotation draws from; RUNG_COUNT x BAND.
	BAND = 3,
	WINDOW = 9,
	RUNG_SCALE = { 1.1, 1.25, 1.4 },
	REWARD_SHARE = { 0.15, 0.25, 0.4 },
	RUNG_GEMS = { 10, 15, 25 },
	RUNG_EDICTS = { 0, 0, 1 },
	-- Seconds between two attempts, on the server clock.
	ATTEMPT_COOLDOWN_SECONDS = 20,
	MAX_DAY_ID = 1e7,
}

local function isFiniteNumber(value: unknown): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- Day ---------------------------------------------------------------------------------------------------

function BossRushConfig.getDayId(now: number): number
	return math.max(0, math.floor(math.floor(now) / BossRushConfig.SECONDS_PER_DAY))
end

-- os.time() of the next 00:00 UTC.
function BossRushConfig.getResetTime(now: number): number
	return (BossRushConfig.getDayId(now) + 1) * BossRushConfig.SECONDS_PER_DAY
end

-- Rungs -------------------------------------------------------------------------------------------------

-- A stored or replicated highest-cleared stage as a whole number in 0..STAGE_COUNT.
function BossRushConfig.readHighest(highest: unknown): number
	if not isFiniteNumber(highest) then
		return 0
	end
	return math.clamp(math.floor(highest :: number), 0, StorylineConfig.STAGE_COUNT)
end

function BossRushConfig.isUnlocked(highest: unknown): boolean
	return BossRushConfig.readHighest(highest) >= BossRushConfig.UNLOCK_STAGE
end

function BossRushConfig.rotationHighest(legacyHighest: unknown, manhwaClearedThrough: unknown): number
	local highest = BossRushConfig.readHighest(legacyHighest)
	if highest >= LEGACY_UNLOCK_STAGE or not isFiniteNumber(manhwaClearedThrough) then
		return highest
	end
	local cleared = manhwaClearedThrough :: number
	return if cleared >= BossRushConfig.MANHWA_UNLOCK_STAGE
			and cleared <= TowerCampaignConfig.TOTAL_ACTS
			and cleared % 1 == 0
		then LEGACY_UNLOCK_STAGE
		else highest
end

local function readRung(rung: unknown): number
	if not isFiniteNumber(rung) then
		return 1
	end
	return math.clamp(math.floor(rung :: number), 1, BossRushConfig.RUNG_COUNT)
end

-- The legacy story stage fought on the rung that day for the given rotation level. A later rung is a later stage.
function BossRushConfig.rungStage(dayId: number, rung: number, highest: number): number
	local top = math.max(BossRushConfig.UNLOCK_STAGE, BossRushConfig.readHighest(highest))
	local index = readRung(rung)
	local day = if isFiniteNumber(dayId) then math.floor(math.abs(dayId)) else 0
	local band = BossRushConfig.BAND
	-- Rung 1 turns every day, rung 2 every BAND days, rung 3 every BAND^2 days.
	local pick = math.floor(day / band ^ (index - 1)) % band
	return top - BossRushConfig.WINDOW + (index - 1) * band + pick + 1
end

local function scaleReward(stage: number, rung: number): Reward
	local story = StorylineConfig.getStage(stage)
	local rewards = if story then story.rewards else nil
	local share = BossRushConfig.REWARD_SHARE[rung]
	return {
		coins = math.floor((rewards and rewards.coins or 0) * share),
		gems = BossRushConfig.RUNG_GEMS[rung],
		edicts = BossRushConfig.RUNG_EDICTS[rung],
		spiritIron = math.floor((rewards and rewards.spiritIron or 0) * share),
	}
end

-- Everything about one rung: the stage, its squad (already scaled), its power and what a win pays.
function BossRushConfig.getRung(dayId: number, rung: number, highest: number): Rung
	local index = readRung(rung)
	local stage = BossRushConfig.rungStage(dayId, index, highest)
	local scale = BossRushConfig.RUNG_SCALE[index]
	local templates = StorylineConfig.buildEnemyTemplates(stage)
	local power = 0
	for _, template in templates do
		template.hp = math.floor(template.hp * scale)
		template.atk = math.floor(template.atk * scale)
		power += BattleConfig.unitPower(template)
	end
	local story = StorylineConfig.getStage(stage)
	return {
		rung = index,
		stage = stage,
		bossName = if story then story.boss.name else "Boss",
		weakness = if story then BattleConfig.counterHint(story.boss.faction) else nil,
		power = power,
		templates = templates,
		reward = scaleReward(stage, index),
	}
end

-- "600 Coins · 15 Gems · 1 Edict · 45 Spirit Iron"
function BossRushConfig.formatReward(reward: Reward): string
	local parts = {}
	if reward.coins > 0 then
		table.insert(parts, `{reward.coins} Coins`)
	end
	if reward.gems > 0 then
		table.insert(parts, `{reward.gems} Gems`)
	end
	if reward.edicts > 0 then
		table.insert(parts, `{reward.edicts} {if reward.edicts == 1 then "Edict" else "Edicts"}`)
	end
	if reward.spiritIron > 0 then
		table.insert(parts, `{reward.spiritIron} Spirit Iron`)
	end
	return table.concat(parts, " · ")
end

-- Save --------------------------------------------------------------------------------------------------

function BossRushConfig.defaultSave(): SaveData
	return { dayId = 0, cleared = 0 }
end

-- Reads a stored `bossRush` value. A missing or malformed value, or one stamped with a day that has not
-- begun on this server's clock, becomes the defaults. Does not roll the day over; see `rollover`.
function BossRushConfig.sanitize(data: unknown, now: number): SaveData
	local save = BossRushConfig.defaultSave()
	if typeof(data) ~= "table" then
		return save
	end
	local raw = data :: any
	local dayId, cleared = raw.dayId, raw.cleared
	if not isFiniteNumber(dayId) or not isFiniteNumber(cleared) then
		return save
	end
	if dayId ~= math.floor(dayId) or dayId < 1 or dayId > BossRushConfig.MAX_DAY_ID then
		return save
	end
	if dayId > BossRushConfig.getDayId(now) then
		return save
	end
	save.dayId = dayId
	save.cleared = math.clamp(math.floor(cleared), 0, BossRushConfig.RUNG_COUNT)
	return save
end

-- Lazy daily reset: when the save belongs to another day, stamps it with the current one and zeroes the
-- rush, in place. Returns true when it reset.
function BossRushConfig.rollover(save: SaveData, now: number): boolean
	local current = BossRushConfig.getDayId(now)
	if save.dayId == current then
		return false
	end
	save.dayId = current
	save.cleared = 0
	return true
end

-- Attempts ----------------------------------------------------------------------------------------------

-- The only rung that can be fought: one after the last won today. Nil when the day's rush is done.
function BossRushConfig.nextRung(save: SaveData): number?
	if save.cleared >= BossRushConfig.RUNG_COUNT then
		return nil
	end
	return save.cleared + 1
end

-- Seconds until another attempt is allowed; `lastAttemptAt` is the os.time() of the last one, if any.
function BossRushConfig.cooldownRemaining(lastAttemptAt: number?, now: number): number
	if not lastAttemptAt then
		return 0
	end
	return math.clamp(
		lastAttemptAt + BossRushConfig.ATTEMPT_COOLDOWN_SECONDS - now,
		0,
		BossRushConfig.ATTEMPT_COOLDOWN_SECONDS
	)
end

export type AttemptRefusal = "locked" | "done" | "cooldown"

-- Decides an attempt on a save that has already been rolled over. The rung fought is always
-- `cleared + 1`; nothing the client sends is read.
function BossRushConfig.planAttempt(
	save: SaveData,
	highest: unknown,
	lastAttemptAt: number?,
	now: number
): (number?, AttemptRefusal?)
	if not BossRushConfig.isUnlocked(highest) then
		return nil, "locked"
	end
	local rung = BossRushConfig.nextRung(save)
	if not rung then
		return nil, "done"
	end
	if BossRushConfig.cooldownRemaining(lastAttemptAt, now) > 0 then
		return nil, "cooldown"
	end
	return rung, nil
end

return BossRushConfig
