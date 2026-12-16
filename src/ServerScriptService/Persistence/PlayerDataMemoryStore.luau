--!strict

-- In-memory stand-in for the profile DataStore, used only in Studio when DataStore access is
-- unavailable (API access off or unpublished place). Profiles live until the playtest server stops.

local PlayerDataMemoryStore = {}

local entries: { [string]: any } = {}

local function deepCopy(value: any): any
	if typeof(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, child in value do
		copy[key] = deepCopy(child)
	end
	return copy
end

function PlayerDataMemoryStore.get(key: string): unknown
	return deepCopy(entries[key])
end

function PlayerDataMemoryStore.set(key: string, value: any)
	entries[key] = deepCopy(value)
end

function PlayerDataMemoryStore.update(key: string, transform: (any) -> any): any
	local value = transform(deepCopy(entries[key]))
	if value ~= nil then
		entries[key] = deepCopy(value)
	end
	return deepCopy(entries[key])
end

return PlayerDataMemoryStore
