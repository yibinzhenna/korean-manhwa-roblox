--!strict

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local function equal(actual: any, expected: any, label: string)
	assert(actual == expected, `{label}: expected {tostring(expected)}, got {tostring(actual)}`)
end

local function same(actual: any, expected: any, path: string)
	if type(expected) ~= "table" then
		equal(actual, expected, path)
		return
	end
	equal(type(actual), "table", path)
	for key, value in expected do
		same(actual[key], value, path .. "." .. tostring(key))
	end
	for key in actual do
		assert(expected[key] ~= nil, `{path}.{tostring(key)}: unexpected field`)
	end
end

local function copy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local result = {}
	for key, child in value do
		result[key] = copy(child)
	end
	return result
end

local function newSandbox()
	local function mount(path: string, parent: any, name: string)
		local target = { path = path .. "/" .. name .. ".luau", Parent = parent }
		parent[name] = target
		return target
	end

	local replicated: any = { Shared = {} }
	local server: any = { Crews = {}, Persistence = {} }
	local services: { [string]: any } = {
		ReplicatedStorage = replicated,
		ServerScriptService = server,
		ServerStorage = {},
	}
	local replicatedPath = "src/ReplicatedStorage"
	local crewPath = "src/ServerScriptService/Crews"
	local battle = mount(replicatedPath, replicated, "BattleConfig")
	local roster = mount(replicatedPath, replicated, "HeroRoster")
	mount(replicatedPath, replicated, "HeroUpgradeConfig")
	local techniques = mount(replicatedPath .. "/Shared", replicated.Shared, "Techniques")
	local passives = mount(replicatedPath .. "/Shared", replicated.Shared, "HeroPassives")
	replicated.Shared.Parent = replicated
	local defense = mount(crewPath, server.Crews, "CrewDefenseSnapshot")
	local rules = mount(crewPath, server.Crews, "CrewBattleRules")
	local runner = mount(crewPath, server.Crews, "CrewBattleRunner")
	local playerData = mount("src/ServerScriptService/Persistence", server.Persistence, "PlayerData")

	-- Snapshot capture imports PlayerData, but archived validation must never use it.
	local modules: { [any]: any } = {
		[playerData] = setmetatable({}, {
			__index = function()
				error("Crew battles must not use player data")
			end,
		}),
	}
	local function loadModule(target: any): any
		local path = assert(target.path, "missing module path")
		if modules[target] == nil then
			modules[target] = luau.load(fs.readFile(path), {
				debugName = path,
				environment = {
					require = loadModule,
					script = target,
					Color3 = roblox.Color3,
					game = {
						GetService = function(_, name: string)
							return assert(services[name], name)
						end,
					},
				},
			})()
		end
		return modules[target]
	end

	return {
		battle = loadModule(battle),
		roster = loadModule(roster),
		techniques = loadModule(techniques),
		defense = loadModule(defense),
		rules = loadModule(rules),
		runner = loadModule(runner),
		loadPassives = function(): any
			equal(modules[passives], nil, "Crew runner did not import HeroPassives")
			return loadModule(passives)
		end,
	}
end

local sandbox = newSandbox()
local Battle, Rules, Runner = sandbox.battle, sandbox.rules, sandbox.runner

local function fighter(id: string, overrides: { [string]: any }?, level: number?): any
	local hero = assert(sandbox.roster.getHero(id), id)
	local template = {
		id = id,
		name = hero.name,
		faction = "jade",
		weapon = "fists",
		role = "striker",
		hp = 1000,
		atk = 1,
		def = 100000,
		spd = 100,
		mastery = 0,
	}
	for key, value in overrides or {} do
		template[key] = value
	end
	return { template = template, level = level or 1 }
end

local function snapshot(userId: number, ...: any): any
	return {
		weekId = "2026-W52",
		crewId = `crew-{userId}`,
		seatToken = `seat-{userId}`,
		defenseRevision = 1,
		operationId = `capture-{userId}`,
		capturedAt = 1797897600,
		schemaVersion = 1,
		rulesVersion = 1,
		userId = userId,
		squadLevel = 1,
		fighters = { ... },
	}
end

local vectors = {
	[1] = { 16807, 282475249, 1622650073, 984943658, 1144108930 },
	[42] = { 705894, 1126542223, 1579310009, 565444343, 807934826 },
	[2147483646] = { 2147466840, 1865008398, 524833574, 1162539989, 1003374717 },
}
for seed, states in vectors do
	assert(Rules.isValidSeed(seed))
	local rng = assert(Rules.createRng(seed))
	local independent = Rules.newRng(seed)
	for index, state in states do
		local value = rng()
		assert(value >= 0 and value < 1, "RNG output outside [0, 1)")
		equal(value, (state - 1) / 2147483646, `seed {seed}, sample {index}`)
		equal(independent(), value, "independent RNG stream")
	end
end

local revision = Rules.computeCoreRevision()
equal(revision, Rules.PINNED_CORE_REVISION, "pinned core revision")
local current, revisionErr = Rules.checkCoreRevision()
equal(current, true, "current core rules")
equal(revisionErr, nil, "current core rules error")
assert(Rules.computeCoreRevision({ BattleConfig = { CRIT_CHANCE = 0.13 } }) ~= revision, "crit chance is pinned")
assert(Rules.computeCoreRevision({ Techniques = { MASTERY_POWER = 0.2 } }) ~= revision, "mastery scaling is pinned")

local strong = snapshot(11, fighter("char_0003", { hp = 360, atk = 110, def = 40 }))
local weak = snapshot(22, fighter("char_0002", { hp = 320, atk = 65, def = 50, spd = 90, faction = "blood" }))
local input = { attacker = strong, defender = weak, seed = 42, rulesVersion = 1 }
local original = copy(input)
local attackerWin = {
	outcome = "attackerWin",
	reason = "elimination",
	rounds = 2,
	attackerHp = 291,
	defenderHp = 0,
	rulesVersion = 1,
}
local defenderWin = {
	outcome = "defenderWin",
	reason = "elimination",
	rounds = 2,
	attackerHp = 0,
	defenderHp = 291,
	rulesVersion = 1,
}
same(assert(Runner.resolve(input)), attackerWin, "pinned attacker win")
same(assert(Runner.resolve({ attacker = weak, defender = strong, seed = 42 })), defenderWin, "pinned defender win")

local fresh = newSandbox()
assert(fresh.runner ~= Runner and fresh.battle ~= Battle, "sandboxes must load independent modules")
same(assert(fresh.runner.resolve(input)), attackerWin, "fresh sandbox battle")
same(assert(Runner.resolve(input)), attackerWin, "restarted battle")
same(input, original, "caller inputs after repeated fights")

local frozenAttacker = assert(sandbox.defense.validate(strong))
local frozenDefender = assert(sandbox.defense.validate(weak))
local frozenInput = table.freeze({ attacker = frozenAttacker, defender = frozenDefender, seed = 42 })
for _, archived in { frozenAttacker, frozenDefender } do
	assert(table.isfrozen(archived) and table.isfrozen(archived.fighters))
	assert(table.isfrozen(archived.fighters[1]) and table.isfrozen(archived.fighters[1].template))
end
same(assert(Runner.resolve(frozenInput)), attackerWin, "frozen battle inputs")
same(frozenAttacker, original.attacker, "frozen attacker after resolution")
same(frozenDefender, original.defender, "frozen defender after resolution")

local leftTie = snapshot(11, fighter("ah_yu"), fighter("char_0002"))
local rightTie = snapshot(22, fighter("ah_yu"), fighter("char_0003"))
local buildSquad = Battle.buildSquad
local observedLevels = {}
Battle.buildSquad = function(templates, level)
	table.insert(observedLevels, level)
	return buildSquad(templates, level)
end
local tied = assert(Runner.materialize(leftTie, rightTie))
Battle.buildSquad = buildSquad
same(observedLevels, { 1, 1, 1, 1 }, "squad levels during validation and materialization")
equal(tied.hooks, nil, "materialized hooks")
equal(#tied.units, 4, "materialized squad size")
local order = Battle.turnOrder(tied)
for index, uid in { "a1", "a2", "e1", "e2" } do
	local unit = tied.units[index]
	equal(unit.uid, uid, "materialized UID")
	equal(tied.byUid[uid], unit, "UID lookup")
	equal(unit.side, if index <= 2 then "ally" else "enemy", uid .. " side")
	equal(unit.slot, (index - 1) % 2 + 1, uid .. " slot")
	equal(unit.isBoss, false, uid .. " boss flag")
	equal(order[index], unit, uid .. " speed and slot tie order")
end
for _, uid in { "a1", "e1" } do
	equal(tied.byUid[uid].stunGuard, sandbox.techniques.UNBLINKING_GUARD, uid .. " Unblinking guard")
end

local actions = 0
local sharedOutcome = Battle.outcome
Battle.outcome = function()
	error("Double KO must be settled before checking the shared outcome")
end
local doubleKO = assert(Runner.resolve(input, {
	act = function(battle)
		actions += 1
		battle.byUid.a1.hp = 0
		battle.byUid.e1.hp = 0
		equal(sharedOutcome(battle), "victory", "shared double KO priority")
		return nil
	end,
}))
Battle.outcome = sharedOutcome
equal(actions, 1, "actions before double KO")
same(doubleKO, {
	outcome = "draw",
	reason = "doubleKO",
	rounds = 1,
	attackerHp = 0,
	defenderHp = 0,
	rulesVersion = 1,
}, "simultaneous elimination")

local wallInput = { attacker = leftTie, defender = rightTie, seed = 1 }
local capped = assert(Runner.resolve(wallInput))
equal(capped.outcome, "draw", "wall outcome")
equal(capped.reason, "roundCap", "wall reason")
equal(capped.rounds, 15, "wall rounds")
equal(capped.rulesVersion, 1, "wall rules")
assert(capped.attackerHp > 0 and capped.defenderHp > 0, "both walls survived")

local seen = {}
assert(Runner.resolve(wallInput, {
	act = function(battle, actor)
		table.insert(seen, actor.uid)
		if actor.uid == "a1" then
			battle.byUid.e1.hp = 0
		elseif actor.uid == "e2" then
			actor.hp = 0
		end
		return nil
	end,
}))
same(seen, { "a1", "a2", "e2" }, "dead actor skipped and terminal check ends round")

local baseId = "char_0003"
local awakened = assert(sandbox.roster.getAwakening(baseId)).evolved
equal(awakened.awakensFrom, baseId, "real awakened roster identity")
local knownTechnique = assert(sandbox.techniques.get(awakened.id, false))
local function masteryBattle(mastery: number): (any, number)
	local firstDamage: number? = nil
	local awakenedInput = {
		attacker = snapshot(11, fighter(awakened.id, { atk = 125, startingEnergy = 100, mastery = mastery })),
		defender = snapshot(22, fighter("char_0002", { def = 50 })),
		seed = 42,
	}
	local result = assert(Runner.resolve(awakenedInput, {
		act = function(battle, actor, random)
			local action = Battle.act(battle, actor, random)
			if firstDamage == nil then
				equal(actor.mastery, mastery, "materialized mastery")
				equal(action and action.kind, "technique", "awakened opening action")
				equal(action.techniqueId, awakened.id, "awakened technique")
				equal(action.results[1].targetId, "e1", "awakened cast target")
				equal(sandbox.techniques.get(action.techniqueId, false), knownTechnique, "awakened lookup")
				firstDamage = action.hits[1].amount
			end
			return action
		end,
	}))
	return result, assert(firstDamage, "opening cast did not deal damage")
end

local _, baseDamage = masteryBattle(0)
local mastered, masteredDamage = masteryBattle(3)
local replayed, replayedDamage = masteryBattle(3)
assert(masteredDamage > baseDamage, "mastery increases technique damage")
equal(masteredDamage, math.floor(baseDamage * sandbox.techniques.masteryMultiplier(3)), "mastered cast damage")
equal(replayedDamage, masteredDamage, "replayed cast damage")
same(replayed, mastered, "replayed mastery battle")

local passiveId = "xue_ying"
local passiveLeft = snapshot(11, fighter(passiveId, nil, 200))
local passiveRight = snapshot(22, fighter(passiveId, nil, 200))
local passives = sandbox.loadPassives()
local control = assert(Runner.materialize(passiveLeft, passiveRight))
local pstate = passives.applyToSquad(control.units, { [passiveId] = 200 }, 1)
control.round = 1
passives.attach(control, pstate)
equal(control.hooks.canTarget(control.byUid.a1), false, "live passive protects ally")
equal(control.hooks.canTarget(control.byUid.e1), true, "live passive leaves enemy targetable")

for _, entry in { "applyToSquad", "attach", "onRoundStart", "beforeAct", "afterAct" } do
	passives[entry] = function()
		error("Crew battles called HeroPassives." .. entry)
	end
end
local passiveTurns = { ally = 0, enemy = 0 }
local passiveResult = assert(Runner.resolve({ attacker = passiveLeft, defender = passiveRight, seed = 42 }, {
	act = function(battle, actor, random)
		equal(battle.hooks, nil, actor.uid .. " passive hooks")
		passiveTurns[actor.side] += 1
		return Battle.act(battle, actor, random)
	end,
}))
same(passiveTurns, { ally = 15, enemy = 15 }, "passive hero turns on both sides")
same(passiveResult, {
	outcome = "draw",
	reason = "roundCap",
	rounds = 15,
	attackerHp = 985,
	defenderHp = 985,
	rulesVersion = 1,
}, "passive-free mirror")

local function rejected(candidate: any, expected: string)
	local result, err = Runner.resolve(candidate, {
		act = function()
			error("Rejected battle entered the combat loop")
		end,
	})
	equal(result, nil, expected .. " result")
	equal(err, expected, "rejection reason")
end

local function invalidSeed(seed: any)
	equal(Rules.isValidSeed(seed), false, "invalid seed validation")
	local rng, err = Rules.createRng(seed)
	equal(rng, nil, "invalid seed RNG")
	equal(err, "invalidSeed", "invalid seed RNG error")
	rejected({ attacker = strong, defender = weak, seed = seed }, "invalidSeed")
end

rejected(nil, "invalidInput")
rejected("not a table", "invalidInput")
rejected(setmetatable({}, { __index = error }), "invalidInput")
for _, seed in { 0, -1, 2147483647, 1.5, 0 / 0, math.huge, -math.huge, "123" } do
	invalidSeed(seed)
end
invalidSeed(nil)
assert(Rules.isSupportedRulesVersion(1))
for _, version in { 0, 2, -1, 1.5, "1" } do
	equal(Rules.isSupportedRulesVersion(version), false, "unsupported rules version validation")
	rejected({ rulesVersion = version }, "unsupportedRulesVersion")
end

local critChance = Battle.CRIT_CHANCE
Battle.CRIT_CHANCE = 0.13
assert(Rules.computeCoreRevision() ~= revision, "live core input changed revision")
local matches, mismatch = Rules.checkCoreRevision()
equal(matches, false, "changed core revision")
equal(mismatch, "coreRevisionMismatch", "changed core revision error")
rejected(input, "coreRevisionMismatch")
rejected({}, "coreRevisionMismatch")
rejected({ rulesVersion = 2 }, "unsupportedRulesVersion")
Battle.CRIT_CHANCE = critChance
equal(Rules.checkCoreRevision(), true, "restored core revision")

local function corrupt(record: any, reason: string)
	rejected({ attacker = record, defender = weak, seed = 42 }, "invalidAttacker:" .. reason)
	rejected({ attacker = strong, defender = record, seed = 42 }, "invalidDefender:" .. reason)
end

corrupt(nil, "invalidRecord")
for _, stat in { "hp", "atk", "def", "spd" } do
	for _, value in { 0, -1, Battle.MAX_TEMPLATE_STAT + 1 } do
		corrupt(snapshot(11, fighter(baseId, { [stat] = value })), "invalidTemplate")
	end
end
local unknownHero = copy(strong)
unknownHero.fighters[1].template.id = "unknown"
corrupt(unknownHero, "invalidTemplate")
corrupt(snapshot(11, fighter(baseId), fighter(baseId)), "invalidTemplate")
corrupt(snapshot(11, fighter(baseId), fighter(awakened.id)), "invalidTemplate")
corrupt(snapshot(11), "invalidSquad")
corrupt(snapshot(11, fighter(baseId, { mastery = 6 })), "invalidTemplate")
corrupt(snapshot(11, fighter(baseId, { startingEnergy = 101 })), "invalidTemplate")
corrupt(snapshot(11, fighter(baseId, { extra = true })), "invalidTemplate")
for _, key in { "schemaVersion", "rulesVersion", "squadLevel" } do
	local record = copy(strong)
	record[key] = 2
	corrupt(record, "invalidMetadata")
end
local extra = copy(weak)
extra.extra = true
corrupt(extra, "invalidRecord")
extra.extra = nil
extra.fighters[1].extra = true
corrupt(extra, "invalidFighter")

print(`crew battles: pinned RNG streams, core revision {revision}, and real fight results`)
print("crew battles: replay, validation, turn order, mastery, passive symmetry, and terminal states passed")
