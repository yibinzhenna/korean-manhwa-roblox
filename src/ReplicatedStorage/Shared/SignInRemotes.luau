--!strict

-- Remote names and payload shapes for 簽到 Daily sign-in. The SignIn service (server) creates the folder and
-- remotes at startup; clients must go through `getRemote`.
--
-- Client -> server: SignInAction(action). Nothing else the client sends is read.
-- Server -> client: SignInSync(snapshot).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SignInRemotes = {
	FOLDER_NAME = "SignInRemotes",
	ACTION = "SignInAction",
	SYNC = "SignInSync",

	Actions = {
		Refresh = "refresh",
		Claim = "claim",
	},
}

export type Snapshot = {
	-- Sign-ins ever made, and whether today's gift is still waiting.
	count: number,
	claimable: boolean,
	-- 重出江湖 True while today's waiting gift also carries the return gift (SignInConfig.returning).
	returning: boolean,
	-- Server clock (os.time) of the next 00:00 UTC; compare with Workspace:GetServerTimeNow().
	resetsAt: number,
}

function SignInRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(SignInRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return SignInRemotes
