--!strict

-- Server-authoritative progress for Elder Shen's onboarding (steps in Shared/OnboardingConfig).
-- Owns the optional profile key `onboardingStep` and mirrors it to the Player attribute `OnboardingStep`.
-- Server-checked steps (hero level, Stage 1 clear) advance from game attributes; the client may only
-- report the current non-server step, and never earns rewards by reporting.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")

local HeroLineupRemotes = require(ReplicatedStorage.HeroLineupRemotes)
local OnboardingConfig = require(ReplicatedStorage.Shared.OnboardingConfig)
local PlayerData = require(ServerScriptService.Persistence.PlayerData)

local SECTION = "onboarding"
local REPORT_COOLDOWN = 0.25

type State = { step: number, lastReport: number, busy: boolean }

local states: { [Player]: State } = {}

local folder = ReplicatedStorage:FindFirstChild(OnboardingConfig.FOLDER_NAME)
if not folder then
	local created = Instance.new("Folder")
	created.Name = OnboardingConfig.FOLDER_NAME
	created.Parent = ReplicatedStorage
	folder = created
end
local actionRemote = (folder :: Instance):FindFirstChild(OnboardingConfig.ACTION) :: RemoteEvent?
if not actionRemote then
	local created = Instance.new("RemoteEvent")
	created.Name = OnboardingConfig.ACTION
	created.Parent = folder
	actionRemote = created
end

local function maxHeroLevel(player: Player): number
	local bridge = ServerStorage:FindFirstChild("HeroLineupBridge")
	local getLevels = bridge and bridge:FindFirstChild("GetHeroLevels")
	if not (getLevels and getLevels:IsA("BindableFunction")) then
		return 0
	end
	local ok, levels = pcall(function(): any
		return getLevels:Invoke(player)
	end)
	local best = 0
	if ok and type(levels) == "table" then
		for _, level in levels do
			if type(level) == "number" and level > best then
				best = level
			end
		end
	end
	return best
end

local function facts(player: Player): OnboardingConfig.Facts
	local stage = player:GetAttribute("BattleHighestStage")
	return {
		highestStage = if type(stage) == "number" then stage else 0,
		maxHeroLevel = maxHeroLevel(player),
		recruited = player:GetAttribute(OnboardingConfig.RECRUITED_ATTRIBUTE) == true,
	}
end

local function publish(player: Player, state: State)
	player:SetAttribute(OnboardingConfig.ATTRIBUTE, state.step)
end

local function grantCoins(player: Player, amount: number)
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grant = bridge and bridge:FindFirstChild("GrantCoins")
	if grant and grant:IsA("BindableFunction") then
		local ok, err = pcall(function(): any
			return grant:Invoke(player, amount)
		end)
		if not ok then
			warn(`[OnboardingService] GrantCoins failed: {err}`)
		end
	end
end

local function finish(player: Player, state: State)
	local step = OnboardingConfig.getStep(state.step)
	if not step then
		return
	end
	if step.rewardCoins and OnboardingConfig.SERVER_KINDS[step.kind] then
		grantCoins(player, step.rewardCoins)
	end
	state.step = OnboardingConfig.advance(state.step)
end

-- Finishes every server-checked step the player has already satisfied, then publishes.
local function evaluate(player: Player)
	local state = states[player]
	if not state or state.busy then
		return
	end
	state.busy = true
	while states[player] == state do
		local step = OnboardingConfig.getStep(state.step)
		if not step or not OnboardingConfig.SERVER_KINDS[step.kind] then
			break
		end
		if not OnboardingConfig.isSatisfied(step, facts(player)) then
			break
		end
		finish(player, state)
	end
	state.busy = false
	if states[player] == state then
		publish(player, state)
	end
end

local function onAction(player: Player, action: unknown, stepId: unknown)
	local state = states[player]
	if not state then
		return
	end
	local now = os.clock()
	if now - state.lastReport < REPORT_COOLDOWN then
		return
	end
	state.lastReport = now
	if action == OnboardingConfig.Actions.Skip then
		player:SetAttribute("OnboardingSkipped", true)
		state.step = OnboardingConfig.DONE
		publish(player, state)
	elseif action == OnboardingConfig.Actions.Complete then
		if OnboardingConfig.acceptsReport(state.step, stepId) then
			finish(player, state)
			publish(player, state)
		end
		evaluate(player)
	end
end

local function onPlayerAdded(player: Player)
	local profile = PlayerData.waitForProfile(player)
	if not profile or player.Parent ~= Players then
		return
	end
	local state: State = {
		step = OnboardingConfig.sanitize(profile.onboardingStep, profile.stages.highestCleared),
		lastReport = 0,
		busy = false,
	}
	states[player] = state
	if
		profile.tutorialDone
		or profile.summoning.totalPulls > 0
		or (profile.limitedSummoning and profile.limitedSummoning.totalPulls > 0)
	then
		player:SetAttribute(OnboardingConfig.RECRUITED_ATTRIBUTE, true)
	end
	player:GetAttributeChangedSignal(OnboardingConfig.RECRUITED_ATTRIBUTE):Connect(function()
		evaluate(player)
	end)
	player:GetAttributeChangedSignal("BattleHighestStage"):Connect(function()
		evaluate(player)
	end)
	player:GetAttributeChangedSignal(HeroLineupRemotes.Attributes.CP):Connect(function()
		evaluate(player)
	end)
	publish(player, state)
	evaluate(player)
end

PlayerData.registerSection(SECTION, function(player: Player, profile: PlayerData.Profile)
	local state = states[player]
	if state then
		profile.onboardingStep = state.step
		profile.onboardingGuideVersion = OnboardingConfig.VERSION
	end
end)

local remote: RemoteEvent = actionRemote :: RemoteEvent
remote.OnServerEvent:Connect(onAction)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(function(player: Player)
	PlayerData.releaseSection(player, SECTION)
	states[player] = nil
end)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
