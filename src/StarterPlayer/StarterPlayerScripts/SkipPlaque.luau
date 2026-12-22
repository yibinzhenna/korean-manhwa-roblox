--!strict

-- The house Skip control shows a ring that fills while the button is held. It fires only after a full
-- PrologueTimeline.HOLD_SECONDS hold, so a stray tap never skips a scene. Each plaque lives in its own
-- ScreenGui that keeps Roblox's safe-area insets, so it stays clear of the top bar and device cutouts.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PrologueTimeline = require(ReplicatedStorage.Shared.PrologueTimeline)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

local Colors = UITheme.Colors
local Webtoon = UITheme.Webtoon

local SkipPlaque = {}

export type Options = {
	-- ScreenGui name; also how tests find the plaque.
	name: string,
	displayOrder: number,
	onSkip: () -> (),
	label: string?,
	holdSeconds: number?,
	style: "webtoon"?,
}

export type Plaque = {
	gui: ScreenGui,
	button: TextButton,
	setVisible: (visible: boolean) -> (),
	destroy: () -> (),
}

SkipPlaque.HANZI = "跳過"
SkipPlaque.LABEL = "Hold to Skip"
-- The whole plaque is the touch target: never under 44px on either axis.
SkipPlaque.WIDTH = 214
SkipPlaque.HEIGHT = 48
SkipPlaque.MARGIN = 12

local LACQUER_TOP = Color3.fromRGB(176, 52, 40)
local LACQUER_MID = Colors.Cinnabar
local LACQUER_BOTTOM = Color3.fromRGB(96, 24, 20)
local RING_SIZE = 30
local RING_THICKNESS = 3
local EASE = TweenInfo.new(0.16, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local instance = Instance.new(className) :: any
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

-- Brass L-bracket in one corner of the plaque (sx, sy are 0 or 1).
local function brassCorner(parent: Instance, sx: number, sy: number)
	local length, thickness, inset = 10, 2, 3
	local anchor = Vector2.new(sx, sy)
	local position = UDim2.new(sx, if sx == 0 then inset else -inset, sy, if sy == 0 then inset else -inset)
	for _, size in { UDim2.fromOffset(length, thickness), UDim2.fromOffset(thickness, length) } do
		make("Frame", {
			Name = "BrassCorner",
			AnchorPoint = anchor,
			Position = position,
			Size = size,
			BackgroundColor3 = MurimFrame.BRASS,
			BorderSizePixel = 0,
			ZIndex = 3,
			Active = false,
		}, parent)
	end
end

-- One half of the hold ring: a clipped half that shows a full stroked circle through a hard-edged
-- gradient. Rotating the two gradients sweeps the ring clockwise from the top.
local function ringHalf(parent: Instance, left: boolean, color: Color3): UIGradient
	local half = make("Frame", {
		Name = if left then "RingLeft" else "RingRight",
		Size = UDim2.fromScale(0.5, 1),
		Position = UDim2.fromScale(if left then 0 else 0.5, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		ZIndex = 4,
		Active = false,
	}, parent)
	local circle = make("Frame", {
		Size = UDim2.new(2, -RING_THICKNESS * 2, 1, -RING_THICKNESS * 2),
		Position = UDim2.new(if left then 0 else -1, RING_THICKNESS, 0, RING_THICKNESS),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 4,
		Active = false,
	}, half)
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, circle)
	local stroke = make("UIStroke", {
		Color = color,
		Thickness = RING_THICKNESS,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, circle)
	return make("UIGradient", {
		Rotation = if left then 180 else 0,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.5, 0),
			NumberSequenceKeypoint.new(0.501, 1),
			NumberSequenceKeypoint.new(1, 1),
		}),
	}, stroke)
end

function SkipPlaque.create(options: Options): Plaque
	local hold = PrologueTimeline.newHold(options.holdSeconds)
	local webtoon = options.style == "webtoon"
	local idleRimColor = if webtoon then Webtoon.Colors.BorderLight else MurimFrame.BRASS_DARK
	local activeRimColor = if webtoon then Webtoon.Colors.SystemCyan else MurimFrame.BRASS

	local gui: ScreenGui = make("ScreenGui", {
		Name = options.name,
		ResetOnSpawn = false,
		DisplayOrder = options.displayOrder,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		-- Keep the plaque inside the core-UI safe area (top bar, notches, rounded corners).
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		Enabled = false,
	})

	local button: TextButton = make("TextButton", {
		Name = "SkipPlaque",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -SkipPlaque.MARGIN, 0, SkipPlaque.MARGIN),
		Size = UDim2.fromOffset(SkipPlaque.WIDTH, SkipPlaque.HEIGHT),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
		ZIndex = 2,
	}, gui)
	button:SetAttribute("AudioCue", "none")
	local rim: UIStroke
	if webtoon then
		rim = WebtoonPanel.dress(button, { surface = "dark" })
	else
		make("UICorner", { CornerRadius = UDim.new(0, MurimFrame.BUTTON_RADIUS) }, button)
		make("UIGradient", {
			Name = "Lacquer",
			Rotation = 90,
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, LACQUER_TOP),
				ColorSequenceKeypoint.new(0.45, LACQUER_MID),
				ColorSequenceKeypoint.new(1, LACQUER_BOTTOM),
			}),
		}, button)
		rim = make("UIStroke", {
			Name = "BrassRim",
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Color = idleRimColor,
			Thickness = 2,
		}, button)
		for _, sx in { 0, 1 } do
			for _, sy in { 0, 1 } do
				brassCorner(button, sx, sy)
			end
		end
	end

	local glow: Frame = make("Frame", {
		Name = "Glow",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = if webtoon then Webtoon.Colors.SystemCyan else Colors.GoldPale,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 2,
		Active = false,
	}, button)
	local radius = if webtoon then Webtoon.Sizes.CornerRadius else MurimFrame.BUTTON_RADIUS
	make("UICorner", { CornerRadius = UDim.new(0, radius) }, glow)

	if not webtoon then
		local hanzi: TextLabel = make("TextLabel", {
			Name = "Hanzi",
			Position = UDim2.fromOffset(14, 0),
			Size = UDim2.new(0, 62, 1, 0),
			BackgroundTransparency = 1,
			Text = SkipPlaque.HANZI,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 3,
			Active = false,
		}, button)
		UITheme.applyHanzi(hanzi, UITheme.TextSize.HanziMin)
	end

	local labelLeft = if webtoon then 14 else 78
	local label: TextLabel = make("TextLabel", {
		Name = "Label",
		Position = UDim2.fromOffset(labelLeft, 0),
		Size = UDim2.new(1, -labelLeft - RING_SIZE - 18, 1, 0),
		BackgroundTransparency = 1,
		Text = options.label or SkipPlaque.LABEL,
		FontFace = if webtoon
			then Webtoon.Faces.Action
			else Font.new("rbxasset://fonts/families/Merriweather.json", Enum.FontWeight.Bold),
		TextSize = if webtoon then Webtoon.TextSize.Button else UITheme.TextSize.Small,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 3,
		Active = false,
	}, button)
	if webtoon then
		label.TextColor3 = UITheme.webtoonTextOn("dark")
	else
		MurimFrame.textOn(label, "dark")
	end

	local ring: Frame = make("Frame", {
		Name = "HoldRing",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(RING_SIZE, RING_SIZE),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 3,
		Active = false,
	}, button)
	-- Faint full track so the ring reads as a gauge before it is touched.
	local track = make("Frame", {
		Name = "Track",
		Size = UDim2.new(1, -RING_THICKNESS * 2, 1, -RING_THICKNESS * 2),
		Position = UDim2.fromOffset(RING_THICKNESS, RING_THICKNESS),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 3,
		Active = false,
	}, ring)
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, track)
	make("UIStroke", {
		Color = if webtoon then Webtoon.Colors.BorderLight else MurimFrame.INK_STROKE,
		Thickness = RING_THICKNESS,
		Transparency = 0.45,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, track)
	local ringColor = if webtoon then Webtoon.Colors.CaptionAccent else Colors.Gold
	local rightSweep = ringHalf(ring, false, ringColor)
	local leftSweep = ringHalf(ring, true, ringColor)

	local hovered = false
	local destroyed = false

	local rightHalf = rightSweep:FindFirstAncestor("RingRight") :: GuiObject
	local leftHalf = leftSweep:FindFirstAncestor("RingLeft") :: GuiObject

	local function drawRing()
		local degrees = hold.progress * 360
		ring:SetAttribute("Progress", hold.progress)
		rightSweep.Rotation = math.clamp(degrees, 0, 180)
		leftSweep.Rotation = math.clamp(degrees, 180, 360)
		-- Hidden at zero so the gradient's hard edge can never leave a hairline on an idle plaque.
		rightHalf.Visible = hold.progress > 0
		leftHalf.Visible = hold.progress > 0.5
	end

	local function drawGlow()
		local level = if hold.held then 0.72 else if hovered then 0.86 else 1
		TweenService:Create(glow, EASE, { BackgroundTransparency = level }):Play()
		TweenService:Create(rim, EASE, {
			Color = if hold.held or hovered then activeRimColor else idleRimColor,
		}):Play()
	end

	local function press()
		if destroyed or not gui.Enabled then
			return
		end
		PrologueTimeline.press(hold)
		drawGlow()
	end

	local function release()
		PrologueTimeline.release(hold)
		drawRing()
		drawGlow()
	end

	local function isPress(input: InputObject): boolean
		local kind = input.UserInputType
		return kind == Enum.UserInputType.MouseButton1
			or kind == Enum.UserInputType.Touch
			or input.KeyCode == Enum.KeyCode.ButtonA
	end

	button.InputBegan:Connect(function(input: InputObject)
		if isPress(input) then
			press()
		end
	end)
	button.InputEnded:Connect(function(input: InputObject)
		if isPress(input) then
			release()
		end
	end)
	button.MouseEnter:Connect(function()
		hovered = true
		drawGlow()
	end)
	button.MouseLeave:Connect(function()
		hovered = false
		release()
	end)

	local connection = RunService.Heartbeat:Connect(function(dt: number)
		if not hold.held then
			return
		end
		local fired = PrologueTimeline.stepHold(hold, dt)
		drawRing()
		if fired then
			drawGlow()
			task.spawn(options.onSkip)
		end
	end)

	drawRing()
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

	local plaque = {
		gui = gui,
		button = button,
	}

	function plaque.setVisible(visible: boolean)
		if destroyed then
			return
		end
		if visible and not gui.Enabled then
			PrologueTimeline.resetHold(hold)
			hovered = false
			drawRing()
			glow.BackgroundTransparency = 1
			rim.Color = MurimFrame.BRASS_DARK
		elseif not visible then
			hold.held = false
		end
		gui.Enabled = visible
	end

	function plaque.destroy()
		if destroyed then
			return
		end
		destroyed = true
		connection:Disconnect()
		gui:Destroy()
	end

	return plaque
end

return SkipPlaque
