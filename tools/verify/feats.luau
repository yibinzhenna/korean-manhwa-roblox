--[[
	Headless test of 功績 Feats (run with Lune from the repo root):

	  lune run tools/verify/feats.luau

	Loads the real modules from source and runs the real src/ServerScriptService/Feats/Feats.server.luau
	with the real FeatProgress hook against fake services. Checks:

	  * config: every track has rising thresholds and a unique id; rewards rise and only the last tier pays
	    Edicts; reached / claimable / claim / pending agree;
	  * save: defaults, sanitize (unknown tracks dropped, claims never above what was reached), old profiles
	    through the real ProfileSchema.migrate;
	  * the server: progress seeds from the loaded profile; it rises from the Storyline attribute and from
	    FeatProgress.reach / add and never falls; a claim pays the next tier once, in order, and nothing
	    when the goal is not reached; a track id the client makes up is ignored; the client cannot send
	    progress;
	  * hooks: each service that feeds a track calls FeatProgress with that track's id.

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

local reports: { any } = {}
local warnings: { string } = {}
-- Stand-ins for the server modules the Duels script calls into; everything else is the real source.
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

local Feat = load(ReplicatedStorage.Shared.FeatConfig)
local Remotes = load(ReplicatedStorage.Shared.FeatRemotes)
local Storyline = load(ReplicatedStorage.Shared.StorylineConfig)
local Tower = load(ReplicatedStorage.Shared.TowerConfig)
-- The Secret Realm's two numbers the weekly task and the season lean on, read from its source.
local Realm = {}
do
	local source = fs.readFile("src/ReplicatedStorage/Shared/RealmConfig.luau")
	Realm.FLOOR_COUNT = tonumber(string.match(source, "\n\tFLOOR_COUNT = (%d+),")) :: number
	Realm.PERIOD_DAYS = tonumber(string.match(source, "\n\tPERIOD_DAYS = (%d+),")) :: number
	assert(Realm.FLOOR_COUNT and Realm.PERIOD_DAYS, "RealmConfig.FLOOR_COUNT / PERIOD_DAYS not found")
end
local Rebirth = load(ReplicatedStorage.RebirthConfig)
local Schema = load(ServerScriptService.Persistence.ProfileSchema)
local Progress = load(ServerScriptService.Feats.FeatProgress)

-- Wednesday 2026-12-09 12:00:00 UTC.
local NOW = 1796817600
clock = NOW

-- Config ----------------------------------------------------------------------------------------------------
local totalGems, totalEdicts = 0, 0
do
	check(#Feat.Tracks >= 1, "no tracks")
	local seen = {}
	for _, track in Feat.Tracks do
		check(not seen[track.id], `track id {track.id} is used twice`)
		seen[track.id] = true
		equal(Feat.get(track.id), track, `get({track.id})`)
		check(string.find(track.goal, "{n}", 1, true) ~= nil, `{track.id}: the goal has no number`)
		check(#track.thresholds >= 1, `{track.id}: no tiers`)
		for tier, threshold in track.thresholds do
			check(threshold >= 1 and threshold % 1 == 0, `{track.id} tier {tier}: bad threshold`)
			check(tier == 1 or threshold > track.thresholds[tier - 1], `{track.id} tier {tier}: does not rise`)
			local reward = Feat.reward(track, tier)
			check(reward.gems > 0, `{track.id} tier {tier}: no Gems`)
			check(tier == 1 or reward.gems >= Feat.reward(track, tier - 1).gems, `{track.id} tier {tier}: Gems fall`)
			equal(
				reward.edicts,
				if tier == #track.thresholds then Feat.FINAL_EDICTS else 0,
				`{track.id} tier {tier}: Edicts`
			)
			totalGems += reward.gems
			totalEdicts += reward.edicts
			equal(Feat.reached(track, threshold), tier, `{track.id}: reached at tier {tier}`)
			equal(Feat.reached(track, threshold - 1), tier - 1, `{track.id}: reached just under tier {tier}`)
			check(string.find(Feat.goalText(track, tier), tostring(threshold), 1, true) ~= nil, `{track.id}: goal text`)
			if threshold == 1 then
				-- "Win 1 Duels": a goal of one reads in the singular.
				check(track.goalOne ~= nil, `{track.id}: a threshold of 1 needs goalOne`)
			end
		end
		equal(Feat.reached(track, 0), 0, `{track.id}: reached at 0`)
		equal(Feat.reached(track, Feat.MAX_VALUE), #track.thresholds, `{track.id}: reached at the cap`)
	end
	for _, id in { "story", "hard", "tower", "seals", "duel", "rush", "raid", "summon", "signin", "expedition" } do
		check(Feat.get(id) ~= nil, `track {id} is missing (ids are save keys)`)
	end
	for _, odd in { nil, 5, {}, "nope", "" } :: { any } do
		equal(Feat.get(odd), nil, `get({tostring(odd)})`)
	end
	check(totalGems <= 3100, `all feats pay {totalGems} Gems, over the 3100 budget`)
	local story = Feat.get("story")
	equal(story.thresholds[#story.thresholds], Storyline.STAGE_COUNT, "the last story feat is not the last stage")
	equal(Feat.get("hard").thresholds[1], Storyline.HARD_UNLOCK_STAGE, "the first Hard feat")
	local top = Feat.get("tower").thresholds
	check(top[#top] <= Tower.FLOOR_COUNT, "the last Tower feat is above the Tower")
	local sealTrack = Feat.get("seals")
	local seals = sealTrack.thresholds
	check(seals[#seals] <= Rebirth.MAX_DAO_SEALS, "the last Prestige Seal feat is above the seal cap")
	equal(Feat.goalText(sealTrack, 1), "Prestige 1 time", "singular Prestige Seal goal")
	equal(Feat.goalText(sealTrack, 2), "Prestige 25 times", "plural Prestige Seal goal")
end

-- Weekly rules ----------------------------------------------------------------------------------------------
do
	local weekGems, chests = 0, 0
	local seen = {}
	for _, task in Feat.Tasks do
		check(seen[task.id] == nil, `weekly task {task.id} is listed twice`)
		seen[task.id] = true
		check(task.target >= 1 and task.target == math.floor(task.target), `{task.id}: target`)
		check(task.reward.gems > 0 and task.reward.edicts >= 0, `{task.id}: reward`)
		weekGems += task.reward.gems
		if task.chest then
			chests += 1
			check(task.target <= #Feat.Tasks - 1, "the chest asks for more tasks than there are")
		end
	end
	equal(chests, 1, "weekly chests")
	check(weekGems <= 300, `a week pays {weekGems} Gems, over the 300 budget`)
	for _, id in { "storyWin", "floor", "duel", "rush", "summon", "raid", "realm", "demon", "chest" } do
		check(Feat.getTask(id) ~= nil, `weekly task {id} is missing (ids are save keys)`)
	end
	-- Boss Rush has 3 fights a day and Duels 5: both tasks fit in a week with days to spare.
	check(Feat.getTask("rush").target <= 3 * 4, "the Boss Rush task needs more than four days")
	check(Feat.getTask("duel").target <= 5 * 4, "the Duel task needs more than four days")
	-- The Inner Demon is one win a day; the Secret Realm is one run of floors every PERIOD_DAYS days.
	check(Feat.getTask("demon").target <= 4, "the Inner Demon task needs more than four days")
	check(Feat.getTask("realm").target <= Realm.FLOOR_COUNT * 2, "the Secret Realm task needs more than two runs")
	equal(Feat.Tasks[#Feat.Tasks].chest, true, "the chest is not the last task")

	local save = Feat.defaultSave()
	equal(Feat.rollWeek(save, 7), true, "rollWeek on a new save")
	equal(Feat.rollWeek(save, 7), false, "rollWeek in the same week")
	equal(Feat.addWeekly(save, "chest", 9), false, "the chest was counted directly")
	equal(Feat.addWeekly(save, "nope", 9), false, "an unknown weekly task was counted")
	equal(Feat.addWeekly(save, "summon", 0 / 0), false, "a NaN was counted")
	equal(Feat.addWeekly(save, "summon", 1e9), true, "addWeekly")
	equal(save.week.progress.summon, Feat.getTask("summon").target, "weekly progress is capped at the target")
	equal(Feat.pending(save), 1, "pending counts a finished weekly task")
	check(Feat.claimTask(save, Feat.getTask("summon")) ~= nil, "claimTask")
	equal(Feat.claimTask(save, Feat.getTask("summon")), nil, "claimTask twice")
	equal(Feat.pending(save), 0, "pending after the weekly claim")

	-- Stored claims never exceed the stored progress; the chest needs the kept claims.
	local clean = Feat.sanitize({
		week = {
			id = 7.9,
			progress = { summon = 99, duel = 3, nope = 5, chest = 9, floor = -2 },
			claimed = { summon = true, duel = true, chest = true, nope = true, rush = "yes" },
		},
	})
	equal(clean.week.id, 7, "sanitized week id")
	equal(clean.week.progress.summon, Feat.getTask("summon").target, "sanitized weekly progress")
	equal(clean.week.progress.duel, 3, "sanitized partial progress")
	equal(clean.week.progress.nope, nil, "an unknown weekly task was kept")
	equal(clean.week.progress.chest, nil, "chest progress was stored")
	equal(clean.week.claimed.summon, true, "a real weekly claim was dropped")
	equal(clean.week.claimed.duel, nil, "a weekly claim above the progress was kept")
	equal(clean.week.claimed.chest, nil, "a chest claim without the tasks was kept")
	equal(Feat.sanitize({}).week.id, 0, "a save without `week`")
	equal(Feat.rollWeek(clean, 8), true, "rollWeek to the next week")
	check(next(clean.week.progress) == nil and next(clean.week.claimed) == nil, "rollWeek kept the old week")
end

-- Rules -----------------------------------------------------------------------------------------------------
do
	local story = Feat.get("story")
	local save = Feat.defaultSave()
	equal(Feat.pending(save), 0, "pending on a new save")
	equal(Feat.claimable(save, story), nil, "claimable on a new save")
	local tier, reward = Feat.claim(save, story)
	check(tier == nil and reward == nil, "a claim on a new save")
	equal(Feat.reach(save, "story", story.thresholds[2]), true, "reach rose")
	equal(Feat.reach(save, "story", story.thresholds[1]), false, "reach fell")
	equal(save.best.story, story.thresholds[2], "best after a lower reach")
	equal(Feat.reach(save, "nope", 5), false, "reach on an unknown track")
	equal(save.best.nope, nil, "an unknown track was stored")
	for _, odd in { 0 / 0, "9", {}, -5, false } :: { any } do
		equal(Feat.reach(save, "story", odd), false, `reach({tostring(odd)})`)
		equal(Feat.add(save, "duel", odd), false, `add({tostring(odd)})`)
	end
	equal(Feat.reach(save, "tower", math.huge), true, "reach(inf)")
	equal(save.best.tower, Feat.MAX_VALUE, "reach(inf) is not capped")
	save.best.tower = nil
	equal(Feat.pending(save), 2, "pending after two tiers")
	equal(Feat.claimable(save, story), 1, "claims start at tier 1")
	tier, reward = Feat.claim(save, story)
	check(tier == 1 and reward.gems == Feat.TIER_GEMS[1] and reward.edicts == 0, "the first claim")
	tier = Feat.claim(save, story)
	equal(tier, 2, "the second claim")
	equal(Feat.claim(save, story), nil, "a third claim with two tiers reached")
	equal(Feat.pending(save), 0, "pending after claiming both")
	equal(Feat.add(save, "duel", 1), true, "add")
	equal(Feat.add(save, "duel", 2), true, "add again")
	equal(save.best.duel, 3, "a counted metric")
	equal(Feat.add(save, "duel", 0), false, "add(0)")

	local function empty(s: any): boolean
		return next(s.best) == nil and next(s.claimed) == nil
	end
	check(empty(Feat.defaultSave()), "defaultSave")
	for _, bad in { false, "x", 5, {}, { best = "x", claimed = 4 } } :: { any } do
		check(empty(Feat.sanitize(bad)), "a malformed save is not the defaults")
	end
	local clean = Feat.sanitize({
		best = { story = 60.9, nope = 9, duel = -3, hard = 0 / 0, tower = 1e30 },
		claimed = { story = 99, nope = 2, duel = 4, seals = 3, tower = 2.7 },
	})
	equal(clean.best.story, 60, "best floors")
	equal(clean.best.nope, nil, "an unknown track's best")
	equal(clean.best.duel, nil, "a negative best")
	equal(clean.best.hard, nil, "a NaN best")
	equal(clean.best.tower, Feat.MAX_VALUE, "best caps")
	equal(clean.claimed.story, Feat.reached(story, 60), "claims above what was reached")
	equal(clean.claimed.nope, nil, "an unknown track's claims")
	equal(clean.claimed.duel, nil, "claims with no progress")
	equal(clean.claimed.seals, nil, "claims with no best")
	equal(clean.claimed.tower, 2, "claims floor")
	local again = Feat.sanitize(clean)
	check(again.best.story == 60 and again.claimed.tower == 2, "sanitize is not stable")

	local default = Schema.createDefault()
	check(empty(default.feats), "createDefault has no default feats")
	local old = Schema.createDefault()
	old.feats = nil
	local migrated = Schema.migrate(old)
	check(migrated.feats ~= nil and empty(migrated.feats), "a profile with no feats key")
	equal(migrated.version, default.version, "the profile version changed")
	local kept = Schema.createDefault()
	kept.feats = { best = { duel = 12 }, claimed = { duel = 2 } }
	local keptFeats = Schema.migrate(kept).feats
	check(keptFeats.best.duel == 12 and keptFeats.claimed.duel == 2, "a valid feats key is not kept")
end

-- Season rules ----------------------------------------------------------------------------------------------
do
	local DAILY, TIER, TIERS = Feat.SEASON_DAILY_POINTS, Feat.SEASON_TIER_POINTS, Feat.SEASON_TIERS
	equal(Feat.SEASON_MAX_POINTS, TIER * TIERS, "SEASON_MAX_POINTS")
	equal(Feat.seasonId(0), 1, "the first season")
	equal(Feat.seasonId(Feat.SEASON_WEEKS - 1), 1, "the last week of the first season")
	equal(Feat.seasonId(Feat.SEASON_WEEKS), 2, "the first week of the second season")
	equal(Feat.seasonId(-3), 1, "a negative week")
	for week = 0, 40 do
		local id = Feat.seasonId(week)
		check(week < Feat.seasonEndWeek(id), `week {week} is past its season's end`)
		check(week >= Feat.seasonEndWeek(id) - Feat.SEASON_WEEKS, `week {week} is before its season`)
	end
	-- The season can be finished, but not in under half of it.
	local days = Feat.SEASON_WEEKS * 7
	check(DAILY * days >= Feat.SEASON_MAX_POINTS, "the season cannot be finished")
	check(DAILY * days / 2 < Feat.SEASON_MAX_POINTS, "the season is finished in under half its days")
	-- A day of the capped modes alone (5 Duels, 3 Boss Rush fights, 2 Demon Raids) does not fill the day.
	local sources: { [string]: number } = {}
	local seen = 0
	for _, source in Feat.SeasonSources do
		check(sources[source.id] == nil, `season source {source.id} is listed twice`)
		check(source.points >= 1 and source.points == math.floor(source.points), `season source {source.id}: points`)
		check(#source.label > 0, `season source {source.id}: label`)
		sources[source.id] = source.points
		seen += 1
	end
	equal(seen, 8, "season sources")
	check(
		sources.duel * 5
				+ sources.rush * 3
				+ sources.raid * 2
				+ sources.demon
				+ sources.realm * Realm.FLOOR_COUNT / Realm.PERIOD_DAYS
			< DAILY,
		"the capped modes alone fill the day"
	)
	-- Rewards.
	local gems, edicts = 0, 0
	for tier = 1, TIERS do
		local reward = Feat.seasonReward(tier)
		check(reward.gems > 0, `season tier {tier} pays no Gems`)
		if tier == TIERS then
			equal(reward.gems, Feat.SEASON_FINAL_REWARD.gems, "the final tier's Gems")
			equal(reward.edicts, Feat.SEASON_FINAL_REWARD.edicts, "the final tier's Edicts")
		elseif tier % Feat.SEASON_MILESTONE == 0 then
			equal(reward.gems, Feat.SEASON_MILESTONE_REWARD.gems, `milestone tier {tier}: Gems`)
			equal(reward.edicts, Feat.SEASON_MILESTONE_REWARD.edicts, `milestone tier {tier}: Edicts`)
		else
			equal(reward.gems, Feat.SEASON_TIER_GEMS, `tier {tier}: Gems`)
			equal(reward.edicts, 0, `tier {tier}: Edicts`)
		end
		gems += reward.gems
		edicts += reward.edicts
	end
	check(gems <= 800, `a season pays {gems} Gems, over the 800 budget`)
	check(edicts <= 10, `a season pays {edicts} Edicts, over the 10 budget`)
	equal(Feat.seasonTier(0), 0, "tier at 0 points")
	equal(Feat.seasonTier(TIER - 1), 0, "tier one point short")
	equal(Feat.seasonTier(TIER), 1, "tier at the first threshold")
	equal(Feat.seasonTier(1e9), TIERS, "tier past the end")

	local save = Feat.defaultSave()
	equal(save.season.id, 0, "default season id")
	equal(Feat.rollSeason(save, 9, 100), true, "rollSeason on a new save")
	equal(Feat.rollSeason(save, 9, 100), false, "rollSeason twice")
	equal(Feat.addSeason(save, "nope", 5), false, "an unknown season source")
	equal(Feat.addSeason(save, "seals", 5), false, "a track that is not a season source")
	for _, odd in { 0 / 0, "9", {}, -5, false, 0 } :: { any } do
		equal(Feat.addSeason(save, "duel", odd), false, `addSeason({tostring(odd)})`)
	end
	equal(save.season.points, 0, "points after refused adds")
	equal(Feat.addSeason(save, "duel", 2), true, "addSeason")
	equal(save.season.points, 2 * sources.duel, "points after two Duel wins")
	equal(save.season.today, 2 * sources.duel, "today after two Duel wins")
	equal(Feat.addSeason(save, "summon", 1e9), true, "addSeason up to the day's cap")
	equal(save.season.points, DAILY, "points at the day's cap")
	equal(Feat.addSeason(save, "raid", 1), false, "addSeason past the day's cap")
	equal(Feat.rollSeason(save, 9, 101), true, "rollSeason on the next day")
	equal(save.season.today, 0, "today on the next day")
	equal(save.season.points, DAILY, "points on the next day")
	equal(Feat.seasonClaimable(save.season), Feat.seasonTier(DAILY), "claimable tiers")
	equal(Feat.pending(save), Feat.seasonTier(DAILY), "pending counts season tiers")
	local count, reward = Feat.claimSeason(save)
	equal(count, Feat.seasonTier(DAILY), "claimSeason count")
	local expected = 0
	for tier = 1, Feat.seasonTier(DAILY) do
		expected += Feat.seasonReward(tier).gems
	end
	equal(reward and reward.gems, expected, "claimSeason Gems")
	count, reward = Feat.claimSeason(save)
	check(count == nil and reward == nil, "claimSeason twice")
	-- The whole season, day by day: every tier is paid once and the total is the budget.
	local paidGems, paidEdicts = reward and 0 or expected, 0
	for day = 102, 101 + days do
		Feat.rollSeason(save, 9, day)
		Feat.addSeason(save, "raid", 1000)
		local _, got = Feat.claimSeason(save)
		if got then
			paidGems += got.gems
			paidEdicts += got.edicts
		end
	end
	equal(save.season.points, Feat.SEASON_MAX_POINTS, "points at the season's cap")
	equal(save.season.claimed, TIERS, "claimed at the season's end")
	equal(paidGems, gems, "Gems over a whole season")
	equal(paidEdicts, edicts, "Edicts over a whole season")
	equal(Feat.addSeason(save, "raid", 1), false, "addSeason past the season's cap")
	-- The shared reward tables are not handed out for mutation.
	equal(Feat.SEASON_FINAL_REWARD.gems, 100, "the final reward changed")
	equal(Feat.rollSeason(save, 10, 200), true, "rollSeason into the next season")
	check(
		save.season.points == 0 and save.season.claimed == 0 and save.season.today == 0,
		"the season did not start over"
	)
	equal(save.season.id, 10, "season id after the roll")

	local clean = Feat.sanitize({
		season = { id = 9.7, points = TIER * 3 + 5.5, claimed = 99, dayId = 100, today = 1e9 },
	})
	equal(clean.season.id, 9, "sanitized season id")
	equal(clean.season.points, TIER * 3 + 5, "sanitized points")
	equal(clean.season.claimed, 3, "claims above the tiers reached")
	equal(clean.season.today, DAILY, "sanitized today")
	clean = Feat.sanitize({ season = { id = "x", points = -5, claimed = 0 / 0, dayId = {}, today = false } })
	check(
		clean.season.id == 0 and clean.season.points == 0 and clean.season.claimed == 0 and clean.season.dayId == 0,
		"a malformed season"
	)
	equal(Feat.sanitize({ season = { points = 1e12 } }).season.points, Feat.SEASON_MAX_POINTS, "points cap")
	equal(Feat.sanitize({}).season.id, 0, "a save without `season`")
	local old = Schema.createDefault()
	old.feats = { best = { duel = 3 }, claimed = {} }
	equal(Schema.migrate(old).feats.season.points, 0, "an older feats save has no season")
end

-- The real server script ------------------------------------------------------------------------------------
do
	local source = fs.readFile("src/ServerScriptService/Feats/Feats.server.luau")
	for _, banned in { "MarketplaceService", "GamePass", "DeveloperProduct", "ProcessReceipt", "Robux", "DataStore" } do
		check(string.find(source, banned, 1, true) == nil, `Feats.server.luau mentions {banned}`)
	end
	check(string.find(source, "while true", 1, true) == nil, "Feats.server.luau has a loop")

	ticks = 100
	luau.load(source, {
		debugName = "Feats.server",
		environment = {
			script = { Parent = ServerScriptService.Feats },
			require = load,
			game = game,
			os = fakeOs,
			Instance = Instance,
			table = table,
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
	local action = folder and folder:FindFirstChild(Remotes.ACTION)
	local sync = folder and folder:FindFirstChild(Remotes.SYNC)
	check(action and action:IsA("RemoteEvent"), "FeatAction is not a RemoteEvent")
	check(sync and sync:IsA("RemoteEvent"), "FeatSync is not a RemoteEvent")
	check(type(sectionWriters.feats) == "function", "the server did not register the `feats` save section")

	local function join(name: string, edit: ((any) -> ())?): any
		local player: any = { Name = name, UserId = 1, Parent = Players, attributes = {}, changed = signal() }
		function player.GetAttribute(self: any, attribute: string): any
			return self.attributes[attribute]
		end
		function player.GetAttributeChangedSignal(self: any, _attribute: string): any
			return self.changed
		end
		local profile = Schema.createDefault()
		if edit then
			edit(profile)
		end
		profiles[player] = (Schema.migrate(profile))
		Players.PlayerAdded.fire(player)
		return player
	end
	local function setStage(player: any, stage: any)
		player.attributes[Storyline.STAGE_ATTRIBUTE] = stage
		player.changed.fire()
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
		ticks += 1
		action.OnServerEvent.fire(player, ...)
	end
	local function saved(player: any): any
		local profile = Schema.createDefault()
		sectionWriters.feats(player, profile)
		return profile.feats
	end
	local Actions = Remotes.Actions
	local story, duel = Feat.get("story"), Feat.get("duel")

	-- A new player: nothing reached, nothing to claim.
	local novice = join("novice")
	do
		local snapshot = last(novice)
		check(snapshot ~= nil, "no snapshot on join")
		check(next(snapshot.best) == nil and next(snapshot.claimed) == nil, "a new player has progress")
		for _, track in Feat.Tracks do
			send(novice, Actions.Claim, track.id)
		end
		equal(granted.gems, 0, "a new player was paid")
		equal(granted.edicts, 0, "a new player was paid Edicts")
	end

	-- Made-up requests are ignored.
	do
		local sent = #sync.sent
		for _, bad in { 5, {}, false, "nope", "" } :: { any } do
			send(novice, Actions.Claim, bad)
			send(novice, bad)
		end
		send(novice, Actions.Claim)
		send(novice, "reach", "story", 125)
		send(novice, "add", "duel", 999)
		send(novice, Actions.Refresh, { best = { story = 125 } })
		equal(next(last(novice).best), nil, "the client set its own progress")
		equal(granted.gems, 0, "a made-up request was paid")
		check(#sync.sent <= sent + 1, "made-up requests were answered")
	end

	-- The Storyline attribute raises the story track, and it never falls.
	do
		setStage(novice, story.thresholds[1] - 1)
		equal(last(novice).best.story, story.thresholds[1] - 1, "story progress from the attribute")
		send(novice, Actions.Claim, "story")
		equal(granted.gems, 0, "a claim one stage short was paid")
		setStage(novice, story.thresholds[2])
		setStage(novice, 3)
		setStage(novice, "junk")
		setStage(novice, nil)
		equal(last(novice).best.story, story.thresholds[2], "story progress fell")

		-- Claims pay the next tier once, in order.
		send(novice, Actions.Claim, "story")
		local snapshot, notice = last(novice)
		equal(snapshot.claimed.story, 1, "claimed after the first claim")
		equal(granted.gems, Feat.reward(story, 1).gems, "Gems after the first claim")
		check(notice and notice.ok == true, "a claim has no notice")
		send(novice, Actions.Claim, "story")
		equal(last(novice).claimed.story, 2, "claimed after the second claim")
		equal(granted.gems, Feat.reward(story, 1).gems + Feat.reward(story, 2).gems, "Gems after the second claim")
		for _ = 1, 5 do
			send(novice, Actions.Claim, "story")
		end
		equal(last(novice).claimed.story, 2, "a tier that is not reached was claimed")
		equal(granted.gems, Feat.reward(story, 1).gems + Feat.reward(story, 2).gems, "a claim was paid twice")
		equal(granted.edicts, 0, "an early tier paid Edicts")

		-- The remote rate limit is the server's.
		setStage(novice, story.thresholds[4])
		local gems = granted.gems
		send(novice, Actions.Claim, "story")
		action.OnServerEvent.fire(novice, Actions.Claim, "story")
		equal(granted.gems, gems + Feat.reward(story, 3).gems, "two claims in one instant both paid")
	end

	-- FeatProgress: reach is a maximum, add counts, unknown metrics and strangers are ignored.
	do
		Progress.reach(novice, "tower", 12)
		Progress.reach(novice, "tower", 7)
		equal(last(novice).best.tower, 12, "reach through the hook")
		Progress.add(novice, "duel", 1)
		Progress.add(novice, "duel", 1)
		equal(last(novice).best.duel, 2, "add through the hook")
		Progress.reach(novice, "nope", 50)
		Progress.add(novice, "nope", 50)
		equal(last(novice).best.nope, nil, "an unknown metric was stored")
		Progress.add({ Name = "stranger" }, "duel", 1)
		Progress.reach(novice, "duel", 0 / 0)
		equal(last(novice).best.duel, 2, "a NaN reached the save")
		local sent = #sync.sent
		Progress.reach(novice, "tower", 12)
		equal(#sync.sent, sent, "progress that did not rise was synced")
		send(novice, Actions.Claim, "duel")
		equal(last(novice).claimed.duel, 1, "a counted track's claim")
	end

	-- What is saved is what was reached and claimed.
	do
		local save = saved(novice)
		equal(save.best.story, story.thresholds[4], "saved best")
		equal(save.claimed.story, 3, "saved claims")
		equal(save.best.duel, 2, "saved counted best")
		save.best.story = 0
		equal(last(novice).best.story, story.thresholds[4], "the saved copy is the live state")
	end

	-- A veteran's earlier deeds count on first load; saved feats are kept; the whole track pays out once.
	do
		local before = { gems = granted.gems, edicts = granted.edicts }
		local veteran = join("veteran", function(profile: any)
			profile.storyline.highestStage = Storyline.STAGE_COUNT
			profile.storyline.hardStage = 30
			profile.rebirth.daoSeals = 40
			profile.tower = { highestFloorThisWeek = 20, weekId = Tower.getWeekId(NOW) }
			profile.feats = { best = { duel = 80, story = 5 }, claimed = { duel = 2 } }
		end)
		local snapshot = last(veteran)
		equal(snapshot.best.story, Storyline.STAGE_COUNT, "story seeded from the profile")
		equal(snapshot.best.hard, 30, "hard seeded from the profile")
		equal(snapshot.best.seals, 40, "seals seeded from the profile")
		equal(snapshot.best.tower, 20, "tower seeded from this week's floor")
		equal(snapshot.best.duel, 80, "a saved counted best")
		equal(snapshot.claimed.duel, 2, "saved claims")
		equal(snapshot.claimed.story, nil, "seeded progress arrives claimed")
		local expected = 0
		for tier = 1, #story.thresholds do
			expected += Feat.reward(story, tier).gems
			send(veteran, Actions.Claim, "story")
		end
		send(veteran, Actions.Claim, "story")
		equal(last(veteran).claimed.story, #story.thresholds, "the whole story track")
		equal(granted.gems - before.gems, expected, "Gems for the whole story track")
		equal(granted.edicts - before.edicts, Feat.FINAL_EDICTS, "Edicts for the last tier")
		send(veteran, Actions.Claim, "duel")
		equal(last(veteran).claimed.duel, 3, "a saved track continues where it stopped")
		equal(granted.gems - before.gems, expected + Feat.reward(duel, 3).gems, "the continued track's Gems")

		-- A stale Tower week does not count.
		local stale = join("stale", function(profile: any)
			profile.tower = { highestFloorThisWeek = 40, weekId = Tower.getWeekId(NOW) - 1 }
		end)
		equal(last(stale).best.tower, nil, "last week's Tower floor was seeded")
	end

	-- Weekly tasks: counted by the server, paid once a week, started over on Monday.
	do
		local weekly = join("weekly")
		local before = { gems = granted.gems, edicts = granted.edicts }
		local snapshot = last(weekly)
		check(next(snapshot.week.progress) == nil and next(snapshot.week.claimed) == nil, "a new week has progress")
		equal(snapshot.weekLeft, Tower.getResetTime(NOW) - NOW, "weekLeft")
		for _, task in Feat.Tasks do
			send(weekly, Actions.ClaimWeekly, task.id)
		end
		for _, bad in { 5, {}, false, "nope", "story" } :: { any } do
			send(weekly, Actions.ClaimWeekly, bad)
		end
		equal(granted.gems, before.gems, "an unfinished weekly task was paid")

		local duelTask = Feat.getTask("duel")
		Progress.add(weekly, "duel", duelTask.target - 1)
		send(weekly, Actions.ClaimWeekly, "duel")
		equal(granted.gems, before.gems, "a weekly task one short was paid")
		Progress.add(weekly, "duel", 5)
		equal(last(weekly).week.progress.duel, duelTask.target, "weekly progress passes its target")
		equal(last(weekly).best.duel, duelTask.target + 4, "a Duel win did not count for the feat as well")
		send(weekly, Actions.ClaimWeekly, "duel")
		send(weekly, Actions.ClaimWeekly, "duel")
		equal(granted.gems, before.gems + duelTask.reward.gems, "a weekly task was not paid exactly once")
		equal(last(weekly).week.claimed.duel, true, "weekly claim in the snapshot")

		-- The chest opens on the claims, not on the progress.
		local chest = Feat.getTask("chest")
		local paid = before.gems + duelTask.reward.gems
		local claims = 1
		for _, task in Feat.Tasks do
			if not task.chest and task.id ~= "duel" and claims < chest.target then
				Progress.add(weekly, task.id, task.target)
				send(weekly, Actions.ClaimWeekly, "chest")
				equal(granted.gems, paid, "the chest opened early")
				send(weekly, Actions.ClaimWeekly, task.id)
				paid += task.reward.gems
				claims += 1
			end
		end
		send(weekly, Actions.ClaimWeekly, "chest")
		send(weekly, Actions.ClaimWeekly, "chest")
		equal(granted.gems, paid + chest.reward.gems, "the chest was not paid exactly once")
		equal(granted.edicts, before.edicts + chest.reward.edicts, "the chest's Edicts")
		local save = saved(weekly)
		equal(save.week.id, Tower.getWeekId(NOW), "saved week id")
		equal(save.week.claimed.chest, true, "saved chest claim")

		-- A new week: counters and claims start over, feats do not.
		clock = Tower.getResetTime(NOW)
		send(weekly, Actions.ClaimWeekly, "duel")
		equal(granted.gems, paid + chest.reward.gems, "last week's task was paid in the new week")
		snapshot = last(weekly)
		check(next(snapshot.week.progress) == nil and next(snapshot.week.claimed) == nil, "the week did not start over")
		equal(snapshot.best.duel, duelTask.target + 4, "the new week took a feat back")
		Progress.add(weekly, "duel", duelTask.target)
		send(weekly, Actions.ClaimWeekly, "duel")
		equal(granted.gems, paid + chest.reward.gems + duelTask.reward.gems, "the new week's task was not paid")

		-- A save from an older week starts fresh on join.
		local returning = join("returning", function(profile: any)
			profile.feats = {
				best = {},
				claimed = {},
				week = { id = Tower.getWeekId(NOW), progress = { duel = duelTask.target }, claimed = {} },
			}
		end)
		equal(next(last(returning).week.progress), nil, "last week's progress was kept on join")
		clock = NOW
	end

	-- The season: counted by the server, capped by the day, paid once per tier, started over every
	-- SEASON_WEEKS weeks.
	do
		clock = NOW
		local DAILY, TIER = Feat.SEASON_DAILY_POINTS, Feat.SEASON_TIER_POINTS
		local seasonEnd = Tower.WEEK_EPOCH
			+ Feat.seasonEndWeek(Feat.seasonId(Tower.getWeekId(NOW))) * Tower.SECONDS_PER_WEEK
		local raider = join("season")
		local before = { gems = granted.gems, edicts = granted.edicts }
		local snapshot = last(raider)
		equal(snapshot.season.points, 0, "a new season has points")
		equal(snapshot.seasonLeft, seasonEnd - NOW, "seasonLeft")
		check(
			snapshot.seasonLeft > 0 and snapshot.seasonLeft <= Feat.SEASON_WEEKS * Tower.SECONDS_PER_WEEK,
			"seasonLeft range"
		)
		send(raider, Actions.ClaimSeason)
		equal(granted.gems, before.gems, "a season claim with no tier was paid")

		Progress.add(raider, "raid", 1)
		equal(last(raider).season.points, 10, "a Demon Raid's season points")
		Progress.reach(raider, "tower", 50)
		equal(last(raider).season.points, 10, "a reached metric earned season points")
		Progress.add(raider, "nope", 50)
		equal(last(raider).season.points, 10, "an unknown metric earned season points")
		Progress.add(raider, "raid", 1000)
		equal(last(raider).season.points, DAILY, "the day's cap")
		equal(last(raider).season.today, DAILY, "today at the cap")
		-- A Tower floor past its weekly task's target: no track counts it, so nothing is left to rise.
		Progress.add(raider, "floor", 1000)
		local sent = #sync.sent
		Progress.add(raider, "floor", 1)
		equal(#sync.sent, sent, "points past the cap were synced")
		Progress.add(raider, "raid", 1)
		equal(#sync.sent, sent + 1, "a raid past the cap still counts for its track")
		equal(last(raider).best.raid, 1002, "the raid track's count")
		equal(last(raider).season.points, DAILY, "a raid past the cap earned points")

		local tiers = Feat.seasonTier(DAILY)
		local gems = 0
		for tier = 1, tiers do
			gems += Feat.seasonReward(tier).gems
		end
		-- Whatever else the client sends is ignored: the server pays the tiers it counted.
		send(raider, Actions.ClaimSeason, 30, { points = 1e9 })
		local _, notice = last(raider)
		equal(granted.gems, before.gems + gems, "the season claim's Gems")
		equal(last(raider).season.claimed, tiers, "claimed after the season claim")
		check(notice and notice.ok == true, "a season claim has no notice")
		send(raider, Actions.ClaimSeason)
		equal(granted.gems, before.gems + gems, "a season claim was paid twice")
		local save = saved(raider)
		equal(save.season.points, DAILY, "saved season points")
		equal(save.season.claimed, tiers, "saved season claims")
		equal(save.season.id, Feat.seasonId(Tower.getWeekId(NOW)), "saved season id")

		-- The next day the cap is back; the points and claims stay.
		clock = NOW + 86400
		if clock < seasonEnd then
			Progress.add(raider, "duel", 1)
			equal(last(raider).season.points, DAILY + 4, "points on the next day")
			equal(last(raider).season.today, 4, "today on the next day")
			equal(last(raider).season.claimed, tiers, "claims on the next day")
		else
			table.insert(failures, "the fixture's next day is in another season")
		end

		-- A new season starts from nothing; a tier left unclaimed is gone.
		Progress.add(raider, "raid", 1000)
		check(Feat.seasonTier(last(raider).season.points) > tiers, "the fixture has no unclaimed tier")
		clock = seasonEnd
		local paid = granted.gems
		send(raider, Actions.ClaimSeason)
		equal(granted.gems, paid, "last season's tier was paid in the new season")
		snapshot = last(raider)
		check(snapshot.season.points == 0 and snapshot.season.claimed == 0, "the season did not start over")
		equal(snapshot.seasonLeft, Feat.SEASON_WEEKS * Tower.SECONDS_PER_WEEK, "seasonLeft at the start of a season")

		-- A save from an older season starts fresh on join; one from this season is kept.
		local stale = join("stale season", function(profile: any)
			profile.feats = {
				season = { id = Feat.seasonId(Tower.getWeekId(NOW)), points = 500, claimed = 2, dayId = 1, today = 50 },
			}
		end)
		equal(last(stale).season.points, 0, "last season's points were kept on join")
		clock = NOW
		local kept = join("kept season", function(profile: any)
			profile.feats = {
				season = {
					id = Feat.seasonId(Tower.getWeekId(NOW)),
					points = 500,
					claimed = 2,
					dayId = math.floor(NOW / 86400),
					today = 50,
				},
			}
		end)
		equal(last(kept).season.points, 500, "this season's points on join")
		equal(last(kept).season.claimed, 2, "this season's claims on join")
		equal(last(kept).season.today, 50, "today's points on join")
		equal(TIER > 0, true, "tier points")
	end

	-- Leaving releases the save section and clears the state.
	do
		local count = #released
		Players.PlayerRemoving.fire(novice)
		equal(#released, count + 1, "leaving did not release the save section")
		equal(released[#released], "feats", "released section")
		local profile = Schema.createDefault()
		profile.feats = "untouched"
		sectionWriters.feats(novice, profile)
		equal(profile.feats, "untouched", "the writer wrote for a player who left")
		local gems = granted.gems
		Progress.reach(novice, "story", 125)
		send(novice, Actions.Claim, "story")
		equal(granted.gems, gems, "a player who left was paid")
	end
end

-- Hooks and panel -------------------------------------------------------------------------------------------
do
	local hooks = {
		["src/ServerScriptService/Storyline/StorylineService.server.luau"] = 'FeatProgress.reach(player, "hard", stageIndex)',
		["src/ServerScriptService/Tower.server.luau"] = 'FeatProgress.reach(player, "tower", floor)',
		["src/ServerScriptService/Rebirth/RebirthService.luau"] = 'FeatProgress.reach(player, "seals", save.daoSeals)',
		["src/ServerScriptService/Duels.server.luau"] = 'FeatProgress.add(player, "duel", 1)',
		["src/ServerScriptService/BossRush.server.luau"] = 'FeatProgress.add(player, "rush", 1)',
		["src/ServerScriptService/SignIn/SignIn.server.luau"] = 'FeatProgress.reach(player, "signin", save.count)',
		["src/ServerScriptService/Expedition/Expedition.server.luau"] = 'FeatProgress.add(player, "expedition", 1)',
	}
	for path, call in hooks do
		check(string.find(fs.readFile(path), call, 1, true) ~= nil, `{path} does not call {call}`)
	end
	-- Weekly tasks: every counted task has exactly one place that counts it.
	local weeklyHooks = {
		storyWin = "src/ServerScriptService/Storyline/StorylineService.server.luau",
		floor = "src/ServerScriptService/Tower.server.luau",
		duel = "src/ServerScriptService/Duels.server.luau",
		rush = "src/ServerScriptService/BossRush.server.luau",
		summon = "src/ServerScriptService/Summoning/SummoningService.server.luau",
		raid = "src/ServerScriptService/Raid.server.luau",
		realm = "src/ServerScriptService/Realm.server.luau",
		demon = "src/ServerScriptService/Duels.server.luau",
	}
	for _, weekly in Feat.Tasks do
		if not weekly.chest then
			local path = weeklyHooks[weekly.id]
			check(path ~= nil, `weekly task {weekly.id} has no hook`)
			if path then
				local _, count = string.gsub(fs.readFile(path), `FeatProgress%.add%(player, "{weekly.id}",`, "")
				equal(count, 1, `{path}: FeatProgress.add calls for {weekly.id}`)
			end
		end
	end
	-- Season: every source has exactly one place that counts it.
	local seasonHooks = weeklyHooks
	for _, source in Feat.SeasonSources do
		local path = seasonHooks[source.id]
		check(path ~= nil, `season source {source.id} has no hook`)
		if path then
			local _, count = string.gsub(fs.readFile(path), `FeatProgress%.add%(player, "{source.id}",`, "")
			equal(count, 1, `{path}: FeatProgress.add calls for {source.id}`)
		end
	end
	local hook = fs.readFile("src/ServerScriptService/Feats/FeatProgress.luau")
	check(
		string.find(hook, "require(", 1, true) == nil,
		"FeatProgress requires something (it must stay dependency-free)"
	)

	local panel = fs.readFile("src/StarterPlayer/StarterPlayerScripts/FeatUI.client.luau")
	check(string.find(panel, "ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets", 1, true) ~= nil, "panel: safe insets")
	check(
		string.find(panel, "actionRemote:FireServer(Actions.Claim, track.id)", 1, true) ~= nil,
		"panel: claim payload"
	)
	check(
		string.find(panel, "actionRemote:FireServer(Actions.ClaimWeekly, weekly.id)", 1, true) ~= nil,
		"panel: weekly claim payload"
	)
	check(
		string.find(panel, "actionRemote:FireServer(Actions.ClaimSeason)", 1, true) ~= nil,
		"panel: season claim payload"
	)
	local _, fires = string.gsub(panel, "FireServer%(", "")
	local _, named = string.gsub(panel, "actionRemote:FireServer%(Actions%.%a+[,%)]", "")
	equal(fires, named, "panel: a FireServer call does not start with an action name")
	local tower = fs.readFile("src/StarterPlayer/StarterPlayerScripts/TowerUI.client.luau")
	check(string.find(tower, 'PanelRouter.opener(featButton, "Feats")', 1, true) ~= nil, "no Feats opener")
	equal(Remotes.PANEL_NAME, "Feats", "panel name")
end

if #failures > 0 then
	for index, failure in failures do
		if index > 40 then
			break
		end
		print("FAIL " .. failure)
	end
	print(`feats: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`feats: {#Feat.Tracks} tracks, {totalGems} Gems and {totalEdicts} Edicts in all, {checks} checks`)
print("feats: OK")
