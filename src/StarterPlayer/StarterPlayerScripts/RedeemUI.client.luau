--!strict

-- Gift codes: a small dark-navy board with one text box and a Redeem button. The client only sends
-- the typed text; the Redeem service decides whether it is a code and pays the gift.
-- Opens when LocalPlayer.ActivePanel == "Redeem" (from the Gift Code button on the Shop page).

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local RedeemConfig = require(ReplicatedStorage.Shared.RedeemConfig)
local RedeemRemotes = require(ReplicatedStorage.Shared.RedeemRemotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local requestRemote = RedeemRemotes.getRemote(RedeemRemotes.REQUEST)
local resultRemote = RedeemRemotes.getRemote(RedeemRemotes.RESULT)

local Colors = UITheme.Webtoon.Colors
local Faces = UITheme.Webtoon.Faces
local Chrome = UITheme.Webtoon.Chrome
local BodyFace = Font.fromEnum(Enum.Font.Gotham)
local TextSize = UITheme.TextSize

local PANEL_NAME = RedeemRemotes.PANEL_NAME
local PANEL_TITLE = "Gift Code"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local BOARD_SIZE = Vector2.new(420, 300)
local INPUT_TOP = 132
local INPUT_HEIGHT = Viewport.TOUCH_MIN
local BUTTON_TOP = INPUT_TOP + INPUT_HEIGHT + 10
local MESSAGE_TOP = BUTTON_TOP + Viewport.TOUCH_MIN + 10
-- Seconds the Redeem button rests after a press (the server allows one request a second).
local SEND_COOLDOWN = 1.2

local LIGHT = Colors.TextLight
local ICE = Chrome.IceBevel
local DIM = Colors.TextLightMuted

local isOpen = false
local lastSend = 0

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
	l.FontFace = BodyFace
	l.TextColor3 = LIGHT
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
screenGui.Name = "RedeemUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

local shade = Instance.new("TextButton")
shade.Name = "RedeemShade"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = Chrome.NavyDeep
shade.BackgroundTransparency = 1
shade.AutoButtonColor = false
shade.Text = ""
PanelRouter.hide(shade)
shade.Parent = screenGui

local board = Instance.new("Frame")
board.Name = "RedeemBoard"
board.Size = UDim2.fromOffset(BOARD_SIZE.X, BOARD_SIZE.Y)
board.Position = UDim2.fromScale(0.5, 0.5)
board.AnchorPoint = Vector2.new(0.5, 0.5)
board.BackgroundColor3 = Chrome.NavyDeep
board.BorderSizePixel = 0
board.Active = true
board.Parent = shade
board.ClipsDescendants = false
WebtoonPanel.chunkyFrame(board, { fill = Chrome.NavyPanel, bevel = Chrome.GoldBevel })
local boardScale = Instance.new("UIScale")
boardScale.Parent = board

local function fitScale(): number
	if Viewport.isPhone() then
		-- The phone sheet reflows the board and scrolls at full scale.
		return 1
	end
	local viewport = Viewport.size()
	return math.min(1, (viewport.Y - 32) / BOARD_SIZE.Y, (viewport.X - 32) / BOARD_SIZE.X)
end

-- Preserve the original header children while the ribbon carries the desktop title.
label(board, "", {
	Name = "TitleSeal",
	Visible = false,
})
local title = label(board, "GIFT CODE", {
	Name = "Title",
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, -12),
	Size = UDim2.fromOffset(220, Chrome.RibbonHeight),
	TextXAlignment = Enum.TextXAlignment.Center,
	TextColor3 = Chrome.InkOuter,
	TextSize = TextSize.Heading,
	FontFace = Faces.Heading,
	ZIndex = board.ZIndex + 2,
})
WebtoonPanel.chunkyFrame(title, { fill = Chrome.RibbonFill, bevel = Chrome.GoldBevel })
Viewport.adapt(title, { Visible = true }, { Visible = false })

local closeButton = Instance.new("TextButton")
closeButton.Name = "Close"
closeButton.Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN)
closeButton.AnchorPoint = Vector2.new(1, 0)
closeButton.Position = UDim2.new(1, -12, 0, 16)
closeButton.Parent = board
WebtoonPanel.chunkyButton(closeButton, {
	tone = "Crimson",
	text = UITheme.Glyphs.Close,
	textSize = 22,
	bevel = Chrome.CloseRedHighlight,
	minTouch = false,
})
closeButton.BackgroundColor3 = Chrome.CloseRed
-- Keep the hit target at least 44 screen pixels during the board's scale animation.
boardScale:GetPropertyChangedSignal("Scale"):Connect(function()
	local size = math.ceil(Viewport.TOUCH_MIN / math.min(1, boardScale.Scale))
	closeButton.Size = UDim2.fromOffset(size, size)
end)
InfoTip.attachBeside(closeButton, "Redeem")

label(board, "Enter a gift code from official game announcements.", {
	Name = "Caption",
	Position = UDim2.fromOffset(20, 84),
	Size = UDim2.new(1, -40, 0, 40),
	TextColor3 = DIM,
	TextSize = TextSize.Small,
})

local input = Instance.new("TextBox")
input.Name = "Code"
input.Position = UDim2.fromOffset(20, INPUT_TOP)
input.Size = UDim2.new(1, -40, 0, INPUT_HEIGHT)
input.BackgroundColor3 = Chrome.NavyElevated
input.BorderSizePixel = 0
input.ClearTextOnFocus = false
input.FontFace = BodyFace
input.TextSize = TextSize.Body
input.TextColor3 = LIGHT
input.PlaceholderText = "Code"
input.PlaceholderColor3 = DIM
input.Text = ""
input.Parent = board
corner(input, UITheme.Sizes.CornerRadiusSmall)
stroke(input, ICE, 0.4)

local redeemButton = Instance.new("TextButton")
redeemButton.Name = "RedeemButton"
redeemButton.Position = UDim2.fromOffset(20, BUTTON_TOP)
redeemButton.Size = UDim2.new(1, -40, 0, Viewport.TOUCH_MIN)
redeemButton.Text = "Redeem"
redeemButton.Parent = board
WebtoonPanel.chunkyButton(redeemButton, { tone = "Ice", textSize = TextSize.Button })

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

local function send()
	local now = os.clock()
	if now - lastSend < SEND_COOLDOWN then
		return
	end
	if RedeemConfig.normalize(input.Text) == nil then
		show("Type the code first: letters and numbers only.", DIM)
		return
	end
	lastSend = now
	show("Checking the code...", DIM)
	requestRemote:FireServer(input.Text)
end

redeemButton.Activated:Connect(send)
input.FocusLost:Connect(function(enterPressed: boolean)
	if enterPressed then
		send()
	end
end)

resultRemote.OnClientEvent:Connect(function(result: RedeemRemotes.Result)
	show(result.message, if result.ok then ICE else LIGHT)
	if result.ok then
		input.Text = ""
	end
end)

local function setOpen(open: boolean)
	if open == isOpen then
		return
	end
	isOpen = open
	local still = reducedMotion()
	if open then
		show("", DIM)
		if still then
			shade.BackgroundTransparency = 0.45
		else
			TweenService:Create(shade, FADE, { BackgroundTransparency = 0.45 }):Play()
		end
		if still or Viewport.isPhone() then
			boardScale.Scale = fitScale()
		else
			boardScale.Scale = fitScale() * 0.96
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

local function measureBoard(room: Vector2): Vector2
	local size = if Viewport.isPhone() then Vector2.new(math.min(BOARD_SIZE.X, room.X), BOARD_SIZE.Y) else BOARD_SIZE
	board.Size = UDim2.fromOffset(size.X, size.Y)
	local narrow = size.X < BOARD_SIZE.X
	input.TextWrapped = narrow
	message.Size = UDim2.new(1, -40, 0, BOARD_SIZE.Y - MESSAGE_TOP - (if narrow then 4 else 14))
	return size
end

screenGui.Parent = playerGui
-- Style the header controls PhoneSheet already owns.
board:GetPropertyChangedSignal("Parent"):Connect(function()
	local sheet = board:FindFirstAncestor("PhoneSheet")
	if not sheet then
		return
	end
	local header = sheet:FindFirstChild("Header")
	local sheetTitle = if header then header:FindFirstChild("Title") else nil
	if header and header:IsA("Frame") and sheetTitle and sheetTitle:IsA("TextLabel") then
		WebtoonPanel.chunkyFrame(header, { fill = Chrome.RibbonFill, bevel = Chrome.GoldBevel })
		sheetTitle.TextColor3 = Chrome.InkOuter
		sheetTitle.TextSize = UITheme.Webtoon.TextSize.Button
		sheetTitle.TextWrapped = true
		sheetTitle.TextTruncate = Enum.TextTruncate.None
		sheetTitle.Position = UDim2.fromOffset(8, 0)
		sheetTitle.Size = UDim2.new(1, -16, 1, 0)
	end
	local sheetClose = sheet:FindFirstChild("SheetClose")
	if sheetClose and sheetClose:IsA("TextButton") and not sheetClose:FindFirstChild("ChunkyInnerBevel") then
		WebtoonPanel.chunkyButton(sheetClose, { tone = "Crimson", bevel = Chrome.CloseRedHighlight, textSize = 22 })
		sheetClose.BackgroundColor3 = Chrome.CloseRed
	end
end)
PhoneSheet.attach({
	panel = board,
	designSize = BOARD_SIZE,
	measure = measureBoard,
	scale = boardScale,
	title = PANEL_TITLE,
	style = "webtoon",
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
