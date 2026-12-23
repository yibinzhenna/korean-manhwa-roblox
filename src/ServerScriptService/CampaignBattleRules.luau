--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local BattleConfig = require(ReplicatedStorage.BattleConfig)
local Techniques = require(ReplicatedStorage.Shared.Techniques)

export type RuleId =
	"boxer_ring_tempo"
	| "lookism_crew_tag_in"
	| "unordinary_ability_surge"
	| "eleceed_lightning_step"
	| "tbate_aether_lattice"
	| "orv_scenario_directive"
	| "solo_shadow_wave"

local CampaignBattleRules = {}
local BOXER_PRESSURE_DAMAGE_MULTIPLIER = 1.15
local BOXER_RECOVERY_DAMAGE_MULTIPLIER = 1.15
local CREW_TAG_IN_DAMAGE_MULTIPLIER = 1.15
local ABILITY_SURGE_HP_THRESHOLD = 0.75
local ABILITY_SURGE_ENERGY = 25
local LIGHTNING_STEP_SPEED = 20
local AETHER_LATTICE_DAMAGE_MULTIPLIER = 0.85
local SHADOW_WAVE_DAMAGE_MULTIPLIER = 1.10

type CrewTagInPhase = "pending" | "active"
type AbilitySurgeCue = { targetUid: string, energyGained: number }
type ShadowWaveCue = { round: number, active: boolean, escortUids: { string } }
export type CueGetters = {
	aetherLattice: (() -> { targetUid: string, round: number, absorbed: boolean }?)?,
	scenarioDirective: (() -> { bossUid: string, targetUid: string }?)?,
	shadowWave: (() -> ShadowWaveCue?)?,
}

local function isShadowWaveRound(round: number): boolean
	return round == 3 or round == 6
end

local function isLivingCrewEscort(unit: BattleConfig.Unit): boolean
	return unit.side == "enemy" and unit.slot > 1 and not unit.isBoss and unit.hp > 0
end

local function weakestLivingAlly(battle: BattleConfig.Battle): BattleConfig.Unit?
	local canTarget = if battle.hooks then battle.hooks.canTarget else nil
	local weakest: BattleConfig.Unit? = nil
	local targetable: BattleConfig.Unit? = nil
	-- BattleConfig visits allies in squad order and keeps the first slot on ties.
	for _, unit in battle.units do
		if unit.side == "ally" and unit.hp > 0 then
			if not weakest or unit.hp < weakest.hp then
				weakest = unit
			end
			if (not canTarget or canTarget(unit)) and (not targetable or unit.hp < targetable.hp) then
				targetable = unit
			end
		end
	end
	-- Basic targeting falls back to all living allies if every ally is excluded.
	return targetable or weakest
end

local function attachCrewTagIn(battle: BattleConfig.Battle, boss: BattleConfig.Unit): () -> CrewTagInPhase?
	local hooks: BattleConfig.CombatHooks = battle.hooks or {}
	local tagInRound: number? = nil
	local onWound = hooks.onWound
	hooks.onWound = function(target, lost)
		if onWound then
			onWound(target, lost)
		end
		if target == boss and lost > 0 and boss.hp <= 0 and battle.round > 0 and not tagInRound then
			-- Wait until the next round so every surviving crew member gets the same window.
			tagInRound = battle.round + 1
		end
	end
	local modifyDamage = hooks.modifyDamage
	hooks.modifyDamage = function(actor, target, amount, isSkill)
		if battle.round == tagInRound and isLivingCrewEscort(actor) and target.side == "ally" then
			amount *= CREW_TAG_IN_DAMAGE_MULTIPLIER
		end
		return if modifyDamage then modifyDamage(actor, target, amount, isSkill) else amount
	end
	battle.hooks = hooks

	return function()
		if not tagInRound or battle.round > tagInRound or BattleConfig.outcome(battle) then
			return nil
		end
		for _, unit in battle.units do
			if isLivingCrewEscort(unit) then
				return if battle.round == tagInRound then "active" else "pending"
			end
		end
		return nil
	end
end

function CampaignBattleRules.attach(
	battle: BattleConfig.Battle,
	ruleId: RuleId?,
	onAbilitySurge: ((AbilitySurgeCue) -> ())?,
	cueGetters: CueGetters?
)
	if
		ruleId ~= "boxer_ring_tempo"
		and ruleId ~= "lookism_crew_tag_in"
		and ruleId ~= "unordinary_ability_surge"
		and ruleId ~= "eleceed_lightning_step"
		and ruleId ~= "tbate_aether_lattice"
		and ruleId ~= "orv_scenario_directive"
		and ruleId ~= "solo_shadow_wave"
	then
		return
	end

	-- Campaign enemy construction puts the act boss in slot one, including Acts 1–5.
	local boss = battle.byUid.e1
	if not boss or boss.side ~= "enemy" or not boss.isBoss then
		return
	end
	if ruleId == "orv_scenario_directive" then
		if string.sub(boss.id, 1, 4) ~= "orv_" then
			return
		end
		local function directiveActive(): boolean
			return battle.round == 1
		end
		local hooks: BattleConfig.CombatHooks = battle.hooks or {}
		local preferWeakest = hooks.preferWeakestBasicTarget
		hooks.preferWeakestBasicTarget = function(actor)
			if preferWeakest and preferWeakest(actor) then
				return true
			end
			return actor == boss and directiveActive()
		end
		battle.hooks = hooks
		if cueGetters then
			cueGetters.scenarioDirective = function()
				local target = if boss.hp > 0 and directiveActive() then weakestLivingAlly(battle) else nil
				return if target then { bossUid = boss.uid, targetUid = target.uid } else nil
			end
		end
		return
	end
	if ruleId == "tbate_aether_lattice" then
		if string.sub(boss.id, 1, 6) ~= "tbate_" then
			return
		end
		local hooks: BattleConfig.CombatHooks = battle.hooks or {}
		local modifyDamage = hooks.modifyDamage
		local absorbedRound = 0
		local function latticeRound(round: number): boolean
			return round == 2 or round == 4
		end
		hooks.modifyDamage = function(actor, target, amount, isSkill)
			local round = battle.round
			if target == boss and actor.side == "ally" and absorbedRound ~= round and latticeRound(round) then
				absorbedRound = round
				amount *= AETHER_LATTICE_DAMAGE_MULTIPLIER
			end
			return if modifyDamage then modifyDamage(actor, target, amount, isSkill) else amount
		end
		battle.hooks = hooks
		if cueGetters then
			cueGetters.aetherLattice = function()
				local round = battle.round
				return if boss.hp > 0 and latticeRound(round)
					then { targetUid = boss.uid, round = round, absorbed = absorbedRound == round }
					else nil
			end
		end
		return
	end
	if ruleId == "eleceed_lightning_step" then
		if string.sub(boss.id, 1, 8) ~= "eleceed_" then
			return
		end
		local function lightningStepActive(): boolean
			return boss.hp > 0 and (battle.round == 1 or battle.round == 3)
		end
		local hooks: BattleConfig.CombatHooks = battle.hooks or {}
		local modifyTurnSpeed = hooks.modifyTurnSpeed
		hooks.modifyTurnSpeed = function(unit, speed)
			if modifyTurnSpeed then
				speed = modifyTurnSpeed(unit, speed)
			end
			if unit == boss and lightningStepActive() then
				speed += LIGHTNING_STEP_SPEED
			end
			return speed
		end
		battle.hooks = hooks
		return nil,
			function()
				return if lightningStepActive()
					then { targetUid = boss.uid, speedBonus = LIGHTNING_STEP_SPEED }
					else nil
			end
	end
	if ruleId == "unordinary_ability_surge" then
		if string.sub(boss.id, 1, 6) ~= "unord_" then
			return
		end
		local hooks: BattleConfig.CombatHooks = battle.hooks or {}
		local onWound = hooks.onWound
		local surged = false
		local threshold = boss.maxHp * ABILITY_SURGE_HP_THRESHOLD
		hooks.onWound = function(target, lost)
			if onWound then
				onWound(target, lost)
			end
			if
				not surged
				and battle.round > 0
				and target == boss
				and target.hp > 0
				and target.hp <= threshold
				and target.hp + lost > threshold
			then
				surged = true
				local previousEnergy = target.energy
				target.energy = Techniques.gain(previousEnergy, ABILITY_SURGE_ENERGY)
				if onAbilitySurge then
					onAbilitySurge({ targetUid = target.uid, energyGained = target.energy - previousEnergy })
				end
			end
		end
		battle.hooks = hooks
		return
	end
	if ruleId == "lookism_crew_tag_in" then
		return if string.sub(boss.id, 1, 8) == "lookism_" then attachCrewTagIn(battle, boss) else nil
	end
	local shadowEscorts: { [BattleConfig.Unit]: boolean } = {}
	if ruleId == "solo_shadow_wave" then
		if boss.id ~= "sl_jinwoo" then
			return
		end
		for _, unit in battle.units do
			if unit.side == "enemy" and unit.slot >= 2 and unit.slot <= 5 and not unit.isBoss then
				shadowEscorts[unit] = true
			end
		end
	end

	local hooks: BattleConfig.CombatHooks = battle.hooks or {}
	local modifyDamage = hooks.modifyDamage
	hooks.modifyDamage = function(actor, target, amount, isSkill)
		if ruleId == "boxer_ring_tempo" and battle.round > 0 then
			if battle.round % 2 == 1 and actor == boss and target.side == "ally" then
				amount *= BOXER_PRESSURE_DAMAGE_MULTIPLIER
			elseif battle.round % 2 == 0 and target == boss and actor.side == "ally" then
				amount *= BOXER_RECOVERY_DAMAGE_MULTIPLIER
			end
		elseif
			ruleId == "solo_shadow_wave"
			and isShadowWaveRound(battle.round)
			and boss.hp > 0
			and shadowEscorts[actor]
			and actor.hp > 0
			and target.side == "ally"
		then
			amount *= SHADOW_WAVE_DAMAGE_MULTIPLIER
		end
		-- Scale before the passive hook, which can split damage with a backline guard.
		return if modifyDamage then modifyDamage(actor, target, amount, isSkill) else amount
	end
	battle.hooks = hooks
	if ruleId == "solo_shadow_wave" and cueGetters then
		cueGetters.shadowWave = function()
			local round = battle.round
			local active = isShadowWaveRound(round)
			-- Warn one round ahead. Both states require Jinwoo and at least one living escort.
			if boss.hp <= 0 or not (active or isShadowWaveRound(round + 1)) then
				return nil
			end
			local escortUids: { string } = {}
			for _, unit in battle.units do
				if shadowEscorts[unit] and unit.hp > 0 then
					table.insert(escortUids, unit.uid)
				end
			end
			if #escortUids == 0 then
				return nil
			end
			local cue: ShadowWaveCue = { round = round, active = active, escortUids = escortUids }
			return cue
		end
	end
end

return CampaignBattleRules
