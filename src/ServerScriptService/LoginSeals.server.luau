--!strict

-- 每日登入印 Daily Login Seals: the server side of the 7-day login reward cycle (profile key `loginSeals`).
--
-- Owns one claim remote (`LoginSealsClaim`) and one state sync remote (`LoginSealsSync`).
-- The server computes the UTC day as `floor(os.time() / 86400)` from the server clock, ignores all client
-- arguments, enforces a 0.5s per-player rate guard plus an in-flight claim lock against double-claim races,
-- pays via existing currency bridges only, and pushes the full display snapshot to the client.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local LoginSealsConfig = require(ReplicatedStorage.Shared.LoginSealsConfig)
local LoginSealsRemotes = require(ReplicatedStorage.Shared.LoginSealsRemotes)
local GearService = require(script.Parent.Gear.GearService)
local PlayerData = require(script.Parent.Persistence.PlayerData)

local SECTION_NAME = "loginSeals"
-- Minimum seconds between any two remote calls from one player.
local ACTION_COOLDOWN = 0.5

local states: { [Player]: LoginSealsConfig.SaveData } = {}
local lastClaimAction: { [Player]: number } = {}
local lastSyncAction: { [Player]: number } = {}
local claiming: { [Player]: boolean } = {}
local syncRemote: RemoteEvent

local function buildSnapshot(save: LoginSealsConfig.SaveData, now: number): LoginSealsRemotes.Snapshot
	local nextSeal = LoginSealsConfig.getNextSeal(save)
	return {
		lastClaimDay = save.lastClaimDay,
		streakIndex = save.streakIndex,
		canClaim = LoginSealsConfig.canClaim(save, now),
		nextDay = nextSeal.day,
		nextReward = {
			coins = nextSeal.reward.coins,
			gems = nextSeal.reward.gems,
			edicts = nextSeal.reward.edicts,
			spiritIron = nextSeal.reward.spiritIron,
		},
		secondsToReset = LoginSealsConfig.secondsUntilReset(now),
		resetsAt = LoginSealsConfig.getResetTime(now),
	}
end

local function sync(player: Player, notice: LoginSealsRemotes.Notice?)
	local save = states[player]
	if not save then
		return
	end
	syncRemote:FireClient(player, buildSnapshot(save, os.time()), notice)
end

local function invokeEconomy(player: Player, bridgeFunction: string, amount: number): boolean
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grant = if bridge then bridge:FindFirstChild(bridgeFunction) else nil
	if not (grant and grant:IsA("BindableFunction")) then
		warn(`[LoginSeals] StoryEconomyBridge.{bridgeFunction} missing; reward skipped`)
		return false
	end
	local ok, granted = pcall(function(): unknown
		return grant:Invoke(player, amount)
	end)
	if not ok or granted ~= true then
		warn(`[LoginSeals] StoryEconomyBridge.{bridgeFunction} failed; reward skipped`)
		return false
	end
	return true
end

-- Grants via existing currency bridges only: Coins, Gems, Spirit Iron, Edicts.
-- Returns whether any currency was granted; if the first grant fails, returns false so the claim is not spent.
-- Once anything has paid out, later refusals only warn so a partially-paid claim can never be replayed.
local function grantReward(player: Player, reward: LoginSealsConfig.Reward): boolean
	local granted = false
	if reward.coins > 0 then
		if invokeEconomy(player, "GrantCoins", reward.coins) then
			granted = true
		else
			return false
		end
	end
	if reward.gems > 0 then
		if invokeEconomy(player, "GrantGems", reward.gems) then
			granted = true
		elseif not granted then
			return false
		else
			warn(`[LoginSeals] Gem grant refused for {player.UserId}`)
		end
	end
	if reward.spiritIron > 0 then
		if GearService.grantSpiritIron(player, reward.spiritIron) then
			granted = true
		elseif not granted then
			return false
		else
			warn(`[LoginSeals] Spirit Iron grant refused for {player.UserId}`)
		end
	end
	if reward.edicts > 0 then
		local summoning = ServerStorage:FindFirstChild("SummoningBridge")
		local grantEdicts = if summoning then summoning:FindFirstChild("GrantEdicts") else nil
		if grantEdicts and grantEdicts:IsA("BindableEvent") then
			grantEdicts:Fire(player, reward.edicts)
			granted = true
		elseif not granted then
			warn("[LoginSeals] SummoningBridge.GrantEdicts missing; Edict reward skipped")
			return false
		else
			warn("[LoginSeals] SummoningBridge.GrantEdicts missing; Edict reward skipped")
		end
	end
	return granted
end

-- Client arguments are intentionally ignored; the server decides today's UTC day and reward.
local function onClaim(player: Player)
	local save = states[player]
	if not save or claiming[player] then
		return
	end
	local nowClock = os.clock()
	if nowClock - (lastClaimAction[player] or 0) < ACTION_COOLDOWN then
		return
	end
	lastClaimAction[player] = nowClock

	local now = os.time()
	local plan = LoginSealsConfig.planClaim(save, now)
	if not plan.ok or not plan.reward or not plan.sealIndex then
		sync(player, { ok = false, message = "Already stamped today. Next seal unlocks at midnight UTC." })
		return
	end

	claiming[player] = true
	local granted = grantReward(player, plan.reward)
	claiming[player] = nil
	if states[player] ~= save then
		return
	end
	if not granted then
		sync(player, { ok = false, message = "Could not deliver reward. Try again in a moment." })
		return
	end

	save.lastClaimDay = plan.nextSave.lastClaimDay
	save.streakIndex = plan.nextSave.streakIndex
	sync(player, {
		ok = true,
		message = `Day {plan.sealIndex} Seal stamped: {LoginSealsConfig.formatReward(plan.reward)}.`,
	})
end

local function onSyncRequest(player: Player)
	if not states[player] then
		return
	end
	local nowClock = os.clock()
	if nowClock - (lastSyncAction[player] or 0) < ACTION_COOLDOWN then
		return
	end
	lastSyncAction[player] = nowClock
	sync(player)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local save = states[player]
	if save then
		profile.loginSeals = LoginSealsConfig.sanitize(save, os.time())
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
	local save = LoginSealsConfig.sanitize(profile.loginSeals, os.time())
	states[player] = save
	sync(player)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	lastClaimAction[player] = nil
	lastSyncAction[player] = nil
	claiming[player] = nil
end

local function createRemotes(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(LoginSealsRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = LoginSealsRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "LoginSealsRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { LoginSealsRemotes.CLAIM, LoginSealsRemotes.SYNC } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[LoginSealsRemotes.CLAIM].OnServerEvent:Connect(onClaim)
	remotes[LoginSealsRemotes.SYNC].OnServerEvent:Connect(onSyncRequest)
	return remotes[LoginSealsRemotes.SYNC]
end

syncRemote = createRemotes()
PlayerData.registerSection(SECTION_NAME, writeProfile)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
