--!strict

--[[
	Headless verification for 真傳 hero Lv 25 / 100 / 200 passives:
	  lune run tools/verify/passives.luau            validate passive defs + Lv threshold checks
	  lune run tools/verify/passives.luau --balance  run 3-stage headless balance sim via AutoBattleService

	Loads HeroRoster, BattleConfig, Techniques and the real AutoBattleService.server.luau headless.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local serde = require("@lune/serde")

local ROOT = "src/ReplicatedStorage"

local KNOWN_STATS: { [string]: boolean } = {
	atk = true,
	hp = true,
	def = true,
	spd = true,
}

local KNOWN_SCOPES: { [string]: boolean } = {
	self = true,
	ally = true,
	faction = true,
	behind = true,
}

local KNOWN_EFFECTS: { [string]: boolean } = {
	ally_low_hp_def = true,
	behind_dmg_reduce = true,
	boss_atk = true,
	crit_damage = true,
	crit_rate = true,
	crit_spd = true,
	def_per_ally = true,
	dodge = true,
	dominion_atk = true,
	execute_below = true,
	first_control_immune = true,
	first_hit_dodge = true,
	first_turn_spd = true,
	first_turn_untargetable = true,
	guard_backline = true,
	heal_power = true,
	heal_received = true,
	high_hp_def = true,
	hit_poison = true,
	hit_shred_def = true,
	ignore_def = true,
	kill_extra_action = true,
	kill_heal = true,
	lifesteal = true,
	low_hp_atk = true,
	missing_hp_atk = true,
	poison_amp = true,
	poison_immune = true,
	poison_weaken = true,
	reflect_damage = true,
	reflect_melee = true,
	revive_ally = true,
	revive_self = true,
	skill_aoe = true,
	skill_damage = true,
	skill_double_hit = true,
	skill_energy_refund = true,
	skill_heal_allies = true,
	start_energy = true,
	stun_immune = true,
	survive_fatal = true,
	turn_regen = true,
}

-- Pure-data module loader ---------------------------------------------------------------------------

local loaded: { [string]: any } = {}
local function pathNode(path: string): any
	return setmetatable({ __path = path }, {
		__index = function(_, key: string): any
			if key == "Parent" then
				return pathNode((string.gsub(path, "/[^/]+$", "")))
			end
			return pathNode(`{path}/{key}`)
		end,
	})
end

local Color3 = {
	fromRGB = function(r: number, g: number, b: number): any
		return { R = r / 255, G = g / 255, B = b / 255 }
	end,
}

local function loadModule(path: string): any
	if loaded[path] == nil then
		loaded[path] = luau.load(fs.readFile(`{path}.luau`), {
			debugName = path,
			environment = {
				script = pathNode(path),
				Color3 = Color3,
				game = {
					GetService = function(_self: any, name: string): any
						if name == "ReplicatedStorage" then
							return pathNode(ROOT)
						end
						return {}
					end,
				},
				require = function(target: any): any
					return loadModule(target.__path)
				end,
			},
		})()
	end
	return loaded[path]
end

local HeroRoster = loadModule(`{ROOT}/HeroRoster`)
local BattleConfig = loadModule(`{ROOT}/BattleConfig`)
local Techniques = loadModule(`{ROOT}/Shared/Techniques`)
local StorylineConfig = loadModule(`{ROOT}/Shared/StorylineConfig`)
local BondConfig = loadModule(`{ROOT}/BondConfig`)
local LineupBattleSquad = loadModule("src/ServerScriptService/Lineup/LineupBattleSquad")

local function finite(value: any): boolean
	return type(value) == "number" and value == value and math.abs(value) ~= math.huge
end

-- Headless AutoBattleService harness ----------------------------------------------------------------

local function makeSignal()
	local listeners: { (...any) -> () } = {}
	return {
		Connect = function(_self: any, fn: (...any) -> ())
			table.insert(listeners, fn)
			return {
				Disconnect = function() end,
			}
		end,
		Fire = function(_self: any, ...: any)
			for _, fn in listeners do
				fn(...)
			end
		end,
	}
end

type Harness = {
	runStoryline: (
		player: any,
		stage: number,
		stageName: string,
		enemies: { any }
	) -> (string?, number, { [string]: { any } }),
	syncPlayer: (player: any) -> { [string]: { any } },
	addPlayer: (squadLevel: number, lineup: { any }?, lineupJson: { any }?) -> any,
	removePlayer: (player: any) -> (),
	setSeed: (seed: number) -> (),
}

local function bootAutoBattle(initialSeed: number): Harness
	local now = 0
	local rngState = initialSeed
	local function nextRand(): number
		rngState = (rngState * 1103515245 + 12345) % 2147483648
		return rngState / 2147483648
	end

	type TaskEntry = { thread: thread, wakeAt: number }
	local queue: { TaskEntry } = {}
	local function enqueue(thread: thread, wakeAt: number)
		table.insert(queue, { thread = thread, wakeAt = wakeAt })
	end

	local function stepOnce(): boolean
		if #queue == 0 then
			return false
		end
		local bestIdx = 1
		for i = 2, #queue do
			if queue[i].wakeAt < queue[bestIdx].wakeAt then
				bestIdx = i
			end
		end
		local item = table.remove(queue, bestIdx) :: TaskEntry
		if item.wakeAt > now then
			now = item.wakeAt
		end
		local ok, err = coroutine.resume(item.thread)
		if not ok then
			error(tostring(err))
		end
		return true
	end

	local fakeTask = {
		spawn = function(fn: (...any) -> (), ...: any)
			local args = { ... }
			local thread = coroutine.create(function()
				fn(table.unpack(args))
			end)
			local ok, err = coroutine.resume(thread)
			if not ok then
				error(tostring(err))
			end
			return thread
		end,
		wait = function(dt: number?): number
			local delay = if type(dt) == "number" and dt > 0 then dt else 0.01
			local thread = coroutine.running()
			enqueue(thread, now + delay)
			coroutine.yield()
			return delay
		end,
	}

	local captured: { [string]: { any } } = {}
	local remoteObjs: { [string]: any } = {}
	local function getRemote(name: string): any
		if not remoteObjs[name] then
			local sig = makeSignal()
			remoteObjs[name] = {
				OnServerEvent = sig,
				FireClient = function(_self: any, _player: any, payload: any)
					captured[name] = captured[name] or {}
					table.insert(captured[name], payload)
				end,
				_fireServer = function(player: any, ...: any)
					sig:Fire(player, ...)
				end,
			}
		end
		return remoteObjs[name]
	end

	local BattleRemotes = {
		RemoteNames = {
			"BattleSync",
			"BattleStart",
			"BattleRound",
			"BattleAction",
			"BattleEnd",
			"RequestSync",
			"SetSpeed",
			"ChallengeStage",
			"DialogueDone",
		},
		BattleSync = "BattleSync",
		BattleStart = "BattleStart",
		BattleRound = "BattleRound",
		BattleAction = "BattleAction",
		BattleEnd = "BattleEnd",
		RequestSync = "RequestSync",
		SetSpeed = "SetSpeed",
		ChallengeStage = "ChallengeStage",
		DialogueDone = "DialogueDone",
		SPEEDS = { 1, 2, 3 },
		get = getRemote,
	}

	local playersList: { any } = {}
	local playerAddedSig = makeSignal()
	local playerRemovingSig = makeSignal()
	local PlayersService = {
		PlayerAdded = playerAddedSig,
		PlayerRemoving = playerRemovingSig,
		GetPlayers = function()
			return playersList
		end,
	}

	local savedLevels: { [any]: number } = {}
	local StageService = {
		waitForProgress = function(player: any)
			return { highestCleared = 0, level = savedLevels[player] or 1, xp = 0 }
		end,
		recordProgress = function() end,
		bindBattle = function() end,
	}
	local GearService = {
		grantArenaRewards = function() end,
	}
	local BountyProgress = {
		record = function() end,
	}

	local serverStorageChildren: { [string]: any } = {}
	local ServerStorage = {
		_children = serverStorageChildren,
	}

	local function makeInstance(className: string): any
		local obj: any = {
			ClassName = className,
			Name = className,
			_children = {},
			OnInvoke = nil,
		}
		function obj:Invoke(...: any)
			return obj.OnInvoke(...)
		end
		return setmetatable(obj, {
			__newindex = function(t: any, k: string, v: any)
				if k == "Parent" then
					rawset(t, "Parent", v)
					if v and v._children then
						v._children[t.Name] = t
					end
				else
					rawset(t, k, v)
				end
			end,
			__index = function(t: any, k: string): any
				return t._children[k]
			end,
		})
	end

	local ReplicatedStorage = {
		BattleConfig = BattleConfig,
		BattleRemotes = BattleRemotes,
		HeroRoster = HeroRoster,
		Shared = {
			Techniques = Techniques,
		},
	}

	local ServerScriptService = {
		Bounties = { BountyProgress = BountyProgress },
		Gear = { GearService = GearService },
		Stages = { StageService = StageService },
		FindFirstChild = function()
			return nil
		end,
	}

	local HttpService = {
		JSONDecode = function(_self: any, s: string)
			return serde.decode("json", s)
		end,
		JSONEncode = function(_self: any, v: any)
			return serde.encode("json", v)
		end,
	}

	local serviceEnv = {
		game = {
			GetService = function(_self: any, name: string): any
				if name == "HttpService" then
					return HttpService
				elseif name == "Players" then
					return PlayersService
				elseif name == "ReplicatedStorage" then
					return ReplicatedStorage
				elseif name == "ServerScriptService" then
					return ServerScriptService
				elseif name == "ServerStorage" then
					return ServerStorage
				end
				return {}
			end,
		},
		require = function(target: any): any
			return target
		end,
		Instance = { new = makeInstance },
		Random = {
			new = function()
				return {
					NextNumber = function()
						return nextRand()
					end,
				}
			end,
		},
		task = fakeTask,
		os = {
			clock = function()
				return now
			end,
		},
		Color3 = Color3,
	}

	luau.load(fs.readFile("src/ServerScriptService/AutoBattleService.server.luau"), {
		debugName = "AutoBattleService",
		environment = serviceEnv,
	})()

	local bridge = serverStorageChildren.ArenaBattleBridge
	assert(bridge and bridge.RunStoryline, "ArenaBattleBridge.RunStoryline not registered")

	local function makePlayer(squadLevel: number, lineup: { any }?, lineupJson: { any }?): any
		local attrs: { [string]: any } = {}
		local attrSignals: { [string]: any } = {}
		if lineup then
			attrs.MurimLineup = serde.encode("json", lineup)
		end
		if lineupJson then
			attrs.MurimLineupJSON = serde.encode("json", lineupJson)
		end
		local player: any = {
			Parent = PlayersService,
			GetAttribute = function(_self: any, key: string): any
				return attrs[key]
			end,
			SetAttribute = function(_self: any, key: string, value: any)
				attrs[key] = value
				if attrSignals[key] then
					attrSignals[key]:Fire()
				end
			end,
			GetAttributeChangedSignal = function(_self: any, key: string)
				attrSignals[key] = attrSignals[key] or makeSignal()
				return attrSignals[key]
			end,
		}
		savedLevels[player] = squadLevel
		table.insert(playersList, player)
		playerAddedSig:Fire(player)
		getRemote("RequestSync")._fireServer(player)
		-- Let initial progress load and first idle wave begin.
		for _ = 1, 5 do
			stepOnce()
		end
		return player
	end

	local function removePlayer(player: any)
		player.Parent = nil
		playerRemovingSig:Fire(player)
		for i, p in playersList do
			if p == player then
				table.remove(playersList, i)
				break
			end
		end
		-- Drain any exited tasks.
		for _ = 1, 5 do
			if not stepOnce() then
				break
			end
		end
	end

	local function syncPlayer(player: any): { [string]: { any } }
		captured = {}
		getRemote("RequestSync")._fireServer(player)
		return captured
	end

	local function runStoryline(
		player: any,
		stage: number,
		stageName: string,
		enemies: { any }
	): (string?, number, { [string]: { any } })
		captured = {}
		local done = false
		local outResult: string? = nil
		local outRounds = 0
		fakeTask.spawn(function()
			outResult, outRounds = bridge.RunStoryline:Invoke(player, stage, stageName, enemies)
			done = true
		end)
		local guard = 0
		while not done and guard < 20000 do
			guard += 1
			if not stepOnce() then
				break
			end
		end
		assert(done, "RunStoryline did not finish")
		-- Keep only events belonging to the storyline battle (ignoring the interrupted idle wave).
		local storyId: number? = nil
		for _, startEv in captured.BattleStart or {} do
			if startEv.storyline then
				storyId = startEv.id
			end
		end
		local outEvents: { [string]: { any } } = {}
		if storyId ~= nil then
			for name, list in captured do
				local filtered = {}
				for _, ev in list do
					if ev.id == storyId or ev.id == nil then
						table.insert(filtered, ev)
					end
				end
				outEvents[name] = filtered
			end
		end
		captured = {}
		return outResult, outRounds, outEvents
	end

	return {
		addPlayer = makePlayer,
		removePlayer = removePlayer,
		syncPlayer = syncPlayer,
		runStoryline = runStoryline,
		setSeed = function(seed: number)
			rngState = seed
		end,
	}
end

-- Balance sim (--balance) ---------------------------------------------------------------------------

local function buildStoryEnemies(stage: number): { any }
	local enemies = BattleConfig.buildSquad(StorylineConfig.buildEnemyTemplates(stage), 1)
	for slot, unit in enemies do
		unit.side = "enemy"
		unit.uid = `e{slot}`
		unit.isBoss = slot == 1
	end
	return enemies
end

local function buildStarterParty(heroLevel: number): ({ any }, { any })
	local team = HeroRoster.STARTERS
	local entries: { any } = {}
	for _, heroId in team do
		table.insert(entries, {
			heroId = heroId,
			level = heroLevel,
			stars = 5,
			gear = { weapon = 0, robe = 0, talisman = 0 },
		})
	end
	local computed = BondConfig.computeTeam(entries)
	local squad = LineupBattleSquad.build(team, computed.heroStats)
	local lineupJson = {}
	for slot, heroId in team do
		local def = HeroRoster.getHero(heroId)
		table.insert(lineupJson, {
			slot = slot,
			heroId = heroId,
			name = def.name,
			faction = def.faction,
			level = heroLevel,
		})
	end
	return squad, lineupJson
end

if table.find(process.args, "--balance") then
	local SEEDS = 100
	-- Three stages: early (stage 10, Lv 25 passives), mid (stage 60, Lv 100 passives), late (stage 115, Lv 200 passives).
	-- Squad levels are chosen near each stage's ~50% baseline so win-rate and damage shifts are directly observable.
	local FIXTURES = {
		{ label = "Early", stage = 10, heroLevel = 25, squadLevel = 2 },
		{ label = "Mid", stage = 60, heroLevel = 100, squadLevel = 74 },
		{ label = "Late", stage = 115, heroLevel = 200, squadLevel = 155 },
	}
	print(`party: HeroRoster.STARTERS ({table.concat(HeroRoster.STARTERS, ", ")}), {SEEDS} seeded fights/stage`)
	print("stage  boss                       heroLv  squadLv  win%    avgAllyDmg  avgRounds")
	local harness = bootAutoBattle(1)
	for _, fx in FIXTURES do
		local squad, lineupJson = buildStarterParty(fx.heroLevel)
		local player = harness.addPlayer(fx.squadLevel, squad, lineupJson)
		local wins, totalDmg, totalRounds = 0, 0, 0
		for seed = 1, SEEDS do
			harness.setSeed(seed * 7919 + fx.stage)
			local enemies = buildStoryEnemies(fx.stage)
			local result, rounds, events = harness.runStoryline(player, fx.stage, `Stage {fx.stage}`, enemies)
			if result == "victory" then
				wins += 1
			end
			totalRounds += rounds
			for _, ev in events.BattleAction or {} do
				if ev.action and string.sub(ev.action.actor, 1, 1) == "a" and ev.action.kind ~= "heal" then
					for _, hit in ev.action.hits or {} do
						totalDmg += hit.amount or 0
					end
				end
			end
		end
		harness.removePlayer(player)
		local bossId = StorylineConfig.getStage(fx.stage).boss.id
		print(
			string.format(
				"%5d  %-26s %6d  %7d  %5.1f%%  %10.0f  %9.2f",
				fx.stage,
				bossId,
				fx.heroLevel,
				fx.squadLevel,
				wins / SEEDS * 100,
				totalDmg / SEEDS,
				totalRounds / SEEDS
			)
		)
	end
	process.exit(0)
end

-- (a) Validate every hero's passive defs ------------------------------------------------------------

local checks = 0
local failures: { string } = {}
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end

local EXPECTED_LEVELS = { 25, 100, 200 }
local statPassiveCount = 0
local effectPassiveCount = 0

for _, hero in HeroRoster.Heroes do
	local id = hero.id
	check(#hero.passives == 3, `{id}: expected 3 passives, got {#hero.passives}`)
	for i, expectedLevel in EXPECTED_LEVELS do
		local p = hero.passives[i]
		check(p ~= nil, `{id}: missing passive {i}`)
		if not p then
			continue
		end
		check(p.unlockLevel == expectedLevel, `{id}: passive {i} unlockLevel {tostring(p.unlockLevel)} ~= {expectedLevel}`)
		check(type(p.name) == "string" and #p.name >= 3, `{id}: passive {i} name missing`)
		check(type(p.description) == "string" and #p.description >= 3, `{id}: passive {i} description missing`)

		local hasStat = p.stat ~= nil or p.pct ~= nil
		local hasEffect = p.effect ~= nil or p.value ~= nil
		check(hasStat ~= hasEffect, `{id} Lv{expectedLevel}: must define either (stat, pct) or (effect, value)`)

		if hasStat then
			statPassiveCount += 1
			check(KNOWN_STATS[p.stat :: string] == true, `{id} Lv{expectedLevel}: unknown stat "{tostring(p.stat)}"`)
			check(
				finite(p.pct) and (p.pct :: number) > 0 and (p.pct :: number) <= 1,
				`{id} Lv{expectedLevel}: insane pct {tostring(p.pct)}`
			)
		elseif hasEffect then
			effectPassiveCount += 1
			check(
				KNOWN_EFFECTS[p.effect :: string] == true,
				`{id} Lv{expectedLevel}: unknown effect "{tostring(p.effect)}"`
			)
			check(
				finite(p.value) and (p.value :: number) > 0 and (p.value :: number) <= 2,
				`{id} Lv{expectedLevel}: insane value {tostring(p.value)}`
			)
		end

		if p.scope ~= nil then
			check(KNOWN_SCOPES[p.scope] == true, `{id} Lv{expectedLevel}: unknown scope "{tostring(p.scope)}"`)
		end
		if p.threshold ~= nil then
			check(
				finite(p.threshold) and (p.threshold :: number) > 0 and (p.threshold :: number) <= 5,
				`{id} Lv{expectedLevel}: insane threshold {tostring(p.threshold)}`
			)
		end
		if p.turns ~= nil then
			check(
				finite(p.turns) and p.turns == math.floor(p.turns :: number) and (p.turns :: number) >= 1 and (p.turns :: number) <= 5,
				`{id} Lv{expectedLevel}: insane turns {tostring(p.turns)}`
			)
		end
	end
end

-- (b) Runtime threshold checks through real AutoBattleService.server.luau ---------------------------

local function dummyEnemy(hp: number, atk: number, def: number, spd: number, role: string?): any
	return {
		uid = "e1",
		id = "dummy",
		name = "Dummy",
		faction = "bandit",
		weapon = "saber",
		role = role or "striker",
		side = "enemy",
		slot = 1,
		hp = hp,
		maxHp = hp,
		atk = atk,
		def = def,
		spd = spd,
		isBoss = false,
		actions = 0,
		energy = 0,
		shield = 0,
		stun = 0,
		stunGuard = 0,
		staggered = false,
		charging = 0,
		phase = 1,
		raged = false,
	}
end

local function heroTemplate(id: string, hp: number, atk: number, def: number, spd: number, role: string?): any
	return {
		id = id,
		name = id,
		faction = "jade",
		weapon = "sword",
		role = role or "striker",
		hp = hp,
		atk = atk,
		def = def,
		spd = spd,
	}
end

local function heroJson(id: string, level: number, slot: number?): any
	return { slot = slot or 1, heroId = id, level = level }
end

local harness = bootAutoBattle(42)

-- 1. Lv 24 vs Lv 25 stat passive: Tang Gang (+8% HP)
do
	local tpl = { heroTemplate("tang_gang", 1000, 100, 50, 80, "guardian") }
	local p24 = harness.addPlayer(1, tpl, { heroJson("tang_gang", 24) })
	local _, _, ev24 = harness.runStoryline(p24, 1, "Test", { dummyEnemy(500, 10, 10, 50) })
	local start24 = ev24.BattleStart and ev24.BattleStart[#ev24.BattleStart]
	local hp24 = start24 and start24.allies[1].maxHp or 0
	harness.removePlayer(p24)

	local p25 = harness.addPlayer(1, tpl, { heroJson("tang_gang", 25) })
	local _, _, ev25 = harness.runStoryline(p25, 1, "Test", { dummyEnemy(500, 10, 10, 50) })
	local start25 = ev25.BattleStart and ev25.BattleStart[#ev25.BattleStart]
	local hp25 = start25 and start25.allies[1].maxHp or 0
	harness.removePlayer(p25)

	check(hp24 == 1000, `tang_gang Lv24 maxHp should be 1000 (not boosted), got {hp24}`)
	check(hp25 == 1080, `tang_gang Lv25 maxHp should be 1080 (+8% HP passive), got {hp25}`)
end

-- 2. Lv 24 vs Lv 25 faction stat aura: Elder Yun (+6% ATK to Mount Hua allies)
do
	local tpl = {
		heroTemplate("elder_yun", 1000, 100, 50, 90),
		heroTemplate("lin_mei", 1000, 100, 50, 110),
	}
	local p24 = harness.addPlayer(1, tpl, { heroJson("elder_yun", 24, 1), heroJson("lin_mei", 1, 2) })
	local sync24 = harness.syncPlayer(p24)
	local pow24 = sync24.BattleSync and sync24.BattleSync[1].teamPower or 0
	harness.removePlayer(p24)

	local p25 = harness.addPlayer(1, tpl, { heroJson("elder_yun", 25, 1), heroJson("lin_mei", 1, 2) })
	local sync25 = harness.syncPlayer(p25)
	local pow25 = sync25.BattleSync and sync25.BattleSync[1].teamPower or 0
	harness.removePlayer(p25)

	check(pow25 > pow24, `elder_yun Lv25 Mount Hua ATK aura should raise teamPower ({pow24} -> {pow25})`)
end

-- 3. Lv 99 vs Lv 100 named effect: Tang Gang (Barbed Links: attackers take 8% damage back)
do
	local tpl = { heroTemplate("tang_gang", 5000, 10, 10, 50, "guardian") }
	harness.setSeed(101)
	local p99 = harness.addPlayer(1, tpl, { heroJson("tang_gang", 99) })
	local _, _, ev99 = harness.runStoryline(p99, 1, "Test", { dummyEnemy(5000, 300, 10, 120) })
	harness.removePlayer(p99)

	harness.setSeed(101)
	local p100 = harness.addPlayer(1, tpl, { heroJson("tang_gang", 100) })
	local _, _, ev100 = harness.runStoryline(p100, 1, "Test", { dummyEnemy(5000, 300, 10, 120) })
	harness.removePlayer(p100)

	-- Compare enemy HP after the enemy's very first attack (before Tang Gang acts).
	local function firstEnemyActorHp(events: { [string]: { any } }): number
		for _, ev in events.BattleAction or {} do
			if ev.action and ev.action.actor == "e1" then
				-- Check enemy's remaining HP via next ally hit or end state; instead check total enemy HP lost after round 1.
				return 1
			end
		end
		return 0
	end
	local function enemyHpAfterFirstRound(events: { [string]: { any } }): number
		local hp = 5000
		for _, ev in events.BattleAction or {} do
			if ev.round == 1 and ev.action then
				for _, hit in ev.action.hits or {} do
					if hit.target == "e1" then
						hp = hit.hp
					end
				end
			end
		end
		return hp
	end
	check(firstEnemyActorHp(ev99) == 1 and firstEnemyActorHp(ev100) == 1, "tang_gang Lv99/100 enemy acted")
	local ehp99 = enemyHpAfterFirstRound(ev99)
	local ehp100 = enemyHpAfterFirstRound(ev100)
	check(ehp100 < ehp99, `tang_gang Lv100 reflect should lower enemy HP ({ehp99} vs {ehp100})`)
end

-- 4. Lv 199 vs Lv 200 named effect: Hua Xian (Return of the Plum: starts with full skill energy)
do
	local tpl = { heroTemplate("hua_xian", 1000, 100, 50, 100) }
	local p199 = harness.addPlayer(1, tpl, { heroJson("hua_xian", 199) })
	local _, _, ev199 = harness.runStoryline(p199, 1, "Test", { dummyEnemy(500, 10, 10, 50) })
	local e199 = ev199.BattleStart and ev199.BattleStart[#ev199.BattleStart].allies[1].energy or -1
	harness.removePlayer(p199)

	local p200 = harness.addPlayer(1, tpl, { heroJson("hua_xian", 200) })
	local _, _, ev200 = harness.runStoryline(p200, 1, "Test", { dummyEnemy(500, 10, 10, 50) })
	local e200 = ev200.BattleStart and ev200.BattleStart[#ev200.BattleStart].allies[1].energy or -1
	harness.removePlayer(p200)

	check(e199 == 0, `hua_xian Lv199 start energy should be 0, got {e199}`)
	check(e200 == 1, `hua_xian Lv200 start energy should be 1, got {e200}`)
end

-- 5. Lv 199 vs Lv 200 named effect: Bai Song (Unbending Pine: survives one fatal blow at 1 HP)
do
	local tpl = { heroTemplate("bai_song", 100, 10, 1, 50, "guardian") }
	local p199 = harness.addPlayer(1, tpl, { heroJson("bai_song", 199) })
	local _, _, ev199 = harness.runStoryline(p199, 1, "Test", { dummyEnemy(5000, 5000, 10, 120) })
	local firstHit199 = ev199.BattleAction and ev199.BattleAction[1] and ev199.BattleAction[1].action.hits[1]
	harness.removePlayer(p199)

	local p200 = harness.addPlayer(1, tpl, { heroJson("bai_song", 200) })
	local _, _, ev200 = harness.runStoryline(p200, 1, "Test", { dummyEnemy(5000, 5000, 10, 120) })
	local firstHit200 = ev200.BattleAction and ev200.BattleAction[1] and ev200.BattleAction[1].action.hits[1]
	harness.removePlayer(p200)

	check(firstHit199 and firstHit199.hp == 0, `bai_song Lv199 should die on fatal blow, got {firstHit199 and firstHit199.hp}`)
	check(firstHit200 and firstHit200.hp == 1, `bai_song Lv200 should survive fatal blow at 1 HP, got {firstHit200 and firstHit200.hp}`)
end

if #failures > 0 then
	print(`passives: {#failures} failure(s) out of {checks} checks`)
	for _, msg in failures do
		print("  FAIL: " .. msg)
	end
	process.exit(1)
end

print(
	`passives: {#HeroRoster.Heroes} heroes ({statPassiveCount} stat, {effectPassiveCount} effect), {checks} checks passed`
)
