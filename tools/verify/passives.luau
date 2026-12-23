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
local roblox = require("@lune/roblox")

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
	ward_damage = true,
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
local CompanionConfig = loadModule(`{ROOT}/Shared/CompanionConfig`)
local TowerCampaignConfig = loadModule(`{ROOT}/Shared/TowerCampaignConfig`)
local HeroPassives = loadModule(`{ROOT}/Shared/HeroPassives`)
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
	addPlayer: (squadLevel: number, lineup: { any }?, lineupJson: { any }?) -> (any, any),
	nextIdle: () -> { [string]: { any } },
	grantXp: (player: any, amount: number) -> (boolean, number?),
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
	local battleHooks: any
	local StageService = {
		waitForProgress = function(player: any)
			local level = savedLevels[player] or 1
			return { highestCleared = 0, level = level, xp = if level > 1 then 999 else 0 }
		end,
		recordProgress = function() end,
		bindBattle = function(hooks: any)
			battleHooks = hooks
		end,
	}
	local GearService = {
		grantArenaRewards = function() end,
	}
	local BountyProgress = {
		record = function() end,
	}

	local serverStorageChildren: { [string]: any } = {}
	local grantCoins = {
		IsA = function(_, className: string)
			return className == "BindableFunction"
		end,
		Invoke = function(_, player: any, amount: number)
			player:SetAttribute("MurimCoins", (player:GetAttribute("MurimCoins") or 0) + amount)
			return true
		end,
	}
	serverStorageChildren.StoryEconomyBridge = {
		FindFirstChild = function(_, name: string)
			return if name == "GrantCoins" then grantCoins else nil
		end,
	}
	local ServerStorage = {
		_children = serverStorageChildren,
		FindFirstChild = function(_, name: string)
			return serverStorageChildren[name]
		end,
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
			HeroPassives = HeroPassives,
			CompanionConfig = CompanionConfig,
			TowerCampaignConfig = TowerCampaignConfig,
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

	local function makePlayer(squadLevel: number, lineup: { any }?, lineupJson: { any }?): (any, any)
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
		local lastStart = #(captured.BattleStart or {})
		playerAddedSig:Fire(player)
		getRemote("RequestSync")._fireServer(player)
		-- Let initial progress load and first idle wave begin.
		for _ = 1, 5 do
			stepOnce()
		end
		return player, (captured.BattleStart or {})[lastStart + 1]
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

	local function nextIdle(): { [string]: { any } }
		captured = {}
		for _ = 1, 2000 do
			assert(stepOnce(), "arena stopped before the next idle battle")
			if captured.BattleStart then
				return captured
			end
		end
		error("next idle battle did not start")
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
		nextIdle = nextIdle,
		grantXp = battleHooks.grantXp,
		syncPlayer = syncPlayer,
		challengeStage = getRemote("ChallengeStage")._fireServer,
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
	-- Tier-unlock benchmarks (heroLv 25/100/200) plus realistic progression rows
	-- (HeroRoster.LEVEL_CAPS = 100/125/150/175/200; most players have Lv25/Lv100 passives
	-- online at st10/st60/st115 rather than 5x Lv200 starters).
	local FIXTURES = {
		{ label = "Early (Lv25 tier)", stage = 10, heroLevel = 25 },
		{ label = "Mid (Lv100 tier)", stage = 60, heroLevel = 100 },
		{ label = "Late (Lv200 tier)", stage = 115, heroLevel = 200 },
		{ label = "Mid (realistic Lv80)", stage = 60, heroLevel = 80 },
		{ label = "Late (realistic Lv165)", stage = 115, heroLevel = 165 },
	}
	print(`party: HeroRoster.STARTERS ({table.concat(HeroRoster.STARTERS, ", ")}), {SEEDS} seeded fights/stage`)
	print(
		"band                    stage  boss                       heroLv  beforeWin%  afterWin%  delta  beforeDmg   afterDmg"
	)
	local function runSim(
		stage: number,
		heroLevel: number,
		seed: number,
		withPassives: boolean,
		overrideLevels: { [string]: number }?
	): (boolean, number)
		local rngState = seed
		local function rand(): number
			rngState = (rngState * 1103515245 + 12345) % 2147483648
			return rngState / 2147483648
		end
		local squad, lineupJson = buildStarterParty(heroLevel)
		local allies = BattleConfig.buildSquad(squad, 1)
		local enemies = buildStoryEnemies(stage)
		local pstate = nil
		if withPassives then
			local heroLevels: { [string]: number } = {}
			for _, row in lineupJson do
				heroLevels[row.heroId] = if overrideLevels and overrideLevels[row.heroId] ~= nil
					then overrideLevels[row.heroId]
					else row.level
			end
			pstate = HeroPassives.applyToSquad(allies, heroLevels, 1)
		end
		local battle = BattleConfig.newBattle(allies, enemies)
		if pstate then
			HeroPassives.attach(battle, pstate)
		end
		local dmg = 0
		for round = 1, BattleConfig.STORY_ROUND_CAP do
			battle.round = round
			if pstate then
				HeroPassives.onRoundStart(battle, pstate)
			end
			for _, actor in BattleConfig.turnOrder(battle) do
				local skip = false
				local poisonHit = nil
				local preHp: { [string]: number } = {}
				if pstate then
					skip, poisonHit, preHp = HeroPassives.beforeAct(battle, pstate, actor)
					if poisonHit and actor.side == "enemy" then
						dmg += poisonHit.amount or 0
					end
				end
				if not skip then
					local act = BattleConfig.act(battle, actor, rand)
					if act then
						local extraTurn = false
						if pstate then
							extraTurn = HeroPassives.afterAct(battle, pstate, actor, act, preHp)
						end
						if string.sub(act.actor, 1, 1) == "a" and act.kind ~= "heal" then
							for _, hit in act.hits do
								dmg += hit.amount or 0
							end
						end
						local chain = 0
						while
							pstate
							and extraTurn
							and chain < HeroPassives.MAX_EXTRA_ACTIONS_PER_TURN
							and not BattleConfig.outcome(battle)
							and actor.hp > 0
						do
							chain += 1
							local bonusPreHp: { [string]: number } = {}
							for _, u in battle.units do
								bonusPreHp[u.uid] = u.hp
							end
							local bonusAct = BattleConfig.act(battle, actor, rand)
							if not bonusAct then
								break
							end
							extraTurn = HeroPassives.afterAct(battle, pstate, actor, bonusAct, bonusPreHp)
							if string.sub(bonusAct.actor, 1, 1) == "a" and bonusAct.kind ~= "heal" then
								for _, hit in bonusAct.hits do
									dmg += hit.amount or 0
								end
							end
						end
					end
				end
				local outcome = BattleConfig.outcome(battle)
				if outcome then
					return outcome == "victory", dmg
				end
			end
		end
		return false, dmg
	end

	for _, fx in FIXTURES do
		local bWins, bDmg = 0, 0
		local aWins, aDmg = 0, 0
		for seed = 1, SEEDS do
			local s = seed * 7919 + fx.stage
			local bw, bd = runSim(fx.stage, fx.heroLevel, s, false)
			if bw then
				bWins += 1
			end
			bDmg += bd
			local aw, ad = runSim(fx.stage, fx.heroLevel, s, true)
			if aw then
				aWins += 1
			end
			aDmg += ad
		end
		local bossId = StorylineConfig.getStage(fx.stage).boss.id
		local bPct = bWins / SEEDS * 100
		local aPct = aWins / SEEDS * 100
		print(
			string.format(
				"%-22s  %5d  %-26s %6d  %9.1f%%  %8.1f%%  %+5.1f  %10.0f  %10.0f",
				fx.label,
				fx.stage,
				bossId,
				fx.heroLevel,
				bPct,
				aPct,
				aPct - bPct,
				bDmg / SEEDS,
				aDmg / SEEDS
			)
		)
	end

	print("\nper-passive ablation (drop in win% when disabling one hero's tier passive):")
	local ABLATIONS = {
		{ label = "Mid Lv100", stage = 60, heroLevel = 100 },
		{ label = "Late Lv200", stage = 115, heroLevel = 200 },
	}
	for _, ab in ABLATIONS do
		local fullWins = 0
		for seed = 1, SEEDS do
			local aw = runSim(ab.stage, ab.heroLevel, seed * 7919 + ab.stage, true)
			if aw then
				fullWins += 1
			end
		end
		local fullPct = fullWins / SEEDS * 100
		local rows: { { heroId: string, effect: string, drop: number } } = {}
		for _, heroId in HeroRoster.STARTERS do
			local hero = HeroRoster.getHero(heroId)
			local eff = "?"
			for _, p in hero.passives do
				if p.unlockLevel == ab.heroLevel then
					eff = p.effect or p.stat or "?"
				end
			end
			local wins = 0
			local ov = { [heroId] = ab.heroLevel - 1 }
			for seed = 1, SEEDS do
				local aw = runSim(ab.stage, ab.heroLevel, seed * 7919 + ab.stage, true, ov)
				if aw then
					wins += 1
				end
			end
			table.insert(rows, { heroId = heroId, effect = eff, drop = fullPct - wins / SEEDS * 100 })
		end
		table.sort(rows, function(a, b)
			return a.drop > b.drop
		end)
		print(`  {ab.label} (stage {ab.stage}, full={string.format("%.1f%%", fullPct)}):`)
		for _, r in rows do
			print(string.format("    %-12s %-22s %+5.1f pts", r.heroId, r.effect, r.drop))
		end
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

local allHeroes = table.clone(HeroRoster.Heroes)
for _, hero in HeroRoster.LaunchHeroes do
	table.insert(allHeroes, hero)
end
for _, path in HeroRoster.Awakenings do
	table.insert(allHeroes, path.evolved)
end
for _, hero in allHeroes do
	local id = hero.id
	check(#hero.passives == 3, `{id}: expected 3 passives, got {#hero.passives}`)
	for i, expectedLevel in EXPECTED_LEVELS do
		local p = hero.passives[i]
		check(p ~= nil, `{id}: missing passive {i}`)
		if not p then
			continue
		end
		check(
			p.unlockLevel == expectedLevel,
			`{id}: passive {i} unlockLevel {tostring(p.unlockLevel)} ~= {expectedLevel}`
		)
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
				finite(p.turns)
					and p.turns == math.floor(p.turns :: number)
					and (p.turns :: number) >= 1
					and (p.turns :: number) <= 5,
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

-- Both forms use the normal passive pipeline without special battle hooks.
for _, id in { "char_0600", "char_0600_awakened" } do
	for _, level in { 24, 25, 100, 200 } do
		local allies = BattleConfig.buildSquad({ heroTemplate(id, 1000, 100, 50, 125) }, 1)
		local unit = allies[1]
		local pstate = HeroPassives.applyToSquad(allies, { [id] = level }, 1)
		local expectedSpd = if level < 25 then 125 elseif level < 200 then 131 elseif id == "char_0600" then 141 else 143
		local expectedHP = if level < 100 then 1000 else 1070
		check(unit.spd == expectedSpd and unit.maxHp == expectedHP, `{id} level {level}: crossover passive stats`)
		check(
			#pstate.byOwner[unit.uid] == HeroRoster.getUnlockedPassiveCount(level),
			`{id} level {level}: passive thresholds`
		)
	end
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

-- A legacy stage profile cannot boost the live squad or unlock a passive without a hero level.
do
	local tpl = { heroTemplate("tang_gang", 1000, 100, 50, 90, "guardian") }
	local fresh, freshStart = harness.addPlayer(1, tpl)
	harness.removePlayer(fresh)
	local legacy, legacyStart = harness.addPlayer(50, tpl)
	check(freshStart.allies[1].maxHp == 1000, "base ally HP")
	check(legacyStart.allies[1].maxHp == freshStart.allies[1].maxHp, "legacy stage level leaves HP and passives alone")
	local accepted, levelUp = harness.grantXp(legacy, 999)
	check(accepted and levelUp == nil, "the loaded arena acknowledges idle XP without leveling up")
	local wave = harness.nextIdle()
	check(wave.BattleEnd[1].levelUp == nil, "an idle wave has no level-up payload")
	local sync = harness.syncPlayer(legacy).BattleSync[1]
	check(sync.level == 1, "legacy sync level is fixed")
	check(sync.xp == 0, "legacy sync XP is fixed")
	check(legacy:GetAttribute("BattleSquadLevel") == nil, "retired level attribute is absent")
	harness.removePlayer(legacy)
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
	check(math.abs(e200 - 0.5) < 0.01, `hua_xian Lv200 start energy should be 0.5, got {e200}`)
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

	check(
		firstHit199 and firstHit199.hp == 0,
		`bai_song Lv199 should die on fatal blow, got {firstHit199 and firstHit199.hp}`
	)
	check(
		firstHit200 and firstHit200.hp == 1,
		`bai_song Lv200 should survive fatal blow at 1 HP, got {firstHit200 and firstHit200.hp}`
	)
end

-- (c) Direct HeroPassives + BattleConfig correctness checks -----------------------------------------

-- 6. Extra damage (reflect, poison, double-hit) is absorbed by shield before reducing HP.
do
	local allies = BattleConfig.buildSquad({ heroTemplate("tang_gang", 2000, 100, 10, 80, "guardian") }, 1)
	local enemies = { dummyEnemy(2000, 500, 10, 100) }
	enemies[1].shield = 500
	local pstate = HeroPassives.applyToSquad(allies, { tang_gang = 100 }, 1)
	local battle = BattleConfig.newBattle(allies, enemies)
	HeroPassives.attach(battle, pstate)
	battle.round = 1
	local act = BattleConfig.act(battle, enemies[1], function()
		return 0.5
	end)
	check(act ~= nil, "reflect shield test: enemy acted")
	HeroPassives.afterAct(battle, pstate, enemies[1], act, { a1 = allies[1].hp, e1 = enemies[1].hp })
	check(enemies[1].shield < 500, `reflect damage should absorb into enemy shield first (shield={enemies[1].shield})`)
	check(enemies[1].hp == 2000, `enemy HP should stay full while shield absorbs reflect (hp={enemies[1].hp})`)
end

-- 7. Dodged attack does not deal damage, grant hit-taken energy, or apply stun.
do
	local allies = BattleConfig.buildSquad({ heroTemplate("lin_mei", 1000, 100, 10, 90, "striker") }, 1)
	local enemy = dummyEnemy(1000, 200, 10, 110)
	enemy.id = "zhang_qing" -- technique stuns target
	enemy.energy = 1000
	local pstate = HeroPassives.applyToSquad(allies, { lin_mei = 100 }, 1)
	local battle = BattleConfig.newBattle(allies, { enemy })
	HeroPassives.attach(battle, pstate)
	battle.round = 1
	allies[1].energy = 0
	-- random() = 0.0 is < 0.08 dodge chance, so the hit is dodged.
	local act = BattleConfig.act(battle, enemy, function()
		return 0.0
	end)
	check(act ~= nil, "dodge test: enemy cast technique")
	check(allies[1].hp == 1000, `dodged technique should deal 0 damage (hp={allies[1].hp})`)
	check(allies[1].stun == 0, `dodged technique should not stun (stun={allies[1].stun})`)
	check(allies[1].energy == 0, `dodged technique should not grant hit-taken energy (energy={allies[1].energy})`)
end

-- 8. Moonless Night (first_turn_untargetable) redirects targeting in round 1 when another ally lives.
do
	local allies = BattleConfig.buildSquad({
		heroTemplate("xue_ying", 1000, 100, 10, 90, "striker"),
		heroTemplate("tang_gang", 1000, 100, 10, 80, "guardian"),
	}, 1)
	local enemy = dummyEnemy(1000, 200, 10, 110)
	local pstate = HeroPassives.applyToSquad(allies, { xue_ying = 200, tang_gang = 1 }, 1)
	local battle = BattleConfig.newBattle(allies, { enemy })
	HeroPassives.attach(battle, pstate)
	battle.round = 1
	local act = BattleConfig.act(battle, enemy, function()
		return 0.5
	end)
	check(
		act ~= nil and act.hits[1].target == "a2",
		`round 1 attack should skip xue_ying and hit a2, got {act and act.hits[1].target}`
	)
end

-- 9. syncDynamicStats preserves boss rage + poison_weaken and external ally ATK buffs.
do
	local allies = BattleConfig.buildSquad({ heroTemplate("tang_yao", 1000, 100, 50, 90, "support") }, 1)
	local boss = dummyEnemy(5000, 200, 50, 100)
	boss.isBoss = true
	local pstate = HeroPassives.applyToSquad(allies, { tang_yao = 100 }, 1)
	local battle = BattleConfig.newBattle(allies, { boss })
	HeroPassives.attach(battle, pstate)
	battle.round = 1
	-- Simulate boss rage (+30% ATK) and poison_weaken (-10% ATK), plus an external +50% ally ATK buff.
	boss.raged = true
	boss.atk = math.floor(boss.atk * 1.30) -- 260
	pstate.poison[boss.uid] = { turns = 2, dmg = 10 }
	allies[1].atk = 150
	HeroPassives.syncDynamicStats(battle, pstate)
	check(
		boss.atk == math.floor(260 * 0.90),
		`raged + poisoned boss ATK should be 234 (not clobbered to 180), got {boss.atk}`
	)
	check(
		allies[1].atk == 150,
		`external ally ATK buff should be preserved across syncDynamicStats, got {allies[1].atk}`
	)
end

-- 10. boss_atk boosts damage against bosses only, not minions.
do
	local allies = BattleConfig.buildSquad({ heroTemplate("wuchen", 1000, 200, 50, 110, "striker") }, 1)
	local minion = dummyEnemy(5000, 10, 50, 50)
	minion.isBoss = false
	local boss = dummyEnemy(5000, 10, 50, 50)
	boss.uid = "e2"
	boss.slot = 2
	boss.isBoss = true
	local pstate = HeroPassives.applyToSquad(allies, { wuchen = 25 }, 1)
	local battle = BattleConfig.newBattle(allies, { minion, boss })
	HeroPassives.attach(battle, pstate)
	local dmgMinion = battle.hooks.modifyDamage(allies[1], minion, 100, false)
	local dmgBoss = battle.hooks.modifyDamage(allies[1], boss, 100, false)
	check(dmgMinion == 100, `wuchen Lv25 boss_atk should not boost minion damage, got {dmgMinion}`)
	check(dmgBoss > 100, `wuchen Lv25 boss_atk should boost boss damage, got {dmgBoss}`)
end

-- 11. General Wei Lv200 skill_aoe splash is not capped by a 1-HP primary target.
do
	local allies = BattleConfig.buildSquad({ heroTemplate("general_wei", 1000, 200, 50, 110, "guardian") }, 1)
	local e1 = dummyEnemy(1, 10, 10, 50)
	local e2 = dummyEnemy(2000, 10, 10, 50)
	e2.uid = "e2"
	e2.slot = 2
	local pstate = HeroPassives.applyToSquad(allies, { general_wei = 200 }, 1)
	local battle = BattleConfig.newBattle(allies, { e1, e2 })
	HeroPassives.attach(battle, pstate)
	battle.round = 1
	allies[1].energy = 1000
	local act = BattleConfig.act(battle, allies[1], function()
		return 0.5
	end)
	check(act ~= nil, "general_wei skill_aoe test: acted")
	HeroPassives.afterAct(battle, pstate, allies[1], act, { a1 = allies[1].hp, e1 = 1, e2 = 2000 })
	check(e2.hp < 1950, `general_wei Lv200 splash should deal substantial damage even when e1 had 1 HP (e2.hp={e2.hp})`)
end

-- 12. Stacked survive_fatal (self + ally) is capped to 1 team save per battle.
do
	local allies = BattleConfig.buildSquad({
		heroTemplate("bai_song", 100, 10, 1, 50, "guardian"),
		heroTemplate("mei_lan", 1000, 10, 1, 50, "support"),
	}, 1)
	local enemy = dummyEnemy(5000, 5000, 10, 120)
	local pstate = HeroPassives.applyToSquad(allies, { bai_song = 200, mei_lan = 200 }, 1)
	local battle = BattleConfig.newBattle(allies, { enemy })
	HeroPassives.attach(battle, pstate)
	BattleConfig.wound(battle, allies[1], 5000)
	check(allies[1].hp == 1, `first fatal hit should trigger survive_fatal (hp={allies[1].hp})`)
	BattleConfig.wound(battle, allies[1], 5000)
	check(allies[1].hp == 0, `second fatal hit should not stack ally survive_fatal (hp={allies[1].hp})`)
end

-- 13. A weaker DEF shred does not replace a stronger one that is still running.
do
	local allies = BattleConfig.buildSquad({ heroTemplate("tang_xiu", 1000, 200, 50, 110, "striker") }, 1)
	local enemy = dummyEnemy(50000, 10, 50, 50)
	local pstate = HeroPassives.applyToSquad(allies, { tang_xiu = 100 }, 1)
	local battle = BattleConfig.newBattle(allies, { enemy })
	HeroPassives.attach(battle, pstate)
	battle.round = 1
	pstate.defShred[enemy.uid] = { turns = 1, pct = 0.10 }
	local preHp = { a1 = allies[1].hp, e1 = enemy.hp }
	local act = BattleConfig.act(battle, allies[1], function()
		return 0.5
	end)
	check(act ~= nil, "tang_xiu shred test: acted")
	HeroPassives.afterAct(battle, pstate, allies[1], act, preHp)
	local shred = pstate.defShred[enemy.uid]
	check(shred ~= nil and shred.pct == 0.10, `a 6% shred should not replace a 10% one (pct={shred and shred.pct})`)
	check(
		shred ~= nil and shred.turns == 2,
		`the weaker shred should still top up the turns (turns={shred and shred.turns})`
	)
	pstate.defShred[enemy.uid] = { turns = 1, pct = 0.03 }
	local act2 = BattleConfig.act(battle, allies[1], function()
		return 0.5
	end)
	HeroPassives.afterAct(battle, pstate, allies[1], act2, { a1 = allies[1].hp, e1 = enemy.hp })
	shred = pstate.defShred[enemy.uid]
	check(shred ~= nil and shred.pct == 0.06, `a 6% shred should replace a 3% one (pct={shred and shred.pct})`)
end

-- Limited hero jobs use the normal damage and shield path for basic hits and techniques.
do
	local function wardHit(level: number, shield: number, cast: boolean): (number, number)
		local allies = BattleConfig.buildSquad({ heroTemplate("luo_jing", 1000, 100, 10, 90) }, 1)
		local enemy = dummyEnemy(2000, 10, 30, 50)
		enemy.shield = shield
		local pstate = HeroPassives.applyToSquad(allies, { luo_jing = level }, 1)
		local battle = BattleConfig.newBattle(allies, { enemy })
		HeroPassives.attach(battle, pstate)
		if cast then
			allies[1].energy = 100
		end
		local action = BattleConfig.act(battle, allies[1], function()
			return 0.5
		end)
		check(action and action.kind == (if cast then "technique" else "hit"), "Luo Jing uses the requested move")
		return shield - enemy.shield, 2000 - enemy.hp
	end

	for _, cast in { false, true } do
		local base, hp = wardHit(24, 500, cast)
		local broken, boostedHp = wardHit(25, 500, cast)
		check(base > 0 and broken == base + math.floor(base * 0.30), "Luo Jing adds 30% damage to a strong ward")
		check(hp == 0 and boostedHp == 0, "a strong ward absorbs the whole hit")
		local _, bare = wardHit(25, 0, cast)
		local _, unboostedBare = wardHit(24, 0, cast)
		check(bare == unboostedBare, "Luo Jing does not gain damage against an unwarded target")
		local thinBroken, thinHp = wardHit(25, 1, cast)
		check(thinBroken == 1 and thinHp == bare, "Luo Jing's bonus is capped at the strength of a thin ward")
	end
end

do
	local function incomingHit(
		level: number,
		alive: boolean,
		backLine: boolean,
		zhangLevel: number?
	): (number, number, number)
		local allies = BattleConfig.buildSquad({
			heroTemplate("zhang_qing", 500, 10, 10, 50, "guardian"),
			heroTemplate("qiao_ren", 1000, 100, 10, 90, "guardian"),
			heroTemplate("dummy_back", 400, 10, 10, 50),
		}, 1)
		local enemy = dummyEnemy(2000, 100, 30, 50, "ranged")
		local front, guard, back = allies[1], allies[2], allies[3]
		if not alive then
			guard.hp = 0
		end
		if not backLine then
			front.hp = 300
		end
		local target = if backLine then back else front
		local guardHp, targetHp, frontHp = guard.hp, target.hp, front.hp
		local pstate = HeroPassives.applyToSquad(allies, { qiao_ren = level, zhang_qing = zhangLevel or 1 }, 1)
		local battle = BattleConfig.newBattle(allies, { enemy })
		HeroPassives.attach(battle, pstate)
		local action = BattleConfig.act(battle, enemy, function()
			return 0.5
		end)
		check(action and action.hits[1] and action.hits[1].target == target.uid, "enemy aimed at the right ally")
		return guardHp - guard.hp, targetHp - target.hp, frontHp - front.hp
	end

	local locked, base = incomingHit(24, true, true)
	local share, remaining = incomingHit(25, true, true)
	check(locked == 0 and base > 0, "Qiao Ren does not intercept before Lv 25")
	check(share > 0 and share == math.floor(base * 0.12) and remaining == base - share, "Qiao Ren redirects 12%")
	local fallen, unguarded = incomingHit(25, false, true)
	check(fallen == 0 and unguarded == base, "a fallen Qiao Ren cannot intercept")
	local frontShare, frontHit = incomingHit(25, true, false)
	check(frontShare == 0 and frontHit == base, "Qiao Ren does not intercept for the front line")
	local stronger, protected, weaker = incomingHit(25, true, true, 100)
	check(
		stronger == share and protected == remaining and weaker == 0,
		"Qiao Ren's 12% redirect wins over an earlier Zhang Qing's 3%, without stacking"
	)
	local fallenGuard, fallbackHit, fallbackShare = incomingHit(25, false, true, 100)
	check(
		fallenGuard == 0 and fallbackShare == math.floor(base * 0.03) and fallbackHit == base - fallbackShare,
		"Zhang Qing's 3% redirect applies when the stronger guard has fallen"
	)
end

-- Idle backup presentation uses the source of the squad, which can change between battles.
do
	local backupArena = bootAutoBattle(97)
	local player, backup = backupArena.addPlayer(1)
	local publishedArena = bootAutoBattle(97)
	local _, published = publishedArena.addPlayer(1, BattleConfig.StarterSquad)
	assert(backup and published, "the first idle starts are missing")
	for slot, unit in backup.allies do
		local real = published.allies[slot]
		check(unit.backupAlly == true, "unavailable lineup marks only the backup ally")
		check(real.backupAlly == nil, "a published legacy unit keeps its existing presentation")
		check(
			real.name == unit.name and real.maxHp == unit.maxHp and real.energy == unit.energy,
			"presentation does not change the simulated ally"
		)
	end
	for _, unit in backup.enemies do
		check(unit.backupAlly == nil, "backup presentation never applies to enemies")
	end
	local backupWave = backupArena.nextIdle()
	local publishedWave = publishedArena.nextIdle()
	local backupEnd, publishedEnd = backupWave.BattleEnd[1], publishedWave.BattleEnd[1]
	check(backupEnd.result == publishedEnd.result, "backup presentation preserves the idle outcome")
	check(
		backupEnd.rewards.gold > 0
			and backupEnd.rewards.gold == publishedEnd.rewards.gold
			and backupEnd.rewards.xp == publishedEnd.rewards.xp,
		"backup presentation preserves the idle payout"
	)
	local second = backupWave.BattleStart[1]
	check(second.allies[1].backupAlly == true, "a missing lineup service keeps the playable backup")

	local fresh = assert(HeroRoster.getHero(HeroRoster.RIFT_STARTERS[1]))
	player:SetAttribute(
		"MurimLineup",
		serde.encode("json", {
			{
				id = fresh.id,
				name = fresh.name,
				role = "guardian",
				hp = 588,
				atk = 50,
				def = 21,
				spd = 76,
				weapon = "fists",
			},
		})
	)
	local replay = backupArena.syncPlayer(player).BattleStart[1]
	check(
		replay.id == second.id
			and replay.allies[1].backupAlly == true
			and replay.allies[1].name == second.allies[1].name,
		"resending the same battle keeps its backup ally presentation even after a lineup arrives"
	)
	local nextStart = backupArena.nextIdle().BattleStart[1]
	check(
		nextStart.id ~= replay.id and nextStart.allies[1].name == fresh.name and nextStart.allies[1].backupAlly == nil,
		"the next idle start displays the published Manhwa lineup"
	)

	local fallbackCampaign = bootAutoBattle(97)
	local campaignPlayer = fallbackCampaign.addPlayer(1)
	local _, _, campaignEvents =
		fallbackCampaign.runStoryline(campaignPlayer, 1, "BOXER Act 1", BattleConfig.buildStoryEnemies(1))
	local campaignStart = campaignEvents.BattleStart[1]
	check(campaignStart.storyline and campaignStart.allies[1].backupAlly == nil, "campaign ally art is unchanged")

	-- Execute the real client spawn selector with the server snapshots.
	local source = fs.readFile("src/StarterPlayer/StarterPlayerScripts/MurimArenaUI.client.luau")
	local spawnSource = assert(string.match(source, "(local function spawnUnit%b().-)\n%-%- Top HUD"))
	local views = {}
	local function noop() end
	local spawn = luau.load(spawnSource .. "\nreturn spawnUnit", {
		environment = {
			UDim2 = roblox.UDim2,
			Vector2 = roblox.Vector2,
			slotPosition = function()
				return roblox.Vector2.new(0.25, 0.7)
			end,
			frame = function(_, size)
				return { Size = size }
			end,
			make = function(_, props)
				return props
			end,
			round = noop,
			stroke = noop,
			label = noop,
			setEnergy = noop,
			setCharging = noop,
			buildFigure = function(_, spec)
				return { Name = "Authored", hero = spec.name }
			end,
			BattleConfig = BattleConfig,
			FarmEnemyFigures = {
				build = function(_, worldId, variant)
					return { Name = "FarmEnemy", worldId = worldId, variant = variant }
				end,
			},
			CombatFeel = {
				meterHeight = function()
					return 4
				end,
			},
			rootScale = { Scale = 1 },
			C = {},
			HUD = {},
			views = views,
			FIG_W = 110,
			FIG_H = 150,
		},
	})()
	spawn(backup.allies[1])
	check(views.a1.figure.Name == "BackupFigure", "backup ally draws a neutral silhouette")
	for _, unit in { published.allies[1], nextStart.allies[1], campaignStart.allies[1], campaignStart.enemies[1] } do
		spawn(unit)
		check(views[unit.uid].figure.hero == unit.name, "normal and campaign units keep the existing art lookup")
	end
	local farmEnemy = backup.enemies[1]
	spawn(farmEnemy)
	local farmFigure = views[farmEnemy.uid].figure
	local farmVisual = assert(BattleConfig.getIdleFarmVisual(farmEnemy.farmVisualId))
	check(
		farmFigure.Name == "FarmEnemy"
			and farmFigure.worldId == backup.worldId
			and farmFigure.variant == farmVisual.variant,
		"themed farm enemies use the server's stable visual ID"
	)
end

-- Exercise the farm unlock and stage gate through the same remotes the Arena uses.
do
	local arena = bootAutoBattle(97)
	local player, first = arena.addPlayer(1, {
		{
			id = "farm_test_ally",
			name = "Ally",
			faction = "test",
			role = "guardian",
			weapon = "fists",
			hp = 1000000,
			atk = 1000000,
			def = 1000000,
			spd = 1000000,
		},
	})
	assert(first and first.enemies[1].farmVisualId, "initial themed idle wave is missing")
	check(first.worldId == "world_boxer", "missing campaign progress starts in Boxer")
	local clearedAttribute = TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE
	player:SetAttribute(clearedAttribute, 5)
	check(arena.syncPlayer(player).BattleSync[1].worldId == "world_boxer", "Act 5 keeps the Boxer farm")
	player:SetAttribute(clearedAttribute, 6)
	local sync = arena.syncPlayer(player)
	local replay = sync.BattleStart[1]
	check(sync.BattleSync[1].worldId == "world_lookism", "Act 6 unlocks the Lookism farm")
	check(
		replay.id == first.id
			and replay.worldId == first.worldId
			and replay.enemies[1].farmVisualId == first.enemies[1].farmVisualId,
		"resync keeps the original farm world and enemy visual for the active battle"
	)
	local nextWave = arena.nextIdle().BattleStart[1]
	check(nextWave.id ~= first.id and nextWave.worldId == "world_lookism", "the next wave starts in the unlocked world")

	arena.challengeStage(player, 1, "world_sololeveling")
	local gate = arena.nextIdle().BattleStart[1]
	check(
		gate.mode == "story" and not gate.storyline and gate.worldId == "world_lookism" and gate.enemies[1].isBoss,
		"the Arena stage gate uses the server-selected farm world"
	)
	local afterGate = arena.nextIdle()
	local result = afterGate.BattleEnd[1]
	check(
		result.id == gate.id
			and result.result == "victory"
			and result.firstClear
			and result.rewards
			and result.rewards.xp == BattleConfig.idleWaveRewards(1, 1).xp * 3,
		"the themed Arena gate grants the existing first clear and XP"
	)
	local nextStage = afterGate.BattleStart[1]
	check(nextStage.stage == 2 and nextStage.wave == 1, "the themed Arena gate advances the stage and resets the wave")

	local _, _, encounter = arena.runStoryline(player, 1, "Campaign Act 1", BattleConfig.buildStoryEnemies(1))
	local campaignStart = encounter.BattleStart[1]
	check(
		campaignStart.storyline
			and campaignStart.worldId == nil
			and campaignStart.enemies[1].farmVisualId == nil
			and encounter.BattleEnd[1].rewards == nil,
		"campaign encounters have their own presentation and rewards"
	)
end

if #failures > 0 then
	print(`passives: {#failures} failure(s) out of {checks} checks`)
	for _, msg in failures do
		print("  FAIL: " .. msg)
	end
	process.exit(1)
end

print(`passives: {#allHeroes} heroes ({statPassiveCount} stat, {effectPassiveCount} effect), {checks} checks passed`)
