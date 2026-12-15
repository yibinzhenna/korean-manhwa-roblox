--!strict

-- Summoning Hall: parchment-and-lacquer screen for 1x / 10x hero summons, the pity thread and results.
-- Display only: every summon is a SummoningAction request; SummoningSync / SummoningResult are the truth.
-- Opens when LocalPlayer.ActivePanel == "SummoningHall" (the Summon button in MurimArenaUI).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local AudioConfig = require(ReplicatedStorage.AudioConfig)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local HeroSpriteAssets = require(ReplicatedStorage.HeroSpriteAssets)
local SummoningConfig = require(ReplicatedStorage.Shared.SummoningConfig)
local SummoningRemotes = require(ReplicatedStorage.Shared.SummoningRemotes)

type Snapshot = SummoningRemotes.Snapshot
type Banner = SummoningRemotes.Banner
type Pull = SummoningRemotes.Pull
type Result = SummoningRemotes.Result
type Notice = SummoningRemotes.Notice

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = SummoningRemotes.getRemote(SummoningRemotes.ACTION)
local syncRemote = SummoningRemotes.getRemote(SummoningRemotes.SYNC)
local resultRemote = SummoningRemotes.getRemote(SummoningRemotes.RESULT)
local Actions = SummoningRemotes.Actions
local PANEL_NAME = SummoningRemotes.PANEL_NAME

local rgb = Color3.fromRGB
local C = {
	Parchment = UITheme.Colors.Parchment,
	ParchmentDeep = UITheme.Colors.ParchmentDeep,
	ParchmentShade = UITheme.Colors.ParchmentShade,
	Lacquer = UITheme.Colors.LacquerLight,
	LacquerDeep = UITheme.Colors.Lacquer,
	Gold = UITheme.Colors.Gold,
	GoldPale = UITheme.Colors.GoldPale,
	Ink = UITheme.Colors.Ink,
	InkSoft = UITheme.Colors.InkSoft,
	Seal = UITheme.Colors.Cinnabar,
	Cream = UITheme.Colors.Text,
	Error = rgb(255, 196, 176),
}
local SERIF = UITheme.Faces.Serif
local SERIF_BOLD = UITheme.Faces.Title
local SANS = UITheme.Faces.Body
local SANS_BOLD = UITheme.Faces.Button

local PANEL_SIZE = Vector2.new(920, 600)
local HEADER_HEIGHT = 54
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local CARD_FADE = TweenInfo.new(0.42, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local RARE_GLOW = TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local CARD_STAGGER = 0.14
local REVEAL_PAUSE = 0.35

local snapshot: Snapshot? = nil
local isOpen = false
local pending = false
local requestToken = 0
local revealing = false
local skipAnimation = false
local revealToken = 0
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

local function corner(parent: Instance, radius: number)
	new("UICorner", { CornerRadius = UDim.new(0, radius) }, parent)
end

local function round(parent: Instance)
	new("UICorner", { CornerRadius = UDim.new(1, 0) }, parent)
end

local function border(parent: Instance, color: Color3, thickness: number, transparency: number?): UIStroke
	return new("UIStroke", {
		Color = color,
		Thickness = thickness,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, parent)
end

-- Crisp dark outline around light text.
local function outline(parent: Instance, thickness: number?)
	new("UIStroke", {
		Color = C.LacquerDeep,
		Thickness = thickness or 1.5,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
	}, parent)
end

local function gradient(parent: Instance, top: Color3, bottom: Color3)
	new("UIGradient", { Color = ColorSequence.new(top, bottom), Rotation = 90 }, parent)
end

local function frame(parent: Instance, props: { [string]: any }): any
	local f = new("Frame", { BorderSizePixel = 0 }, nil)
	for key, value in props do
		f[key] = value
	end
	f.Parent = parent
	return f
end

local function label(parent: Instance, text: string, props: { [string]: any }?): TextLabel
	local l = new("TextLabel", {
		BackgroundTransparency = 1,
		Text = text,
		FontFace = SANS,
		TextSize = 15,
		TextColor3 = C.Ink,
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

local function lacquerButton(parent: Instance, size: UDim2, position: UDim2, onClick: () -> ()): TextButton
	local b = new("TextButton", {
		Text = "",
		AutoButtonColor = true,
		BorderSizePixel = 0,
		BackgroundColor3 = C.Lacquer,
		Size = size,
		Position = position,
	}, parent)
	MurimFrame.button(b)
	local inner = frame(b, {
		Position = UDim2.fromOffset(4, 4),
		Size = UDim2.new(1, -8, 1, -8),
		BackgroundTransparency = 1,
	})
	corner(inner, 4)
	border(inner, C.Gold, 1, 0.55)
	b.Activated:Connect(onClick)
	return b
end

local function formatTime(seconds: number): string
	local whole = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", whole // 60, whole % 60)
end

local function verticalText(text: string): string
	local glyphs = {}
	for _, codepoint in utf8.codes(text) do
		table.insert(glyphs, utf8.char(codepoint))
	end
	return table.concat(glyphs, "\n")
end

local function send(action: string, ...: any)
	actionRemote:FireServer(action, ...)
end

-- Root layout ------------------------------------------------------------------------------------

local screenGui = new("ScreenGui", {
	Name = "SummoningHallUI",
	ResetOnSpawn = false,
	ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets,
	DisplayOrder = 7,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, playerGui)

local panel = new("CanvasGroup", {
	Name = "Panel",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(PANEL_SIZE.X, PANEL_SIZE.Y),
	BackgroundColor3 = C.Parchment,
	GroupTransparency = 1,
	Active = true,
}, screenGui)
local backdrop = PanelRouter.backdrop(screenGui)
corner(panel, 4)
border(panel, C.Lacquer, 3)
MurimFrame.dress(panel, { rollers = false })
local panelScale = new("UIScale", {}, panel)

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
	BackgroundColor3 = C.Lacquer,
	ZIndex = 5,
})
MurimFrame.plaque(header)
frame(header, {
	Position = UDim2.new(0, 0, 1, -2),
	Size = UDim2.new(1, 0, 0, 2),
	BackgroundColor3 = C.Gold,
	ZIndex = 6,
})
local titleLabel = label(header, "召賢殿   SUMMONING HALL", {
	TextXAlignment = Enum.TextXAlignment.Center,
	FontFace = SERIF_BOLD,
	TextSize = 24,
	TextColor3 = C.GoldPale,
	ZIndex = 6,
})
outline(titleLabel, 2)

local closeButton = new("TextButton", {
	Text = UITheme.Glyphs.Close,
	FontFace = SANS_BOLD,
	TextSize = 18,
	TextColor3 = C.GoldPale,
	BackgroundColor3 = C.LacquerDeep,
	AutoButtonColor = true,
	Size = UDim2.fromOffset(36, 36),
	Position = UDim2.new(1, -48, 0, 9),
	ZIndex = 7,
}, header)
MurimFrame.closeSeal(closeButton)
InfoTip.attachBeside(closeButton, "SummoningHall")

local body = frame(panel, {
	Name = "Body",
	Position = UDim2.fromOffset(0, HEADER_HEIGHT),
	Size = UDim2.new(1, 0, 1, -HEADER_HEIGHT),
	BackgroundTransparency = 1,
})

-- Hanging scroll: rates and rules ----------------------------------------------------------------

local SCROLL_WIDTH = 300

local function scrollRod(parent: Instance, y: number)
	local rod = frame(parent, {
		Position = UDim2.fromOffset(-10, y),
		Size = UDim2.new(1, 20, 0, 14),
		BackgroundColor3 = C.LacquerDeep,
		ZIndex = 3,
	})
	round(rod)
	border(rod, C.Gold, 1)
	for _, x in { 0, 1 } do
		local cap = frame(rod, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(x, 0.5),
			Size = UDim2.fromOffset(18, 18),
			BackgroundColor3 = C.Gold,
			ZIndex = 4,
		})
		round(cap)
		border(cap, C.LacquerDeep, 1.5)
	end
end

local scroll = frame(body, {
	Name = "BannerScroll",
	Position = UDim2.fromOffset(34, 22),
	Size = UDim2.fromOffset(SCROLL_WIDTH, 498),
	BackgroundColor3 = C.ParchmentDeep,
})
border(scroll, C.ParchmentShade, 1)
gradient(scroll, C.ParchmentDeep, C.ParchmentShade)
scrollRod(scroll, -7)
scrollRod(scroll, 491)
local scrollMargin = frame(scroll, {
	Position = UDim2.fromOffset(12, 16),
	Size = UDim2.new(1, -24, 1, -32),
	BackgroundTransparency = 1,
})
border(scrollMargin, C.Lacquer, 1, 0.6)

label(scroll, verticalText("招賢令"), {
	Position = UDim2.fromOffset(28, 30),
	Size = UDim2.fromOffset(70, 210),
	FontFace = UITheme.Faces.Hanzi,
	TextSize = 56,
	TextColor3 = C.Lacquer,
	TextXAlignment = Enum.TextXAlignment.Center,
	LineHeight = 0.95,
})
label(scroll, "Edict of Recruitment", {
	Position = UDim2.fromOffset(112, 36),
	Size = UDim2.fromOffset(164, 26),
	FontFace = SERIF_BOLD,
	TextSize = 17,
	TextColor3 = C.Ink,
})
local EDICT_TEXT = "Masters of the jianghu answer when the Hall's seal is pressed. Each Edict calls one hero."
local edictText = label(scroll, EDICT_TEXT, {
	Position = UDim2.fromOffset(112, 64),
	Size = UDim2.fromOffset(164, 126),
	FontFace = SERIF,
	TextSize = 15,
	TextColor3 = C.InkSoft,
	TextYAlignment = Enum.TextYAlignment.Top,
})
local seal = frame(scroll, {
	Position = UDim2.fromOffset(200, 199),
	Size = UDim2.fromOffset(48, 48),
	BackgroundColor3 = C.Seal,
	Rotation = -6,
})
corner(seal, 4)
border(seal, C.Lacquer, 1.5)
local sealGlyph = label(seal, "令", {
	TextXAlignment = Enum.TextXAlignment.Center,
	FontFace = SERIF_BOLD,
	TextSize = 30,
	TextColor3 = C.Cream,
})
UITheme.applyHanzi(sealGlyph, 30)

frame(scroll, {
	Position = UDim2.fromOffset(28, 254),
	Size = UDim2.new(1, -56, 0, 1),
	BackgroundColor3 = C.Lacquer,
	BackgroundTransparency = 0.5,
})
label(scroll, "BASE / 10× FLOOR / PITY", {
	Position = UDim2.fromOffset(28, 262),
	Size = UDim2.new(1, -56, 0, 22),
	FontFace = SANS_BOLD,
	TextSize = 15,
	TextColor3 = C.InkSoft,
})
local rateLabels: { [string]: TextLabel } = {}
for index = #HeroRoster.RarityOrder, 1, -1 do
	local rarityId = HeroRoster.RarityOrder[index]
	local rarity = HeroRoster.Rarities[rarityId]
	local y = 288 + (#HeroRoster.RarityOrder - index) * 30
	local pip = frame(scroll, {
		Position = UDim2.fromOffset(30, y + 6),
		Size = UDim2.fromOffset(14, 14),
		BackgroundColor3 = rarity.color,
		Rotation = 45,
	})
	border(pip, C.LacquerDeep, 1)
	label(scroll, rarity.label, {
		Position = UDim2.fromOffset(56, y),
		Size = UDim2.fromOffset(140, 26),
		FontFace = SERIF_BOLD,
		TextSize = 17,
		TextColor3 = C.Ink,
	})
	rateLabels[rarityId] = label(scroll, "—", {
		Position = UDim2.fromOffset(125, y),
		Size = UDim2.fromOffset(145, 26),
		FontFace = SANS_BOLD,
		TextSize = 15,
		TextColor3 = C.Ink,
		TextXAlignment = Enum.TextXAlignment.Right,
	})
end
local guaranteeText = label(scroll, "", {
	Position = UDim2.fromOffset(28, 408),
	Size = UDim2.new(1, -56, 0, 72),
	FontFace = SERIF,
	TextSize = 15,
	TextColor3 = C.InkSoft,
	TextYAlignment = Enum.TextYAlignment.Top,
})

-- Right column: treasury, pity thread, summon buttons --------------------------------------------

local RIGHT_X = SCROLL_WIDTH + 70
local column = frame(body, {
	Name = "Altar",
	Position = UDim2.fromOffset(RIGHT_X, 18),
	Size = UDim2.new(1, -RIGHT_X - 30, 1, -36),
	BackgroundTransparency = 1,
})

local function section(y: number, height: number, caption: string): Frame
	local box = frame(column, {
		Position = UDim2.fromOffset(0, y),
		Size = UDim2.new(1, 0, 0, height),
		BackgroundColor3 = C.Parchment,
	})
	corner(box, 6)
	border(box, C.Lacquer, 1.5, 0.15)
	local tab = frame(box, {
		Position = UDim2.fromOffset(14, -11),
		Size = UDim2.fromOffset(170, 22),
		BackgroundColor3 = C.Lacquer,
		ZIndex = 2,
	})
	corner(tab, 4)
	border(tab, C.Gold, 1)
	local tabText = label(tab, caption, {
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = SANS_BOLD,
		TextSize = 15,
		TextColor3 = C.GoldPale,
		ZIndex = 3,
	})
	outline(tabText, 1)
	return box
end

local treasury = section(10, 104, "EDICT TREASURY")
local treasurySeal = frame(treasury, {
	Position = UDim2.fromOffset(18, 24),
	Size = UDim2.fromOffset(60, 60),
	BackgroundColor3 = C.Seal,
	Rotation = -4,
})
corner(treasurySeal, 6)
border(treasurySeal, C.Gold, 1.5)
local treasuryGlyph = label(treasurySeal, "令", {
	TextXAlignment = Enum.TextXAlignment.Center,
	FontFace = SERIF_BOLD,
	TextSize = 36,
	TextColor3 = C.Cream,
})
UITheme.applyHanzi(treasuryGlyph, 36)
local edictCount = label(treasury, "—", {
	Position = UDim2.fromOffset(96, 20),
	Size = UDim2.fromOffset(200, 42),
	FontFace = SERIF_BOLD,
	TextSize = 36,
	TextColor3 = C.Ink,
})
label(treasury, "Recruitment Edicts", {
	Position = UDim2.fromOffset(96, 60),
	Size = UDim2.fromOffset(200, 22),
	FontFace = SERIF,
	TextSize = 16,
	TextColor3 = C.InkSoft,
})
local edictTimer = label(treasury, "", {
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -18, 0, 26),
	Size = UDim2.fromOffset(210, 52),
	FontFace = SANS,
	TextSize = 15,
	TextColor3 = C.InkSoft,
	TextXAlignment = Enum.TextXAlignment.Right,
})

local fate = section(140, 120, "THREAD OF FATE")
local pityHeadline = label(fate, "", {
	Position = UDim2.fromOffset(18, 18),
	Size = UDim2.new(1, -36, 0, 26),
	FontFace = SERIF_BOLD,
	TextSize = 18,
	TextColor3 = C.Ink,
})
local pityTrack = frame(fate, {
	Position = UDim2.fromOffset(18, 52),
	Size = UDim2.new(1, -36, 0, 16),
	BackgroundColor3 = C.LacquerDeep,
})
round(pityTrack)
border(pityTrack, C.Gold, 1)
local pityFill = frame(pityTrack, {
	Size = UDim2.fromScale(0, 1),
	BackgroundColor3 = C.Gold,
})
round(pityFill)
gradient(pityFill, C.GoldPale, C.Gold)
local pityCount = label(fate, "", {
	Position = UDim2.fromOffset(18, 76),
	Size = UDim2.new(0.5, -18, 0, 28),
	FontFace = SANS_BOLD,
	TextSize = 15,
	TextColor3 = C.InkSoft,
})
local totalLabel = label(fate, "", {
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -18, 0, 76),
	Size = UDim2.new(0.5, -18, 0, 28),
	FontFace = SANS,
	TextSize = 15,
	TextColor3 = C.InkSoft,
	TextXAlignment = Enum.TextXAlignment.Right,
})

local requestSummon: (number, string?) -> ()
local render: () -> ()

local bannerButton = lacquerButton(column, UDim2.new(1, 0, 0, 44), UDim2.fromOffset(0, 266), function()
	if pending or revealing or not snapshot then
		return
	end
	showLimited = not showLimited
	render()
end)
local bannerCaption = label(bannerButton, "Standard Banner", {
	TextXAlignment = Enum.TextXAlignment.Center,
	FontFace = SANS_BOLD,
	TextSize = 15,
	TextColor3 = C.GoldPale,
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

local function summonButton(x: UDim, count: number, title: string, caption: string): (TextButton, TextLabel)
	local b = lacquerButton(column, UDim2.new(0.5, -10, 0, 80), UDim2.new(x, UDim.new(0, 316)), function()
		local state = snapshot
		local banner = if state then currentBanner(state) else nil
		if available(banner) then
			requestSummon(count, if banner then banner.id else nil)
		end
	end)
	local heading = label(b, title, {
		Position = UDim2.fromOffset(0, 7),
		Size = UDim2.new(1, 0, 0, 34),
		FontFace = SERIF_BOLD,
		TextSize = 26,
		TextColor3 = C.GoldPale,
		TextXAlignment = Enum.TextXAlignment.Center,
	})
	outline(heading, 2)
	local sub = label(b, caption, {
		Position = UDim2.fromOffset(10, 42),
		Size = UDim2.new(1, -20, 0, 30),
		FontFace = SANS_BOLD,
		TextSize = 15,
		TextColor3 = C.Cream,
		TextXAlignment = Enum.TextXAlignment.Center,
	})
	outline(sub, 1)
	return b, sub
end

local singleButton, singleCaption = summonButton(UDim.new(0, 0), SummoningConfig.SINGLE_COUNT, "Summon ×1", "—")
local multiButton, multiCaption = summonButton(UDim.new(0.5, 10), SummoningConfig.MULTI_COUNT, "Summon ×10", "—")

local skipRow = new("TextButton", {
	Name = "SkipAnimation",
	Text = "",
	BackgroundTransparency = 1,
	Position = UDim2.fromOffset(0, 404),
	Size = UDim2.fromOffset(220, 30),
}, column)
local skipBox = frame(skipRow, {
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 2, 0.5, 0),
	Size = UDim2.fromOffset(22, 22),
	BackgroundColor3 = C.Parchment,
})
corner(skipBox, 4)
border(skipBox, C.Lacquer, 1.5)
local skipCheck = frame(skipBox, {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(12, 12),
	BackgroundColor3 = C.Seal,
	Visible = false,
})
corner(skipCheck, 2)
label(skipRow, "Skip Animation", {
	Position = UDim2.fromOffset(34, 0),
	Size = UDim2.new(1, -34, 1, 0),
	FontFace = SERIF_BOLD,
	TextSize = 16,
	TextColor3 = C.Ink,
})

-- 命定 Destined hero: each tap steps to the next hero of the pity tier (then to none). The server stores
-- the choice and applies it; this button only asks and shows what the server reports.
local WISH_NONE = "Destined hero: none"
local wishButton = new("TextButton", {
	Name = "DestinedHero",
	Text = WISH_NONE,
	AutoButtonColor = true,
	BorderSizePixel = 0,
	BackgroundColor3 = C.Parchment,
	Position = UDim2.fromOffset(230, 398),
	Size = UDim2.new(1, -230, 0, 44),
	FontFace = SERIF_BOLD,
	TextSize = 15,
	TextColor3 = C.Ink,
	TextWrapped = true,
}, column)
corner(wishButton, 6)
border(wishButton, C.Lacquer, 1.5, 0.15)

local toast = label(column, "", {
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 0, 1, -4),
	Size = UDim2.new(1, 0, 0, 36),
	BackgroundColor3 = C.Lacquer,
	BackgroundTransparency = 1,
	TextTransparency = 1,
	FontFace = SANS_BOLD,
	TextSize = 15,
	TextColor3 = C.GoldPale,
	TextXAlignment = Enum.TextXAlignment.Center,
	ZIndex = 20,
})
corner(toast, 6)
local toastStroke = border(toast, C.Gold, 1.5, 1)

local function showNotice(notice: Notice)
	noticeToken += 1
	local token = noticeToken
	toast.Text = notice.text
	toast.TextColor3 = if notice.ok then C.GoldPale else C.Error
	toastStroke.Color = if notice.ok then C.Gold else C.Seal
	TweenService:Create(toast, FADE, { BackgroundTransparency = 0.05, TextTransparency = 0 }):Play()
	TweenService:Create(toastStroke, FADE, { Transparency = 0 }):Play()
	task.delay(2.8, function()
		if token == noticeToken then
			TweenService:Create(toast, FADE, { BackgroundTransparency = 1, TextTransparency = 1 }):Play()
			TweenService:Create(toastStroke, FADE, { Transparency = 1 }):Play()
		end
	end)
end

-- Results ----------------------------------------------------------------------------------------

local results = frame(body, {
	Name = "Results",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = C.Parchment,
	Visible = false,
	ZIndex = 30,
})
gradient(results, C.Parchment, C.ParchmentDeep)
local resultsTitle = label(results, "The Edict Is Answered", {
	Position = UDim2.fromOffset(0, 14),
	Size = UDim2.new(1, 0, 0, 34),
	FontFace = SERIF_BOLD,
	TextSize = 26,
	TextColor3 = C.Lacquer,
	TextXAlignment = Enum.TextXAlignment.Center,
	ZIndex = 31,
})
local resultsSubtitle = label(results, "", {
	Position = UDim2.fromOffset(0, 46),
	Size = UDim2.new(1, 0, 0, 22),
	FontFace = SERIF,
	TextSize = 16,
	TextColor3 = C.InkSoft,
	TextXAlignment = Enum.TextXAlignment.Center,
	ZIndex = 31,
})
local CARD_CELL = Vector2.new(156, 188)
local CARD_GAP = Vector2.new(12, 14)
local grid = frame(results, {
	Name = "Grid",
	Position = UDim2.fromOffset(30, 80),
	Size = UDim2.new(1, -60, 0, 392),
	BackgroundTransparency = 1,
	ZIndex = 31,
})
local gridLayout: UIGridLayout = new("UIGridLayout", {
	CellSize = UDim2.fromOffset(CARD_CELL.X, CARD_CELL.Y),
	CellPadding = UDim2.fromOffset(CARD_GAP.X, CARD_GAP.Y),
	FillDirectionMaxCells = 5,
	HorizontalAlignment = Enum.HorizontalAlignment.Center,
	VerticalAlignment = Enum.VerticalAlignment.Center,
	SortOrder = Enum.SortOrder.LayoutOrder,
}, grid)

local function resultsButton(text: string, position: UDim2, onClick: () -> ()): TextButton
	local b = lacquerButton(results, UDim2.fromOffset(200, 44), position, onClick)
	b.AnchorPoint = Vector2.new(0.5, 0)
	b.ZIndex = 32
	local caption = label(b, text, {
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = SERIF_BOLD,
		TextSize = 17,
		TextColor3 = C.GoldPale,
		ZIndex = 33,
	})
	outline(caption, 1.5)
	return b
end

type CardReveal = { group: CanvasGroup, scale: UIScale, glow: UIStroke?, delay: number }
local cardReveals: { CardReveal } = {}

local function clearGrid()
	for _, child in grid:GetChildren() do
		if not child:IsA("UIGridLayout") then
			child:Destroy()
		end
	end
	table.clear(cardReveals)
end

local function buildCard(pull: Pull, index: number): CardReveal?
	local hero = HeroRoster.getHero(pull.heroId)
	local rarity = HeroRoster.Rarities[pull.rarity]
	if not hero or not rarity then
		return nil
	end
	local faction = HeroRoster.Factions[hero.faction]
	local isFine = SummoningConfig.isPityRarity(pull.rarity)

	local group = new("CanvasGroup", {
		Name = `Card{index}`,
		LayoutOrder = index,
		BackgroundColor3 = C.LacquerDeep,
		GroupTransparency = 1,
		ZIndex = 32,
	}, grid)
	corner(group, 5)
	local scale = new("UIScale", { Scale = 0.94 }, group)
	local glow: UIStroke? = nil
	if isFine then
		glow = border(group, C.Gold, 3, 1)
	end

	local sheet = frame(group, {
		Position = UDim2.fromOffset(5, 5),
		Size = UDim2.new(1, -10, 1, -10),
		BackgroundColor3 = C.ParchmentDeep,
		ZIndex = 33,
	})
	corner(sheet, 3)
	gradient(sheet, C.Parchment, C.ParchmentDeep)
	border(sheet, C.Gold, 1, 0.3)

	local band = frame(sheet, { Size = UDim2.new(1, 0, 0, 22), BackgroundColor3 = rarity.color, ZIndex = 34 })
	corner(band, 3)
	local bandText = label(band, string.upper(rarity.label), {
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = SANS_BOLD,
		TextSize = 15,
		TextColor3 = C.Cream,
		ZIndex = 35,
	})
	outline(bandText, 1.2)

	if faction then
		label(sheet, faction.hanzi, {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -2, 0, 22),
			Size = UDim2.fromOffset(92, 92),
			FontFace = UITheme.Faces.Hanzi,
			TextSize = 84,
			TextColor3 = faction.color,
			TextTransparency = 0.82,
			TextXAlignment = Enum.TextXAlignment.Center,
			ZIndex = 34,
		})
	end
	label(sheet, verticalText(hero.chineseName), {
		Position = UDim2.fromOffset(6, 28),
		Size = UDim2.fromOffset(30, 92),
		FontFace = SERIF_BOLD,
		TextSize = 22,
		TextColor3 = C.Lacquer,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Top,
		LineHeight = 0.95,
		ZIndex = 35,
	})
	local sprite = HeroSpriteAssets.CreateHeroFigure(hero.id, hero.faction, {
		anchorPoint = Vector2.new(0.5, 0),
		position = UDim2.new(0.5, 17, 0, 24),
		size = UDim2.fromOffset(64, 64),
		zIndex = 35,
		parent = sheet,
	})
	local textTop = if sprite then 86 else 30
	label(sheet, hero.name, {
		Position = UDim2.fromOffset(40, textTop),
		Size = UDim2.new(1, -46, 0, if sprite then 18 else 40),
		FontFace = SERIF_BOLD,
		TextSize = if sprite then 14 else 15,
		TextColor3 = C.Ink,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextTruncate = if sprite then Enum.TextTruncate.AtEnd else Enum.TextTruncate.None,
		ZIndex = 35,
	})
	label(sheet, hero.title, {
		Position = UDim2.fromOffset(40, if sprite then 103 else 72),
		Size = UDim2.new(1, -46, 0, if sprite then 13 else 34),
		FontFace = SERIF,
		TextSize = if sprite then 11 else 13,
		TextColor3 = C.InkSoft,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextTruncate = if sprite then Enum.TextTruncate.AtEnd else Enum.TextTruncate.None,
		ZIndex = 35,
	})
	if faction then
		label(sheet, faction.short, {
			Position = UDim2.fromOffset(40, if sprite then 115 else 106),
			Size = UDim2.new(1, -46, 0, if sprite then 12 else 16),
			FontFace = SANS_BOLD,
			TextSize = if sprite then 10 else 11,
			TextColor3 = faction.color:Lerp(C.Ink, 0.35),
			ZIndex = 35,
		})
	end

	frame(sheet, {
		Position = UDim2.fromOffset(8, 128),
		Size = UDim2.new(1, -16, 0, 1),
		BackgroundColor3 = C.Lacquer,
		BackgroundTransparency = 0.6,
		ZIndex = 35,
	})

	if pull.isNew then
		local stamp = frame(sheet, {
			Position = UDim2.fromOffset(10, 136),
			Size = UDim2.fromOffset(40, 40),
			BackgroundColor3 = C.Seal,
			Rotation = -6,
			ZIndex = 35,
		})
		corner(stamp, 3)
		border(stamp, C.LacquerDeep, 1)
		local stampGlyph = label(stamp, "新", {
			TextXAlignment = Enum.TextXAlignment.Center,
			FontFace = SERIF_BOLD,
			TextSize = 26,
			TextColor3 = C.Cream,
			ZIndex = 36,
		})
		UITheme.applyHanzi(stampGlyph, 26)
		label(sheet, "New hero", {
			Position = UDim2.fromOffset(58, 141),
			Size = UDim2.new(1, -64, 0, 30),
			FontFace = SERIF_BOLD,
			TextSize = 15,
			TextColor3 = C.Seal,
			ZIndex = 35,
		})
	else
		local shardCost = HeroRoster.getStarUpCost(pull.stars)
		label(sheet, `+{pull.shardsGained} shards`, {
			Position = UDim2.fromOffset(10, 132),
			Size = UDim2.new(1, -20, 0, 18),
			FontFace = SANS_BOLD,
			TextSize = 15,
			TextColor3 = C.Ink,
			ZIndex = 35,
		})
		local track = frame(sheet, {
			Position = UDim2.fromOffset(10, 152),
			Size = UDim2.new(1, -20, 0, 8),
			BackgroundColor3 = C.LacquerDeep,
			ZIndex = 35,
		})
		round(track)
		local ratio = if shardCost then math.clamp(pull.shardsOwned / shardCost, 0, 1) else 1
		local fill = frame(track, { Size = UDim2.fromScale(ratio, 1), BackgroundColor3 = C.Gold, ZIndex = 36 })
		round(fill)
		local status = if not shardCost
			then `{HeroRoster.MAX_STARS}★ max`
			elseif pull.shardsOwned >= shardCost then `{pull.shardsOwned}/{shardCost} · Star Up ready`
			else `{pull.shardsOwned}/{shardCost} to {pull.stars + 1}★`
		label(sheet, status, {
			Position = UDim2.fromOffset(10, 160),
			Size = UDim2.new(1, -20, 0, 16),
			FontFace = SANS,
			TextSize = 15,
			TextColor3 = C.InkSoft,
			ZIndex = 35,
		})
	end

	if pull.pity then
		local fateTag = frame(group, {
			AnchorPoint = Vector2.new(1, 1),
			Position = UDim2.new(1, -8, 1, -4),
			Size = UDim2.fromOffset(46, 16),
			BackgroundColor3 = C.Lacquer,
			ZIndex = 37,
		})
		corner(fateTag, 3)
		border(fateTag, C.Gold, 1)
		local fateText = label(fateTag, "FATE", {
			TextXAlignment = Enum.TextXAlignment.Center,
			FontFace = SANS_BOLD,
			TextSize = 15,
			TextColor3 = C.GoldPale,
			ZIndex = 38,
		})
		outline(fateText, 1)
	end

	return { group = group, scale = scale, glow = glow, delay = REVEAL_PAUSE + (index - 1) * CARD_STAGGER }
end

local function finishReveal()
	revealToken += 1
	for _, card in cardReveals do
		card.group.GroupTransparency = 0
		card.scale.Scale = 1
		local glow = card.glow
		if glow then
			glow.Transparency = 0
		end
	end
	revealing = false
	render()
end

local function playReveal()
	revealToken += 1
	local token = revealToken
	revealing = true
	resultsTitle.TextTransparency = 1
	TweenService:Create(resultsTitle, FADE, { TextTransparency = 0 }):Play()
	local finalDelay = 0
	for _, card in cardReveals do
		finalDelay = math.max(finalDelay, card.delay)
		task.delay(card.delay, function()
			if token ~= revealToken then
				return
			end
			TweenService:Create(card.group, CARD_FADE, { GroupTransparency = 0 }):Play()
			TweenService:Create(card.scale, CARD_FADE, { Scale = 1 }):Play()
			local glow = card.glow
			if glow then
				TweenService:Create(glow, RARE_GLOW, { Transparency = 0 }):Play()
			end
		end)
	end
	task.delay(finalDelay + CARD_FADE.Time, function()
		if token == revealToken then
			revealing = false
			render()
		end
	end)
end

local function showResult(result: Result)
	clearGrid()
	lastResultCount = result.count
	local newCount, fine = 0, 0
	for index, pull in result.pulls do
		local card = buildCard(pull, index)
		if card then
			table.insert(cardReveals, card)
		end
		if pull.isNew then
			newCount += 1
		end
		if SummoningConfig.isPityRarity(pull.rarity) then
			fine += 1
		end
	end
	resultsSubtitle.Text =
		`{#result.pulls} answered · {newCount} new · {fine} {SummoningConfig.PITY_MIN_RARITY} or finer`
	results.Visible = true
	AudioConfig.cue("summon_reveal")
	if skipAnimation then
		finishReveal()
	else
		playReveal()
	end
end

local againButton: TextButton
local returnButton = resultsButton("Return to Hall", UDim2.new(0.5, -110, 1, -62), function()
	if revealing then
		finishReveal()
		return
	end
	results.Visible = false
	clearGrid()
end)
againButton = resultsButton("Summon Again", UDim2.new(0.5, 110, 1, -62), function()
	if revealing then
		finishReveal()
		return
	end
	requestSummon(lastResultCount, lastResultBannerId)
end)
local againCaption = againButton:FindFirstChildOfClass("TextLabel") :: TextLabel

-- Rendering --------------------------------------------------------------------------------------

local function setButtonEnabled(b: TextButton, enabled: boolean)
	b.Active = enabled
	b.AutoButtonColor = enabled
	b.BackgroundTransparency = if enabled then 0 else 0.35
end

render = function()
	local state = snapshot
	local edicts = if state then state.edicts else 0
	edictCount.Text = if state then tostring(edicts) else "—"
	local banner = if state then currentBanner(state) else nil
	local idle = state ~= nil and not pending and not revealing
	local canSummon = idle and available(banner)
	local cost = if banner then banner.costPerPull else math.huge
	bannerCaption.Text = if showLimited
		then "Limited Banner   •   View Standard"
		else "Standard Banner   •   View Limited"
	setButtonEnabled(bannerButton, idle)

	if state and banner then
		local featuredId = if showLimited then banner.featuredHeroId else state.featuredHeroId
		local featured = if featuredId then HeroRoster.getHero(featuredId) else nil
		local share = math.floor(banner.odds.featuredShare * 100 + 0.5)
		edictText.Text = if featured
			then `{featured.name}: {share}% of {featured.rarity} rolls*. Earn Edicts over time or through play.`
			else EDICT_TEXT
		local endsAt = banner.endsAt
		local startsAt = banner.startsAt
		if startsAt and endsAt then
			edictText.Text ..= `\n{os.date("!%d %b", startsAt)}–{os.date("!%d %b", endsAt)} UTC, 00:00`
			if not available(banner) then
				edictText.Text ..= "\nRotation ended"
			end
		end
		for rarityId, rateLabel in rateLabels do
			rateLabel.Text = string.format(
				"%.3g / %.3g / %.3g%%",
				banner.odds.base[rarityId],
				banner.odds.multiFloor[rarityId],
				banner.odds.pity[rarityId]
			)
		end
		guaranteeText.Text = if banner.firstMultiSpread
			then `First 10×: ten distinct heroes, {banner.pityRarity}+. *Favoured share does not apply to this batch or a Legendary Wish.`
			elseif
				showLimited
			then `10×: {banner.multiFloorRarity}+. Limited pity carries to the next rotation. *Remaining heroes split their tier evenly.`
			else `10×: {banner.multiFloorRarity}+. *Remaining heroes split their tier evenly; Legendary pity honours your Wish.`
		local threshold = banner.pityThreshold
		local remaining = math.max(1, threshold - banner.pity)
		pityHeadline.Text = if remaining == 1
			then `Next summon: {banner.pityRarity} or finer, assured`
			else `{banner.pityRarity} or finer assured within {remaining} summons`
		pityCount.Text = `Thread {banner.pity} / {threshold}`
		totalLabel.Text = if showLimited then "Limited thread" else `Summons recorded: {state.totalPulls}`
		local destined = if type(state.wishHeroId) == "string" then HeroRoster.getHero(state.wishHeroId) else nil
		wishButton.Text = if showLimited
			then "Wish applies to Standard only"
			elseif destined then `Destined hero: {destined.name}`
			else WISH_NONE
		TweenService:Create(pityFill, FADE, { Size = UDim2.fromScale(math.clamp(banner.pity / threshold, 0, 1), 1) })
			:Play()
		singleCaption.Text = `{cost} Edict`
		multiCaption.Text = `{cost * SummoningConfig.MULTI_COUNT} Edicts · {if banner.firstMultiSpread
			then banner.pityRarity
			else banner.multiFloorRarity}+ assured`
	elseif state then
		edictText.Text = "No limited rotation is available."
		pityHeadline.Text = "Limited Banner unavailable"
		pityFill.Size = UDim2.fromScale(0, 1)
		pityCount.Text = ""
		totalLabel.Text = ""
		guaranteeText.Text = ""
		wishButton.Text = "Wish applies to Standard only"
		singleCaption.Text = "Unavailable"
		multiCaption.Text = "Unavailable"
		for _, rateLabel in rateLabels do
			rateLabel.Text = "—"
		end
	end

	setButtonEnabled(wishButton, idle and not showLimited)
	setButtonEnabled(singleButton, canSummon and edicts >= cost)
	setButtonEnabled(multiButton, canSummon and edicts >= cost * SummoningConfig.MULTI_COUNT)
	setButtonEnabled(returnButton, not pending)
	local repeatBanner = if not state then nil elseif lastResultBannerId then state.limited else state.standard
	local canRepeat = repeatBanner ~= nil
		and repeatBanner.id == lastResultBannerId
		and available(repeatBanner)
		and edicts >= repeatBanner.costPerPull * lastResultCount
	setButtonEnabled(againButton, revealing or (idle and canRepeat))
	againCaption.Text = if revealing then "Reveal All" else `Summon ×{lastResultCount} Again`
	skipCheck.Visible = skipAnimation
end

local function updateTimer()
	if not snapshot then
		edictTimer.Text = ""
		return
	end
	if not nextEdictAt then
		edictTimer.Text = `Treasury full: Edicts gather\nwhile fewer than {SummoningConfig.ACCRUAL_CAP} remain`
		return
	end
	local remaining = nextEdictAt - os.clock()
	edictTimer.Text =
		`Next Edict in {formatTime(remaining)}\n1 every {SummoningConfig.EDICT_INTERVAL // 60} min, up to {SummoningConfig.ACCRUAL_CAP}`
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
	if open then
		updateScale()
		render()
		updateTimer()
		TweenService:Create(panel, FADE, { GroupTransparency = 0 }):Play()
		send(Actions.Sync)
	else
		if revealing then
			finishReveal()
		end
		TweenService:Create(panel, FADE, { GroupTransparency = 1 }):Play()
	end
end

skipRow.Activated:Connect(function()
	skipAnimation = not skipAnimation
	if skipAnimation and revealing then
		finishReveal()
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
		if isOpen and (not notice.ok or not results.Visible) then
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

-- Phone layout: the 920px hall becomes one 580px column inside the sheet, which only scrolls vertically.
-- The altar (edicts, fate, the two summon plaques) sits on top with the decree scroll under it; an answered
-- edict shows three cards to a row and the panel is exactly as tall as that page.
local PHONE_WIDTH = 580
local PHONE_COLUMN_HEIGHT = 500
local PHONE_RESULT_COLUMNS = 3
local PHONE_GAP = 12

local function layoutPanel(): Vector2
	local phone = Viewport.isPhone()
	local size = PANEL_SIZE
	column.Position = UDim2.fromOffset(if phone then 30 else RIGHT_X, 18)
	column.Size = if phone then UDim2.new(1, -60, 0, PHONE_COLUMN_HEIGHT) else UDim2.new(1, -RIGHT_X - 30, 1, -36)
	scroll.Position = if phone
		then UDim2.fromOffset((PHONE_WIDTH - SCROLL_WIDTH) / 2, 18 + PHONE_COLUMN_HEIGHT + PHONE_GAP)
		else UDim2.fromOffset(34, 22)
	skipRow.Size = UDim2.fromOffset(220, if phone then Viewport.TOUCH_MIN else 30)
	gridLayout.FillDirectionMaxCells = if phone then PHONE_RESULT_COLUMNS else 5
	local gridHeight = 392
	if phone then
		local rows = math.max(1, math.ceil(lastResultCount / PHONE_RESULT_COLUMNS))
		gridHeight = rows * (CARD_CELL.Y + CARD_GAP.Y) - CARD_GAP.Y
		local height = 18 + PHONE_COLUMN_HEIGHT + PHONE_GAP + scroll.Size.Y.Offset + 22
		if results.Visible then
			-- Title and subtitle above the cards, the two 44px plaques under them.
			height = 80 + gridHeight + 86
		end
		size = Vector2.new(PHONE_WIDTH, HEADER_HEIGHT + height)
	end
	grid.Size = UDim2.new(1, -60, 0, gridHeight)
	panel.Size = UDim2.fromOffset(size.X, size.Y)
	return size
end

local sheet = PhoneSheet.attach({
	panel = panel,
	designSize = PANEL_SIZE,
	title = "Summoning Hall",
	scale = panelScale,
	hide = closeButton,
	measure = function(): Vector2
		return layoutPanel()
	end,
	onClose = function()
		PanelRouter.close(PANEL_NAME)
	end,
})
-- The results page and the hall are different heights on a phone.
results:GetPropertyChangedSignal("Visible"):Connect(sheet.refresh)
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
