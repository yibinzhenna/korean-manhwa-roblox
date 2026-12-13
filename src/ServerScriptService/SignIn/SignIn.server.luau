--!strict

-- 簽到 Daily sign-in: the server side (profile key `signIn`).
--
-- The client can only ask to "refresh" or "claim". The day is read from this server's clock. A claim marks
-- today signed in, then grants the Gems through the existing currency service; if the Gems cannot be
-- granted the mark is taken back, so the gift stays claimable.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local SignInConfig = require(ReplicatedStorage.Shared.SignInConfig)
local SignInRemotes = require(ReplicatedStorage.Shared.SignInRemotes)
local AnalyticsHook = require(script.Parent.Parent.Analytics.AnalyticsHook)
local FeatProgress = require(script.Parent.Parent.Feats.FeatProgress)
local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)

local SECTION_NAME = "signIn"
-- Minimum seconds between any two remote calls from one player.
local ACTION_COOLDOWN = 0.5

local Actions = SignInRemotes.Actions

local states: { [Player]: SignInConfig.SaveData } = {}
local lastAction: { [Player]: number } = {}
-- A claim whose Gems are being granted (the grant can yield).
local claiming: { [Player]: boolean } = {}
local syncRemote: RemoteEvent

local function sync(player: Player, save: SignInConfig.SaveData)
	local now = os.time()
	local snapshot: SignInRemotes.Snapshot = {
		count = save.count,
		claimable = SignInConfig.canClaim(save, now),
		returning = SignInConfig.canClaim(save, now) and SignInConfig.returning(save, now),
		resetsAt = SignInConfig.getResetTime(now),
	}
	syncRemote:FireClient(player, snapshot)
end

local function grantGems(player: Player, amount: number): boolean
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grant = if bridge then bridge:FindFirstChild("GrantGems") else nil
	if not (grant and grant:IsA("BindableFunction")) then
		warn("[SignIn] StoryEconomyBridge.GrantGems missing; gift not paid")
		return false
	end
	local ok, granted = pcall(function(): unknown
		return grant:Invoke(player, amount)
	end)
	if not ok or granted ~= true then
		warn("[SignIn] StoryEconomyBridge.GrantGems failed; gift not paid")
		return false
	end
	return true
end

local function grantEdicts(player: Player, amount: number)
	local summoning = ServerStorage:FindFirstChild("SummoningBridge")
	local grant = if summoning then summoning:FindFirstChild("GrantEdicts") else nil
	if grant and grant:IsA("BindableEvent") then
		grant:Fire(player, amount)
	else
		warn("[SignIn] SummoningBridge.GrantEdicts missing; Edict not paid")
	end
end

local function claim(player: Player, save: SignInConfig.SaveData)
	if claiming[player] then
		return
	end
	local dayId, count = save.dayId, save.count
	local returning = SignInConfig.returning(save, os.time())
	local reward = SignInConfig.claim(save, os.time())
	if not reward then
		return
	end
	claiming[player] = true
	local paid = grantGems(player, reward.gems)
	claiming[player] = nil
	if states[player] ~= save then
		return
	end
	if not paid then
		save.dayId, save.count = dayId, count
		return
	end
	if reward.edicts > 0 then
		grantEdicts(player, reward.edicts)
	end
	AnalyticsHook.record(player, "SignIn", SignInConfig.cycleDay(save.count))
	if returning then
		AnalyticsHook.record(player, "SignInReturn", 1)
	end
	FeatProgress.reach(player, "signin", save.count)
end

local function onAction(player: Player, action: unknown)
	local now = os.clock()
	if now - (lastAction[player] or 0) < ACTION_COOLDOWN then
		return
	end
	lastAction[player] = now
	local save = states[player]
	if not save then
		return
	end
	if action == Actions.Claim then
		claim(player, save)
	elseif action ~= Actions.Refresh then
		return
	end
	if states[player] == save then
		sync(player, save)
	end
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local save = states[player]
	if save then
		profile.signIn = SignInConfig.sanitize(save, os.time())
	end
end

local function onPlayerAdded(player: Player)
	if states[player] then
		return
	end
	local profile = PlayerData.waitForProfile(player)
	if not profile or player.Parent ~= Players or states[player] then
		return
	end
	local save = SignInConfig.sanitize(profile.signIn, os.time())
	states[player] = save
	sync(player, save)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	lastAction[player] = nil
	claiming[player] = nil
end

local function createRemotes(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(SignInRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = SignInRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "SignInRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { SignInRemotes.ACTION, SignInRemotes.SYNC } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[SignInRemotes.ACTION].OnServerEvent:Connect(onAction)
	return remotes[SignInRemotes.SYNC]
end

syncRemote = createRemotes()
PlayerData.registerSection(SECTION_NAME, writeProfile)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
