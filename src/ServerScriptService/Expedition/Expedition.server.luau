--!strict

-- 遠征 Expedition: the server side (profile key `expedition`).
--
-- The client can only ask to "refresh", "send" or "claim". The clock, the number of bench heroes
-- (HeroLineupBridge.GetHeroLevels) and the farm stage (the server-set BattleHighestStage attribute) are
-- all read here. A claim brings the expedition home, then grants the Coins through the existing currency
-- service; if the Coins cannot be granted the expedition is put back, so it stays claimable.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local ExpeditionConfig = require(ReplicatedStorage.Shared.ExpeditionConfig)
local ExpeditionRemotes = require(ReplicatedStorage.Shared.ExpeditionRemotes)
local StageConfig = require(ReplicatedStorage.StageConfig)
local AnalyticsHook = require(script.Parent.Parent.Analytics.AnalyticsHook)
local FeatProgress = require(script.Parent.Parent.Feats.FeatProgress)
local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)

local SECTION_NAME = "expedition"
local STAGE_ATTRIBUTE = "BattleHighestStage"
-- Minimum seconds between any two remote calls from one player.
local ACTION_COOLDOWN = 0.5

local Actions = ExpeditionRemotes.Actions

local states: { [Player]: ExpeditionConfig.SaveData } = {}
local lastAction: { [Player]: number } = {}
-- A claim whose reward is being granted (the grant can yield).
local claiming: { [Player]: boolean } = {}
local syncRemote: RemoteEvent

-- Bench heroes free to go now; 0 while the roster has not loaded.
local function benchOf(player: Player): number
	local bridge = ServerStorage:FindFirstChild("HeroLineupBridge")
	local getLevels = if bridge then bridge:FindFirstChild("GetHeroLevels") else nil
	if not (getLevels and getLevels:IsA("BindableFunction")) then
		return 0
	end
	local ok, levels = pcall(function(): unknown
		return getLevels:Invoke(player)
	end)
	if not ok or type(levels) ~= "table" then
		return 0
	end
	local owned = 0
	for _ in levels :: { [string]: number } do
		owned += 1
	end
	return ExpeditionConfig.bench(owned)
end

local function farmStageOf(player: Player): number
	local highest = player:GetAttribute(STAGE_ATTRIBUTE)
	return StageConfig.farmStage(if type(highest) == "number" and highest == highest then highest else 0)
end

local function sync(player: Player, save: ExpeditionConfig.SaveData)
	local view: ExpeditionConfig.View
	if ExpeditionConfig.isAway(save) then
		view = {
			returnsAt = ExpeditionConfig.returnsAt(save) or 0,
			reward = ExpeditionConfig.reward(save.heroes, save.stage),
			heroes = save.heroes,
		}
	else
		local bench = benchOf(player)
		view = {
			returnsAt = 0,
			reward = ExpeditionConfig.reward(bench, farmStageOf(player)),
			heroes = bench,
		}
	end
	syncRemote:FireClient(player, view)
end

local function invokeEconomy(player: Player, name: string, amount: number): boolean
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grant = if bridge then bridge:FindFirstChild(name) else nil
	if not (grant and grant:IsA("BindableFunction")) then
		warn(`[Expedition] StoryEconomyBridge.{name} missing`)
		return false
	end
	local ok, granted = pcall(function(): unknown
		return grant:Invoke(player, amount)
	end)
	return ok and granted == true
end

local function claim(player: Player, save: ExpeditionConfig.SaveData)
	if claiming[player] then
		return
	end
	local startedAt, heroes = save.startedAt, save.heroes
	local reward = ExpeditionConfig.claim(save, os.time())
	if not reward then
		return
	end
	claiming[player] = true
	local paid = invokeEconomy(player, "GrantCoins", reward.coins)
	if paid and reward.gems > 0 and not invokeEconomy(player, "GrantGems", reward.gems) then
		-- The Coins are paid, so the claim stands; it must never be paid twice.
		warn(`[Expedition] Gem grant refused for {player.UserId}`)
	end
	claiming[player] = nil
	if states[player] ~= save then
		return
	end
	if not paid then
		save.startedAt, save.heroes = startedAt, heroes
		return
	end
	AnalyticsHook.record(player, "ExpeditionClaim", heroes)
	FeatProgress.add(player, "expedition", 1)
end

local function onAction(player: Player, action: unknown)
	local now = os.clock()
	if now - (lastAction[player] or 0) < ACTION_COOLDOWN then
		return
	end
	lastAction[player] = now
	local save = states[player]
	if not save or claiming[player] then
		return
	end
	if action == Actions.Claim then
		claim(player, save)
	elseif action == Actions.Send then
		ExpeditionConfig.send(save, benchOf(player), farmStageOf(player), os.time())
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
		profile.expedition = ExpeditionConfig.sanitize(save, os.time())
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
	local save = ExpeditionConfig.sanitize(profile.expedition, os.time())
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
	local folder = ReplicatedStorage:FindFirstChild(ExpeditionRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = ExpeditionRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "ExpeditionRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { ExpeditionRemotes.ACTION, ExpeditionRemotes.SYNC } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[ExpeditionRemotes.ACTION].OnServerEvent:Connect(onAction)
	return remotes[ExpeditionRemotes.SYNC]
end

syncRemote = createRemotes()
PlayerData.registerSection(SECTION_NAME, writeProfile)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
