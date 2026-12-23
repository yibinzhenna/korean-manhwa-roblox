--!strict

local fs = require("@lune/fs")

local client = "src/StarterPlayer/StarterPlayerScripts"
local shared = "src/ReplicatedStorage/Shared"
local files = {}
for _, name in
	{
		"MurimArenaUI",
		"AllianceUI",
		"BossRushUI",
		"DuelUI",
		"FeatUI",
		"RankingsUI",
		"RealmUI",
		"RedeemUI",
		"SectTrialUI",
		"RebirthUI",
		"HeroesLineupUI",
		"StorylineUI",
		"TowerUI",
		"AgendaUI",
		"RaidUI",
		"WelcomeBackUI",
		"BreakthroughFX",
	}
do
	table.insert(files, `{client}/{name}.client.luau`)
end
for _, name in
	{ "StorylineDialogue", "BossEntrance", "BreakthroughCinematicFX", "CombatFeelFX", "SkipPlaque", "AlchemyFurnaceFX" }
do
	table.insert(files, `{client}/{name}.luau`)
end
for _, name in { "MurimFrame", "MeridianConfig", "InfoContent" } do
	table.insert(files, `{shared}/{name}.luau`)
end

local function scanStrings(source: string, check: (string, number) -> ())
	local i = 1

	local function longBracket(): (number?, number?)
		local first, last, equals = source:find("%[(=*)%[", i)
		if first ~= i or not last then
			return nil, nil
		end
		local stop, after = source:find("]" .. equals .. "]", last + 1, true)
		assert(stop and after, "unterminated long bracket")
		i = after + 1
		return last + 1, stop - 1
	end

	-- A backtick expression is Luau code again. Scan its strings and skip its comments as usual.
	local code: (boolean) -> ()
	local function quoted(delimiter: string)
		local start = i
		while i <= #source do
			local char = source:sub(i, i)
			if char == delimiter then
				check(source:sub(start, i - 1), start)
				i += 1
				return
			elseif delimiter == "`" and char == "{" then
				check(source:sub(start, i - 1), start)
				i += 1
				code(true)
				start = i
			elseif char == "\\" then
				i += 2
			else
				i += 1
			end
		end
		error("unterminated quoted string")
	end

	code = function(interpolated: boolean)
		local braces = 0
		while i <= #source do
			local char = source:sub(i, i)
			if source:sub(i, i + 1) == "--" then
				i += 2
				if not longBracket() then
					i = (source:find("\n", i, true) or #source) + 1
				end
			elseif char == '"' or char == "'" or char == "`" then
				i += 1
				quoted(char)
			elseif char == "[" then
				local start, stop = longBracket()
				if start and stop then
					check(source:sub(start, stop), start)
				else
					i += 1
				end
			elseif interpolated and char == "}" and braces == 0 then
				i += 1
				return
			else
				if char == "{" then
					braces += 1
				elseif char == "}" then
					braces -= 1
				end
				i += 1
			end
		end
	end
	code(false)
end

local function isCjk(cp: number): boolean
	return (cp >= 0x3400 and cp <= 0x9FFF) or (cp >= 0xF900 and cp <= 0xFAFF) or (cp >= 0x20000 and cp <= 0x323AF)
end

local retiredTerms = { "murim chronicles", "meridians?", "sect trials", "cultivators?", "dao seal" }
for _, path in files do
	local source = fs.readFile(path)
	scanStrings(source, function(literal, position)
		local function fail(message: string)
			local _, newlines = source:sub(1, position - 1):gsub("\n", "")
			error(`{path}:{newlines + 1}: {message} in string literal`)
		end
		local function check(cp: number)
			if isCjk(cp) then
				fail(`CJK character U+{string.format("%X", cp)}`)
			end
		end
		for _, cp in utf8.codes(literal) do
			check(cp)
		end
		for escaped in literal:gmatch("\\u{(%x+)}") do
			check(assert(tonumber(escaped, 16)))
		end
		if path:sub(1, #client) ~= client then
			return
		end
		local lower = literal:lower()
		for _, term in retiredTerms do
			if lower:find("%f[%a]" .. term .. "%f[%A]") then
				local prefix = source:sub(1, position - 2)
				local suffix = source:sub(position + #literal)
				local searchPattern = prefix:match(":gsub%s*%(%s*$") and suffix:match([[^["']%s*,]])
				local rosterRowName = path == `{client}/HeroesLineupUI.client.luau`
					and literal == "Meridians"
					and prefix:match("\n%s*Name%s*=%s*$")
				if not searchPattern and not rosterRowName then
					fail(`player-facing term {literal}`)
				end
			end
		end
	end)
end

local arena = fs.readFile(`{client}/MurimArenaUI.client.luau`)
for _, caption in { "Campaign", "Summon", "Roster", "Prestige", "Shop", "More" } do
	assert(arena:find(`primaryButton%(%a+, "%a+", "{caption}",`), `missing primary nav caption {caption}`)
end

local frame = fs.readFile(`{shared}/MurimFrame.luau`)
local dock = assert(frame:match("local DOCK_SLOTS = (%b{})"))
local expected = {
	Stages = "1",
	Bounty = "2",
	Tower = "3",
	ManhwaIndex = "4",
	Today = "5",
	Crews = "6",
	Shop = "false",
	Rebirth = "false",
}
for key, value in dock:gmatch("(%w+)%s*=%s*(%w+)") do
	assert(expected[key] == value, `unexpected More route or slot: {key} = {value}`)
	expected[key] = nil
end
assert(next(expected) == nil, "More routes or primary route keys are missing")

print(`de-murim UI: {#files} sources, six primary captions and six More routes verified`)
