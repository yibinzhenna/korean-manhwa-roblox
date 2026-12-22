--!strict

-- Remote names and payload shapes for 伏魔 Demon Raid. The Raid service (server) creates the folder and
-- remotes at startup; clients must go through `getRemote`.
--
-- Client -> server: RaidAction(action, expectedWeek?). For Attempt, an optional UTC week ID confirms
-- the displayed rotation. The server rejects a different or invalid value and returns a fresh snapshot.
-- Action-only clients remain supported. The server chooses the boss and measures damage.
-- Server -> client: RaidSync(snapshot, notice?).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RaidRemotes = {
	FOLDER_NAME = "RaidRemotes",
	ACTION = "RaidAction",
	SYNC = "RaidSync",
	PANEL_NAME = "Raid",

	Actions = {
		Refresh = "refresh",
		Attempt = "attempt",
		-- 群英 Joint Subjugation: claim every reached goal not yet claimed.
		Claim = "claim",
	},
}

export type Snapshot = {
	-- Total and best single-fight damage this week.
	damage: number,
	best: number,
	-- Fights used today.
	used: number,
	-- The server's raid rotation stage. Manhwa-only unlocks use the legacy Stage 20 encounter.
	highestStage: number,
	-- Server clock (os.time) values; compare with Workspace:GetServerTimeNow().
	cooldownEndsAt: number,
	-- When today's attempts return, and when the weekly damage starts over.
	resetsAt: number,
	weekResetsAt: number,
	-- 群英 Joint Subjugation: the player's fights and claimed goals this week, and the week's raids by
	-- every player as this server knows them.
	fights: number,
	claimed: number,
	worldTotal: number,
	-- True while a raid fight is running for this player.
	fighting: boolean,
}

export type Notice = {
	ok: boolean,
	message: string,
}

function RaidRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(RaidRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return RaidRemotes
