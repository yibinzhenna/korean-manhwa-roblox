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
	local crewStore = mount(crewPath, server.Crews, "CrewStore")
	local battleStore = mount(crewPath, server.Crews, "CrewBattleStore")
	local battleService = mount(crewPath, server.Crews, "CrewBattleService")
	local sharedPath = replicatedPath .. "/Shared"
	local tower = mount(sharedPath, replicated.Shared, "TowerConfig")
	mount(sharedPath, replicated.Shared, "CrewConfig")
	mount(sharedPath, replicated.Shared, "TowerCampaignConfig")
	mount(replicatedPath, replicated, "EconomyConfig")
	for _, name in fs.readDir(sharedPath) do
		local module = string.match(name, "^(Storyline%w+)%.luau$")
		if module then
			mount(sharedPath, replicated.Shared, module)
		end
	end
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
					Instance = {
						new = function(class)
							equal(class, "DataStoreGetOptions", "settlement instance")
							return {}
						end,
					},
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
		setPlayers = function(players: any)
			services.Players = players
		end,
		loadSettlement = function()
			return loadModule(crewStore), loadModule(battleStore), loadModule(battleService), loadModule(tower)
		end,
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

local CrewStore, BattleStore, BattleService, Tower = sandbox.loadSettlement()
local OtherCrewStore, OtherBattleStore, OtherBattleService = fresh.loadSettlement()
local attackerCode = string.rep("A", 32)
local defenderCode = string.rep("B", 32)
local startTime = strong.capturedAt
local currentWeek = tostring(Tower.getWeekId(startTime))
local nextMonday = Tower.getResetTime(startTime)
local fixture = {
	weekId = currentWeek,
	attackerCrewId = attackerCode,
	defenderCrewId = string.lower(defenderCode),
	attackerUserId = strong.userId,
	defenderUserId = weak.userId,
}
local address = assert(BattleStore.address(fixture))
equal(address.scope, "w" .. currentWeek .. "_" .. string.lower(attackerCode), "weekly scope")
equal(address.key, string.lower(defenderCode), "weekly key")
equal(address.matchId, address.scope .. ":" .. address.key, "weekly match ID")

local reversed = {
	weekId = currentWeek,
	attackerCrewId = defenderCode,
	defenderCrewId = attackerCode,
	attackerUserId = weak.userId,
	defenderUserId = strong.userId,
}
equal(assert(BattleStore.address(reversed)).matchId, address.matchId, "reversed match ID")

local readOrder = {
	"member:" .. tostring(strong.userId),
	"member:" .. tostring(weak.userId),
	"crew:" .. attackerCode,
	"crew:" .. defenderCode,
}
local attackerMemberKey, defenderMemberKey, attackerCrewKey, defenderCrewKey = table.unpack(readOrder)

local function frozenCopy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local result = {}
	for key, child in value do
		result[key] = frozenCopy(child)
	end
	return table.freeze(result)
end

local function newWorld(): any
	local world: any = {
		crews = {},
		matches = {},
		time = startTime,
		times = 0,
		guids = 0,
		seeds = 0,
		crewReads = {},
		crewWrites = {},
		matchWrites = {},
		matchReads = 0,
		battleCallbacks = 0,
		warnings = {},
		playerReads = 0,
		online = { [strong.userId] = { UserId = strong.userId }, [weak.userId] = { UserId = weak.userId } },
	}
	local players = {
		GetPlayerByUserId = function(_, userId)
			world.playerReads += 1
			return world.online[userId]
		end,
	}
	sandbox.setPlayers(players)
	fresh.setPlayers(players)
	for _, pair in { { attackerCode, strong }, { defenderCode, weak } } do
		local code, archived = pair[1], copy(pair[2])
		local userKey = tostring(archived.userId)
		archived.crewId, archived.weekId = code, currentWeek
		world.crews["member:" .. userKey] = { generation = 1, crewId = code, seatToken = archived.seatToken }
		world.crews["crew:" .. code] = {
			retired = false,
			revision = 1,
			admissionRevision = 1,
			capacity = 5,
			ownerUserId = archived.userId,
			nameWordA = 1,
			nameWordB = 1,
			seats = { [userKey] = { seatToken = archived.seatToken, joinedAt = startTime } },
			defendersByUserId = { [userKey] = archived },
		}
	end

	local inTransform = false
	local function outside(label: string)
		assert(not inTransform, label .. " ran inside an update transform")
	end

	local function transform(callback: (any) -> any, raw: any): any
		inTransform = true
		local thread = coroutine.create(callback)
		local ok, value = coroutine.resume(thread, frozenCopy(raw))
		inTransform = false
		assert(ok, tostring(value))
		equal(coroutine.status(thread), "dead", "update callback is non-yielding")
		return value
	end

	local function repeated(callback: (any) -> any, raw: any): any
		local proposal = transform(callback, raw)
		same(transform(callback, raw), proposal, "repeated callback proposal")
		return proposal
	end

	local function now()
		outside("Clock")
		world.times += 1
		return world.time
	end

	local function guid()
		outside("GUID generator")
		if world.failGuid then
			error("Worker interrupted before reservation")
		end
		world.guids += 1
		return string.format("%032x", world.guids)
	end

	local function report(message: string)
		outside("Warning")
		table.insert(world.warnings, message)
	end

	local crewBackend = {
		get = function(key: string)
			outside("Crew read")
			table.insert(world.crewReads, key)
			if world.failCrewRead == key then
				error("Crew read timed out")
			end
			local row = copy(world.crews[key])
			if world.afterCrewRead then
				world.afterCrewRead(key)
			end
			return row
		end,
		update = function(key: string, callback: (any) -> any)
			outside("Crew write")
			table.insert(world.crewWrites, key)
			local row = repeated(callback, world.crews[key])
			if row ~= nil then
				world.crews[key] = copy(row)
			end
			return copy(row)
		end,
	}
	local dataStoreService = {
		GetDataStore = function(_, name: string, scope: string)
			outside("Store lookup")
			equal(name, BattleStore.STUDIO_DATASTORE_NAME, "fake store name")
			return {
				GetAsync = function(_, key: string, options: any)
					outside("Match read")
					equal(options.UseCache, false, "fresh match read")
					world.matchReads += 1
					if world.failMatchRead then
						error("Match read timed out")
					end
					return copy(world.matches[scope .. ":" .. key])
				end,
				UpdateAsync = function(_, key: string, callback: (any) -> any)
					outside("Match write")
					local matchId = scope .. ":" .. key
					equal(matchId, address.matchId, "canonical update address")
					if world.failMatchWrite then
						error("Match write timed out")
					end
					if world.onMatchRetry then
						local hook = world.onMatchRetry
						world.onMatchRetry = nil
						world.battleCallbacks += 1
						hook(transform(callback, world.matches[matchId]))
					end
					world.battleCallbacks += 2
					local row = repeated(callback, world.matches[matchId])
					if row then
						world.matches[matchId] = copy(row)
						table.insert(world.matchWrites, row.state)
						if world.afterMatchCommit then
							world.afterMatchCommit(row.state)
						end
						if world.dropAck == row.state then
							world.dropAck = nil
							error("Match write acknowledgment was dropped")
						end
					end
					return copy(row)
				end,
			}
		end,
	}

	function world.server(second: boolean?, overrides: any?): (any, any, any)
		local crewModule = if second then OtherCrewStore else CrewStore
		local storeModule = if second then OtherBattleStore else BattleStore
		local serviceModule = if second then OtherBattleService else BattleService
		local crew = crewModule.new(crewBackend, now, guid)
		local store =
			storeModule.new(storeModule.robloxBackend(dataStoreService, BattleStore.STUDIO_DATASTORE_NAME), report)
		local deps: any = {
			crewStore = crew,
			battleStore = store,
			now = now,
			guid = guid,
			warn = report,
			randomSeed = function()
				outside("Seed generator")
				world.seeds += 1
				return if second then 12345 else 42
			end,
		}
		for key, value in overrides or {} do
			deps[key] = value
		end
		return serviceModule.new(deps), crew, store
	end

	function world.row(): any
		return world.matches[address.matchId]
	end

	return world
end

local function expect(response: any, status: string): any
	equal(response.status, status, "settlement status")
	return response
end

local function stalled()
	return nil, "simulationInterrupted"
end

do
	local world = newWorld()
	local first = world.server()
	local second = world.server(true)
	expect(first.getStatus(fixture), "missing")
	for _, change in
		{
			{ weekId = "" },
			{ weekId = "-1" },
			{ weekId = "1.5" },
			{ defenderCrewId = "invalid" },
			{ defenderCrewId = string.lower(attackerCode) },
			{ defenderUserId = strong.userId },
			{ attackerUserId = 0 },
			{ attackerUserId = 1.5 },
		}
	do
		local invalid = copy(fixture)
		for key, value in change do
			invalid[key] = value
		end
		expect(first.getStatus(invalid), "invalidFixture")
		expect(first.executeFixture(invalid), "invalidFixture")
	end
	equal(world.matchReads, 1, "invalid fixtures skip storage")
	local beforeCrews = copy(world.crews)
	local settled = expect(first.executeFixture(fixture), "settled")
	same(settled.result, attackerWin, "durable fight")
	local bothPasses = table.clone(readOrder)
	table.move(readOrder, 1, #readOrder, #readOrder + 1, bothPasses)
	same(world.crewReads, bothPasses, "two fresh authority passes in the same order")
	same(world.crews, beforeCrews, "unchanged Crew and member rows")
	same(world.crewWrites, {}, "settlement has no Crew writes")
	same(world.matchWrites, { "pending", "settled" }, "durable transitions")
	equal(world.battleCallbacks, 4, "repeated reservation and settlement callbacks")
	equal(world.seeds, 1, "seed generated once")
	equal(world.guids, 1, "token generated once")
	equal(world.times, 4, "no callback generates timestamps")
	local saved = world.row()
	equal(saved.attacker.memberAuthorityRevision, 1, "legacy attacker generation fallback")
	equal(saved.attacker.crewRevision, 1, "frozen attacker Crew revision")
	equal(saved.defender.defenseRevision, 1, "frozen defender revision")
	equal(saved.fixture.attackerCrewId, string.lower(attackerCode), "canonical fixture role")
	equal(saved.attacker.snapshot.crewId, attackerCode, "preserved publication identity")
	equal(saved.capturedAt, startTime, "capture time")
	equal(saved.settledAt, startTime, "settlement time")
	settled.result.attackerHp = 1
	same(expect(second.executeFixture(fixture), "settled").result, attackerWin, "durable result is independent")
	expect(second.executeFixture(reversed), "conflict")
	expect(second.getStatus(reversed), "conflict")
	local conflictingUser = copy(fixture)
	conflictingUser.defenderUserId = 73
	expect(second.executeFixture(conflictingUser), "conflict")
	same(world.matchWrites, { "pending", "settled" }, "conflicting requests and retries never write")
	equal(world.seeds, 1, "existing rows never resample a seed")
end

do
	local world = newWorld()
	local second = world.server(true, { runner = { resolve = stalled } })
	local winner
	world.onMatchRetry = function(proposed: any)
		equal(proposed.seed, 42, "losing candidate reached the first callback")
		winner = copy(expect(second.executeFixture(fixture), "pending").row)
	end
	local first = world.server(false, {
		runner = {
			resolve = function(frozen: any)
				equal(frozen.seed, winner.seed, "reservation loser uses winning seed")
				same(frozen.attacker, winner.attacker.snapshot, "reservation loser uses winning snapshot")
				return Runner.resolve(frozen)
			end,
		},
	})
	local saved = expect(first.executeFixture(fixture), "settled").row
	equal(saved.seed, 12345, "only winning seed persists")
	equal(saved.reservationToken, winner.reservationToken, "only winning token persists")
	same(saved.defender, winner.defender, "only winning publication persists")
	same(world.matchWrites, { "pending", "settled" }, "racing reservations commit once each")
end

for _, conflict in { false, true } do
	local world = newWorld()
	local second = world.server(true)
	local otherResult
	local first
	first = world.server(false, {
		runner = {
			resolve = function(frozen: any)
				expect(first.executeFixture(fixture), "busy")
				expect(first.getStatus(fixture), "pending")
				world.online = {}
				world.failCrewRead = attackerMemberKey
				otherResult = expect(second.executeFixture(fixture), "settled").result
				if conflict then
					return copy(defenderWin)
				end
				return Runner.resolve(frozen)
			end,
		},
	})
	local result = expect(first.executeFixture(fixture), "settled")
	same(result.result, otherResult, "first settled outcome wins")
	same(expect(second.getStatus(fixture), "settled").result, attackerWin, "status recovers after disconnect")
	equal(result.invariantConflict, if conflict then true else nil, "invariant conflict flag")
	equal(#world.warnings, if conflict then 1 else 0, "invariant warning count")
	if conflict then
		assert(string.find(world.warnings[1], address.matchId, 1, true))
	end
	same(world.matchWrites, { "pending", "settled" }, "racing workers produce one terminal row")
	same(world.crewWrites, {}, "racing workers only write the match")
	equal(#world.crewReads, 8, "retry after disconnect avoids authority reads")
	equal(world.playerReads, 0, "headless settlement never looks up a player")
end

for _, state in { "pending", "settled" } do
	local world = newWorld()
	world.dropAck = state
	local first = world.server()
	same(expect(first.executeFixture(fixture), "settled").result, attackerWin, "dropped acknowledgment recovery")
	equal(world.matchReads, 2, "dropped acknowledgment forces a fresh read")
	equal(world.seeds, 1, "dropped acknowledgment uses one seed")
	same(world.matchWrites, { "pending", "settled" }, "dropped acknowledgment writes once per state")
end

do
	local world = newWorld()
	local first = world.server()
	world.failGuid = true
	expect(first.executeFixture(fixture), "unavailable")
	expect(first.getStatus(fixture), "missing")
	same(world.matchWrites, {}, "pre-reservation crash leaves nothing to undo")
	world.failGuid = false
	local fail = true
	local interrupted = world.server(false, {
		runner = {
			resolve = function(frozen: any)
				if fail then
					fail = false
					error("Worker interrupted after reservation")
				end
				return Runner.resolve(frozen)
			end,
		},
	})
	equal(expect(interrupted.executeFixture(fixture), "pending").error, "executionInterrupted", "crash reason")
	local pending = copy(expect(first.getStatus(fixture), "pending").row)
	world.time = nextMonday
	world.online = {}
	world.failCrewRead = attackerMemberKey
	local recovered = expect(interrupted.executeFixture(fixture), "settled")
	same(recovered.result, attackerWin, "same server can retry deterministically")
	same(recovered.row.attacker, pending.attacker, "interrupted match keeps its cutoff")
	equal(recovered.row.reservationToken, pending.reservationToken, "interrupted match keeps its reservation")
	equal(recovered.row.settledAt, nextMonday, "settlement can complete on Monday")
end

do
	local world = newWorld()
	local suspended = world.server(false, { runner = { resolve = coroutine.yield } })
	local thread = coroutine.create(suspended.executeFixture)
	assert(coroutine.resume(thread, fixture))
	equal(coroutine.status(thread), "suspended", "worker suspended after durable reservation")
	expect(suspended.executeFixture(fixture), "busy")
	coroutine.close(thread)
	expect(suspended.getStatus(fixture), "pending")
	local second = world.server(true)
	same(
		expect(second.executeFixture(fixture), "settled").result,
		attackerWin,
		"new worker recovers canceled worker's row"
	)
	expect(suspended.executeFixture(fixture), "settled")
end

local function addCrewMember(crew: any, userId: number, code: string)
	assert(crew.mutate(userId, "Player", { action = "Join", crewCode = code, expectedGeneration = 0 }).ok)
end

local function replaceDefense(world: any, crewKey: string, userId: number, seatToken: string?, base: any?)
	local row = world.crews[crewKey]
	local userKey = tostring(userId)
	local previous = row.defendersByUserId[userKey]
	local replacement = copy(previous or base)
	replacement.seatToken = seatToken or replacement.seatToken
	replacement.defenseRevision = if previous then previous.defenseRevision + 1 else 1
	replacement.operationId = "replacement"
	replacement.fighters[1].template.atk += 300
	row.defendersByUserId[userKey] = replacement
	row.revision += 1
end

local function leaveRejoin(world: any, crew: any)
	local newOwner = 33
	addCrewMember(crew, newOwner, defenderCode)
	-- Use an assigned member who can leave while the Crew remains active.
	world.crews[defenderCrewKey].ownerUserId = newOwner
	world.crews[defenderCrewKey].revision += 1
	local frozen = copy(world.crews[defenderCrewKey].defendersByUserId[tostring(weak.userId)])
	local previous = world.crews[defenderMemberKey]
	assert(crew.mutate(weak.userId, "Player", { action = "Leave", expectedGeneration = previous.generation }).ok)
	assert(crew.mutate(weak.userId, "Player", {
		action = "Join",
		crewCode = defenderCode,
		expectedGeneration = previous.generation + 1,
	}).ok)
	local updated = world.crews[defenderMemberKey]
	assert(updated.seatToken ~= previous.seatToken)
	equal(
		updated.authorityRevision,
		(previous.authorityRevision or previous.generation) + 4,
		"leave and rejoin revisions"
	)
	replaceDefense(world, defenderCrewKey, weak.userId, updated.seatToken, frozen)
end

local function afterFirstPass(world: any, change: () -> ())
	world.afterCrewRead = function(key: string)
		if key == defenderCrewKey then
			world.afterCrewRead = nil
			change()
		end
	end
end

for _, change in { "leaveRejoin", "defense" } do
	local world = newWorld()
	local service = world.server(false, { maxCaptureAttempts = 1 })
	local _, otherCrew = world.server(true)
	afterFirstPass(world, function()
		if change == "leaveRejoin" then
			leaveRejoin(world, otherCrew)
		else
			replaceDefense(world, defenderCrewKey, weak.userId)
		end
	end)
	expect(service.executeFixture(fixture), "authorityChanged")
	expect(service.getStatus(fixture), "missing")
	equal(world.seeds, 0, "unconfirmed cutoff never samples a seed")
	same(world.matchWrites, {}, "changes between passes cannot reserve a mixed match")

	-- Once the cutoff is durable, a second edit cannot change the original fight.
	local baseline = newWorld()
	local first = baseline.server()
	local _, crew = baseline.server(true)
	baseline.afterMatchCommit = function(state: string)
		if state == "pending" then
			if change == "leaveRejoin" then
				leaveRejoin(baseline, crew)
			else
				replaceDefense(baseline, defenderCrewKey, weak.userId)
			end
		end
	end
	local result = expect(first.executeFixture(fixture), "settled")
	same(result.result, attackerWin, "committed cutoff survives " .. change)
	equal(result.row.defender.snapshot.fighters[1].template.atk, weak.fighters[1].template.atk, "original fighter")
end

do
	local world = newWorld()
	local first = world.server()
	afterFirstPass(world, function()
		replaceDefense(world, defenderCrewKey, weak.userId)
	end)
	local settled = expect(first.executeFixture(fixture), "settled")
	equal(#world.crewReads, 16, "changed authority causes a complete recapture")
	equal(settled.row.defender.defenseRevision, 2, "stable retry captures replacement")
	equal(world.seeds, 1, "only the confirmed cutoff receives a seed")
end

do
	local world = newWorld()
	local service = world.server(false, { maxCaptureAttempts = 1 })
	local _, crew = world.server(true)
	addCrewMember(crew, 33, attackerCode)
	-- The first owner-blocked leave set this fence. A repeated refusal revises only the member.
	world.crews[attackerCrewKey].rejectedOwnerGeneration = world.crews[attackerMemberKey].generation
	local previous = copy(crew.readMemberAuthority(strong.userId).member)
	local crewRevision = world.crews[attackerCrewKey].revision
	afterFirstPass(world, function()
		local result =
			crew.mutate(strong.userId, "Player", { action = "Leave", expectedGeneration = previous.generation })
		equal(result.ok, false, "owner leave refused")
		local updated = crew.readMemberAuthority(strong.userId).member
		equal(updated.authorityRevision, previous.authorityRevision + 2, "failed intent spans both revisions")
		equal(updated.crewId, previous.crewId, "failed intent keeps Crew")
		equal(updated.seatToken, previous.seatToken, "failed intent keeps seat")
		equal(updated.hasIntent, false, "failed intent clears intent")
		equal(world.crews[attackerCrewKey].revision, crewRevision, "failed intent keeps fenced Crew revision")
	end)
	expect(service.executeFixture(fixture), "authorityChanged")
	expect(service.getStatus(fixture), "missing")
end

for _, phase in { "before", "between", "duringSecondPass" } do
	local world = newWorld()
	local first = world.server()
	if phase == "before" then
		world.time = nextMonday
	elseif phase == "between" then
		afterFirstPass(world, function()
			world.time = nextMonday
		end)
	else
		world.afterCrewRead = function()
			if #world.crewReads == 6 then
				world.time = nextMonday
			end
		end
	end
	expect(first.executeFixture(fixture), "weekMismatch")
	expect(first.getStatus(fixture), "missing")
	equal(#world.crewReads, if phase == "before" then 0 elseif phase == "between" then 4 else 8, "rollover cutoff")
	same(world.matchWrites, {}, "rollover cannot reserve an expired fixture")
end

for _, missedRecoveryRead in { false, true } do
	local world = newWorld()
	world.dropAck = "pending"
	world.afterMatchCommit = function(state: string)
		if state == "pending" then
			world.time = nextMonday
			world.failMatchRead = missedRecoveryRead
			world.failCrewRead = attackerMemberKey
			world.online = {}
		end
	end
	local first = world.server()
	local completed = first.executeFixture(fixture)
	if missedRecoveryRead then
		expect(completed, "unavailable")
		world.failMatchRead = false
		local second = world.server(true)
		expect(second.getStatus(fixture), "pending")
		completed = second.executeFixture(fixture)
	end
	expect(completed, "settled")
	equal(completed.row.weekId, currentWeek, "rollover preserves reserved week")
	equal(completed.row.capturedAt, startTime, "rollover preserves captured time")
	equal(completed.row.settledAt, nextMonday, "rollover settles after midnight")
	equal(world.seeds, 1, "ambiguous reservation recovery preserves seed")
	same(world.matchWrites, { "pending", "settled" }, "rollover recovers ambiguous reservation")
end

do
	local world = newWorld()
	local first = world.server(false, { runner = { resolve = stalled } })
	expect(first.executeFixture(fixture), "pending")
	local second = world.server(true, {
		runner = {
			resolve = function()
				error("Unsupported rules must never enter simulation")
			end,
		},
	})
	world.row().rulesVersion = 2
	equal(expect(second.executeFixture(fixture), "pending").error, "unsupportedRulesVersion", "unsupported archive")
	expect(second.getStatus(fixture), "pending")
	world.row().rulesVersion = 1
	local oldCrit = fresh.battle.CRIT_CHANCE
	fresh.battle.CRIT_CHANCE = 0.13
	local mismatchResult = second.executeFixture(fixture)
	fresh.battle.CRIT_CHANCE = oldCrit
	equal(expect(mismatchResult, "pending").error, "coreRevisionMismatch", "changed combat core")
	same(world.matchWrites, { "pending" }, "unsupported or mismatched rules cannot settle")
end

do
	local world = newWorld()
	local first, crew = world.server()
	expect(first.getStatus(fixture), "missing")
	equal(crew.readMemberAuthority(987).member.authorityRevision, 0, "empty membership authority")
	equal(crew.readCrewAuthority(string.lower(attackerCode)).status, "ok", "Crew key normalizes to uppercase")
	equal(crew.readCrewAuthority(string.rep("C", 32)).status, "missing", "absent Crew")
	world.failMatchRead = true
	expect(first.getStatus(fixture), "unavailable")
	expect(first.executeFixture(fixture), "unavailable")
	equal(#world.crewReads, 3, "read outage skips capture")
	world.failMatchRead = false
	world.failMatchWrite = true
	expect(first.executeFixture(fixture), "unavailable")
	expect(first.getStatus(fixture), "missing")
	world.failMatchWrite = false
	world.failCrewRead = defenderCrewKey
	expect(first.executeFixture(fixture), "unavailable")
	world.failCrewRead = nil

	local member = world.crews[attackerMemberKey]
	member.generation = "broken"
	equal(crew.readMemberAuthority(strong.userId).status, "malformed", "malformed membership")
	expect(first.executeFixture(fixture), "malformed")
	member.generation = 1
	member.authorityRevision = -1
	equal(crew.readMemberAuthority(strong.userId).member.authorityRevision, 1, "invalid authority revision fallback")
	local defender = world.crews[defenderCrewKey]
	defender.seats = false
	equal(crew.readCrewAuthority(defenderCode).status, "malformed", "malformed Crew")
	expect(first.executeFixture(fixture), "malformed")
	world.matches[address.matchId] = false
	expect(first.executeFixture(fixture), "malformed")
	equal(world.matches[address.matchId], false, "malformed match is preserved")
	world.matches[address.matchId] = nil
	same(world.matchWrites, {}, "outages and corruption leave no committed match")
end

do
	local world = newWorld()
	local first, _, store = world.server(false, { runner = { resolve = stalled } })
	local pending = expect(first.executeFixture(fixture), "pending").row
	expect(store.settle(address, "wrongToken", pending.rulesVersion, attackerWin, startTime), "conflict")
	expect(
		store.settle(address, pending.reservationToken, 2, {
			outcome = "attackerWin",
			reason = "elimination",
			attackerHp = 291,
			defenderHp = 0,
			rounds = 2,
			rulesVersion = 2,
		}, startTime),
		"conflict"
	)
	local badResult = copy(attackerWin)
	badResult.attackerHp = 0
	expect(store.settle(address, pending.reservationToken, pending.rulesVersion, badResult, startTime), "malformed")
	local second = world.server(true)
	world.failMatchWrite = true
	expect(second.executeFixture(fixture), "unavailable")
	expect(second.getStatus(fixture), "pending")
	world.failMatchWrite = false
	world.dropAck = "settled"
	world.afterMatchCommit = function(state: string)
		if state == "settled" then
			world.failMatchRead = true
		end
	end
	expect(second.executeFixture(fixture), "unavailable")
	world.failMatchRead = false
	same(expect(first.executeFixture(fixture), "settled").result, attackerWin, "retry after a lost settlement and read")
	same(
		world.matchWrites,
		{ "pending", "settled" },
		"write outages and invalid settlement attempts never reopen a row"
	)
end

do
	local world = newWorld()
	local _, crew = world.server()
	local userId = 987
	equal(
		crew.mutate(userId, "Player", {
			action = "Join",
			crewCode = string.rep("C", 32),
			expectedGeneration = 0,
		}).ok,
		false,
		"failed join"
	)
	local membership = crew.readMemberAuthority(userId).member
	equal(membership.authorityRevision, 2, "failed join writes and clears intent")
	equal(membership.generation, 1, "failed join preserves generation semantics")
	equal(membership.crewId, nil, "failed join leaves membership empty")
	local collision = string.format("%032x", world.guids + 2)
	world.crews["crew:" .. string.upper(collision)] = { retired = true, revision = 1 }
	equal(
		crew.mutate(userId, "Player", {
			action = "Create",
			expectedGeneration = 1,
			nameWordA = 1,
			nameWordB = 1,
		}).ok,
		false,
		"failed create"
	)
	membership = crew.readMemberAuthority(userId).member
	equal(membership.authorityRevision, 4, "failed create writes and clears intent")
	equal(membership.generation, 2, "failed create preserves generation semantics")
	equal(membership.hasIntent, false, "failed create clears intent")
end

print("crew battles: durable reservation, authority cutoff, racing workers, and recovery passed")
