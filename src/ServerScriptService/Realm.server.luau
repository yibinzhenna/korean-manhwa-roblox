--!strict

-- 秘境 Secret Realm: the server side of the relic run (profile key `secretRealm`).
--
-- The client can only ask to "attempt the next floor" or to "take relic 1, 2 or 3 of the waiting offer".
-- The floor is always `cleared + 1` (RealmConfig.planAttempt), its squad is picked here from the player's
-- server-owned StorylineHighestStage attribute, at most once every RealmConfig.ATTEMPT_COOLDOWN_SECONDS on
-- this server's clock, never while another realm fight runs and never while a relic is waiting to be
-- picked. The offer is RealmConfig.offers(period, floor, UserId): rejoining cannot reroll it. The fight is
-- the arena's: ServerStorage.ArenaBattleBridge.RunStoryline (AutoBattleService), the entry point Storyline
-- stages use, with the relics held passed as the allies' stat boost. Rewards are the floor's
-- (RealmConfig.getFloor) and are granted here only, through the existing currency services.
--
-- The reset is lazy: RealmConfig.rollover runs when the profile loads and on every request. There is no
-- scheduled or global reset.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local BattleConfig = require(ReplicatedStorage.BattleConfig)
local RealmConfig = require(ReplicatedStorage.Shared.RealmConfig)
local RealmRemotes = require(ReplicatedStorage.Shared.RealmRemotes)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local AnalyticsHook = require(script.Parent.Analytics.AnalyticsHook)
local FeatProgress = require(script.Parent.Feats.FeatProgress)
local GearService = require(script.Parent.Gear.GearService)
local PlayerData = require(script.Parent.Persistence.PlayerData)

local SECTION_NAME = "secretRealm"
local STAGE_ATTRIBUTE = StorylineConfig.STAGE_ATTRIBUTE
-- Minimum seconds between any two remote calls from one player.
local ACTION_COOLDOWN = 0.5
local STAGE_NAME = "Secret Realm"

local Actions = RealmRemotes.Actions

local states: { [Player]: RealmConfig.SaveData } = {}
local lastAction: { [Player]: number } = {}
-- os.time() of the player's last attempt this session.
local lastAttempt: { [Player]: number } = {}
local fighting: { [Player]: boolean } = {}
local syncRemote: RemoteEvent

local function highestStage(player: Player): number
	return RealmConfig.readHighest(player:GetAttribute(STAGE_ATTRIBUTE))
end

local function sync(player: Player, notice: RealmRemotes.Notice?)
	local save = states[player]
	if not save then
		return
	end
	local now = os.time()
	local attemptedAt = lastAttempt[player]
	local snapshot: RealmRemotes.Snapshot = {
		periodId = save.periodId,
		cleared = save.cleared,
		relics = table.clone(save.relics),
		highestStage = highestStage(player),
		cooldownEndsAt = if attemptedAt then attemptedAt + RealmConfig.ATTEMPT_COOLDOWN_SECONDS else 0,
		resetsAt = RealmConfig.getResetTime(now),
		fighting = fighting[player] == true,
	}
	syncRemote:FireClient(player, snapshot, notice)
end

local function buildEnemies(floor: RealmConfig.Floor): { BattleConfig.Unit }
	local enemies = BattleConfig.buildSquad(floor.templates, 1)
	for slot, unit in enemies do
		unit.side = "enemy"
		unit.uid = `e{slot}`
		-- The boss's technique comes from Shared/Techniques.ByBoss, by its id.
		unit.isBoss = slot == 1
	end
	return enemies
end

-- Fights the floor in the player's arena, the team strengthened by `relics`, and yields until it ends. Nil
-- when it could not be fought (the arena service is missing, the player left, or another arena fight is
-- queued).
local function fight(player: Player, floor: RealmConfig.Floor, relics: { string }): string?
	local bridge = ServerStorage:FindFirstChild("ArenaBattleBridge")
	local run = if bridge then bridge:FindFirstChild("RunStoryline") else nil
	if not (run and run:IsA("BindableFunction")) then
		warn("[Realm] ArenaBattleBridge.RunStoryline missing; floor not fought")
		return nil
	end
	local ok, outcome = pcall(function(): unknown
		return run:Invoke(player, floor.stage, STAGE_NAME, buildEnemies(floor), RealmConfig.boost(relics))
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
		warn(`[Realm] StoryEconomyBridge.{bridgeFunction} missing; reward skipped`)
		return
	end
	local ok, granted = pcall(function(): unknown
		return grant:Invoke(player, amount)
	end)
	if not ok or granted ~= true then
		warn(`[Realm] StoryEconomyBridge.{bridgeFunction} failed; reward skipped`)
	end
end

local function grantReward(player: Player, reward: RealmConfig.Reward)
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
			warn("[Realm] SummoningBridge.GrantEdicts missing; Edict reward skipped")
		end
	end
end

local function attempt(player: Player, save: RealmConfig.SaveData)
	local now = os.time()
	RealmConfig.rollover(save, now)
	local previousAttempt = lastAttempt[player]
	local highest = highestStage(player)
	local index, refusal = RealmConfig.planAttempt(save, highest, previousAttempt, now)
	if not index then
		local message = if refusal == "locked"
			then `Clear story stage {RealmConfig.UNLOCK_STAGE} to open the Secret Realm.`
			elseif refusal == "done" then "The realm is conquered. It opens again at the next reset."
			elseif refusal == "choose" then "Pick a relic before you go deeper."
			else `Catch your breath: {RealmConfig.cooldownRemaining(previousAttempt, now)}s until the next attempt.`
		sync(player, { ok = false, message = message })
		return
	end

	-- The guardian, its strength and its reward are fixed here, before the fight.
	local floor = RealmConfig.getFloor(index, highest)
	local periodId = save.periodId
	lastAttempt[player] = now
	fighting[player] = true
	sync(player)
	local outcome = fight(player, floor, save.relics)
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
	-- The period may have turned during the fight; a win from the old realm is not carried over.
	if RealmConfig.rollover(save, os.time()) or save.periodId ~= periodId or RealmConfig.nextFloor(save) ~= index then
		sync(player, { ok = false, message = "The realm has shifted. A new run begins." })
		return
	end
	if outcome ~= "victory" then
		sync(player, { ok = false, message = `{floor.bossName} holds floor {index}. Grow stronger and try again.` })
		return
	end

	save.cleared = index
	AnalyticsHook.record(player, "RealmFloor", index)
	FeatProgress.add(player, "realm", 1)
	grantReward(player, floor.reward)
	local after = if RealmConfig.pendingChoice(save) then " Pick a relic." else ""
	sync(player, {
		ok = true,
		message = `Floor {index} cleared: {RealmConfig.formatReward(floor.reward)}.{after}`,
	})
end

local function choose(player: Player, save: RealmConfig.SaveData, index: unknown)
	RealmConfig.rollover(save, os.time())
	local relic = RealmConfig.choose(save, index, player.UserId)
	if not relic then
		sync(player, { ok = false, message = "No relic is waiting to be picked." })
		return
	end
	sync(player, { ok = true, message = `{relic.name}: {RealmConfig.describeRelic(relic)} for this run.` })
end

local handlers: { [string]: (Player, RealmConfig.SaveData, unknown) -> () } = {
	[Actions.Refresh] = function(player: Player, save: RealmConfig.SaveData)
		RealmConfig.rollover(save, os.time())
		sync(player)
	end,
	[Actions.Attempt] = attempt,
	[Actions.Choose] = choose,
}

local function onAction(player: Player, action: unknown, index: unknown)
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
	handler(player, save, index)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local save = states[player]
	if save then
		profile.secretRealm = RealmConfig.sanitize(save, os.time())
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
	local save = RealmConfig.sanitize(profile.secretRealm, now)
	RealmConfig.rollover(save, now)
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
	local folder = ReplicatedStorage:FindFirstChild(RealmRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = RealmRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "RealmRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { RealmRemotes.ACTION, RealmRemotes.SYNC } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[RealmRemotes.ACTION].OnServerEvent:Connect(onAction)
	return remotes[RealmRemotes.SYNC]
end

syncRemote = createRemotes()
PlayerData.registerSection(SECTION_NAME, writeProfile)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
