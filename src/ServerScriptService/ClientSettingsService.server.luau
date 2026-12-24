--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ClientSettings = require(ReplicatedStorage.Shared.ClientSettings)
local PlayerData = require(script.Parent.Persistence.PlayerData)

local SYNC_REMOTE = "ClientSettingsSync"
local UPDATE_REMOTE = "ClientSettingsUpdate"
local UPDATE_INTERVAL = 0.25

local remotes = ReplicatedStorage:FindFirstChild("Remotes")
if not remotes then
	remotes = Instance.new("Folder")
	remotes.Name = "Remotes"
	remotes.Parent = ReplicatedStorage
end

local function remoteEvent(folder: Instance, name: string): RemoteEvent
	local existing = folder:FindFirstChild(name)
	if existing then
		assert(existing:IsA("RemoteEvent"))
		return existing
	end
	local event = Instance.new("RemoteEvent")
	event.Name = name
	event.Parent = folder
	return event
end

local sync = remoteEvent(remotes, SYNC_REMOTE)
local update = remoteEvent(remotes, UPDATE_REMOTE)
local profiles: { [Player]: PlayerData.Profile } = {}
local lastUpdate: { [Player]: number } = {}

local function hydrate(player: Player)
	local profile = PlayerData.waitForProfile(player)
	if not profile or player.Parent ~= Players then
		return
	end
	profile.clientSettings = ClientSettings.applySnapshot(profile.clientSettings, player)
	profiles[player] = profile
	player:SetAttribute(ClientSettings.HYDRATED_ATTRIBUTE, true)
	sync:FireClient(player, table.clone(profile.clientSettings))
end

update.OnServerEvent:Connect(function(player, payload: unknown)
	local profile = profiles[player]
	if not profile or typeof(payload) ~= "table" then
		return
	end
	local patch = payload :: { [unknown]: unknown }
	if next(patch) == nil then
		return
	end

	local now = os.clock()
	local previous = lastUpdate[player]
	if previous and now - previous < UPDATE_INTERVAL then
		return
	end

	local merged: { [string]: unknown } = table.clone(profile.clientSettings) :: any
	local changed = false
	for key, value in patch do
		if typeof(key) ~= "string" or not ClientSettings.isValidValue(key, value) then
			return
		end
		if merged[key] ~= value then
			merged[key] = value
			changed = true
		end
	end

	lastUpdate[player] = now
	local settings = ClientSettings.applySnapshot(merged, player)
	if changed then
		profile.clientSettings = settings
	end
end)

Players.PlayerRemoving:Connect(function(player)
	profiles[player] = nil
	lastUpdate[player] = nil
end)
Players.PlayerAdded:Connect(hydrate)
for _, player in Players:GetPlayers() do
	task.spawn(hydrate, player)
end
