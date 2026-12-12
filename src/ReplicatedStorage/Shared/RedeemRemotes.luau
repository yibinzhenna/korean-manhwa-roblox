--!strict

-- Remote names and payload shapes for 禮券 Gift codes. The Redeem service (server) creates the folder and
-- remotes at startup; clients must go through `getRemote`.
--
-- Client -> server: RedeemRequest(text). The text is only ever looked up in RedeemConfig.Codes.
-- Server -> client: RedeemResult(result).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RedeemRemotes = {
	FOLDER_NAME = "RedeemRemotes",
	REQUEST = "RedeemRequest",
	RESULT = "RedeemResult",
	PANEL_NAME = "Redeem",
}

export type Result = {
	ok: boolean,
	message: string,
}

function RedeemRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(RedeemRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return RedeemRemotes
