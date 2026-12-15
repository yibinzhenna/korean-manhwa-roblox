--!strict

-- Reports server-observed progress and grants to Roblox Analytics; failed logs never reach gameplay.

local AnalyticsService = game:GetService("AnalyticsService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AnalyticsFunnel = require(ReplicatedStorage.Shared.AnalyticsFunnel)
local OnboardingConfig = require(ReplicatedStorage.Shared.OnboardingConfig)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)

local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)
local AnalyticsHook = require(script.Parent.AnalyticsHook)

local STAGE_ATTRIBUTE = "BattleHighestStage"
local COHORT_FIELD = Enum.AnalyticsCustomFieldKeys.CustomField01.Name
local Events = AnalyticsFunnel.Events

-- ProfileSchema carries optional top-level keys. Analytics owns and sanitizes this key.
type AnalyticsProfile = PlayerData.Profile & { firstSessionAnalytics: AnalyticsFunnel.Milestones? }

type State = {
	facts: AnalyticsFunnel.Facts,
	logged: { [string]: boolean },
	milestones: AnalyticsFunnel.Milestones,
	isNew: boolean,
	joinedAt: number,
}

local states: { [Player]: State } = {}

local function logStep(player: Player, state: State, step: AnalyticsFunnel.Step)
	local key = `{step.funnel}:{step.step}`
	if state.logged[key] then
		return
	end
	state.logged[key] = true
	local ok, err = pcall(function(): boolean
		if step.funnel == "onboarding" then
			AnalyticsService:LogOnboardingFunnelStepEvent(player, step.step, step.name)
		else
			AnalyticsService:LogFunnelStepEvent(player, AnalyticsFunnel.STORY_FUNNEL, nil, step.step, step.name)
		end
		return true
	end)
	if not ok then
		warn(`[Analytics] {key} failed: {err}`)
	end
end

local function logCustom(player: Player, eventName: string, value: number, fields: { [string]: string }?)
	if player.Parent ~= Players then
		return
	end
	local ok, err = pcall(function(): boolean
		AnalyticsService:LogCustomEvent(player, eventName, value, fields)
		return true
	end)
	if not ok then
		warn(`[Analytics] custom event {eventName} failed: {err}`)
	end
end

local function logMilestone(player: Player, state: State, eventName: string, value: number)
	if state.milestones[eventName] or player.Parent ~= Players then
		return
	end
	state.milestones[eventName] = true
	logCustom(player, eventName, value, { [COHORT_FIELD] = if state.isNew then "New" else "Returning" })
end

local function readFacts(player: Player, fallback: AnalyticsFunnel.Facts): AnalyticsFunnel.Facts
	local step = player:GetAttribute(OnboardingConfig.ATTRIBUTE)
	local stage = player:GetAttribute(STAGE_ATTRIBUTE)
	return {
		onboardingStep = if type(step) == "number" then step else fallback.onboardingStep,
		highestStage = if type(stage) == "number" then stage else fallback.highestStage,
	}
end

local function evaluate(player: Player)
	local state = states[player]
	if not state then
		return
	end
	local after = readFacts(player, state.facts)
	local wasDone = OnboardingConfig.isDone(state.facts.onboardingStep)
	local crossed, skipped =
		AnalyticsFunnel.diff(state.facts, after, player:GetAttribute(AnalyticsFunnel.TUTORIAL_SKIP_ATTRIBUTE) == true)
	state.facts = after
	if not wasDone and type(player:GetAttribute(OnboardingConfig.ATTRIBUTE)) == "number" then
		logMilestone(player, state, Events.TutorialStarted, 1)
	end
	for _, step in crossed do
		logStep(player, state, step)
	end
	if not wasDone and OnboardingConfig.isDone(after.onboardingStep) then
		logMilestone(player, state, if skipped then Events.TutorialSkipped else Events.TutorialCompleted, 1)
	end
	local storylineStage = player:GetAttribute(StorylineConfig.STAGE_ATTRIBUTE)
	if type(storylineStage) == "number" and storylineStage > 0 then
		logMilestone(player, state, Events.FirstStorylineAttempt, storylineStage)
		logMilestone(player, state, Events.FirstStorylineClear, math.max(0, os.clock() - state.joinedAt))
	end
end

local function onPlayerAdded(player: Player)
	local profile = PlayerData.waitForProfile(player)
	if not profile or player.Parent ~= Players or states[player] then
		return
	end
	local highestStage = profile.stages.highestCleared
	local facts = {
		onboardingStep = OnboardingConfig.sanitize(profile.onboardingStep, highestStage),
		highestStage = highestStage,
	}
	local analyticsProfile = profile :: AnalyticsProfile
	local milestones = AnalyticsFunnel.loadMilestones(analyticsProfile.firstSessionAnalytics)
	analyticsProfile.firstSessionAnalytics = milestones
	-- Do not backfill old activity from profiles that already prove it happened.
	local hasPulled = profile.summoning.totalPulls > 0
	local hasCleared = profile.storyline.highestStage > 0
	if hasPulled then
		milestones[Events.FirstHallPull] = true
	end
	if hasCleared then
		milestones[Events.FirstStorylineAttempt] = true
		milestones[Events.FirstStorylineClear] = true
	end
	if facts.onboardingStep ~= 0 then
		milestones[Events.TutorialStarted] = true
	end
	local state: State = {
		facts = facts,
		logged = {},
		milestones = milestones,
		isNew = AnalyticsFunnel.isNewPlayer(facts, profile.lastSeen) and not hasPulled and not hasCleared,
		joinedAt = os.clock(),
	}
	states[player] = state
	if state.isNew then
		logStep(player, state, AnalyticsFunnel.JOINED)
	end
	logMilestone(player, state, if state.isNew then Events.FirstSessionJoined else Events.FirstReturnJoined, 1)
	player:GetAttributeChangedSignal(OnboardingConfig.ATTRIBUTE):Connect(function()
		evaluate(player)
	end)
	player:GetAttributeChangedSignal(STAGE_ATTRIBUTE):Connect(function()
		evaluate(player)
	end)
	player:GetAttributeChangedSignal(StorylineConfig.STAGE_ATTRIBUTE):Connect(function()
		evaluate(player)
	end)
	evaluate(player)
end

AnalyticsHook.bind(function(player: Player, eventName: string, value: number)
	if
		eventName == Events.Summon
		or eventName == Events.FirstStorylineAttempt
		or eventName == Events.FirstIdleSpoilsClaim
	then
		if not states[player] then
			onPlayerAdded(player)
		end
		local state = states[player]
		if state then
			if eventName == Events.Summon then
				logMilestone(player, state, Events.FirstHallPull, value)
			elseif eventName == Events.FirstStorylineAttempt then
				if value > 0 then
					logMilestone(player, state, Events.FirstStorylineAttempt, value)
				end
			else
				logMilestone(player, state, Events.FirstIdleSpoilsClaim, value)
				if not state.isNew then
					logMilestone(player, state, Events.FirstReturnSpoilsClaim, value)
				end
			end
		end
		if eventName ~= Events.Summon then
			return
		end
	end
	logCustom(player, eventName, value)
end)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(function(player: Player)
	states[player] = nil
end)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
