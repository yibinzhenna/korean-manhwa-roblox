--!strict

--[[
	Heavenly Tribulation breakthrough cinematic (天劫), the drawing half. Shared/BreakthroughCinematic turns
	the two realms into a timeline of beats; this module plays those beats on one full-screen ScreenGui:
	storm-ink sky, clouds rolling in from the top, branching lightning, a Qi vortex, a golden burst with
	a fan of gold light, a diamond seal slamming in over a crimson plaque with the realm name
	and stat gains, then gold motes and a fade back to the game. With ReduceMotion it is a calm fade of a
	still gold disc, the seal and the plaque only.

	Display only: BreakthroughFX calls `play(fromIndex, toIndex)` when a StateSync shows a higher realm, and
	everything shown is read from Shared/Realms. Nothing is sent to the server.

	Every Instance is built once (on the first play) and reused; while idle the ScreenGui is disabled, so it
	blocks nothing. A tap anywhere after `skipAfter` seconds ends it, and it always ends by itself.

	To remove the feature: delete this file, Shared/BreakthroughCinematic.luau and
	tools/verify/breakthroughcinematic.luau, then the lines marked "BreakthroughCinematic" in
	BreakthroughFX.client.luau, RealmLadderUI.client.luau, tools/verify/verify.luau and smoke.luau.
	BreakthroughFX then plays its older three-second ink moment again.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local AudioConfig = require(ReplicatedStorage.AudioConfig)
local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
local Cinematic = require(ReplicatedStorage.Shared.BreakthroughCinematic)
local IntroGate = require(ReplicatedStorage.Shared.IntroGate)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local MurimVFX = require(ReplicatedStorage.Shared.MurimVFX)
local Realms = require(ReplicatedStorage.Shared.Realms)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

local BreakthroughCinematicFX = {}

function BreakthroughCinematicFX.displayRankName(name: string): string
	return (
		name:gsub("^Qi Condensation ", "Rookie Rank ")
			:gsub("^Foundation Establishment$", "Fighter Rank")
			:gsub("^Core Formation$", "Elite Rank")
			:gsub("^Nascent Soul$", "Master Rank")
			:gsub("^Heavenly Tribulation$", "Legend Rank")
	)
end

BreakthroughCinematicFX.GUI_NAME = "BreakthroughCinematic"
-- Above every panel, dialogue and the summon reveal.
BreakthroughCinematicFX.DISPLAY_ORDER = 40

local player = Players.LocalPlayer
local Faces = UITheme.Faces
local rgb = Color3.fromRGB

-- Merriweather Bold for the stat labels (UITheme only carries the ExtraBold and SemiBold weights).
local LABEL_FACE = Font.new("rbxasset://fonts/families/Merriweather.json", Enum.FontWeight.Bold)

local STORM_TOP = rgb(14, 14, 24)
local STORM_BOTTOM = rgb(34, 30, 46)
local STORM_CLOUD = rgb(52, 54, 72)
local BOLT_CORE = rgb(255, 244, 214)
local GOLD_LIGHT = rgb(255, 226, 150)
local GLOWS: { [string]: Color3 } = {
	jade = rgb(120, 206, 164),
	violet = rgb(158, 118, 226),
}

local SKY_TRANSPARENCY = 0.1
local SKIP_FADE_SECONDS = 0.2
local CLOUDS = 8
local MAIN_SEGMENTS = 8
local BRANCH_SEGMENTS = 3
local MAX_BRANCHES = 3
local VORTEX_MOTES = 12
local GOLD_MOTES = 14
local PLAQUE_WIDTH = { desktop = 440, phone = 340 }
local PLAQUE_PAD = 10
local ROW_GAP = 8
local SEAL_GAP = 10

type Segment = { glow: Frame, core: Frame }
type GainRow = { row: Frame, label: TextLabel, value: TextLabel }
type Scene = {
	gui: ScreenGui,
	content: CanvasGroup,
	stage: Frame,
	flash: Frame,
	clouds: { Frame },
	segments: { Segment },
	vortex: Frame,
	vortexMotes: { Frame },
	burst: Frame,
	raysHost: Frame,
	safe: Frame,
	seal: TextLabel,
	sealScale: UIScale,
	plaque: CanvasGroup,
	face: Frame,
	name: TextLabel,
	rule: Frame,
	rows: { GainRow },
	motes: { Frame },
}

local scene: Scene? = nil
-- Bumped by every play and every ending, so beats scheduled for an older run do nothing.
local runId = 0
local canSkip = false
local rng = Random.new()

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local instance = Instance.new(className)
	for key, value in props do
		(instance :: any)[key] = value
	end
	instance.Parent = parent
	return instance
end

local function frame(parent: Instance, name: string, color: Color3?, zIndex: number): Frame
	return make("Frame", {
		Name = name,
		BackgroundColor3 = color or BOLT_CORE,
		BackgroundTransparency = if color then 0 else 1,
		BorderSizePixel = 0,
		Active = false,
		ZIndex = zIndex,
	}, parent)
end

local function round(target: Instance)
	make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, target)
end

local function tween(
	instance: Instance,
	seconds: number,
	goals: { [string]: any },
	style: Enum.EasingStyle?,
	direction: Enum.EasingDirection?
)
	TweenService:Create(
		instance,
		TweenInfo.new(seconds, style or Enum.EasingStyle.Sine, direction or Enum.EasingDirection.Out),
		goals
	):Play()
end

local function reducedMotion(): boolean
	if player:GetAttribute(CombatVFXConfig.REDUCE_MOTION_ATTRIBUTE) == true then
		return true
	end
	local ok, enabled = pcall(function(): boolean
		return GuiService.ReducedMotionEnabled
	end)
	return ok and enabled == true
end

-- Build (once) -------------------------------------------------------------------------------------------

local function text(parent: Instance, name: string, face: Font, zIndex: number): TextLabel
	return make("TextLabel", {
		Name = name,
		BackgroundTransparency = 1,
		FontFace = face,
		Text = "",
		TextSize = Cinematic.MIN_TEXT_PIXELS,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = zIndex,
	}, parent)
end

local function build(playerGui: Instance): Scene
	local gui: ScreenGui = make("ScreenGui", {
		Name = BreakthroughCinematicFX.GUI_NAME,
		ResetOnSpawn = false,
		-- full bleed: the storm sky covers the notch and Roblox's top bar; the seal and plaque are kept
		-- inside the safe area by layout().
		ScreenInsets = Enum.ScreenInsets.None,
		DisplayOrder = BreakthroughCinematicFX.DISPLAY_ORDER,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Enabled = false,
	})
	-- Swallows every tap while the cinematic is up, and is the skip target.
	local catcher: TextButton = make("TextButton", {
		Name = "Skip",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
	}, gui)
	catcher:SetAttribute("AudioCue", "none")

	local content: CanvasGroup = make("CanvasGroup", {
		Name = "Content",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Active = false,
		GroupTransparency = 1,
		ZIndex = 2,
	}, gui)

	local sky = frame(content, "Sky", rgb(255, 255, 255), 1)
	sky.Size = UDim2.fromScale(1, 1)
	sky.BackgroundTransparency = SKY_TRANSPARENCY
	make("UIGradient", { Rotation = 90, Color = ColorSequence.new(STORM_TOP, STORM_BOTTOM) }, sky)

	-- Everything that shakes.
	local stage = frame(content, "Stage", nil, 2)
	stage.Size = UDim2.fromScale(1, 1)

	local clouds: { Frame } = {}
	for index = 1, CLOUDS do
		local cloud = frame(stage, "Cloud", STORM_CLOUD, 2)
		cloud.AnchorPoint = Vector2.new(0.5, 0)
		cloud.BackgroundTransparency = 0.15 + (index % 3) * 0.12
		round(cloud)
		clouds[index] = cloud
	end

	local segments: { Segment } = {}
	local bolt = frame(stage, "Bolt", nil, 3)
	bolt.Size = UDim2.fromScale(1, 1)
	for index = 1, MAIN_SEGMENTS + MAX_BRANCHES * BRANCH_SEGMENTS do
		local glow = frame(bolt, "Segment", GLOWS.jade, 3)
		glow.AnchorPoint = Vector2.new(0.5, 0.5)
		glow.Visible = false
		round(glow)
		local core = frame(glow, "Core", BOLT_CORE, 4)
		core.AnchorPoint = Vector2.new(0.5, 0.5)
		core.Position = UDim2.fromScale(0.5, 0.5)
		segments[index] = { glow = glow, core = core }
	end

	local vortex = frame(stage, "Vortex", nil, 4)
	vortex.AnchorPoint = Vector2.new(0.5, 0.5)
	vortex.Position = UDim2.fromScale(0.5, 0.45)
	vortex.Size = UDim2.fromOffset(2, 2)
	local vortexMotes: { Frame } = {}
	for index = 1, VORTEX_MOTES do
		local mote = frame(vortex, "QiMote", GLOWS.jade, 4)
		mote.AnchorPoint = Vector2.new(0.5, 0.5)
		mote.BackgroundTransparency = 1
		round(mote)
		vortexMotes[index] = mote
	end

	local burst = frame(stage, "Burst", GOLD_LIGHT, 5)
	burst.AnchorPoint = Vector2.new(0.5, 0.5)
	burst.Position = UDim2.fromScale(0.5, 0.45)
	burst.BackgroundTransparency = 1
	round(burst)

	local raysHost = frame(stage, "GoldenRays", nil, 5)
	raysHost.AnchorPoint = Vector2.new(0.5, 0.5)
	raysHost.Position = UDim2.fromScale(0.5, 0.45)

	local safe = frame(stage, "Safe", nil, 6)

	local seal = text(safe, "SealHanzi", Faces.Title, 7)
	seal.AnchorPoint = Vector2.new(0.5, 0.5)
	seal.TextTransparency = 1
	local sealScale: UIScale = make("UIScale", {}, seal)

	local plaque: CanvasGroup = make("CanvasGroup", {
		Name = "Plaque",
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Active = false,
		GroupTransparency = 1,
		ZIndex = 7,
	}, safe)
	local roller = MurimFrame.ROLLER_HEIGHT
	local face = frame(plaque, "Face", nil, 1)
	face.Position = UDim2.fromOffset(14, roller - 2)
	face.Size = UDim2.new(1, -28, 1, -(roller - 2) * 2)
	MurimFrame.plaque(face)
	MurimFrame.roller(plaque, UDim2.fromOffset(0, 0), nil, 3)
	MurimFrame.roller(plaque, UDim2.fromScale(0, 1), Vector2.new(0, 1), 3)

	local name = text(face, "RealmName", Faces.Title, 2)
	MurimFrame.textOn(name, "dark", "accent")
	local rule = frame(face, "Rule", UITheme.Colors.GoldMuted, 2)
	rule.AnchorPoint = Vector2.new(0.5, 0)
	rule.BackgroundTransparency = 0.3

	local rows: { GainRow } = {}
	for index = 1, #Cinematic.GAIN_FIELDS do
		local row = frame(face, "Gain", nil, 2)
		local label = text(row, "Label", LABEL_FACE, 2)
		label.Size = UDim2.fromScale(0.58, 1)
		label.TextXAlignment = Enum.TextXAlignment.Left
		MurimFrame.textOn(label, "dark")
		local value = text(row, "Value", Faces.Numbers, 2)
		value.Position = UDim2.fromScale(0.58, 0)
		value.Size = UDim2.fromScale(0.42, 1)
		value.TextXAlignment = Enum.TextXAlignment.Right
		MurimFrame.textOn(value, "dark", "accent")
		rows[index] = { row = row, label = label, value = value }
	end

	local motes: { Frame } = {}
	for index = 1, GOLD_MOTES do
		local mote = frame(stage, "GoldMote", GOLD_LIGHT, 8)
		mote.AnchorPoint = Vector2.new(0.5, 0.5)
		mote.BackgroundTransparency = 1
		round(mote)
		motes[index] = mote
	end

	local flash = frame(content, "Flash", BOLT_CORE, 9)
	flash.Size = UDim2.fromScale(1, 1)
	flash.BackgroundTransparency = 1

	local built: Scene = {
		gui = gui,
		content = content,
		stage = stage,
		flash = flash,
		clouds = clouds,
		segments = segments,
		vortex = vortex,
		vortexMotes = vortexMotes,
		burst = burst,
		raysHost = raysHost,
		safe = safe,
		seal = seal,
		sealScale = sealScale,
		plaque = plaque,
		face = face,
		name = name,
		rule = rule,
		rows = rows,
		motes = motes,
	}
	catcher.Activated:Connect(function()
		if canSkip and gui.Enabled then
			BreakthroughCinematicFX.stop(SKIP_FADE_SECONDS)
		end
	end)
	gui.Parent = playerGui
	return built
end

-- Per play ---------------------------------------------------------------------------------------------

local function viewportOf(view: Scene): Vector2
	local size = view.gui.AbsoluteSize
	return if size.X >= 1 and size.Y >= 1 then size else Viewport.size()
end

-- Text, sizes and positions for this breakthrough, and every effect back to its hidden starting state.
local function layout(view: Scene, spec: Cinematic.Spec, phone: boolean)
	local viewport = viewportOf(view)
	local insets = Viewport.insets()
	local safeSize = Vector2.new(viewport.X - insets.left - insets.right, viewport.Y - insets.top - insets.bottom)
	view.safe.Position = UDim2.fromOffset(insets.left, insets.top)
	view.safe.Size = UDim2.fromOffset(safeSize.X, safeSize.Y)

	local sealHeight = math.round(spec.seal.size * 1.25)
	local nameHeight = spec.text.name + 12
	local rowHeight = spec.text.gain + 8
	local roller = MurimFrame.ROLLER_HEIGHT
	local shown = math.min(#spec.gains, #view.rows)
	local faceHeight = PLAQUE_PAD * 2 + nameHeight + (if shown > 0 then ROW_GAP + shown * rowHeight else 0)
	local plaqueHeight = faceHeight + (roller - 2) * 2
	local plaqueWidth = math.min(if phone then PLAQUE_WIDTH.phone else PLAQUE_WIDTH.desktop, safeSize.X - 24)
	local top = -(sealHeight + SEAL_GAP + plaqueHeight) / 2

	view.seal.Text = "◆"
	MurimFrame.title(view.seal, spec.seal.size)
	view.seal.Size = UDim2.new(1, 0, 0, sealHeight)
	view.seal.Position = UDim2.new(0.5, 0, 0.5, top + sealHeight / 2)
	view.seal.TextTransparency = 1
	view.sealScale.Scale = 1

	view.plaque.Size = UDim2.fromOffset(plaqueWidth, plaqueHeight)
	view.plaque.Position = UDim2.new(0.5, 0, 0.5, top + sealHeight + SEAL_GAP)
	view.plaque.GroupTransparency = 1
	view.name.Text = BreakthroughCinematicFX.displayRankName(spec.seal.english)
	view.name.TextSize = spec.text.name
	view.name.Position = UDim2.fromOffset(12, PLAQUE_PAD)
	view.name.Size = UDim2.new(1, -24, 0, nameHeight)
	view.rule.Visible = shown > 0
	view.rule.Position = UDim2.new(0.5, 0, 0, PLAQUE_PAD + nameHeight + ROW_GAP / 2 - 1)
	view.rule.Size = UDim2.new(1, -48, 0, 2)
	for index, row in view.rows do
		local gain = spec.gains[index]
		row.row.Visible = gain ~= nil
		if gain then
			row.row.Position = UDim2.fromOffset(24, PLAQUE_PAD + nameHeight + ROW_GAP + (index - 1) * rowHeight)
			row.row.Size = UDim2.new(1, -48, 0, rowHeight)
			row.label.Text = gain.label
			row.label.TextSize = spec.text.gain
			row.value.Text = `{Cinematic.formatNumber(gain.from)} → {Cinematic.formatNumber(gain.to)}`
			row.value.TextSize = spec.text.gain
		end
	end

	-- The storm gathers on the seal's spot.
	local centreY = (insets.top + safeSize.Y / 2 + top + sealHeight / 2) / viewport.Y
	local centreX = (insets.left + safeSize.X / 2) / viewport.X
	view.vortex.Position = UDim2.fromScale(centreX, centreY)
	view.vortex.Rotation = 0
	view.burst.Position = UDim2.fromScale(centreX, centreY)
	view.burst.Size = UDim2.fromOffset(24, 24)
	view.burst.BackgroundTransparency = 1
	local halo = math.floor(math.min(viewport.X, viewport.Y) * 0.72)
	view.raysHost.Position = UDim2.fromScale(centreX, centreY)
	view.raysHost.Size = UDim2.fromOffset(math.max(160, halo), math.max(160, halo))
	for _, child in view.raysHost:GetChildren() do
		child:Destroy()
	end

	view.content.GroupTransparency = 1
	view.stage.Position = UDim2.fromOffset(0, 0)
	view.flash.BackgroundTransparency = 1
	local cloudWidth = viewport.X / (CLOUDS - 2)
	local cloudHeight = math.clamp(viewport.Y * 0.2, 60, 150)
	for index, cloud in view.clouds do
		cloud.Size = UDim2.fromOffset(cloudWidth * 1.9, cloudHeight)
		cloud.Position = UDim2.new((index - 0.5) / CLOUDS, 0, 0, -cloudHeight * 1.2)
	end
	for _, segment in view.segments do
		segment.glow.Visible = false
	end
	for _, mote in view.vortexMotes do
		mote.BackgroundTransparency = 1
	end
	for _, mote in view.motes do
		mote.BackgroundTransparency = 1
	end
end

local function placeSegment(segment: Segment, from: Vector2, to: Vector2, width: number, glow: Color3)
	local delta = to - from
	segment.glow.Position = UDim2.fromOffset((from.X + to.X) / 2, (from.Y + to.Y) / 2)
	segment.glow.Size = UDim2.fromOffset(delta.Magnitude + width, width * 3.2)
	segment.glow.Rotation = math.deg(math.atan2(delta.Y, delta.X))
	segment.glow.BackgroundColor3 = glow
	segment.glow.BackgroundTransparency = 0.55
	segment.core.Size = UDim2.new(1, -width * 2, 0, width)
	segment.core.BackgroundTransparency = 0
	segment.glow.Visible = true
	tween(segment.glow, 0.3, { BackgroundTransparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	tween(segment.core, 0.3, { BackgroundTransparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
end

-- One jagged bolt from the clouds to the seal's spot, with `branches` short forks off its joints.
local function strike(view: Scene, params: { [string]: any })
	local viewport = viewportOf(view)
	local glow = GLOWS[params.glow] or GLOWS.jade
	local power = math.clamp(tonumber(params.power) or 0, 0, 1)
	local width = 3 + power * 3
	local target = view.vortex.AbsolutePosition - view.gui.AbsolutePosition
	if target.Y < viewport.Y * 0.2 then
		target = Vector2.new(viewport.X / 2, viewport.Y * 0.45)
	end
	local from = Vector2.new(target.X + rng:NextNumber(-0.22, 0.22) * viewport.X, viewport.Y * 0.06)
	local start = from
	local joints: { Vector2 } = {}
	local used = 0
	for index = 1, MAIN_SEGMENTS do
		local alpha = index / MAIN_SEGMENTS
		local jitter = if index == MAIN_SEGMENTS then 0 else rng:NextNumber(-0.035, 0.035) * viewport.X
		local to = Vector2.new(start.X + (target.X - start.X) * alpha + jitter, start.Y + (target.Y - start.Y) * alpha)
		used += 1
		placeSegment(view.segments[used], from, to, width, glow)
		joints[index] = to
		from = to
	end
	local branches = math.clamp(math.floor(tonumber(params.branches) or 0), 0, MAX_BRANCHES)
	for branch = 1, branches do
		local at = joints[math.min(branch * 2, MAIN_SEGMENTS - 2)]
		local side = if branch % 2 == 0 then -1 else 1
		for _ = 1, BRANCH_SEGMENTS do
			local to = at
				+ Vector2.new(side * rng:NextNumber(0.02, 0.05) * viewport.X, rng:NextNumber(0.03, 0.06) * viewport.Y)
			used += 1
			placeSegment(view.segments[used], at, to, math.max(2, width * 0.55), glow)
			at = to
		end
	end
	for index = used + 1, #view.segments do
		view.segments[index].glow.Visible = false
	end
end

local BEATS: { [string]: (view: Scene, params: { [string]: any }) -> () } = {}

function BEATS.darken(view, params)
	tween(view.content, params.seconds, { GroupTransparency = 0 })
end

function BEATS.cue(_, params)
	-- Silent when the cue has no sound yet (id 0); AudioManager owns that rule.
	AudioConfig.cue(params.name)
end

function BEATS.clouds(view, params)
	for index, cloud in view.clouds do
		local rest = cloud.Position.X
		local drop = -cloud.Size.Y.Offset * (0.35 + (index % 3) * 0.12)
		tween(cloud, params.seconds + index * 0.05, { Position = UDim2.new(rest.Scale, rest.Offset, 0, drop) })
	end
end

BEATS.strike = strike

-- Photosensitivity guard at draw time: a frame hitch can deliver two beats closer together than the
-- timeline spaced them, so a brightening that would land within 1/3 s of the last one is dropped.
local lastBright = 0
local function mayBrighten(): boolean
	local now = os.clock()
	if now - lastBright < 1 / Cinematic.MAX_FLASH_HZ then
		return false
	end
	lastBright = now
	return true
end

function BEATS.flash(view, params)
	if not mayBrighten() then
		return
	end
	view.flash.BackgroundColor3 = BOLT_CORE
	view.flash.BackgroundTransparency = 1 - params.alpha
	tween(view.flash, params.seconds, { BackgroundTransparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
end

function BEATS.shake(view, params)
	view.stage.Position = UDim2.fromOffset(params.pixels, -params.pixels / 2)
	tween(view.stage, params.seconds, { Position = UDim2.fromOffset(0, 0) }, Enum.EasingStyle.Elastic)
end

function BEATS.vortex(view, params)
	local viewport = viewportOf(view)
	local radius = math.min(viewport.X, viewport.Y) * 0.42
	local glow = GLOWS[params.glow] or GLOWS.jade
	for index, mote in view.vortexMotes do
		local angle = index / VORTEX_MOTES * math.pi * 2
		local reach = radius * (0.7 + (index % 3) * 0.15)
		local size = 6 + index % 4 * 2
		mote.BackgroundColor3 = if index % 3 == 0 then GOLD_LIGHT else glow
		mote.Size = UDim2.fromOffset(size, size)
		mote.Position = UDim2.fromOffset(math.cos(angle) * reach, math.sin(angle) * reach)
		tween(mote, 0.3, { BackgroundTransparency = 0.15 })
		tween(
			mote,
			params.seconds,
			{ Position = UDim2.fromOffset(0, 0) },
			Enum.EasingStyle.Quad,
			Enum.EasingDirection.In
		)
	end
	tween(view.vortex, params.seconds, { Rotation = 300 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
end

function BEATS.burst(view, params)
	local viewport = viewportOf(view)
	local reach = viewport.Magnitude * 1.2
	for _, mote in view.vortexMotes do
		mote.BackgroundTransparency = 1
	end
	if not mayBrighten() then
		return
	end
	view.burst.BackgroundTransparency = 0.2
	tween(view.burst, params.seconds, { Size = UDim2.fromOffset(reach, reach), BackgroundTransparency = 1 })
	-- Same moment as the burst disc, so it is not a second brightening.
	MurimVFX.PlayGoldenRays(view.raysHost, 14, math.max(0.9, params.seconds + 0.6), false)
end

function BEATS.seal(view, params)
	WebtoonPanel.comicImpact(view.content, GOLD_LIGHT, 8)
	if params.slam and not reducedMotion() then
		view.sealScale.Scale = 2.4
		tween(view.sealScale, params.seconds, { Scale = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	else
		MurimVFX.PlayGoldenRays(view.raysHost, 8, 1.2, true)
	end
	tween(view.seal, params.seconds, { TextTransparency = 0 })
end

function BEATS.plaque(view, params)
	tween(view.plaque, params.seconds, { GroupTransparency = 0 })
end

function BEATS.motes(view, params)
	local viewport = viewportOf(view)
	local centre = view.vortex.Position
	for index, mote in view.motes do
		local size = rng:NextInteger(4, 8)
		local x = rng:NextNumber(-0.32, 0.32) * viewport.X
		local y = rng:NextNumber(-0.1, 0.3) * viewport.Y
		local life = params.seconds * rng:NextNumber(0.7, 1)
		mote.Size = UDim2.fromOffset(size, size)
		mote.Position = centre + UDim2.fromOffset(x, y)
		mote.BackgroundTransparency = 0.2
		tween(
			mote,
			life,
			{ Position = centre + UDim2.fromOffset(x * 1.08, y - rng:NextNumber(50, 130)), BackgroundTransparency = 1 },
			Enum.EasingStyle.Sine,
			if index % 2 == 0 then Enum.EasingDirection.In else Enum.EasingDirection.InOut
		)
	end
end

function BEATS.fade(_, params)
	BreakthroughCinematicFX.stop(params.seconds)
end

-- Public -----------------------------------------------------------------------------------------------

-- Builds the ScreenGui if it is not there yet. Safe to call more than once.
function BreakthroughCinematicFX.mount(): boolean
	if scene and scene.gui.Parent then
		return true
	end
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if not playerGui then
		return false
	end
	scene = build(playerGui)
	return true
end

function BreakthroughCinematicFX.isPlaying(): boolean
	return scene ~= nil and scene.gui.Enabled
end

-- Fades out over `seconds` and disables the ScreenGui; the timer, not the tween, takes it down.
function BreakthroughCinematicFX.stop(seconds: number?)
	local view = scene
	if not view or not view.gui.Enabled then
		return
	end
	runId += 1
	local id = runId
	canSkip = false
	local fade = seconds or 0
	tween(view.content, fade, { GroupTransparency = 1 }, Enum.EasingStyle.Sine, Enum.EasingDirection.In)
	task.delay(fade, function()
		if runId == id then
			view.gui.Enabled = false
		end
	end)
end

--[[
	Plays the cinematic for a breakthrough from realm `fromIndex` to `toIndex` (indexes in Shared/Realms).
	Returns true when the breakthrough was handled here: the cinematic started, or it was withheld because
	the intro gate is still closed. Returns false when it could not run, so the caller can fall back.
]]
function BreakthroughCinematicFX.play(fromIndex: number, toIndex: number): boolean
	local toRealm = Realms[toIndex]
	if not toRealm then
		return false
	end
	if not IntroGate.isOpen(player) then
		return true
	end
	local ok = pcall(function()
		assert(BreakthroughCinematicFX.mount(), "no PlayerGui")
		local view = scene :: Scene
		local phone = Viewport.isPhone()
		local spec = Cinematic.build({
			fromRealm = Realms[fromIndex],
			toRealm = toRealm,
			toIndex = toIndex,
			gains = Cinematic.gains(Realms[fromIndex], toRealm),
			reduceMotion = reducedMotion(),
			phone = phone,
		})
		runId += 1
		local id = runId
		canSkip = false
		layout(view, spec, phone)
		view.gui.Enabled = true
		for _, beat in spec.beats do
			task.delay(beat.t, function()
				local run = BEATS[beat.kind]
				if runId == id and run then
					run(view, beat.params)
				end
			end)
		end
		task.delay(spec.skipAfter, function()
			if runId == id then
				canSkip = true
			end
		end)
		-- Failsafe: gone shortly after the timeline's end even if a beat errored.
		task.delay(spec.duration + 0.5, function()
			if runId == id then
				BreakthroughCinematicFX.stop(0)
			end
		end)
		return true
	end)
	if not ok then
		BreakthroughCinematicFX.stop(0)
	end
	return ok
end

return BreakthroughCinematicFX
