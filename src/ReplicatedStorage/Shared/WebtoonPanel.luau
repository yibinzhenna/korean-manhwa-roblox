--!strict
--[[
	WebtoonPanel: opt-in high-contrast Korean manhwa / webtoon UI primitives (client only).

	Provides reusable gutters, inked panel frames, scene/narration captions, dialogue panels,
	safe-area layout helpers, reduced-motion helpers, and the frozen PR 1 launch contract
	(route names and launch IDs) shared by PRs 2–7.

	Strictly opt-in: existing Murim scroll panels (MurimFrame, PhoneSheet, PanelRouter) remain
	untouched unless a screen explicitly opts into these primitives.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local UITheme = require(script.Parent.UITheme)
local Viewport = require(script.Parent.Viewport)

local Webtoon = UITheme.Webtoon
local WColors = Webtoon.Colors
local WFaces = Webtoon.Faces
local WSizes = Webtoon.Sizes
local WText = Webtoon.TextSize
local WMotion = Webtoon.Motion

local WebtoonPanel = {}

-- Mirrors CombatVFXConfig.REDUCE_MOTION_ATTRIBUTE without coupling UI primitives to combat config.
WebtoonPanel.REDUCE_MOTION_ATTRIBUTE = "ReduceMotion"
-- Matches PhoneSheet.TOPBAR_BUTTONS so webtoon headers never collide with Roblox's top-left controls.
WebtoonPanel.TOPBAR_BUTTONS = 168

-- Frozen PR 1 interface contract ------------------------------------------------------------------------

-- PanelRouter route names preserved across the Tower crossover remake (no direct PanelRouter edits).
WebtoonPanel.Routes = table.freeze({
	Battle = "Battle",
	Tower = "Tower",
	Storyline = "Storyline",
	SummoningHall = "SummoningHall",
	Heroes = "Heroes",
	ArenaStages = "Story",
})

-- Stable launch identifiers shared across parallel PRs 2–7.
-- First-wave crossover recruits draw from seven inspirations (stance adapter, breach scout,
-- power-field disruptor, chronicle reader, velocity awakener, reborn spellblade, and exactly two
-- contrasting ring fighters); final names, art, kits, and story appearances are owned by PRs 3, 4, and 7.
WebtoonPanel.LaunchIds = table.freeze({
	CampaignKey = "towerCampaign",
	CampaignChapter = "tower_ch1",
	CampaignStagePrefix = "tower_ch1_",
	Archetypes = table.freeze({
		StanceAdapter = "tower_stance_adapter",
		BreachScout = "tower_breach_scout",
		FieldDisruptor = "tower_field_disruptor",
		RingFighterA = "tower_ring_fighter_a",
		RingFighterB = "tower_ring_fighter_b",
		ChronicleReader = "tower_chronicle_reader",
		VelocityAwakener = "tower_velocity_awakener",
		RebornSpellblade = "tower_reborn_spellblade",
	}),
	HubAudioRoute = "Tower",
	HubBgmCue = "tower_hub_bgm",
	PanelOpenCue = "webtoon_panel_open",
})

WebtoonPanel.Contract = table.freeze({
	Routes = WebtoonPanel.Routes,
	LaunchIds = WebtoonPanel.LaunchIds,
	ReduceMotionAttribute = WebtoonPanel.REDUCE_MOTION_ATTRIBUTE,
})

-- Types -------------------------------------------------------------------------------------------------

export type Surface = "paper" | "dark" | "caption" | "impact" | "system" -- mirrors UITheme.webtoonTextOn

export type SafeOffsets = {
	left: number,
	top: number,
	right: number,
	bottom: number,
}

export type SafeAreaOptions = {
	fullBleed: boolean?, -- true when mounted inside a ScreenInsets.None ScreenGui
	avoidTopbar: boolean?, -- reserve space below Roblox's topbar controls
	margin: number?, -- extra gutter around the safe area (default adaptive gutter)
	adaptive: boolean?, -- subscribe to Viewport.onChanged (default true)
}

export type GutterOptions = {
	direction: Enum.FillDirection?,
	horizontalAlignment: Enum.HorizontalAlignment?,
	verticalAlignment: Enum.VerticalAlignment?,
	sortOrder: Enum.SortOrder?,
	wraps: boolean?,
	padding: number?, -- optional UIPadding on parent; omit to skip UIPadding
	adaptive: boolean?, -- update gutter spacing on viewport changes (default true)
}

export type DividerOptions = {
	name: string?,
	vertical: boolean?, -- default false (horizontal gutter rule)
	thickness: number?, -- default 2
	color: Color3?, -- default Border
	layoutOrder: number?,
	zIndex: number?,
}

export type DressOptions = {
	surface: Surface?, -- default "paper"
	borderThickness: number?, -- default Sizes.Border
	borderColor: Color3?, -- defaults to high-contrast ink/light border for surface
	radius: number?, -- default Sizes.CornerRadius
}

export type FrameOptions = DressOptions & {
	name: string?,
	size: UDim2?,
	position: UDim2?,
	anchorPoint: Vector2?,
	layoutOrder: number?,
	zIndex: number?,
	padding: number?, -- nil = no UIPadding; >= 0 adds UIPadding
	adaptivePadding: boolean?, -- when true, keeps UIPadding synced to desktop/phone padding
	automaticSize: Enum.AutomaticSize?,
	clipsDescendants: boolean?,
	active: boolean?,
}

export type ButtonOptions = {
	surface: Surface?, -- default "impact"
	text: string?,
	textSize: number?, -- clamped to >= UITheme.TextSize.Min
	borderThickness: number?,
	radius: number?,
	minTouch: boolean?, -- enforce Viewport.TOUCH_MIN height on phone (default true)
}

export type CaptionOptions = {
	name: string?,
	text: string,
	tag: string?, -- optional uppercase eyebrow tag (e.g., "FLOOR 01", "LOCKDOWN")
	accentColor: Color3?, -- left stripe & tag accent (default CaptionAccent)
	surface: Surface?, -- default "caption"
	size: UDim2?,
	position: UDim2?,
	anchorPoint: Vector2?,
	layoutOrder: number?,
	zIndex: number?,
	textSize: number?,
}

export type CaptionBox = {
	root: Frame,
	accent: Frame,
	tag: TextLabel?,
	text: TextLabel,
}

export type DialogueOptions = {
	name: string?,
	speaker: string?,
	tag: string?, -- optional speaker role / district tag
	body: string?,
	hint: string?, -- optional continue prompt (e.g., "Tap to continue")
	surface: Surface?, -- "paper" (default crisp comic bubble) or "dark"
	accentColor: Color3?, -- nameplate accent bar (default Impact)
	portraitWidth: number?, -- > 0 reserves a framed portrait slot on the left
	size: UDim2?,
	position: UDim2?,
	anchorPoint: Vector2?,
	layoutOrder: number?,
	zIndex: number?,
}

export type DialoguePanel = {
	root: Frame,
	nameplate: Frame,
	speakerLabel: TextLabel,
	tagLabel: TextLabel,
	portraitSlot: Frame?,
	bodyLabel: TextLabel,
	hintLabel: TextLabel?,
	setLine: (speaker: string?, body: string, tag: string?) -> (),
}

export type RevealOptions = {
	duration: number?, -- default Motion.FadeDuration
	slideOffset: number?, -- vertical pixel nudge on normal motion (default Motion.SlideDistance)
	finalPosition: UDim2?, -- defaults to target.Position
}

-- Helpers -----------------------------------------------------------------------------------------------

local function surfaceBackground(surface: Surface): Color3
	if surface == "dark" then
		return WColors.PanelDark
	elseif surface == "caption" then
		return WColors.CaptionBg
	elseif surface == "impact" then
		return WColors.Impact
	elseif surface == "system" then
		return WColors.SystemCyanDeep
	end
	return WColors.PanelPaper
end

local function surfaceBorder(surface: Surface): Color3
	if surface == "dark" or surface == "caption" then
		return WColors.BorderLight
	end
	return WColors.Border
end

local function ensureCorner(target: Instance, radius: number): UICorner
	local existing = target:FindFirstChildOfClass("UICorner")
	if existing then
		existing.CornerRadius = UDim.new(0, radius)
		return existing
	end
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = target
	return corner
end

local function ensureBorderStroke(target: Instance, color: Color3, thickness: number): UIStroke
	for _, child in target:GetChildren() do
		if child:IsA("UIStroke") and child.ApplyStrokeMode == Enum.ApplyStrokeMode.Border then
			child.Color = color
			child.Thickness = thickness
			child.Transparency = 0
			child.LineJoinMode = Enum.LineJoinMode.Round
			return child
		end
	end
	local stroke = Instance.new("UIStroke")
	stroke.Name = "WebtoonBorder"
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.Transparency = 0
	stroke.LineJoinMode = Enum.LineJoinMode.Round
	stroke.Parent = target
	return stroke
end

local function ensurePadding(target: Instance, left: number, top: number, right: number, bottom: number): UIPadding
	local existing = target:FindFirstChildOfClass("UIPadding")
	local pad = existing or Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, left)
	pad.PaddingTop = UDim.new(0, top)
	pad.PaddingRight = UDim.new(0, right)
	pad.PaddingBottom = UDim.new(0, bottom)
	if not existing then
		pad.Parent = target
	end
	return pad
end

local function clampTextSize(size: number?, fallback: number): number
	return math.max(size or fallback, UITheme.TextSize.Min)
end

-- Metrics & Safe Area -----------------------------------------------------------------------------------

function WebtoonPanel.gutterWidth(isPhone: boolean?): number
	local phone = if isPhone ~= nil then isPhone else Viewport.isPhone()
	return if phone then WSizes.GutterPhone else WSizes.GutterDesktop
end

function WebtoonPanel.paddingSize(isPhone: boolean?): number
	local phone = if isPhone ~= nil then isPhone else Viewport.isPhone()
	return if phone then WSizes.PaddingPhone else WSizes.PaddingDesktop
end

-- Computes safe-area pixel offsets respecting device insets, topbar controls, and adaptive gutters.
function WebtoonPanel.safePadding(options: SafeAreaOptions?): SafeOffsets
	local opts: SafeAreaOptions = options or {}
	local margin = if opts.margin ~= nil then opts.margin else WebtoonPanel.gutterWidth()
	local left, top, right, bottom = margin, margin, margin, margin

	if opts.fullBleed then
		local insets = Viewport.insets()
		left += insets.left
		top += insets.top
		right += insets.right
		bottom += insets.bottom
	end

	if opts.avoidTopbar then
		local topbar = Viewport.topbar()
		if topbar.Height > 0 then
			top = math.max(top, math.ceil(topbar.Height) + Viewport.GAP_MIN)
		end
	end

	return {
		left = left,
		top = top,
		right = right,
		bottom = bottom,
	}
end

-- Applies safe-area UIPadding to `target` and keeps it current when the viewport or insets change.
function WebtoonPanel.applySafeArea(target: GuiObject, options: SafeAreaOptions?): () -> ()
	local opts: SafeAreaOptions = options or {}
	local function refresh()
		local offsets = WebtoonPanel.safePadding(opts)
		ensurePadding(target, offsets.left, offsets.top, offsets.right, offsets.bottom)
	end
	if opts.adaptive ~= false then
		Viewport.onChanged(refresh)
	end
	refresh()
	return refresh
end

-- Reduced Motion ----------------------------------------------------------------------------------------

-- Matches CombatVFX / TowerUI / SummonReveal: LocalPlayer "ReduceMotion" attribute or Roblox's setting.
function WebtoonPanel.isReducedMotion(): boolean
	local player = Players.LocalPlayer
	if player and player:GetAttribute(WebtoonPanel.REDUCE_MOTION_ATTRIBUTE) == true then
		return true
	end
	local ok, enabled = pcall(function(): boolean
		return GuiService.ReducedMotionEnabled
	end)
	return ok and enabled == true
end

function WebtoonPanel.motionDuration(normalSeconds: number, reducedSeconds: number?): number
	if WebtoonPanel.isReducedMotion() then
		return math.max(0, reducedSeconds or 0)
	end
	return math.max(0, normalSeconds)
end

function WebtoonPanel.tweenInfo(
	normalSeconds: number?,
	style: Enum.EasingStyle?,
	direction: Enum.EasingDirection?
): TweenInfo
	local duration = WebtoonPanel.motionDuration(normalSeconds or WMotion.FadeDuration, WMotion.ReducedFadeDuration)
	return TweenInfo.new(duration, style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.Out)
end

-- Reveals a panel with a crisp short nudge under normal motion, or snaps immediately under ReduceMotion.
function WebtoonPanel.reveal(target: GuiObject, options: RevealOptions?)
	local opts: RevealOptions = options or {}
	local finalPos = opts.finalPosition or target.Position
	if WebtoonPanel.isReducedMotion() then
		target.Position = finalPos
		target.Visible = true
		return
	end
	local offset = opts.slideOffset or WMotion.SlideDistance
	target.Position = UDim2.new(finalPos.X.Scale, finalPos.X.Offset, finalPos.Y.Scale, finalPos.Y.Offset + offset)
	target.Visible = true
	local info = TweenInfo.new(opts.duration or WMotion.SlideDuration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(target, info, { Position = finalPos }):Play()
end

-- Gutters & Dividers ------------------------------------------------------------------------------------

function WebtoonPanel.gutterLayout(parent: Instance, options: GutterOptions?): UIListLayout
	local opts: GutterOptions = options or {}
	local list = Instance.new("UIListLayout")
	list.Name = "WebtoonGutter"
	list.FillDirection = opts.direction or Enum.FillDirection.Vertical
	list.HorizontalAlignment = opts.horizontalAlignment or Enum.HorizontalAlignment.Left
	list.VerticalAlignment = opts.verticalAlignment or Enum.VerticalAlignment.Top
	list.SortOrder = opts.sortOrder or Enum.SortOrder.LayoutOrder
	list.Wraps = opts.wraps == true
	list.Parent = parent

	if opts.padding ~= nil then
		ensurePadding(parent, opts.padding, opts.padding, opts.padding, opts.padding)
	end

	local function refresh()
		list.Padding = UDim.new(0, WebtoonPanel.gutterWidth())
	end
	if opts.adaptive ~= false then
		Viewport.onChanged(refresh)
	end
	refresh()
	return list
end

function WebtoonPanel.gutterDivider(parent: Instance, options: DividerOptions?): Frame
	local opts: DividerOptions = options or {}
	local thickness = opts.thickness or 2
	local vertical = opts.vertical == true
	local rule = Instance.new("Frame")
	rule.Name = opts.name or "WebtoonDivider"
	rule.Size = if vertical then UDim2.new(0, thickness, 1, 0) else UDim2.new(1, 0, 0, thickness)
	rule.BackgroundColor3 = opts.color or WColors.Border
	rule.BorderSizePixel = 0
	rule.LayoutOrder = opts.layoutOrder or 0
	rule.ZIndex = opts.zIndex or 1
	rule.Parent = parent
	return rule
end

-- Panels & Buttons --------------------------------------------------------------------------------------

-- Opt-in styling for an existing GuiObject: crisp ink border, sharp webtoon corners, high-contrast face.
function WebtoonPanel.dress(target: GuiObject, options: DressOptions?): UIStroke
	local opts: DressOptions = options or {}
	local surface: Surface = opts.surface or "paper"
	target.BackgroundColor3 = surfaceBackground(surface)
	target.BackgroundTransparency = 0
	target.BorderSizePixel = 0
	target:SetAttribute("WebtoonPanel", true)
	ensureCorner(target, if opts.radius ~= nil then opts.radius else WSizes.CornerRadius)
	return ensureBorderStroke(target, opts.borderColor or surfaceBorder(surface), opts.borderThickness or WSizes.Border)
end

function WebtoonPanel.frame(parent: Instance, options: FrameOptions?): Frame
	local opts: FrameOptions = options or {}
	local panel = Instance.new("Frame")
	panel.Name = opts.name or "WebtoonFrame"
	panel.Size = opts.size or UDim2.fromScale(1, 0)
	panel.Position = opts.position or UDim2.new()
	panel.AnchorPoint = opts.anchorPoint or Vector2.zero
	panel.LayoutOrder = opts.layoutOrder or 0
	panel.ZIndex = opts.zIndex or 1
	panel.ClipsDescendants = opts.clipsDescendants == true
	if opts.active ~= nil then
		panel.Active = opts.active
	end
	if opts.automaticSize then
		panel.AutomaticSize = opts.automaticSize
	end
	WebtoonPanel.dress(panel, opts)

	if opts.adaptivePadding then
		local function refreshPad()
			local pad = WebtoonPanel.paddingSize()
			ensurePadding(panel, pad, pad, pad, pad)
		end
		Viewport.onChanged(refreshPad)
		refreshPad()
	elseif opts.padding ~= nil then
		local pad = opts.padding
		ensurePadding(panel, pad, pad, pad, pad)
	end

	panel.Parent = parent
	return panel
end

-- Styles a GuiButton with high-contrast webtoon chrome and optional phone touch-target floor (44px).
function WebtoonPanel.button(target: GuiButton, options: ButtonOptions?)
	local opts: ButtonOptions = options or {}
	local surface: Surface = opts.surface or "impact"
	target.AutoButtonColor = true
	WebtoonPanel.dress(target, {
		surface = surface,
		borderThickness = opts.borderThickness or WSizes.Border,
		borderColor = if surface == "dark" then WColors.BorderLight else WColors.Border,
		radius = if opts.radius ~= nil then opts.radius else WSizes.CornerRadius,
	})

	if target:IsA("TextButton") then
		if opts.text ~= nil then
			target.Text = opts.text
		end
		target.FontFace = WFaces.Action
		target.TextSize = clampTextSize(opts.textSize, WText.Button)
		target.TextColor3 = UITheme.webtoonTextOn(surface)
	end

	if opts.minTouch ~= false then
		local desktopHeight = target.Size.Y.Offset
		local function enforceTouch()
			if Viewport.isPhone() and target.Size.Y.Scale == 0 and target.Size.Y.Offset < Viewport.TOUCH_MIN then
				target.Size = UDim2.new(target.Size.X.Scale, target.Size.X.Offset, 0, Viewport.TOUCH_MIN)
			elseif not Viewport.isPhone() and desktopHeight > 0 and target.Size.Y.Scale == 0 then
				target.Size = UDim2.new(target.Size.X.Scale, target.Size.X.Offset, 0, desktopHeight)
			end
		end
		Viewport.onChanged(enforceTouch)
		enforceTouch()
	end
end

-- A short accent across the button on activation. Reuse the accent and tween on every press.
function WebtoonPanel.bindPress(target: GuiButton, color: Color3?)
	if target:FindFirstChild("WebtoonPress") then
		return
	end
	local accent = Instance.new("Frame")
	accent.Name = "WebtoonPress"
	accent.Position = UDim2.fromOffset(6, 3)
	accent.Size = UDim2.new(1, -12, 0, 2)
	accent.BackgroundColor3 = color or WColors.SystemCyan
	accent.BackgroundTransparency = 1
	accent.BorderSizePixel = 0
	accent.Active = false
	accent.Selectable = false
	accent.ZIndex = target.ZIndex + 1
	accent.Parent = target
	local fade = TweenService:Create(accent, TweenInfo.new(0.18, Enum.EasingStyle.Quad), { BackgroundTransparency = 1 })
	target.Activated:Connect(function()
		fade:Cancel()
		if WebtoonPanel.isReducedMotion() then
			accent.BackgroundTransparency = 1
			return
		end
		accent.BackgroundTransparency = 0.12
		fade:Play()
	end)
	target.Destroying:Connect(function()
		fade:Destroy()
	end)
end

-- A sibling under the face keeps the ink offset out of its input area.
function WebtoonPanel.shadow(target: GuiObject, faceScale: UIScale?)
	local ink = Instance.new("Frame")
	ink.Name = target.Name .. "Shadow"
	ink.BackgroundColor3 = WColors.Shadow
	ink.BorderSizePixel = 0
	ink.Active = false
	local corner = target:FindFirstChildOfClass("UICorner")
	if corner then
		corner:Clone().Parent = ink
	end
	local inkScale: UIScale? = nil
	if faceScale then
		local scale = Instance.new("UIScale")
		scale.Parent = ink
		inkScale = scale
	end
	local function refresh()
		local factor = if faceScale then faceScale.Scale else 1
		ink.AnchorPoint = target.AnchorPoint
		ink.Position = target.Position + UDim2.fromOffset(4 * factor, 4 * factor)
		ink.Size = target.Size
		ink.ZIndex = target.ZIndex - 1
		ink.Visible = target.Visible
		if inkScale then
			inkScale.Scale = factor
		end
		ink.Parent = target.Parent
	end
	for _, property in { "AnchorPoint", "Position", "Size", "ZIndex", "Visible", "Parent" } do
		target:GetPropertyChangedSignal(property):Connect(refresh)
	end
	if faceScale then
		faceScale:GetPropertyChangedSignal("Scale"):Connect(refresh)
	end
	target.Destroying:Connect(function()
		ink:Destroy()
	end)
	refresh()
end

local function watchReducedMotion(refresh: () -> ()): () -> ()
	local player = Players.LocalPlayer
	local attribute = if player
		then player:GetAttributeChangedSignal(WebtoonPanel.REDUCE_MOTION_ATTRIBUTE):Connect(refresh)
		else nil
	local ok, setting = pcall(function()
		return GuiService:GetPropertyChangedSignal("ReducedMotionEnabled"):Connect(refresh)
	end)
	return function()
		if attribute then
			attribute:Disconnect()
		end
		if ok then
			setting:Disconnect()
		end
	end
end

-- The overlay stays inside the face; only the gradient moves. All work runs from input or settings events.
function WebtoonPanel.bindInteractiveJuice(target: GuiObject)
	if target:FindFirstChild("WebtoonJuice") then
		return
	end
	local juiceScaleTime = TweenInfo.new(0.10, Enum.EasingStyle.Quad)
	local juiceSheenTime = TweenInfo.new(0.42, Enum.EasingStyle.Quad)
	local scale = Instance.new("UIScale")
	scale.Name = "WebtoonJuice"
	scale.Parent = target
	local feedback = Instance.new("UIStroke")
	feedback.Name = "WebtoonFocusRim"
	feedback.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	feedback.Color = WColors.SystemCyan
	feedback.Thickness = 2
	feedback.Enabled = false
	feedback.Parent = target

	local sheen = Instance.new("Frame")
	sheen.Name = "WebtoonSheen"
	sheen.Size = UDim2.fromScale(1, 1)
	sheen.BackgroundColor3 = Color3.new(1, 1, 1)
	sheen.BorderSizePixel = 0
	sheen.ClipsDescendants = true
	sheen.ZIndex = target.ZIndex + 8
	sheen.Visible = false
	local faceCorner = target:FindFirstChildOfClass("UICorner")
	if faceCorner then
		ensureCorner(sheen, faceCorner.CornerRadius.Offset).CornerRadius = faceCorner.CornerRadius
	end
	sheen.Parent = target
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 23
	gradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.43, 1),
		NumberSequenceKeypoint.new(0.52, 0.83),
		NumberSequenceKeypoint.new(0.61, 1),
		NumberSequenceKeypoint.new(1, 1),
	})
	gradient.Parent = sheen
	local sweep = TweenService:Create(gradient, juiceSheenTime, { Offset = Vector2.new(1, 0) })
	local movingScale: Tween? = nil
	local scaleGoal = 1
	local hovered, pressed, focused = false, false, false
	local player = Players.LocalPlayer

	local function cancelScale()
		if movingScale then
			movingScale:Cancel()
			movingScale:Destroy()
			movingScale = nil
		end
	end
	local function refreshScale()
		feedback.Enabled = hovered or pressed or focused
		feedback.Transparency = if pressed then 0.1 else 0.42
		local animate = not WebtoonPanel.isReducedMotion()
			and (not player or player:GetAttribute("AbilityEffects") ~= false)
		local goal = if not animate then 1 elseif pressed then 0.96 elseif hovered or focused then 1.03 else 1
		if not animate then
			cancelScale()
			scale.Scale = 1
		elseif goal ~= scaleGoal then
			cancelScale()
			local animation = TweenService:Create(scale, juiceScaleTime, { Scale = goal })
			movingScale = animation
			animation:Play()
		end
		scaleGoal = goal
	end
	local function canSweep(): boolean
		return not WebtoonPanel.isReducedMotion() and (not player or player:GetAttribute("FlashingLights") ~= false)
	end
	local function stopSweep()
		sweep:Cancel()
		sheen.Visible = false
	end
	local function playSweep()
		stopSweep()
		if canSweep() then
			gradient.Offset = Vector2.new(-1, 0)
			sheen.Visible = true
			sweep:Play()
		end
	end
	local completed = sweep.Completed:Connect(function(state)
		if state == Enum.PlaybackState.Completed then
			sheen.Visible = false
		end
	end)
	local function refreshSettings()
		refreshScale()
		if not canSweep() then
			stopSweep()
		end
	end
	local disconnectMotion = watchReducedMotion(refreshSettings)
	local abilityChanged = if player
		then player:GetAttributeChangedSignal("AbilityEffects"):Connect(refreshSettings)
		else nil
	local flashingChanged = if player
		then player:GetAttributeChangedSignal("FlashingLights"):Connect(refreshSettings)
		else nil

	target.MouseEnter:Connect(function()
		hovered = true
		refreshScale()
		playSweep()
	end)
	target.MouseLeave:Connect(function()
		hovered, pressed = false, false
		refreshScale()
		stopSweep()
	end)
	if target:IsA("GuiButton") then
		target.SelectionGained:Connect(function()
			focused = true
			refreshScale()
			playSweep()
		end)
		target.SelectionLost:Connect(function()
			focused, pressed = false, false
			refreshScale()
		end)
		local function press()
			if target.Active then
				pressed = true
				refreshScale()
			end
		end
		local function release()
			pressed = false
			refreshScale()
		end
		target.MouseButton1Down:Connect(press)
		target.MouseButton1Up:Connect(release)
		target.Activated:Connect(function()
			release()
			if target.Active then
				playSweep()
			end
		end)
		target.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.Touch then
				press()
			end
		end)
		target.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.Touch then
				release()
			end
		end)
	end
	target.Destroying:Connect(function()
		disconnectMotion()
		if abilityChanged then
			abilityChanged:Disconnect()
		end
		if flashingChanged then
			flashingChanged:Disconnect()
		end
		completed:Disconnect()
		cancelScale()
		sweep:Cancel()
		sweep:Destroy()
	end)
end

WebtoonPanel.PopCloseTime = 0.12

-- Animate the panel's existing fit scale so the same surface works in a phone sheet.
function WebtoonPanel.bindPop(panel: GuiObject, scale: UIScale, fitScale: () -> number): (boolean, (() -> ())?) -> ()
	local opening = TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	local closing = TweenInfo.new(WebtoonPanel.PopCloseTime, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	local running: Tween? = nil
	local settle: (() -> ())? = nil
	local function cancel()
		local previous = running
		running = nil
		if previous then
			previous:Destroy()
		end
	end
	local disconnect = watchReducedMotion(function()
		if WebtoonPanel.isReducedMotion() and settle then
			settle()
		end
	end)
	panel.Destroying:Connect(function()
		cancel()
		disconnect()
	end)
	return function(open, hide)
		local start = if open and not running then fitScale() * 0.94 else scale.Scale
		cancel()
		panel.Interactable = open
		local function finish()
			settle = nil
			cancel()
			if not open and hide then
				hide()
			end
			scale.Scale = fitScale()
		end
		settle = finish
		if WebtoonPanel.isReducedMotion() then
			finish()
			return
		end
		scale.Scale = start
		local animation = TweenService:Create(scale, if open then opening else closing, {
			Scale = fitScale() * (if open then 1 else 0.94),
		})
		running = animation
		animation.Completed:Once(function(state)
			if running == animation and state == Enum.PlaybackState.Completed then
				finish()
			end
		end)
		animation:Play()
	end
end

-- The primary nav springs its icon, preserving the button's hit area and position.
function WebtoonPanel.bindNavFeedback(
	button: GuiButton,
	visual: GuiObject,
	accent: Color3,
	neutral: Color3
): (boolean) -> ()
	local rim = ensureBorderStroke(button, neutral, 1.5)
	local scale = Instance.new("UIScale")
	scale.Parent = visual
	local hovered, focused, selected = false, false, false
	local pressed: InputObject? = nil
	local running: Tween? = nil
	local function refresh()
		local down = pressed ~= nil
		local bright = down or hovered or focused or selected
		rim.Color = if bright then accent else neutral
		rim.Thickness = if down or selected then 3 elseif bright then 2.5 else 1.5
		rim.Transparency = if down then 0.32 else 0
		if running then
			running:Destroy()
			running = nil
		end
		if WebtoonPanel.isReducedMotion() then
			scale.Scale = 1
			return
		end
		local size = if down then 0.96 elseif hovered or focused then 1.05 else 1
		if scale.Scale ~= size then
			local info = if down
				then TweenInfo.new(0.07, Enum.EasingStyle.Quad)
				else TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
			local animation = TweenService:Create(scale, info, { Scale = size })
			running = animation
			animation:Play()
		end
	end
	button.MouseEnter:Connect(function()
		if UserInputService.PreferredInput == Enum.PreferredInput.KeyboardAndMouse then
			hovered = true
			refresh()
		end
	end)
	button.MouseLeave:Connect(function()
		hovered = false
		refresh()
	end)
	button.SelectionGained:Connect(function()
		focused = true
		refresh()
	end)
	button.SelectionLost:Connect(function()
		focused = false
		refresh()
	end)
	button.InputBegan:Connect(function(input)
		if
			input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
		then
			pressed = input
			refresh()
		end
	end)
	local gamepadPress = UserInputService.InputBegan:Connect(function(input)
		if focused and input.KeyCode == Enum.KeyCode.ButtonA then
			pressed = input
			refresh()
		end
	end)
	local release = UserInputService.InputEnded:Connect(function(input)
		if pressed == input then
			pressed = nil
			refresh()
		end
	end)
	local disconnect = watchReducedMotion(refresh)
	button.Destroying:Connect(function()
		gamepadPress:Disconnect()
		release:Disconnect()
		disconnect()
		if running then
			running:Destroy()
		end
	end)
	return function(active)
		if selected ~= active then
			selected = active
			refresh()
		end
	end
end

-- Each ready control owns one breathing accent. Visibility follows the full GUI ancestry.
function WebtoonPanel.bindReadyPulse(target: GuiObject, color: Color3): (boolean) -> ()
	local accent = Instance.new("Frame")
	accent.Name = "ReadyAccent"
	accent.Position = UDim2.new(0.18, 0, 0, 3)
	accent.Size = UDim2.new(0.64, 0, 0, 2)
	accent.BackgroundColor3 = color
	accent.BorderSizePixel = 0
	accent.ZIndex = target.ZIndex + 1
	accent.Visible = false
	accent.Parent = target
	local pulse = TweenService:Create(
		accent,
		TweenInfo.new(1.15, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ BackgroundTransparency = 0.68 }
	)
	local ready, playing = false, false
	local visibility: { RBXScriptConnection } = {}
	local function refresh()
		local node: Instance? = target
		local shown = ready and target:IsDescendantOf(game)
		while shown and node do
			if node:IsA("GuiObject") then
				shown = node.Visible
			elseif node:IsA("LayerCollector") then
				shown = node.Enabled
			end
			node = node.Parent
		end
		accent.Visible = shown
		local animate = shown and not WebtoonPanel.isReducedMotion()
		if playing ~= animate then
			playing = animate
			if animate then
				pulse:Play()
			else
				pulse:Cancel()
				accent.BackgroundTransparency = 0.18
			end
		end
	end
	accent.BackgroundTransparency = 0.18
	local function clearVisibility()
		for _, connection in visibility do
			connection:Disconnect()
		end
		table.clear(visibility)
	end
	local function watchVisibility()
		clearVisibility()
		local node: Instance? = target
		while node do
			if node:IsA("GuiObject") then
				table.insert(visibility, node:GetPropertyChangedSignal("Visible"):Connect(refresh))
			elseif node:IsA("LayerCollector") then
				table.insert(visibility, node:GetPropertyChangedSignal("Enabled"):Connect(refresh))
			end
			node = node.Parent
		end
		refresh()
	end
	local ancestry = target.AncestryChanged:Connect(watchVisibility)
	local disconnect = watchReducedMotion(refresh)
	target.Destroying:Connect(function()
		ancestry:Disconnect()
		disconnect()
		clearVisibility()
		pulse:Destroy()
	end)
	watchVisibility()
	return function(active)
		ready = active
		refresh()
	end
end

-- A single peripheral impact. Keep the centre clear for the result and the still frame legible.
function WebtoonPanel.comicImpact(parent: Instance, accent: Color3, zIndex: number)
	local previous = parent:FindFirstChild("ComicImpact")
	if previous then
		previous:Destroy()
	end
	local impact = Instance.new("CanvasGroup")
	impact.Name = "ComicImpact"
	impact.BackgroundTransparency = 1
	impact.Interactable = false
	impact.Size = UDim2.fromScale(1, 1)
	impact.ZIndex = zIndex
	impact.Parent = parent

	local still = WebtoonPanel.isReducedMotion()
	local border = Instance.new("Frame")
	border.Position = UDim2.fromScale(0.025, 0.045)
	border.Size = UDim2.fromScale(0.95, 0.91)
	border.BackgroundTransparency = 1
	border.Parent = impact
	ensureBorderStroke(border, accent, if still then 2 else 5).Transparency = if still then 0.45 else 0.12
	if still then
		task.delay(0.55, function()
			impact:Destroy()
		end)
		return
	end

	for _, side in { -1, 1 } do
		for index = 1, 4 do
			local cut = Instance.new("Frame")
			cut.AnchorPoint = Vector2.new(0.5, 0.5)
			cut.Position = UDim2.fromScale(0.5 + side * (0.36 + index % 2 * 0.035), 0.12 + index * 0.15)
			cut.Size = UDim2.new(0.075 + index % 2 * 0.035, 0, 0, if index % 2 == 0 then 3 else 5)
			cut.Rotation = side * (24 - index * 10)
			cut.BackgroundColor3 = accent
			cut.BackgroundTransparency = 0.14
			cut.BorderSizePixel = 0
			cut.Parent = impact
		end
	end
	local fade = TweenService:Create(impact, TweenInfo.new(0.22, Enum.EasingStyle.Quad), { GroupTransparency = 1 })
	impact.Destroying:Connect(function()
		fade:Destroy()
	end)
	fade.Completed:Once(function(state)
		if state == Enum.PlaybackState.Completed then
			impact:Destroy()
		end
	end)
	fade:Play()
end

-- Captions ----------------------------------------------------------------------------------------------

-- High-contrast rectangular manhwa caption / narration box with a left accent stripe and optional tag.
function WebtoonPanel.caption(parent: Instance, options: CaptionOptions): CaptionBox
	local surface: Surface = options.surface or "caption"
	local accentColor = options.accentColor or WColors.CaptionAccent
	local z = options.zIndex or 2

	local root = WebtoonPanel.frame(parent, {
		name = options.name or "WebtoonCaption",
		surface = surface,
		borderThickness = WSizes.Border,
		borderColor = if surface == "paper" then WColors.Border else WColors.BorderLight,
		radius = WSizes.CaptionRadius,
		size = options.size or UDim2.new(1, 0, 0, 0),
		position = options.position,
		anchorPoint = options.anchorPoint,
		layoutOrder = options.layoutOrder,
		zIndex = z,
		automaticSize = if options.size then Enum.AutomaticSize.None else Enum.AutomaticSize.Y,
	})

	local accent = Instance.new("Frame")
	accent.Name = "AccentBar"
	accent.Size = UDim2.new(0, 4, 1, 0)
	accent.Position = UDim2.new()
	accent.BackgroundColor3 = accentColor
	accent.BorderSizePixel = 0
	accent.ZIndex = z + 1
	accent.Parent = root

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.Size = UDim2.new(1, -12, 0, 0)
	content.Position = UDim2.fromOffset(10, 0)
	content.BackgroundTransparency = 1
	content.AutomaticSize = Enum.AutomaticSize.Y
	content.ZIndex = z + 1
	content.Parent = root
	ensurePadding(content, 4, 8, 8, 8)

	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Vertical
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 3)
	list.Parent = content

	local tagLabel: TextLabel? = nil
	if options.tag and options.tag ~= "" then
		local tag = Instance.new("TextLabel")
		tag.Name = "Tag"
		tag.Size = UDim2.new(1, 0, 0, 0)
		tag.AutomaticSize = Enum.AutomaticSize.Y
		tag.BackgroundTransparency = 1
		tag.FontFace = WFaces.Caption
		tag.TextSize = clampTextSize(nil, WText.Tag)
		tag.TextColor3 = accentColor
		tag.TextXAlignment = Enum.TextXAlignment.Left
		tag.TextWrapped = true
		tag.Text = options.tag
		tag.LayoutOrder = 1
		tag.ZIndex = z + 1
		tag.Parent = content
		tagLabel = tag
	end

	local body = Instance.new("TextLabel")
	body.Name = "Body"
	body.Size = UDim2.new(1, 0, 0, 0)
	body.AutomaticSize = Enum.AutomaticSize.Y
	body.BackgroundTransparency = 1
	body.FontFace = WFaces.Dialogue
	body.TextSize = clampTextSize(options.textSize, WText.Caption)
	body.TextColor3 = UITheme.webtoonTextOn(surface)
	body.TextXAlignment = Enum.TextXAlignment.Left
	body.TextWrapped = true
	body.Text = options.text
	body.LayoutOrder = 2
	body.ZIndex = z + 1
	body.Parent = content

	return {
		root = root,
		accent = accent,
		tag = tagLabel,
		text = body,
	}
end

-- Dialogue Panels ---------------------------------------------------------------------------------------

-- High-contrast webtoon dialogue panel: heavy ink border, speaker nameplate, optional portrait slot,
-- wrapped dialogue text, and optional tap-to-continue hint.
function WebtoonPanel.dialogue(parent: Instance, options: DialogueOptions?): DialoguePanel
	local opts: DialogueOptions = options or {}
	local surface: Surface = opts.surface or "paper"
	local accentColor = opts.accentColor or WColors.Impact
	local portraitWidth = opts.portraitWidth or 0
	local z = opts.zIndex or 3

	local root = WebtoonPanel.frame(parent, {
		name = opts.name or "WebtoonDialogue",
		surface = surface,
		borderThickness = WSizes.BorderHeavy,
		borderColor = if surface == "paper" then WColors.DialogueBorder else WColors.BorderLight,
		radius = WSizes.CornerRadius,
		size = opts.size or UDim2.new(1, 0, 0, 168),
		position = opts.position,
		anchorPoint = opts.anchorPoint,
		layoutOrder = opts.layoutOrder,
		zIndex = z,
		active = true,
	})
	if surface == "paper" then
		root.BackgroundColor3 = WColors.DialogueBg
	end

	-- Speaker nameplate anchored to the top-left of the panel.
	local nameplate = Instance.new("Frame")
	nameplate.Name = "Nameplate"
	nameplate.Size = UDim2.new(0, 0, 0, 34)
	nameplate.Position = UDim2.fromOffset(12, -18)
	nameplate.AutomaticSize = Enum.AutomaticSize.X
	nameplate.BackgroundColor3 = WColors.SpeakerBg
	nameplate.BorderSizePixel = 0
	nameplate.ZIndex = z + 2
	nameplate.Parent = root
	ensureCorner(nameplate, WSizes.CaptionRadius)
	ensureBorderStroke(nameplate, WColors.BorderLight, 1.5)

	local plateBar = Instance.new("Frame")
	plateBar.Name = "Accent"
	plateBar.Size = UDim2.new(0, 4, 1, 0)
	plateBar.BackgroundColor3 = accentColor
	plateBar.BorderSizePixel = 0
	plateBar.ZIndex = z + 3
	plateBar.Parent = nameplate

	local plateContent = Instance.new("Frame")
	plateContent.Name = "Content"
	plateContent.Size = UDim2.new(0, 0, 1, 0)
	plateContent.Position = UDim2.fromOffset(4, 0)
	plateContent.AutomaticSize = Enum.AutomaticSize.X
	plateContent.BackgroundTransparency = 1
	plateContent.ZIndex = z + 3
	plateContent.Parent = nameplate
	ensurePadding(plateContent, 10, 0, 12, 0)

	local plateLayout = Instance.new("UIListLayout")
	plateLayout.FillDirection = Enum.FillDirection.Horizontal
	plateLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	plateLayout.SortOrder = Enum.SortOrder.LayoutOrder
	plateLayout.Padding = UDim.new(0, 8)
	plateLayout.Parent = plateContent

	local speakerLabel = Instance.new("TextLabel")
	speakerLabel.Name = "Speaker"
	speakerLabel.Size = UDim2.new(0, 0, 1, 0)
	speakerLabel.AutomaticSize = Enum.AutomaticSize.X
	speakerLabel.BackgroundTransparency = 1
	speakerLabel.FontFace = WFaces.Heading
	speakerLabel.TextSize = WText.Speaker
	speakerLabel.TextColor3 = WColors.TextLight
	speakerLabel.TextXAlignment = Enum.TextXAlignment.Left
	speakerLabel.Text = opts.speaker or ""
	speakerLabel.LayoutOrder = 1
	speakerLabel.ZIndex = z + 3
	speakerLabel.Parent = plateContent

	local tagLabel = Instance.new("TextLabel")
	tagLabel.Name = "Tag"
	tagLabel.Size = UDim2.new(0, 0, 1, 0)
	tagLabel.AutomaticSize = Enum.AutomaticSize.X
	tagLabel.BackgroundTransparency = 1
	tagLabel.FontFace = WFaces.Caption
	tagLabel.TextSize = WText.Tag
	tagLabel.TextColor3 = WColors.CaptionAccent
	tagLabel.TextXAlignment = Enum.TextXAlignment.Left
	tagLabel.Text = opts.tag or ""
	tagLabel.Visible = opts.tag ~= nil and opts.tag ~= ""
	tagLabel.LayoutOrder = 2
	tagLabel.ZIndex = z + 3
	tagLabel.Parent = plateContent

	nameplate.Visible = opts.speaker ~= nil and opts.speaker ~= ""

	-- Optional framed portrait slot on the left.
	local portraitSlot: Frame? = nil
	local textLeft = 14
	if portraitWidth > 0 then
		local slot = Instance.new("Frame")
		slot.Name = "PortraitSlot"
		slot.Size = UDim2.new(0, portraitWidth, 1, -28)
		slot.Position = UDim2.fromOffset(12, 20)
		slot.BackgroundColor3 = WColors.PanelDarkElevated
		slot.BorderSizePixel = 0
		slot.ClipsDescendants = true
		slot.ZIndex = z + 1
		slot.Parent = root
		ensureCorner(slot, WSizes.CornerRadius)
		ensureBorderStroke(slot, WColors.Border, WSizes.Border)
		portraitSlot = slot
		textLeft = portraitWidth + 24
	end

	local hintReserve = if opts.hint and opts.hint ~= "" then 30 else 12
	local bodyLabel = Instance.new("TextLabel")
	bodyLabel.Name = "Body"
	bodyLabel.Size = UDim2.new(1, -(textLeft + 14), 1, -(24 + hintReserve))
	bodyLabel.Position = UDim2.fromOffset(textLeft, 24)
	bodyLabel.BackgroundTransparency = 1
	bodyLabel.FontFace = WFaces.Dialogue
	bodyLabel.TextSize = WText.Dialogue
	bodyLabel.TextColor3 = UITheme.webtoonTextOn(surface)
	bodyLabel.TextXAlignment = Enum.TextXAlignment.Left
	bodyLabel.TextYAlignment = Enum.TextYAlignment.Top
	bodyLabel.TextWrapped = true
	bodyLabel.Text = opts.body or ""
	bodyLabel.ZIndex = z + 1
	bodyLabel.Parent = root

	local hintLabel: TextLabel? = nil
	if opts.hint and opts.hint ~= "" then
		local hint = Instance.new("TextLabel")
		hint.Name = "Hint"
		hint.AnchorPoint = Vector2.new(1, 1)
		hint.Size = UDim2.new(1, -(textLeft + 14), 0, 22)
		hint.Position = UDim2.new(1, -14, 1, -8)
		hint.BackgroundTransparency = 1
		hint.FontFace = WFaces.Caption
		hint.TextSize = WText.Caption
		hint.TextColor3 = UITheme.webtoonTextOn(surface, "soft")
		hint.TextXAlignment = Enum.TextXAlignment.Right
		hint.Text = opts.hint
		hint.ZIndex = z + 1
		hint.Parent = root
		hintLabel = hint
	end

	local function setLine(speaker: string?, body: string, tag: string?)
		local hasSpeaker = speaker ~= nil and speaker ~= ""
		speakerLabel.Text = speaker or ""
		nameplate.Visible = hasSpeaker
		local hasTag = tag ~= nil and tag ~= ""
		tagLabel.Text = tag or ""
		tagLabel.Visible = hasTag
		bodyLabel.Text = body
	end

	return {
		root = root,
		nameplate = nameplate,
		speakerLabel = speakerLabel,
		tagLabel = tagLabel,
		portraitSlot = portraitSlot,
		bodyLabel = bodyLabel,
		hintLabel = hintLabel,
		setLine = setLine,
	}
end

local Chrome = Webtoon.Chrome

export type ChunkyFrameOptions = { fill: Color3?, bevel: Color3?, radius: number?, shadow: boolean? }
export type ChunkyTone = "Gold" | "Ice" | "Crimson" | "Emerald" | "Navy"
export type ChunkyButtonOptions = {
	tone: ChunkyTone?,
	text: string?,
	textSize: number?,
	bevel: Color3?,
	minTouch: boolean?,
	press: boolean?,
}
export type ChunkyCloseOptions = { name: string?, position: UDim2?, zIndex: number? }
export type TitlePlaqueOptions = { width: number?, onClose: (() -> ())?, closeName: string? }

local function chunkyInset(parent: GuiObject, name: string): Frame
	local existing = parent:FindFirstChild(name)
	if existing and existing:IsA("Frame") then
		return existing
	end
	local inset = Instance.new("Frame")
	inset.Name = name
	inset.BorderSizePixel = 0
	inset.Active = false
	inset.Selectable = false
	inset.Parent = parent
	return inset
end

function WebtoonPanel.chunkyFrame(target: GuiObject, options: ChunkyFrameOptions?): UIStroke
	local opts: ChunkyFrameOptions = options or {}
	local bevel = opts.bevel or Chrome.IceBevel
	local radius = opts.radius or Chrome.CornerRadius
	local art = chunkyInset(target, "ChunkyInnerBevel")
	art.Size = UDim2.new(1, -6, 1, -6)
	art.Position = UDim2.fromOffset(3, 3)
	art.ZIndex = target.ZIndex
	art.BackgroundTransparency = 1
	ensureCorner(art, math.max(0, radius - 2))
	ensureBorderStroke(art, bevel, Chrome.InnerBevel)

	local highlight = chunkyInset(art, "ChunkyHighlight")
	highlight.Size = UDim2.new(1, -8, 0, 2)
	highlight.Position = UDim2.fromOffset(4, 1)
	highlight.ZIndex = art.ZIndex
	highlight.BackgroundColor3 = bevel
	highlight.BackgroundTransparency = 0.25

	target.BorderSizePixel = 0
	if opts.fill then
		target.BackgroundTransparency = 0
		target.BackgroundColor3 = opts.fill
	end
	target:SetAttribute("WebtoonPanel", true)
	ensureCorner(target, radius)
	if opts.shadow and not target:GetAttribute("ChunkyShadow") then
		target:SetAttribute("ChunkyShadow", true)
		WebtoonPanel.shadow(target, target:FindFirstChildOfClass("UIScale"))
	end
	return ensureBorderStroke(target, Chrome.InkOuter, Chrome.OuterOutline)
end

function WebtoonPanel.chunkyButton(button: TextButton, options: ChunkyButtonOptions?): UIStroke
	local opts: ChunkyButtonOptions = options or {}
	local tone = opts.tone or "Navy"
	local bevel = opts.bevel or (if tone == "Gold" then Chrome.GoldBevel else Chrome.IceBevel)
	button.BackgroundColor3 = if tone == "Gold" then Chrome.RibbonFill else Chrome[tone]
	button.AutoButtonColor = false
	button.Selectable = true
	button.FontFace = WFaces.Action
	button.TextScaled = false
	button.TextSize = clampTextSize(opts.textSize, WText.Button)
	button.TextColor3 = if tone == "Gold" then Chrome.InkOuter else WColors.TextLight
	if opts.text ~= nil then
		button.Text = opts.text
	end
	if opts.minTouch ~= false then
		local prior = button:FindFirstChild("ChunkyTouchMinimum")
		local limit = if prior and prior:IsA("UISizeConstraint") then prior else Instance.new("UISizeConstraint")
		limit.Name = "ChunkyTouchMinimum"
		limit.MinSize = Vector2.new(WSizes.TouchMin, WSizes.TouchMin)
		limit.Parent = button
		local size = button.Size
		button.Size = UDim2.new(
			size.X.Scale,
			if size.X.Scale == 0 then math.max(size.X.Offset, WSizes.TouchMin) else size.X.Offset,
			size.Y.Scale,
			if size.Y.Scale == 0 then math.max(size.Y.Offset, WSizes.TouchMin) else size.Y.Offset
		)
	end
	if opts.press ~= false then
		WebtoonPanel.bindPress(button, bevel)
	end
	return WebtoonPanel.chunkyFrame(button, { fill = button.BackgroundColor3, bevel = bevel })
end

function WebtoonPanel.chunkyCloseButton(
	parent: GuiObject,
	onActivated: (() -> ())?,
	options: ChunkyCloseOptions?
): TextButton
	local opts: ChunkyCloseOptions = options or {}
	local button = Instance.new("TextButton")
	button.Name = opts.name or "ChunkyCloseButton"
	button.Size = UDim2.fromOffset(Chrome.CloseSize, Chrome.CloseSize)
	button.AnchorPoint = Vector2.new(1, 0)
	button.Position = opts.position or UDim2.new(1, -8, 0, 8)
	button.ZIndex = opts.zIndex or parent.ZIndex + 2
	button.Parent = parent
	WebtoonPanel.chunkyButton(
		button,
		{ tone = "Crimson", text = UITheme.Glyphs.Close, bevel = Chrome.CloseRedHighlight }
	)
	button.BackgroundColor3 = Chrome.CloseRed
	if onActivated then
		button.Activated:Connect(onActivated)
	end
	return button
end

function WebtoonPanel.titlePlaque(parent: GuiObject, titleText: string, options: TitlePlaqueOptions?)
	local opts: TitlePlaqueOptions = options or {}
	local plaque = Instance.new("Frame")
	plaque.Name = "ChunkyTitlePlaque"
	plaque.Size = UDim2.new(1, -(if opts.onClose then 112 else 24), 0, Chrome.RibbonHeight)
	plaque.AnchorPoint = Vector2.new(0.5, 0.5)
	plaque.Position = UDim2.fromScale(0.5, 0)
	plaque.ZIndex = parent.ZIndex + 2
	plaque.Parent = parent
	local size = Instance.new("UISizeConstraint")
	size.MaxSize = Vector2.new(opts.width or 320, Chrome.RibbonHeight)
	size.Parent = plaque
	WebtoonPanel.chunkyFrame(plaque, { fill = Chrome.RibbonFill, bevel = Chrome.GoldBevel, shadow = true })
	local shade = chunkyInset(plaque, "ChunkyRibbonShade")
	shade.Size = UDim2.new(1, -12, 0, 4)
	shade.Position = UDim2.new(0, 6, 1, -8)
	shade.BackgroundColor3 = Chrome.RibbonShadow
	shade.ZIndex = plaque.ZIndex

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.BackgroundTransparency = 1
	title.Size = UDim2.new(1, -16, 1, -6)
	title.Position = UDim2.fromOffset(8, 3)
	title.Text = titleText
	title.TextColor3 = Chrome.InkOuter
	title.TextSize = WText.Heading
	title.FontFace = WFaces.Heading
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.ZIndex = plaque.ZIndex + 1
	title.Parent = plaque

	local close = if opts.onClose
		then WebtoonPanel.chunkyCloseButton(parent, opts.onClose, { name = opts.closeName })
		else nil
	return { plaque = plaque, titleLabel = title, closeButton = close }
end

return WebtoonPanel
