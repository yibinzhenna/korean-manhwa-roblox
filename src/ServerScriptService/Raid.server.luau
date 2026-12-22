--!strict

-- 伏魔 Demon Raid: the server side of the weekly damage race (profile key `raid`).
--
-- The client can only ask to "attempt". The boss is picked here from the player's server-owned
-- campaign progress (RaidConfig.rotationHighest), at most RaidConfig.ATTEMPTS_PER_DAY times a day and
-- once every RaidConfig.ATTEMPT_COOLDOWN_SECONDS on this server's clock, and never while another raid fight
-- runs. The fight itself is the arena's: ServerStorage.ArenaBattleBridge.RunStoryline (AutoBattleService),
-- the same entry point Storyline stages use, which also returns the damage the boss took. That damage is
-- added to the weekly total here and reported to the "raid" Rankings board; the reward (RaidConfig.getBoss)
-- is granted here only, through the existing currency services.
--
-- Resets are lazy: RaidConfig.rollover runs when the profile loads and on every request. There is no
-- scheduled or global reset.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local BattleConfig = require(ReplicatedStorage.BattleConfig)
local RaidConfig = require(ReplicatedStorage.Shared.RaidConfig)
local RaidRemotes = require(ReplicatedStorage.Shared.RaidRemotes)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)
local TowerConfig = require(ReplicatedStorage.Shared.TowerConfig)
local AnalyticsHook = require(script.Parent.Analytics.AnalyticsHook)
local FeatProgress = require(script.Parent.Feats.FeatProgress)
local LeaderboardScores = require(script.Parent.Leaderboards.LeaderboardScores)
local GearService = require(script.Parent.Gear.GearService)
local PlayerData = require(script.Parent.Persistence.PlayerData)
local RaidWorld = require(script.Parent.RaidWorld)

local SECTION_NAME = "raid"
local STAGE_ATTRIBUTE = StorylineConfig.STAGE_ATTRIBUTE
-- Minimum seconds between any two remote calls from one player.
local ACTION_COOLDOWN = 0.5
local STAGE_NAME = "Demon Raid"

local Actions = RaidRemotes.Actions

local states: { [Player]: RaidConfig.SaveData } = {}
local lastAction: { [Player]: number } = {}
-- os.time() of the player's last attempt this session.
local lastAttempt: { [Player]: number } = {}
local fighting: { [Player]: boolean } = {}
local progressConnections: { [Player]: RBXScriptConnection } = {}
local syncRemote: RemoteEvent

local function rotationHighest(player: Player): number
	return RaidConfig.rotationHighest(
		player:GetAttribute(STAGE_ATTRIBUTE),
		player:GetAttribute(TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE)
	)
end

local function sync(player: Player, notice: RaidRemotes.Notice?)
	local save = states[player]
	if not save then
		return
	end
	local now = os.time()
	local attemptedAt = lastAttempt[player]
	local snapshot: RaidRemotes.Snapshot = {
		damage = save.damage,
		best = save.best,
		used = save.used,
		highestStage = rotationHighest(player),
		cooldownEndsAt = if attemptedAt then attemptedAt + RaidConfig.ATTEMPT_COOLDOWN_SECONDS else 0,
		resetsAt = RaidConfig.getResetTime(now),
		weekResetsAt = TowerConfig.getResetTime(now),
		fights = save.fights,
		claimed = save.claimed,
		worldTotal = RaidWorld.total(now),
		fighting = fighting[player] == true,
	}
	syncRemote:FireClient(player, snapshot, notice)
end

local function buildEnemies(boss: RaidConfig.Boss): { BattleConfig.Unit }
	local enemies = BattleConfig.buildSquad(boss.templates, 1)
	for slot, unit in enemies do
		unit.side = "enemy"
		unit.uid = `e{slot}`
		-- The boss's technique comes from Shared/Techniques.ByBoss, by its id.
		unit.isBoss = slot == 1
	end
	return enemies
end

-- Fights the boss in the player's arena and yields until it ends. Returns the outcome and the damage the
-- boss took; nil when it could not be fought (the arena service is missing, the player left, or another
-- arena fight is queued).
local function fight(player: Player, boss: RaidConfig.Boss): (string?, unknown)
	local bridge = ServerStorage:FindFirstChild("ArenaBattleBridge")
	local run = if bridge then bridge:FindFirstChild("RunStoryline") else nil
	if not (run and run:IsA("BindableFunction")) then
		warn("[Raid] ArenaBattleBridge.RunStoryline missing; raid not fought")
		return nil
	end
	local ok, outcome, _, dealt = pcall(function(): (unknown, unknown, unknown)
		return run:Invoke(player, boss.stage, STAGE_NAME, buildEnemies(boss))
	end)
	if ok and (outcome == "victory" or outcome == "defeat" or outcome == "timeout") then
		return outcome :: string, dealt
	end
	return nil, nil
end

local function invokeEconomy(player: Player, bridgeFunction: string, amount: number): boolean
	if amount <= 0 then
		return false
	end
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grant = if bridge then bridge:FindFirstChild(bridgeFunction) else nil
	if not (grant and grant:IsA("BindableFunction")) then
		warn(`[Raid] StoryEconomyBridge.{bridgeFunction} missing; reward skipped`)
		return false
	end
	local ok, granted = pcall(function(): unknown
		return grant:Invoke(player, amount)
	end)
	if not ok or granted ~= true then
		warn(`[Raid] StoryEconomyBridge.{bridgeFunction} failed; reward skipped`)
		return false
	end
	return true
end

local function grantReward(player: Player, reward: RaidConfig.Reward)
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
			warn("[Raid] SummoningBridge.GrantEdicts missing; Edict reward skipped")
		end
	end
end

local function attempt(player: Player, save: RaidConfig.SaveData, expectedWeek: unknown)
	local now = os.time()
	local week = TowerConfig.getWeekId(now)
	RaidConfig.rollover(save, now)
	-- A client can only confirm the displayed week. The server still chooses the encounter.
	if expectedWeek ~= nil and expectedWeek ~= week then
		sync(player, { ok = false, message = "The raid rotation has changed. Review the current boss and try again." })
		return
	end
	local previousAttempt = lastAttempt[player]
	local highest = rotationHighest(player)
	local refusal = RaidConfig.planAttempt(save, highest, previousAttempt, now)
	if refusal then
		local message = if refusal == "locked"
			then RaidConfig.UNLOCK_HINT
			elseif refusal == "done" then "No raids left today. They return at midnight UTC."
			else `Catch your breath: {RaidConfig.cooldownRemaining(previousAttempt, now)}s until the next raid.`
		sync(player, { ok = false, message = message })
		return
	end

	-- The boss and what the fight pays are fixed here, before the fight.
	local boss = RaidConfig.getBoss(highest, week)
	lastAttempt[player] = now
	fighting[player] = true
	sync(player)
	local outcome, dealt = fight(player, boss)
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
	-- A fight that ran past midnight counts for the day and week it ended in.
	RaidConfig.rollover(save, os.time())
	local damage = RaidConfig.readDamage(dealt, boss)
	RaidConfig.record(save, damage)
	RaidWorld.add(os.time())
	LeaderboardScores.report(player, RaidConfig.BOARD_ID, RaidConfig.boardScore(save.damage))
	FeatProgress.add(player, "raid", 1)
	AnalyticsHook.record(player, "RaidFight", save.used)
	grantReward(player, boss.reward)
	sync(player, {
		ok = true,
		message = `{RaidConfig.formatDamage(damage)} damage: {RaidConfig.formatReward(boss.reward)}.`,
	})
end

-- 群英 Joint Subjugation: pays every goal the week's shared count has reached and this player has not
-- claimed. The count is the server's (RaidWorld); the goals are marked claimed only once the Gems are paid.
local function claim(player: Player, save: RaidConfig.SaveData)
	local now = os.time()
	RaidConfig.rollover(save, now)
	local gems, claimed = RaidConfig.worldClaim(save, RaidWorld.total(now))
	if gems <= 0 then
		local message = if save.fights <= 0
			then "Fight a raid this week to share in the joint rewards."
			else "No joint reward to claim yet."
		sync(player, { ok = false, message = message })
		return
	end
	if not invokeEconomy(player, "GrantGems", gems) then
		sync(player, { ok = false, message = "The reward could not be paid. Try again in a moment." })
		return
	end
	save.claimed = claimed
	AnalyticsHook.record(player, "RaidJointClaim", gems)
	sync(player, { ok = true, message = `Joint Subjugation: {gems} Gems.` })
end

local handlers: { [string]: (Player, RaidConfig.SaveData, unknown) -> () } = {
	[Actions.Refresh] = function(player: Player, save: RaidConfig.SaveData)
		RaidConfig.rollover(save, os.time())
		sync(player)
	end,
	[Actions.Attempt] = attempt,
	[Actions.Claim] = claim,
}

local function onAction(player: Player, action: unknown, expectedWeek: unknown)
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
	handler(player, save, expectedWeek)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local save = states[player]
	if save then
		profile.raid = RaidConfig.sanitize(save, os.time())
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
	local save = RaidConfig.sanitize(profile.raid, now)
	RaidConfig.rollover(save, now)
	states[player] = save
	local previousRotation = rotationHighest(player)
	progressConnections[player] = player
		:GetAttributeChangedSignal(TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE)
		:Connect(function()
			local rotation = rotationHighest(player)
			if states[player] == save and rotation ~= previousRotation then
				previousRotation = rotation
				RaidConfig.rollover(save, os.time())
				sync(player)
			end
		end)
	sync(player)
end

local function onPlayerRemoving(player: Player)
	local progressConnection = progressConnections[player]
	if progressConnection then
		progressConnection:Disconnect()
		progressConnections[player] = nil
	end
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	lastAction[player] = nil
	lastAttempt[player] = nil
	fighting[player] = nil
end

local function createRemotes(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(RaidRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = RaidRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "RaidRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { RaidRemotes.ACTION, RaidRemotes.SYNC } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[RaidRemotes.ACTION].OnServerEvent:Connect(onAction)
	return remotes[RaidRemotes.SYNC]
end

syncRemote = createRemotes()
RaidWorld.start()
PlayerData.registerSection(SECTION_NAME, writeProfile)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
