--!strict

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local CrewConfig = require(ReplicatedStorage.Shared.CrewConfig)
local CrewRemotes = require(ReplicatedStorage.Shared.CrewRemotes)
local CrewStore = require(script.Parent.CrewStore)
local StudioStores = require(ServerScriptService.Persistence.StudioStores)

local dataStore: DataStore? = nil
local openingStore = false
local function getDataStore(): DataStore
	if dataStore then
		return dataStore
	end
	assert(not openingStore, "Crew store is opening")
	openingStore = true
	local ok, store = pcall(function()
		local studio = RunService:IsStudio()
		local service = if studio then StudioStores.service() else DataStoreService
		return service:GetDataStore(if studio then CrewConfig.STUDIO_DATASTORE_NAME else CrewConfig.DATASTORE_NAME)
	end)
	openingStore = false
	if not ok then
		error(store)
	end
	dataStore = store
	return store
end

local readOptions = Instance.new("DataStoreGetOptions")
readOptions.UseCache = false
local store = CrewStore.new(
	{
		get = function(key)
			return getDataStore():GetAsync(key, readOptions)
		end,
		update = function(key, transform)
			return getDataStore():UpdateAsync(key, transform)
		end,
	},
	os.time,
	function()
		return HttpService:GenerateGUID(false)
	end
)

local BURST = 3
local REQUESTS_PER_SECOND = 2
type PlayerState = { busy: boolean, credits: number, lastRequest: number }
local states: { [Player]: PlayerState } = {}

local function initialize(player: Player)
	if states[player] or player.Parent ~= Players then
		return
	end
	local state: PlayerState = { busy = true, credits = BURST, lastRequest = os.clock() }
	states[player] = state
	task.spawn(function()
		local ok, err = pcall(store.sync, player.UserId)
		state.busy = false
		if not ok then
			warn("[Crews] Login reconciliation failed:", err)
		end
	end)
end

Players.PlayerAdded:Connect(initialize)
Players.PlayerRemoving:Connect(function(player)
	states[player] = nil
end)
for _, player in Players:GetPlayers() do
	initialize(player)
end

CrewRemotes.create(
	function(player: Player, action: unknown, first: unknown, second: unknown, third: unknown): CrewRemotes.Response
		local state = states[player]
		if not state or player.Parent ~= Players then
			local defense: CrewRemotes.Defense = { state = "pending", revision = 0 }
			return {
				ok = false,
				message = "Crew membership is not ready. Try again.",
				defense = defense,
			}
		end
		local now = os.clock()
		state.credits = math.min(BURST, state.credits + (now - state.lastRequest) * REQUESTS_PER_SECOND)
		state.lastRequest = now
		if state.credits < 1 then
			return { ok = false, message = "Too many Crew requests. Wait a moment and try again." }
		end
		state.credits -= 1
		if state.busy then
			return { ok = false, message = "A Crew request is already in progress." }
		end

		local request: CrewConfig.Mutation? = nil
		if action == "Create" then
			if not CrewConfig.validNameWords(first, second) then
				return { ok = false, message = "Choose two valid Crew name words." }
			end
			request = {
				action = "Create",
				nameWordA = first :: number,
				nameWordB = second :: number,
				expectedGeneration = third :: number,
			}
		elseif action == "Join" then
			local code = CrewConfig.normalizeCode(first)
			if not code then
				return { ok = false, message = "Enter a valid 32-character Crew code." }
			end
			request = { action = "Join", crewCode = code, expectedGeneration = second :: number }
		elseif action == "Leave" then
			request = { action = "Leave", expectedGeneration = first :: number }
		elseif action == "PublishDefense" then
			if not CrewConfig.validGeneration(first) or not CrewConfig.validGeneration(second) then
				return { ok = false, message = "Invalid Crew revisions. Refresh and try again." }
			end
		elseif action ~= "Sync" then
			return { ok = false, message = "Unknown Crew action." }
		end
		if request and not CrewConfig.validGeneration(request.expectedGeneration) then
			return { ok = false, message = "Invalid Crew generation. Refresh and try again." }
		end

		state.busy = true
		local ok, response = pcall(function()
			if request then
				return store.mutate(player.UserId, player.Name, request)
			end
			if action == "PublishDefense" then
				return store.publishDefense(player, first :: number, second :: number, function()
					return states[player] == state and player.Parent == Players
				end)
			end
			return store.sync(player.UserId)
		end)
		state.busy = false
		if not ok then
			warn("[Crews] Request failed:", response)
			local defense: CrewRemotes.Defense = { state = "unavailable", revision = 0 }
			return {
				ok = false,
				message = "Crew data is temporarily unavailable. Refresh to try again.",
				defense = defense,
			}
		end
		return response
	end
)
