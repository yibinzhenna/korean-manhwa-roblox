--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Economy = require(ReplicatedStorage.Shared.Economy)
local Gear = require(ReplicatedStorage.Shared.Gear)
local StoryEconomyNet = require(ReplicatedStorage.Shared.StoryEconomyNet)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

type Snapshot = StoryEconomyNet.Snapshot
type Notice = StoryEconomyNet.Notice

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

-- Parchment scroll surfaces with sumi ink text; keys keep their old roles (base, raised card, hover, text).
local Palette = {
	Lacquer = UITheme.Colors.Parchment,
	LacquerRaised = UITheme.Colors.ParchmentDeep,
	LacquerHover = UITheme.Colors.ParchmentShade,
	Jade = UITheme.Colors.Jade,
	JadeHover = UITheme.Colors.JadeDark,
	JadeMuted = UITheme.Colors.JadeDark,
	Gold = UITheme.Colors.Cinnabar,
	GoldDim = UITheme.Colors.GoldMuted,
	Paper = UITheme.Colors.Ink,
	PaperDim = UITheme.Colors.InkSoft,
	Cinnabar = UITheme.Colors.CinnabarBright,
}

local Faces = {
	Title = UITheme.Faces.Title,
	Body = UITheme.Faces.Body,
	Button = UITheme.Faces.Button,
}

-- Hanzi seals for the 2x2 armory plaques: sword, robe, talisman, manual.
local ARMORY_SEALS = { "劍", "袍", "符", "典" }

local EASE = TweenInfo.new(0.22, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local PANEL_SIZE = Vector2.new(640, 480)
local PANEL_POSITION = UDim2.fromScale(0.5, 0.5)

type PageName = string

local snapshot: Snapshot? = nil
local activePage: PageName? = nil
local selectedCharacterId = Gear.Characters[1].id
local useScroll = false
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

local function pad(parent: GuiObject, px: number)
	local p = Instance.new("UIPadding")
	p.PaddingTop = UDim.new(0, px)
	p.PaddingBottom = UDim.new(0, px)
	p.PaddingLeft = UDim.new(0, px)
	p.PaddingRight = UDim.new(0, px)
	p.Parent = parent
end

local function listLayout(parent: GuiObject, direction: Enum.FillDirection, spacing: number): UIListLayout
	local l = Instance.new("UIListLayout")
	l.FillDirection = direction
	l.Padding = UDim.new(0, spacing)
	l.SortOrder = Enum.SortOrder.LayoutOrder
	l.VerticalAlignment = Enum.VerticalAlignment.Center
	l.Parent = parent
	return l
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
	l.TextColor3 = opts.color or Palette.Paper
	l.FontFace = opts.font or Faces.Body
	l.TextSize = opts.textSize or UITheme.Sizes.SmallText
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

type ButtonStyle = "primary" | "ghost" | "disabled"

local function styleButton(button: TextButton, buttonStroke: UIStroke, style: ButtonStyle)
	button:SetAttribute("Style", style)
	button.AutoButtonColor = false
	if style == "primary" then
		button.BackgroundColor3 = Palette.Jade
		button.TextColor3 = Palette.Lacquer
		buttonStroke.Color = Palette.JadeMuted
	elseif style == "ghost" then
		button.BackgroundColor3 = Palette.LacquerRaised
		button.TextColor3 = Palette.Gold
		buttonStroke.Color = Palette.GoldDim
	else
		button.BackgroundColor3 = Palette.LacquerRaised
		button.TextColor3 = Palette.PaperDim
		buttonStroke.Color = Palette.LacquerHover
	end
end

local function button(parent: Instance, text: string, size: UDim2, style: ButtonStyle, onActivate: () -> ()): TextButton
	local b = Instance.new("TextButton")
	b.Size = size
	b.BorderSizePixel = 0
	b.Text = text
	b.FontFace = Faces.Button
	b.TextSize = UITheme.Sizes.SmallText
	b.Parent = parent
	corner(b, 4)
	local s = stroke(b, Palette.GoldDim, 0.2)
	styleButton(b, s, style)
	MurimFrame.button(b)

	local function restingColor(): Color3
		return if b:GetAttribute("Style") == "primary" then Palette.Jade else Palette.LacquerRaised
	end
	b.MouseEnter:Connect(function()
		if b:GetAttribute("Style") == "disabled" then
			return
		end
		local hover = if b:GetAttribute("Style") == "primary" then Palette.JadeHover else Palette.LacquerHover
		tween(b, { BackgroundColor3 = hover })
	end)
	b.MouseLeave:Connect(function()
		tween(b, { BackgroundColor3 = restingColor() })
	end)
	b.Activated:Connect(function()
		if b:GetAttribute("Style") ~= "disabled" then
			onActivate()
		end
	end)
	return b
end

local function clearChildren(parent: Instance)
	for _, child in parent:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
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

-- Gear / Shop toggles (bottom-right, beside Codex) --------------------------------

local tabButtons: { [PageName]: TextButton } = {}
for _, entry in { { "Gear", "劍" }, { "Shop", "◇" } } do
	local page = entry[1]
	local tab = MurimFrame.dockButton(screenGui, playerGui, page, entry[2], page)
	tabButtons[page] = tab
end

-- Panel ---------------------------------------------------------------------------

local panel = Instance.new("CanvasGroup")
panel.Name = "Panel"
panel.Size = UDim2.fromOffset(PANEL_SIZE.X, PANEL_SIZE.Y)
panel.AnchorPoint = Vector2.new(0.5, 0.5)
panel.Position = PANEL_POSITION
panel.BackgroundColor3 = Palette.Lacquer
panel.BorderSizePixel = 0
panel.GroupTransparency = 1
panel.Active = true
panel.Parent = screenGui
local backdrop = PanelRouter.backdrop(screenGui)
corner(panel, 6)
local panelStroke = stroke(panel, UITheme.Colors.Lacquer, 0)
panelStroke.Thickness = 3
pad(panel, 16)

local headerTitle = label(panel, "Forge & Refine", UDim2.new(1, -40, 0, 26), {
	font = Faces.Title,
	textSize = 20,
	color = Palette.Gold,
})
label(panel, "Spend Coins to strengthen each disciple's equipment.", UDim2.new(1, -40, 0, 18), {
	position = UDim2.fromOffset(0, 32),
	color = Palette.PaperDim,
	textSize = 15,
})
local headerRule = frame(panel, UDim2.new(1, 0, 0, 1), UDim2.fromOffset(0, 52), Palette.GoldDim)
headerRule.BackgroundTransparency = 0.6

local closeButton = button(panel, UITheme.Glyphs.Close, UDim2.fromOffset(30, 30), "ghost", function() end)
closeButton.Position = UDim2.new(1, -30, 0, 0)
MurimFrame.closeSeal(closeButton)
InfoTip.attachBeside(closeButton, "Gear")
PhoneSheet.attach({
	panel = panel,
	designSize = PANEL_SIZE,
	title = "Gear & Shop",
	hide = closeButton,
	onClose = function()
		PanelRouter.close()
	end,
})
MurimFrame.dress(panel, { bleed = 16 })
MurimFrame.shelf(headerTitle)
headerTitle.Size = UDim2.new(0, 320, 0, 28)

local body = frame(panel, UDim2.new(1, 0, 1, -64), UDim2.fromOffset(0, 64))

-- Toast -------------------------------------------------------------------------

local toast = Instance.new("CanvasGroup")
toast.Name = "Toast"
toast.Size = UDim2.fromOffset(420, 64)
toast.AnchorPoint = Vector2.new(0.5, 0)
toast.Position = UDim2.new(0.5, 0, 0, 24)
toast.BackgroundColor3 = Palette.Lacquer
toast.BorderSizePixel = 0
toast.GroupTransparency = 1
toast.Visible = false
toast.Parent = screenGui
corner(toast, 6)
stroke(toast, Palette.GoldDim, 0.35)
local toastAccent = frame(toast, UDim2.new(0, 3, 1, -16), UDim2.fromOffset(10, 8), Palette.Gold)
local toastTitle = label(toast, "", UDim2.new(1, -34, 0, 22), {
	position = UDim2.fromOffset(22, 8),
	font = Faces.Title,
	textSize = 15,
	color = Palette.Gold,
})
local toastText = label(toast, "", UDim2.new(1, -34, 0, 26), {
	position = UDim2.fromOffset(22, 30),
	textSize = 15,
	color = Palette.Paper,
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
	local accent = Palette.Jade
	if notice.kind == "victory" then
		accent = Palette.Gold
	elseif notice.kind == "defeat" or notice.kind == "error" then
		accent = Palette.Cinnabar
	end
	toastAccent.BackgroundColor3 = accent
	toastTitle.TextColor3 = accent
	toastTitle.Text = notice.title
	toastText.Text = notice.text

	toastToken += 1
	local token = toastToken
	local top = layoutToast()
	toast.Visible = true
	toast.Position = UDim2.new(0.5, 0, 0, top - 10)
	tween(toast, { GroupTransparency = 0, Position = UDim2.new(0.5, 0, 0, top) })
	task.delay(2.8, function()
		if token ~= toastToken then
			return
		end
		tween(toast, { GroupTransparency = 1 }).Completed:Connect(function()
			if token == toastToken then
				toast.Visible = false
			end
		end)
	end)
end

-- Gear page ---------------------------------------------------------------------

local gearPage = frame(body, UDim2.fromScale(1, 1))
local characterTabs = frame(gearPage, UDim2.new(1, 0, 0, 40))
listLayout(characterTabs, Enum.FillDirection.Horizontal, 8)
Viewport.touchRow(characterTabs, 40)
local gearInfo = label(gearPage, "", UDim2.new(1, -176, 0, 28), {
	position = UDim2.fromOffset(0, 48),
	textSize = 15,
	color = Palette.PaperDim,
})
local scrollToggle: TextButton
local renderGear: () -> ()
scrollToggle = button(gearPage, "", UDim2.fromOffset(168, 28), "ghost", function()
	useScroll = not useScroll
	renderGear()
end)
Viewport.adapt(
	scrollToggle,
	{ Size = UDim2.fromOffset(168, 28), Position = UDim2.new(1, -168, 0, 48) },
	{ Size = UDim2.fromOffset(168, Viewport.TOUCH_MIN), Position = UDim2.new(1, -168, 0, 38) }
)
scrollToggle.TextSize = 15

local gearGrid = frame(gearPage, UDim2.new(1, 0, 1, -86), UDim2.fromOffset(0, 86))

renderGear = function()
	local state = snapshot
	if not state then
		return
	end

	clearChildren(characterTabs)
	for index, character in Gear.Characters do
		local tab = button(
			characterTabs,
			`{character.name}\n{character.title}`,
			UDim2.new(1 / #Gear.Characters, -6, 1, 0),
			if character.id == selectedCharacterId then "primary" else "ghost",
			function()
				selectedCharacterId = character.id
				renderGear()
			end
		)
		tab.LayoutOrder = index
		tab.TextSize = 15
	end

	local slotLevels = state.gearLevels[selectedCharacterId] or {}
	local characterPower = Gear.getCharacterPower(slotLevels)
	gearInfo.Text =
		`Team Power {state.powerRating}  ·  This disciple +{characterPower}  ·  Scrolls {state.refinementScrolls}`

	if useScroll and state.refinementScrolls <= 0 then
		useScroll = false
	end
	local toggleStroke = scrollToggle:FindFirstChildOfClass("UIStroke")
	if toggleStroke then
		if state.refinementScrolls <= 0 then
			scrollToggle.Text = "No Refinement Scrolls"
			styleButton(scrollToggle, toggleStroke, "disabled")
		else
			scrollToggle.Text = if useScroll then "Refinement Scroll: On" else "Refinement Scroll: Off"
			styleButton(scrollToggle, toggleStroke, if useScroll then "primary" else "ghost")
		end
	end

	clearChildren(gearGrid)
	local grid = gearGrid:FindFirstChildOfClass("UIGridLayout")
	if not grid then
		local g = Instance.new("UIGridLayout")
		g.CellSize = UDim2.new(0.5, -5, 0.5, -5)
		g.CellPadding = UDim2.fromOffset(10, 10)
		g.SortOrder = Enum.SortOrder.LayoutOrder
		g.Parent = gearGrid
	end

	for index, slotId in Gear.SlotOrder do
		local slot = Gear.Slots[slotId]
		local level = slotLevels[slotId] or 0
		local bonus = Gear.getPowerBonus(slotId, level)
		local nextGain = Gear.getPowerBonus(slotId, level + 1) - bonus
		local cost = Gear.getUpgradeCost(slotId, level, useScroll)

		local card = frame(gearGrid, UDim2.fromScale(1, 1), nil, Palette.LacquerRaised)
		card.LayoutOrder = index
		corner(card, 4)
		stroke(card, Palette.GoldDim, 0.6)
		pad(card, 12)
		MurimFrame.carve(card)
		MurimFrame.waxSeal(card, ARMORY_SEALS[index] or "器", 32, UDim2.new(1, -32, 0, 22))

		label(card, slot.name, UDim2.new(0.6, 0, 0, 20), { font = Faces.Title, textSize = 16, color = Palette.Gold })
		label(card, slot.stat, UDim2.new(0.4, 0, 0, 20), {
			position = UDim2.fromScale(0.6, 0),
			textSize = 15,
			color = Palette.PaperDim,
			xAlign = Enum.TextXAlignment.Right,
		})
		label(card, if level == 0 then "Unforged" else `Lv {level} / {Gear.MAX_LEVEL}`, UDim2.new(1, 0, 0, 18), {
			position = UDim2.fromOffset(0, 24),
			font = Faces.Title,
			textSize = 15,
			color = Palette.Paper,
		})
		local gainText = if cost then `  ·  next +{nextGain}` else ""
		label(card, `Power +{bonus}{gainText}`, UDim2.new(1, 0, 0, 16), {
			position = UDim2.fromOffset(0, 44),
			textSize = 15,
			color = Palette.Jade,
		})
		label(card, slot.description, UDim2.new(1, 0, 0, 16), {
			position = UDim2.fromOffset(0, 62),
			textSize = 15,
			color = Palette.PaperDim,
		})

		local actionText: string
		local style: ButtonStyle
		if not cost then
			actionText = "Perfected"
			style = "disabled"
		else
			local verb = if level == 0 then "Forge" else "Refine"
			actionText = `{verb}  ·  {formatNumber(cost)} Coins`
			style = if state.coins >= cost then "primary" else "disabled"
		end
		local upgradeHeight = if Viewport.isPhone() then Viewport.TOUCH_MIN else 30
		local upgrade = button(card, actionText, UDim2.new(1, 0, 0, upgradeHeight), style, function()
			fire(StoryEconomyNet.UpgradeGear, selectedCharacterId, slotId, useScroll)
		end)
		upgrade.AnchorPoint = Vector2.new(0, 1)
		upgrade.Position = UDim2.fromScale(0, 1)
	end
end

-- Shop page ---------------------------------------------------------------------

local SHOP_BG = Color3.fromRGB(13, 21, 36)
local SHOP_CARD = Color3.fromRGB(24, 38, 58)
local SHOP_LINE = Color3.fromRGB(74, 111, 146)
local SHOP_ICE = Color3.fromRGB(145, 219, 255)
local SHOP_TEXT = UITheme.Webtoon.Colors.TextLight
local SHOP_DIM = UITheme.Webtoon.Colors.TextLightMuted
local SHOP_FACES = UITheme.Webtoon.Faces
local SHOP_WIDTH = 656
local SHOP_HEADER = 148
local SHOP_GAP = 8
local SHOP_CARD_HEIGHT = 120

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
frame(shopPanel, UDim2.new(1, 0, 0, 3), nil, SHOP_ICE)

label(shopPanel, "Shop", UDim2.new(1, -140, 0, 44), {
	position = UDim2.fromOffset(14, 8),
	color = SHOP_TEXT,
	font = SHOP_FACES.Heading,
	textSize = UITheme.Webtoon.TextSize.ChapterTitle,
})
local shopClose = shopControl(shopPanel, "Close", UITheme.Glyphs.Close, UDim2.fromOffset(44, 44))
shopClose.Position = UDim2.new(1, -56, 0, 8)
InfoTip.attachBeside(shopClose, "Shop")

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
shopOffers.Position = UDim2.fromOffset(12, SHOP_HEADER)
shopOffers.Size = UDim2.new(1, -24, 1, -SHOP_HEADER)
shopOffers.BackgroundTransparency = 1
shopOffers.BorderSizePixel = 0
shopOffers.ScrollingDirection = Enum.ScrollingDirection.Y
shopOffers.ScrollBarImageColor3 = SHOP_ICE
shopOffers.Parent = shopPanel

type ShopOffer = {
	item: Economy.ShopItem,
	card: Frame,
	border: UIStroke,
	detail: TextLabel,
	buy: TextButton,
}
type ShopSection = { root: Frame, offers: { ShopOffer } }
local shopSections: { ShopSection } = {}
local SHOP_CATEGORY_LABELS: { [string]: string } = {
	["Coin Pouches"] = "Coins",
	Refinement = "Refinement Scrolls",
}
local SHOP_ITEM_USES: { [string]: string } = {
	["Recruitment Edicts"] = "Spend in the Summoning Hall",
	Refinement = "Halves an upgrade's Coin cost",
}

for _, category in Economy.CategoryOrder do
	local section = frame(shopOffers, UDim2.new(1, -6, 0, 0))
	section.Name = category
	label(section, SHOP_CATEGORY_LABELS[category] or category, UDim2.new(1, 0, 0, 24), {
		color = SHOP_ICE,
		font = SHOP_FACES.Heading,
		textSize = 18,
	})
	local offers: { ShopOffer } = {}
	for _, item in Economy.ShopItems do
		if item.category ~= category then
			continue
		end
		local card = frame(section, UDim2.new(1, 0, 0, SHOP_CARD_HEIGHT))
		card.Name = item.id
		local border = WebtoonPanel.dress(card, { surface = "dark", borderColor = SHOP_LINE })
		card.BackgroundColor3 = SHOP_CARD
		label(card, Economy.describeGrant(item.grant), UDim2.new(1, -20, 0, 32), {
			position = UDim2.fromOffset(10, 5),
			color = SHOP_TEXT,
			font = SHOP_FACES.Heading,
			textSize = 20,
		}).Name =
			"Reward"
		local detail = label(card, "", UDim2.new(1, -20, 0, 32), {
			position = UDim2.fromOffset(10, 34),
			color = SHOP_DIM,
			font = SHOP_FACES.Caption,
			textSize = 15,
		})
		detail.Name = "DealDetail"
		local buy = shopControl(card, "Buy", "Loading…", UDim2.new(1, -20, 0, Viewport.TOUCH_MIN))
		buy.Position = UDim2.fromOffset(10, 66)
		buy.Active = false
		buy.Selectable = false
		buy.Activated:Connect(function()
			if buy.Active then
				fire(StoryEconomyNet.BuyShopItem, item.id)
			end
		end)
		table.insert(offers, { item = item, card = card, border = border, detail = detail, buy = buy })
	end
	table.insert(shopSections, { root = section, offers = offers })
end

local function layoutShop(room: Vector2, phone: boolean): Vector2
	local width = math.min(SHOP_WIDTH, room.X)
	local columns = if width >= 520 then 2 else 1
	local cardWidth = UDim.new(1 / columns, if columns == 1 then 0 else -SHOP_GAP / 2)
	local y = 0
	for _, section in shopSections do
		local rows = math.ceil(#section.offers / columns)
		local height = 28 + rows * (SHOP_CARD_HEIGHT + SHOP_GAP)
		section.root.Position = UDim2.fromOffset(0, y)
		section.root.Size = UDim2.new(1, -6, 0, height)
		for index, offer in section.offers do
			local column = (index - 1) % columns
			local row = (index - 1) // columns
			offer.card.Position =
				UDim2.new(column / columns, column * SHOP_GAP / 2, 0, 28 + row * (SHOP_CARD_HEIGHT + SHOP_GAP))
			offer.card.Size = UDim2.new(cardWidth.Scale, cardWidth.Offset, 0, SHOP_CARD_HEIGHT)
		end
		y += height + 4
	end
	local height = SHOP_HEADER + y + 4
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
	return layoutShop(Vector2.new(safe.X - 24, safe.Y - 24), false)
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
	shopBalance.Text = `{formatNumber(state.gems)} Gems   ·   {formatNumber(state.coins)} Coins`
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
			offer.border.Color = if isDeal then SHOP_ICE else SHOP_LINE
			offer.detail.TextColor3 = if isDeal then SHOP_ICE else SHOP_DIM
			offer.detail.Text = if isDeal
				then `Daily Deal · Was {formatNumber(item.gemCost)} Gems`
				elseif not affordable then `Need {formatNumber(cost - state.gems)} more Gems`
				else SHOP_ITEM_USES[item.category] or ""
			offer.buy.Text = if affordable then `Buy · {formatNumber(cost)} Gems` else `{formatNumber(cost)} Gems`
			offer.buy.Active = affordable
			offer.buy.Selectable = affordable
			offer.buy.AutoButtonColor = affordable
			offer.buy.BackgroundColor3 = if affordable then SHOP_ICE else SHOP_BG
			offer.buy.TextColor3 = if affordable then SHOP_BG else SHOP_DIM
		end
	end
end

-- Page switching ------------------------------------------------------------------

local function renderActive()
	if activePage == "Gear" then
		renderGear()
	elseif activePage == "Shop" then
		renderShop()
	end
end

local function setPage(page: PageName?)
	local wasOpen = activePage ~= nil
	local wasGear = activePage == "Gear"
	local wasShop = activePage == "Shop"
	activePage = page
	if wasShop or page == "Shop" then
		toast.Position = UDim2.new(0.5, 0, 0, layoutToast())
	end

	if page == nil then
		if wasGear then
			tween(panel, { GroupTransparency = 1, Position = PANEL_POSITION + UDim2.fromOffset(0, 12) })
		end
		return
	end

	renderActive()
	if page == "Shop" then
		return
	end

	if not wasOpen then
		panel.Position = PANEL_POSITION + UDim2.fromOffset(0, 12)
		panel.GroupTransparency = 1
	else
		panel.GroupTransparency = 0.35
	end
	tween(panel, { GroupTransparency = 0, Position = PANEL_POSITION })
end

for page, tab in tabButtons do
	local shop = page == "Shop"
	PanelRouter.register(page, {
		roots = if shop then { shopBackdrop, shopPanel } else { backdrop, panel },
		button = tab,
		close = if shop then { shopClose, shopBackdrop } else { closeButton, backdrop },
		closeDelay = if shop then nil else 0.3,
		onOpen = function()
			setPage(page)
		end,
		onClose = function()
			if activePage == page then
				setPage(nil)
			end
		end,
	})
end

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
