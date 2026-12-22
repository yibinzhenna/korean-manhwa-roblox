--!strict

-- A new name keeps release progress separate from the archived stores.
local ProgressionStores = {}

function ProgressionStores.current(archivedName: string): string
	return archivedName .. "_RiftV1"
end

return table.freeze(ProgressionStores)
