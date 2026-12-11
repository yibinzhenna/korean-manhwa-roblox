--!strict

-- Remote names and payload shapes for 萬劍塔 Tower of Ten Thousand Swords. The Tower service (server) creates
-- the folder and remotes at startup; clients must go through `getRemote`.
--
-- Client -> server: TowerAction(action). Anything else the client sends (a floor number, say) is ignored:
-- the server always fights `highestFloorThisWeek + 1`.
-- Server -> client: TowerSync(snapshot, notice?).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local TowerRemotes = {
	FOLDER_NAME = "TowerRemotes",
	ACTION = "TowerAction",
	SYNC = "TowerSync",

	Actions = {
		Refresh = "refresh",
		Attempt = "attempt",
	},
}

export type Snapshot = {
	weekId: number,
	highestFloorThisWeek: number,
	-- Nil at the summit.
	nextFloor: number?,
	-- Server clock (os.time) values; compare with Workspace:GetServerTimeNow().
	cooldownEndsAt: number,
	resetsAt: number,
	-- True while a tower fight is running for this player.
	fighting: boolean,
}

export type Notice = {
	ok: boolean,
	message: string,
}

function TowerRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(TowerRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return TowerRemotes
