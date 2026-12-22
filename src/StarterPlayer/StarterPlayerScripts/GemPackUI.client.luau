--!strict

-- 寶匣 Gem packs: a small dark lacquer board listing the packs on sale (GemPackConfig.enabled), each with a
-- Buy button that opens Roblox's own purchase window. The client sends nothing to this game's server: the
-- GemPacks service pays the Gems when Roblox reports the receipt.
-- Opens when LocalPlayer.ActivePanel == "GemPacks" (from the Gem Packs button on the Shop page).

local GuiService = game:GetService("GuiService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local PolicyService = game:GetService("PolicyService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
local GemPackConfig = require(ReplicatedStorage.Shared.GemPackConfig)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local Colors = UITheme.Colors
local Faces = UITheme.Faces
local TextSize = UITheme.TextSize

local PANEL_NAME = GemPackConfig.PANEL_NAME
local PANEL_TITLE = "Gem Packs"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
-- PLACEHOLDER (art is paused): a text glyph drawn in code stands in for the board's header art.
local PLACEHOLDER_BANNER = "寶匣"
local packs = GemPackConfig.enabled()
local ROWS_TOP = 132
local ROW_HEIGHT = Viewport.TOUCH_MIN + 8
local ROW_GAP = 8
local MESSAGE_TOP = ROWS_TOP + math.max(#packs, 1) * (ROW_HEIGHT + ROW_GAP)
local BOARD_SIZE = Vector2.new(420, MESSAGE_TOP + 54)
-- Seconds a Buy button rests after a press, so a double tap opens one purchase window.
local PROMPT_COOLDOWN = 2

local CREAM = UITheme.textOn("dark")
local GOLD = UITheme.textOn("dark", "accent")
local DIM = UITheme.textOn("dark", "soft")

local isOpen = false
local lastPrompt = 0
-- nil until the policy lookup answers; packs are sold only once it says they may be.
local allowed: boolean? = nil

local function reducedMotion(): boolean
	if player:GetAttribute(CombatVFXConfig.REDUCE_MOTION_ATTRIBUTE) == true then
		return true
	end
	local ok, enabled = pcall(function(): boolean
		return GuiService.ReducedMotionEnabled
	end)
	return ok and enabled == true
end

local function corner(parent: GuiObject, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function stroke(parent: GuiObject, color: Color3, transparency: number, thickness: number?)
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Transparency = transparency
	s.Thickness = thickness or 1
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
end

local function label(parent: Instance, text: string, props: { [string]: any }): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.TextXAlignment = Enum.TextXAlignment.Center
	l.FontFace = Faces.Serif
	l.TextColor3 = CREAM
	l.TextSize = TextSize.Body
	l.TextWrapped = true
	l.Text = text
	for key, value in props do
		(l :: any)[key] = value
	end
	l.Parent = parent
	return l
end

-- Root ------------------------------------------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "GemPackUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

local shade = Instance.new("TextButton")
shade.Name = "GemPackShade"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = Colors.Lacquer
shade.BackgroundTransparency = 1
shade.AutoButtonColor = false
shade.Text = ""
PanelRouter.hide(shade)
shade.Parent = screenGui

local board = Instance.new("Frame")
board.Name = "GemPackBoard"
board.Size = UDim2.fromOffset(BOARD_SIZE.X, BOARD_SIZE.Y)
board.Position = UDim2.fromScale(0.5, 0.5)
board.AnchorPoint = Vector2.new(0.5, 0.5)
board.BackgroundColor3 = Colors.Lacquer
board.BorderSizePixel = 0
board.Active = true
board.Parent = shade
corner(board, UITheme.Sizes.CornerRadius)
stroke(board, Colors.GoldMuted, 0.15, 2)
local boardScale = Instance.new("UIScale")
boardScale.Parent = board

local function fitScale(): number
	if Viewport.isPhone() then
		-- The phone sheet shows the board at its design size and scrolls instead of shrinking it.
		return 1
	end
	local viewport = Viewport.size()
	return math.min(1, (viewport.Y - 32) / BOARD_SIZE.Y, (viewport.X - 32) / BOARD_SIZE.X)
end

local titleSeal = label(board, PLACEHOLDER_BANNER, {
	Name = "TitleSeal",
	Position = UDim2.fromOffset(0, 14),
	Size = UDim2.new(1, 0, 0, 34),
})
UITheme.applyHanzi(titleSeal, TextSize.Hanzi)
local title = label(board, PANEL_TITLE, {
	Name = "Title",
	Position = UDim2.fromOffset(48, 50),
	Size = UDim2.new(1, -96, 0, 24),
})
MurimFrame.title(title, TextSize.Heading)

local closeButton = Instance.new("TextButton")
closeButton.AutoButtonColor = false
closeButton.Size = UDim2.fromOffset(28, 28)
closeButton.Position = UDim2.new(1, -42, 0, 14)
closeButton.BackgroundColor3 = Colors.Cinnabar
closeButton.FontFace = Faces.Title
closeButton.TextSize = TextSize.Caption
closeButton.TextColor3 = Colors.Parchment
closeButton.Text = UITheme.Glyphs.Close
closeButton.Parent = board
MurimFrame.closeSeal(closeButton)
InfoTip.attachBeside(closeButton, "GemPacks")

label(board, "Gems for Robux. The price is shown in the Roblox window before you pay.", {
	Name = "Caption",
	Position = UDim2.fromOffset(20, 84),
	Size = UDim2.new(1, -40, 0, 40),
	TextColor3 = DIM,
	TextSize = TextSize.Small,
})

local message = label(board, "", {
	Name = "Message",
	Position = UDim2.fromOffset(20, MESSAGE_TOP),
	Size = UDim2.new(1, -40, 0, BOARD_SIZE.Y - MESSAGE_TOP - 14),
	TextSize = TextSize.Small,
})

local function show(text: string, color: Color3)
	message.Text = text
	message.TextColor3 = color
end

-- The purchase itself is Roblox's window; the server pays the Gems when Roblox reports the receipt.
local function buy(pack: GemPackConfig.Pack)
	local now = os.clock()
	if allowed ~= true or now - lastPrompt < PROMPT_COOLDOWN then
		return
	end
	lastPrompt = now
	show("", DIM)
	local ok = pcall(function()
		MarketplaceService:PromptProductPurchase(player, pack.productId)
	end)
	if not ok then
		show("The purchase window could not open. Try again shortly.", CREAM)
	end
end

local buyButtons: { TextButton } = {}
for index, pack in packs do
	local row = Instance.new("Frame")
	row.Name = `Pack_{pack.id}`
	row.Position = UDim2.fromOffset(20, ROWS_TOP + (index - 1) * (ROW_HEIGHT + ROW_GAP))
	row.Size = UDim2.new(1, -40, 0, ROW_HEIGHT)
	row.BackgroundColor3 = Colors.LacquerLight
	row.BorderSizePixel = 0
	row.Parent = board
	corner(row, UITheme.Sizes.CornerRadiusSmall)
	stroke(row, Colors.GoldMuted, 0.4)
	label(row, pack.name, {
		Name = "PackName",
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(0.5, -12, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextSize = TextSize.Small,
	})
	label(row, `+{pack.gems} Gems`, {
		Name = "PackGems",
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.new(0.5, -108, 1, 0),
		TextColor3 = GOLD,
		TextSize = TextSize.Small,
	})
	local buyButton = Instance.new("TextButton")
	buyButton.Name = "Buy"
	buyButton.AutoButtonColor = false
	buyButton.AnchorPoint = Vector2.new(1, 0.5)
	buyButton.Position = UDim2.new(1, -4, 0.5, 0)
	buyButton.Size = UDim2.fromOffset(96, Viewport.TOUCH_MIN)
	buyButton.BackgroundColor3 = Colors.Cinnabar
	buyButton.FontFace = Faces.Button
	buyButton.TextSize = TextSize.Button
	buyButton.TextColor3 = CREAM
	buyButton.Text = "Buy"
	buyButton.Visible = false
	buyButton.Parent = row
	corner(buyButton, UITheme.Sizes.CornerRadiusSmall)
	stroke(buyButton, Colors.GoldMuted, 0.4)
	buyButton.Activated:Connect(function()
		buy(pack)
	end)
	table.insert(buyButtons, buyButton)
end

MarketplaceService.PromptProductPurchaseFinished:Connect(
	function(userId: number, _productId: number, purchased: boolean)
		if userId == player.UserId and purchased then
			show("Thank you. Your Gems are on their way.", GOLD)
		end
	end
)

local function renderAllowed()
	for _, buyButton in buyButtons do
		buyButton.Visible = allowed == true
	end
	if #packs == 0 then
		show("No Gem packs are on sale.", DIM)
	elseif allowed == false then
		show("Gem packs are not available in your region.", DIM)
	end
end

-- Gems buy summons, which are random: where Roblox restricts paid random items, packs are not sold. A
-- failed lookup also leaves them unsold.
task.spawn(function()
	local ok, policy = pcall(function(): any
		return PolicyService:GetPolicyInfoForPlayerAsync(player)
	end)
	allowed = ok and type(policy) == "table" and policy.ArePaidRandomItemsRestricted == false
	renderAllowed()
end)

local function setOpen(open: boolean)
	if open == isOpen then
		return
	end
	isOpen = open
	local still = reducedMotion()
	if open then
		show("", DIM)
		renderAllowed()
		if still then
			shade.BackgroundTransparency = 0.45
			boardScale.Scale = fitScale()
		else
			boardScale.Scale = fitScale() * 0.96
			TweenService:Create(shade, FADE, { BackgroundTransparency = 0.45 }):Play()
			TweenService:Create(boardScale, FADE, { Scale = fitScale() }):Play()
		end
	elseif still then
		shade.BackgroundTransparency = 1
	else
		TweenService:Create(shade, FADE, { BackgroundTransparency = 1 }):Play()
	end
end

local function onViewportChanged()
	if isOpen then
		boardScale.Scale = fitScale()
	end
end
Viewport.onChanged(onViewportChanged)

local function watchViewport()
	onViewportChanged()
	local camera = Workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(onViewportChanged)
	end
end
watchViewport()
Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchViewport)

screenGui.Parent = playerGui
PhoneSheet.attach({
	panel = board,
	designSize = BOARD_SIZE,
	scale = boardScale,
	title = PANEL_TITLE,
	visibleFrom = shade,
	hide = closeButton,
	onClose = function()
		PanelRouter.close(PANEL_NAME)
	end,
})
PanelRouter.register(PANEL_NAME, {
	roots = { shade },
	close = { closeButton, shade },
	closeDelay = FADE.Time,
	onOpen = function()
		setOpen(true)
	end,
	onClose = function()
		setOpen(false)
	end,
})
