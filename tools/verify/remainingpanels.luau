--!strict

-- Selene's Roblox standard library does not recognize Lune's string module paths.
-- selene: allow(incorrect_standard_library_use)
local fs = require("@lune/fs")

-- Keep the literal and escape handling aligned with corepanels.luau.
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
}

local searchKeys: { [string]: { [string]: boolean } } = {
	Raid = { ["Murim Chronicles"] = true },
	Agenda = { ["Sect Trials"] = true, ["Murim Chronicles"] = true },
	WelcomeBack = {
		["The sect welcomes you back"] = true,
		["You cultivated in seclusion"] = true,
		["Your meridians gathered ([%d,.]+) Qi"] = true,
		["The sect welcomes you back after (%d+) days with"] = true,
	},
}

type Rule = { scope: string?, expected: { string }, description: string }
type Panel = { name: string, sheet: { string }?, rules: { Rule }, unscaled: boolean? }

local function inFunction(name: string): string
	return "local%s+function%s+" .. name .. "%s*%b()(.-)\nend"
end

local panels: { Panel } = {
	{
		name = "Tower",
		unscaled = true,
		rules = {
			{
				scope = inFunction("page"),
				description = "pages must fit the viewport and consume clicks over the shade",
				expected = {
					'shade:SetAttribute("FullBleed", true)',
					"local root = WebtoonPanel.frame(shade, {",
					"size = UDim2.new(1, -24, 1, -24)",
					"active = true,",
					'local limit = Instance.new("UISizeConstraint")',
					"limit.MaxSize = Vector2.new(520, headerHeight + contentHeight)",
					"limit.Parent = root",
					'button(root, "Back", "Arena", UDim2.new(1, -96, 0, 12), UDim2.fromOffset(84, Viewport.TOUCH_MIN)',
				},
			},
			{
				description = "navigation and climb actions must keep their phone touch heights",
				expected = {
					"control.Size = size",
					"local width = UDim2.new(0.5, -GUTTER - Viewport.GAP_MIN / 2, 0, 48)",
					'local story = button(campaign, "Storyline", "Manhwa Worlds", UDim2.fromOffset(GUTTER, 77), UDim2.new(1, -2 * GUTTER, 0, 47)',
					'button(board, "Attempt", "Climb", UDim2.fromOffset(10, 122), UDim2.new(1, -20, 0, Viewport.TOUCH_MIN)',
					'local sweepButton = button(board, "Sweep", "Swift Ascent", UDim2.new(1 - SWEEP_SHARE, 4, 0, 122), UDim2.new(SWEEP_SHARE, -14, 0, Viewport.TOUCH_MIN)',
					"attemptButton.Size = if sweepFloor then UDim2.new(1 - SWEEP_SHARE, -20, 0, Viewport.TOUCH_MIN) else UDim2.new(1, -20, 0, Viewport.TOUCH_MIN)",
				},
			},
		},
	},
	{
		name = "Raid",
		unscaled = true,
		sheet = { "panel = board,", "measure = measureRaid," },
		rules = {
			{
				description = "the board must consume desktop clicks and keep its close and action touch sizes",
				expected = {
					"local board = frame(shade,",
					"board.Active = true",
					"closeButton.Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN)",
					"button.Size = UDim2.new(1, -24, 0, Viewport.TOUCH_MIN)",
				},
			},
			{
				scope = inFunction("measureRaid"),
				description = "the board must fit the available phone room",
				expected = {
					"local phone = Viewport.isPhone()",
					"local available = if phone then room else Viewport.safeSize() - Vector2.new(24, 24)",
					"local size = Vector2.new(math.min(available.X, BOARD_SIZE.X), math.min(available.Y, BOARD_SIZE.Y))",
					"board.Size = UDim2.fromOffset(size.X, size.Y)",
					"return size",
				},
			},
		},
	},
	{
		name = "DaoTree",
		sheet = { "panel = scroll,", "measure = measure,", "scale = scrollScale," },
		rules = {
			{
				description = "the scroll must consume desktop clicks and keep 64px node height",
				expected = { "local scroll = frame(shade,", "scroll.Active = true", "local NODE_HEIGHT = 64" },
			},
			{
				scope = inFunction("fitScale"),
				description = "the tree scale must stay at 1 on phones",
				expected = { "if Viewport.isPhone() then return 1 end" },
			},
			{
				scope = inFunction("measure"),
				description = "the tree must fit the room, stack actions on narrow screens, and keep phone touch sizes",
				expected = {
					"local width = math.min(SCROLL_SIZE.X, math.floor(room.X))",
					"local size = Vector2.new(width,",
					"scroll.Size = UDim2.fromOffset(size.X, size.Y)",
					"return size",
					"local narrow = width < 500",
					"local detailHeight = if narrow then 120 else 84",
					"local phone = Viewport.isPhone()",
					"local actionHeight = if phone then Viewport.TOUCH_MIN else 40",
					"view.button.Size = UDim2.fromOffset(nodeWidth, NODE_HEIGHT)",
					"if narrow then buyButton.Position = UDim2.fromOffset(16, actionY)",
					"buyButton.Size = UDim2.fromOffset(available, actionHeight)",
					"respecButton.Position = UDim2.fromOffset(16, actionY + actionHeight + 8)",
					"respecButton.Size = UDim2.fromOffset(sideWidth, actionHeight)",
					"backButton.Position = UDim2.fromOffset(24 + sideWidth, actionY + actionHeight + 8)",
					"backButton.Size = UDim2.fromOffset(sideWidth, actionHeight)",
					"buyButton.Size = UDim2.fromOffset(buyWidth, actionHeight)",
					"respecButton.Size = UDim2.fromOffset(otherWidth, actionHeight)",
					"backButton.Size = UDim2.fromOffset(otherWidth, actionHeight)",
				},
			},
		},
	},
	{
		name = "Agenda",
		sheet = { "panel = board,", "measure = measureAgenda,", "scale = boardScale," },
		rules = {
			{
				scope = "local%s+board%s*=%s*WebtoonPanel%.frame%(%s*shade%s*,%s*(%b{})",
				description = "the board must consume desktop clicks over the shade",
				expected = { "active = true," },
			},
			{
				description = "close and row actions must keep their phone touch sizes",
				expected = {
					"local ACTION_WIDTH = 68",
					"closeButton.Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN)",
					"button.Size = UDim2.fromOffset(ACTION_WIDTH, Viewport.TOUCH_MIN)",
				},
			},
			{
				scope = inFunction("fitScale"),
				description = "the board's fitted scale must be 1 on phones",
				expected = { "if Viewport.isPhone() then return 1 end" },
			},
			{
				scope = inFunction("measureAgenda"),
				description = "PhoneSheet must pass the room through to the board layout",
				expected = { "return measure(room, top)" },
			},
			{
				scope = inFunction("measure"),
				description = "the board must fit the room and use one column on phones",
				expected = {
					"compact = Viewport.isPhone()",
					"local width = if compact then math.min(540, room.X) else BOARD_WIDTH",
					"local columnWidth = if compact then width - 2 * BOARD_PAD else (width - 3 * BOARD_PAD) / 2",
					"local challengeTop = if compact then dailyBottom + 8 else y",
					"local challengeX = if compact then BOARD_PAD else 2 * BOARD_PAD + columnWidth",
					"local size = Vector2.new(width, math.max(dailyBottom, challengesBottom) + 8)",
					"board.Size = UDim2.fromOffset(size.X, size.Y)",
					"return size",
				},
			},
		},
	},
	{
		name = "Herald",
		rules = {
			{
				description = "the display-only banner must stay inactive and use Webtoon colors and sans-serif type",
				expected = {
					"banner.Active = false",
					"local Colors = UITheme.Webtoon.Colors",
					"banner.BackgroundColor3 = Colors.PanelDark",
					"bannerStroke.Color = Colors.SystemCyan",
					"text.TextColor3 = Colors.TextLight",
					"text.FontFace = UITheme.Webtoon.Faces.Caption",
				},
			},
			{
				scope = inFunction("fit"),
				description = "the banner must scale to the available viewport width",
				expected = { "bannerScale.Scale = math.min(1, (Viewport.size().X - 24) / BANNER_SIZE.X)" },
			},
			{
				description = "the banner must size to its design dimensions and refit on viewport changes",
				expected = {
					"banner.Size = UDim2.fromOffset(BANNER_SIZE.X, BANNER_SIZE.Y)",
					"bannerScale.Parent = banner",
					"fit()\nViewport.onChanged(fit)",
				},
			},
		},
	},
	{
		name = "StarterDraft",
		sheet = {
			"panel = panel,",
			"scale = panelScale,",
			"measure = function(room: Vector2): Vector2 if Viewport.isPhone() then return layoutPhone(room) end",
		},
		rules = {
			{
				scope = "local%s+panel%s*=%s*frame%(%s*screenGui%s*,%s*(%b{})",
				description = "the panel must consume desktop clicks above the backdrop",
				expected = { "Active = true,", "ZIndex = 2," },
			},
			{
				scope = inFunction("updateScale"),
				description = "the hosted panel must keep its scale at 1",
				expected = { "if sheet and sheet.hosted() then panelScale.Scale = 1 return end" },
			},
			{
				scope = inFunction("layoutPhone"),
				description = "cards must stack within the phone room with minimum-touch actions",
				expected = {
					"local width = room.X",
					"local innerW = width - pad * 2",
					"currentCard.root.Size = UDim2.fromOffset(innerW, cardHeight)",
					"y += cardHeight + 12 bankedCard.root.Position = UDim2.fromOffset(pad, y)",
					"bankedCard.root.Size = UDim2.fromOffset(innerW, cardHeight)",
					"panel.Size = UDim2.fromOffset(width, totalH)",
					"return Vector2.new(width, totalH)",
					"local touch = Viewport.TOUCH_MIN",
					"layoutCardButtons(currentCard, touch)",
					"layoutCardButtons(bankedCard, touch)",
					"rerollButton.Size = UDim2.fromOffset(halfW, touch)",
					"skipButton.Size = UDim2.fromOffset(halfW, touch)",
				},
			},
			{
				scope = inFunction("layoutCardButtons"),
				description = "bank and claim buttons must use the layout's touch height",
				expected = {
					"card.bankButton.Size = UDim2.new(0.47, -pad, 0, buttonHeight)",
					"card.claimButton.Size = UDim2.new(0.49, -pad, 0, buttonHeight)",
					"card.claimButton.Size = UDim2.new(1, -pad * 2, 0, buttonHeight)",
				},
			},
			{
				description = "the resume button must keep its phone touch height",
				expected = { "resumeButton.Size = UDim2.fromOffset(width, Viewport.TOUCH_MIN)" },
			},
		},
	},
	{
		name = "WelcomeBack",
		unscaled = true,
		rules = {
			{
				scope = inFunction("panelMetrics"),
				description = "the panel must fit the safe area and keep its phone Continue height",
				expected = {
					"local width = math.clamp(safe.X - SCREEN_GAP * 2, 1, PANEL_WIDTH)",
					"local height = math.min(math.max(contentHeight, 64) + chrome, math.max(1, safe.Y - top - SCREEN_GAP))",
					"local buttonHeight = if phone then Viewport.TOUCH_MIN else 36",
					"return width, height, top, buttonHeight",
				},
			},
			{
				description = "the scroll must accept input and Continue must use the measured touch height",
				expected = {
					"local SCREEN_GAP = 12",
					"body.Active = true",
					"local width, height, top, buttonHeight = panelMetrics(Viewport.safeSize(), contentHeight, Viewport.isPhone())",
					"panel.Size = UDim2.fromOffset(width, height)",
					"button.Size = UDim2.new(1, -PANEL_PADDING * 2, 0, buttonHeight)",
				},
			},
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

	if panel.sheet then
		local attach = code:match("PhoneSheet%s*%.%s*attach%s*%(%s*(%b{})%s*%)") or ""
		for _, fragment in panel.sheet do
			check(has(attach, fragment), `PhoneSheet attachment must include {fragment}`)
		end
		check(has(attach, "hide = closeButton,"), "phones must use the PhoneSheet minimum-touch close button")
	end
	if panel.unscaled then
		check(not code:find("UIScale", 1, true), "the panel must stay unscaled")
	end
	for _, rule in panel.rules do
		local scope = if rule.scope then code:match(rule.scope) or "" else code
		for _, fragment in rule.expected do
			check(has(scope, fragment), `{rule.description}, expected {fragment}`)
		end
	end

	check(has(code, "UITheme.Webtoon"), "missing Webtoon styling")
	-- WelcomeBack's existing label default uses the shared sans-serif body face.
	local styleCode = if panel.name == "WelcomeBack"
		then code:gsub("\n\tl%.FontFace = UITheme%.Faces%.Body\n", "\n", 1)
		else code
	for _, legacy in
		{
			"Colors%s*%.%s*Lacquer",
			"Colors%s*%.%s*Gold",
			"Colors%s*%.%s*Parchment",
			"Faces%s*%.%s*Serif",
			"%f[%w_]UITheme%s*%.%s*Colors%f[^%w_]",
			"%f[%w_]UITheme%s*%.%s*Faces%f[^%w_]",
		}
	do
		local matched = styleCode:match(legacy)
		check(matched == nil, `legacy styling: {matched}`)
	end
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
		-- Word boundaries keep compound identifiers such as DaoTree and MurimDock out of the copy check.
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

local viewport = fs.readFile("src/ReplicatedStorage/Shared/Viewport.luau")
local touchMin = tonumber(viewport:match("\nViewport%.TOUCH_MIN%s*=%s*(%d+)%s*\n"))
if not touchMin or touchMin < 44 then
	table.insert(problems, "Viewport.TOUCH_MIN must be at least 44")
end
local phoneSheet = fs.readFile("src/ReplicatedStorage/Shared/PhoneSheet.luau")
for _, fragment in
	{
		"close.Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN)",
		"if options.hide then options.hide.Visible = false end",
		"if hosted then if options.scale then options.scale.Scale = 1 end",
	}
do
	if not has(phoneSheet, fragment) then
		table.insert(problems, "PhoneSheet phone close or scale behavior changed, expected " .. fragment)
	end
end

print(`Remaining panels: seven panels checked, {#problems} failures`)
if #problems > 0 then
	error(table.concat(problems, "\n"), 0)
end
