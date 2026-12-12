--!strict

-- 功績 Feats: long-term goals with one-time rewards, as pure data and rules. The Feats service (server) owns
-- the save, the progress and the rewards; the client only names which track to claim from.
--
-- Each track follows one number the server already owns (a "metric") and has rising tiers. Tiers are claimed
-- in order, one per request, once each. Progress only ever rises: a Rebirth or a weekly reset does not take
-- a feat back.
--
-- Saved as the optional profile key `feats`: the best value of each metric and the tiers claimed per track.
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
	thresholds: { number },
}

export type SaveData = {
	best: { [string]: number },
	claimed: { [string]: number },
}

local FeatConfig = {
	MAX_VALUE = 1e9,
	-- Gems for a track's 1st, 2nd, ... tier. Tiers past the end pay the last entry.
	TIER_GEMS = { 10, 20, 30, 50, 80, 120 },
	-- A track's last tier also pays this.
	FINAL_EDICTS = 2,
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
		thresholds = { 1, 25, 75, 150, 250, 330 },
	},
	{
		id = "duel",
		title = "Sword Debate",
		goal = "Win {n} Duels",
		thresholds = { 1, 10, 30, 75, 150, 300 },
	},
	{
		id = "rush",
		title = "Giant Slayer",
		goal = "Win {n} Boss Rush fights",
		thresholds = { 3, 15, 45, 90, 180, 360 },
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

function FeatConfig.defaultSave(): SaveData
	return { best = {}, claimed = {} }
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
		return `{reward.gems} Gems, {reward.edicts} Edicts`
	end
	return `{reward.gems} Gems`
end

function FeatConfig.goalText(track: Track, tier: number): string
	return (string.gsub(track.goal, "{n}", tostring(track.thresholds[tier])))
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
	return count
end

return FeatConfig
