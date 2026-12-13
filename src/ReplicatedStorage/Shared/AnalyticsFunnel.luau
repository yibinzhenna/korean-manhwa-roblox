--!strict

-- The funnels reported to Roblox Analytics (Creator Hub > Analytics > Funnels), as pure data and rules.
-- Analytics.server.luau (server only) turns the steps returned here into AnalyticsService calls. Nothing is
-- saved: the server compares the facts it loaded from the profile with the facts after each change and logs
-- only the steps crossed in between.
--
-- Two funnels, because Roblox counts every step before a logged one as done:
--   * onboarding: Joined -> each guide step. A player who skips the guide stops where they skipped.
--   * story (STORY_FUNNEL): story stage milestones, whether or not the guide was finished.
-- Step numbers are what the dashboard orders by. Append new steps at the end of a funnel; never renumber.

local OnboardingConfig = require(script.Parent.OnboardingConfig)

export type Step = {
	funnel: "onboarding" | "story",
	step: number,
	name: string,
}

export type Facts = {
	-- OnboardingConfig index: 0..#Steps-1 = current guide step, DONE = finished or skipped.
	onboardingStep: number,
	-- Highest Storyline stage cleared this run (the BattleHighestStage attribute).
	highestStage: number,
}

local AnalyticsFunnel = {}

-- Story stages that close the funnel: first boss act, mid game, the Rebirth gate and the last stage.
AnalyticsFunnel.STAGE_MILESTONES = { 5, 10, 20, 30, 45, 60, 80, 100, 125 }

AnalyticsFunnel.Events = {
	TutorialSkipped = "TutorialSkipped",
	Summon = "Summon",
	Rebirth = "Rebirth",
	-- Mode use. Values: duel rival tier, Tower floor, raids used today, Boss Rush rung, stage number.
	DuelWin = "DuelWin",
	TowerFloor = "TowerFloor",
	RaidFight = "RaidFight",
	BossRushWin = "BossRushWin",
	HardClear = "HardClear",
	StoryLoss = "StoryLoss",
	HardLoss = "HardLoss",
	GiftCode = "GiftCode",
	-- Value: days away the return gift paid for.
	ReturnGift = "ReturnGift",
	-- Value: floors a Tower Swift Ascent skipped.
	TowerSweep = "TowerSweep",
	-- Gem shop. Value: Gems charged. A Daily Deal purchase is DailyDeal, any other is ShopBuy.
	ShopBuy = "ShopBuy",
	DailyDeal = "DailyDeal",
	-- Value: Gems paid by a play-time gift claim / by last week's ranking prize.
	PlaytimeGift = "PlaytimeGift",
	RankPrize = "RankPrize",
	-- A daily sign-in gift was claimed. Value: the day of the 7-day cycle.
	SignIn = "SignIn",
	-- 重出江湖 A sign-in after SignInConfig.RETURN_DAYS or more days away paid the return gift. Value: 1.
	SignInReturn = "SignInReturn",
	-- 徽章 A Roblox badge was awarded (Shared/BadgeConfig). Value: the badge id.
	BadgeAwarded = "BadgeAwarded",
	-- A returned expedition was claimed. Value: bench heroes that went.
	ExpeditionClaim = "ExpeditionClaim",
	-- Shards of a max-star hero were exchanged for Coins. Value: the shards exchanged.
	ShardExchange = "ShardExchange",
	-- 參悟 A hero's technique was studied to a new rank. Value: the rank reached.
	TechniqueStudied = "TechniqueStudied",
	-- 靈獸 Another spirit beast was brought out. Value: the BeastConfig index.
	BeastSet = "BeastSet",
	-- 靈獸 The bond with the spirit beast rose. Value: the bond level reached.
	BeastFed = "BeastFed",
	-- 陣法 The team changed to another battle formation. Value: the FormationConfig index.
	FormationSet = "FormationSet",
	-- 散功 A hero was reset to Lv 1 for a refund. Value: the level it was reset from.
	HeroReset = "HeroReset",
	-- A 經脈 acupoint was opened. Value: acupoints open afterwards.
	MeridianOpened = "MeridianOpened",
	-- A 秘境 Secret Realm floor was won. Value: the floor.
	RealmFloor = "RealmFloor",
	-- 門派試煉 A Sect Trial floor was won (Shared/SectTrialConfig). Value: the floor.
	SectTrialFloor = "SectTrialFloor",
	-- A player joined or founded a 同盟 Alliance. Value: 1.
	AllianceJoin = "AllianceJoin",
	-- The day's 速戰 Swift Hunt was used. Value: the stage farmed.
	SwiftHunt = "SwiftHunt",
	-- 奇遇 A chance encounter was paid with the Idle Spoils chest. Value: the farm stage.
	ChanceEncounter = "ChanceEncounter",
	-- A weekly 同盟 Alliance milestone was claimed. Value: the milestone.
	AllianceClaim = "AllianceClaim",
	AllianceTribute = "AllianceTribute",
	-- A member dismissed an idle member of their 同盟 Alliance. Value: 1.
	AllianceDismiss = "AllianceDismiss",
	-- The Train button levelled the deployed team. Value: the levels gained.
	TeamTrain = "TeamTrain",
	-- Refine all refined a hero's gear. Value: the refine levels bought.
	GearRefineAll = "GearRefineAll",
	-- Claim all on the Daily Bounties board. Value: the bounties and chests claimed.
	BountyClaimAll = "BountyClaimAll",
	-- A destined hero was named in the Summoning Hall.
	DestinedHero = "DestinedHero",
	-- Value: Gems granted by a Gem pack bought for Robux.
	GemPack = "GemPack",
	-- Value: Gems claimed from the Demon Raid's Joint Subjugation goals.
	RaidJointClaim = "RaidJointClaim",
	-- Value: held challenges paid for.
	DuelHoldClaim = "DuelHoldClaim",
	-- Value: the weekly rank (DuelConfig.RANKS index) reached and paid.
	DuelRank = "DuelRank",
	-- An Avenge duel was fought, won or lost.
	DuelAvenge = "DuelAvenge",
	-- 心魔 The Inner Demon was beaten and paid. Value: 1.
	DuelDemon = "DuelDemon",
	-- Feats board claims. Value: the track tier claimed / 1 per weekly task / season tiers claimed.
	FeatClaim = "FeatClaim",
	WeeklyTaskClaim = "WeeklyTaskClaim",
	SeasonClaim = "SeasonClaim",
}

AnalyticsFunnel.STORY_FUNNEL = "StoryProgress"

local onboarding: { Step } = { { funnel = "onboarding", step = 1, name = "Joined" } }
local tutorialStep: { number } = {}
for index, guide in OnboardingConfig.Steps do
	local step = #onboarding + 1
	tutorialStep[index] = step
	table.insert(onboarding, { funnel = "onboarding", step = step, name = `Guide: {guide.id}` })
end
local story: { Step } = {}
local stageStep: { [number]: number } = {}
for _, stage in AnalyticsFunnel.STAGE_MILESTONES do
	local step = #story + 1
	stageStep[stage] = step
	table.insert(story, { funnel = "story", step = step, name = `Stage {stage} cleared` })
end

AnalyticsFunnel.Onboarding = onboarding
AnalyticsFunnel.Story = story
AnalyticsFunnel.JOINED = onboarding[1]

-- A profile that has neither started the guide nor cleared a stage.
function AnalyticsFunnel.isNewPlayer(facts: Facts): boolean
	return facts.onboardingStep == 0 and facts.highestStage == 0
end

-- Guide steps finished when the index moves from `before` to `after`. Skipping jumps straight to DONE from
-- any step but the last, and finishes nothing.
local function guideStepsFinished(before: number, after: number): (number, number, boolean)
	local count = #OnboardingConfig.Steps
	if OnboardingConfig.isDone(before) then
		return 1, 0, false
	end
	if OnboardingConfig.isDone(after) then
		if before == count - 1 then
			return count, count, false
		end
		return 1, 0, true
	end
	return before + 1, after, false
end

-- Funnel steps crossed between two snapshots, in funnel order, and whether the guide was skipped. Skipping on
-- the last guide step cannot be told from finishing it (both publish DONE) and counts as finishing.
function AnalyticsFunnel.diff(before: Facts, after: Facts): ({ Step }, boolean)
	local crossed: { Step } = {}
	local first, last, skipped = guideStepsFinished(before.onboardingStep, after.onboardingStep)
	for index = first, last do
		table.insert(crossed, onboarding[tutorialStep[index]])
	end
	for _, stage in AnalyticsFunnel.STAGE_MILESTONES do
		if before.highestStage < stage and after.highestStage >= stage then
			table.insert(crossed, story[stageStep[stage]])
		end
	end
	return crossed, skipped
end

return AnalyticsFunnel
