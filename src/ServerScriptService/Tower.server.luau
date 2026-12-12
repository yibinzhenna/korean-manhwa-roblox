--!strict

-- 萬劍塔 Tower of Ten Thousand Swords: the server side of the weekly climb (profile key `tower`).
--
-- The client can only ask to "attempt the next floor" or to "take the Swift Ascent" (TowerConfig.sweep). Whatever else it sends is ignored: the floor fought
-- is always `highestFloorThisWeek + 1` (TowerConfig.planAttempt), at most once every
-- TowerConfig.ATTEMPT_COOLDOWN_SECONDS on this server's clock, and never while another tower fight runs.
-- The fight itself is the arena's: ServerStorage.ArenaBattleBridge.RunStoryline (AutoBattleService), the
-- same entry point Storyline stages use. Rewards are TowerConfig.floorReward (capped by the story curve)
-- and are granted here only, through the existing currency services.
--
-- Weekly reset is lazy: TowerConfig.rollover runs when the profile loads and on every request. There is no
-- scheduled or global reset.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local BattleConfig = require(ReplicatedStorage.BattleConfig)
local TowerConfig = require(ReplicatedStorage.Shared.TowerConfig)
local FestivalConfig = require(ReplicatedStorage.Shared.FestivalConfig)
local TowerRemotes = require(ReplicatedStorage.Shared.TowerRemotes)
local GearService = require(script.Parent.Gear.GearService)
local AnalyticsHook = require(script.Parent.Analytics.AnalyticsHook)
local HeraldHook = require(script.Parent.Herald.HeraldHook)
local FeatProgress = require(script.Parent.Feats.FeatProgress)
local LeaderboardScores = require(script.Parent.Leaderboards.LeaderboardScores)
local PlayerData = require(script.Parent.Persistence.PlayerData)

local SECTION_NAME = "tower"
-- Minimum seconds between any two remote calls from one player.
local ACTION_COOLDOWN = 0.5
local STAGE_NAME = "Tower of Ten Thousand Swords"

local Actions = TowerRemotes.Actions

local states: { [Player]: TowerConfig.SaveData } = {}
local lastAction: { [Player]: number } = {}
-- os.time() of the player's last attempt this session.
local lastAttempt: { [Player]: number } = {}
local fighting: { [Player]: boolean } = {}
local syncRemote: RemoteEvent

local function sync(player: Player, notice: TowerRemotes.Notice?)
	local save = states[player]
	if not save then
		return
	end
	local now = os.time()
	local attemptedAt = lastAttempt[player]
	local snapshot: TowerRemotes.Snapshot = {
		weekId = save.weekId,
		highestFloorThisWeek = save.highestFloorThisWeek,
		nextFloor = TowerConfig.nextFloor(save),
		sweepFloor = TowerConfig.sweepTarget(save),
		cooldownEndsAt = if attemptedAt then attemptedAt + TowerConfig.ATTEMPT_COOLDOWN_SECONDS else 0,
		resetsAt = TowerConfig.getResetTime(now),
		fighting = fighting[player] == true,
	}
	syncRemote:FireClient(player, snapshot, notice)
end

local function buildEnemies(floor: number, weekId: number): { BattleConfig.Unit }
	local enemies = BattleConfig.buildSquad(TowerConfig.weekEnemy(floor, weekId).templates, 1)
	for slot, unit in enemies do
		unit.side = "enemy"
		unit.uid = `e{slot}`
		unit.isBoss = false
	end
	return enemies
end

-- Fights the floor, under that week's trial, in the player's arena and yields until it ends. Nil when it could not be fought (the
-- arena service is missing, the player left, or another arena fight is queued).
local function fight(player: Player, floor: number, weekId: number): string?
	local bridge = ServerStorage:FindFirstChild("ArenaBattleBridge")
	local run = if bridge then bridge:FindFirstChild("RunStoryline") else nil
	if not (run and run:IsA("BindableFunction")) then
		warn("[Tower] ArenaBattleBridge.RunStoryline missing; floor not fought")
		return nil
	end
	local ok, outcome = pcall(function(): unknown
		return run:Invoke(player, floor, STAGE_NAME, buildEnemies(floor, weekId))
	end)
	if ok and (outcome == "victory" or outcome == "defeat" or outcome == "timeout") then
		return outcome :: string
	end
	return nil
end

local function invokeEconomy(player: Player, bridgeFunction: string, amount: number)
	if amount <= 0 then
		return
	end
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grant = if bridge then bridge:FindFirstChild(bridgeFunction) else nil
	if not (grant and grant:IsA("BindableFunction")) then
		warn(`[Tower] StoryEconomyBridge.{bridgeFunction} missing; reward skipped`)
		return
	end
	local ok, granted = pcall(function(): unknown
		return grant:Invoke(player, amount)
	end)
	if not ok or granted ~= true then
		warn(`[Tower] StoryEconomyBridge.{bridgeFunction} failed; reward skipped`)
	end
end

local function grantReward(player: Player, reward: TowerConfig.Reward)
	invokeEconomy(player, "GrantCoins", reward.coins)
	invokeEconomy(player, "GrantGems", reward.gems)
	if reward.spiritIron > 0 then
		GearService.grantSpiritIron(player, reward.spiritIron)
	end
	if reward.edicts > 0 then
		local summoning = ServerStorage:FindFirstChild("SummoningBridge")
		local grantEdicts = if summoning then summoning:FindFirstChild("GrantEdicts") else nil
		if grantEdicts and grantEdicts:IsA("BindableEvent") then
			grantEdicts:Fire(player, reward.edicts)
		else
			warn("[Tower] SummoningBridge.GrantEdicts missing; Edict reward skipped")
		end
	end
end

-- A floor reward as it pays right now: doubled in part during a Tower festival weekend.
local function festivalReward(reward: TowerConfig.Reward): TowerConfig.Reward
	return FestivalConfig.scale(os.time(), "tower", reward)
end

local function attempt(player: Player, save: TowerConfig.SaveData, requestedFloor: unknown)
	local now = os.time()
	TowerConfig.rollover(save, now)
	local previousAttempt = lastAttempt[player]
	local floor, refusal = TowerConfig.planAttempt(save, previousAttempt, now, requestedFloor)
	if not floor then
		local message = if refusal == "summit"
			then "You stand at the summit. The tower resets on Monday."
			else `Catch your breath: {TowerConfig.cooldownRemaining(previousAttempt, now)}s until the next attempt.`
		sync(player, { ok = false, message = message })
		return
	end

	local weekId = save.weekId
	lastAttempt[player] = now
	fighting[player] = true
	sync(player)
	local outcome = fight(player, floor, weekId)
	fighting[player] = nil
	if states[player] ~= save then
		return
	end

	if not outcome then
		-- Never fought: the attempt is not spent.
		lastAttempt[player] = previousAttempt
		sync(player, { ok = false, message = "The arena is busy. Try again in a moment." })
		return
	end
	-- The week may have turned during the fight; a win from last week's climb is not carried over.
	if TowerConfig.rollover(save, os.time()) or save.weekId ~= weekId or TowerConfig.nextFloor(save) ~= floor then
		sync(player, { ok = false, message = "A new week began. The climb starts again from Floor 1." })
		return
	end
	if outcome ~= "victory" then
		sync(player, { ok = false, message = `Floor {floor} holds. Grow stronger and try again.` })
		return
	end

	save.highestFloorThisWeek = floor
	LeaderboardScores.report(player, "tower", floor)
	FeatProgress.reach(player, "tower", floor)
	FeatProgress.add(player, "floor", 1)
	AnalyticsHook.record(player, "TowerFloor", floor)
	HeraldHook.announce(player, "Tower", floor)
	local reward = festivalReward(TowerConfig.floorReward(floor))
	grantReward(player, reward)
	sync(player, { ok = true, message = `Floor {floor} cleared: {TowerConfig.formatReward(reward)}.` })
end

-- 輕功 Swift Ascent: steps to TowerConfig.sweepTarget without a fight and pays every floor passed. The save
-- moves first, so a second request finds nothing left to take. Skipped floors are not fights: they add no
-- Weekly Task or Season progress and send no Herald news.
local function sweep(player: Player, save: TowerConfig.SaveData)
	TowerConfig.rollover(save, os.time())
	local above, target = TowerConfig.sweep(save)
	if not above or not target then
		sync(player, { ok = false, message = "No Swift Ascent to take. Climb from here." })
		return
	end
	LeaderboardScores.report(player, "tower", target)
	FeatProgress.reach(player, "tower", target)
	AnalyticsHook.record(player, "TowerSweep", target - above)
	local reward = festivalReward(TowerConfig.sweepReward(above, target))
	grantReward(player, reward)
	sync(player, { ok = true, message = `Swift Ascent to Floor {target}: {TowerConfig.formatReward(reward)}.` })
end

local handlers: { [string]: (Player, TowerConfig.SaveData, unknown) -> () } = {
	[Actions.Refresh] = function(player: Player, save: TowerConfig.SaveData)
		TowerConfig.rollover(save, os.time())
		sync(player)
	end,
	[Actions.Attempt] = attempt,
	[Actions.Sweep] = sweep,
}

local function onAction(player: Player, action: unknown, requestedFloor: unknown)
	local save = states[player]
	if not save or typeof(action) ~= "string" or fighting[player] then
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
	handler(player, save, requestedFloor)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local save = states[player]
	if save then
		profile.tower = TowerConfig.sanitize(save, os.time())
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
	local now = os.time()
	local save = TowerConfig.sanitize(profile.tower, now)
	TowerConfig.rollover(save, now)
	states[player] = save
	sync(player)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	lastAction[player] = nil
	lastAttempt[player] = nil
	fighting[player] = nil
end

local function createRemotes(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(TowerRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = TowerRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "TowerRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { TowerRemotes.ACTION, TowerRemotes.SYNC } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[TowerRemotes.ACTION].OnServerEvent:Connect(onAction)
	return remotes[TowerRemotes.SYNC]
end

syncRemote = createRemotes()
PlayerData.registerSection(SECTION_NAME, writeProfile)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
