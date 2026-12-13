--!strict

-- 禮券 Gift codes: the server side (profile key `redeem`).
--
-- The client sends the text it typed and nothing else. The server looks it up in RedeemConfig.Codes and in
-- the live list (read from a data store at start and every few minutes; see RedeemConfig), refuses
-- a code that is unknown, expired or already used by this player, marks it used, and only then pays the
-- reward through the existing currency services. One request per REQUEST_COOLDOWN seconds per player.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local RedeemConfig = require(ReplicatedStorage.Shared.RedeemConfig)
local RedeemRemotes = require(ReplicatedStorage.Shared.RedeemRemotes)
local AnalyticsHook = require(script.Parent.Parent.Analytics.AnalyticsHook)
local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)
local StudioStores = require(script.Parent.Parent.Persistence.StudioStores)

-- Roblox's service, or an in-memory stand-in in a Studio playtest that cannot reach the data stores.
local DataStoreService = StudioStores.service()

local SECTION_NAME = "redeem"
local REQUEST_COOLDOWN = 1

local states: { [Player]: RedeemConfig.SaveData } = {}
local lastRequest: { [Player]: number } = {}
local resultRemote: RemoteEvent
-- Codes posted without a code release. Empty until the first read, and kept as it was when a read fails.
local liveCodes: { [string]: RedeemConfig.Code } = {}
local liveWarned = false

local function refreshLiveCodes()
	local ok, result = pcall(function(): unknown
		return DataStoreService:GetDataStore(RedeemConfig.LIVE_STORE):GetAsync(RedeemConfig.LIVE_KEY)
	end)
	if ok then
		liveCodes = RedeemConfig.sanitizeLive(result)
	elseif not liveWarned then
		liveWarned = true
		warn(`[Redeem] reading live gift codes failed: {result}`)
	end
end

local function invokeEconomy(player: Player, bridgeFunction: string, amount: number)
	if amount <= 0 then
		return
	end
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grant = if bridge then bridge:FindFirstChild(bridgeFunction) else nil
	if not (grant and grant:IsA("BindableFunction")) then
		warn(`[Redeem] StoryEconomyBridge.{bridgeFunction} missing; reward skipped`)
		return
	end
	local ok, granted = pcall(function(): unknown
		return grant:Invoke(player, amount)
	end)
	if not ok or granted ~= true then
		warn(`[Redeem] StoryEconomyBridge.{bridgeFunction} failed; reward skipped`)
	end
end

local function grantReward(player: Player, reward: RedeemConfig.Reward)
	invokeEconomy(player, "GrantCoins", reward.coins)
	invokeEconomy(player, "GrantGems", reward.gems)
	if reward.edicts > 0 then
		local summoning = ServerStorage:FindFirstChild("SummoningBridge")
		local grantEdicts = if summoning then summoning:FindFirstChild("GrantEdicts") else nil
		if grantEdicts and grantEdicts:IsA("BindableEvent") then
			grantEdicts:Fire(player, reward.edicts)
		else
			warn("[Redeem] SummoningBridge.GrantEdicts missing; Edict reward skipped")
		end
	end
end

local function onRequest(player: Player, text: unknown)
	local save = states[player]
	if not save then
		return
	end
	local now = os.clock()
	if now - (lastRequest[player] or 0) < REQUEST_COOLDOWN then
		return
	end
	lastRequest[player] = now

	local outcome, entry = RedeemConfig.redeem(save, text, os.time(), liveCodes)
	if outcome == "ok" and entry then
		grantReward(player, entry.reward)
		AnalyticsHook.record(player, "GiftCode", 1)
	end
	local result: RedeemRemotes.Result = { ok = outcome == "ok", message = RedeemConfig.message(outcome, entry) }
	resultRemote:FireClient(player, result)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local save = states[player]
	if save then
		profile.redeem = RedeemConfig.sanitize(save)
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
	states[player] = RedeemConfig.sanitize(profile.redeem)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	lastRequest[player] = nil
end

local function createRemotes(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(RedeemRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = RedeemRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "RedeemRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { RedeemRemotes.REQUEST, RedeemRemotes.RESULT } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[RedeemRemotes.REQUEST].OnServerEvent:Connect(onRequest)
	return remotes[RedeemRemotes.RESULT]
end

resultRemote = createRemotes()
PlayerData.registerSection(SECTION_NAME, writeProfile)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
task.spawn(function()
	while true do
		refreshLiveCodes()
		task.wait(RedeemConfig.LIVE_REFRESH_SECONDS)
	end
end)
