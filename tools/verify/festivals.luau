--!strict

-- Weekend Festivals verifier (`lune run tools/verify/festivals.luau`).
--
-- Loads Shared/FestivalConfig with the real TowerConfig and checks the rotation (one festival per week, the
-- same for everyone), the window (Saturday 00:00 UTC to Monday 00:00 UTC), `scale` (only the running
-- festival's mode and fields, never the input table), and that the Tower, Duels and Boss Rush services scale
-- their grants from the server's os.time() while their panels show the same amounts.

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

-- Modules are named by their path under src/ReplicatedStorage; `script.Parent...` walks that path.
local function node(path: string): any
	return setmetatable({ __path = path }, {
		__index = function(self: any, key: string): any
			if key == "Parent" then
				return node((string.gsub(self.__path, "/?[^/]+$", "")))
			end
			return node(if self.__path == "" then key else `{self.__path}/{key}`)
		end,
	})
end
local loaded: { [string]: any } = {}
local function load(target: any): any
	local path = target.__path
	if loaded[path] == nil then
		loaded[path] = luau.load(fs.readFile(`src/ReplicatedStorage/{path}.luau`), {
			debugName = path,
			environment = {
				script = target,
				require = load,
				Color3 = {
					fromRGB = function(r: number, g: number, b: number): any
						return { R = r, G = g, B = b }
					end,
					fromHex = function(hex: string): any
						return { hex = hex }
					end,
					new = function(r: number, g: number, b: number): any
						return { R = r, G = g, B = b }
					end,
				},
			},
		})()
	end
	return loaded[path]
end

local Tower = load(node("Shared/TowerConfig"))
local Festival = load(node("Shared/FestivalConfig"))

local DAY = 86400
-- Monday 2026-12-07 00:00:00 UTC.
local MONDAY = 1796601600
equal(Tower.getResetTime(MONDAY - 1), MONDAY, "the fixture is not a Monday 00:00 UTC")

-- The list ---------------------------------------------------------------------------------------------

local MODES = { tower = true, duel = true, rush = true }
local FIELDS = { coins = true, gems = true, spiritIron = true }
local seen: { [string]: boolean } = {}
check(#Festival.Festivals >= 2, "a rotation needs at least two festivals")
for _, festival in Festival.Festivals do
	check(not seen[festival.id], `festival {festival.id} repeats`)
	seen[festival.id] = true
	check(MODES[festival.mode], `{festival.id}: unknown mode {festival.mode}`)
	check(#festival.name > 0 and #festival.text > 0, `{festival.id}: no name or text`)
	local fields = 0
	for field, multiplier in festival.bonus do
		fields += 1
		check(FIELDS[field], `{festival.id}: scales {field} (Edicts and unknown fields are never scaled)`)
		check(multiplier > 1 and multiplier <= 2, `{festival.id}: {field} x{multiplier} is outside 1-2`)
	end
	check(fields > 0, `{festival.id} scales nothing`)
end
-- Only Duels pay nothing but Gems; the other modes' festivals leave the premium currencies alone.
for _, festival in Festival.Festivals do
	if festival.mode ~= "duel" then
		equal(festival.bonus.gems, nil, `{festival.id}: Gems multiplier`)
	end
end
equal(Festival.LENGTH, 2 * DAY, "festival length")

-- The window -------------------------------------------------------------------------------------------

local saturday = MONDAY + 5 * DAY
equal(Festival.startTime(MONDAY), saturday, "start time from Monday")
equal(Festival.startTime(saturday + 5), saturday, "start time from inside the festival")
equal(Festival.endTime(MONDAY), MONDAY + 7 * DAY, "end time")
equal(Festival.active(MONDAY), nil, "active on Monday 00:00")
equal(Festival.active(saturday - 1), nil, "active one second before Saturday")
equal(Festival.active(saturday), Festival.ofWeek(MONDAY), "active on Saturday 00:00")
equal(Festival.active(MONDAY + 7 * DAY - 1), Festival.ofWeek(MONDAY), "active one second before Monday")
equal(Festival.active(MONDAY + 7 * DAY), nil, "active on the next Monday 00:00")
for _, odd in { 0 / 0, math.huge, -math.huge, "now", nil } :: { any } do
	equal(Festival.active(odd), nil, `active({tostring(odd)})`)
end

-- The rotation: constant within a week, every festival in turn.
local order = {}
for week = 0, #Festival.Festivals * 2 - 1 do
	local start = MONDAY + week * 7 * DAY
	local festival = Festival.ofWeek(start)
	for _, offset in { 1, 3 * DAY, 7 * DAY - 1 } do
		equal(Festival.ofWeek(start + offset), festival, `week {week}: the festival changed mid-week`)
	end
	table.insert(order, festival)
end
for index = 1, #Festival.Festivals do
	equal(order[index + #Festival.Festivals], order[index], `rotation repeats after {#Festival.Festivals} weeks`)
	check(order[index + 1] ~= order[index], "two weeks in a row share a festival")
end

-- scale ------------------------------------------------------------------------------------------------

for week = 0, #Festival.Festivals - 1 do
	local weekday = MONDAY + week * 7 * DAY + DAY
	local weekend = weekday + 5 * DAY
	local festival = Festival.ofWeek(weekend)
	local reward = { coins = 101, gems = 7, edicts = 1, spiritIron = 33 }
	for mode in MODES do
		local plain = Festival.scale(weekday, mode, reward)
		local scaled = Festival.scale(weekend, mode, reward)
		check(plain ~= reward and scaled ~= reward, "scale returned its input table")
		for field, amount in reward do
			equal(plain[field], amount, `{festival.id} weekday {mode}.{field}`)
			local multiplier = if mode == festival.mode then festival.bonus[field] or 1 else 1
			equal(scaled[field], math.floor(amount * multiplier), `{festival.id} weekend {mode}.{field}`)
		end
	end
	equal(reward.coins, 101, "scale changed its input")
	equal(Festival.scale(weekend, "nope", reward).coins, 101, "an unknown mode was scaled")
end

-- The live festival ----------------------------------------------------------------------------------------

do
	local T0 = 1_800_000_000
	local good = { id = "duel", startsAt = T0, endsAt = T0 + 3 * 86400 }
	local clean = Festival.sanitizeLive(good)
	check(clean ~= nil and clean ~= good, "a well-formed live festival is kept, as a copy")
	equal(clean.id, "duel", "live id")
	equal(clean.endsAt, T0 + 3 * 86400, "live end")
	local long = Festival.sanitizeLive({ id = "tower", startsAt = T0, endsAt = T0 + 400 * 86400 })
	equal(long.endsAt, T0 + Festival.MAX_LIVE_LENGTH, "a long live festival is cut")
	equal(
		Festival.sanitizeLive({ id = "rush", startsAt = T0 + 0.9, endsAt = T0 + 10.9 }).startsAt,
		T0,
		"times are floored"
	)
	local junk: { any } = {
		false,
		true,
		5,
		"duel",
		{},
		{ id = "nope", startsAt = T0, endsAt = T0 + 10 },
		{ id = 5, startsAt = T0, endsAt = T0 + 10 },
		{ id = "duel", startsAt = T0, endsAt = T0 },
		{ id = "duel", startsAt = T0, endsAt = T0 - 5 },
		{ id = "duel", startsAt = -5, endsAt = T0 },
		{ id = "duel", startsAt = "x", endsAt = T0 },
		{ id = "duel", startsAt = T0, endsAt = 0 / 0 },
		{ id = "duel", startsAt = T0, endsAt = math.huge },
		{ id = "duel", startsAt = -math.huge, endsAt = T0 },
		{ id = "duel", endsAt = T0 },
	}
	for index, raw in junk do
		check(Festival.sanitizeLive(raw) == nil, `junk live festival {index} must be dropped`)
	end
	check(Festival.sanitizeLive(nil) == nil, "nil live festival")

	-- The attribute text round-trips and refuses anything else.
	equal(Festival.encodeLive(nil), "", "no live festival encodes to nothing")
	equal(Festival.encodeLive(clean), `duel|{T0}|{T0 + 3 * 86400}`, "encoding")
	local back = Festival.decodeLive(Festival.encodeLive(clean))
	check(back and back.id == "duel" and back.startsAt == T0 and back.endsAt == clean.endsAt, "round trip")
	for _, text in
		{ "", "duel", "duel|1|", "nope|1|2", "duel|2|1", "duel|-1|5", "duel|1|2|3", "duel|1e3|2e3", 5, true } :: { any }
	do
		check(Festival.decodeLive(text) == nil, `attribute {tostring(text)} must be refused`)
	end
	check(Festival.decodeLive(nil) == nil, "a missing attribute is no festival")

	-- A weekday inside the live window: the live festival runs, scales its own mode only, and ends at endsAt.
	local resetAfter = Tower.getResetTime(T0)
	local monday = resetAfter + 3600 -- an hour into a week: a weekday
	check(Festival.active(monday) == nil, "the test time must be a weekday")
	local weekEnd = Festival.endTime(monday)
	Festival.setLive({ id = "duel", startsAt = monday - 60, endsAt = monday + 600 })
	local running = Festival.active(monday)
	check(running ~= nil and running.id == "duel", "the live festival runs on a weekday")
	equal(Festival.endTime(monday), monday + 600, "live end time")
	equal(Festival.scale(monday, "duel", { gems = 7 }).gems, 14, "live festival scales its mode")
	equal(Festival.scale(monday, "tower", { coins = 7 }).coins, 7, "live festival leaves other modes")
	check(Festival.active(monday - 61) == nil, "not before startsAt")
	check(Festival.active(monday + 600) == nil, "not at endsAt")
	equal(Festival.endTime(monday + 600), weekEnd, "after the live festival the week end is back")
	local copy = Festival.getLive()
	copy.id = "tower"
	equal(Festival.getLive().id, "duel", "getLive returns a copy")

	-- On a weekend it replaces the weekend festival while it runs, and the weekend one returns after.
	local saturday = Festival.startTime(monday) + 3600
	local weekendFestival = Festival.active(saturday)
	local other = if weekendFestival.id == "tower" then "rush" else "tower"
	Festival.setLive({ id = other, startsAt = saturday - 10, endsAt = saturday + 10 })
	equal(Festival.active(saturday).id, other, "live replaces the weekend festival")
	equal(Festival.active(saturday + 10).id, weekendFestival.id, "the weekend festival returns")
	equal(Festival.ofWeek(saturday).id, weekendFestival.id, "ofWeek ignores the live festival")

	-- Clearing: nil, false and junk all end it.
	for _, raw in { false, "x", { id = "nope" } } :: { any } do
		Festival.setLive({ id = "duel", startsAt = monday - 60, endsAt = monday + 600 })
		Festival.setLive(raw)
		check(Festival.active(monday) == nil and Festival.getLive() == nil, `setLive({tostring(raw)}) must clear`)
	end
	Festival.setLive({ id = "duel", startsAt = monday - 60, endsAt = monday + 600 })
	Festival.setLive(nil)
	check(Festival.active(monday) == nil, "setLive(nil) must clear")

	-- Wiring: the server only reads the store and keeps the old festival on a failed read; clients only copy.
	local server = (string.gsub(fs.readFile("src/ServerScriptService/Festival.server.luau"), "%s+", " "))
	check(
		string.find(server, "GetDataStore(FestivalConfig.LIVE_STORE):GetAsync(FestivalConfig.LIVE_KEY)", 1, true) ~= nil,
		"server read"
	)
	for _, write in { "SetAsync", "UpdateAsync", "RemoveAsync", "IncrementAsync", "RemoteEvent", "RemoteFunction" } do
		check(string.find(server, write, 1, true) == nil, `the festival server must not use {write}`)
	end
	check(
		string.find(server, "if ok then%s+FestivalConfig.setLive%(result%)") ~= nil,
		"a failed read must keep the festival"
	)
	check(
		string.find(server, "SetAttribute( FestivalConfig.LIVE_ATTRIBUTE", 1, true) ~= nil,
		"server shares the festival"
	)
	local client = fs.readFile("src/StarterPlayer/StarterPlayerScripts/FestivalLive.client.luau")
	check(
		string.find(
			client,
			"FestivalConfig.decodeLive(ReplicatedStorage:GetAttribute(FestivalConfig.LIVE_ATTRIBUTE))",
			1,
			true
		) ~= nil,
		"client copies the attribute"
	)
	check(
		string.find(client, "GetAttributeChangedSignal(FestivalConfig.LIVE_ATTRIBUTE)", 1, true) ~= nil,
		"client follows changes"
	)
	check(string.find(client, "FireServer", 1, true) == nil, "the festival client sends nothing")
	equal(Festival.LIVE_STORE, "LiveConfigV1", "live store")
	equal(Festival.LIVE_KEY, "festival", "live key")
end

-- The services and panels ------------------------------------------------------------------------------

local uses = {
	["src/ServerScriptService/Tower.server.luau"] = 'FestivalConfig.scale(os.time(), "tower", ',
	["src/ServerScriptService/Duels.server.luau"] = 'FestivalConfig.scale(os.time(), "duel", ',
	["src/ServerScriptService/BossRush.server.luau"] = 'FestivalConfig.scale(os.time(), "rush", ',
	["src/StarterPlayer/StarterPlayerScripts/TowerUI.client.luau"] = 'FestivalConfig.scale(now, "tower", TowerConfig.floorReward(s.nextFloor))',
	["src/StarterPlayer/StarterPlayerScripts/BossRushUI.client.luau"] = 'FestivalConfig.scale(Workspace:GetServerTimeNow(), "rush", ',
	["src/StarterPlayer/StarterPlayerScripts/DuelUI.client.luau"] = '"duel",',
}
for path, call in uses do
	local source = fs.readFile(path)
	local _, count = string.gsub(source, "FestivalConfig%.scale%(", "")
	equal(count, 1, `{path}: FestivalConfig.scale calls`)
	check(string.find(source, call, 1, true) ~= nil, `{path} does not call {call}`)
end

local towerUI = fs.readFile("src/StarterPlayer/StarterPlayerScripts/TowerUI.client.luau")
local towerClock = string.match(towerUI, "local function renderClock%b()(.-)local function render%b()") or ""
local readServerTime = string.find(towerClock, "local now = Workspace:GetServerTimeNow()", 1, true)
local scalePreview = string.find(towerClock, 'FestivalConfig.scale(now, "tower",', 1, true)
check(
	readServerTime and scalePreview and readServerTime < scalePreview,
	"the Tower reward preview uses its server clock"
)

if #failures > 0 then
	for index, failure in failures do
		if index > 40 then
			break
		end
		print("FAIL " .. failure)
	end
	print(`festivals: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`festivals: {#Festival.Festivals} festivals in rotation, {checks} checks`)
print("festivals: OK")
