--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Economy = require(ReplicatedStorage.Shared.Economy)
local StoryEconomyNet = require(ReplicatedStorage.Shared.StoryEconomyNet)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

type Snapshot = StoryEconomyNet.Snapshot
type Notice = StoryEconomyNet.Notice

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local Webtoon = UITheme.Webtoon
local Chrome = Webtoon.Chrome

local EASE = TweenInfo.new(0.22, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local PANEL_POSITION = UDim2.fromScale(0.5, 0.5)

type PageName = "Shop"

local snapshot: Snapshot? = nil
local activePage: PageName? = nil
local toastToken = 0

-- Small UI construction helpers ------------------------------------------------

local function tween(instance: Instance, props: { [string]: any }, info: TweenInfo?): Tween
	local t = TweenService:Create(instance, info or EASE, props)
	t:Play()
	return t
end

local function corner(parent: GuiObject, radius: number?)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or 6)
	c.Parent = parent
end

local function stroke(parent: GuiObject, color: Color3, transparency: number?): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Thickness = 1
	s.Transparency = transparency or 0
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

local function frame(parent: Instance, size: UDim2, position: UDim2?, color: Color3?): Frame
	local f = Instance.new("Frame")
	f.Size = size
	f.Position = position or UDim2.fromOffset(0, 0)
	f.BorderSizePixel = 0
	if color then
		f.BackgroundColor3 = color
	else
		f.BackgroundTransparency = 1
	end
	f.Parent = parent
	return f
end

type LabelOptions = {
	color: Color3?,
	font: Font?,
	textSize: number?,
	xAlign: Enum.TextXAlignment?,
	yAlign: Enum.TextYAlignment?,
	autoY: boolean?,
	position: UDim2?,
	order: number?,
}

local function label(parent: Instance, text: string, size: UDim2, options: LabelOptions?): TextLabel
	local opts: LabelOptions = options or {}
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Size = size
	l.Position = opts.position or UDim2.fromOffset(0, 0)
	l.Text = text
	l.TextColor3 = opts.color or Webtoon.Colors.TextLight
	l.FontFace = opts.font or Webtoon.Faces.Caption
	l.TextSize = opts.textSize or Webtoon.TextSize.Caption
	l.TextXAlignment = opts.xAlign or Enum.TextXAlignment.Left
	l.TextYAlignment = opts.yAlign or Enum.TextYAlignment.Center
	l.TextWrapped = true
	l.LayoutOrder = opts.order or 0
	if opts.autoY then
		l.AutomaticSize = Enum.AutomaticSize.Y
	end
	l.Parent = parent
	return l
end

local function formatNumber(value: number): string
	local text = tostring(math.floor(value))
	local formatted = text:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	if formatted:sub(1, 1) == "," then
		formatted = formatted:sub(2)
	end
	return formatted
end

local function fire(remoteName: string, ...: any)
	StoryEconomyNet.getRemote(remoteName):FireServer(...)
end

-- Root -------------------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "StoryEconomyUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.DisplayOrder = 5
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Parent = playerGui

-- Toast

local toast = Instance.new("CanvasGroup")
toast.Name = "Toast"
toast.Size = UDim2.fromOffset(420, 64)
toast.AnchorPoint = Vector2.new(0.5, 0)
toast.Position = UDim2.new(0.5, 0, 0, 24)
toast.BackgroundColor3 = Chrome.NavyPanel
toast.BorderSizePixel = 0
toast.GroupTransparency = 1
toast.Visible = false
toast.Parent = screenGui
corner(toast, 6)
stroke(toast, Chrome.GoldBevel, 0.35)
local toastAccent = frame(toast, UDim2.new(0, 3, 1, -16), UDim2.fromOffset(10, 8), Chrome.Gold)
local toastTitle = label(toast, "", UDim2.new(1, -34, 0, 22), {
	position = UDim2.fromOffset(22, 8),
	font = Webtoon.Faces.Heading,
	textSize = 15,
	color = Chrome.Gold,
})
local toastText = label(toast, "", UDim2.new(1, -34, 0, 26), {
	position = UDim2.fromOffset(22, 30),
	textSize = 15,
	color = Webtoon.Colors.TextLight,
	yAlign = Enum.TextYAlignment.Top,
})

local function layoutToast(): number
	if activePage == "Shop" then
		-- Paint above the Shop panel and its phone sheet without covering the sheet controls.
		toast.ZIndex = 8
		toast.Size = UDim2.fromOffset(math.min(420, Viewport.safeSize().X - 24), 76)
		toastText.Size = UDim2.new(1, -34, 0, 38)
		return if Viewport.isPhone() then PhoneSheet.HEADER + 2 * Viewport.GAP_MIN else 24
	end
	toast.ZIndex = 1
	toast.Size = UDim2.fromOffset(420, 64)
	toastText.Size = UDim2.new(1, -34, 0, 26)
	return 24
end

local function showNotice(notice: Notice)
	local accent = Chrome.IceBevel
	if notice.kind == "victory" then
		accent = Chrome.Gold
	elseif notice.kind == "defeat" or notice.kind == "error" then
		accent = Webtoon.Colors.ImpactBright
	end
	toastAccent.BackgroundColor3 = accent
	toastTitle.TextColor3 = accent
	toastTitle.Text = notice.title
	toastText.Text = notice.text

	toastToken += 1
	local token = toastToken
	local top = layoutToast()
	toast.Visible = true
	if WebtoonPanel.isReducedMotion() then
		toast.GroupTransparency = 0
		toast.Position = UDim2.new(0.5, 0, 0, top)
	else
		toast.Position = UDim2.new(0.5, 0, 0, top - 10)
		tween(toast, { GroupTransparency = 0, Position = UDim2.new(0.5, 0, 0, top) })
	end
	task.delay(2.8, function()
		if token ~= toastToken then
			return
		end
		if WebtoonPanel.isReducedMotion() then
			toast.GroupTransparency = 1
			toast.Visible = false
			return
		end
		tween(toast, { GroupTransparency = 1 }).Completed:Connect(function()
			if token == toastToken then
				toast.Visible = false
			end
		end)
	end)
end

-- Shop page ---------------------------------------------------------------------

local shopChrome = UITheme.Webtoon.Chrome
local SHOP_BG = if shopChrome then shopChrome.NavyPanel else Color3.fromRGB(20, 22, 30)
local SHOP_CARD = if shopChrome then shopChrome.NavyElevated else Color3.fromRGB(27, 35, 54)
local SHOP_BUY_GOLD = if shopChrome then shopChrome.GoldBevel else Color3.fromRGB(246, 200, 68)
local SHOP_BUY_INK = if shopChrome then shopChrome.InkOuter else Color3.fromRGB(8, 10, 16)
local SHOP_LINE = Color3.fromRGB(74, 111, 146)
local SHOP_ICE = UITheme.Webtoon.Colors.SystemCyan
local SHOP_TEXT = UITheme.Webtoon.Colors.TextLight
local SHOP_DIM = UITheme.Webtoon.Colors.TextLightMuted
local SHOP_FACES = UITheme.Webtoon.Faces
local SHOP_WIDTH = 656
local SHOP_HEADER = 152
local SHOP_PAD = 12
local SHOP_CLOSE_SIZE = 44
local SHOP_GAP = 8
local SHOP_CARD_HEIGHT = 116

local function shopControl(parent: Instance, name: string, text: string, size: UDim2): TextButton
	local control = Instance.new("TextButton")
	control.Name = name
	control.Size = size
	control.TextWrapped = true
	control.Selectable = true
	WebtoonPanel.button(control, { text = text, surface = "dark", minTouch = false })
	control.BackgroundColor3 = SHOP_CARD
	control.Parent = parent
	return control
end

local shopBackdrop = PanelRouter.backdrop(screenGui, 0.28)
shopBackdrop.Name = "ShopBackdrop"
shopBackdrop.BackgroundColor3 = SHOP_BG
local shopPanel = WebtoonPanel.frame(screenGui, {
	name = "ShopPanel",
	surface = "dark" :: WebtoonPanel.Surface,
	size = UDim2.fromOffset(SHOP_WIDTH, 570),
	position = PANEL_POSITION,
	anchorPoint = Vector2.new(0.5, 0.5),
	borderColor = SHOP_LINE,
	active = true,
})
shopPanel.BackgroundColor3 = SHOP_BG
shopPanel.ClipsDescendants = false

local shopTitle: Frame? = nil
if shopChrome and WebtoonPanel.titlePlaque then
	local plaque = WebtoonPanel.titlePlaque(shopPanel, "SHOP", { width = 220 }).plaque
	plaque.AnchorPoint = Vector2.new(0, 0.5)
	plaque.Size = UDim2.new(1, -120, 0, shopChrome.RibbonHeight)
	shopTitle = plaque
end
local shopClose = shopControl(shopPanel, "Close", UITheme.Glyphs.Close, UDim2.fromOffset(44, 44))
shopClose.Position = UDim2.new(1, -SHOP_PAD - SHOP_CLOSE_SIZE, 0, 8)
local shopInfo = InfoTip.attach(shopPanel, "Shop", UDim2.new())
if shopInfo and shopChrome then
	WebtoonPanel.chunkyFrame(shopInfo, { fill = shopChrome.NavyDeep, bevel = shopChrome.GoldBevel })
	WebtoonPanel.bindPress(shopInfo, shopChrome.GoldBevel)
end

local balanceBar = WebtoonPanel.frame(shopPanel, {
	name = "Wallet",
	surface = "dark" :: WebtoonPanel.Surface,
	borderColor = SHOP_LINE,
	position = UDim2.fromOffset(12, 58),
	size = UDim2.new(1, -24, 0, 56),
})
balanceBar.BackgroundColor3 = SHOP_CARD
local shopBalance = label(balanceBar, "Loading balance…", UDim2.new(1, -122, 1, 0), {
	position = UDim2.fromOffset(10, 0),
	color = SHOP_ICE,
	font = SHOP_FACES.Action,
	textSize = 16,
})
shopBalance.Name = "Balance"
local giftButton = shopControl(balanceBar, "GiftCode", "Gift Code", UDim2.fromOffset(100, Viewport.TOUCH_MIN))
giftButton.Position = UDim2.new(1, -106, 0, 6)
PanelRouter.opener(giftButton, "Redeem")

local shopDeal = label(shopPanel, "", UDim2.new(1, -24, 0, 26), {
	position = UDim2.fromOffset(12, 118),
	color = SHOP_DIM,
	font = SHOP_FACES.Caption,
	textSize = 15,
})
shopDeal.Name = "DealStatus"
local shopOffers = Instance.new("ScrollingFrame")
shopOffers.Name = "Offers"
shopOffers.BackgroundTransparency = 1
shopOffers.BorderSizePixel = 0
shopOffers.ScrollingDirection = Enum.ScrollingDirection.Y
shopOffers.VerticalScrollBarInset = Enum.ScrollBarInset.None
shopOffers.ScrollBarImageColor3 = SHOP_ICE
shopOffers.Parent = shopPanel

type ShopOffer = {
	item: Economy.ShopItem,
	card: Frame,
	border: UIStroke,
	detail: TextLabel,
	ribbon: TextLabel,
	gradient: UIGradient?,
	accent: Color3,
	currencyGradient: ColorSequence?,
	buy: TextButton,
	buyGlow: UIStroke?,
}
type ShopSection = { root: Frame, offers: { ShopOffer } }
local shopSections: { ShopSection } = {}
local SHOP_CATEGORY_LABELS: { [string]: string } = {
	["Won Packs"] = "Won",
}
local SHOP_ITEM_USES: { [string]: string } = {
	["Won Packs"] = "Train and upgrade fighters",
	["Summon Tickets"] = "Spend in the Summoning Hall",
}
local SHOP_ACCENTS: { [string]: Color3 } = {
	["Won Packs"] = Color3.fromRGB(96, 210, 178),
	["Summon Tickets"] = Color3.fromRGB(141, 174, 255),
}

local function offerGradient(accent: Color3): ColorSequence?
	if not shopChrome then
		return nil
	end
	return ColorSequence.new({
		ColorSequenceKeypoint.new(0, SHOP_CARD:Lerp(accent, 0.48)),
		ColorSequenceKeypoint.new(0.52, SHOP_CARD:Lerp(accent, 0.16)),
		ColorSequenceKeypoint.new(1, SHOP_BG),
	})
end

local dealGradient = offerGradient(SHOP_BUY_GOLD)
local discountText = string.format("%d%% OFF", math.round(Economy.DEAL_DISCOUNT * 100))

for _, category in Economy.CategoryOrder do
	local section = frame(shopOffers, UDim2.new(1, -SHOP_PAD * 2, 0, 0))
	section.Name = category
	label(section, SHOP_CATEGORY_LABELS[category] or category, UDim2.new(1, 0, 0, 24), {
		color = SHOP_ICE,
		font = SHOP_FACES.Heading,
		textSize = 18,
	})
	local offers: { ShopOffer } = {}
	local accent = SHOP_ACCENTS[category] or SHOP_ICE
	local currencyGradient = offerGradient(accent)
	for _, item in Economy.ShopItems do
		if item.category ~= category then
			continue
		end
		local card = frame(section, UDim2.new(1, 0, 0, SHOP_CARD_HEIGHT))
		card.Name = item.id
		local border = WebtoonPanel.dress(card, { surface = "dark", borderColor = accent })
		border.Thickness = 2
		card.BackgroundColor3 = SHOP_CARD
		local offerTint: UIGradient? = nil
		if currencyGradient then
			card.BackgroundColor3 = Color3.new(1, 1, 1)
			local gradient = Instance.new("UIGradient")
			gradient.Name = "OfferGradient"
			gradient.Color = currencyGradient
			gradient.Rotation = 125
			gradient.Parent = card
			offerTint = gradient
		end
		label(card, Economy.describeGrant(item.grant), UDim2.new(1, -20, 0, 29), {
			position = UDim2.fromOffset(10, 5),
			color = SHOP_TEXT,
			font = SHOP_FACES.Heading,
			textSize = 20,
		}).Name =
			"Reward"
		local detail = label(card, "", UDim2.new(1, -20, 0, 25), {
			position = UDim2.fromOffset(10, 34),
			color = SHOP_DIM,
			font = SHOP_FACES.Caption,
			textSize = 15,
		})
		detail.Name = "DealDetail"
		detail.RichText = true
		local ribbon = label(card, discountText, UDim2.fromOffset(88, 23), {
			position = UDim2.new(1, -98, 0, 34),
			color = SHOP_BUY_INK,
			font = SHOP_FACES.Action,
			textSize = 15,
			xAlign = Enum.TextXAlignment.Center,
		})
		ribbon.Name = "DiscountRibbon"
		ribbon.BackgroundTransparency = 0
		ribbon.BackgroundColor3 = SHOP_BUY_GOLD
		ribbon.BorderSizePixel = 0
		ribbon.Rotation = -8
		ribbon.Visible = false
		local buy = shopControl(card, "Buy", "Loading…", UDim2.new(1, -20, 0, Viewport.TOUCH_MIN))
		buy.Position = UDim2.fromOffset(10, 64)
		local affordableGlow: UIStroke? = nil
		if shopChrome then
			local ribbonInk = stroke(ribbon, SHOP_BUY_INK)
			ribbonInk.Thickness = 2
			local buyGlow = stroke(buy, SHOP_BUY_GOLD, 0.42)
			buyGlow.Name = "AffordableGlow"
			buyGlow.Thickness = 4
			buyGlow.Enabled = false
			affordableGlow = buyGlow
			WebtoonPanel.bindInteractiveJuice(card)
		end
		buy.Active = false
		buy.Selectable = false
		buy.Activated:Connect(function()
			if buy.Active then
				fire(StoryEconomyNet.BuyShopItem, item.id)
			end
		end)
		table.insert(offers, {
			item = item,
			card = card,
			border = border,
			detail = detail,
			buy = buy,
			ribbon = ribbon,
			gradient = offerTint,
			accent = accent,
			currencyGradient = currencyGradient,
			buyGlow = affordableGlow,
		})
	end
	table.insert(shopSections, { root = section, offers = offers })
end

local function layoutShopHeader(phone: boolean)
	local sheet = if phone and shopChrome then shopPanel:FindFirstAncestor("PhoneSheet") else nil
	local sheetClose = if sheet then sheet:FindFirstChild("SheetClose") else nil
	local close = if sheetClose and sheetClose:IsA("TextButton") then sheetClose else shopClose
	if
		close ~= shopClose
		and shopChrome
		and WebtoonPanel.chunkyButton
		and not close:FindFirstChild("ChunkyInnerBevel")
	then
		WebtoonPanel.chunkyButton(close, { tone = "Crimson", bevel = shopChrome.CloseRedHighlight, textSize = 22 })
		close.BackgroundColor3 = shopChrome.CloseRed
	end
	local info = shopInfo
	if not info then
		return
	end
	local hit = if phone then Viewport.TOUCH_MIN else InfoTip.HIT_SIZE
	local gap = if phone then Viewport.GAP_MIN else 6
	local closeLeft = close.Position.X.Offset - close.AnchorPoint.X * close.Size.X.Offset
	local centerY = close.Position.Y.Offset + (0.5 - close.AnchorPoint.Y) * close.Size.Y.Offset
	local infoLeft = closeLeft - gap - hit
	info.Position = UDim2.new(1, infoLeft + hit / 2, 0, centerY)
	info.ZIndex = close.ZIndex
	info.Parent = close.Parent

	local header = if sheet then sheet:FindFirstChild("Header") else nil
	if header and header:IsA("GuiObject") then
		local right = infoLeft - gap
		header.Size = UDim2.new(1, right - header.Position.X.Offset, 0, Viewport.TOUCH_MIN)
	end
end

local function layoutShop(room: Vector2, phone: boolean): Vector2
	local width = math.min(SHOP_WIDTH, room.X)
	local columns = if width >= 520 then 2 else 1
	local cardWidth = UDim.new(1 / columns, if columns == 1 then 0 else -SHOP_GAP / 2)
	local y = 0
	for _, section in shopSections do
		local rows = math.ceil(#section.offers / columns)
		local height = 24 + rows * SHOP_CARD_HEIGHT + (rows - 1) * SHOP_GAP
		section.root.Position = UDim2.fromOffset(SHOP_PAD, y)
		section.root.Size = UDim2.new(1, -SHOP_PAD * 2, 0, height)
		for index, offer in section.offers do
			local column = (index - 1) % columns
			local row = (index - 1) // columns
			offer.card.Position =
				UDim2.new(column / columns, column * SHOP_GAP / 2, 0, 24 + row * (SHOP_CARD_HEIGHT + SHOP_GAP))
			offer.card.Size = UDim2.new(cardWidth.Scale, cardWidth.Offset, 0, SHOP_CARD_HEIGHT)
		end
		y += height + SHOP_GAP
	end
	-- The phone sheet owns the title. The desktop plaque and its shadow sit inside the header.
	if shopTitle then
		shopTitle.Visible = not phone
		shopTitle.Position = UDim2.fromOffset(SHOP_PAD, 30)
	end
	local headerOffset = if phone then 50 else 0
	balanceBar.Position = UDim2.fromOffset(SHOP_PAD, 58 - headerOffset)
	shopDeal.Position = UDim2.fromOffset(SHOP_PAD, 118 - headerOffset)
	local offersTop = SHOP_HEADER - headerOffset
	shopOffers.Position = UDim2.fromOffset(0, offersTop)
	shopOffers.Size = UDim2.new(1, 0, 1, -offersTop - 4)
	layoutShopHeader(phone)
	local height = offersTop + y + 4
	local size = Vector2.new(width, if phone then height else math.min(height, room.Y))
	shopPanel.Size = UDim2.fromOffset(size.X, size.Y)
	-- The phone sheet provides the outer scroll. Desktop keeps the Shop header fixed.
	shopOffers.ScrollingEnabled = not phone
	shopOffers.Active = not phone
	shopOffers.ScrollBarThickness = if phone then 0 else 4
	shopOffers.CanvasSize = UDim2.fromOffset(0, y)
	if phone then
		shopOffers.CanvasPosition = Vector2.zero
	end
	return size
end

local function layoutDesktopShop(): Vector2
	local safe = Viewport.safeSize()
	return layoutShop(Vector2.new(safe.X - 24, safe.Y - 56), false)
end

PhoneSheet.attach({
	panel = shopPanel,
	designSize = Vector2.new(SHOP_WIDTH, 570),
	title = "Shop",
	style = "webtoon",
	hide = shopClose,
	measure = function(room)
		return if Viewport.isPhone() then layoutShop(room, true) else layoutDesktopShop()
	end,
	onClose = function()
		PanelRouter.close("Shop")
	end,
})
if not Viewport.isPhone() then
	layoutDesktopShop()
end
Viewport.onChanged(function()
	if not Viewport.isPhone() then
		layoutDesktopShop()
	end
	if activePage == "Shop" and toast.Visible then
		toast.Position = UDim2.new(0.5, 0, 0, layoutToast())
	end
end)

local function renderShop()
	local state = snapshot
	if not state then
		return
	end
	shopBalance.Text = `{formatNumber(state.gems)} Gems   ·   {formatNumber(state.coins)} Won`
	local today = Economy.dayId(Workspace:GetServerTimeNow())
	shopDeal.Text = if Economy.dealOpen(today, state.shopDealDay)
		then "Daily Deal available · Resets at 00:00 UTC"
		else "Next Daily Deal at 00:00 UTC"
	for _, section in shopSections do
		for _, offer in section.offers do
			local item = offer.item
			-- Display only: the server calculates the price from the item ID.
			local cost, isDeal = Economy.priceOf(item, today, state.shopDealDay)
			local affordable = state.gems >= cost
			offer.border.Color = if isDeal then SHOP_BUY_GOLD else offer.accent
			if offer.gradient and dealGradient and offer.currencyGradient then
				offer.gradient.Color = if isDeal then dealGradient else offer.currencyGradient
			end
			offer.ribbon.Visible = isDeal
			offer.detail.TextColor3 = if isDeal then SHOP_BUY_GOLD else SHOP_DIM
			offer.detail.Size = UDim2.new(1, if isDeal then -113 else -20, 0, 25)
			offer.detail.Text = if isDeal
				then `Was <s>{formatNumber(item.gemCost)} Gems</s>`
				elseif not affordable then `Need {formatNumber(cost - state.gems)} more Gems`
				else SHOP_ITEM_USES[item.category] or ""
			offer.buy.Text = if affordable then `Buy · {formatNumber(cost)} Gems` else `{formatNumber(cost)} Gems`
			offer.buy.Active = affordable
			offer.buy.Selectable = affordable
			offer.buy.AutoButtonColor = false
			offer.buy.BackgroundColor3 = if affordable then SHOP_BUY_GOLD else SHOP_BG
			offer.buy.TextColor3 = if affordable then SHOP_BUY_INK else SHOP_DIM
			if offer.buyGlow then
				offer.buyGlow.Enabled = affordable
			end
		end
	end
end

-- Page switching ------------------------------------------------------------------

-- Chunky Webtoon chrome
WebtoonPanel.chunkyFrame(shopPanel, { fill = Chrome.NavyPanel, bevel = Chrome.GoldBevel })
WebtoonPanel.chunkyFrame(balanceBar, { fill = Chrome.NavyElevated, bevel = Chrome.IceBevel })
WebtoonPanel.chunkyButton(shopClose, { tone = "Crimson", bevel = Chrome.CloseRedHighlight, textSize = 22 })
shopClose.BackgroundColor3 = Chrome.CloseRed
WebtoonPanel.chunkyButton(giftButton, { tone = "Ice" })
for _, section in shopSections do
	for _, offer in section.offers do
		WebtoonPanel.chunkyButton(offer.buy, { tone = "Gold", bevel = Chrome.RibbonShadow, textSize = 18 })
		WebtoonPanel.bindInteractiveJuice(offer.buy)
		offer.buy.BackgroundColor3 = Chrome.NavyPanel
		offer.buy.TextColor3 = Webtoon.Colors.TextLightMuted
		offer.buy.Selectable = false
	end
end

local function renderActive()
	if activePage == "Shop" then
		renderShop()
	end
end

local function setShopOpen(open: boolean)
	activePage = if open then "Shop" else nil
	toast.Position = UDim2.new(0.5, 0, 0, layoutToast())
	renderActive()
end

PanelRouter.register("Shop", {
	roots = { shopBackdrop, shopPanel },
	close = { shopClose, shopBackdrop },
	onOpen = function()
		setShopOpen(true)
	end,
	onClose = function()
		setShopOpen(false)
	end,
})

-- Networking ----------------------------------------------------------------------

local function onSync(newSnapshot: Snapshot)
	snapshot = newSnapshot
	renderActive()
end

-- The Daily Deal changes at UTC midnight: redraw an open shop then, so it never offers yesterday's price.
task.spawn(function()
	while true do
		local now = Workspace:GetServerTimeNow()
		task.wait(Economy.SECONDS_PER_DAY - now % Economy.SECONDS_PER_DAY + 1)
		if activePage == "Shop" then
			renderShop()
		end
	end
end)

StoryEconomyNet.getRemote(StoryEconomyNet.StoryEconomySync).OnClientEvent:Connect(onSync)
StoryEconomyNet.getRemote(StoryEconomyNet.StoryEconomyNotice).OnClientEvent:Connect(showNotice)
fire(StoryEconomyNet.StoryEconomySync)
