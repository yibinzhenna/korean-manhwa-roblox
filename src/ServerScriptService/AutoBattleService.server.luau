--!strict

--[[
	Server-authoritative 5v5 auto-battler.
	Idle mode cycles mob waves at the player's current stage; Story mode fights the stage boss squad
	with a round cap. Every hit is resolved here and streamed to the client via BattleRemotes.

	Squad source, in order:
	  1. ServerScriptService.HeroLineupService (ModuleScript) exposing `getBattleSquad(player)`
	  2. Player attribute "MurimLineup" (JSON array)
	  3. BattleConfig.StarterSquad
	Each entry is either a starter hero id ("lin_mei") or a table
	{ id, name, faction, weapon, role, hp, atk, def, spd }.

	Storyline stages are fought here too: StorylineService hands its enemy squad to
	ServerStorage.ArenaBattleBridge.RunStoryline and gets the outcome back. Such a fight streams over the
	same remotes in "story" mode but grants nothing here; StorylineService decides progress and rewards.

	Stage progress and squad level/XP persist through Stages/StageService; the battle wallet is session-only.

	Join flow: the first idle wave never waits on the DataStore. Saved progress loads in parallel; if it
	lands within PROGRESS_GRACE_SECONDS the first wave already uses it, otherwise the player starts at
	Stage 1 and the running idle wave is swapped for their saved stage the moment it loads. Nothing is
	written back (and story challenges stay locked) until the saved progress has been applied.
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")

local BattleConfig = require(ReplicatedStorage.BattleConfig)
local BattleRemotes = require(ReplicatedStorage.BattleRemotes)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local Techniques = require(ReplicatedStorage.Shared.Techniques)

local BountyProgress = require(ServerScriptService.Bounties.BountyProgress)
local GearService = require(ServerScriptService.Gear.GearService)
local StageService = require(ServerScriptService.Stages.StageService)

type Unit = BattleConfig.Unit
type UnitTemplate = BattleConfig.UnitTemplate
type Battle = BattleConfig.Battle
type Mode = BattleRemotes.Mode
type Result = BattleRemotes.Result

-- A Storyline stage waiting for (or in) the arena. `done` is called exactly once, with nil when the
-- player left before the fight ended. `started` is set when the battle loop takes it.
type Encounter = {
	started: boolean,
	stage: number,
	stageName: string,
	enemies: { Unit },
	done: (result: Result?, rounds: number) -> (),
}

-- A queued Storyline stage that has not started by now is dropped. Under the client's START_TIMEOUT (10s).
local STORYLINE_START_SECONDS = 8

type PlayerState = {
	gold: number,
	gems: number,
	scrolls: number,
	level: number,
	xp: number,
	highestCleared: number,
	wave: number,
	wavesCleared: number,
	speed: number,
	ready: boolean,
	loaded: boolean,
	inStory: boolean,
	pendingStage: number?,
	encounter: Encounter?,
	restage: boolean,
	unsavedXp: number,
	lastChallenge: number,
	ack: string?,
	resend: (() -> ())?,
}

local remotes: { [string]: RemoteEvent } = {}
for _, name in BattleRemotes.RemoteNames do
	remotes[name] = BattleRemotes.get(name)
end

-- Short head start for a fast profile load / client UI build; neither can delay the first wave longer.
local PROGRESS_GRACE_SECONDS = 1
local CLIENT_READY_GRACE_SECONDS = 3
local RESTAGE_GAP_SECONDS = 0.3

local states: { [Player]: PlayerState } = {}
local rng = Random.new()
local nextBattleId = 0

local function random(): number
	return rng:NextNumber()
end

local VALID_WEAPONS: { [string]: BattleConfig.Weapon } = {
	sword = "sword",
	saber = "saber",
	spear = "spear",
	guandao = "guandao",
	staff = "staff",
	bow = "bow",
	fists = "fists",
	fan = "fan",
}

local VALID_ROLES: { [string]: BattleConfig.Role } = {
	striker = "striker",
	guardian = "guardian",
	ranged = "ranged",
	support = "support",
}

local starterById: { [string]: UnitTemplate } = {}
for _, template in BattleConfig.StarterSquad do
	starterById[template.id] = template
end

local function positiveNumber(value: unknown): number?
	if type(value) == "number" and value == value and value > 0 and value < BattleConfig.MAX_TEMPLATE_STAT then
		return value
	end
	return nil
end

local function sanitizeEntry(entry: unknown): UnitTemplate?
	if type(entry) == "string" then
		return starterById[entry]
	end
	if type(entry) ~= "table" then
		return nil
	end
	local raw = entry :: { [string]: unknown }
	local id = if type(raw.id) == "string" then raw.id else nil
	local fallback = if id then starterById[id] else nil
	local hp = positiveNumber(raw.hp) or (fallback and fallback.hp)
	local atk = positiveNumber(raw.atk) or (fallback and fallback.atk)
	local def = positiveNumber(raw.def) or (fallback and fallback.def) or 0
	local spd = positiveNumber(raw.spd) or (fallback and fallback.spd) or 100
	local name = if type(raw.name) == "string" then raw.name else (fallback and fallback.name)
	if not (hp and atk and name) then
		return nil
	end
	local weapon: BattleConfig.Weapon = VALID_WEAPONS[if type(raw.weapon) == "string" then raw.weapon else ""]
		or (if fallback then fallback.weapon else "sword")
	local role: BattleConfig.Role = VALID_ROLES[if type(raw.role) == "string" then raw.role else ""]
		or (if fallback then fallback.role else "striker")
	return {
		id = id or name,
		name = string.sub(name, 1, 24),
		faction = if type(raw.faction) == "string" then raw.faction else (fallback and fallback.faction or "jade"),
		weapon = weapon,
		role = role,
		hp = hp,
		atk = atk,
		def = def,
		spd = spd,
	}
end

local function sanitizeLineup(value: unknown): { UnitTemplate }?
	if type(value) ~= "table" then
		return nil
	end
	local lineup = {}
	for _, entry in ipairs(value :: { unknown }) do
		local template = sanitizeEntry(entry)
		if template then
			table.insert(lineup, template)
		end
		if #lineup >= BattleConfig.MAX_SQUAD then
			break
		end
	end
	return if #lineup > 0 then lineup else nil
end

local function readLineup(player: Player): { UnitTemplate }
	local module = ServerScriptService:FindFirstChild("HeroLineupService")
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(function(): unknown
			local service = require(module) :: any
			if type(service) == "table" and type(service.getBattleSquad) == "function" then
				return service.getBattleSquad(player)
			end
			return nil
		end)
		local lineup = if ok then sanitizeLineup(result) else nil
		if lineup then
			return lineup
		end
	end

	local raw = player:GetAttribute("MurimLineup")
	if type(raw) == "string" then
		local ok, decoded = pcall(function(): unknown
			return HttpService:JSONDecode(raw)
		end)
		local lineup = if ok then sanitizeLineup(decoded) else nil
		if lineup then
			return lineup
		end
	end

	return BattleConfig.StarterSquad
end

-- Hero passives (真傳 Lv 25 / 100 / 200) ---------------------------------------------------------

type PassiveSkill = HeroRoster.PassiveSkill

type TimedEffect = {
	pct: number,
	turns: number,
}

type PoisonEffect = {
	dmg: number,
	turns: number,
}

type PassiveState = {
	baseAtk: { [string]: number },
	baseDef: { [string]: number },
	baseSpd: { [string]: number },
	effects: { [string]: { PassiveSkill } },
	firstControlImmune: { [string]: boolean },
	surviveFatalSelf: { [string]: boolean },
	surviveFatalAlly: { [string]: boolean },
	reviveSelf: { [string]: number },
	reviveAlly: { [string]: number },
	critSpdBuff: { [string]: TimedEffect },
	defShred: { [string]: TimedEffect },
	poison: { [string]: PoisonEffect },
	roundHitTaken: { [string]: boolean },
}

local function readHeroLevels(player: Player): { [string]: number }?
	local raw = player:GetAttribute("MurimLineupJSON")
	if type(raw) ~= "string" then
		return nil
	end
	local ok, decoded = pcall(function(): unknown
		return HttpService:JSONDecode(raw)
	end)
	if not ok or type(decoded) ~= "table" then
		return nil
	end
	local levels: { [string]: number } = {}
	for _, entry in ipairs(decoded :: { unknown }) do
		if type(entry) == "table" then
			local row = entry :: { [string]: unknown }
			if type(row.heroId) == "string" and type(row.level) == "number" and row.level == row.level then
				levels[row.heroId] = math.floor(row.level)
			end
		end
	end
	return levels
end

local function passiveLevelFor(unit: Unit, heroLevels: { [string]: number }?, squadLevel: number): number
	if heroLevels and heroLevels[unit.id] ~= nil then
		return heroLevels[unit.id]
	end
	return squadLevel
end

local function unitEffectValue(pstate: PassiveState, uid: string, effectName: string): number
	local list = pstate.effects[uid]
	if not list then
		return 0
	end
	local total = 0
	for _, p in list do
		if p.effect == effectName and p.value then
			total += p.value
		end
	end
	return total
end

local function teamEffectValue(battle: Battle, pstate: PassiveState, effectName: string): number
	local total = 0
	for _, u in battle.units do
		if u.side == "ally" and u.hp > 0 then
			total += unitEffectValue(pstate, u.uid, effectName)
		end
	end
	return total
end

local function applySquadPassives(
	allies: { Unit },
	heroLevels: { [string]: number }?,
	squadLevel: number,
	hasBoss: boolean
): PassiveState
	local pstate: PassiveState = {
		baseAtk = {},
		baseDef = {},
		baseSpd = {},
		effects = {},
		firstControlImmune = {},
		surviveFatalSelf = {},
		surviveFatalAlly = {},
		reviveSelf = {},
		reviveAlly = {},
		critSpdBuff = {},
		defShred = {},
		poison = {},
		roundHitTaken = {},
	}

	local atkPct: { [string]: number } = {}
	local hpPct: { [string]: number } = {}
	local defPct: { [string]: number } = {}
	local spdPct: { [string]: number } = {}
	local rosterFaction: { [string]: string } = {}
	local bloodCount = 0

	for _, unit in allies do
		atkPct[unit.uid] = 0
		hpPct[unit.uid] = 0
		defPct[unit.uid] = 0
		spdPct[unit.uid] = 0
		local hero = HeroRoster.getHero(unit.id)
		if hero then
			rosterFaction[unit.uid] = hero.faction
			if hero.faction == "Blood" then
				bloodCount += 1
			end
		end
	end

	local function addStatPct(uid: string, stat: string, pct: number)
		if stat == "atk" then
			atkPct[uid] += pct
		elseif stat == "hp" then
			hpPct[uid] += pct
		elseif stat == "def" then
			defPct[uid] += pct
		elseif stat == "spd" then
			spdPct[uid] += pct
		end
	end

	for _, unit in allies do
		local hero = HeroRoster.getHero(unit.id)
		if not hero then
			continue
		end
		local level = passiveLevelFor(unit, heroLevels, squadLevel)
		local activeEffects: { PassiveSkill } = {}
		for _, passive in hero.passives do
			if level < passive.unlockLevel then
				continue
			end
			if passive.stat and passive.pct then
				if passive.scope == "faction" then
					for _, ally in allies do
						if rosterFaction[ally.uid] == hero.faction then
							addStatPct(ally.uid, passive.stat, passive.pct)
						end
					end
				else
					addStatPct(unit.uid, passive.stat, passive.pct)
				end
			elseif passive.effect and passive.value then
				table.insert(activeEffects, passive)
				local eff = passive.effect
				local val = passive.value
				if
					(eff == "boss_atk" and hasBoss)
					or (eff == "dominion_atk" and bloodCount >= (passive.threshold or 4))
				then
					atkPct[unit.uid] += val
				elseif eff == "start_energy" then
					local tech = Techniques.get(unit.id, false)
					if tech then
						local gain = math.floor(tech.energyCost * val + 0.5)
						unit.energy = math.min(Techniques.ENERGY_CAP, math.max(unit.energy, gain))
					end
				elseif eff == "stun_immune" then
					unit.stunGuard = math.max(unit.stunGuard, Techniques.UNBLINKING_GUARD)
				elseif eff == "first_control_immune" then
					pstate.firstControlImmune[unit.uid] = true
				elseif eff == "survive_fatal" then
					if passive.scope == "ally" then
						pstate.surviveFatalAlly[unit.uid] = true
					else
						pstate.surviveFatalSelf[unit.uid] = true
					end
				elseif eff == "revive_self" then
					pstate.reviveSelf[unit.uid] = val
				elseif eff == "revive_ally" then
					pstate.reviveAlly[unit.uid] = val
				end
			end
		end
		if #activeEffects > 0 then
			pstate.effects[unit.uid] = activeEffects
		end
	end

	for _, unit in allies do
		if atkPct[unit.uid] ~= 0 then
			unit.atk = math.max(1, math.floor(unit.atk * (1 + atkPct[unit.uid])))
		end
		if hpPct[unit.uid] ~= 0 then
			unit.maxHp = math.max(1, math.floor(unit.maxHp * (1 + hpPct[unit.uid])))
			unit.hp = unit.maxHp
		end
		if defPct[unit.uid] ~= 0 then
			unit.def = math.floor(unit.def * (1 + defPct[unit.uid]))
		end
		if spdPct[unit.uid] ~= 0 then
			unit.spd = math.max(1, math.floor(unit.spd * (1 + spdPct[unit.uid])))
		end
	end

	return pstate
end

local function buildAllies(player: Player, state: PlayerState, hasBoss: boolean): ({ Unit }, PassiveState)
	local allies = BattleConfig.buildSquad(readLineup(player), state.level)
	local pstate = applySquadPassives(allies, readHeroLevels(player), state.level, hasBoss)
	return allies, pstate
end

local function initBattleBaselines(battle: Battle, pstate: PassiveState)
	for _, unit in battle.units do
		pstate.baseAtk[unit.uid] = unit.atk
		pstate.baseDef[unit.uid] = unit.def
		pstate.baseSpd[unit.uid] = unit.spd
	end
end

local function syncDynamicStats(battle: Battle, pstate: PassiveState, round: number)
	local livingAllies = 0
	local anyAllyLow = false
	local poisonWeaken = 0
	for _, u in battle.units do
		if u.side == "ally" and u.hp > 0 then
			livingAllies += 1
			if u.hp / u.maxHp < 0.5 then
				anyAllyLow = true
			end
			poisonWeaken += unitEffectValue(pstate, u.uid, "poison_weaken")
		end
	end

	for _, u in battle.units do
		if u.hp <= 0 then
			continue
		end
		if u.side == "ally" then
			local atkMult, defMult, spdMult = 1, 1, 1
			local list = pstate.effects[u.uid]
			if list then
				local ratio = u.hp / u.maxHp
				for _, p in list do
					local eff, val = p.effect, p.value or 0
					if eff == "low_hp_atk" and ratio < (p.threshold or 0.3) then
						atkMult += val
					elseif eff == "missing_hp_atk" then
						local step = p.threshold or 0.1
						atkMult += math.floor((1 - ratio) / step) * val
					elseif
						(eff == "high_hp_def" and ratio > (p.threshold or 0.5))
						or (eff == "ally_low_hp_def" and anyAllyLow)
					then
						defMult += val
					elseif eff == "def_per_ally" then
						defMult += val * livingAllies
					elseif eff == "first_turn_spd" and round == 1 then
						spdMult += val
					end
				end
			end
			local spdBuff = pstate.critSpdBuff[u.uid]
			if spdBuff then
				spdMult += spdBuff.pct
			end
			u.atk = math.max(1, math.floor(pstate.baseAtk[u.uid] * atkMult))
			u.def = math.floor(pstate.baseDef[u.uid] * defMult)
			u.spd = math.max(1, math.floor(pstate.baseSpd[u.uid] * spdMult))
		else
			local baseAtk = pstate.baseAtk[u.uid]
			if u.raged then
				baseAtk = math.floor(baseAtk * Techniques.RAGE_MULTIPLIER)
			end
			if pstate.poison[u.uid] and poisonWeaken > 0 then
				u.atk = math.max(1, math.floor(baseAtk * math.max(0.2, 1 - poisonWeaken)))
			else
				u.atk = baseAtk
			end
			local shred = pstate.defShred[u.uid]
			if shred then
				u.def = math.floor(pstate.baseDef[u.uid] * math.max(0, 1 - shred.pct))
			else
				u.def = pstate.baseDef[u.uid]
			end
		end
	end
end

local function applyHeal(battle: Battle, pstate: PassiveState, target: Unit, amount: number): number
	if target.hp <= 0 or amount <= 0 then
		return 0
	end
	local recvBonus = teamEffectValue(battle, pstate, "heal_received")
	local scaled = math.max(1, math.floor(amount * (1 + recvBonus)))
	local before = target.hp
	target.hp = math.min(target.maxHp, target.hp + scaled)
	return target.hp - before
end

local function dealDirectDamage(target: Unit, amount: number): number
	if target.hp <= 0 or amount <= 0 then
		return 0
	end
	local lost = math.min(target.hp, amount)
	target.hp -= lost
	return lost
end

local function saveFallenAlly(battle: Battle, pstate: PassiveState, target: Unit)
	if target.side ~= "ally" or target.hp > 0 then
		return
	end
	if pstate.surviveFatalSelf[target.uid] then
		pstate.surviveFatalSelf[target.uid] = false
		target.hp = 1
		return
	end
	for _, u in battle.units do
		if u.side == "ally" and u.hp > 0 and pstate.surviveFatalAlly[u.uid] then
			pstate.surviveFatalAlly[u.uid] = false
			target.hp = 1
			return
		end
	end
	local selfPct = pstate.reviveSelf[target.uid]
	if selfPct then
		pstate.reviveSelf[target.uid] = nil
		target.hp = math.max(1, math.floor(target.maxHp * selfPct))
		return
	end
	for _, u in battle.units do
		local allyPct = pstate.reviveAlly[u.uid]
		if u.side == "ally" and u.hp > 0 and u.uid ~= target.uid and allyPct then
			pstate.reviveAlly[u.uid] = nil
			target.hp = math.max(1, math.floor(target.maxHp * allyPct))
			return
		end
	end
end

local function beforeAct(
	battle: Battle,
	pstate: PassiveState,
	actor: Unit,
	round: number
): (boolean, { [string]: number }, { [string]: number }?)
	syncDynamicStats(battle, pstate, round)
	local preHp: { [string]: number } = {}
	for _, u in battle.units do
		preHp[u.uid] = u.hp
	end

	if actor.side == "ally" then
		local regen = unitEffectValue(pstate, actor.uid, "turn_regen")
		if regen > 0 and actor.hp > 0 and actor.hp < actor.maxHp then
			applyHeal(battle, pstate, actor, math.max(1, math.floor(actor.maxHp * regen)))
		end
		local ignoreDef = unitEffectValue(pstate, actor.uid, "ignore_def")
		if ignoreDef > 0 then
			local savedDefs: { [string]: number } = {}
			for _, u in battle.units do
				if u.side == "enemy" and u.hp > 0 then
					savedDefs[u.uid] = u.def
					u.def = math.floor(u.def * math.max(0, 1 - ignoreDef))
				end
			end
			return false, preHp, savedDefs
		end
		return false, preHp, nil
	end

	-- Enemy turn: tick active poison (amplified by Patriarch Tang's Venom Ledger).
	local psn = pstate.poison[actor.uid]
	if psn and actor.hp > 0 then
		local amp = teamEffectValue(battle, pstate, "poison_amp")
		dealDirectDamage(actor, math.max(1, math.floor(psn.dmg * (1 + amp))))
		psn.turns -= 1
		if psn.turns <= 0 then
			pstate.poison[actor.uid] = nil
		end
		if actor.hp <= 0 then
			return true, preHp, nil
		end
	end
	local shred = pstate.defShred[actor.uid]
	if shred then
		shred.turns -= 1
		if shred.turns <= 0 then
			pstate.defShred[actor.uid] = nil
		end
	end
	return false, preHp, nil
end

local function afterAct(
	battle: Battle,
	pstate: PassiveState,
	actor: Unit,
	action: BattleConfig.Action,
	round: number,
	preHp: { [string]: number },
	savedDefs: { [string]: number }?
): boolean
	if savedDefs then
		for uid, defVal in savedDefs do
			local u = battle.byUid[uid]
			if u then
				u.def = defVal
			end
		end
	end

	if actor.side == "ally" then
		local isSkill = action.kind == "technique" or action.kind == "interrupt"
		local bonusCritRate = unitEffectValue(pstate, actor.uid, "crit_rate")
		for _, u in battle.units do
			if u.side == "ally" and u.hp > 0 and u.uid ~= actor.uid then
				local list = pstate.effects[u.uid]
				if list then
					for _, p in list do
						if p.effect == "crit_rate" and p.scope == "ally" and p.value then
							bonusCritRate += p.value
						end
					end
				end
			end
		end
		local bonusCritDmg = unitEffectValue(pstate, actor.uid, "crit_damage")
		local skillDmgPct = if isSkill then unitEffectValue(pstate, actor.uid, "skill_damage") else 0
		local lifestealPct = unitEffectValue(pstate, actor.uid, "lifesteal")
		local executeBelow = unitEffectValue(pstate, actor.uid, "execute_below")
		local doubleHit = isSkill and unitEffectValue(pstate, actor.uid, "skill_double_hit") > 0
		local aoeSkill = isSkill and unitEffectValue(pstate, actor.uid, "skill_aoe") > 0

		if action.kind == "heal" then
			local healPower = unitEffectValue(pstate, actor.uid, "heal_power")
			local recvBonus = teamEffectValue(battle, pstate, "heal_received")
			for _, hit in action.hits do
				local target = battle.byUid[hit.target]
				if target and target.hp > 0 then
					local extraPct = recvBonus
					local list = pstate.effects[actor.uid]
					if list then
						local preRatio = (preHp[target.uid] or target.hp) / target.maxHp
						for _, p in list do
							if p.effect == "heal_power" and p.value then
								if not p.threshold or preRatio < p.threshold then
									extraPct += p.value
								end
							end
						end
					elseif healPower > 0 then
						extraPct += healPower
					end
					if extraPct > 0 then
						local extra = math.floor(hit.amount * extraPct)
						local gained = math.min(target.maxHp - target.hp, extra)
						target.hp += gained
						hit.amount += gained
						hit.hp = target.hp
					end
				end
			end
		else
			-- General Wei Lv 200: active skill strikes all enemies.
			if aoeSkill and #action.hits == 1 then
				local baseHit = action.hits[1]
				for _, enemy in battle.units do
					if enemy.side == "enemy" and enemy.hp > 0 and enemy.uid ~= baseHit.target then
						local dealt = dealDirectDamage(enemy, baseHit.amount)
						table.insert(action.hits, {
							target = enemy.uid,
							amount = dealt,
							crit = false,
							hp = enemy.hp,
						})
					end
				end
			end

			local gotCrit = false
			for _, hit in action.hits do
				local target = battle.byUid[hit.target]
				if not target or target.side ~= "enemy" then
					continue
				end
				if action.kind == "hit" and not hit.crit and bonusCritRate > 0 and random() < bonusCritRate then
					hit.crit = true
					local extra = dealDirectDamage(target, math.max(1, math.floor(hit.amount * 0.5)))
					hit.amount += extra
				end
				if hit.crit then
					gotCrit = true
					if bonusCritDmg > 0 then
						local extra = dealDirectDamage(target, math.max(1, math.floor(hit.amount * bonusCritDmg)))
						hit.amount += extra
					end
				end
				if skillDmgPct > 0 and hit.amount > 0 then
					local extra = dealDirectDamage(target, math.max(1, math.floor(hit.amount * skillDmgPct)))
					hit.amount += extra
				end
				if doubleHit and target.hp > 0 and hit.amount > 0 then
					local extra = dealDirectDamage(target, hit.amount)
					hit.amount += extra
				end
				if executeBelow > 0 and target.hp > 0 and target.hp / target.maxHp < executeBelow then
					hit.amount += target.hp
					target.hp = 0
				end
				hit.hp = target.hp

				if hit.amount > 0 then
					if lifestealPct > 0 then
						applyHeal(battle, pstate, actor, math.max(1, math.floor(hit.amount * lifestealPct)))
					end
					local list = pstate.effects[actor.uid]
					if list and target.hp > 0 then
						for _, p in list do
							if p.effect == "hit_shred_def" and p.value then
								pstate.defShred[target.uid] = { pct = p.value, turns = p.turns or 2 }
							elseif p.effect == "hit_poison" and p.value then
								pstate.poison[target.uid] = {
									dmg = math.max(1, math.floor(actor.atk * p.value)),
									turns = p.turns or 2,
								}
							end
						end
					end
				end
			end

			if gotCrit then
				local list = pstate.effects[actor.uid]
				if list then
					for _, p in list do
						if p.effect == "crit_spd" and p.value then
							pstate.critSpdBuff[actor.uid] = { pct = p.value, turns = p.turns or 3 }
						end
					end
				end
			end
		end

		if isSkill then
			if action.results then
				local recvBonus = teamEffectValue(battle, pstate, "heal_received")
				for _, res in action.results do
					if res.heal and res.heal > 0 then
						local target = battle.byUid[res.targetId]
						if target and target.hp > 0 then
							local extraPct = recvBonus
							local list = pstate.effects[actor.uid]
							if list then
								local preRatio = (preHp[target.uid] or target.hp) / target.maxHp
								for _, p in list do
									if p.effect == "heal_power" and p.value then
										if not p.threshold or preRatio < p.threshold then
											extraPct += p.value
										end
									end
								end
							end
							if extraPct > 0 then
								local extra = math.floor(res.heal * extraPct)
								local gained = math.min(target.maxHp - target.hp, extra)
								target.hp += gained
								res.heal += gained
								res.hp = target.hp
							end
						end
					end
				end
			end
			local skillHealPct = unitEffectValue(pstate, actor.uid, "skill_heal_allies")
			if skillHealPct > 0 then
				for _, u in battle.units do
					if u.side == "ally" and u.hp > 0 then
						applyHeal(battle, pstate, u, math.max(1, math.floor(u.maxHp * skillHealPct)))
					end
				end
			end
			local refund = unitEffectValue(pstate, actor.uid, "skill_energy_refund")
			if refund > 0 then
				local tech = Techniques.get(actor.id, false)
				if tech then
					actor.energy = math.min(Techniques.ENERGY_CAP, actor.energy + math.floor(tech.energyCost * refund))
				end
			end
		end

		local kills = 0
		for _, u in battle.units do
			if u.side == "enemy" and (preHp[u.uid] or 0) > 0 and u.hp == 0 then
				kills += 1
			end
		end
		if kills > 0 then
			local killHealPct = unitEffectValue(pstate, actor.uid, "kill_heal")
			if killHealPct > 0 then
				applyHeal(battle, pstate, actor, math.max(1, math.floor(actor.maxHp * killHealPct * kills)))
			end
		end

		local buff = pstate.critSpdBuff[actor.uid]
		if buff and not (action.kind == "hit" and action.hits[1] and action.hits[1].crit) then
			buff.turns -= 1
			if buff.turns <= 0 then
				pstate.critSpdBuff[actor.uid] = nil
			end
		end

		return kills > 0 and unitEffectValue(pstate, actor.uid, "kill_extra_action") > 0
	end

	-- Enemy action resolved: apply ally defensive passives.
	for _, u in battle.units do
		if u.side == "ally" and u.stun > 0 and pstate.firstControlImmune[u.uid] then
			u.stun = 0
			pstate.firstControlImmune[u.uid] = false
		end
	end

	local livingAllies = 0
	for _, u in battle.units do
		if u.side == "ally" and (preHp[u.uid] or 0) > 0 then
			livingAllies += 1
		end
	end

	local reflectedHits: { BattleConfig.Hit } = {}
	for _, hit in action.hits do
		local target = battle.byUid[hit.target]
		if not target or target.side ~= "ally" or hit.amount <= 0 then
			continue
		end

		if round == 1 and livingAllies > 1 and unitEffectValue(pstate, target.uid, "first_turn_untargetable") > 0 then
			target.hp = math.min(target.maxHp, target.hp + hit.amount)
			hit.amount = 0
			hit.hp = target.hp
			continue
		end

		local dodgeChance = unitEffectValue(pstate, target.uid, "dodge")
		if not pstate.roundHitTaken[target.uid] then
			dodgeChance += unitEffectValue(pstate, target.uid, "first_hit_dodge")
		end
		pstate.roundHitTaken[target.uid] = true
		if dodgeChance > 0 and random() < dodgeChance then
			target.hp = math.min(target.maxHp, target.hp + hit.amount)
			hit.amount = 0
			hit.hp = target.hp
			continue
		end

		-- Allies behind Tang Gang / Mei Lan take reduced damage.
		local behindReduce = 0
		for _, u in battle.units do
			if u.side == "ally" and u.hp > 0 and u.slot < target.slot then
				behindReduce += unitEffectValue(pstate, u.uid, "behind_dmg_reduce")
			end
		end
		if behindReduce > 0 then
			local saved = math.floor(hit.amount * math.min(0.5, behindReduce))
			target.hp = math.min(target.maxHp, target.hp + saved)
			hit.amount -= saved
		end

		-- Zhang Qing Lv 100: takes 15% of damage aimed at the back line (slots 3-5).
		if target.slot >= 3 and hit.amount > 0 then
			for _, guard in battle.units do
				if guard.side == "ally" and guard.hp > 0 and guard.uid ~= target.uid then
					local sharePct = unitEffectValue(pstate, guard.uid, "guard_backline")
					if sharePct > 0 then
						local share = math.floor(hit.amount * sharePct)
						if share > 0 then
							target.hp = math.min(target.maxHp, target.hp + share)
							hit.amount -= share
							dealDirectDamage(guard, share)
							saveFallenAlly(battle, pstate, guard)
						end
						break
					end
				end
			end
		end

		-- Reflect damage (Elder Shen melee 10%, Tang Gang all 8%).
		if hit.amount > 0 and actor.hp > 0 then
			local reflectPct = unitEffectValue(pstate, target.uid, "reflect_damage")
			if actor.role ~= "ranged" then
				reflectPct += unitEffectValue(pstate, target.uid, "reflect_melee")
			end
			if reflectPct > 0 then
				local back = dealDirectDamage(actor, math.max(1, math.floor(hit.amount * reflectPct)))
				if back > 0 then
					table.insert(reflectedHits, {
						target = actor.uid,
						amount = back,
						crit = false,
						hp = actor.hp,
					})
				end
			end
		end

		if (preHp[target.uid] or 0) > 0 and target.hp == 0 then
			saveFallenAlly(battle, pstate, target)
		end
		hit.hp = target.hp
	end

	for _, rhit in reflectedHits do
		table.insert(action.hits, rhit)
	end

	return false
end

local function teamPower(squad: { Unit }): number
	local total = 0
	for _, unit in squad do
		total += BattleConfig.unitPower(unit)
	end
	return total
end

local function snapshot(unit: Unit): BattleRemotes.UnitSnapshot
	return {
		uid = unit.uid,
		name = unit.name,
		faction = unit.faction,
		weapon = unit.weapon,
		side = unit.side,
		slot = unit.slot,
		hp = unit.hp,
		maxHp = unit.maxHp,
		isBoss = unit.isBoss,
		energy = BattleConfig.energyRatio(unit),
		techniqueId = if unit.isBoss then unit.id else nil,
		charging = if unit.charging > 0 then unit.charging else nil,
	}
end

local function energyMeters(battle: Battle): { [string]: number }
	local meters = {}
	for _, unit in battle.units do
		local ratio = BattleConfig.energyRatio(unit)
		if ratio and unit.hp > 0 then
			meters[unit.uid] = ratio
		end
	end
	return meters
end

local function chargingBosses(battle: Battle): { [string]: number }
	local charging = {}
	for _, unit in battle.units do
		if unit.charging > 0 and unit.hp > 0 then
			charging[unit.uid] = unit.charging
		end
	end
	return charging
end

local function actionFx(actor: Unit, action: BattleConfig.Action): BattleRemotes.ActionFx
	local crit = false
	for _, hit in action.hits do
		crit = crit or hit.crit
	end
	return {
		faction = actor.faction,
		heroId = actor.id,
		weapon = actor.weapon,
		crit = crit,
		ultimate = action.kind == "technique" or action.kind == "interrupt",
	}
end

local function currentStage(state: PlayerState): number
	return state.highestCleared + 1
end

local function sync(player: Player, state: PlayerState)
	local squad = buildAllies(player, state, false)
	local power = teamPower(squad)
	player:SetAttribute("BattleTeamPower", power)
	player:SetAttribute("BattleHighestStage", state.highestCleared)
	player:SetAttribute("BattleSquadLevel", state.level)
	local payload: BattleRemotes.SyncPayload = {
		gold = state.gold,
		gems = state.gems,
		scrolls = state.scrolls,
		level = state.level,
		xp = state.xp,
		xpNext = BattleConfig.xpToNext(state.level),
		teamPower = power,
		highestCleared = state.highestCleared,
		currentStage = currentStage(state),
		wavesCleared = state.wavesCleared,
		wavesPerStage = BattleConfig.WAVES_PER_STAGE,
		speed = state.speed,
	}
	remotes[BattleRemotes.BattleSync]:FireClient(player, payload)
	if state.loaded then
		StageService.recordProgress(player, state.highestCleared, state.level, state.xp)
	end
end

local function isActive(player: Player, state: PlayerState): boolean
	return states[player] == state and player.Parent == Players
end

local function pause(player: Player, state: PlayerState, seconds: number)
	task.wait(seconds / state.speed)
	return isActive(player, state)
end

local function waitForAck(player: Player, state: PlayerState, key: string, timeout: number): boolean
	local deadline = os.clock() + timeout
	while os.clock() < deadline do
		if not isActive(player, state) then
			return false
		end
		if state.ack == key then
			return true
		end
		task.wait(0.1)
	end
	return isActive(player, state)
end

local function grantXp(state: PlayerState, amount: number): number?
	if not state.loaded then
		state.unsavedXp += amount
	end
	state.xp += amount
	local leveled: number? = nil
	while state.xp >= BattleConfig.xpToNext(state.level) do
		state.xp -= BattleConfig.xpToNext(state.level)
		state.level += 1
		leveled = state.level
	end
	return leveled
end

local function applyIdleRewards(state: PlayerState, stage: number, wave: number): BattleConfig.Rewards
	local rewards = BattleConfig.idleWaveRewards(stage, wave)
	if random() < BattleConfig.IDLE_SCROLL_CHANCE then
		rewards.scrolls = 1
	end
	if random() < BattleConfig.IDLE_GEM_CHANCE then
		rewards.gems = BattleConfig.IDLE_GEM_AMOUNT
	end
	state.gold += rewards.gold
	state.gems += rewards.gems
	state.scrolls += rewards.scrolls
	state.wavesCleared = math.min(state.wavesCleared + 1, BattleConfig.WAVES_PER_STAGE)
	state.wave = (state.wave % BattleConfig.WAVES_PER_STAGE) + 1
	return rewards
end

local function applyStoryRewards(state: PlayerState, stage: number): (BattleConfig.Rewards, boolean)
	local story = BattleConfig.getStoryStage(stage)
	local firstClear = stage > state.highestCleared
	local xp = BattleConfig.idleWaveRewards(stage, 1).xp * 3
	local rewards: BattleConfig.Rewards = if firstClear
		then { gold = story.firstClearGold, gems = story.firstClearGems, scrolls = story.firstClearScrolls, xp = xp }
		else { gold = story.repeatGold, gems = 0, scrolls = 0, xp = xp }
	state.gold += rewards.gold
	state.gems += rewards.gems
	state.scrolls += rewards.scrolls
	if firstClear then
		state.highestCleared = stage
		state.wave = 1
		state.wavesCleared = 0
	end
	return rewards, firstClear
end

-- Returns the result (nil when the player left) and the round the fight ended on. With `encounter` the
-- enemies are a Storyline stage's: no arena dialogue, rewards, XP or progress.
local function runBattle(
	player: Player,
	state: PlayerState,
	mode: Mode,
	stage: number,
	encounter: Encounter?
): (Result?, number)
	local story = if mode == "story" and not encounter then BattleConfig.getStoryStage(stage) else nil
	local enemies: { Unit } = if encounter
		then encounter.enemies
		elseif mode == "story" then BattleConfig.buildStoryEnemies(stage)
		else BattleConfig.buildIdleWave(stage, state.wave)
	local hasBoss = false
	for _, enemy in enemies do
		if enemy.isBoss then
			hasBoss = true
			break
		end
	end
	local allies, pstate = buildAllies(player, state, hasBoss)
	local battle: Battle = BattleConfig.newBattle(allies, enemies)
	initBattleBaselines(battle, pstate)
	local roundCap = if mode == "story" then BattleConfig.STORY_ROUND_CAP else BattleConfig.IDLE_ROUND_CAP
	local wave = state.wave

	nextBattleId += 1
	local id = nextBattleId
	local reward = if story
		then {
			gold = if stage > state.highestCleared then story.firstClearGold else story.repeatGold,
			gems = if stage > state.highestCleared then story.firstClearGems else 0,
			scrolls = if stage > state.highestCleared then story.firstClearScrolls else 0,
			xp = 0,
		}
		elseif encounter then { gold = 0, gems = 0, scrolls = 0, xp = 0 }
		else BattleConfig.idleWaveRewards(stage, wave)

	local function startPayload(includeIntro: boolean): BattleRemotes.StartPayload
		local allySnaps, enemySnaps = {}, {}
		for _, unit in battle.units do
			table.insert(if unit.side == "ally" then allySnaps else enemySnaps, snapshot(unit))
		end
		return {
			id = id,
			mode = mode,
			stage = stage,
			stageName = if encounter then encounter.stageName elseif story then story.name else `Stage {stage}`,
			wave = wave,
			wavesPerStage = BattleConfig.WAVES_PER_STAGE,
			roundCap = roundCap,
			allies = allySnaps,
			enemies = enemySnaps,
			intro = if includeIntro and story then story.intro else nil,
			reward = reward,
			storyline = encounter ~= nil,
		}
	end

	state.inStory = mode == "story"
	state.resend = function()
		remotes[BattleRemotes.BattleStart]:FireClient(player, startPayload(false))
		remotes[BattleRemotes.BattleRound]:FireClient(player, { id = id, round = math.max(1, battle.round) })
	end
	remotes[BattleRemotes.BattleStart]:FireClient(player, startPayload(true))

	if story and not waitForAck(player, state, `{id}:intro`, BattleConfig.INTRO_TIMEOUT_SECONDS) then
		return nil, 0
	end

	local result: Result = "timeout"
	local finished = false
	local rounds = roundCap
	for round = 1, roundCap do
		battle.round = round
		rounds = round
		pstate.roundHitTaken = {}
		syncDynamicStats(battle, pstate, round)
		remotes[BattleRemotes.BattleRound]:FireClient(player, { id = id, round = round } :: BattleRemotes.RoundPayload)
		for _, actor in BattleConfig.turnOrder(battle) do
			if mode == "idle" and (state.pendingStage or state.encounter or state.restage) then
				result = "interrupted"
				finished = true
				break
			end
			local skip, preHp, savedDefs = beforeAct(battle, pstate, actor, round)
			if not skip then
				local action = BattleConfig.act(battle, actor, random)
				local extraTurn = false
				if action then
					extraTurn = afterAct(battle, pstate, actor, action, round, preHp, savedDefs)
					local payload: BattleRemotes.ActionPayload = {
						id = id,
						round = round,
						action = action,
						fx = actionFx(actor, action),
						energy = energyMeters(battle),
						charging = chargingBosses(battle),
					}
					remotes[BattleRemotes.BattleAction]:FireClient(player, payload)
					if not pause(player, state, BattleConfig.ACTION_SECONDS) then
						return nil, rounds
					end
				elseif savedDefs then
					for uid, defVal in savedDefs do
						local u = battle.byUid[uid]
						if u then
							u.def = defVal
						end
					end
				end
				if extraTurn and not BattleConfig.outcome(battle) and actor.hp > 0 then
					local bonusSkip, bonusPreHp, bonusSavedDefs = beforeAct(battle, pstate, actor, round)
					if not bonusSkip then
						local bonusAction = BattleConfig.act(battle, actor, random)
						if bonusAction then
							afterAct(battle, pstate, actor, bonusAction, round, bonusPreHp, bonusSavedDefs)
							local payload: BattleRemotes.ActionPayload = {
								id = id,
								round = round,
								action = bonusAction,
								fx = actionFx(actor, bonusAction),
								energy = energyMeters(battle),
								charging = chargingBosses(battle),
							}
							remotes[BattleRemotes.BattleAction]:FireClient(player, payload)
							if not pause(player, state, BattleConfig.ACTION_SECONDS) then
								return nil, rounds
							end
						elseif bonusSavedDefs then
							for uid, defVal in bonusSavedDefs do
								local u = battle.byUid[uid]
								if u then
									u.def = defVal
								end
							end
						end
					end
				end
			end
			local outcome = BattleConfig.outcome(battle)
			if outcome then
				result = if outcome == "victory" then "victory" else "defeat"
				finished = true
				break
			end
		end
		if finished then
			break
		end
		if not pause(player, state, BattleConfig.ROUND_GAP_SECONDS) then
			return nil, rounds
		end
	end

	state.resend = nil
	state.inStory = false

	local rewards: BattleConfig.Rewards? = nil
	local firstClear = false
	local levelUp: number? = nil
	if result == "victory" and not encounter then
		if story then
			rewards, firstClear = applyStoryRewards(state, stage)
		else
			rewards = applyIdleRewards(state, stage, wave)
		end
		levelUp = grantXp(state, (rewards :: BattleConfig.Rewards).xp)
		GearService.grantArenaRewards(player, mode, stage, firstClear)
		BountyProgress.record(player, if story then "boss" else "idleWave")
	end

	local line = if story and result == "victory"
		then story.victory
		elseif story and result ~= "interrupted" then story.defeat
		else nil
	local payload: BattleRemotes.EndPayload = {
		id = id,
		mode = mode,
		result = result,
		rewards = rewards,
		firstClear = firstClear,
		levelUp = levelUp,
		line = line,
		storyline = encounter ~= nil,
	}
	remotes[BattleRemotes.BattleEnd]:FireClient(player, payload)
	sync(player, state)

	if line then
		waitForAck(player, state, `{id}:outro`, BattleConfig.OUTRO_TIMEOUT_SECONDS)
	end
	return result, rounds
end

local function loadProgress(player: Player, state: PlayerState)
	local saved = StageService.waitForProgress(player)
	if not saved or not isActive(player, state) then
		return
	end
	local previousStage = currentStage(state)
	local previousLevel = state.level
	local earnedXp = state.unsavedXp
	state.highestCleared = saved.highestCleared
	state.level = saved.level
	state.xp = saved.xp
	state.unsavedXp = 0
	state.loaded = true
	-- XP won by the warm-up waves fought before the profile arrived is kept on top of the saved squad.
	if earnedXp > 0 then
		grantXp(state, earnedXp)
	end
	if currentStage(state) ~= previousStage then
		state.wave = 1
		state.wavesCleared = 0
	end
	if currentStage(state) ~= previousStage or state.level ~= previousLevel then
		state.restage = true
	end
	if state.ready then
		sync(player, state)
	end
end

local function battleLoop(player: Player, state: PlayerState)
	task.spawn(loadProgress, player, state)
	local started = os.clock()
	while isActive(player, state) do
		local elapsed = os.clock() - started
		local progressSettled = state.loaded or elapsed >= PROGRESS_GRACE_SECONDS
		local clientSettled = state.ready or elapsed >= CLIENT_READY_GRACE_SECONDS
		if progressSettled and clientSettled then
			break
		end
		task.wait()
	end
	while isActive(player, state) do
		local encounter = state.encounter
		local pending = if encounter then nil else state.pendingStage
		if pending then
			state.pendingStage = nil
		end
		state.restage = false
		local result: Result? = nil
		if encounter then
			encounter.started = true
			local rounds: number
			result, rounds = runBattle(player, state, "story", encounter.stage, encounter)
			state.encounter = nil
			encounter.done(result, rounds)
		elseif pending then
			result = runBattle(player, state, "story", pending)
		else
			result = runBattle(player, state, "idle", currentStage(state))
		end
		local gap = if result == "interrupted" then RESTAGE_GAP_SECONDS else BattleConfig.BETWEEN_BATTLES_SECONDS
		if not pause(player, state, gap) then
			break
		end
	end
end

local function onPlayerAdded(player: Player)
	local state: PlayerState = {
		gold = 0,
		gems = 0,
		scrolls = 0,
		level = 1,
		xp = 0,
		highestCleared = 0,
		wave = 1,
		wavesCleared = 0,
		speed = 1,
		ready = false,
		loaded = false,
		inStory = false,
		pendingStage = nil,
		encounter = nil,
		restage = false,
		unsavedXp = 0,
		lastChallenge = 0,
		ack = nil,
		resend = nil,
	}
	states[player] = state
	-- Lineup changes (heroes, levels, bonds) refresh team power without waiting for the next battle.
	player:GetAttributeChangedSignal("MurimLineup"):Connect(function()
		if states[player] == state and state.ready then
			sync(player, state)
		end
	end)
	task.spawn(battleLoop, player, state)
end

remotes[BattleRemotes.RequestSync].OnServerEvent:Connect(function(player: Player)
	local state = states[player]
	if not state then
		return
	end
	state.ready = true
	sync(player, state)
	local resend = state.resend
	if resend then
		resend()
	end
end)

remotes[BattleRemotes.SetSpeed].OnServerEvent:Connect(function(player: Player, speed: unknown)
	local state = states[player]
	if not state or type(speed) ~= "number" or not table.find(BattleRemotes.SPEEDS, speed) then
		return
	end
	state.speed = speed
	sync(player, state)
end)

remotes[BattleRemotes.ChallengeStage].OnServerEvent:Connect(function(player: Player, stage: unknown)
	local state = states[player]
	if not state or type(stage) ~= "number" or stage ~= math.floor(stage) then
		return
	end
	if not state.loaded or stage < 1 or stage > currentStage(state) or state.inStory or state.pendingStage then
		return
	end
	if state.encounter then
		return
	end
	local now = os.clock()
	if now - state.lastChallenge < 1 then
		return
	end
	state.lastChallenge = now
	state.pendingStage = stage
end)

remotes[BattleRemotes.DialogueDone].OnServerEvent:Connect(function(player: Player, id: unknown, phase: unknown)
	local state = states[player]
	if not state or type(id) ~= "number" or (phase ~= "intro" and phase ~= "outro") then
		return
	end
	state.ack = `{id}:{phase}`
end)

StageService.bindBattle({
	grantXp = function(player: Player, amount: number): (boolean, number?)
		local state = states[player]
		if not state or not state.loaded then
			return false, nil
		end
		local leveled = grantXp(state, amount)
		sync(player, state)
		return true, leveled
	end,
	resetProgress = function(player: Player, startCleared: number): boolean
		local state = states[player]
		if not state or not state.loaded or state.inStory or state.pendingStage then
			return false
		end
		state.highestCleared = startCleared
		state.level = 1
		state.xp = 0
		state.unsavedXp = 0
		state.wave = 1
		state.wavesCleared = 0
		state.restage = true
		sync(player, state)
		return true
	end,
})

-- ServerStorage.ArenaBattleBridge.RunStoryline:Invoke(player, stage, stageName, enemies) -> (result?, rounds)
-- (server-only). Interrupts the idle wave, streams the Storyline stage to the player's arena and yields
-- until it ends. Returns nil when it was not fought: the player is gone, an arena Story fight is running or
-- queued, another Storyline stage is queued, or the fight did not start within STORYLINE_START_SECONDS
-- (the client has stopped waiting by then, so the stage must never be fought late).
local bridge = Instance.new("Folder")
bridge.Name = "ArenaBattleBridge"
local runStoryline = Instance.new("BindableFunction")
runStoryline.Name = "RunStoryline"
runStoryline.OnInvoke = function(player: Player, stage: number, stageName: string, enemies: { Unit }): (Result?, number)
	local state = states[player]
	if not state or state.encounter or state.inStory or state.pendingStage then
		return nil, 0
	end
	local finished = false
	local outcome: Result? = nil
	local endedOn = 0
	local queuedAt = os.clock()
	local encounter: Encounter = {
		started = false,
		stage = stage,
		stageName = stageName,
		enemies = enemies,
		done = function(result: Result?, rounds: number)
			outcome, endedOn, finished = result, rounds, true
		end,
	}
	state.encounter = encounter
	while not finished do
		if states[player] ~= state then
			-- The player left; the battle loop is gone and will never call `done`.
			return nil, 0
		end
		if not encounter.started and os.clock() - queuedAt > STORYLINE_START_SECONDS then
			if state.encounter == encounter then
				state.encounter = nil
			end
			return nil, 0
		end
		task.wait(0.1)
	end
	return outcome, endedOn
end
runStoryline.Parent = bridge
bridge.Parent = ServerStorage

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(function(player: Player)
	states[player] = nil
end)
for _, player in Players:GetPlayers() do
	onPlayerAdded(player)
end
