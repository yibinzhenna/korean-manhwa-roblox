--!strict

-- Remote names and payload shapes for 每日登入印 Daily Login Seals. The LoginSeals service (server) creates
-- the folder and remotes at startup; clients must go through `getRemote`.
--
-- Client -> server: LoginSealsClaim() claims today's seal (all client arguments are ignored).
--                   LoginSealsSync() requests a fresh state push (on boot / panel open / UTC midnight).
-- Server -> client: LoginSealsSync(snapshot, notice?).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LoginSealsConfig = require(script.Parent.LoginSealsConfig)

local LoginSealsRemotes = {
	FOLDER_NAME = "LoginSealsRemotes",
	CLAIM = "LoginSealsClaim",
	SYNC = "LoginSealsSync",
}

export type Snapshot = {
	lastClaimDay: number,
	streakIndex: number,
	canClaim: boolean,
	nextDay: number, -- 1..7
	nextReward: LoginSealsConfig.Reward,
	-- Whole seconds until the next UTC midnight when the snapshot was built.
	secondsToReset: number,
	-- Server clock (os.time) of the next UTC midnight; compare with Workspace:GetServerTimeNow().
	resetsAt: number,
}

export type Notice = {
	ok: boolean,
	message: string,
}

function LoginSealsRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(LoginSealsRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return LoginSealsRemotes
