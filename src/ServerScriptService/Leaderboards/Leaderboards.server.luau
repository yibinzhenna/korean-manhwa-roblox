--!strict

-- 英雄榜 Rankings: wires LeaderboardService to the real services. Scores come from the loaded profile on join,
-- from the server-set BattleHighestStage attribute, and from LeaderboardScores reports (Tower, Rebirth). The
-- one remote lets a client ask to see a board; it carries no score.

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DuelConfig = require(ReplicatedStorage.Shared.DuelConfig)
local RaidConfig = require(ReplicatedStorage.Shared.RaidConfig)
local LeaderboardConfig = require(ReplicatedStorage.Shared.LeaderboardConfig)
local LeaderboardRemotes = require(ReplicatedStorage.Shared.LeaderboardRemotes)
local TowerConfig = require(ReplicatedStorage.Shared.TowerConfig)
local LeaderboardScores = require(script.Parent.LeaderboardScores)
local LeaderboardService = require(script.Parent.LeaderboardService)
local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)

local STAGE_ATTRIBUTE = "BattleHighestStage"
local FLUSH_SECONDS = 10
-- Minimum seconds between two board requests from one player.
local REQUEST_COOLDOWN = 1

local service = LeaderboardService.new({
	getStore = function(name: string): any
		return DataStoreService:GetOrderedDataStore(name)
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
end

local function onPlayerRemoving(player: Player)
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

local function createRemotes(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(LeaderboardRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = LeaderboardRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "LeaderboardRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { LeaderboardRemotes.REQUEST, LeaderboardRemotes.SYNC } do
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
	return remotes[LeaderboardRemotes.SYNC]
end

syncRemote = createRemotes()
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
