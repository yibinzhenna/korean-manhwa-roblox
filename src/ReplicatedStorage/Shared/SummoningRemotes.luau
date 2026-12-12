--!strict

-- Remote names and payload types for the Summoning Hall.
-- Client -> server: SummoningAction:FireServer(action, ...args).
-- Server -> client: SummoningSync:FireClient(snapshot, notice?) and SummoningResult:FireClient(result).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

export type Snapshot = {
	edicts: number,
	pity: number,
	pityThreshold: number,
	totalPulls: number,
	nextEdictIn: number?, -- seconds; nil while accrual is paused at the cap
	featuredHeroId: string?, -- this week's favoured hero (SummoningConfig.featuredFor)
	wishHeroId: string, -- the player's destined hero (SummoningConfig wish); "" = none
}

export type Pull = {
	heroId: string,
	rarity: string,
	isNew: boolean,
	pity: boolean, -- true when this hero was guaranteed by the pity counter
	shardsGained: number,
	shardsOwned: number,
	stars: number,
}

export type Result = {
	count: number,
	pulls: { Pull },
}

export type Notice = {
	ok: boolean,
	text: string,
}

local SummoningRemotes = {
	FOLDER_NAME = "SummoningRemotes",
	ACTION = "SummoningAction",
	SYNC = "SummoningSync",
	RESULT = "SummoningResult",
	PANEL_NAME = "SummoningHall",
	ACTIVE_PANEL_ATTRIBUTE = "ActivePanel",
}

SummoningRemotes.Actions = {
	Sync = "Sync",
	Summon = "Summon", -- (count: 1 | 10)
	Wish = "Wish", -- (heroId: a SummoningConfig.wishPool id, or "" for none)
}

function SummoningRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(SummoningRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return SummoningRemotes
