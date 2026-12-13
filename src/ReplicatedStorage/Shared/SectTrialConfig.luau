--!strict

-- 門派試煉 Sect Trials: four permanent climbs, one per hero sect. Inside a trial only that sect's heroes fight
-- at full strength; every other hero on the team fights at OUTSIDER_SCALE of its ATK, HP and DEF. So a trial
-- asks for a team built from one sect. The Sect Trial service (server) owns the saved state, the daily limit,
-- the fight and every grant; clients only read these definitions to render the panel.
--
-- Floors: floor F of every trial fights the Tower's squad of floor F * TOWER_STEP (TowerConfig.floorEnemy, no
-- weekly trial) and pays that Tower floor's Coins and Spirit Iron once, so a trial floor never pays more of
-- those than the story stage of the same power paid on its first clear. Gems come every GEM_EVERY floors and
-- an Edict every EDICT_EVERY floors. Progress is never reset.
--
-- The day: each trial can be won DAILY_WINS times per UTC day (`getDayId`); a lost fight is not counted.
-- There is no reset job: `rollover` is applied lazily, on load and on every request.

local BattleConfig = require(script.Parent.Parent.BattleConfig)
local TowerConfig = require(script.Parent.TowerConfig)

export type Reward = TowerConfig.Reward

export type Trial = {
	-- The hero sect, a HeroRoster.Factions id.
	id: string,
	name: string,
	hanzi: string,
	-- The battle faction that sect's heroes fight as (BattleConfig.SECT_NAMES).
	faction: string,
}

export type Floor = {
	floor: number,
	towerFloor: number,
	power: number,
	templates: { BattleConfig.UnitTemplate },
	reward: Reward,
}

-- Saved as the optional profile key `sectTrials`.
export type SaveData = {
	-- Floors won, by trial id. Never reset.
	cleared: { [string]: number },
	dayId: number, -- 0 = never fought
	-- Floors won on `dayId`, by trial id.
	wins: { [string]: number },
}

local SectTrialConfig = {
	SECONDS_PER_DAY = 86400,
	UNLOCK_STAGE = 25,
	FLOOR_COUNT = 40,
	-- Trial floor F fights Tower floor F * TOWER_STEP.
	TOWER_STEP = 2,
	DAILY_WINS = 3,
	-- Share of ATK, HP and DEF a hero of another sect keeps inside a trial.
	OUTSIDER_SCALE = 0.5,
	GEM_EVERY = 5,
	GEMS = 20,
	EDICT_EVERY = 10,
	ATTEMPT_COOLDOWN_SECONDS = 20,
	MAX_DAY_ID = 1e7,
}

SectTrialConfig.Trials = {
	{ id = "MountHua", name = "Mount Hua", hanzi = "華", faction = "jade" },
	{ id = "Wudang", name = "Wudang", hanzi = "武", faction = "azure" },
	{ id = "Tang", name = "Tang", hanzi = "唐", faction = "crimson" },
	{ id = "Blood", name = "Blood", hanzi = "血", faction = "blood" },
} :: { Trial }

local byId: { [string]: Trial } = {}
for _, trial in SectTrialConfig.Trials do
	byId[trial.id] = trial
end

local function isFiniteNumber(value: unknown): boolean
	return type(value) == "number" and value == value and math.abs(value :: number) ~= math.huge
end

function SectTrialConfig.getTrial(id: unknown): Trial?
	return if type(id) == "string" then byId[id] else nil
end

-- Whole UTC days since the Unix epoch.
function SectTrialConfig.getDayId(now: number): number
	return math.floor(now / SectTrialConfig.SECONDS_PER_DAY)
end

-- os.time() of the next midnight UTC.
function SectTrialConfig.getResetTime(now: number): number
	return (SectTrialConfig.getDayId(now) + 1) * SectTrialConfig.SECONDS_PER_DAY
end

-- A whole, non-negative story stage, whatever is passed in.
function SectTrialConfig.readHighest(highest: unknown): number
	if not isFiniteNumber(highest) then
		return 0
	end
	return math.max(0, math.floor(highest :: number))
end

function SectTrialConfig.isUnlocked(highest: unknown): boolean
	return SectTrialConfig.readHighest(highest) >= SectTrialConfig.UNLOCK_STAGE
end

-- The stat multipliers a trial puts on the player's team: nothing for its own sect, OUTSIDER_SCALE for
-- everyone else.
function SectTrialConfig.boost(trial: Trial): BattleConfig.Boost
	return { atk = 1, hp = 1, def = 1, faction = trial.faction, outsider = SectTrialConfig.OUTSIDER_SCALE }
end

-- The floor's squad, power and one-time reward; the same in every trial. Out-of-range floors are clamped.
function SectTrialConfig.getFloor(floor: number): Floor
	local index = if isFiniteNumber(floor) then math.clamp(math.floor(floor), 1, SectTrialConfig.FLOOR_COUNT) else 1
	local towerFloor = index * SectTrialConfig.TOWER_STEP
	local enemy = TowerConfig.floorEnemy(towerFloor)
	local paid = TowerConfig.floorReward(towerFloor)
	return {
		floor = index,
		towerFloor = towerFloor,
		power = enemy.power,
		templates = enemy.templates,
		reward = {
			coins = paid.coins,
			gems = if index % SectTrialConfig.GEM_EVERY == 0 then SectTrialConfig.GEMS else 0,
			edicts = if index % SectTrialConfig.EDICT_EVERY == 0 then 1 else 0,
			spiritIron = paid.spiritIron,
		},
	}
end

SectTrialConfig.formatReward = TowerConfig.formatReward

-- Save --------------------------------------------------------------------------------------------------

function SectTrialConfig.defaultSave(): SaveData
	local save: SaveData = { cleared = {}, dayId = 0, wins = {} }
	for _, trial in SectTrialConfig.Trials do
		save.cleared[trial.id] = 0
		save.wins[trial.id] = 0
	end
	return save
end

local function readCount(value: unknown, limit: number): number
	if not isFiniteNumber(value) then
		return 0
	end
	return math.clamp(math.floor(value :: number), 0, limit)
end

-- Reads a stored `sectTrials` value. Anything missing or malformed becomes 0; a day stamp that has not begun
-- on this server's clock drops the day's wins (never the floors). Does not roll the day over; see `rollover`.
function SectTrialConfig.sanitize(data: unknown, now: number): SaveData
	local save = SectTrialConfig.defaultSave()
	if typeof(data) ~= "table" then
		return save
	end
	local raw = data :: any
	local cleared = if typeof(raw.cleared) == "table" then raw.cleared else {}
	for _, trial in SectTrialConfig.Trials do
		save.cleared[trial.id] = readCount(cleared[trial.id], SectTrialConfig.FLOOR_COUNT)
	end
	local dayId = raw.dayId
	if
		isFiniteNumber(dayId)
		and dayId == math.floor(dayId)
		and dayId >= 1
		and dayId <= SectTrialConfig.MAX_DAY_ID
		and dayId <= SectTrialConfig.getDayId(now)
	then
		save.dayId = dayId
		local wins = if typeof(raw.wins) == "table" then raw.wins else {}
		for _, trial in SectTrialConfig.Trials do
			save.wins[trial.id] = readCount(wins[trial.id], SectTrialConfig.DAILY_WINS)
		end
	end
	return save
end

-- Lazy daily reset, in place: on a new day the day's wins go back to 0. Returns true when it reset.
function SectTrialConfig.rollover(save: SaveData, now: number): boolean
	local current = SectTrialConfig.getDayId(now)
	if save.dayId == current then
		return false
	end
	save.dayId = current
	for _, trial in SectTrialConfig.Trials do
		save.wins[trial.id] = 0
	end
	return true
end

-- Climb -------------------------------------------------------------------------------------------------

-- The next floor of the trial, or nil when it is conquered.
function SectTrialConfig.nextFloor(save: SaveData, trialId: string): number?
	local cleared = save.cleared[trialId] or 0
	if cleared >= SectTrialConfig.FLOOR_COUNT then
		return nil
	end
	return cleared + 1
end

-- Wins the trial still allows today.
function SectTrialConfig.winsLeft(save: SaveData, trialId: string): number
	return math.max(0, SectTrialConfig.DAILY_WINS - (save.wins[trialId] or 0))
end

-- Seconds until another attempt is allowed; `lastAttemptAt` is the os.time() of the last one, if any.
function SectTrialConfig.cooldownRemaining(lastAttemptAt: number?, now: number): number
	if not lastAttemptAt then
		return 0
	end
	return math.clamp(
		lastAttemptAt + SectTrialConfig.ATTEMPT_COOLDOWN_SECONDS - now,
		0,
		SectTrialConfig.ATTEMPT_COOLDOWN_SECONDS
	)
end

export type AttemptRefusal = "locked" | "trial" | "done" | "spent" | "cooldown"

-- Decides an attempt on a save that has already been rolled over. The client names the trial only; the
-- floor fought is always that trial's `cleared + 1`.
function SectTrialConfig.planAttempt(
	save: SaveData,
	trialId: unknown,
	highest: unknown,
	lastAttemptAt: number?,
	now: number
): (number?, AttemptRefusal?)
	if not SectTrialConfig.isUnlocked(highest) then
		return nil, "locked"
	end
	local trial = SectTrialConfig.getTrial(trialId)
	if not trial then
		return nil, "trial"
	end
	local floor = SectTrialConfig.nextFloor(save, trial.id)
	if not floor then
		return nil, "done"
	end
	if SectTrialConfig.winsLeft(save, trial.id) <= 0 then
		return nil, "spent"
	end
	if SectTrialConfig.cooldownRemaining(lastAttemptAt, now) > 0 then
		return nil, "cooldown"
	end
	return floor, nil
end

-- Records a win on `floor` of the trial, in place. False (and nothing changes) unless it is the next floor
-- and a win is left today.
function SectTrialConfig.recordWin(save: SaveData, trialId: string, floor: number): boolean
	if SectTrialConfig.nextFloor(save, trialId) ~= floor or SectTrialConfig.winsLeft(save, trialId) <= 0 then
		return false
	end
	save.cleared[trialId] = floor
	save.wins[trialId] = (save.wins[trialId] or 0) + 1
	return true
end

-- Trials that can still be fought and won today; the Today board counts them.
function SectTrialConfig.openTrials(save: SaveData, highest: unknown): number
	if not SectTrialConfig.isUnlocked(highest) then
		return 0
	end
	local open = 0
	for _, trial in SectTrialConfig.Trials do
		if SectTrialConfig.nextFloor(save, trial.id) and SectTrialConfig.winsLeft(save, trial.id) > 0 then
			open += 1
		end
	end
	return open
end

return SectTrialConfig
