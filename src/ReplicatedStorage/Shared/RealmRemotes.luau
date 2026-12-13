--!strict

-- Remote names and payload shapes for 秘境 Secret Realm. The Secret Realm service (server) creates the folder
-- and remotes at startup; clients must go through `getRemote`.
--
-- Client -> server: RealmAction(action, index?). `index` is only read by "choose": which of the offered
-- relics (1..RealmConfig.OFFER_COUNT) to take. The server always fights floor `cleared + 1` against the
-- squad it picks itself.
-- Server -> client: RealmSync(snapshot, notice?).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RealmRemotes = {
	FOLDER_NAME = "RealmRemotes",
	ACTION = "RealmAction",
	SYNC = "RealmSync",
	PANEL_NAME = "Realm",

	Actions = {
		Refresh = "refresh",
		Attempt = "attempt",
		Choose = "choose",
	},
}

export type Snapshot = {
	periodId: number,
	-- Floors won this period.
	cleared: number,
	-- Relic ids picked this period, in order.
	relics: { string },
	-- The player's highest cleared story stage, as the server reads it; picks the floors.
	highestStage: number,
	-- Server clock (os.time) values; compare with Workspace:GetServerTimeNow().
	cooldownEndsAt: number,
	resetsAt: number,
	-- True while a realm fight is running for this player.
	fighting: boolean,
}

export type Notice = {
	ok: boolean,
	message: string,
}

function RealmRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(RealmRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return RealmRemotes
