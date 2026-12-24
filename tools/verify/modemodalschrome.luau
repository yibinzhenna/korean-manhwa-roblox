--!strict

local fs = require("@lune/fs")

-- Follow the string and escape handling in remainingpanels.luau. Mask comments and string
-- text so they cannot satisfy a requirement for an actual call or assignment.
local function scanStrings(source: string, check: (string, number, string) -> ()): string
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
				check(source:sub(start, i - 1), start, delimiter)
				mask(start, i)
				i += 1
				return
			elseif delimiter == "`" and char == "{" then
				check(source:sub(start, i - 1), start, delimiter)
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
					check(source:sub(start, stop), start, "[")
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
	return table.concat(codeParts)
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

local panels = {
	{ name = "Tower", root = "root", action = "control" },
	{ name = "Raid", root = "board", action = "button" },
	{ name = "BossRush", root = "board", action = "attemptButton" },
	{ name = "Duel", root = "board", action = "button" },
	{ name = "Realm", root = "board", action = "attemptButton" },
	{ name = "SectTrial", root = "board", action = "button" },
	{ name = "Bounty", root = "body", action = "b" },
}

local sources: { [string]: string } = {}
for _, panel in panels do
	sources[panel.name] = fs.readFile(`src/StarterPlayer/StarterPlayerScripts/{panel.name}UI.client.luau`)
end

local function check(overrides: { [string]: string }?): { string }
	local failures = {}
	for _, panel in panels do
		local name = panel.name
		local source = (overrides and overrides[name]) or sources[name]
		local function expect(ok: boolean, requirement: string)
			if not ok then
				table.insert(failures, `{name}: {requirement}`)
			end
		end

		local function checkCopy(value: string)
			local lower = value:lower()
			for _, term in retiredTerms do
				expect(not lower:find("%f[%a]" .. term .. "%f[%A]"), `retired term ({term})`)
			end
			expect(not lower:find("rbxassetid://", 1, true), "asset ID")
			-- Handle escaped bytes as well as source encoded directly as UTF-8.
			for sequence in value:gmatch("[\194-\244][\128-\191]*") do
				if utf8.len(sequence) then
					expect(not isCjk(utf8.codepoint(sequence)), "CJK character")
				end
			end
		end

		checkCopy(source)
		local code = scanStrings(source, function(value, _, delimiter)
			if delimiter ~= "[" and value:find("\\", 1, true) then
				checkCopy(decodeEscapes(value))
			end
		end)
		expect(
			code:find("local%s+WebtoonPanel%s*=%s*require%s*%(%s*ReplicatedStorage%.Shared%.WebtoonPanel%s*%)") ~= nil,
			"WebtoonPanel require"
		)
		expect(code:find("UITheme%.Webtoon%.Chrome") ~= nil, "Chrome tokens")
		for _, method in { "chunkyFrame", "titlePlaque", "chunkyCloseButton", "chunkyButton" } do
			local target = if method == "chunkyButton" then panel.action else panel.root
			expect(code:find(`WebtoonPanel%.{method}%s*%(%s*{target}%s*,`) ~= nil, method)
		end
		expect(code:find("%.ScreenInsets%s*=%s*Enum%.ScreenInsets%.DeviceSafeInsets") ~= nil, "device safe insets")
		expect(code:find("PanelRouter%.register%s*%(%s*PANEL_NAME%s*,") ~= nil, "PanelRouter registration")
	end
	return failures
end

local failures = check()
assert(#failures == 0, table.concat(failures, "\n"))

local mutationCount = 0
local function rejects(name: string, requirement: string, mutate: (string) -> string)
	local source = sources[name]
	local changed = mutate(source)
	assert(changed ~= source, `{name}: mutation for {requirement} did not change the source`)
	assert(
		table.find(check({ [name] = changed }), `{name}: {requirement}`),
		`{name}: check accepted mutation for {requirement}`
	)
	mutationCount += 1
end

for _, panel in panels do
	for _, method in { "chunkyFrame", "titlePlaque", "chunkyCloseButton", "chunkyButton" } do
		local target = if method == "chunkyButton" then panel.action else panel.root
		rejects(panel.name, method, function(source)
			local changed = source:gsub(`(WebtoonPanel%.){method}(%s*%(%s*{target}%s*,)`, "%1removed%2")
			-- A matching call in a comment cannot substitute for the production call.
			return changed .. `\n-- WebtoonPanel.{method}({target}, options)\n`
		end)
	end
end

rejects("Tower", "CJK character", function(source)
	return source .. "\n-- " .. utf8.char(0x5854)
end)
rejects("Raid", "retired term (jianghu)", function(source)
	return source .. '\nlocal heading = "Jianghu"\n'
end)
rejects("BossRush", "asset ID", function(source)
	return source .. '\nlocal icon = "rbxassetid://9876543210"\n'
end)
rejects("Duel", "device safe insets", function(source)
	return (source:gsub("Enum%.ScreenInsets%.DeviceSafeInsets", "Enum.ScreenInsets.None"))
end)
rejects("Realm", "PanelRouter registration", function(source)
	return (source:gsub("PanelRouter%.register", "PanelRouter.open"))
end)
rejects("SectTrial", "WebtoonPanel require", function(source)
	return (source:gsub("require%(ReplicatedStorage%.Shared%.WebtoonPanel%)", "{}"))
end)
rejects("Bounty", "Chrome tokens", function(source)
	return (source:gsub("UITheme%.Webtoon%.Chrome", "UITheme.Webtoon.Colors"))
end)
rejects("Bounty", "CJK character", function(source)
	return source .. [[
local heading = "\u{5854}"
]]
end)

print(`Mode modals chrome: {#panels} panels verified and {mutationCount} mutations rejected`)
