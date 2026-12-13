--!strict

-- Remote names and payload types for Daily Bounties.
-- Client -> server: BountyAction:FireServer(action, id?). Server -> client: BountySync:FireClient(snapshot, notice?).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BountyConfig = require(ReplicatedStorage.BountyConfig)

export type Snapshot = {
	dayKey: string,
	resetsAt: number, -- os.time() of the next UTC midnight
	progress: { [string]: number },
	claimed: { [string]: boolean },
	chests: { [string]: boolean },
}

export type Notice = {
	ok: boolean,
	text: string,
}

local BountyRemotes = {
	FOLDER_NAME = "BountyRemotes",
	ACTION = "BountyAction",
	SYNC = "BountySync",
}

BountyRemotes.Actions = {
	Sync = "Sync",
	Claim = "Claim", -- (bountyId)
	ClaimChest = "ClaimChest", -- (chestId)
	ClaimAll = "ClaimAll", -- every finished bounty and every chest those claims open
}

function BountyRemotes.toSaveData(snapshot: Snapshot): BountyConfig.SaveData
	return {
		dayKey = snapshot.dayKey,
		progress = snapshot.progress,
		claimed = snapshot.claimed,
		chests = snapshot.chests,
	}
end

function BountyRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(BountyRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return BountyRemotes
