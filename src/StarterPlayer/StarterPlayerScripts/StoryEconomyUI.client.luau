--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Economy = require(ReplicatedStorage.Shared.Economy)
local Gear = require(ReplicatedStorage.Shared.Gear)
local GemPackConfig = require(ReplicatedStorage.Shared.GemPackConfig)
local StoryEconomyNet = require(ReplicatedStorage.Shared.StoryEconomyNet)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)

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
for _, entry in { { "Gear", "劍" }, { "Shop", "市" } } do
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

local headerTitle = label(panel, "", UDim2.new(1, -40, 0, 26), {
	font = Faces.Title,
	textSize = 20,
	color = Palette.Gold,
})
local headerSubtitle = label(panel, "", UDim2.new(1, -40, 0, 18), {
	position = UDim2.fromOffset(0, 32),
	color = Palette.PaperDim,
	textSize = 15,
})
local headerRule = frame(panel, UDim2.new(1, 0, 0, 1), UDim2.fromOffset(0, 52), Palette.GoldDim)
headerRule.BackgroundTransparency = 0.6

local closeButton = button(panel, UITheme.Glyphs.Close, UDim2.fromOffset(30, 30), "ghost", function() end)
closeButton.Position = UDim2.new(1, -30, 0, 0)
MurimFrame.closeSeal(closeButton)
-- One seal per page in the same spot; setPage shows the one for the open page.
local pageInfo: { [PageName]: TextButton? } = {
	Gear = InfoTip.attachBeside(closeButton, "Gear"),
	Shop = InfoTip.attachBeside(closeButton, "Shop"),
}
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

local pages: { [PageName]: Frame } = {
	Gear = frame(body, UDim2.fromScale(1, 1)),
	Shop = frame(body, UDim2.fromScale(1, 1)),
}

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
	toast.Visible = true
	toast.Position = UDim2.new(0.5, 0, 0, 14)
	tween(toast, { GroupTransparency = 0, Position = UDim2.new(0.5, 0, 0, 24) })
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

local gearPage = pages.Gear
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

local shopPage = pages.Shop
-- The intro line wraps to two lines beside the Gift Code button.
local SHOP_INTRO_HEIGHT = 44
local SHOP_GIFT_WIDTH = 140
-- 寶匣 Gem packs are listed only once a developer product id is set (GemPackConfig); the intro line is
-- shortened to leave room for their button.
local gemPacksOnSale = #GemPackConfig.enabled() > 0
label(
	shopPage,
	if gemPacksOnSale
		then "Exchange Gems for Coins, Recruitment Edicts, or scrolls."
		else "Gems are earned from story clears and act milestones. Exchange them for Coins, Recruitment Edicts, or scrolls.",
	UDim2.new(1, -(SHOP_GIFT_WIDTH + 12) * (if gemPacksOnSale then 2 else 1), 0, SHOP_INTRO_HEIGHT),
	{ textSize = 15, color = Palette.PaperDim }
)
-- Opens the 禮券 Gift Code panel (RedeemUI).
local giftButton = button(
	shopPage,
	"Gift Code",
	UDim2.fromOffset(SHOP_GIFT_WIDTH, if Viewport.isPhone() then Viewport.TOUCH_MIN else 30),
	"ghost",
	function() end
)
giftButton.Name = "GiftCode"
giftButton.AnchorPoint = Vector2.new(1, 0)
giftButton.Position = UDim2.fromScale(1, 0)
PanelRouter.opener(giftButton, "Redeem")
if gemPacksOnSale then
	-- Opens the 寶匣 Gem Packs panel (GemPackUI).
	local packsButton = button(shopPage, "Gem Packs", giftButton.Size, "ghost", function() end)
	packsButton.Name = "GemPacks"
	packsButton.AnchorPoint = Vector2.new(1, 0)
	packsButton.Position = UDim2.new(1, -(SHOP_GIFT_WIDTH + 8), 0, 0)
	PanelRouter.opener(packsButton, GemPackConfig.PANEL_NAME)
end
local shopColumns =
	frame(shopPage, UDim2.new(1, 0, 1, -(SHOP_INTRO_HEIGHT + 8)), UDim2.fromOffset(0, SHOP_INTRO_HEIGHT + 8))

local function renderShop()
	local state = snapshot
	if not state then
		return
	end

	-- The purse the prices below are checked against, so the player need not look for it elsewhere.
	if activePage == "Shop" then
		headerSubtitle.Text = `You hold {formatNumber(state.gems)} Gems and {formatNumber(state.coins)} Coins.`
	end

	clearChildren(shopColumns)
	if not shopColumns:FindFirstChildOfClass("UIListLayout") then
		local l = listLayout(shopColumns, Enum.FillDirection.Horizontal, 10)
		l.VerticalAlignment = Enum.VerticalAlignment.Top
	end

	local today = Economy.dayId(Workspace:GetServerTimeNow())
	local columnCount = #Economy.CategoryOrder
	for columnIndex, category in Economy.CategoryOrder do
		local column = frame(shopColumns, UDim2.new(1 / columnCount, -7, 1, 0))
		column.LayoutOrder = columnIndex
		local columnLayout = listLayout(column, Enum.FillDirection.Vertical, 8)
		columnLayout.VerticalAlignment = Enum.VerticalAlignment.Top
		MurimFrame.shelf(label(column, category, UDim2.new(1, 0, 0, 24), { font = Faces.Title, textSize = 16 }))

		local order = 1
		for _, item in Economy.ShopItems do
			if item.category ~= category then
				continue
			end
			order += 1
			local card = frame(column, UDim2.new(1, 0, 0, 144), nil, Palette.LacquerRaised)
			card.LayoutOrder = order
			corner(card, 4)
			local border = stroke(card, Palette.GoldDim, 0.6)
			pad(card, 10)
			MurimFrame.carve(card)

			label(card, item.name, UDim2.new(1, 0, 0, 18), { font = Faces.Title, textSize = 15 })
			label(card, item.description, UDim2.new(1, 0, 0, 32), {
				position = UDim2.fromOffset(0, 20),
				textSize = 15,
				color = Palette.PaperDim,
				yAlign = Enum.TextYAlignment.Top,
			})
			label(card, Economy.describeGrant(item.grant), UDim2.new(1, 0, 0, 16), {
				position = UDim2.fromOffset(0, 56),
				textSize = 15,
				color = Palette.Jade,
			})
			-- Display only: the server prices the purchase again (Economy.priceOf).
			local cost, isDeal = Economy.priceOf(item, today, state.shopDealDay)
			if isDeal then
				border.Color = Palette.Gold
				border.Transparency = 0
			end
			local affordable = state.gems >= cost
			local buy = button(
				card,
				if isDeal then `Deal: {cost} Gems (was {item.gemCost})` else `{cost} Gems`,
				UDim2.new(1, 0, 0, if Viewport.isPhone() then Viewport.TOUCH_MIN else 30),
				if affordable then "primary" else "disabled",
				function()
					fire(StoryEconomyNet.BuyShopItem, item.id)
				end
			)
			buy.AnchorPoint = Vector2.new(0, 1)
			buy.Position = UDim2.fromScale(0, 1)
		end
	end
end

-- Page switching ------------------------------------------------------------------

local PAGE_HEADERS: { [PageName]: { string } } = {
	Gear = { "Forge & Refine", "Spend Coins to strengthen each disciple's equipment." },
	Shop = { "Pavilion of Treasures", "Spend Gems on Coins, Recruitment Edicts, and Refinement Scrolls." },
}

local function renderActive()
	if activePage == "Gear" then
		renderGear()
	elseif activePage == "Shop" then
		renderShop()
	end
end

local function setPage(page: PageName?)
	local wasOpen = activePage ~= nil
	activePage = page

	if page == nil then
		tween(panel, { GroupTransparency = 1, Position = PANEL_POSITION + UDim2.fromOffset(0, 12) })
		return
	end

	headerTitle.Text = PAGE_HEADERS[page][1]
	headerSubtitle.Text = PAGE_HEADERS[page][2]
	for name, pageFrame in pages do
		pageFrame.Visible = name == page
	end
	for name, seal in pageInfo do
		if seal then
			seal.Visible = name == page
		end
	end
	renderActive()

	if not wasOpen then
		panel.Position = PANEL_POSITION + UDim2.fromOffset(0, 12)
		panel.GroupTransparency = 1
	else
		panel.GroupTransparency = 0.35
	end
	tween(panel, { GroupTransparency = 0, Position = PANEL_POSITION })
end

for page, tab in tabButtons do
	PanelRouter.register(page, {
		roots = { backdrop, panel },
		button = tab,
		close = { closeButton, backdrop },
		closeDelay = 0.3,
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
