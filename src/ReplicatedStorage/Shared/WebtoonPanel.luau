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
			child.LineJoinMode = Enum.LineJoinMode.Miter
			return child
		end
	end
	local stroke = Instance.new("UIStroke")
	stroke.Name = "WebtoonBorder"
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.Transparency = 0
	stroke.LineJoinMode = Enum.LineJoinMode.Miter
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

return WebtoonPanel
