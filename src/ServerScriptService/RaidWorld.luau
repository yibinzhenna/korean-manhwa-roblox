--!strict

-- 群英 Joint Subjugation: how many Demon Raids every player, in every server, has fought this week.
--
-- One number per week in the data store RaidConfig.WORLD_STORE, under the week's id. Each server counts
-- its own raids as they are fought and, every RaidConfig.WORLD_SYNC_SECONDS, adds the ones not yet sent
-- (UpdateAsync) or, with none to send, reads the number (GetAsync). The total this server answers with is
-- the last number it saw in the store plus its own unsent raids (and those being sent), so it never runs ahead of the truth by
-- more than what this server fought itself. A failed call keeps the unsent raids for the next round.
-- Raids still unsent when the week ends are dropped.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RaidConfig = require(ReplicatedStorage.Shared.RaidConfig)
local TowerConfig = require(ReplicatedStorage.Shared.TowerConfig)
local ProgressionStores = require(script.Parent.Persistence.ProgressionStores)
local StudioStores = require(script.Parent.Persistence.StudioStores)

-- Roblox's service, or an in-memory stand-in in a Studio playtest that cannot reach the data stores.
local DataStoreService = StudioStores.service()

local RaidWorld = {}

-- Longest the shutdown waits for a round that is still out; well inside Roblox's 30 seconds.
local CLOSE_WAIT_SECONDS = 10

local week = 0
-- The week's number as last seen in the store.
local known = 0
-- Raids fought on this server and not yet added to the store.
local unsent = 0
-- Raids taken out of `unsent` by a round whose store call has not returned yet.
local inFlight = 0
local store: DataStore? = nil
local started = false

local function enter(now: number)
	local current = TowerConfig.getWeekId(now)
	if current ~= week then
		week = current
		known = 0
		unsent = 0
		inFlight = 0
	end
end

local function getStore(): DataStore?
	if store then
		return store
	end
	local ok, result = pcall(function(): DataStore
		return DataStoreService:GetDataStore(ProgressionStores.current(RaidConfig.WORLD_STORE))
	end)
	if ok then
		store = result
	end
	return store
end

-- Counts one raid fought on this server.
function RaidWorld.add(now: number)
	enter(now)
	unsent = math.min(unsent + 1, RaidConfig.WORLD_MAX)
end

-- The week's raids as far as this server knows.
function RaidWorld.total(now: number): number
	enter(now)
	return math.min(known + unsent + inFlight, RaidConfig.WORLD_MAX)
end

-- One round with the store: sends the unsent raids, or reads the number. Yields.
function RaidWorld.sync(now: number)
	enter(now)
	local target = getStore()
	if not target then
		return
	end
	-- The raids being sent leave `unsent` first, so a second round that starts while this one is out (the
	-- shutdown round) cannot send them again.
	local syncWeek, sending = week, unsent
	unsent = 0
	inFlight += sending
	local key = tostring(syncWeek)
	local ok, value = pcall(function(): unknown
		if sending > 0 then
			return target:UpdateAsync(key, function(stored: unknown): number
				return math.min(RaidConfig.readWorldTotal(stored) + sending, RaidConfig.WORLD_MAX)
			end)
		end
		return target:GetAsync(key)
	end)
	-- The week may have turned while the call was out; its answer belongs to the old week.
	if week ~= syncWeek then
		return
	end
	inFlight = math.max(inFlight - sending, 0)
	if not ok then
		unsent = math.min(unsent + sending, RaidConfig.WORLD_MAX)
		return
	end
	known = math.max(known, RaidConfig.readWorldTotal(value))
end

-- Starts the periodic round; the first one runs at once so a new server shows the week's number.
function RaidWorld.start()
	if started then
		return
	end
	started = true
	task.spawn(function()
		while true do
			RaidWorld.sync(os.time())
			task.wait(RaidConfig.WORLD_SYNC_SECONDS)
		end
	end)
	game:BindToClose(function()
		-- A round still out holds the server open until it answers; if it failed, its raids are sent again.
		local deadline = os.clock() + CLOSE_WAIT_SECONDS
		while inFlight > 0 and os.clock() < deadline do
			task.wait(0.2)
		end
		if unsent > 0 then
			RaidWorld.sync(os.time())
		end
	end)
end

return RaidWorld
