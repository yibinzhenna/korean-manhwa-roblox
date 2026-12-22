--!strict

-- Manhwa Worlds (7 worlds x 6 acts = 42 acts) verifier:
--   1. Lore power ordering (The Boxer -> Solo Leveling), smooth monotonic enemy power scaling,
--      first-clear Gem + Edict payouts, reduced re-clear payouts (strictly 0 Gems, 0 Edicts),
--      Act 6 Awakening material drops (+3 first clear, +1 re-clear), and sanitizer rules.
--   2. StorylineService server-authoritative Tower branch: unlock validation, combat runner reuse,
--      first-clear vs re-clear reward enforcement, Act 6 Awakening material persistence, and zero
--      legacy storyline leakage.
--   3. StorylineUI wiring for the 7x6 World/Act selector and campaign cutscenes.
-- Run with: lune run tools/verify/towercampaign.luau

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local SHARED = "src/ReplicatedStorage/Shared"
local SERVICE_PATH = "src/ServerScriptService/Storyline/StorylineService.server.luau"

local checks, failures = 0, {}
local function check(ok: boolean, message: string)
	checks += 1
	if not ok then
		table.insert(failures, message)
	end
end

local function equal(got: any, want: any, what: string)
	check(got == want, `{what}: got {tostring(got)}, want {tostring(want)}`)
end

local function loadModule(path: string, env: { [string]: any }): any
	local chunk = luau.load(fs.readFile(path), { debugName = path, environment = env })
	return chunk()
end

local function makeBaseEnv(overrides: { [string]: any }?): { [string]: any }
	local env: { [string]: any } = {
		Color3 = roblox.Color3,
		UDim = roblox.UDim,
		UDim2 = roblox.UDim2,
		Vector2 = roblox.Vector2,
		Font = roblox.Font,
		Enum = roblox.Enum,
		ColorSequence = roblox.ColorSequence,
		ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
		NumberSequence = roblox.NumberSequence,
		NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
		Instance = roblox.Instance,
		TweenInfo = roblox.TweenInfo,
		task = {
			spawn = function(fn: (...any) -> (), ...)
				fn(...)
			end,
			defer = function(fn: (...any) -> (), ...)
				fn(...)
			end,
			wait = function()
				return 0
			end,
		},
	}
	if overrides then
		for k, v in overrides do
			env[k] = v
		end
	end
	return env
end

-- Load shared configs ---------------------------------------------------------------------------

local sharedFake: { [string]: any } = {}
local rootFake: { [string]: any } = { Shared = sharedFake }
sharedFake.Parent = rootFake

local sharedEnv = makeBaseEnv({
	script = { Parent = sharedFake },
	game = {
		GetService = function(_, name: string)
			if name == "ReplicatedStorage" then
				return rootFake
			end
			return {}
		end,
	},
	require = function(target: any)
		return target
	end,
})

for _, name in fs.readDir(SHARED) do
	local stem = string.match(name, "^(StorylineAct.+)%.luau$")
	if stem then
		sharedFake[stem] = loadModule(`{SHARED}/{name}`, sharedEnv)
	end
end
rootFake.EconomyConfig = loadModule("src/ReplicatedStorage/EconomyConfig.luau", makeBaseEnv())

local Techniques = loadModule(`{SHARED}/Techniques.luau`, makeBaseEnv())
sharedFake.Techniques = Techniques

rootFake.HeroUpgradeConfig = loadModule("src/ReplicatedStorage/HeroUpgradeConfig.luau", makeBaseEnv())
local HeroRoster = loadModule("src/ReplicatedStorage/HeroRoster.luau", makeBaseEnv({
	script = { Parent = rootFake },
	require = function(target: any)
		return target
	end,
}))

local BattleConfig = loadModule("src/ReplicatedStorage/BattleConfig.luau", makeBaseEnv({
	script = { Parent = rootFake },
	require = function(target: any)
		return target
	end,
}))
rootFake.BattleConfig = BattleConfig

local TowerCampaign = loadModule(`{SHARED}/TowerCampaignConfig.luau`, sharedEnv)
sharedFake.TowerCampaignConfig = TowerCampaign

local StorylineConfig = loadModule(`{SHARED}/StorylineConfig.luau`, sharedEnv)
sharedFake.StorylineConfig = StorylineConfig

local StorylineRemotes = loadModule(`{SHARED}/StorylineRemotes.luau`, sharedEnv)
sharedFake.StorylineRemotes = StorylineRemotes

-- 1. 7 Worlds x 6 Acts power scaling, rewards, and sanitizer -----------------------------------

do
	equal(#TowerCampaign.Worlds, 7, "exactly 7 manhwa worlds")
	equal(#TowerCampaign.Stages, 42, "exactly 42 acts total")

	-- Awakening costs must use the canonical saved Act 6 drop IDs for every series.
	local worldNames: { [string]: boolean } = {}
	for _, world in TowerCampaign.Worlds do
		worldNames[world.name] = true
		local materialId = HeroRoster.AWAKENING_MATERIAL_BY_SERIES[world.name]
		check(materialId ~= nil, `{world.name} has a roster awakening material`)
		equal(materialId, world.awakeningMaterial.id, `{world.name} roster material matches world drop`)
		local act6 = world.stages[6]
		equal(materialId, act6.firstClearRewards.awakeningMaterialId, `{world.name} roster material matches Act 6 first clear`)
		equal(materialId, act6.reclearRewards.awakeningMaterialId, `{world.name} roster material matches Act 6 re-clear`)
	end
	for series in HeroRoster.AWAKENING_MATERIAL_BY_SERIES do
		check(worldNames[series] == true, `{series} roster awakening material has a world`)
	end

	local expectedOrder = {
		"world_boxer",
		"world_lookism",
		"world_unordinary",
		"world_eleceed",
		"world_tbate",
		"world_orv",
		"world_sololeveling",
	}
	for idx, worldId in expectedOrder do
		local world = TowerCampaign.Worlds[idx]
		equal(world.id, worldId, `world {idx} lore power order`)
		equal(#world.stages, 6, `{world.id} has 6 acts`)
		check(world.awakeningMaterial ~= nil and #world.awakeningMaterial.name > 0, `{world.id} has awakening material`)
	end

	-- Power scaling must be strictly increasing and smooth across all 42 acts.
	local prevPower = 0
	for idx, stage in TowerCampaign.Stages do
		equal(stage.globalOrder, idx, `stage {stage.id} globalOrder`)
		local power = TowerCampaign.recommendedPower(stage.id)
		check(power > 0, `{stage.id} has positive recommended power`)
		if prevPower > 0 then
			local ratio = power / prevPower
			check(ratio >= 1.05 and ratio <= 1.60, `{stage.id} smooth power step (ratio {string.format("%.2f", ratio)})`)
		end
		prevPower = power

		local first = stage.firstClearRewards
		local reclear = stage.reclearRewards
		check(first.gems > 0 and first.coins > 0 and first.spiritIron > 0 and first.edicts > 0, `{stage.id} first clear rewards positive`)
		equal(reclear.gems, 0, `{stage.id} re-clear grants 0 Gems`)
		equal(reclear.edicts, 0, `{stage.id} re-clear grants 0 Edicts`)
		check(reclear.coins > 0 and reclear.coins < first.coins, `{stage.id} re-clear coins reduced`)
		check(reclear.spiritIron > 0 and reclear.spiritIron < first.spiritIron, `{stage.id} re-clear spiritIron reduced`)
		if stage.isWorldBoss then
			equal(first.awakeningMaterialAmount, 3, `{stage.id} Act 6 first clear grants 3 awakening materials`)
			equal(reclear.awakeningMaterialAmount, 1, `{stage.id} Act 6 re-clear grants 1 awakening material`)
			local act5 = TowerCampaign.getStage(`{stage.worldId}_5`)
			check(first.gems > act5.firstClearRewards.gems, `{stage.id} Act 6 has larger Gem bonus than Act 5`)
		else
			equal(first.awakeningMaterialAmount, 0, `{stage.id} non-boss first clear drops 0 awakening materials`)
			equal(reclear.awakeningMaterialAmount, 0, `{stage.id} non-boss re-clear drops 0 awakening materials`)
		end
	end

	-- Sequential unlock rules and sanitizer.
	local fresh = TowerCampaign.createDefault()
	check(TowerCampaign.isWorldUnlocked(fresh, "world_boxer"), "World 1 unlocked on fresh profile")
	check(TowerCampaign.isStageUnlocked(fresh, "world_boxer_1"), "W1 Act 1 unlocked on fresh profile")
	check(not TowerCampaign.isStageUnlocked(fresh, "world_boxer_2"), "W1 Act 2 locked on fresh profile")
	check(not TowerCampaign.isWorldUnlocked(fresh, "world_lookism"), "World 2 locked until World 1 Act 6 cleared")

	local sanitized = TowerCampaign.sanitize({
		clearedStages = { world_boxer_1 = true, world_boxer_3 = true, bogus = true },
		awakeningMaterials = { boxer_tape = 5, bogus_mat = 10, lookism_emblem = -1 },
	})
	equal(sanitized.clearedStages.world_boxer_1, true, "sanitize keeps sequential W1 Act 1")
	equal(sanitized.clearedStages.world_boxer_3, nil, "sanitize drops skipped W1 Act 3")
	equal(sanitized.clearedStages.bogus, nil, "sanitize drops unknown stage")
	equal(sanitized.awakeningMaterials.boxer_tape, 5, "sanitize keeps valid awakening material")
	equal(sanitized.awakeningMaterials.bogus_mat, nil, "sanitize drops unknown awakening material")
	equal(sanitized.awakeningMaterials.lookism_emblem, nil, "sanitize drops negative awakening material")
end

-- 2. StorylineService server-authoritative Tower branch -----------------------------------------

do
	local function makeSignal()
		local listeners: { (...any) -> () } = {}
		return {
			Connect = function(_, fn: (...any) -> ())
				table.insert(listeners, fn)
				return { Disconnect = function() end }
			end,
			fire = function(_, ...)
				for _, fn in listeners do
					fn(...)
				end
			end,
		}
	end

	local function makeNode(className: string, name: string, parent: any?): any
		local children: { [string]: any } = {}
		local node: any
		node = {
			ClassName = className,
			Name = name,
			Parent = parent,
			IsA = function(_, c: string)
				return c == className
			end,
			FindFirstChild = function(_, childName: string)
				return children[childName]
			end,
			GetChildren = function()
				local list = {}
				for _, child in children do
					table.insert(list, child)
				end
				return list
			end,
			_children = children,
		}
		if className == "RemoteEvent" then
			local onServer = makeSignal()
			local sent: { { player: any, payload: any } } = {}
			node.OnServerEvent = onServer
			node._sent = sent
			node.FireClient = function(_, plr: any, payload: any)
				table.insert(sent, { player = plr, payload = payload })
			end
		elseif className == "BindableFunction" then
			node.Invoke = function(self, ...)
				return self.OnInvoke(...)
			end
		elseif className == "BindableEvent" then
			local sig = makeSignal()
			node.Event = sig
			node.Fire = function(_, ...)
				sig:fire(...)
			end
		end
		if parent and parent._children then
			parent._children[name] = node
		end
		return node
	end

	local now = 1000
	local fakeReplicated = makeNode("Folder", "ReplicatedStorage")
	fakeReplicated.BattleConfig = BattleConfig
	fakeReplicated.Shared = sharedFake

	local fakeServerStorage = makeNode("Folder", "ServerStorage")
	local arenaBridge = makeNode("Folder", "ArenaBattleBridge", fakeServerStorage)
	local runStoryline = makeNode("BindableFunction", "RunStoryline", arenaBridge)
	local fights: { { stage: number, name: string, count: number } } = {}
	local nextOutcome: string = "victory"
	runStoryline.OnInvoke = function(_player: any, stageNum: number, stageName: string, enemies: { any })
		table.insert(fights, { stage = stageNum, name = stageName, count = #enemies })
		return nextOutcome, 4
	end

	local econBridge = makeNode("Folder", "StoryEconomyBridge", fakeServerStorage)
	local granted = { coins = 0, gems = 0, spiritIron = 0, edicts = 0 }
	local grantCoins = makeNode("BindableFunction", "GrantCoins", econBridge)
	grantCoins.OnInvoke = function(_player: any, amount: number)
		granted.coins += amount
		return true
	end
	local grantGems = makeNode("BindableFunction", "GrantGems", econBridge)
	grantGems.OnInvoke = function(_player: any, amount: number)
		granted.gems += amount
		return true
	end
	local summonBridge = makeNode("Folder", "SummoningBridge", fakeServerStorage)
	local grantEdicts = makeNode("BindableEvent", "GrantEdicts", summonBridge)
	grantEdicts.Event:Connect(function(_player: any, amount: number)
		granted.edicts += amount
	end)

	local playerAdded = makeSignal()
	local playerRemoving = makeSignal()
	local activePlayers: { any } = {}
	local fakePlayers = {
		PlayerAdded = playerAdded,
		PlayerRemoving = playerRemoving,
		GetPlayers = function()
			return activePlayers
		end,
	}

	local profiles: { [any]: any } = {}
	local writers: { [string]: (any, any) -> () } = {}
	local fakePlayerData = {
		registerSection = function(name: string, fn: (any, any) -> ())
			writers[name] = fn
		end,
		waitForProfile = function(plr: any)
			return profiles[plr]
		end,
		releaseSection = function() end,
	}
	local fakeGearService = {
		grantSpiritIron = function(_plr: any, amount: number)
			granted.spiritIron += amount
		end,
	}
	local fakeBounty = { record = function() end }
	local fakeAnalytics = { record = function() end }
	local fakeFeats = { add = function() end, reach = function() end }

	local fakeScript = {
		Parent = {
			Parent = {
				Bounties = { BountyProgress = fakeBounty },
				Gear = { GearService = fakeGearService },
				Analytics = { AnalyticsHook = fakeAnalytics },
				Feats = { FeatProgress = fakeFeats },
				Persistence = { PlayerData = fakePlayerData },
			},
		},
	}

	local serviceEnv = makeBaseEnv({
		script = fakeScript,
		os = { clock = function() return now end, time = os.time },
		Instance = {
			new = function(className: string)
				local inst = makeNode(className, className)
				return setmetatable(inst, {
					__newindex = function(self, key: string, value: any)
						rawset(self, key, value)
						if key == "Parent" and value and value._children then
							value._children[self.Name] = self
						elseif key == "Name" and self.Parent and self.Parent._children then
							self.Parent._children[value] = self
						end
					end,
				})
			end,
		},
		game = {
			GetService = function(_, name: string)
				if name == "Players" then
					return fakePlayers
				elseif name == "ReplicatedStorage" then
					return fakeReplicated
				elseif name == "ServerStorage" then
					return fakeServerStorage
				elseif name == "HttpService" then
					return { JSONDecode = function() return nil end }
				end
				return {}
			end,
		},
		require = function(target: any)
			return target
		end,
	})

	loadModule(SERVICE_PATH, serviceEnv)

	local remotesFolder = fakeReplicated:FindFirstChild(StorylineRemotes.FOLDER_NAME)
	local actionRemote = remotesFolder:FindFirstChild(StorylineRemotes.ACTION)
	local syncRemote = remotesFolder:FindFirstChild(StorylineRemotes.SYNC)
	local resultRemote = remotesFolder:FindFirstChild(StorylineRemotes.RESULT)
	local Actions = StorylineRemotes.Actions

	local function makePlayer(id: number): any
		local attrs: { [string]: any } = {}
		return {
			UserId = id,
			Name = `Tester{id}`,
			Parent = fakePlayers,
			GetAttribute = function(_, key: string)
				return attrs[key]
			end,
			SetAttribute = function(_, key: string, value: any)
				attrs[key] = value
			end,
			_attrs = attrs,
		}
	end

	local function send(plr: any, action: string, arg1: any?, arg2: any?)
		now += 2
		actionRemote.OnServerEvent:fire(plr, action, arg1, arg2)
	end

	local plr = makePlayer(42)
	profiles[plr] = {
		storyline = StorylineConfig.createDefault(),
		towerCampaign = TowerCampaign.createDefault(),
	}
	table.insert(activePlayers, plr)
	playerAdded:fire(plr)

	local firstSync = syncRemote._sent[#syncRemote._sent].payload
	check(firstSync ~= nil and firstSync.towerCampaign ~= nil, "initial sync includes towerCampaign")
	equal(firstSync.highestStage, 0, "fresh player starts at legacy stage 0")

	-- Invalid / locked requests are rejected without running combat.
	send(plr, Actions.ChallengeTower, "unknown_world", "world_boxer_1")
	send(plr, Actions.ChallengeTower, "world_boxer", "unknown_stage")
	send(plr, Actions.ChallengeTower, "world_boxer", "world_boxer_2")
	send(plr, Actions.ChallengeTower, "world_lookism", "world_lookism_1")
	equal(#fights, 0, "invalid and locked World challenges do not run combat")

	-- Defeat on W1 Act 1 grants no rewards and does not unlock Act 2.
	nextOutcome = "defeat"
	send(plr, Actions.ChallengeTower, "world_boxer", "world_boxer_1")
	equal(#fights, 1, "W1 Act 1 defeat ran through ArenaBattleBridge.RunStoryline")
	local defeatRes = resultRemote._sent[#resultRemote._sent].payload
	equal(defeatRes.campaign, "tower", "defeat result tags campaign=tower")
	equal(defeatRes.outcome, "defeat", "defeat outcome")
	equal(defeatRes.firstClear, false, "defeat is not firstClear")
	equal(defeatRes.towerRewards, nil, "defeat grants no rewards")
	equal(granted.coins + granted.gems + granted.spiritIron + granted.edicts, 0, "defeat grants no currencies")

	-- First clear of W1 Act 1 grants Gems + Edicts + Coins + Spirit Iron; legacy stage untouched.
	nextOutcome = "victory"
	send(plr, Actions.ChallengeTower, "world_boxer", "world_boxer_1")
	local s1 = TowerCampaign.getStage("world_boxer_1")
	local winRes = resultRemote._sent[#resultRemote._sent].payload
	equal(winRes.firstClear, true, "W1 Act 1 win is firstClear")
	equal(granted.gems, s1.firstClearRewards.gems, "W1 Act 1 first clear grants Gems")
	equal(granted.coins, s1.firstClearRewards.coins, "W1 Act 1 first clear grants Coins")
	equal(granted.spiritIron, s1.firstClearRewards.spiritIron, "W1 Act 1 first clear grants Spirit Iron")
	equal(granted.edicts, s1.firstClearRewards.edicts, "W1 Act 1 first clear grants Edicts")
	equal(plr._attrs[StorylineConfig.STAGE_ATTRIBUTE], 0, "World clear does not mutate legacy StorylineStage attribute")

	-- Re-clear of W1 Act 1 grants reduced Coins & Spirit Iron ONLY (strictly 0 Gems, 0 Edicts).
	local gemsBeforeReplay = granted.gems
	local edictsBeforeReplay = granted.edicts
	local coinsBeforeReplay = granted.coins
	local ironBeforeReplay = granted.spiritIron
	send(plr, Actions.ChallengeTower, "world_boxer", "world_boxer_1")
	local replayRes = resultRemote._sent[#resultRemote._sent].payload
	equal(replayRes.firstClear, false, "W1 Act 1 re-clear is not firstClear")
	equal(granted.gems, gemsBeforeReplay, "re-clear grants 0 Gems")
	equal(granted.edicts, edictsBeforeReplay, "re-clear grants 0 Edicts")
	equal(granted.coins - coinsBeforeReplay, s1.reclearRewards.coins, "re-clear grants reduced Coins")
	equal(granted.spiritIron - ironBeforeReplay, s1.reclearRewards.spiritIron, "re-clear grants reduced Spirit Iron")

	-- Clear W1 Acts 2..6 (unlocks W2 Act 1, grants +3 boxer_tape on Act 6 first clear), then farm Act 6 (+1 boxer_tape, 0 Gems).
	for act = 2, 6 do
		send(plr, Actions.ChallengeTower, "world_boxer", `world_boxer_{act}`)
	end
	local gemsAfterW1 = granted.gems
	send(plr, Actions.ChallengeTower, "world_boxer", "world_boxer_6")
	equal(granted.gems, gemsAfterW1, "Act 6 re-clear grants 0 Gems")

	-- World 2 Act 1 is now unlocked.
	local fightsBeforeW2 = #fights
	send(plr, Actions.ChallengeTower, "world_lookism", "world_lookism_1")
	equal(#fights, fightsBeforeW2 + 1, "World 2 Act 1 unlocked after World 1 Act 6")

	local saved = {
		storyline = StorylineConfig.createDefault(),
		towerCampaign = TowerCampaign.createDefault(),
	}
	writers.storyline(plr, saved)
	equal(saved.storyline.highestStage, 0, "writeProfile keeps legacy storyline at 0")
	equal(saved.towerCampaign.clearedStages.world_boxer_6, true, "writeProfile saves W1 Act 6 clear")
	equal(saved.towerCampaign.clearedStages.world_lookism_1, true, "writeProfile saves W2 Act 1 clear")
	equal(saved.towerCampaign.awakeningMaterials.boxer_tape, 4, "writeProfile saves 3 first-clear + 1 re-clear boxer_tape")
end

-- 3. StorylineUI wiring -------------------------------------------------------------------------

do
	local uiSrc = fs.readFile("src/StarterPlayer/StarterPlayerScripts/StorylineUI.client.luau")
	check(string.find(uiSrc, "TowerCampaignTab", 1, true) ~= nil, "StorylineUI has Manhwa Worlds tab")
	check(string.find(uiSrc, "WorldTabs", 1, true) ~= nil, "StorylineUI has WorldTabs selector")
	check(string.find(uiSrc, "Actions.ChallengeTower", 1, true) ~= nil, "StorylineUI dispatches Actions.ChallengeTower")
	check(
		string.find(uiSrc, "TowerCampaignScenes.getOpening", 1, true) ~= nil,
		"StorylineUI plays Tower opening panels"
	)
	check(
		string.find(uiSrc, "TowerCampaignScenes.getVictory", 1, true) ~= nil,
		"StorylineUI plays Tower victory panels"
	)
end

if #failures > 0 then
	for index, failure in failures do
		if index > 40 then
			break
		end
		print("FAIL " .. failure)
	end
	print(`towercampaign: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`towercampaign: 7 worlds x 6 acts (42 acts, smooth scaling, first-clear Gems + Act 6 Awakening farm), {checks} checks`)
print("towercampaign: OK")
