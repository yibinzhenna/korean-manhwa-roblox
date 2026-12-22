--!strict

-- 論劍 Duels: the server side of fights against other players' saved teams (profile key `duels`).
--
-- The client can only ask to refresh, to reroll its rivals, or to fight rival 1..3 of the ones this server
-- offered. The rivals, their teams, the points and the Gems are decided here. A rival is another player's
-- published defense (DuelConfig.DEFENSE_STORE) whose power (DuelConfig.POWER_STORE) is close to the
-- challenger's, or a shadow of the challenger's own team when the stores have too few or cannot be read.
-- Every store call is protected, so Duels still work with shadows alone. Only the challenger's attempts,
-- points and Gems change in a duel; the defender only gets a line in their challenge log (DuelLog), which
-- this server reads back for its own players at most once every DuelConfig.LOG_READ_SECONDS.
--
-- The fight itself is the arena's: ServerStorage.ArenaBattleBridge.RunStoryline (AutoBattleService).
-- Attempts come back at 00:00 UTC and points start over each TowerConfig week, both lazily
-- (DuelConfig.rollover). The week's points are reported to the "duel" Rankings board.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local BattleConfig = require(ReplicatedStorage.BattleConfig)
local DuelConfig = require(ReplicatedStorage.Shared.DuelConfig)
local FestivalConfig = require(ReplicatedStorage.Shared.FestivalConfig)
local DuelRemotes = require(ReplicatedStorage.Shared.DuelRemotes)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local AnalyticsHook = require(script.Parent.Analytics.AnalyticsHook)
local DuelLog = require(script.Parent.DuelLog)
local FeatProgress = require(script.Parent.Feats.FeatProgress)
local LeaderboardScores = require(script.Parent.Leaderboards.LeaderboardScores)
local PlayerData = require(script.Parent.Persistence.PlayerData)
local ProgressionStores = require(script.Parent.Persistence.ProgressionStores)
local StudioStores = require(script.Parent.Persistence.StudioStores)

-- Roblox's service, or an in-memory stand-in in a Studio playtest that cannot reach the data stores.
local DataStoreService = StudioStores.service()
local DEFENSE_STORE = ProgressionStores.current(DuelConfig.DEFENSE_STORE)
local POWER_STORE = ProgressionStores.current(DuelConfig.POWER_STORE)

local SECTION_NAME = "duels"
local STAGE_ATTRIBUTE = StorylineConfig.STAGE_ATTRIBUTE
-- Minimum seconds between any two remote calls from one player.
local ACTION_COOLDOWN = 0.5
local STAGE_NAME = "Duel"

local Actions = DuelRemotes.Actions

type Rival = {
	name: string,
	power: number,
	tier: number,
	beaten: boolean,
	defense: DuelConfig.Defense,
	-- The defender's store key (user id); nil for a shadow.
	key: string?,
}

type State = {
	save: DuelConfig.SaveData,
	rivals: { Rival },
	-- The challenger's power when the rivals were rolled.
	power: number,
	-- Rolls made this session; moves the window over the candidates.
	roll: number,
	lastAttempt: number?,
	lastReroll: number?,
	publishedAt: number?,
	-- 戰書 Challenges to this player's team, newest first, and when they were last read.
	log: { DuelConfig.LogEntry },
	logReadAt: number?,
	-- 雪恥 Challenges avenged this session, by DuelConfig.logId.
	avenged: { [string]: boolean },
	-- True while a roll or a fight is running for this player.
	busy: boolean,
	fighting: boolean,
}

local states: { [Player]: State } = {}
local lastAction: { [Player]: number } = {}
local warned: { [string]: boolean } = {}
local syncRemote: RemoteEvent

local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn(message)
	end
end

local function isUnlocked(player: Player): boolean
	return DuelConfig.isUnlocked(player:GetAttribute(STAGE_ATTRIBUTE))
end

-- The team the arena fights with: the server-written lineup attribute, else the starters.
local function ownDefense(player: Player): DuelConfig.Defense
	local lineup: { BattleConfig.UnitTemplate } = {}
	local raw = player:GetAttribute("MurimLineup")
	if type(raw) == "string" then
		local ok, decoded = pcall(function(): unknown
			return HttpService:JSONDecode(raw)
		end)
		if ok then
			lineup = DuelConfig.sanitizeLineup(decoded)
		end
	end
	return {
		name = string.sub(player.Name, 1, DuelConfig.MAX_NAME_LENGTH),
		level = DuelConfig.sanitizeLevel(player:GetAttribute("BattleSquadLevel")),
		lineup = if #lineup > 0 then lineup else BattleConfig.StarterSquad,
	}
end

local function sync(player: Player, notice: DuelRemotes.Notice?)
	local state = states[player]
	if not state then
		return
	end
	local now = os.time()
	local rivals: { DuelRemotes.Rival } = {}
	for slot, rival in state.rivals do
		rivals[slot] = { name = rival.name, power = rival.power, tier = rival.tier, beaten = rival.beaten }
	end
	local snapshot: DuelRemotes.Snapshot = {
		unlocked = isUnlocked(player),
		attemptsLeft = DuelConfig.attemptsLeft(state.save),
		points = state.save.points,
		rank = DuelConfig.rank(state.save.points),
		power = state.power,
		rivals = rivals,
		cooldownEndsAt = if state.lastAttempt then state.lastAttempt + DuelConfig.ATTEMPT_COOLDOWN_SECONDS else 0,
		rerollEndsAt = if state.lastReroll then state.lastReroll + DuelConfig.REROLL_COOLDOWN_SECONDS else 0,
		resetsAt = DuelConfig.getResetTime(now),
		fighting = state.fighting,
		log = {},
		holds = if isUnlocked(player) then DuelConfig.planHolds(state.save, state.log) else 0,
		demonReady = isUnlocked(player) and DuelConfig.demonReady(state.save, now),
	}
	for line = 1, math.min(#state.log, DuelConfig.LOG_SHOWN) do
		local entry = state.log[line]
		snapshot.log[line] = {
			name = entry.name,
			won = entry.won,
			at = entry.at,
			canAvenge = DuelConfig.canAvenge(entry) and not state.avenged[DuelConfig.logId(entry)],
		}
	end
	syncRemote:FireClient(player, snapshot, notice)
end

-- Stores --------------------------------------------------------------------------------------------------

-- Writes the player's team for others to fight, at most once every PUBLISH_SECONDS. Yields.
local function publish(player: Player, state: State, defense: DuelConfig.Defense, power: number)
	local now = os.time()
	if state.publishedAt and now - state.publishedAt < DuelConfig.PUBLISH_SECONDS then
		return
	end
	state.publishedAt = now
	local key = tostring(player.UserId)
	local ok, err = pcall(function()
		DataStoreService:GetDataStore(DEFENSE_STORE):SetAsync(key, {
			name = defense.name,
			level = defense.level,
			lineup = defense.lineup,
			statsVersion = DuelConfig.DEFENSE_STATS_VERSION,
		})
		DataStoreService:GetOrderedDataStore(POWER_STORE):SetAsync(key, power)
	end)
	if not ok then
		-- Not published: try again on the next roll.
		state.publishedAt = nil
		warnOnce("publish", `[Duels] publishing a defense failed: {err}`)
	end
end

-- Other players' defenses near `power`, at most RIVAL_COUNT. Yields; empty when the stores cannot be read.
local function readRivals(
	selfKey: string,
	power: number,
	roll: number
): ({ DuelConfig.Defense }, { [DuelConfig.Defense]: string })
	local found: { DuelConfig.Defense } = {}
	local keysOf: { [DuelConfig.Defense]: string } = {}
	local ok, err = pcall(function()
		local low, high = DuelConfig.band(power)
		-- Alternate ends of the band so rerolls reach both weaker and stronger rivals.
		local page = DataStoreService:GetOrderedDataStore(POWER_STORE)
			:GetSortedAsync(roll % 2 == 0, DuelConfig.CANDIDATE_COUNT, low, high)
			:GetCurrentPage()
		local keys: { string } = {}
		for _, item in page do
			if type(item.key) == "string" then
				table.insert(keys, item.key)
			end
		end
		local store = DataStoreService:GetDataStore(DEFENSE_STORE)
		for _, key in DuelConfig.pickRivals(keys, selfKey, roll // 2, DuelConfig.RIVAL_COUNT) do
			local defense = DuelConfig.sanitizePublishedDefense((store:GetAsync(key)))
			if defense then
				table.insert(found, defense)
				keysOf[defense] = key
			end
		end
	end)
	if not ok then
		warnOnce("read", `[Duels] reading rivals failed: {err}`)
	end
	return found, keysOf
end

-- 戰書 Reads the challenges to the player's team, at most once every LOG_READ_SECONDS. Yields.
local function readLog(player: Player, state: State)
	local now = os.time()
	if state.logReadAt and now - state.logReadAt < DuelConfig.LOG_READ_SECONDS then
		return
	end
	state.logReadAt = now
	local log = DuelLog.read(tostring(player.UserId), now)
	if log and states[player] == state then
		state.log = log
	end
end

-- Offers a new set of rivals: real ones first, shadows for the rest, weakest first. Yields.
local function rollRivals(player: Player, state: State)
	local own = ownDefense(player)
	local power = DuelConfig.power(own)
	local roll = state.roll
	state.roll += 1
	publish(player, state, own, power)
	local defenses, keysOf = readRivals(tostring(player.UserId), power, roll)
	if states[player] ~= state then
		return
	end
	local shadows = 0
	while #defenses < DuelConfig.RIVAL_COUNT do
		shadows += 1
		table.insert(defenses, DuelConfig.shadow(own, shadows))
	end
	local rivals: { Rival } = {}
	for _, defense in defenses do
		local rivalPower = DuelConfig.power(defense)
		table.insert(rivals, {
			name = defense.name,
			power = rivalPower,
			tier = DuelConfig.tier(power, rivalPower),
			beaten = false,
			defense = defense,
			key = keysOf[defense],
		})
	end
	table.sort(rivals, function(a: Rival, b: Rival): boolean
		return a.power < b.power
	end)
	state.rivals = rivals
	state.power = power
end

-- Fight and rewards ---------------------------------------------------------------------------------------

-- Fights the rival's team in the player's arena and yields until it ends. Nil when it could not be fought.
local function fight(player: Player, rival: Rival): string?
	local bridge = ServerStorage:FindFirstChild("ArenaBattleBridge")
	local run = if bridge then bridge:FindFirstChild("RunStoryline") else nil
	if not (run and run:IsA("BindableFunction")) then
		warn("[Duels] ArenaBattleBridge.RunStoryline missing; duel not fought")
		return nil
	end
	local ok, outcome = pcall(function(): unknown
		return run:Invoke(player, 1, `{STAGE_NAME} · {rival.name}`, DuelConfig.buildUnits(rival.defense))
	end)
	if ok and (outcome == "victory" or outcome == "defeat" or outcome == "timeout") then
		return outcome :: string
	end
	return nil
end

-- True when the Gems reached the wallet.
local function grantGems(player: Player, amount: number): boolean
	local bridge = ServerStorage:FindFirstChild("StoryEconomyBridge")
	local grant = if bridge then bridge:FindFirstChild("GrantGems") else nil
	if not (grant and grant:IsA("BindableFunction")) then
		warn("[Duels] StoryEconomyBridge.GrantGems missing; reward skipped")
		return false
	end
	local ok, granted = pcall(function(): unknown
		return grant:Invoke(player, amount)
	end)
	if not ok or granted ~= true then
		warn("[Duels] StoryEconomyBridge.GrantGems failed; reward skipped")
		return false
	end
	return true
end

-- 段位 Pays the Gems of every rank the week's points have reached and not yet paid. Marked paid before the
-- grant, so no rank pays twice; unmarked if the wallet refuses, so the next win or refresh pays it.
-- Returns the words for the notice, or nil when nothing was paid.
local function payRanks(player: Player, state: State): string?
	local save = state.save
	local paid, reached = save.rank, DuelConfig.rank(save.points)
	if reached <= paid then
		return nil
	end
	local gems = DuelConfig.rankGems(paid, reached)
	save.rank = reached
	if gems > 0 and not grantGems(player, gems) then
		if states[player] == state and save.rank == reached then
			save.rank = paid
		end
		return nil
	end
	AnalyticsHook.record(player, "DuelRank", reached)
	return `Rank reached: {DuelConfig.RANKS[reached].name}, {gems} Gems.`
end

local function allBeaten(state: State): boolean
	for _, rival in state.rivals do
		if not rival.beaten then
			return false
		end
	end
	return true
end

-- True when the player may duel now; otherwise tells them why not.
local function mayDuel(player: Player, state: State): boolean
	local now = os.time()
	DuelConfig.rollover(state.save, now)
	local refusal = DuelConfig.planAttempt(state.save, player:GetAttribute(STAGE_ATTRIBUTE), state.lastAttempt, now)
	if not refusal then
		return true
	end
	local wait = DuelConfig.cooldownRemaining(state.lastAttempt, DuelConfig.ATTEMPT_COOLDOWN_SECONDS, now)
	local message = if refusal == "locked"
		then `Clear story stage {DuelConfig.UNLOCK_STAGE} to open Duels.`
		elseif refusal == "spent" then "No duels left today. They return at midnight UTC."
		else `Catch your breath: {wait}s until the next duel.`
	sync(player, { ok = false, message = message })
	return false
end

-- Fights `rival` (one of the offered rivals, or an avenged challenger) and settles the duel. Returns true
-- when the player won. The caller has checked `mayDuel`.
local function duel(player: Player, state: State, rival: Rival): boolean
	local save = state.save
	local now = os.time()

	-- The team may have changed since the rivals were rolled: the win pays for the team that fights now.
	state.power = DuelConfig.power(ownDefense(player))
	for _, offered in state.rivals do
		offered.tier = DuelConfig.tier(state.power, offered.power)
	end
	rival.tier = DuelConfig.tier(state.power, rival.power)

	local previousAttempt = state.lastAttempt
	state.lastAttempt = now
	state.busy = true
	state.fighting = true
	sync(player)
	local outcome = fight(player, rival)
	state.fighting = false
	if states[player] ~= state then
		return false
	end
	if not outcome then
		-- Never fought: the attempt is not spent.
		state.busy = false
		state.lastAttempt = previousAttempt
		sync(player, { ok = false, message = "The arena is busy. Try again in a moment." })
		return false
	end

	DuelConfig.rollover(save, os.time())
	save.attempts = math.min(save.attempts + 1, DuelConfig.DAILY_ATTEMPTS)
	local defenderKey = rival.key
	if defenderKey then
		-- A real rival hears of it; the duel does not wait for the write.
		task.spawn(
			DuelLog.append,
			defenderKey,
			tostring(player.UserId),
			string.sub(player.Name, 1, DuelConfig.MAX_NAME_LENGTH),
			outcome == "victory",
			os.time()
		)
	end
	local notice: DuelRemotes.Notice
	if outcome == "victory" then
		local points = DuelConfig.TIER_POINTS[rival.tier]
		local gems = FestivalConfig.scale(os.time(), "duel", { gems = DuelConfig.TIER_GEMS[rival.tier] }).gems
		rival.beaten = true
		save.points = math.min(save.points + points, DuelConfig.MAX_POINTS)
		grantGems(player, gems)
		LeaderboardScores.report(player, DuelConfig.BOARD_ID, save.points)
		FeatProgress.add(player, "duel", 1)
		AnalyticsHook.record(player, "DuelWin", rival.tier)
		local ranked = payRanks(player, state)
		if states[player] ~= state then
			return true
		end
		notice = {
			ok = true,
			message = `{rival.name} yields: +{points} points, {gems} Gems.{if ranked then ` {ranked}` else ""}`,
		}
		if allBeaten(state) then
			rollRivals(player, state)
			if states[player] ~= state then
				return true
			end
		end
	else
		notice = { ok = false, message = `{rival.name} stands. Grow stronger and try again.` }
	end
	state.busy = false
	sync(player, notice)
	return outcome == "victory"
end

local function attempt(player: Player, state: State, slot: unknown)
	if not mayDuel(player, state) then
		return
	end
	local rival = if type(slot) == "number" and slot == slot and slot % 1 == 0 then state.rivals[slot] else nil
	if not rival or rival.beaten then
		sync(player)
		return
	end
	duel(player, state, rival)
end

-- 雪恥 Avenge: duels back the challenger on a line of the challenge log, with the team they have saved now.
-- An ordinary duel in every other way: it spends one of the day's duels and pays by the rival's tier.
-- `at` is the time of the challenge the player saw on that line: the log may have been read again since.
local function avenge(player: Player, state: State, line: unknown, at: unknown)
	if not mayDuel(player, state) then
		return
	end
	local entry = if type(line) == "number"
			and line == line
			and line % 1 == 0
			and line <= DuelConfig.LOG_SHOWN
		then state.log[line]
		else nil
	local key = if entry then entry.key else nil
	if
		not entry
		or not key
		or entry.at ~= at
		or not DuelConfig.canAvenge(entry)
		or state.avenged[DuelConfig.logId(entry)]
	then
		sync(player)
		return
	end
	state.busy = true
	local ok, stored = pcall(function(): unknown
		return DataStoreService:GetDataStore(DEFENSE_STORE):GetAsync(key)
	end)
	if states[player] ~= state then
		return
	end
	state.busy = false
	local defense = if ok then DuelConfig.sanitizePublishedDefense(stored) else nil
	if not defense then
		sync(player, { ok = false, message = `{entry.name}'s team could not be found. Try again later.` })
		return
	end
	local rival: Rival = {
		name = defense.name,
		power = DuelConfig.power(defense),
		tier = 1,
		beaten = false,
		defense = defense,
		key = key,
	}
	if duel(player, state, rival) and states[player] == state then
		state.avenged[DuelConfig.logId(entry)] = true
		AnalyticsHook.record(player, "DuelAvenge", 1)
		sync(player)
	end
end

local function reroll(player: Player, state: State)
	if not isUnlocked(player) then
		sync(player)
		return
	end
	local now = os.time()
	local wait = DuelConfig.cooldownRemaining(state.lastReroll, DuelConfig.REROLL_COOLDOWN_SECONDS, now)
	if wait > 0 then
		sync(player, { ok = false, message = `New rivals can be sought in {wait}s.` })
		return
	end
	state.lastReroll = now
	state.busy = true
	rollRivals(player, state)
	if states[player] ~= state then
		return
	end
	state.busy = false
	sync(player)
end

local function refresh(player: Player, state: State)
	DuelConfig.rollover(state.save, os.time())
	if isUnlocked(player) then
		state.busy = true
		if #state.rivals == 0 then
			rollRivals(player, state)
		end
		if states[player] == state then
			readLog(player, state)
		end
		if states[player] ~= state then
			return
		end
		-- A rank left unpaid (an older save, a wallet that refused) is paid when the board opens.
		local ranked = payRanks(player, state)
		if states[player] ~= state then
			return
		end
		state.busy = false
		if ranked then
			sync(player, { ok = true, message = ranked })
			return
		end
	end
	sync(player)
end

-- 守擂 Pays for the challenges the saved team held, from the log this server read: the client sends nothing.
local function claimHolds(player: Player, state: State)
	if not isUnlocked(player) then
		sync(player)
		return
	end
	local save = state.save
	DuelConfig.rollover(save, os.time())
	local count, newestAt = DuelConfig.planHolds(save, state.log)
	if count <= 0 then
		sync(player)
		return
	end
	-- Marked paid before the grant, so nothing can pay the same hold twice; unmarked if the wallet refuses,
	-- so the holds can be claimed again.
	local holdsBefore, holdAtBefore = save.holds, save.holdAt
	save.holds += count
	save.holdAt = newestAt
	local gems = count * DuelConfig.HOLD_GEMS
	if not grantGems(player, gems) then
		if states[player] == state and save.holdAt == newestAt then
			save.holds, save.holdAt = holdsBefore, holdAtBefore
		end
		sync(player, { ok = false, message = "Your Gems could not be paid. Try again in a moment." })
		return
	end
	AnalyticsHook.record(player, "DuelHoldClaim", count)
	sync(player, {
		ok = true,
		message = `Your team held {count} {if count == 1 then "challenge" else "challenges"}: {gems} Gems.`,
	})
end

-- 心魔 Inner Demon: the player's own team, as the arena fields it now. Once beaten it is gone for the UTC
-- day; a loss can be fought again after the duel cooldown. It spends no duel and earns no points.
local function demon(player: Player, state: State)
	if not isUnlocked(player) then
		sync(player)
		return
	end
	local save = state.save
	local now = os.time()
	DuelConfig.rollover(save, now)
	if not DuelConfig.demonReady(save, now) then
		sync(player, { ok = false, message = "Your Inner Demon is quiet today. It stirs again at midnight UTC." })
		return
	end
	local wait = DuelConfig.cooldownRemaining(state.lastAttempt, DuelConfig.ATTEMPT_COOLDOWN_SECONDS, now)
	if wait > 0 then
		sync(player, { ok = false, message = `Catch your breath: {wait}s until the next duel.` })
		return
	end
	local defense = DuelConfig.demon(ownDefense(player))
	local rival: Rival =
		{ name = defense.name, power = DuelConfig.power(defense), tier = 2, beaten = false, defense = defense }
	local previousAttempt = state.lastAttempt
	state.lastAttempt = now
	state.busy = true
	state.fighting = true
	sync(player)
	local outcome = fight(player, rival)
	state.fighting = false
	if states[player] ~= state then
		return
	end
	state.busy = false
	if not outcome then
		state.lastAttempt = previousAttempt
		sync(player, { ok = false, message = "The arena is busy. Try again in a moment." })
		return
	end
	if outcome ~= "victory" then
		sync(player, { ok = false, message = "Your Inner Demon stands. Steady your heart and try again." })
		return
	end
	-- Marked beaten before the grant, so one day cannot pay twice; unmarked if the wallet refuses.
	local today = DuelConfig.getDayId(os.time())
	local before = save.demonDay
	if before == today then
		sync(player)
		return
	end
	save.demonDay = today
	if not grantGems(player, DuelConfig.DEMON_GEMS) then
		if states[player] == state and save.demonDay == today then
			save.demonDay = before
		end
		sync(player, { ok = false, message = "Your Gems could not be paid. Try again in a moment." })
		return
	end
	AnalyticsHook.record(player, "DuelDemon", 1)
	FeatProgress.add(player, "demon", 1)
	sync(player, { ok = true, message = `Your Inner Demon is cut down: {DuelConfig.DEMON_GEMS} Gems.` })
end

local handlers: { [string]: (Player, State, unknown, unknown) -> () } = {
	[Actions.Refresh] = refresh,
	[Actions.Reroll] = reroll,
	[Actions.Attempt] = attempt,
	[Actions.Avenge] = avenge,
	[Actions.ClaimHolds] = claimHolds,
	[Actions.Demon] = demon,
}

local function onAction(player: Player, action: unknown, slot: unknown, detail: unknown)
	local state = states[player]
	if not state or typeof(action) ~= "string" or state.busy then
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
	handler(player, state, slot, detail)
end

local function writeProfile(player: Player, profile: PlayerData.Profile)
	local state = states[player]
	if state then
		profile.duels = DuelConfig.sanitize(state.save, os.time())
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
	local save = DuelConfig.sanitize(profile.duels, now)
	DuelConfig.rollover(save, now)
	states[player] =
		{ save = save, rivals = {}, power = 0, roll = 0, log = {}, avenged = {}, busy = false, fighting = false }
	sync(player)
end

local function onPlayerRemoving(player: Player)
	PlayerData.releaseSection(player, SECTION_NAME)
	states[player] = nil
	lastAction[player] = nil
end

local function createRemotes(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(DuelRemotes.FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = DuelRemotes.FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "DuelRemotes folder missing")

	local remotes: { [string]: RemoteEvent } = {}
	for _, name in { DuelRemotes.ACTION, DuelRemotes.SYNC } do
		local remote = folder:FindFirstChild(name) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			remote = created
		end
		remotes[name] = remote :: RemoteEvent
	end
	remotes[DuelRemotes.ACTION].OnServerEvent:Connect(onAction)
	return remotes[DuelRemotes.SYNC]
end

syncRemote = createRemotes()
PlayerData.registerSection(SECTION_NAME, writeProfile)
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
