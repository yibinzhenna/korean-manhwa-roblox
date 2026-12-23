--!strict

-- Run with: lune run tools/verify/worldseriesperk.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local REPLICATED = "src/ReplicatedStorage"
local SERVER = "src/ServerScriptService"
local PERK = `{SERVER}/Storyline/WorldSeriesPerk`

local function node(path: string): any
	return setmetatable({ path = path }, {
		__index = function(_, key: string)
			return if key == "Parent" then node((path:gsub("/[^/]+$", ""))) else node(`{path}/{key}`)
		end,
	})
end

local services: { [string]: any } = {
	ReplicatedStorage = node(REPLICATED),
	ServerScriptService = node(SERVER),
}
local modules: { [string]: any } = {}
local environment: { [string]: any } = {
	Color3 = roblox.Color3,
	game = {
		GetService = function(_, name: string)
			return services[name]
		end,
	},
}

local function load(path: string): any
	local globals = table.clone(environment)
	globals.script = node(path)
	return luau.load(fs.readFile(`{path}.luau`), {
		debugName = path,
		environment = globals,
	})()
end

local function requirePath(path: string): any
	if modules[path] == nil then
		modules[path] = load(path)
	end
	return modules[path]
end

environment.require = function(target)
	return requirePath(target.path)
end

local battle = requirePath(`{REPLICATED}/BattleConfig`)
local roster = requirePath(`{REPLICATED}/HeroRoster`)
local bonds = requirePath(`{REPLICATED}/BondConfig`)
local campaign = requirePath(`{REPLICATED}/Shared/TowerCampaignConfig`)
local perk = requirePath(PERK)
local lineupBuilder = requirePath(`{SERVER}/Lineup/LineupBattleSquad`)

local function equal(actual: any, expected: any, context: string)
	assert(actual == expected, `{context}: expected {tostring(expected)}, got {tostring(actual)}`)
end

local function template(id: string, atk: number): any
	return {
		id = id,
		name = id,
		hp = 500,
		atk = atk,
		spd = 110,
		def = 10,
		mastery = 2,
		faction = "jade",
		weapon = "fists",
		role = "striker",
	}
end

local function sameStats(actual: any, original: any, atk: number)
	equal(actual.atk, atk, `{actual.id} ATK`)
	for _, key in { "id", "hp", "maxHp", "def", "spd", "mastery" } do
		equal(actual[key], original[key], `{actual.id} {key}`)
	end
end

local expectedSeries = {
	world_boxer = "The Boxer",
	world_lookism = "Lookism",
	world_unordinary = "unOrdinary",
	world_eleceed = "Eleceed",
	world_tbate = "The Beginning After the End",
	world_orv = "Omniscient Reader's Viewpoint",
	world_sololeveling = "Solo Leveling",
}
local members: { [string]: { string } } = {}
for _, hero in roster.LaunchHeroes do
	local ids = members[hero.series] or {}
	table.insert(ids, hero.id)
	members[hero.series] = ids
end
local seen: { [string]: boolean } = {}
equal(#campaign.Worlds, 7, "campaign world count")
equal(campaign.MATCHING_SERIES_ATK_PERCENT, 5, "shared ATK percent")
for _, world in campaign.Worlds do
	equal(world.heroSeries, expectedSeries[world.id], world.id)
	assert(not seen[world.heroSeries], `Duplicate world for {world.heroSeries}`)
	seen[world.heroSeries] = true
	local matching = assert(members[world.heroSeries], world.id)[1]
	local allies = battle.buildSquad({ template(matching, 119) }, 1)
	perk.apply(world.id, allies)
	equal(allies[1].atk, 124, `{world.id} floors the perk for a single hero`)
end
for series in members do
	assert(seen[series], `No campaign world for {series}`)
end

local yu = "char_0600"
local awakened = assert(roster.getAwakening(yu)).evolved.id
equal(roster.getHero(awakened).awakensFrom, yu, "awakened Yu roster entry")
equal(roster.getHero(awakened).series, roster.getHero(yu).series, "awakened Yu series")
local lookism = "char_0001"
local boxer = "world_boxer"

local function checkSquad(worldId: any, lineup: { any }, expected: { number })
	local allies = battle.buildSquad(lineup, 1)
	local originals = {}
	for _, unit in allies do
		table.insert(originals, table.clone(unit))
	end
	perk.apply(worldId, allies)
	for slot, unit in allies do
		sameStats(unit, originals[slot], expected[slot])
	end
end

equal(#bonds.evaluate({ yu }), 0, "single Yu activates no bond")
local mixed = { template(yu, 119), template(lookism, 200), template(awakened, 119) }
checkSquad(boxer, mixed, { 124, 200, 124 })
checkSquad("world_lookism", mixed, { 119, 210, 119 })
checkSquad("world_eleceed", mixed, { 119, 200, 119 })
checkSquad(nil, mixed, { 119, 200, 119 })
checkSquad("unknown_world", mixed, { 119, 200, 119 })
checkSquad(42, mixed, { 119, 200, 119 })
checkSquad(boxer, { template("unknown_hero", 200) }, { 200 })
for _, id in roster.STARTERS do
	equal(roster.getHero(id).series, nil, `{id} is a legacy hero`)
	checkSquad(boxer, { template(id, 200) }, { 200 })
end
local fallbackAtk = {}
for _, starter in battle.StarterSquad do
	table.insert(fallbackAtk, starter.atk)
end
checkSquad(boxer, battle.StarterSquad, fallbackAtk)

local function form(ids: { string }, level: number): (any, any)
	local entries = {}
	for _, id in ids do
		table.insert(entries, { heroId = id, level = level, stars = 1 })
	end
	local team = bonds.computeTeam(entries)
	return lineupBuilder.build(ids, team.heroStats, { [yu] = 2 }), team
end

local boxerPair = { yu, members["The Boxer"][2] }
local bonded, team = form(boxerPair, 25)
assert(team.multipliers.ATK > 1, "Boxer pair receives an ATK bond")
assert(team.heroStats[yu].ATK > roster.computeStats(yu, 25, 1).ATK, "BondConfig did not raise Yu's ATK")
local bondedAtk, openingAtk = {}, {}
for _, entry in bonded do
	table.insert(bondedAtk, entry.atk)
	table.insert(openingAtk, math.floor(entry.atk * 105 / 100))
	table.freeze(entry)
end
table.freeze(bonded)
checkSquad(boxer, bonded, openingAtk)
checkSquad(boxer, bonded, openingAtk)
checkSquad(nil, bonded, bondedAtk)

-- Connect the real Storyline action and arena BindableFunction using fake Instances.
local function signal(): any
	local listeners = {}
	return {
		Connect = function(_, callback)
			table.insert(listeners, callback)
		end,
		fire = function(_, ...)
			for _, callback in listeners do
				callback(...)
			end
		end,
	}
end

local function instance(class: string): any
	local children: { [string]: any } = {}
	local object: any = {
		_children = children,
		FindFirstChild = function(_, name: string)
			return children[name]
		end,
		IsA = function(_, name: string)
			return name == class
		end,
	}
	if class == "RemoteEvent" then
		object.OnServerEvent = signal()
		object.sent = {}
		object.FireClient = function(self, _, payload)
			table.insert(self.sent, payload)
		end
	elseif class == "BindableFunction" then
		object.Invoke = function(self, ...)
			return self.OnInvoke(...)
		end
	elseif class == "BindableEvent" then
		object.Fire = function() end
	end
	return setmetatable(object, {
		__newindex = function(self, key, value)
			rawset(self, key, value)
			if key == "Parent" then
				value._children[self.Name] = self
			end
		end,
	})
end

local function child(class: string, name: string, parent: any): any
	local object = instance(class)
	object.Name = name
	object.Parent = parent
	return object
end

local now = 1000
local INITIAL_SEED = 7919
local seed = INITIAL_SEED

local function nextRoll(): number
	seed = (seed * 48271) % 2147483647
	return seed / 2147483647
end

local tasks: { thread } = {}
local function resume(thread: thread)
	local ok, err = coroutine.resume(thread)
	assert(ok, tostring(err))
end
local lineup: { any } = {}
local attributes: { [string]: any } = { MurimLineup = "test lineup" }
local player = {
	Parent = nil :: any,
	GetAttribute = function(_, name: string)
		return attributes[name]
	end,
	SetAttribute = function(_, name: string, value: any)
		attributes[name] = value
	end,
	GetAttributeChangedSignal = signal,
}
services.Players = {
	PlayerAdded = signal(),
	PlayerRemoving = signal(),
	GetPlayers = function()
		return { player }
	end,
}
player.Parent = services.Players
services.RunService = {
	IsServer = function()
		return true
	end,
}
services.HttpService = {
	JSONDecode = function()
		return lineup
	end,
}
services.ServerStorage = instance("Folder")
rawset(services.ReplicatedStorage, "_children", {})
rawset(services.ReplicatedStorage, "FindFirstChild", function(self, name)
	return self._children[name]
end)
-- The harness uses the public server lineup service entry point for the arena's fresh squad.
rawset(services.ServerScriptService, "FindFirstChild", function(_, name)
	assert(name == "HeroLineupService", name)
	return {
		path = `{SERVER}/HeroLineupService`,
		IsA = function(_, class)
			return class == "ModuleScript"
		end,
	}
end)
modules[`{SERVER}/HeroLineupService`] = {
	getBattleSquad = function()
		return lineup
	end,
}

local function noop() end
modules[`{SERVER}/Persistence/PlayerData`] = {
	registerSection = noop,
	waitForProfile = function()
		return { storyline = { highestStage = 1 } }
	end,
}
modules[`{SERVER}/Stages/StageService`] = {
	bindBattle = noop,
	recordProgress = noop,
	waitForProgress = function()
		return { highestCleared = 0, level = 1, xp = 0 }
	end,
}
modules[`{SERVER}/Bounties/BountyProgress`] = { record = noop }
modules[`{SERVER}/Analytics/AnalyticsHook`] = { record = noop }
modules[`{SERVER}/Feats/FeatProgress`] = { add = noop, reach = noop }
local economy = child("Folder", "StoryEconomyBridge", services.ServerStorage)
for _, name in { "GrantCoins", "GrantGems" } do
	child("BindableFunction", name, economy).OnInvoke = function()
		return true
	end
end
child("BindableEvent", "GrantEdicts", child("Folder", "SummoningBridge", services.ServerStorage))

environment.Instance = { new = instance }
environment.os = {
	clock = function()
		return now
	end,
}
environment.task = {
	spawn = function(fn, ...)
		local args = table.pack(...)
		table.insert(
			tasks,
			coroutine.create(function()
				fn(table.unpack(args, 1, args.n))
			end)
		)
	end,
	wait = coroutine.yield,
}
environment.Random = {
	new = function()
		return { NextNumber = nextRoll }
	end,
}
environment.warn = function(message)
	error(message)
end

local openings: { any } = {}
local newBattle = battle.newBattle
battle.newBattle = function(allies, enemies)
	local result = newBattle(allies, enemies)
	local startingAllies, startingEnemies = {}, {}
	for i, ally in allies do
		startingAllies[i] = table.clone(ally)
	end
	for i, enemy in enemies do
		startingEnemies[i] = table.clone(enemy)
	end
	table.insert(openings, { allies = startingAllies, enemies = startingEnemies, battle = result })
	return result
end

load(`{SERVER}/AutoBattleService.server`)
load(`{SERVER}/Storyline/StorylineService.server`)
local loop, loadStory = tasks[1], tasks[2]
resume(loop)
resume(tasks[3])
resume(loadStory)

local arenaRemotes = requirePath(`{REPLICATED}/BattleRemotes`)
local storyRemotes = requirePath(`{REPLICATED}/Shared/StorylineRemotes`)
local storyFolder = services.ReplicatedStorage:FindFirstChild(storyRemotes.FOLDER_NAME)
local action = storyFolder:FindFirstChild(storyRemotes.ACTION).OnServerEvent
local storyResults = storyFolder:FindFirstChild(storyRemotes.RESULT).sent
local sync = arenaRemotes.get(arenaRemotes.RequestSync).OnServerEvent
local starts = arenaRemotes.get(arenaRemotes.BattleStart).sent
local actions = arenaRemotes.get(arenaRemotes.BattleAction).sent
local ends = arenaRemotes.get(arenaRemotes.BattleEnd).sent
sync:fire(player)

local bridge = services.ServerStorage:FindFirstChild("ArenaBattleBridge"):FindFirstChild("RunStoryline")
local invoke = bridge.OnInvoke
local dispatches: { any } = {}
bridge.OnInvoke = function(...)
	local dispatch = { args = table.pack(...) }
	table.insert(dispatches, dispatch)
	dispatch.results = table.pack(invoke(...))
	return table.unpack(dispatch.results, 1, dispatch.results.n)
end

local function send(...: any): thread
	now += 2
	local args = table.pack(...)
	local request = coroutine.create(function()
		action:fire(player, table.unpack(args, 1, args.n))
	end)
	resume(request)
	return request
end

local challenge = storyRemotes.Actions.ChallengeTower
local act1, act6 = "world_boxer_1", "world_boxer_6"
for _, pair in
	{
		{ "unknown_world", act1 },
		{ boxer, "unknown_stage" },
		{ boxer, act6 },
		{ "world_lookism", act1 },
		{ "world_lookism", "world_lookism_1" },
	}
do
	equal(coroutine.status(send(challenge, pair[1], pair[2])), "dead", "invalid challenge returned")
end
equal(#dispatches, 0, "invalid challenges never reached the bridge")
equal(#openings, 0, "invalid challenges never fought")

local function finish(request: thread, resync: boolean?): any
	local before = #openings
	local endCount = #ends
	seed = INITIAL_SEED
	resume(loop)
	equal(#openings, before + 1, "exactly one battle opened")
	if resync then
		local startCount = #starts
		local actionCount = #actions
		sync:fire(player)
		equal(#starts, startCount + 1, "resync sent one snapshot")
		equal(starts[startCount + 1].id, starts[startCount].id, "resync battle ID")
		equal(#actions, actionCount, "resync did not run combat")
		equal(#openings, before + 1, "resync did not construct a battle")
		for _, ally in openings[#openings].allies do
			equal(openings[#openings].battle.byUid[ally.uid].atk, ally.atk, "resync preserves opening ATK")
		end
	end
	for _ = 1, 1000 do
		if #ends > endCount then
			break
		end
		resume(loop)
	end
	equal(#ends, endCount + 1, "battle ended")
	resume(request)
	equal(coroutine.status(request), "dead", "bridge returned")
	local opening = openings[#openings]
	local damage, losses = 0, 0
	for _, enemy in opening.enemies do
		damage += math.max(enemy.maxHp - math.max(opening.battle.byUid[enemy.uid].hp, 0), 0)
	end
	for _, ally in opening.allies do
		if opening.battle.byUid[ally.uid].hp <= 0 then
			losses += 1
		end
	end
	local results = dispatches[#dispatches].results
	equal(results.n, 4, "bridge arity")
	equal(results[1], ends[#ends].result, "bridge outcome")
	equal(results[2], opening.battle.round, "bridge rounds")
	equal(results[3], damage, "bridge enemy damage")
	equal(results[4], losses == 0, "bridge survivors")
	opening.outcome, opening.rounds, opening.losses = results[1], results[2], losses
	return opening
end

lineup = { template(lookism, 119), template(yu, 200) }
local request = send(challenge, boxer, act1, 17, { worldId = "world_lookism", atk = 9 })
local dispatch = dispatches[#dispatches]
equal(dispatch.args[5], nil, "client extra data did not set the boost")
equal(dispatch.args[7], act1, "canonical campaign stage")
equal(#openings, 0, "request waited for arena")
lineup = { table.freeze(template(yu, 119)), table.freeze(template(lookism, 200)) }
table.freeze(lineup)
local first = finish(request, true)
equal(first.allies[1].id, yu, "arena rebuilt queued lineup")
equal(first.allies[1].atk, 124, "queued matching ally got 5% floored")
equal(first.allies[2].atk, 200, "queued nonmatching ally kept ATK")
equal(storyResults[#storyResults].towerRequestId, 17, "campaign request ID still echoed")
equal(storyResults[#storyResults].firstClear, true, "unlocked first attempt cleared")
local retry = finish(send(challenge, boxer, act1))
equal(storyResults[#storyResults].firstClear, false, "retry is a replay")
for i, ally in retry.allies do
	sameStats(ally, first.allies[i], first.allies[i].atk)
end
local legacy = finish(send(storyRemotes.Actions.Challenge, 1))
equal(dispatches[#dispatches].args[7], nil, "legacy Storyline campaign stage")
equal(legacy.allies[1].atk, 119, "legacy Storyline uses original ATK after campaign")
equal(legacy.allies[2].atk, 200, "legacy mixed ally ATK")

local function queueArena(enemy: any, boost: any?, stageId: string?): thread
	local thread = coroutine.create(function()
		bridge:Invoke(player, 1, "W1 Act 1", { enemy }, boost, nil, stageId)
	end)
	resume(thread)
	return thread
end

local function testEnemy(hp: number, atk: number, spd: number): any
	local row = template("test_enemy", atk)
	row.hp, row.spd = hp, spd
	local enemy = battle.buildSquad({ row }, 1)[1]
	enemy.uid, enemy.side = "e1", "enemy"
	return enemy
end

lineup = { table.freeze(template(yu, 119)) }
local timedOut = queueArena(testEnemy(500, 10, 1), nil, act1)
now += 9
resume(timedOut)
equal(coroutine.status(timedOut), "dead", "unstarted encounter expired")
equal(dispatches[#dispatches].results[1], nil, "expired encounter never fought")

local stalled = finish(queueArena(testEnemy(1e6, 1, 1), nil, act1))
equal(stalled.outcome, "timeout", "started campaign encounter ran out of rounds")
equal(stalled.allies[1].atk, 124, "timed-out fight started with the perk")
local nonCampaign = finish(queueArena(testEnemy(500, 10, 1)))
equal(nonCampaign.allies[1].atk, 119, "original ATK after a campaign timeout")
local boosted = finish(queueArena(testEnemy(500, 10, 1), { atk = 2, hp = 1, def = 1 }))
equal(boosted.allies[1].atk, 238, "fifth-argument boost retains its existing behavior")
local unknown = finish(queueArena(testEnemy(500, 10, 1), nil, "unknown_stage"))
equal(unknown.allies[1].atk, 119, "unknown campaign stage grants no perk")

local enemy = testEnemy(1500, 10, 1)
local enemyStart = table.clone(enemy)
local combined = queueArena(enemy, { atk = 2, hp = 1, def = 1 }, act1)
local previousActionCount = #actions
local combat = finish(combined, true)
equal(combat.allies[1].atk, 249, "campaign perk floors after the encounter boost")
sameStats(combat.enemies[1], enemyStart, enemyStart.atk)
seed = INITIAL_SEED
for i, actor in { "a1", "e1", "a1" } do
	local actionPayload = actions[previousActionCount + i].action
	equal(actionPayload.actor, actor, "fixed-seed attack order")
	local crit, roll = nextRoll() < battle.CRIT_CHANCE, nextRoll()
	if actor == "a1" then
		local hit = actionPayload.hits[1]
		equal(hit.crit, crit, "fixed-seed critical roll")
		equal(hit.amount, battle.damage(249, enemyStart.def, roll, crit), "fixed-seed damage across the resync")
	end
end
local lost = finish(queueArena(testEnemy(500, 10000, 1000)))
equal(lost.losses, 1, "fourth bridge result also covers a knockout")

-- Compare both Boxer acts with real enemies and rules, holding the lineup and seed fixed.
local rosterIds = { yu, boxerPair[2], lookism, "char_0100", "char_0200" }
lineup = form(rosterIds, 6)
for act = 2, 6 do
	local clear = finish(send(challenge, boxer, `world_boxer_{act}`))
	equal(clear.outcome, "victory", `Boxer Act {act} unlocked the next act or replay`)
end
for _, stageId in { act1, act6 } do
	local apply = perk.apply
	perk.apply = noop
	local baseline = finish(send(challenge, boxer, stageId))
	local baselineStars = storyResults[#storyResults].towerAttemptStars
	perk.apply = apply
	local eligible = finish(send(challenge, boxer, stageId))
	local eligibleStars = storyResults[#storyResults].towerAttemptStars
	for i, ally in eligible.allies do
		local original = baseline.allies[i]
		local expected = if roster.getHero(ally.id).series == expectedSeries[boxer]
			then math.floor(original.atk * 105 / 100)
			else original.atk
		sameStats(ally, original, expected)
	end
	for i, opponent in eligible.enemies do
		sameStats(opponent, baseline.enemies[i], baseline.enemies[i].atk)
	end
	for _, sample in { { baseline, baselineStars }, { eligible, eligibleStars } } do
		local result, stars = sample[1], sample[2]
		local expected = if result.outcome == "victory"
			then campaign.starsForVictory(result.rounds, result.losses == 0)
			else nil
		equal(stars, expected, `{stageId} replay stars`)
	end
	print(
		`{stageId} fixed seed, Yu ATK {baseline.allies[1].atk} -> {eligible.allies[1].atk}, `
			.. `rounds {baseline.rounds} -> {eligible.rounds}, losses {baseline.losses} -> {eligible.losses}, `
			.. `stars {baselineStars or 0} -> {eligibleStars or 0} ({baseline.outcome} -> {eligible.outcome})`
	)
end

local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/StorylineUI.client.luau")
local line = assert(ui:match("local perk = ([^\n]+)"))
assert(
	line:find("{world.heroSeries}", 1, true) and line:find("{TowerCampaignConfig.MATCHING_SERIES_ATK_PERCENT}", 1, true)
)
assert(ui:find("worldHeader.text.Text = `{world.synopsis} {material.name}: {owned} owned.\\n{perk}`", 1, true))
local caption = assert(ui:match("worldHeader = WebtoonPanel.caption%(towerList, ({.-})%)"))
assert(not caption:find("size =", 1, true) and not ui:find("worldHeader.root.Size", 1, true))
local panel = fs.readFile(`{REPLICATED}/Shared/WebtoonPanel.luau`)
local captionSource = assert(panel:match("function WebtoonPanel.caption(.-)return {"))
assert(
	captionSource:find(
		"automaticSize = if options.size then Enum.AutomaticSize.None else Enum.AutomaticSize.Y",
		1,
		true
	)
)
assert(captionSource:find("body.AutomaticSize = Enum.AutomaticSize.Y", 1, true))
assert(captionSource:find("body.TextWrapped = true", 1, true))
for _, world in campaign.Worlds do
	local copy = luau.load("return " .. line, {
		environment = { world = world, TowerCampaignConfig = campaign },
	})()
	equal(copy, `{world.heroSeries} heroes gain +5% ATK here.`, "world header copy")
	assert(not copy:find("[^ -~]"), "discovery copy must use English ASCII")
end
print("worldseriesperk: header binding and phone auto-sizing checked at source level")
print("worldseriesperk: seven series, flooring, bonds, retry, live bridge, combat and resync OK")
