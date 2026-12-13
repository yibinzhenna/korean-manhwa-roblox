--!strict

-- Remote names and payload shapes for 同盟 Alliance. The Alliance service (server) creates the folder and
-- remotes at startup; clients must go through `getRemote`.
--
-- Client -> server: AllianceAction(action, a?, b?). "create" reads a and b as the two name-word indexes;
-- "join" reads a as the alliance id; "dismiss" reads a as the member's key. Everything else is decided by the server.
-- Server -> client: AllianceSync(snapshot, notice?).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AllianceConfig = require(script.Parent.AllianceConfig)

local AllianceRemotes = {
	FOLDER_NAME = "AllianceRemotes",
	ACTION = "AllianceAction",
	SYNC = "AllianceSync",
	PANEL_NAME = "Alliance",

	Actions = {
		Refresh = "refresh",
		Create = "create",
		Join = "join",
		Leave = "leave",
		Claim = "claim",
		Dismiss = "dismiss",
		Tribute = "tribute",
	},
}

-- `key` names the member to the server ("dismiss"); `idle` is true when the viewer may dismiss them.
export type MemberRow = { key: string, name: string, points: number, leader: boolean, me: boolean, idle: boolean }

export type Snapshot = {
	highestStage: number,
	-- 0 when the player has no alliance.
	id: number,
	name: string,
	-- This week's points of the alliance and of the player.
	points: number,
	mine: number,
	-- 威望 The alliance's lifetime points and the level they give (AllianceConfig.level); 0 with no alliance.
	renown: number,
	level: number,
	-- Milestones the player has claimed this week, and how many more can be claimed now.
	claimed: number,
	claimable: number,
	-- 進貢 True when the player can pay today's tribute.
	tribute: boolean,
	-- Most points first.
	members: { MemberRow },
	-- Alliances with a free seat; sent while the player has none.
	open: { AllianceConfig.OpenEntry },
	-- The alliances with the most points this week, most first.
	ranking: { AllianceConfig.RankEntry },
	-- Server clock (os.time) values; compare with Workspace:GetServerTimeNow().
	rejoinAt: number,
	resetsAt: number,
}

export type Notice = {
	ok: boolean,
	message: string,
}

function AllianceRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(AllianceRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return AllianceRemotes
