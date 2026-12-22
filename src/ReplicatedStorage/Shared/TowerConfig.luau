--!strict

-- 萬劍塔 Tower of Ten Thousand Swords: a weekly climb. Each floor is one arena fight against a mob squad; a win
-- pays that floor's reward once and raises `highestFloorThisWeek`. The Tower service (server) owns the saved
-- state, the cooldown, the fight and every grant; clients only read these definitions to render the panel.
--
-- The week: `getWeekId(now)` is the whole number of 7-day weeks since WEEK_EPOCH, Monday 1970-01-05 00:00:00
-- UTC (the first Monday after the Unix epoch), from the server's os.time(). A new week starts every Monday
-- 00:00 UTC. There is no reset job: `rollover` is applied lazily, on load and on every attempt, and zeroes
-- the climb when the stored weekId is not the current one.
--
-- Difficulty and the reward cap: floor F is matched to Storyline stage F + STORY_STAGE_OFFSET (floor 1 = stage
-- 11, the first stage that pays Coins, Gems and Spirit Iron; floor 100 = stage 110).
--   * Enemy power: at least POWER_MARGIN x that stage's StorylineConfig.recommendedPower, and always rising.
--   * Reward: `floorReward(F) = min(floorFormula(F), storyReward(F + STORY_STAGE_OFFSET))`, per currency.
-- So a fresh week never pays more for a floor than the story stage of the same (or lower) power paid once.
-- tools/verify/tower.luau asserts both for every floor.

local BattleConfig = require(script.Parent.Parent.BattleConfig)
local HeroRoster = require(script.Parent.Parent.HeroRoster)
local StorylineConfig = require(script.Parent.StorylineConfig)
local TowerCampaignConfig = require(script.Parent.TowerCampaignConfig)

export type Reward = {
	coins: number,
	gems: number,
	edicts: number,
	spiritIron: number,
}

export type FloorEnemy = {
	floor: number,
	-- The Storyline stage this floor is matched to.
	storyStage: number,
	-- Stat multiplier applied to the mob templates.
	scale: number,
	-- Sum of BattleConfig.unitPower over `templates`.
	power: number,
	templates: { BattleConfig.UnitTemplate },
}

-- Saved as the optional profile key `tower`.
export type SaveData = {
	highestFloorThisWeek: number,
	weekId: number, -- 0 = never climbed
	-- The highest floor of the last week that was climbed at all; 0 = none. Feeds the Swift Ascent.
	lastWeekFloor: number,
}

local TowerConfig = {
	SECONDS_PER_WEEK = 604800,
	-- Monday 1970-01-05 00:00:00 UTC.
	WEEK_EPOCH = 345600,
	FLOOR_COUNT = 100,
	-- Seconds between two attempts, on the server clock.
	ATTEMPT_COOLDOWN_SECONDS = 20,
	STORY_STAGE_OFFSET = 10,
	POWER_MARGIN = 1.1,
	-- Every floor is at least this much stronger than the one below it.
	MIN_POWER_STEP = 1.03,
	MAX_WEEK_ID = 1e6,
	-- 輕功 Swift Ascent: one free step up to this many floors below last week's highest, paid as if fought.
	SWEEP_MARGIN = 5,
}

-- The original combat profiles, front to back, with the rotation shifted on each floor. Sect Trials
-- still uses these base squads. Weekly encounters apply their own roster after the floor is scaled.
TowerConfig.PLACEHOLDER_TOWER_MOBS =
	{ "mountain_bandit", "rogue_cultivator", "blood_acolyte", "poison_disciple", "shadow_assassin" }

-- These floors follow the Manhwa Worlds order. The Boxer cycles its two available roster fighters.
local encounterBands = {
	{ lastFloor = 15, worldId = "world_boxer", heroes = { "char_0600", "char_0601" } },
	{
		lastFloor = 30,
		worldId = "world_lookism",
		heroes = { "char_0001", "char_0006", "char_0005", "char_0007", "char_0003" },
	},
	{
		lastFloor = 44,
		worldId = "world_unordinary",
		heroes = { "char_0201", "char_0203", "char_0202", "char_0204", "char_0200" },
	},
	{
		lastFloor = 58,
		worldId = "world_eleceed",
		heroes = { "char_0402", "char_0404", "char_0403", "char_0405", "char_0400" },
	},
	{
		lastFloor = 72,
		worldId = "world_tbate",
		heroes = { "char_0500", "char_0503", "char_0501", "char_0504", "char_0502" },
	},
	{
		lastFloor = 86,
		worldId = "world_orv",
		heroes = { "char_0300", "char_0301", "char_0304", "char_0303", "char_0302" },
	},
	{
		lastFloor = TowerConfig.FLOOR_COUNT,
		worldId = "world_sololeveling",
		heroes = { "char_0100", "char_0103", "char_0102", "char_0101", "char_0107" },
	},
}

local function isFiniteNumber(value: unknown): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function readFloor(floor: unknown): number
	if not isFiniteNumber(floor) then
		return 1
	end
	return math.clamp(math.floor(floor :: number), 1, TowerConfig.FLOOR_COUNT)
end

local function bandIndex(floor: number): number
	local index = readFloor(floor)
	for order, band in encounterBands do
		if index <= band.lastFloor then
			return order
		end
	end
	return #encounterBands
end

function TowerConfig.encounterBand(floor: number): (string, number, number)
	local order = bandIndex(floor)
	local band = encounterBands[order]
	local first = if order == 1 then 1 else encounterBands[order - 1].lastFloor + 1
	local world = assert(TowerCampaignConfig.getWorld(band.worldId))
	return world.name, first, band.lastFloor
end

-- Week --------------------------------------------------------------------------------------------------

-- Whole weeks since WEEK_EPOCH (UTC). Always >= 1 for any real clock, so 0 can mean "never climbed".
function TowerConfig.getWeekId(now: number): number
	return math.max(0, math.floor((math.floor(now) - TowerConfig.WEEK_EPOCH) / TowerConfig.SECONDS_PER_WEEK))
end

-- os.time() of the next Monday 00:00 UTC.
function TowerConfig.getResetTime(now: number): number
	return TowerConfig.WEEK_EPOCH + (TowerConfig.getWeekId(now) + 1) * TowerConfig.SECONDS_PER_WEEK
end

-- Floors ------------------------------------------------------------------------------------------------

-- The Storyline stage whose power and reward the floor is held against.
function TowerConfig.comparableStage(floor: number): number
	return math.clamp(readFloor(floor) + TowerConfig.STORY_STAGE_OFFSET, 1, StorylineConfig.STAGE_COUNT)
end

local function scaledTemplates(floor: number, scale: number): { BattleConfig.UnitTemplate }
	local templates = {}
	for slot = 1, BattleConfig.MAX_SQUAD do
		local mobId = TowerConfig.PLACEHOLDER_TOWER_MOBS[((floor + slot - 2) % #TowerConfig.PLACEHOLDER_TOWER_MOBS) + 1]
		local mob = BattleConfig.Mobs[mobId]
		table.insert(templates, {
			id = mob.id,
			name = mob.name,
			faction = mob.faction,
			weapon = mob.weapon,
			role = mob.role,
			hp = math.floor(mob.hp * scale),
			atk = math.floor(mob.atk * scale),
			def = math.floor(mob.def * scale),
			spd = mob.spd,
		})
	end
	return templates
end

local function squadPower(templates: { BattleConfig.UnitTemplate }): number
	local total = 0
	for _, template in templates do
		total += BattleConfig.unitPower(template)
	end
	return total
end

-- Smallest scale (to about 0.1%) at which the floor's squad reaches `target` power.
local function solveScale(floor: number, target: number): number
	local base = squadPower(scaledTemplates(floor, 1))
	local scale = math.max(1e-3, target / base)
	while squadPower(scaledTemplates(floor, scale)) < target do
		scale *= 1.001
	end
	return scale
end

type FloorRow = { scale: number, power: number }
local floors: { FloorRow } = {}
do
	local previous = 0
	for floor = 1, TowerConfig.FLOOR_COUNT do
		local story = StorylineConfig.recommendedPower(TowerConfig.comparableStage(floor))
		local target = math.ceil(math.max(story * TowerConfig.POWER_MARGIN, previous * TowerConfig.MIN_POWER_STEP))
		local scale = solveScale(floor, target)
		previous = squadPower(scaledTemplates(floor, scale))
		floors[floor] = { scale = scale, power = previous }
	end
end

-- The floor's enemy squad (mob templates already scaled) and its power. Out-of-range floors are clamped.
function TowerConfig.floorEnemy(floor: number): FloorEnemy
	local index = readFloor(floor)
	local row = floors[index]
	return {
		floor = index,
		storyStage = TowerConfig.comparableStage(index),
		scale = row.scale,
		power = row.power,
		templates = scaledTemplates(index, row.scale),
	}
end

-- Weekly trial -------------------------------------------------------------------------------------------

-- One trial rules the whole tower each week, chosen by the week id alone, so every cultivator climbs under
-- the same one. A trial reshapes the enemy squad (stat multipliers) at about the same power:
-- tools/verify/tower.luau holds every floor under every trial to TRIAL_POWER_MIN..TRIAL_POWER_MAX x the
-- floor's base power. Rewards do not change.
export type Trial = {
	id: string,
	name: string,
	-- One line for the panel, in plain words.
	text: string,
	hp: number,
	atk: number,
	def: number,
	spd: number,
}

TowerConfig.TRIAL_POWER_MIN = 0.97
TowerConfig.TRIAL_POWER_MAX = 1.08

TowerConfig.Trials = {
	{
		id = "iron",
		name = "Iron Bulwark",
		text = "Enemies have much more Defense and a little less Attack.",
		hp = 1,
		atk = 0.9,
		def = 1.8,
		spd = 1,
	},
	{
		id = "frenzy",
		name = "Blood Frenzy",
		text = "Enemies hit harder and have less Health.",
		hp = 0.75,
		atk = 1.2,
		def = 1,
		spd = 1,
	},
	{
		id = "tide",
		name = "Endless Tide",
		text = "Enemies have much more Health, less Defense and a little less Attack.",
		hp = 1.4,
		atk = 0.9,
		def = 0.5,
		spd = 1,
	},
	{
		id = "gale",
		name = "Gale Step",
		text = "Enemies are much faster, so they often strike first, and have a little less Health.",
		hp = 0.9,
		atk = 1,
		def = 1,
		spd = 1.3,
	},
} :: { Trial }

-- The trial in force during the given week.
function TowerConfig.weekTrial(weekId: number): Trial
	local index = if isFiniteNumber(weekId) then math.floor(math.abs(weekId)) else 0
	return TowerConfig.Trials[(index % #TowerConfig.Trials) + 1]
end

-- The week's trial reshapes the combat profiles. Weekly foe IDs carry no playable hero techniques.
function TowerConfig.weekEnemy(floor: number, weekId: number): FloorEnemy
	local enemy = TowerConfig.floorEnemy(floor)
	local trial = TowerConfig.weekTrial(weekId)
	local roster = encounterBands[bandIndex(enemy.floor)].heroes
	for slot, template in enemy.templates do
		local hero = assert(HeroRoster.getHero(roster[((enemy.floor + slot - 2) % #roster) + 1]))
		template.id = `weekly_tower_{hero.id}_{slot}`
		template.name = hero.name
		template.hp = math.max(1, math.floor(template.hp * trial.hp))
		template.atk = math.max(1, math.floor(template.atk * trial.atk))
		template.def = math.max(0, math.floor(template.def * trial.def))
		template.spd = math.max(1, math.floor(template.spd * trial.spd))
	end
	enemy.power = squadPower(enemy.templates)
	return enemy
end

-- What the Storyline stage paid on its first clear, in the currencies the tower uses (hero shards left out).
function TowerConfig.storyReward(stage: number): Reward
	local story = StorylineConfig.getStage(stage)
	local rewards = if story then story.rewards else nil
	return {
		coins = rewards and rewards.coins or 0,
		gems = rewards and rewards.gems or 0,
		edicts = rewards and rewards.edicts or 0,
		spiritIron = rewards and rewards.spiritIron or 0,
	}
end

-- The tower's own curve, before the story cap.
function TowerConfig.floorFormula(floor: number): Reward
	local index = readFloor(floor)
	return {
		coins = math.floor(600 * 1.09 ^ (index - 1)),
		gems = math.floor(15 * 1.08 ^ (index - 1)),
		edicts = if index % 5 == 0 then 1 else 0,
		spiritIron = 40 + 5 * index,
	}
end

-- What a win on the floor pays: the tower curve, capped per currency by the comparable story stage.
function TowerConfig.floorReward(floor: number): Reward
	local formula = TowerConfig.floorFormula(floor)
	local cap = TowerConfig.storyReward(TowerConfig.comparableStage(floor))
	return {
		coins = math.min(formula.coins, cap.coins),
		gems = math.min(formula.gems, cap.gems),
		edicts = math.min(formula.edicts, cap.edicts),
		spiritIron = math.min(formula.spiritIron, cap.spiritIron),
	}
end

-- "600 Coins · 15 Gems · 1 Edict · 45 Spirit Iron"
function TowerConfig.formatReward(reward: Reward): string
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

function TowerConfig.defaultSave(): SaveData
	return { highestFloorThisWeek = 0, weekId = 0, lastWeekFloor = 0 }
end

-- Reads a stored `tower` value. A missing or malformed value, or one stamped with a week that has not begun
-- on this server's clock, becomes the defaults. Does not roll the week over; see `rollover`.
function TowerConfig.sanitize(data: unknown, now: number): SaveData
	local save = TowerConfig.defaultSave()
	if typeof(data) ~= "table" then
		return save
	end
	local raw = data :: any
	local weekId, highest = raw.weekId, raw.highestFloorThisWeek
	if not isFiniteNumber(weekId) or not isFiniteNumber(highest) then
		return save
	end
	if weekId ~= math.floor(weekId) or weekId < 1 or weekId > TowerConfig.MAX_WEEK_ID then
		return save
	end
	if weekId > TowerConfig.getWeekId(now) then
		return save
	end
	save.weekId = weekId
	save.highestFloorThisWeek = math.clamp(math.floor(highest), 0, TowerConfig.FLOOR_COUNT)
	-- Added after the first tower saves: a save without it has no Swift Ascent until its next week.
	local last = raw.lastWeekFloor
	if isFiniteNumber(last) then
		save.lastWeekFloor = math.clamp(math.floor(last), 0, TowerConfig.FLOOR_COUNT)
	end
	return save
end

-- Lazy weekly reset: when the save belongs to another week, stamps it with the current one and zeroes the
-- climb, in place. Returns true when it reset. A week with a climb becomes `lastWeekFloor`; a week without
-- one leaves the older mark standing, so a week away does not cost the Swift Ascent.
function TowerConfig.rollover(save: SaveData, now: number): boolean
	local current = TowerConfig.getWeekId(now)
	if save.weekId == current then
		return false
	end
	if save.highestFloorThisWeek > 0 then
		save.lastWeekFloor = save.highestFloorThisWeek
	end
	save.weekId = current
	save.highestFloorThisWeek = 0
	return true
end

-- Swift Ascent -------------------------------------------------------------------------------------------

-- The floor a Swift Ascent would reach on a save that has already been rolled over: SWEEP_MARGIN below
-- last week's highest. Nil when that is not above this week's climb. Holding a place therefore still takes
-- SWEEP_MARGIN real fights a week: a week of only the Swift Ascent ends SWEEP_MARGIN floors lower.
function TowerConfig.sweepTarget(save: SaveData): number?
	local target = math.min(save.lastWeekFloor, TowerConfig.FLOOR_COUNT) - TowerConfig.SWEEP_MARGIN
	if target < 1 or target <= save.highestFloorThisWeek then
		return nil
	end
	return target
end

-- The summed floor rewards of floors `above + 1` to `target`.
function TowerConfig.sweepReward(above: number, target: number): Reward
	local total: Reward = { coins = 0, gems = 0, edicts = 0, spiritIron = 0 }
	for floor = math.max(math.floor(above), 0) + 1, math.min(math.floor(target), TowerConfig.FLOOR_COUNT) do
		local reward = TowerConfig.floorReward(floor)
		total.coins += reward.coins
		total.gems += reward.gems
		total.edicts += reward.edicts
		total.spiritIron += reward.spiritIron
	end
	return total
end

-- Takes the Swift Ascent on a rolled-over save, in place. Returns the floor climbed from and the floor
-- reached, or nil when there is none to take.
function TowerConfig.sweep(save: SaveData): (number?, number?)
	local target = TowerConfig.sweepTarget(save)
	if not target then
		return nil, nil
	end
	local above = save.highestFloorThisWeek
	save.highestFloorThisWeek = target
	return above, target
end

-- Attempts ----------------------------------------------------------------------------------------------

-- The only floor that can be fought: one above the week's highest. Nil at the summit.
function TowerConfig.nextFloor(save: SaveData): number?
	if save.highestFloorThisWeek >= TowerConfig.FLOOR_COUNT then
		return nil
	end
	return save.highestFloorThisWeek + 1
end

-- Seconds until another attempt is allowed; `lastAttemptAt` is the os.time() of the last one, if any.
function TowerConfig.cooldownRemaining(lastAttemptAt: number?, now: number): number
	if not lastAttemptAt then
		return 0
	end
	return math.clamp(
		lastAttemptAt + TowerConfig.ATTEMPT_COOLDOWN_SECONDS - now,
		0,
		TowerConfig.ATTEMPT_COOLDOWN_SECONDS
	)
end

export type AttemptRefusal = "summit" | "cooldown"

-- Decides an attempt on a save that has already been rolled over. `requestedFloor` is whatever the client
-- sent and is deliberately never read: the floor fought is always `highestFloorThisWeek + 1`.
function TowerConfig.planAttempt(
	save: SaveData,
	lastAttemptAt: number?,
	now: number,
	_requestedFloor: unknown
): (number?, AttemptRefusal?)
	local floor = TowerConfig.nextFloor(save)
	if not floor then
		return nil, "summit"
	end
	if TowerConfig.cooldownRemaining(lastAttemptAt, now) > 0 then
		return nil, "cooldown"
	end
	return floor, nil
end

return TowerConfig
