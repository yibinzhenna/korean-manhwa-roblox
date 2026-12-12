--!strict

-- Remote names and payload shapes for 英雄榜 Rankings. The Leaderboards service (server) creates the folder
-- and remotes at startup; clients must go through `getRemote`.
--
-- Client -> server: LeaderboardRequest(boardId). The client can only ask to see a board; it never sends a
-- score.
-- Server -> client: LeaderboardSync(snapshot); LeaderboardPrize(prize) after last week's prize was paid.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LeaderboardRemotes = {
	FOLDER_NAME = "LeaderboardRemotes",
	REQUEST = "LeaderboardRequest",
	SYNC = "LeaderboardSync",
	PRIZE = "LeaderboardPrize",
	PANEL_NAME = "Rankings",
}

export type Row = {
	rank: number,
	name: string,
	score: number,
	-- True on the row of the player the snapshot was sent to.
	you: boolean,
}

export type Snapshot = {
	board: string,
	rows: { Row },
	-- The receiving player's own live score on this board (0 when they have none).
	yourScore: number,
	-- False until this server has read the board from the store at least once.
	available: boolean,
	-- Server clock (os.time) at which a weekly board starts over; compare with Workspace:GetServerTimeNow().
	resetsAt: number?,
}

-- Sent once, after the Gems were granted. Display only.
export type Prize = {
	gems: number,
	places: { { board: string, title: string, rank: number, gems: number } },
}

function LeaderboardRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(LeaderboardRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return LeaderboardRemotes
