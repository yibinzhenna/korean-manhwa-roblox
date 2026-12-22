--!strict

-- A short opening film. PrologueCinematic.play yields to the handoff and returns whether it was skipped.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local AudioConfig = require(ReplicatedStorage.AudioConfig)
local PrologueArt = require(ReplicatedStorage.Shared.PrologueArt)
local PrologueTimeline = require(ReplicatedStorage.Shared.PrologueTimeline)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

script.Parent:WaitForChild("SkipPlaque")
local SkipPlaque = require(script.Parent.SkipPlaque)

local PrologueCinematic = {}

export type Options = {
	-- Runs after the film or skip while the screen is still covered.
	onHandoff: (() -> ())?,
}

PrologueCinematic.GUI_NAME = "PrologueCinematic"
PrologueCinematic.SKIP_GUI_NAME = "PrologueSkip"
PrologueCinematic.DISPLAY_ORDER = 30
PrologueCinematic.MAX_SECONDS = PrologueTimeline.TOTAL_SECONDS + 6

local WT = UITheme.Webtoon
local BLACK = Color3.fromRGB(4, 7, 16)
local ART_SIZE = PrologueArt.SIZE
local FRACTURE_ZOOM = 0.025

type Scene = {
	gui: ScreenGui,
	stage: Frame,
	stageScale: UIScale,
	fitScale: number,
	art: Frame?,
	caption: CanvasGroup,
	line: TextLabel,
	title: CanvasGroup,
	curtain: Frame,
	viewport: RBXScriptConnection?,
}

type Session = {
	scene: Scene?,
	skip: SkipPlaque.Plaque?,
	stepper: RBXScriptConnection?,
	still: boolean?,
}

local playing = false

local function make(className: string, properties: { [string]: any }, parent: Instance?): any
	local instance = Instance.new(className) :: any
	for key, value in properties do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

local function fadeCurtain(curtain: Frame, transparency: number, seconds: number)
	local tween = TweenService:Create(curtain, TweenInfo.new(seconds, Enum.EasingStyle.Sine), {
		BackgroundTransparency = transparency,
	})
	tween:Play()
end

local function build(playerGui: Instance): Scene
	local gui: ScreenGui = make("ScreenGui", {
		Name = PrologueCinematic.GUI_NAME,
		ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets,
		ResetOnSpawn = false,
		DisplayOrder = PrologueCinematic.DISPLAY_ORDER,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	})
	make("Frame", {
		Name = "Background",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = BLACK,
		BorderSizePixel = 0,
		Active = true,
	}, gui)
	local stage: Frame = make("Frame", {
		Name = "Stage",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(ART_SIZE.X, ART_SIZE.Y),
		BackgroundTransparency = 1,
		ZIndex = 2,
	}, gui)
	local stageScale: UIScale = make("UIScale", {}, stage)
	local overlay: Frame = make("Frame", {
		Name = "Overlay",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ZIndex = 3,
	}, gui)

	local caption: CanvasGroup = make("CanvasGroup", {
		Name = "Subtitle",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -20),
		Visible = false,
	}, overlay)
	WebtoonPanel.dress(caption, {
		surface = "caption",
		borderColor = WT.Colors.SystemCyanDeep,
	})
	make("Frame", {
		Size = UDim2.new(0, 4, 1, 0),
		BorderSizePixel = 0,
		BackgroundColor3 = WT.Colors.SystemCyan,
	}, caption)
	local line: TextLabel = make("TextLabel", {
		Name = "Line",
		Position = UDim2.fromOffset(16, 8),
		Size = UDim2.new(1, -32, 1, -16),
		BackgroundTransparency = 1,
		FontFace = WT.Faces.Dialogue,
		Text = "",
		TextSize = 19,
		TextWrapped = true,
		TextColor3 = UITheme.webtoonTextOn("caption"),
	}, caption)

	local title: CanvasGroup = make("CanvasGroup", {
		Name = "ImpactCard",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.58),
		Visible = false,
	}, overlay)
	WebtoonPanel.dress(title, {
		surface = "dark",
		borderColor = WT.Colors.SystemCyan,
		borderThickness = WT.Sizes.BorderHeavy,
	})
	local series: TextLabel = make("TextLabel", {
		Name = "Manhwa",
		Position = UDim2.fromOffset(12, 12),
		Size = UDim2.new(1, -24, 0, 35),
		BackgroundTransparency = 1,
		FontFace = WT.Faces.Caption,
		Text = PrologueTimeline.TITLE_MAIN,
		TextSize = 24,
		TextColor3 = UITheme.webtoonTextOn("dark"),
	}, title)
	local main: TextLabel = make("TextLabel", {
		Name = "RiftTower",
		Position = UDim2.fromOffset(12, 48),
		Size = UDim2.new(1, -24, 0, 77),
		BackgroundTransparency = 1,
		FontFace = WT.Faces.Heading,
		Text = PrologueTimeline.TITLE_SERIES,
		TextColor3 = UITheme.webtoonTextOn("dark"),
	}, title)

	local curtain: Frame = make("Frame", {
		Name = "Curtain",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = BLACK,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 5,
		Active = false,
	}, gui)
	local fitScale = 1
	local function fit()
		local size = gui.AbsoluteSize
		local width = if size.X > 0 then size.X else ART_SIZE.X
		local height = if size.Y > 0 then size.Y else ART_SIZE.Y
		fitScale = math.min(width / ART_SIZE.X, height / ART_SIZE.Y)
		stageScale.Scale = fitScale
		caption.Size = UDim2.fromOffset(math.min(width * 0.9, 720), if width < 440 then 96 else 70)
		title.Size = UDim2.fromOffset(math.min(width * 0.9, 610), 137)
		series.TextSize = math.clamp(math.floor(width / 24), 19, 30)
		main.TextSize = math.clamp(math.floor(width / 9), 30, 74)
	end
	gui.Parent = playerGui
	fit()
	local scene: Scene = {
		gui = gui,
		stage = stage,
		stageScale = stageScale,
		fitScale = fitScale,
		caption = caption,
		line = line,
		title = title,
		curtain = curtain,
	}
	scene.viewport = gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		fit()
		scene.fitScale = fitScale
	end)
	return scene
end

local function cover(scene: Scene)
	scene.curtain.Active = true
	scene.curtain.BackgroundTransparency = 0
end

local function enterBeat(scene: Scene, beat: string)
	scene.gui:SetAttribute("Beat", beat)
	scene.caption.Visible = false
	scene.line.Text = ""
	if scene.title.Visible then
		scene.title.Visible = false
		scene.gui:SetAttribute("TitleCleared", true)
	end
	scene.stageScale.Scale = scene.fitScale
	if scene.art then
		scene.art:Destroy()
		scene.art = nil
	end

	local artwork = PrologueArt.Beats[beat]
	if artwork then
		scene.art = PrologueArt.draw(scene.stage, artwork)
	elseif beat == "handoff" then
		cover(scene)
	end
end

local function film(session: Session, playerGui: Instance): boolean
	local scene = build(playerGui)
	session.scene = scene
	local still = WebtoonPanel.isReducedMotion()
	session.still = still
	local machine = PrologueTimeline.new(still)
	local captionEnd: number? = nil
	local titleEnd: number? = nil

	local function update(dt: number)
		for _, event in PrologueTimeline.step(machine, dt) do
			if event.kind == "beat" and event.beat then
				captionEnd = nil
				titleEnd = nil
				enterBeat(scene, event.beat)
			elseif event.kind == "cue" and event.cue then
				local cue = event.cue
				if cue.kind == "subtitle" then
					local line = cue.text or ""
					scene.line.Text = if cue.speaker then `{cue.speaker} · {line}` else line
					scene.caption.GroupTransparency = 0
					scene.caption.Visible = true
					captionEnd = cue.at + (cue.hold or 0)
				elseif cue.kind == "sfx" and cue.name then
					AudioConfig.cue(cue.name)
				elseif cue.name == "titleIn" then
					scene.title.GroupTransparency = 0
					scene.title.Visible = true
					scene.gui:SetAttribute("TitleShown", true)
				elseif cue.name == "titleOut" then
					titleEnd = cue.at
				end
			end
		end
		if captionEnd then
			local fade = math.clamp((machine.beatTime - captionEnd) / PrologueTimeline.SUBTITLE_FADE, 0, 1)
			scene.caption.GroupTransparency = if still then 0 else fade
			if fade >= 1 or (still and machine.beatTime >= captionEnd) then
				scene.caption.Visible = false
				scene.line.Text = ""
				captionEnd = nil
			end
		end
		if titleEnd then
			local fade = math.clamp((machine.beatTime - titleEnd) / PrologueTimeline.TITLE_FADE, 0, 1)
			scene.title.GroupTransparency = if still then 0 else fade
			if fade >= 1 or still then
				scene.title.Visible = false
				scene.gui:SetAttribute("TitleCleared", true)
				titleEnd = nil
			end
		end
		local beat = PrologueTimeline.currentBeat(machine)
		if beat and beat.id ~= "handoff" then
			local at = machine.beatTime
			local remaining = beat.duration - at
			scene.curtain.BackgroundTransparency = if still
				then 1
				else math.clamp(math.min(at, remaining) / PrologueTimeline.SHOT_FADE, 0, 1)
			if not still and beat.id == "fracture" then
				-- A restrained push into the city panel. No shake or flashes.
				scene.stageScale.Scale = scene.fitScale * (1 + FRACTURE_ZOOM * (at / beat.duration))
			end
		end
	end

	local skip = SkipPlaque.create({
		name = PrologueCinematic.SKIP_GUI_NAME,
		displayOrder = PrologueCinematic.DISPLAY_ORDER + 1,
		style = "webtoon",
		onSkip = function()
			PrologueTimeline.skip(machine)
		end,
	})
	session.skip = skip
	skip.setVisible(true)
	update(0)
	local started = os.clock()
	local lastFrame = started
	session.stepper = RunService.Heartbeat:Connect(function()
		if machine.status == "playing" then
			local now = os.clock()
			local dt = now - lastFrame
			lastFrame = now
			update(dt)
		end
	end)
	while machine.status == "playing" and os.clock() - started < PrologueCinematic.MAX_SECONDS do
		task.wait()
	end
	return machine.skipped
end

function PrologueCinematic.isPlaying(): boolean
	return playing
end

function PrologueCinematic.play(options: Options?): boolean
	if playing then
		return false
	end
	playing = true
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local session: Session = {}
	local ok, result = xpcall(film, debug.traceback, session, playerGui)
	if not ok then
		warn(`PrologueCinematic: the film stopped early and was cleared.\n{result}`)
	end
	if session.stepper then
		session.stepper:Disconnect()
	end
	if session.skip then
		session.skip.destroy()
	end
	local scene = session.scene
	if scene then
		if scene.viewport then
			scene.viewport:Disconnect()
		end
		cover(scene)
		for _, child in scene.gui:GetChildren() do
			if child ~= scene.curtain then
				child:Destroy()
			end
		end
	end

	if options and options.onHandoff then
		task.spawn(options.onHandoff)
	end
	if scene and not session.still then
		fadeCurtain(scene.curtain, 1, 0.38)
		task.wait(0.42)
	end
	for _, name in { PrologueCinematic.GUI_NAME, PrologueCinematic.SKIP_GUI_NAME } do
		local gui = playerGui:FindFirstChild(name)
		if gui then
			gui:Destroy()
		end
	end
	playing = false
	return ok and result == true
end

return PrologueCinematic
