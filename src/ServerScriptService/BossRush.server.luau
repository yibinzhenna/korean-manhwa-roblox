--!strict

-- 群雄戰 Boss Rush: the server side of the daily gauntlet (profile key `bossRush`).
--
-- The client can only ask to "attempt the next rung". The rung is always `cleared + 1`
-- (BossRushConfig.planAttempt), the boss is picked here from the day id and server-owned campaign
-- progress, at most once every BossRushConfig.ATTEMPT_COOLDOWN_SECONDS on this
-- server's clock, and never while another rush fight runs. The fight itself is the arena's:
-- ServerStorage.ArenaBattleBridge.RunStoryline (AutoBattleService), the same entry point Storyline stages
-- use. Rewards are the rung's (BossRushConfig.getRung) and are granted here only, through the existing
-- currency services.
--
-- Daily reset is lazy: BossRushConfig.rollover runs when the profile loads and on every request. There is
-- no scheduled or global reset.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local BattleConfig = require(ReplicatedStorage.BattleConfig)
local BossRushConfig = require(ReplicatedStorage.Shared.BossRushConfig)
local FestivalConfig = require(ReplicatedStorage.Shared.FestivalConfig)
local BossRushRemotes = require(ReplicatedStorage.Shared.BossRushRemotes)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)
local AnalyticsHook = require(script.Parent.Analytics.AnalyticsHook)
local FeatProgress = require(script.Parent.Feats.FeatProgress)
local GearService = require(script.Parent.Gear.GearService)
local PlayerData = require(script.Parent.Persistence.PlayerData)

local SECTION_NAME = "bossRush"
local STAGE_ATTRIBUTE = StorylineConfig.STAGE_ATTRIBUTE
-- Minimum seconds between any two remote calls from one player.
local ACTION_COOLDOWN = 0.5
local STAGE_NAME = "Boss Rush"

local Actions = BossRushRemotes.Actions

local states: { [Player]: BossRushConfig.SaveData } = {}
local lastAction: { [Player]: number } = {}
-- os.time() of the player's last attempt this session.
local lastAttempt: { [Player]: number } = {}
local fighting: { [Player]: boolean } = {}
local progressConnections: { [Player]: RBXScriptConnection } = {}
local syncRemote: RemoteEvent

local function rotationHighest(player: Player): number
	return BossRushConfig.rotationHighest(
		player:GetAttribute(STAGE_ATTRIBUTE),
		player:GetAttribute(TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE)
	)
end

local function sync(player: Player, notice: BossRushRemotes.Notice?)
	local save = states[player]
	if not save then
		return
	end
	local now = os.time()
	local attemptedAt = lastAttempt[player]
	local snapshot: BossRushRemotes.Snapshot = {
		dayId = save.dayId,
		cleared = save.cleared,
		highestStage = rotationHighest(player),
		cooldownEndsAt = if attemptedAt then attemptedAt + BossRushConfig.ATTEMPT_COOLDOWN_SECONDS else 0,
		resetsAt = BossRushConfig.getResetTime(now),
		fighting = fighting[player] == true,
	}
	syncRemote:FireClient(player, snapshot, notice)
end

local function buildEnemies(rung: BossRushConfig.Rung): { BattleConfig.Unit }
	local enemies = BattleConfig.buildSquad(rung.templates, 1)
	for slot, unit in enemies do
		unit.side = "enemy"
		unit.uid = `e{slot}`
		-- The boss's technique comes from Shared/Techniques.ByBoss, by its id.
		unit.isBoss = slot == 1
	end
	return enemies
end

-- Fights the rung in the player's arena and yields until it ends. Nil when it could not be fought (the
-- arena service is missing, the player left, or another arena fight is queued).
local function fight(player: Player, rung: BossRushConfig.Rung): string?
	local bridge = ServerStorage:FindFirstChild("ArenaBattleBridge")
	local run = if bridge then bridge:FindFirstChild("RunStoryline") else nil
	if not (run and run:IsA("BindableFunction")) then
		warn("[BossRush] ArenaBattleBridge.RunStoryline missing; rung not fought")
		return nil
	end
	local ok, outcome = pcall(function(): unknown
		return run:Invoke(player, rung.stage, STAGE_NAME, buildEnemies(rung))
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
		warn(`[BossRush] StoryEconomyBridge.{bridgeFunction} missing; reward skipped`)
		return
	end
	local ok, granted = pcall(function(): unknown
		return grant:Invoke(player, amount)
	end)
	if not ok or granted ~= true then
		warn(`[BossRush] StoryEconomyBridge.{bridgeFunction} failed; reward skipped`)
	end
end

local function grantReward(player: Player, reward: BossRushConfig.Reward)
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
			warn("[BossRush] SummoningBridge.GrantEdicts missing; Edict reward skipped")
		end
	end
end

local function attempt(player: Player, save: BossRushConfig.SaveData)
	local now = os.time()
	BossRushConfig.rollover(save, now)
	local previousAttempt = lastAttempt[player]
	local highest = rotationHighest(player)
	local index, refusal = BossRushConfig.planAttempt(save, highest, previousAttempt, now)
	if not index then
		local message = if refusal == "locked"
			then BossRushConfig.UNLOCK_HINT
			elseif refusal == "done" then "Today's rush is won. New bosses arrive at midnight UTC."
			else `Catch your breath: {BossRushConfig.cooldownRemaining(previousAttempt, now)}s until the next attempt.`
		sync(player, { ok = false, message = message })
		return
	end

	-- The boss, its strength and its reward are fixed here, before the fight.
	local rung = BossRushConfig.getRung(save.dayId, index, highest)
	local dayId = save.dayId
	lastAttempt[player] = now
	fighting[player] = true
	sync(player)
	local outcome = fight(player, rung)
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
	-- The day may have turned during the fight; a win from yesterday's rush is not carried over.
	if BossRushConfig.rollover(save, os.time()) or save.dayId ~= dayId or BossRushConfig.nextRung(save) ~= index then
		sync(player, { ok = false, message = "A new day began. The rush starts again with new bosses." })
		return
	end
	if outcome ~= "victory" then
		sync(player, { ok = false, message = `{rung.bossName} holds. Grow stronger and try again.` })
		return
	end

	save.cleared = index
	FeatProgress.add(player, "rush", 1)
	AnalyticsHook.record(player, "BossRushWin", index)
	local reward = FestivalConfig.scale(os.time(), "rush", rung.reward)
	grantReward(player, reward)
	sync(player, { ok = true, message = `{rung.bossName} falls: {BossRushConfig.formatReward(reward)}.` })
end

local handlers: { [string]: (Player, BossRushConfig.SaveData) -> () } = {
	[Actions.Refresh] = function(player: Player, save: BossRushConfig.SaveData)
		BossRushConfig.rollover(save, os.time())
		sync(player)
	end,
	[Actions.Attempt] = attempt,
}

local function onAction(player: Player, action: unknown)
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
	handler(player, save)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local save = states[player]
	if save then
		profile.bossRush = BossRushConfig.sanitize(save, os.time())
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
	local save = BossRushConfig.sanitize(profile.bossRush, now)
	BossRushConfig.rollover(save, now)
	states[player] = save
	local previousRotation = rotationHighest(player)
	progressConnections[player] = player
		:GetAttributeChangedSignal(TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE)
		:Connect(function()
			local rotation = rotationHighest(player)
			if rotation ~= previousRotation then
				previousRotation = rotation
				BossRushConfig.rollover(save, os.time())
				sync(player)
			end
		end)
	sync(player)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SECTION_NAME)
	local progressConnection = progressConnections[player]
	if progressConnection then
		progressConnection:Disconnect()
		progressConnections[player] = nil
	end
	states[player] = nil
	lastAction[player] = nil
	lastAttempt[player] = nil
	fighting[player] = nil
end

local function createRemotes(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(BossRushRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = BossRushRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "BossRushRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { BossRushRemotes.ACTION, BossRushRemotes.SYNC } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[BossRushRemotes.ACTION].OnServerEvent:Connect(onAction)
	return remotes[BossRushRemotes.SYNC]
end

syncRemote = createRemotes()
PlayerData.registerSection(SECTION_NAME, writeProfile)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
