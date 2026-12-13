--!strict

-- Server-authoritative Story Stage progress and idle spoils (see StageConfig / StageRemotes).
--
-- Wiring:
--   AutoBattleService seeds its squad from `StageService.waitForProgress(player)` on join, reports every change
--   with `StageService.recordProgress(player, highestCleared, level, xp)`, and registers
--   `StageService.bindBattle({ grantXp = ... })` so collected Hero XP levels the live squad.
--   Sect Rebirth calls `StageService.resetForRebirth(player)`; idle spoils accrue at the RebirthBonus multiplier.
--   Collected Coins go through ServerStorage.StoryEconomyBridge.GrantCoins; Spirit Iron caches pay out as
--   idle-wave drops through `GearService.grantIdleCaches`.
-- Saved as the profile key `stages`.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")

local EconomyConfig = require(ReplicatedStorage.EconomyConfig)
local StageConfig = require(ReplicatedStorage.StageConfig)
local StageRemotes = require(ReplicatedStorage.StageRemotes)

local AnalyticsHook = require(script.Parent.Parent.Analytics.AnalyticsHook)
local BountyProgress = require(script.Parent.Parent.Bounties.BountyProgress)
local GearService = require(script.Parent.Parent.Gear.GearService)
local PlayerData = require(script.Parent.Parent.Persistence.PlayerData)
local RebirthBonus = require(script.Parent.Parent.Rebirth.RebirthBonus)

type SaveData = StageConfig.SaveData

export type Progress = {
	highestCleared: number,
	level: number,
	xp: number,
}

export type BattleHooks = {
	-- Adds squad XP to the live battle state; returns false when the squad is not loaded yet.
	grantXp: (player: Player, amount: number) -> (boolean, number?),
	-- Resets the live squad to stage 1 / level 1; returns false while a story battle runs or before load.
	resetProgress: (player: Player, startCleared: number) -> boolean,
}

local SECTION_NAME = "stages"
local ACTION_COOLDOWN = 0.5
local PROGRESS_WAIT_SECONDS = 60
-- Studio-only playtest aid shared with PlayerData: pretend the idle mark is this many seconds old on join.
local STUDIO_OFFLINE_ATTRIBUTE = "StudioSimulateOfflineSeconds"
local Actions = StageRemotes.Actions

local StageService = {}

local states: { [Player]: SaveData } = {}
local lastAction: { [Player]: number } = {}
local collecting: { [Player]: boolean } = {}
local syncRemote: RemoteEvent
local battleHooks: BattleHooks? = nil
local clearedListeners: { (player: Player, highestCleared: number) -> () } = {}
local started = false

function StageService.bindBattle(hooks: BattleHooks)
	battleHooks = hooks
end

-- Server-only. `listener(player, highestCleared)` runs whenever a new stage record is saved, before any
-- later reset (e.g. Sect Rebirth) can clear it.
function StageService.onCleared(listener: (player: Player, highestCleared: number) -> ())
	table.insert(clearedListeners, listener)
end

local function buildSnapshot(player: Player, save: SaveData): StageRemotes.Snapshot
	local multiplier = RebirthBonus.getSpoils(player)
	local extraCap = RebirthBonus.getEffect(player, "offlineCap")
	return {
		stage = StageConfig.farmStage(save.highestCleared),
		highestCleared = save.highestCleared,
		pot = StageConfig.computePot(save, os.time(), multiplier, extraCap),
		capSeconds = StageConfig.capSeconds(extraCap),
		minCollectSeconds = StageConfig.MIN_COLLECT_SECONDS,
		multiplier = multiplier,
		swiftReady = StageConfig.swiftReady(save, os.time()),
	}
end

local function sync(player: Player, notice: StageRemotes.Notice?, summary: StageRemotes.Summary?)
	local save = states[player]
	if save then
		syncRemote:FireClient(player, buildSnapshot(player, save), notice, summary)
	end
end

local function reply(player: Player, ok: boolean, text: string)
	sync(player, { ok = ok, text = text })
end

-- Yields until the player's saved progress is loaded. nil = the player left (or loading never finished).
function StageService.waitForProgress(player: Player): Progress?
	local deadline = os.clock() + PROGRESS_WAIT_SECONDS
	while player.Parent == Players and os.clock() < deadline do
		local save = states[player]
		if save then
			return { highestCleared = save.highestCleared, level = save.squadLevel, xp = save.squadXp }
		end
		task.wait(0.1)
	end
	return nil
end

-- Non-yielding read of the saved progress; nil until loaded.
function StageService.getProgress(player: Player): Progress?
	local save = states[player]
	if not save then
		return nil
	end
	return { highestCleared = save.highestCleared, level = save.squadLevel, xp = save.squadXp }
end

local function settleBank(player: Player, save: SaveData, now: number)
	save.bank =
		StageConfig.computePot(save, now, RebirthBonus.getSpoils(player), RebirthBonus.getEffect(player, "offlineCap"))
	save.idleMark = now
end

-- Server-only. Spoils earned so far are settled at the old stage before the farm stage advances.
function StageService.recordProgress(player: Player, highestCleared: number, level: number, xp: number)
	local save = states[player]
	if not save then
		return
	end
	local cleared = math.clamp(math.floor(highestCleared), 0, StageConfig.MAX_STAGE)
	local stageChanged = cleared ~= save.highestCleared
	if stageChanged then
		settleBank(player, save, os.time())
		save.highestCleared = cleared
		for _, listener in clearedListeners do
			task.spawn(listener, player, cleared)
		end
	end
	save.squadLevel = math.clamp(math.floor(level), 1, StageConfig.MAX_LEVEL)
	save.squadXp = math.clamp(xp, 0, StageConfig.MAX_AMOUNT)
	if stageChanged then
		sync(player)
	end
end

-- Server-only (RebirthService). Resets stage progress to `startCleared` (Rebirth Head Start, default 0), squad
-- level/XP and the idle bank (uncollected spoils are forfeited). Refuses without changing anything while spoils
-- are collecting or a story battle runs.
function StageService.resetForRebirth(player: Player, startCleared: number?): (boolean, string?)
	local save = states[player]
	if not save then
		return false, "Your stage record is still loading."
	end
	if collecting[player] then
		return false, "Your spoils are being collected. Try again shortly."
	end
	local hooks = battleHooks
	if not hooks then
		return false, "The battle squad is still assembling. Try again shortly."
	end
	local fresh = StageConfig.createDefault()
	local start = fresh.highestCleared
	if startCleared and startCleared == startCleared then
		start = math.floor(math.clamp(startCleared, 0, math.min(save.highestCleared, StageConfig.MAX_STAGE)))
	end
	if not hooks.resetProgress(player, start) then
		return false, "Finish the current story battle first."
	end
	save.highestCleared = start
	save.squadLevel = fresh.squadLevel
	save.squadXp = fresh.squadXp
	save.bank = fresh.bank
	save.idleMark = os.time()
	sync(player)
	return true
end

local function grantCoins(player: Player, amount: number): boolean
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grant = bridge and bridge:FindFirstChild("GrantCoins")
	if not (grant and grant:IsA("BindableFunction")) then
		return false
	end
	local ok, granted = pcall(function(): unknown
		return grant:Invoke(player, amount)
	end)
	return ok and granted == true
end

-- True when the Gems reached the wallet.
local function grantGems(player: Player, amount: number): boolean
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grant = bridge and bridge:FindFirstChild("GrantGems")
	if not (grant and grant:IsA("BindableFunction")) then
		return false
	end
	local ok, granted = pcall(function(): unknown
		return grant:Invoke(player, amount)
	end)
	return ok and granted == true
end

local function collect(player: Player, save: SaveData)
	if collecting[player] then
		return
	end
	local now = os.time()
	local pot =
		StageConfig.computePot(save, now, RebirthBonus.getSpoils(player), RebirthBonus.getEffect(player, "offlineCap"))
	if pot.seconds < StageConfig.MIN_COLLECT_SECONDS then
		reply(player, false, "Your squad is still gathering spoils.")
		return
	end
	local hooks = battleHooks
	if not hooks then
		reply(player, false, "The battle squad is still assembling. Try again shortly.")
		return
	end
	local stage = StageConfig.farmStage(save.highestCleared)
	local rewards = StageConfig.toRewards(pot, stage)
	if rewards.ironCaches > 0 and player:GetAttribute(EconomyConfig.BALANCE_ATTRIBUTE) == nil then
		reply(player, false, "The armory is still opening. Try again shortly.")
		return
	end

	-- 奇遇 The day's first chest with enough time in it also pays a chance encounter.
	local encounter = if StageConfig.encounterReady(save, pot.seconds, now)
		then StageConfig.encounterFor(player.UserId, now)
		else nil
	local encounterCoins = if encounter then StageConfig.encounterCoins(encounter, stage) else 0
	-- One grant may not pass the chest's limit (StageConfig.MAX_POT_COINS).
	encounterCoins = math.min(encounterCoins, math.max(0, StageConfig.MAX_POT_COINS - rewards.coins))

	collecting[player] = true
	-- Coins are the one grant that can be refused; on refusal the pot stays intact.
	local coins = rewards.coins + encounterCoins
	if coins > 0 and not grantCoins(player, coins) then
		collecting[player] = nil
		reply(player, false, "The coin ledger is not ready. Try again shortly.")
		return
	end
	local met: { name: string, coins: number, gems: number }? = nil
	if encounter then
		save.fateDay = StageConfig.dayId(now)
		local gems = if encounter.gems > 0 and grantGems(player, encounter.gems) then encounter.gems else 0
		met = { name = encounter.name, coins = encounterCoins, gems = gems }
		AnalyticsHook.record(player, "ChanceEncounter", stage)
	end
	save.bank = {
		seconds = 0,
		coins = math.max(0, pot.coins - rewards.coins),
		xp = math.max(0, pot.xp - rewards.xp),
		ironCaches = math.max(0, pot.ironCaches - rewards.ironCaches),
	}
	save.idleMark = now

	local levelUp: number? = nil
	local xpGranted = 0
	if rewards.xp > 0 then
		local ok, leveled = hooks.grantXp(player, rewards.xp)
		if ok then
			xpGranted = rewards.xp
			levelUp = leveled
		else
			save.bank.xp += rewards.xp
		end
	end
	GearService.grantIdleCaches(player, stage, rewards.ironCaches)
	collecting[player] = nil
	BountyProgress.record(player, "spoils")

	sync(player, { ok = true, text = "Spoils collected." }, {
		stage = stage,
		seconds = pot.seconds,
		capped = StageConfig.isCapped(pot),
		coins = rewards.coins,
		xp = xpGranted,
		spiritIron = rewards.spiritIron,
		levelUp = levelUp,
		encounter = met,
	})
end

-- 速戰 Swift Hunt: once a UTC day, SWIFT_SECONDS of spoils at the farm stage go into the chest at once.
local function swift(player: Player, save: SaveData)
	if collecting[player] then
		return
	end
	local now = os.time()
	if not StageConfig.swiftReady(save, now) then
		reply(player, false, "Today's Swift Hunt is done. It returns at midnight UTC.")
		return
	end
	-- Bank the chest first, so the hunt is added to what it holds now.
	settleBank(player, save, now)
	save.swiftDay = StageConfig.dayId(now)
	save.bank =
		StageConfig.swiftPot(save.bank, StageConfig.farmStage(save.highestCleared), RebirthBonus.getSpoils(player))
	AnalyticsHook.record(player, "SwiftHunt", StageConfig.farmStage(save.highestCleared))
	reply(
		player,
		true,
		`Swift Hunt: {StageConfig.SWIFT_SECONDS / 3600} hours of spoils added to the chest. Collect them.`
	)
end

local handlers: { [string]: (Player, SaveData) -> () } = {
	[Actions.Sync] = function(player: Player)
		sync(player)
	end,
	[Actions.Collect] = collect,
	[Actions.Swift] = swift,
}

local function onAction(player: Player, action: unknown)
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
	handler(player, save)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local save = states[player]
	if save then
		profile.stages = StageConfig.sanitize(save)
	end
end

local function studioOfflineSeconds(): number
	if not RunService:IsStudio() then
		return 0
	end
	local seconds = ServerScriptService:GetAttribute(STUDIO_OFFLINE_ATTRIBUTE)
	if typeof(seconds) == "number" and seconds > 0 and seconds == seconds then
		return math.floor(math.min(seconds, StageConfig.IDLE_CAP_SECONDS * 2))
	end
	return 0
end

local function onPlayerAdded(player: Player)
	if states[player] then
		return
	end
	local profile = PlayerData.waitForProfile(player)
	if not profile or player.Parent ~= Players or states[player] then
		return
	end
	local save = StageConfig.sanitize(profile.stages)
	local now = os.time()
	if save.idleMark <= 0 or save.idleMark > now then
		save.idleMark = now
	end
	save.idleMark -= studioOfflineSeconds()
	-- A junk day far ahead would lock the Swift Hunt for good; one day ahead is another server's midnight.
	save.swiftDay = math.min(save.swiftDay, StageConfig.dayId(now) + 1)
	save.fateDay = math.min(save.fateDay, StageConfig.dayId(now) + 1)
	states[player] = save
	sync(player)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	lastAction[player] = nil
	collecting[player] = nil
end

local function createRemotes(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(StageRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = StageRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "StageRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { StageRemotes.ACTION, StageRemotes.SYNC } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[StageRemotes.ACTION].OnServerEvent:Connect(onAction)
	return remotes[StageRemotes.SYNC]
end

function StageService.start()
	if started then
		return
	end
	started = true
	syncRemote = createRemotes()
	PlayerData.registerSection(SECTION_NAME, writeProfile)
	RebirthBonus.onChanged(function(player: Player)
		sync(player)
	end)
	-- A Dao Tree purchase or respec changes the spoils rate and the cap: bank the chest at the old ones first.
	RebirthBonus.onBeforeTreeChange(function(player: Player)
		local save = states[player]
		if save and not collecting[player] then
			settleBank(player, save, os.time())
		end
	end)
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
end

return StageService
