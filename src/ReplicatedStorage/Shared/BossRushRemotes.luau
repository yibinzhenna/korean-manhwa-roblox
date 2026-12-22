--!strict

-- Remote names and payload shapes for 群雄戰 Boss Rush. The Boss Rush service (server) creates the folder
-- and remotes at startup; clients must go through `getRemote`.
--
-- Client -> server: BossRushAction(action). Nothing else the client sends is read: the server always fights
-- rung `cleared + 1` against the boss it picks itself.
-- Server -> client: BossRushSync(snapshot, notice?).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BossRushRemotes = {
	FOLDER_NAME = "BossRushRemotes",
	ACTION = "BossRushAction",
	SYNC = "BossRushSync",
	PANEL_NAME = "BossRush",

	Actions = {
		Refresh = "refresh",
		Attempt = "attempt",
	},
}

export type Snapshot = {
	dayId: number,
	-- Rungs won today.
	cleared: number,
	-- The server's Boss Rush rotation level. Manhwa-only unlocks use the legacy entry rotation.
	highestStage: number,
	-- Server clock (os.time) values; compare with Workspace:GetServerTimeNow().
	cooldownEndsAt: number,
	resetsAt: number,
	-- True while a rush fight is running for this player.
	fighting: boolean,
}

export type Notice = {
	ok: boolean,
	message: string,
}

function BossRushRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(BossRushRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return BossRushRemotes
