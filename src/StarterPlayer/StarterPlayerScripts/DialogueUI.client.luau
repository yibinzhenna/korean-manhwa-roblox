--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local CharacterArt = require(ReplicatedStorage.Shared.CharacterArt)
local IntroGate = require(ReplicatedStorage.Shared.IntroGate)
local OnboardingConfig = require(ReplicatedStorage.Shared.OnboardingConfig)
local PrologueTimeline = require(ReplicatedStorage.Shared.PrologueTimeline)
local RemotesModule = require(ReplicatedStorage.Shared.Remotes)
local StoryPrologue = require(ReplicatedStorage.Shared.StoryPrologue)
local Summons = require(ReplicatedStorage.Shared.Summons)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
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
	portraitStroke: UIStroke,
	portraitArt: CanvasGroup,
	seal: Frame,
	sealStroke: UIStroke,
	emblemLabel: TextLabel,
	rarityLabel: TextLabel,
	nameLabel: TextLabel,
	tag: Frame,
	tagStroke: UIStroke,
	tagLabel: TextLabel,
	bodyLabel: TextLabel,
	continueHint: TextLabel,
}

local TYPE_SPEED = 42
local FADE_TIME = 0.6
local SPEAKER_FADE_TIME = 0.2
local CHAPTER_HOLD_TIME = 2.6
-- The film has just set the scene, so the chapter card after it is a short beat, not a second intro.
local CHAPTER_HOLD_AFTER_FILM = 1.2
local TUTORIAL_RESPONSE_TIMEOUT = 5
-- 2:3 hanging scroll inset in the 156x216 portrait panel, leaving room for the card's shadow.
local PORTRAIT_CARD_SIZE = UDim2.fromOffset(136, 204)

local Colors = UITheme.Colors
local Faces = UITheme.Faces

local phase: Phase = "idle"
local refs: Refs? = nil
local skipRequested = false
local isTyping = false
local typingToken = 0
local beatToken = 0
local latestPrologueCompleted = false
local currentSpeakerId: string? = nil
local advanceSignal = Instance.new("BindableEvent")
local onSkipHeld: () -> ()

local function tween(instance: Instance, time: number, props: { [string]: any }): Tween
	local t = TweenService:Create(instance, TweenInfo.new(time, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), props)
	t:Play()
	return t
end

local function addCorner(parent: GuiObject, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
end

local function addStroke(parent: GuiObject, color: Color3, transparency: number, thickness: number): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = color
	stroke.Transparency = transparency
	stroke.Thickness = thickness
	stroke.Parent = parent
	return stroke
end

local function addPadding(parent: GuiObject, vertical: number, horizontal: number)
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, vertical)
	padding.PaddingBottom = UDim.new(0, vertical)
	padding.PaddingLeft = UDim.new(0, horizontal)
	padding.PaddingRight = UDim.new(0, horizontal)
	padding.Parent = parent
end

local function createLabel(name: string, text: string, font: Font, size: number, color: Color3): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.Text = text
	label.FontFace = font
	label.TextSize = size
	label.TextColor3 = color
	return label
end

local function createCircle(name: string, size: number, color: Color3, transparency: number): Frame
	local circle = Instance.new("Frame")
	circle.Name = name
	circle.AnchorPoint = Vector2.new(0.5, 0.5)
	circle.Size = UDim2.fromOffset(size, size)
	circle.BackgroundColor3 = color
	circle.BackgroundTransparency = transparency
	circle.BorderSizePixel = 0
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = circle
	return circle
end

local function createPeak(name: string, size: number, x: number, sink: number, color: Color3, transparency: number)
	local peak = Instance.new("Frame")
	peak.Name = name
	peak.AnchorPoint = Vector2.new(0.5, 0.5)
	peak.Size = UDim2.fromOffset(size, size)
	peak.Position = UDim2.new(x, 0, 1, sink)
	peak.Rotation = 45
	peak.BackgroundColor3 = color
	peak.BackgroundTransparency = transparency
	peak.BorderSizePixel = 0
	return peak
end

local function buildScene(parent: Instance): CanvasGroup
	local scene = Instance.new("CanvasGroup")
	scene.Name = "Scene"
	scene.Size = UDim2.fromScale(1, 1)
	scene.BackgroundColor3 = Colors.Lacquer
	scene.BorderSizePixel = 0
	scene.GroupTransparency = 1
	scene.ZIndex = 0
	scene.Parent = parent

	local wash = Instance.new("UIGradient")
	wash.Rotation = 90
	wash.Color = ColorSequence.new(Colors.LacquerLight, Colors.Ink)
	wash.Parent = scene

	local halo = createCircle("MoonHalo", 460, Colors.Cinnabar, 0.92)
	halo.Position = UDim2.fromScale(0.76, 0.24)
	halo.Parent = scene

	local moon = createCircle("BloodMoon", 210, Colors.Cinnabar, 0.45)
	moon.Position = UDim2.fromScale(0.76, 0.24)
	moon.Parent = scene

	local moonShade = Instance.new("UIGradient")
	moonShade.Rotation = 120
	moonShade.Transparency = NumberSequence.new(0, 0.55)
	moonShade.Parent = moon

	TweenService:Create(
		halo,
		TweenInfo.new(4.5, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ BackgroundTransparency = 0.84, Size = UDim2.fromOffset(500, 500) }
	):Play()

	createPeak("FarPeakA", 520, 0.18, 40, Colors.LacquerLight, 0.35).Parent = scene
	createPeak("FarPeakB", 640, 0.62, 120, Colors.LacquerLight, 0.45).Parent = scene
	createPeak("NearPeak", 760, 0.92, 220, Colors.Ink, 0.1).Parent = scene

	local mist = Instance.new("Frame")
	mist.Name = "Mist"
	mist.AnchorPoint = Vector2.new(0, 1)
	mist.Position = UDim2.fromScale(0, 1)
	mist.Size = UDim2.fromScale(1, 0.45)
	mist.BackgroundColor3 = Colors.Ink
	mist.BorderSizePixel = 0
	mist.Parent = scene

	local mistFade = Instance.new("UIGradient")
	mistFade.Rotation = 90
	mistFade.Transparency = NumberSequence.new(1, 0.05)
	mistFade.Parent = mist

	local calligraphy = createLabel("Calligraphy", "血\n月\n當\n空", Faces.Serif, 38, Colors.GoldMuted)
	calligraphy.AnchorPoint = Vector2.new(0, 0)
	calligraphy.Position = UDim2.fromOffset(48, 56)
	calligraphy.Size = UDim2.fromOffset(48, 200)
	calligraphy.TextTransparency = 0.82
	calligraphy.TextYAlignment = Enum.TextYAlignment.Top
	calligraphy.Parent = scene

	return scene
end

local function buildChapterCard(parent: Instance): CanvasGroup
	local card = Instance.new("CanvasGroup")
	card.Name = "ChapterCard"
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.42)
	card.Size = UDim2.fromOffset(560, 240)
	card.BackgroundTransparency = 1
	card.GroupTransparency = 1
	card.ZIndex = 2
	card.Parent = parent

	local glyph = createLabel("Glyph", StoryPrologue.CHAPTER_GLYPH, Faces.Serif, 72, Colors.GoldMuted)
	glyph.Size = UDim2.new(1, 0, 0, 90)
	glyph.Parent = card

	local chapter = createLabel("Chapter", "P R O L O G U E", Faces.Body, 15, Colors.ParchmentDim)
	chapter.Position = UDim2.fromOffset(0, 100)
	chapter.Size = UDim2.new(1, 0, 0, 20)
	chapter.Parent = card

	local rule = Instance.new("Frame")
	rule.Name = "Rule"
	rule.AnchorPoint = Vector2.new(0.5, 0)
	rule.Position = UDim2.new(0.5, 0, 0, 132)
	rule.Size = UDim2.fromOffset(220, 1)
	rule.BackgroundColor3 = Colors.GoldMuted
	rule.BorderSizePixel = 0
	rule.Parent = card

	local ruleFade = Instance.new("UIGradient")
	ruleFade.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.5, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	ruleFade.Parent = rule

	local subtitle = createLabel("Subtitle", StoryPrologue.CHAPTER_SUBTITLE, Faces.Serif, 30, Colors.Parchment)
	subtitle.Position = UDim2.fromOffset(0, 146)
	subtitle.Size = UDim2.new(1, 0, 0, 40)
	subtitle.Parent = card

	return card
end

type PortraitRefs = {
	portraitStroke: UIStroke,
	portraitArt: CanvasGroup,
	seal: Frame,
	sealStroke: UIStroke,
	emblemLabel: TextLabel,
	rarityLabel: TextLabel,
}

local function buildPortrait(parent: Instance): PortraitRefs
	local portrait = Instance.new("Frame")
	portrait.Name = "Portrait"
	portrait.Size = UDim2.new(0, 156, 1, 0)
	portrait.BackgroundColor3 = Colors.Lacquer
	portrait.BorderSizePixel = 0
	portrait.Parent = parent
	addCorner(portrait, 4)
	local portraitStroke = addStroke(portrait, Colors.GoldMuted, 0.45, 1)

	local portraitWash = Instance.new("UIGradient")
	portraitWash.Rotation = 90
	portraitWash.Color = ColorSequence.new(Colors.LacquerLight, Colors.Lacquer)
	portraitWash.Parent = portrait

	local seal = createCircle("Seal", 108, Colors.Ink, 0)
	seal.Position = UDim2.new(0.5, 0, 0, 86)
	seal.Parent = portrait
	local sealStroke = addStroke(seal, Colors.GoldMuted, 0.15, 1.5)

	local innerRing = createCircle("InnerRing", 92, Colors.Ink, 1)
	innerRing.Position = UDim2.fromScale(0.5, 0.5)
	innerRing.Parent = seal
	addStroke(innerRing, Colors.GoldMuted, 0.75, 1)

	local emblem = createLabel("Emblem", "", Faces.Serif, 54, Colors.GoldMuted)
	emblem.Size = UDim2.fromScale(1, 1)
	emblem.Parent = seal

	local rarity = createLabel("Rarity", "", Faces.Body, 15, Colors.ParchmentDim)
	rarity.AnchorPoint = Vector2.new(0.5, 0)
	rarity.Position = UDim2.new(0.5, 0, 0, 160)
	rarity.Size = UDim2.new(1, -16, 0, 16)
	rarity.Parent = portrait

	local art = Instance.new("CanvasGroup")
	art.Name = "PortraitArt"
	art.Size = UDim2.fromScale(1, 1)
	art.BackgroundTransparency = 1
	art.GroupTransparency = 1
	art.ZIndex = 2
	art.Parent = portrait

	return {
		portraitStroke = portraitStroke,
		portraitArt = art,
		seal = seal,
		sealStroke = sealStroke,
		emblemLabel = emblem,
		rarityLabel = rarity,
	}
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

	local advanceButton = Instance.new("TextButton")
	advanceButton.Name = "AdvanceCatcher"
	advanceButton.Size = UDim2.fromScale(1, 1)
	advanceButton.BackgroundTransparency = 1
	advanceButton.Text = ""
	advanceButton.AutoButtonColor = false
	advanceButton.ZIndex = 1
	advanceButton.Parent = screenGui

	local chapterCard = buildChapterCard(screenGui)

	local dialogue = Instance.new("CanvasGroup")
	dialogue.Name = "Dialogue"
	dialogue.AnchorPoint = Vector2.new(0.5, 1)
	dialogue.Position = UDim2.new(0.5, 0, 1, -40)
	dialogue.Size = UDim2.new(0.72, 0, 0, 216)
	dialogue.BackgroundTransparency = 1
	dialogue.GroupTransparency = 1
	dialogue.ZIndex = 3
	dialogue.Parent = screenGui

	local sizeConstraint = Instance.new("UISizeConstraint")
	sizeConstraint.MinSize = Vector2.new(620, 216)
	sizeConstraint.MaxSize = Vector2.new(980, 216)
	sizeConstraint.Parent = dialogue

	local portrait = buildPortrait(dialogue)

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.Position = UDim2.fromOffset(168, 0)
	panel.Size = UDim2.new(1, -168, 1, 0)
	panel.BackgroundColor3 = Colors.Lacquer
	panel.BorderSizePixel = 0
	panel.Parent = dialogue
	addCorner(panel, 4)
	addStroke(panel, Colors.GoldMuted, 0.55, 1)
	addPadding(panel, 16, 24)

	local panelWash = Instance.new("UIGradient")
	panelWash.Rotation = 90
	panelWash.Color = ColorSequence.new(Colors.LacquerLight, Colors.Lacquer)
	panelWash.Parent = panel

	local header = Instance.new("Frame")
	header.Name = "Header"
	header.Size = UDim2.new(1, 0, 0, 32)
	header.BackgroundTransparency = 1
	header.Parent = panel

	local headerLayout = Instance.new("UIListLayout")
	headerLayout.FillDirection = Enum.FillDirection.Horizontal
	headerLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	headerLayout.Padding = UDim.new(0, 14)
	headerLayout.SortOrder = Enum.SortOrder.LayoutOrder
	headerLayout.Parent = header

	local nameLabel = createLabel("SpeakerName", "", Faces.Serif, 28, Colors.Parchment)
	nameLabel.AutomaticSize = Enum.AutomaticSize.X
	nameLabel.Size = UDim2.fromScale(0, 1)
	nameLabel.LayoutOrder = 1
	nameLabel.Parent = header

	local tag = Instance.new("Frame")
	tag.Name = "FactionTag"
	tag.AutomaticSize = Enum.AutomaticSize.X
	tag.Size = UDim2.fromOffset(0, 22)
	tag.BackgroundColor3 = Colors.Ink
	tag.BackgroundTransparency = 0.3
	tag.LayoutOrder = 2
	tag.Parent = header
	addCorner(tag, 6)
	local tagStroke = addStroke(tag, Colors.GoldMuted, 0.4, 1)
	addPadding(tag, 0, 10)

	local tagLabel = createLabel("TagText", "", Faces.Body, 15, Colors.ParchmentDim)
	tagLabel.AutomaticSize = Enum.AutomaticSize.X
	tagLabel.Size = UDim2.fromScale(0, 1)
	tagLabel.Parent = tag

	local divider = Instance.new("Frame")
	divider.Name = "Divider"
	divider.Position = UDim2.fromOffset(0, 42)
	divider.Size = UDim2.new(1, 0, 0, 1)
	divider.BackgroundColor3 = Colors.GoldMuted
	divider.BorderSizePixel = 0
	divider.Parent = panel

	local dividerFade = Instance.new("UIGradient")
	dividerFade.Transparency = NumberSequence.new(0.35, 1)
	dividerFade.Parent = divider

	local bodyLabel = createLabel("Body", "", Faces.Body, 18, Colors.Parchment)
	bodyLabel.Position = UDim2.fromOffset(0, 56)
	bodyLabel.Size = UDim2.new(1, 0, 1, -100)
	bodyLabel.TextWrapped = true
	bodyLabel.TextXAlignment = Enum.TextXAlignment.Left
	bodyLabel.TextYAlignment = Enum.TextYAlignment.Top
	bodyLabel.LineHeight = 1.15
	bodyLabel.Parent = panel

	local continueHint = createLabel("ContinueHint", "click to continue", Faces.Body, 15, Colors.GoldMuted)
	continueHint.AnchorPoint = Vector2.new(1, 1)
	continueHint.Position = UDim2.fromScale(1, 1)
	continueHint.Size = UDim2.fromOffset(140, 18)
	continueHint.TextXAlignment = Enum.TextXAlignment.Right
	continueHint.TextTransparency = 1
	continueHint.Parent = panel

	local actionButton = Instance.new("TextButton")
	actionButton.Name = "TutorialSummonButton"
	actionButton.AnchorPoint = Vector2.new(1, 1)
	actionButton.Position = UDim2.fromScale(1, 1)
	-- This overlay is not scaled, so its 18px body and 28px speaker are already full size on a phone; only
	-- the touch target and the hint's wording change there.
	Viewport.adapt(
		actionButton,
		{ Size = UDim2.fromOffset(320, 38) },
		{ Size = UDim2.fromOffset(320, Viewport.TOUCH_MIN) }
	)
	Viewport.adapt(continueHint, { Text = "click to continue" }, { Text = "tap to continue" })
	actionButton.BackgroundColor3 = Colors.GoldMuted
	actionButton.Text = StoryPrologue.TUTORIAL_ACTION_TEXT
	actionButton.TextColor3 = Colors.Lacquer
	actionButton.FontFace = Faces.Serif
	actionButton.TextSize = 19
	actionButton.AutoButtonColor = false
	actionButton.Visible = false
	actionButton.Parent = panel
	addCorner(actionButton, 3)
	addStroke(actionButton, Colors.Parchment, 0.6, 1)

	actionButton.MouseEnter:Connect(function()
		tween(actionButton, 0.2, { BackgroundColor3 = Colors.Gold })
	end)
	actionButton.MouseLeave:Connect(function()
		tween(actionButton, 0.2, { BackgroundColor3 = Colors.GoldMuted })
	end)

	-- The dialogue beats share the cinematic's hold-to-skip plaque (its own safe-area ScreenGui).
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
		portraitStroke = portrait.portraitStroke,
		portraitArt = portrait.portraitArt,
		seal = portrait.seal,
		sealStroke = portrait.sealStroke,
		emblemLabel = portrait.emblemLabel,
		rarityLabel = portrait.rarityLabel,
		nameLabel = nameLabel,
		tag = tag,
		tagStroke = tagStroke,
		tagLabel = tagLabel,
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
	tween(ui.continueHint, 0.4, { TextTransparency = 0.35 })
end

local function typeText(ui: Refs, text: string)
	typingToken += 1
	local token = typingToken
	isTyping = true
	ui.bodyLabel.Text = text
	ui.bodyLabel.MaxVisibleGraphemes = 0
	ui.continueHint.TextTransparency = 1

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

-- Shows the speaker's CharacterArt scroll; returns false (art cleared) for narration or unknown ids.
local function setPortraitArt(ui: Refs, speakerId: string): boolean
	ui.portraitArt:ClearAllChildren()
	if not CharacterArt.GetProfile(speakerId) then
		return false
	end

	local card = CharacterArt.BuildPortraitCard(speakerId, PORTRAIT_CARD_SIZE)
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.5)
	-- Display only: clicks fall through to the advance catcher.
	card.Interactable = false
	card.Parent = ui.portraitArt
	return true
end

local function setSpeaker(ui: Refs, speakerId: string, token: number)
	if currentSpeakerId == speakerId then
		return
	end
	local isFirst = currentSpeakerId == nil
	local speaker = StoryPrologue.getSpeaker(speakerId)
	local fadingLabels = { ui.emblemLabel, ui.nameLabel, ui.tagLabel, ui.rarityLabel }

	if not isFirst then
		for _, label in fadingLabels do
			tween(label, SPEAKER_FADE_TIME, { TextTransparency = 1 })
		end
		tween(ui.portraitArt, SPEAKER_FADE_TIME, { GroupTransparency = 1 })
		task.wait(SPEAKER_FADE_TIME)
		if token ~= beatToken then
			return
		end
	end

	currentSpeakerId = speakerId
	local isNarrator = speaker.title == nil
	ui.emblemLabel.Text = speaker.emblem
	ui.nameLabel.Text = speaker.name
	ui.tag.Visible = not isNarrator
	ui.tagLabel.Text = if speaker.title and speaker.faction then `{speaker.title}  ·  {speaker.faction}` else ""
	ui.bodyLabel.FontFace = if isNarrator then Faces.Serif else Faces.Body
	ui.bodyLabel.TextSize = if isNarrator then 21 else 18
	ui.bodyLabel.TextColor3 = if isNarrator then Colors.ParchmentDim else Colors.Parchment

	local tier = if speaker.rarity then Summons.getRarityTier(speaker.rarity) else nil
	ui.rarityLabel.Text = if tier then string.upper(tier.name) else "NARRATION"
	ui.rarityLabel.TextColor3 = if tier then tier.color:Lerp(Colors.Parchment, 0.3) else Colors.ParchmentDim

	local hasArt = setPortraitArt(ui, speakerId)
	ui.seal.Visible = not hasArt
	ui.rarityLabel.Visible = not hasArt
	if hasArt then
		if isFirst then
			ui.portraitArt.GroupTransparency = 0
		else
			tween(ui.portraitArt, SPEAKER_FADE_TIME + 0.1, { GroupTransparency = 0 })
		end
	end

	local accent = speaker.accentColor
	tween(ui.emblemLabel, SPEAKER_FADE_TIME, { TextColor3 = accent })
	tween(ui.sealStroke, SPEAKER_FADE_TIME, { Color = accent })
	tween(ui.portraitStroke, SPEAKER_FADE_TIME, { Color = accent:Lerp(Colors.GoldMuted, 0.5) })
	tween(ui.tagStroke, SPEAKER_FADE_TIME, { Color = accent })

	for _, label in fadingLabels do
		if isFirst then
			label.TextTransparency = 0
		else
			tween(label, SPEAKER_FADE_TIME + 0.1, { TextTransparency = 0 })
		end
	end
end

local function showBeat(ui: Refs, beat: StoryPrologue.Beat)
	beatToken += 1
	local token = beatToken
	isTyping = true
	setSpeaker(ui, beat.speakerId, token)
	if token == beatToken then
		typeText(ui, beat.text)
	end
end

local function playBeats(ui: Refs, beats: { StoryPrologue.Beat }, skippable: boolean)
	for _, beat in beats do
		if skippable and skipRequested then
			return
		end
		task.spawn(showBeat, ui, beat)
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
	ui.actionButton.Text = if enabled then StoryPrologue.TUTORIAL_ACTION_TEXT else "Channeling Qi…"
	ui.actionButton.BackgroundTransparency = if enabled then 0 else 0.35
end

local function runTutorialPrompt(ui: Refs)
	phase = "tutorial"
	ui.skip.setVisible(false)
	ui.continueHint.TextTransparency = 1
	setActionButtonEnabled(ui, true)
	ui.actionButton.Visible = true
	task.spawn(showBeat, ui, StoryPrologue.TutorialPrompt)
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
	phase = "postSummon"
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
	if not ui or not result.isTutorial or phase ~= "awaitingSummon" then
		return
	end
	phase = "revealing"
	task.spawn(hideAll, ui)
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
