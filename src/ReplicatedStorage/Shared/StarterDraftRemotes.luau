--!strict

-- Remote names and payload types for the one-time Starter Recruit Draft.
-- Client -> server: StarterDraftAction:FireServer(action, ...args).
-- Server -> client: StarterDraftSync:FireClient(snapshot, notice?).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local StarterDraftConfig = require(script.Parent.StarterDraftConfig)

export type Claimed = {
	heroId: string,
	isNew: boolean,
	shardsGained: number,
}

export type Snapshot = {
	status: StarterDraftConfig.Status,
	current: string,
	banked: string,
	rerollsUsed: number,
	rerollsLeft: number,
	maxRerolls: number,
	claimedHeroId: string,
	autoOpen: boolean?,
	claimed: Claimed?,
}

export type Notice = {
	ok: boolean,
	text: string,
}

local StarterDraftRemotes = {
	FOLDER_NAME = "StarterDraftRemotes",
	ACTION = "StarterDraftAction",
	SYNC = "StarterDraftSync",
	PANEL_NAME = "StarterDraft",
}

StarterDraftRemotes.Actions = {
	Sync = "Sync",
	Reroll = "Reroll",
	Bank = "Bank",
	Claim = "Claim", -- (slot: "current" | "banked")
	Skip = "Skip",
}

function StarterDraftRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(StarterDraftRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return StarterDraftRemotes
