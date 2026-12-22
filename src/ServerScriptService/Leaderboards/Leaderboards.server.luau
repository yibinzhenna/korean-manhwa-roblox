--!strict

-- 英雄榜 Rankings: wires LeaderboardService to the real services. Scores come from the loaded profile on join,
-- from the server-set BattleHighestStage and team power attributes, and from LeaderboardScores reports (Tower, Rebirth). The
-- one remote lets a client ask to see a board; it carries no score.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local HeroLineupRemotes = require(ReplicatedStorage.HeroLineupRemotes)
local DuelConfig = require(ReplicatedStorage.Shared.DuelConfig)
local RaidConfig = require(ReplicatedStorage.Shared.RaidConfig)
local LeaderboardConfig = require(ReplicatedStorage.Shared.LeaderboardConfig)
local LeaderboardRemotes = require(ReplicatedStorage.Shared.LeaderboardRemotes)
local TowerConfig = require(ReplicatedStorage.Shared.TowerConfig)
local LeaderboardScores = require(script.Parent.LeaderboardScores)
local LeaderboardService = require(script.Parent.LeaderboardService)
local AnalyticsHook = require(script.Parent.Parent.Analytics.AnalyticsHook)
local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)
local ProgressionStores = require(script.Parent.Parent.Persistence.ProgressionStores)
local StudioStores = require(script.Parent.Parent.Persistence.StudioStores)

-- Roblox's service, or an in-memory stand-in in a Studio playtest that cannot reach the data stores.
local DataStoreService = StudioStores.service()

local STAGE_ATTRIBUTE = "BattleHighestStage"
-- Set by AutoBattleService whenever the deployed team changes; never by the client. The same team power
-- the arena HUD and the Heroes panel show.
local POWER_ATTRIBUTE = HeroLineupRemotes.Attributes.BattlePower
local FLUSH_SECONDS = 10
-- Minimum seconds between two board requests from one player.
local REQUEST_COOLDOWN = 1
local PRIZE_SECTION = "rankPrizes"
-- A failed read of last week's boards is tried again this many seconds later, this many times.
local PRIZE_RETRY_SECONDS = 120
local PRIZE_RETRIES = 5
-- A grant refused because the player's wallet has not loaded yet is tried again this many seconds later.
local PRIZE_WALLET_SECONDS = 3

local service = LeaderboardService.new({
	getStore = function(name: string): any
		return DataStoreService:GetOrderedDataStore(ProgressionStores.current(name))
	end,
	getName = function(userId: number): string
		return Players:GetNameFromUserIdAsync(userId)
	end,
	now = os.time,
	warn = function(message: string)
		warn(message)
	end,
})

local loaded: { [Player]: boolean } = {}
local lastRequest: { [Player]: number } = {}
local syncRemote: RemoteEvent
local prizeRemote: RemoteEvent
local prizeSaves: { [Player]: LeaderboardConfig.PrizeSave } = {}
-- One player's prize is worked out at a time, so last week's boards are read once per server.
local prizeBusy = false

-- True: granted. False: certainly not granted (the wallet is not loaded yet), safe to try again.
-- Nil: the call threw, so it is unknown whether the Gems landed; never tried again.
local function grantGems(player: Player, amount: number): boolean?
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grant = if bridge then bridge:FindFirstChild("GrantGems") else nil
	if not (grant and grant:IsA("BindableFunction")) then
		return false
	end
	local ok, granted = pcall(function(): unknown
		return grant:Invoke(player, amount)
	end)
	if not ok then
		warn("[Leaderboards] StoryEconomyBridge.GrantGems threw; ranking prize skipped")
		return nil
	end
	return granted == true
end

-- 榜賞: pays last week's ranking prize once. The week is stamped paid before the Gems are granted, so a
-- repeat can never pay twice; nothing here is asked for or supplied by the client.
local function payPrize(player: Player, save: LeaderboardConfig.PrizeSave)
	local function current(): boolean
		return prizeSaves[player] == save and player.Parent == Players
	end
	for _ = 1, PRIZE_RETRIES do
		local wait = LeaderboardConfig.prizeWait(os.time())
		if wait > 0 then
			task.wait(wait)
		end
		while prizeBusy and current() do
			task.wait(0.5)
		end
		if not current() then
			return
		end
		local week = LeaderboardConfig.payableWeek(save, os.time())
		if not week then
			return
		end
		prizeBusy = true
		local ok, ranks = pcall(service.finalRanks, player.UserId, week)
		prizeBusy = false
		if not current() or save.week >= week then
			return
		end
		if ok and ranks then
			local paidWeek = save.week
			save.week = week
			local gems, places = LeaderboardConfig.prizeFor(ranks)
			if gems <= 0 then
				return
			end
			local granted = grantGems(player, gems)
			if granted then
				local prize: LeaderboardRemotes.Prize = { gems = gems, places = places }
				prizeRemote:FireClient(player, prize)
				AnalyticsHook.record(player, "RankPrize", gems)
				return
			elseif granted == nil then
				return
			end
			-- The wallet refused (not loaded yet): nothing was paid, so the week is still owed.
			save.week = paidWeek
			task.wait(PRIZE_WALLET_SECONDS)
		else
			task.wait(PRIZE_RETRY_SECONDS)
		end
	end
end

local function onPlayerAdded(player: Player)
	if loaded[player] then
		return
	end
	local profile = PlayerData.waitForProfile(player)
	if not profile or player.Parent ~= Players or loaded[player] then
		return
	end
	loaded[player] = true
	local userId = player.UserId
	-- The story stage falls back on a Rebirth; the board ranks the best one ever reached.
	service.report(
		userId,
		"stage",
		math.max(profile.stages.highestCleared, profile.archive.bestStage, profile.rebirth.bestStage)
	)
	service.report(userId, "rebirth", profile.rebirth.count)
	local now = os.time()
	local tower = TowerConfig.sanitize(profile.tower, now)
	if tower.weekId == TowerConfig.getWeekId(now) then
		service.report(userId, "tower", tower.highestFloorThisWeek)
	end
	local duels = DuelConfig.sanitize(profile.duels, now)
	if duels.weekId == TowerConfig.getWeekId(now) then
		service.report(userId, DuelConfig.BOARD_ID, duels.points)
	end
	local raid = RaidConfig.sanitize(profile.raid, now)
	if raid.weekId == TowerConfig.getWeekId(now) then
		service.report(userId, RaidConfig.BOARD_ID, RaidConfig.boardScore(raid.damage))
	end
	player:GetAttributeChangedSignal(STAGE_ATTRIBUTE):Connect(function()
		service.report(userId, "stage", player:GetAttribute(STAGE_ATTRIBUTE))
	end)
	service.report(userId, "stage", player:GetAttribute(STAGE_ATTRIBUTE))
	local function reportPower()
		service.report(userId, "power", LeaderboardConfig.logScore(player:GetAttribute(POWER_ATTRIBUTE)))
	end
	player:GetAttributeChangedSignal(POWER_ATTRIBUTE):Connect(reportPower)
	reportPower()

	local save = LeaderboardConfig.sanitizePrizeSave(profile.rankPrizes, now)
	prizeSaves[player] = save
	task.spawn(payPrize, player, save)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local save = prizeSaves[player]
	if save then
		profile.rankPrizes = { week = save.week }
	end
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, PRIZE_SECTION)
	prizeSaves[player] = nil
	loaded[player] = nil
	lastRequest[player] = nil
	service.forget(player.UserId)
end

local function onRequest(player: Player, boardId: unknown)
	local now = os.clock()
	if now - (lastRequest[player] or 0) < REQUEST_COOLDOWN then
		return
	end
	lastRequest[player] = now
	local snapshot = service.snapshot(player.UserId, boardId)
	if snapshot then
		syncRemote:FireClient(player, snapshot)
	end
end

local function createRemotes(): (RemoteEvent, RemoteEvent)
	local folder = ReplicatedStorage:FindFirstChild(LeaderboardRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = LeaderboardRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "LeaderboardRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { LeaderboardRemotes.REQUEST, LeaderboardRemotes.SYNC, LeaderboardRemotes.PRIZE } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[LeaderboardRemotes.REQUEST].OnServerEvent:Connect(onRequest)
	return remotes[LeaderboardRemotes.SYNC], remotes[LeaderboardRemotes.PRIZE]
end

syncRemote, prizeRemote = createRemotes()
PlayerData.registerSection(PRIZE_SECTION, writeProfile)
LeaderboardScores.bind(function(player: Player, boardId: string, score: number)
	if loaded[player] then
		service.report(player.UserId, boardId, score)
	end
end)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end

task.spawn(function()
	while true do
		service.refresh()
		task.wait(LeaderboardConfig.REFRESH_SECONDS)
	end
end)
task.spawn(function()
	while true do
		task.wait(FLUSH_SECONDS)
		service.flush()
	end
end)
