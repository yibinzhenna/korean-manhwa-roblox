--!strict

-- Remote names and payload shapes for 經脈 meridians and 武學秘笈 manuals. The Cultivation service (server)
-- creates the folder and remotes at startup; clients must go through `getRemote`.
--
-- Client -> server: CultivationAction(action, id?). Server -> client: CultivationSync(snapshot, notice?).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CultivationRemotes = {
	FOLDER_NAME = "CultivationRemotes",
	ACTION = "CultivationAction",
	SYNC = "CultivationSync",

	Actions = {
		Sync = "sync",
		OpenNode = "openNode", -- (nodeId)
		RaiseManual = "raiseManual", -- (manualId)
	},
}

export type Snapshot = {
	opened: { [string]: boolean },
	manuals: { [string]: number },
	-- Hero ids the player owns; a manual can only be raised for one of these.
	ownedHeroes: { [string]: boolean },
}

-- `reason` is "ok" or why the request was refused: "bad_request", "unknown_node", "already_open",
-- "missing_prerequisite", "unknown_manual", "hero_not_owned", "max_tier", "insufficient_coins",
-- "unavailable".
export type Notice = {
	ok: boolean,
	reason: string,
	text: string,
}

function CultivationRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(CultivationRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return CultivationRemotes
