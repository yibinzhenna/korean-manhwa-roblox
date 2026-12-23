--!strict

-- Selene's Roblox standard library does not recognize Lune's string module paths.
-- selene: allow(incorrect_standard_library_use)
local fs = require("@lune/fs")

local function scanStrings(source: string, check: (string, number, string) -> ()): string
	local i = 1
	local codeParts: { string } = {}
	local nextPart = 1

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
				check(source:sub(start, i - 1), start, delimiter)
				i += 1
				return
			elseif delimiter == "`" and char == "{" then
				check(source:sub(start, i - 1), start, delimiter)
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
				table.insert(codeParts, source:sub(nextPart, commentStart - 1))
				table.insert(codeParts, (source:sub(commentStart, i - 1):gsub("[^\n]", " ")))
				nextPart = i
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
	table.insert(codeParts, source:sub(nextPart))
	return table.concat(codeParts)
end

local function isCjk(cp: number): boolean
	return (cp >= 0x3400 and cp <= 0x9FFF) or (cp >= 0xF900 and cp <= 0xFAFF) or (cp >= 0x20000 and cp <= 0x323AF)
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
	"murim",
	"sect",
	"dao",
	"qi",
	"jianghu",
	"cultivat%a*",
	"spoils",
	"edicts?",
	"squad%s+level",
}

local searchKeys: { [string]: { [string]: boolean } } = {
	Rebirth = { ["Dao Seal"] = true },
	SummoningHall = {
		["The Edict went unanswered"] = true,
		["(%d+) Recruitment Edicts?%f[%W]"] = true,
		["%f[%a]Edicts%f[%A]"] = true,
	},
	IdleSpoils = { ["of spoils"] = true },
}

type Sheet = {
	panel: string,
	hide: string,
	measure: string,
	functionName: string,
	layout: { string },
	phoneScale: { string }?,
}

type Panel = {
	name: string,
	active: string,
	frame: string?,
	sheet: Sheet?,
	reflow: { string },
	touch: { string },
}

local panels: { Panel } = {
	{
		name = "Bounty",
		active = "body.Active = true",
		sheet = {
			panel = "scroll",
			hide = "closeButton",
			measure = "measure = measure,",
			functionName = "measure",
			layout = {
				"local width = if Viewport.isPhone() then math.min(room.X, SCROLL_SIZE.X) else SCROLL_SIZE.X",
				"local size = Vector2.new(width, SCROLL_SIZE.Y)",
				"scroll.Size = UDim2.fromOffset(size.X, size.Y)",
				"return size",
			},
			phoneScale = {
				"if Viewport.isPhone() then return 1 end",
				"local scale = fitScale()",
				"if Viewport.isPhone() then scrollScale.Scale = scale else",
			},
		},
		reflow = {},
		touch = {
			"closeButton.Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN)",
			"claimButton(body, UDim2.fromOffset(100, Viewport.TOUCH_MIN),",
			"claimButton(row, UDim2.fromOffset(88, Viewport.TOUCH_MIN),",
			"claimButton(card, UDim2.fromOffset(88, Viewport.TOUCH_MIN),",
			"b.Size = size",
		},
	},
	{
		name = "Rebirth",
		active = "active = true,",
		frame = "local%s+body%s*=%s*WebtoonPanel%.frame%(%s*scroll%s*,%s*(%b{})",
		sheet = {
			panel = "scroll",
			hide = "closeButton",
			measure = "measure = measure,",
			functionName = "measure",
			layout = {
				"local width = math.min(room.X, SCROLL_SIZE.X)",
				"local size = Vector2.new(width, SCROLL_SIZE.Y + extra)",
				"scroll.Size = UDim2.fromOffset(size.X, size.Y)",
				"return size",
			},
			phoneScale = {
				"if Viewport.isPhone() then return 1 end",
				"WebtoonPanel.bindPop(scroll, scrollScale, fitScale)",
			},
		},
		reflow = { "local rowHeight = if width < 390 then 38 else 21" },
		touch = {
			"closeButton.Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN)",
			"rebirthButton.Size = UDim2.new(1, -32, 0, Viewport.TOUCH_MIN)",
			"button.Size = UDim2.new(0.5, -21, 0, Viewport.TOUCH_MIN)",
		},
	},
	{
		name = "SummoningHall",
		active = "Active = true,",
		frame = 'local%s+panel:%s*CanvasGroup%s*=%s*new%(%s*"CanvasGroup"%s*,%s*(%b{})',
		sheet = {
			panel = "panel",
			hide = "closeButton",
			measure = "measure = layoutPanel,",
			functionName = "layoutPanel",
			layout = {
				"local phoneWidth = math.min(PHONE_MAX_WIDTH, math.max(1, math.floor(room.X)))",
				"size = Vector2.new(phoneWidth, HEADER_HEIGHT + height)",
				"panel.Size = UDim2.fromOffset(size.X, size.Y)",
				"return size",
			},
			phoneScale = { "if Viewport.isPhone() then panelScale.Scale = 1 return end" },
		},
		reflow = {
			"local compactTools = phone and phoneWidth < 420",
			"skipRow.Position = UDim2.fromOffset(0, toolsY + toolLift)",
			"wishButton.Position = UDim2.fromOffset(if compactTools then 0 else 186, toolsY)",
		},
		touch = {
			'Name = "BannerSwitcher", Position = UDim2.fromOffset(0, 0), Size = UDim2.new(1, 0, 0, 44)',
			'Text = "", Size = UDim2.new(0.5, -6, 0, 84)',
			"local touch = Viewport.TOUCH_MIN",
			"skipRow.Size = if compactTools then UDim2.new(1, 0, 0, touch) else UDim2.fromOffset(176, touch)",
			"wishButton.Size = UDim2.new(1, if compactTools then 0 else -186, 0, touch)",
		},
	},
	{
		name = "IdleSpoils",
		active = "panel.Active = true",
		sheet = {
			panel = "panel",
			hide = "closeButton",
			measure = "measure = measurePanel,",
			functionName = "measurePanel",
			layout = {
				"local width = if phone then math.min(PANEL_SIZE.X, math.floor(room.X)) else PANEL_SIZE.X",
				"panel.Size = UDim2.fromOffset(width, height)",
				"return Vector2.new(width, height)",
			},
		},
		reflow = {
			"local compact = width < PANEL_SIZE.X",
			"local height = if compact then 510 else PANEL_SIZE.Y",
		},
		touch = {
			"local actionHeight = if phone then Viewport.TOUCH_MIN else 40",
			"local actionSize = if compact then UDim2.new(1, -40, 0, actionHeight) else UDim2.fromOffset(190, actionHeight)",
			"collectButton.Size = actionSize",
			"swiftButton.Size = actionSize",
			"followButton.Size = UDim2.fromOffset(190, Viewport.TOUCH_MIN)",
		},
	},
	{
		name = "StoryEconomy",
		active = "active = true,",
		frame = "local%s+shopPanel%s*=%s*WebtoonPanel%.frame%(%s*screenGui%s*,%s*(%b{})",
		sheet = {
			panel = "shopPanel",
			hide = "shopClose",
			measure = "measure = function(room) return if Viewport.isPhone() then layoutShop(room, true) else layoutDesktopShop() end,",
			functionName = "layoutShop",
			layout = {
				"local width = math.min(SHOP_WIDTH, room.X)",
				"local size = Vector2.new(width, if phone then height else math.min(height, room.Y))",
				"shopPanel.Size = UDim2.fromOffset(size.X, size.Y)",
				"return size",
			},
		},
		reflow = { "local columns = if width >= 520 then 2 else 1" },
		touch = {
			'shopControl(shopPanel, "Close", UITheme.Glyphs.Close, UDim2.fromOffset(44, 44))',
			'shopControl(balanceBar, "GiftCode", "Gift Code", UDim2.fromOffset(100, Viewport.TOUCH_MIN))',
			'shopControl(card, "Buy", "Loading…", UDim2.new(1, -20, 0, Viewport.TOUCH_MIN))',
			"control.Size = size",
		},
	},
	{
		name = "Crew",
		active = "active = true,",
		frame = "local%s+panel%s*=%s*WebtoonPanel%.frame%(%s*shade%s*,%s*(%b{})",
		reflow = { "local split = content.AbsoluteSize.X >= 644" },
		touch = {
			"local TOUCH = theme.Sizes.TouchMin",
			'local close = button(panel, "X", UDim2.new(1, -PAD - TOUCH, 0, 8), UDim2.fromOffset(TOUCH, TOUCH)',
			'local previous = button(createPane, "<", UDim2.fromOffset(0, y), UDim2.fromOffset(TOUCH, TOUCH)',
			'local nextWord = button(createPane, ">", UDim2.new(1, -TOUCH - 2, 0, y), UDim2.fromOffset(TOUCH, TOUCH)',
			'button(panel, "Refresh", UDim2.new(1, -PAD - 142, 0, 8), UDim2.fromOffset(88, TOUCH)',
			'button(createPane, "Create Crew", UDim2.fromOffset(0, 124), UDim2.new(1, -2, 0, TOUCH)',
			'button(joinPane, "Join Crew", UDim2.fromOffset(0, 75), UDim2.new(1, -2, 0, TOUCH)',
			'button(detailsPane, "Leave Crew", UDim2.fromOffset(0, 124), UDim2.new(1, -2, 0, TOUCH)',
			'button(defensePane, "Publish Defender", UDim2.fromOffset(0, DEFENSE_TEXT_HEIGHT + 4), UDim2.new(1, -2, 0, TOUCH)',
		},
	},
	{
		name = "ManhwaIndex",
		active = "Active = true,",
		frame = 'local%s+panel:%s*Frame%s*=%s*make%(%s*"Frame"%s*,%s*gui%s*,%s*(%b{})',
		reflow = { "local wide = width >= 700 and not Viewport.isPhone()" },
		touch = {
			'make("TextButton", panel, { Name = "Close", Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN),',
			"local RAIL_WIDTH, RAIL_BUTTON_HEIGHT, RAIL_GAP = 218, 58, 12",
			"tab.Size = if wide then UDim2.fromOffset(RAIL_WIDTH - 6, RAIL_BUTTON_HEIGHT) else UDim2.fromOffset(176, 44)",
		},
	},
}

local function has(source: string, fragment: string): boolean
	local compact = source:gsub("%s+", "")
	local target = fragment:gsub("%s+", "")
	return compact:find(target, 1, true) ~= nil
end

local problems: { string } = {}

local function audit(panel: Panel, source: string, check: (boolean, string) -> ())
	local literals: { { value: string, position: number, delimiter: string } } = {}
	local code = scanStrings(source, function(value, position, delimiter)
		table.insert(literals, { value = value, position = position, delimiter = delimiter })
	end)

	local function fragments(scope: string, expected: { string }, message: string)
		for _, fragment in expected do
			check(has(scope, fragment), `{message}, expected {fragment}`)
		end
	end

	local frame = if panel.frame then code:match(panel.frame) or "" else code
	check(has(frame, panel.active), "the panel must consume desktop clicks over its backdrop")
	local sheet = panel.sheet
	if sheet then
		local attach = code:match("PhoneSheet%s*%.%s*attach%s*%(%s*(%b{})%s*%)") or ""
		check(has(attach, "panel = " .. sheet.panel .. ","), "the panel must attach to PhoneSheet")
		check(has(attach, sheet.measure), "PhoneSheet must register its measure callback")
		check(has(attach, "hide = " .. sheet.hide .. ","), "phones must use the PhoneSheet minimum-touch close button")
		local layout = code:match("local%s+function%s+" .. sheet.functionName .. "%s*%b()%s*:%s*Vector2(.-)\nend") or ""
		fragments(layout, sheet.layout, "the measure layout must use the available room width")
		if sheet.phoneScale then
			local scale = if panel.name == "SummoningHall" then "panelScale" else "scrollScale"
			check(has(attach, "scale = " .. scale .. ","), "PhoneSheet must receive the panel scale")
			fragments(code, sheet.phoneScale, "the panel scale must stay at 1 on phones")
		elseif panel.name == "IdleSpoils" then
			-- The sheet is hosted outside the scaled HUD root.
			check(has(attach, "host = gui,"), "the phone sheet must bypass the scaled HUD root")
		end
	elseif panel.name == "Crew" then
		check(has(frame, "size = UDim2.new(1, -28, 1, -60)"), "CrewBoard must fit the available area")
		fragments(code, {
			'local bounds = Instance.new("UISizeConstraint")',
			"bounds.MaxSize = Vector2.new(730, 480)",
			"bounds.Parent = panel",
		}, "CrewBoard must keep its 730 by 480 size cap")
	elseif panel.name == "ManhwaIndex" then
		fragments(code, {
			"local safe = Viewport.safeSize()",
			"local width = math.max(1, math.min(1080, safe.X - MARGIN * 2))",
			"panel.Size = UDim2.fromOffset(width, height)",
		}, "IndexPanel must size to the safe area")
	end

	fragments(code, panel.touch, "minimum touch target changed")
	fragments(code, panel.reflow, "narrow layout changed")
	check(has(code, "UITheme.Webtoon") or has(code, "Shared.WebtoonPanel"), "missing Webtoon styling")
	check(not source:lower():find("rbxassetid", 1, true), "asset ID found")

	for _, literal in literals do
		local value = literal.value
		local position = literal.position
		local quote = literal.delimiter
		local _, newlines = source:sub(1, position - 1):gsub("\n", "")
		local line = newlines + 1
		local decoded = if quote == "[" then value else decodeEscapes(value)
		-- Byte escapes can represent non-UTF-8 data. Inspect each valid multibyte sequence.
		for sequence in decoded:gmatch("[\194-\244][\128-\191]*") do
			local lead = string.byte(sequence)
			local length = if lead < 224 then 2 elseif lead < 240 then 3 else 4
			sequence = sequence:sub(1, length)
			if utf8.len(sequence) then
				local cp = utf8.codepoint(sequence)
				check(not isCjk(cp), `line {line}: CJK character U+{string.format("%X", cp)}`)
			end
		end

		local allowed = searchKeys[panel.name]
		local prefix = code:sub(1, position - 2)
		local suffix = code:sub(position + #value)
		if
			allowed
			and allowed[value]
			and (quote == '"' or quote == "'")
			and prefix:match(":%s*gsub%s*%(%s*$")
			and suffix:match("^" .. quote .. "%s*,")
		then
			continue
		end
		local lower = decoded:lower()
		for _, term in retiredTerms do
			check(not lower:find("%f[%a]" .. term .. "%f[%A]"), `line {line}: retired copy in {value}`)
		end
	end
end

for _, panel in panels do
	local function check(condition: boolean, message: string)
		if not condition then
			table.insert(problems, `{panel.name}: {message}`)
		end
	end
	local ok, issue = pcall(function()
		local source = fs.readFile(`src/StarterPlayer/StarterPlayerScripts/{panel.name}UI.client.luau`)
		audit(panel, source, check)
	end)
	if not ok then
		check(false, `could not audit source ({issue})`)
	end
end

print(`Core panels: seven panels checked, {#problems} failures`)
if #problems > 0 then
	error(table.concat(problems, "\n"), 0)
end
