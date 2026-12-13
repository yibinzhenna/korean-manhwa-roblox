--!strict

-- Remote names and payload types for hero gear.
-- Client -> server: GearAction:FireServer(action, ...args). Server -> client: GearSync:FireClient(snapshot, notice?).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GearConfig = require(ReplicatedStorage.GearConfig)

export type Snapshot = GearConfig.Armory

export type Notice = {
	ok: boolean,
	text: string,
}

local GearRemotes = {
	FOLDER_NAME = "GearRemotes",
	ACTION = "GearAction",
	SYNC = "GearSync",
}

GearRemotes.Actions = {
	Sync = "Sync",
	Forge = "Forge", -- (itemId) Spirit Iron -> one copy in the armory
	Equip = "Equip", -- (heroId, itemId) the previous item in that slot returns to the armory
	Unequip = "Unequip", -- (heroId, slotId)
	Upgrade = "Upgrade", -- (heroId, slotId) refine the hero's slot by one level
	UpgradeAll = "UpgradeAll", -- (heroId) refine the hero's equipped slots, cheapest level first, while Spirit Iron lasts
}

function GearRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(GearRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return GearRemotes
