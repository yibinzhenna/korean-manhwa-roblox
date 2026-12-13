--!strict

-- Roblox badges verifier (`lune run tools/verify/badges.luau`).
--
-- Loads Shared/BadgeConfig and checks the table (unique keys and ids, one trigger each, names Roblox
-- accepts, every badge off until its id is set); runs the real Badges.server against a fake BadgeService
-- with test ids switched on (joining, Storyline progress, first counted actions, owned badges, a failing
-- Roblox, leaving mid-award); and checks the wiring.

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

local CONFIG_PATH = "src/ReplicatedStorage/Shared/BadgeConfig.luau"
local SERVER_PATH = "src/ServerScriptService/Badges/Badges.server.luau"
local STAGE_ATTRIBUTE = "StorylineHighestStage"

local function loadConfig(): any
	return luau.load(fs.readFile(CONFIG_PATH), { debugName = "BadgeConfig" })()
end

-- Rules ------------------------------------------------------------------------------------------------

local Config = loadConfig()
local storyline = fs.readFile("src/ReplicatedStorage/Shared/StorylineConfig.luau")
check(
	string.find(storyline, `StorylineConfig.STAGE_ATTRIBUTE = "{STAGE_ATTRIBUTE}"`, 1, true) ~= nil,
	"the Storyline stage attribute has another name"
)
local feats = luau.load(fs.readFile("src/ReplicatedStorage/Shared/FeatConfig.luau"), { debugName = "FeatConfig" })()
local counted: { [string]: boolean } = {}
for _, source in feats.SeasonSources do
	counted[source.id] = true
end

check(#Config.Badges >= 1, "no badges")
equal(Config.CHECK_LIMIT, 10, "CheckUserBadgesAsync takes 10 ids")
local keys: { [string]: boolean } = {}
local names: { [string]: boolean } = {}
local lastStage = 0
local joins = 0
for _, badge in Config.Badges do
	check(
		type(badge.key) == "string" and #badge.key > 0 and not keys[badge.key],
		`badge key {badge.key} is listed twice`
	)
	keys[badge.key] = true
	equal(badge.badgeId, 0, `{badge.key}: ships with an id (ids are set by the owner)`)
	equal(Config.enabled(badge), false, `{badge.key}: on without an id`)
	-- Roblox: a badge name is 3 to 50 characters, a description at most 1000.
	check(#badge.name >= 3 and #badge.name <= 50, `{badge.key}: name length`)
	check(not names[badge.name], `{badge.key}: name {badge.name} is used twice`)
	names[badge.name] = true
	check(#badge.description >= 1 and #badge.description <= 1000, `{badge.key}: description length`)
	local triggers = (if badge.join then 1 else 0) + (if badge.stage then 1 else 0) + (if badge.metric then 1 else 0)
	equal(triggers, 1, `{badge.key}: triggers`)
	if badge.join then
		joins += 1
	end
	if badge.stage then
		check(badge.stage == math.floor(badge.stage) and badge.stage > lastStage, `{badge.key}: stages do not rise`)
		lastStage = badge.stage
		check(
			string.find(badge.description, `stage {badge.stage}`, 1, true) ~= nil,
			`{badge.key}: the description does not name stage {badge.stage}`
		)
	end
	if badge.metric then
		check(counted[badge.metric], `{badge.key}: nothing counts {badge.metric}`)
	end
end
equal(joins, 1, "join badges")
-- feats.luau checks the last story feat is the last stage.
local storyFeat = feats.get("story").thresholds
local stageCount = storyFeat[#storyFeat]
check(
	stageCount ~= nil and lastStage == stageCount,
	`the last story badge is stage {lastStage}, the story has {stageCount}`
)
equal(#Config.earnedAt(1000), 0, "badges earned with no ids set")
equal(#Config.earnedBy("duel"), 0, "duel badges with no ids set")

for _, junk in { -1, 0, 1.5, 0 / 0, "12", true, {} } :: { any } do
	equal(Config.enabled({ badgeId = junk }), false, `enabled({tostring(junk)})`)
end
equal(Config.enabled({ badgeId = 2124000001 }), true, "enabled(a real id)")

-- With ids --------------------------------------------------------------------------------------------

local function withIds(): any
	local config = loadConfig()
	for index, badge in config.Badges do
		badge.badgeId = 1000 + index
	end
	return config
end

do
	local config = withIds()
	local function keysOf(list: { any }): string
		local out = {}
		for _, badge in list do
			table.insert(out, badge.key)
		end
		return table.concat(out, ",")
	end
	equal(keysOf(config.earnedAt(nil)), "welcome", "earnedAt(nil)")
	equal(keysOf(config.earnedAt(0)), "welcome", "earnedAt(0)")
	equal(keysOf(config.earnedAt(9)), "welcome", "earnedAt(9)")
	equal(keysOf(config.earnedAt(10)), "welcome,story10", "earnedAt(10)")
	equal(keysOf(config.earnedAt(99)), "welcome,story10,story30,story60", "earnedAt(99)")
	equal(keysOf(config.earnedAt(125)), "welcome,story10,story30,story60,story100,story125", "earnedAt(125)")
	equal(keysOf(config.earnedAt("125")), "welcome", "earnedAt(a string)")
	equal(keysOf(config.earnedAt(0 / 0)), "welcome", "earnedAt(NaN)")
	equal(keysOf(config.earnedBy("duel")), "duel", "earnedBy(duel)")
	equal(keysOf(config.earnedBy("demon")), "demon", "earnedBy(demon)")
	equal(keysOf(config.earnedBy("summon")), "", "earnedBy(summon)")
	equal(keysOf(config.earnedBy(nil)), "", "earnedBy(nil)")
	-- One badge off: the others still work.
	config.Badges[2].badgeId = 0
	equal(keysOf(config.earnedAt(30)), "welcome,story30", "a badge without an id is skipped")
end

-- The server script against a fake BadgeService --------------------------------------------------------

local function signal(): any
	local handlers: { (...any) -> () } = {}
	return {
		Connect = function(_self: any, handler: (...any) -> ())
			table.insert(handlers, handler)
		end,
		fire = function(...: any)
			for _, handler in handlers do
				handler(...)
			end
		end,
	}
end

local function boot(config: any, deferred: boolean): any
	local world: any = { checks = 0, awards = {}, events = {}, failCheck = false, failAward = false }
	local playersService: any
	local present: { any } = {}
	local added, removing = signal(), signal()
	local queue: { () -> () } = {}
	local owned: { [number]: { [number]: boolean } } = {}
	local observers: { (any, string, number) -> () } = {}
	playersService = {
		PlayerAdded = added,
		PlayerRemoving = removing,
		GetPlayers = function(): { any }
			return table.clone(present)
		end,
	}
	local badgeService = {
		CheckUserBadgesAsync = function(_self: any, userId: number, ids: { number }): { number }
			world.checks += 1
			check(#ids >= 1 and #ids <= 10, `CheckUserBadgesAsync got {#ids} ids`)
			if world.failCheck then
				error("HTTP 500")
			end
			local out = {}
			for _, id in ids do
				if owned[userId] and owned[userId][id] then
					table.insert(out, id)
				end
			end
			return out
		end,
		AwardBadge = function(_self: any, userId: number, id: number): boolean
			if world.failAward then
				error("HTTP 500")
			end
			table.insert(world.awards, `{userId}:{id}`)
			owned[userId] = owned[userId] or {}
			if owned[userId][id] then
				return false
			end
			owned[userId][id] = true
			return true
		end,
	}
	local analytics = {
		record = function(player: any, name: string, value: number)
			table.insert(world.events, `{player.UserId}:{name}:{value}`)
		end,
	}
	local featProgress = {
		observe = function(callback: (any, string, number) -> ())
			table.insert(observers, callback)
		end,
	}
	local modules: { [string]: any } = {
		BadgeConfig = config,
		StorylineConfig = { STAGE_ATTRIBUTE = STAGE_ATTRIBUTE },
		AnalyticsHook = analytics,
		FeatProgress = featProgress,
	}
	local env = {
		game = {
			GetService = function(_self: any, name: string): any
				if name == "Players" then
					return playersService
				elseif name == "BadgeService" then
					return badgeService
				end
				return { Shared = { BadgeConfig = "BadgeConfig", StorylineConfig = "StorylineConfig" } }
			end,
		},
		script = {
			Parent = {
				Parent = {
					Analytics = { AnalyticsHook = "AnalyticsHook" },
					Feats = { FeatProgress = "FeatProgress" },
				},
			},
		},
		require = function(target: any): any
			return assert(modules[target], `Badges.server requires {tostring(target)}`)
		end,
		task = {
			spawn = function(fn: () -> ())
				if deferred then
					table.insert(queue, fn)
				else
					fn()
				end
			end,
		},
		pcall = pcall,
		type = type,
		table = table,
		math = math,
	}
	local function newPlayer(userId: number, stage: number?): any
		local player: any = { UserId = userId, Parent = playersService, attributes = { [STAGE_ATTRIBUTE] = stage } }
		local changed = signal()
		player.GetAttribute = function(self: any, name: string): any
			return self.attributes[name]
		end
		player.GetAttributeChangedSignal = function(_self: any, name: string): any
			assert(name == STAGE_ATTRIBUTE, "another attribute is watched")
			return changed
		end
		player.setStage = function(value: any)
			player.attributes[STAGE_ATTRIBUTE] = value
			changed.fire()
		end
		return player
	end
	function world.start(initial: { any }?)
		for _, entry in initial or {} do
			table.insert(present, newPlayer(entry[1], entry[2]))
		end
		luau.load(fs.readFile(SERVER_PATH), { debugName = "Badges.server", environment = env })()
		equal(#observers, 1, "FeatProgress observers")
	end
	function world.join(userId: number, stage: number?): any
		local player = newPlayer(userId, stage)
		table.insert(present, player)
		added.fire(player)
		return player
	end
	function world.leave(player: any)
		removing.fire(player)
		player.Parent = nil
		table.remove(present, table.find(present, player) :: number)
	end
	function world.count(player: any, metric: string, amount: number)
		observers[1](player, metric, amount)
	end
	function world.flush()
		local pending = queue
		queue = {}
		for _, fn in pending do
			fn()
		end
	end
	function world.own(userId: number, id: number)
		owned[userId] = owned[userId] or {}
		owned[userId][id] = true
	end
	function world.players(): { any }
		return present
	end
	return world
end

local function idOf(config: any, key: string): number
	for _, badge in config.Badges do
		if badge.key == key then
			return badge.badgeId
		end
	end
	error(`no badge {key}`)
end

-- No ids set: the shipped state does nothing at all.
do
	local world = boot(loadConfig(), false)
	world.start({ { 1, 125 } })
	local late = world.join(2, 125)
	late.setStage(125)
	world.count(late, "duel", 1)
	equal(world.checks, 0, "CheckUserBadgesAsync calls with no ids")
	equal(#world.awards, 0, "awards with no ids")
	equal(#world.events, 0, "analytics with no ids")
end

do
	local config = withIds()
	local world = boot(config, false)
	local welcome, story10, story30 = idOf(config, "welcome"), idOf(config, "story10"), idOf(config, "story30")
	-- A player already in the server when the script starts.
	world.start({ { 1, 12 } })
	equal(table.concat(world.awards, " "), `1:{welcome} 1:{story10}`, "badges for a player already here")
	equal(world.checks, 1, "one ownership call for the join")
	equal(world.events[1], `1:BadgeAwarded:{welcome}`, "an award is recorded")
	equal(#world.events, 2, "events for two awards")
	-- A new player with no progress yet.
	local novice = world.join(2, nil)
	equal(world.awards[#world.awards], `2:{welcome}`, "the welcome badge")
	local before = #world.awards
	novice.setStage(3)
	novice.setStage(9)
	equal(#world.awards, before, "awards below the first story badge")
	equal(world.checks, 2, "ownership calls when nothing new is earned")
	novice.setStage(10)
	equal(world.awards[#world.awards], `2:{story10}`, "story10 at stage 10")
	novice.setStage(11)
	novice.setStage(10)
	equal(#world.awards, before + 1, "a badge is awarded once a visit")
	-- Two at once.
	novice.setStage(60)
	equal(#world.awards, before + 3, "two story badges in one jump")
	equal(world.awards[#world.awards - 1], `2:{story30}`, "story30 first")
	-- Counted actions.
	world.count(novice, "duel", 0)
	world.count(novice, "duel", -1)
	world.count(novice, "duel", "1" :: any)
	world.count(novice, "summon", 10)
	world.count(novice, "storyWin", 1)
	equal(#world.awards, before + 3, "awards for nothing counted")
	world.count(novice, "duel", 1)
	equal(world.awards[#world.awards], `2:{idOf(config, "duel")}`, "the duel badge")
	world.count(novice, "duel", 1)
	world.count(novice, "raid", 1)
	world.count(novice, "realm", 1)
	world.count(novice, "demon", 1)
	equal(#world.awards, before + 7, "one badge each for duel, raid, realm, demon")
	-- Leaving forgets the visit; Roblox still knows the badges.
	world.leave(novice)
	local checksBefore, awardsBefore, eventsBefore = world.checks, #world.awards, #world.events
	local back = world.join(2, 60)
	equal(world.checks, checksBefore + 1, "ownership is asked again on a new visit")
	equal(#world.awards, awardsBefore, "an owned badge is not awarded again")
	equal(#world.events, eventsBefore, "an owned badge is not recorded again")
	world.count(back, "duel", 1)
	equal(#world.awards, awardsBefore, "an owned duel badge is not awarded again")
	-- A counted action from a player the script never saw is ignored.
	world.count({ UserId = 99, Parent = nil }, "duel", 1)
	equal(#world.awards, awardsBefore, "an unknown player")
end

-- Roblox failing.
do
	local config = withIds()
	local world = boot(config, false)
	world.start()
	-- The ownership call fails: the awards are still tried.
	world.failCheck = true
	local player = world.join(5, 10)
	equal(#world.awards, 2, "awards when the ownership call fails")
	world.failCheck = false
	-- The award fails: nothing is recorded and the next milestone tries again.
	world.failAward = true
	local other = world.join(6, 10)
	equal(#world.awards, 2, "awards while Roblox is failing")
	equal(#world.events, 2, "events while Roblox is failing")
	world.failAward = false
	other.setStage(11)
	equal(#world.awards, 4, "the failed badges are tried again")
	equal(#world.events, 4, "the retried badges are recorded")
	other.setStage(12)
	equal(#world.awards, 4, "the retried badges are not tried a third time")
	-- AwardBadge answering false (already owned, raced) records nothing.
	world.own(7, idOf(config, "duel"))
	world.failCheck = true
	local third = world.join(7, 0)
	local events = #world.events
	world.count(third, "duel", 1)
	equal(#world.events, events, "an award Roblox refused is recorded")
	check(player ~= nil, "unreachable")
end

-- Leaving while Roblox answers.
do
	local config = withIds()
	local world = boot(config, true)
	world.start()
	local player = world.join(8, 30)
	equal(#world.awards, 0, "awards before Roblox answers")
	world.leave(player)
	world.flush()
	equal(#world.awards, 0, "awards for a player who left")
	-- The same user back in: a fresh visit.
	local again = world.join(8, 30)
	world.flush()
	equal(#world.awards, 3, "awards on the next visit")
	check(again ~= nil, "unreachable")
	-- More than ten badges earned at once are asked for in two calls.
	local big = withIds()
	for index = 1, 4 do
		table.insert(
			big.Badges,
			{ key = `extra{index}`, badgeId = 2000 + index, name = `Extra {index}`, description = "x", join = true }
		)
	end
	local wide = boot(big, false)
	wide.start({ { 9, 125 } })
	equal(wide.checks, 1, "ten badges fit one call")
	equal(#wide.awards, 10, "ten badges")
	table.insert(big.Badges, { key = "extra5", badgeId = 2005, name = "Extra 5", description = "x", join = true })
	wide.join(10, 125)
	equal(wide.checks, 3, "eleven badges take two calls")
	equal(#wide.awards, 21, "eleven badges")
end

-- Wiring -------------------------------------------------------------------------------------------------

do
	local server = fs.readFile(SERVER_PATH)
	local function has(text: string, needle: string): boolean
		return string.find(text, needle, 1, true) ~= nil
	end
	check(not has(server, "DataStore"), "Badges.server saves something")
	check(not has(server, "RemoteEvent") and not has(server, "OnServerEvent"), "Badges.server listens to the client")
	check(has(server, "FeatProgress.observe("), "Badges.server does not observe counted actions")
	check(
		has(fs.readFile("src/ReplicatedStorage/Shared/AnalyticsFunnel.luau"), 'BadgeAwarded = "BadgeAwarded"'),
		"BadgeAwarded is not an analytics event"
	)
	-- No client script names the badges: the client decides nothing.
	local function scan(dir: string)
		for _, name in fs.readDir(dir) do
			local path = `{dir}/{name}`
			if fs.isDir(path) then
				scan(path)
			elseif has(fs.readFile(path), "BadgeService") or has(fs.readFile(path), "BadgeConfig") then
				check(false, `{path} uses badges on the client`)
			end
		end
	end
	scan("src/StarterPlayer")
	checks += 1
end

print(`badges: {#Config.Badges} badges, all off until their ids are set, {checks} checks`)
if #failures > 0 then
	for _, message in failures do
		print(`  FAIL {message}`)
	end
	process.exit(1)
end
print("badges: OK")
