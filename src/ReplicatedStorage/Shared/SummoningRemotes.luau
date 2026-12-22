--!strict

-- Remote names and payload types for the Summoning Hall.
-- Client -> server: SummoningAction:FireServer(action, ...args).
-- Server -> client: SummoningSync:FireClient(snapshot, notice?) and SummoningResult:FireClient(result).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SummoningConfig = require(script.Parent.SummoningConfig)

export type Banner = {
	id: string?,
	startsAt: number?,
	endsAt: number?,
	featuredHeroId: string?,
	odds: SummoningConfig.Odds,
	costPerPull: number,
	pity: number,
	pityThreshold: number,
	pityRarity: string,
	multiFloorRarity: string,
	firstMultiSpread: boolean,
}

export type Snapshot = {
	edicts: number,
	pity: number,
	pityThreshold: number,
	totalPulls: number,
	nextEdictIn: number?, -- seconds; nil while accrual is paused at the cap
	featuredHeroId: string?, -- this week's favoured hero (SummoningConfig.featuredFor)
	wishHeroId: string, -- the player's destined hero (SummoningConfig wish); "" = none
	standard: Banner,
	limited: Banner?,
	revision: number,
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
	bannerId: string?,
	-- The revision and receipt describe this committed summon, independent of later syncs.
	revision: number?,
	requestId: number?,
	receipt: {
		edictsSpent: number,
		edictsRemaining: number,
		pity: number,
		pityThreshold: number,
	}?,
}

export type Notice = {
	ok: boolean,
	text: string,
	requestId: number?,
}

local SummoningRemotes = {
	FOLDER_NAME = "SummoningRemotes",
	ACTION = "SummoningAction",
	SYNC = "SummoningSync",
	RESULT = "SummoningResult",
	PANEL_NAME = "SummoningHall",
	ACTIVE_PANEL_ATTRIBUTE = "ActivePanel",
	MAX_REQUEST_ID = 2147483647,
}

SummoningRemotes.Actions = {
	Sync = "Sync",
	Summon = "Summon", -- (count: 1 | 10, bannerId?: string, revision?: number, requestId?: number)
	Wish = "Wish", -- (heroId: a SummoningConfig.wishPool id, or "" for none)
}

function SummoningRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(SummoningRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return SummoningRemotes
