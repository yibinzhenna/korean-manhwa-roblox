--!strict

-- Server-authoritative Daily Bounties (see BountyConfig / BountyRemotes).
-- Clients only send (action, id); progress, the UTC day rollover, claim checks and every grant happen here.
--
-- Wiring:
--   Systems report progress with `BountyProgress.record(player, kind, amount?)` (Bounties/BountyProgress) or
--   ServerStorage.BountyBridge.RecordProgress:Fire(player, kind, amount?).
--   Coins/Gems are granted through ServerStorage.StoryEconomyBridge; Spirit Iron through GearService.
-- Saved as the profile key `bounties`.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local BountyConfig = require(ReplicatedStorage.BountyConfig)
local BountyRemotes = require(ReplicatedStorage.BountyRemotes)
local EconomyConfig = require(ReplicatedStorage.EconomyConfig)

local AnalyticsHook = require(script.Parent.Parent.Analytics.AnalyticsHook)
local BountyProgress = require(script.Parent.BountyProgress)
local GearService = require(script.Parent.Parent.Gear.GearService)
local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)

type SaveData = BountyConfig.SaveData

local SECTION_NAME = "bounties"
local ACTION_COOLDOWN = 0.5
local ROLLOVER_CHECK_SECONDS = 30
local Actions = BountyRemotes.Actions

local BountyService = {}

local states: { [Player]: SaveData } = {}
local lastAction: { [Player]: number } = {}
local claiming: { [Player]: boolean } = {}
local syncRemote: RemoteEvent
local started = false

local function buildSnapshot(save: SaveData): BountyRemotes.Snapshot
	return {
		dayKey = save.dayKey,
		resetsAt = BountyConfig.getResetTime(os.time()),
		progress = table.clone(save.progress),
		claimed = table.clone(save.claimed),
		chests = table.clone(save.chests),
	}
end

local function sync(player: Player, notice: BountyRemotes.Notice?)
	local save = states[player]
	if save then
		syncRemote:FireClient(player, buildSnapshot(save), notice)
	end
end

local function reply(player: Player, ok: boolean, text: string)
	sync(player, { ok = ok, text = text })
end

local function invokeEconomy(player: Player, bridgeFunction: string, amount: number): boolean
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grant = bridge and bridge:FindFirstChild(bridgeFunction)
	if not (grant and grant:IsA("BindableFunction")) then
		warn(`[BountyService] StoryEconomyBridge.{bridgeFunction} missing`)
		return false
	end
	local ok, granted = pcall(function(): unknown
		return grant:Invoke(player, amount)
	end)
	return ok and granted == true
end

local function isEconomyReady(player: Player, reward: BountyConfig.Reward): boolean
	if (reward.spiritIron or 0) > 0 and player:GetAttribute(EconomyConfig.BALANCE_ATTRIBUTE) == nil then
		return false
	end
	local needsLedger = (reward.coins or 0) > 0 or (reward.gems or 0) > 0
	return not needsLedger or ServerStorage:FindFirstChild("StoryEconomyBridge") ~= nil
end

-- Grants in order Coins, Gems, Spirit Iron. Returns whether anything was granted; later refusals only warn so a
-- claim that already paid out can never be repeated.
local function grantReward(player: Player, reward: BountyConfig.Reward): boolean
	local granted = false
	local coins = reward.coins or 0
	if coins > 0 then
		if invokeEconomy(player, "GrantCoins", coins) then
			granted = true
		else
			return false
		end
	end
	local gems = reward.gems or 0
	if gems > 0 then
		if invokeEconomy(player, "GrantGems", gems) then
			granted = true
		elseif not granted then
			return false
		else
			warn(`[BountyService] Gem grant refused for {player.UserId}`)
		end
	end
	local iron = reward.spiritIron or 0
	if iron > 0 then
		if GearService.grantSpiritIron(player, iron) then
			granted = true
		elseif granted then
			warn(`[BountyService] Spirit Iron grant refused for {player.UserId}`)
		end
	end
	return granted
end

-- Applies the UTC day rollover; returns true when the save reset (callers then sync).
local function refreshDay(save: SaveData): boolean
	return BountyConfig.rollover(save, os.time())
end

local function recordProgress(player: Player, kind: unknown, amount: unknown)
	AnalyticsHook.recordBountyProgress(player, kind)
	local save = states[player]
	if not save or not BountyConfig.isKind(kind) then
		return
	end
	local step = if typeof(amount) == "number" and amount == amount then math.floor(amount) else 1
	step = math.clamp(step, 0, BountyConfig.MAX_PROGRESS_STEP)
	if step <= 0 then
		return
	end
	local changed = refreshDay(save)
	for _, bounty in BountyConfig.Bounties do
		if bounty.kind == kind and not save.claimed[bounty.id] then
			local current = save.progress[bounty.id] or 0
			if current < bounty.target then
				save.progress[bounty.id] = math.min(current + step, bounty.target)
				changed = true
			end
		end
	end
	if changed then
		sync(player)
	end
end

-- Server-only API for other services.
function BountyService.record(player: Player, kind: string, amount: number?)
	recordProgress(player, kind, amount or 1)
end

local function claimBounty(player: Player, save: SaveData, bountyId: unknown)
	local bounty = BountyConfig.getBounty(bountyId)
	if not bounty then
		return
	end
	if refreshDay(save) then
		reply(player, false, "A new day dawns. The bounty board has been renewed.")
		return
	end
	if save.claimed[bounty.id] then
		reply(player, false, "That bounty is already claimed.")
		return
	end
	if not BountyConfig.isBountyClaimable(save, bounty) then
		reply(player, false, "That bounty is not complete yet.")
		return
	end
	if not isEconomyReady(player, bounty.reward) then
		reply(player, false, "The treasury is still opening. Try again shortly.")
		return
	end

	claiming[player] = true
	save.claimed[bounty.id] = true
	local granted = grantReward(player, bounty.reward)
	claiming[player] = nil
	if states[player] ~= save then
		return
	end
	if not granted then
		save.claimed[bounty.id] = nil
		reply(player, false, "The treasury did not answer. Nothing was claimed.")
		return
	end
	reply(player, true, `{bounty.title}: {BountyConfig.formatReward(bounty.reward)} claimed.`)
end

local function claimChest(player: Player, save: SaveData, chestId: unknown)
	local chest = BountyConfig.getChest(chestId)
	if not chest then
		return
	end
	if refreshDay(save) then
		reply(player, false, "A new day dawns. The bounty board has been renewed.")
		return
	end
	if save.chests[chest.id] then
		reply(player, false, `The {chest.title} is already open.`)
		return
	end
	if not BountyConfig.isChestClaimable(save, chest) then
		reply(player, false, `Claim {chest.required} bounties today to open the {chest.title}.`)
		return
	end
	if not isEconomyReady(player, chest.reward) then
		reply(player, false, "The treasury is still opening. Try again shortly.")
		return
	end

	claiming[player] = true
	save.chests[chest.id] = true
	local granted = grantReward(player, chest.reward)
	claiming[player] = nil
	if states[player] ~= save then
		return
	end
	if not granted then
		save.chests[chest.id] = nil
		reply(player, false, "The treasury did not answer. Nothing was claimed.")
		return
	end
	reply(player, true, `{chest.title} opened: {BountyConfig.formatReward(chest.reward)}.`)
end

local function claimAll(player: Player, save: SaveData)
	if refreshDay(save) then
		reply(player, false, "A new day dawns. The bounty board has been renewed.")
		return
	end
	local claim = BountyConfig.claimAll(save)
	if not claim then
		reply(player, false, "Nothing is ready to claim yet.")
		return
	end
	if not isEconomyReady(player, claim.reward) then
		BountyConfig.undoClaimAll(save, claim)
		reply(player, false, "The treasury is still opening. Try again shortly.")
		return
	end

	claiming[player] = true
	local granted = grantReward(player, claim.reward)
	claiming[player] = nil
	if states[player] ~= save then
		return
	end
	if not granted then
		BountyConfig.undoClaimAll(save, claim)
		reply(player, false, "The treasury did not answer. Nothing was claimed.")
		return
	end
	AnalyticsHook.record(player, "BountyClaimAll", #claim.bounties + #claim.chests)
	reply(player, true, `Claimed {BountyConfig.formatReward(claim.reward)}.`)
end

local handlers: { [string]: (Player, SaveData, unknown) -> () } = {
	[Actions.Sync] = function(player: Player, save: SaveData)
		refreshDay(save)
		sync(player)
	end,
	[Actions.Claim] = claimBounty,
	[Actions.ClaimChest] = claimChest,
	[Actions.ClaimAll] = claimAll,
}

local function onAction(player: Player, action: unknown, id: unknown)
	local save = states[player]
	if not save or typeof(action) ~= "string" or claiming[player] then
		return
	end
	local handler = handlers[action]
	if not handler then
		return
	end
	local now = os.clock()
	if now - (lastAction[player] or 0) < ACTION_COOLDOWN then
		return
	end
	lastAction[player] = now
	handler(player, save, id)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local save = states[player]
	if save then
		profile.bounties = BountyConfig.sanitize(save)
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
	local save = BountyConfig.sanitize(profile.bounties)
	refreshDay(save)
	states[player] = save
	sync(player)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	lastAction[player] = nil
	claiming[player] = nil
end

local function createRemotes(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(BountyRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = BountyRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "BountyRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { BountyRemotes.ACTION, BountyRemotes.SYNC } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[BountyRemotes.ACTION].OnServerEvent:Connect(onAction)
	return remotes[BountyRemotes.SYNC]
end

-- ServerStorage.BountyBridge.RecordProgress:Fire(player, kind, amount?) (server-only).
local function createBridge()
	local bridge = ServerStorage:FindFirstChild("BountyBridge")
	if not bridge then
		bridge = Instance.new("Folder")
		bridge.Name = "BountyBridge"
		bridge.Parent = ServerStorage
	end
	assert(bridge, "BountyBridge folder missing")
	local event = bridge:FindFirstChild("RecordProgress") :: BindableEvent?
	if not event then
		local created = Instance.new("BindableEvent")
		created.Name = "RecordProgress"
		created.Parent = bridge
		event = created
	end
	(event :: BindableEvent).Event:Connect(function(player: unknown, kind: unknown, amount: unknown)
		if typeof(player) == "Instance" and player:IsA("Player") then
			recordProgress(player, kind, amount)
		end
	end)
end

local function watchRollover()
	while true do
		task.wait(ROLLOVER_CHECK_SECONDS)
		for player, save in states do
			if not claiming[player] and refreshDay(save) then
				sync(player)
			end
		end
	end
end

function BountyService.start()
	if started then
		return
	end
	started = true
	syncRemote = createRemotes()
	createBridge()
	BountyProgress.bind(recordProgress)
	PlayerData.registerSection(SECTION_NAME, writeProfile)
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
	task.spawn(watchRollover)
end

return BountyService
