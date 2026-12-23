--!strict

-- 徽章 Roblox badges: the milestones that award one, as pure data and rules. Badges.server awards them; the
-- client decides nothing and nothing is saved (Roblox keeps who owns a badge).
--
-- A badge is OFF until its `badgeId` is set. To turn one on, create the badge on the Creator Hub
-- (Experience > Engagement > Badges) with the name and description below and paste its id here.
--
-- Keys are only names in this file and in analytics; a badge's meaning must not change once its id is set,
-- because players who own it keep it.

export type Badge = {
	key: string,
	-- 0 = not created yet: never awarded.
	badgeId: number,
	-- Suggested name and description for the Creator Hub.
	name: string,
	description: string,
	-- Exactly one of the three: awarded on joining, on clearing Storyline stage `stage`, or on the first
	-- counted `metric` (the names the services pass to FeatProgress.add).
	join: boolean?,
	stage: number?,
	metric: string?,
}

local BadgeConfig = {
	-- BadgeService.CheckUserBadgesAsync takes at most this many ids in one call.
	CHECK_LIMIT = 10,
}

local badges: { Badge } = {
	{
		key = "welcome",
		badgeId = 0,
		name = "Entered the Rift",
		description = "You stepped into the world of Manhwa Rift Tower.",
		join = true,
	},
	{
		key = "story10",
		badgeId = 0,
		name = "Hidden Dragon",
		description = "Cleared Storyline stage 10, the end of Act I.",
		stage = 10,
	},
	{
		key = "story30",
		badgeId = 0,
		name = "The Regent's Seal",
		description = "Cleared Storyline stage 30.",
		stage = 30,
	},
	{
		key = "story60",
		badgeId = 0,
		name = "A Bid in Vermilion",
		description = "Cleared Storyline stage 60.",
		stage = 60,
	},
	{
		key = "story100",
		badgeId = 0,
		name = "The Tenth Room",
		description = "Cleared Storyline stage 100.",
		stage = 100,
	},
	{
		key = "story125",
		badgeId = 0,
		name = "The Last Summer",
		description = "Cleared Storyline stage 125, the end of the story.",
		stage = 125,
	},
	{
		key = "duel",
		badgeId = 0,
		name = "First Blood",
		description = "Won a Duel.",
		metric = "duel",
	},
	{
		key = "raid",
		badgeId = 0,
		name = "Demon Queller",
		description = "Fought in a Demon Raid.",
		metric = "raid",
	},
	{
		key = "realm",
		badgeId = 0,
		name = "Realm Walker",
		description = "Cleared a floor of the Secret Realm.",
		metric = "realm",
	},
	{
		key = "demon",
		badgeId = 0,
		name = "Heart Like Still Water",
		description = "Defeated your Inner Demon.",
		metric = "demon",
	},
}

BadgeConfig.Badges = badges

-- True when the badge has been created on the Creator Hub and its id pasted in.
function BadgeConfig.enabled(badge: Badge): boolean
	local id = badge.badgeId
	return type(id) == "number" and id == id and id > 0 and id == math.floor(id)
end

-- The enabled badges a player joining with `stage` Storyline stages cleared has earned.
function BadgeConfig.earnedAt(stage: unknown): { Badge }
	local cleared = if type(stage) == "number" and stage == stage then stage else 0
	local earned = {}
	for _, badge in badges do
		if BadgeConfig.enabled(badge) and (badge.join or (badge.stage ~= nil and cleared >= badge.stage)) then
			table.insert(earned, badge)
		end
	end
	return earned
end

-- The enabled badges the first counted `metric` earns.
function BadgeConfig.earnedBy(metric: unknown): { Badge }
	local earned = {}
	for _, badge in badges do
		if BadgeConfig.enabled(badge) and badge.metric ~= nil and badge.metric == metric then
			table.insert(earned, badge)
		end
	end
	return earned
end

return BadgeConfig
