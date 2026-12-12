--!strict

-- Remote names and payload types for 功績 Feats.
-- Client -> server: FeatAction:FireServer(action, trackId?). The track id only names which track's next
-- tier to claim; the progress, the tier and the reward are the server's.
-- Server -> client: FeatSync:FireClient(snapshot, notice?).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

export type Snapshot = {
	-- By track id (FeatConfig.Tracks).
	best: { [string]: number },
	claimed: { [string]: number },
}

export type Notice = {
	ok: boolean,
	message: string,
}

local FeatRemotes = {
	FOLDER_NAME = "FeatRemotes",
	ACTION = "FeatAction",
	SYNC = "FeatSync",
	PANEL_NAME = "Feats",

	Actions = {
		Refresh = "refresh",
		Claim = "claim", -- (trackId: string)
	},
}

function FeatRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(FeatRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return FeatRemotes
