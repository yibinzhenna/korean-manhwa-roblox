--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BattleConfig = require(ReplicatedStorage.BattleConfig)
local CrewBattleRules = require(script.Parent.CrewBattleRules)
local CrewDefenseSnapshot = require(script.Parent.CrewDefenseSnapshot)

export type Outcome = "attackerWin" | "defenderWin" | "draw"
export type Reason = "elimination" | "doubleKO" | "roundCap"
export type BattleResult = {
	outcome: Outcome,
	reason: Reason,
	rounds: number,
	attackerHp: number,
	defenderHp: number,
	rulesVersion: number,
}

export type ResolveInput = {
	attacker: CrewDefenseSnapshot.Snapshot,
	defender: CrewDefenseSnapshot.Snapshot,
	seed: number,
	rulesVersion: number?,
}

type Act = (battle: BattleConfig.Battle, actor: BattleConfig.Unit, random: () -> number) -> BattleConfig.Action?

export type ResolveDependencies = {
	act: Act?,
}

local CrewBattleRunner = {}

local function buildSquad(snapshot: CrewDefenseSnapshot.Snapshot, side: BattleConfig.Side): { BattleConfig.Unit }
	local templates: { BattleConfig.UnitTemplate } = {}
	for slot, fighter in snapshot.fighters do
		templates[slot] = fighter.template
	end
	-- Build both sides as hero squads so they start with the same roster technique and stun rules.
	local units = BattleConfig.buildSquad(templates, snapshot.squadLevel)
	local prefix = if side == "ally" then "a" else "e"
	for slot, unit in units do
		unit.side = side
		unit.uid = prefix .. slot
		unit.slot = slot
		unit.isBoss = false
	end
	return units
end

local function materializeForVersion(
	attacker: CrewDefenseSnapshot.Snapshot,
	defender: CrewDefenseSnapshot.Snapshot,
	rulesVersion: number
): (BattleConfig.Battle?, string?)
	local validAttacker, attackerErr = CrewDefenseSnapshot.validate(attacker)
	if not validAttacker then
		return nil, "invalidAttacker:" .. (attackerErr or "invalidRecord")
	end
	if validAttacker.rulesVersion ~= rulesVersion then
		return nil, "invalidAttacker:rulesVersionMismatch"
	end

	local validDefender, defenderErr = CrewDefenseSnapshot.validate(defender)
	if not validDefender then
		return nil, "invalidDefender:" .. (defenderErr or "invalidRecord")
	end
	if validDefender.rulesVersion ~= rulesVersion then
		return nil, "invalidDefender:rulesVersionMismatch"
	end

	local battle = BattleConfig.newBattle(buildSquad(validAttacker, "ally"), buildSquad(validDefender, "enemy"))
	battle.hooks = nil
	return battle
end

function CrewBattleRunner.materialize(
	attacker: CrewDefenseSnapshot.Snapshot,
	defender: CrewDefenseSnapshot.Snapshot
): (BattleConfig.Battle?, string?)
	return materializeForVersion(attacker, defender, CrewBattleRules.RULES_VERSION)
end

local function sideHp(battle: BattleConfig.Battle, side: BattleConfig.Side): number
	local hp = BattleConfig.sideHp(battle, side)
	return math.max(0, hp)
end

local function terminalResult(battle: BattleConfig.Battle, rulesVersion: number): BattleResult?
	local attackerHp = sideHp(battle, "ally")
	local defenderHp = sideHp(battle, "enemy")
	local outcome: Outcome
	local reason: Reason
	if attackerHp <= 0 and defenderHp <= 0 then
		outcome = "draw"
		reason = "doubleKO"
	else
		local sharedOutcome = BattleConfig.outcome(battle)
		if not sharedOutcome then
			return nil
		end
		outcome = if sharedOutcome == "victory" then "attackerWin" else "defenderWin"
		reason = "elimination"
	end
	return {
		outcome = outcome,
		reason = reason,
		rounds = battle.round,
		attackerHp = attackerHp,
		defenderHp = defenderHp,
		rulesVersion = rulesVersion,
	}
end

function CrewBattleRunner.resolve(input: ResolveInput, deps: ResolveDependencies?): (BattleResult?, string?)
	if type(input) ~= "table" or getmetatable(input :: any) ~= nil then
		return nil, "invalidInput"
	end
	local rulesVersion = if input.rulesVersion ~= nil then input.rulesVersion else CrewBattleRules.RULES_VERSION
	if not CrewBattleRules.isSupportedRulesVersion(rulesVersion) then
		return nil, "unsupportedRulesVersion"
	end
	local okRev, revErr = CrewBattleRules.checkCoreRevision()
	if not okRev then
		return nil, revErr or "coreRevisionMismatch"
	end
	local rng, seedErr = CrewBattleRules.createRng(input.seed)
	if not rng then
		return nil, seedErr or "invalidSeed"
	end
	local battle, battleErr = materializeForVersion(input.attacker, input.defender, rulesVersion)
	if not battle then
		return nil, battleErr
	end

	local actFn: Act = if deps and deps.act then deps.act else BattleConfig.act
	for round = 1, CrewBattleRules.MAX_ROUNDS do
		battle.round = round
		for _, actor in BattleConfig.turnOrder(battle) do
			if actor.hp <= 0 then
				continue
			end
			actFn(battle, actor, rng)
			local result = terminalResult(battle, rulesVersion)
			if result then
				return result
			end
		end
	end

	return {
		outcome = "draw",
		reason = "roundCap",
		rounds = CrewBattleRules.MAX_ROUNDS,
		attackerHp = sideHp(battle, "ally"),
		defenderHp = sideHp(battle, "enemy"),
		rulesVersion = rulesVersion,
	}
end

return table.freeze(CrewBattleRunner)
