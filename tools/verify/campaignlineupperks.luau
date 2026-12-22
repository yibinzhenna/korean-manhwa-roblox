--!strict

-- Run with: lune run tools/verify/campaignlineupperks.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local REPLICATED = "src/ReplicatedStorage"
local SERVER = "src/ServerScriptService"

local function node(path: string): any
	return setmetatable({ path = path }, {
		__index = function(_, key: string)
			return if key == "Parent" then node((path:gsub("/[^/]+$", ""))) else node(`{path}/{key}`)
		end,
	})
end

local function load(path: string, environment: { [string]: any }): any
	return luau.load(fs.readFile(`{path}.luau`), { debugName = path, environment = environment })()
end

local services: { [string]: any } = { ReplicatedStorage = node(REPLICATED), ServerScriptService = node(SERVER) }
local game = {
	GetService = function(_, key: string): any
		return services[key]
	end,
}

local modules: { [string]: any } = {}
local function requireLocal(target: any): any
	local path = target.path
	if modules[path] == nil then
		modules[path] = load(path, { game = game, script = node(path), require = requireLocal, Color3 = roblox.Color3 })
	end
	return modules[path]
end

local battle = requireLocal(node(`{REPLICATED}/BattleConfig`))
local roster = requireLocal(node(`{REPLICATED}/HeroRoster`))
local campaign = requireLocal(node(`{REPLICATED}/Shared/TowerCampaignConfig`))
local techniques = requireLocal(node(`{REPLICATED}/Shared/Techniques`))
local perks = requireLocal(node(`{SERVER}/CampaignLineupPerks`))
local expectedEnergy = 15

local function template(id: string): any
	return {
		id = id,
		name = id,
		hp = 100,
		atk = 100,
		spd = 100,
		def = 10,
		faction = "test",
		weapon = "fists",
		role = "striker",
	}
end

local function unit(id: string): any
	return battle.buildSquad({ template(id) }, 1)[1]
end

local alliesBySeries: { [string]: string } = {}
for _, hero in roster.LaunchHeroes do
	alliesBySeries[hero.series] = hero.id
end
local actCount = 0
for _, world in campaign.Worlds do
	local matchingId = assert(alliesBySeries[world.name], world.id)
	local other = if world.name == "The Boxer" then "char_0001" else "char_0600"
	for _, stage in world.stages do
		local matching, mixed, legacy, enemy = unit(matchingId), unit(other), unit("mei_lan"), unit(matchingId)
		enemy.side = "enemy"
		matching.energy = 20
		perks.applyStartingEnergy({ matching, mixed, legacy, enemy }, stage.id, stage.globalOrder)
		assert(matching.energy == expectedEnergy + 20, stage.id)
		assert(mixed.energy == 0 and legacy.energy == 0 and enemy.energy == 0, stage.id)
		actCount += 1
	end
end

local stage = campaign.Worlds[1].stages[1]
local yu = unit("char_0600")
perks.applyStartingEnergy({ yu }, stage.id, stage.globalOrder + 1)
perks.applyStartingEnergy({ yu }, "unrecognized_stage", stage.globalOrder)
assert(yu.energy == 0, "Invalid campaign provenance granted Energy")
local awakened = unit("char_0600_awakened")
awakened.energy = techniques.ENERGY_CAP - 5
perks.applyStartingEnergy({ awakened }, stage.id, stage.globalOrder)
assert(awakened.energy == techniques.ENERGY_CAP, "Evolved form or energy cap was ignored")

-- Exercise the actual server BindableFunction through the opening payload and the RequestSync handler.
local function captureOpening(campaignStageId: string?, displayName: string): { any }
	local function signal(): any
		return {
			Connect = function(self, callback)
				self.fire = callback
			end,
		}
	end
	local starts = {}
	local spawned = {}
	local bridge: any
	local player = {
		GetAttribute = function()
			return nil
		end,
		SetAttribute = function() end,
		GetAttributeChangedSignal = signal,
	}
	services.Players = {
		PlayerAdded = signal(),
		PlayerRemoving = signal(),
		GetPlayers = function()
			return { player }
		end,
	};
	(player :: any).Parent = services.Players
	services.ServerStorage = {}
	local stageService = {
		bindBattle = function() end,
		waitForProgress = function()
			return { highestCleared = 0, level = 1, xp = 0 }
		end,
		recordProgress = function() end,
	}
	local lineup = {
		getBattleSquad = function()
			return { template("char_0600_awakened"), template("char_0001") }
		end,
	}
	rawset(services.ServerScriptService, "FindFirstChild", function(_, name)
		assert(name == "HeroLineupService", name)
		return {
			IsA = function(_, class)
				return class == "ModuleScript"
			end,
		}
	end)

	local remoteConfig: any = {
		RemoteNames = {
			"BattleStart",
			"BattleRound",
			"BattleAction",
			"BattleEnd",
			"BattleSync",
			"ChallengeStage",
			"SetSpeed",
			"DialogueDone",
			"RequestSync",
		},
	}
	local remotes: { [string]: any } = {}
	for _, name in remoteConfig.RemoteNames do
		remoteConfig[name] = name
		remotes[name] = { OnServerEvent = signal(), FireClient = function() end }
	end
	function remoteConfig.get(name: string): any
		return remotes[name]
	end
	remotes.BattleStart.FireClient = function(_, target, payload)
		table.insert(starts, payload)
		if #starts == 1 then
			remotes.RequestSync.OnServerEvent.fire(target)
		end
	end
	local overrides = {
		[`{REPLICATED}/BattleRemotes`] = remoteConfig,
		[`{SERVER}/Stages/StageService`] = stageService,
		[`{SERVER}/CampaignBattleRules`] = {},
		[`{SERVER}/Bounties/BountyProgress`] = {},
		[`{SERVER}/Gear/GearService`] = {},
	}
	load(`{SERVER}/AutoBattleService.server`, {
		game = game,
		require = function(target)
			if target.path == nil then
				return lineup
			end
			return overrides[target.path] or requireLocal(target)
		end,
		Instance = {
			new = function(class)
				local instance = {}
				if class == "BindableFunction" then
					bridge = instance
				end
				return instance
			end,
		},
		Random = {
			new = function()
				return {
					NextNumber = function()
						return 0.5
					end,
				}
			end,
		},
		task = {
			spawn = function(fn, ...)
				table.insert(spawned, { thread = coroutine.create(fn), args = table.pack(...) })
			end,
			wait = coroutine.yield,
		},
	})
	local enemy = unit("char_0600")
	enemy.side = "enemy"
	enemy.uid = "e1"
	local call = coroutine.create(bridge.OnInvoke)
	assert(coroutine.resume(call, player, stage.globalOrder, displayName, { enemy }, nil, nil, campaignStageId))
	local loop = spawned[1]
	assert(coroutine.resume(loop.thread, table.unpack(loop.args, 1, loop.args.n)))
	local progress = spawned[2]
	assert(coroutine.resume(progress.thread, table.unpack(progress.args, 1, progress.args.n)))
	remotes.RequestSync.OnServerEvent.fire(player)
	assert(coroutine.resume(loop.thread))
	assert(#starts == 2 and starts[1].id == starts[2].id, "Sync did not repeat the original battle snapshot")
	coroutine.close(call)
	coroutine.close(loop.thread)
	return starts
end

local function checkOpening(stageId: string?, title: string, energy: number)
	local ratio = techniques.ratio(energy, techniques.get("char_0600_awakened", false).energyCost)
	for _, snapshot in captureOpening(stageId, title) do
		assert(snapshot.allies[1].energy == ratio, title)
		assert(snapshot.allies[2].energy == 0 and snapshot.enemies[1].energy == 0, title)
	end
end

checkOpening(stage.id, "W1 Act 1", expectedEnergy)
checkOpening(stage.id, "W1 Act 1 replay", expectedEnergy)
checkOpening(nil, "W1 Act 1", 0)
for _, title in { "Legacy Story", "Tower of Trials", "Raid", "Duel" } do
	checkOpening(nil, title, 0)
end
checkOpening("unknown_stage", "W1 Act 1", 0)

print(`campaignlineupperks: {actCount} acts, real arena bridge, ally-only starting Energy, resync and other modes OK`)
