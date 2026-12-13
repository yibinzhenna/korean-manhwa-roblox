--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Economy = require(ReplicatedStorage.Shared.Economy)
local Gear = require(ReplicatedStorage.Shared.Gear)
local StoryActs = require(ReplicatedStorage.Shared.StoryActs)
local StoryEconomyNet = require(ReplicatedStorage.Shared.StoryEconomyNet)

local AnalyticsHook = require(script.Parent.Analytics.AnalyticsHook)
local BountyProgress = require(script.Parent.Bounties.BountyProgress)
local PlayerData = require(script.Parent.Persistence.PlayerData)

type Snapshot = StoryEconomyNet.Snapshot
type Notice = StoryEconomyNet.Notice

-- Persistent, DataStore-serializable state (plain numbers, strings, booleans and tables only).
type StoryEconomyState = {
	version: number,
	coins: number,
	gems: number,
	spiritStonesPurchased: number,
	refinementScrolls: number,
	shopDealDay: number,
	clearedEpisodes: { [string]: number },
	clearedActs: { [string]: boolean },
	gearLevels: Gear.GearLevels,
	powerRating: number,
}

local STATE_VERSION = 1

local RATE_LIMITS = {
	[StoryEconomyNet.ClearEpisode] = 1.0,
	[StoryEconomyNet.UpgradeGear] = 0.2,
	[StoryEconomyNet.BuyShopItem] = 0.4,
	[StoryEconomyNet.StoryEconomySync] = 1.0,
}

local playerStates: { [Player]: StoryEconomyState } = {}
local lastActionTimes: { [Player]: { [string]: number } } = {}
local remotes: { [string]: RemoteEvent } = {}
local spiritStonesGranted: BindableEvent
local spendCoins: BindableFunction
local grantCoins: BindableFunction
local grantGems: BindableFunction
local resetCoins: BindableFunction

local function createRemotes()
	local folder = ReplicatedStorage:FindFirstChild(StoryEconomyNet.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = StoryEconomyNet.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "StoryEconomyRemotes folder missing")

	for _, remoteName in StoryEconomyNet.RemoteNames do
		local remote = folder:FindFirstChild(remoteName) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = remoteName
			created.Parent = folder
			remote = created
		end
		remotes[remoteName] = remote :: RemoteEvent
	end
end

-- Server-only hook so the cultivation/summon service can credit purchased Spirit Stones:
-- ServerStorage.StoryEconomyBridge.SpiritStonesGranted:Fire(player, amount)
local function createBridge()
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	if not bridge then
		bridge = Instance.new("Folder")
		bridge.Name = "StoryEconomyBridge"
		bridge.Parent = ServerStorage
	end
	assert(bridge, "StoryEconomyBridge folder missing")

	local event = bridge:FindFirstChild("SpiritStonesGranted") :: BindableEvent?
	if not event then
		local created = Instance.new("BindableEvent")
		created.Name = "SpiritStonesGranted"
		created.Parent = bridge
		event = created
	end
	spiritStonesGranted = event :: BindableEvent

	-- ServerStorage.StoryEconomyBridge.SpendCoins:Invoke(player, amount) -> boolean (server-only).
	local spend = bridge:FindFirstChild("SpendCoins") :: BindableFunction?
	if not spend then
		local created = Instance.new("BindableFunction")
		created.Name = "SpendCoins"
		created.Parent = bridge
		spend = created
	end
	spendCoins = spend :: BindableFunction

	-- ServerStorage.StoryEconomyBridge.GrantCoins:Invoke(player, amount) -> boolean (server-only).
	local grant = bridge:FindFirstChild("GrantCoins") :: BindableFunction?
	if not grant then
		local created = Instance.new("BindableFunction")
		created.Name = "GrantCoins"
		created.Parent = bridge
		grant = created
	end
	grantCoins = grant :: BindableFunction

	-- ServerStorage.StoryEconomyBridge.GrantGems:Invoke(player, amount) -> boolean (server-only).
	local gemGrant = bridge:FindFirstChild("GrantGems") :: BindableFunction?
	if not gemGrant then
		local created = Instance.new("BindableFunction")
		created.Name = "GrantGems"
		created.Parent = bridge
		gemGrant = created
	end
	grantGems = gemGrant :: BindableFunction

	-- ServerStorage.StoryEconomyBridge.ResetCoins:Invoke(player) -> boolean (server-only, Sect Rebirth).
	local reset = bridge:FindFirstChild("ResetCoins") :: BindableFunction?
	if not reset then
		local created = Instance.new("BindableFunction")
		created.Name = "ResetCoins"
		created.Parent = bridge
		reset = created
	end
	resetCoins = reset :: BindableFunction
end

local function createDefaultState(): StoryEconomyState
	local gearLevels = Gear.createDefaultLevels()
	return {
		version = STATE_VERSION,
		coins = Economy.STARTING_COINS,
		gems = Economy.STARTING_GEMS,
		spiritStonesPurchased = 0,
		refinementScrolls = 0,
		shopDealDay = 0,
		clearedEpisodes = {},
		clearedActs = {},
		gearLevels = gearLevels,
		powerRating = Gear.computePowerRating(gearLevels),
	}
end

local function copyGearLevels(levels: Gear.GearLevels): Gear.GearLevels
	local copy: Gear.GearLevels = {}
	for characterId, slots in levels do
		copy[characterId] = table.clone(slots)
	end
	return copy
end

local function applyProfile(state: StoryEconomyState, profile: PlayerData.Profile)
	state.coins = profile.coins
	state.gems = profile.gems
	state.spiritStonesPurchased = profile.spiritStonesPurchased
	state.refinementScrolls = profile.refinementScrolls
	-- A stamp from a day that has not begun on this server's clock is dropped, not honoured.
	state.shopDealDay = if profile.shopDealDay > Economy.dayId(os.time()) then 0 else profile.shopDealDay
	state.clearedEpisodes = table.clone(profile.story.clearedEpisodes)
	state.clearedActs = table.clone(profile.story.clearedActs)
	state.gearLevels = copyGearLevels(profile.gear)
	state.powerRating = Gear.computePowerRating(state.gearLevels)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local state = playerStates[player]
	if not state then
		return
	end
	profile.coins = state.coins
	profile.gems = state.gems
	profile.spiritStonesPurchased = state.spiritStonesPurchased
	profile.refinementScrolls = state.refinementScrolls
	profile.shopDealDay = state.shopDealDay
	profile.story.clearedEpisodes = table.clone(state.clearedEpisodes)
	profile.story.clearedActs = table.clone(state.clearedActs)
	profile.gear = copyGearLevels(state.gearLevels)
end

local function buildSnapshot(state: StoryEconomyState): Snapshot
	return {
		coins = state.coins,
		gems = state.gems,
		spiritStonesPurchased = state.spiritStonesPurchased,
		refinementScrolls = state.refinementScrolls,
		shopDealDay = state.shopDealDay,
		clearedEpisodes = table.clone(state.clearedEpisodes),
		clearedActs = table.clone(state.clearedActs),
		gearLevels = copyGearLevels(state.gearLevels),
		powerRating = state.powerRating,
	}
end

local function sync(player: Player)
	local state = playerStates[player]
	if state then
		player:SetAttribute(Economy.COINS_ATTRIBUTE, state.coins)
		player:SetAttribute(Economy.GEMS_ATTRIBUTE, state.gems)
		remotes[StoryEconomyNet.StoryEconomySync]:FireClient(player, buildSnapshot(state))
	end
end

local function notify(player: Player, kind: string, title: string, text: string)
	local notice: Notice = { kind = kind, title = title, text = text }
	remotes[StoryEconomyNet.StoryEconomyNotice]:FireClient(player, notice)
end

local function passRateLimit(player: Player, action: string): boolean
	local times = lastActionTimes[player]
	if not times then
		return false
	end
	local now = os.clock()
	local last = times[action]
	if last and now - last < RATE_LIMITS[action] then
		return false
	end
	times[action] = now
	return true
end

local function onClearEpisode(player: Player, episodeId: unknown)
	local state = playerStates[player]
	if not state or typeof(episodeId) ~= "string" then
		return
	end
	if not passRateLimit(player, StoryEconomyNet.ClearEpisode) then
		return
	end

	local episode = StoryActs.getEpisode(episodeId)
	if not episode then
		return
	end
	if not StoryActs.isUnlocked(state.clearedEpisodes, episode.id) then
		notify(player, "error", "Sealed Path", "Clear the previous episode first.")
		return
	end

	local label = `Act {episode.actNumber} · Episode {episode.episodeNumber}`
	if state.powerRating < episode.recommendedPower then
		notify(
			player,
			"defeat",
			"Defeated",
			`{label} requires {episode.recommendedPower} power (you have {state.powerRating}). Refine your gear.`
		)
		return
	end

	local priorClears = state.clearedEpisodes[episode.id] or 0
	state.clearedEpisodes[episode.id] = priorClears + 1

	if priorClears == 0 then
		state.coins += episode.firstClearCoins
		state.gems += episode.firstClearGems
		local rewardText = `+{episode.firstClearCoins} Coins, +{episode.firstClearGems} Gems`

		local actKey = `act{episode.actNumber}`
		local act = StoryActs.getAct(episode.actNumber)
		if act and not state.clearedActs[actKey] and StoryActs.isActCleared(state.clearedEpisodes, act.actNumber) then
			state.clearedActs[actKey] = true
			state.gems += act.actClearGems
			rewardText ..= ` · Act complete: +{act.actClearGems} Gems`
		end

		notify(player, "victory", "Victory", `{label} first clear. {rewardText}`)
	else
		state.coins += episode.repeatCoins
		notify(player, "victory", "Victory", `{label} replayed. +{episode.repeatCoins} Coins`)
	end

	sync(player)
end

local function onUpgradeGear(player: Player, characterId: unknown, slotId: unknown, useScroll: unknown)
	local state = playerStates[player]
	if not state or typeof(characterId) ~= "string" or typeof(slotId) ~= "string" then
		return
	end
	if not passRateLimit(player, StoryEconomyNet.UpgradeGear) then
		return
	end

	local character = Gear.getCharacter(characterId)
	local slot = Gear.getSlot(slotId)
	local slotLevels = state.gearLevels[characterId]
	if not character or not slot or not slotLevels then
		return
	end

	local wantsScroll = useScroll == true
	if wantsScroll and state.refinementScrolls <= 0 then
		notify(player, "error", "No Scrolls", "You have no Refinement Scrolls.")
		return
	end

	local currentLevel = slotLevels[slot.id] or 0
	local cost = Gear.getUpgradeCost(slot.id, currentLevel, wantsScroll)
	if not cost then
		notify(player, "error", "Perfected", `{character.name}'s {slot.name} is at max level.`)
		return
	end
	if state.coins < cost then
		notify(player, "error", "Insufficient Coins", `Upgrading needs {cost} Coins.`)
		return
	end

	state.coins -= cost
	if wantsScroll then
		state.refinementScrolls -= 1
	end
	slotLevels[slot.id] = currentLevel + 1
	state.powerRating = Gear.computePowerRating(state.gearLevels)
	BountyProgress.record(player, "forge")

	local verb = if currentLevel == 0 then "Forged" else "Refined"
	notify(
		player,
		"success",
		verb,
		`{character.name}'s {slot.name} is now Lv {currentLevel + 1}. Power {state.powerRating}.`
	)
	sync(player)
end

local function onBuyShopItem(player: Player, itemId: unknown)
	local state = playerStates[player]
	if not state or typeof(itemId) ~= "string" then
		return
	end
	if not passRateLimit(player, StoryEconomyNet.BuyShopItem) then
		return
	end

	local item = Economy.getShopItem(itemId)
	if not item then
		return
	end
	-- The price is the server's: the Daily Deal applies only on its own UTC day and once per player.
	local today = Economy.dayId(os.time())
	local cost, isDeal = Economy.priceOf(item, today, state.shopDealDay)
	if state.gems < cost then
		notify(player, "error", "Insufficient Gems", `{item.name} costs {cost} Gems.`)
		return
	end

	local grant = item.grant
	-- Edicts belong to the Summoning service; nothing is charged while it cannot take them.
	local grantEdicts: BindableEvent? = nil
	if grant.edicts then
		local summoning = ServerStorage:FindFirstChild("SummoningBridge")
		local event = if summoning then summoning:FindFirstChild("GrantEdicts") else nil
		if not (event and event:IsA("BindableEvent")) then
			notify(player, "error", "Try again shortly", "The Summoning Hall is not ready yet.")
			return
		end
		grantEdicts = event
	end

	state.gems -= cost
	if isDeal then
		state.shopDealDay = today
	end
	if grant.coins then
		state.coins += grant.coins
	end
	if grant.refinementScrolls then
		state.refinementScrolls += grant.refinementScrolls
	end
	if grantEdicts and grant.edicts then
		grantEdicts:Fire(player, grant.edicts)
	end
	if grant.spiritStones then
		state.spiritStonesPurchased += grant.spiritStones
		spiritStonesGranted:Fire(player, grant.spiritStones)
	end

	notify(
		player,
		"success",
		if isDeal then "Daily Deal" else "Purchased",
		`{item.name}: {Economy.describeGrant(grant)} for {cost} Gems.`
	)
	if isDeal then
		AnalyticsHook.record(player, "DailyDeal", cost)
	else
		AnalyticsHook.record(player, "ShopBuy", cost)
	end
	sync(player)
end

local function onSyncRequest(player: Player)
	if passRateLimit(player, StoryEconomyNet.StoryEconomySync) then
		sync(player)
	end
end

local function onSpendCoins(player: Player, amount: unknown): boolean
	local state = playerStates[player]
	if not state or typeof(amount) ~= "number" or amount <= 0 or amount ~= math.floor(amount) then
		return false
	end
	if state.coins < amount then
		return false
	end
	state.coins -= amount
	sync(player)
	return true
end

local function onGrantCoins(player: Player, amount: unknown): boolean
	local state = playerStates[player]
	if not state or typeof(amount) ~= "number" or amount <= 0 or amount ~= math.floor(amount) or amount > 1e12 then
		return false
	end
	state.coins = math.min(state.coins + amount, 1e15)
	sync(player)
	return true
end

local function onGrantGems(player: Player, amount: unknown): boolean
	local state = playerStates[player]
	if not state or typeof(amount) ~= "number" or amount <= 0 or amount ~= math.floor(amount) or amount > 1e9 then
		return false
	end
	state.gems = math.min(state.gems + amount, 1e12)
	sync(player)
	return true
end

-- Back to a fresh purse; never grants Coins.
local function onResetCoins(player: Player): boolean
	local state = playerStates[player]
	if not state then
		return false
	end
	state.coins = math.min(state.coins, Economy.STARTING_COINS)
	sync(player)
	return true
end

local function onPlayerAdded(player: Player)
	local profile = PlayerData.waitForProfile(player)
	if not profile then
		return
	end
	local state = createDefaultState()
	applyProfile(state, profile)
	playerStates[player] = state
	lastActionTimes[player] = {}
	sync(player)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, "storyEconomy")
	playerStates[player] = nil
	lastActionTimes[player] = nil
end

local function initialize()
	createRemotes()
	createBridge()
	PlayerData.registerSection("storyEconomy", writeProfile)

	remotes[StoryEconomyNet.ClearEpisode].OnServerEvent:Connect(onClearEpisode)
	remotes[StoryEconomyNet.UpgradeGear].OnServerEvent:Connect(onUpgradeGear)
	remotes[StoryEconomyNet.BuyShopItem].OnServerEvent:Connect(onBuyShopItem)
	remotes[StoryEconomyNet.StoryEconomySync].OnServerEvent:Connect(onSyncRequest)
	spendCoins.OnInvoke = onSpendCoins
	grantCoins.OnInvoke = onGrantCoins
	grantGems.OnInvoke = onGrantGems
	resetCoins.OnInvoke = onResetCoins

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
end

initialize()
