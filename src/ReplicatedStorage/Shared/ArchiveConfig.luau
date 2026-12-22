--!strict

-- Archive of Deeds: one-time milestones beside the Hero Archive collection chests (HeroRoster.ArchiveMilestones,
-- claimed through HeroLineupService). Stage milestones track the best stage ever cleared, so a Sect Rebirth never
-- re-locks them; hero-level milestones count owned heroes at or above a level. ArchiveService (server) owns the
-- saved state and every grant; clients only use these helpers to preview progress.

export type Kind = "stage" | "heroLevel"

export type Reward = {
	coins: number,
	gems: number,
	spiritIron: number,
}

export type Milestone = {
	id: string,
	kind: Kind,
	title: string,
	hanzi: string,
	goal: number, -- stage: best stage cleared; heroLevel: owned heroes at `level` or higher
	level: number, -- heroLevel only (0 for stage milestones)
	reward: Reward,
}

export type Section = {
	kind: Kind,
	title: string,
	hanzi: string,
}

-- Saved as the optional profile key `archive`.
export type SaveData = {
	bestStage: number, -- highest story stage ever cleared; kept through Sect Rebirth
	claimed: { [string]: boolean }, -- milestone id -> true once its reward was granted
}

local ArchiveConfig = {
	MAX_STAGE = 1e6,
	MAX_ID_LENGTH = 32,
}

ArchiveConfig.Sections = {
	{ kind = "stage", title = "Stage Records", hanzi = "關" },
	{ kind = "heroLevel", title = "Hero Cultivation", hanzi = "修" },
} :: { Section }

local function reward(coins: number, gems: number, spiritIron: number): Reward
	return { coins = coins, gems = gems, spiritIron = spiritIron }
end

local function stage(id: string, title: string, hanzi: string, goal: number, prize: Reward): Milestone
	return { id = id, kind = "stage", title = title, hanzi = hanzi, goal = goal, level = 0, reward = prize }
end

local function heroLevel(
	id: string,
	title: string,
	hanzi: string,
	count: number,
	level: number,
	prize: Reward
): Milestone
	return { id = id, kind = "heroLevel", title = title, hanzi = hanzi, goal = count, level = level, reward = prize }
end

ArchiveConfig.Milestones = {
	stage("stage_10", "Gate of the First Trial", "初", 10, reward(2000, 40, 20)),
	stage("stage_25", "Bamboo Pass Held", "竹", 25, reward(5000, 80, 40)),
	stage("stage_50", "Fifty Banners Fallen", "旗", 50, reward(12000, 150, 80)),
	stage("stage_100", "Hundred-Stage Peak", "峰", 100, reward(30000, 300, 150)),
	stage("stage_200", "Above the Clouds", "雲", 200, reward(75000, 600, 300)),
	heroLevel("hero_lv20_x1", "First Step of Cultivation", "一", 1, 20, reward(1500, 30, 15)),
	heroLevel("hero_lv20_x5", "Five Disciples Tempered", "五", 5, 20, reward(4000, 60, 30)),
	heroLevel("hero_lv50_x1", "Halfway to Mastery", "半", 1, 50, reward(8000, 100, 60)),
	heroLevel("hero_lv50_x5", "A Squad of Masters", "隊", 5, 50, reward(20000, 200, 120)),
	heroLevel("hero_lv100_x1", "Peak of the Mortal Realm", "極", 1, 100, reward(40000, 400, 200)),
} :: { Milestone }

local byId: { [string]: Milestone } = {}
for _, milestone in ArchiveConfig.Milestones do
	assert(byId[milestone.id] == nil, `duplicate Archive milestone id '{milestone.id}'`)
	assert(#milestone.id <= ArchiveConfig.MAX_ID_LENGTH, `Archive milestone id '{milestone.id}' too long`)
	byId[milestone.id] = milestone
end

function ArchiveConfig.getMilestone(id: unknown): Milestone?
	if typeof(id) ~= "string" or #id > ArchiveConfig.MAX_ID_LENGTH then
		return nil
	end
	return byId[id]
end

-- Current progress toward `milestone.goal`. `heroLevels` holds every owned hero's level.
function ArchiveConfig.getProgress(milestone: Milestone, bestStage: number, heroLevels: { number }): number
	if milestone.kind == "stage" then
		return math.max(0, math.floor(bestStage))
	end
	local count = 0
	for _, level in heroLevels do
		if level >= milestone.level then
			count += 1
		end
	end
	return count
end

function ArchiveConfig.isComplete(milestone: Milestone, bestStage: number, heroLevels: { number }): boolean
	return ArchiveConfig.getProgress(milestone, bestStage, heroLevels) >= milestone.goal
end

function ArchiveConfig.describe(milestone: Milestone): string
	if milestone.kind == "stage" then
		return `Clear Stage {milestone.goal}`
	end
	if milestone.goal == 1 then
		return `Raise a hero to Lv {milestone.level}`
	end
	return `Raise {milestone.goal} heroes to Lv {milestone.level}`
end

-- Unclaimed milestones whose goal is met.
function ArchiveConfig.countReady(save: SaveData, heroLevels: { number }): number
	local count = 0
	for _, milestone in ArchiveConfig.Milestones do
		if not save.claimed[milestone.id] and ArchiveConfig.isComplete(milestone, save.bestStage, heroLevels) then
			count += 1
		end
	end
	return count
end

function ArchiveConfig.formatNumber(value: number): string
	local text = tostring(math.floor(value))
	local formatted = string.reverse((string.gsub(string.reverse(text), "(%d%d%d)", "%1,")))
	return (string.gsub(formatted, "^(-?),", "%1"))
end

function ArchiveConfig.formatReward(prize: Reward): string
	local parts = {}
	if prize.coins > 0 then
		table.insert(parts, `{ArchiveConfig.formatNumber(prize.coins)} Coins`)
	end
	if prize.gems > 0 then
		table.insert(parts, `{ArchiveConfig.formatNumber(prize.gems)} Jade Gems`)
	end
	return table.concat(parts, "  ·  ")
end

function ArchiveConfig.createDefault(): SaveData
	return { bestStage = 0, claimed = {} }
end

-- Missing or invalid data starts an empty record; unknown milestone ids are dropped.
function ArchiveConfig.sanitize(raw: unknown): SaveData
	local save = ArchiveConfig.createDefault()
	if typeof(raw) ~= "table" then
		return save
	end
	local data = raw :: any
	local best = data.bestStage
	if typeof(best) == "number" and best == best then
		save.bestStage = math.floor(math.clamp(best, 0, ArchiveConfig.MAX_STAGE))
	end
	if typeof(data.claimed) == "table" then
		for id, claimed in data.claimed do
			if claimed == true and ArchiveConfig.getMilestone(id) then
				save.claimed[id :: string] = true
			end
		end
	end
	return save
end

return ArchiveConfig
