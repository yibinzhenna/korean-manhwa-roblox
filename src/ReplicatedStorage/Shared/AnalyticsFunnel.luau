--!strict

-- The new-player funnel reported to Roblox Analytics (Creator Hub > Analytics > Funnels), as pure data and
-- rules. Analytics.server.luau (server only) turns the steps returned here into
-- AnalyticsService:LogOnboardingFunnelStepEvent calls. Nothing is saved: the server compares the facts it
-- loaded from the profile with the facts after each change and logs only the steps crossed in between.
--
-- Step numbers are what the dashboard orders by. Append new steps at the end; never renumber.

local OnboardingConfig = require(script.Parent.OnboardingConfig)

export type Step = {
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
}

local steps: { Step } = { { step = 1, name = "Joined" } }
local tutorialStep: { number } = {}
for index, guide in OnboardingConfig.Steps do
	local step = #steps + 1
	tutorialStep[index] = step
	table.insert(steps, { step = step, name = `Guide: {guide.id}` })
end
local stageStep: { [number]: number } = {}
for _, stage in AnalyticsFunnel.STAGE_MILESTONES do
	local step = #steps + 1
	stageStep[stage] = step
	table.insert(steps, { step = step, name = `Stage {stage} cleared` })
end

AnalyticsFunnel.Steps = steps
AnalyticsFunnel.JOINED = steps[1]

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

-- Funnel steps crossed between two snapshots, in funnel order, and whether the guide was skipped.
function AnalyticsFunnel.diff(before: Facts, after: Facts): ({ Step }, boolean)
	local crossed: { Step } = {}
	local first, last, skipped = guideStepsFinished(before.onboardingStep, after.onboardingStep)
	for index = first, last do
		table.insert(crossed, steps[tutorialStep[index]])
	end
	for _, stage in AnalyticsFunnel.STAGE_MILESTONES do
		if before.highestStage < stage and after.highestStage >= stage then
			table.insert(crossed, steps[stageStep[stage]])
		end
	end
	return crossed, skipped
end

return AnalyticsFunnel
