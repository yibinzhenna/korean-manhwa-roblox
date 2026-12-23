--!strict

-- Remote names and payload types for the Storyline (Act I: Hidden Dragon, Act II: Shadow Bamboo Valley).
-- Client -> server: StorylineAction:FireServer(action, ...args).
-- Server -> client: StorylineSync:FireClient(snapshot) and StorylineResult:FireClient(result).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local StorylineConfig = require(script.Parent.StorylineConfig)
local TowerCampaignConfig = require(script.Parent.TowerCampaignConfig)

export type CampaignKind = "legacy" | "tower"

export type Snapshot = {
	highestStage: number,
	hardStage: number,
	seenEpisodes: { [string]: boolean },
	teamPower: number,
	towerCampaign: TowerCampaignConfig.Progress?,
	towerCampaignBestStars: TowerCampaignConfig.BestStars?,
	towerCampaignDifficultyStars: TowerCampaignConfig.DifficultyStars?,
	towerCampaignDifficulties: TowerCampaignConfig.DifficultyProgress?,
	towerSupportsRequestId: boolean?,
}

export type Outcome = "victory" | "defeat" | "timeout"

export type Result = {
	stage: number,
	hard: boolean,
	outcome: Outcome,
	firstClear: boolean,
	rounds: number,
	rewards: StorylineConfig.Rewards?,
	-- The team's power as the fight began (the panel's snapshot can be older).
	teamPower: number?,
	-- Set for Manhwa Worlds ("tower") challenges; omitted or "legacy" for legacy acts.
	campaign: CampaignKind?,
	worldId: string?,
	stageId: string?,
	towerRewards: TowerCampaignConfig.Rewards?,
	-- Score earned on this Tower victory. The saved best is sent with the snapshot.
	towerAttemptStars: number?,
	-- Echoes the optional ChallengeTower request ID on any finished outcome.
	towerRequestId: number?,
	towerDifficulty: TowerCampaignConfig.ReplayDifficulty?,
	towerTierFirstClear: boolean?,
}

local StorylineRemotes = {
	FOLDER_NAME = "StorylineRemotes",
	ACTION = "StorylineAction",
	SYNC = "StorylineSync",
	RESULT = "StorylineResult",
	PANEL_NAME = "Storyline",
	CAMPAIGN_INTENT_ATTRIBUTE = "StorylineCampaignIntent",
	BOXER_FIRST_FIGHT_INTENT = "boxer_first_fight",
	ACTIVE_PANEL_ATTRIBUTE = "ActivePanel",
	MAX_TOWER_REQUEST_ID = 2147483647,
}

StorylineRemotes.Actions = {
	Sync = "Sync",
	Challenge = "Challenge", -- (stage: number)
	ChallengeHard = "ChallengeHard", -- (stage: number)
	MarkEpisodeSeen = "MarkEpisodeSeen", -- (episodeId: string)
	ChallengeTower = "ChallengeTower", -- (worldId: string, stageId: string, requestId: number?)
	-- A separate action keeps older servers from interpreting a difficulty run as Normal.
	ChallengeTowerDifficulty = "ChallengeTowerDifficulty", -- (worldId: string, stageId: string, requestId: number?, difficulty: ReplayDifficulty)
}

function StorylineRemotes.getRemote(name: string): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(StorylineRemotes.FOLDER_NAME)
	return folder:WaitForChild(name) :: RemoteEvent
end

return StorylineRemotes
