--[[
	Headless test of 群雄戰 Boss Rush (run with Lune from the repo root):

	  lune run tools/verify/bossrush.luau

	Loads the real modules from source (BossRushConfig, BossRushRemotes, StorylineConfig, BattleConfig,
	ProfileSchema and everything they require) and runs the real src/ServerScriptService/BossRush.server.luau
	against fake services, a fake clock and a fake arena bridge. Checks:

	  * day id: 00:00 UTC anchor, integer days, reset time;
	  * bosses: for every day in a full cycle and every unlocked progress, each rung is a stage the player has
	    cleared, later rungs are later stages and stronger than the story fight, and the picks change daily;
	  * rewards: per-rung shares, and a whole day's rush pays less Coins and Spirit Iron than one first clear
	    of the player's highest stage;
	  * save: defaults, sanitize, lazy daily rollover, old profiles through the real ProfileSchema.migrate;
	  * the server: locked under UNLOCK_STAGE, always fights rung cleared + 1 against the boss it picks from
	    the server-owned StorylineHighestStage, pays only on a win and once per rung per day, enforces the
	    cooldown, refuses a second fight while one runs, and drops a win when the day turned mid-fight.

	The panel and the live remotes are covered by smoke.luau.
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

-- Stand-ins for the two server modules the Boss Rush script calls into; everything else is the real source.
local profiles: { [any]: any } = {}
local sectionWriters: { [string]: (any, any) -> () } = {}
local released: { string } = {}
local overrides: { [string]: any } = {
	["src/ServerScriptService/Gear/GearService.luau"] = {
		grantSpiritIron = function(_, amount: number): boolean
			granted.spiritIron += amount
			return true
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

local Rush = load(ReplicatedStorage.Shared.BossRushConfig)
local Remotes = load(ReplicatedStorage.Shared.BossRushRemotes)
local Storyline = load(ReplicatedStorage.Shared.StorylineConfig)
local TowerCampaign = load(ReplicatedStorage.Shared.TowerCampaignConfig)
local Battle = load(ReplicatedStorage.BattleConfig)
local Schema = load(ServerScriptService.Persistence.ProfileSchema)

local DAY = 86400
-- Wednesday 2026-12-09 12:00:00 UTC.
local NOW = 1796817600
local TODAY = Rush.getDayId(NOW)
local RUNGS = Rush.RUNG_COUNT

equal(Rush.MANHWA_UNLOCK_STAGE, 12, "Lookism Act 6 is the Manhwa entry milestone")
for _, value in { "12", 11, 12.5, 43, math.huge, 0 / 0 } do
	equal(Rush.rotationHighest(8, value), 8, "invalid or incomplete Manhwa progress leaves the legacy rotation alone")
end

-- Day id ----------------------------------------------------------------------------------------------------
equal(Rush.SECONDS_PER_DAY, DAY, "SECONDS_PER_DAY")
equal(Rush.getDayId(0), 0, "day id at the epoch")
equal(Rush.getDayId(DAY - 1), 0, "day id one second before the first reset")
equal(Rush.getDayId(DAY), 1, "day id at the first reset")
equal(Rush.getDayId(-5), 0, "day id before the epoch")
equal(TODAY, NOW // DAY, "day id now")
equal(Rush.getDayId(NOW + 0.75), TODAY, "day id of a fractional clock")
equal(os.date("!%H:%M:%S", Rush.getResetTime(NOW)), "00:00:00", "the reset is at midnight UTC")
equal(Rush.getResetTime(NOW), (TODAY + 1) * DAY, "reset time")
equal(Rush.getDayId(Rush.getResetTime(NOW)), TODAY + 1, "day id at the reset time")
equal(Rush.getDayId(Rush.getResetTime(NOW) - 1), TODAY, "day id one second before the reset")

-- Constants -------------------------------------------------------------------------------------------------
equal(Rush.WINDOW, RUNGS * Rush.BAND, "WINDOW is RUNG_COUNT x BAND")
check(Rush.UNLOCK_STAGE >= Rush.WINDOW, "the window reaches below stage 1 at the unlock stage")
check(Rush.UNLOCK_STAGE <= Storyline.STAGE_COUNT, "the unlock stage is past the story")
for _, list in { "RUNG_SCALE", "REWARD_SHARE", "RUNG_GEMS", "RUNG_EDICTS" } do
	equal(#Rush[list], RUNGS, `{list} length`)
end
do
	local share = 0
	for rung = 1, RUNGS do
		check(Rush.RUNG_SCALE[rung] > 1, `rung {rung}: not stronger than the story fight`)
		check(rung == 1 or Rush.RUNG_SCALE[rung] > Rush.RUNG_SCALE[rung - 1], `rung {rung}: scale does not rise`)
		check(rung == 1 or Rush.REWARD_SHARE[rung] > Rush.REWARD_SHARE[rung - 1], `rung {rung}: share does not rise`)
		share += Rush.REWARD_SHARE[rung]
	end
	check(share <= 1, `the day's reward shares add up to {share}, over one first clear`)
end
equal(Rush.isUnlocked(Rush.UNLOCK_STAGE - 1), false, "unlocked one stage early")
equal(Rush.isUnlocked(Rush.UNLOCK_STAGE), true, "locked at the unlock stage")
for _, odd in { 0 / 0, math.huge, -1, "50", {} } do
	equal(Rush.isUnlocked(odd), false, `isUnlocked({tostring(odd)})`)
end
equal(Rush.readHighest(1e9), Storyline.STAGE_COUNT, "readHighest clamps to the story")
equal(Rush.readHighest(12.9), 12, "readHighest floors")

-- Bosses and rewards ----------------------------------------------------------------------------------------
do
	local cycle = Rush.BAND ^ RUNGS
	local seen: { [number]: { [number]: boolean } } = {}
	for rung = 1, RUNGS do
		seen[rung] = {}
	end
	for highest = Rush.UNLOCK_STAGE, Storyline.STAGE_COUNT do
		local top = Storyline.getStage(highest).rewards
		for day = TODAY, TODAY + cycle - 1 do
			local previousStage = 0
			local coins, iron = 0, 0
			for rung = 1, RUNGS do
				local row = Rush.getRung(day, rung, highest)
				local what = `highest {highest} day {day} rung {rung}`
				equal(row.rung, rung, `{what}: rung`)
				equal(row.stage, Rush.rungStage(day, rung, highest), `{what}: stage`)
				check(row.stage >= 1 and row.stage <= highest, `{what}: stage {row.stage} is not a cleared stage`)
				check(row.stage > previousStage, `{what}: stage does not rise`)
				check(row.stage > highest - Rush.WINDOW, `{what}: stage is under the window`)
				previousStage = row.stage
				if highest == Storyline.STAGE_COUNT then
					seen[rung][row.stage] = true
				end
				local story = Storyline.getStage(row.stage)
				equal(row.bossName, story.boss.name, `{what}: boss`)
				local base = Storyline.buildEnemyTemplates(row.stage)
				equal(#row.templates, #base, `{what}: squad size`)
				local power = 0
				for slot, template in row.templates do
					equal(template.id, base[slot].id, `{what} slot {slot}: id`)
					equal(template.hp, math.floor(base[slot].hp * Rush.RUNG_SCALE[rung]), `{what} slot {slot}: hp`)
					equal(template.atk, math.floor(base[slot].atk * Rush.RUNG_SCALE[rung]), `{what} slot {slot}: atk`)
					equal(template.def, base[slot].def, `{what} slot {slot}: def`)
					power += Battle.unitPower(template)
				end
				equal(row.templates[1].role, "boss", `{what}: slot 1 is not the boss`)
				equal(row.power, power, `{what}: power`)
				check(row.power > Storyline.recommendedPower(row.stage), `{what}: not stronger than the story fight`)
				local reward = row.reward
				equal(reward.coins, math.floor((story.rewards.coins or 0) * Rush.REWARD_SHARE[rung]), `{what}: coins`)
				equal(
					reward.spiritIron,
					math.floor((story.rewards.spiritIron or 0) * Rush.REWARD_SHARE[rung]),
					`{what}: spirit iron`
				)
				equal(reward.gems, Rush.RUNG_GEMS[rung], `{what}: gems`)
				equal(reward.edicts, Rush.RUNG_EDICTS[rung], `{what}: edicts`)
				coins += reward.coins
				iron += reward.spiritIron
			end
			check(
				coins <= (top.coins or 0),
				`highest {highest} day {day}: the rush pays {coins} Coins, over one first clear`
			)
			check(
				iron <= (top.spiritIron or 0),
				`highest {highest} day {day}: the rush pays {iron} Spirit Iron, over one first clear`
			)
		end
		check(
			Rush.rungStage(TODAY, 1, highest) ~= Rush.rungStage(TODAY + 1, 1, highest),
			`highest {highest}: the first boss is the same two days running`
		)
		equal(
			Rush.rungStage(TODAY, RUNGS, highest),
			Rush.rungStage(TODAY + cycle, RUNGS, highest),
			`highest {highest}: the cycle does not repeat`
		)
	end
	for rung = 1, RUNGS do
		local count = 0
		for _ in seen[rung] do
			count += 1
		end
		equal(count, Rush.BAND, `rung {rung}: bosses seen over a full cycle`)
	end
	-- Below the unlock stage and with odd input the pick still lands on a real stage.
	for _, highest in { 0, 3, -4, 0 / 0, math.huge } do
		for rung = 1, RUNGS do
			local stage = Rush.rungStage(TODAY, rung, highest)
			check(Storyline.getStage(stage) ~= nil, `rungStage with highest {tostring(highest)}: stage {stage}`)
		end
	end
	equal(Rush.getRung(TODAY, 99, 50).rung, RUNGS, "a rung past the last clamps to it")
	equal(Rush.getRung(TODAY, 0 / 0, 50).rung, 1, "a NaN rung clamps to 1")
	equal(
		Rush.formatReward({ coins = 600, gems = 15, edicts = 1, spiritIron = 45 }),
		"600 Coins · 15 Gems · 1 Ticket",
		"formatReward"
	)
end

-- Save: defaults, sanitize, rollover ------------------------------------------------------------------------
local function isDefault(save: any): boolean
	return save.dayId == 0 and save.cleared == 0
end
do
	check(isDefault(Rush.defaultSave()), "defaultSave")
	for _, bad in
		{
			false,
			"x",
			5,
			{},
			{ dayId = TODAY },
			{ cleared = 1 },
			{ dayId = "a", cleared = 1 },
			{ dayId = 0 / 0, cleared = 1 },
			{ dayId = TODAY, cleared = math.huge },
			{ dayId = TODAY + 0.5, cleared = 1 },
			{ dayId = 0, cleared = 1 },
			{ dayId = -3, cleared = 1 },
			{ dayId = TODAY + 1, cleared = 1 },
			{ dayId = Rush.MAX_DAY_ID + 1, cleared = 1 },
		} :: { any }
	do
		check(isDefault(Rush.sanitize(bad, NOW)), "a malformed save is not the defaults")
	end
	check(isDefault(Rush.sanitize(nil, NOW)), "a missing save is not the defaults")
	local good = Rush.sanitize({ dayId = TODAY, cleared = 2 }, NOW)
	equal(good.dayId, TODAY, "sanitize keeps the day")
	equal(good.cleared, 2, "sanitize keeps the rungs")
	equal(Rush.sanitize({ dayId = TODAY, cleared = 99 }, NOW).cleared, RUNGS, "sanitize clamps high rungs")
	equal(Rush.sanitize({ dayId = TODAY, cleared = -2 }, NOW).cleared, 0, "sanitize clamps low rungs")
	equal(Rush.sanitize({ dayId = TODAY, cleared = 1.9 }, NOW).cleared, 1, "sanitize floors rungs")
	equal(Rush.sanitize({ dayId = TODAY - 1, cleared = 3 }, NOW).cleared, 3, "sanitize does not roll over")

	local save = { dayId = TODAY, cleared = 2 }
	equal(Rush.rollover(save, NOW), false, "rollover on the same day")
	equal(save.cleared, 2, "rollover on the same day changed the rungs")
	equal(Rush.rollover(save, Rush.getResetTime(NOW) - 1), false, "rollover one second before midnight")
	equal(Rush.rollover(save, Rush.getResetTime(NOW)), true, "rollover at midnight")
	equal(save.dayId, TODAY + 1, "rollover stamps the new day")
	equal(save.cleared, 0, "rollover zeroes the rungs")
	local fresh = Rush.defaultSave()
	equal(Rush.rollover(fresh, NOW), true, "rollover of a default save")
	equal(fresh.dayId, TODAY, "rollover of a default save: day")

	-- Attempt rules.
	local plan = { dayId = TODAY, cleared = 0 }
	local rung, refusal = Rush.planAttempt(plan, Rush.UNLOCK_STAGE - 1, nil, NOW)
	check(rung == nil and refusal == "locked", "an attempt under the unlock stage")
	rung, refusal = Rush.planAttempt(plan, Rush.UNLOCK_STAGE, nil, NOW)
	check(rung == 1 and refusal == nil, "the first attempt")
	rung, refusal = Rush.planAttempt(plan, 50, NOW - 1, NOW)
	check(rung == nil and refusal == "cooldown", "an attempt inside the cooldown")
	rung, refusal = Rush.planAttempt(plan, 50, NOW - Rush.ATTEMPT_COOLDOWN_SECONDS, NOW)
	check(rung == 1 and refusal == nil, "an attempt when the cooldown ends")
	plan.cleared = RUNGS
	rung, refusal = Rush.planAttempt(plan, 50, nil, NOW)
	check(rung == nil and refusal == "done", "an attempt after the last rung")
	equal(Rush.nextRung(plan), nil, "nextRung after the last rung")
	equal(Rush.cooldownRemaining(nil, NOW), 0, "cooldown with no attempt")
	equal(Rush.cooldownRemaining(NOW - 5, NOW), Rush.ATTEMPT_COOLDOWN_SECONDS - 5, "cooldown after 5s")
	equal(Rush.cooldownRemaining(NOW + 500, NOW), Rush.ATTEMPT_COOLDOWN_SECONDS, "cooldown with a future stamp")
end

-- Old saves through the real ProfileSchema.migrate ----------------------------------------------------------
do
	clock = NOW
	local default = Schema.createDefault()
	check(isDefault(default.bossRush), "createDefault has no default bossRush")
	local old = Schema.createDefault()
	old.bossRush = nil
	local migrated = Schema.migrate(old)
	check(migrated.bossRush ~= nil and isDefault(migrated.bossRush), "a profile with no bossRush key")
	equal(migrated.version, default.version, "the profile version changed")
	local bad = Schema.createDefault()
	bad.bossRush = { dayId = "x", cleared = {} }
	check(isDefault(Schema.migrate(bad).bossRush), "a malformed bossRush key")
	local kept = Schema.createDefault()
	kept.bossRush = { dayId = TODAY, cleared = 2 }
	equal(Schema.migrate(kept).bossRush.cleared, 2, "a valid bossRush key is not kept")
end

-- The real server script ------------------------------------------------------------------------------------
do
	local source = fs.readFile("src/ServerScriptService/BossRush.server.luau")
	for _, banned in { "MarketplaceService", "GamePass", "DeveloperProduct", "ProcessReceipt", "Robux" } do
		check(string.find(source, banned, 1, true) == nil, `BossRush.server.luau mentions {banned}`)
	end
	check(string.find(source, "task.wait", 1, true) == nil, "BossRush.server.luau has a timed loop")
	check(string.find(source, "while true", 1, true) == nil, "BossRush.server.luau has a loop")
	check(string.find(source, "SetAttribute", 1, true) == nil, "BossRush.server.luau writes an attribute")
	-- Progress is the Storyline's own (the bosses are Storyline bosses), not the arena campaign's.
	equal(Storyline.STAGE_ATTRIBUTE, "StorylineHighestStage", "STAGE_ATTRIBUTE")
	check(string.find(source, "BattleHighestStage", 1, true) == nil, "BossRush.server.luau reads arena progress")
	check(
		string.find(source, "GetAttribute(STAGE_ATTRIBUTE)", 1, true) ~= nil
			and string.find(source, "STAGE_ATTRIBUTE = StorylineConfig.STAGE_ATTRIBUTE", 1, true) ~= nil,
		"BossRush.server.luau does not read Storyline progress"
	)
	do
		local storyline = fs.readFile("src/ServerScriptService/Storyline/StorylineService.server.luau")
		local _, writes = string.gsub(storyline, "SetAttribute%(StorylineConfig%.STAGE_ATTRIBUTE,", "")
		equal(writes, 2, "StorylineService: writes of the stage attribute (on load and on first clear)")
	end

	clock, ticks = NOW, 100
	luau.load(source, {
		debugName = "BossRush.server",
		environment = {
			script = { Parent = ServerScriptService },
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
	check(folder ~= nil, "the server did not create the BossRushRemotes folder")
	local action = folder and folder:FindFirstChild(Remotes.ACTION)
	local sync = folder and folder:FindFirstChild(Remotes.SYNC)
	check(action and action:IsA("RemoteEvent"), "BossRushAction is not a RemoteEvent")
	check(sync and sync:IsA("RemoteEvent"), "BossRushSync is not a RemoteEvent")
	check(type(sectionWriters.bossRush) == "function", "the server did not register the `bossRush` save section")

	local function join(name: string, highest: number, bossRush: any, towerProgress: any?): any
		local player = { Name = name, Parent = Players, highest = highest }
		function player.GetAttribute(self: any, attribute: string): any
			return if attribute == Storyline.STAGE_ATTRIBUTE
				then self.highest
				elseif attribute == TowerCampaign.CLEARED_THROUGH_ATTRIBUTE then self.clearedThrough
				else nil
		end
		function player.GetAttributeChangedSignal(self: any, attribute: string): any
			equal(attribute, TowerCampaign.CLEARED_THROUGH_ATTRIBUTE, "Boss Rush watches server Manhwa progress")
			return {
				Connect = function(_, callback)
					self.onProgressChanged = callback
					return {
						Disconnect = function()
							self.onProgressChanged = nil
						end,
					}
				end,
			}
		end
		local profile = Schema.createDefault()
		profile.bossRush = bossRush
		profile.towerCampaign = towerProgress
		local migrated = Schema.migrate(profile)
		profiles[player] = migrated
		if towerProgress then
			player.clearedThrough = TowerCampaign.clearedThrough(migrated.towerCampaign)
		end
		Players.PlayerAdded.fire(player)
		return player
	end
	local function last(player: any): (any, any)
		for index = #sync.sent, 1, -1 do
			if sync.sent[index].player == player then
				return sync.sent[index].args[1], sync.sent[index].args[2]
			end
		end
		return nil, nil
	end
	local function send(player: any, ...: any)
		ticks += 1 -- past the 0.5s remote rate limit
		action.OnServerEvent.fire(player, ...)
	end
	local function saved(player: any): any
		local profile = Schema.createDefault()
		sectionWriters.bossRush(player, profile)
		return profile.bossRush
	end
	local function totalGranted(): number
		return granted.coins + granted.gems + granted.edicts + granted.spiritIron
	end
	local COOLDOWN = Rush.ATTEMPT_COOLDOWN_SECONDS

	-- Load.
	local hero = join("hero", 60, nil)
	local snapshot = last(hero)
	check(snapshot ~= nil, "no sync after an old save loaded")
	equal(snapshot.dayId, TODAY, "old save on load: day")
	equal(snapshot.cleared, 0, "old save on load: rungs")
	equal(snapshot.highestStage, 60, "old save on load: highest stage")
	equal(snapshot.resetsAt, Rush.getResetTime(NOW), "old save on load: reset time")
	equal(snapshot.cooldownEndsAt, 0, "old save on load: cooldown")
	equal(snapshot.fighting, false, "old save on load: fighting")
	equal(saved(hero).dayId, TODAY, "old save written back: day")
	local same = join("same day", 60, { dayId = TODAY, cleared = 2 })
	equal(last(same).cleared, 2, "same day on load: rungs")
	local stale = join("yesterday", 60, { dayId = TODAY - 1, cleared = 3 })
	equal(last(stale).cleared, 0, "yesterday's save on load: rungs")
	equal(#fights, 0, "a fight ran before any attempt")

	-- Locked under the unlock stage: no fight, no pay.
	local novice = join("novice", Rush.UNLOCK_STAGE - 1, nil)
	send(novice, Remotes.Actions.Attempt, { highestStage = Rush.UNLOCK_STAGE, manhwaClearedThrough = 42 })
	equal(#fights, 0, "a locked player fought")
	local _, lockedNotice = last(novice)
	check(lockedNotice and lockedNotice.ok == false, "a locked attempt has no refusal notice")
	equal(lockedNotice.message, Rush.UNLOCK_HINT, "locked attempts explain both unlock paths")
	equal(totalGranted(), 0, "a locked attempt paid")

	-- Unknown actions and non-strings are ignored.
	for _, odd in { "win", "", 5, {}, true } do
		send(hero, odd)
	end
	equal(#fights, 0, "an unknown action fought")

	-- A loss pays nothing and keeps the rung; whatever else the client sends is not read.
	nextOutcome = "defeat"
	send(hero, Remotes.Actions.Attempt, 3, { rung = 3, stage = 125 })
	equal(#fights, 1, "the first attempt did not fight")
	do
		local expected = Rush.getRung(TODAY, 1, 60)
		local fight = fights[1]
		equal(fight.player, hero, "the fight is the caller's")
		equal(fight.stage, expected.stage, "rung 1: stage fought")
		equal(#fight.enemies, #expected.templates, "rung 1: squad size")
		local power = 0
		for slot, unit in fight.enemies do
			equal(unit.side, "enemy", "enemy side")
			equal(unit.isBoss, slot == 1, `slot {slot}: isBoss`)
			power += Battle.unitPower(unit)
		end
		equal(power, expected.power, "rung 1: power sent to the arena")
	end
	equal(last(hero).cleared, 0, "a loss advanced the rush")
	equal(totalGranted(), 0, "a loss paid")
	for _, outcome in { "timeout" } do
		clock += COOLDOWN
		nextOutcome = outcome
		send(hero, Remotes.Actions.Attempt)
		equal(last(hero).cleared, 0, `a {outcome} advanced the rush`)
		equal(totalGranted(), 0, `a {outcome} paid`)
	end

	-- The cooldown is the server's.
	nextOutcome = "victory"
	do
		local fought = #fights
		send(hero, Remotes.Actions.Attempt)
		equal(#fights, fought, "an attempt inside the cooldown fought")
		clock += COOLDOWN - 1
		send(hero, Remotes.Actions.Attempt)
		equal(#fights, fought, "an attempt one second early fought")
		clock += 1
	end

	-- Wins: each rung once, in order, paying exactly its reward.
	local expectedTotal = { coins = 0, gems = 0, edicts = 0, spiritIron = 0 }
	for rung = 1, RUNGS do
		local expected = Rush.getRung(TODAY, rung, 60)
		local fought = #fights
		send(hero, Remotes.Actions.Attempt, 1)
		equal(#fights, fought + 1, `rung {rung}: fights`)
		equal(fights[#fights].stage, expected.stage, `rung {rung}: stage fought`)
		local state, notice = last(hero)
		equal(state.cleared, rung, `rung {rung}: cleared`)
		equal(state.fighting, false, `rung {rung}: still fighting`)
		equal(state.cooldownEndsAt, clock + COOLDOWN, `rung {rung}: cooldown`)
		check(notice and notice.ok == true, `rung {rung}: no win notice`)
		for currency, amount in expected.reward do
			expectedTotal[currency] += if currency == "spiritIron" then 0 else amount
		end
		for currency, amount in expectedTotal do
			equal(granted[currency], amount, `after rung {rung}: {currency} granted`)
		end
		equal(saved(hero).cleared, rung, `rung {rung}: saved`)
		clock += COOLDOWN
	end
	check(
		expectedTotal.edicts >= 1 and expectedTotal.gems > 0 and expectedTotal.coins > 0,
		"a full rush pays too little"
	)

	-- Done for the day.
	do
		local fought, paid = #fights, totalGranted()
		send(hero, Remotes.Actions.Attempt)
		equal(#fights, fought, "an attempt after the last rung fought")
		equal(totalGranted(), paid, "an attempt after the last rung paid")
		local _, notice = last(hero)
		check(notice and notice.ok == false, "no refusal after the last rung")
	end

	-- The next day: the rush is open again, lazily, with that day's bosses.
	clock = Rush.getResetTime(NOW) + 5
	do
		send(hero, Remotes.Actions.Refresh)
		local state = last(hero)
		equal(state.dayId, TODAY + 1, "next day: day")
		equal(state.cleared, 0, "next day: rungs")
		local fought = #fights
		send(hero, Remotes.Actions.Attempt)
		equal(#fights, fought + 1, "next day: no fight")
		equal(fights[#fights].stage, Rush.rungStage(TODAY + 1, 1, 60), "next day: stage fought")
		equal(last(hero).cleared, 1, "next day: rung 1")
	end

	-- The boss follows the server's attribute, read at the attempt.
	do
		clock += COOLDOWN
		hero.highest = 90
		send(hero, Remotes.Actions.Attempt)
		equal(fights[#fights].stage, Rush.rungStage(TODAY + 1, 2, 90), "after progress: stage fought")
		equal(last(hero).highestStage, 90, "after progress: snapshot")
	end

	-- A second request while a fight runs is ignored, and the snapshot says so.
	do
		clock += COOLDOWN
		local fought, paid = #fights, totalGranted()
		local seenFighting = false
		duringFight = function()
			duringFight = nil
			seenFighting = last(hero).fighting == true
			send(hero, Remotes.Actions.Attempt)
		end
		send(hero, Remotes.Actions.Attempt)
		equal(#fights, fought + 1, "a second attempt ran during a fight")
		check(seenFighting, "the snapshot during a fight does not say fighting")
		equal(last(hero).cleared, RUNGS, "the fight during which a second attempt came")
		check(totalGranted() > paid, "the fight during which a second attempt came did not pay")
	end

	-- The day turns during a fight: the win is dropped and nothing is paid.
	do
		local late = join("late", 60, { dayId = TODAY + 1, cleared = 1 })
		local paid = totalGranted()
		duringFight = function()
			duringFight = nil
			clock = Rush.getResetTime(clock) + 1
		end
		send(late, Remotes.Actions.Attempt)
		local state, notice = last(late)
		equal(state.cleared, 0, "a win across midnight: rungs")
		equal(state.dayId, TODAY + 2, "a win across midnight: day")
		check(notice and notice.ok == false, "a win across midnight: notice")
		equal(totalGranted(), paid, "a win across midnight paid")
	end

	-- The arena cannot run the fight: the attempt is not spent.
	do
		local waiting = join("waiting", 60, nil)
		nextOutcome = nil
		send(waiting, Remotes.Actions.Attempt)
		local state, notice = last(waiting)
		equal(state.cleared, 0, "an unfought attempt advanced")
		equal(state.cooldownEndsAt, 0, "an unfought attempt spent the cooldown")
		check(notice and notice.ok == false, "an unfought attempt has no notice")
		nextOutcome = "victory"
		send(waiting, Remotes.Actions.Attempt)
		equal(last(waiting).cleared, 1, "the attempt after an unfought one")
	end

	-- Leaving releases the save section and clears the state.
	do
		local count = #released
		Players.PlayerRemoving.fire(hero)
		equal(hero.onProgressChanged, nil, "leaving disconnects the Manhwa progress listener")
		equal(#released, count + 1, "leaving did not release the save section")
		equal(released[#released], "bossRush", "released section")
		local profile = Schema.createDefault()
		profile.bossRush = "untouched"
		sectionWriters.bossRush(hero, profile)
		equal(profile.bossRush, "untouched", "the writer wrote for a player who left")
		local fought = #fights
		send(hero, Remotes.Actions.Attempt)
		equal(#fights, fought, "a player who left can still fight")
	end

	do
		local towerProgress = TowerCampaign.createDefault()
		for index = 1, Rush.MANHWA_UNLOCK_STAGE do
			towerProgress.clearedStages[TowerCampaign.Stages[index].id] = true
		end
		local entry = join("Manhwa entry", 0, nil, towerProgress)
		local mixed = join("cross-campaign", 27, nil, towerProgress)
		local oldEntry = join("legacy entry", Rush.UNLOCK_STAGE, nil)
		equal(last(entry).highestStage, Rush.UNLOCK_STAGE, "migrated Manhwa-only clear enters the existing rotation")
		equal(last(mixed).highestStage, 27, "mixed progress preserves advanced legacy rotation")
		equal(last(oldEntry).highestStage, Rush.UNLOCK_STAGE, "legacy Stage 10 still unlocks without Manhwa")
		equal(entry.highest, 0, "Boss Rush leaves the real legacy progress alone")

		towerProgress.clearedStages[TowerCampaign.Stages[2].id] = nil
		local sparse = join("non-contiguous", 9, nil, towerProgress)
		equal(last(sparse).highestStage, 9, "isolated Lookism boss clear does not bypass missing Normal acts")
		local beforeFight, beforePay = #fights, totalGranted()
		send(sparse, Remotes.Actions.Attempt)
		equal(#fights, beforeFight, "non-contiguous save cannot run a fight")
		equal(totalGranted(), beforePay, "non-contiguous save cannot earn entry rewards")

		sparse.clearedThrough = Rush.MANHWA_UNLOCK_STAGE
		sparse.onProgressChanged()
		equal(last(sparse).highestStage, Rush.UNLOCK_STAGE, "live Manhwa milestone refreshes the board")

		local today = Rush.getDayId(clock)
		local expected = Rush.getRung(today, 1, Rush.UNLOCK_STAGE)
		nextOutcome = "interrupted"
		send(entry, Remotes.Actions.Attempt)
		equal(fights[#fights].stage, expected.stage, "Manhwa-only attempt runs the existing entry encounter")
		equal(last(entry).cleared, 0, "interrupted Manhwa entry keeps the rung")
		equal(totalGranted(), beforePay, "interrupted Manhwa entry grants nothing")
		clock += COOLDOWN
		nextOutcome = "victory"
		local oldCoins, oldGems, oldEdicts, oldIron = granted.coins, granted.gems, granted.edicts, granted.spiritIron
		send(entry, Remotes.Actions.Attempt)
		equal(last(entry).cleared, 1, "Manhwa entry clears the same rung on retry")
		local reward = load(ReplicatedStorage.Shared.FestivalConfig).scale(clock, "rush", expected.reward)
		equal(granted.coins - oldCoins, reward.coins, "entry still pays the legacy rung Coins")
		equal(granted.gems - oldGems, reward.gems, "entry still pays the legacy rung Gems")
		equal(granted.edicts - oldEdicts, reward.edicts, "entry still pays the legacy rung Edicts")
		equal(granted.spiritIron - oldIron, 0, "entry never pays the retired gear material")
		local snapshotFields = 0
		local entrySnapshot = last(entry)
		for _ in entrySnapshot do
			snapshotFields += 1
		end
		equal(snapshotFields, 6, "Manhwa entry uses the existing wire shape")
	end
end

-- The panel -------------------------------------------------------------------------------------------------
do
	local panel = fs.readFile("src/StarterPlayer/StarterPlayerScripts/BossRushUI.client.luau")
	check(string.find(panel, "ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets", 1, true) ~= nil, "panel: safe insets")
	check(string.find(panel, "actionRemote:FireServer(Actions.Attempt)", 1, true) ~= nil, "panel: attempt payload")
	check(string.find(panel, "actionRemote:FireServer(Actions.Refresh)", 1, true) ~= nil, "panel: refresh payload")
	local _, fires = string.gsub(panel, "FireServer%(", "")
	local _, named = string.gsub(panel, "actionRemote:FireServer%(Actions%.%a+%)", "")
	equal(fires, named, "panel: a FireServer call sends more than an action name")
	check(
		string.find(panel, "BossRushConfig.getRung(s.dayId, index, s.highestStage)", 1, true) ~= nil,
		"panel: rungs are not read from the server's snapshot"
	)
	local tower = fs.readFile("src/StarterPlayer/StarterPlayerScripts/TowerUI.client.luau")
	check(string.find(tower, 'PanelRouter.opener(rushButton, "BossRush")', 1, true) ~= nil, "no Boss Rush opener")
	equal(Remotes.PANEL_NAME, "BossRush", "panel name")
end

if #failures > 0 then
	for index, failure in failures do
		if index > 40 then
			break
		end
		print("FAIL " .. failure)
	end
	print(`bossrush: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`bossrush: {RUNGS} bosses a day from the last {Rush.WINDOW} cleared stages, {checks} checks`)
print("bossrush: OK")
