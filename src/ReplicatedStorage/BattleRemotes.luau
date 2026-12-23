--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local BattleConfig = require(script.Parent.BattleConfig)

local BattleRemotes = {
	FOLDER_NAME = "BattleRemotes",

	-- Server -> client
	BattleStart = "BattleStart",
	BattleRound = "BattleRound",
	BattleAction = "BattleAction",
	BattleEnd = "BattleEnd",
	BattleSync = "BattleSync",

	-- Client -> server
	ChallengeStage = "ChallengeStage",
	SetSpeed = "SetSpeed",
	DialogueDone = "DialogueDone",
	RequestSync = "RequestSync",
}

-- Battle speeds the client may request; the server rejects anything else. The speed button cycles in order.
BattleRemotes.SPEEDS = { 1, 2, 3 }

BattleRemotes.RemoteNames = {
	BattleRemotes.BattleStart,
	BattleRemotes.BattleRound,
	BattleRemotes.BattleAction,
	BattleRemotes.BattleEnd,
	BattleRemotes.BattleSync,
	BattleRemotes.ChallengeStage,
	BattleRemotes.SetSpeed,
	BattleRemotes.DialogueDone,
	BattleRemotes.RequestSync,
}

export type Mode = "idle" | "story"
export type Result = "victory" | "defeat" | "timeout" | "interrupted"

export type UnitSnapshot = {
	uid: string,
	farmVisualId: string?,
	name: string,
	faction: string,
	weapon: string,
	side: BattleConfig.Side,
	slot: number,
	hp: number,
	maxHp: number,
	isBoss: boolean,
	-- Presentation only: this idle ally uses the backup squad because no lineup was available at battle start.
	backupAlly: boolean?,
	-- Inner Energy meter, 0..1 of a cast; nil for units without a signature technique.
	energy: number?,
	-- Bosses: the Shared/Techniques.ByBoss id, and the turns left gathering force (nil when not charging).
	techniqueId: string?,
	charging: number?,
}

export type StartPayload = {
	id: number,
	mode: Mode,
	stage: number,
	stageName: string,
	-- The server-selected campaign world for an idle wave or Arena stage boss.
	worldId: string?,
	wave: number,
	wavesPerStage: number,
	roundCap: number,
	allies: { UnitSnapshot },
	enemies: { UnitSnapshot },
	intro: { BattleConfig.DialogueLine }?,
	reward: BattleConfig.Rewards,
	-- True for a Storyline stage fought in the arena: StorylineUI owns its dialogue and rewards, so the
	-- arena shows no reward of its own.
	storyline: boolean?,
}

-- The Lookism escort damage bonus starts next round (pending) or is taking effect now (active).
export type CrewTagInPhase = "pending" | "active"
export type AbilitySurgeCue = { targetUid: string, energyGained: number }
export type LightningStepCue = { targetUid: string, speedBonus: number }
-- The living TBATE boss's first-hit reduction in round 2 or 4, including whether it was spent.
export type AetherLatticeCue = { targetUid: string, round: number, absorbed: boolean }
-- The living ORV boss and its current weakest eligible ally for basic attacks in round 1.
export type ScenarioDirectiveCue = { bossUid: string, targetUid: string }
-- The living Solo Leveling escorts affected by the current or upcoming Shadow Wave.
export type ShadowWaveCue = { round: number, active: boolean, escortUids: { string } }

export type RoundPayload = {
	id: number,
	round: number,
	crewTagIn: CrewTagInPhase?,
	-- The living Eleceed boss receives this bonus when this round's turn order is set.
	lightningStep: LightningStepCue?,
	-- Current campaign cues, including on a resync. Absence clears their presentation.
	aetherLattice: AetherLatticeCue?,
	scenarioDirective: ScenarioDirectiveCue?,
	shadowWave: ShadowWaveCue?,
}

-- Presentation hints for CombatVFX; the authoritative numbers stay in `action`.
export type ActionFx = {
	faction: string,
	heroId: string,
	weapon: BattleConfig.Weapon,
	crit: boolean,
	ultimate: boolean,
}

export type ActionPayload = {
	id: number,
	round: number,
	action: BattleConfig.Action,
	fx: ActionFx?,
	-- Inner Energy meters (uid -> 0..1) after this action. Display only.
	energy: { [string]: number }?,
	-- Bosses gathering force after this action (uid -> turns left); a boss not listed is not charging.
	charging: { [string]: number }?,
	-- Current Lookism Crew Tag-In phase after this action. Absence clears its presentation.
	crewTagIn: CrewTagInPhase?,
	-- A threshold crossing during this action. The capped Energy gain may be zero.
	abilitySurge: AbilitySurgeCue?,
	-- Current campaign cues after the action. Absence clears their presentation.
	aetherLattice: AetherLatticeCue?,
	scenarioDirective: ScenarioDirectiveCue?,
	shadowWave: ShadowWaveCue?,
}

export type EndPayload = {
	id: number,
	mode: Mode,
	result: Result,
	rewards: BattleConfig.Rewards?,
	firstClear: boolean,
	levelUp: number?,
	line: BattleConfig.DialogueLine?,
	storyline: boolean?,
}

-- No currencies here: the wallet reads the purse's own Player attributes (Shared/Economy).
export type SyncPayload = {
	level: number,
	xp: number,
	xpNext: number,
	teamPower: number,
	highestCleared: number,
	currentStage: number,
	-- The world eligible for the next farm battle, used to preview its enemies.
	worldId: string?,
	wavesCleared: number,
	wavesPerStage: number,
	speed: number,
}

-- Server builds the folder; clients wait for it.
function BattleRemotes.get(remoteName: string): RemoteEvent
	if RunService:IsServer() then
		local folder = ReplicatedStorage:FindFirstChild(BattleRemotes.FOLDER_NAME)
		if not folder then
			local created = Instance.new("Folder")
			created.Name = BattleRemotes.FOLDER_NAME
			created.Parent = ReplicatedStorage
			folder = created
		end
		local remote = (folder :: Instance):FindFirstChild(remoteName) :: RemoteEvent?
		if not remote then
			local created = Instance.new("RemoteEvent")
			created.Name = remoteName
			created.Parent = folder
			remote = created
		end
		return remote :: RemoteEvent
	end
	local folder = ReplicatedStorage:WaitForChild(BattleRemotes.FOLDER_NAME)
	return folder:WaitForChild(remoteName) :: RemoteEvent
end

return BattleRemotes
