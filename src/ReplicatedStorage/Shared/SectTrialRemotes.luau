--!strict

-- Remote names and payload shapes for 門派試煉 Sect Trials. The Sect Trial service (server) creates the folder
-- and remotes at startup; clients must go through `getRemote`.
--
-- Client -> server: SectTrialAction(action, trialId?). `trialId` is only read by "attempt": which trial to
-- climb. The server always fights that trial's floor `cleared + 1`.
-- Server -> client: SectTrialSync(snapshot, notice?).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SectTrialRemotes = {
	FOLDER_NAME = "SectTrialRemotes",
	ACTION = "SectTrialAction",
	SYNC = "SectTrialSync",
	PANEL_NAME = "SectTrials",

	Actions = {
		Refresh = "refresh",
		Attempt = "attempt",
	},
}

export type Snapshot = {
	-- Floors won, by trial id.
	cleared: { [string]: number },
	dayId: number,
	-- Floors won today, by trial id.
	wins: { [string]: number },
	-- The player's highest cleared story stage, as the server reads it.
	highestStage: number,
	-- Server clock (os.time) values; compare with Workspace:GetServerTimeNow().
	cooldownEndsAt: number,
	resetsAt: number,
	-- True while a trial fight is running for this player.
	fighting: boolean,
}

export type Notice = {
	ok: boolean,
	message: string,
}

function SectTrialRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(SectTrialRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return SectTrialRemotes
