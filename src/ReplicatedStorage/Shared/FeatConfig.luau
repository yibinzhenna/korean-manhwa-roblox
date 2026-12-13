--!strict

-- 功績 Feats: long-term goals with one-time rewards, as pure data and rules. The Feats service (server) owns
-- the save, the progress and the rewards; the client only names which track to claim from.
--
-- Each track follows one number the server already owns (a "metric") and has rising tiers. Tiers are claimed
-- in order, one per request, once each. Progress only ever rises: a Rebirth or a weekly reset does not take
-- a feat back.
--
-- Weekly tasks sit beside the tracks: a handful of counted goals that start over every Monday 00:00 UTC (the
-- Tower's week) and pay once per week.
--
-- The season is a third, longer loop: every SEASON_WEEKS Tower weeks a new season starts from nothing. The
-- same counted things the weekly tasks follow (and Demon Raids) earn season points, up to
-- SEASON_DAILY_POINTS a day; every SEASON_TIER_POINTS points is a tier with a reward. Rewards not claimed
-- when the season ends are lost.
--
-- Saved as the optional profile key `feats`: the best value of each metric, the tiers claimed per track,
-- this week's task counters (`week`, added later; a save without it starts a fresh week) and the season
-- (`season`, added later still; a save without it starts a fresh season).
-- Track ids are save keys: never rename or reuse one. New tiers may be appended to a track; existing
-- thresholds must not be lowered below a claimed tier's meaning.

export type Reward = {
	gems: number,
	edicts: number,
}

export type Track = {
	-- Also the metric's name and the save key.
	id: string,
	title: string,
	-- "{n}" is replaced with the tier's threshold.
	goal: string,
	-- The goal when the threshold is 1, for tracks whose plural reads wrong there.
	goalOne: string?,
	thresholds: { number },
}

-- A weekly task: do `target` of one counted thing before the week ends. The chest (`chest = true`) counts
-- the week's claimed tasks instead.
export type Task = {
	-- Also the counter's name and the save key.
	id: string,
	title: string,
	target: number,
	reward: Reward,
	chest: boolean?,
}

export type WeekSave = {
	-- The week these numbers belong to (TowerConfig.getWeekId); 0 = never started.
	id: number,
	progress: { [string]: number },
	claimed: { [string]: boolean },
}

export type SeasonSave = {
	-- The season these numbers belong to (FeatConfig.seasonId); 0 = never started.
	id: number,
	points: number,
	-- Tiers already paid.
	claimed: number,
	-- The UTC day `today` belongs to, and the points earned on it.
	dayId: number,
	today: number,
}

-- One way to earn season points: `points` for each one of the counted thing `id`.
export type SeasonSource = {
	id: string,
	label: string,
	points: number,
}

export type SaveData = {
	best: { [string]: number },
	claimed: { [string]: number },
	week: WeekSave,
	season: SeasonSave,
}

local FeatConfig = {
	MAX_VALUE = 1e9,
	-- Gems for a track's 1st, 2nd, ... tier. Tiers past the end pay the last entry.
	TIER_GEMS = { 10, 20, 30, 50, 80, 120 },
	-- A track's last tier also pays this.
	FINAL_EDICTS = 2,
	MAX_WEEK_ID = 1e6,
	MAX_DAY_ID = 1e7,

	-- A season lasts this many Tower weeks.
	SEASON_WEEKS = 4,
	SEASON_TIERS = 30,
	SEASON_TIER_POINTS = 60,
	-- 18 full days of the 28 finish the season.
	SEASON_DAILY_POINTS = 100,
	SEASON_TIER_GEMS = 15,
	-- Every SEASON_MILESTONE-th tier pays this instead.
	SEASON_MILESTONE = 5,
	SEASON_MILESTONE_REWARD = { gems = 40, edicts = 1 },
	SEASON_FINAL_REWARD = { gems = 100, edicts = 3 },
}

local tracks: { Track } = {
	{
		id = "story",
		title = "Wanderer's Road",
		goal = "Clear Storyline stage {n}",
		thresholds = { 10, 25, 50, 75, 100, 125 },
	},
	{
		id = "hard",
		title = "Through Peril",
		goal = "Clear Storyline stage {n} on Hard",
		thresholds = { 10, 25, 50, 75, 100, 125 },
	},
	{
		id = "tower",
		title = "Tower Climber",
		goal = "Reach Tower floor {n}",
		thresholds = { 5, 15, 30, 50, 75, 100 },
	},
	{
		-- Dao Seals are capped (RebirthConfig.MAX_DAO_SEALS) and Rebirths stop at the cap, so the track
		-- follows the seals, not the number of Rebirths.
		id = "seals",
		title = "Many Lives",
		goal = "Earn {n} Dao Seals from Rebirths",
		goalOne = "Earn 1 Dao Seal from Rebirths",
		thresholds = { 1, 25, 75, 150, 250, 330 },
	},
	{
		id = "duel",
		title = "Sword Debate",
		goal = "Win {n} Duels",
		goalOne = "Win 1 Duel",
		thresholds = { 1, 10, 30, 75, 150, 300 },
	},
	{
		id = "rush",
		title = "Giant Slayer",
		goal = "Win {n} Boss Rush fights",
		thresholds = { 3, 15, 45, 90, 180, 360 },
	},
	-- Added later: both count from the day the track was added (the services reported these numbers
	-- before, but nothing kept them).
	{
		id = "raid",
		title = "Demon Queller",
		goal = "Fight {n} Demon Raids",
		thresholds = { 2, 10, 30, 60, 120, 240 },
	},
	{
		id = "summon",
		title = "Gathering of Heroes",
		goal = "Summon {n} times",
		thresholds = { 10, 50, 150, 300, 600, 1000 },
	},
	-- Follows `signIn.count`, which the SignIn service reports on each sign-in, so days signed in before
	-- the track was added count from the player's next sign-in.
	{
		id = "signin",
		title = "Steadfast Heart",
		goal = "Sign in on {n} days",
		thresholds = { 7, 30, 60, 100, 200, 365 },
	},
	-- Counts expeditions claimed after the track was added.
	{
		id = "expedition",
		title = "Far Roads",
		goal = "Bring home {n} expeditions",
		thresholds = { 3, 10, 30, 60, 120, 240 },
	},
}

local byId: { [string]: Track } = {}
for _, track in tracks do
	byId[track.id] = track
end

FeatConfig.Tracks = tracks

function FeatConfig.get(id: unknown): Track?
	return if type(id) == "string" then byId[id] else nil
end

local function wholeNumber(value: unknown, max: number): number
	if type(value) ~= "number" or value ~= value then
		return 0
	end
	return math.clamp(math.floor(value), 0, max)
end

-- Weekly tasks: every counter starts from 0 each week (see `rollWeek`). Task ids are save keys.
local tasks: { Task } = {
	{ id = "storyWin", title = "Win 10 Storyline fights", target = 10, reward = { gems = 30, edicts = 0 } },
	{ id = "floor", title = "Clear 5 Tower floors", target = 5, reward = { gems = 30, edicts = 0 } },
	{ id = "duel", title = "Win 10 Duels", target = 10, reward = { gems = 30, edicts = 0 } },
	{ id = "rush", title = "Win 6 Boss Rush fights", target = 6, reward = { gems = 30, edicts = 0 } },
	{ id = "summon", title = "Summon 10 times", target = 10, reward = { gems = 30, edicts = 0 } },
	-- Added later; the chest still asks for 4, so a player without the Demon Raid can finish the week.
	{ id = "raid", title = "Fight 6 Demon Raids", target = 6, reward = { gems = 30, edicts = 0 } },
	-- Added later still: the Secret Realm (a run of 9 floors every 2 days) and the daily Inner Demon.
	{ id = "realm", title = "Clear 12 Secret Realm floors", target = 12, reward = { gems = 30, edicts = 0 } },
	{ id = "demon", title = "Defeat your Inner Demon 4 times", target = 4, reward = { gems = 30, edicts = 0 } },
	{
		id = "chest",
		title = "Finish 4 weekly tasks",
		target = 4,
		reward = { gems = 50, edicts = 1 },
		chest = true,
	},
}

local taskById: { [string]: Task } = {}
for _, weekly in tasks do
	taskById[weekly.id] = weekly
end

FeatConfig.Tasks = tasks

function FeatConfig.getTask(id: unknown): Task?
	return if type(id) == "string" then taskById[id] else nil
end

local function defaultWeek(): WeekSave
	return { id = 0, progress = {}, claimed = {} }
end

local function defaultSeason(): SeasonSave
	return { id = 0, points = 0, claimed = 0, dayId = 0, today = 0 }
end

function FeatConfig.defaultSave(): SaveData
	return { best = {}, claimed = {}, week = defaultWeek(), season = defaultSeason() }
end

-- Season --------------------------------------------------------------------------------------------------

-- The ids are the names the services pass to FeatProgress.add.
local seasonSources: { SeasonSource } = {
	{ id = "storyWin", label = "Storyline win", points = 2 },
	{ id = "floor", label = "Tower floor", points = 3 },
	{ id = "duel", label = "Duel win", points = 4 },
	{ id = "rush", label = "Boss Rush win", points = 5 },
	{ id = "raid", label = "Demon Raid", points = 10 },
	{ id = "summon", label = "Summon", points = 1 },
	{ id = "realm", label = "Secret Realm floor", points = 3 },
	{ id = "demon", label = "Inner Demon", points = 5 },
}
local seasonSourceById: { [string]: SeasonSource } = {}
for _, source in seasonSources do
	seasonSourceById[source.id] = source
end

FeatConfig.SeasonSources = seasonSources
FeatConfig.SEASON_MAX_POINTS = FeatConfig.SEASON_TIERS * FeatConfig.SEASON_TIER_POINTS

-- The season a Tower week belongs to. Always >= 1, so 0 can mean "never started".
function FeatConfig.seasonId(weekId: number): number
	return math.floor(math.max(weekId, 0) / FeatConfig.SEASON_WEEKS) + 1
end

-- The first Tower week after the season.
function FeatConfig.seasonEndWeek(seasonId: number): number
	return seasonId * FeatConfig.SEASON_WEEKS
end

-- Starts the season over when the save belongs to another one, and the day's points when the day changed.
-- True when anything was reset.
function FeatConfig.rollSeason(save: SaveData, seasonId: number, dayId: number): boolean
	local season = save.season
	if season.id ~= seasonId then
		save.season = defaultSeason()
		save.season.id = seasonId
		save.season.dayId = dayId
		return true
	end
	if season.dayId ~= dayId then
		season.dayId = dayId
		season.today = 0
		return true
	end
	return false
end

-- Tiers the season's points have reached.
function FeatConfig.seasonTier(points: number): number
	return math.min(math.floor(points / FeatConfig.SEASON_TIER_POINTS), FeatConfig.SEASON_TIERS)
end

function FeatConfig.seasonReward(tier: number): Reward
	if tier >= FeatConfig.SEASON_TIERS then
		return FeatConfig.SEASON_FINAL_REWARD
	elseif tier % FeatConfig.SEASON_MILESTONE == 0 then
		return FeatConfig.SEASON_MILESTONE_REWARD
	end
	return { gems = FeatConfig.SEASON_TIER_GEMS, edicts = 0 }
end

-- Counts `amount` of a season source. True when the points rose; they stop at the day's and the season's
-- ceiling.
function FeatConfig.addSeason(save: SaveData, id: string, amount: unknown): boolean
	local source = seasonSourceById[id]
	if not source then
		return false
	end
	local season = save.season
	local room = math.min(FeatConfig.SEASON_DAILY_POINTS - season.today, FeatConfig.SEASON_MAX_POINTS - season.points)
	local earned = math.min(wholeNumber(amount, FeatConfig.SEASON_MAX_POINTS) * source.points, room)
	if earned <= 0 then
		return false
	end
	season.points += earned
	season.today += earned
	return true
end

-- Season tiers reached and not yet paid.
function FeatConfig.seasonClaimable(season: SeasonSave): number
	return math.max(FeatConfig.seasonTier(season.points) - season.claimed, 0)
end

-- Marks every reached tier paid and returns how many there were with their rewards added up; nil when
-- nothing is claimable.
function FeatConfig.claimSeason(save: SaveData): (number?, Reward?)
	local season = save.season
	local count = FeatConfig.seasonClaimable(season)
	if count <= 0 then
		return nil, nil
	end
	local total: Reward = { gems = 0, edicts = 0 }
	for tier = season.claimed + 1, season.claimed + count do
		local reward = FeatConfig.seasonReward(tier)
		total.gems += reward.gems
		total.edicts += reward.edicts
	end
	season.claimed += count
	return count, total
end

-- The task's progress this week, never above its target.
function FeatConfig.taskProgress(save: SaveData, weekly: Task): number
	local done = 0
	if weekly.chest then
		for _, other in tasks do
			if not other.chest and save.week.claimed[other.id] then
				done += 1
			end
		end
	else
		done = save.week.progress[weekly.id] or 0
	end
	return math.min(done, weekly.target)
end

function FeatConfig.taskClaimable(save: SaveData, weekly: Task): boolean
	return not save.week.claimed[weekly.id] and FeatConfig.taskProgress(save, weekly) >= weekly.target
end

-- Starts the week over when the save belongs to another one. True when it did.
function FeatConfig.rollWeek(save: SaveData, weekId: number): boolean
	if save.week.id == weekId then
		return false
	end
	save.week = defaultWeek()
	save.week.id = weekId
	return true
end

-- Counts toward a weekly task. True when its progress rose.
function FeatConfig.addWeekly(save: SaveData, id: string, amount: unknown): boolean
	local weekly = taskById[id]
	if not weekly or weekly.chest then
		return false
	end
	local before = save.week.progress[id] or 0
	local after = math.min(before + wholeNumber(amount, weekly.target), weekly.target)
	if after <= before then
		return false
	end
	save.week.progress[id] = after
	return true
end

-- Marks the task claimed and returns its reward; nil when it is not claimable.
function FeatConfig.claimTask(save: SaveData, weekly: Task): Reward?
	if not FeatConfig.taskClaimable(save, weekly) then
		return nil
	end
	save.week.claimed[weekly.id] = true
	return weekly.reward
end

-- Any stored value -> a valid SaveData. Unknown tracks are dropped; a track's claimed tiers never exceed the
-- tiers its best value has reached.
function FeatConfig.sanitize(data: unknown): SaveData
	local save = FeatConfig.defaultSave()
	if type(data) ~= "table" then
		return save
	end
	local raw = data :: { [string]: unknown }
	local best = if type(raw.best) == "table" then raw.best :: { [string]: unknown } else {}
	local claimed = if type(raw.claimed) == "table" then raw.claimed :: { [string]: unknown } else {}
	for _, track in tracks do
		local value = wholeNumber(best[track.id], FeatConfig.MAX_VALUE)
		if value > 0 then
			save.best[track.id] = value
		end
		local count = math.min(wholeNumber(claimed[track.id], #track.thresholds), FeatConfig.reached(track, value))
		if count > 0 then
			save.claimed[track.id] = count
		end
	end
	local week: { [string]: unknown } = if type(raw.week) == "table" then raw.week :: { [string]: unknown } else {}
	local progress = if type(week.progress) == "table" then week.progress :: { [string]: unknown } else {}
	local taken = if type(week.claimed) == "table" then week.claimed :: { [string]: unknown } else {}
	save.week.id = wholeNumber(week.id, FeatConfig.MAX_WEEK_ID)
	for _, weekly in tasks do
		if not weekly.chest then
			local done = wholeNumber(progress[weekly.id], weekly.target)
			if done > 0 then
				save.week.progress[weekly.id] = done
			end
		end
	end
	-- Tasks before the chest, so the chest is checked against the tasks kept.
	for _, weekly in tasks do
		if taken[weekly.id] == true and FeatConfig.taskProgress(save, weekly) >= weekly.target then
			save.week.claimed[weekly.id] = true
		end
	end
	local season: { [string]: unknown } = if type(raw.season) == "table"
		then raw.season :: { [string]: unknown }
		else {}
	save.season.id = wholeNumber(season.id, FeatConfig.MAX_WEEK_ID)
	save.season.points = wholeNumber(season.points, FeatConfig.SEASON_MAX_POINTS)
	save.season.claimed = wholeNumber(season.claimed, FeatConfig.seasonTier(save.season.points))
	save.season.dayId = wholeNumber(season.dayId, FeatConfig.MAX_DAY_ID)
	save.season.today = wholeNumber(season.today, FeatConfig.SEASON_DAILY_POINTS)
	return save
end

-- How many of the track's tiers `value` has reached.
function FeatConfig.reached(track: Track, value: number): number
	local count = 0
	for index, threshold in track.thresholds do
		if value >= threshold then
			count = index
		else
			break
		end
	end
	return count
end

function FeatConfig.reward(track: Track, tier: number): Reward
	return {
		gems = FeatConfig.TIER_GEMS[math.min(tier, #FeatConfig.TIER_GEMS)],
		edicts = if tier == #track.thresholds then FeatConfig.FINAL_EDICTS else 0,
	}
end

function FeatConfig.formatReward(reward: Reward): string
	if reward.edicts > 0 then
		return `{reward.gems} Gems, {reward.edicts} {if reward.edicts == 1 then "Edict" else "Edicts"}`
	end
	return `{reward.gems} Gems`
end

function FeatConfig.goalText(track: Track, tier: number): string
	local threshold = track.thresholds[tier]
	if threshold == 1 and track.goalOne then
		return track.goalOne
	end
	return (string.gsub(track.goal, "{n}", tostring(threshold)))
end

-- Raises the metric's best value. True when it rose.
function FeatConfig.reach(save: SaveData, id: string, value: unknown): boolean
	if not byId[id] then
		return false
	end
	local whole = wholeNumber(value, FeatConfig.MAX_VALUE)
	if whole <= (save.best[id] or 0) then
		return false
	end
	save.best[id] = whole
	return true
end

-- Adds to a counted metric. True when it rose.
function FeatConfig.add(save: SaveData, id: string, amount: unknown): boolean
	local whole = wholeNumber(amount, FeatConfig.MAX_VALUE)
	return whole > 0 and FeatConfig.reach(save, id, (save.best[id] or 0) + whole)
end

-- The next tier of the track the player may claim now, or nil.
function FeatConfig.claimable(save: SaveData, track: Track): number?
	local nextTier = (save.claimed[track.id] or 0) + 1
	if nextTier <= FeatConfig.reached(track, save.best[track.id] or 0) then
		return nextTier
	end
	return nil
end

-- Marks the track's next tier claimed and returns it with its reward; nil when nothing is claimable.
function FeatConfig.claim(save: SaveData, track: Track): (number?, Reward?)
	local tier = FeatConfig.claimable(save, track)
	if not tier then
		return nil, nil
	end
	save.claimed[track.id] = tier
	return tier, FeatConfig.reward(track, tier)
end

-- Rewards waiting across every track.
function FeatConfig.pending(save: SaveData): number
	local count = 0
	for _, track in tracks do
		count += FeatConfig.reached(track, save.best[track.id] or 0) - (save.claimed[track.id] or 0)
	end
	for _, weekly in tasks do
		if FeatConfig.taskClaimable(save, weekly) then
			count += 1
		end
	end
	count += FeatConfig.seasonClaimable(save.season)
	return count
end

return FeatConfig
