--[[
	Headless test of 險境 Hard mode for the Storyline (run with Lune from the repo root):

	  lune run tools/verify/hardmode.luau

	Loads the real modules from source and runs the real StorylineService.server.luau against fake services
	and a fake arena bridge. Checks:

	  * config: every stage's Hard squad is the Normal squad with HARD_SCALE on HP and ATK, and its reward is
	    the share of the first-clear Coins and Spirit Iron plus the fixed Gems (and an Edict on act finales);
	  * unlock: Hard is shut before HARD_UNLOCK_STAGE, and a stage opens only when it is cleared on Normal and
	    the stage before it is cleared on Hard;
	  * save: old saves load with hardStage 0, hardStage never loads above highestStage, malformed values
	    load as 0, and the real ProfileSchema.migrate keeps it;
	  * the server: Normal challenges are unchanged; a Hard challenge fights the Hard squad, pays its reward
	    once, never moves highestStage, cannot skip ahead, and a loss pays nothing.

	The panel is covered by smoke.luau.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end
local function equal(actual: any, expected: any, what: string)
	check(actual == expected, `{what}: got {tostring(actual)}, expected {tostring(expected)}`)
end

-- Source tree as script-like nodes ------------------------------------------------------------------------
local function node(name: string, parent: any, path: string?): any
	local self = { Name = name, Parent = parent, __path = path }
	if parent then
		parent[name] = self
	end
	return self
end
local function mount(dir: string, parent: any)
	for _, entry in fs.readDir(dir) do
		local path = `{dir}/{entry}`
		if fs.isDir(path) then
			mount(path, node(entry, parent))
		else
			local stem = string.match(entry, "^(.+)%.luau$")
			if stem and not string.find(stem, "%.") then
				node(stem, parent, path)
			end
		end
	end
end
local ReplicatedStorage = node("ReplicatedStorage", nil)
local ServerScriptService = node("ServerScriptService", nil)
mount("src/ReplicatedStorage", ReplicatedStorage)
mount("src/ServerScriptService", ServerScriptService)

-- Fake world ------------------------------------------------------------------------------------------------
local clock = 0 -- os.time()
local ticks = 0 -- os.clock()
local fakeOs = setmetatable({
	time = function(): number
		return clock
	end,
	clock = function(): number
		return ticks
	end,
}, { __index = os })

local function signal(): any
	local listeners = {}
	return {
		Connect = function(_, listener: (...any) -> ())
			table.insert(listeners, listener)
		end,
		fire = function(...: any)
			for _, listener in listeners do
				listener(...)
			end
		end,
	}
end

local Instance = {}
local instanceMeta = {}
instanceMeta.__index = function(self: any, key: string): any
	return rawget(self, "__methods")[key] or rawget(self, "__children")[key]
end
instanceMeta.__newindex = function(self: any, key: string, value: any)
	if key == "Parent" and value then
		local children = rawget(value, "__children")
		if children then
			children[rawget(self, "Name")] = self
		else
			value[rawget(self, "Name")] = self
		end
	end
	rawset(self, key, value)
end
function Instance.new(className: string): any
	local self: any = { ClassName = className, Name = className, __children = {} }
	self.__methods = {
		IsA = function(_, name: string): boolean
			return name == className
		end,
		FindFirstChild = function(_, name: string): any
			return self.__children[name]
		end,
		WaitForChild = function(_, name: string): any
			return self.__children[name]
		end,
	}
	if className == "RemoteEvent" then
		self.OnServerEvent = signal()
		self.sent = {}
		self.__methods.FireClient = function(_, player: any, ...: any)
			table.insert(self.sent, { player = player, args = { ... } })
		end
	elseif className == "BindableFunction" then
		self.__methods.Invoke = function(_, ...: any): ...any
			return self.OnInvoke(...)
		end
	elseif className == "BindableEvent" then
		self.Event = signal()
		self.__methods.Fire = function(_, ...: any)
			self.Event.fire(...)
		end
	end
	return setmetatable(self, instanceMeta)
end
local function child(className: string, name: string, parent: any): any
	local instance = Instance.new(className)
	instance.Name = name
	instance.Parent = parent
	return instance
end

ReplicatedStorage.FindFirstChild = function(self: any, name: string): any
	return rawget(self, name)
end
ReplicatedStorage.WaitForChild = ReplicatedStorage.FindFirstChild

local ServerStorage = Instance.new("ServerStorage")
local Players = { PlayerAdded = signal(), PlayerRemoving = signal() }
function Players.GetPlayers(): { any }
	return {}
end

-- The currency services and the arena, as the bridges the real ones publish.
local granted = { coins = 0, gems = 0, edicts = 0, spiritIron = 0 }
local fights: { { player: any, stage: any, name: any, enemies: any } } = {}
local nextOutcome: any = "victory"
local duringFight: (() -> ())? = nil
do
	local arena = child("Folder", "ArenaBattleBridge", ServerStorage)
	local run = child("BindableFunction", "RunStoryline", arena)
	run.OnInvoke = function(player: any, stage: any, name: any, enemies: any): (any, number)
		table.insert(fights, { player = player, stage = stage, name = name, enemies = enemies })
		if duringFight then
			duringFight()
		end
		return nextOutcome, 7
	end
	local economy = child("Folder", "StoryEconomyBridge", ServerStorage)
	child("BindableFunction", "GrantCoins", economy).OnInvoke = function(_, amount: number): boolean
		granted.coins += amount
		return true
	end
	child("BindableFunction", "GrantGems", economy).OnInvoke = function(_, amount: number): boolean
		granted.gems += amount
		return true
	end
	local summoning = child("Folder", "SummoningBridge", ServerStorage)
	child("BindableEvent", "GrantEdicts", summoning).Event:Connect(function(_, amount: number)
		granted.edicts += amount
	end)
end

local services = { ReplicatedStorage = ReplicatedStorage, ServerStorage = ServerStorage, Players = Players }
local game = {
	GetService = function(_, name: string): any
		return services[name] or {}
	end,
}
local Color3 = {
	fromRGB = function(r: number, g: number, b: number): any
		return { R = r, G = g, B = b }
	end,
	fromHex = function(hex: string): any
		return { hex = hex }
	end,
	new = function(r: number, g: number, b: number): any
		return { R = r, G = g, B = b }
	end,
}

local storyCache: { any } = {}
local bounties: { [string]: number } = {}
-- Stand-ins for the server modules the Storyline script calls into; everything else is the real source.
local profiles: { [any]: any } = {}
local sectionWriters: { [string]: (any, any) -> () } = {}
local released: { string } = {}
local overrides: { [string]: any } = {
	["src/ServerScriptService/Gear/GearService.luau"] = {
		grantSpiritIron = function(_, amount: number): boolean
			granted.spiritIron += amount
			return true
		end,
		grantArenaRewards = function(_, kind: string, stage: number)
			table.insert(storyCache, { kind = kind, stage = stage })
		end,
	},
	["src/ServerScriptService/Bounties/BountyProgress.luau"] = {
		record = function(_, kind: string)
			bounties[kind] = (bounties[kind] or 0) + 1
		end,
	},
	["src/ServerScriptService/Persistence/PlayerData.luau"] = {
		registerSection = function(name: string, writer: (any, any) -> ())
			sectionWriters[name] = writer
		end,
		waitForProfile = function(player: any): any
			return profiles[player]
		end,
		releaseSection = function(_, name: string)
			table.insert(released, name)
		end,
	},
}

local loaded: { [string]: any } = {}
local function load(target: any): any
	local path = target.__path
	assert(path, "require of something that is not a module")
	if overrides[path] ~= nil then
		return overrides[path]
	end
	if loaded[path] == nil then
		loaded[path] = luau.load(fs.readFile(path), {
			debugName = path,
			environment = {
				script = target,
				require = load,
				game = game,
				os = fakeOs,
				Color3 = Color3,
				Instance = Instance,
				task = {
					spawn = function(callback: (...any) -> (), ...: any)
						callback(...)
					end,
				},
				warn = function(...: any)
					table.insert(failures, "warn: " .. table.concat({ ... }, " "))
				end,
			},
		})()
	end
	return loaded[path]
end

local Storyline = load(ReplicatedStorage.Shared.StorylineConfig)
local Remotes = load(ReplicatedStorage.Shared.StorylineRemotes)
local Battle = load(ReplicatedStorage.BattleConfig)
local Schema = load(ServerScriptService.Persistence.ProfileSchema)

local COUNT = Storyline.STAGE_COUNT
local UNLOCK = Storyline.HARD_UNLOCK_STAGE

-- Config ----------------------------------------------------------------------------------------------------
check(Storyline.HARD_SCALE > 1, "HARD_SCALE does not make Hard harder")
check(Storyline.HARD_REWARD_SHARE > 0 and Storyline.HARD_REWARD_SHARE < 1, "HARD_REWARD_SHARE is not a share")
check(UNLOCK >= 1 and UNLOCK <= COUNT, "HARD_UNLOCK_STAGE is not a story stage")
check(Storyline.HARD_FINALE_GEMS > Storyline.HARD_GEMS, "an act finale does not pay more Gems")
do
	local finales = 0
	for index = 1, COUNT do
		local stage = Storyline.getStage(index)
		local what = `stage {index}`
		local base = Storyline.buildEnemyTemplates(index)
		local hard = Storyline.buildHardEnemyTemplates(index)
		equal(#hard, #base, `{what}: squad size`)
		local power = 0
		for slot, template in hard do
			equal(template.id, base[slot].id, `{what} slot {slot}: id`)
			equal(template.role, base[slot].role, `{what} slot {slot}: role`)
			equal(template.hp, math.floor(base[slot].hp * Storyline.HARD_SCALE), `{what} slot {slot}: hp`)
			equal(template.atk, math.floor(base[slot].atk * Storyline.HARD_SCALE), `{what} slot {slot}: atk`)
			equal(template.def, base[slot].def, `{what} slot {slot}: def`)
			equal(template.spd, base[slot].spd, `{what} slot {slot}: spd`)
			power += Battle.unitPower(template)
		end
		equal(Storyline.hardRecommendedPower(index), power, `{what}: hard power`)
		check(power > Storyline.recommendedPower(index), `{what}: Hard is not stronger`)
		-- Building the Hard squad must not change the Normal one.
		equal(Storyline.buildEnemyTemplates(index)[1].hp, base[1].hp, `{what}: the Normal squad changed`)

		local reward = Storyline.hardRewards(index)
		local finale = index == Storyline.getActForStage(index).lastStage
		finales += if finale then 1 else 0
		equal(reward.coins, math.floor((stage.rewards.coins or 0) * Storyline.HARD_REWARD_SHARE), `{what}: coins`)
		equal(
			reward.spiritIron,
			math.floor((stage.rewards.spiritIron or 0) * Storyline.HARD_REWARD_SHARE),
			`{what}: spirit iron`
		)
		equal(reward.gems, if finale then Storyline.HARD_FINALE_GEMS else Storyline.HARD_GEMS, `{what}: gems`)
		equal(reward.edicts, if finale then Storyline.HARD_FINALE_EDICTS else 0, `{what}: edicts`)
		equal(reward.shards, nil, `{what}: shards`)
		check(reward.coins <= (stage.rewards.coins or 0), `{what}: Hard pays more Coins than the first clear`)
	end
	equal(finales, #Storyline.Acts, "act finales")
end

-- Unlock ----------------------------------------------------------------------------------------------------
do
	local function progress(highest: number, hard: number): any
		return { highestStage = highest, hardStage = hard, seenEpisodes = {} }
	end
	equal(Storyline.isHardOpen(progress(UNLOCK - 1, 0)), false, "Hard open one stage early")
	equal(Storyline.isHardOpen(progress(UNLOCK, 0)), true, "Hard shut at the unlock stage")
	equal(Storyline.isHardStageUnlocked(progress(UNLOCK - 1, 0), 1), false, "Hard stage 1 before the unlock")
	for highest = UNLOCK, COUNT, 7 do
		for hard = 0, highest, 3 do
			local p = progress(highest, hard)
			for index = -1, COUNT + 2 do
				local expected = index >= 1 and index <= highest and index <= hard + 1
				equal(
					Storyline.isHardStageUnlocked(p, index),
					expected,
					`highest {highest} hard {hard}: stage {index} unlocked`
				)
			end
		end
	end
	for _, odd in { 1.5, 0 / 0, math.huge } do
		equal(Storyline.isHardStageUnlocked(progress(COUNT, COUNT), odd), false, `Hard stage {odd}`)
	end
end

-- Save ------------------------------------------------------------------------------------------------------
do
	equal(Storyline.createDefault().hardStage, 0, "default hardStage")
	equal(Storyline.sanitize({ highestStage = 40, seenEpisodes = {} }).hardStage, 0, "an old save's hardStage")
	equal(Storyline.sanitize({ highestStage = 40, seenEpisodes = {} }).highestStage, 40, "an old save's highestStage")
	equal(Storyline.sanitize({ highestStage = 40, hardStage = 12 }).hardStage, 12, "a valid hardStage")
	equal(Storyline.sanitize({ highestStage = 40, hardStage = 12.9 }).hardStage, 12, "a fractional hardStage")
	equal(Storyline.sanitize({ highestStage = 40, hardStage = 99 }).hardStage, 40, "hardStage above highestStage")
	equal(Storyline.sanitize({ highestStage = 40, hardStage = -3 }).hardStage, 0, "a negative hardStage")
	equal(Storyline.sanitize({ highestStage = 40, hardStage = math.huge }).hardStage, 40, "an infinite hardStage")
	for _, bad in { "5", {}, true, 0 / 0 } :: { any } do
		equal(Storyline.sanitize({ highestStage = 40, hardStage = bad }).hardStage, 0, "a malformed hardStage")
	end
	equal(Storyline.sanitize({ hardStage = 5 }).hardStage, 0, "hardStage with no highestStage")

	local default = Schema.createDefault()
	equal(default.storyline.hardStage, 0, "createDefault: hardStage")
	local old = Schema.createDefault()
	old.storyline = { highestStage = 30, seenEpisodes = {} }
	local migrated = Schema.migrate(old)
	equal(migrated.storyline.highestStage, 30, "migrate keeps highestStage")
	equal(migrated.storyline.hardStage, 0, "migrate of an old save: hardStage")
	equal(migrated.version, default.version, "the profile version changed")
	local kept = Schema.createDefault()
	kept.storyline = { highestStage = 30, hardStage = 8, seenEpisodes = {} }
	equal(Schema.migrate(kept).storyline.hardStage, 8, "migrate keeps hardStage")
end

-- The real server script ------------------------------------------------------------------------------------
do
	local source = fs.readFile("src/ServerScriptService/Storyline/StorylineService.server.luau")
	clock, ticks = 1796817600, 100
	luau.load(source, {
		debugName = "StorylineService.server",
		environment = {
			script = { Parent = ServerScriptService.Storyline },
			require = load,
			game = game,
			os = fakeOs,
			Instance = Instance,
			task = {
				spawn = function(callback: (...any) -> (), ...: any)
					callback(...)
				end,
			},
			warn = function(...: any)
				table.insert(failures, "warn: " .. table.concat({ ... }, " "))
			end,
		},
	})()

	local folder = ReplicatedStorage[Remotes.FOLDER_NAME]
	local action = folder:FindFirstChild(Remotes.ACTION)
	local sync = folder:FindFirstChild(Remotes.SYNC)
	local result = folder:FindFirstChild(Remotes.RESULT)
	check(type(sectionWriters.storyline) == "function", "the server did not register the `storyline` section")

	local function join(name: string, storyline: any): any
		local player = { Name = name, Parent = Players, attributes = {} }
		function player.GetAttribute(self: any, attribute: string): any
			return self.attributes[attribute]
		end
		function player.SetAttribute(self: any, attribute: string, value: any)
			self.attributes[attribute] = value
		end
		local profile = Schema.createDefault()
		profile.storyline = storyline
		profiles[player] = (Schema.migrate(profile))
		Players.PlayerAdded.fire(player)
		return player
	end
	local function last(remote: any, player: any): any
		for index = #remote.sent, 1, -1 do
			if remote.sent[index].player == player then
				return remote.sent[index].args[1]
			end
		end
		return nil
	end
	local function send(player: any, ...: any)
		ticks += 5 -- past the action and challenge cooldowns
		action.OnServerEvent.fire(player, ...)
	end
	local function saved(player: any): any
		local profile = Schema.createDefault()
		sectionWriters.storyline(player, profile)
		return profile.storyline
	end
	local function totalGranted(): number
		return granted.coins + granted.gems + granted.edicts + granted.spiritIron
	end
	local Actions = Remotes.Actions
	equal(Actions.ChallengeHard, "ChallengeHard", "the Hard action")

	-- A player under the unlock stage cannot fight on Hard.
	local novice = join("novice", { highestStage = UNLOCK - 1, seenEpisodes = {} })
	equal(last(sync, novice).hardStage, 0, "novice snapshot: hardStage")
	send(novice, Actions.ChallengeHard, 1)
	equal(#fights, 0, "a Hard fight before the unlock")

	-- Normal is unchanged: the next stage fights the Normal squad and pays through the story cache.
	nextOutcome = "victory"
	local hero = join("hero", { highestStage = 20, seenEpisodes = {} })
	equal(hero.attributes[Storyline.STAGE_ATTRIBUTE], 20, "the stage attribute on load")
	send(hero, Actions.Challenge, 21)
	equal(#fights, 1, "a Normal challenge did not fight")
	do
		local fight = fights[1]
		local power = 0
		for _, unit in fight.enemies do
			power += Battle.unitPower(unit)
		end
		equal(power, Storyline.recommendedPower(21), "Normal: power sent to the arena")
		equal(fight.name, Storyline.getStage(21).name, "Normal: stage name")
		local outcome = last(result, hero)
		equal(outcome.hard, false, "Normal result: hard")
		equal(outcome.firstClear, true, "Normal result: firstClear")
		equal(last(sync, hero).highestStage, 21, "Normal: highestStage")
		equal(last(sync, hero).hardStage, 0, "Normal: hardStage")
		equal(hero.attributes[Storyline.STAGE_ATTRIBUTE], 21, "the stage attribute after a clear")
		equal(granted.spiritIron, 0, "Normal paid Spirit Iron outside the story cache")
		equal(#storyCache, if Storyline.getStage(21).rewards.spiritIron then 1 else 0, "Normal: story cache grants")
	end

	-- Hard cannot skip ahead, and bad stage numbers are ignored.
	for _, bad in { 2, 22, 0, -1, 1.5, "1", COUNT + 1, 0 / 0 } :: { any } do
		local fought, paid = #fights, totalGranted()
		send(hero, Actions.ChallengeHard, bad)
		equal(#fights, fought, `Hard stage {tostring(bad)} fought`)
		equal(totalGranted(), paid, `Hard stage {tostring(bad)} paid`)
	end

	-- A Hard loss pays nothing and moves nothing.
	do
		nextOutcome = "defeat"
		local paid = totalGranted()
		send(hero, Actions.ChallengeHard, 1)
		equal(#fights, 2, "a Hard challenge did not fight")
		local fight = fights[#fights]
		local power = 0
		for slot, unit in fight.enemies do
			equal(unit.isBoss, slot == 1, `Hard slot {slot}: isBoss`)
			power += Battle.unitPower(unit)
		end
		equal(power, Storyline.hardRecommendedPower(1), "Hard: power sent to the arena")
		equal(fight.stage, 1, "Hard: stage sent to the arena")
		check(fight.name ~= Storyline.getStage(1).name, "Hard: the arena title does not say Hard")
		local outcome = last(result, hero)
		equal(outcome.hard, true, "Hard loss result: hard")
		equal(outcome.firstClear, false, "Hard loss result: firstClear")
		equal(outcome.teamPower, last(sync, hero).teamPower, "Hard loss result: the team power fought with")
		check(type(outcome.teamPower) == "number" and outcome.teamPower > 0, "Hard loss result: no team power")
		equal(outcome.rewards, nil, "Hard loss result: rewards")
		equal(last(sync, hero).hardStage, 0, "a Hard loss advanced")
		equal(totalGranted(), paid, "a Hard loss paid")
	end

	-- Hard wins: in order, each paying its reward once, never touching Normal progress.
	nextOutcome = "victory"
	local expected = { coins = granted.coins, gems = granted.gems, edicts = granted.edicts, spiritIron = 0 }
	local cache = #storyCache
	for index = 1, 12 do
		send(hero, Actions.ChallengeHard, index)
		local reward = Storyline.hardRewards(index)
		expected.coins += reward.coins
		expected.gems += reward.gems
		expected.edicts += reward.edicts
		expected.spiritIron += reward.spiritIron
		local outcome = last(result, hero)
		equal(outcome.stage, index, `Hard {index}: result stage`)
		equal(outcome.hard, true, `Hard {index}: result hard`)
		equal(outcome.firstClear, true, `Hard {index}: firstClear`)
		equal(outcome.rewards.gems, reward.gems, `Hard {index}: result gems`)
		equal(last(sync, hero).hardStage, index, `Hard {index}: hardStage`)
		equal(last(sync, hero).highestStage, 21, `Hard {index}: highestStage moved`)
		for currency, amount in expected do
			equal(granted[currency], amount, `Hard {index}: {currency} granted`)
		end
	end
	equal(#storyCache, cache, "Hard paid through the Normal story cache")
	equal(hero.attributes[Storyline.STAGE_ATTRIBUTE], 21, "Hard moved the stage attribute")
	check(expected.edicts >= 1, "the Act I finale paid no Edict on Hard")
	equal(saved(hero).hardStage, 12, "saved hardStage")
	equal(saved(hero).highestStage, 21, "saved highestStage")

	-- A Hard replay fights and pays nothing.
	do
		local fought, paid = #fights, totalGranted()
		send(hero, Actions.ChallengeHard, 5)
		equal(#fights, fought + 1, "a Hard replay did not fight")
		equal(totalGranted(), paid, "a Hard replay paid")
		equal(last(result, hero).firstClear, false, "a Hard replay: firstClear")
		equal(last(sync, hero).hardStage, 12, "a Hard replay moved hardStage")
	end

	-- Hard stops at Normal progress.
	do
		local edge = join("edge", { highestStage = 15, hardStage = 15, seenEpisodes = {} })
		local fought = #fights
		send(edge, Actions.ChallengeHard, 16)
		equal(#fights, fought, "Hard fought a stage not cleared on Normal")
	end
end

-- The panel -------------------------------------------------------------------------------------------------
do
	local panel = fs.readFile("src/StarterPlayer/StarterPlayerScripts/StorylineUI.client.luau")
	check(
		string.find(panel, "send(if hard then Actions.ChallengeHard else Actions.Challenge, index)", 1, true) ~= nil,
		"panel: the Hard challenge is not sent"
	)
	check(string.find(panel, "StorylineConfig.isHardStageUnlocked(s, index)", 1, true) ~= nil, "panel: Hard unlock")
	check(string.find(panel, "StorylineConfig.hardRewards(index)", 1, true) ~= nil, "panel: Hard rewards")
end

-- Defeat advice: names the gap while the team is short, and never tells a strong enough team to train.
do
	local function plain(value: number): string
		return tostring(math.floor(value))
	end
	local short = Storyline.defeatAdvice(1200, 2000, plain)
	check(string.find(short, "1200 against 2000", 1, true) ~= nil, `defeat advice names the gap: {short}`)
	local enough = Storyline.defeatAdvice(2000, 2000, plain)
	check(string.find(enough, "%d") == nil, `defeat advice at equal power quotes a number: {enough}`)
	check(string.find(enough, "lineup", 1, true) ~= nil, "defeat advice at equal power does not name the lineup")
	check(enough ~= short and Storyline.defeatAdvice(9e9, 1, plain) == enough, "defeat advice above the stage")
	local longest = Storyline.defeatAdvice(999999999999, 999999999999 + 1, function(): string
		return "999,999,999,999"
	end)
	check(#longest <= 120 and #enough <= 120, `defeat advice is too long: {#longest}`)
	local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/StorylineUI.client.luau")
	check(
		string.find(ui, 'lines = { stage.defeat, { speaker = "", side = "narrator", text = advice } }', 1, true) ~= nil,
		"the defeat scene does not say the advice"
	)
	check(
		string.find(ui, "defeatAdvice(result.teamPower or s.teamPower,", 1, true) ~= nil,
		"the advice does not use the power the fight was fought with"
	)
	check(
		string.find(ui, "then StorylineConfig.hardRecommendedPower(index)", 1, true) ~= nil,
		"a Hard defeat is not measured against Hard power"
	)
end

if #failures > 0 then
	for index, failure in failures do
		if index > 40 then
			break
		end
		print("FAIL " .. failure)
	end
	print(`hardmode: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`hardmode: {COUNT} stages at x{Storyline.HARD_SCALE} HP and ATK from stage {UNLOCK}, {checks} checks`)
print("hardmode: OK")
