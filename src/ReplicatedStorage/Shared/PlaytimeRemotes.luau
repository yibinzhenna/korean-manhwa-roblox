--!strict

-- Remote names and payload shapes for 駐足 Play-time gifts. The Playtime service (server) creates the folder
-- and remotes at startup; clients must go through `getRemote`.
--
-- Client -> server: PlaytimeAction(action). Nothing else the client sends is read: the server counts the
-- time itself.
-- Server -> client: PlaytimeSync(snapshot).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local PlaytimeRemotes = {
	FOLDER_NAME = "PlaytimeRemotes",
	ACTION = "PlaytimeAction",
	SYNC = "PlaytimeSync",

	Actions = {
		Refresh = "refresh",
		Claim = "claim",
	},
}

export type Snapshot = {
	-- Seconds played today as of `at`, and gifts paid today.
	seconds: number,
	claimed: number,
	-- Server clock (os.time) values; compare with Workspace:GetServerTimeNow().
	at: number,
	resetsAt: number,
}

function PlaytimeRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(PlaytimeRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return PlaytimeRemotes
