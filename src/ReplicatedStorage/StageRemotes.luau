--!strict

-- Remote names and payload types for Story Stage progress and idle spoils.
-- Client -> server: StageAction:FireServer(action). Server -> client: StageSync:FireClient(snapshot, notice?, summary?).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local StageConfig = require(ReplicatedStorage.StageConfig)

export type Snapshot = {
	stage: number, -- the stage the squad is farming (highestCleared + 1)
	highestCleared: number,
	pot: StageConfig.Pot, -- uncollected spoils at the moment of this sync
	capSeconds: number,
	minCollectSeconds: number,
	multiplier: number, -- Dao Seal idle spoils multiplier for the client's live preview
	swiftReady: boolean, -- today's Swift Hunt is unused
}

export type Notice = {
	ok: boolean,
	text: string,
}

export type Summary = {
	stage: number,
	seconds: number,
	capped: boolean,
	coins: number,
	xp: number,
	spiritIron: number,
	levelUp: number?,
	-- 奇遇 The day's chance encounter, when this chest met it: paid on top of the amounts above.
	encounter: { name: string, coins: number, gems: number }?,
}

local StageRemotes = {
	FOLDER_NAME = "StageRemotes",
	ACTION = "StageAction",
	SYNC = "StageSync",
}

StageRemotes.Actions = {
	Sync = "Sync",
	Collect = "Collect", -- no args; the server computes the pot from its own clock
	Swift = "Swift", -- no args; 速戰 Swift Hunt, once a UTC day
}

function StageRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(StageRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return StageRemotes
