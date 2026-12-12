--!strict

-- Server-authoritative Sect Rebirth / Dao Seals (see RebirthConfig / RebirthRemotes).
--
-- The client only asks; every check runs here: the saved stage record must meet RebirthConfig.REQUIRED_STAGE,
-- the live squad must be idle (no story battle running), actions are rate-limited and rebirths have a cooldown.
-- A rebirth resets stage progress, squad level/XP and the idle bank through `StageService.resetForRebirth`, trims
-- Coins through ServerStorage.StoryEconomyBridge.ResetCoins, and adds Dao Seals. Heroes, gear and Gems are kept.
-- The Dao Seal multiplier is published to RebirthBonus for Team Power and idle spoils.
-- A rebirth pays stage seals plus 破境 record seals for stages passed beyond the saved `bestStage`.
-- 悟道 Dao Tree: `BuyNode` / `Respec` are checked here against DaoTreeConfig and the saved seals; the client
-- sends only a node id. With the Rebirth Head Start node a rebirth restarts at a share of the record.
-- Saved as the profile key `rebirth` = { count, daoSeals, bestStage, dao = { ranks, respecAt }, runStart }.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local DaoTreeConfig = require(ReplicatedStorage.DaoTreeConfig)
local RebirthConfig = require(ReplicatedStorage.RebirthConfig)
local RebirthRemotes = require(ReplicatedStorage.RebirthRemotes)

local AnalyticsHook = require(script.Parent.Parent.Analytics.AnalyticsHook)
local HeraldHook = require(script.Parent.Parent.Herald.HeraldHook)
local FeatProgress = require(script.Parent.Parent.Feats.FeatProgress)
local LeaderboardScores = require(script.Parent.Parent.Leaderboards.LeaderboardScores)
local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)
local StageService = require(script.Parent.Parent.Stages.StageService)
local RebirthBonus = require(script.Parent.RebirthBonus)

type SaveData = RebirthConfig.SaveData

local SECTION_NAME = "rebirth"
local ACTION_COOLDOWN = 0.5
local Actions = RebirthRemotes.Actions

local RebirthService = {}

local states: { [Player]: SaveData } = {}
local lastAction: { [Player]: number } = {}
local lastRebirth: { [Player]: number } = {}
local busy: { [Player]: boolean } = {}
local syncRemote: RemoteEvent
local started = false

local function highestCleared(player: Player): number
	local progress = StageService.getProgress(player)
	return if progress then progress.highestCleared else 0
end

local function cooldownLeft(player: Player): number
	local last = lastRebirth[player]
	if not last then
		return 0
	end
	return math.max(0, RebirthConfig.COOLDOWN_SECONDS - (os.clock() - last))
end

local function buildSnapshot(player: Player, save: SaveData): RebirthRemotes.Snapshot
	local cleared = highestCleared(player)
	local yield = RebirthConfig.sealsForRebirth(cleared, save.bestStage, save.runStart)
	return {
		count = save.count,
		daoSeals = save.daoSeals,
		bestStage = save.bestStage,
		multiplier = RebirthConfig.getMultiplier(save.daoSeals),
		highestCleared = cleared,
		requiredStage = RebirthConfig.rebirthStage(save.runStart),
		sealsOnRebirth = RebirthConfig.sealsGranted(save.daoSeals, yield.total),
		recordSeals = yield.record,
		runStart = save.runStart,
		restartStage = RebirthConfig.restartStage(save.dao.ranks, save.bestStage, cleared),
		insight = DaoTreeConfig.insight(save.daoSeals, save.dao.ranks),
		ranks = table.clone(save.dao.ranks),
		canRespec = (DaoTreeConfig.canRespec(save.dao, save.count)),
		cooldownSeconds = math.ceil(cooldownLeft(player)),
	}
end

local function sync(player: Player, notice: RebirthRemotes.Notice?, summary: RebirthRemotes.Summary?)
	local save = states[player]
	if save then
		syncRemote:FireClient(player, buildSnapshot(player, save), notice, summary)
	end
end

local function reply(player: Player, ok: boolean, text: string)
	sync(player, { ok = ok, text = text })
end

local function getResetCoins(): BindableFunction?
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local reset = bridge and bridge:FindFirstChild("ResetCoins")
	if reset and reset:IsA("BindableFunction") then
		return reset
	end
	return nil
end

local function rebirth(player: Player, save: SaveData)
	if busy[player] then
		return
	end
	if cooldownLeft(player) > 0 then
		reply(player, false, "The Dao is still settling. Wait a moment.")
		return
	end
	local progress = StageService.getProgress(player)
	if not progress then
		reply(player, false, "Your stage record is still loading.")
		return
	end
	local fromStage = progress.highestCleared
	local yield = RebirthConfig.sealsForRebirth(fromStage, save.bestStage, save.runStart)
	local seals = yield.total
	if seals <= 0 then
		reply(player, false, `Clear Stage {RebirthConfig.rebirthStage(save.runStart)} to earn a Rebirth.`)
		return
	end
	-- A rebirth that can add no seals would only throw the run away.
	seals = RebirthConfig.sealsGranted(save.daoSeals, seals)
	if seals <= 0 then
		reply(player, false, "Your Dao Seals are complete. There is nothing more a rebirth can give.")
		return
	end
	if save.count >= RebirthConfig.MAX_COUNT then
		reply(player, false, "Your sect has been reborn as many times as the heavens allow.")
		return
	end
	local resetCoins = getResetCoins()
	if not resetCoins then
		reply(player, false, "The coin ledger is not ready. Try again shortly.")
		return
	end

	busy[player] = true
	-- Stage reset is the step that can refuse (story battle running); nothing has changed if it does.
	-- Never above `fromStage`: `runStart` must be the stage this run really starts from.
	local restart = RebirthConfig.restartStage(save.dao.ranks, save.bestStage, fromStage)
	local ok, reason = StageService.resetForRebirth(player, restart)
	if not ok then
		busy[player] = nil
		reply(player, false, reason or "Your squad cannot rest right now.")
		return
	end
	local coinsOk, coinsReset = pcall(function(): unknown
		return resetCoins:Invoke(player)
	end)
	if not (coinsOk and coinsReset == true) then
		warn(`[RebirthService] Coin reset failed for {player.UserId} during rebirth`)
	end

	save.count = math.min(save.count + 1, RebirthConfig.MAX_COUNT)
	save.daoSeals = math.min(save.daoSeals + seals, RebirthConfig.MAX_DAO_SEALS)
	local newRecord = fromStage > save.bestStage
	save.bestStage = math.min(math.max(save.bestStage, fromStage), RebirthConfig.MAX_STAGE)
	save.runStart = restart
	lastRebirth[player] = os.clock()
	busy[player] = nil
	RebirthBonus.set(player, RebirthConfig.getMultiplier(save.daoSeals))
	AnalyticsHook.record(player, "Rebirth", save.count)
	HeraldHook.announce(player, "Rebirth", save.count)
	LeaderboardScores.report(player, "rebirth", save.count)
	FeatProgress.reach(player, "seals", save.daoSeals)

	sync(player, {
		ok = true,
		text = `Reborn. +{seals} Dao Seal{if seals == 1 then "" else "s"}{if yield.record > 0
			then ` ({yield.record} for the new record)`
			else ""}.`,
	}, {
		sealsGained = seals,
		recordSeals = yield.record,
		fromStage = fromStage,
		newRecord = newRecord,
		count = save.count,
		daoSeals = save.daoSeals,
		bestStage = save.bestStage,
	})
end

local function buyNode(player: Player, save: SaveData, nodeId: unknown)
	local cost, reason = DaoTreeConfig.canBuy(save.dao.ranks, save.daoSeals, nodeId)
	local node = DaoTreeConfig.get(nodeId)
	if not (cost and node) then
		reply(player, false, reason or "That insight is out of reach.")
		return
	end
	local rank = DaoTreeConfig.rank(save.dao.ranks, node.id) + 1
	save.dao.ranks[node.id] = rank
	RebirthBonus.setTree(player, save.dao.ranks, true)
	reply(player, true, `{node.name} {rank}/{DaoTreeConfig.maxRank(node)}: {DaoTreeConfig.describe(node, rank)}.`)
end

local function respec(player: Player, save: SaveData)
	local ok, reason = DaoTreeConfig.canRespec(save.dao, save.count)
	if not ok then
		reply(player, false, reason or "The scroll can not be cleared now.")
		return
	end
	local refunded = DaoTreeConfig.spent(save.dao.ranks)
	save.dao.ranks = {}
	save.dao.respecAt = save.count
	RebirthBonus.setTree(player, save.dao.ranks, true)
	reply(player, true, `The scroll is cleared. {refunded} Insight returned.`)
end

local handlers: { [string]: (Player, SaveData, unknown) -> () } = {
	[Actions.Sync] = function(player: Player)
		sync(player)
	end,
	[Actions.Rebirth] = rebirth,
	[Actions.BuyNode] = buyNode,
	[Actions.Respec] = respec,
}

local function onAction(player: Player, action: unknown, argument: unknown)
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
	handler(player, save, argument)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local save = states[player]
	if save then
		profile.rebirth = RebirthConfig.sanitize(save)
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
	local save = RebirthConfig.sanitize(profile.rebirth)
	states[player] = save
	RebirthBonus.setTree(player, save.dao.ranks)
	RebirthBonus.set(player, RebirthConfig.getMultiplier(save.daoSeals))
	sync(player)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	lastAction[player] = nil
	lastRebirth[player] = nil
	busy[player] = nil
	RebirthBonus.clear(player)
end

local function createRemotes(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(RebirthRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = RebirthRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "RebirthRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { RebirthRemotes.ACTION, RebirthRemotes.SYNC } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[RebirthRemotes.ACTION].OnServerEvent:Connect(onAction)
	return remotes[RebirthRemotes.SYNC]
end

function RebirthService.start()
	if started then
		return
	end
	started = true
	syncRemote = createRemotes()
	PlayerData.registerSection(SECTION_NAME, writeProfile)
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
end

return RebirthService
