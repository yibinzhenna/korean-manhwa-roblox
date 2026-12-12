--!strict

-- Reports the new-player funnel and a few custom events to Roblox Analytics. Server only: it reads the loaded
-- profile and two server-set player attributes, takes no client input, has no remotes and saves nothing.
--
--   * Funnel (Shared/AnalyticsFunnel): Joined -> each guide step -> story stage milestones.
--   * Custom events: TutorialSkipped, Summon (value = pulls), Rebirth (value = rebirth count), sent by other
--     services through Analytics/AnalyticsHook.
--
-- Every AnalyticsService call is wrapped: a throttled or failed log must never reach gameplay.

local AnalyticsService = game:GetService("AnalyticsService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AnalyticsFunnel = require(ReplicatedStorage.Shared.AnalyticsFunnel)
local OnboardingConfig = require(ReplicatedStorage.Shared.OnboardingConfig)

local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)
local AnalyticsHook = require(script.Parent.AnalyticsHook)

local STAGE_ATTRIBUTE = "BattleHighestStage"

type State = {
	facts: AnalyticsFunnel.Facts,
	logged: { [number]: boolean },
}

local states: { [Player]: State } = {}

local function logStep(player: Player, state: State, step: AnalyticsFunnel.Step)
	if state.logged[step.step] then
		return
	end
	state.logged[step.step] = true
	local ok, err = pcall(function(): boolean
		AnalyticsService:LogOnboardingFunnelStepEvent(player, step.step, step.name)
		return true
	end)
	if not ok then
		warn(`[Analytics] funnel step {step.step} failed: {err}`)
	end
end

local function logCustom(player: Player, eventName: string, value: number)
	if player.Parent ~= Players then
		return
	end
	local ok, err = pcall(function(): boolean
		AnalyticsService:LogCustomEvent(player, eventName, value)
		return true
	end)
	if not ok then
		warn(`[Analytics] custom event {eventName} failed: {err}`)
	end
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
	local crossed, skipped = AnalyticsFunnel.diff(state.facts, after)
	state.facts = after
	for _, step in crossed do
		logStep(player, state, step)
	end
	if skipped then
		logCustom(player, AnalyticsFunnel.Events.TutorialSkipped, 1)
	end
end

local function onPlayerAdded(player: Player)
	local profile = PlayerData.waitForProfile(player)
	if not profile or player.Parent ~= Players or states[player] then
		return
	end
	local highestStage = profile.stages.highestCleared
	local state: State = {
		facts = {
			onboardingStep = OnboardingConfig.sanitize(profile.onboardingStep, highestStage),
			highestStage = highestStage,
		},
		logged = {},
	}
	states[player] = state
	if AnalyticsFunnel.isNewPlayer(state.facts) then
		logStep(player, state, AnalyticsFunnel.JOINED)
	end
	player:GetAttributeChangedSignal(OnboardingConfig.ATTRIBUTE):Connect(function()
		evaluate(player)
	end)
	player:GetAttributeChangedSignal(STAGE_ATTRIBUTE):Connect(function()
		evaluate(player)
	end)
	evaluate(player)
end

AnalyticsHook.bind(logCustom)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(function(player: Player)
	states[player] = nil
end)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
