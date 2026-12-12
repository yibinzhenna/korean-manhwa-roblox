--!strict

-- 功績 Feats: the server side of the long-term goals (profile key `feats`).
--
-- Progress comes only from the server: the StorylineHighestStage attribute, the loaded profile, and
-- FeatProgress calls made by the Storyline, Tower, Rebirth, Duels, Boss Rush, Raid and Summoning services. The client can
-- only ask for a refresh or to claim the next tier of a track it names; the tier and its reward are decided
-- here (FeatConfig.claim) and granted through the existing currency services.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local FeatConfig = require(ReplicatedStorage.Shared.FeatConfig)
local FeatRemotes = require(ReplicatedStorage.Shared.FeatRemotes)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local TowerConfig = require(ReplicatedStorage.Shared.TowerConfig)
local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)
local FeatProgress = require(script.Parent.FeatProgress)
local AnalyticsHook = require(script.Parent.Parent.Analytics.AnalyticsHook)

local SECTION_NAME = "feats"
local SECONDS_PER_DAY = 86400
local STAGE_ATTRIBUTE = StorylineConfig.STAGE_ATTRIBUTE
-- Minimum seconds between any two remote calls from one player.
local ACTION_COOLDOWN = 0.3

local Actions = FeatRemotes.Actions

local states: { [Player]: FeatConfig.SaveData } = {}
local lastAction: { [Player]: number } = {}
local syncRemote: RemoteEvent

-- Starts the week, the season and the season's day over when the clock has moved past them.
local function roll(save: FeatConfig.SaveData, now: number)
	local weekId = TowerConfig.getWeekId(now)
	FeatConfig.rollWeek(save, weekId)
	FeatConfig.rollSeason(save, FeatConfig.seasonId(weekId), math.floor(now / SECONDS_PER_DAY))
end

-- os.time() at which the season of `now` ends.
local function seasonEnd(now: number): number
	local endWeek = FeatConfig.seasonEndWeek(FeatConfig.seasonId(TowerConfig.getWeekId(now)))
	return TowerConfig.WEEK_EPOCH + endWeek * TowerConfig.SECONDS_PER_WEEK
end

local function sync(player: Player, notice: FeatRemotes.Notice?)
	local save = states[player]
	if not save then
		return
	end
	local now = os.time()
	roll(save, now)
	local snapshot: FeatRemotes.Snapshot = {
		best = table.clone(save.best),
		claimed = table.clone(save.claimed),
		week = { progress = table.clone(save.week.progress), claimed = table.clone(save.week.claimed) },
		weekLeft = math.max(TowerConfig.getResetTime(now) - now, 0),
		season = { points = save.season.points, claimed = save.season.claimed, today = save.season.today },
		seasonLeft = math.max(seasonEnd(now) - now, 0),
	}
	syncRemote:FireClient(player, snapshot, notice)
end

local function onProgress(player: Player, metric: string, value: number, counted: boolean)
	local save = states[player]
	if not save then
		return
	end
	local rose = if counted then FeatConfig.add(save, metric, value) else FeatConfig.reach(save, metric, value)
	if counted then
		roll(save, os.time())
		rose = FeatConfig.addWeekly(save, metric, value) or rose
		rose = FeatConfig.addSeason(save, metric, value) or rose
	end
	if rose then
		sync(player)
	end
end

local function grant(player: Player, reward: FeatConfig.Reward)
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grantGems = if bridge then bridge:FindFirstChild("GrantGems") else nil
	if grantGems and grantGems:IsA("BindableFunction") then
		local ok, granted = pcall(function(): unknown
			return grantGems:Invoke(player, reward.gems)
		end)
		if not ok or granted ~= true then
			warn("[Feats] StoryEconomyBridge.GrantGems failed; reward skipped")
		end
	else
		warn("[Feats] StoryEconomyBridge.GrantGems missing; reward skipped")
	end
	if reward.edicts > 0 then
		local summoning = ServerStorage:FindFirstChild("SummoningBridge")
		local grantEdicts = if summoning then summoning:FindFirstChild("GrantEdicts") else nil
		if grantEdicts and grantEdicts:IsA("BindableEvent") then
			grantEdicts:Fire(player, reward.edicts)
		else
			warn("[Feats] SummoningBridge.GrantEdicts missing; Edict reward skipped")
		end
	end
end

local function onAction(player: Player, action: unknown, id: unknown)
	local save = states[player]
	if not save or typeof(action) ~= "string" then
		return
	end
	local now = os.clock()
	if now - (lastAction[player] or 0) < ACTION_COOLDOWN then
		return
	end
	lastAction[player] = now
	if action == Actions.Refresh then
		sync(player)
	elseif action == Actions.Claim then
		local track = FeatConfig.get(id)
		if not track then
			return
		end
		-- The tier is marked claimed before anything is granted.
		local tier, reward = FeatConfig.claim(save, track)
		if not (tier and reward) then
			sync(player)
			return
		end
		grant(player, reward)
		AnalyticsHook.record(player, "FeatClaim", tier)
		sync(player, { ok = true, message = `{track.title} {tier}: {FeatConfig.formatReward(reward)}.` })
	elseif action == Actions.ClaimWeekly then
		local weekly = FeatConfig.getTask(id)
		if not weekly then
			return
		end
		-- A claim that arrives after Monday midnight belongs to a week that is over.
		FeatConfig.rollWeek(save, TowerConfig.getWeekId(os.time()))
		-- The task is marked claimed before anything is granted.
		local reward = FeatConfig.claimTask(save, weekly)
		if not reward then
			sync(player)
			return
		end
		grant(player, reward)
		AnalyticsHook.record(player, "WeeklyTaskClaim", 1)
		sync(player, { ok = true, message = `{weekly.title}: {FeatConfig.formatReward(reward)}.` })
	elseif action == Actions.ClaimSeason then
		-- A claim that arrives after the season ended belongs to a season that is over.
		roll(save, os.time())
		-- The tiers are marked paid before anything is granted.
		local count, reward = FeatConfig.claimSeason(save)
		if not (count and reward) then
			sync(player)
			return
		end
		grant(player, reward)
		AnalyticsHook.record(player, "SeasonClaim", count)
		local tiers = if count == 1 then "1 season tier" else `{count} season tiers`
		sync(player, { ok = true, message = `{tiers}: {FeatConfig.formatReward(reward)}.` })
	end
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local save = states[player]
	if save then
		profile.feats = FeatConfig.sanitize(save)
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
	local save = FeatConfig.sanitize(profile.feats)
	-- What the player had already done before Feats existed counts.
	local storyline = StorylineConfig.sanitize(profile.storyline)
	FeatConfig.reach(save, "story", storyline.highestStage)
	FeatConfig.reach(save, "hard", storyline.hardStage)
	FeatConfig.reach(save, "seals", profile.rebirth.daoSeals)
	local now = os.time()
	local tower = TowerConfig.sanitize(profile.tower, now)
	if tower.weekId == TowerConfig.getWeekId(now) then
		FeatConfig.reach(save, "tower", tower.highestFloorThisWeek)
	end
	states[player] = save
	player:GetAttributeChangedSignal(STAGE_ATTRIBUTE):Connect(function()
		onProgress(player, "story", player:GetAttribute(STAGE_ATTRIBUTE) :: any, false)
	end)
	FeatConfig.reach(save, "story", player:GetAttribute(STAGE_ATTRIBUTE))
	sync(player)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	lastAction[player] = nil
end

local function createRemotes(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(FeatRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = FeatRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "FeatRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { FeatRemotes.ACTION, FeatRemotes.SYNC } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[FeatRemotes.ACTION].OnServerEvent:Connect(onAction)
	return remotes[FeatRemotes.SYNC]
end

syncRemote = createRemotes()
FeatProgress.bind(onProgress)
PlayerData.registerSection(SECTION_NAME, writeProfile)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
