--!strict

-- 日程 Today verifier (`lune run tools/verify/agenda.luau`).
--
-- Loads the real AgendaConfig with the real mode configs and checks the list it builds:
--   * the rows, their order and the panels they open (each one a panel some script registers);
--   * every row waits until its snapshot arrives, and locks below the mode's unlock stage;
--   * counts and alerts follow the snapshots: claims, fights left, done; Boss Rush never alerts;
--   * junk in a snapshot never yields a negative, fractional or oversized count;
--   * the board and the Tower button are wired to it and the board never claims or fights itself.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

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
local nextOutcome: any = "defeat"
local nextDamage: any = 0
local duringFight: (() -> ())? = nil
do
	local arena = child("Folder", "ArenaBattleBridge", ServerStorage)
	local run = child("BindableFunction", "RunStoryline", arena)
	run.OnInvoke = function(player: any, stage: any, name: any, enemies: any): (any, number, any)
		table.insert(fights, { player = player, stage = stage, name = name, enemies = enemies })
		if duringFight then
			duringFight()
		end
		return nextOutcome, 7, nextDamage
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

-- Stand-ins for the server modules the Raid script calls into; everything else is the real source.
local reports: { { player: any, board: string, score: number } } = {}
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
	["src/ServerScriptService/Leaderboards/LeaderboardScores.luau"] = {
		report = function(player: any, boardId: string, score: number)
			table.insert(reports, { player = player, board = boardId, score = score })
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

local Agenda = load(ReplicatedStorage.Shared.AgendaConfig)
local Feat = load(ReplicatedStorage.Shared.FeatConfig)
local Bounty = load(ReplicatedStorage.BountyConfig)
local Rush = load(ReplicatedStorage.Shared.BossRushConfig)
local Realm = load(ReplicatedStorage.Shared.RealmConfig)
local Trials = load(ReplicatedStorage.Shared.SectTrialConfig)
local Alliance = load(ReplicatedStorage.Shared.AllianceConfig)
local Duel = load(ReplicatedStorage.Shared.DuelConfig)
local Raid = load(ReplicatedStorage.Shared.RaidConfig)

local function byId(items: any): { [string]: any }
	local map = {}
	for _, entry in items do
		map[entry.id] = entry
	end
	return map
end

local function featSnapshot(): any
	return {
		best = {},
		claimed = {},
		week = { progress = {}, claimed = {} },
		weekLeft = 100,
		season = { points = 0, claimed = 0, today = 0 },
		seasonLeft = 100,
	}
end

local function bountySnapshot(): any
	return { dayKey = "d", resetsAt = 0, progress = {}, claimed = {}, chests = {} }
end

-- Rows and panels.
do
	local items = Agenda.build({})
	local order = {}
	for _, entry in items do
		table.insert(order, entry.id)
		equal(entry.text, Agenda.WAITING, `{entry.id} text before any snapshot`)
		equal(entry.count, 0, `{entry.id} count before any snapshot`)
		equal(entry.alert, false, `{entry.id} alert before any snapshot`)
		equal(entry.locked, false, `{entry.id} lock before any snapshot`)
		check(type(entry.name) == "string" and #entry.name > 0 and #entry.name <= 16, `{entry.id} name`)
	end
	equal(
		table.concat(order, ","),
		"story,bounty,deal,tower,rush,realm,trials,duel,raid,alliance,week,season,feat",
		"the rows"
	)
	equal(Agenda.ROW_COUNT, #items, "ROW_COUNT")

	-- What a first clear opens: only the stages that open something, each mode named once.
	local Story = load(ReplicatedStorage.Shared.StorylineConfig)
	local named: { [string]: number } = {}
	for stage = 0, 130 do
		local line = Agenda.unlockNotice(stage)
		local opens = stage == Rush.UNLOCK_STAGE
			or stage == Duel.UNLOCK_STAGE
			or stage == Raid.UNLOCK_STAGE
			or stage == Realm.UNLOCK_STAGE
			or stage == Alliance.UNLOCK_STAGE
			or stage == Trials.UNLOCK_STAGE
			or stage == Story.HARD_UNLOCK_STAGE
		equal(line ~= nil, opens, `unlockNotice at stage {stage}`)
		if line then
			check(#line <= 80, `unlockNotice at stage {stage} is {#line} characters`)
			for _, mode in { "Boss Rush", "Duels", "Demon Raid", "Secret Realm", "Alliance", "Hard mode" } do
				if string.find(line, mode, 1, true) then
					named[mode] = (named[mode] or 0) + 1
				end
			end
		end
	end
	for _, mode in { "Boss Rush", "Duels", "Demon Raid", "Secret Realm", "Alliance", "Hard mode" } do
		equal(named[mode], 1, `{mode} named by unlockNotice`)
	end
	equal(
		Agenda.unlockNotice(10),
		"Now open: Boss Rush and Duels on the Tower board; Hard mode here.",
		"unlockNotice at stage 10"
	)
	equal(Agenda.unlockNotice(20), "Now open: Demon Raid and Alliance on the Tower board.", "unlockNotice at stage 20")
	equal(
		Agenda.unlockNotice(Realm.UNLOCK_STAGE),
		"Now open: Secret Realm on the Tower board.",
		"unlockNotice at the realm's stage"
	)
	equal(Agenda.alerts(items), 0, "alerts before any snapshot")
	local scripts = ""
	for _, name in fs.readDir("src/StarterPlayer/StarterPlayerScripts") do
		scripts ..= fs.readFile("src/StarterPlayer/StarterPlayerScripts/" .. name)
	end
	local remotes = ""
	for _, name in
		{
			"BossRushRemotes",
			"DuelRemotes",
			"FeatRemotes",
			"RaidRemotes",
			"RealmRemotes",
			"SectTrialRemotes",
			"AllianceRemotes",
			"StorylineRemotes",
		}
	do
		remotes ..= fs.readFile(`src/ReplicatedStorage/Shared/{name}.luau`)
	end
	for _, entry in items do
		check(
			string.find(scripts, `PANEL_NAME = "{entry.panel}"`, 1, true) ~= nil
				or string.find(remotes, `PANEL_NAME = "{entry.panel}"`, 1, true) ~= nil
				or string.find(scripts, `PanelRouter.register("{entry.panel}",`, 1, true) ~= nil,
			`{entry.id} opens {entry.panel}, which no panel is named`
		)
	end
end

-- Storyline: the next stage, then the next Hard stage; never an alert.
do
	local Storyline = load(ReplicatedStorage.Shared.StorylineConfig)
	local total = Storyline.STAGE_COUNT
	local function row(state: any): any
		return byId(Agenda.build(state)).story
	end
	equal(row({}).text, Agenda.WAITING, "story before the stage is known")
	for _, highest in { 0, 1, 9, total - 1 } do
		local entry = row({ story = { highestStage = highest } })
		local boss = Storyline.getStage(highest + 1).boss.name
		equal(entry.text, `Next: stage {highest + 1} of {total} · {boss}`, `story row at {highest}`)
		equal(entry.count, 1, `story count at {highest}`)
		equal(entry.alert, false, `story alert at {highest}`)
		equal(entry.locked, false, `story lock at {highest}`)
	end
	for index = 1, total do
		local entry = row({ story = { highestStage = index - 1 } })
		check(#entry.text <= 60, `story row for stage {index} is too long: {entry.text}`)
	end
	equal(row({ story = { highestStage = total } }).text, "Every stage cleared", "story done, feats not in")
	local feat = featSnapshot()
	feat.best.hard = 4
	local hard = row({ story = { highestStage = total }, feat = feat })
	equal(hard.text, `Every stage cleared · Hard: stage 5 of {total}`, "story row in Hard")
	equal(hard.count, 1, "story count in Hard")
	equal(hard.alert, false, "story alert in Hard")
	feat.best.hard = total
	local done = row({ story = { highestStage = total + 5 }, feat = feat })
	equal(done.text, "Every stage cleared, Hard too", "story row when all is done")
	equal(done.count, 0, "story count when all is done")
	for _, junk in { -1, 0 / 0, "x", 1e9 } do
		local entry = row({ story = { highestStage = junk }, feat = featSnapshot() })
		check(type(entry.text) == "string" and entry.alert == false, "story row with junk")
	end
end

-- Daily Deal and Tower.
do
	local Economy = load(ReplicatedStorage.Shared.Economy)
	local Tower = load(ReplicatedStorage.Shared.TowerConfig)
	local DAY = 20000
	local offer = Economy.dailyDeal(DAY)
	equal(byId(Agenda.build({ shop = { shopDealDay = 0 } })).deal.text, Agenda.WAITING, "deal row without a day")
	equal(byId(Agenda.build({ day = DAY })).deal.text, Agenda.WAITING, "deal row without the shop")
	local open = byId(Agenda.build({ day = DAY, shop = { shopDealDay = DAY - 1 } })).deal
	equal(open.count, 1, "deal open count")
	equal(open.alert, false, "the deal never alerts (it costs Gems)")
	equal(open.panel, "Shop", "the deal opens the shop")
	check(string.find(open.text, offer.name, 1, true) ~= nil, "deal row names today's item")
	check(string.find(open.text, `{Economy.dealCost(offer)} Gems`, 1, true) ~= nil, "deal row shows the deal price")
	check(string.find(open.text, tostring(offer.gemCost), 1, true) ~= nil, "deal row shows the list price")
	local bought = byId(Agenda.build({ day = DAY, shop = { shopDealDay = DAY } })).deal
	check(bought.count == 0 and bought.text == "Bought today", "deal row once bought")
	for _, junk in { -5, 0 / 0, "3", true, math.huge } :: { any } do
		local row = byId(Agenda.build({ day = DAY, shop = { shopDealDay = junk } })).deal
		check(row.count == 0 or row.count == 1, `deal count from {tostring(junk)}`)
		check(
			byId(Agenda.build({ day = junk, shop = { shopDealDay = 0 } })).deal.alert == false,
			"deal with a junk day"
		)
	end

	local function towerRow(snapshot: any): any
		return byId(Agenda.build({ tower = snapshot })).tower
	end
	local fresh = towerRow({ highestFloorThisWeek = 0 })
	check(fresh.count == 0 and not fresh.alert and fresh.text == "Not climbed this week", "tower row before a climb")
	equal(towerRow({ highestFloorThisWeek = 12, nextFloor = 13 }).text, "Floor 12 this week", "tower row mid-climb")
	local sweep = towerRow({ highestFloorThisWeek = 0, nextFloor = 1, sweepFloor = 25 })
	check(sweep.count == 1 and sweep.alert, "a ready Swift Ascent alerts")
	equal(sweep.text, "Swift Ascent to Floor 25 is ready", "sweep text")
	equal(towerRow({ highestFloorThisWeek = 30, sweepFloor = 25 }).alert, false, "a sweep below the floor reached")
	equal(towerRow({ highestFloorThisWeek = Tower.FLOOR_COUNT }).text, "Summit reached this week", "tower summit")
	for _, junk in { -5, 0 / 0, "3", true, math.huge, 1e300 } :: { any } do
		local row = towerRow({ highestFloorThisWeek = junk, sweepFloor = junk })
		check(row.count == 0 or row.count == 1, `tower count from {tostring(junk)}`)
		check(type(row.text) == "string" and #row.text > 0, `tower text from {tostring(junk)}`)
	end
	equal(
		Agenda.alerts(Agenda.build({ tower = { highestFloorThisWeek = 0, sweepFloor = 9 } })),
		1,
		"sweep alert is counted"
	)
end

-- Bounties.
do
	local snapshot = bountySnapshot()
	local row = byId(Agenda.build({ bounty = snapshot })).bounty
	equal(row.count, 0, "bounty count with nothing done")
	equal(row.alert, false, "bounty alert with nothing done")
	equal(row.text, `0 of {#Bounty.Bounties} claimed today`, "bounty text with nothing done")
	local first = Bounty.Bounties[1]
	snapshot.progress[first.id] = first.target
	row = byId(Agenda.build({ bounty = snapshot })).bounty
	equal(row.count, 1, "bounty count with one ready")
	equal(row.alert, true, "bounty alert with one ready")
	equal(row.text, "1 reward to claim", "bounty text with one ready")
	for _, bounty in Bounty.Bounties do
		snapshot.progress[bounty.id] = bounty.target
		snapshot.claimed[bounty.id] = true
	end
	row = byId(Agenda.build({ bounty = snapshot })).bounty
	local chests = 0
	for _, chest in Bounty.Chests do
		if chest.required <= #Bounty.Bounties then
			chests += 1
		end
	end
	equal(row.count, chests, "bounty count with every chest ready")
	equal(row.text, `{chests} rewards to claim`, "bounty text with chests ready")
	for _, chest in Bounty.Chests do
		snapshot.chests[chest.id] = true
	end
	row = byId(Agenda.build({ bounty = snapshot })).bounty
	equal(row.count, 0, "bounty count with all claimed")
	equal(row.alert, false, "bounty alert with all claimed")
	equal(row.text, `{#Bounty.Bounties} of {#Bounty.Bounties} claimed today`, "bounty text with all claimed")
end

-- Alliance: locks, asks a player without one to join, counts points, alerts only for a milestone to claim.
do
	local function row(id: number, points: number, claimed: number, claimable: number, highest: number?): any
		return byId(Agenda.build({
			alliance = {
				highestStage = highest or 60,
				id = id,
				points = points,
				claimed = claimed,
				claimable = claimable,
			},
		})).alliance
	end
	local locked = row(0, 0, 0, 0, Alliance.UNLOCK_STAGE - 1)
	equal(locked.locked, true, "alliance lock below the unlock stage")
	equal(locked.text, `Clear story stage {Alliance.UNLOCK_STAGE}`, "alliance lock text")
	equal(locked.panel, "Alliance", "alliance panel")
	local alone = row(0, 0, 0, 0)
	equal(alone.locked, false, "alliance lock at the unlock stage")
	equal(alone.alert, false, "alliance alert without an alliance")
	equal(alone.text, "Join or found an alliance", "alliance text without an alliance")
	local first = Alliance.Milestones[1]
	local working = row(3, 12, 0, 0)
	equal(working.alert, false, "alliance alert with nothing to claim")
	equal(working.text, `12 of {first.points} points this week`, "alliance text with nothing to claim")
	local ready = row(3, first.points, 0, 1)
	equal(ready.alert, true, "alliance alert with a milestone to claim")
	equal(ready.count, 1, "alliance count with a milestone to claim")
	equal(ready.text, "1 milestone to claim", "alliance text with a milestone to claim")
	equal(row(3, 9999, 1, 2).text, "2 milestones to claim", "alliance text with two milestones to claim")
	local done = row(3, 9999, #Alliance.Milestones, 0)
	equal(done.alert, false, "alliance alert with every milestone claimed")
	equal(done.text, "Every milestone claimed this week", "alliance text with every milestone claimed")
	equal(row(3, 0 / 0, -4, 0 / 0).alert, false, "alliance alert with junk")
end

-- Sect Trials: locks, counts the wins left today, never alerts.
do
	local function row(cleared: any, wins: any, highest: number?): any
		return byId(Agenda.build({
			trials = { cleared = cleared, dayId = 1, wins = wins, highestStage = highest or 60 },
		})).trials
	end
	local TOP, DAILY, COUNT = Trials.FLOOR_COUNT, Trials.DAILY_WINS, #Trials.Trials
	local locked = row({}, {}, Trials.UNLOCK_STAGE - 1)
	equal(locked.locked, true, "trials lock below the unlock stage")
	equal(locked.text, `Clear story stage {Trials.UNLOCK_STAGE}`, "trials lock text")
	equal(locked.panel, "SectTrials", "trials panel")
	local fresh = row({}, {})
	equal(fresh.locked, false, "trials lock at the unlock stage")
	equal(fresh.count, COUNT * DAILY, "trials count on a fresh day")
	equal(fresh.text, `{COUNT * DAILY} wins left today`, "trials text on a fresh day")
	equal(fresh.alert, false, "trials never alert")
	local one = row({}, { MountHua = DAILY, Wudang = DAILY, Tang = DAILY, Blood = DAILY - 1 })
	equal(one.count, 1, "trials count with one win left")
	equal(one.text, "1 win left today", "trials text with one win left")
	local spent = row({ Tang = 3 }, { MountHua = DAILY, Wudang = DAILY, Tang = DAILY + 5, Blood = DAILY })
	equal(spent.count, 0, "trials count when spent")
	equal(spent.text, "Done for today", "trials text when spent")
	-- A conquered trial has no wins to offer; one floor from the top offers one.
	local near = row({ MountHua = TOP, Wudang = TOP + 9, Tang = TOP, Blood = TOP - 1 }, {})
	equal(near.count, 1, "trials count one floor from the last top")
	local done = row({ MountHua = TOP, Wudang = TOP, Tang = TOP, Blood = TOP }, {})
	equal(done.count, 0, "trials count when all are conquered")
	equal(done.text, "All trials conquered", "trials text when all are conquered")
	equal(row(nil, nil).count, COUNT * DAILY, "trials with no tables")
	equal(row({ Tang = "x" }, { Tang = -4 }).count, COUNT * DAILY, "trials with junk values")
	-- The row agrees with the rules the server uses.
	local save = Trials.defaultSave()
	save.cleared.Tang, save.wins.Tang, save.wins.Blood = TOP - 2, 1, DAILY
	local expected = 0
	for _, trial in Trials.Trials do
		if Trials.nextFloor(save, trial.id) then
			expected += math.min(Trials.winsLeft(save, trial.id), TOP - save.cleared[trial.id])
		end
	end
	equal(row(save.cleared, save.wins).count, expected, "trials count against SectTrialConfig")
end

-- Secret Realm: locks, counts floors, alerts only for a relic to pick.
do
	local function row(cleared: number, relics: { string }, highest: number?): any
		return byId(Agenda.build({
			realm = { periodId = 1, cleared = cleared, relics = relics, highestStage = highest or 60 },
		})).realm
	end
	local locked = row(0, {}, Realm.UNLOCK_STAGE - 1)
	equal(locked.locked, true, "realm lock below the unlock stage")
	equal(locked.text, `Clear story stage {Realm.UNLOCK_STAGE}`, "realm lock text")
	equal(locked.panel, "Realm", "realm panel")
	local held: { string } = {}
	for cleared = 0, Realm.FLOOR_COUNT do
		local settled = row(cleared, held)
		equal(settled.locked, false, `realm lock at {cleared}`)
		equal(settled.count, Realm.FLOOR_COUNT - cleared, `realm count at {cleared}`)
		equal(settled.alert, false, `realm alert at {cleared} with every relic picked`)
		equal(
			settled.text,
			if cleared == Realm.FLOOR_COUNT
				then "Conquered this run"
				else `{cleared} of {Realm.FLOOR_COUNT} floors cleared`,
			`realm text at {cleared}`
		)
		if cleared < Realm.FLOOR_COUNT - 1 then
			local owed = row(cleared + 1, held)
			equal(owed.alert, true, `realm alert with a relic owed after floor {cleared + 1}`)
			equal(owed.text, "A relic to pick", `realm text with a relic owed after floor {cleared + 1}`)
			held = table.clone(held)
			table.insert(held, "nineSuns")
		end
	end
	equal(row(99, held).count, 0, "realm count past the last floor")
	equal(row(3, nil :: any).alert, true, "realm with no relic list")
end

-- Boss Rush: locks, counts down, never alerts.
do
	local locked = byId(Agenda.build({ rush = { cleared = 0, highestStage = Rush.UNLOCK_STAGE - 1 } })).rush
	equal(locked.locked, true, "rush lock below the unlock stage")
	equal(locked.text, Rush.UNLOCK_HINT, "rush lock explains both paths")
	equal(locked.count, 0, "rush count while locked")
	for cleared = 0, Rush.RUNG_COUNT do
		local row = byId(Agenda.build({ rush = { cleared = cleared, highestStage = Rush.UNLOCK_STAGE } })).rush
		equal(row.locked, false, "rush lock at the unlock stage")
		equal(row.count, Rush.RUNG_COUNT - cleared, `rush count at {cleared}`)
		equal(row.alert, false, `rush alert at {cleared}`)
	end
	local one = byId(Agenda.build({ rush = { cleared = Rush.RUNG_COUNT - 1, highestStage = 50 } })).rush
	equal(one.text, "1 boss left today", "rush text with one left")
	local done = byId(Agenda.build({ rush = { cleared = Rush.RUNG_COUNT, highestStage = 50 } })).rush
	equal(done.text, "Done for today", "rush text when done")
end

-- Duels and the Demon Raid: lock, alert while fights are left.
do
	local locked = byId(Agenda.build({ duel = { unlocked = false, attemptsLeft = 5 } })).duel
	equal(locked.locked, true, "duel lock")
	equal(locked.alert, false, "duel alert while locked")
	equal(locked.text, `Clear story stage {Duel.UNLOCK_STAGE}`, "duel lock text")
	for left = 0, Duel.DAILY_ATTEMPTS do
		local row = byId(Agenda.build({ duel = { unlocked = true, attemptsLeft = left } })).duel
		equal(row.count, left, `duel count at {left}`)
		equal(row.alert, left > 0, `duel alert at {left}`)
	end
	equal(
		byId(Agenda.build({ duel = { unlocked = true, attemptsLeft = 1 } })).duel.text,
		"1 duel left today",
		"duel text"
	)
	equal(byId(Agenda.build({ duel = { unlocked = true, attemptsLeft = 0 } })).duel.text, "Done for today", "duel done")
	-- 守擂 Held challenges waiting to be claimed light the row, even with no duels left.
	local held = byId(Agenda.build({ duel = { unlocked = true, attemptsLeft = 0, holds = 2 } })).duel
	equal(held.alert, true, "duel alert with holds to claim")
	equal(held.text, `Done for today · held reward {2 * Duel.HOLD_GEMS} Gems`, "duel text with holds")
	local demon = byId(Agenda.build({ duel = { unlocked = true, attemptsLeft = 0, demonReady = true } })).duel
	equal(demon.alert, true, "duel alert with the Inner Demon waiting")
	equal(demon.text, `Done for today · {Duel.DEMON_NAME} waits`, "duel text with the Inner Demon")
	equal(
		byId(Agenda.build({ duel = { unlocked = false, attemptsLeft = 0, demonReady = true } })).duel.alert,
		false,
		"locked duel alert with the Inner Demon"
	)
	local many = byId(Agenda.build({ duel = { unlocked = true, attemptsLeft = 0, holds = 1e9 } })).duel
	equal(many.text, `Done for today · held reward {Duel.HOLD_DAILY * Duel.HOLD_GEMS} Gems`, "duel holds ceiling")
	for _, junk in { -1, 0 / 0, "2", {} } do
		equal(
			byId(Agenda.build({ duel = { unlocked = true, attemptsLeft = 0, holds = junk } })).duel.alert,
			false,
			"duel alert with junk holds"
		)
	end
	equal(
		byId(Agenda.build({ duel = { unlocked = false, attemptsLeft = 0, holds = 2 } })).duel.alert,
		false,
		"locked duel alert with holds"
	)

	local raidLocked = byId(Agenda.build({ raid = { used = 0, highestStage = Raid.UNLOCK_STAGE - 1 } })).raid
	equal(raidLocked.locked, true, "raid lock")
	equal(raidLocked.alert, false, "raid alert while locked")
	equal(raidLocked.text, Raid.UNLOCK_HINT, "raid lock explains both paths")
	local manhwaRaid = byId(Agenda.build({
		raid = { used = 0, highestStage = Raid.rotationHighest(0, Raid.MANHWA_UNLOCK_STAGE) },
	})).raid
	equal(manhwaRaid.locked, false, "Manhwa entrants see the same available Raid row")
	equal(manhwaRaid.count, Raid.ATTEMPTS_PER_DAY, "Manhwa entrants see the existing daily attempts")
	for used = 0, Raid.ATTEMPTS_PER_DAY do
		local row = byId(Agenda.build({ raid = { used = used, highestStage = Raid.UNLOCK_STAGE } })).raid
		equal(row.count, Raid.ATTEMPTS_PER_DAY - used, `raid count at {used}`)
		equal(row.alert, used < Raid.ATTEMPTS_PER_DAY, `raid alert at {used}`)
	end
	equal(
		byId(Agenda.build({ raid = { used = 0, highestStage = 99 } })).raid.text,
		`{Raid.ATTEMPTS_PER_DAY} raids left today`,
		"raid text"
	)
end

-- Festival: the running festival marks its own mode's row and nothing else.
do
	local Festival = load(ReplicatedStorage.Shared.FestivalConfig)
	local Tower = load(ReplicatedStorage.Shared.TowerConfig)
	local T0 = 1_800_000_000
	local weekday = Tower.getResetTime(T0) + 3600
	local weekend = Festival.startTime(weekday) + 3600
	local full = {
		tower = { highestFloorThisWeek = 3 },
		rush = { cleared = 0, highestStage = 99 },
		duel = { unlocked = true, attemptsLeft = 2 },
		raid = { used = 0, highestStage = 99 },
	}
	local function marked(state: any): string
		local ids = {}
		for _, entry in Agenda.build(state) do
			if string.sub(entry.text, -#Agenda.FESTIVAL_MARK) == Agenda.FESTIVAL_MARK then
				table.insert(ids, entry.id)
			end
		end
		return table.concat(ids, ",")
	end
	local function with(now: any): any
		local state = table.clone(full)
		state.now = now
		return state
	end
	equal(marked(full), "", "no clock, no mark")
	equal(marked(with(weekday)), "", "a weekday marks nothing")
	equal(marked(with(weekend)), Festival.active(weekend).mode, "the weekend festival marks its mode")
	for _, junk in { "x", true, 0 / 0, math.huge, {} } :: { any } do
		equal(marked(with(junk)), "", `clock {tostring(junk)} marks nothing`)
	end
	for _, festival in Festival.Festivals do
		Festival.setLive({ id = festival.id, startsAt = weekday - 10, endsAt = weekday + 10 })
		equal(marked(with(weekday)), festival.mode, `live {festival.id} marks its row`)
		equal(marked(with(weekday + 10)), "", `live {festival.id} ends`)
		-- A row still waiting for its snapshot, or locked, is left as it is.
		equal(marked({ now = weekday }), "", `live {festival.id} leaves waiting rows`)
		equal(
			marked({
				now = weekday,
				tower = full.tower,
				rush = { cleared = 0, highestStage = 0 },
				duel = { unlocked = false, attemptsLeft = 0 },
			}),
			if festival.mode == "tower" then "tower" else "",
			`live {festival.id} leaves locked rows`
		)
	end
	Festival.setLive(nil)
	local plain = byId(Agenda.build(with(weekday)))
	local live = byId(Agenda.build(with(weekend)))
	for id, entry in plain do
		equal(live[id].count, entry.count, `{id} count under a festival`)
		equal(live[id].alert, entry.alert, `{id} alert under a festival`)
	end
	local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/AgendaUI.client.luau")
	check(
		string.find(ui, "local now = Workspace:GetServerTimeNow()", 1, true) ~= nil,
		"the board passes the server clock"
	)
end

-- Feats: the three rows agree with FeatConfig.pending.
do
	local snapshot = featSnapshot()
	local rows = byId(Agenda.build({ feat = snapshot }))
	equal(rows.week.text, `0 of {#Feat.Tasks} claimed this week`, "week text with nothing done")
	equal(rows.season.text, `Tier 0 · 0 of {Feat.SEASON_DAILY_POINTS} points today`, "season text at the start")
	equal(rows.feat.text, "Nothing to claim", "feat text with nothing reached")
	equal(Agenda.alerts(Agenda.build({ feat = snapshot })), 0, "alerts with nothing reached")

	local task = Feat.Tasks[1]
	snapshot.week.progress[task.id] = task.target
	snapshot.season.points = Feat.SEASON_TIER_POINTS * 3 + 5
	snapshot.season.claimed = 1
	snapshot.season.today = 40
	local track = Feat.Tracks[1]
	snapshot.best[track.id] = track.thresholds[2]
	rows = byId(Agenda.build({ feat = snapshot }))
	equal(rows.week.count, 1, "week count")
	equal(rows.week.text, "1 reward to claim", "week text")
	equal(rows.season.count, 2, "season count")
	equal(rows.season.text, "2 tiers to claim", "season text")
	equal(rows.feat.count, 2, "feat count")
	equal(rows.feat.text, "2 rewards to claim", "feat text")
	for _, id in { "week", "season", "feat" } do
		equal(rows[id].alert, true, `{id} alert`)
		equal(rows[id].panel, "Feats", `{id} panel`)
	end
	local save = Feat.sanitize({
		best = snapshot.best,
		claimed = snapshot.claimed,
		week = { id = 1, progress = snapshot.week.progress, claimed = snapshot.week.claimed },
		season = { id = 1, points = snapshot.season.points, claimed = 1, dayId = 1, today = 40 },
	})
	equal(
		rows.week.count + rows.season.count + rows.feat.count,
		Feat.pending(save),
		"the rows against FeatConfig.pending"
	)

	snapshot.season.claimed = 3
	equal(
		byId(Agenda.build({ feat = snapshot })).season.text,
		`Tier 3 · 40 of {Feat.SEASON_DAILY_POINTS} points today`,
		"season text with nothing to claim"
	)
	snapshot.season.points = Feat.SEASON_TIERS * Feat.SEASON_TIER_POINTS
	snapshot.season.claimed = Feat.SEASON_TIERS
	equal(byId(Agenda.build({ feat = snapshot })).season.text, "Every tier claimed", "season text at the end")
	snapshot.season.today = 1e9
	snapshot.season.claimed = 0
	snapshot.season.points = 10
	check(
		string.find(byId(Agenda.build({ feat = snapshot })).season.text, `{Feat.SEASON_DAILY_POINTS} of`, 1, true)
			~= nil,
		"today's points are not capped in the text"
	)
end

-- Alerts add up, and junk never yields a bad count.
do
	local state = {
		bounty = bountySnapshot(),
		rush = { cleared = 0, highestStage = 99 },
		duel = { unlocked = true, attemptsLeft = 5 },
		raid = { used = 0, highestStage = 99 },
		feat = featSnapshot(),
	}
	equal(Agenda.alerts(Agenda.build(state)), 2, "alerts for a fresh day")
	state.duel.attemptsLeft = 0
	state.raid.used = Raid.ATTEMPTS_PER_DAY
	equal(Agenda.alerts(Agenda.build(state)), 0, "alerts once the fights are spent")

	local junk: { any } = { -5, 2.7, 1e300, math.huge, -math.huge, 0 / 0, "3", true }
	for _, value in junk do
		local items = Agenda.build({
			rush = { cleared = value, highestStage = 99 },
			duel = { unlocked = true, attemptsLeft = value },
			raid = { used = value, highestStage = 99 },
		})
		for _, entry in items do
			check(
				type(entry.count) == "number"
					and entry.count == entry.count
					and entry.count >= 0
					and entry.count <= 5
					and entry.count % 1 == 0,
				`{entry.id} count {entry.count} from {tostring(value)}`
			)
			check(entry.alert == false or entry.count > 0, `{entry.id} alerts with nothing to do`)
		end
	end
	local unlocked = byId(Agenda.build({ duel = { unlocked = "yes", attemptsLeft = 3 } })).duel
	equal(unlocked.locked, true, "a non-boolean unlock")
end

-- Wiring.
do
	local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/AgendaUI.client.luau")
	check(string.find(ui, "PanelRouter.register(PANEL_NAME", 1, true) ~= nil, "the board is not registered")
	check(string.find(ui, 'InfoTip.attachBeside(closeButton, "Agenda")', 1, true) ~= nil, "the board has no info seal")
	check(string.find(ui, "AgendaConfig.build(state)", 1, true) ~= nil, "the board does not render AgendaConfig.build")
	check(
		string.find(ui, "player:SetAttribute(AgendaConfig.ALERT_ATTRIBUTE, alerts)", 1, true) ~= nil,
		"the board does not publish its alerts"
	)
	check(string.find(ui, "PanelRouter.open(entry.panel)", 1, true) ~= nil, "Go does not open the row's panel")
	local fires = 0
	for call in string.gmatch(ui, ":FireServer%(([^%)]*)%)") do
		fires += 1
		check(
			call == "PlaytimeRemotes.Actions.Claim"
				or call == "SignInRemotes.Actions.Claim"
				-- The Expedition button sends "send" or "claim", whichever the last snapshot allows.
				or call == "action"
				or call == "...",
			`the board sends {call}`
		)
	end
	equal(fires, 4, "refresh dispatcher, the two claims and the Expedition button")
	check(
		string.find(ui, 'listen(StoryEconomyNet.getRemote, StoryEconomyNet.StoryEconomySync, "shop")', 1, true) ~= nil,
		"the board does not listen for the shop"
	)
	check(
		string.find(ui, "state.day = math.floor(now / SECONDS_PER_DAY)", 1, true) ~= nil,
		"the board does not take the day from the server clock"
	)
	for _, key in { "bounty", "rush", "duel", "raid", "feat", "tower" } do
		check(string.find(ui, `SYNC, "{key}")`, 1, true) ~= nil, `the board does not listen for {key}`)
	end
	for _, hidden in
		{
			"Secret Realm",
			'"trials",',
			"Alliance",
			"Sworn Companions",
			"RealmRemotes",
			"SectTrialRemotes",
			"AllianceRemotes",
		}
	do
		check(string.find(ui, hidden, 1, true) == nil, `Today still includes {hidden}`)
	end
	check(
		string.find(ui, "player:GetAttributeChangedSignal(StorylineConfig.STAGE_ATTRIBUTE)", 1, true) ~= nil
			and string.find(ui, "if (stale or day ~= lastDay)", 1, true) ~= nil,
		"the board does not refresh after a story clear (a mode may have unlocked)"
	)
	check(
		string.find(ui, "StorylineRemotes.getRemote(StorylineRemotes.SYNC).OnClientEvent", 1, true) ~= nil
			and string.find(ui, "TowerCampaignConfig.sanitize(payload)", 1, true) ~= nil,
		"the board does not read the server's Manhwa Worlds progress"
	)
	check(string.find(ui, "rbxassetid", 1, true) == nil, "the board uses an asset id")
	check(string.find(ui, 'style = "webtoon"', 1, true) ~= nil, "Today does not use the system-blue phone sheet")
	for _, codepoint in utf8.codes(ui) do
		assert(codepoint < 0x4E00 or codepoint > 0x9FFF, "Today still includes a Hanzi label")
	end

	local tower = fs.readFile("src/StarterPlayer/StarterPlayerScripts/TowerUI.client.luau")
	check(
		string.find(tower, "PanelRouter.opener(agendaButton, AgendaConfig.PANEL_NAME)", 1, true) ~= nil,
		"the Tower board has no Today button"
	)
	check(
		string.find(tower, "GetAttributeChangedSignal(AgendaConfig.ALERT_ATTRIBUTE)", 1, true) ~= nil,
		"the Tower board does not follow the alerts"
	)
	check(string.find(tower, "agendaDot.Visible = count > 0", 1, true) ~= nil, "the Tower plaque has no dot")

	for _, entry in fs.readDir("src/ServerScriptService") do
		check(string.find(string.lower(entry), "agenda", 1, true) == nil, "Today has a server script")
	end
	local schema = fs.readFile("src/ServerScriptService/Persistence/ProfileSchema.luau")
	check(string.find(string.lower(schema), "agenda", 1, true) == nil, "Today has a save key")
end

do
	local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/AgendaUI.client.luau")
	local function section(first: string, last: string): string
		local from = assert(string.find(ui, first, 1, true))
		local to = assert(string.find(ui, last, from, true))
		return string.sub(ui, from, to - 1)
	end
	local towerCampaign = load(ReplicatedStorage.Shared.TowerCampaignConfig)
	local launch: any = nil
	local attributes: { [string]: string } = {}
	local destination = "Agenda"
	local campaignTab = "legacy"
	local function openPanel(target: string)
		if destination == target then
			return
		end
		destination = target
		if target == "Storyline" and attributes.StorylineCampaignIntent then
			campaignTab = attributes.StorylineCampaignIntent
			attributes.StorylineCampaignIntent = nil
		end
	end
	local campaignProgress, campaignNext = { Text = "" }, { Text = "" }
	local board, dailyHeading, challengesHeading = {}, {}, {}
	local rows: { [string]: any } = {}
	for _, id in
		{
			"signIn",
			"playtime",
			"bounty",
			"expedition",
			"deal",
			"friends",
			"tower",
			"week",
			"raid",
			"rush",
			"duel",
			"season",
			"feat",
		}
	do
		rows[id] = { strip = {}, go = { Selectable = id ~= "signIn" } }
	end
	local compact = false
	local closeButton = {}
	local campaignButton: any = {
		Activated = {
			Connect = function(_self: any, fn: () -> ())
				launch = fn
			end,
		},
	}
	local fixture = luau.load(
		section("local BOARD_WIDTH =", "local SLATE =")
			.. section("local DAILY_ROWS =", "local state:")
			.. "local campaignProgress\n"
			.. section("campaignButton.Activated:Connect", "type RowView")
			.. section("local function displayCopy", "for _, group in")
			.. section("local compact = Viewport.isPhone()", "local function fitScale")
			.. [[
				return {
					measure = measure,
					displayCopy = displayCopy,
					show = function(progress)
						campaignProgress = progress
						renderCampaign()
					end,
				}
			]],
		{
			debugName = "Today campaign and layout",
			environment = {
				UDim2 = roblox.UDim2,
				Vector2 = roblox.Vector2,
				rows = rows,
				board = board,
				dailyHeading = dailyHeading,
				challengesHeading = challengesHeading,
				campaignButton = campaignButton,
				campaignText = campaignProgress,
				campaignNext = campaignNext,
				closeButton = closeButton,
				Viewport = {
					isPhone = function()
						return compact
					end,
				},
				STORYLINE_CAMPAIGN_INTENT = "StorylineCampaignIntent",
				PANEL_NAME = "Agenda",
				StorylineRemotes = { PANEL_NAME = "Storyline" },
				playerGui = {
					SetAttribute = function(_self: any, key: string, value: string)
						attributes[key] = value
					end,
				},
				PanelRouter = {
					isOpen = function(panel: string)
						return destination == panel
					end,
					open = openPanel,
				},
				TowerCampaignConfig = towerCampaign,
			},
		}
	)()
	equal(fixture.displayCopy("Sect Trials"), "Faction Trials", "Today displays the English trials label")
	equal(
		fixture.displayCopy(Raid.UNLOCK_HINT),
		`Clear Eleceed Act 2 or Legacy Campaign Stage {Raid.UNLOCK_STAGE}`,
		"Today displays the English campaign label in the Raid requirement"
	)
	launch()
	equal(destination, "Storyline", "Today opens the campaign panel")
	equal(campaignTab, "tower", "Storyline consumes the first activation's intent")
	launch()
	equal(attributes.StorylineCampaignIntent, nil, "a second activation during the close fade leaves no pending intent")
	campaignTab = "legacy"
	openPanel("None")
	openPanel("Storyline")
	equal(campaignTab, "legacy", "a later generic reopen preserves the selected Legacy tab")
	fixture.show(nil)
	equal(campaignProgress.Text, "Campaign progress unavailable", "missing campaign snapshot does not invent progress")
	local progress = towerCampaign.createDefault()
	fixture.show(progress)
	equal(campaignProgress.Text, "0 / 42 acts cleared", "fresh Manhwa Worlds count")
	check(string.find(campaignNext.Text, "Act 1", 1, true) ~= nil, "fresh campaign points to Act 1")
	for index, stage in towerCampaign.Stages do
		if index > 6 then
			break
		end
		progress.clearedStages[stage.id] = true
	end
	fixture.show(progress)
	equal(campaignProgress.Text, "6 / 42 acts cleared", "cleared Manhwa Worlds count")
	equal(campaignNext.Text, "Next: Lookism · Act 1", "the next series follows confirmed progress")

	for _, width in { 304, 540, 844 } do
		compact = width < 700
		local size = fixture.measure(roblox.Vector2.new(width, 310))
		check(size.X <= width, "Today exceeds the available width")
		equal(campaignButton.NextSelectionDown, rows.playtime.go, "focus skips the disabled sign-in action")
		for _, row in rows do
			local pos, rowSize = row.strip.Position, row.strip.Size
			check(pos.X.Offset >= 0 and pos.X.Offset + rowSize.X.Offset <= size.X, "Today row exceeds its width")
			check(pos.Y.Offset + rowSize.Y.Offset <= size.Y, "Today row exceeds the scrollable board")
			check(rowSize.Y.Offset >= 44, "Today row is below the touch target floor")
		end
	end
end

do
	local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/AgendaUI.client.luau")
	local from = assert(string.find(ui, "local function requestSnapshot", 1, true))
	local to = assert(string.find(ui, "local previousSelection", from, true))
	local env: any = {
		Workspace = {
			GetServerTimeNow = function()
				return 0
			end,
		},
		SECONDS_PER_DAY = 86400,
		REMOTE_WAIT_SECONDS = tonumber(string.match(ui, "local REMOTE_WAIT_SECONDS = (%d+)")),
	}
	local sent: { [string]: { string } } = {}
	local folders: { [string]: any } = {}
	for _, moduleName in
		{
			"BountyRemotes",
			"BossRushRemotes",
			"DuelRemotes",
			"RaidRemotes",
			"TowerRemotes",
			"StoryEconomyNet",
			"FeatRemotes",
			"PlaytimeRemotes",
			"SignInRemotes",
			"ExpeditionRemotes",
			"StorylineRemotes",
		}
	do
		local api = load(ReplicatedStorage[moduleName] or ReplicatedStorage.Shared[moduleName])
		env[moduleName] = api
		folders[api.FOLDER_NAME] = {
			WaitForChild = function(_, remoteName: string, timeout: number)
				equal(remoteName, api.ACTION or api.StoryEconomySync, `{moduleName} snapshot remote`)
				check(timeout > 0 and timeout <= 2, `{moduleName} remote wait is bounded`)
				return {
					IsA = function(_, className: string)
						return className == "RemoteEvent"
					end,
					FireServer = function(_, ...: string)
						sent[moduleName] = { ... }
					end,
				}
			end,
		}
	end
	local delayedFolder: thread
	local missingFolder: thread
	env.ReplicatedStorage = {
		WaitForChild = function(_, folderName: string, timeout: number)
			check(timeout > 0 and timeout <= 2, `{folderName} folder wait is bounded`)
			if folderName == env.BountyRemotes.FOLDER_NAME then
				delayedFolder = coroutine.running()
				return coroutine.yield()
			elseif folderName == env.BossRushRemotes.FOLDER_NAME then
				missingFolder = coroutine.running()
				return coroutine.yield()
			end
			return folders[folderName]
		end,
	}
	env.task = {
		spawn = function(callback: (...string) -> (), ...: string)
			assert(coroutine.resume(coroutine.create(callback), ...))
		end,
	}
	local refresh = luau.load(
		"local lastResync, stale, lastDay\n" .. string.sub(ui, from, to - 1) .. "return refreshAll",
		{ debugName = "Today refresh", environment = env }
	)()
	refresh()
	equal(sent.BountyRemotes, nil, "Bounty folder is still loading")
	equal(sent.BossRushRemotes, nil, "missing Boss Rush folder has not sent a request")
	equal(sent.StorylineRemotes[1], env.StorylineRemotes.Actions.Sync, "campaign refresh bypasses the waiting services")
	for _, moduleName in { "PlaytimeRemotes", "SignInRemotes", "ExpeditionRemotes" } do
		equal(#sent[moduleName], 1, `{moduleName} refresh sends only its action`)
		equal(sent[moduleName][1], env[moduleName].Actions.Refresh, `{moduleName} refresh bypasses waiting services`)
	end
	equal(#sent.StoryEconomyNet, 0, "the shop sync sends no arguments")
	assert(coroutine.resume(missingFolder, nil))
	equal(sent.BossRushRemotes, nil, "timed-out request falls back without sending")
	assert(coroutine.resume(delayedFolder, folders[env.BountyRemotes.FOLDER_NAME]))
	equal(sent.BountyRemotes[1], env.BountyRemotes.Actions.Sync, "delayed Bounty folder still receives its own sync")
end

if #failures > 0 then
	for index, failure in failures do
		if index > 40 then
			break
		end
		print("FAIL " .. failure)
	end
	print(`agenda: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`agenda: {Agenda.ROW_COUNT} rows, {checks} checks`)
print("agenda: OK")
