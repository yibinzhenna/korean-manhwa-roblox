--!strict

-- Parchment-scroll dialogue overlay for Storyline scenes: optional boss VS card, then typewriter lines on a
-- hanging scroll with a crimson speaker nameplate and a framed portrait slot (uploaded hero sprite, a
-- BossSprites pixel sprite, or an ink silhouette placeholder from StorylineConfig.Portraits). Tap once to finish the line, again to advance;
-- hold the Skip plaque to leave the scene. Presentation only: it plays lines the caller hands it.
-- StorylineDialogue.play(scene) yields until the scene ends and returns true if it was skipped.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local HeroSpriteAssets = require(ReplicatedStorage.HeroSpriteAssets)
local HeroPixelSprites = require(ReplicatedStorage.Shared.HeroPixelSprites)
local BossSprites = require(ReplicatedStorage.Shared.BossSprites)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
script.Parent:WaitForChild("SkipPlaque") -- sibling modules may be cloned after this module is required
local SkipPlaque = require(script.Parent.SkipPlaque)

type Line = StorylineConfig.Line

export type Scene = {
	title: string?,
	subtitle: string?,
	versus: { ally: Line, enemy: Line }?,
	banner: string?,
	lines: { Line },
}

local C = {
	Parchment = UITheme.Colors.Parchment,
	ParchmentDeep = UITheme.Colors.ParchmentDeep,
	Lacquer = UITheme.Colors.LacquerLight,
	Gold = UITheme.Colors.Gold,
	GoldPale = UITheme.Colors.GoldPale,
	Shade = UITheme.Colors.Ink,
	Seal = UITheme.Colors.Cinnabar,
	Cream = UITheme.Colors.Text,
}
local SERIF = UITheme.Faces.Serif
local SERIF_BOLD = UITheme.Faces.Title
local SANS_BOLD = UITheme.Faces.Button
local TextSize = UITheme.TextSize

local STAGE_SIZE = Vector2.new(960, 600)
-- A phone's parchment is taller: its body text is drawn larger (see rescale) and still has to hold four lines.
local BOX_SIZE = Vector2.new(800, if Viewport.isPhone() then 220 else 176)
local BOX_BOTTOM = 24
local PORTRAIT = 164
local PORTRAIT_WIDTH = 150
local NAMEPLATE = Vector2.new(260, 38)
local SILHOUETTE_INK = Color3.fromRGB(16, 12, 14)
local TYPE_SPEED = 38 -- graphemes per second
local VS_HOLD = 2.4
local SHADE_TRANSPARENCY = 0.45
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)

type Refs = {
	gui: ScreenGui,
	shade: Frame,
	scale: UIScale,
	vs: CanvasGroup,
	vsAlly: Frame,
	vsEnemy: Frame,
	vsTitle: TextLabel,
	vsSubtitle: TextLabel,
	box: Frame,
	portrait: Frame,
	slot: Frame,
	namePlate: Frame,
	nameLabel: TextLabel,
	body: TextLabel,
	hint: TextLabel,
	banner: TextLabel,
	skip: SkipPlaque.Plaque,
}

local StorylineDialogue = {}

local refs: Refs? = nil
local playing = false
local skipped = false
local typing = false
local typeToken = 0
local advance = Instance.new("BindableEvent")

local function new(className: string, props: { [string]: any }?, parent: Instance?): any
	local instance = Instance.new(className) :: any
	if props then
		for key, value in props do
			instance[key] = value
		end
	end
	if parent then
		instance.Parent = parent
	end
	return instance
end

local function corner(parent: Instance, radius: number?)
	new("UICorner", { CornerRadius = UDim.new(0, radius or 10) }, parent)
end

local function stroke(parent: Instance, color: Color3, thickness: number)
	new("UIStroke", { Color = color, Thickness = thickness, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, parent)
end

local function text(parent: Instance, props: { [string]: any }): TextLabel
	local label = new("TextLabel", {
		BackgroundTransparency = 1,
		TextWrapped = true,
		FontFace = SANS_BOLD,
		TextSize = TextSize.Small,
		TextColor3 = UITheme.textOn("parchment"),
	}, parent)
	for key, value in props do
		(label :: any)[key] = value
	end
	return label
end

local function tween(instance: Instance, goal: { [string]: any })
	TweenService:Create(instance, FADE, goal):Play()
end

-- The 960x600 stage is scaled to fit, which is about 0.63 on a phone. The parchment body and the speaker's
-- nameplate are drawn larger there so they still land at 17px and 15px on screen.
local BODY_MIN_RENDERED = TextSize.Body
local SPEAKER_MIN_RENDERED = TextSize.Caption

local function rescale(ui: Refs)
	local viewport = Viewport.safeSize()
	local scale = math.clamp(math.min(viewport.X / STAGE_SIZE.X, viewport.Y / STAGE_SIZE.Y), 0.5, 1.25)
	ui.scale.Scale = scale
	ui.body.TextSize = math.max(TextSize.Heading, math.ceil(BODY_MIN_RENDERED / scale))
	ui.nameLabel.TextSize = math.max(TextSize.Button, math.ceil(SPEAKER_MIN_RENDERED / scale))
end

local function finishTyping(ui: Refs)
	typeToken += 1
	typing = false
	ui.body.MaxVisibleGraphemes = -1
	ui.hint.Visible = true
end

local function typeText(ui: Refs, line: string)
	typeToken += 1
	local token = typeToken
	typing = true
	ui.body.Text = line
	ui.body.MaxVisibleGraphemes = 0
	ui.hint.Visible = false
	local total = utf8.len(line) or #line
	local start = os.clock()
	while token == typeToken do
		local shown = math.floor((os.clock() - start) * TYPE_SPEED)
		if shown >= total then
			finishTyping(ui)
			return
		end
		ui.body.MaxVisibleGraphemes = shown
		task.wait()
	end
end

local function waitForAdvance(timeout: number?)
	local fired = false
	local connection = advance.Event:Connect(function()
		fired = true
	end)
	local start = os.clock()
	while not fired and not skipped and (timeout == nil or os.clock() - start < timeout) do
		task.wait()
	end
	connection:Disconnect()
end

-- Placeholder portrait: an ink bust in the speaker's colour under their seal glyph.
local function drawSilhouette(holder: Frame, key: string, portrait: StorylineConfig.Portrait, faceLeft: boolean)
	local tint = portrait.tint
	local bust = new("Frame", {
		Name = "Silhouette",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.15,
		BorderSizePixel = 0,
		ClipsDescendants = true,
	}, holder)
	corner(bust, 6)
	new("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(tint:Lerp(C.Parchment, 0.35), tint:Lerp(SILHOUETTE_INK, 0.55)),
	}, bust)
	local dark = tint:Lerp(SILHOUETTE_INK, 0.82)
	local head = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.2),
		Size = UDim2.fromScale(0.34, 0.34),
		BackgroundColor3 = dark,
		BorderSizePixel = 0,
	}, bust)
	new("UIAspectRatioConstraint", { AspectRatio = 1 }, head)
	corner(head, 999)
	local knot = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.11),
		Size = UDim2.fromScale(0.12, 0.12),
		BackgroundColor3 = dark,
		BorderSizePixel = 0,
	}, bust)
	new("UIAspectRatioConstraint", { AspectRatio = 1 }, knot)
	corner(knot, 999)
	local shoulders = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.56),
		Size = UDim2.fromScale(0.86, 0.7),
		BackgroundColor3 = dark,
		BorderSizePixel = 0,
	}, bust)
	new("UICorner", { CornerRadius = UDim.new(0.3, 0) }, shoulders)
	new("Frame", {
		Name = "Lapel",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.fromScale(0.14, 1),
		BackgroundColor3 = tint:Lerp(C.Parchment, 0.25),
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
	}, shoulders)
	local seal: TextLabel = new("TextLabel", {
		Name = "Seal",
		AnchorPoint = Vector2.new(if faceLeft then 0 else 1, 0),
		Position = UDim2.new(if faceLeft then 0 else 1, if faceLeft then 6 else -6, 0, 6),
		Size = UDim2.fromOffset(34, 34),
		BackgroundColor3 = C.Seal,
		BorderSizePixel = 0,
		Text = portrait.glyph,
	}, bust)
	corner(seal, 5)
	UITheme.applyHanzi(seal, TextSize.HanziMin)
	holder:SetAttribute("Portrait", key)
end

local function fillPortrait(holder: Frame, line: Line, faceLeft: boolean)
	holder:ClearAllChildren()
	holder:SetAttribute("Portrait", nil)
	if line.portrait and BossSprites.render(line.portrait, holder, { flipX = faceLeft }) then
		holder:SetAttribute("Portrait", line.portrait)
		return
	end
	local placeholder = if line.portrait then StorylineConfig.Portraits[line.portrait] else nil
	if line.portrait and placeholder then
		drawSilhouette(holder, line.portrait, placeholder, faceLeft)
		return
	end
	-- Hero sprites are for allies and narrators only: a foe without art of their own gets the seal below,
	-- never one of the player's disciples. A code-drawn hero (Lin Mei, and the others in HeroPixelSprites)
	-- is drawn here too, so her dialogue portrait matches the figure on her hero card.
	local spriteId = line.sprite or line.speaker
	local pixelHero = line.side ~= "enemy"
		and HeroSpriteAssets.GetExactKey(spriteId) == nil
		and HeroPixelSprites.has(spriteId)
	local sprite = if line.side == "enemy"
		then nil
		elseif pixelHero then HeroSpriteAssets.CreateHeroFigure(spriteId, line.faction, {
			flipX = faceLeft,
			size = UDim2.fromScale(1, 1),
			parent = holder :: Instance,
		})
		else HeroSpriteAssets.CreateSpriteLabel(spriteId, line.faction, {
			flipX = faceLeft,
			size = UDim2.fromScale(1, 1),
			parent = holder :: Instance,
		})
	if sprite then
		return
	end
	-- No sprite applies: a quiet lacquer seal with the speaker's initial.
	local seal = new("Frame", {
		Size = UDim2.fromScale(0.6, 0.6),
		Position = UDim2.fromScale(0.2, 0.3),
		BackgroundColor3 = C.Lacquer,
	}, holder)
	corner(seal, 999)
	stroke(seal, C.Gold, 2)
	text(seal, {
		Size = UDim2.fromScale(1, 1),
		Text = string.sub(line.speaker, 1, 1),
		FontFace = SERIF_BOLD,
		TextSize = 44,
		TextColor3 = C.GoldPale,
	})
end

local function build(): Refs
	local gui = new("ScreenGui", {
		Name = "StorylineDialogue",
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets,
		DisplayOrder = 18,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Enabled = false,
	})
	local shade = new("Frame", {
		Name = "Shade",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = C.Shade,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	}, gui)
	local catcher: TextButton = new("TextButton", {
		Name = "AdvanceCatcher",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
	}, gui)
	local stage = new("Frame", {
		Name = "Stage",
		Size = UDim2.fromOffset(STAGE_SIZE.X, STAGE_SIZE.Y),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		BackgroundTransparency = 1,
	}, gui)
	local scale = new("UIScale", {}, stage)

	-- VS card: lacquer band, ally sprite left, boss sprite right, seal in the middle.
	local vs: CanvasGroup = new("CanvasGroup", {
		Size = UDim2.fromOffset(760, 330),
		Position = UDim2.fromOffset((STAGE_SIZE.X - 760) / 2, 90),
		BackgroundTransparency = 1,
		GroupTransparency = 1,
		Visible = false,
	}, stage)
	local band = new("Frame", {
		Size = UDim2.new(1, -8, 0, 150),
		Position = UDim2.fromOffset(4, 80),
		BackgroundColor3 = C.Lacquer,
	}, vs)
	corner(band, 6)
	stroke(band, C.Gold, 2)
	local vsAlly = new("Frame", {
		Size = UDim2.fromOffset(230, 230),
		Position = UDim2.fromOffset(40, 10),
		BackgroundTransparency = 1,
	}, vs)
	local vsEnemy = new("Frame", {
		Size = UDim2.fromOffset(230, 230),
		Position = UDim2.fromOffset(490, 10),
		BackgroundTransparency = 1,
	}, vs)
	local seal = new("Frame", {
		Size = UDim2.fromOffset(92, 92),
		Position = UDim2.fromOffset(334, 109),
		BackgroundColor3 = C.Seal,
	}, vs)
	corner(seal, 999)
	stroke(seal, C.Gold, 3)
	text(seal, {
		Size = UDim2.fromScale(1, 1),
		Text = "VS",
		FontFace = SERIF_BOLD,
		TextSize = 34,
		TextColor3 = C.Cream,
	})
	local vsTitle = text(vs, {
		Size = UDim2.new(1, 0, 0, 36),
		Position = UDim2.fromOffset(0, 246),
		FontFace = SERIF_BOLD,
		TextSize = 30,
		TextColor3 = C.Cream,
	})
	local vsSubtitle = text(vs, {
		Size = UDim2.new(1, 0, 0, 24),
		Position = UDim2.fromOffset(0, 286),
		FontFace = SERIF,
		TextSize = 20,
		TextColor3 = C.GoldPale,
	})

	-- Dialogue box: a hanging parchment scroll. The portrait slot stands behind its top roller and the
	-- speaker's crimson nameplate is pinned to the top edge beside it.
	local boxTop = STAGE_SIZE.Y - BOX_BOTTOM - BOX_SIZE.Y
	local boxLeft = (STAGE_SIZE.X - BOX_SIZE.X) / 2
	local slot = new("Frame", {
		Name = "PortraitSlot",
		Size = UDim2.fromOffset(PORTRAIT_WIDTH, PORTRAIT),
		BackgroundColor3 = C.Lacquer,
		BorderSizePixel = 0,
		Visible = false,
	}, stage)
	corner(slot, 6)
	stroke(slot, C.Gold, 2)
	new("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(150, 150, 150)),
	}, slot)
	local portrait = new("Frame", {
		Name = "Portrait",
		Size = UDim2.new(1, -12, 1, -12),
		Position = UDim2.fromOffset(6, 6),
		BackgroundTransparency = 1,
		ClipsDescendants = true,
	}, slot)
	local box = new("Frame", {
		Name = "Scroll",
		Size = UDim2.fromOffset(BOX_SIZE.X, BOX_SIZE.Y),
		Position = UDim2.fromOffset(boxLeft, boxTop),
		BackgroundColor3 = C.Parchment,
		BorderSizePixel = 0,
		Visible = false,
	}, stage)
	MurimFrame.dress(box, { zIndex = 0 })
	local body = text(box, {
		Name = "Body",
		Size = UDim2.new(1, -64, 1, -70),
		Position = UDim2.fromOffset(32, 40),
		FontFace = SERIF,
		TextSize = TextSize.Heading,
		LineHeight = 1.1,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		ZIndex = 2,
	})
	local hint = text(box, {
		Name = "Continue",
		Size = UDim2.fromOffset(28, 24),
		Position = UDim2.new(1, -44, 1, -46),
		Text = "▼",
		TextSize = TextSize.Button,
		TextColor3 = UITheme.textOn("parchment", "soft"),
		Visible = false,
		ZIndex = 2,
	})
	local namePlate = new("Frame", {
		Name = "NamePlate",
		Size = UDim2.fromOffset(NAMEPLATE.X, NAMEPLATE.Y),
		ZIndex = 3,
	}, box)
	MurimFrame.plaque(namePlate)
	local nameLabel = text(namePlate, {
		Name = "Speaker",
		Size = UDim2.new(1, -20, 1, 0),
		Position = UDim2.fromOffset(10, 0),
		FontFace = SERIF_BOLD,
		TextSize = TextSize.Button,
		TextWrapped = false,
		ZIndex = 3,
	})
	MurimFrame.textOn(nameLabel, "dark")

	local banner = text(stage, {
		Name = "Banner",
		Size = UDim2.fromOffset(560, 40),
		Position = UDim2.fromOffset((STAGE_SIZE.X - 560) / 2, boxTop - PORTRAIT - 44),
		BackgroundTransparency = 0,
		BackgroundColor3 = C.Lacquer,
		FontFace = SERIF_BOLD,
		TextSize = 20,
		TextColor3 = C.GoldPale,
		Visible = false,
	})
	corner(banner, 6)
	stroke(banner, C.Gold, 1.5)

	local skip = SkipPlaque.create({
		name = "StorylineSkip",
		displayOrder = gui.DisplayOrder + 1,
		onSkip = function()
			skipped = true
			local current = refs
			if typing and current then
				finishTyping(current)
			end
			advance:Fire()
		end,
	})

	local ui: Refs = {
		gui = gui,
		shade = shade,
		scale = scale,
		vs = vs,
		vsAlly = vsAlly,
		vsEnemy = vsEnemy,
		vsTitle = vsTitle,
		vsSubtitle = vsSubtitle,
		box = box,
		portrait = portrait,
		slot = slot,
		namePlate = namePlate,
		nameLabel = nameLabel,
		body = body,
		hint = hint,
		banner = banner,
		skip = skip,
	}

	catcher.Activated:Connect(function()
		if typing then
			finishTyping(ui)
		else
			advance:Fire()
		end
	end)

	Viewport.onChanged(function()
		rescale(ui)
	end)
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	return ui
end

local function showLine(ui: Refs, line: Line)
	local boxTop = STAGE_SIZE.Y - BOX_BOTTOM - BOX_SIZE.Y
	local boxLeft = (STAGE_SIZE.X - BOX_SIZE.X) / 2
	local narrator = line.side == "narrator"
	local onLeft = line.side == "ally"
	ui.slot.Visible = not narrator
	ui.namePlate.Visible = not narrator
	ui.body.TextXAlignment = if narrator then Enum.TextXAlignment.Center else Enum.TextXAlignment.Left
	ui.body.TextColor3 = UITheme.textOn("parchment", if narrator then "soft" else "base")
	ui.box:SetAttribute("Side", line.side)
	if not narrator then
		fillPortrait(ui.portrait, line, not onLeft)
		ui.slot.Position = if onLeft
			then UDim2.fromOffset(boxLeft + 20, boxTop - PORTRAIT + 10)
			else UDim2.fromOffset(boxLeft + BOX_SIZE.X - PORTRAIT_WIDTH - 20, boxTop - PORTRAIT + 10)
		ui.namePlate.Position = if onLeft
			then UDim2.fromOffset(PORTRAIT_WIDTH + 32, -NAMEPLATE.Y / 2)
			else UDim2.new(1, -PORTRAIT_WIDTH - 32 - NAMEPLATE.X, 0, -NAMEPLATE.Y / 2)
		ui.nameLabel.Text = line.speaker
		ui.nameLabel.TextXAlignment = if onLeft then Enum.TextXAlignment.Left else Enum.TextXAlignment.Right
	end
	task.spawn(typeText, ui, line.text)
end

local function showVersus(ui: Refs, scene: Scene)
	local versus = scene.versus
	if not versus then
		return
	end
	fillPortrait(ui.vsAlly, versus.ally, false)
	fillPortrait(ui.vsEnemy, versus.enemy, true)
	ui.vsTitle.Text = scene.title or ""
	ui.vsSubtitle.Text = scene.subtitle or ""
	ui.vs.GroupTransparency = 1
	ui.vs.Visible = true
	tween(ui.vs, { GroupTransparency = 0 })
	waitForAdvance(VS_HOLD)
	tween(ui.vs, { GroupTransparency = 1 })
	task.wait(FADE.Time)
	ui.vs.Visible = false
end

function StorylineDialogue.isPlaying(): boolean
	return playing
end

function StorylineDialogue.play(scene: Scene): boolean
	while playing do
		task.wait()
	end
	playing = true
	skipped = false
	local ui = refs or build()
	refs = ui
	rescale(ui)
	ui.vs.Visible = false
	ui.box.Visible = false
	ui.slot.Visible = false
	ui.banner.Visible = false
	ui.gui.Enabled = true
	ui.skip.setVisible(true)
	tween(ui.shade, { BackgroundTransparency = SHADE_TRANSPARENCY })

	if not skipped then
		showVersus(ui, scene)
	end
	if scene.banner then
		ui.banner.Text = scene.banner
		ui.banner.Visible = true
	end
	for _, line in scene.lines do
		if skipped then
			break
		end
		ui.box.Visible = true
		showLine(ui, line)
		waitForAdvance()
	end

	typeToken += 1
	typing = false
	ui.skip.setVisible(false)
	tween(ui.shade, { BackgroundTransparency = 1 })
	ui.vs.Visible = false
	ui.box.Visible = false
	ui.slot.Visible = false
	ui.banner.Visible = false
	task.wait(FADE.Time)
	ui.gui.Enabled = false
	playing = false
	return skipped
end

return StorylineDialogue
