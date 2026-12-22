--!strict

-- The arena guide: the step list, remote names and the pure progress rules shared by
-- OnboardingService (server, authoritative) and OnboardingUI (client, presentation only).
--
-- Progress is one integer, saved as the optional profile key `onboardingStep` and mirrored to the Player
-- attribute `OnboardingStep`: 0..#Steps-1 = index of the current step (0-based), DONE = finished or skipped.
-- A profile without the key belongs to a new player (0) unless they already cleared Stage 1 (DONE).

local OnboardingConfig = {}

export type Kind = "panelOpened" | "recruit" | "heroLevel" | "stageCleared"

export type Step = {
	id: string,
	kind: Kind,
	title: string,
	hint: string,
	panels: { string }?,
	level: number?,
	stage: number?,
	rewardCoins: number?,
}

export type Facts = {
	highestStage: number,
	maxHeroLevel: number,
	recruited: boolean?,
}

OnboardingConfig.ATTRIBUTE = "OnboardingStep"
OnboardingConfig.PROFILE_KEY = "onboardingStep"
OnboardingConfig.VERSION = 2
OnboardingConfig.RECRUITED_ATTRIBUTE = "HasRecruitedFighter"
OnboardingConfig.FIRST_RECRUIT_HERO_INTENT = "FirstRecruitFightHero"
OnboardingConfig.RECRUIT_FOCUS_ATTRIBUTE = "OnboardingRecruitFocus"
OnboardingConfig.DONE = 999
OnboardingConfig.FOLDER_NAME = "OnboardingRemotes"
OnboardingConfig.ACTION = "OnboardingAction"

OnboardingConfig.Actions = {
	Complete = "Complete", -- (stepId)
	Skip = "Skip",
}

OnboardingConfig.GUIDE = {
	heroId = "char_0001",
	title = "Arena Guide",
}

OnboardingConfig.SERVER_KINDS = {
	recruit = true,
	heroLevel = true,
	stageCleared = true,
} :: { [string]: boolean }

OnboardingConfig.Steps = {
	{
		id = "first_summon",
		kind = "panelOpened",
		panels = { "SummoningHall" },
		title = "Open Summon",
		hint = "Find Summon at the bottom of the arena.",
	},
	{
		id = "make_recruit",
		kind = "recruit",
		title = "Get your first recruit",
		hint = "Claim the free Starter Pack or summon one fighter.",
	},
	{
		id = "open_heroines",
		kind = "panelOpened",
		panels = { "Heroes" },
		title = "Open Heroines",
		hint = "See your fighters and lineup here.",
	},
	{
		id = "upgrade_hero",
		kind = "heroLevel",
		level = 2,
		title = "Train a fighter",
		hint = "Pick a fighter you own, then tap Level +1.",
	},
	{
		id = "clear_stage_1",
		kind = "stageCleared",
		stage = 1,
		rewardCoins = 100,
		title = "Challenge the boss",
		hint = "Win to unlock Stage 2 and earn 100 bonus Won.",
	},
	{
		id = "open_story",
		kind = "panelOpened",
		panels = { "Story", "Storyline" },
		title = "Explore the stages",
		hint = "Open Stages to see the next boss and your progress.",
	},
} :: { Step }

function OnboardingConfig.getStep(index: number): Step?
	return OnboardingConfig.Steps[index + 1]
end

function OnboardingConfig.canOfferFirstFight(clearedThrough: unknown): boolean
	return clearedThrough == 0
end

-- Only regular fighter receipts include new lineup heroes. The free Starter Pack uses a separate result.
function OnboardingConfig.getFirstFightRecruit(pulls: unknown, clearedThrough: unknown): string?
	if not OnboardingConfig.canOfferFirstFight(clearedThrough) or type(pulls) ~= "table" then
		return nil
	end
	for _, pull in ipairs(pulls :: { unknown }) do
		if type(pull) == "table" then
			local receipt = pull :: { isNew: unknown, heroId: unknown }
			local heroId = receipt.heroId
			if receipt.isNew == true and type(heroId) == "string" and heroId ~= "" then
				return heroId
			end
		end
	end
	return nil
end

function OnboardingConfig.isDone(index: number): boolean
	return index < 0 or index >= #OnboardingConfig.Steps
end

-- Saved value -> current index. A missing key auto-skips players who are already past Stage 1.
function OnboardingConfig.sanitize(raw: unknown, highestStage: number): number
	if type(raw) ~= "number" or raw ~= raw then
		return if highestStage >= 1 then OnboardingConfig.DONE else 0
	end
	local index = math.floor(raw)
	if index < 0 or index >= #OnboardingConfig.Steps then
		return OnboardingConfig.DONE
	end
	return index
end

-- Earlier versions used nine numeric steps. Keep completed/skipped players completed and preserve
-- eligibility for the Stage 1 reward without asking returning players to repeat completed training.
function OnboardingConfig.migrate(raw: unknown, highestStage: number, version: unknown): number
	if version == OnboardingConfig.VERSION or type(raw) ~= "number" or raw ~= raw then
		return OnboardingConfig.sanitize(raw, highestStage)
	end
	local legacy = math.floor(raw)
	if legacy < 0 or legacy >= 6 then
		return OnboardingConfig.DONE
	elseif legacy >= 3 then
		return legacy
	end
	return 0
end

-- Server-checked steps: true when the facts already satisfy the step.
function OnboardingConfig.isSatisfied(step: Step, facts: Facts): boolean
	if step.kind == "recruit" then
		return facts.recruited == true
	elseif step.kind == "stageCleared" then
		return facts.highestStage >= (step.stage or 1)
	elseif step.kind == "heroLevel" then
		return facts.maxHeroLevel >= (step.level or 2)
	end
	return false
end

-- A client report may finish `stepId` only when it is the current step and the step is not server-checked.
function OnboardingConfig.acceptsReport(index: number, stepId: unknown): boolean
	local step = OnboardingConfig.getStep(index)
	return step ~= nil and step.id == stepId and not OnboardingConfig.SERVER_KINDS[step.kind]
end

-- Next index after finishing `index`.
function OnboardingConfig.advance(index: number): number
	local nextIndex = index + 1
	return if OnboardingConfig.isDone(nextIndex) then OnboardingConfig.DONE else nextIndex
end

-- Rewards only ever ride on server-checked steps, so a client can never earn them by reporting.
for _, step in OnboardingConfig.Steps do
	assert(
		step.rewardCoins == nil or OnboardingConfig.SERVER_KINDS[step.kind],
		`onboarding step {step.id}: rewards need a server-checked kind`
	)
end

return OnboardingConfig
