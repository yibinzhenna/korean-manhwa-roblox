--!strict
-- Pure hero passive resolution for server-authoritative combat.
-- Holds no Roblox service or Player references; operates only on BattleConfig
-- units/battles and HeroRoster passive definitions.

local BattleConfig = require(script.Parent.Parent.BattleConfig)
local HeroRoster = require(script.Parent.Parent.HeroRoster)
local Techniques = require(script.Parent.Techniques)

type Unit = BattleConfig.Unit
type Battle = BattleConfig.Battle
type Action = BattleConfig.Action
type Hit = BattleConfig.Hit
type PassiveSkill = HeroRoster.PassiveSkill

export type ActivePassive = {
	ownerUid: string,
	ownerSlot: number,
	ownerFaction: string,
	def: PassiveSkill,
}

export type PoisonState = {
	turns: number,
	dmg: number,
}

export type PassiveState = {
	byOwner: { [string]: { ActivePassive } },
	all: { ActivePassive },
	baseAtk: { [string]: number },
	baseDef: { [string]: number },
	baseSpd: { [string]: number },
	appliedAtk: { [string]: number },
	appliedDef: { [string]: number },
	appliedSpd: { [string]: number },
	appliedAtkMult: { [string]: number },
	appliedDefMult: { [string]: number },
	appliedSpdMult: { [string]: number },
	poison: { [string]: PoisonState },
	defShred: { [string]: { turns: number, pct: number } },
	spdBuff: { [string]: { turns: number, pct: number } },
	roundHitTaken: { [string]: boolean },
	controlImmuneUsed: { [string]: boolean },
	teamSaveUsed: boolean,
}

local HeroPassives = {}

HeroPassives.MAX_PASSIVE_CRIT_RATE = 0.10
HeroPassives.MAX_EXTRA_ACTIONS_PER_TURN = 5

-- Extra static stat bonuses from outside the roster (經脈 meridians for the whole squad, 武學秘笈 manuals per
-- hero id). Fractions, added to the stat passives' percentages. Build one with `sanitizeBonus`.
export type StatBonus = { atk: number, hp: number, def: number, spd: number }
export type SquadBonus = { team: StatBonus, byHero: { [string]: StatBonus } }

-- Server-set player attribute holding a SquadBonus as JSON: written by the Cultivation service, read by
-- AutoBattleService.
HeroPassives.BONUS_ATTRIBUTE = "MurimCultivationBonus"
-- No single stat of a SquadBonus entry is ever read above this.
HeroPassives.MAX_BONUS_PCT = 0.05

local function readStatBonus(raw: any): StatBonus
	local bonus: StatBonus = { atk = 0, hp = 0, def = 0, spd = 0 }
	if type(raw) == "table" then
		for stat in bonus do
			local value = raw[stat]
			if type(value) == "number" and value == value then
				bonus[stat] = math.clamp(value, 0, HeroPassives.MAX_BONUS_PCT)
			end
		end
	end
	return bonus
end

-- Reads an untyped bonus (e.g. decoded JSON): anything missing or malformed counts as no bonus.
function HeroPassives.sanitizeBonus(raw: any): SquadBonus
	local bonus: SquadBonus = { team = readStatBonus(if type(raw) == "table" then raw.team else nil), byHero = {} }
	if type(raw) == "table" and type(raw.byHero) == "table" then
		for heroId, entry in raw.byHero do
			if type(heroId) == "string" then
				bonus.byHero[heroId] = readStatBonus(entry)
			end
		end
	end
	return bonus
end

local function newState(): PassiveState
	return {
		byOwner = {},
		all = {},
		baseAtk = {},
		baseDef = {},
		baseSpd = {},
		appliedAtk = {},
		appliedDef = {},
		appliedSpd = {},
		appliedAtkMult = {},
		appliedDefMult = {},
		appliedSpdMult = {},
		poison = {},
		defShred = {},
		spdBuff = {},
		roundHitTaken = {},
		controlImmuneUsed = {},
		teamSaveUsed = false,
	}
end

local function slotRow(slot: number): number
	if slot <= 2 then
		return 1
	elseif slot <= 4 then
		return 2
	end
	return 3
end

local function isAllyAlive(battle: Battle, uid: string): boolean
	local u = battle.byUid[uid]
	return u ~= nil and u.hp > 0
end

-- Applies static stat passives and start-of-battle resources (start_energy,
-- battle_shield) for every passive with unlockLevel <= the hero's current level.
function HeroPassives.applyToSquad(
	allies: { Unit },
	heroLevels: { [string]: number },
	fallbackLevel: number,
	bonus: SquadBonus?
): PassiveState
	local pstate = newState()

	for _, ally in allies do
		local hero = HeroRoster.getHero(ally.id)
		if not hero then
			continue
		end
		local level = heroLevels[ally.id] or fallbackLevel
		local list: { ActivePassive } = {}
		for _, p in hero.passives do
			if p.unlockLevel <= level then
				local entry: ActivePassive = {
					ownerUid = ally.uid,
					ownerSlot = ally.slot,
					ownerFaction = hero.faction,
					def = p,
				}
				table.insert(list, entry)
				table.insert(pstate.all, entry)
			end
		end
		pstate.byOwner[ally.uid] = list
	end

	-- Static stat multipliers (additive per stat).
	for _, ally in allies do
		local hero = HeroRoster.getHero(ally.id)
		local allyFaction = if hero then hero.faction else ally.faction
		local atkPct, hpPct, defPct, spdPct = 0, 0, 0, 0
		if bonus then
			for _, extra in { bonus.team, bonus.byHero[ally.id] } do
				atkPct += extra.atk
				hpPct += extra.hp
				defPct += extra.def
				spdPct += extra.spd
			end
		end

		for _, entry in pstate.all do
			local p = entry.def
			if not p.stat or not p.pct then
				continue
			end
			local scope = p.scope or "self"
			local applies = false
			if scope == "self" then
				applies = entry.ownerUid == ally.uid
			elseif scope == "ally" then
				applies = true
			elseif scope == "faction" then
				applies = allyFaction == entry.ownerFaction
			elseif scope == "front" then
				applies = ally.slot <= 2
			end
			if applies then
				if p.stat == "atk" then
					atkPct += p.pct
				elseif p.stat == "hp" then
					hpPct += p.pct
				elseif p.stat == "def" then
					defPct += p.pct
				elseif p.stat == "spd" then
					spdPct += p.pct
				end
			end
		end

		if hpPct > 0 then
			ally.maxHp = math.max(1, math.floor(ally.maxHp * (1 + hpPct)))
			ally.hp = ally.maxHp
		end
		if atkPct > 0 then
			ally.atk = math.max(1, math.floor(ally.atk * (1 + atkPct)))
		end
		if defPct > 0 then
			ally.def = math.max(0, math.floor(ally.def * (1 + defPct)))
		end
		if spdPct > 0 then
			ally.spd = math.max(1, math.floor(ally.spd * (1 + spdPct)))
		end
	end

	-- Start-of-battle resources: start_energy, stun_immune, and battle_shield.
	for _, entry in pstate.all do
		local p = entry.def
		if p.effect == "start_energy" and p.value then
			for _, ally in allies do
				if ally.uid == entry.ownerUid then
					local tech = Techniques.get(ally.id, false)
					if tech then
						ally.energy = math.min(tech.energyCost, math.floor(tech.energyCost * p.value))
					end
				end
			end
		elseif p.effect == "stun_immune" then
			for _, ally in allies do
				if ally.uid == entry.ownerUid then
					ally.stunGuard = math.max(ally.stunGuard, Techniques.UNBLINKING_GUARD)
				end
			end
		elseif p.effect == "battle_shield" and p.value then
			local ownerMaxHp = 0
			for _, ally in allies do
				if ally.uid == entry.ownerUid then
					ownerMaxHp = ally.maxHp
					break
				end
			end
			local shieldAmt = math.floor(ownerMaxHp * p.value)
			if shieldAmt > 0 then
				for _, ally in allies do
					if p.scope == "ally" or ally.uid == entry.ownerUid then
						ally.shield = math.max(ally.shield, shieldAmt)
					end
				end
			end
		end
	end

	return pstate
end

-- Returns the total fractional healing bonus (heal_power on caster + heal_received on target).
local function healBonusPct(battle: Battle, pstate: PassiveState, caster: Unit, target: Unit): number
	local bonus = 0
	local targetRatio = target.hp / math.max(1, target.maxHp)
	for _, entry in pstate.all do
		local p = entry.def
		if p.effect == "heal_power" and p.value and entry.ownerUid == caster.uid then
			if not p.threshold or targetRatio < p.threshold then
				bonus += p.value
			end
		elseif
			p.effect == "heal_received"
			and p.value
			and target.side == "ally"
			and isAllyAlive(battle, entry.ownerUid)
		then
			if p.scope == "ally" or entry.ownerUid == target.uid then
				bonus += p.value
			end
		end
	end
	return bonus
end

-- Preserves any external in-battle stat mutation (e.g. boss rage or technique buffs)
-- by folding unexpected diffs into base stats before re-applying dynamic passive multipliers.
function HeroPassives.syncDynamicStats(battle: Battle, pstate: PassiveState)
	local livingAllies = 0
	local anyAllyBelowHalf = false
	local factionCounts: { [string]: number } = {}
	for _, u in battle.units do
		if u.side == "ally" then
			local hero = HeroRoster.getHero(u.id)
			local fac = if hero then hero.faction else u.faction
			factionCounts[fac] = (factionCounts[fac] or 0) + 1
			if u.hp > 0 then
				livingAllies += 1
				if u.hp / math.max(1, u.maxHp) < 0.5 then
					anyAllyBelowHalf = true
				end
			end
		end
	end

	local poisonWeaken = 0
	for _, entry in pstate.all do
		if entry.def.effect == "poison_weaken" and entry.def.value and isAllyAlive(battle, entry.ownerUid) then
			poisonWeaken = math.max(poisonWeaken, entry.def.value)
		end
	end

	for _, u in battle.units do
		local uid = u.uid
		-- Detect external mutations (such as boss rage) and preserve them in base stats.
		if pstate.appliedAtk[uid] ~= nil and u.atk ~= pstate.appliedAtk[uid] then
			local prevMult = pstate.appliedAtkMult[uid] or 1
			pstate.baseAtk[uid] = math.max(1, math.floor(u.atk / math.max(0.1, prevMult) + 0.5))
		end
		if pstate.appliedDef[uid] ~= nil and u.def ~= pstate.appliedDef[uid] then
			local prevMult = pstate.appliedDefMult[uid] or 1
			pstate.baseDef[uid] = math.max(0, math.floor(u.def / math.max(0.1, prevMult) + 0.5))
		end
		if pstate.appliedSpd[uid] ~= nil and u.spd ~= pstate.appliedSpd[uid] then
			local prevMult = pstate.appliedSpdMult[uid] or 1
			pstate.baseSpd[uid] = math.max(1, math.floor(u.spd / math.max(0.1, prevMult) + 0.5))
		end

		local atkMult, defMult, spdMult = 1.0, 1.0, 1.0
		if u.side == "ally" then
			local owned = pstate.byOwner[uid]
			if owned then
				local hpRatio = u.hp / math.max(1, u.maxHp)
				for _, entry in owned do
					local p = entry.def
					if p.effect == "low_hp_atk" and p.value and p.threshold and hpRatio < p.threshold then
						atkMult += p.value
					elseif p.effect == "missing_hp_atk" and p.value then
						atkMult += math.floor((1 - hpRatio) * 10 + 1e-9) * p.value
					elseif p.effect == "dominion_atk" and p.value and p.threshold then
						if (factionCounts[entry.ownerFaction] or 0) >= p.threshold then
							atkMult += p.value
						end
					elseif
						p.value
						and (
							(p.effect == "high_hp_def" and p.threshold and hpRatio >= p.threshold)
							or (p.effect == "ally_low_hp_def" and anyAllyBelowHalf)
						)
					then
						defMult += p.value
					elseif p.effect == "def_per_ally" and p.value then
						defMult += p.value * livingAllies
					elseif p.effect == "first_turn_spd" and p.value and battle.round <= 1 then
						spdMult += p.value
					end
				end
			end
			local sb = pstate.spdBuff[uid]
			if sb and sb.turns > 0 then
				spdMult += sb.pct
			end
		else
			if pstate.poison[uid] and pstate.poison[uid].turns > 0 and poisonWeaken > 0 then
				atkMult *= math.max(0.2, 1 - poisonWeaken)
			end
			local ds = pstate.defShred[uid]
			if ds and ds.turns > 0 then
				defMult *= math.max(0.2, 1 - ds.pct)
			end
		end

		local newAtk = math.max(1, math.floor((pstate.baseAtk[uid] or u.atk) * atkMult))
		local newDef = math.max(0, math.floor((pstate.baseDef[uid] or u.def) * defMult))
		local newSpd = math.max(1, math.floor((pstate.baseSpd[uid] or u.spd) * spdMult))

		u.atk = newAtk
		u.def = newDef
		u.spd = newSpd
		pstate.appliedAtk[uid] = newAtk
		pstate.appliedDef[uid] = newDef
		pstate.appliedSpd[uid] = newSpd
		pstate.appliedAtkMult[uid] = atkMult
		pstate.appliedDefMult[uid] = defMult
		pstate.appliedSpdMult[uid] = spdMult
	end
end

-- Records unit baselines and attaches BattleConfig.CombatHooks so dodge,
-- untargetability, crit, ignore-DEF, damage reduction, guard redirection,
-- healing bonuses, and fatal-saves execute at the source inside BattleConfig.
function HeroPassives.attach(battle: Battle, pstate: PassiveState)
	for _, u in battle.units do
		pstate.baseAtk[u.uid] = u.atk
		pstate.baseDef[u.uid] = u.def
		pstate.baseSpd[u.uid] = u.spd
		pstate.appliedAtk[u.uid] = u.atk
		pstate.appliedDef[u.uid] = u.def
		pstate.appliedSpd[u.uid] = u.spd
		pstate.appliedAtkMult[u.uid] = 1
		pstate.appliedDefMult[u.uid] = 1
		pstate.appliedSpdMult[u.uid] = 1
	end

	battle.hooks = {
		canTarget = function(target: Unit): boolean
			if battle.round == 1 and target.side == "ally" then
				local owned = pstate.byOwner[target.uid]
				if owned then
					for _, entry in owned do
						if entry.def.effect == "first_turn_untargetable" then
							return false
						end
					end
				end
			end
			return true
		end,

		shouldDodge = function(_actor: Unit, target: Unit, random: () -> number): boolean
			if target.side ~= "ally" then
				return false
			end
			local owned = pstate.byOwner[target.uid]
			if not owned then
				return false
			end
			local dodgeChance = 0
			for _, entry in owned do
				local p = entry.def
				if
					p.value
					and (
						p.effect == "dodge"
						or (p.effect == "first_hit_dodge" and not pstate.roundHitTaken[target.uid])
					)
				then
					dodgeChance += p.value
				end
			end
			pstate.roundHitTaken[target.uid] = true
			return dodgeChance > 0 and random() < math.min(0.6, dodgeChance)
		end,

		modifyDef = function(actor: Unit, _target: Unit, def: number): number
			if actor.side ~= "ally" then
				return def
			end
			local owned = pstate.byOwner[actor.uid]
			if not owned then
				return def
			end
			local ignoreDef = 0
			for _, entry in owned do
				if entry.def.effect == "ignore_def" and entry.def.value then
					ignoreDef = math.max(ignoreDef, entry.def.value)
				end
			end
			return if ignoreDef > 0 then math.floor(def * (1 - ignoreDef)) else def
		end,

		bonusCritRate = function(actor: Unit): number
			if actor.side ~= "ally" then
				return 0
			end
			local bonus = 0
			for _, entry in pstate.all do
				local p = entry.def
				if p.effect == "crit_rate" and p.value and isAllyAlive(battle, entry.ownerUid) then
					if p.scope == "ally" or entry.ownerUid == actor.uid then
						bonus += p.value
					end
				end
			end
			return math.min(HeroPassives.MAX_PASSIVE_CRIT_RATE, bonus)
		end,

		bonusCritDamage = function(actor: Unit): number
			if actor.side ~= "ally" then
				return 0
			end
			local owned = pstate.byOwner[actor.uid]
			if not owned then
				return 0
			end
			local bonus = 0
			for _, entry in owned do
				if entry.def.effect == "crit_damage" and entry.def.value then
					bonus += entry.def.value
				end
			end
			return bonus
		end,

		modifyDamage = function(actor: Unit, target: Unit, amount: number, isSkill: boolean): number
			local mult = 1.0

			if actor.side == "ally" then
				local owned = pstate.byOwner[actor.uid]
				if owned then
					for _, entry in owned do
						local p = entry.def
						if
							p.value
							and ((p.effect == "skill_damage" and isSkill) or (p.effect == "boss_atk" and target.isBoss))
						then
							mult += p.value
						elseif p.effect == "ignore_def" and p.value and isSkill and target.def > 0 then
							-- Techniques.resolve already used target.def; scale by the ignore-DEF ratio.
							local reducedDef = target.def * (1 - p.value)
							mult *= (actor.atk + target.def) / math.max(1, actor.atk + reducedDef)
						elseif p.effect == "execute_below" and p.value then
							local hpRatio = target.hp / math.max(1, target.maxHp)
							if hpRatio < p.value then
								if target.isBoss then
									mult += p.value
								else
									return target.hp + target.shield
								end
							end
						end
					end
				end
			end

			local adjusted = amount * mult

			if target.side == "ally" then
				local reduce = 0
				for _, entry in pstate.all do
					local p = entry.def
					if p.effect == "behind_dmg_reduce" and p.value and isAllyAlive(battle, entry.ownerUid) then
						if slotRow(target.slot) > slotRow(entry.ownerSlot) then
							reduce = math.max(reduce, p.value)
						end
					end
				end
				if reduce > 0 then
					adjusted *= (1 - reduce)
				end

				-- Backline guard redirects a share of damage aimed at back-line allies through BattleConfig.wound.
				if target.slot > 2 then
					for _, entry in pstate.all do
						local p = entry.def
						if p.effect == "guard_backline" and p.value and isAllyAlive(battle, entry.ownerUid) then
							local guard = battle.byUid[entry.ownerUid]
							if guard and guard.uid ~= target.uid then
								local share = math.floor(adjusted * p.value)
								if share > 0 then
									BattleConfig.wound(battle, guard, share, true)
									adjusted -= share
								end
								break
							end
						end
					end
				end
			end

			return math.max(1, adjusted)
		end,

		modifyHeal = function(actor: Unit, target: Unit, amount: number): number
			local bonus = healBonusPct(battle, pstate, actor, target)
			return if bonus > 0 then amount * (1 + bonus) else amount
		end,

		onWound = function(target: Unit, _lost: number)
			if target.side ~= "ally" or target.hp > 0 or pstate.teamSaveUsed then
				return
			end
			-- Cap fatal-saves and revives to once per battle team-wide so they cannot stack.
			local owned = pstate.byOwner[target.uid]
			if owned then
				for _, entry in owned do
					local p = entry.def
					if p.effect == "survive_fatal" then
						pstate.teamSaveUsed = true
						target.hp = 1
						return
					elseif p.effect == "revive_self" and p.value then
						pstate.teamSaveUsed = true
						target.hp = math.max(1, math.floor(target.maxHp * p.value))
						target.energy = 0
						return
					end
				end
			end
			for _, entry in pstate.all do
				local p = entry.def
				if p.effect == "survive_fatal" and p.scope == "ally" and isAllyAlive(battle, entry.ownerUid) then
					pstate.teamSaveUsed = true
					target.hp = 1
					return
				elseif p.effect == "revive_ally" and p.value and isAllyAlive(battle, entry.ownerUid) then
					pstate.teamSaveUsed = true
					target.hp = math.max(1, math.floor(target.maxHp * p.value))
					target.energy = 0
					return
				end
			end
		end,
	}
end

function HeroPassives.onRoundStart(battle: Battle, pstate: PassiveState)
	table.clear(pstate.roundHitTaken)
	HeroPassives.syncDynamicStats(battle, pstate)
end

-- Runs start-of-turn passive effects (turn_regen, poison tick, debuff timers).
-- Returns (skipTurn, poisonHitOrNil, preHpSnapshot).
function HeroPassives.beforeAct(
	battle: Battle,
	pstate: PassiveState,
	actor: Unit
): (boolean, Hit?, { [string]: number })
	HeroPassives.syncDynamicStats(battle, pstate)

	if actor.side == "ally" and actor.hp > 0 then
		local owned = pstate.byOwner[actor.uid]
		if owned then
			for _, entry in owned do
				local p = entry.def
				if p.effect == "turn_regen" and p.value then
					local bonus = healBonusPct(battle, pstate, actor, actor)
					local heal = math.max(1, math.floor(actor.maxHp * p.value * (1 + bonus)))
					actor.hp = math.min(actor.maxHp, actor.hp + heal)
				end
			end
		end
	end

	local poisonHit: Hit? = nil
	local poison = pstate.poison[actor.uid]
	if poison and poison.turns > 0 and actor.hp > 0 then
		poison.turns -= 1
		local lost = BattleConfig.wound(battle, actor, poison.dmg, true)
		poisonHit = { target = actor.uid, amount = lost, crit = false, hp = actor.hp }
		if poison.turns <= 0 then
			pstate.poison[actor.uid] = nil
		end
		if actor.hp <= 0 then
			return true, poisonHit, {}
		end
	end

	local ds = pstate.defShred[actor.uid]
	if ds then
		ds.turns -= 1
		if ds.turns <= 0 then
			pstate.defShred[actor.uid] = nil
		end
	end
	local sb = pstate.spdBuff[actor.uid]
	if sb then
		sb.turns -= 1
		if sb.turns <= 0 then
			pstate.spdBuff[actor.uid] = nil
		end
	end

	-- Snapshot HP before BattleConfig.act for kill detection.
	local preHp: { [string]: number } = {}
	for _, u in battle.units do
		preHp[u.uid] = u.hp
	end

	return false, poisonHit, preHp
end

-- Runs post-action passive effects (double-hit echo, AoE splash, lifesteal,
-- poison/shred application, crit SPD buff, skill heal/refund, kill heal/extra turn,
-- control immunity, and melee/damage reflect). Routes all extra damage through
-- BattleConfig.wound so shields, energy, and fatal-saves apply uniformly.
function HeroPassives.afterAct(
	battle: Battle,
	pstate: PassiveState,
	actor: Unit,
	action: Action,
	preHp: { [string]: number }
): boolean
	local extraAction = false
	local isSkill = action.kind == "technique" or action.kind == "interrupt"

	if actor.side == "ally" then
		local owned = pstate.byOwner[actor.uid]
		if owned then
			local lifestealPct = 0
			local poisonPct, poisonTurns = 0, 2
			local shredPct, shredTurns = 0, 2
			local critSpdPct, critSpdTurns = 0, 3
			local doubleHitPct = 0
			local aoeSkillPct = 0
			local skillHealPct = 0
			local energyRefundPct = 0
			local killHealPct = 0
			local killExtra = false

			for _, entry in owned do
				local p = entry.def
				if p.effect == "lifesteal" and p.value then
					lifestealPct += p.value
				elseif p.effect == "hit_poison" and p.value then
					poisonPct = math.max(poisonPct, p.value)
					poisonTurns = p.turns or 2
				elseif p.effect == "hit_shred_def" and p.value then
					shredPct = math.max(shredPct, p.value)
					shredTurns = p.turns or 2
				elseif p.effect == "crit_spd" and p.value then
					critSpdPct = math.max(critSpdPct, p.value)
					critSpdTurns = p.turns or 3
				elseif p.effect == "skill_double_hit" and p.value then
					doubleHitPct = math.max(doubleHitPct, p.value)
				elseif p.effect == "skill_aoe" and p.value then
					aoeSkillPct = math.max(aoeSkillPct, p.value)
				elseif p.effect == "skill_heal_allies" and p.value then
					skillHealPct += p.value
				elseif p.effect == "skill_energy_refund" and p.value then
					energyRefundPct = math.max(energyRefundPct, p.value)
				elseif p.effect == "kill_heal" and p.value then
					killHealPct += p.value
				elseif p.effect == "kill_extra_action" then
					killExtra = true
				end
			end

			-- Active skill extra hits (echo / splash) routed through BattleConfig.wound.
			if isSkill and #action.hits > 0 then
				if doubleHitPct > 0 then
					local extraHits: { Hit } = {}
					for _, hit in action.hits do
						local t = battle.byUid[hit.target]
						if t and t.hp > 0 and hit.amount > 0 then
							local echoDmg = math.max(1, math.floor(hit.amount * doubleHitPct))
							local lost = BattleConfig.wound(battle, t, echoDmg)
							table.insert(extraHits, { target = t.uid, amount = lost, crit = false, hp = t.hp })
						end
					end
					for _, eh in extraHits do
						table.insert(action.hits, eh)
					end
				end
				if aoeSkillPct > 0 then
					local hitSet: { [string]: boolean } = {}
					for _, hit in action.hits do
						hitSet[hit.target] = true
					end
					for _, foe in battle.units do
						if foe.side == "enemy" and foe.hp > 0 and not hitSet[foe.uid] then
							-- Compute splash from actor ATK vs each foe's DEF (not the primary hit's overkill cap).
							local splashDmg = math.max(
								1,
								math.floor(BattleConfig.damage(actor.atk, foe.def, 0.5, false) * aoeSkillPct)
							)
							local lost = BattleConfig.wound(battle, foe, splashDmg)
							table.insert(action.hits, { target = foe.uid, amount = lost, crit = false, hp = foe.hp })
						end
					end
				end
			end

			-- Per-hit effects: lifesteal, poison, DEF shred, crit SPD buff.
			local totalDmg = 0
			local hadCrit = false
			for _, hit in action.hits do
				local t = battle.byUid[hit.target]
				if not t or t.side == actor.side then
					continue
				end
				totalDmg += hit.amount
				if hit.crit then
					hadCrit = true
				end
				if hit.amount > 0 and t.hp > 0 then
					if poisonPct > 0 then
						local poisonAmp = 1.0
						for _, e in pstate.all do
							if e.def.effect == "poison_amp" and e.def.value and isAllyAlive(battle, e.ownerUid) then
								poisonAmp += e.def.value
							end
						end
						-- Poison scales through target DEF so it stays bounded across stages.
						local dotDmg = math.max(
							1,
							math.floor(BattleConfig.damage(actor.atk, t.def, 0.5, false) * poisonPct * poisonAmp)
						)
						local existing = pstate.poison[t.uid]
						if not existing or dotDmg >= existing.dmg then
							pstate.poison[t.uid] = { turns = poisonTurns, dmg = dotDmg }
						else
							existing.turns = math.max(existing.turns, poisonTurns)
						end
					end
					if shredPct > 0 then
						pstate.defShred[t.uid] = { turns = shredTurns, pct = shredPct }
					end
				end
			end

			if lifestealPct > 0 and totalDmg > 0 and actor.hp > 0 then
				local bonus = healBonusPct(battle, pstate, actor, actor)
				local heal = math.max(1, math.floor(totalDmg * lifestealPct * (1 + bonus)))
				actor.hp = math.min(actor.maxHp, actor.hp + heal)
			end
			if hadCrit and critSpdPct > 0 then
				pstate.spdBuff[actor.uid] = { turns = critSpdTurns, pct = critSpdPct }
			end

			if isSkill then
				if skillHealPct > 0 then
					for _, ally in battle.units do
						if ally.side == "ally" and ally.hp > 0 then
							local bonus = healBonusPct(battle, pstate, actor, ally)
							local heal = math.max(1, math.floor(ally.maxHp * skillHealPct * (1 + bonus)))
							ally.hp = math.min(ally.maxHp, ally.hp + heal)
						end
					end
				end
				if energyRefundPct > 0 then
					local tech = Techniques.get(actor.id, false)
					if tech then
						actor.energy =
							math.min(tech.energyCost, actor.energy + math.floor(tech.energyCost * energyRefundPct))
					end
				end
			end

			local kills = 0
			for _, u in battle.units do
				if u.side == "enemy" and (preHp[u.uid] or 0) > 0 and u.hp <= 0 then
					kills += 1
				end
			end
			if kills > 0 then
				if killHealPct > 0 and actor.hp > 0 then
					local bonus = healBonusPct(battle, pstate, actor, actor)
					local heal = math.max(1, math.floor(actor.maxHp * killHealPct * kills * (1 + bonus)))
					actor.hp = math.min(actor.maxHp, actor.hp + heal)
				end
				if killExtra and actor.hp > 0 then
					extraAction = true
				end
			end
		end
	else
		-- Enemy acted: first_control_immune (across all allies, including non-damaging stuns) and reflect.
		for _, ally in battle.units do
			if ally.side == "ally" and ally.stun > 0 and not pstate.controlImmuneUsed[ally.uid] then
				local owned = pstate.byOwner[ally.uid]
				if owned then
					for _, entry in owned do
						if entry.def.effect == "first_control_immune" then
							pstate.controlImmuneUsed[ally.uid] = true
							ally.stun = 0
							break
						end
					end
				end
			end
		end

		local reflectedHits: { Hit } = {}
		for _, hit in action.hits do
			local target = battle.byUid[hit.target]
			if not target or target.side ~= "ally" then
				continue
			end
			local owned = pstate.byOwner[target.uid]
			if not owned then
				continue
			end

			if hit.amount > 0 and actor.hp > 0 then
				local reflectPct = 0
				for _, entry in owned do
					local p = entry.def
					if
						p.value
						and (p.effect == "reflect_damage" or (p.effect == "reflect_melee" and actor.role ~= "ranged"))
					then
						reflectPct += p.value
					end
				end
				if reflectPct > 0 then
					local refDmg = math.max(1, math.floor(hit.amount * reflectPct))
					local refLost = BattleConfig.wound(battle, actor, refDmg, true)
					if refLost > 0 then
						table.insert(
							reflectedHits,
							{ target = actor.uid, amount = refLost, crit = false, hp = actor.hp }
						)
					end
				end
			end
		end
		for _, rhit in reflectedHits do
			table.insert(action.hits, rhit)
		end
	end

	HeroPassives.syncDynamicStats(battle, pstate)
	return extraAction
end

return HeroPassives
