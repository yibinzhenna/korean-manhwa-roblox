--!strict
--[[
	InfoTip: the small "what is this?" button and the card it opens (client only).

	Every panel carries one seal in its header. `InfoTip.attachBeside(closeButton, id)` puts it to the left of
	the panel's close seal, a clear gap away, and keeps it there when the close seal moves or resizes;
	`InfoTip.attach(parent, id, position)` centres one on `position`, for a header without a close seal.
	Every button uses a white "!". What it says
	comes from Shared/InfoContent, keyed by `id` (the panel's PanelRouter name). HUD buttons carry no seal.

	The seal is drawn SEAL_SIZE wide, but the button around it is HIT_SIZE (Viewport.TOUCH_MIN on a phone).

	The card is an overlay in its own ScreenGui above every panel. It is not a PanelRouter panel and never
	touches ActivePanel: one card at a time, closed by a tap outside it, its close seal, Escape / gamepad B,
	or the panel under it changing.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local InfoContent = require(script.Parent.InfoContent)
local MurimFrame = require(script.Parent.MurimFrame)
local PanelRouter = require(script.Parent.PanelRouter)
local UITheme = require(script.Parent.UITheme)
local Viewport = require(script.Parent.Viewport)

local InfoTip = {}

InfoTip.SEAL_SIZE = 24
-- Tap target on tablet and desktop; a phone uses Viewport.TOUCH_MIN.
InfoTip.HIT_SIZE = 30
InfoTip.TITLE_TEXT_SIZE = UITheme.TextSize.Heading
InfoTip.LABEL_TEXT_SIZE = UITheme.TextSize.Body
InfoTip.BODY_TEXT_SIZE = UITheme.TextSize.Body
InfoTip.GLYPH_TEXT_SIZE = UITheme.TextSize.Body
InfoTip.ID_ATTRIBUTE = "InfoTipId"

local CARD_WIDTH = 520
local CARD_MIN_HEIGHT = 220
local CARD_PAD = 18
local HEADER_HEIGHT = 44
local DISPLAY_ORDER = 13
-- Clear space between a header seal's tap target and the close seal beside it.
local CLOSE_GAP = 6
local REDUCE_MOTION_ATTRIBUTE = "ReduceMotion"
local OPEN = TweenInfo.new(0.18, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local CLOSE = TweenInfo.new(0.12, Enum.EasingStyle.Sine, Enum.EasingDirection.In)

local Colors = UITheme.Webtoon.Colors
local Faces = UITheme.Webtoon.Faces
local BodyFace = Font.fromEnum(Enum.Font.Gotham)
local player = Players.LocalPlayer :: Player

type Placement = {
	button: TextButton,
	-- The close seal this one sits beside, if any.
	beside: GuiObject?,
}

local placements: { [TextButton]: Placement } = {}

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local instance = Instance.new(className) :: any
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

local function reducedMotion(): boolean
	if player:GetAttribute(REDUCE_MOTION_ATTRIBUTE) == true then
		return true
	end
	local ok, enabled = pcall(function(): boolean
		return GuiService.ReducedMotionEnabled
	end)
	return ok and enabled == true
end

-- Card --------------------------------------------------------------------------------------------------

type Card = {
	gui: ScreenGui,
	shade: TextButton,
	frame: CanvasGroup,
	scale: UIScale,
	plaque: Frame,
	title: TextLabel,
	close: TextButton,
	body: ScrollingFrame,
	list: UIListLayout,
}

local card: Card? = nil
local openId: string? = nil
local token = 0

local function fitCard()
	local view = card
	if not view then
		return
	end
	local phone = Viewport.isPhone()
	local safe = Viewport.safeSize()
	local gap = Viewport.GAP_MIN
	-- Keep clear of Roblox's own top-left buttons on a phone, where the card can be as tall as the screen.
	local side = if phone then math.max(gap, Viewport.topbar().Min.X - Viewport.insets().left + gap) else gap
	local scale = if phone then 1 else math.clamp(safe.Y / 720, 1, 1.5)
	local roomX, roomY = (safe.X - side * 2) / scale, (safe.Y - gap * 2) / scale
	local closeSize = if phone then Viewport.TOUCH_MIN else 34
	local top = MurimFrame.ROLLER_HEIGHT + 10
	local bodyTop = top + HEADER_HEIGHT + 10
	local chrome = bodyTop + MurimFrame.ROLLER_HEIGHT + 12
	local width = math.min(CARD_WIDTH, roomX)
	local height = math.clamp(view.list.AbsoluteContentSize.Y / scale + chrome, math.min(CARD_MIN_HEIGHT, roomY), roomY)

	view.scale.Scale = scale
	view.frame.Size = UDim2.fromOffset(width, height)
	view.plaque.Position = UDim2.fromOffset(CARD_PAD, top)
	view.plaque.Size = UDim2.new(1, -(CARD_PAD * 2 + closeSize + gap), 0, HEADER_HEIGHT)
	view.close.Size = UDim2.fromOffset(closeSize, closeSize)
	view.close.Position = UDim2.new(1, -CARD_PAD, 0, top + (HEADER_HEIGHT - closeSize) / 2)
	view.body.Position = UDim2.fromOffset(CARD_PAD, bodyTop)
	view.body.Size = UDim2.new(1, -CARD_PAD * 2, 1, -chrome)
end

function InfoTip.close()
	local view = card
	if not view or not openId then
		return
	end
	openId = nil
	token += 1
	local mine = token
	TweenService:Create(view.frame, CLOSE, { GroupTransparency = 1 }):Play()
	TweenService:Create(view.shade, CLOSE, { BackgroundTransparency = 1 }):Play()
	task.delay(CLOSE.Time, function()
		if token == mine then
			view.gui.Enabled = false
		end
	end)
end

local function buildCard(): Card
	local gui: ScreenGui = make("ScreenGui", {
		Name = "MurimInfoTip",
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets,
		DisplayOrder = DISPLAY_ORDER,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Enabled = false,
	}, player:WaitForChild("PlayerGui"))

	-- Larger than the safe area so the dim also covers the notch and the home bar.
	local shade: TextButton = make("TextButton", {
		Name = "Backdrop",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(3, 3),
		BackgroundColor3 = Colors.Page,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
	}, gui)
	shade:SetAttribute("AudioCue", "none")

	local frame: CanvasGroup = make("CanvasGroup", {
		Name = "Card",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(CARD_WIDTH, CARD_MIN_HEIGHT),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		GroupTransparency = 1,
		Active = true,
		ZIndex = 2,
	}, gui)
	local scale: UIScale = make("UIScale", {}, frame)
	MurimFrame.dress(frame, { inset = 4, zIndex = 0 })

	local plaque: Frame = make("Frame", { Name = "Header", ZIndex = 3 }, frame)
	MurimFrame.plaque(plaque)
	local title: TextLabel = make("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(14, 0),
		Size = UDim2.new(1, -28, 1, 0),
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 4,
	}, plaque)
	MurimFrame.title(title, InfoTip.TITLE_TEXT_SIZE)

	local close: TextButton = make("TextButton", {
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0),
		TextSize = UITheme.TextSize.Button,
		ZIndex = 4,
	}, frame)
	MurimFrame.closeSeal(close)

	local body: ScrollingFrame = make("ScrollingFrame", {
		Name = "Body",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = MurimFrame.BRASS_DARK,
		ZIndex = 3,
	}, frame)
	local list: UIListLayout = make("UIListLayout", {
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, 6),
	}, body)

	local view: Card = {
		gui = gui,
		shade = shade,
		frame = frame,
		scale = scale,
		plaque = plaque,
		title = title,
		close = close,
		body = body,
		list = list,
	}
	shade.Activated:Connect(InfoTip.close)
	close.Activated:Connect(InfoTip.close)
	list:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(fitCard)
	return view
end

-- One wrapped line of card text; `indent` leaves room for a bullet mark.
local function line(
	view: Card,
	order: number,
	text: string,
	face: Font,
	tone: "base" | "accent",
	indent: number
): TextLabel
	local label: TextLabel = make("TextLabel", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -10, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Text = text,
		FontFace = face,
		TextSize = if tone == "accent" then InfoTip.LABEL_TEXT_SIZE else InfoTip.BODY_TEXT_SIZE,
		TextColor3 = if tone == "accent" then Colors.SystemCyan else Colors.TextLight,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		LineHeight = 1.15,
		LayoutOrder = order,
		ZIndex = 3,
	}, view.body)
	if indent > 0 then
		make("UIPadding", { PaddingLeft = UDim.new(0, indent) }, label)
	end
	return label
end

local function fill(view: Card, entry: InfoContent.Entry)
	for _, child in view.body:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	view.title.Text = entry.title
	view.body.CanvasPosition = Vector2.zero
	local order = 0
	local function add(text: string, face: Font, tone: "base" | "accent", indent: number): TextLabel
		order += 1
		return line(view, order, text, face, tone, indent)
	end
	add("What it is", Faces.Action, "accent", 0)
	add(entry.what, BodyFace, "base", 0)
	add("How it works", Faces.Action, "accent", 0)
	for _, bullet in entry.how do
		local label = add(bullet, BodyFace, "base", 20)
		-- Cyan diamond bullet, drawn rather than typed so no font can show it as a missing glyph.
		make("Frame", {
			Name = "Bullet",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(-12, 11),
			Size = UDim2.fromOffset(7, 7),
			Rotation = 45,
			BackgroundColor3 = Colors.SystemCyan,
			BorderSizePixel = 0,
			ZIndex = 3,
		}, label)
	end
	add("Tip", Faces.Action, "accent", 0)
	add(entry.tip, BodyFace, "base", 0)
end

function InfoTip.isOpen(): boolean
	return openId ~= nil
end

function InfoTip.open(id: string)
	local entry = InfoContent.get(id)
	if not entry then
		warn(`[InfoTip] no content for "{id}"`)
		return
	end
	local view = card or buildCard()
	card = view
	openId = id
	token += 1
	fill(view, entry)
	fitCard()
	view.gui.Enabled = true
	local still = reducedMotion()
	view.frame.Position = if still then UDim2.fromScale(0.5, 0.5) else UDim2.new(0.5, 0, 0.5, 10)
	TweenService:Create(view.frame, OPEN, { GroupTransparency = 0, Position = UDim2.fromScale(0.5, 0.5) }):Play()
	TweenService:Create(view.shade, OPEN, { BackgroundTransparency = 0.45 }):Play()
end

-- Seals -------------------------------------------------------------------------------------------------

local function fit(placement: Placement)
	local phone = Viewport.isPhone()
	local hit = if phone then Viewport.TOUCH_MIN else InfoTip.HIT_SIZE
	placement.button.Size = UDim2.fromOffset(hit, hit)
	local close = placement.beside
	if close then
		-- Centred on the close seal's height, with the whole tap target to the left of it.
		local gap = if phone then Viewport.GAP_MIN else CLOSE_GAP
		local position, size, anchor = close.Position, close.Size, close.AnchorPoint
		placement.button.Position = UDim2.new(
			position.X.Scale,
			position.X.Offset - anchor.X * size.X.Offset - gap - hit / 2,
			position.Y.Scale,
			position.Y.Offset + (0.5 - anchor.Y) * size.Y.Offset
		)
	end
end

local function build(parent: GuiObject, id: string, beside: GuiObject?, zIndex: number?): TextButton?
	if not InfoContent.get(id) then
		warn(`[InfoTip] no content for "{id}"; its seal was not placed`)
		return nil
	end
	local z = zIndex or parent.ZIndex + 2
	local size = InfoTip.SEAL_SIZE
	local button: TextButton = make("TextButton", {
		Name = "InfoButton",
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
		ZIndex = z,
	}, nil)
	button:SetAttribute(InfoTip.ID_ATTRIBUTE, id)

	local seal: Frame = make("Frame", {
		Name = "Seal",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(size, size),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Active = false,
		ZIndex = z + 1,
	}, button)
	make("TextLabel", {
		Name = "Glyph",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Text = "!",
		FontFace = Faces.Heading,
		TextSize = InfoTip.GLYPH_TEXT_SIZE,
		TextColor3 = Color3.new(1, 1, 1),
		ZIndex = z + 2,
	}, seal)
	button.Activated:Connect(function()
		InfoTip.open(id)
	end)

	local placement: Placement = { button = button, beside = beside }
	placements[button] = placement
	button.Destroying:Connect(function()
		placements[button] = nil
	end)
	fit(placement)
	button.Parent = parent
	return button
end

-- Places a seal inside `parent`, centred on `position`. Returns nil (with a warning) for an unknown id.
function InfoTip.attach(parent: GuiObject, id: string, position: UDim2, zIndex: number?): TextButton?
	local button = build(parent, id, nil, zIndex)
	if button then
		button.Position = position
	end
	return button
end

-- Places a seal in the same header as `close`, just to its left, and keeps it there.
function InfoTip.attachBeside(close: GuiObject, id: string): TextButton?
	local parent = close.Parent
	if not (parent and parent:IsA("GuiObject")) then
		warn(`[InfoTip] the close seal for "{id}" has no header to hold an info seal`)
		return nil
	end
	local button = build(parent, id, close, close.ZIndex)
	local placement = if button then placements[button] else nil
	if placement then
		local function refit()
			fit(placement)
		end
		close:GetPropertyChangedSignal("Position"):Connect(refit)
		close:GetPropertyChangedSignal("Size"):Connect(refit)
	end
	return button
end

-- Wiring ------------------------------------------------------------------------------------------------

Viewport.onChanged(function()
	for _, placement in placements do
		fit(placement)
	end
	fitCard()
end)

UserInputService.InputBegan:Connect(function(input: InputObject)
	if input.KeyCode == Enum.KeyCode.Escape or input.KeyCode == Enum.KeyCode.ButtonB then
		InfoTip.close()
	end
end)

PanelRouter.onChanged(function()
	InfoTip.close()
end)

return InfoTip
