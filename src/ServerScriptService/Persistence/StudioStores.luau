--!strict

-- The DataStoreService the shared stores (rankings, alliances, duels, raids, live config) are read through.
--
-- In the live game this is Roblox's own service. In a Studio playtest whose place is unpublished, or whose
-- "Enable Studio Access to API Services" setting is off, every data store call fails and Roblox prints a
-- red line for each one. There `service()` returns an in-memory stand-in with the same calls, so those
-- features work for the length of the playtest (nothing is saved) and the Output shows one line saying so.
--
-- Player profiles have their own fallback (ProfileStore).

local RunService = game:GetService("RunService")

local StudioStores = {}

local function copy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for key, inner in value do
		out[key] = copy(inner)
	end
	return out
end

-- A stand-in for a DataStore or an OrderedDataStore. Values are copied in and out, as the real store does.
local function memoryStore(): any
	local data: { [string]: any } = {}
	local store = {}
	function store.GetAsync(_: any, key: string): any
		return copy(data[key])
	end
	function store.SetAsync(_: any, key: string, value: any)
		data[key] = copy(value)
	end
	function store.UpdateAsync(_: any, key: string, transform: (any) -> any): any
		local value = transform(copy(data[key]))
		-- Returning nil cancels the write, as in the real store.
		if value ~= nil then
			data[key] = copy(value)
		end
		return copy(data[key])
	end
	function store.RemoveAsync(_: any, key: string): any
		local value = data[key]
		data[key] = nil
		return value
	end
	function store.GetSortedAsync(
		_: any,
		ascending: boolean,
		pageSize: number,
		minValue: number?,
		maxValue: number?
	): any
		local rows: { { key: string, value: number } } = {}
		for key, value in data do
			if
				type(value) == "number"
				and (minValue == nil or value >= minValue)
				and (maxValue == nil or value <= maxValue)
			then
				table.insert(rows, { key = key, value = value })
			end
		end
		table.sort(rows, function(a, b): boolean
			if a.value ~= b.value then
				return if ascending then a.value < b.value else a.value > b.value
			end
			return a.key < b.key
		end)
		local page = {}
		for index = 1, math.min(pageSize, #rows) do
			page[index] = rows[index]
		end
		return {
			IsFinished = true,
			GetCurrentPage = function(): { { key: string, value: number } }
				return page
			end,
			AdvanceToNextPageAsync = function() end,
		}
	end
	return store
end

-- The stand-in service: one store per name, kept for the playtest.
function StudioStores.memoryService(): any
	local stores: { [string]: any } = {}
	local function get(_: any, name: string): any
		stores[name] = stores[name] or memoryStore()
		return stores[name]
	end
	return { GetDataStore = get, GetOrderedDataStore = get }
end

-- Studio raises these when API access is off or the place was never published; retrying cannot help.
function StudioStores.isAccessError(err: unknown): boolean
	local message = string.lower(tostring(err))
	return string.find(message, "studioaccesstoapisnotallowed", 1, true) ~= nil
		or string.find(message, "access to apis", 1, true) ~= nil
		or string.find(message, "publish", 1, true) ~= nil
end

-- True when this is a Studio playtest that cannot reach the data stores. One call is spent finding out.
local function blocked(real: DataStoreService): boolean
	-- pcall: the headless verifiers stand in a bare RunService.
	local known, studio = pcall(function(): boolean
		return RunService:IsStudio()
	end)
	if not known or studio ~= true then
		return false
	end
	local ok, err = pcall(function()
		real:GetDataStore("StudioProbe"):GetAsync("probe")
	end)
	return not ok and StudioStores.isAccessError(err)
end

local chosen: any = nil

function StudioStores.service(): DataStoreService
	if chosen == nil then
		local real = game:GetService("DataStoreService")
		if blocked(real) then
			chosen = StudioStores.memoryService()
			warn(
				"[StudioStores] Studio cannot reach the data stores (publish the place, then turn on Game Settings > "
					.. "Security > Enable Studio Access to API Services). Rankings, alliances, duels and raids "
					.. "use in-memory stores for this playtest; nothing is saved."
			)
		else
			chosen = real
		end
	end
	return chosen
end

return StudioStores
