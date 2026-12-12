--!strict

-- 駐足 Play-time gifts: the server side (profile key `playtime`).
--
-- The client can only ask to "refresh" or "claim". Time is counted here, from this server's clock, between
-- the moment the profile loads and each request or save; the client's own count is display only. A claim
-- marks the gifts paid first and then grants the Gems through the existing currency service.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local PlaytimeConfig = require(ReplicatedStorage.Shared.PlaytimeConfig)
local PlaytimeRemotes = require(ReplicatedStorage.Shared.PlaytimeRemotes)
local AnalyticsHook = require(script.Parent.Parent.Analytics.AnalyticsHook)
local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)

local SECTION_NAME = "playtime"
-- Minimum seconds between any two remote calls from one player.
local ACTION_COOLDOWN = 0.5

local Actions = PlaytimeRemotes.Actions

local states: { [Player]: PlaytimeConfig.SaveData } = {}
-- os.clock() up to which each player's time has been counted.
local countedAt: { [Player]: number } = {}
local lastAction: { [Player]: number } = {}
local syncRemote: RemoteEvent

-- Counts the time since the last call into the save.
local function count(player: Player): PlaytimeConfig.SaveData?
	local save = states[player]
	if not save then
		return nil
	end
	local now = os.clock()
	PlaytimeConfig.accrue(save, now - (countedAt[player] or now), os.time())
	countedAt[player] = now
	return save
end

local function sync(player: Player, save: PlaytimeConfig.SaveData)
	local now = os.time()
	local snapshot: PlaytimeRemotes.Snapshot = {
		seconds = math.floor(save.seconds),
		claimed = save.claimed,
		at = now,
		resetsAt = PlaytimeConfig.getResetTime(now),
	}
	syncRemote:FireClient(player, snapshot)
end

local function grantGems(player: Player, amount: number)
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grant = if bridge then bridge:FindFirstChild("GrantGems") else nil
	if not (grant and grant:IsA("BindableFunction")) then
		warn("[Playtime] StoryEconomyBridge.GrantGems missing; gift skipped")
		return
	end
	local ok, granted = pcall(function(): unknown
		return grant:Invoke(player, amount)
	end)
	if not ok or granted ~= true then
		warn("[Playtime] StoryEconomyBridge.GrantGems failed; gift skipped")
	end
end

local function onAction(player: Player, action: unknown)
	local now = os.clock()
	if now - (lastAction[player] or 0) < ACTION_COOLDOWN then
		return
	end
	lastAction[player] = now
	local save = count(player)
	if not save then
		return
	end
	if action == Actions.Claim then
		local gems = PlaytimeConfig.claim(save)
		if gems > 0 then
			grantGems(player, gems)
			AnalyticsHook.record(player, "PlaytimeGift", gems)
		end
	elseif action ~= Actions.Refresh then
		return
	end
	sync(player, save)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local save = count(player)
	if save then
		profile.playtime = PlaytimeConfig.sanitize(save, os.time())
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
	local save = PlaytimeConfig.sanitize(profile.playtime, os.time())
	countedAt[player] = os.clock()
	states[player] = save
	PlaytimeConfig.accrue(save, 0, os.time())
	sync(player, save)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	countedAt[player] = nil
	lastAction[player] = nil
end

local function createRemotes(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(PlaytimeRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = PlaytimeRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "PlaytimeRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { PlaytimeRemotes.ACTION, PlaytimeRemotes.SYNC } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[PlaytimeRemotes.ACTION].OnServerEvent:Connect(onAction)
	return remotes[PlaytimeRemotes.SYNC]
end

syncRemote = createRemotes()
PlayerData.registerSection(SECTION_NAME, writeProfile)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
