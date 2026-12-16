--!strict

-- Remote names and payload types for the Heroes / Lineup system.
-- Client -> server: HeroAction:FireServer(action, ...args). Server -> client: HeroSync:FireClient(snapshot, notice?).
--
-- Battle integration (read-only, no require needed): HeroLineupService publishes these Player attributes
-- for the active team, already including bond multipliers:
--   MurimTeamCP, MurimTeamATK, MurimTeamHP, MurimTeamDEF, MurimTeamSPD (numbers)
--   MurimLineupJSON (string): JSON array of { slot, heroId, name, faction, style, level, stars,
--                             ATK, HP, DEF, SPD, CP } for each deployed hero.
--   MurimLineup (string): the same squad as BattleConfig.UnitTemplate JSON (bonds applied, battle scale),
--                         which AutoBattleService fights with.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

export type HeroView = {
	level: number,
	stars: number,
	gear: { weapon: number, robe: number, talisman: number },
	ascension: number?, -- 0..HeroUpgradeConfig.MAX_ASCENSION; nil = 0
	mastery: number?, -- 參悟 0..Techniques.MAX_MASTERY; nil = 0
}

export type Snapshot = {
	heroes: { [string]: HeroView },
	shards: { [string]: number },
	teams: { { string } }, -- TEAM_COUNT arrays of TEAM_SIZE hero ids ("" = empty slot)
	activeTeam: number,
	reserveGold: number,
	reserveGems: number,
	archiveClaimed: { boolean },
	-- 經脈 acupoints opened (Shared/MeridianConfig).
	meridians: number,
	-- 陣法 the formation in use (Shared/FormationConfig); 0 = none.
	formation: number,
	-- 靈獸 the spirit beast that is out (Shared/BeastConfig; 0 = none) and the bond level.
	beast: number,
	beastLevel: number,
	-- Base hero ids whose Awakening evolution is unlocked (HeroRoster.Awakenings).
	awakened: { [string]: boolean }?,
	-- Act 6 series materials owned (TowerCampaignConfig.Material.id -> count).
	awakeningMaterials: { [string]: number }?,
	-- Completed awakening requirement flags (e.g. legendTrialCleared).
	awakeningRequirements: { [string]: boolean }?,
}

export type Notice = {
	ok: boolean,
	text: string,
}

local HeroLineupRemotes = {
	FOLDER_NAME = "HeroLineupRemotes",
	ACTION = "HeroAction",
	SYNC = "HeroSync",
	EMPTY_SLOT = "",
}

HeroLineupRemotes.Actions = {
	Sync = "Sync",
	SetActiveTeam = "SetActiveTeam", -- (teamIndex)
	Deploy = "Deploy", -- (heroId, slot?) first free slot when slot is nil; swaps if already deployed
	RemoveSlot = "RemoveSlot", -- (slot)
	RemoveAll = "RemoveAll",
	Auto = "Auto",
	Level = "Level", -- (heroId, amount: 1 | 10 | "max")
	ResetLevel = "ResetLevel", -- (heroId) 散功 back to Lv 1; the Coins its levels cost are returned
	TrainTeam = "TrainTeam", -- levels the deployed team, lowest hero first, as far as the Coins go
	Gear = "Gear", -- (heroId, gearSlotId)
	StarUp = "StarUp", -- (heroId)
	Awaken = "Awaken", -- (heroId) evolve along HeroRoster.Awakenings using Act 6 materials + shards
	Exchange = "Exchange", -- (heroId) all shards of a hero at max stars, for Coins
	SetFormation = "SetFormation", -- (index) a 陣法 FormationConfig index, or 0 for none
	OpenMeridian = "OpenMeridian", -- () the next 經脈 acupoint, for Coins
	SetBeast = "SetBeast", -- (index) a 靈獸 BeastConfig index, or 0 for none
	FeedBeast = "FeedBeast", -- () one more bond level with the spirit beast, for Coins
	Study = "Study", -- (heroId) 參悟 one more rank of the hero's technique, for Coins
	Ascend = "Ascend", -- (heroId) needs the hero at its level cap
	Unlock = "Unlock", -- (heroId)
	Recruit = "Recruit", -- ("gold" | "gems")
	ClaimArchive = "ClaimArchive",
}

HeroLineupRemotes.Attributes = {
	CP = "MurimTeamCP",
	-- Set by AutoBattleService: the deployed team's power as it fights. The figure players are shown.
	BattlePower = "BattleTeamPower",
	ATK = "MurimTeamATK",
	HP = "MurimTeamHP",
	DEF = "MurimTeamDEF",
	SPD = "MurimTeamSPD",
	LineupJSON = "MurimLineupJSON",
	-- Read by AutoBattleService.readLineup: JSON array of BattleConfig.UnitTemplate in formation order.
	BattleLineup = "MurimLineup",
	ActivePanel = "ActivePanel",
}

HeroLineupRemotes.PANEL_NAME = "Heroes"

function HeroLineupRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(HeroLineupRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return HeroLineupRemotes
