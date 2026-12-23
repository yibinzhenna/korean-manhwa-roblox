--[[
	Headless test of Weekly Climb (run with Lune from the repo root):

	  lune run tools/verify/tower.luau

	Loads the real modules from source (TowerConfig, TowerRemotes, StorylineConfig, BattleConfig, ProfileSchema
	and everything they require) and runs the real src/ServerScriptService/Tower.server.luau against fake
	services, a fake clock and a fake arena bridge. Checks:

	  * week id: Monday 00:00 UTC anchor, integer weeks, reset time;
	  * lazy reset: a stored weekId that is not the current one zeroes the climb, the same week keeps it, on
	    load and on every attempt, and nothing resets without a request;
	  * old saves: a profile with no `tower` key, or a malformed one, comes out of the real
	    ProfileSchema.migrate as { highestFloorThisWeek = 0, weekId = 0 } with the version unchanged, and the
	    server loads it cleanly;
	  * the server ignores any floor the client sends (always highest + 1), enforces the attempt cooldown on
	    its own clock, refuses a second fight while one runs, and pays only on a win;
	  * floor enemy power rises on every floor and is never under the comparable story stage;
	  * weekly trial: one per week by week id, rotating through all of them, stats follow its multipliers on
	    every floor, power stays within TRIAL_POWER_MIN..MAX of the base floor, and the server fights it;
	  * reward math, and every floor's reward <= the comparable story stage's reward in every currency.

	The panel and the live remotes are covered by smoke.luau.
]]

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

-- Stand-ins for the two server modules the Tower script calls into; everything else is the real source.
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

local Tower = load(ReplicatedStorage.Shared.TowerConfig)
local Remotes = load(ReplicatedStorage.Shared.TowerRemotes)
local Storyline = load(ReplicatedStorage.Shared.StorylineConfig)
local Battle = load(ReplicatedStorage.BattleConfig)
local Heroes = load(ReplicatedStorage.HeroRoster)
local Sprites = load(ReplicatedStorage.HeroSpriteAssets)
local Techniques = load(ReplicatedStorage.Shared.Techniques)
local Schema = load(ServerScriptService.Persistence.ProfileSchema)

local WEEK = 604800
-- Wednesday 2026-12-09 12:00:00 UTC.
local NOW = 1796817600
local THIS_WEEK = Tower.getWeekId(NOW)

-- Week id ---------------------------------------------------------------------------------------------------
equal(Tower.SECONDS_PER_WEEK, WEEK, "SECONDS_PER_WEEK")
equal(os.date("!%A %Y-%m-%d %H:%M:%S", Tower.WEEK_EPOCH), "Monday 1970-01-05 00:00:00", "WEEK_EPOCH")
equal(Tower.getWeekId(Tower.WEEK_EPOCH), 0, "week id at the anchor")
equal(Tower.getWeekId(Tower.WEEK_EPOCH + WEEK - 1), 0, "week id one second before the first reset")
equal(Tower.getWeekId(Tower.WEEK_EPOCH + WEEK), 1, "week id at the first reset")
equal(Tower.getWeekId(0), 0, "week id before the anchor")
equal(THIS_WEEK, (NOW - Tower.WEEK_EPOCH) // WEEK, "week id now")
equal(THIS_WEEK % 1, 0, "week id is an integer")
equal(Tower.getWeekId(NOW + 0.75), THIS_WEEK, "week id of a fractional clock")
do
	local monday = Tower.WEEK_EPOCH + THIS_WEEK * WEEK
	equal(os.date("!%A %H:%M:%S", monday), "Monday 00:00:00", "the week starts")
	equal(Tower.getWeekId(monday), THIS_WEEK, "week id on Monday 00:00:00 UTC")
	equal(Tower.getWeekId(monday - 1), THIS_WEEK - 1, "week id on Sunday 23:59:59 UTC")
	equal(Tower.getWeekId(monday + WEEK - 1), THIS_WEEK, "week id on the next Sunday 23:59:59 UTC")
	equal(Tower.getResetTime(NOW), monday + WEEK, "reset time")
	equal(Tower.getResetTime(monday), monday + WEEK, "reset time on the boundary")
	equal(Tower.getWeekId(Tower.getResetTime(NOW)), THIS_WEEK + 1, "week id at the reset time")
	local previous = Tower.getWeekId(monday - 3 * WEEK)
	for day = -20, 20 do
		local id = Tower.getWeekId(monday + day * 86400)
		check(id == previous or id == previous + 1, `week id jumps on day {day}`)
		equal(id, THIS_WEEK + day // 7, `week id {day} days from Monday`)
		previous = id
	end
end

-- Save: defaults, sanitize, rollover ----------------------------------------------------------------------
local function isDefault(save: any): boolean
	if type(save) ~= "table" then
		return false
	end
	local keys = 0
	for _ in save do
		keys += 1
	end
	return keys == 3 and save.highestFloorThisWeek == 0 and save.weekId == 0 and save.lastWeekFloor == 0
end
check(isDefault(Tower.defaultSave()), "defaultSave is not { highestFloorThisWeek = 0, weekId = 0, lastWeekFloor = 0 }")
check(Tower.defaultSave() ~= Tower.defaultSave(), "defaultSave returns a shared table")

local MALFORMED: { any } = {
	false,
	true,
	0,
	7,
	"tower",
	{},
	{ 1, 2 },
	{ weekId = THIS_WEEK },
	{ highestFloorThisWeek = 5 },
	{ highestFloorThisWeek = "5", weekId = THIS_WEEK },
	{ highestFloorThisWeek = 5, weekId = "now" },
	{ highestFloorThisWeek = 0 / 0, weekId = THIS_WEEK },
	{ highestFloorThisWeek = math.huge, weekId = THIS_WEEK },
	{ highestFloorThisWeek = 5, weekId = 0 / 0 },
	{ highestFloorThisWeek = 5, weekId = math.huge },
	{ highestFloorThisWeek = 5, weekId = -3 },
	{ highestFloorThisWeek = 5, weekId = 0 },
	{ highestFloorThisWeek = 5, weekId = THIS_WEEK + 0.5 },
	{ highestFloorThisWeek = 5, weekId = THIS_WEEK + 1 }, -- a week that has not begun
	{ highestFloorThisWeek = {}, weekId = {} },
}
check(isDefault(Tower.sanitize(nil, NOW)), "sanitize(nil) is not the defaults")
for index, bad in MALFORMED do
	check(isDefault(Tower.sanitize(bad, NOW)), `sanitize of malformed value {index} is not the defaults`)
end
do
	local kept = Tower.sanitize({ highestFloorThisWeek = 12, weekId = THIS_WEEK, extra = "x" }, NOW)
	equal(kept.highestFloorThisWeek, 12, "sanitize keeps a valid floor")
	equal(kept.weekId, THIS_WEEK, "sanitize keeps a valid week")
	equal(kept.extra, nil, "sanitize drops unknown keys")
	equal(
		Tower.sanitize({ highestFloorThisWeek = 1e9, weekId = THIS_WEEK }, NOW).highestFloorThisWeek,
		Tower.FLOOR_COUNT,
		"floor above the summit"
	)
	equal(
		Tower.sanitize({ highestFloorThisWeek = -4, weekId = THIS_WEEK }, NOW).highestFloorThisWeek,
		0,
		"negative floor"
	)
	equal(
		Tower.sanitize({ highestFloorThisWeek = 3.9, weekId = THIS_WEEK }, NOW).highestFloorThisWeek,
		3,
		"fractional floor"
	)
	local old = Tower.sanitize({ highestFloorThisWeek = 9, weekId = THIS_WEEK - 2 }, NOW)
	equal(old.highestFloorThisWeek, 9, "sanitize alone does not reset an older week")
	equal(old.weekId, THIS_WEEK - 2, "sanitize alone does not restamp an older week")

	-- Lazy reset.
	local same = { highestFloorThisWeek = 12, weekId = THIS_WEEK }
	equal(Tower.rollover(same, NOW), false, "rollover in the same week")
	equal(same.highestFloorThisWeek, 12, "same week keeps the floor")
	equal(same.weekId, THIS_WEEK, "same week keeps the week id")
	equal(Tower.rollover(same, Tower.getResetTime(NOW) - 1), false, "rollover one second before the reset")
	equal(same.highestFloorThisWeek, 12, "floor one second before the reset")
	equal(Tower.rollover(same, Tower.getResetTime(NOW)), true, "rollover at the reset")
	equal(same.highestFloorThisWeek, 0, "a new week zeroes the floor")
	equal(same.weekId, THIS_WEEK + 1, "a new week stamps the current week id")
	equal(Tower.rollover(same, Tower.getResetTime(NOW)), false, "second rollover in the new week")
	local stale = { highestFloorThisWeek = 40, weekId = THIS_WEEK - 5 }
	equal(Tower.rollover(stale, NOW), true, "rollover of a save five weeks old")
	equal(stale.highestFloorThisWeek, 0, "five weeks old: floor")
	equal(stale.weekId, THIS_WEEK, "five weeks old: week id")
	local fresh = Tower.defaultSave()
	equal(Tower.rollover(fresh, NOW), true, "rollover of a default save")
	equal(fresh.highestFloorThisWeek, 0, "default save after rollover: floor")
	equal(fresh.weekId, THIS_WEEK, "default save after rollover: week id")
end

-- Old saves through the real ProfileSchema.migrate ------------------------------------------------------
clock = NOW
do
	check(isDefault(Schema.createDefault().tower), "a new profile's tower is not the defaults")

	-- An old-shape save: a full profile from before this feature, i.e. with no `tower` key at all.
	local oldSave = Schema.createDefault()
	oldSave.tower = nil
	oldSave.lastSeen = NOW - 3600
	local migrated, writable = Schema.migrate(oldSave)
	equal(writable, true, "old save without `tower` is writable")
	equal(migrated.version, Schema.VERSION, "old save without `tower`: version")
	equal(Schema.VERSION, 1, "ProfileSchema.VERSION (no version bump)")
	check(
		type(migrated.tower) == "table" and isDefault(migrated.tower),
		"old save without `tower` did not load as the defaults"
	)
	for key, value in oldSave do
		check(migrated[key] ~= nil, `old save without \`tower\`: key {key} was lost`)
		if type(value) ~= "table" then
			equal(migrated[key], value, `old save without \`tower\`: key {key}`)
		end
	end
	for key in migrated do
		check(key == "tower" or oldSave[key] ~= nil, `old save without \`tower\`: unexpected new key {key}`)
	end
	-- Loading it a second time changes nothing.
	check(isDefault((Schema.migrate(migrated)).tower), "second load of an old save is not the defaults")

	check(isDefault((Schema.migrate({})).tower), "an empty stored profile does not get the tower defaults")
	check(isDefault((Schema.migrate(nil)).tower), "a missing stored profile does not get the tower defaults")

	for index, bad in MALFORMED do
		local profile = Schema.createDefault()
		profile.tower = bad
		local result, ok = Schema.migrate(profile)
		check(
			ok == true and isDefault(result.tower),
			`profile with malformed tower value {index} did not load as the defaults`
		)
	end

	local valid = Schema.createDefault()
	valid.tower = { highestFloorThisWeek = 8, weekId = THIS_WEEK }
	local result = Schema.migrate(valid)
	equal(result.tower.highestFloorThisWeek, 8, "migrate keeps a valid floor")
	equal(result.tower.weekId, THIS_WEEK, "migrate keeps a valid week")
end

-- Floors: enemies --------------------------------------------------------------------------------------
check(Tower.FLOOR_COUNT >= 10, "the tower has fewer than 10 floors")
check(
	Tower.FLOOR_COUNT + Tower.STORY_STAGE_OFFSET <= Storyline.STAGE_COUNT,
	"the top floor maps past the last Storyline stage"
)
do
	local previousPower = 0
	local previousStage = 0
	for floor = 1, Tower.FLOOR_COUNT do
		local enemy = Tower.floorEnemy(floor)
		equal(enemy.floor, floor, `floor {floor}: floor`)
		equal(enemy.storyStage, floor + Tower.STORY_STAGE_OFFSET, `floor {floor}: comparable stage`)
		equal(enemy.storyStage, Tower.comparableStage(floor), `floor {floor}: comparableStage`)
		check(enemy.storyStage > previousStage, `floor {floor}: comparable stage does not rise`)
		previousStage = enemy.storyStage
		equal(#enemy.templates, Battle.MAX_SQUAD, `floor {floor}: squad size`)
		local power = 0
		for slot, template in enemy.templates do
			power += Battle.unitPower(template)
			check(template.hp >= 1 and template.atk >= 1 and template.def >= 0, `floor {floor} slot {slot}: bad stats`)
			check(
				Battle.Mobs[template.id] ~= nil,
				`floor {floor} slot {slot}: {tostring(template.id)} is not an existing mob`
			)
		end
		equal(enemy.power, power, `floor {floor}: power is the squad's unit power`)
		check(
			enemy.power > previousPower,
			`floor {floor}: enemy power {enemy.power} is not above floor {floor - 1}'s {previousPower}`
		)
		check(
			previousPower == 0 or enemy.power >= previousPower * Tower.MIN_POWER_STEP - 1,
			`floor {floor}: enemy power rises by less than MIN_POWER_STEP`
		)
		local story = Storyline.recommendedPower(enemy.storyStage)
		check(
			enemy.power >= story * Tower.POWER_MARGIN,
			`floor {floor}: enemy power {enemy.power} is under {Tower.POWER_MARGIN}x stage {enemy.storyStage}'s {story}`
		)
		previousPower = enemy.power
		local again = Tower.floorEnemy(floor)
		equal(again.power, enemy.power, `floor {floor}: floorEnemy is not deterministic`)
	end
	equal(Tower.floorEnemy(0).floor, 1, "floor 0 clamps to 1")
	equal(Tower.floorEnemy(-9).floor, 1, "a negative floor clamps to 1")
	equal(Tower.floorEnemy(1e9).floor, Tower.FLOOR_COUNT, "a floor past the summit clamps to it")
	equal(Tower.floorEnemy(0 / 0).floor, 1, "a NaN floor clamps to 1")
	equal(Tower.floorEnemy(2.9).floor, 2, "a fractional floor is floored")
	for _, id in Tower.PLACEHOLDER_TOWER_MOBS do
		check(Battle.Mobs[id] ~= nil, `placeholder mob {id} is not an existing BattleConfig mob`)
	end
end

-- Weekly trial -------------------------------------------------------------------------------------------
do
	local count = #Tower.Trials
	check(count >= 3, "fewer than 3 weekly trials")
	local ids = {}
	for index, trial in Tower.Trials do
		check(type(trial.id) == "string" and #trial.id > 0 and not ids[trial.id], `trial {index}: bad or repeated id`)
		ids[trial.id] = true
		check(type(trial.name) == "string" and #trial.name > 0, `trial {trial.id}: no name`)
		check(type(trial.text) == "string" and #trial.text >= 20 and #trial.text <= 90, `trial {trial.id}: text length`)
		local changed = false
		for _, stat in { "hp", "atk", "def", "spd" } do
			local value = trial[stat]
			check(type(value) == "number" and value >= 0.5 and value <= 2, `trial {trial.id}: {stat} out of 0.5..2`)
			changed = changed or value ~= 1
		end
		check(changed, `trial {trial.id} changes nothing`)
	end

	-- Rotation: the week id alone picks the trial, one after another, every trial once per cycle.
	for offset = 0, count * 2 - 1 do
		local week = THIS_WEEK + offset
		equal(Tower.weekTrial(week), Tower.Trials[(week % count) + 1], `week {week}: trial`)
		check(Tower.weekTrial(week) ~= Tower.weekTrial(week + 1), `weeks {week} and {week + 1} share a trial`)
		equal(Tower.weekTrial(week), Tower.weekTrial(week + count), `week {week}: the cycle does not repeat`)
	end
	equal(
		Tower.weekTrial(Tower.getWeekId(NOW)),
		Tower.weekTrial(Tower.getWeekId(Tower.getResetTime(NOW) - 1)),
		"trial within a week"
	)
	check(
		Tower.weekTrial(Tower.getWeekId(NOW)) ~= Tower.weekTrial(Tower.getWeekId(Tower.getResetTime(NOW))),
		"the trial does not change at the weekly reset"
	)
	for _, odd in { 0, -3, 0 / 0, math.huge, 2.7 } do
		check(ids[Tower.weekTrial(odd).id], `weekTrial({tostring(odd)}) is not a trial`)
	end

	local bandEnds = { 15, 30, 44, 58, 72, 86, 100 }
	local campaign = load(ReplicatedStorage.Shared.TowerCampaignConfig)
	local order = 1
	for floor = 1, Tower.FLOOR_COUNT do
		if floor > bandEnds[order] then
			order += 1
		end
		local world, first, last = Tower.encounterBand(floor)
		equal(world, campaign.Worlds[order].name, `floor {floor}: Manhwa world`)
		equal(first, (bandEnds[order - 1] or 0) + 1, `floor {floor}: first floor in the world`)
		equal(last, bandEnds[order], `floor {floor}: last floor in the world`)
	end

	-- Every floor under every trial preserves its combat profile and uses an uploaded world roster identity.
	for week = THIS_WEEK, THIS_WEEK + count - 1 do
		local trial = Tower.weekTrial(week)
		local previousPower = 0
		for floor = 1, Tower.FLOOR_COUNT do
			local base = Tower.floorEnemy(floor)
			local enemy = Tower.weekEnemy(floor, week)
			local sameWeek = Tower.weekEnemy(floor, week + count)
			local world = Tower.encounterBand(floor)
			equal(enemy.floor, floor, `{trial.id} floor {floor}: floor`)
			equal(#enemy.templates, #base.templates, `{trial.id} floor {floor}: squad size`)
			local power = 0
			for slot, template in enemy.templates do
				local from = base.templates[slot]
				local context = `{trial.id} floor {floor} slot {slot}`
				local id = string.match(template.id, "^weekly_tower_(char_%d%d%d%d)_%d+$")
				local hero = id and Heroes.getHero(id)
				check(hero ~= nil, `{context}: namespaced roster foe`)
				if hero then
					equal(hero.series, world, `{context}: foe belongs to this world`)
					equal(template.name, hero.name, `{context}: canonical foe name`)
					equal(
						Sprites.GetExactKey(template.name),
						hero.artKey,
						`{context}: the Arena resolves the uploaded art`
					)
					check(Sprites.Sprites[hero.artKey] ~= nil, `{context}: art is uploaded`)
				end
				equal(template.id, sameWeek.templates[slot].id, `{context}: foe does not change between trial cycles`)
				equal(template.faction, from.faction, `{context}: combat faction`)
				equal(template.weapon, from.weapon, `{context}: combat weapon`)
				equal(template.role, from.role, `{context}: combat role`)
				equal(Techniques.get(template.id, false), Techniques.get(from.id, false), `{context}: no new technique`)
				equal(
					template.hp,
					math.max(1, math.floor(from.hp * trial.hp)),
					`{trial.id} floor {floor} slot {slot}: hp`
				)
				equal(
					template.atk,
					math.max(1, math.floor(from.atk * trial.atk)),
					`{trial.id} floor {floor} slot {slot}: atk`
				)
				equal(template.def, math.floor(from.def * trial.def), `{trial.id} floor {floor} slot {slot}: def`)
				equal(
					template.spd,
					math.max(1, math.floor(from.spd * trial.spd)),
					`{trial.id} floor {floor} slot {slot}: spd`
				)
				power += Battle.unitPower(template)
			end
			equal(enemy.power, power, `{trial.id} floor {floor}: power`)
			check(
				power >= base.power * Tower.TRIAL_POWER_MIN and power <= base.power * Tower.TRIAL_POWER_MAX,
				`{trial.id} floor {floor}: power {power} is outside the band around {base.power}`
			)
			check(power > previousPower, `{trial.id} floor {floor}: power does not rise`)
			previousPower = power
		end
	end
	local base = Tower.floorEnemy(7)
	Tower.weekEnemy(7, THIS_WEEK)
	equal(Tower.floorEnemy(7).templates[1].id, base.templates[1].id, "Sect Trials keeps its original squad")
	equal(Tower.floorEnemy(7).power, base.power, "weekEnemy preserves the base floor's power")

	local function fight(templates, lineup, salt)
		local enemies = Battle.buildSquad(templates, 1)
		for slot, unit in enemies do
			unit.side, unit.uid, unit.isBoss = "enemy", `e{slot}`, false
		end
		local battle = Battle.newBattle(Battle.buildSquad(lineup, 1), enemies)
		local state = salt
		local function random()
			state = (state * 48271) % 2147483647
			return state / 2147483647
		end
		for round = 1, Battle.STORY_ROUND_CAP do
			battle.round = round
			for _, actor in Battle.turnOrder(battle) do
				Battle.act(battle, actor, random)
				if Battle.outcome(battle) then
					break
				end
			end
			if Battle.outcome(battle) then
				break
			end
		end
		local remaining = {}
		for _, unit in battle.units do
			table.insert(remaining, `{unit.hp}/{unit.energy}`)
		end
		return Battle.outcome(battle) or "timeout", battle.round, table.concat(remaining, ",")
	end

	local LineupBattleSquad = load(ServerScriptService.Lineup.LineupBattleSquad)
	for _, floor in { 1, 15, 16, 30, 31, 44, 45, 58, 59, 72, 73, 86, 87, 100 } do
		local heroStats = {}
		for _, id in Heroes.RIFT_STARTERS do
			heroStats[id] = Heroes.computeStats(id, floor * 2, 5)
		end
		local lineup = LineupBattleSquad.build(Heroes.RIFT_STARTERS, heroStats)
		for week = THIS_WEEK, THIS_WEEK + count - 1 do
			local trial = Tower.weekTrial(week)
			local updated = Tower.weekEnemy(floor, week)
			local baseline = Tower.floorEnemy(floor).templates
			for _, unit in baseline do
				unit.hp = math.max(1, math.floor(unit.hp * trial.hp))
				unit.atk = math.max(1, math.floor(unit.atk * trial.atk))
				unit.def = math.max(0, math.floor(unit.def * trial.def))
				unit.spd = math.max(1, math.floor(unit.spd * trial.spd))
			end
			local outcome, rounds, remaining = fight(baseline, lineup, floor * 7919)
			local newOutcome, newRounds, newRemaining = fight(updated.templates, lineup, floor * 7919)
			equal(newOutcome, outcome, `{trial.id} floor {floor}: original seeded outcome`)
			equal(newRounds, rounds, `{trial.id} floor {floor}: original round count`)
			equal(newRemaining, remaining, `{trial.id} floor {floor}: original final HP and Energy`)
		end
	end

	-- Rewards do not depend on the week.
	local config = fs.readFile("src/ReplicatedStorage/Shared/TowerConfig.luau")
	check(
		string.find(config, "function TowerConfig.floorReward(floor: number)", 1, true) ~= nil,
		"floorReward takes a week"
	)
	local panel = fs.readFile("src/StarterPlayer/StarterPlayerScripts/TowerUI.client.luau")
	check(
		string.find(panel, "TowerConfig.weekTrial(s.weekId)", 1, true) ~= nil,
		"the panel does not show the week's trial"
	)
	for _, trial in Tower.Trials do
		check(string.find(panel, `\n\t{trial.id} = Colors.`, 1, true) ~= nil, `missing accent for the {trial.id} trial`)
	end
	check(
		string.find(panel, "TRIAL_ACCENTS[trial.id] or Colors.SystemCyan", 1, true) ~= nil
			and string.find(panel, "fill.BackgroundColor3 = accent", 1, true) ~= nil
			and string.find(panel, "trialBorder.Color = accent", 1, true) ~= nil,
		"the active trial's accent does not reach the Weekly Climb progress meter and trial card"
	)
	check(
		string.find(panel, "TowerConfig.weekEnemy(nextFloor, s.weekId)", 1, true) ~= nil,
		"the panel does not show the trial's enemy power"
	)
	local server = fs.readFile("src/ServerScriptService/Tower.server.luau")
	check(
		string.find(server, "TowerConfig.weekEnemy(floor, weekId)", 1, true) ~= nil,
		"the server does not fight the week's trial squad"
	)
end

-- Floors: rewards and the story cap --------------------------------------------------------------------
local CURRENCIES = { "coins", "gems", "edicts", "spiritIron" }
do
	local weekTotal = { coins = 0, gems = 0, edicts = 0, spiritIron = 0 }
	local storyTotal = { coins = 0, gems = 0, edicts = 0, spiritIron = 0 }
	local capped = 0
	local previous: any = nil
	for floor = 1, Tower.FLOOR_COUNT do
		local reward = Tower.floorReward(floor)
		local formula = Tower.floorFormula(floor)
		local stage = Storyline.getStage(Tower.comparableStage(floor))
		check(stage ~= nil, `floor {floor}: no comparable story stage`)
		local story = stage.rewards
		local cap = Tower.storyReward(Tower.comparableStage(floor))
		local keys = 0
		for _ in reward do
			keys += 1
		end
		equal(keys, #CURRENCIES, `floor {floor}: reward currencies`)
		for _, currency in CURRENCIES do
			local amount = reward[currency]
			local storyAmount = story[currency] or 0
			equal(cap[currency], storyAmount, `floor {floor}: storyReward {currency}`)
			check(
				type(amount) == "number" and amount % 1 == 0 and amount >= 0,
				`floor {floor}: {currency} reward {tostring(amount)} is not a whole number >= 0`
			)
			-- The cap: never more than the comparable story stage pays.
			check(
				amount <= storyAmount,
				`floor {floor}: {currency} reward {amount} is above stage {stage.index}'s {storyAmount}`
			)
			equal(amount, math.min(formula[currency], storyAmount), `floor {floor}: {currency} = min(formula, story)`)
			if formula[currency] > storyAmount then
				capped += 1
			end
			if previous then
				check(
					currency == "edicts" or amount >= previous[currency],
					`floor {floor}: {currency} reward falls below floor {floor - 1}'s`
				)
			end
			weekTotal[currency] += amount
			storyTotal[currency] += storyAmount
		end
		check(reward.coins > 0 and reward.gems > 0 and reward.spiritIron > 0, `floor {floor}: pays nothing`)
		check(#Tower.formatReward(reward) > 0, `floor {floor}: empty reward text`)
		previous = reward
	end
	-- A whole fresh week pays less than the story stages it is held against paid once.
	for _, currency in CURRENCIES do
		check(
			weekTotal[currency] <= storyTotal[currency],
			`a full week pays {weekTotal[currency]} {currency}, above the story's {storyTotal[currency]}`
		)
	end
	check(capped > 0, "the story cap never binds; the test would not notice it missing")

	equal(Tower.floorFormula(1).coins, 600, "floor 1 formula coins")
	equal(Tower.floorFormula(1).gems, 15, "floor 1 formula gems")
	equal(Tower.floorFormula(1).spiritIron, 45, "floor 1 formula spirit iron")
	equal(Tower.floorFormula(1).edicts, 0, "floor 1 formula edicts")
	equal(Tower.floorFormula(10).edicts, 1, "floor 10 formula edicts")
	equal(Tower.floorFormula(10).coins, math.floor(600 * 1.09 ^ 9), "floor 10 formula coins")
	equal(Tower.floorFormula(10).spiritIron, 90, "floor 10 formula spirit iron")
	equal(
		Tower.formatReward({ coins = 600, gems = 15, edicts = 1, spiritIron = 45 }),
		"600 Coins · 15 Gems · 1 Ticket",
		"formatReward"
	)
	equal(
		Tower.formatReward({ coins = 5, gems = 0, edicts = 2, spiritIron = 0 }),
		"5 Coins · 2 Tickets",
		"formatReward without gems"
	)
end

-- Attempt rules (pure) -----------------------------------------------------------------------------------
do
	local save = { highestFloorThisWeek = 4, weekId = THIS_WEEK }
	equal(Tower.nextFloor(save), 5, "nextFloor")
	for _, sent in { 1, 4, 5, 6, 99, -1, 0 / 0, math.huge, "99", {}, true } do
		local floor, refusal = Tower.planAttempt(save, nil, NOW, sent)
		equal(floor, 5, `planAttempt with client floor {tostring(sent)}`)
		equal(refusal, nil, `planAttempt refusal with client floor {tostring(sent)}`)
	end
	local cooldown = Tower.ATTEMPT_COOLDOWN_SECONDS
	check(cooldown >= 1, "the attempt cooldown is under a second")
	equal(Tower.cooldownRemaining(nil, NOW), 0, "cooldown with no attempt yet")
	equal(Tower.cooldownRemaining(NOW, NOW), cooldown, "cooldown right after an attempt")
	equal(Tower.cooldownRemaining(NOW, NOW + cooldown - 1), 1, "cooldown one second before it ends")
	equal(Tower.cooldownRemaining(NOW, NOW + cooldown), 0, "cooldown when it ends")
	equal(Tower.cooldownRemaining(NOW + 500, NOW), cooldown, "a last attempt in the future cannot exceed one cooldown")
	local floor, refusal = Tower.planAttempt(save, NOW, NOW + cooldown - 1, 5)
	equal(floor, nil, "planAttempt during the cooldown")
	equal(refusal, "cooldown", "planAttempt refusal during the cooldown")
	equal((Tower.planAttempt(save, NOW, NOW + cooldown, 5)), 5, "planAttempt after the cooldown")
	local summit = { highestFloorThisWeek = Tower.FLOOR_COUNT, weekId = THIS_WEEK }
	equal(Tower.nextFloor(summit), nil, "nextFloor at the summit")
	floor, refusal = Tower.planAttempt(summit, nil, NOW, 1)
	equal(floor, nil, "planAttempt at the summit")
	equal(refusal, "summit", "planAttempt refusal at the summit")
end

-- Swift Ascent (pure) -------------------------------------------------------------------------------------
do
	local MARGIN = Tower.SWEEP_MARGIN
	check(MARGIN >= 1 and MARGIN == math.floor(MARGIN), "SWEEP_MARGIN is not a whole number of floors")
	local function save(highest: number, last: any): any
		return Tower.sanitize({ highestFloorThisWeek = highest, weekId = THIS_WEEK, lastWeekFloor = last }, NOW)
	end
	equal(save(3, nil).lastWeekFloor, 0, "a save without lastWeekFloor")
	for _, bad in { "40", {}, true, 0 / 0, math.huge, -math.huge } do
		equal(save(3, bad).lastWeekFloor, 0, `sanitize of lastWeekFloor {tostring(bad)}`)
	end
	equal(save(3, -9).lastWeekFloor, 0, "a negative lastWeekFloor")
	equal(save(3, 1e9).lastWeekFloor, Tower.FLOOR_COUNT, "a huge lastWeekFloor")
	equal(save(3, 41.8).lastWeekFloor, 41, "a fractional lastWeekFloor")

	-- Rollover: a climbed week becomes the mark, an idle week keeps the older one.
	local s = save(30, 12)
	Tower.rollover(s, NOW + WEEK)
	equal(s.lastWeekFloor, 30, "rollover after a climb: lastWeekFloor")
	equal(s.highestFloorThisWeek, 0, "rollover after a climb: floor")
	Tower.rollover(s, NOW + 3 * WEEK)
	equal(s.lastWeekFloor, 30, "rollover after idle weeks keeps the mark")
	Tower.rollover(s, NOW + 3 * WEEK)
	equal(s.lastWeekFloor, 30, "a second rollover in one week")

	for last = 0, Tower.FLOOR_COUNT do
		for _, highest in { 0, 1, last - MARGIN - 1, last - MARGIN, last - MARGIN + 1, last, Tower.FLOOR_COUNT } do
			if highest >= 0 and highest <= Tower.FLOOR_COUNT then
				local state = save(highest, last)
				local target = Tower.sweepTarget(state)
				local expected = if last - MARGIN >= 1 and last - MARGIN > highest then last - MARGIN else nil
				equal(target, expected, `sweepTarget at floor {highest}, last week {last}`)
				local above, reached = Tower.sweep(state)
				if expected then
					equal(above, highest, "sweep: floor climbed from")
					equal(reached, expected, "sweep: floor reached")
					equal(state.highestFloorThisWeek, expected, "sweep moves the save")
					check(expected < last, "a Swift Ascent reached last week's floor")
				else
					check(above == nil and reached == nil, "a sweep with no target returned floors")
					equal(state.highestFloorThisWeek, highest, "a refused sweep moved the save")
				end
				equal(state.lastWeekFloor, last, "a sweep changed lastWeekFloor")
				equal(Tower.sweepTarget(state), nil, "a second sweep has a target")
				local a2, r2 = Tower.sweep(state)
				check(a2 == nil and r2 == nil, "a second sweep climbed")
			end
		end
	end

	-- The reward is exactly the floors passed, each once.
	for _, range in { { 0, 1 }, { 0, 25 }, { 7, 8 }, { 12, 60 }, { 0, Tower.FLOOR_COUNT } } do
		local sum = { coins = 0, gems = 0, edicts = 0, spiritIron = 0 }
		for floor = range[1] + 1, range[2] do
			for key, amount in Tower.floorReward(floor) :: any do
				sum[key] += amount
			end
		end
		local reward = Tower.sweepReward(range[1], range[2]) :: any
		for key, amount in sum do
			equal(reward[key], amount, `sweepReward {range[1]}-{range[2]}: {key}`)
		end
	end
	for _, empty in { { 5, 5 }, { 9, 3 }, { Tower.FLOOR_COUNT, Tower.FLOOR_COUNT + 20 } } do
		for key, amount in Tower.sweepReward(empty[1], empty[2]) :: any do
			equal(amount, 0, `sweepReward {empty[1]}-{empty[2]}: {key}`)
		end
	end
	local capped = Tower.sweepReward(-50, Tower.FLOOR_COUNT + 50) :: any
	for key, amount in Tower.sweepReward(0, Tower.FLOOR_COUNT) :: any do
		equal(capped[key], amount, `sweepReward outside the tower: {key}`)
	end

	-- Sweeping only, week after week, sinks by the margin each week.
	local drift = save(40, 0)
	for week = 1, 3 do
		Tower.rollover(drift, NOW + week * WEEK)
		Tower.sweep(drift)
		equal(drift.highestFloorThisWeek, 40 - week * MARGIN, `sweep-only week {week}`)
	end
end

-- The real server script ------------------------------------------------------------------------------
do
	local source = fs.readFile("src/ServerScriptService/Tower.server.luau")
	for _, banned in { "MarketplaceService", "GamePass", "DeveloperProduct", "ProcessReceipt", "Robux" } do
		check(string.find(source, banned, 1, true) == nil, `Tower.server.luau mentions {banned}`)
	end
	check(
		string.find(source, "task.wait", 1, true) == nil,
		"Tower.server.luau has a timed loop; the reset must be lazy"
	)
	check(string.find(source, "while true", 1, true) == nil, "Tower.server.luau has a loop; the reset must be lazy")

	-- The Swift Ascent is not a fight: no Weekly Task or Season progress, no Herald news.
	do
		local from = string.find(source, "local function sweep(", 1, true)
		local to = string.find(source, "local handlers", 1, true)
		check(from ~= nil and to ~= nil and from < to, "Tower.server.luau has no sweep handler")
		local body = string.sub(source, from or 1, to or 1)
		check(string.find(body, "FeatProgress.add", 1, true) == nil, "a Swift Ascent adds Weekly Task progress")
		check(string.find(body, "HeraldHook", 1, true) == nil, "a Swift Ascent sends Herald news")
		check(string.find(body, "fight(", 1, true) == nil, "a Swift Ascent fights")
		local moved = string.find(body, "TowerConfig.sweep(save)", 1, true)
		local paid = string.find(body, "grantReward(", 1, true)
		check(moved ~= nil and paid ~= nil and moved < paid, "a Swift Ascent pays before the save moves")
		local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/TowerUI.client.luau")
		check(string.find(ui, "FireServer(Actions.Sweep)", 1, true) ~= nil, "the board never asks for a Swift Ascent")
		check(string.find(ui, "s.sweepFloor", 1, true) ~= nil, "the board does not read sweepFloor")
	end

	clock, ticks = NOW, 100
	luau.load(source, {
		debugName = "Tower.server",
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
	check(folder ~= nil, "the server did not create the TowerRemotes folder")
	local action = folder and folder:FindFirstChild(Remotes.ACTION)
	local sync = folder and folder:FindFirstChild(Remotes.SYNC)
	check(action and action:IsA("RemoteEvent"), "TowerAction is not a RemoteEvent")
	check(sync and sync:IsA("RemoteEvent"), "TowerSync is not a RemoteEvent")
	check(type(sectionWriters.tower) == "function", "the server did not register the `tower` save section")

	local function join(name: string, tower: any): any
		local player = { Name = name, Parent = Players }
		local profile = Schema.createDefault()
		profile.tower = tower
		profiles[player] = (Schema.migrate(profile))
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
		sectionWriters.tower(player, profile)
		return profile.tower
	end
	local function totalGranted(): number
		return granted.coins + granted.gems + granted.edicts + granted.spiritIron
	end
	local COOLDOWN = Tower.ATTEMPT_COOLDOWN_SECONDS

	-- Load: an old save with no `tower` key.
	local old = join("old save", nil)
	local snapshot = last(old)
	check(snapshot ~= nil, "no sync after an old save loaded")
	equal(snapshot.highestFloorThisWeek, 0, "old save on load: floor")
	equal(snapshot.weekId, THIS_WEEK, "old save on load: week id")
	equal(snapshot.nextFloor, 1, "old save on load: next floor")
	equal(snapshot.resetsAt, Tower.getResetTime(NOW), "old save on load: reset time")
	equal(snapshot.cooldownEndsAt, 0, "old save on load: cooldown")
	equal(snapshot.fighting, false, "old save on load: fighting")
	equal(saved(old).weekId, THIS_WEEK, "old save written back: week id")
	equal(saved(old).highestFloorThisWeek, 0, "old save written back: floor")

	-- Load: same week keeps the floor; another week resets it.
	local same = join("same week", { highestFloorThisWeek = 6, weekId = THIS_WEEK })
	equal(last(same).highestFloorThisWeek, 6, "same week on load: floor")
	local stale = join("last week", { highestFloorThisWeek = 30, weekId = THIS_WEEK - 1 })
	equal(last(stale).highestFloorThisWeek, 0, "last week's save on load: floor")
	equal(last(stale).weekId, THIS_WEEK, "last week's save on load: week id")
	equal(saved(stale).highestFloorThisWeek, 0, "last week's save written back: floor")
	equal(#fights, 0, "a fight ran before any attempt")

	-- The client-sent floor is ignored: always highest + 1.
	for _, sent in { 99, 1, 6, -5, "50", { floor = 80 }, 0 / 0 } do
		local before = last(same).highestFloorThisWeek
		local fought = #fights
		send(same, Remotes.Actions.Attempt, sent)
		equal(#fights, fought + 1, `attempt with client floor {tostring(sent)}: fights`)
		local fight = fights[#fights]
		equal(fight.player, same, "the fight is the caller's")
		equal(fight.stage, before + 1, `attempt with client floor {tostring(sent)}: floor fought`)
		equal(#fight.enemies, Battle.MAX_SQUAD, "enemy squad size")
		local power = 0
		for _, unit in fight.enemies do
			equal(unit.side, "enemy", "enemy side")
			equal(unit.isBoss, false, "tower enemies are not bosses")
			power += Battle.unitPower(unit)
		end
		equal(power, Tower.weekEnemy(before + 1, THIS_WEEK).power, `floor {before + 1}: power sent to the arena`)
		equal(last(same).highestFloorThisWeek, before + 1, `attempt with client floor {tostring(sent)}: new floor`)
		clock += COOLDOWN
	end
	equal(last(same).highestFloorThisWeek, 13, "seven wins from floor 6")
	equal(fights[#fights].name, "Weekly Climb", "arena uses the Weekly Climb presentation name")

	-- Rewards: exactly the capped floor rewards, granted by the server.
	do
		local expected = { coins = 0, gems = 0, edicts = 0, spiritIron = 0 }
		for floor = 7, 13 do
			for currency, amount in Tower.floorReward(floor) do
				expected[currency] += if currency == "spiritIron" then 0 else amount
			end
		end
		for _, currency in CURRENCIES do
			equal(granted[currency], expected[currency], `{currency} granted for floors 7-13`)
		end
		check(granted.edicts > 0, "floors 7-13 granted no Edict; the Edict path is untested")
		local _, notice = last(same)
		check(notice and notice.ok == true and type(notice.message) == "string", "no success notice after a win")
	end

	-- Cooldown: enforced on the server clock.
	do
		local player = join("cooldown", { highestFloorThisWeek = 2, weekId = THIS_WEEK })
		send(player, Remotes.Actions.Attempt)
		equal(last(player).highestFloorThisWeek, 3, "first attempt")
		equal(last(player).cooldownEndsAt, clock + COOLDOWN, "cooldown end after an attempt")
		local fought, paid = #fights, totalGranted()
		for _, wait in { 0, 1, COOLDOWN - 1 } do
			clock += wait - (clock - (last(player).cooldownEndsAt - COOLDOWN))
			send(player, Remotes.Actions.Attempt)
			equal(#fights, fought, `attempt {wait}s after the last one fought`)
			equal(totalGranted(), paid, `attempt {wait}s after the last one paid`)
			equal(last(player).highestFloorThisWeek, 3, `attempt {wait}s after the last one: floor`)
			local _, notice = last(player)
			check(notice and notice.ok == false, `attempt {wait}s after the last one: no refusal notice`)
		end
		-- The remote rate limit alone (no game-clock time) also drops calls.
		local sent = #sync.sent
		action.OnServerEvent.fire(player, Remotes.Actions.Refresh)
		equal(#sync.sent, sent, "a second remote call inside the rate limit was answered")
		clock = last(player).cooldownEndsAt
		send(player, Remotes.Actions.Attempt)
		equal(#fights, fought + 1, "attempt when the cooldown ends")
		equal(last(player).highestFloorThisWeek, 4, "floor after the cooldown ends")

		-- A loss or a timeout spends the cooldown and pays nothing.
		for _, outcome in { "defeat", "timeout" } do
			clock += COOLDOWN
			nextOutcome = outcome
			paid = totalGranted()
			send(player, Remotes.Actions.Attempt)
			equal(last(player).highestFloorThisWeek, 4, `{outcome}: floor`)
			equal(totalGranted(), paid, `{outcome}: paid`)
			equal(last(player).cooldownEndsAt, clock + COOLDOWN, `{outcome}: cooldown`)
		end
		-- A fight the arena refused is not an attempt.
		clock += COOLDOWN
		local before = last(player).cooldownEndsAt
		nextOutcome = nil
		send(player, Remotes.Actions.Attempt)
		equal(last(player).highestFloorThisWeek, 4, "refused by the arena: floor")
		equal(last(player).cooldownEndsAt, before, "refused by the arena: cooldown")
		equal(totalGranted(), paid, "refused by the arena: paid")
		nextOutcome = "victory"

		-- While a fight runs, nothing else is accepted and the client is told.
		fought = #fights
		duringFight = function()
			duringFight = nil
			equal(last(player).fighting, true, "snapshot during a fight")
			send(player, Remotes.Actions.Attempt, 50)
			equal(#fights, fought + 1, "a second attempt during a fight")
		end
		send(player, Remotes.Actions.Attempt)
		equal(#fights, fought + 1, "fights after a re-entrant attempt")
		equal(last(player).fighting, false, "snapshot after a fight")
		equal(last(player).highestFloorThisWeek, 5, "floor after a re-entrant attempt")
	end

	-- Bad input is dropped.
	do
		local player = join("bad input", { highestFloorThisWeek = 1, weekId = THIS_WEEK })
		local fought, sent = #fights, #sync.sent
		for _, bad in { 5, true, {}, "Attempt", "attempt ", "claim", "" } do
			send(player, bad, 3)
		end
		send(player)
		send({ Name = "stranger", Parent = Players }, Remotes.Actions.Attempt)
		equal(#fights, fought, "bad input started a fight")
		equal(#sync.sent, sent, "bad input was answered")
	end

	-- Weekend festival: the Tower festival doubles a floor's Coins and Spirit Iron, and only on its weekend.
	do
		local Festival = load(ReplicatedStorage.Shared.FestivalConfig)
		local weekend = Tower.getResetTime(NOW) - 3600
		while Festival.ofWeek(weekend).mode ~= "tower" do
			weekend += Tower.SECONDS_PER_WEEK
		end
		local base = Tower.floorReward(5)
		for _, case in
			{
				{ at = weekend, factor = 2, what = "on the Tower festival weekend" },
				{ at = weekend - Festival.LENGTH, factor = 1, what = "on a weekday of the Tower festival week" },
				{ at = weekend + Tower.SECONDS_PER_WEEK, factor = 1, what = "on another festival's weekend" },
			}
		do
			clock = case.at
			local player = join("festival", { highestFloorThisWeek = 4, weekId = Tower.getWeekId(clock) })
			local before = table.clone(granted)
			send(player, Remotes.Actions.Attempt, 5)
			equal(last(player).highestFloorThisWeek, 5, `floor 5 {case.what}`)
			equal(granted.coins - before.coins, base.coins * case.factor, `Coins {case.what}`)
			equal(granted.spiritIron - before.spiritIron, 0, `No Spirit Iron {case.what}`)
			equal(granted.gems - before.gems, base.gems, `Gems {case.what}`)
			equal(granted.edicts - before.edicts, base.edicts, `Edicts {case.what}`)
		end
		check(base.coins > 0, "floor 5 pays no Coins; the festival is untested")
	end

	-- Lazy reset on an attempt: the week turns while the player is online.
	do
		clock = NOW
		local player = join("online over the reset", { highestFloorThisWeek = 20, weekId = THIS_WEEK })
		local sent = #sync.sent
		clock = Tower.getResetTime(NOW) + 5
		equal(#sync.sent, sent, "something was sent without a request (a scheduled reset?)")
		equal(saved(player).highestFloorThisWeek, 20, "the save changed without a request")
		send(player, Remotes.Actions.Attempt, 21)
		equal(fights[#fights].stage, 1, "first attempt of a new week fights floor 1")
		equal(last(player).weekId, THIS_WEEK + 1, "week id after an attempt in a new week")
		equal(last(player).highestFloorThisWeek, 1, "floor after an attempt in a new week")
		equal(last(player).resetsAt, Tower.getResetTime(clock), "reset time in the new week")
		equal(saved(player).weekId, THIS_WEEK + 1, "saved week id in the new week")
		equal(saved(player).highestFloorThisWeek, 1, "saved floor in the new week")

		-- Refresh rolls over too, and a week that turns mid-fight does not carry the win.
		local other = join("refresh", { highestFloorThisWeek = 9, weekId = THIS_WEEK + 1 })
		equal(last(other).highestFloorThisWeek, 9, "same (new) week on load")
		clock += WEEK
		send(other, Remotes.Actions.Refresh)
		equal(last(other).highestFloorThisWeek, 0, "refresh in a later week: floor")
		equal(last(other).weekId, THIS_WEEK + 2, "refresh in a later week: week id")
		local paid = totalGranted()
		duringFight = function()
			duringFight = nil
			clock += WEEK
		end
		send(other, Remotes.Actions.Attempt)
		equal(last(other).highestFloorThisWeek, 0, "week turned mid-fight: floor")
		equal(last(other).weekId, THIS_WEEK + 3, "week turned mid-fight: week id")
		equal(totalGranted(), paid, "week turned mid-fight: paid")
	end

	-- The summit.
	do
		local player = join("summit", { highestFloorThisWeek = Tower.FLOOR_COUNT - 1, weekId = Tower.getWeekId(clock) })
		send(player, Remotes.Actions.Attempt)
		equal(fights[#fights].stage, Tower.FLOOR_COUNT, "the last floor is fought")
		equal(last(player).highestFloorThisWeek, Tower.FLOOR_COUNT, "floor at the summit")
		equal(last(player).nextFloor, nil, "next floor at the summit")
		clock += COOLDOWN
		local fought, paid = #fights, totalGranted()
		send(player, Remotes.Actions.Attempt, 1)
		equal(#fights, fought, "an attempt at the summit fought")
		equal(totalGranted(), paid, "an attempt at the summit paid")
	end

	-- Swift Ascent: no fight, every floor passed paid once, and nothing the client sends moves the target.
	do
		local Festival = load(ReplicatedStorage.Shared.FestivalConfig)
		local week = Tower.getWeekId(clock)
		local MARGIN = Tower.SWEEP_MARGIN
		local player = join("sweep", { highestFloorThisWeek = 30, weekId = week - 1 })
		equal(last(player).highestFloorThisWeek, 0, "sweep player on load: floor")
		equal(last(player).sweepFloor, 30 - MARGIN, "sweep player on load: sweepFloor")
		equal(saved(player).lastWeekFloor, 30, "sweep player written back: lastWeekFloor")
		local fought = #fights
		local before = table.clone(granted)
		send(player, Remotes.Actions.Sweep, 99)
		equal(#fights, fought, "a Swift Ascent fought")
		local snapshot, notice = last(player)
		equal(snapshot.highestFloorThisWeek, 30 - MARGIN, "floor after the Swift Ascent")
		equal(snapshot.nextFloor, 30 - MARGIN + 1, "next floor after the Swift Ascent")
		equal(snapshot.sweepFloor, nil, "sweepFloor after the Swift Ascent")
		check(notice and notice.ok == true, "the Swift Ascent notice is not ok")
		local expected = Festival.scale(clock, "tower", Tower.sweepReward(0, 30 - MARGIN)) :: any
		for key, amount in expected do
			equal(
				(granted :: any)[key] - (before :: any)[key],
				if key == "spiritIron" then 0 else amount,
				`Swift Ascent paid: {key}`
			)
		end
		equal(saved(player).highestFloorThisWeek, 30 - MARGIN, "saved floor after the Swift Ascent")

		-- Again: nothing more.
		local paid = totalGranted()
		send(player, Remotes.Actions.Sweep)
		equal(totalGranted(), paid, "a second Swift Ascent paid")
		equal(last(player).highestFloorThisWeek, 30 - MARGIN, "a second Swift Ascent moved")
		local _, refused = last(player)
		check(refused and refused.ok == false, "a second Swift Ascent was not refused")

		-- Part-way up: only the floors above the climb are paid.
		local partial = join("part sweep", { highestFloorThisWeek = 10, weekId = week, lastWeekFloor = 40 })
		equal(last(partial).sweepFloor, 40 - MARGIN, "part-way: sweepFloor")
		before = table.clone(granted)
		send(partial, Remotes.Actions.Sweep)
		expected = Festival.scale(clock, "tower", Tower.sweepReward(10, 40 - MARGIN)) :: any
		for key, amount in expected do
			equal(
				(granted :: any)[key] - (before :: any)[key],
				if key == "spiritIron" then 0 else amount,
				`part-way Swift Ascent paid: {key}`
			)
		end

		-- Nothing on offer: within the margin, or no last week.
		for index, tower in
			{
				{ highestFloorThisWeek = 0, weekId = week, lastWeekFloor = MARGIN },
				{ highestFloorThisWeek = 20, weekId = week, lastWeekFloor = 20 + MARGIN },
				{ highestFloorThisWeek = 0, weekId = week },
			} :: { any }
		do
			local none = join(`no sweep {index}`, tower)
			equal(last(none).sweepFloor, nil, `no sweep {index}: sweepFloor`)
			paid = totalGranted()
			send(none, Remotes.Actions.Sweep)
			equal(totalGranted(), paid, `no sweep {index}: paid`)
			equal(last(none).highestFloorThisWeek, tower.highestFloorThisWeek, `no sweep {index}: floor`)
		end
	end

	-- Leaving releases the save section and clears the state.
	do
		local count = #released
		Players.PlayerRemoving.fire(old)
		equal(#released, count + 1, "leaving did not release the save section")
		equal(released[#released], "tower", "released section")
		local profile = Schema.createDefault()
		profile.tower = "untouched"
		sectionWriters.tower(old, profile)
		equal(profile.tower, "untouched", "the writer wrote for a player who left")
		local fought = #fights
		send(old, Remotes.Actions.Attempt)
		equal(#fights, fought, "a player who left can still fight")
	end
end

do
	local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/TowerUI.client.luau")
	local from = assert(string.find(ui, "local shade, climb, board, closeButton = page", 1, true))
	local to = assert(string.find(ui, "local function showSubtitle", from, true))
	local festival = load(ReplicatedStorage.Shared.FestivalConfig)
	local nodes: { [string]: any } = {}
	local progressFrames: { any } = {}
	local board: any = {}
	local function add(parent: any, props: any): any
		local name = props.Name or props.name
		if name then
			nodes[name] = props
		end
		props.Parent = parent
		return props
	end
	local now = NOW
	local render, updateClock = luau.load(string.sub(ui, from, to - 1) .. [[
		return function(state)
			snapshot = state
			render()
		end, renderClock
	]], {
		debugName = "Weekly Climb presentation",
		environment = {
			UDim2 = roblox.UDim2,
			Enum = roblox.Enum,
			Instance = {
				new = function()
					local frame = {}
					table.insert(progressFrames, frame)
					return frame
				end,
			},
			page = function(name, title, _, contentHeight)
				equal(name, "Climb", "Weekly Climb route root")
				equal(title, "Weekly Climb", "Weekly Climb title")
				board.height = contentHeight
				return {}, {}, board, {}
			end,
			label = function(parent, text, props)
				props.Text = text
				return add(parent, props)
			end,
			button = function(parent, name, text, position, size)
				return add(parent, { Name = name, Text = text, Size = size, Position = position })
			end,
			WebtoonPanel = {
				frame = function(parent, props)
					props.Size, props.Position = props.size, props.position
					props.FindFirstChildWhichIsA = function()
						return nil
					end
					return add(parent, props)
				end,
			},
			InfoTip = { attach = function() end },
			Colors = {},
			Faces = {},
			TextSize = {},
			Viewport = { TOUCH_MIN = 44 },
			TowerConfig = Tower,
			FestivalConfig = festival,
			Workspace = {
				GetServerTimeNow = function()
					return now
				end,
			},
			formatDuration = tostring,
			formatNumber = tostring,
		},
	})()
	render(nil)
	equal(nodes.NextFloor.Text, "Loading progress…", "before sync the board does not invent a floor")
	equal(nodes.EncounterBand.Text, "", "before sync the board does not invent a world")
	check(not nodes.Sweep.Visible and not nodes.Attempt.AutoButtonColor, "before sync there is no ready action")

	while festival.ofWeek(now).mode ~= "tower" do
		now += Tower.SECONDS_PER_WEEK
	end
	now = festival.startTime(now) - 1
	local week = Tower.getWeekId(now)
	local state = {
		highestFloorThisWeek = 12,
		nextFloor = 13,
		weekId = week,
		resetsAt = Tower.getResetTime(now),
		cooldownEndsAt = 0,
		sweepFloor = 20,
	}
	render(state)
	equal(nodes.NextFloor.Text, "Floor 13", "next floor follows the server snapshot")
	equal(nodes.EncounterBand.Text, "The Boxer · Floors 1–15", "the initial world appears")
	equal(nodes.FloorsCleared.Text, "12 / 100 floors cleared", "progress uses the actual climb length")
	equal(
		progressFrames[2].Size,
		roblox.UDim2.fromScale(0.12, 1),
		"the progress bar uses the same cleared-floor fraction"
	)
	equal(
		nodes.EnemyPower.Text,
		`Enemy power · {Tower.weekEnemy(13, week).power}`,
		"next enemy power includes the real trial"
	)
	equal(nodes.TrialText.Text, Tower.weekTrial(week).text, "the current trial description comes from its definition")
	equal(
		nodes.NextReward.Text,
		Tower.formatReward(Tower.floorReward(13)),
		"weekday reward is the real next floor payout"
	)
	check(nodes.Sweep.Visible and nodes.Sweep.Text == "Swift Ascent to 20", "server Swift Ascent target is visible")
	check(nodes.Attempt.AutoButtonColor and nodes.Attempt.Text == "Climb to Floor 13", "ready floor is actionable")
	now += 1
	updateClock()
	equal(
		nodes.NextReward.Text,
		Tower.formatReward(festival.scale(now, "tower", Tower.floorReward(13))),
		"the reward preview changes when the festival starts without a new snapshot"
	)

	for _, width in { 284, 512 } do
		for _, name in { "Attempt", "Sweep" } do
			local action = nodes[name]
			local left = action.Position.X.Scale * width + action.Position.X.Offset
			local actionWidth = action.Size.X.Scale * width + action.Size.X.Offset
			check(left >= 0 and left + actionWidth <= width, name .. " fits the scroll width")
			check(action.Size.Y.Offset >= 44 and actionWidth >= 44, name .. " meets the touch target floor")
			check(action.Position.Y.Offset + action.Size.Y.Offset <= 185, name .. " stays near the progress card")
		end
	end
	for _, name in { "Progress", "Encounter", "Trial", "Schedule", "Festival" } do
		local card = nodes[name]
		check(card.Position.Y.Offset + card.Size.Y.Offset <= board.height, name .. " is reachable in the canvas")
	end

	state.cooldownEndsAt = now + 10
	render(state)
	check(nodes.Attempt.Text == "Rest 10s" and not nodes.Attempt.AutoButtonColor, "cooldown still controls the attempt")
	for _, nextFloor in { 1, 16, 31, 45, 59, 73, 87 } do
		state.highestFloorThisWeek, state.nextFloor = nextFloor - 1, nextFloor
		render(state)
		local world, first, last = Tower.encounterBand(nextFloor)
		equal(
			nodes.EncounterBand.Text,
			`{world} · Floors {first}–{last}`,
			"the band is based on the next floor, not the last clear"
		)
	end
	state.highestFloorThisWeek, state.nextFloor, state.sweepFloor = 100, nil, nil
	render(state)
	equal(nodes.NextFloor.Text, "Summit reached", "the 100th clear marks the summit")
	equal(nodes.EncounterBand.Text, "Solo Leveling · Floors 87–100", "summit reflects the last world")
	check(not nodes.Sweep.Visible and not nodes.Attempt.AutoButtonColor, "the summit exposes no ready climb")
end

if #failures > 0 then
	for _, failure in failures do
		print("FAIL " .. failure)
	end
	print(`tower: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(
	`tower: {Tower.FLOOR_COUNT} floors on story stages {1 + Tower.STORY_STAGE_OFFSET}-{Tower.FLOOR_COUNT + Tower.STORY_STAGE_OFFSET}, week {THIS_WEEK}, old saves load as defaults`
)
print(`tower: OK ({checks} checks)`)
