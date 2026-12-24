--!strict

-- selene: allow(incorrect_standard_library_use)
local fs = require("@lune/fs")
-- selene: allow(incorrect_standard_library_use)
local luau = require("@lune/luau")
-- selene: allow(incorrect_standard_library_use)
local roblox = require("@lune/roblox")

local clients = "src/StarterPlayer/StarterPlayerScripts"
local shared = "src/ReplicatedStorage/Shared"
local function read(name: string): string
	return fs.readFile(`{shared}/{name}.luau`)
end

local function includes(source: string, context: string, ...: string)
	local compact = source:gsub("%s+", " ")
	for _, fragment in { ... } do
		assert(compact:find(fragment, 1, true), `{context}: missing {fragment}`)
	end
end

local function capture(source: string, pattern: string): string
	local value = assert(source:match(pattern), `Missing layout or contract pattern {pattern}`)
	return value
end

local function number(source: string, pattern: string): number
	return assert(tonumber(capture(source, pattern)), `Expected a number in {pattern}`)
end

local theme = luau.load(read("UITheme"), {
	environment = { Color3 = roblox.Color3, Font = roblox.Font, Enum = roblox.Enum },
})()
local chrome = theme.Webtoon.Chrome
local viewportSource = read("Viewport")
local touch = number(viewportSource, "Viewport%.TOUCH_MIN = (%d+)")
assert(touch >= 44 and chrome.CloseSize >= touch and theme.Webtoon.Sizes.TouchMin >= touch, "44px touch targets")
assert(chrome.OuterOutline >= 3 and chrome.InnerBevel > 0, "thick outer ink and visible inner bevel")

local helpers = read("WebtoonPanel")
includes(
	helpers,
	"shared chunky frame",
	"function WebtoonPanel.chunkyFrame(",
	'chunkyInset(target, "ChunkyInnerBevel")',
	'chunkyInset(art, "ChunkyHighlight")',
	"ensureBorderStroke(art, bevel, Chrome.InnerBevel)",
	"ensureBorderStroke(target, Chrome.InkOuter, Chrome.OuterOutline)"
)
includes(
	helpers,
	"shared title ribbon",
	"function WebtoonPanel.titlePlaque(",
	'plaque.Name = "ChunkyTitlePlaque"',
	"fill = Chrome.RibbonFill, bevel = Chrome.GoldBevel",
	"title.TextColor3 = Chrome.InkOuter"
)
includes(
	helpers,
	"shared close control",
	"function WebtoonPanel.chunkyCloseButton(",
	'tone = "Crimson", text = UITheme.Glyphs.Close',
	"button.BackgroundColor3 = Chrome.CloseRed",
	"UDim2.fromOffset(Chrome.CloseSize, Chrome.CloseSize)"
)
includes(
	helpers,
	"shared tactile feedback",
	"function WebtoonPanel.chunkyButton(",
	"WebtoonPanel.bindPress(button, bevel)",
	"target.Activated:Connect(function() fade:Cancel() if WebtoonPanel.isReducedMotion() then accent.BackgroundTransparency = 1 return end"
)

local phoneSheet = read("PhoneSheet")
includes(
	phoneSheet,
	"shared phone close",
	'close.Name = "SheetClose"',
	"close.Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN)",
	"close.Activated:Connect(options.onClose)",
	"options.hide.Visible = false",
	"return Vector2.new( safe.X - PhoneSheet.MARGIN * 2,"
)

local modals = {
	{
		name = "ManhwaIndex",
		board = "panel",
		ribbon = "title",
		close = "close",
		contracts = {
			'local close: TextButton = make("TextButton", panel, { Name = "Close", Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN),',
			'Name = "IndexPanel"',
			'scroller(panel, "Series")',
			'Name = "Collection"',
			'scroller(section, "Heroes")',
			"Name = world.id",
			"WebtoonPanel.chunkyButton(tab,",
		},
	},
	{
		name = "Rebirth",
		board = "body",
		ribbon = "title",
		close = "closeButton",
		contracts = {
			'local body = WebtoonPanel.frame(scroll, { name = "PrestigeBody",',
			"scroll.ClipsDescendants = false",
			"WebtoonPanel.bindPop(scroll, scrollScale, fitScale)",
			"WebtoonPanel.bindReadyPulse(rebirthButton, ICE)",
			'closeButton.Name = "Close"',
			'rebirthButton.Name = "RebirthConfirm"',
			"WebtoonPanel.chunkyButton(rebirthButton,",
			'secondaryButton("OpenIdleSpoils", "Collect rewards"',
			'secondaryButton("OpenDaoTree", "Prestige Tree"',
		},
	},
	{
		name = "IdleSpoils",
		board = "panel",
		ribbon = "titlePlate",
		close = "closeButton",
		contracts = {
			"titlePlate.Visible = not phone",
			"host = gui,",
			'actionButton("Collect", body,',
			'actionButton("SwiftHunt", body,',
			'actionButton("RewardFollowUp", body,',
			"WebtoonPanel.chunkyButton(button,",
		},
	},
	{
		name = "Feat",
		board = "board",
		ribbon = "title",
		close = "closeButton",
		contracts = {
			'local TABS = { "Feats", "This Week", "Season" }',
			"actionRemote:FireServer(Actions.Claim, track.id)",
			"actionRemote:FireServer(Actions.ClaimWeekly, weekly.id)",
			"actionRemote:FireServer(Actions.ClaimSeason)",
			"WebtoonPanel.chunkyButton(tab,",
			"WebtoonPanel.chunkyButton(button,",
		},
	},
	{
		name = "Redeem",
		board = "board",
		ribbon = "title",
		close = "closeButton",
		contracts = {
			"requestRemote:FireServer(input.Text)",
			"WebtoonPanel.chunkyButton(redeemButton,",
		},
	},
	{
		name = "Rankings",
		board = "board",
		ribbon = "title",
		close = "closeButton",
		contracts = {
			"LeaderboardRemotes.getRemote(LeaderboardRemotes.PRIZE).OnClientEvent",
			"requestRemote:FireServer(selected.id)",
			"WebtoonPanel.chunkyButton(tab,",
		},
	},
}

type Modal = { name: string, board: string, ribbon: string, close: string, contracts: { string } }

local function closeDefinition(modal: Modal, source: string): string
	return capture(source, "local " .. modal.close .. "[: =].-\n.-\nWebtoonPanel%.chunkyButton%(" .. modal.close)
end

local function run(code: string, environment: { [string]: any }): ...any
	environment.UDim2 = roblox.UDim2
	environment.Vector2 = roblox.Vector2
	environment.Chrome = chrome
	return luau.load(code, { environment = environment })()
end

local function evaluate(expression: string, environment: { [string]: any }): any
	local value = run("return " .. expression, environment)
	return value
end

local function closeSize(modal: Modal, source: string): Vector2
	local definition = closeDefinition(modal, source)
	local size = evaluate(capture(definition, "Size = (UDim2%.fromOffset%b())"), { Viewport = { TOUCH_MIN = touch } })
	return roblox.Vector2.new(size.X.Offset, size.Y.Offset)
end

local function checkCopy(source: string, name: string)
	local lower = source:lower()
	for _, token in { "rbxassetid", "datastore", "robux", "marketplaceservice", "serverscriptservice" } do
		assert(not lower:find(token, 1, true), `{name}: forbidden source token {token}`)
	end
	if name == "Redeem" then
		assert(not lower:find("reward", 1, true), "Redeem: forbidden source token reward")
	end
	local decoded = source:gsub("\\u{(%x+)}", function(hex)
		return utf8.char(assert(tonumber(hex, 16)))
	end)
	for _, point in utf8.codes(decoded) do
		local cjk = (point >= 0x2E80 and point <= 0x9FFF)
			or (point >= 0xAC00 and point <= 0xD7FF)
			or (point >= 0xF900 and point <= 0xFAFF)
			or (point >= 0x20000 and point <= 0x323AF)
		assert(not cjk, string.format("%s: unexpected CJK character U+%04X", name, point))
	end
	-- Allow the lookup key used to normalize the old server notice before display.
	lower = lower:gsub(':gsub%("dao seal", "prestige seal"%)', "")
	-- Scan literal text for retired copy. Identifiers such as MurimFrame and OpenDaoTree remain valid.
	for _, pattern in { '"([^"\n]*)"', "'([^'\n]*)'", "`([^`\n]*)`" } do
		for literal in lower:gmatch(pattern) do
			for _, term in
				{
					"murim",
					"hanzi",
					"jianghu",
					"wuxia",
					"cultivat%a*",
					"qi",
					"sect",
					"dao",
					"idle spoils",
					"squad lv",
					"squad level",
				}
			do
				assert(not literal:find("%f[%a]" .. term .. "%f[%A]"), `{name}: retired copy {literal}`)
			end
		end
	end
end

local function checkModal(modal: Modal, source: string)
	local name, close = modal.name, modal.close
	includes(
		source,
		name,
		"Enum.ScreenInsets.DeviceSafeInsets",
		"PanelRouter.register(",
		"InfoTip.attachBeside(" .. close .. ",",
		modal.board .. ".ClipsDescendants = false",
		"WebtoonPanel.chunkyFrame(" .. modal.board .. ", { fill = Chrome.NavyPanel,",
		"WebtoonPanel.chunkyFrame(" .. modal.ribbon .. ", { fill = Chrome.RibbonFill, bevel = Chrome.GoldBevel })",
		"WebtoonPanel.chunkyButton(" .. close .. ",",
		"bevel = Chrome.CloseRedHighlight",
		close .. ".BackgroundColor3 = Chrome.CloseRed"
	)
	local size = closeSize(modal, source)
	assert(size.X >= touch and size.Y >= touch, `{name}: close must be at least 44px`)
	if name ~= "ManhwaIndex" then
		includes(
			source,
			name,
			"PhoneSheet.attach(",
			"hide = closeButton,",
			'style = "webtoon"',
			"sheetClose.BackgroundColor3 = Chrome.CloseRed",
			"WebtoonPanel.chunkyFrame(header, { fill = Chrome.RibbonFill, bevel = Chrome.GoldBevel })",
			"sheetTitle.TextWrapped = true"
		)
		if name ~= "IdleSpoils" then
			includes(source, name, "Viewport.adapt(title, { Visible = true }, { Visible = false })")
		end
	end
	assert(not source:find('SetAttribute%s*%(%s*"ActivePanel"'), `{name}: only PanelRouter owns ActivePanel`)
	checkCopy(source, name)
	includes(source, name, table.unpack(modal.contracts))
end

local sources: { [string]: string } = {}
local mutations = 0
for _, modal in modals do
	local path = `{clients}/{modal.name}UI.client.luau`
	local source = fs.readFile(path)
	assert(luau.load(source, { debugName = path }), `{modal.name}: compile failed`)
	checkModal(modal, source)
	sources[modal.name] = source

	local function rejects(mutant: string, reason: string)
		assert(mutant ~= source, `{modal.name}: mutation did not change the source`)
		assert(luau.load(mutant), `{modal.name}: mutation must remain valid Luau`)
		local ok, problem = pcall(checkModal, modal, mutant)
		assert(not ok and tostring(problem):find(reason, 1, true), `{modal.name}: mutation must fail with {reason}`)
		mutations += 1
	end

	rejects(
		(
			source:gsub(
				"WebtoonPanel%.chunkyFrame%(" .. modal.board .. ",",
				"WebtoonPanel.dress(" .. modal.board .. ",",
				1
			)
		),
		"missing WebtoonPanel.chunkyFrame(" .. modal.board
	)
	rejects(
		(source:gsub("fill = Chrome%.RibbonFill", "fill = Chrome.NavyPanel", 1)),
		"missing WebtoonPanel.chunkyFrame(" .. modal.ribbon
	)
	rejects(
		(
			source:gsub(
				modal.close .. "%.BackgroundColor3 = Chrome%.CloseRed",
				modal.close .. ".BackgroundColor3 = Chrome.Navy",
				1
			)
		),
		modal.close .. ".BackgroundColor3 = Chrome.CloseRed"
	)
	local definition = closeDefinition(modal, source)
	local start, finish = source:find(definition, 1, true)
	assert(start and finish, `{modal.name}: missing close definition for mutation`)
	local shrunk = definition:gsub("Size = UDim2%.fromOffset%b()", "Size = UDim2.fromOffset(28, 28)", 1)
	rejects(source:sub(1, start - 1) .. shrunk .. source:sub(finish + 1), "close must be at least 44px")
	rejects(source .. '\nlocal unexpectedAsset = "rbxassetid://0"\n', "forbidden source token rbxassetid")
	rejects(source .. '\nlocal unexpectedText = "' .. utf8.char(0x6F22) .. '"\n', "unexpected CJK character")
end

-- Evaluate the sizing and placement expressions directly from the clients. Safe widths and heights
-- model phone notches and the home bar, using the same bounds as the layout smoke check in landscape.
local gap = number(viewportSource, "Viewport%.GAP_MIN = (%d+)")
local phoneLimit = number(viewportSource, "Viewport%.PHONE_MAX_SHORT_SIDE = (%d+)")
local header = number(phoneSheet, "PhoneSheet%.HEADER = (%d+)")
local topbarButtons = number(phoneSheet, "PhoneSheet%.TOPBAR_BUTTONS = (%d+)")
local trackConfig = luau.load(read("FeatConfig"))()
local sheetInsets = capture(phoneSheet, "(local left = math%.max%b()\n\t\tlocal right = [^\n]+)")
local sheetClose = capture(phoneSheet, "close%.Position = (UDim2%.new%b())")

local function designSize(source: string, name: string): (string, Vector2)
	local alias = if name == "Rebirth" then "SCROLL_SIZE" elseif name == "IdleSpoils" then "PANEL_SIZE" else "BOARD_SIZE"
	local env = {
		FeatConfig = trackConfig,
	}
	if name == "Feat" then
		for _, constant in { "ROWS_TOP", "RUNG_HEIGHT", "ROW_GAP" } do
			env[constant] = number(source, "local " .. constant .. " = (%d+)")
		end
	end
	return alias, evaluate(capture(source, "local " .. alias .. " = (Vector2%.new%b())"), env)
end

local function checkSheet(
	context: string,
	source: string,
	name: string,
	safe: Vector2,
	sideInset: number,
	viewport: any
)
	local topbarRight = 108
	local sheet = { HEADER = header, TOPBAR_BUTTONS = topbarButtons }
	local left, right = run(sheetInsets .. "\nreturn left, right", {
		Viewport = viewport,
		PhoneSheet = sheet,
		topbar = { Min = { X = sideInset + topbarRight } },
		insets = { left = sideInset },
	})
	local closePosition = evaluate(sheetClose, { Viewport = viewport, PhoneSheet = sheet })
	local y = closePosition.Y.Offset
	local titleWidth = safe.X - left - right
	assert(y >= 0 and y + touch <= safe.Y, `{context}: sheet header leaves the safe area`)
	assert(left >= topbarButtons - sideInset, `{context}: title sits under the Roblox menu`)
	assert(
		titleWidth >= 88 and left + titleWidth <= safe.X + closePosition.X.Offset - touch,
		`{context}: sheet title and close overlap or have insufficient space`
	)

	local alias, size = designSize(source, name)
	local widthExpression = if alias == "BOARD_SIZE"
		then capture(source, "local size = (if Viewport%.isPhone%(%) then Vector2%.new[^\n]+)")
		else capture(source, "local function measure.-\n.-local width = ([^\n]+)")
	local room = roblox.Vector2.new(safe.X - 2 * gap, safe.Y - header)
	local measured = evaluate(widthExpression, { [alias] = size, Viewport = viewport, phone = true, room = room })
	local width = if typeof(measured) == "Vector2" then measured.X else measured
	assert(width > 0 and width <= room.X, `{context}: phone board exceeds the sheet width`)
end

local function verifyPlacement(
	context: string,
	safe: Vector2,
	board: Vector2,
	origin: Vector2,
	scale: number,
	titlePosition: UDim2,
	titleAnchor: Vector2,
	titleSize: UDim2,
	closePosition: UDim2,
	closeAnchor: Vector2,
	close: Vector2
)
	local function start(position: UDim2, anchor: Vector2, size: Vector2): Vector2
		return roblox.Vector2.new(
			board.X * position.X.Scale + position.X.Offset,
			board.Y * position.Y.Scale + position.Y.Offset
		) - roblox.Vector2.new(size.X * anchor.X, size.Y * anchor.Y)
	end
	local size = roblox.Vector2.new(titleSize.X.Offset, titleSize.Y.Offset)
	local title = start(titlePosition, titleAnchor, size)
	local button = start(closePosition, closeAnchor, close)
	local rim = chrome.OuterOutline
	assert(title.Y < 0 and title.Y + size.Y > 0, `{context}: ribbon must cross the board's top edge`)
	assert(origin.Y + (title.Y - rim) * scale >= 0, `{context}: ribbon outline leaves the safe area`)
	assert(origin.X + (title.X - rim) * scale >= 0, `{context}: ribbon starts outside the safe area`)
	assert(origin.X + (title.X + size.X + rim) * scale <= safe.X, `{context}: ribbon ends outside the safe area`)
	assert(math.min(close.X, close.Y) * scale >= touch, `{context}: rendered close is smaller than 44px`)
	assert(button.X >= 0 and button.X + close.X <= board.X, `{context}: close escapes board width`)
	assert(button.Y >= 0 and button.Y + close.Y <= board.Y, `{context}: close escapes board height`)
	assert(
		title.X + size.X + rim <= button.X - rim or title.Y + size.Y + rim <= button.Y - rim,
		`{context}: ribbon overlaps the close target`
	)
end

for _, viewport in
	{
		{ 390, 844, 366, 810 },
		{ 360, 780, 360, 780 },
		{ 320, 568, 320, 568 },
		{ 844, 390, 750, 369 },
		{ 1024, 768, 1024, 768 },
	}
do
	local width, height, safeWidth, safeHeight = table.unpack(viewport)
	local safe = roblox.Vector2.new(safeWidth, safeHeight)
	local full = roblox.Vector2.new(width, height)
	local topbarHeight = 36
	local phone = math.min(width, height) <= phoneLimit
	local sideInset = (width - safeWidth) / 2
	for _, modal in modals do
		local name = modal.name
		local source = sources[name]
		local context = `{name} at {width}x{height}`
		local definition = closeDefinition(modal, source)
		local viewportAPI = {
			GAP_MIN = gap,
			TOUCH_MIN = touch,
			isPhone = function()
				return phone
			end,
			size = function()
				return full
			end,
			safeSize = function()
				return safe
			end,
			topbar = function()
				return { Height = topbarHeight }
			end,
			insets = function()
				return { top = 0 }
			end,
		}
		local baseClose = closeSize(modal, source)
		if name == "ManhwaIndex" then
			local prefix = capture(source, "local function layout%(%)\n(.-)\n\tlocal wide")
			local margin = number(source, "local MARGIN, GAP = (%d+)")
			local board, title = run(
				"local MARGIN = " .. margin .. "\nlocal panel, title = {}, {}\n" .. prefix .. "\nreturn panel, title",
				{ Viewport = viewportAPI }
			)
			local size = roblox.Vector2.new(board.Size.X.Offset, board.Size.Y.Offset)
			local origin = roblox.Vector2.new(board.Position.X.Offset, board.Position.Y.Offset) - size / 2
			local ribbonTop = origin.Y + title.Position.Y.Offset - chrome.OuterOutline
			assert(ribbonTop >= topbarHeight, `{context}: ribbon overlaps the Roblox topbar`)
			verifyPlacement(
				context,
				safe,
				size,
				origin,
				1,
				title.Position,
				roblox.Vector2.zero,
				title.Size,
				evaluate(capture(definition, "Position = (UDim2%.new%b())"), {
					Viewport = viewportAPI,
					MARGIN = margin,
					HEADER = number(source, "local HEADER, TAB_HEIGHT = (%d+)"),
				}),
				roblox.Vector2.zero,
				baseClose
			)
		elseif phone then
			checkSheet(context, source, name, safe, sideInset, viewportAPI)
		else
			local sizeAlias, size = designSize(source, name)
			local scale, topLeft, titlePosition, titleSize, titleAnchor
			if name == "IdleSpoils" then
				local rootSize
				scale, rootSize = run(
					capture(source, "(local function rescale%(%)\n.-\nend)")
						.. "\nrescale()\nreturn rootScale.Scale, root.Size",
					{
						Viewport = viewportAPI,
						REF_HEIGHT = number(source, "local REF_HEIGHT = (%d+)"),
						MIN_WIDTH = number(source, "local MIN_WIDTH = (%d+)"),
						rootScale = {},
						root = {},
						placeChest = function() end,
					}
				)
				local placement = evaluate(capture(source, "local panel = frame[^\n]+(UDim2%.new%b())"), {})
				topLeft = roblox.Vector2.new(
					rootSize.X.Offset * placement.X.Scale + placement.X.Offset,
					rootSize.Y.Offset * placement.Y.Scale + placement.Y.Offset
				) * scale
				local ribbon = capture(source, "local titlePlate = frame[^\n]+")
				titlePosition = evaluate(capture(ribbon, "(UDim2%.new%b())"), {})
				titleSize = evaluate(capture(ribbon, "(UDim2%.fromOffset%b())"), {})
				titleAnchor = roblox.Vector2.zero
			else
				local scaleSource = capture(source, "(local function fitScale%(%)%s*:%s*number\n.-\nend)")
				scale = run(scaleSource .. "\nreturn fitScale()", {
					Viewport = viewportAPI,
					[sizeAlias] = size,
					Workspace = { CurrentCamera = { ViewportSize = safe } },
				})
				includes(source, name, "UDim2.fromScale(0.5, 0.5)", "AnchorPoint = Vector2.new(0.5, 0.5)")
				topLeft = (safe - size * scale) / 2
				if name == "Rebirth" then
					local body = capture(source, "local body = WebtoonPanel%.frame%(scroll, (%b{})")
					local offset = evaluate(capture(body, "position = (UDim2%.fromOffset%b())"), {})
					local inset = evaluate(capture(body, "size = (UDim2%.new%b())"), {})
					topLeft += roblox.Vector2.new(offset.X.Offset, offset.Y.Offset) * scale
					size += roblox.Vector2.new(inset.X.Offset, inset.Y.Offset)
					includes(source, name, "local title = label(body,")
				end
				local ribbon = capture(source, "local title = label.-(%b{})")
				titlePosition = evaluate(capture(ribbon, "Position = (UDim2%.new%b())"), {})
				titleSize = evaluate(capture(ribbon, "Size = (UDim2%.fromOffset%b())"), {})
				titleAnchor = evaluate(capture(ribbon, "AnchorPoint = (Vector2%.new%b())"), {})
			end
			local scaleValue = { Scale = scale }
			local visibleClose = evaluate(capture(source, "local size = (math%.ceil%(Viewport%.TOUCH_MIN / [^\n]+)"), {
				Viewport = viewportAPI,
				rootScale = scaleValue,
				scrollScale = scaleValue,
				boardScale = scaleValue,
			})
			local titleLeft = topLeft.X
				+ (size.X * titlePosition.X.Scale + titlePosition.X.Offset - titleSize.X.Offset * titleAnchor.X)
					* scale
			assert(
				titleLeft - chrome.OuterOutline * scale >= topbarButtons - sideInset,
				`{context}: ribbon sits under the Roblox menu`
			)
			verifyPlacement(
				context,
				safe,
				size,
				topLeft,
				scale,
				titlePosition,
				titleAnchor,
				titleSize,
				evaluate(capture(definition, "Position = (UDim2%.new%b())"), {}),
				evaluate(capture(definition, "AnchorPoint = (Vector2%.new%b())"), {}),
				roblox.Vector2.new(visibleClose, visibleClose)
			)
		end
	end
end

print("secondarymodalschrome: six modal routes, touch targets, and ribbon clearance across five viewports verified")
print(`secondarymodalschrome: rejected {mutations} mutations ({#modals} modals, {mutations / #modals} each)`)
print("secondarymodalschrome: OK")
