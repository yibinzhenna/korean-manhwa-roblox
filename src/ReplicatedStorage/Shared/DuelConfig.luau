--!strict

-- 論劍 Duels: fights against other players' saved teams, as pure data and rules. The Duels service (server)
-- owns the save, the rivals and the rewards; the client only names which of the offered rivals to fight.
--
-- Every unlocked player's team is published by the server as a "defense" (name, squad level, lineup) in a
-- DataStore, with its power in an OrderedDataStore. Rivals are other players whose power is within
-- BAND_LOW..BAND_HIGH of the challenger's. When too few exist (a new game, Studio, a store failure) the
-- remaining places are filled with shadows: the challenger's own team, scaled. A duel only changes the
-- challenger: nothing the defender owns or earns is touched. The one thing written for the defender is a
-- line in their challenge log (戰書), which they can only read.
--
-- Saved as the optional profile key `duels`: attempts used today and points won this week.
-- Store names are permanent once shipped; never rename one.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BattleConfig = require(ReplicatedStorage.BattleConfig)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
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
	DEFENSE_STATS_VERSION = 2,
	-- 戰書 Challenge log: the newest LOG_MAX challenges per defender; the board shows LOG_SHOWN of them and
	-- a server reads a player's list at most once every LOG_READ_SECONDS.
	-- 守擂 Holding the ring: each challenge the saved team held pays the defender, a few times a day.
	HOLD_GEMS = 5,
	-- 心魔 Inner Demon: once a day the player may fight their own team. A win pays DEMON_GEMS and spends no
	-- duel; a loss can be fought again.
	DEMON_GEMS = 20,
	DEMON_NAME = "Inner Demon",
	HOLD_DAILY = 3,
	LOG_STORE = "DuelLogV1",
	LOG_MAX = 10,
	LOG_SHOWN = 3,
	LOG_READ_SECONDS = 120,
	-- A stored time this far past the server's clock is another server's clock running fast, not a lie.
	LOG_CLOCK_SLACK_SECONDS = 300,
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
	-- 段位 Weekly ranks: the week's points place the player in a rank; reaching one pays its Gems once that
	-- week. Rank 1 is where every week starts. A full week of duels is DAILY_ATTEMPTS * 7 wins.
	RANKS = {
		{ name = "Third-rate", points = 0, gems = 0 },
		{ name = "Second-rate", points = 60, gems = 10 },
		{ name = "First-rate", points = 150, gems = 15 },
		{ name = "Peak", points = 300, gems = 25 },
		{ name = "Transcendent", points = 450, gems = 40 },
	},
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
	-- 守擂 Held challenges paid for on dayId, and the time (LogEntry.at) of the newest one ever paid for.
	holds: number,
	holdAt: number,
	-- 段位 The highest rank (RANKS index) paid for in weekId; 1 when none is.
	rank: number,
	-- 心魔 The UTC day the Inner Demon was last beaten; 0 when it never was.
	demonDay: number,
}

export type Rank = { name: string, points: number, gems: number }

export type Defense = {
	name: string,
	level: number,
	lineup: { BattleConfig.UnitTemplate },
}

-- 戰書 One challenge to a player's saved team, kept for that player to read (DuelLog, server).
export type LogEntry = {
	-- The challenger's name.
	name: string,
	-- True when the challenger won, so the defender's team lost.
	won: boolean,
	-- os.time() of the duel.
	at: number,
	-- The challenger's store key (user id), when known: lets the defender duel them back (雪恥 Avenge).
	key: string?,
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
		mastery = Techniques.sanitizeMastery(raw.mastery),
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

-- Older published teams include gear bonuses that cannot be subtracted from their flat stats.
function DuelConfig.sanitizePublishedDefense(raw: unknown): Defense?
	if type(raw) ~= "table" or (raw :: { statsVersion: unknown }).statsVersion ~= DuelConfig.DEFENSE_STATS_VERSION then
		return nil
	end
	return DuelConfig.sanitizeDefense(raw)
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

-- 段位 Ranks ---------------------------------------------------------------------------------------------------

-- The rank (RANKS index) the week's points have reached.
function DuelConfig.rank(points: unknown): number
	local value = if isFiniteNumber(points) then points :: number else 0
	local reached = 1
	for index, entry in DuelConfig.RANKS do
		if value >= entry.points then
			reached = index
		end
	end
	return reached
end

-- The rank after the one `points` have reached; nil at the highest.
function DuelConfig.nextRank(points: unknown): Rank?
	return DuelConfig.RANKS[DuelConfig.rank(points) + 1]
end

-- Gems for every rank above `paid` up to `reached`.
function DuelConfig.rankGems(paid: number, reached: number): number
	local gems = 0
	for index = paid + 1, math.min(reached, #DuelConfig.RANKS) do
		gems += DuelConfig.RANKS[index].gems
	end
	return gems
end

-- "First-rate · Peak at 300" for the board; only the name at the highest rank.
function DuelConfig.describeRank(points: unknown): string
	local name = DuelConfig.RANKS[DuelConfig.rank(points)].name
	local following = DuelConfig.nextRank(points)
	return if following then `{name} · {following.name} at {following.points}` else name
end

-- 戰書 Challenge log ------------------------------------------------------------------------------------------

local function readLogEntry(raw: unknown, now: number): LogEntry?
	if type(raw) ~= "table" then
		return nil
	end
	local entry = raw :: any
	local name, at = entry.name, entry.at
	if type(name) ~= "string" or name == "" or type(entry.won) ~= "boolean" then
		return nil
	end
	if not isFiniteNumber(at) or at <= 0 or at > now + DuelConfig.LOG_CLOCK_SLACK_SECONDS then
		return nil
	end
	local key = entry.key
	return {
		name = string.sub(name, 1, DuelConfig.MAX_NAME_LENGTH),
		won = entry.won,
		at = math.floor(at),
		key = if type(key) == "string" and #key <= 20 and string.match(key, "^%d+$") ~= nil then key else nil,
	}
end

-- A stored list as at most LOG_MAX well-formed entries, newest first. Anything malformed is left out.
function DuelConfig.sanitizeLog(raw: unknown, now: number): { LogEntry }
	local log: { LogEntry } = {}
	if type(raw) ~= "table" then
		return log
	end
	for index = 1, DuelConfig.LOG_MAX * 2 do
		local entry = readLogEntry((raw :: any)[index], now)
		if entry then
			table.insert(log, entry)
		end
	end
	table.sort(log, function(a: LogEntry, b: LogEntry): boolean
		return a.at > b.at
	end)
	for index = #log, DuelConfig.LOG_MAX + 1, -1 do
		log[index] = nil
	end
	return log
end

-- The stored list with `entry` added, as it is written back. A malformed entry adds nothing.
function DuelConfig.appendLog(raw: unknown, entry: unknown, now: number): { LogEntry }
	local log = DuelConfig.sanitizeLog(raw, now)
	local added = readLogEntry(entry, now)
	if added then
		table.insert(log, 1, added)
	end
	return DuelConfig.sanitizeLog(log, now)
end

-- 雪恥 Avenge: a challenge the defender lost, by a challenger whose team can be looked up, can be duelled
-- back. It is an ordinary duel: it spends one of the day's duels and pays by the rival's tier.
function DuelConfig.canAvenge(entry: LogEntry): boolean
	return entry.won and entry.key ~= nil
end

-- Names one challenge, to remember it was avenged.
function DuelConfig.logId(entry: LogEntry): string
	return `{entry.key or ""}:{entry.at}`
end

-- 守擂 Holds that can be paid now: challenges in `log` the team held, newer than the last one paid for, up
-- to what is left of the day's HOLD_DAILY. `newestAt` is the time of the newest of them, to save as
-- `holdAt`. The oldest are paid first, so holds past the day's limit wait for tomorrow while they stay in
-- the log. Call `rollover` first.
function DuelConfig.planHolds(save: SaveData, log: { LogEntry }): (number, number)
	local room = DuelConfig.HOLD_DAILY - save.holds
	local times: { number } = {}
	for _, entry in log do
		if not entry.won and entry.at > save.holdAt then
			table.insert(times, entry.at)
		end
	end
	table.sort(times)
	local count = math.clamp(#times, 0, math.max(room, 0))
	if count == 0 then
		return 0, save.holdAt
	end
	return count, times[count]
end

-- "just now", "5m ago", "3h ago", "2d ago"
function DuelConfig.formatAge(seconds: number): string
	if seconds ~= seconds or seconds < 60 then
		return "just now"
	elseif seconds < 3600 then
		return `{math.floor(seconds / 60)}m ago`
	elseif seconds < DuelConfig.SECONDS_PER_DAY then
		return `{math.floor(seconds / 3600)}h ago`
	end
	return `{math.floor(seconds / DuelConfig.SECONDS_PER_DAY)}d ago`
end

-- "Wei beat your team · 3h ago" / "Your team held against Wei · 3h ago"
function DuelConfig.logLine(entry: { name: string, won: boolean, at: number }, now: number): string
	local age = DuelConfig.formatAge(now - entry.at)
	return if entry.won then `{entry.name} beat your team · {age}` else `Your team held against {entry.name} · {age}`
end

-- Save ----------------------------------------------------------------------------------------------------

function DuelConfig.defaultSave(): SaveData
	return { dayId = 0, attempts = 0, weekId = 0, points = 0, holds = 0, holdAt = 0, rank = 1, demonDay = 0 }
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
		-- A save from before ranks has none paid. A rank above the points' own was never earned.
		local rank = raw.rank
		if isFiniteNumber(rank) then
			save.rank = math.clamp(math.floor(rank :: number), 1, DuelConfig.rank(save.points))
		end
	end
	local holds, holdAt = raw.holds, raw.holdAt
	if isFiniteNumber(holds) and save.dayId > 0 then
		save.holds = math.clamp(math.floor(holds :: number), 0, DuelConfig.HOLD_DAILY)
	end
	if isFiniteNumber(holdAt) then
		-- A time ahead of the clock would refuse every later hold.
		save.holdAt = math.clamp(math.floor(holdAt :: number), 0, now + DuelConfig.LOG_CLOCK_SLACK_SECONDS)
	end
	-- A save from before the Inner Demon has not beaten it. A day ahead of the clock would hide it.
	local demonDay = raw.demonDay
	if
		isFiniteNumber(demonDay)
		and (demonDay :: number) % 1 == 0
		and (demonDay :: number) >= 1
		and (demonDay :: number) <= DuelConfig.getDayId(now)
	then
		save.demonDay = demonDay :: number
	end
	return save
end

-- 心魔 True when the Inner Demon has not been beaten on the UTC day of `now`.
function DuelConfig.demonReady(save: SaveData, now: number): boolean
	return save.demonDay ~= DuelConfig.getDayId(now)
end

-- 心魔 The player's own team under the demon's name.
function DuelConfig.demon(defense: Defense): Defense
	return { name = DuelConfig.DEMON_NAME, level = defense.level, lineup = defense.lineup }
end

-- Lazy resets: a new day gives the attempts back, a new week zeroes the points. True when either changed.
function DuelConfig.rollover(save: SaveData, now: number): boolean
	local changed = false
	local dayId = DuelConfig.getDayId(now)
	if save.dayId ~= dayId then
		save.dayId = dayId
		save.attempts = 0
		save.holds = 0
		changed = true
	end
	local weekId = TowerConfig.getWeekId(now)
	if save.weekId ~= weekId then
		save.weekId = weekId
		save.points = 0
		save.rank = 1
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
