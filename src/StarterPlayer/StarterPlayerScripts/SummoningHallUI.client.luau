--!strict

-- Recruitment Hall (SummoningHall): high-contrast Korean webtoon panel screen for earnable
-- 1x / 10x hero summons, transparent rates/guarantees, separate Standard/Limited pity, and results.
-- Display only: every summon is a SummoningAction request; SummoningSync / SummoningResult are the truth.
-- Opens when LocalPlayer.ActivePanel == "SummoningHall".

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local HeroRoster = require(ReplicatedStorage.HeroRoster)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local OnboardingConfig = require(ReplicatedStorage.Shared.OnboardingConfig)
local RewardFollowUp = require(ReplicatedStorage.Shared.RewardFollowUp)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local RemotesModule = require(ReplicatedStorage.Shared.Remotes)
local RosterPortraits = require(ReplicatedStorage.Shared.RosterPortraits)
local SummonFeedback = require(ReplicatedStorage.Shared.SummonFeedback)
local SummoningConfig = require(ReplicatedStorage.Shared.SummoningConfig)
local SummoningRemotes = require(ReplicatedStorage.Shared.SummoningRemotes)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)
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
type PendingSummon = {
	count: number,
	bannerId: string?,
	requestId: number,
	revision: number,
	showReceipt: boolean,
}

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
local Chrome = UITheme.Webtoon.Chrome
local WText = UITheme.Webtoon.TextSize
local SUMMON_TITLE = "Recruitment Hall"

local PANEL_SIZE = Vector2.new(920, 620)
local HEADER_HEIGHT = 74
local HEADER_TOP = 24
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
local pending: PendingSummon? = nil
local starterAvailable = false
local starterPending = false
local requestToken = 0
local revealing = false
local skipAnimation = false
local noticeToken = 0
local nextEdictAt: number? = nil
local lastResult: Result? = nil
local tryHeroId: string? = nil
local confirmedRevision = 0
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
	b.AutoButtonColor = false
	b.BackgroundTransparency = if enabled then 0 else 0.42
end

local function bindSpring(button: TextButton, tab: boolean)
	if
		not (button.MouseEnter and button.MouseLeave and button.InputBegan and button.InputEnded and button.Destroying)
	then
		return
	end
	local scale: UIScale = new("UIScale", { Name = "PressScale" }, button)
	local hovering = false
	local held: InputObject? = nil
	local motion: Tween? = nil

	local function cancel()
		if motion then
			motion:Cancel()
			motion:Destroy()
			motion = nil
		end
	end

	local function refresh()
		cancel()
		if WebtoonPanel.isReducedMotion() then
			held = nil
			scale.Scale = 1
			return
		end
		if not button.Active then
			held = nil
		end
		-- Banner tabs are 44px tall, so their pressed scale stays at or above 1.
		local rest = if tab then 1.004 else 1
		local target = if held then (if tab then 1 else 0.976) elseif button.Active and hovering then 1.024 else rest
		if scale.Scale == target then
			return
		end
		local info = if held
			then TweenInfo.new(0.065, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
			else TweenInfo.new(0.19, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
		local tween = TweenService:Create(scale, info, { Scale = target })
		motion = tween
		tween:Play()
	end

	button.MouseEnter:Connect(function()
		hovering = true
		refresh()
	end)
	button.MouseLeave:Connect(function()
		hovering = false
		if held and held.UserInputType == Enum.UserInputType.MouseButton1 then
			held = nil
		end
		refresh()
	end)
	button.InputBegan:Connect(function(input)
		if
			button.Active
			and (
				input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch
			)
		then
			held = input
			refresh()
		end
	end)
	button.InputEnded:Connect(function(input)
		if held == input then
			held = nil
			refresh()
		end
	end)
	button:GetPropertyChangedSignal("Active"):Connect(function()
		if not button.Active then
			refresh()
		end
	end)
	local preference = player.GetAttributeChangedSignal and player:GetAttributeChangedSignal("ReduceMotion")
	local preferenceConnection = if preference and preference.Connect then preference:Connect(refresh) else nil
	local setting = GuiService
		and GuiService.GetPropertyChangedSignal
		and GuiService:GetPropertyChangedSignal("ReducedMotionEnabled")
	local settingConnection = if setting and setting.Connect then setting:Connect(refresh) else nil
	button.Destroying:Connect(function()
		cancel()
		if preferenceConnection then
			preferenceConnection:Disconnect()
		end
		if settingConnection then
			settingConnection:Disconnect()
		end
	end)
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
panel.BackgroundTransparency = 1
-- Keep the window's ink stroke and ribbon inside the CanvasGroup's clipping bounds.
local shell = frame(panel, {
	Name = "SummoningWindow",
	Position = UDim2.fromOffset(6, HEADER_TOP),
	Size = UDim2.new(1, -12, 1, -HEADER_TOP - 6),
	BackgroundColor3 = Chrome.NavyPanel,
})
if WebtoonPanel.chunkyFrame then
	WebtoonPanel.chunkyFrame(shell, { fill = Chrome.NavyPanel, bevel = Chrome.GoldBevel })
end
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
	Position = UDim2.fromOffset(6, HEADER_TOP),
	Size = UDim2.new(1, -12, 0, HEADER_HEIGHT - HEADER_TOP),
	BackgroundTransparency = 1,
	ZIndex = 5,
})
if WebtoonPanel.titlePlaque then
	local ribbon = WebtoonPanel.titlePlaque(header, "SUMMON", { width = 240 })
	ribbon.plaque.AnchorPoint = Vector2.new(0, 0.5)
	ribbon.plaque.Position = UDim2.fromOffset(12, 0)
	ribbon.plaque.Size = UDim2.new(1, -124, 0, Chrome.RibbonHeight)
end

local closeButton: TextButton = new("TextButton", {
	Name = "Close",
	Text = UITheme.Glyphs.Close,
	Size = UDim2.fromOffset(Chrome.CloseSize, Chrome.CloseSize),
	Position = UDim2.new(1, -Chrome.CloseSize - 8, 0, 4),
	ZIndex = 7,
}, header)
if WebtoonPanel.chunkyButton then
	WebtoonPanel.chunkyButton(closeButton, { tone = "Crimson", bevel = Chrome.CloseRedHighlight, textSize = 22 })
	closeButton.BackgroundColor3 = Chrome.CloseRed
end
InfoTip.attachBeside(closeButton, "SummoningHall")

local body = frame(panel, {
	Name = "Body",
	Position = UDim2.fromOffset(0, HEADER_HEIGHT),
	Size = UDim2.new(1, 0, 1, -HEADER_HEIGHT),
	BackgroundTransparency = 1,
})

-- Featured roster ------------------------------------------------------------------

local featuredPanel = WebtoonPanel.frame(body, {
	name = "FeaturedRoster",
	surface = "dark" :: WebtoonPanel.Surface,
	borderColor = WColors.SystemCyan,
	position = UDim2.fromOffset(18, 14),
	size = UDim2.fromOffset(LEFT_WIDTH, FEATURE_HEIGHT),
	clipsDescendants = true,
})
if WebtoonPanel.chunkyFrame then
	WebtoonPanel.chunkyFrame(featuredPanel, { fill = Chrome.NavyElevated, bevel = Chrome.IceBevel })
end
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
	Position = UDim2.fromOffset(14, 85),
	Size = UDim2.new(0.56, -16, 0, 28),
	FontFace = WFaces.Caption,
	TextColor3 = WColors.TextLightMuted,
	TextYAlignment = Enum.TextYAlignment.Top,
})
local featureAvailability = label(featuredPanel, "", {
	Name = "FeaturedAvailability",
	Position = UDim2.fromOffset(14, 114),
	Size = UDim2.new(0.56, -16, 0, 18),
	FontFace = WFaces.Caption,
	TextColor3 = WColors.TextLight,
})

local portraitSlot = frame(featuredPanel, {
	Name = "FeaturedPortraitSlot",
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -12, 0, 10),
	Size = UDim2.new(0.44, -12, 1, -20),
	BackgroundColor3 = WColors.PanelDark,
	BackgroundTransparency = 0.25,
	ClipsDescendants = true,
})
new("UICorner", { CornerRadius = UDim.new(0, 13) }, portraitSlot)
new("UIStroke", {
	Color = WColors.SystemCyan,
	Transparency = 0.45,
	Thickness = 1.5,
}, portraitSlot)
local featuredArt: ImageLabel = new("ImageLabel", {
	Name = "FeaturedArtwork",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.new(1, -6, 1, -6),
	Image = "",
	ScaleType = Enum.ScaleType.Fit,
	ResampleMode = Enum.ResamplerMode.Pixelated,
	ZIndex = 2,
}, portraitSlot)

-- Banner terms, rates and guarantees ---------------------------------------------------------------

local bannerPanel = WebtoonPanel.frame(body, {
	name = "BannerPanel",
	surface = "dark" :: WebtoonPanel.Surface,
	borderThickness = WSizes.BorderHeavy,
	position = UDim2.fromOffset(18, 14 + FEATURE_HEIGHT + PHONE_GAP),
	size = UDim2.fromOffset(LEFT_WIDTH, BANNER_HEIGHT),
})

if WebtoonPanel.chunkyFrame then
	WebtoonPanel.chunkyFrame(bannerPanel, { fill = Chrome.NavyElevated, bevel = Chrome.IceBevel })
end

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
	color = Chrome.Ice,
})
rateDivider.Position = UDim2.fromOffset(12, 68)
rateDivider.Size = UDim2.new(1, -24, 0, 2)

label(bannerPanel, "RATES · BASE / 10× FLOOR / PITY", {
	Name = "RatesHeader",
	Position = UDim2.fromOffset(12, 76),
	Size = UDim2.new(1, -24, 0, 22),
	FontFace = WFaces.Caption,
	TextSize = WText.Caption,
	TextColor3 = WColors.TextLightMuted,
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
		Size = UDim2.fromOffset(74, 26),
		FontFace = WFaces.Heading,
		TextSize = 16,
		TextColor3 = Chrome.IceText,
	})
	rateLabels[rarityId] = label(bannerPanel, "—", {
		Name = `Rate_{rarityId}`,
		Position = UDim2.fromOffset(112, y),
		Size = UDim2.new(1, -124, 0, 26),
		FontFace = WFaces.Action,
		TextSize = WText.Caption,
		TextColor3 = Chrome.IceText,
		TextXAlignment = Enum.TextXAlignment.Right,
	})
end

local guaranteeDivider = WebtoonPanel.gutterDivider(bannerPanel, {
	name = "GuaranteeDivider",
	thickness = 2,
	color = Chrome.Ice,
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

-- Right column: banner tabs, earned Tickets, pity counter, summon buttons -------------------------

local column = frame(body, {
	Name = "Altar",
	Position = UDim2.fromOffset(RIGHT_X, 14),
	Size = UDim2.new(1, -RIGHT_X - 18, 1, -28),
	BackgroundTransparency = 1,
})

local requestSummon: (number, string?) -> ()
local requestStarter: () -> ()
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
standardTab.Text = "Standard"

local limitedTab: TextButton = new("TextButton", {
	Name = "LimitedTab",
	Position = UDim2.new(0.5, 5, 0, 0),
	Size = UDim2.new(0.5, -5, 1, 0),
}, switcher)
limitedTab.Text = "Limited"
if WebtoonPanel.chunkyButton then
	for _, tab in { standardTab, limitedTab } do
		WebtoonPanel.chunkyButton(tab, { textSize = WText.Caption })
	end
end

local function panelSection(name: string, y: number, height: number, headingText: string): (Frame, Frame, TextLabel)
	local box = WebtoonPanel.frame(column, {
		name = name,
		surface = "dark" :: WebtoonPanel.Surface,
		borderThickness = WSizes.BorderHeavy,
		position = UDim2.fromOffset(0, y),
		size = UDim2.new(1, 0, 0, height),
	})
	if WebtoonPanel.chunkyFrame then
		WebtoonPanel.chunkyFrame(box, { fill = Chrome.NavyElevated, bevel = Chrome.IceBevel })
	end
	local bar = frame(box, {
		Name = "Strip",
		Position = UDim2.fromOffset(6, 6),
		Size = UDim2.new(1, -12, 0, 20),
		BackgroundColor3 = Chrome.Ice,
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

local treasury = panelSection("EdictsPanel", 56, 104, "SUMMON TICKETS")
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
	TextColor3 = Chrome.IceText,
})
label(treasury, "Available", {
	Position = UDim2.fromOffset(26, 68),
	Size = UDim2.fromOffset(86, 22),
	FontFace = WFaces.Dialogue,
	TextSize = WText.Caption,
	TextColor3 = WColors.TextLightMuted,
})
local edictTimer = label(treasury, "", {
	Name = "NextEdictTimer",
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -14, 0, 30),
	Size = UDim2.new(1, -130, 0, 66),
	FontFace = WFaces.Caption,
	TextSize = WText.Caption,
	TextColor3 = Chrome.IceText,
	TextXAlignment = Enum.TextXAlignment.Right,
})

local fate, _, pityStripLabel = panelSection("PityPanel", 172, 122, "STANDARD PITY")
local pityHeadline = label(fate, "", {
	Name = "PityHeadline",
	Position = UDim2.fromOffset(14, 32),
	Size = UDim2.new(1, -28, 0, 26),
	FontFace = WFaces.Heading,
	TextSize = 18,
	TextColor3 = Chrome.IceText,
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
	TextColor3 = Chrome.IceText,
})
local totalLabel = label(fate, "", {
	Name = "PityScope",
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -14, 0, 88),
	Size = UDim2.new(0.55, -14, 0, 24),
	FontFace = WFaces.Caption,
	TextSize = WText.Caption,
	TextColor3 = WColors.TextLightMuted,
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
	tone: WebtoonPanel.ChunkyTone
): (TextButton, TextLabel)
	local b: TextButton = new("TextButton", {
		Name = name,
		Text = "",
		Size = UDim2.new(0.5, -6, 0, 84),
		Position = UDim2.new(x, UDim.new(0, 306)),
	}, column)
	if WebtoonPanel.chunkyButton then
		WebtoonPanel.chunkyButton(b, { tone = tone })
	end
	local ink = if tone == "Gold" then Chrome.InkOuter else WColors.TextLight
	b.Activated:Connect(function()
		local state = snapshot
		local banner = if state then currentBanner(state) else nil
		if count == SummoningConfig.SINGLE_COUNT and starterAvailable and not showLimited then
			requestStarter()
		elseif available(banner) then
			requestSummon(count, if banner then banner.id else nil)
		end
	end)
	label(b, title, {
		Name = "Heading",
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.new(1, -16, 0, 32),
		FontFace = WFaces.Heading,
		TextSize = 24,
		TextColor3 = ink,
		TextXAlignment = Enum.TextXAlignment.Center,
	})
	local sub = label(b, caption, {
		Name = "Caption",
		Position = UDim2.fromOffset(8, 42),
		Size = UDim2.new(1, -16, 0, 34),
		FontFace = WFaces.Caption,
		TextSize = WText.Caption,
		TextColor3 = ink,
		TextXAlignment = Enum.TextXAlignment.Center,
	})
	return b, sub
end

local singleButton, singleCaption = summonButton(
	"SingleSummon",
	UDim.new(0, 0),
	SummoningConfig.SINGLE_COUNT,
	"Summon ×1",
	"Check again shortly",
	"Ice"
)
local multiButton, multiCaption = summonButton(
	"MultiSummon",
	UDim.new(0.5, 6),
	SummoningConfig.MULTI_COUNT,
	"Summon ×10",
	"Check again shortly",
	"Gold"
)
bindSpring(standardTab, true)
bindSpring(limitedTab, true)
bindSpring(singleButton, false)
bindSpring(multiButton, false)

local skipRow: TextButton = new("TextButton", {
	Name = "SkipAnimation",
	Text = "",
	Position = UDim2.fromOffset(0, 402),
	Size = UDim2.fromOffset(176, Viewport.TOUCH_MIN),
}, column)
if WebtoonPanel.chunkyButton then
	WebtoonPanel.chunkyButton(skipRow, { tone = "Navy" })
end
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
	TextColor3 = Chrome.IceText,
})

local WISH_NONE = "Wish Target: None"
local wishButton: TextButton = new("TextButton", {
	Name = "DestinedHero",
	Text = WISH_NONE,
	Position = UDim2.fromOffset(186, 402),
	Size = UDim2.new(1, -186, 0, Viewport.TOUCH_MIN),
	TextWrapped = true,
}, column)
if WebtoonPanel.chunkyButton then
	WebtoonPanel.chunkyButton(wishButton, { tone = "Navy", textSize = WText.Caption })
end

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
	-- Older server notices still use the currency's former name.
	local text = notice.text:gsub("The Edict went unanswered", "The summon failed")
	text = text:gsub("(%d+) Recruitment Edicts?%f[%W]", function(amount)
		return amount .. (if tonumber(amount) == 1 then " Summon Ticket" else " Summon Tickets")
	end)
	text = text:gsub("%f[%a]Edicts%f[%A]", "Tickets")
	toast.Text = if not notice.ok and RewardFollowUp then RewardFollowUp.summonFailure(text) else text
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
	local result = lastResult
	if result then
		requestSummon(result.count, result.bannerId)
	end
end, function(heroId)
	if not isOpen or pending or revealing or heroId ~= tryHeroId then
		return
	end
	tryHeroId = nil
	PanelRouter.close(PANEL_NAME)
	playerGui:SetAttribute(OnboardingConfig.FIRST_RECRUIT_HERO_INTENT, heroId)
end)

local Milestone = {}
do
	local banner = new("CanvasGroup", {
		Name = "SummonMilestone",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 5),
		Size = UDim2.new(1, -16, 0, 50),
		BackgroundColor3 = WColors.CaptionBg,
		BorderSizePixel = 0,
		Active = false,
		Visible = false,
		ZIndex = 10,
	}, reveal.view) :: CanvasGroup
	new("UICorner", { CornerRadius = UDim.new(0, WSizes.CaptionRadius) }, banner)
	local accent = frame(banner, {
		Size = UDim2.new(0, 4, 1, 0),
		Active = false,
	})
	local tag = label(banner, "", {
		Position = UDim2.fromOffset(14, 3),
		Size = UDim2.new(1, -28, 0, 19),
		FontFace = WFaces.Action,
		TextColor3 = WColors.TextLightMuted,
		Active = false,
	})
	local name = label(banner, "", {
		Position = UDim2.fromOffset(14, 22),
		Size = UDim2.new(1, -28, 0, 25),
		FontFace = WFaces.Heading,
		TextColor3 = WColors.TextLight,
		TextScaled = true,
		Active = false,
	})
	new("UITextSizeConstraint", { MaxTextSize = WText.Heading }, name)

	local showToken = 0
	local tweens: { Tween } = {}

	local function fade(seconds: number, transparency: number)
		local tween = TweenService:Create(banner, TweenInfo.new(seconds), { GroupTransparency = transparency })
		table.insert(tweens, tween)
		tween:Play()
	end

	function Milestone.teardown()
		showToken += 1
		for _, tween in tweens do
			tween:Cancel()
			tween:Destroy()
		end
		table.clear(tweens)
		banner.Visible = false
		banner.GroupTransparency = 0
	end

	function Milestone.show(content: SummonFeedback.Milestone)
		Milestone.teardown()
		local token = showToken
		local motion = SummonFeedback.motionSpec(WebtoonPanel.isReducedMotion())
		tag.Text = content.tag
		accent.BackgroundColor3 = content.accent
		name.Text = content.name
		banner.GroupTransparency = if motion.animated then 1 else 0
		banner.Visible = true
		if motion.animated then
			fade(motion.enterSeconds, 0)
		end
		task.delay(motion.enterSeconds + motion.holdSeconds, function()
			if token ~= showToken then
				return
			end
			if not motion.animated then
				Milestone.teardown()
				return
			end
			fade(motion.exitSeconds, 1)
			task.delay(motion.exitSeconds, function()
				if token ~= showToken then
					return
				end
				Milestone.teardown()
			end)
		end)
	end
end

if WebtoonPanel.chunkyButton then
	local revealTones: { [string]: WebtoonPanel.ChunkyTone } = {
		RevealControl = "Gold",
		ReturnToHall = "Navy",
		SummonAgain = "Ice",
		TryInBattle = "Gold",
	}
	for name, tone in revealTones do
		local button = reveal.view:FindFirstChild(name, true)
		if button and button:IsA("TextButton") then
			WebtoonPanel.chunkyButton(
				button,
				{ tone = tone :: WebtoonPanel.ChunkyTone, textSize = button.TextSize, minTouch = false }
			)
		end
	end
end

-- Listen to the controls so normal reveal completion leaves the callout visible.
for _, buttonName in { "TapToSkip", "RevealControl" } do
	local button = reveal.view:FindFirstChild(buttonName, true)
	if button and button:IsA("GuiButton") then
		button.Activated:Connect(Milestone.teardown)
	end
end

standardTab.Activated:Connect(function()
	if pending or revealing or not snapshot then
		return
	end
	if showLimited then
		Milestone.teardown()
		showLimited = false
		render()
	end
end)

limitedTab.Activated:Connect(function()
	if pending or revealing or not snapshot then
		return
	end
	if not showLimited then
		Milestone.teardown()
		showLimited = true
		render()
	end
end)

local function showResult(result: Result, correlated: boolean)
	Milestone.teardown()
	lastResult = if correlated then result else nil
	tryHeroId = if correlated
		then OnboardingConfig.getFirstFightRecruit(
			result.pulls,
			player:GetAttribute(TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE)
		)
		else nil
	local bannerName = if result.bannerId then "Limited Rotation" else "Standard Banner"
	local receipt = result.receipt
	reveal.setReceipt(
		if receipt
			then SummonRevealTimeline.receipt(
				bannerName,
				receipt.edictsSpent,
				receipt.edictsRemaining,
				receipt.pity,
				receipt.pityThreshold,
				if result.bannerId then "Limited" else "Standard"
			)
			else `{bannerName} · {result.count} confirmed {if result.count == 1 then "pull" else "pulls"}`
	)
	reveal.present(result, skipAnimation, tryHeroId)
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
	tab.BackgroundColor3 = if active then Chrome.Ice else Chrome.Navy
	tab.TextColor3 = if active then Chrome.IceText else WColors.TextLightMuted
	setButtonEnabled(tab, enabled)
end

local function updateRotationText()
	local state = snapshot
	local banner = if state then currentBanner(state) else nil
	if not state or not banner then
		rotationBox.BackgroundColor3 = WColors.CaptionBg
		rotationStatus.TextColor3 = WColors.TextLightMuted
		rotationStatus.Text = if state then "Limited is closed. Pick Standard." else "Loading banner…"
		featureAvailability.Text = if state then "Pick Standard" else ""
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
			featureAvailability.Text = `Ends in {formatExpiry(remaining)}`
			rotationStatus.Text = `{windowText} · {featureAvailability.Text}`
		else
			rotationBox.BackgroundColor3 = WColors.Impact
			rotationStatus.TextColor3 = WColors.Border
			featureAvailability.Text = "Ended · Pick Standard"
			rotationStatus.Text = `Rotation ended · {windowText}`
		end
	else
		rotationBox.BackgroundColor3 = WColors.CaptionBg
		rotationStatus.TextColor3 = WColors.TextLight
		featureAvailability.Text = "Always open"
		rotationStatus.Text = "Standard is always open. Featured fighters rotate weekly."
	end
end

render = function()
	local state = snapshot
	local edicts = if state then state.edicts else 0
	edictCount.Text = if state then tostring(edicts) else "—"
	local banner = if state then currentBanner(state) else nil
	local idle = state ~= nil
		and state.revision >= confirmedRevision
		and not pending
		and not starterPending
		and not revealing
	local bannerOpen = available(banner)
	local featureId = if banner
		then banner.featuredHeroId or (if not showLimited and state then state.featuredHeroId else nil)
		else nil
	local portrait = if featureId then RosterPortraits.resolve(featureId) else nil
	local image = if portrait then portrait.image or "" else ""
	if featuredArt.Image ~= image then
		featuredArt.Image = image
	end
	portraitSlot.Visible = image ~= ""
	local canSummon = idle and bannerOpen
	local cost = if banner then banner.costPerPull else math.huge

	local standardState = if state then state.standard else nil
	standardTab.Text = if standardState
		then `Standard\nPity {standardState.pity}/{standardState.pityThreshold}`
		else "Standard"
	local limitedState = if state then state.limited else nil
	if not state then
		limitedTab.Text = "Limited"
	elseif not limitedState then
		limitedTab.Text = "Limited closed\nPick Standard"
	elseif not available(limitedState) then
		limitedTab.Text = "Limited ended\nPick Standard"
	else
		limitedTab.Text = `Limited\nPity {limitedState.pity}/{limitedState.pityThreshold}`
	end
	styleTab(standardTab, not showLimited, idle)
	styleTab(limitedTab, showLimited, idle)

	if state and banner then
		local featured = if featureId then HeroRoster.getHero(featureId) else nil
		local share = math.floor(banner.odds.featuredShare * 100 + 0.5)
		featureTag.Text = if not showLimited
			then "STANDARD FEATURE"
			elseif bannerOpen then "LIMITED FEATURE"
			else "LIMITED · ENDED"
		featureTag.TextColor3 = if bannerOpen then WColors.SystemCyan else WColors.ImpactBright
		featureName.Text = if featured then featured.name elseif showLimited then "Limited roster" else "Standard roster"
		featureDetail.Text = if featured then `{share}% of {featured.rarity} rolls*` else "Recruit with earned Tickets."

		for rarityId, rateLabel in rateLabels do
			rateLabel.Text = string.format(
				"%.3g%% / %.3g%% / %.3g%%",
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
			then `Start Standard with a 10× to get 10 different fighters and at least one {banner.pityRarity}+. *That batch skips featured weighting and Wish.`
			elseif
				showLimited
			then `10× guarantees {banner.multiFloorRarity}+. Limited pity carries over between Limited rotations.`
			else `10× guarantees {banner.multiFloorRarity}+. A pity-forced {banner.pityRarity} roll uses your Wish when set.`

		local threshold = banner.pityThreshold
		local remaining = math.max(1, threshold - banner.pity)
		pityStripLabel.Text = if showLimited then "LIMITED PITY · SEPARATE COUNTER" else "STANDARD PITY"
		pityHeadline.Text = if not bannerOpen
			then "Progress saved for next rotation"
			elseif remaining == 1 then `Next pull: {banner.pityRarity}+ guaranteed`
			else `{banner.pityRarity}+ within {remaining} pulls`
		pityCount.Text = `Pity {banner.pity} / {threshold}`
		totalLabel.Text = if showLimited
			then "Carries to next Limited rotation"
			else `Standard pulls: {state.totalPulls}`

		pityFill.Size = UDim2.fromScale(math.clamp(banner.pity / threshold, 0, 1), 1)

		local destined = if type(state.wishHeroId) == "string" then HeroRoster.getHero(state.wishHeroId) else nil
		wishButton.Text = if showLimited
			then "Wish: Standard Banner Only"
			elseif destined then `Wish Target: {destined.name}`
			else WISH_NONE

		if not bannerOpen then
			singleCaption.Text = "Ended · Pick Standard"
			multiCaption.Text = "Ended · Pick Standard"
		else
			local singleCost = if cost == 1 then "1 Ticket" else `{cost} Tickets`
			singleCaption.Text = if edicts < cost then `{singleCost}\nWait for {cost - edicts} more` else singleCost
			local multiCost = cost * SummoningConfig.MULTI_COUNT
			multiCaption.Text = if edicts < multiCost
				then `{multiCost} Tickets\nWait for {multiCost - edicts} more`
				elseif banner.firstMultiSpread then `{multiCost} Tickets\n1st batch: {banner.pityRarity}+`
				else `{multiCost} Tickets\n{banner.multiFloorRarity}+ assured`
		end
	elseif state then
		featureTag.Text = "LIMITED BANNER"
		featureTag.TextColor3 = WColors.ImpactBright
		featureName.Text = "Limited closed"
		featureDetail.Text = "Switch to Standard to recruit."
		if guaranteeBox.tag then
			guaranteeBox.tag.Text = "LIMITED PITY"
		end
		guaranteeBox.text.Text = "Limited pity is separate from Standard and carries into the next rotation."
		pityStripLabel.Text = "LIMITED PITY · SEPARATE COUNTER"
		pityHeadline.Text = "Pick Standard to summon"
		pityFill.Size = UDim2.fromScale(0, 1)
		pityCount.Text = ""
		totalLabel.Text = ""
		wishButton.Text = "Pick Standard to set a wish"
		singleCaption.Text = "Pick Standard"
		multiCaption.Text = "Pick Standard"
		for _, rateLabel in rateLabels do
			rateLabel.Text = "—"
		end
	end

	updateRotationText()
	setButtonEnabled(wishButton, idle and not showLimited)
	local showStarter = starterAvailable and not showLimited
	local heading = singleButton:FindFirstChild("Heading")
	if heading and heading:IsA("TextLabel") then
		heading.Text = if showStarter then "Starter Pack" else "Summon ×1"
	end
	if showStarter then
		singleCaption.Text = if starterPending then "Claiming…" else "Free · One time"
	end
	setButtonEnabled(singleButton, idle and (showStarter or (bannerOpen and edicts >= cost)))
	setButtonEnabled(multiButton, canSummon and edicts >= cost * SummoningConfig.MULTI_COUNT)

	local result = lastResult
	local repeatBanner = if not state or not result
		then nil
		elseif result.bannerId then state.limited
		else state.standard
	local canQuote = result ~= nil
		and repeatBanner ~= nil
		and repeatBanner.id == result.bannerId
		and available(repeatBanner)
	local resultCost = if canQuote and repeatBanner and result then repeatBanner.costPerPull * result.count else 0
	reveal.setActions(not pending, idle and canQuote and edicts >= resultCost, resultCost)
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
		`Next free Ticket in {formatTime(remaining)}\n+1 every {SummoningConfig.EDICT_INTERVAL // 60} min (cap {SummoningConfig.ACCRUAL_CAP})`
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
		not isOpen
		or pending
		or starterPending
		or revealing
		or not state
		or state.revision < confirmedRevision
		or not banner
		or banner.id ~= bannerId
		or not available(banner)
		or state.edicts < banner.costPerPull * count
	then
		return
	end
	Milestone.teardown()
	requestToken = requestToken % SummoningRemotes.MAX_REQUEST_ID + 1
	local request: PendingSummon = {
		count = count,
		bannerId = bannerId,
		requestId = requestToken,
		revision = state.revision,
		showReceipt = true,
	}
	pending = request
	render()
	send(Actions.Summon, count, bannerId, request.revision, request.requestId)
	-- Recover if the server did not answer, for example when the request was rate-limited.
	task.delay(4, function()
		if pending == request then
			pending = nil
			send(Actions.Sync)
			render()
		end
	end)
end

requestStarter = function()
	if pending or starterPending or revealing or not starterAvailable then
		return
	end
	starterPending = true
	render()
	RemotesModule.GetRemote(RemotesModule.RequestTutorialSummon):FireServer()
	task.delay(4, function()
		if starterPending then
			starterPending = false
			render()
		end
	end)
end

RemotesModule.GetRemote(RemotesModule.StateSync).OnClientEvent
	:Connect(function(state: { tutorialSummonClaimed: boolean })
		local availableStarter = state.tutorialSummonClaimed == false
		if not availableStarter then
			starterPending = false
		end
		if starterAvailable ~= availableStarter then
			starterAvailable = availableStarter
			render()
		end
	end)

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
		Milestone.teardown()
		if pending then
			pending.showReceipt = false
		end
		lastResult = nil
		tryHeroId = nil
		reveal.dismiss()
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
		Milestone.teardown()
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
		local belongsToRequest = pending ~= nil and notice.requestId == pending.requestId
		if not notice.ok and belongsToRequest then
			pending = nil
		end
		if
			isOpen
			and (
				if notice.requestId
					then belongsToRequest and not notice.ok
					else not notice.ok or not reveal.view.Visible
			)
		then
			showNotice(notice)
		end
	end
	render()
	updateTimer()
end)

resultRemote.OnClientEvent:Connect(function(result: Result)
	if result.revision then
		confirmedRevision = math.max(confirmedRevision, result.revision)
	end
	local request = pending
	local matches = request ~= nil
		and request.count == result.count
		and request.bannerId == result.bannerId
		and (result.requestId == nil or result.requestId == request.requestId)
		and (result.revision == nil or result.revision == request.revision + 1)
	if request and matches then
		pending = nil
		if isOpen and request.showReceipt then
			showResult(result, result.requestId ~= nil)
			if result.revision == request.revision + 1 then
				local milestone = if SummonFeedback
					then SummonFeedback.pickMilestone(result.requestId ~= nil, result.pulls)
					else nil
				if milestone then
					Milestone.show(milestone)
				end
			end
		end
	elseif isOpen and not request and result.requestId == nil and result.revision == nil then
		-- An older result can be read, with no repeat action or first-recruit handoff.
		showResult(result, false)
	end
	render()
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
	if phone and WebtoonPanel.chunkyButton then
		local sheet = panel:FindFirstAncestor("PhoneSheet")
		local sheetClose = if sheet then sheet:FindFirstChild("SheetClose") else nil
		if sheetClose and sheetClose:IsA("TextButton") and not sheetClose:FindFirstChild("ChunkyInnerBevel") then
			WebtoonPanel.chunkyButton(sheetClose, { tone = "Crimson", bevel = Chrome.CloseRedHighlight, textSize = 22 })
			sheetClose.BackgroundColor3 = Chrome.CloseRed
		end
	end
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
reveal.view:GetPropertyChangedSignal("Visible"):Connect(function()
	if not reveal.view.Visible then
		Milestone.teardown()
	end
	refreshResults()
end)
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
