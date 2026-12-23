--!strict

-- Selene's Roblox standard library does not recognize Lune's string module paths.
-- selene: allow(incorrect_standard_library_use)
local fs = require("@lune/fs")

-- Model literal and escape handling on remainingpanels.luau.
local function scanStrings(source: string, check: (string, number, string) -> ())
	local i = 1

	local function longBracket(): (number?, number?)
		local first, last, equals = source:find("^%[(=*)%[", i)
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
				check(source:sub(start, i - 1), start, delimiter)
				i += 1
				return
			elseif delimiter == "`" and char == "{" then
				check(source:sub(start, i - 1), start, delimiter)
				i += 1
				code(true)
				start = i
			elseif char == "\\" then
				-- A Unicode escape's braces are part of the literal.
				i = source:match("^u{%x+}()", i + 1) or i + 2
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
					check(source:sub(start, stop), start, "[")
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
	return (cp >= 0x1100 and cp <= 0x11FF)
		or (cp >= 0x2E80 and cp <= 0x33FF)
		or (cp >= 0x3400 and cp <= 0x9FFF)
		or (cp >= 0xA960 and cp <= 0xA97F)
		or (cp >= 0xAC00 and cp <= 0xD7FF)
		or (cp >= 0xF900 and cp <= 0xFAFF)
		or (cp >= 0xFF66 and cp <= 0xFF9F)
		or (cp >= 0x1B000 and cp <= 0x1B16F)
		or (cp >= 0x20000 and cp <= 0x323AF)
end

local escapes: { [string]: string } = {
	a = "\a",
	b = "\b",
	f = "\f",
	n = "\n",
	r = "\r",
	t = "\t",
	v = "\v",
	["\r"] = "\n",
}

local function decodeEscapes(literal: string): string
	local parts = {}
	local i = 1
	while i <= #literal do
		local slash = literal:find("\\", i, true)
		if not slash then
			table.insert(parts, literal:sub(i))
			break
		end
		table.insert(parts, literal:sub(i, slash - 1))
		local escape = literal:sub(slash + 1, slash + 1)
		local hex, afterUnicode = literal:match("^u{(%x+)}()", slash + 1)
		local byte, afterHex = literal:match("^x(%x%x)()", slash + 1)
		local decimal, afterDecimal = literal:match("^(%d%d?%d?)()", slash + 1)
		if hex then
			table.insert(parts, utf8.char(assert(tonumber(hex, 16))))
			i = afterUnicode
		elseif byte or decimal then
			table.insert(parts, string.char(assert(tonumber(byte or decimal, if byte then 16 else 10))))
			i = afterHex or afterDecimal
		elseif escape == "z" then
			i = literal:match("^%s*()", slash + 2)
		elseif escape == "\r" and literal:sub(slash + 2, slash + 2) == "\n" then
			table.insert(parts, "\n")
			i = slash + 3
		else
			table.insert(parts, escapes[escape] or escape)
			i = slash + 2
		end
	end
	return table.concat(parts)
end

local root = "src/ReplicatedStorage"
local configs = {
	"Shared/HeraldConfig",
	"Shared/FeatConfig",
	"BountyConfig",
	"Shared/RaidConfig",
	"Shared/TowerConfig",
	"Shared/BossRushConfig",
	"Shared/DuelConfig",
	"Shared/AllianceConfig",
	"Shared/SectTrialConfig",
	"Shared/RealmConfig",
	"Shared/LeaderboardConfig",
	"Shared/AgendaConfig",
	"Shared/RedeemConfig",
	"Shared/InfoContent",
	"BondConfig",
	"Shared/FestivalConfig",
	"Shared/BadgeConfig",
}

-- Exact values of non-rendered glyph and hanzi fields.
local allowedCjk: { [string]: { [string]: boolean } } = {
	BountyConfig = { ["波"] = true, ["魁"] = true, ["召"] = true, ["寶"] = true },
	["Shared/SectTrialConfig"] = { ["華"] = true, ["武"] = true, ["唐"] = true, ["血"] = true },
	BondConfig = {
		["華"] = true,
		["武"] = true,
		["唐"] = true,
		["血"] = true,
		["義"] = true,
		["鐵"] = true,
		["追"] = true,
		["玄"] = true,
		["證"] = true,
		["拳"] = true,
		["影"] = true,
		["能"] = true,
		["書"] = true,
		["雷"] = true,
		["氣"] = true,
		["鬥"] = true,
	},
}

local internalIds: { [string]: { [string]: boolean } } = {
	BountyConfig = { spoils = true, collect_spoils = true },
	["Shared/HeraldConfig"] = { JianghuHerald = true },
	["Shared/RedeemConfig"] = { MURIM = true },
}

local retiredTerms = {
	"murim",
	"jianghu",
	"sects?",
	"cultivators?",
	"disciples?",
	"pavilion",
	"coins?",
	"silver",
	"edicts?",
	"spoils",
	"squad%s+level",
	"jade%s+emperor",
	"martial%s+world",
}

local problems: { string } = {}

local function audit(config: string)
	local path = `{root}/{config}.luau`
	local source = fs.readFile(path)
	local cjkExceptions = allowedCjk[config]
	local idExceptions = internalIds[config]
	local shopGrantStart, shopGrantEnd
	if config == "Shared/InfoContent" then
		-- Economy labels the grant at runtime, so check the interpolation as well as the literal copy.
		shopGrantStart, shopGrantEnd =
			source:find('{string.gsub(Economy.describeGrant(item.grant), "%f[%a]Coins%f[%A]", "Won")}', 1, true)
		if not shopGrantStart then
			table.insert(problems, `{path}: Shop help must convert the grant description to Won`)
		end
	end

	scanStrings(source, function(literal, position, delimiter)
		local value = if delimiter == "[" then literal else decodeEscapes(literal)
		local _, newlines = source:sub(1, position - 1):gsub("\n", "")
		local location = `{path}:{newlines + 1}`

		if delimiter == "`" or not (cjkExceptions and cjkExceptions[value]) then
			-- Inspect valid UTF-8 sequences even if another byte in the literal is invalid.
			for sequence in value:gmatch("[\194-\244][\128-\191]*") do
				local lead = string.byte(sequence)
				local length = if lead < 224 then 2 elseif lead < 240 then 3 else 4
				local character = sequence:sub(1, length)
				if #character == length and utf8.len(character) then
					local cp = utf8.codepoint(character)
					if isCjk(cp) then
						table.insert(problems, `{location}: CJK character U+{string.format("%X", cp)}`)
					end
				end
			end
		end

		if delimiter ~= "`" and idExceptions and idExceptions[value] then
			return
		end
		if shopGrantStart and shopGrantEnd and position > shopGrantStart and position < shopGrantEnd then
			-- The replacement pattern names the retired word so it can remove it from display copy.
			if value == "%f[%a]Coins%f[%A]" then
				return
			end
		end

		local lower = value:lower()
		for _, term in retiredTerms do
			local matched = lower:match("%f[%w_]" .. term .. "%f[^%w_]")
			if matched then
				table.insert(problems, `{location}: retired copy {string.format("%q", matched)}`)
			end
		end
	end)
end

for _, config in configs do
	local ok, issue = pcall(audit, config)
	if not ok then
		table.insert(problems, `{config}: could not audit source ({issue})`)
	end
end

print(`shared copy: {#configs} configs checked, {#problems} failures`)
if #problems > 0 then
	error(table.concat(problems, "\n"), 0)
end
