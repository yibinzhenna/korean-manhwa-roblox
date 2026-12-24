--!strict

local fs = require("@lune/fs")
-- selene: allow(incorrect_standard_library_use)
local luau = require("@lune/luau")

-- Follow the string and escape handling in remainingpanels.luau. Mask comments and string
-- text so they cannot satisfy a requirement for an actual call or assignment.
local function scanStrings(source: string): (string, { { value: string, position: number, delimiter: string } })
	local literals = {}
	local i = 1
	local codeParts: { string } = {}
	local nextPart = 1

	local function mask(first: number, last: number)
		table.insert(codeParts, source:sub(nextPart, first - 1))
		table.insert(codeParts, (source:sub(first, last):gsub("[^\n]", " ")))
		nextPart = last + 1
	end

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
		mask(i - 1, i - 1)
		while i <= #source do
			local char = source:sub(i, i)
			if char == delimiter then
				table.insert(literals, { value = source:sub(start, i - 1), position = start, delimiter = delimiter })
				mask(start, i)
				i += 1
				return
			elseif delimiter == "`" and char == "{" then
				table.insert(literals, { value = source:sub(start, i - 1), position = start, delimiter = delimiter })
				mask(start, i)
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
				local commentStart = i
				i += 2
				if not longBracket() then
					i = (source:find("\n", i, true) or #source) + 1
				end
				mask(commentStart, i - 1)
			elseif char == '"' or char == "'" or char == "`" then
				i += 1
				quoted(char)
			elseif char == "[" then
				local first = i
				local start, stop = longBracket()
				if start and stop then
					table.insert(literals, { value = source:sub(start, stop), position = start, delimiter = "[" })
					mask(first, i - 1)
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
	table.insert(codeParts, source:sub(nextPart))
	return table.concat(codeParts), literals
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

local retiredTerms = {
	"hanzi",
	"murim",
	"sect",
	"dao",
	"qi",
	"jianghu",
	"cultivat%a*",
	"spoils",
	"edicts?",
	"squad%s+level",
	"meridians?",
	"wuxia",
	"xianxia",
}

-- These exact search keys normalize legacy server copy before it is displayed.
local searchKeys = {
	Agenda = { ["Sect Trials"] = true, ["Murim Chronicles"] = true },
	WelcomeBack = {
		["The sect welcomes you back"] = true,
		["You cultivated in seclusion"] = true,
		["Your meridians gathered ([%d,.]+) Qi"] = true,
		["The sect welcomes you back after (%d+) days with"] = true,
	},
}

local panels = {
	{ name = "Agenda", root = "board", close = "board" },
	{ name = "DaoTree", root = "scroll", close = "body" },
	{ name = "Herald", root = "banner" },
	{ name = "StarterDraft", root = "panel", close = "header" },
	{ name = "WelcomeBack", root = "panel", close = "panel" },
}

type Rule = { name: string, pattern: string, replacement: string? }

local function call(method: string, target: string): Rule
	return {
		name = method,
		pattern = `WebtoonPanel%.{method}%s*%(%s*{target}%s*,`,
		replacement = `WebtoonPanel.removed({target},`,
	}
end

local function rulesFor(panel): { Rule }
	local rules: { Rule } = {
		{
			name = "WebtoonPanel require",
			pattern = "local%s+WebtoonPanel%s*=%s*require%s*%(%s*ReplicatedStorage%.Shared%.WebtoonPanel%s*%)",
			replacement = "local WebtoonPanel = {}",
		},
		{
			name = "Chrome tokens",
			pattern = "UITheme%.Webtoon%.Chrome%f[^%w_]",
			replacement = "UITheme.Webtoon.Colors",
		},
		{
			name = "device safe insets",
			pattern = "%f[%w_]ScreenInsets%s*=%s*Enum%.ScreenInsets%.DeviceSafeInsets%f[^%w_]",
			replacement = "ScreenInsets = Enum.ScreenInsets.None",
		},
		call("chunkyFrame", panel.root),
	}
	if panel.close then
		table.insert(rules, call("titlePlaque", panel.root))
		table.insert(rules, call("chunkyCloseButton", panel.close))
		table.insert(rules, call("chunkyButton", "button"))
	else
		table.insert(rules, {
			name = "inactive banner",
			pattern = "banner%.Active%s*=%s*false%f[^%w_]",
			replacement = "banner.Active = true",
		})
		table.insert(rules, {
			name = "display only",
			pattern = "%f[%w_]FireServer%f[^%w_]",
		})
		table.insert(rules, {
			name = "sanitize payload",
			pattern = "HeraldConfig%.sanitize%s*%(%s*payload%s*%)",
			replacement = "payload",
		})
		table.insert(rules, {
			name = "queue limit",
			pattern = "HeraldConfig%.MAX_QUEUE%f[^%w_]",
			replacement = "math.huge",
		})
	end
	return rules
end

local function check(name: string, source: string, rules: { Rule }): { string }
	local failures: { string } = {}
	local function expect(ok: boolean, requirement: string)
		if not ok then
			table.insert(failures, requirement)
		end
	end
	local function checkCharacters(value: string)
		expect(not value:lower():find("rbxassetid://", 1, true), "asset ID")
		for sequence in value:gmatch("[\194-\244][\128-\191]*") do
			local lead = string.byte(sequence)
			local length = if lead < 224 then 2 elseif lead < 240 then 3 else 4
			sequence = sequence:sub(1, length)
			if utf8.len(sequence) then
				expect(not isCjk(utf8.codepoint(sequence)), "CJK character")
			end
		end
	end

	checkCharacters(source)
	local code, literals = scanStrings(source)
	for _, literal in literals do
		local value, start, delimiter = literal.value, literal.position, literal.delimiter
		local decoded = if delimiter == "[" then value else decodeEscapes(value)
		checkCharacters(decoded)
		local allowed = searchKeys[name]
		if
			allowed
			and allowed[value]
			and (delimiter == '"' or delimiter == "'")
			and code:sub(1, start - 2):match(":%s*gsub%s*%(%s*$")
			and code:sub(start + #value + 1):match("^%s*,")
		then
			continue
		end
		for _, term in retiredTerms do
			expect(not decoded:lower():find("%f[%a]" .. term .. "%f[%A]"), `retired term ({term})`)
		end
		if name == "Herald" then
			expect(decoded ~= "FireServer", "display only")
		end
	end
	for _, rule in rules do
		local found = code:find(rule.pattern) ~= nil
		expect(found == (rule.replacement ~= nil), rule.name)
	end
	return failures
end

local mutationCount = 0
for _, panel in panels do
	local name = panel.name
	local path = `src/StarterPlayer/StarterPlayerScripts/{name}UI.client.luau`
	local source = fs.readFile(path)
	assert(luau.load(source, { debugName = path }), `{name}: compile failed`)
	local rules = rulesFor(panel)
	local failures = check(name, source, rules)
	assert(#failures == 0, `{name}: {table.concat(failures, ", ")}`)

	local function rejects(requirement: string, mutated: string)
		assert(mutated ~= source, `{name}: mutation for {requirement} left the source unchanged`)
		assert(table.find(check(name, mutated, rules), requirement), `{name}: accepted mutation for {requirement}`)
		mutationCount += 1
	end

	for _, rule in rules do
		if rule.replacement then
			local original = assert(source:match(rule.pattern))
			local stripped = source:gsub(rule.pattern, rule.replacement)
			rejects(rule.name, stripped)
			rejects(rule.name, stripped .. "\n-- " .. original .. "\n")
			rejects(rule.name, stripped .. "\n--[=[" .. original .. "]=]\n")
			rejects(rule.name, stripped .. "\nlocal spoof = [=[" .. original .. "]=]\n")
		end
	end

	rejects("CJK character", source .. "\n-- " .. utf8.char(0x5854))
	rejects("CJK character", source .. [[
local heading = "\u{5854}"
]])
	rejects("retired term (murim)", source .. '\nlocal heading = "Murim"\n')
	rejects("asset ID", source .. '\nlocal icon = "rbxassetid://9876543210"\n')
end

local herald = panels[3]
local heraldSource = fs.readFile("src/StarterPlayer/StarterPlayerScripts/HeraldUI.client.luau")
for _, send in { "remote:FireServer()", 'remote["FireServer"](remote)' } do
	local failures = check(herald.name, heraldSource .. "\n" .. send, rulesFor(herald))
	assert(table.find(failures, "display only"), "Herald accepted an outbound send")
	mutationCount += 1
end

print(`Final modals chrome: {#panels} panels verified and {mutationCount} mutations rejected`)
