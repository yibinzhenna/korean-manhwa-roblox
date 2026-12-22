--!strict

-- Server-authoritative Archive of Deeds (see Shared/ArchiveConfig and Shared/ArchiveRemotes).
--
-- The client only asks; every claim is re-checked here against server records: the best stage ever cleared
-- (raised from StageService.onCleared and progress reads, never lowered, so Sect Rebirth keeps it; a past rebirth
-- proves RebirthConfig.REQUIRED_STAGE) and owned hero levels read from ServerStorage.HeroLineupBridge.GetHeroLevels.
-- Each milestone pays out Coins and Gems once through StoryEconomyBridge.
-- Saved as the optional profile key `archive` = { bestStage, claimed }.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local ArchiveConfig = require(ReplicatedStorage.Shared.ArchiveConfig)
local ArchiveRemotes = require(ReplicatedStorage.Shared.ArchiveRemotes)
local RebirthConfig = require(ReplicatedStorage.RebirthConfig)

local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)
local StageService = require(script.Parent.Parent.Stages.StageService)

type SaveData = ArchiveConfig.SaveData

local SECTION_NAME = "archive"
local ACTION_COOLDOWN = 0.3
local REFRESH_SECONDS = 3
local MAX_HERO_LEVEL = 1e4
local Actions = ArchiveRemotes.Actions

local ArchiveService = {}

local states: { [Player]: SaveData } = {}
local lastAction: { [Player]: number } = {}
local lastSignature: { [Player]: string } = {}
local busy: { [Player]: boolean } = {}
local syncRemote: RemoteEvent
local started = false

local function findBridgeFunction(bridgeName: string, name: string): BindableFunction?
	local bridge = ServerStorage:FindFirstChild(bridgeName)
	local fn = bridge and bridge:FindFirstChild(name)
	if fn and fn:IsA("BindableFunction") then
		return fn
	end
	return nil
end

-- Every owned hero's level, highest first; nil while the hero roster is not loaded.
local function getHeroLevels(player: Player): { number }?
	local fn = findBridgeFunction("HeroLineupBridge", "GetHeroLevels")
	if not fn then
		return nil
	end
	local ok, result = pcall(function(): unknown
		return fn:Invoke(player)
	end)
	if not ok or typeof(result) ~= "table" then
		return nil
	end
	local levels: { number } = {}
	for _, level in result :: { [unknown]: unknown } do
		if typeof(level) == "number" and level == level and level >= 1 then
			table.insert(levels, math.floor(math.min(level, MAX_HERO_LEVEL)))
		end
	end
	table.sort(levels, function(a: number, b: number): boolean
		return a > b
	end)
	return levels
end

local function raiseBestStage(save: SaveData, cleared: number)
	if cleared == cleared and cleared > save.bestStage then
		save.bestStage = math.floor(math.min(cleared, ArchiveConfig.MAX_STAGE))
	end
end

local function refreshBestStage(player: Player, save: SaveData)
	local progress = StageService.getProgress(player)
	if progress then
		raiseBestStage(save, progress.highestCleared)
	end
end

local function countClaimed(save: SaveData): number
	local count = 0
	for _ in save.claimed do
		count += 1
	end
	return count
end

-- Sends a snapshot when forced, with a notice, or when anything the panel shows has changed.
local function sync(player: Player, notice: ArchiveRemotes.Notice?, force: boolean?)
	local save = states[player]
	if not save then
		return
	end
	refreshBestStage(player, save)
	local levels = getHeroLevels(player) or {}
	local signature = `{save.bestStage}|{countClaimed(save)}|{table.concat(levels, ",")}`
	if not force and not notice and lastSignature[player] == signature then
		return
	end
	lastSignature[player] = signature
	local snapshot: ArchiveRemotes.Snapshot = {
		bestStage = save.bestStage,
		heroLevels = levels,
		claimed = table.clone(save.claimed),
	}
	syncRemote:FireClient(player, snapshot, notice)
end

local function reply(player: Player, ok: boolean, text: string)
	sync(player, { ok = ok, text = text })
end

local function invokeGrant(fn: BindableFunction, player: Player, amount: number): boolean
	local ok, granted = pcall(function(): unknown
		return fn:Invoke(player, amount)
	end)
	return ok and granted == true
end

local function claim(player: Player, save: SaveData, milestoneId: unknown)
	if busy[player] then
		return
	end
	local milestone = ArchiveConfig.getMilestone(milestoneId)
	if not milestone then
		return
	end
	if save.claimed[milestone.id] then
		reply(player, false, "That deed is already sealed in the Archive.")
		return
	end
	refreshBestStage(player, save)
	local levels = getHeroLevels(player)
	if milestone.kind == "heroLevel" and not levels then
		reply(player, false, "The hero roll is still loading. Try again shortly.")
		return
	end
	if not ArchiveConfig.isComplete(milestone, save.bestStage, levels or {}) then
		reply(player, false, `Not yet earned: {ArchiveConfig.describe(milestone)}.`)
		return
	end

	local prize = milestone.reward
	local grantCoins = findBridgeFunction("StoryEconomyBridge", "GrantCoins")
	local grantGems = findBridgeFunction("StoryEconomyBridge", "GrantGems")
	if (prize.coins > 0 and not grantCoins) or (prize.gems > 0 and not grantGems) then
		reply(player, false, "The treasury ledger is not ready. Try again shortly.")
		return
	end

	busy[player] = true
	save.claimed[milestone.id] = true
	-- Coins pay first; if they fail nothing has been granted, so the claim is undone.
	if prize.coins > 0 and not invokeGrant(grantCoins :: BindableFunction, player, prize.coins) then
		save.claimed[milestone.id] = nil
		busy[player] = nil
		reply(player, false, "The treasury could not pay out. Try again shortly.")
		return
	end
	if prize.gems > 0 and not invokeGrant(grantGems :: BindableFunction, player, prize.gems) then
		warn(`[ArchiveService] Gem grant failed for {player.UserId} on '{milestone.id}'`)
	end
	busy[player] = nil
	reply(player, true, `{milestone.title} sealed: {ArchiveConfig.formatReward(prize)}.`)
end

local handlers: { [string]: (Player, SaveData, ...unknown) -> () } = {
	[Actions.Sync] = function(player: Player)
		sync(player, nil, true)
	end,
	[Actions.Claim] = claim,
}

local function onAction(player: Player, action: unknown, ...: unknown)
	local save = states[player]
	if not save or typeof(action) ~= "string" then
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
	handler(player, save, ...)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local save = states[player]
	if save then
		profile.archive = ArchiveConfig.sanitize(save)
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
	local save = ArchiveConfig.sanitize(profile.archive)
	-- A past rebirth proves its required stage was cleared, even if the current run is below it.
	if RebirthConfig.sanitize(profile.rebirth).count > 0 then
		raiseBestStage(save, RebirthConfig.REQUIRED_STAGE)
	end
	states[player] = save
	sync(player, nil, true)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	lastAction[player] = nil
	lastSignature[player] = nil
	busy[player] = nil
end

local function refreshLoop()
	while true do
		task.wait(REFRESH_SECONDS)
		for player in states do
			if player.Parent == Players then
				task.spawn(sync, player)
			end
		end
	end
end

local function createRemotes(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(ArchiveRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = ArchiveRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "ArchiveRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { ArchiveRemotes.ACTION, ArchiveRemotes.SYNC } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[ArchiveRemotes.ACTION].OnServerEvent:Connect(onAction)
	return remotes[ArchiveRemotes.SYNC]
end

function ArchiveService.start()
	if started then
		return
	end
	started = true
	syncRemote = createRemotes()
	PlayerData.registerSection(SECTION_NAME, writeProfile)
	StageService.onCleared(function(player: Player, highestCleared: number)
		local save = states[player]
		if save then
			raiseBestStage(save, highestCleared)
		end
	end)
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
	task.spawn(refreshLoop)
end

return ArchiveService
