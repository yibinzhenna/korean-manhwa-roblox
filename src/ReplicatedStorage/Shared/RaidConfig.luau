--!strict

-- 伏魔 Demon Raid: a damage race against a boss that cannot be worn down, as pure data and rules.
-- The Raid service (server) owns the state; clients only render it.
--
-- The boss comes from the legacy raid rotation, alone, with RaidConfig.HP_SCALE times its life and no Defense.
-- A fight ends when the team falls or the arena's round cap is reached; the damage dealt
-- is added to the player's weekly total, which is ranked on the "raid" board (LeaderboardConfig; story
-- numbers grow past a board's score ceiling, so the board stores the total on a log scale). Each
-- player has ATTEMPTS_PER_DAY fights a day (UTC); the weekly total starts over with the Tower's week.

local BattleConfig = require(script.Parent.Parent.BattleConfig)
local HeroRoster = require(script.Parent.Parent.HeroRoster)
local LeaderboardConfig = require(script.Parent.LeaderboardConfig)
local StorylineConfig = require(script.Parent.StorylineConfig)
local TowerCampaignConfig = require(script.Parent.TowerCampaignConfig)
local TowerConfig = require(script.Parent.TowerConfig)

local LEGACY_UNLOCK_STAGE = 20
local MANHWA_MILESTONE = assert(TowerCampaignConfig.getStage("world_eleceed_2"))

export type Reward = {
	coins: number,
	gems: number,
	edicts: number,
	spiritIron: number,
}

export type Boss = {
	-- The Storyline stage whose boss is fought.
	stage: number,
	bossName: string,
	variantWorld: string?,
	-- 相剋 "Weak: Mount Hua": the sect that counters the boss (BattleConfig.counterHint); nil when none does.
	weakness: string?,
	hp: number,
	templates: { BattleConfig.UnitTemplate },
	-- Paid for every fight, whatever the damage.
	reward: Reward,
}

-- Saved as the optional profile key `raid`.
export type SaveData = {
	weekId: number, -- 0 = never raided
	damage: number, -- total damage this week
	best: number, -- best single fight this week
	dayId: number,
	used: number, -- fights today, 0..ATTEMPTS_PER_DAY
	fights: number, -- fights this week
	claimed: number, -- 群英 Joint Subjugation goals claimed this week, 0..#WORLD_GOALS
}

-- 群英 Joint Subjugation: every raid fought by any player in any server adds one to the week's shared
-- count (RaidWorld, server). Each goal the count reaches pays its Gems once to every player who has
-- fought at least one raid that week; unclaimed goals end with the week.
export type WorldGoal = {
	raids: number,
	gems: number,
}

local RaidConfig = {
	SECONDS_PER_DAY = 86400,
	BOARD_ID = "raid",
	UNLOCK_STAGE = LEGACY_UNLOCK_STAGE,
	MANHWA_UNLOCK_STAGE = MANHWA_MILESTONE.globalOrder,
	UNLOCK_HINT = `Clear Eleceed Act {MANHWA_MILESTONE.actNumber} or Murim Chronicles Stage {LEGACY_UNLOCK_STAGE}`,
	ATTEMPTS_PER_DAY = 2,
	HP_SCALE = 100,
	-- Share of the boss's stage Coins and Spirit Iron paid per fight.
	REWARD_SHARE = 0.25,
	ATTEMPT_GEMS = 10,
	-- Seconds between two attempts, on the server clock.
	ATTEMPT_COOLDOWN_SECONDS = 20,
	-- Ceiling of a boss's life and of a week's damage; whole numbers stay exact in a double up to here.
	MAX_DAMAGE = 1e15,
	MAX_DAY_ID = 1e7,
	-- The most fights a week holds: 7 days of ATTEMPTS_PER_DAY, with room for a day boundary.
	MAX_WEEK_FIGHTS = 100,
	WORLD_STORE = "RaidWorldV1",
	WORLD_SYNC_SECONDS = 60,
	WORLD_MAX = 1e9,
}

-- One roster identity per week, independent of a player's combat tier.
local weeklyRoster = {
	"char_0600", -- Yu
	"char_0001", -- Gun Park
	"char_0201", -- John Doe
	"char_0404", -- Subin Lee
	"char_0500", -- Arthur Leywin
	"char_0300", -- Kim Dokja
	"char_0100", -- Sung Jinwoo
}

RaidConfig.WORLD_GOALS = {
	{ raids = 10, gems = 10 },
	{ raids = 50, gems = 15 },
	{ raids = 200, gems = 25 },
	{ raids = 1000, gems = 50 },
} :: { WorldGoal }

local function isFiniteNumber(value: unknown): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- A whole number in 0..max; anything else is 0.
local function readCount(value: unknown, max: number): number
	if not isFiniteNumber(value) then
		return 0
	end
	return math.clamp(math.floor(value :: number), 0, max)
end

-- Clock -------------------------------------------------------------------------------------------------

function RaidConfig.getDayId(now: number): number
	return math.max(0, math.floor(math.floor(now) / RaidConfig.SECONDS_PER_DAY))
end

-- os.time() of the next 00:00 UTC, when the day's attempts return.
function RaidConfig.getResetTime(now: number): number
	return (RaidConfig.getDayId(now) + 1) * RaidConfig.SECONDS_PER_DAY
end

-- Boss --------------------------------------------------------------------------------------------------

-- A stored or replicated highest-cleared stage as a whole number in 0..STAGE_COUNT.
function RaidConfig.readHighest(highest: unknown): number
	return readCount(highest, StorylineConfig.STAGE_COUNT)
end

function RaidConfig.isUnlocked(highest: unknown): boolean
	return RaidConfig.readHighest(highest) >= RaidConfig.UNLOCK_STAGE
end

-- The stage used for this mode's existing legacy boss rotation, independently of the player's actual legacy stage.
function RaidConfig.rotationHighest(legacyHighest: unknown, manhwaClearedThrough: unknown): number
	local highest = RaidConfig.readHighest(legacyHighest)
	if highest >= LEGACY_UNLOCK_STAGE or not isFiniteNumber(manhwaClearedThrough) then
		return highest
	end
	local cleared = manhwaClearedThrough :: number
	return if cleared >= RaidConfig.MANHWA_UNLOCK_STAGE
			and cleared <= TowerCampaignConfig.TOTAL_ACTS
			and cleared % 1 == 0
		then LEGACY_UNLOCK_STAGE
		else highest
end

-- The legacy tier determines every combat input and reward. The weekly variant changes identity only.
function RaidConfig.getBoss(highest: unknown, weekId: number?): Boss
	local stage = math.max(RaidConfig.UNLOCK_STAGE, RaidConfig.readHighest(highest))
	local template = StorylineConfig.buildEnemyTemplates(stage)[1]
	template.hp = math.min(template.hp * RaidConfig.HP_SCALE, RaidConfig.MAX_DAMAGE)
	template.def = 0
	local story = StorylineConfig.getStage(stage)
	local rewards = if story then story.rewards else nil
	local variant = if weekId
			and isFiniteNumber(weekId)
			and weekId >= 1
		then HeroRoster.getHero(weeklyRoster[(math.floor(weekId) % #weeklyRoster) + 1])
		else nil
	local name = if variant then variant.name elseif story then story.boss.name else "Boss"
	if variant then
		-- Keep the combat ID for the tier's boss technique. Arena resolves the sprite from the display name.
		template.name = name
	end
	return {
		stage = stage,
		bossName = name,
		variantWorld = if variant then variant.series else nil,
		weakness = if story then BattleConfig.counterHint(story.boss.faction) else nil,
		hp = template.hp,
		templates = { template },
		reward = {
			coins = math.floor((rewards and rewards.coins or 0) * RaidConfig.REWARD_SHARE),
			gems = RaidConfig.ATTEMPT_GEMS,
			edicts = 0,
			spiritIron = math.floor((rewards and rewards.spiritIron or 0) * RaidConfig.REWARD_SHARE),
		},
	}
end

-- The damage one fight counts for: a whole number from 0 to the boss's life.
function RaidConfig.readDamage(damage: unknown, boss: Boss): number
	return readCount(damage, boss.hp)
end

-- "600 Coins · 10 Gems · 45 Spirit Iron"
function RaidConfig.formatReward(reward: Reward): string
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

-- "123,456", "12.3M", "4.56B"
function RaidConfig.formatDamage(value: number): string
	return LeaderboardConfig.formatCompact(value)
end

-- The weekly damage as the "raid" Rankings board stores it.
function RaidConfig.boardScore(damage: number): number
	return LeaderboardConfig.logScore(damage)
end

-- Save --------------------------------------------------------------------------------------------------

function RaidConfig.defaultSave(): SaveData
	return { weekId = 0, damage = 0, best = 0, dayId = 0, used = 0, fights = 0, claimed = 0 }
end

-- Reads a stored `raid` value. A missing or malformed value, or one stamped with a week or day that has
-- not begun on this server's clock, becomes the defaults. Does not roll over; see `rollover`.
function RaidConfig.sanitize(data: unknown, now: number): SaveData
	local save = RaidConfig.defaultSave()
	if typeof(data) ~= "table" then
		return save
	end
	local raw = data :: any
	local weekId, dayId = raw.weekId, raw.dayId
	if not isFiniteNumber(weekId) or not isFiniteNumber(dayId) then
		return save
	end
	if weekId ~= math.floor(weekId) or weekId < 1 or weekId > TowerConfig.getWeekId(now) then
		return save
	end
	if dayId ~= math.floor(dayId) or dayId < 1 or dayId > RaidConfig.getDayId(now) then
		return save
	end
	save.weekId = weekId
	save.dayId = dayId
	save.damage = readCount(raw.damage, RaidConfig.MAX_DAMAGE)
	save.best = math.min(readCount(raw.best, RaidConfig.MAX_DAMAGE), save.damage)
	save.used = readCount(raw.used, RaidConfig.ATTEMPTS_PER_DAY)
	save.fights = readCount(raw.fights, RaidConfig.MAX_WEEK_FIGHTS)
	save.claimed = readCount(raw.claimed, #RaidConfig.WORLD_GOALS)
	return save
end

-- Lazy resets, in place: a new day returns the attempts, a new week zeroes the damage. Returns true when
-- either happened.
function RaidConfig.rollover(save: SaveData, now: number): boolean
	local changed = false
	local day = RaidConfig.getDayId(now)
	if save.dayId ~= day then
		save.dayId = day
		save.used = 0
		changed = true
	end
	local week = TowerConfig.getWeekId(now)
	if save.weekId ~= week then
		save.weekId = week
		save.damage = 0
		save.best = 0
		save.fights = 0
		save.claimed = 0
		changed = true
	end
	return changed
end

-- Attempts ----------------------------------------------------------------------------------------------

function RaidConfig.attemptsLeft(save: SaveData): number
	return math.max(RaidConfig.ATTEMPTS_PER_DAY - save.used, 0)
end

-- Seconds until another attempt is allowed; `lastAttemptAt` is the os.time() of the last one, if any.
function RaidConfig.cooldownRemaining(lastAttemptAt: number?, now: number): number
	if not lastAttemptAt then
		return 0
	end
	return math.clamp(lastAttemptAt + RaidConfig.ATTEMPT_COOLDOWN_SECONDS - now, 0, RaidConfig.ATTEMPT_COOLDOWN_SECONDS)
end

export type AttemptRefusal = "locked" | "done" | "cooldown"

-- Decides an attempt on a save that has already been rolled over. Nil when it may be fought.
function RaidConfig.planAttempt(save: SaveData, highest: unknown, lastAttemptAt: number?, now: number): AttemptRefusal?
	if not RaidConfig.isUnlocked(highest) then
		return "locked"
	end
	if RaidConfig.attemptsLeft(save) <= 0 then
		return "done"
	end
	if RaidConfig.cooldownRemaining(lastAttemptAt, now) > 0 then
		return "cooldown"
	end
	return nil
end

-- Records a fought attempt on a rolled-over save: spends one attempt and adds the damage.
function RaidConfig.record(save: SaveData, damage: number)
	save.used = math.min(save.used + 1, RaidConfig.ATTEMPTS_PER_DAY)
	save.damage = math.min(save.damage + damage, RaidConfig.MAX_DAMAGE)
	save.best = math.max(save.best, damage)
	save.fights = math.min(save.fights + 1, RaidConfig.MAX_WEEK_FIGHTS)
end

-- Joint Subjugation ---------------------------------------------------------------------------------------

-- A stored or replicated week's raid count as a whole number in 0..WORLD_MAX.
function RaidConfig.readWorldTotal(value: unknown): number
	return readCount(value, RaidConfig.WORLD_MAX)
end

-- How many goals the week's count has reached.
function RaidConfig.worldReached(total: unknown): number
	local count = RaidConfig.readWorldTotal(total)
	local reached = 0
	for index, goal in RaidConfig.WORLD_GOALS do
		if count >= goal.raids then
			reached = index
		end
	end
	return reached
end

-- The next goal the week's count has not reached, or nil when all are.
function RaidConfig.nextWorldGoal(total: unknown): WorldGoal?
	return RaidConfig.WORLD_GOALS[RaidConfig.worldReached(total) + 1]
end

-- What a rolled-over save may claim now: the Gems of every reached goal it has not claimed, and the
-- claimed count afterwards. Nothing for a player who has not raided this week.
function RaidConfig.worldClaim(save: SaveData, total: unknown): (number, number)
	local reached = RaidConfig.worldReached(total)
	if save.fights <= 0 or reached <= save.claimed then
		return 0, save.claimed
	end
	local gems = 0
	for index = save.claimed + 1, reached do
		gems += RaidConfig.WORLD_GOALS[index].gems
	end
	return gems, reached
end

return RaidConfig
