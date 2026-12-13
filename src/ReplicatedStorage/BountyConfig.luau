--!strict

-- Daily Bounties: five small daily tasks plus two Daily Completion Chests. BountyService (server) owns the saved
-- state, progress and every grant; clients only read these definitions to render the scroll.
--
-- The day is the UTC calendar date (YYYY-MM-DD from os.date("!*t")). When the stored dayKey differs from today,
-- progress, claims and chests reset together.

export type Reward = {
	coins: number?,
	gems: number?,
	spiritIron: number?,
}

export type Bounty = {
	id: string,
	kind: string,
	title: string,
	description: string,
	glyph: string,
	target: number,
	reward: Reward,
}

export type Chest = {
	id: string,
	title: string,
	required: number, -- bounties claimed today
	reward: Reward,
}

-- Saved as the optional profile key `bounties`.
export type SaveData = {
	dayKey: string, -- "" = never started
	progress: { [string]: number },
	claimed: { [string]: boolean },
	chests: { [string]: boolean },
}

local BountyConfig = {
	SECONDS_PER_DAY = 86400,
	MAX_PROGRESS_STEP = 1000,
}

-- Progress kinds reported by the systems that complete them (see Bounties/BountyProgress).
BountyConfig.Kinds = {
	IdleWave = "idleWave",
	Boss = "boss",
	Forge = "forge",
	Summon = "summon",
	Spoils = "spoils",
}

BountyConfig.Bounties = {
	{
		id = "idle_waves",
		kind = BountyConfig.Kinds.IdleWave,
		title = "Clear 5 Idle Waves",
		description = "Let the squad hold the courtyard.",
		glyph = "波",
		target = 5,
		reward = { coins = 300 },
	},
	{
		id = "defeat_boss",
		kind = BountyConfig.Kinds.Boss,
		title = "Defeat 1 Boss",
		description = "Win a story stage boss battle.",
		glyph = "魁",
		target = 1,
		reward = { gems = 15 },
	},
	{
		id = "forge_gear",
		kind = BountyConfig.Kinds.Forge,
		title = "Forge or Refine 1 Gear",
		description = "Visit the armory anvil.",
		glyph = "鍛",
		target = 1,
		reward = { spiritIron = 40 },
	},
	{
		id = "perform_summon",
		kind = BountyConfig.Kinds.Summon,
		title = "Perform 1 Summon",
		description = "Issue an Edict in the Summoning Hall.",
		glyph = "召",
		target = 1,
		reward = { gems = 10 },
	},
	{
		id = "collect_spoils",
		kind = BountyConfig.Kinds.Spoils,
		title = "Collect Idle Spoils",
		description = "Gather what the squad has earned.",
		glyph = "寶",
		target = 1,
		reward = { coins = 200 },
	},
} :: { Bounty }

BountyConfig.Chests = {
	{
		id = "chest_3",
		title = "Lacquer Chest",
		required = 3,
		reward = { coins = 500, gems = 15 },
	},
	{
		id = "chest_5",
		title = "Imperial Chest",
		required = 5,
		reward = { gems = 30, spiritIron = 80 },
	},
} :: { Chest }

local bountiesById: { [string]: Bounty } = {}
for _, bounty in BountyConfig.Bounties do
	bountiesById[bounty.id] = bounty
end

local chestsById: { [string]: Chest } = {}
for _, chest in BountyConfig.Chests do
	chestsById[chest.id] = chest
end

function BountyConfig.getBounty(id: unknown): Bounty?
	if typeof(id) ~= "string" then
		return nil
	end
	return bountiesById[id]
end

function BountyConfig.getChest(id: unknown): Chest?
	if typeof(id) ~= "string" then
		return nil
	end
	return chestsById[id]
end

function BountyConfig.isKind(kind: unknown): boolean
	if typeof(kind) ~= "string" then
		return false
	end
	for _, value in BountyConfig.Kinds do
		if value == kind then
			return true
		end
	end
	return false
end

-- UTC calendar date as YYYY-MM-DD.
function BountyConfig.getDayKey(now: number): string
	local date = os.date("!*t", math.floor(now))
	return string.format("%04d-%02d-%02d", date.year, date.month, date.day)
end

-- os.time() of the next UTC midnight.
function BountyConfig.getResetTime(now: number): number
	local day = BountyConfig.SECONDS_PER_DAY
	return (math.floor(now / day) + 1) * day
end

function BountyConfig.createDefault(): SaveData
	return { dayKey = "", progress = {}, claimed = {}, chests = {} }
end

-- Resets the save in place when it belongs to an earlier day. Returns true when it reset.
function BountyConfig.rollover(save: SaveData, now: number): boolean
	local today = BountyConfig.getDayKey(now)
	if save.dayKey == today then
		return false
	end
	save.dayKey = today
	save.progress = {}
	save.claimed = {}
	save.chests = {}
	return true
end

function BountyConfig.getProgress(save: SaveData, bounty: Bounty): number
	return math.min(save.progress[bounty.id] or 0, bounty.target)
end

function BountyConfig.isBountyClaimable(save: SaveData, bounty: Bounty): boolean
	return not save.claimed[bounty.id] and BountyConfig.getProgress(save, bounty) >= bounty.target
end

function BountyConfig.countClaimed(save: SaveData): number
	local count = 0
	for _, bounty in BountyConfig.Bounties do
		if save.claimed[bounty.id] then
			count += 1
		end
	end
	return count
end

function BountyConfig.isChestClaimable(save: SaveData, chest: Chest): boolean
	return not save.chests[chest.id] and BountyConfig.countClaimed(save) >= chest.required
end

-- True when any bounty or chest is ready to claim (drives the unread dot).
function BountyConfig.hasClaimable(save: SaveData): boolean
	for _, bounty in BountyConfig.Bounties do
		if BountyConfig.isBountyClaimable(save, bounty) then
			return true
		end
	end
	for _, chest in BountyConfig.Chests do
		if BountyConfig.isChestClaimable(save, chest) then
			return true
		end
	end
	return false
end

export type ClaimAll = {
	bounties: { string },
	chests: { string },
	reward: Reward,
}

-- Marks every finished bounty claimed, then every chest those claims open, and returns what was marked with
-- the summed reward; nil (and no change) when nothing is ready. `undoClaimAll` takes the marks back.
function BountyConfig.claimAll(save: SaveData): ClaimAll?
	local bounties, chests = {}, {}
	local coins, gems, iron = 0, 0, 0
	local function add(reward: Reward)
		coins += reward.coins or 0
		gems += reward.gems or 0
		iron += reward.spiritIron or 0
	end
	for _, bounty in BountyConfig.Bounties do
		if BountyConfig.isBountyClaimable(save, bounty) then
			save.claimed[bounty.id] = true
			table.insert(bounties, bounty.id)
			add(bounty.reward)
		end
	end
	for _, chest in BountyConfig.Chests do
		if BountyConfig.isChestClaimable(save, chest) then
			save.chests[chest.id] = true
			table.insert(chests, chest.id)
			add(chest.reward)
		end
	end
	if #bounties == 0 and #chests == 0 then
		return nil
	end
	return { bounties = bounties, chests = chests, reward = { coins = coins, gems = gems, spiritIron = iron } }
end

function BountyConfig.undoClaimAll(save: SaveData, claim: ClaimAll)
	for _, id in claim.bounties do
		save.claimed[id] = nil
	end
	for _, id in claim.chests do
		save.chests[id] = nil
	end
end

-- "300 Coins · 15 Gems · 40 Spirit Iron"
function BountyConfig.formatReward(reward: Reward): string
	local parts = {}
	if reward.coins and reward.coins > 0 then
		table.insert(parts, `{reward.coins} Coins`)
	end
	if reward.gems and reward.gems > 0 then
		table.insert(parts, `{reward.gems} Gems`)
	end
	if reward.spiritIron and reward.spiritIron > 0 then
		table.insert(parts, `{reward.spiritIron} Spirit Iron`)
	end
	return table.concat(parts, " · ")
end

local function isFiniteNumber(value: unknown): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function readDayKey(value: unknown): string
	if typeof(value) == "string" and string.match(value, "^%d%d%d%d%-%d%d%-%d%d$") then
		return value
	end
	return ""
end

function BountyConfig.sanitize(raw: unknown): SaveData
	local save = BountyConfig.createDefault()
	if typeof(raw) ~= "table" then
		return save
	end
	local data = raw :: any
	save.dayKey = readDayKey(data.dayKey)
	if save.dayKey == "" then
		return save
	end

	local progress = if typeof(data.progress) == "table" then data.progress else {}
	local claimed = if typeof(data.claimed) == "table" then data.claimed else {}
	for _, bounty in BountyConfig.Bounties do
		local value = progress[bounty.id]
		if isFiniteNumber(value) then
			local amount = math.clamp(math.floor(value :: number), 0, bounty.target)
			if amount > 0 then
				save.progress[bounty.id] = amount
			end
		end
		if claimed[bounty.id] == true and (save.progress[bounty.id] or 0) >= bounty.target then
			save.claimed[bounty.id] = true
		end
	end

	local chests = if typeof(data.chests) == "table" then data.chests else {}
	local claimedCount = BountyConfig.countClaimed(save)
	for _, chest in BountyConfig.Chests do
		if chests[chest.id] == true and claimedCount >= chest.required then
			save.chests[chest.id] = true
		end
	end
	return save
end

return BountyConfig
