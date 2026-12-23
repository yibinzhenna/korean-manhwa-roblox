--!strict

-- Thin DataStore wrapper: pcall + exponential-backoff retry, saves via UpdateAsync.
-- In Studio without DataStore access (or when a load hangs past STUDIO_LOAD_TIMEOUT) it falls back to
-- PlayerDataMemoryStore for the playtest, so stored data is never overwritten by a defaults-only session.

local DataStoreService = game:GetService("DataStoreService")
local RunService = game:GetService("RunService")

local PlayerDataMemoryStore = require(script.Parent.PlayerDataMemoryStore)
local ProfileSchema = require(script.Parent.ProfileSchema)
local ProgressionStores = require(script.Parent.ProgressionStores)

local ARCHIVED_STORE_NAME = "MurimPlayerProfiles"
local STORE_NAME = ProgressionStores.current(ARCHIVED_STORE_NAME)
local MAX_ATTEMPTS = 3
local RETRY_BASE_DELAY = 1
local LOCK_TTL = 180
-- Studio playtests should never sit on a stalled DataStore queue before the game can start.
local STUDIO_MAX_ATTEMPTS = 2
local STUDIO_RETRY_BASE_DELAY = 0.5
local STUDIO_LOAD_TIMEOUT = 5

local ProfileStore = {}

local IS_STUDIO = RunService:IsStudio()

local cachedStore: DataStore? = nil
local cachedArchive: DataStore? = nil
local useMemoryStore = false
-- Pin existing Studio sessions to the backend that granted their lock.
local studioSessions: { [string]: boolean } = {}

local function enableMemoryStore(reason: any)
	if useMemoryStore then
		return
	end
	useMemoryStore = true
	warn(`[ProfileStore] DataStore unavailable in Studio ({reason}); using in-memory profiles for this playtest`)
end

-- Studio raises these when API access is off or the place was never published; retrying cannot help.
local function isStudioAccessError(err: any): boolean
	local message = string.lower(tostring(err))
	return string.find(message, "studioaccesstoapisnotallowed", 1, true) ~= nil
		or string.find(message, "access to apis", 1, true) ~= nil
		or string.find(message, "publish", 1, true) ~= nil
end

local function getStore(): DataStore?
	if cachedStore then
		return cachedStore
	end
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(STORE_NAME)
	end)
	if not ok then
		if IS_STUDIO then
			enableMemoryStore(result)
		else
			warn(`[ProfileStore] DataStore unavailable: {result}`)
		end
		return nil
	end
	cachedStore = result
	return result
end

local function keyFor(userId: number): string
	return `player_{userId}`
end

local function readArchive(userId: number): unknown
	local archive: DataStore =
		assert(cachedArchive or DataStoreService:GetDataStore(ARCHIVED_STORE_NAME), "archive DataStore unavailable")
	cachedArchive = archive
	local archived = archive:GetAsync(keyFor(userId))
	if archived ~= nil and typeof(archived) ~= "table" then
		error("archived profile has an invalid format")
	end
	return archived
end

local function withRetry(label: string, callback: () -> boolean): boolean
	local maxAttempts = if IS_STUDIO then STUDIO_MAX_ATTEMPTS else MAX_ATTEMPTS
	local baseDelay = if IS_STUDIO then STUDIO_RETRY_BASE_DELAY else RETRY_BASE_DELAY
	for attempt = 1, maxAttempts do
		local ok, result = pcall(callback)
		if ok and result then
			return true
		elseif not ok then
			if IS_STUDIO and isStudioAccessError(result) then
				enableMemoryStore(result)
				return false
			end
			warn(`[ProfileStore] {label} failed (attempt {attempt}/{maxAttempts}): {result}`)
		end
		if attempt < maxAttempts then
			task.wait(baseDelay * 2 ^ (attempt - 1))
		end
	end
	return false
end

local function update(store: DataStore?, userId: number, transform: (any) -> any)
	local key = keyFor(userId)
	if store then
		store:UpdateAsync(key, transform)
	else
		PlayerDataMemoryStore.update(key, transform)
	end
end

local function isNewer(stored: any): boolean
	return typeof(stored) == "table" and typeof(stored.version) == "number" and stored.version > ProfileSchema.VERSION
end

local function lockFor(stored: any): any
	if typeof(stored) == "table" and typeof(stored._sessionLock) == "table" then
		return stored._sessionLock
	end
	return nil
end

local function withoutLock(stored: any): any
	if typeof(stored) ~= "table" then
		return stored
	end
	local copy = table.clone(stored)
	copy._sessionLock = nil
	return copy
end

local function modifyLock(
	store: DataStore?,
	userId: number,
	sessionToken: string,
	expectedRevision: number,
	profile: ProfileSchema.Profile?,
	release: boolean
): (boolean, boolean, number)
	local lostLock = false
	local proposedRenewal = false
	local leaseDeadline = 0
	local ok = withRetry(if profile then `save {userId}` else `release {userId}`, function()
		local retryingRenewal = proposedRenewal
		update(store, userId, function(stored: any): any
			leaseDeadline = 0
			local lock = lockFor(stored)
			lostLock = isNewer(stored) or not lock or lock.id ~= sessionToken
			if lostLock then
				return nil
			end
			if retryingRenewal and lock.revision == expectedRevision + 1 then
				-- The previous attempt committed before its response failed.
				leaseDeadline = if typeof(lock.expiresAt) == "number" then lock.expiresAt else 0
				return nil
			end
			if lock.revision ~= expectedRevision then
				lostLock = true
				return nil
			end
			local result: any = table.clone(if profile then profile else stored)
			result._sessionLock = { expiresAt = 0, revision = expectedRevision + 1 }
			if not release then
				leaseDeadline = os.time() + LOCK_TTL
				result._sessionLock.id = sessionToken
				result._sessionLock.expiresAt = leaseDeadline
				proposedRenewal = true
			end
			return result
		end)
		return true
	end)
	return ok and not lostLock, ok and lostLock, if ok and not lostLock then leaseDeadline else 0
end

-- The trailing value is the acknowledged lease expiry, or 0 without a writable lock.
function ProfileStore.acquire(userId: number, sessionToken: string): (boolean, unknown, number, boolean, number)
	local store = if useMemoryStore then nil else getStore()
	if not store and not useMemoryStore then
		return false, nil, 0, false, 0
	end

	local cancelled = false
	local function acquireFrom(backend: DataStore?): (boolean, unknown, number, boolean, number)
		local raw: unknown = nil
		local revision = 0
		local leaseDeadline = 0
		local readOnly = false
		local acquired = false
		local needsArchive = false
		local seed: ProfileSchema.Profile? = nil
		local function tryAcquire(): boolean
			if cancelled and backend then
				return true
			end
			update(backend, userId, function(stored: any): any
				acquired = false
				readOnly = false
				needsArchive = false
				if cancelled and backend then
					return nil
				end
				if isNewer(stored) then
					raw = withoutLock(stored)
					readOnly = true
					return nil
				end
				if backend and stored == nil and seed == nil then
					needsArchive = true
					return nil
				end
				local lock = lockFor(stored)
				local now = os.time()
				if
					lock
					and lock.id ~= nil
					and lock.id ~= sessionToken
					and typeof(lock.expiresAt) == "number"
					and now < lock.expiresAt
				then
					return nil
				end
				local previous = if lock and typeof(lock.revision) == "number" then lock.revision else 0
				revision = previous + 1
				local initial = if stored == nil then seed else stored
				raw = withoutLock(initial)
				local result: any = if typeof(initial) == "table"
					then table.clone(initial)
					else { version = ProfileSchema.VERSION }
				leaseDeadline = now + LOCK_TTL
				result._sessionLock = { id = sessionToken, expiresAt = leaseDeadline, revision = revision }
				acquired = true
				return result
			end)
			return acquired or readOnly or needsArchive or cancelled
		end

		local ok = withRetry(`acquire {userId}`, tryAcquire)
		if ok and needsArchive and not cancelled then
			-- The first update stopped without writing. Read the archive outside its callback, then
			-- seed only if the active key is still empty when UpdateAsync checks it again.
			local archived: unknown = nil
			local archiveOk = withRetry(`read archived profile {userId}`, function()
				if not cancelled then
					archived = readArchive(userId)
				end
				return true
			end)
			if not archiveOk or cancelled then
				return false, nil, 0, false, 0
			end
			seed = ProfileSchema.createFreshFromArchive(archived)
			ok = withRetry(`initialize {userId}`, tryAcquire)
		end
		if ok and acquired then
			return true, raw, revision, false, leaseDeadline
		elseif ok and readOnly then
			return true, raw, 0, true, 0
		end
		return false, nil, 0, false, 0
	end

	local function acquireInMemory(): (boolean, unknown, number, boolean, number)
		local ok, raw, revision, readOnly, leaseDeadline = acquireFrom(nil)
		if ok and not readOnly then
			studioSessions[sessionToken] = true
		end
		return ok, raw, revision, readOnly, leaseDeadline
	end
	if not store then
		return acquireInMemory()
	end
	if IS_STUDIO then
		local ok, raw, revision, readOnly, leaseDeadline
		local done = false
		task.spawn(function()
			local acquired, value, nextRevision, lockedReadOnly, expiresAt = acquireFrom(store)
			if cancelled then
				-- A write proposed before the timeout can still commit.
				if acquired and not lockedReadOnly then
					modifyLock(store, userId, sessionToken, nextRevision, nil, true)
				end
			else
				ok, raw, revision, readOnly, leaseDeadline = acquired, value, nextRevision, lockedReadOnly, expiresAt
				done = true
			end
		end)
		local deadline = os.clock() + STUDIO_LOAD_TIMEOUT
		while not done and os.clock() < deadline do
			task.wait()
		end
		if not done then
			cancelled = true
			enableMemoryStore(`load timed out after {STUDIO_LOAD_TIMEOUT}s`)
		end
		if ok then
			if not readOnly then
				studioSessions[sessionToken] = false
			end
			return true, raw, revision, readOnly, leaseDeadline
		end
		if useMemoryStore then
			return acquireInMemory()
		end
		return false, nil, 0, false, 0
	end
	return acquireFrom(store)
end

-- The trailing value acknowledges a renewal. Failed saves leave the caller's prior deadline in effect.
function ProfileStore.save(
	userId: number,
	profile: ProfileSchema.Profile,
	sessionToken: string,
	expectedRevision: number,
	releaseLock: boolean?
): (boolean, number, boolean, number)
	local inMemory = studioSessions[sessionToken]
	if (IS_STUDIO and inMemory == nil) or (not inMemory and not cachedStore) then
		return false, expectedRevision, true, 0
	end
	local store = if inMemory then nil else cachedStore
	local ok, lostLock, leaseDeadline =
		modifyLock(store, userId, sessionToken, expectedRevision, profile, releaseLock == true)
	if lostLock or (ok and releaseLock) then
		studioSessions[sessionToken] = nil
	end
	return ok, if ok then expectedRevision + 1 else expectedRevision, lostLock, leaseDeadline
end

function ProfileStore.releaseLock(userId: number, sessionToken: string, expectedRevision: number): boolean
	local inMemory = studioSessions[sessionToken]
	if (IS_STUDIO and inMemory == nil) or (not inMemory and not cachedStore) then
		return false
	end
	local store = if inMemory then nil else cachedStore
	local ok, lostLock = modifyLock(store, userId, sessionToken, expectedRevision, nil, true)
	if ok or lostLock then
		studioSessions[sessionToken] = nil
	end
	return ok
end

return ProfileStore
