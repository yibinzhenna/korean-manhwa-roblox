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
	return assert(source:match(pattern), `Missing layout or contract pattern {pattern}`)
end

local function measure(source: string, pattern: string): number
	local value = capture(source, pattern)
	return assert(tonumber(value), `Expected a number in {pattern}`)
end

local theme = luau.load(read("UITheme"), {
	environment = { Color3 = roblox.Color3, Font = roblox.Font, Enum = roblox.Enum },
})()
local chrome = theme.Webtoon.Chrome
local touch = measure(read("Viewport"), "Viewport%.TOUCH_MIN = (%d+)")
assert(touch >= 44 and chrome.CloseSize >= touch and theme.Webtoon.Sizes.TouchMin >= touch, "44px touch targets")
assert(chrome.OuterOutline >= 3 and chrome.InnerBevel > 0, "thick outer ink and visible inner bevel")

local helpers = read("WebtoonPanel")
includes(
	helpers,
	"shared chunky frame",
	'chunkyInset(target, "ChunkyInnerBevel")',
	"ensureBorderStroke(art, bevel, Chrome.InnerBevel)",
	"ensureBorderStroke(target, Chrome.InkOuter, Chrome.OuterOutline)"
)
includes(
	helpers,
	"shared title ribbon",
	'plaque.Name = "ChunkyTitlePlaque"',
	"fill = Chrome.RibbonFill, bevel = Chrome.GoldBevel",
	"title.TextColor3 = Chrome.InkOuter"
)
includes(
	helpers,
	"shared close control",
	'tone = "Crimson", text = UITheme.Glyphs.Close',
	"button.BackgroundColor3 = Chrome.CloseRed",
	"UDim2.fromOffset(Chrome.CloseSize, Chrome.CloseSize)"
)
includes(
	helpers,
	"shared tactile feedback",
	"WebtoonPanel.bindPress(button, bevel)",
	"target.Activated:Connect(function() fade:Cancel() if WebtoonPanel.isReducedMotion() then accent.BackgroundTransparency = 1 return end"
)
local phoneSheet = read("PhoneSheet")
includes(
	phoneSheet,
	"shared phone close",
	'close.Name = "SheetClose"',
	"close.Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN)",
	"close.Activated:Connect(options.onClose)"
)

local sources: { [string]: string } = {}
for _, name in { "SummoningHall", "Storyline", "StoryEconomy", "Crew" } do
	local path = `{clients}/{name}UI.client.luau`
	local source = fs.readFile(path)
	assert(luau.load(source, { debugName = path }), `{name}: compile failed`)
	sources[name] = source
	includes(
		source,
		name,
		"Enum.ScreenInsets.DeviceSafeInsets",
		"PanelRouter.register(",
		"WebtoonPanel.chunkyFrame(",
		"WebtoonPanel.titlePlaque(",
		"WebtoonPanel.chunkyButton(",
		"Chrome.GoldBevel"
	)
	if name ~= "Crew" then
		includes(
			source,
			name,
			"PhoneSheet.attach(",
			'style = "webtoon"',
			'"SheetClose"',
			"Viewport.TOUCH_MIN",
			"WebtoonPanel.isReducedMotion()"
		)
	end
	assert(not source:find('SetAttribute%s*%(%s*"ActivePanel"'), `{name}: only PanelRouter owns ActivePanel`)

	-- Keep checking the output text while allowing the legacy server notice to be normalized.
	local lower = source:gsub(':gsub%("Sect Trials", "Faction Trials"%)', ""):lower()
	for _, forbidden in
		{
			"rbxassetid",
			"datastore",
			"robux",
			"marketplaceservice",
			"serverscriptservice",
			"murim",
			"hanzi",
			"jianghu",
			"wuxia",
			"cultivat",
			"%f[%a]qi%f[%A]",
			"%f[%a]sect%f[%A]",
		}
	do
		assert(not lower:find(forbidden), `{name}: forbidden source token {forbidden}`)
	end
	for _, point in utf8.codes(source) do
		local cjk = (point >= 0x2E80 and point <= 0x9FFF)
			or (point >= 0xAC00 and point <= 0xD7FF)
			or (point >= 0xF900 and point <= 0xFAFF)
			or (point >= 0x20000 and point <= 0x323AF)
		assert(not cjk, string.format("%s: unexpected CJK character U+%04X", name, point))
	end
end

local summon = sources.SummoningHall
includes(
	summon,
	"Summoning Hall",
	'WebtoonPanel.titlePlaque(header, "SUMMON"',
	"WebtoonPanel.chunkyFrame(shell,",
	"WebtoonPanel.chunkyFrame(featuredPanel,",
	"WebtoonPanel.chunkyFrame(bannerPanel,",
	'Name = "Close"',
	"WebtoonPanel.chunkyButton(closeButton,",
	"closeButton.BackgroundColor3 = Chrome.CloseRed",
	"UDim2.fromOffset(Chrome.CloseSize, Chrome.CloseSize)",
	"hide = closeButton",
	"roots = { backdrop, panel }",
	"close = { closeButton, backdrop }",
	"SummonFeedback.pickMilestone(",
	"reveal.setReceipt(",
	"bindSpring(singleButton, false)",
	"bindSpring(standardTab, true)",
	"WebtoonPanel.chunkyButton(tab,",
	"WebtoonPanel.chunkyButton(b,",
	"WebtoonPanel.chunkyButton(skipRow,",
	"WebtoonPanel.chunkyButton(wishButton,",
	'RevealControl = "Gold"'
)

local story = sources.Storyline
includes(
	story,
	"Storyline",
	'name = "StorylineWindow"',
	'WebtoonPanel.titlePlaque(body, "STORYLINE"',
	'ribbon.titleLabel.Text = if isTower then "RIFT TOWER" else "STORYLINE"',
	'WebtoonPanel.chunkyCloseButton(body, nil, { name = "Close" })',
	"closeButton.Size = UDim2.fromOffset(closeSize, closeSize)",
	"local closeSize = Viewport.TOUCH_MIN",
	"hide = closeButton",
	"roots = { shade, panel }",
	"close = { closeButton, shade }",
	'Name = "TowerCampaignTab"',
	'Name = "WorldTabs"',
	"Actions.ChallengeTower",
	"BossClearFeedback.evaluate(",
	"WebtoonPanel.shadow(body)",
	"WebtoonPanel.bindPop(panel, panelScale, fitScale)",
	"popPanel(true)",
	"popPanel(false,",
	"closeDelay = WebtoonPanel.PopCloseTime",
	"styleButton(towerCampaignTab)",
	"styleButton(legacyCampaignTab)",
	"styleButton(tab)",
	'Name = "Challenge"',
	'resultButton("Continue", 3)',
	"Size = UDim2.new(1 / 3, -16, 0, Viewport.TOUCH_MIN)"
)

local shop = sources.StoryEconomy
local shopPage = capture(shop, "%-%- Shop page.-\n(.-)\n%-%- Page switching")
includes(
	shopPage,
	"Shop mock contract",
	"if shopChrome and WebtoonPanel.titlePlaque then",
	'WebtoonPanel.titlePlaque(shopPanel, "SHOP"',
	'shopControl(shopPanel, "Close", UITheme.Glyphs.Close, UDim2.fromOffset(44, 44))',
	"shopPanel.ClipsDescendants = false",
	"Economy.dayId(Workspace:GetServerTimeNow())",
	"fire(StoryEconomyNet.BuyShopItem, item.id)",
	"hide = shopClose"
)
local _, buySends = shop:gsub("StoryEconomyNet%.BuyShopItem", "")
assert(buySends == 1, "Shop sends exactly one purchase request from its offer handler")
includes(
	shop,
	"Shop chrome",
	"roots = { shopBackdrop, shopPanel }",
	"close = { shopClose, shopBackdrop }",
	"WebtoonPanel.chunkyFrame(shopPanel,",
	"WebtoonPanel.chunkyButton(giftButton,",
	"WebtoonPanel.chunkyButton(offer.buy,",
	"shopClose.BackgroundColor3 = Chrome.CloseRed",
	"task.wait(Economy.SECONDS_PER_DAY - now % Economy.SECONDS_PER_DAY + 1)"
)

local function checkShop(source: string)
	assert(
		not source:find('"ShopButton"', 1, true) and not source:find("button = shopTab", 1, true),
		"Shop uses the existing HUD and PLAY routes without a root tab"
	)
	includes(
		source,
		"Shop help seal",
		'local shopInfo = InfoTip.attach(shopPanel, "Shop", UDim2.new())',
		"chunkyFrame(shopInfo, { fill = shopChrome.NavyDeep, bevel = shopChrome.GoldBevel })",
		"info.Parent = close.Parent"
	)
	includes(source, "Shop title", "shopTitle.Visible = not phone")

	local offer: any = { item = { gemCost = 40 }, border = {}, detail = {}, buy = {} }
	local state = { gems = 20, coins = 0, shopDealDay = 0 }
	local render = luau.load(capture(source, "(local function renderShop%(%).-\nend)") .. "\nreturn renderShop", {
		environment = {
			snapshot = state,
			shopBalance = {},
			shopDeal = {},
			shopSections = { { offers = { offer } } },
			Workspace = {
				GetServerTimeNow = function()
					return 0
				end,
			},
			Economy = {
				dayId = function()
					return 0
				end,
				dealOpen = function()
					return true
				end,
				priceOf = function()
					return 20, true
				end,
			},
			formatNumber = tostring,
			SHOP_BUY_GOLD = chrome.GoldBevel,
			SHOP_BUY_INK = chrome.InkOuter,
			SHOP_BG = chrome.NavyPanel,
			SHOP_DIM = theme.Webtoon.Colors.TextLightMuted,
		},
	})()
	render()
	assert(
		offer.buy.Text == "Buy · 20 Gems"
			and offer.buy.Active
			and offer.buy.Selectable
			and offer.buy.BackgroundColor3 == chrome.GoldBevel
			and offer.buy.TextColor3 == chrome.InkOuter,
		"An affordable Daily Deal needs the active gold action at its discounted price"
	)
	state.gems -= 1
	render()
	assert(
		offer.buy.Text == "20 Gems"
			and not offer.buy.Active
			and not offer.buy.Selectable
			and offer.buy.BackgroundColor3 == chrome.NavyPanel
			and offer.buy.TextColor3 == theme.Webtoon.Colors.TextLightMuted,
		"An unaffordable Daily Deal cannot look active or be selected"
	)
end

checkShop(shop)
for _, mutation in
	{
		{
			"screenGui.Parent = playerGui",
			'screenGui.Parent = playerGui\nlocal tab = Instance.new("TextButton", screenGui)\ntab.Name = "ShopButton"',
		},
		{ "chunkyFrame(shopInfo,", "dress(shopInfo," },
		{ "shopTitle.Visible = not phone", "shopTitle.Visible = true" },
		{ "if affordable then SHOP_BUY_GOLD else SHOP_BG", "SHOP_BG" },
	}
do
	local first, last = assert(shop:find(mutation[1], 1, true))
	local mutant = shop:sub(1, first - 1) .. mutation[2] .. shop:sub(last + 1)
	assert(not pcall(checkShop, mutant), `Shop regression accepted: {mutation[2]}`)
end

local crew = sources.Crew
includes(
	crew,
	"Crews",
	'gui.Name = "CrewUI"',
	"local shade = PanelRouter.backdrop(gui)",
	"local panel = WebtoonPanel.frame(shade,",
	'name = "CrewBoard"',
	"panel.ClipsDescendants = false",
	'WebtoonPanel.titlePlaque(panel, "CREWS"',
	"roots = { shade }",
	"close = { close, shade }",
	"PanelRouter.register(CrewRemotes.PANEL_NAME,",
	'close.Name = "Close"',
	"item.BackgroundColor3 = Chrome.CloseRed",
	"local TOUCH = theme.Sizes.TouchMin",
	'UDim2.fromOffset(TOUCH, TOUCH), "dark")',
	'status.Name = "Status"',
	'scroller(panel, "CrewContent")',
	'pane("Create")',
	'pane("Join")',
	'pane("Details")',
	'pane("Defender")',
	'pane("Members")',
	'button(panel, "Refresh"',
	'button(createPane, "Create Crew"',
	'button(joinPane, "Join Crew"',
	'"Publish Defender"',
	'button(detailsPane, "Leave Crew"',
	"WebtoonPanel.chunkyButton(item,",
	'request("PublishDefense", snapshot.generation, defense.revision)'
)
-- Crew's button helper uses the shared press binding, so changes to reduced motion apply while it is open.
assert(not crew:find("press = false", 1, true), "Crew uses the shared reduced-motion press feedback")

local function ribbonFits(context: string, topRoom: number, centerOnBoard: number, width: number)
	local halfHeight = chrome.RibbonHeight / 2
	assert(centerOnBoard < halfHeight and centerOnBoard > -halfHeight, `{context}: ribbon misses the top border`)
	assert(topRoom + centerOnBoard >= halfHeight + chrome.OuterOutline, `{context}: ribbon outline is clipped`)
	assert(width >= 96, `{context}: ribbon loses its title width`)
end

local gap = measure(read("Viewport"), "Viewport%.GAP_MIN = (%d+)")
local phoneLimit = measure(read("Viewport"), "Viewport%.PHONE_MAX_SHORT_SIDE = (%d+)")
local summonTop = measure(summon, "local HEADER_TOP = (%d+)")
local summonCap = measure(summon, "local PHONE_MAX_WIDTH = (%d+)")
local summonWidth = measure(summon, "local PANEL_SIZE = Vector2%.new%((%d+)")
local storyWidth = measure(story, "local PANEL_SIZE = Vector2%.new%((%d+)")
local storyGutter = measure(story, "position = UDim2%.fromOffset%(12, (%d+)%)")
local storyRibbonY = measure(story, "ribbon%.plaque%.Position = UDim2%.new%(0%.5, 0, 0, (%d+)%)")
local shopWidth = measure(shop, "local SHOP_WIDTH = (%d+)")
local shopRibbonY = measure(shop, "shopTitle%.Position = UDim2%.fromOffset%(SHOP_PAD, (%d+)%)")
local shopWalletY = measure(shop, "balanceBar%.Position = UDim2%.fromOffset%(SHOP_PAD, (%d+) %- headerOffset%)")
local crewInset = measure(crew, "size = UDim2%.new%(1, %-%d+, 1, %-(%d+)%)")
local crewDown = measure(crew, "position = UDim2%.new%(0%.5, 0, 0%.5, (%d+)%)")
local crewCap = measure(crew, "bounds%.MaxSize = Vector2%.new%((%d+)")

-- Read the ribbon width deductions from the same assignments the clients use.
local function ribbonWidth(source: string, target: string, width: number): number
	local deduction = measure(source, target .. "%.Size = UDim2%.new%(1, %-(%d+), 0,")
	return width - deduction
end

for _, viewport in
	{
		{ 390, 844, 366 },
		{ 360, 780, 360 },
		{ 320, 568, 320 },
		{ 844, 390, 756 },
		{ 1024, 768, 1024 },
	}
do
	local width, height, safeWidth = table.unpack(viewport)
	local phone = math.min(width, height) <= phoneLimit
	local context = `{width}x{height}`
	local room = safeWidth - 2 * gap
	local summonBoard = if phone then math.min(room, summonCap) else summonWidth
	ribbonFits(context .. " Summon", summonTop, 0, ribbonWidth(summon, "ribbon%.plaque", summonBoard - 12))
	local storyBoard = (if phone then math.min(room, storyWidth) else storyWidth) - 2 * storyGutter
	ribbonFits(context .. " Storyline", storyGutter, storyRibbonY, storyBoard - 24)
	assert(storyBoard / 3 - 36 / 3 - 16 >= touch, context .. " Storyline result action width")
	local shopBoard = math.min(shopWidth, if phone then room else safeWidth - 24)
	if phone then
		assert(safeWidth - 168 - 2 * (touch + gap) >= 44, context .. " Shop sheet title has room beside info and close")
	else
		assert(
			shopRibbonY - chrome.RibbonHeight / 2 >= chrome.OuterOutline
				and shopRibbonY + chrome.RibbonHeight / 2 + 4 + chrome.OuterOutline < shopWalletY,
			context .. " Shop title and its shadow fit above the wallet"
		)
		assert(ribbonWidth(shop, "plaque", shopBoard) >= 96, context .. " Shop title width")
	end
	local crewBoard = math.min(crewCap, safeWidth - 28)
	ribbonFits(context .. " Crew", crewInset / 2 + crewDown, 0, ribbonWidth(crew, "ribbon%.plaque", crewBoard))
end

print(
	"coremodalschrome: four modal routes, shared chrome, touch targets, and ribbon clearance across five viewports verified"
)
print("coremodalschrome: OK")
