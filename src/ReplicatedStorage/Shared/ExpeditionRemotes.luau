--!strict

-- Remote names and payload shapes for 遠征 Expedition. The Expedition service (server) creates the folder
-- and remotes at startup; clients must go through `getRemote`.
--
-- Client -> server: ExpeditionAction(action). Nothing else the client sends is read.
-- Server -> client: ExpeditionSync(view), an ExpeditionConfig.View.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ExpeditionRemotes = {
	FOLDER_NAME = "ExpeditionRemotes",
	ACTION = "ExpeditionAction",
	SYNC = "ExpeditionSync",

	Actions = {
		Refresh = "refresh",
		Send = "send",
		Claim = "claim",
	},
}

function ExpeditionRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(ExpeditionRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return ExpeditionRemotes
