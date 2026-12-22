--!strict

-- Aggregates per-player persistent state across server services.
--
-- Services:
--   1. `PlayerData.registerSection(name, writer)` once at startup; `writer` copies the service's live
--      state into the profile and must no-op when it has no state for the player.
--   2. `PlayerData.waitForProfile(player)` on join (yields); apply the returned profile. nil = player left.
--   3. `PlayerData.releaseSection(player, name)` in PlayerRemoving *before* clearing their state.
--
-- PlayerData loads on join (applying offline gains), autosaves, saves once on leave after every section
-- has released (or after a short timeout), and flushes everything on BindToClose.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local OfflineGainsConfig = require(ReplicatedStorage.Shared.OfflineGainsConfig)

local AnalyticsHook = require(script.Parent.Parent.Analytics.AnalyticsHook)
local OfflineGains = require(script.Parent.OfflineGains)
local ProfileSchema = require(script.Parent.ProfileSchema)
local ProfileStore = require(script.Parent.ProfileStore)

export type Profile = ProfileSchema.Profile
export type SectionWriter = (player: Player, profile: Profile) -> ()

type Session = {
	userId: number,
	sessionToken: string,
	revision: number,
	lockHeld: boolean,
	profile: Profile,
	loaded: boolean,
	canSave: boolean,
	leaving: boolean,
	finished: boolean,
	saving: boolean,
	saveQueued: boolean,
	releaseQueued: boolean,
	released: { [string]: boolean },
	loadedEvent: BindableEvent,
}

local AUTOSAVE_INTERVAL = 60
local RELEASE_TIMEOUT = 5
local SUMMARY_DELAY = 3
local SHUTDOWN_TIMEOUT = 25

local REMOTES_FOLDER_NAME = OfflineGainsConfig.REMOTES_FOLDER_NAME
local OFFLINE_SUMMARY_REMOTE_NAME = OfflineGainsConfig.SUMMARY_REMOTE_NAME

-- Studio-only playtest aid: set this number attribute on ServerScriptService to simulate that many
-- seconds away on the next join. Ignored on live servers.
local STUDIO_OFFLINE_ATTRIBUTE = "StudioSimulateOfflineSeconds"

local PlayerData = {}

local sessions: { [Player]: Session } = {}
local writers: { [string]: SectionWriter } = {}
local sessionCount = 0
local serverId = game.JobId
if not serverId or serverId == "" then
	local random = Random.new()
	serverId = `studio-{os.time()}-{random:NextInteger(0, 1000000000)}-{random:NextInteger(0, 1000000000)}`
end
local activeSaves = 0
local activeLoads = 0
local offlineSummaryRemote: RemoteEvent

local function exportSection(name: string, writer: SectionWriter, player: Player, profile: Profile)
	local ok, err = pcall(function(): string?
		writer(player, profile)
		return nil
	end)
	if not ok then
		warn(`[PlayerData] section '{name}' failed to export for {player.UserId}: {err}`)
	end
end

local function runWriters(player: Player, session: Session, skipReleased: boolean)
	for name, writer in writers do
		if not (skipReleased and session.released[name]) then
			exportSection(name, writer, player, session.profile)
		end
	end
end

-- Saves are serialized per session so an older snapshot never lands after a newer one.
local function saveSession(session: Session, releaseLock: boolean?)
	if not session.loaded or not session.canSave or not session.lockHeld then
		return
	end
	if session.saving then
		session.saveQueued = true
		if releaseLock then
			session.releaseQueued = true
		end
		return
	end
	session.saving = true
	activeSaves += 1
	repeat
		releaseLock = releaseLock or session.releaseQueued
		session.saveQueued = false
		session.releaseQueued = false
		local snapshot = ProfileSchema.clone(session.profile)
		snapshot.version = ProfileSchema.VERSION
		snapshot.lastSeen = os.time()
		local ok, revision, lostLock =
			ProfileStore.save(session.userId, snapshot, session.sessionToken, session.revision, releaseLock)
		if lostLock then
			session.canSave = false
			session.lockHeld = false
			session.saveQueued = false
			session.releaseQueued = false
			warn(`[PlayerData] lost profile lock for {session.userId}; saving disabled`)
		elseif ok then
			session.revision = revision
			if releaseLock then
				session.lockHeld = false
				session.saveQueued = false
				session.releaseQueued = false
			end
		else
			warn(`[PlayerData] save failed for {session.userId}; will retry on next autosave/leave`)
		end
	until not session.saveQueued
	activeSaves -= 1
	session.saving = false
end

local function finishSession(player: Player, session: Session)
	if session.finished then
		return
	end
	session.finished = true
	runWriters(player, session, true)
	if sessions[player] == session then
		sessions[player] = nil
	end
	saveSession(session, true)
end

local function tryFinishSession(player: Player)
	local session = sessions[player]
	if not session or not session.leaving or not session.loaded then
		return
	end
	for name in writers do
		if not session.released[name] then
			return
		end
	end
	finishSession(player, session)
end

local function applyStudioOfflineOverride(userId: number, profile: Profile, now: number)
	if not RunService:IsStudio() then
		return
	end
	local seconds = ServerScriptService:GetAttribute(STUDIO_OFFLINE_ATTRIBUTE)
	if typeof(seconds) == "number" and seconds > 0 and seconds == seconds then
		profile.lastSeen = now
			- math.floor(math.min(seconds, (OfflineGains.MAX_SECONDS + OfflineGains.MAX_EXTRA_SECONDS) * 2))
		warn(`[PlayerData] Studio: simulating {math.floor(seconds)}s offline for {userId}`)
	end
end

local function loadSession(player: Player, session: Session)
	local ok, raw, revision, readOnly = ProfileStore.acquire(session.userId, session.sessionToken)
	local summary: OfflineGains.Summary? = nil

	if ok and not readOnly then
		session.revision = revision
		session.lockHeld = true
	end

	if session.leaving or player.Parent == nil then
		session.leaving = true
		session.finished = true
		if sessions[player] == session then
			sessions[player] = nil
		end
		if session.lockHeld then
			activeSaves += 1
			ProfileStore.releaseLock(session.userId, session.sessionToken, session.revision)
			activeSaves -= 1
			session.lockHeld = false
		end
	elseif ok then
		local profile, writable = ProfileSchema.migrate(raw)
		local now = os.time()
		applyStudioOfflineOverride(session.userId, profile, now)
		local qiGained, elapsed, capSeconds = OfflineGains.compute(profile, now)
		profile.qi += qiGained
		-- Paid once per absence: the next save moves lastSeen to now.
		local giftGems, giftDays = OfflineGains.returnGift(profile, now)
		profile.gems += giftGems
		summary = OfflineGains.buildSummary(qiGained, elapsed, capSeconds, giftGems, giftDays)
		session.profile = profile
		session.canSave = writable and not readOnly
		if not session.canSave then
			warn(`[PlayerData] profile for {session.userId} is from a newer version; saving disabled`)
		end
	else
		warn(`[PlayerData] could not load profile for {session.userId}; this session will not be saved`)
	end

	session.loaded = true
	activeLoads -= 1
	session.loadedEvent:Fire()

	if summary and not session.finished then
		local message = summary
		task.delay(SUMMARY_DELAY, function()
			if sessions[player] == session and not session.leaving then
				offlineSummaryRemote:FireClient(player, message)
				if message.giftDays > 0 then
					AnalyticsHook.record(player, "ReturnGift", message.giftDays)
				end
			end
		end)
	end
end

local function getOrStartSession(player: Player): Session
	local existing = sessions[player]
	if existing then
		return existing
	end
	sessionCount += 1
	local session: Session = {
		userId = player.UserId,
		sessionToken = `{serverId}:{player.UserId}:{sessionCount}`,
		revision = 0,
		lockHeld = false,
		profile = ProfileSchema.createDefault(),
		loaded = false,
		canSave = false,
		leaving = false,
		finished = false,
		saving = false,
		saveQueued = false,
		releaseQueued = false,
		released = {},
		loadedEvent = Instance.new("BindableEvent"),
	}
	sessions[player] = session
	activeLoads += 1
	task.spawn(loadSession, player, session)
	return session
end

function PlayerData.registerSection(name: string, writer: SectionWriter)
	assert(writers[name] == nil, `PlayerData section '{name}' registered twice`)
	writers[name] = writer
end

-- Yields until the player's profile is loaded. Returns nil if the player left meanwhile.
-- If loading failed, returns defaults and the session is never saved (stored data stays intact).
function PlayerData.waitForProfile(player: Player): Profile?
	if player.Parent == nil then
		return nil
	end
	local session = getOrStartSession(player)
	if not session.loaded then
		session.loadedEvent.Event:Wait()
	end
	if session.leaving or session.finished then
		return nil
	end
	return session.profile
end

-- Exports every section and writes the profile now. Yields. True only when this write reached the store
-- while the player was still in this server; false tells the caller nothing about whether it was saved.
function PlayerData.saveNow(player: Player): boolean
	local session = sessions[player]
	if not session or not session.loaded or not session.canSave then
		return false
	end
	while session.saving do
		task.wait()
	end
	if session.leaving or session.finished or sessions[player] ~= session then
		return false
	end
	runWriters(player, session, false)
	session.saving = true
	activeSaves += 1
	local snapshot = ProfileSchema.clone(session.profile)
	snapshot.version = ProfileSchema.VERSION
	snapshot.lastSeen = os.time()
	local saved = ProfileStore.save(session.userId, snapshot)
	activeSaves -= 1
	session.saving = false
	if session.saveQueued then
		task.spawn(saveSession, session)
	end
	-- A player who left during the write may already be loading the older profile in another server.
	return saved and not session.leaving and not session.finished
end

function PlayerData.releaseSection(player: Player, name: string)
	local session = sessions[player]
	if not session or session.finished then
		return
	end
	if session.loaded then
		local writer = writers[name]
		if writer then
			exportSection(name, writer, player, session.profile)
		end
	end
	session.released[name] = true
	tryFinishSession(player)
end

local function onPlayerRemoving(player: Player)
	local session = sessions[player]
	if not session then
		return
	end
	session.leaving = true
	tryFinishSession(player)
	task.delay(RELEASE_TIMEOUT, function()
		if session.loaded and not session.finished then
			finishSession(player, session)
		end
	end)
end

local function autosaveLoop()
	while true do
		task.wait(AUTOSAVE_INTERVAL)
		for player, session in sessions do
			if session.loaded and session.canSave and not session.leaving and player.Parent ~= nil then
				runWriters(player, session, false)
				task.spawn(saveSession, session)
			end
		end
	end
end

local function onClose()
	for player, session in sessions do
		session.leaving = true
		if session.loaded and not session.finished then
			task.spawn(finishSession, player, session)
		end
	end
	local deadline = os.clock() + SHUTDOWN_TIMEOUT
	while (activeLoads > 0 or activeSaves > 0) and os.clock() < deadline do
		task.wait(0.1)
	end
end

local function createRemotes()
	local folder = ReplicatedStorage:FindFirstChild(REMOTES_FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = REMOTES_FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder, "PersistenceRemotes folder missing")

	-- Server -> client only ({ title, text }); the server never listens on it.
	local remote = folder:FindFirstChild(OFFLINE_SUMMARY_REMOTE_NAME) :: RemoteEvent?
	if not remote then
		local created = Instance.new("RemoteEvent")
		created.Name = OFFLINE_SUMMARY_REMOTE_NAME
		created.Parent = folder
		remote = created
	end
	offlineSummaryRemote = remote :: RemoteEvent
end

local function initialize()
	createRemotes()
	Players.PlayerAdded:Connect(getOrStartSession)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		getOrStartSession(player)
	end
	game:BindToClose(onClose)
	task.spawn(autosaveLoop)
end

initialize()

return PlayerData
