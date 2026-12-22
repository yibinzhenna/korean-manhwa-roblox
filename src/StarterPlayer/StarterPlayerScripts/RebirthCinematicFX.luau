--!strict

--[[
	Prestige ceremony. The dark-blue rift ring rotates while the Prestige Seal count rises.
	The title and final results fade in over the ring. Reduced motion uses a still ring
	and the final numbers.

	RebirthUI plays the ceremony after the server has already granted the reward.
	One ScreenGui is reused and disabled while idle. A tap after the skip window closes it.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
local Cinematic = require(ReplicatedStorage.Shared:WaitForChild("RebirthCinematic"))
local IntroGate = require(ReplicatedStorage.Shared.IntroGate)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

local RebirthCinematicFX = {}

RebirthCinematicFX.GUI_NAME = "RebirthCinematic"
-- Above every panel and the breakthrough cinematic.
RebirthCinematicFX.DISPLAY_ORDER = 41

local player = Players.LocalPlayer
local Theme = UITheme.Webtoon
local Faces = Theme.Faces
local Colors = Theme.Colors
local rgb = Color3.fromRGB

local SKY = rgb(9, 18, 34)
local RIFT_GLOW = rgb(24, 59, 95)
local STROKE = rgb(8, 19, 32)
local SKY_TRANSPARENCY = 0.08
local SKIP_FADE_SECONDS = 0.2
local BLOOMS = 6
local RING_MARKERS = 4
local COUNT_STEP_SECONDS = 1 / 30

type Scene = {
	gui: ScreenGui,
	content: CanvasGroup,
	sky: Frame,
	blooms: { Frame },
	ring: Frame,
	count: TextLabel,
	countCaption: TextLabel,
	title: TextLabel,
	titleScale: UIScale,
	lines: { TextLabel },
	hint: TextLabel,
	flash: Frame,
}

local scene: Scene? = nil
-- Bumped by every play and every ending, so beats scheduled for an older run do nothing.
local runId = 0
local canSkip = false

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
		BackgroundColor3 = color or Colors.TextLight,
		BackgroundTransparency = if color then 0 else 1,
		BorderSizePixel = 0,
		Active = false,
		ZIndex = zIndex,
	}, parent)
end

local function round(target: Instance)
	make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, target)
end

-- Light text with a dark outline stays legible over the rift ring.
local function text(parent: Instance, name: string, face: Font, color: Color3, zIndex: number): TextLabel
	local label: TextLabel = make("TextLabel", {
		Name = name,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Active = false,
		FontFace = face,
		TextColor3 = color,
		TextSize = Cinematic.MIN_TEXT_PIXELS,
		TextTransparency = 1,
		Text = "",
		ZIndex = zIndex,
	}, parent)
	make("UIStroke", { Color = STROKE, Thickness = 2, Transparency = 1 }, label)
	return label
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

local function showText(label: TextLabel, seconds: number)
	tween(label, seconds, { TextTransparency = 0 })
	local outline = label:FindFirstChildOfClass("UIStroke")
	if outline then
		tween(outline, seconds, { Transparency = 0.1 })
	end
end

local function hideText(label: TextLabel)
	label.TextTransparency = 1
	local outline = label:FindFirstChildOfClass("UIStroke")
	if outline then
		outline.Transparency = 1
	end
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

local function build(playerGui: Instance): Scene
	local gui: ScreenGui = make("ScreenGui", {
		Name = RebirthCinematicFX.GUI_NAME,
		ResetOnSpawn = false,
		-- Full-bleed on purpose: the background covers the whole screen, notch and top bar included.
		IgnoreGuiInset = true,
		ScreenInsets = Enum.ScreenInsets.None,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = RebirthCinematicFX.DISPLAY_ORDER,
		Enabled = false,
	})

	-- Takes every tap while the ceremony is up; skips once `canSkip` is set.
	local catcher: TextButton = make("TextButton", {
		Name = "Skip",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
		ZIndex = 1,
	}, gui)

	local content: CanvasGroup = make("CanvasGroup", {
		Name = "Content",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Active = false,
		ZIndex = 2,
	}, gui)

	local sky = frame(content, "Sky", SKY, 1)
	sky.Size = UDim2.fromScale(1, 1)
	sky.BackgroundTransparency = 1

	local blooms: { Frame } = {}
	for index = 1, BLOOMS do
		local bloom = frame(content, "RiftGlow", RIFT_GLOW, 2)
		bloom.AnchorPoint = Vector2.new(0.5, 0.5)
		bloom.BackgroundTransparency = 1
		round(bloom)
		blooms[index] = bloom
	end

	-- Two outlines sit behind four off-axis markers that rotate with the ring.
	local ring = frame(content, "PrestigeRing", nil, 3)
	ring.AnchorPoint = Vector2.new(0.5, 0.5)
	for _, diameter in { 0.76, 1 } do
		local outline = frame(ring, "RingOutline", nil, 3)
		outline.AnchorPoint = Vector2.new(0.5, 0.5)
		outline.Position = UDim2.fromScale(0.5, 0.5)
		outline.Size = UDim2.fromScale(diameter, diameter)
		round(outline)
		make("UIStroke", {
			Color = if diameter == 1 then Colors.SystemCyan else Colors.SystemCyanDeep,
			Thickness = if diameter == 1 then 2 else 1,
			Transparency = 1,
		}, outline)
	end
	for index = 1, RING_MARKERS do
		local angle = math.rad(25 + (index - 1) * 90)
		local marker = frame(ring, "RiftMarker", Colors.SystemCyan, 4)
		marker.AnchorPoint = Vector2.new(0.5, 0.5)
		marker.Position = UDim2.fromScale(0.5 + math.cos(angle) * 0.5, 0.5 + math.sin(angle) * 0.5)
		marker.Size = UDim2.fromScale(0.18, 0.026)
		marker.Rotation = math.deg(angle) + 90
		marker.BackgroundTransparency = 1
	end

	local title = text(content, "PrestigeTitle", Faces.Heading, Colors.TextLight, 6)
	title.AnchorPoint = Vector2.new(0.5, 0.5)
	local titleScale: UIScale = make("UIScale", {}, title)

	local countCaption = text(content, "CountCaption", Faces.Caption, Colors.TextLightMuted, 6)
	countCaption.AnchorPoint = Vector2.new(0.5, 0)
	countCaption.Text = "Prestige Seals"
	local count = text(content, "SealCount", Faces.Action, Colors.TextLight, 6)
	count.AnchorPoint = Vector2.new(0.5, 0)

	local lines: { TextLabel } = {}
	for index = 1, Cinematic.MAX_LINES do
		local line = text(content, "Line", if index == 1 then Faces.Action else Faces.Dialogue, Colors.TextLight, 6)
		line.AnchorPoint = Vector2.new(0.5, 0)
		lines[index] = line
	end

	local hint = text(content, "SkipHint", Faces.Caption, Colors.TextLightMuted, 6)
	hint.AnchorPoint = Vector2.new(0.5, 1)
	hint.Text = "Tap to continue"

	local flash = frame(content, "Flash", Colors.SystemCyan, 9)
	flash.Size = UDim2.fromScale(1, 1)
	flash.BackgroundTransparency = 1

	local built: Scene = {
		gui = gui,
		content = content,
		sky = sky,
		blooms = blooms,
		ring = ring,
		count = count,
		countCaption = countCaption,
		title = title,
		titleScale = titleScale,
		lines = lines,
		hint = hint,
		flash = flash,
	}
	catcher.Activated:Connect(function()
		if canSkip and gui.Enabled then
			RebirthCinematicFX.stop(SKIP_FADE_SECONDS)
		end
	end)
	gui.Parent = playerGui
	return built
end

-- Per play ---------------------------------------------------------------------------------------------

local function setRingShown(view: Scene, seconds: number, shown: boolean)
	for _, part in view.ring:GetChildren() do
		if part:IsA("Frame") then
			local outline = part:FindFirstChildOfClass("UIStroke")
			if outline then
				tween(outline, seconds, { Transparency = if shown then 0.35 else 1 })
			else
				tween(part, seconds, { BackgroundTransparency = if shown then 0.05 else 1 })
			end
		end
	end
end

-- Everything back to its start, sized for this screen.
local function layout(view: Scene, spec: Cinematic.Spec, phone: boolean)
	local inset = Viewport.insets()
	local screen = Viewport.size()
	local width = screen.X - inset.left - inset.right
	local height = screen.Y - inset.top - inset.bottom
	local centerX = inset.left + width / 2
	local at = Cinematic.textLayout(phone, height, #spec.lines)
	local centerY = inset.top + at.center
	local textWidth = width - 24

	view.content.GroupTransparency = 0
	view.sky.BackgroundTransparency = 1
	view.flash.BackgroundTransparency = 1
	view.ring.Size = UDim2.fromOffset(at.ring, at.ring)
	view.ring.Position = UDim2.fromOffset(centerX, centerY)
	view.ring.Rotation = 0
	setRingShown(view, 0, false)

	for index, bloom in view.blooms do
		local angle = (index - 1) / BLOOMS * math.pi * 2
		bloom.Position =
			UDim2.fromOffset(centerX + math.cos(angle) * width * 0.3, centerY + math.sin(angle) * height * 0.28)
		bloom.Size = UDim2.fromOffset(at.ring * 0.3, at.ring * 0.3)
		bloom.BackgroundTransparency = 1
	end

	view.title.Text = spec.title.text
	view.title.TextSize = spec.title.size
	view.title.Position = UDim2.fromOffset(centerX, centerY)
	view.title.Size = UDim2.fromOffset(textWidth, spec.title.size + 16)
	view.titleScale.Scale = 1
	hideText(view.title)

	view.countCaption.TextSize = spec.text.line
	view.countCaption.Position = UDim2.fromOffset(centerX, inset.top + at.caption)
	view.countCaption.Size = UDim2.fromOffset(textWidth, at.lineHeight)
	hideText(view.countCaption)
	view.count.TextSize = spec.text.count
	view.count.Position = UDim2.fromOffset(centerX, inset.top + at.count)
	view.count.Size = UDim2.fromOffset(textWidth, spec.text.count + 6)
	view.count.Text = tostring(Cinematic.countAt(spec, 0))
	view.count.TextColor3 = Colors.TextLight
	hideText(view.count)

	for index, line in view.lines do
		local content = spec.lines[index]
		line.Visible = content ~= nil
		line.Text = content or ""
		line.TextSize = spec.text.line
		line.Position = UDim2.fromOffset(centerX, inset.top + at.lines + (index - 1) * at.lineHeight)
		line.Size = UDim2.fromOffset(textWidth, at.lineHeight)
		hideText(line)
	end
	view.hint.Position = UDim2.fromOffset(centerX, inset.top + height - 8)
	view.hint.Size = UDim2.fromOffset(textWidth, Cinematic.HINT_BAND - 12)
	hideText(view.hint)
end

local BEATS: { [string]: (view: Scene, params: { [string]: any }, spec: Cinematic.Spec, id: number) -> () } = {}

function BEATS.darken(view, params)
	tween(view.sky, params.seconds, { BackgroundTransparency = SKY_TRANSPARENCY })
	if params.seconds >= 0.8 then
		-- ReduceMotion: the rift ring stays still.
		setRingShown(view, params.seconds, true)
	end
end

function BEATS.ink(view, params)
	for index, bloom in view.blooms do
		local size = bloom.Size.X.Offset * (3 + index % 3)
		tween(bloom, params.seconds, {
			Size = UDim2.fromOffset(size, size),
			BackgroundTransparency = 0.55 + (index % 3) * 0.1,
		}, Enum.EasingStyle.Quad)
	end
end

function BEATS.wheel(view, params)
	setRingShown(view, 0.4, true)
	tween(view.ring, params.seconds, { Rotation = 360 * params.turns }, Enum.EasingStyle.Quart)
end

function BEATS.count(view, params, spec, id)
	showText(view.countCaption, 0.3)
	showText(view.count, 0.3)
	if params.seconds <= 0 then
		view.count.Text = tostring(params.to)
		return
	end
	local started = os.clock()
	local at = 0
	for _, entry in spec.beats do
		if entry.kind == "count" then
			at = entry.t
		end
	end
	task.spawn(function()
		while runId == id do
			local elapsed = os.clock() - started
			view.count.Text = tostring(Cinematic.countAt(spec, at + elapsed))
			if elapsed >= params.seconds then
				break
			end
			task.wait(COUNT_STEP_SECONDS)
		end
		if runId == id then
			view.count.Text = tostring(params.to)
		end
	end)
end

function BEATS.flash(view, params)
	view.flash.BackgroundTransparency = 1 - math.min(params.alpha, Cinematic.MAX_FLASH_ALPHA)
	tween(view.flash, params.seconds, { BackgroundTransparency = 1 })
end

function BEATS.record(view, params)
	view.count.TextColor3 = Colors.SystemCyan
	tween(view.count, params.seconds, { TextColor3 = Colors.TextLight })
end

function BEATS.seal(view, params)
	if params.slam then
		view.titleScale.Scale = 1.5
		tween(view.titleScale, params.seconds, { Scale = 1 }, Enum.EasingStyle.Back)
	end
	showText(view.title, params.seconds)
end

function BEATS.plaque(view, params, spec)
	-- The final numbers, whatever the count beat was doing.
	view.count.Text = tostring(spec.seals.to)
	showText(view.countCaption, params.seconds)
	showText(view.count, params.seconds)
	for index, line in view.lines do
		if spec.lines[index] then
			showText(line, params.seconds)
		end
	end
end

function BEATS.fade(view, params)
	tween(view.content, params.seconds, { GroupTransparency = 1 }, Enum.EasingStyle.Sine, Enum.EasingDirection.In)
end

-- Public -----------------------------------------------------------------------------------------------

-- Builds the ScreenGui if it is not there yet. Safe to call more than once.
function RebirthCinematicFX.mount(): boolean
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

function RebirthCinematicFX.isPlaying(): boolean
	return scene ~= nil and scene.gui.Enabled
end

-- Fades out over `seconds` and disables the ScreenGui; the timer, not the tween, takes it down.
function RebirthCinematicFX.stop(seconds: number?)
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

export type Summary = {
	sealsGained: number,
	recordSeals: number,
	fromStage: number,
	newRecord: boolean,
	count: number,
	daoSeals: number,
}

--[[
	Plays the ceremony for a rebirth the server has already granted. `restartStage` is the `highestCleared`
	the new life starts with. Returns true when it started (or was withheld because the intro gate is
	closed), false when it could not run.
]]
function RebirthCinematicFX.play(summary: Summary, restartStage: number): boolean
	if type(summary) ~= "table" then
		return false
	end
	if not IntroGate.isOpen(player) then
		return true
	end
	local ok = pcall(function()
		assert(RebirthCinematicFX.mount(), "no PlayerGui")
		local view = scene :: Scene
		local phone = Viewport.isPhone()
		local spec = Cinematic.build({
			sealsGained = summary.sealsGained,
			recordSeals = summary.recordSeals,
			daoSeals = summary.daoSeals,
			count = summary.count,
			fromStage = summary.fromStage,
			newRecord = summary.newRecord,
			restartStage = restartStage,
			reduceMotion = reducedMotion(),
			phone = phone,
		})
		runId += 1
		local id = runId
		canSkip = false
		layout(view, spec, phone)
		view.gui:SetAttribute("ReduceMotion", spec.reduceMotion)
		view.gui.Enabled = true
		for _, beat in spec.beats do
			task.delay(beat.t, function()
				local run = BEATS[beat.kind]
				if runId == id and run then
					run(view, beat.params, spec, id)
				end
			end)
		end
		task.delay(spec.skipAfter, function()
			if runId == id then
				canSkip = true
				showText(view.hint, 0.3)
			end
		end)
		-- Failsafe: gone shortly after the timeline's end even if a beat errored.
		task.delay(spec.duration + 0.5, function()
			if runId == id then
				RebirthCinematicFX.stop(0)
			end
		end)
	end)
	if not ok then
		RebirthCinematicFX.stop(0)
	end
	return ok
end

return RebirthCinematicFX
