--!strict

-- Remote names and payload types for 功績 Feats.
-- Client -> server: FeatAction:FireServer(action, id?). The id only names which track's next tier or which
-- weekly task to claim (a season claim has none); the progress, the tier and the reward are the server's.
-- Server -> client: FeatSync:FireClient(snapshot, notice?).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

export type Snapshot = {
	-- By track id (FeatConfig.Tracks).
	best: { [string]: number },
	claimed: { [string]: number },
	-- This week's tasks by task id (FeatConfig.Tasks).
	week: { progress: { [string]: number }, claimed: { [string]: boolean } },
	-- Seconds until the weekly tasks start over.
	weekLeft: number,
	season: { points: number, claimed: number, today: number },
	-- Seconds until the season ends.
	seasonLeft: number,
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
		ClaimWeekly = "claimWeekly", -- (taskId: string)
		ClaimSeason = "claimSeason", -- every season tier reached and not yet paid
	},
}

function FeatRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(FeatRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return FeatRemotes
