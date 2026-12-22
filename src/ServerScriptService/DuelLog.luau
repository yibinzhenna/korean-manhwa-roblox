--!strict

-- 戰書 Challenge log: who has duelled a player's saved team, for that player to read.
--
-- One list per defender in the data store DuelConfig.LOG_STORE, under their user id: the newest
-- DuelConfig.LOG_MAX challenges (challenger's name, whether the challenger won, when). A duel against a
-- real rival appends one entry (UpdateAsync); the defender's server reads the list (GetAsync). The list is
-- for reading only: nothing is paid or lost from it, so a challenger gains nothing by filling one.
-- Every call is protected; a store failure only means an entry is missing or the list is empty.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DuelConfig = require(ReplicatedStorage.Shared.DuelConfig)
local ProgressionStores = require(script.Parent.Persistence.ProgressionStores)
local StudioStores = require(script.Parent.Persistence.StudioStores)

-- Roblox's service, or an in-memory stand-in in a Studio playtest that cannot reach the data stores.
local DataStoreService = StudioStores.service()
local LOG_STORE = ProgressionStores.current(DuelConfig.LOG_STORE)

local DuelLog = {}

local warned = false
local function warnOnce(message: string)
	if not warned then
		warned = true
		warn(message)
	end
end

-- Adds one challenge to the defender's list. Yields.
function DuelLog.append(
	defenderKey: string,
	challengerKey: string,
	challengerName: string,
	challengerWon: boolean,
	now: number
)
	local entry: DuelConfig.LogEntry = { name = challengerName, won = challengerWon, at = now, key = challengerKey }
	local ok, err = pcall(function()
		DataStoreService:GetDataStore(LOG_STORE):UpdateAsync(defenderKey, function(stored: unknown): unknown
			return DuelConfig.appendLog(stored, entry, now)
		end)
	end)
	if not ok then
		warnOnce(`[Duels] writing a challenge log failed: {err}`)
	end
end

-- The defender's list, newest first; nil when it could not be read. Yields.
function DuelLog.read(defenderKey: string, now: number): { DuelConfig.LogEntry }?
	local ok, stored = pcall(function(): unknown
		return DataStoreService:GetDataStore(LOG_STORE):GetAsync(defenderKey)
	end)
	if not ok then
		warnOnce(`[Duels] reading a challenge log failed: {stored}`)
		return nil
	end
	return DuelConfig.sanitizeLog(stored, now)
end

return DuelLog
