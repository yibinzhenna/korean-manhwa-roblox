--!strict

-- 論劍 Duels: fights against other players' saved teams, as pure data and rules. The Duels service (server)
-- owns the save, the rivals and the rewards; the client only names which of the offered rivals to fight.
--
-- Every unlocked player's team is published by the server as a "defense" (name, squad level, lineup) in a
-- DataStore, with its power in an OrderedDataStore. Rivals are other players whose power is within
-- BAND_LOW..BAND_HIGH of the challenger's. When too few exist (a new game, Studio, a store failure) the
-- remaining places are filled with shadows: the challenger's own team, scaled. A duel only changes the
-- challenger: the defender is never written to.
--
-- Saved as the optional profile key `duels`: attempts used today and points won this week.
-- Store names are permanent once shipped; never rename one.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BattleConfig = require(ReplicatedStorage.BattleConfig)
local TowerConfig = require(script.Parent.TowerConfig)

local DuelConfig = {
	SECONDS_PER_DAY = 86400,
	-- Storyline stage that opens Duels.
	UNLOCK_STAGE = 10,
	DAILY_ATTEMPTS = 5,
	RIVAL_COUNT = 3,
	ATTEMPT_COOLDOWN_SECONDS = 10,
	REROLL_COOLDOWN_SECONDS = 60,
	-- A rival's power as a share of the challenger's.
	BAND_LOW = 0.8,
	BAND_HIGH = 1.2,
	-- Rivals read from the power store per roll.
	CANDIDATE_COUNT = 20,
	-- Minimum seconds between two writes of one player's defense.
	PUBLISH_SECONDS = 300,
	POWER_STORE = "DuelPowerV1",
	DEFENSE_STORE = "DuelDefenseV1",
	-- OrderedDataStore values are integers.
	MAX_POWER = 9e15,
	MAX_LEVEL = 10000,
	MAX_NAME_LENGTH = 24,
	MAX_POINTS = 1e9,
	MAX_DAY_ID = 1e7,
	-- Rank board (LeaderboardConfig) that shows the week's points.
	BOARD_ID = "duel",
	-- A rival is tier 1 (weaker), 2 (even) or 3 (stronger) by its power against the challenger's.
	TIER_EVEN_LOW = 0.95,
	TIER_EVEN_HIGH = 1.05,
	TIER_POINTS = { 10, 15, 20 },
	TIER_GEMS = { 5, 8, 12 },
	TIER_NAMES = { "Weaker", "Even", "Stronger" },
	-- HP and ATK of each shadow against the challenger's own team.
	SHADOW_SCALE = { 0.9, 1, 1.1 },
	SHADOW_NAMES = { "Shadow Disciple", "Mirror Swordsman", "Heart Demon" },
}

export type SaveData = {
	-- UTC day the attempts belong to; 0 until the first load.
	dayId: number,
	-- Duels fought on dayId.
	attempts: number,
	-- TowerConfig week the points belong to; 0 until the first load.
	weekId: number,
	points: number,
}

export type Defense = {
	name: string,
	level: number,
	lineup: { BattleConfig.UnitTemplate },
}

export type AttemptRefusal = "locked" | "spent" | "cooldown"

local VALID_WEAPONS: { [string]: BattleConfig.Weapon } = {
	sword = "sword",
	saber = "saber",
	spear = "spear",
	guandao = "guandao",
	staff = "staff",
	bow = "bow",
	fists = "fists",
	fan = "fan",
}

local VALID_ROLES: { [string]: BattleConfig.Role } = {
	striker = "striker",
	guardian = "guardian",
	ranged = "ranged",
	support = "support",
}

local function isFiniteNumber(value: unknown): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function positiveNumber(value: unknown): number?
	if type(value) == "number" and value == value and value > 0 and value < BattleConfig.MAX_TEMPLATE_STAT then
		return value
	end
	return nil
end

function DuelConfig.getDayId(now: number): number
	return math.max(0, math.floor(now / DuelConfig.SECONDS_PER_DAY))
end

-- os.time() of the next 00:00 UTC, when the day's attempts come back.
function DuelConfig.getResetTime(now: number): number
	return (DuelConfig.getDayId(now) + 1) * DuelConfig.SECONDS_PER_DAY
end

function DuelConfig.isUnlocked(highest: unknown): boolean
	return type(highest) == "number" and highest == highest and highest >= DuelConfig.UNLOCK_STAGE
end

-- Teams ---------------------------------------------------------------------------------------------------

-- One lineup entry as a unit template, or nil when it has no name, HP or ATK. Unknown weapons and roles
-- fall back to sword and striker.
function DuelConfig.sanitizeTemplate(entry: unknown): BattleConfig.UnitTemplate?
	if type(entry) ~= "table" then
		return nil
	end
	local raw = entry :: { [string]: unknown }
	local hp, atk = positiveNumber(raw.hp), positiveNumber(raw.atk)
	local name = if type(raw.name) == "string" then string.sub(raw.name, 1, DuelConfig.MAX_NAME_LENGTH) else nil
	if not (hp and atk and name and name ~= "") then
		return nil
	end
	return {
		id = if type(raw.id) == "string" then string.sub(raw.id, 1, 64) else name,
		name = name,
		faction = if type(raw.faction) == "string" then string.sub(raw.faction, 1, 32) else "jade",
		weapon = VALID_WEAPONS[if type(raw.weapon) == "string" then raw.weapon else ""] or "sword",
		role = VALID_ROLES[if type(raw.role) == "string" then raw.role else ""] or "striker",
		hp = hp,
		atk = atk,
		def = positiveNumber(raw.def) or 0,
		spd = positiveNumber(raw.spd) or 100,
	}
end

-- Up to MAX_SQUAD valid templates from a decoded lineup.
function DuelConfig.sanitizeLineup(raw: unknown): { BattleConfig.UnitTemplate }
	local lineup = {}
	if type(raw) == "table" then
		for _, entry in ipairs(raw :: { unknown }) do
			local template = DuelConfig.sanitizeTemplate(entry)
			if template then
				table.insert(lineup, template)
			end
			if #lineup >= BattleConfig.MAX_SQUAD then
				break
			end
		end
	end
	return lineup
end

function DuelConfig.sanitizeLevel(level: unknown): number
	if type(level) == "number" and level == level then
		return math.clamp(math.floor(level), 1, DuelConfig.MAX_LEVEL)
	end
	return 1
end

-- A defense read back from the store, or nil when it has no name or no valid fighter.
function DuelConfig.sanitizeDefense(raw: unknown): Defense?
	if type(raw) ~= "table" then
		return nil
	end
	local data = raw :: { [string]: unknown }
	local name = data.name
	local lineup = DuelConfig.sanitizeLineup(data.lineup)
	if type(name) ~= "string" or name == "" or #lineup == 0 then
		return nil
	end
	return {
		name = string.sub(name, 1, DuelConfig.MAX_NAME_LENGTH),
		level = DuelConfig.sanitizeLevel(data.level),
		lineup = lineup,
	}
end

-- The team as the arena fights it.
function DuelConfig.buildUnits(defense: Defense): { BattleConfig.Unit }
	local units = BattleConfig.buildSquad(defense.lineup, defense.level)
	for slot, unit in units do
		unit.side = "enemy"
		unit.uid = `e{slot}`
	end
	return units
end

-- Whole power of the team, as stored in the power store.
function DuelConfig.power(defense: Defense): number
	local total = 0
	for _, unit in BattleConfig.buildSquad(defense.lineup, defense.level) do
		total += BattleConfig.unitPower(unit)
	end
	if total ~= total then
		return 0
	end
	return math.clamp(math.floor(total), 0, DuelConfig.MAX_POWER)
end

-- Power range of the rivals offered to a team of `power`.
function DuelConfig.band(power: number): (number, number)
	return math.floor(power * DuelConfig.BAND_LOW), math.ceil(power * DuelConfig.BAND_HIGH)
end

-- The challenger's own team with SHADOW_SCALE[index] on HP and ATK, under a shadow's name.
function DuelConfig.shadow(defense: Defense, index: number): Defense
	local slot = math.clamp(math.floor(index), 1, #DuelConfig.SHADOW_SCALE)
	local scale = DuelConfig.SHADOW_SCALE[slot]
	local lineup = {}
	for position, template in defense.lineup do
		local copy = table.clone(template)
		copy.hp = math.max(1, math.floor(template.hp * scale))
		copy.atk = math.max(1, math.floor(template.atk * scale))
		lineup[position] = copy
	end
	return { name = DuelConfig.SHADOW_NAMES[slot], level = defense.level, lineup = lineup }
end

-- Up to `count` of the candidate keys, skipping `selfKey`. `roll` (0, 1, 2, ...) moves the window so each
-- reroll offers the next candidates in the list.
function DuelConfig.pickRivals(candidates: { string }, selfKey: string, roll: number, count: number): { string }
	local others = {}
	for _, key in candidates do
		if key ~= selfKey and not table.find(others, key) then
			table.insert(others, key)
		end
	end
	local picked = {}
	local total = #others
	if total == 0 then
		return picked
	end
	local start = (math.max(0, math.floor(roll)) * count) % total
	for offset = 0, math.min(count, total) - 1 do
		table.insert(picked, others[(start + offset) % total + 1])
	end
	return picked
end

-- 1 (weaker), 2 (even) or 3 (stronger): the rival's power against the challenger's.
function DuelConfig.tier(ownPower: number, rivalPower: number): number
	if ownPower <= 0 then
		return 2
	end
	local ratio = rivalPower / ownPower
	if ratio < DuelConfig.TIER_EVEN_LOW then
		return 1
	elseif ratio <= DuelConfig.TIER_EVEN_HIGH then
		return 2
	end
	return 3
end

-- Save ----------------------------------------------------------------------------------------------------

function DuelConfig.defaultSave(): SaveData
	return { dayId = 0, attempts = 0, weekId = 0, points = 0 }
end

-- Any stored value -> a valid SaveData. Each half (day + attempts, week + points) is kept only when its
-- stamp is a whole number that is not in the future.
function DuelConfig.sanitize(data: unknown, now: number): SaveData
	local save = DuelConfig.defaultSave()
	if type(data) ~= "table" then
		return save
	end
	local raw = data :: { [string]: unknown }
	local dayId, attempts = raw.dayId, raw.attempts
	if
		isFiniteNumber(dayId)
		and isFiniteNumber(attempts)
		and (dayId :: number) % 1 == 0
		and (dayId :: number) >= 1
		and (dayId :: number) <= math.min(DuelConfig.getDayId(now), DuelConfig.MAX_DAY_ID)
	then
		save.dayId = dayId :: number
		save.attempts = math.clamp(math.floor(attempts :: number), 0, DuelConfig.DAILY_ATTEMPTS)
	end
	local weekId, points = raw.weekId, raw.points
	if
		isFiniteNumber(weekId)
		and isFiniteNumber(points)
		and (weekId :: number) % 1 == 0
		and (weekId :: number) >= 1
		and (weekId :: number) <= TowerConfig.getWeekId(now)
	then
		save.weekId = weekId :: number
		save.points = math.clamp(math.floor(points :: number), 0, DuelConfig.MAX_POINTS)
	end
	return save
end

-- Lazy resets: a new day gives the attempts back, a new week zeroes the points. True when either changed.
function DuelConfig.rollover(save: SaveData, now: number): boolean
	local changed = false
	local dayId = DuelConfig.getDayId(now)
	if save.dayId ~= dayId then
		save.dayId = dayId
		save.attempts = 0
		changed = true
	end
	local weekId = TowerConfig.getWeekId(now)
	if save.weekId ~= weekId then
		save.weekId = weekId
		save.points = 0
		changed = true
	end
	return changed
end

function DuelConfig.attemptsLeft(save: SaveData): number
	return math.max(0, DuelConfig.DAILY_ATTEMPTS - save.attempts)
end

function DuelConfig.cooldownRemaining(lastAt: number?, seconds: number, now: number): number
	if not lastAt then
		return 0
	end
	return math.clamp(seconds - (now - lastAt), 0, seconds)
end

-- Whether a duel may start now. Call `rollover` first.
function DuelConfig.planAttempt(save: SaveData, highest: unknown, lastAttemptAt: number?, now: number): AttemptRefusal?
	if not DuelConfig.isUnlocked(highest) then
		return "locked"
	end
	if DuelConfig.attemptsLeft(save) <= 0 then
		return "spent"
	end
	if DuelConfig.cooldownRemaining(lastAttemptAt, DuelConfig.ATTEMPT_COOLDOWN_SECONDS, now) > 0 then
		return "cooldown"
	end
	return nil
end

return DuelConfig
