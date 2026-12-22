--!strict

-- Recruitment Hall (SummoningHall): high-contrast Korean webtoon panel screen for earnable
-- 1x / 10x hero summons, transparent rates/guarantees, separate Standard/Limited pity, and results.
-- Display only: every summon is a SummoningAction request; SummoningSync / SummoningResult are the truth.
-- Opens when LocalPlayer.ActivePanel == "SummoningHall".

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local HeroRoster = require(ReplicatedStorage.HeroRoster)
local HeroSpriteAssets = require(ReplicatedStorage.HeroSpriteAssets)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local RosterPortraits = require(ReplicatedStorage.Shared.RosterPortraits)
local SummoningConfig = require(ReplicatedStorage.Shared.SummoningConfig)
local SummoningRemotes = require(ReplicatedStorage.Shared.SummoningRemotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)
script.Parent:WaitForChild("SummonReveal")
local SummonReveal = require(script.Parent.SummonReveal)
script.Parent:WaitForChild("SummonRevealTimeline")
local SummonRevealTimeline = require(script.Parent.SummonRevealTimeline)

type Snapshot = SummoningRemotes.Snapshot
type Banner = SummoningRemotes.Banner
type Result = SummoningRemotes.Result
type Notice = SummoningRemotes.Notice

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = SummoningRemotes.getRemote(SummoningRemotes.ACTION)
local syncRemote = SummoningRemotes.getRemote(SummoningRemotes.SYNC)
local resultRemote = SummoningRemotes.getRemote(SummoningRemotes.RESULT)
local Actions = SummoningRemotes.Actions
local PANEL_NAME = SummoningRemotes.PANEL_NAME

local WColors = UITheme.Webtoon.Colors
local WFaces = UITheme.Webtoon.Faces
local WSizes = UITheme.Webtoon.Sizes
local WText = UITheme.Webtoon.TextSize
local SUMMON_TITLE = "Recruitment Hall"
local SHELL_BLUE = Color3.fromRGB(13, 27, 48)
local GUIDE_HERO_ID = "char_0001"

local PANEL_SIZE = Vector2.new(920, 600)
local HEADER_HEIGHT = 54
local LEFT_WIDTH = 344
local RIGHT_X = LEFT_WIDTH + 34
local FEATURE_HEIGHT = 170
local BANNER_HEIGHT = 336
local PHONE_MAX_WIDTH = 580
local PHONE_FEATURE_HEIGHT = 136
local PHONE_BANNER_HEIGHT = 368
local PHONE_COLUMN_HEIGHT = 510
local PHONE_GAP = 12
local FADE = TweenInfo.new(UITheme.Webtoon.Motion.FadeDuration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local snapshot: Snapshot? = nil
local isOpen = false
local pending = false
local requestToken = 0
local revealing = false
local skipAnimation = false
local noticeToken = 0
local nextEdictAt: number? = nil
local lastResultCount = SummoningConfig.SINGLE_COUNT
local lastResultBannerId: string? = nil
local showLimited = false

-- Helpers ----------------------------------------------------------------------------------------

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

local function frame(parent: Instance, props: { [string]: any }): Frame
	local f: Frame = new("Frame", { BorderSizePixel = 0 }, nil)
	for key, value in props do
		(f :: any)[key] = value
	end
	f.Parent = parent
	return f
end

local function label(parent: Instance, text: string, props: { [string]: any }?): TextLabel
	local l: TextLabel = new("TextLabel", {
		BackgroundTransparency = 1,
		Text = text,
		FontFace = WFaces.Dialogue,
		TextSize = WText.Caption,
		TextColor3 = WColors.Ink,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		TextWrapped = true,
		Size = UDim2.fromScale(1, 1),
	}, nil)
	if props then
		for key, value in props do
			(l :: any)[key] = value
		end
	end
	l.Parent = parent
	return l
end

local function formatTime(seconds: number): string
	local whole = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", whole // 60, whole % 60)
end

local function formatExpiry(seconds: number): string
	local whole = math.max(0, math.floor(seconds))
	if whole >= 86400 then
		local days = whole // 86400
		local hours = (whole % 86400) // 3600
		return `{days}d {hours}h`
	elseif whole >= 3600 then
		local hours = whole // 3600
		local mins = (whole % 3600) // 60
		return `{hours}h {mins}m`
	end
	return formatTime(whole)
end

local function send(action: string, ...: any)
	actionRemote:FireServer(action, ...)
end

local function setButtonEnabled(b: TextButton, enabled: boolean)
	b.Active = enabled
	b.AutoButtonColor = enabled
	b.BackgroundTransparency = if enabled then 0 else 0.42
end

-- Root layout ------------------------------------------------------------------------------------

local screenGui: ScreenGui = new("ScreenGui", {
	Name = "SummoningHallUI",
	ResetOnSpawn = false,
	ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets,
	DisplayOrder = 7,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, playerGui)

local backdrop = PanelRouter.backdrop(screenGui)

local panel: CanvasGroup = new("CanvasGroup", {
	Name = "Panel",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(PANEL_SIZE.X, PANEL_SIZE.Y),
	GroupTransparency = 1,
	Active = true,
}, screenGui)
WebtoonPanel.dress(panel, {
	surface = "paper",
	borderThickness = WSizes.BorderHeavy,
	borderColor = WColors.SystemCyanDeep,
	radius = WSizes.CornerRadius,
})
panel.BackgroundColor3 = SHELL_BLUE
local panelScale: UIScale = new("UIScale", {}, panel)

local function updateScale()
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	if Viewport.isPhone() then
		panelScale.Scale = 1
		return
	end
	local viewport = camera.ViewportSize
	panelScale.Scale = math.min(1, (viewport.X - 24) / PANEL_SIZE.X, (viewport.Y - 24) / PANEL_SIZE.Y)
end

local header = frame(panel, {
	Name = "Header",
	Size = UDim2.new(1, 0, 0, HEADER_HEIGHT),
	BackgroundColor3 = WColors.SystemCyanDeep,
	ZIndex = 5,
})
frame(header, {
	Name = "ImpactStripe",
	Size = UDim2.new(0, 6, 1, 0),
	BackgroundColor3 = WColors.SystemCyan,
	ZIndex = 6,
})
frame(header, {
	Position = UDim2.new(0, 0, 1, -3),
	Size = UDim2.new(1, 0, 0, 3),
	BackgroundColor3 = WColors.SystemCyan,
	ZIndex = 6,
})
label(header, SUMMON_TITLE, {
	Name = "Title",
	TextXAlignment = Enum.TextXAlignment.Center,
	FontFace = WFaces.Heading,
	TextSize = 24,
	TextColor3 = WColors.TextLight,
	ZIndex = 6,
})

local closeButton: TextButton = new("TextButton", {
	Name = "Close",
	Text = UITheme.Glyphs.Close,
	Size = UDim2.fromOffset(36, 36),
	Position = UDim2.new(1, -46, 0, 9),
	ZIndex = 7,
}, header)
WebtoonPanel.button(closeButton, {
	surface = "dark",
	text = UITheme.Glyphs.Close,
	textSize = WText.Button,
	minTouch = false,
})
InfoTip.attachBeside(closeButton, "SummoningHall")

local body = frame(panel, {
	Name = "Body",
	Position = UDim2.fromOffset(0, HEADER_HEIGHT),
	Size = UDim2.new(1, 0, 1, -HEADER_HEIGHT),
	BackgroundTransparency = 1,
})

-- Featured roster and the guide ------------------------------------------------------------------

local featuredPanel = WebtoonPanel.frame(body, {
	name = "FeaturedRoster",
	surface = "dark" :: WebtoonPanel.Surface,
	borderColor = WColors.SystemCyan,
	position = UDim2.fromOffset(18, 14),
	size = UDim2.fromOffset(LEFT_WIDTH, FEATURE_HEIGHT),
	clipsDescendants = true,
})
featuredPanel.BackgroundColor3 = Color3.fromRGB(19, 43, 73)
new("UIGradient", {
	Rotation = 30,
	Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(105, 158, 231)),
}, featuredPanel)

local featureTag = label(featuredPanel, "STANDARD FEATURE", {
	Name = "FeatureTag",
	Position = UDim2.fromOffset(14, 10),
	Size = UDim2.new(0.56, -16, 0, 20),
	FontFace = WFaces.Caption,
	TextColor3 = WColors.SystemCyan,
})
local featureName = label(featuredPanel, "Loading banner…", {
	Name = "FeaturedHeroName",
	Position = UDim2.fromOffset(14, 33),
	Size = UDim2.new(0.56, -16, 0, 52),
	FontFace = WFaces.Heading,
	TextSize = 24,
	TextColor3 = WColors.TextLight,
	TextYAlignment = Enum.TextYAlignment.Top,
})
local featureDetail = label(featuredPanel, "", {
	Name = "FeaturedHeroDetail",
	Position = UDim2.fromOffset(14, 86),
	Size = UDim2.new(0.56, -16, 0, 46),
	FontFace = WFaces.Caption,
	TextColor3 = WColors.TextLightMuted,
	TextYAlignment = Enum.TextYAlignment.Top,
})
local featureSeries = label(featuredPanel, "", {
	Name = "FeaturedHeroSeries",
	Position = UDim2.fromOffset(14, 132),
	Size = UDim2.new(0.56, -16, 0, 30),
	FontFace = WFaces.Caption,
	TextColor3 = WColors.TextLightMuted,
})

local portraitSlot = frame(featuredPanel, {
	Name = "GuidePortraitSlot",
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -12, 0, 10),
	Size = UDim2.new(0.44, -12, 1, -20),
	BackgroundColor3 = WColors.SystemCyan,
	BackgroundTransparency = 0.86,
	ClipsDescendants = true,
})
local portraitArea = frame(portraitSlot, {
	Size = UDim2.new(1, 0, 1, -24),
	BackgroundTransparency = 1,
})
local guide = assert(RosterPortraits.resolve(GUIDE_HERO_ID), "Recruitment Hall guide must be in the roster")
local guideFigure = HeroSpriteAssets.CreateHeroFigure(GUIDE_HERO_ID, nil, {
	name = "GuideFigure",
	exact = true,
	size = UDim2.fromScale(0.94, 0.94),
	position = UDim2.fromScale(0.5, 1),
})
if guideFigure then
	guideFigure.Parent = portraitArea
end
if guide.image then
	local portrait: ImageLabel = new("ImageLabel", {
		Name = "GuidePortrait",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Image = guide.image,
		ScaleType = Enum.ScaleType.Crop,
		ZIndex = 2,
	}, portraitArea)
	if guideFigure then
		local function refreshPortrait()
			guideFigure.Visible = not portrait.IsLoaded
		end
		portrait:GetPropertyChangedSignal("IsLoaded"):Connect(refreshPortrait)
		refreshPortrait()
	end
end
label(portraitSlot, guide.name, {
	Name = "GuideName",
	Position = UDim2.new(0, 0, 1, -24),
	Size = UDim2.new(1, 0, 0, 24),
	BackgroundColor3 = WColors.CaptionBg,
	BackgroundTransparency = 0,
	FontFace = WFaces.Caption,
	TextColor3 = WColors.TextLight,
	TextXAlignment = Enum.TextXAlignment.Center,
})

-- Banner terms, rates and guarantees ---------------------------------------------------------------

local bannerPanel = WebtoonPanel.frame(body, {
	name = "BannerPanel",
	surface = "paper" :: WebtoonPanel.Surface,
	borderThickness = WSizes.BorderHeavy,
	position = UDim2.fromOffset(18, 14 + FEATURE_HEIGHT + PHONE_GAP),
	size = UDim2.fromOffset(LEFT_WIDTH, BANNER_HEIGHT),
})

local rotationBox = WebtoonPanel.frame(bannerPanel, {
	name = "RotationBox",
	surface = "dark" :: WebtoonPanel.Surface,
	borderThickness = 2,
	borderColor = WColors.Border,
	position = UDim2.fromOffset(12, 12),
	size = UDim2.new(1, -24, 0, 48),
})
local rotationStatus = label(rotationBox, "Always open · Standard hero pool", {
	Name = "RotationStatus",
	Position = UDim2.fromOffset(10, 4),
	Size = UDim2.new(1, -20, 1, -8),
	FontFace = WFaces.Caption,
	TextSize = WText.Caption,
	TextColor3 = WColors.TextLight,
})

local rateDivider = WebtoonPanel.gutterDivider(bannerPanel, {
	name = "RatesDivider",
	thickness = 2,
	color = WColors.Border,
})
rateDivider.Position = UDim2.fromOffset(12, 68)
rateDivider.Size = UDim2.new(1, -24, 0, 2)

label(bannerPanel, "RATES · BASE / 10× FLOOR / PITY", {
	Name = "RatesHeader",
	Position = UDim2.fromOffset(12, 76),
	Size = UDim2.new(1, -24, 0, 22),
	FontFace = WFaces.Caption,
	TextSize = WText.Caption,
	TextColor3 = WColors.InkMuted,
})

local rateLabels: { [string]: TextLabel } = {}
for index = #HeroRoster.RarityOrder, 1, -1 do
	local rarityId = HeroRoster.RarityOrder[index]
	local rarity = HeroRoster.Rarities[rarityId]
	local y = 102 + (#HeroRoster.RarityOrder - index) * 25
	local pip = frame(bannerPanel, {
		Position = UDim2.fromOffset(14, y + 6),
		Size = UDim2.fromOffset(14, 14),
		BackgroundColor3 = rarity.color,
	})
	new("UIStroke", {
		Color = WColors.Border,
		Thickness = 1.5,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, pip)
	label(bannerPanel, rarity.label, {
		Position = UDim2.fromOffset(36, y),
		Size = UDim2.fromOffset(120, 26),
		FontFace = WFaces.Heading,
		TextSize = 16,
		TextColor3 = WColors.Ink,
	})
	rateLabels[rarityId] = label(bannerPanel, "—", {
		Name = `Rate_{rarityId}`,
		Position = UDim2.fromOffset(144, y),
		Size = UDim2.new(1, -156, 0, 26),
		FontFace = WFaces.Action,
		TextSize = WText.Caption,
		TextColor3 = WColors.Ink,
		TextXAlignment = Enum.TextXAlignment.Right,
	})
end

local guaranteeDivider = WebtoonPanel.gutterDivider(bannerPanel, {
	name = "GuaranteeDivider",
	thickness = 2,
	color = WColors.Border,
})
guaranteeDivider.Position = UDim2.fromOffset(12, 207)
guaranteeDivider.Size = UDim2.new(1, -24, 0, 2)

local guaranteeBox = WebtoonPanel.caption(bannerPanel, {
	name = "GuaranteeBox",
	tag = "GUARANTEES",
	text = "",
	surface = "caption",
	accentColor = WColors.SystemCyan,
	position = UDim2.fromOffset(12, 216),
	size = UDim2.new(1, -24, 0, 108),
	textSize = WText.Caption,
})

-- Right column: banner tabs, earned Edicts, pity counter, summon buttons -------------------------

local column = frame(body, {
	Name = "Altar",
	Position = UDim2.fromOffset(RIGHT_X, 14),
	Size = UDim2.new(1, -RIGHT_X - 18, 1, -28),
	BackgroundTransparency = 1,
})

local requestSummon: (number, string?) -> ()
local render: () -> ()

local switcher = frame(column, {
	Name = "BannerSwitcher",
	Position = UDim2.fromOffset(0, 0),
	Size = UDim2.new(1, 0, 0, 44),
	BackgroundTransparency = 1,
})

local standardTab: TextButton = new("TextButton", {
	Name = "StandardTab",
	Position = UDim2.fromOffset(0, 0),
	Size = UDim2.new(0.5, -5, 1, 0),
}, switcher)
WebtoonPanel.button(standardTab, {
	surface = "system",
	text = "Standard",
	textSize = WText.Caption,
	minTouch = false,
})
standardTab.Activated:Connect(function()
	if pending or revealing or not snapshot then
		return
	end
	if showLimited then
		showLimited = false
		render()
	end
end)

local limitedTab: TextButton = new("TextButton", {
	Name = "LimitedTab",
	Position = UDim2.new(0.5, 5, 0, 0),
	Size = UDim2.new(0.5, -5, 1, 0),
}, switcher)
WebtoonPanel.button(limitedTab, {
	surface = "paper",
	text = "Limited",
	textSize = WText.Caption,
	minTouch = false,
})
limitedTab.Activated:Connect(function()
	if pending or revealing or not snapshot then
		return
	end
	if not showLimited then
		showLimited = true
		render()
	end
end)

local function panelSection(name: string, y: number, height: number, headingText: string): (Frame, Frame, TextLabel)
	local box = WebtoonPanel.frame(column, {
		name = name,
		surface = "paper" :: WebtoonPanel.Surface,
		borderThickness = WSizes.BorderHeavy,
		position = UDim2.fromOffset(0, y),
		size = UDim2.new(1, 0, 0, height),
	})
	local bar = frame(box, {
		Name = "Strip",
		Size = UDim2.new(1, 0, 0, 24),
		BackgroundColor3 = WColors.SystemCyanDeep,
		ZIndex = 2,
	})
	local barLabel = label(bar, headingText, {
		Name = "StripLabel",
		Position = UDim2.fromOffset(10, 0),
		Size = UDim2.new(1, -20, 1, 0),
		FontFace = WFaces.Caption,
		TextSize = WText.Tag,
		TextColor3 = WColors.TextLight,
		ZIndex = 3,
	})
	return box, bar, barLabel
end

local treasury = panelSection("EdictsPanel", 56, 104, "RECRUITMENT EDICTS")
frame(treasury, {
	Name = "EdictBadge",
	Position = UDim2.fromOffset(14, 34),
	Size = UDim2.fromOffset(4, 56),
	BackgroundColor3 = WColors.SystemCyanDeep,
})
local edictCount = label(treasury, "—", {
	Name = "EdictCount",
	Position = UDim2.fromOffset(26, 30),
	Size = UDim2.fromOffset(86, 38),
	FontFace = WFaces.Action,
	TextSize = 34,
	TextColor3 = WColors.Ink,
})
label(treasury, "Available", {
	Position = UDim2.fromOffset(26, 68),
	Size = UDim2.fromOffset(86, 22),
	FontFace = WFaces.Dialogue,
	TextSize = WText.Caption,
	TextColor3 = WColors.InkMuted,
})
local edictTimer = label(treasury, "", {
	Name = "NextEdictTimer",
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -14, 0, 30),
	Size = UDim2.new(1, -130, 0, 66),
	FontFace = WFaces.Caption,
	TextSize = WText.Caption,
	TextColor3 = WColors.Ink,
	TextXAlignment = Enum.TextXAlignment.Right,
})

local fate, _, pityStripLabel = panelSection("PityPanel", 172, 122, "STANDARD PITY")
local pityHeadline = label(fate, "", {
	Name = "PityHeadline",
	Position = UDim2.fromOffset(14, 32),
	Size = UDim2.new(1, -28, 0, 26),
	FontFace = WFaces.Heading,
	TextSize = 18,
	TextColor3 = WColors.Ink,
})
local pityTrack = frame(fate, {
	Name = "PityTrack",
	Position = UDim2.fromOffset(14, 64),
	Size = UDim2.new(1, -28, 0, 16),
	BackgroundColor3 = WColors.CaptionBg,
})
new("UIStroke", {
	Color = WColors.Border,
	Thickness = 2,
	ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
}, pityTrack)
local pityFill = frame(pityTrack, {
	Name = "PityFill",
	Size = UDim2.fromScale(0, 1),
	BackgroundColor3 = WColors.SystemCyanDeep,
})
local pityCount = label(fate, "", {
	Name = "PityCount",
	Position = UDim2.fromOffset(14, 88),
	Size = UDim2.new(0.45, -14, 0, 24),
	FontFace = WFaces.Action,
	TextSize = WText.Caption,
	TextColor3 = WColors.Ink,
})
local totalLabel = label(fate, "", {
	Name = "PityScope",
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -14, 0, 88),
	Size = UDim2.new(0.55, -14, 0, 24),
	FontFace = WFaces.Caption,
	TextSize = WText.Caption,
	TextColor3 = WColors.InkMuted,
	TextXAlignment = Enum.TextXAlignment.Right,
})

local function currentBanner(state: Snapshot): Banner?
	if showLimited then
		return state.limited
	end
	return state.standard
end

local function available(banner: Banner?): boolean
	local endsAt = if banner then banner.endsAt else nil
	return banner ~= nil and (not endsAt or Workspace:GetServerTimeNow() < endsAt)
end

local function summonButton(
	name: string,
	x: UDim,
	count: number,
	title: string,
	caption: string,
	surface: WebtoonPanel.Surface
): (TextButton, TextLabel)
	local b: TextButton = new("TextButton", {
		Name = name,
		Text = "",
		Size = UDim2.new(0.5, -6, 0, 84),
		Position = UDim2.new(x, UDim.new(0, 306)),
	}, column)
	WebtoonPanel.button(b, {
		surface = surface,
		text = "",
		borderThickness = WSizes.BorderHeavy,
		minTouch = false,
	})
	b.Activated:Connect(function()
		local state = snapshot
		local banner = if state then currentBanner(state) else nil
		if available(banner) then
			requestSummon(count, if banner then banner.id else nil)
		end
	end)
	label(b, title, {
		Name = "Heading",
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.new(1, -16, 0, 32),
		FontFace = WFaces.Heading,
		TextSize = 24,
		TextColor3 = WColors.TextLight,
		TextXAlignment = Enum.TextXAlignment.Center,
	})
	local sub = label(b, caption, {
		Name = "Caption",
		Position = UDim2.fromOffset(8, 42),
		Size = UDim2.new(1, -16, 0, 34),
		FontFace = WFaces.Caption,
		TextSize = WText.Caption,
		TextColor3 = WColors.TextLight,
		TextXAlignment = Enum.TextXAlignment.Center,
	})
	return b, sub
end

local singleButton, singleCaption =
	summonButton("SingleSummon", UDim.new(0, 0), SummoningConfig.SINGLE_COUNT, "Summon ×1", "—", "dark")
local multiButton, multiCaption =
	summonButton("MultiSummon", UDim.new(0.5, 6), SummoningConfig.MULTI_COUNT, "Summon ×10", "—", "system")

local skipRow: TextButton = new("TextButton", {
	Name = "SkipAnimation",
	Text = "",
	Position = UDim2.fromOffset(0, 402),
	Size = UDim2.fromOffset(176, Viewport.TOUCH_MIN),
}, column)
WebtoonPanel.dress(skipRow, {
	surface = "paper",
	borderThickness = 2,
})
local skipBox = frame(skipRow, {
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 10, 0.5, 0),
	Size = UDim2.fromOffset(22, 22),
	BackgroundColor3 = WColors.PanelPaperShade,
})
new("UIStroke", {
	Color = WColors.Border,
	Thickness = 2,
	ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
}, skipBox)
local skipCheck = frame(skipBox, {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(12, 12),
	BackgroundColor3 = WColors.SystemCyanDeep,
	Visible = false,
})
label(skipRow, "Skip Reveal", {
	Position = UDim2.fromOffset(40, 0),
	Size = UDim2.new(1, -46, 1, 0),
	FontFace = WFaces.Action,
	TextSize = WText.Caption,
	TextColor3 = WColors.Ink,
})

local WISH_NONE = "Wish Target: None"
local wishButton: TextButton = new("TextButton", {
	Name = "DestinedHero",
	Text = WISH_NONE,
	Position = UDim2.fromOffset(186, 402),
	Size = UDim2.new(1, -186, 0, Viewport.TOUCH_MIN),
	TextWrapped = true,
}, column)
WebtoonPanel.button(wishButton, {
	surface = "paper",
	text = WISH_NONE,
	textSize = WText.Caption,
	borderThickness = 2,
	minTouch = false,
})

local toast = label(column, "", {
	Name = "Toast",
	Position = UDim2.fromOffset(0, 458),
	Size = UDim2.new(1, 0, 0, 44),
	BackgroundColor3 = WColors.CaptionBg,
	BackgroundTransparency = 1,
	TextTransparency = 1,
	FontFace = WFaces.Action,
	TextSize = WText.Caption,
	TextColor3 = WColors.CaptionAccent,
	TextXAlignment = Enum.TextXAlignment.Center,
	ZIndex = 20,
})
local toastStroke: UIStroke = new("UIStroke", {
	Color = WColors.CaptionAccent,
	Thickness = 2,
	Transparency = 1,
	ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	LineJoinMode = Enum.LineJoinMode.Miter,
}, toast)

local function showNotice(notice: Notice)
	noticeToken += 1
	local token = noticeToken
	toast.Text = notice.text
	toast.TextColor3 = if notice.ok then WColors.CaptionAccent else WColors.ImpactBright
	toastStroke.Color = if notice.ok then WColors.CaptionAccent else WColors.Impact
	local fadeInfo = WebtoonPanel.tweenInfo()
	TweenService:Create(toast, fadeInfo, { BackgroundTransparency = 0.04, TextTransparency = 0 }):Play()
	TweenService:Create(toastStroke, fadeInfo, { Transparency = 0 }):Play()
	task.delay(2.8, function()
		if token == noticeToken then
			local outInfo = WebtoonPanel.tweenInfo()
			TweenService:Create(toast, outInfo, { BackgroundTransparency = 1, TextTransparency = 1 }):Play()
			TweenService:Create(toastStroke, outInfo, { Transparency = 1 }):Play()
		end
	end)
end

-- Results ----------------------------------------------------------------------------------------

local refreshResults: () -> ()
local reveal = SummonReveal.mount(body, function(playing)
	revealing = playing
	render()
end, function()
	requestSummon(lastResultCount, lastResultBannerId)
end)

local function updateReceipt()
	local state = snapshot
	if not state then
		return
	end
	local isLimitedResult = lastResultBannerId ~= nil
	local resultBanner = if isLimitedResult then state.limited else state.standard
	local bannerName = if isLimitedResult then "Limited Rotation" else "Standard Banner"
	local pityScope = if isLimitedResult then "Limited" else "Standard"
	local cost = if resultBanner
		then resultBanner.costPerPull * lastResultCount
		else SummoningConfig.getCost(lastResultCount)
	local pity = if resultBanner then resultBanner.pity else state.pity
	local threshold = if resultBanner then resultBanner.pityThreshold else state.pityThreshold
	reveal.setReceipt(SummonRevealTimeline.receipt(bannerName, cost, state.edicts, pity, threshold, pityScope))
end

local function showResult(result: Result)
	lastResultCount = result.count
	updateReceipt()
	reveal.present(result, skipAnimation)
	if refreshResults then
		refreshResults()
	end
	local window = panel:FindFirstAncestorWhichIsA("ScrollingFrame")
	if window then
		window.CanvasPosition = Vector2.zero
	end
end

-- Rendering --------------------------------------------------------------------------------------

local function styleTab(tab: TextButton, active: boolean, enabled: boolean)
	local surface: WebtoonPanel.Surface = if active then "system" else "paper"
	WebtoonPanel.dress(tab, {
		surface = surface,
		borderThickness = if active then WSizes.BorderHeavy else 2,
		borderColor = if active then WColors.SystemCyan else WColors.Border,
	})
	tab.TextColor3 = if active then WColors.TextLight else WColors.Ink
	setButtonEnabled(tab, enabled)
end

local function updateRotationText()
	local state = snapshot
	local banner = if state then currentBanner(state) else nil
	if not state or not banner then
		rotationBox.BackgroundColor3 = WColors.CaptionBg
		rotationStatus.TextColor3 = WColors.TextLightMuted
		rotationStatus.Text = if state then "No limited rotation is active." else "Loading banner…"
		return
	end
	local startsAt = banner.startsAt
	local endsAt = banner.endsAt
	if startsAt and endsAt then
		local windowText = `{os.date("!%d %b", startsAt)}–{os.date("!%d %b", endsAt)} UTC (00:00)`
		local remaining = endsAt - Workspace:GetServerTimeNow()
		if remaining > 0 then
			rotationBox.BackgroundColor3 = WColors.SystemCyanDeep
			rotationStatus.TextColor3 = WColors.TextLight
			rotationStatus.Text = `{windowText} · Ends in {formatExpiry(remaining)}`
		else
			rotationBox.BackgroundColor3 = WColors.Impact
			rotationStatus.TextColor3 = WColors.Border
			rotationStatus.Text = `ROTATION ENDED ({windowText}) · Pulls locked`
		end
	else
		rotationBox.BackgroundColor3 = WColors.CaptionBg
		rotationStatus.TextColor3 = WColors.TextLight
		rotationStatus.Text = "Always open · No paid currency required"
	end
end

render = function()
	local state = snapshot
	local edicts = if state then state.edicts else 0
	edictCount.Text = if state then tostring(edicts) else "—"
	local banner = if state then currentBanner(state) else nil
	local idle = state ~= nil and not pending and not revealing
	local bannerOpen = available(banner)
	local canSummon = idle and bannerOpen
	local cost = if banner then banner.costPerPull else math.huge

	local limitedState = if state then state.limited else nil
	if not limitedState then
		limitedTab.Text = "Limited · Unavailable"
	elseif not available(limitedState) then
		limitedTab.Text = "Limited · Ended"
	else
		limitedTab.Text = "Limited"
	end
	styleTab(standardTab, not showLimited, idle)
	styleTab(limitedTab, showLimited, idle)

	if state and banner then
		local featuredId = banner.featuredHeroId or (if not showLimited then state.featuredHeroId else nil)
		local featured = if featuredId then HeroRoster.getHero(featuredId) else nil
		local share = math.floor(banner.odds.featuredShare * 100 + 0.5)
		featureTag.Text = if not showLimited
			then "STANDARD FEATURE"
			elseif bannerOpen then "LIMITED FEATURE"
			else "LIMITED · ENDED"
		featureTag.TextColor3 = if bannerOpen then WColors.SystemCyan else WColors.ImpactBright
		featureName.Text = if featured then featured.name elseif showLimited then "Limited roster" else "Standard roster"
		featureDetail.Text = if featured then `{share}% of {featured.rarity} rolls*` else "Recruit with earned Edicts."
		featureSeries.Text = if featured then featured.series or "" else ""

		for rarityId, rateLabel in rateLabels do
			rateLabel.Text = string.format(
				"%.3g / %.3g / %.3g%%",
				banner.odds.base[rarityId],
				banner.odds.multiFloor[rarityId],
				banner.odds.pity[rarityId]
			)
		end

		if guaranteeBox.tag then
			if banner.firstMultiSpread then
				guaranteeBox.tag.Text = "FIRST STANDARD 10× GUARANTEE"
			elseif showLimited then
				guaranteeBox.tag.Text = "LIMITED 10× & SEPARATE PITY"
			else
				guaranteeBox.tag.Text = "STANDARD 10× & PITY RULES"
			end
		end
		guaranteeBox.text.Text = if banner.firstMultiSpread
			then `First Standard 10×: 10 distinct heroes + at least 1 {banner.pityRarity}+. *Featured share and Wish do not apply to this first 10×.`
			elseif
				showLimited
			then `10× guarantees {banner.multiFloorRarity}+. Separate Limited pity carries to the next rotation. *Other heroes in a tier share evenly.`
			else `10× guarantees {banner.multiFloorRarity}+. Pity at {banner.pityThreshold} honours your Wish hero. *Other heroes in a tier share evenly.`

		local threshold = banner.pityThreshold
		local remaining = math.max(1, threshold - banner.pity)
		pityStripLabel.Text = if showLimited then "LIMITED PITY · SEPARATE COUNTER" else "STANDARD PITY"
		pityHeadline.Text = if remaining == 1
			then `Next pull: {banner.pityRarity}+ guaranteed!`
			else `{banner.pityRarity}+ guaranteed within {remaining} pulls`
		pityCount.Text = `Pity {banner.pity} / {threshold}`
		totalLabel.Text = if showLimited
			then "Carries to next Limited rotation"
			else `Standard pulls: {state.totalPulls}`

		local fillSize = UDim2.fromScale(math.clamp(banner.pity / threshold, 0, 1), 1)
		if WebtoonPanel.isReducedMotion() then
			pityFill.Size = fillSize
		else
			TweenService:Create(pityFill, FADE, { Size = fillSize }):Play()
		end

		local destined = if type(state.wishHeroId) == "string" then HeroRoster.getHero(state.wishHeroId) else nil
		wishButton.Text = if showLimited
			then "Wish: Standard Banner Only"
			elseif destined then `Wish Target: {destined.name}`
			else WISH_NONE

		if not bannerOpen then
			singleCaption.Text = "Rotation ended"
			multiCaption.Text = "Rotation ended"
		else
			singleCaption.Text = if cost == 1 then "1 Edict" else `{cost} Edicts`
			local multiCost = cost * SummoningConfig.MULTI_COUNT
			multiCaption.Text = if banner.firstMultiSpread
				then `{multiCost} Edicts · 1st 10× {banner.pityRarity}+`
				else `{multiCost} Edicts · {banner.multiFloorRarity}+ assured`
		end
	elseif state then
		featureTag.Text = "LIMITED BANNER"
		featureTag.TextColor3 = WColors.ImpactBright
		featureName.Text = "Rotation unavailable"
		featureDetail.Text = "Switch to Standard to recruit."
		featureSeries.Text = ""
		if guaranteeBox.tag then
			guaranteeBox.tag.Text = "LIMITED PITY"
		end
		guaranteeBox.text.Text = "Limited pity is separate from Standard and carries into the next rotation."
		pityStripLabel.Text = "LIMITED PITY · SEPARATE COUNTER"
		pityHeadline.Text = "Limited Rotation unavailable"
		pityFill.Size = UDim2.fromScale(0, 1)
		pityCount.Text = ""
		totalLabel.Text = ""
		wishButton.Text = "Wish: Standard Banner Only"
		singleCaption.Text = "Unavailable"
		multiCaption.Text = "Unavailable"
		for _, rateLabel in rateLabels do
			rateLabel.Text = "—"
		end
	end

	updateRotationText()
	setButtonEnabled(wishButton, idle and not showLimited)
	setButtonEnabled(singleButton, canSummon and edicts >= cost)
	setButtonEnabled(multiButton, canSummon and edicts >= cost * SummoningConfig.MULTI_COUNT)

	local repeatBanner = if not state then nil elseif lastResultBannerId then state.limited else state.standard
	local resultCost = if repeatBanner
		then repeatBanner.costPerPull * lastResultCount
		else SummoningConfig.getCost(lastResultCount)
	local canRepeat = repeatBanner ~= nil
		and repeatBanner.id == lastResultBannerId
		and available(repeatBanner)
		and edicts >= resultCost
	reveal.setActions(not pending, idle and canRepeat, resultCost)
	if reveal.view.Visible then
		updateReceipt()
	end
	skipCheck.Visible = skipAnimation
end

local function updateTimer()
	if not snapshot then
		edictTimer.Text = ""
		return
	end
	if not nextEdictAt then
		edictTimer.Text = `Passive cap full ({SummoningConfig.ACCRUAL_CAP})\nEarn again after spending below the cap`
		return
	end
	local remaining = nextEdictAt - os.clock()
	edictTimer.Text =
		`Next free Edict in {formatTime(remaining)}\n+1 every {SummoningConfig.EDICT_INTERVAL // 60} min (cap {SummoningConfig.ACCRUAL_CAP})`
end

wishButton.Activated:Connect(function()
	local state = snapshot
	if pending or revealing or not state or showLimited then
		return
	end
	send(Actions.Wish, SummoningConfig.nextWish(state.wishHeroId))
end)

requestSummon = function(count: number, bannerId: string?)
	local state = snapshot
	local banner = if not state then nil elseif bannerId then state.limited else state.standard
	if
		pending
		or revealing
		or not state
		or not banner
		or banner.id ~= bannerId
		or not available(banner)
		or state.edicts < banner.costPerPull * count
	then
		return
	end
	pending = true
	requestToken += 1
	local token = requestToken
	render()
	send(Actions.Summon, count, bannerId, state.revision)
	-- Safety net: re-enable if the server never answers (e.g. rate-limited request).
	task.delay(4, function()
		if pending and requestToken == token then
			pending = false
			render()
		end
	end)
end

local function setOpen(open: boolean)
	if open == isOpen then
		return
	end
	isOpen = open
	local fadeInfo = WebtoonPanel.tweenInfo()
	if open then
		updateScale()
		render()
		updateTimer()
		if WebtoonPanel.isReducedMotion() then
			panel.GroupTransparency = 0
		else
			TweenService:Create(panel, fadeInfo, { GroupTransparency = 0 }):Play()
		end
		send(Actions.Sync)
	else
		reveal.finish()
		if WebtoonPanel.isReducedMotion() then
			panel.GroupTransparency = 1
		else
			TweenService:Create(panel, fadeInfo, { GroupTransparency = 1 }):Play()
		end
	end
end

skipRow.Activated:Connect(function()
	skipAnimation = not skipAnimation
	if skipAnimation then
		reveal.finish()
	end
	render()
end)

local camera = Workspace.CurrentCamera
if camera then
	camera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale)
end

syncRemote.OnClientEvent:Connect(function(nextSnapshot: Snapshot, notice: Notice?)
	snapshot = nextSnapshot
	nextEdictAt = if nextSnapshot.nextEdictIn then os.clock() + nextSnapshot.nextEdictIn else nil
	if notice then
		pending = false
		if isOpen and (not notice.ok or not reveal.view.Visible) then
			showNotice(notice)
		end
	end
	render()
	updateTimer()
end)

resultRemote.OnClientEvent:Connect(function(result: Result)
	pending = false
	if isOpen then
		lastResultBannerId = result.bannerId
		showResult(result)
	end
end)

task.spawn(function()
	local requested = false
	while true do
		task.wait(1)
		if isOpen then
			updateTimer()
			updateRotationText()
			local due = nextEdictAt
			local state = snapshot
			local expired = state ~= nil and state.limited ~= nil and not available(state.limited)
			if not requested and (expired or (due and os.clock() >= due + 1)) then
				requested = true
				if expired then
					render()
				end
				send(Actions.Sync)
				task.delay(5, function()
					requested = false
				end)
			end
		end
	end
end)

-- On phones the featured card and recruit controls come before the fine print.
local function layoutPanel(room: Vector2): Vector2
	local phone = Viewport.isPhone()
	local size = PANEL_SIZE
	local phoneWidth = math.min(PHONE_MAX_WIDTH, math.max(1, math.floor(room.X)))
	local pad = 14
	-- On narrow phones, the full Wish name and its Limited banner message need their own row.
	local compactTools = phone and phoneWidth < 420
	local toolLift = if compactTools then Viewport.TOUCH_MIN + 6 else 0
	local controlsHeight = PHONE_COLUMN_HEIGHT + toolLift
	local controlsY = if phone then 14 + PHONE_FEATURE_HEIGHT + PHONE_GAP else 14
	featuredPanel.Position = UDim2.fromOffset(if phone then pad else 18, 14)
	featuredPanel.Size = if phone
		then UDim2.new(1, -pad * 2, 0, PHONE_FEATURE_HEIGHT)
		else UDim2.fromOffset(LEFT_WIDTH, FEATURE_HEIGHT)
	featureName.TextSize = if phone then 22 else 24
	featureSeries.Visible = not phone
	column.Position = UDim2.fromOffset(if phone then pad else RIGHT_X, controlsY)
	column.Size = if phone then UDim2.new(1, -pad * 2, 0, controlsHeight) else UDim2.new(1, -RIGHT_X - 18, 1, -28)
	singleButton.Position = UDim2.fromOffset(0, if phone then 56 else 306)
	multiButton.Position = UDim2.new(0.5, 6, 0, if phone then 56 else 306)
	local toolsY = if phone then 152 else 402
	local touch = Viewport.TOUCH_MIN
	skipRow.Position = UDim2.fromOffset(0, toolsY + toolLift)
	skipRow.Size = if compactTools then UDim2.new(1, 0, 0, touch) else UDim2.fromOffset(176, touch)
	wishButton.Position = UDim2.fromOffset(if compactTools then 0 else 186, toolsY)
	wishButton.Size = UDim2.new(1, if compactTools then 0 else -186, 0, touch)
	treasury.Position = UDim2.fromOffset(0, if phone then 208 + toolLift else 56)
	fate.Position = UDim2.fromOffset(0, if phone then 324 + toolLift else 172)
	toast.Position = UDim2.fromOffset(0, 458 + toolLift)
	local bannerY = if phone then controlsY + controlsHeight + PHONE_GAP else 14 + FEATURE_HEIGHT + PHONE_GAP
	local bannerHeight = if phone then PHONE_BANNER_HEIGHT else BANNER_HEIGHT
	bannerPanel.Position = if phone then UDim2.fromOffset(pad, bannerY) else UDim2.fromOffset(18, bannerY)
	bannerPanel.Size = if phone
		then UDim2.new(1, -pad * 2, 0, bannerHeight)
		else UDim2.fromOffset(LEFT_WIDTH, bannerHeight)
	guaranteeBox.root.Size = UDim2.new(1, -24, 0, if phone then 140 else 108)
	local resultWidth = if phone then phoneWidth else PANEL_SIZE.X
	local resultHeight = reveal.layout(resultWidth, phone)
	if phone then
		local height = bannerY + bannerHeight + 16
		if reveal.view.Visible then
			height = resultHeight
		end
		size = Vector2.new(phoneWidth, HEADER_HEIGHT + height)
	end
	panel.Size = UDim2.fromOffset(size.X, size.Y)
	return size
end

local sheet = PhoneSheet.attach({
	panel = panel,
	designSize = PANEL_SIZE,
	title = SUMMON_TITLE,
	style = "webtoon",
	scale = panelScale,
	hide = closeButton,
	measure = layoutPanel,
	onClose = function()
		PanelRouter.close(PANEL_NAME)
	end,
})

refreshResults = function()
	column.Visible = not reveal.view.Visible
	bannerPanel.Visible = not reveal.view.Visible
	featuredPanel.Visible = not reveal.view.Visible
	if sheet.hosted() then
		sheet.refresh()
	else
		layoutPanel(PANEL_SIZE)
	end
end
reveal.view:GetPropertyChangedSignal("Visible"):Connect(refreshResults)
refreshResults()
send(Actions.Sync)

PanelRouter.register(PANEL_NAME, {
	roots = { backdrop, panel },
	close = { closeButton, backdrop },
	closeDelay = FADE.Time,
	onOpen = function()
		setOpen(true)
	end,
	onClose = function()
		setOpen(false)
	end,
})
