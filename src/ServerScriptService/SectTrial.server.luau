--!strict

-- 門派試煉 Sect Trials: the server side of the four sect climbs (profile key `sectTrials`).
--
-- The client can only ask to "attempt trial X". The floor is always that trial's `cleared + 1`
-- (SectTrialConfig.planAttempt), only while the player's server-owned StorylineHighestStage attribute has
-- reached UNLOCK_STAGE, at most DAILY_WINS wins per trial per UTC day, at most once every
-- ATTEMPT_COOLDOWN_SECONDS on this server's clock and never while another trial fight runs. The fight is
-- the arena's: ServerStorage.ArenaBattleBridge.RunStoryline (AutoBattleService), the entry point Storyline
-- stages use, with SectTrialConfig.boost(trial) passed as the allies' stat boost: heroes of another sect
-- fight weakened. Rewards are the floor's (SectTrialConfig.getFloor) and are granted here only, through the
-- existing currency services.
--
-- The daily reset is lazy: SectTrialConfig.rollover runs when the profile loads and on every request.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local BattleConfig = require(ReplicatedStorage.BattleConfig)
local SectTrialConfig = require(ReplicatedStorage.Shared.SectTrialConfig)
local SectTrialRemotes = require(ReplicatedStorage.Shared.SectTrialRemotes)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local AnalyticsHook = require(script.Parent.Analytics.AnalyticsHook)
local GearService = require(script.Parent.Gear.GearService)
local PlayerData = require(script.Parent.Persistence.PlayerData)

local SECTION_NAME = "sectTrials"
local STAGE_ATTRIBUTE = StorylineConfig.STAGE_ATTRIBUTE
-- Minimum seconds between any two remote calls from one player.
local ACTION_COOLDOWN = 0.5

local Actions = SectTrialRemotes.Actions

local states: { [Player]: SectTrialConfig.SaveData } = {}
local lastAction: { [Player]: number } = {}
-- os.time() of the player's last attempt this session.
local lastAttempt: { [Player]: number } = {}
local fighting: { [Player]: boolean } = {}
local syncRemote: RemoteEvent

local function highestStage(player: Player): number
	return SectTrialConfig.readHighest(player:GetAttribute(STAGE_ATTRIBUTE))
end

local function sync(player: Player, notice: SectTrialRemotes.Notice?)
	local save = states[player]
	if not save then
		return
	end
	local now = os.time()
	local attemptedAt = lastAttempt[player]
	local snapshot: SectTrialRemotes.Snapshot = {
		cleared = table.clone(save.cleared),
		dayId = save.dayId,
		wins = table.clone(save.wins),
		highestStage = highestStage(player),
		cooldownEndsAt = if attemptedAt then attemptedAt + SectTrialConfig.ATTEMPT_COOLDOWN_SECONDS else 0,
		resetsAt = SectTrialConfig.getResetTime(now),
		fighting = fighting[player] == true,
	}
	syncRemote:FireClient(player, snapshot, notice)
end

local function buildEnemies(floor: SectTrialConfig.Floor): { BattleConfig.Unit }
	local enemies = BattleConfig.buildSquad(floor.templates, 1)
	for slot, unit in enemies do
		unit.side = "enemy"
		unit.uid = `e{slot}`
		unit.isBoss = false
	end
	return enemies
end

-- Fights the floor in the player's arena under the trial's rule and yields until it ends. Nil when it could
-- not be fought (the arena service is missing, the player left, or another arena fight is queued).
local function fight(player: Player, trial: SectTrialConfig.Trial, floor: SectTrialConfig.Floor): string?
	local bridge = ServerStorage:FindFirstChild("ArenaBattleBridge")
	local run = if bridge then bridge:FindFirstChild("RunStoryline") else nil
	if not (run and run:IsA("BindableFunction")) then
		warn("[SectTrial] ArenaBattleBridge.RunStoryline missing; floor not fought")
		return nil
	end
	local ok, outcome = pcall(function(): unknown
		return run:Invoke(player, floor.floor, `{trial.name} Trial`, buildEnemies(floor), SectTrialConfig.boost(trial))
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
		warn(`[SectTrial] StoryEconomyBridge.{bridgeFunction} missing; reward skipped`)
		return
	end
	local ok, granted = pcall(function(): unknown
		return grant:Invoke(player, amount)
	end)
	if not ok or granted ~= true then
		warn(`[SectTrial] StoryEconomyBridge.{bridgeFunction} failed; reward skipped`)
	end
end

local function grantReward(player: Player, reward: SectTrialConfig.Reward)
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
			warn("[SectTrial] SummoningBridge.GrantEdicts missing; Edict reward skipped")
		end
	end
end

local function attempt(player: Player, save: SectTrialConfig.SaveData, trialId: unknown)
	local now = os.time()
	SectTrialConfig.rollover(save, now)
	local previousAttempt = lastAttempt[player]
	local index, refusal = SectTrialConfig.planAttempt(save, trialId, highestStage(player), previousAttempt, now)
	local trial = SectTrialConfig.getTrial(trialId)
	if not index or not trial then
		local message = if refusal == "locked"
			then `Clear story stage {SectTrialConfig.UNLOCK_STAGE} to open the Sect Trials.`
			elseif refusal == "done" then "This trial is conquered."
			elseif refusal == "spent" then "This trial is done for today. It opens again at midnight UTC."
			elseif refusal == "cooldown" then `Catch your breath: {SectTrialConfig.cooldownRemaining(
				previousAttempt,
				now
			)}s until the next attempt.`
			else "No such trial."
		sync(player, { ok = false, message = message })
		return
	end

	-- The squad and the reward are fixed here, before the fight.
	local floor = SectTrialConfig.getFloor(index)
	lastAttempt[player] = now
	fighting[player] = true
	sync(player)
	local outcome = fight(player, trial, floor)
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
	if outcome ~= "victory" then
		sync(player, {
			ok = false,
			message = `The {trial.name} trial holds at floor {index}. Field more {trial.name} heroes and try again.`,
		})
		return
	end
	-- A win that ends after midnight counts for the new day.
	SectTrialConfig.rollover(save, os.time())
	if not SectTrialConfig.recordWin(save, trial.id, index) then
		sync(player)
		return
	end
	AnalyticsHook.record(player, "SectTrialFloor", index)
	grantReward(player, floor.reward)
	sync(player, {
		ok = true,
		message = `{trial.name} floor {index} cleared: {SectTrialConfig.formatReward(floor.reward)}.`,
	})
end

local handlers: { [string]: (Player, SectTrialConfig.SaveData, unknown) -> () } = {
	[Actions.Refresh] = function(player: Player, save: SectTrialConfig.SaveData)
		SectTrialConfig.rollover(save, os.time())
		sync(player)
	end,
	[Actions.Attempt] = attempt,
}

local function onAction(player: Player, action: unknown, trialId: unknown)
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
	handler(player, save, trialId)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local save = states[player]
	if save then
		profile.sectTrials = SectTrialConfig.sanitize(save, os.time())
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
	local save = SectTrialConfig.sanitize(profile.sectTrials, now)
	SectTrialConfig.rollover(save, now)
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
	local folder = ReplicatedStorage:FindFirstChild(SectTrialRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = SectTrialRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "SectTrialRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { SectTrialRemotes.ACTION, SectTrialRemotes.SYNC } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[SectTrialRemotes.ACTION].OnServerEvent:Connect(onAction)
	return remotes[SectTrialRemotes.SYNC]
end

syncRemote = createRemotes()
PlayerData.registerSection(SECTION_NAME, writeProfile)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
