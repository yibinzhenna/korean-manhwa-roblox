--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local IntroGate = require(ReplicatedStorage.Shared.IntroGate)
local OnboardingConfig = require(ReplicatedStorage.Shared.OnboardingConfig)
local PrologueTimeline = require(ReplicatedStorage.Shared.PrologueTimeline)
local RemotesModule = require(ReplicatedStorage.Shared.Remotes)
local StoryPrologue = require(ReplicatedStorage.Shared.StoryPrologue)
local Summons = require(ReplicatedStorage.Shared.Summons)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)
script.Parent:WaitForChild("SummonUI") -- sibling modules may be cloned after this script starts
local SummonUI = require(script.Parent.SummonUI)
script.Parent:WaitForChild("PrologueCinematic")
local PrologueCinematic = require(script.Parent.PrologueCinematic)
script.Parent:WaitForChild("SkipPlaque")
local SkipPlaque = require(script.Parent.SkipPlaque)

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

type Phase = "idle" | "cinematic" | "prologue" | "tutorial" | "awaitingSummon" | "revealing" | "postSummon" | "done"

type Refs = {
	screenGui: ScreenGui,
	scene: CanvasGroup,
	chapterCard: CanvasGroup,
	dialogue: CanvasGroup,
	advanceButton: TextButton,
	skip: SkipPlaque.Plaque,
	actionButton: TextButton,
	nameLabel: TextLabel,
	channelLabel: TextLabel,
	accentBar: Frame,
	bodyLabel: TextLabel,
	continueHint: TextLabel,
}

local TYPE_SPEED = 42
local FADE_TIME = 0.6
local CHAPTER_HOLD_TIME = 2.6
-- The film has just set the scene, so the chapter card after it is a short beat, not a second intro.
local CHAPTER_HOLD_AFTER_FILM = 1.2
local TUTORIAL_RESPONSE_TIMEOUT = 5
local Colors = UITheme.Webtoon.Colors
local Faces = UITheme.Webtoon.Faces
local DARK: WebtoonPanel.Surface = "dark"

local phase: Phase = "idle"
local refs: Refs? = nil
local skipRequested = false
local isTyping = false
local typingToken = 0
local latestPrologueCompleted = false
local tutorialRequestIssued = false
local currentSpeakerId: string? = nil
local advanceSignal = Instance.new("BindableEvent")
local onSkipHeld: () -> ()

local function tween(instance: Instance, time: number, props: { [string]: any }): Tween
	local t = TweenService:Create(instance, TweenInfo.new(time, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), props)
	t:Play()
	return t
end

local function createLabel(
	parent: Instance,
	name: string,
	text: string,
	font: Font,
	size: number,
	color: Color3
): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.Text = text
	label.FontFace = font
	label.TextSize = size
	label.TextColor3 = color
	label.Parent = parent
	return label
end

local function buildScene(parent: Instance): CanvasGroup
	local scene = Instance.new("CanvasGroup")
	scene.Name = "Scene"
	scene.Size = UDim2.fromScale(1, 1)
	scene.BackgroundColor3 = Color3.fromRGB(15, 29, 50)
	scene.BorderSizePixel = 0
	scene.GroupTransparency = 1
	scene.Parent = parent

	local wash = Instance.new("UIGradient")
	wash.Rotation = 90
	wash.Color = ColorSequence.new(Color3.fromRGB(34, 62, 95), Colors.Page)
	wash.Parent = scene

	-- A small, static skyline behind the transmission panel.
	for index, height in { 0.32, 0.48, 0.39, 0.63, 0.56, 0.32, 0.50, 0.40, 0.25 } do
		local building = Instance.new("Frame")
		building.Name = "Skyline"
		building.AnchorPoint = Vector2.new(0, 1)
		building.Position = UDim2.fromScale((index - 1) / 9, 1)
		building.Size = UDim2.new(1 / 9, -3, height, 0)
		building.BackgroundColor3 = Color3.fromRGB(16, 26, 43)
		building.BorderSizePixel = 0
		building.Parent = scene

		for floor = 1, 3 do
			local window = Instance.new("Frame")
			window.AnchorPoint = Vector2.new(0.5, 0)
			window.Position = UDim2.fromScale(0.5, floor / 5)
			window.Size = UDim2.new(0.58, 0, 0, 2)
			window.BackgroundColor3 = Colors.SystemCyan
			window.BackgroundTransparency = 0.68
			window.BorderSizePixel = 0
			window.Parent = building
		end
	end
	return scene
end

local function buildChapterCard(parent: Instance): CanvasGroup
	local card = Instance.new("CanvasGroup")
	card.Name = "ChapterCard"
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.42)
	card.Size = UDim2.new(1, -24, 0, 120)
	card.BackgroundTransparency = 1
	card.GroupTransparency = 1
	card.ZIndex = 2
	card.Parent = parent

	local constraint = Instance.new("UISizeConstraint")
	constraint.MaxSize = Vector2.new(460, 120)
	constraint.Parent = card
	local surface = WebtoonPanel.frame(card, {
		surface = DARK,
		size = UDim2.fromScale(1, 1),
		borderColor = Colors.SystemCyan,
	})
	local chapter = createLabel(surface, "Chapter", StoryPrologue.CHAPTER_TITLE, Faces.Caption, 16, Colors.SystemCyan)
	chapter.Position = UDim2.fromOffset(12, 22)
	chapter.Size = UDim2.new(1, -24, 0, 24)
	local title = createLabel(surface, "Subtitle", StoryPrologue.CHAPTER_SUBTITLE, Faces.Heading, 34, Colors.TextLight)
	title.Position = UDim2.fromOffset(12, 51)
	title.Size = UDim2.new(1, -24, 0, 42)
	return card
end

local function buildGui(): Refs
	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "DialogueUI"
	screenGui.ResetOnSpawn = false
	screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	screenGui.DisplayOrder = 20
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screenGui.Enabled = false

	local scene = buildScene(screenGui)
	local chapterCard = buildChapterCard(screenGui)

	local advanceButton = Instance.new("TextButton")
	advanceButton.Name = "AdvanceCatcher"
	advanceButton.Size = UDim2.fromScale(1, 1)
	advanceButton.BackgroundTransparency = 1
	advanceButton.Text = ""
	advanceButton.AutoButtonColor = false
	advanceButton.ZIndex = 1
	advanceButton.Parent = screenGui

	local dialogue = Instance.new("CanvasGroup")
	dialogue.Name = "Dialogue"
	dialogue.AnchorPoint = Vector2.new(0.5, 1)
	dialogue.Position = UDim2.new(0.5, 0, 1, -20)
	dialogue.Size = UDim2.new(1, -24, 0, 200)
	dialogue.BackgroundTransparency = 1
	dialogue.GroupTransparency = 1
	dialogue.ZIndex = 3
	dialogue.Parent = screenGui

	local constraint = Instance.new("UISizeConstraint")
	constraint.MaxSize = Vector2.new(780, 200)
	constraint.Parent = dialogue

	local panel = WebtoonPanel.frame(dialogue, {
		name = "Panel",
		surface = DARK,
		size = UDim2.fromScale(1, 1),
		borderColor = Colors.BorderLight,
	})
	local accentBar = Instance.new("Frame")
	accentBar.Name = "ChannelAccent"
	accentBar.BackgroundColor3 = Colors.SystemCyan
	accentBar.BorderSizePixel = 0
	accentBar.Size = UDim2.new(0, 4, 1, 0)
	accentBar.Parent = panel

	local nameLabel = createLabel(panel, "SpeakerName", "", Faces.Heading, 24, Colors.TextLight)
	nameLabel.Position = UDim2.fromOffset(16, 12)
	nameLabel.Size = UDim2.new(1, -32, 0, 30)
	nameLabel.TextXAlignment = Enum.TextXAlignment.Left

	local channelLabel = createLabel(panel, "Channel", "", Faces.Caption, 15, Colors.SystemCyan)
	channelLabel.Position = UDim2.fromOffset(16, 42)
	channelLabel.Size = UDim2.new(1, -32, 0, 20)
	channelLabel.TextXAlignment = Enum.TextXAlignment.Left

	local bodyLabel = createLabel(panel, "Body", "", Faces.Dialogue, 18, Colors.TextLight)
	bodyLabel.Position = UDim2.fromOffset(16, 70)
	bodyLabel.Size = UDim2.new(1, -32, 0, 65)
	bodyLabel.TextWrapped = true
	bodyLabel.TextXAlignment = Enum.TextXAlignment.Left
	bodyLabel.TextYAlignment = Enum.TextYAlignment.Top

	local continueHint = createLabel(panel, "ContinueHint", "Continue", Faces.Action, 17, Colors.SystemCyan)
	continueHint.AnchorPoint = Vector2.new(1, 1)
	continueHint.Position = UDim2.new(1, -16, 1, -14)
	continueHint.Size = UDim2.fromOffset(120, 22)
	continueHint.TextXAlignment = Enum.TextXAlignment.Right
	continueHint.TextTransparency = 1
	continueHint.Visible = false

	local actionButton = Instance.new("TextButton")
	actionButton.Name = "TutorialSummonButton"
	actionButton.AnchorPoint = Vector2.new(1, 1)
	actionButton.Position = UDim2.new(1, -16, 1, -14)
	actionButton.Size = UDim2.new(1, -32, 0, Viewport.TOUCH_MIN)
	actionButton.Visible = false
	actionButton.Parent = panel
	WebtoonPanel.button(actionButton, { text = StoryPrologue.TUTORIAL_ACTION_TEXT, surface = "system" })

	local skip = SkipPlaque.create({
		name = "DialogueSkip",
		displayOrder = screenGui.DisplayOrder + 1,
		onSkip = function()
			onSkipHeld()
		end,
	})

	screenGui.Parent = playerGui
	return {
		screenGui = screenGui,
		scene = scene,
		chapterCard = chapterCard,
		dialogue = dialogue,
		advanceButton = advanceButton,
		skip = skip,
		actionButton = actionButton,
		nameLabel = nameLabel,
		channelLabel = channelLabel,
		accentBar = accentBar,
		bodyLabel = bodyLabel,
		continueHint = continueHint,
	}
end

local function getRefs(): Refs
	local existing = refs
	if existing then
		return existing
	end
	local created = buildGui()
	refs = created
	return created
end

local function waitForAdvance(timeout: number?)
	local advanced = false
	local connection = advanceSignal.Event:Once(function()
		advanced = true
	end)
	local start = os.clock()
	while not advanced and not skipRequested do
		if timeout and os.clock() - start >= timeout then
			break
		end
		task.wait()
	end
	connection:Disconnect()
end

local function finishTyping(ui: Refs)
	typingToken += 1
	isTyping = false
	ui.bodyLabel.MaxVisibleGraphemes = -1
	if ui.actionButton.Visible then
		return
	end
	ui.continueHint.Visible = true
	tween(ui.continueHint, 0.2, { TextTransparency = 0 })
end

local function typeText(ui: Refs, text: string)
	typingToken += 1
	local token = typingToken
	isTyping = true
	ui.bodyLabel.Text = text
	ui.bodyLabel.MaxVisibleGraphemes = 0
	ui.continueHint.Visible = false

	local total = utf8.len(text) or #text
	local start = os.clock()
	while token == typingToken do
		local shown = math.floor((os.clock() - start) * TYPE_SPEED)
		if shown >= total then
			finishTyping(ui)
			return
		end
		ui.bodyLabel.MaxVisibleGraphemes = shown
		task.wait()
	end
end

local function setSpeaker(ui: Refs, speakerId: string)
	if currentSpeakerId == speakerId then
		return
	end
	currentSpeakerId = speakerId
	local speaker = StoryPrologue.getSpeaker(speakerId)
	ui.nameLabel.Text = speaker.name
	ui.channelLabel.Text = speaker.channel
	ui.channelLabel.TextColor3 = speaker.accentColor
	ui.accentBar.BackgroundColor3 = speaker.accentColor
end

local function playBeats(ui: Refs, beats: { StoryPrologue.Beat }, skippable: boolean)
	for _, beat in beats do
		if skippable and skipRequested then
			return
		end
		setSpeaker(ui, beat.speakerId)
		task.spawn(typeText, ui, beat.text)
		waitForAdvance()
	end
end

local function showScene(ui: Refs)
	ui.screenGui.Enabled = true
	tween(ui.scene, FADE_TIME, { GroupTransparency = 0 })
end

local function showDialogue(ui: Refs)
	tween(ui.dialogue, FADE_TIME, { GroupTransparency = 0 }).Completed:Wait()
end

local function hideAll(ui: Refs)
	ui.skip.setVisible(false)
	tween(ui.dialogue, FADE_TIME, { GroupTransparency = 1 })
	tween(ui.scene, FADE_TIME, { GroupTransparency = 1 }).Completed:Wait()
	ui.screenGui.Enabled = false
end

local function playChapterCard(ui: Refs, afterFilm: boolean)
	tween(ui.chapterCard, if afterFilm then 0.6 else 1.0, { GroupTransparency = 0 }).Completed:Wait()
	waitForAdvance(if afterFilm then CHAPTER_HOLD_AFTER_FILM else CHAPTER_HOLD_TIME)
	tween(ui.chapterCard, if afterFilm then 0.5 else 0.8, { GroupTransparency = 1 }).Completed:Wait()
end

local function setActionButtonEnabled(ui: Refs, enabled: boolean)
	ui.actionButton.Active = enabled
	ui.actionButton.Text = if enabled then StoryPrologue.TUTORIAL_ACTION_TEXT else "Connecting…"
	ui.actionButton.BackgroundTransparency = if enabled then 0 else 0.35
end

local function runTutorialPrompt(ui: Refs)
	phase = "tutorial"
	ui.skip.setVisible(false)
	ui.continueHint.Visible = false
	setActionButtonEnabled(ui, true)
	ui.actionButton.Visible = true
	local prompt = StoryPrologue.TutorialPrompt
	setSpeaker(ui, prompt.speakerId)
	task.spawn(typeText, ui, prompt.text)
end

local function runPrologue(ui: Refs)
	phase = "prologue"
	skipRequested = false
	-- New players only: the film plays once, then lifts its curtain on this scene.
	local facts = {
		prologueCompleted = latestPrologueCompleted,
		onboardingStep = player:GetAttribute(OnboardingConfig.ATTRIBUTE),
	}
	local afterFilm = PrologueTimeline.shouldPlay(facts)
	if afterFilm then
		phase = "cinematic"
		PrologueCinematic.play({
			onHandoff = function()
				showScene(ui)
			end,
		})
		phase = "prologue"
	else
		showScene(ui)
	end
	ui.skip.setVisible(true)
	playChapterCard(ui, afterFilm)
	if not skipRequested then
		showDialogue(ui)
		playBeats(ui, StoryPrologue.Prologue, true)
	end

	RemotesModule.GetRemote(RemotesModule.CompletePrologue):FireServer()
	if ui.dialogue.GroupTransparency > 0 then
		ui.chapterCard.GroupTransparency = 1
		task.spawn(showDialogue, ui)
	end
	runTutorialPrompt(ui)
end

local function runPostSummon(ui: Refs)
	ui.actionButton.Visible = false
	showScene(ui)
	showDialogue(ui)
	playBeats(ui, StoryPrologue.PostSummon, false)
	phase = "done"
	player:SetAttribute(IntroGate.STORY_DONE_ATTRIBUTE, true)
	hideAll(ui)
	ui.skip.destroy()
	ui.screenGui:Destroy()
	refs = nil
end

local function onAdvanceClicked()
	local ui = refs
	if not ui then
		return
	end
	if isTyping then
		finishTyping(ui)
	elseif phase == "prologue" or phase == "postSummon" then
		advanceSignal:Fire()
	end
end

onSkipHeld = function()
	local ui = refs
	if not ui or phase ~= "prologue" then
		return
	end
	skipRequested = true
	ui.skip.setVisible(false)
	if isTyping then
		finishTyping(ui)
	end
	advanceSignal:Fire()
end

local function onTutorialSummonClicked()
	local ui = refs
	if not ui or phase ~= "tutorial" then
		return
	end
	if isTyping then
		finishTyping(ui)
	end
	phase = "awaitingSummon"
	tutorialRequestIssued = true
	setActionButtonEnabled(ui, false)
	if not latestPrologueCompleted then
		RemotesModule.GetRemote(RemotesModule.CompletePrologue):FireServer()
	end
	RemotesModule.GetRemote(RemotesModule.RequestTutorialSummon):FireServer()

	task.delay(TUTORIAL_RESPONSE_TIMEOUT, function()
		if (phase :: Phase) == "awaitingSummon" then
			phase = "tutorial"
			setActionButtonEnabled(ui, true)
		end
	end)
end

local function onSummonResult(result: Summons.SummonResult)
	local ui = refs
	-- The timeout only re-enables the button. The server may still complete that request.
	if
		not ui
		or result.isTutorial ~= true
		or not tutorialRequestIssued
		or (phase ~= "awaitingSummon" and phase ~= "tutorial")
	then
		return
	end
	tutorialRequestIssued = false
	phase = "revealing"
	-- The recruitment overlay covers this screen. Hide synchronously so a quick Continue
	-- cannot reopen the dialogue before a deferred hide finishes.
	ui.skip.setVisible(false)
	ui.dialogue.GroupTransparency = 1
	ui.scene.GroupTransparency = 1
	ui.screenGui.Enabled = false
end

-- The opening scene covers the whole screen, so a fault in it must not strand the player behind it: the
-- scene is taken down, the HUD underneath is playable, and the intro gate opens. Nothing is reported to
-- the server, so the intro is offered again on the next join.
local function abandonIntro(message: string)
	warn(`DialogueUI: the opening scene failed and was closed.\n{message}`)
	phase = "done"
	local ui = refs
	refs = nil
	if ui then
		pcall(function()
			ui.screenGui:Destroy()
			ui.skip.destroy()
			return nil
		end)
	end
	player:SetAttribute(IntroGate.STORY_DONE_ATTRIBUTE, true)
	player:SetAttribute(IntroGate.ABORTED_ATTRIBUTE, true)
end

local function onSummonAnimationClosed(isTutorial: boolean)
	local ui = refs
	if not ui or not isTutorial or phase ~= "revealing" then
		return
	end
	phase = "postSummon"
	task.spawn(function()
		local ok, message = xpcall(function()
			runPostSummon(ui)
			return nil
		end, debug.traceback)
		if not ok then
			abandonIntro(tostring(message))
		end
	end)
end

local function guarded(scene: (ui: Refs) -> ())
	local ok, message = xpcall(function()
		scene(getRefs())
		return nil
	end, debug.traceback)
	if not ok then
		abandonIntro(tostring(message))
	end
end

local function runTutorialOnly(ui: Refs)
	showScene(ui)
	ui.chapterCard.GroupTransparency = 1
	task.spawn(showDialogue, ui)
	runTutorialPrompt(ui)
end

local function onStateSync(state: { prologueCompleted: boolean, tutorialSummonClaimed: boolean })
	latestPrologueCompleted = state.prologueCompleted
	if phase ~= "idle" then
		return
	end

	if not state.prologueCompleted then
		phase = "prologue"
		task.spawn(guarded, runPrologue)
	elseif not state.tutorialSummonClaimed then
		guarded(runTutorialOnly)
	else
		phase = "done"
		player:SetAttribute(IntroGate.STORY_DONE_ATTRIBUTE, true)
	end

	local ui = refs
	if ui then
		ui.advanceButton.Activated:Connect(onAdvanceClicked)
		ui.actionButton.Activated:Connect(onTutorialSummonClicked)
	end
end

RemotesModule.GetRemote(RemotesModule.StateSync).OnClientEvent:Connect(onStateSync)
RemotesModule.GetRemote(RemotesModule.SummonResult).OnClientEvent:Connect(onSummonResult)
SummonUI.AnimationClosed:Connect(onSummonAnimationClosed)
