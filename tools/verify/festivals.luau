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

-- The services and panels ------------------------------------------------------------------------------

local uses = {
	["src/ServerScriptService/Tower.server.luau"] = 'FestivalConfig.scale(os.time(), "tower", ',
	["src/ServerScriptService/Duels.server.luau"] = 'FestivalConfig.scale(os.time(), "duel", ',
	["src/ServerScriptService/BossRush.server.luau"] = 'FestivalConfig.scale(os.time(), "rush", ',
	["src/StarterPlayer/StarterPlayerScripts/TowerUI.client.luau"] = 'FestivalConfig.scale(Workspace:GetServerTimeNow(), "tower", ',
	["src/StarterPlayer/StarterPlayerScripts/BossRushUI.client.luau"] = 'FestivalConfig.scale(Workspace:GetServerTimeNow(), "rush", ',
	["src/StarterPlayer/StarterPlayerScripts/DuelUI.client.luau"] = '"duel",',
}
for path, call in uses do
	local source = fs.readFile(path)
	local _, count = string.gsub(source, "FestivalConfig%.scale%(", "")
	equal(count, 1, `{path}: FestivalConfig.scale calls`)
	check(string.find(source, call, 1, true) ~= nil, `{path} does not call {call}`)
end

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
