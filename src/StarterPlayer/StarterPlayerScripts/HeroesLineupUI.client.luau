--!strict

-- Heroes, lineup, detail and archive screens.
-- Fighter upgrades use HeroAction requests and the server's HeroSync snapshot.
-- Opens when LocalPlayer.ActivePanel == "Heroes" (the Heroes medallion in MurimArenaUI's bottom nav).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local RosterPortraits = require(ReplicatedStorage.Shared.RosterPortraits)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)
local AwakeningFeedback = require(ReplicatedStorage.Shared.AwakeningFeedback)
local GoalTracker = require(ReplicatedStorage.Shared.GoalTracker)
local RewardFollowUp = require(ReplicatedStorage.Shared.RewardFollowUp)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local AudioConfig = require(ReplicatedStorage.AudioConfig)
local BondConfig = require(ReplicatedStorage.BondConfig)
local CollectionConfig = require(ReplicatedStorage.Shared.CollectionConfig)
local BeastConfig = require(ReplicatedStorage.Shared.BeastConfig)
local FormationConfig = require(ReplicatedStorage.Shared.FormationConfig)
local LineupPreview = require(ReplicatedStorage.Shared.LineupPreview)
local MeridianConfig = require(ReplicatedStorage.Shared.MeridianConfig)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local HeroLineupRemotes = require(ReplicatedStorage.HeroLineupRemotes)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local HeroSpriteAssets = require(ReplicatedStorage.HeroSpriteAssets)
local HeroUpgradeConfig = require(ReplicatedStorage.HeroUpgradeConfig)
local StoryEconomyNet = require(ReplicatedStorage.Shared.StoryEconomyNet)

type Hero = HeroRoster.Hero
type Snapshot = HeroLineupRemotes.Snapshot
type Notice = HeroLineupRemotes.Notice
type TextSurface = "paper" | "dark"
type TextTone = "base" | "accent" | "soft"

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

-- Fetched in the background (see the end of the file): waiting here would block the whole panel, and the
-- Heroes medallion would light up over nothing, whenever the server is slow to create the remotes.
local actionRemote: RemoteEvent? = nil
local Actions = HeroLineupRemotes.Actions
local EMPTY = HeroLineupRemotes.EMPTY_SLOT
local PANEL_NAME = HeroLineupRemotes.PANEL_NAME

local rgb = Color3.fromRGB
local C = {
	Shell = rgb(221, 240, 250),
	Parchment = UITheme.Webtoon.Colors.PanelPaperShade,
	Paper = UITheme.Webtoon.Colors.PanelPaper,
	Tan = rgb(218, 235, 248),
	TanDeep = rgb(198, 221, 241),
	ParchmentDim = UITheme.Webtoon.Colors.InkMuted,
	Lacquer = UITheme.Webtoon.Colors.PanelDark,
	LacquerSoft = UITheme.Webtoon.Colors.PanelDarkElevated,
	Maroon = UITheme.Webtoon.Colors.PanelDarkElevated,
	Rosewood = UITheme.Webtoon.Colors.Gutter,
	Brass = UITheme.Webtoon.Colors.SystemCyan,
	BrassDark = UITheme.Webtoon.Colors.Border,
	Gold = UITheme.Webtoon.Colors.CaptionAccent,
	GoldPale = rgb(251, 224, 152),
	Crimson = UITheme.Webtoon.Colors.Impact,
	Cinnabar = rgb(177, 37, 55),
	JadeButton = UITheme.Webtoon.Colors.SystemCyanDeep,
	JadeDeep = UITheme.Webtoon.Colors.SystemCyanDeep,
	IndigoDeep = rgb(14, 14, 32),
	Silhouette = UITheme.Webtoon.Colors.Shadow,
	White = UITheme.Webtoon.Colors.TextLight,
	InkLine = UITheme.Webtoon.Colors.Ink,
	RosterDark = rgb(17, 42, 65),
	RosterPaper = rgb(244, 251, 255),
	RosterBorder = rgb(106, 154, 181),
	PortraitLocked = rgb(217, 232, 244),
	ATK = rgb(178, 52, 40),
	HP = rgb(52, 138, 96),
	DEF = rgb(58, 104, 160),
	SPD = rgb(204, 144, 40),
}
local SERIF = UITheme.Webtoon.Faces.Dialogue
local SERIF_BOLD = UITheme.Webtoon.Faces.Heading
local SANS = UITheme.Webtoon.Faces.Caption
local SANS_BOLD = UITheme.Webtoon.Faces.Action
local NUMBERS = UITheme.Webtoon.Faces.Heading
local TS = UITheme.TextSize
local GOLD_HEX = "#F6C844"

local SeriesUI = {
	all = "All Series",
	legacy = "Legacy",
	labels = {
		["The Beginning After the End"] = "TBATE",
		["Omniscient Reader's Viewpoint"] = "ORV",
	} :: { [string]: string },
	colors = {} :: { [string]: Color3 },
}
for _, bond in BondConfig.SeriesBonds do
	SeriesUI.colors[bond.key] = bond.color
end

function SeriesUI.matches(hero: Hero, selection: string): boolean
	if selection == SeriesUI.legacy then
		return hero.series == nil
	end
	return hero.series ~= nil and (selection == SeriesUI.all or hero.series == selection)
end

function SeriesUI.color(series: string?): Color3
	return (series and SeriesUI.colors[series]) or C.RosterBorder
end

local PreviewUI = {
	height = 58,
	selected = nil :: string?,
	hover = nil :: GuiButton?,
	focus = nil :: GuiButton?,
	pending = { serial = 0, entries = {} } :: LineupPreview.PendingState,
	switchingTo = nil :: number?,
}
PreviewUI.space = PreviewUI.height + 8

local PANEL_SIZE = Vector2.new(1000, 620 + PreviewUI.space)
local HEADER_HEIGHT = 52
local PHONE_WIDTH = 648
local Narrow = {
	sectionHeight = 544,
	sectionGap = 12,
	phoneTabLift = Viewport.TOUCH_MIN - 34,
	original = {} :: { [Instance]: { [string]: any } },
	controls = {} :: { GuiObject },
	width = 0,
	bonds = false,
	returnScroll = 0,
	detailHeight = 0,
	desktopDetailExtra = 0,
	activeBondCount = 0,
}

function Narrow.room(): number?
	if Viewport.isPhone() then
		local width = math.floor(PhoneSheet.room().X)
		if width < PHONE_WIDTH then
			return width
		end
	end
	return nil
end

function Narrow.set(object: any, props: { [string]: any })
	local saved = Narrow.original[object]
	if not saved then
		saved = {}
		Narrow.original[object] = saved
	end
	for key, value in props do
		if saved[key] == nil then
			saved[key] = object[key]
		end
		object[key] = value
	end
end

function Narrow.restore()
	for object, props in Narrow.original do
		for key, value in props do
			(object :: any)[key] = value
		end
	end
	table.clear(Narrow.original)
end

local snapshot: Snapshot? = nil
local storyCoins: number? = nil
local storyGems: number? = nil
local isOpen = false
local view = "lineup"
local selectedHeroId: string? = nil
local RecruitFocus = {
	attribute = require(ReplicatedStorage.Shared.OnboardingConfig).RECRUIT_FOCUS_ATTRIBUTE,
	pending = nil :: string?,
}
local selectedSkill = 0
local detailTab = "Upgrade"
local seriesFilter = SeriesUI.all
local searchText = ""
local archiveSearch = ""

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

local function setCorner(parent: Instance, radius: UDim)
	local existing = parent:FindFirstChildOfClass("UICorner")
	local clip = existing or new("UICorner", {}, parent)
	clip.CornerRadius = radius
end

local function corner(parent: Instance, radius: number)
	setCorner(parent, UDim.new(0, radius))
end

local function round(parent: Instance)
	setCorner(parent, UDim.new(0.5, 0))
end

local function stroke(parent: Instance, color: Color3, thickness: number, transparency: number?): UIStroke
	return new("UIStroke", {
		Color = color,
		Thickness = thickness,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		LineJoinMode = Enum.LineJoinMode.Round,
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
	if props.BackgroundColor3 and f.BackgroundTransparency < 1 then
		corner(f, 10)
	end
	f.Parent = parent
	return f
end

-- Labels default to ink on paper. A dark surface takes light text.
local function label(
	parent: Instance,
	text: string,
	props: { [string]: any }?,
	surface: TextSurface?,
	tone: TextTone?
): TextLabel
	local l = new("TextLabel", {
		BackgroundTransparency = 1,
		Text = text,
		FontFace = SANS,
		TextSize = TS.Min,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		TextWrapped = true,
		Size = UDim2.fromScale(1, 1),
	}, nil)
	l.TextColor3 = UITheme.webtoonTextOn(surface or "paper", tone)
	if props then
		for key, value in props do
			(l :: any)[key] = value
		end
	end
	if l.BackgroundTransparency < 1 then
		l.BorderSizePixel = 0
		corner(l, 7)
	end
	l.Parent = parent
	return l
end

local function rim(target: GuiObject, color: Color3, thickness: number)
	for _, child in target:GetChildren() do
		if child:IsA("UIStroke") and child.ApplyStrokeMode == Enum.ApplyStrokeMode.Border then
			child.Color = color
			child.Thickness = thickness
		end
	end
end

local function button(
	parent: Instance,
	text: string,
	color: Color3,
	size: UDim2,
	position: UDim2,
	onClick: () -> ()
): TextButton
	local b = new("TextButton", {
		Text = text,
		FontFace = SANS_BOLD,
		TextSize = TS.Button,
		BackgroundColor3 = color,
		AutoButtonColor = true,
		BorderSizePixel = 0,
		Size = size,
		Position = position,
	}, parent)
	WebtoonPanel.button(b, { surface = "dark", textSize = TS.Button, minTouch = false })
	b.BackgroundColor3 = color
	b.Activated:Connect(onClick)
	return b
end

-- Height of a button in this panel: its desktop height, or the 44px touch minimum on a phone.
local function touch(height: number): number
	return if Viewport.isPhone() then math.max(height, Viewport.TOUCH_MIN) else height
end

local function plaqueTab(parent: Instance, text: string, active: boolean, size: UDim2, onClick: () -> ()): TextButton
	local b = button(parent, text, if active then C.Cinnabar else C.Rosewood, size, UDim2.new(), onClick)
	b.FontFace = SERIF_BOLD
	b.TextSize = TS.Tab
	b.TextColor3 = UITheme.webtoonTextOn("dark", if active then "base" else "soft")
	rim(b, if active then C.Brass else C.BrassDark, if active then 2 else UITheme.Webtoon.Sizes.Border)
	return b
end

local function clear(parent: Instance)
	for _, child in parent:GetChildren() do
		if not child:IsA("UIListLayout") and not child:IsA("UIGridLayout") and not child:IsA("UIPadding") then
			child:Destroy()
		end
	end
end

local function formatNumber(value: number): string
	local text = tostring(math.floor(value))
	local formatted = text:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	if formatted:sub(1, 1) == "," then
		formatted = formatted:sub(2)
	end
	return formatted
end

local function goldNumber(text: string): string
	return `<font color="{GOLD_HEX}">{text}</font>`
end

local function send(action: string, ...: any)
	if actionRemote then
		actionRemote:FireServer(action, ...)
	end
end

local function getHeroState(heroId: string): HeroLineupRemotes.HeroView?
	return if snapshot then snapshot.heroes[heroId] else nil
end

-- 傳功 The level a hero fights at: their own, or the level passed on by the five highest heroes if higher.
local function passedLevel(): number
	local levels = {}
	if snapshot then
		for _, hero in snapshot.heroes do
			table.insert(levels, hero.level)
		end
	end
	return HeroRoster.getPassedLevel(levels)
end

local function fightLevel(state: HeroLineupRemotes.HeroView): number
	return math.max(state.level, passedLevel())
end

local function getActiveTeam(): { string }
	if not snapshot then
		return {}
	end
	return snapshot.teams[snapshot.activeTeam] or {}
end

local function isInTeam(heroId: string): boolean
	return table.find(getActiveTeam(), heroId) ~= nil
end

local function ownedCount(): number
	local count = 0
	if snapshot then
		for _ in snapshot.heroes do
			count += 1
		end
	end
	return count
end

local function totalGold(): number
	local reserve = if snapshot then snapshot.reserveGold else 0
	return (storyCoins or 0) + reserve
end

local function starRow(parent: Instance, stars: number, size: number, props: { [string]: any }?, paper: boolean?): Frame
	local row = frame(parent, { BackgroundTransparency = 1, Size = UDim2.fromOffset(size * 5 + 10, size) })
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 2),
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, row)
	for index = 1, HeroRoster.MAX_STARS do
		local lit = index <= stars
		label(row, "★", {
			Size = UDim2.fromOffset(size, size),
			TextSize = size,
			FontFace = SANS_BOLD,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextColor3 = if lit
				then (if paper then rgb(129, 84, 16) else UITheme.Colors.TextGold)
				else rgb(110, 92, 74),
			TextTransparency = if lit then 0 else 0.3,
			LayoutOrder = index,
		}, "dark")
	end
	if props then
		for key, value in props do
			(row :: any)[key] = value
		end
	end
	return row
end

-- Small lacquer plaque with cream Oswald text.
local function pill(parent: Instance, text: string, color: Color3, width: number, height: number): Frame
	local p = frame(parent, { Size = UDim2.fromOffset(width, height), BackgroundColor3 = color })
	corner(p, 4)
	stroke(p, C.BrassDark, 1, 0.2)
	label(p, text, {
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = NUMBERS,
		TextSize = TS.Badge,
		TextWrapped = false,
	}, "dark")
	return p
end

local function inkRule(parent: Instance, position: UDim2, size: UDim2, vertical: boolean?): Frame
	local rule = WebtoonPanel.gutterDivider(parent, { vertical = vertical, color = C.InkLine })
	rule.Position = position
	rule.Size = size
	return rule
end

-- Layered Murim figure ---------------------------------------------------------------------------
-- Every part is a Frame placed in the square figure's scale space (x, y = centre).

type FigureOptions = { silhouette: boolean? }

local function buildFigure(hero: Hero, options: FigureOptions?): Frame
	local opts: FigureOptions = options or {}
	local silhouette = opts.silhouette == true
	local v = hero.visual
	local function col(color: Color3): Color3
		return if silhouette then C.Silhouette else color
	end

	local root = frame(nil :: any, { Name = "Figure", BackgroundTransparency = 1, ClipsDescendants = false })
	new("UIAspectRatioConstraint", { AspectRatio = 1 }, root)

	local function rect(
		parent: Instance,
		cx: number,
		cy: number,
		w: number,
		h: number,
		color: Color3,
		z: number,
		radius: number?,
		transparency: number?
	): Frame
		local part = frame(parent, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(cx, cy),
			Size = UDim2.fromScale(w, h),
			BackgroundColor3 = color,
			BackgroundTransparency = transparency or 0,
			ZIndex = z,
		})
		if radius then
			new("UICorner", { CornerRadius = UDim.new(radius, 0) }, part)
		end
		return part
	end

	local function circle(
		parent: Instance,
		cx: number,
		cy: number,
		d: number,
		color: Color3,
		z: number,
		transparency: number?
	): Frame
		local part = rect(parent, cx, cy, d, d, color, z, nil, transparency)
		part.SizeConstraint = Enum.SizeConstraint.RelativeXX
		round(part)
		return part
	end

	local function bar(
		parent: Instance,
		x1: number,
		y1: number,
		x2: number,
		y2: number,
		thickness: number,
		color: Color3,
		z: number
	): Frame
		local dx, dy = x2 - x1, y2 - y1
		local part = rect(parent, (x1 + x2) / 2, (y1 + y2) / 2, math.sqrt(dx * dx + dy * dy), thickness, color, z, 1)
		part.Rotation = math.deg(math.atan2(dy, dx))
		return part
	end

	-- Retain the battle figure in the formation and as the hidden Archive silhouette.
	local spriteOptions: HeroSpriteAssets.SpriteOptions = {
		locked = silhouette,
		size = UDim2.fromScale(0.94, 0.94),
		position = UDim2.fromScale(0.5, 0.95),
		zIndex = 2,
		exact = true,
	}
	local sprite: GuiObject? = HeroSpriteAssets.CreateSpriteLabel(hero.id, hero.faction, spriteOptions)
	if not sprite then
		spriteOptions.exact = false
		sprite = HeroSpriteAssets.CreateHeroFigure(hero.id, hero.faction, spriteOptions)
	end
	if sprite then
		if not silhouette then
			circle(root, 0.5, 0.5, 0.78, v.aura, 1, 0.84)
		end
		rect(root, 0.5, 0.94, 0.5, 0.06, C.Silhouette, 1, 1, 0.6)
		sprite.Parent = root
		return root
	end

	-- Aura and ground sit behind the body.
	local aura = circle(root, 0.5, 0.48, 0.8, col(v.aura), 1, if silhouette then 1 else 0.78)
	circle(aura, 0.5, 0.5, 0.72, col(v.aura), 1, if silhouette then 1 else 0.6)
	rect(root, 0.5, 0.94, 0.56, 0.07, C.Silhouette, 1, 1, 0.55)

	local body = frame(root, {
		Name = "Body",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		ZIndex = 2,
	})

	-- Flowing ribbon scarf behind the shoulders.
	local ribbons = frame(body, {
		Name = "Ribbons",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		ZIndex = 1,
	})
	bar(ribbons, 0.38, 0.42, 0.2, 0.58, 0.028, col(v.ribbon), 1)
	bar(ribbons, 0.2, 0.58, 0.12, 0.8, 0.024, col(v.ribbon), 1)
	bar(ribbons, 0.62, 0.42, 0.8, 0.6, 0.028, col(v.ribbon), 1)
	bar(ribbons, 0.8, 0.6, 0.9, 0.78, 0.024, col(v.ribbon), 1)

	-- Hair / hood behind the head.
	if v.headgear == "LongHair" then
		rect(body, 0.5, 0.4, 0.2, 0.3, col(v.hair), 2, 0.4)
	elseif v.headgear == "Hood" then
		circle(body, 0.5, 0.26, 0.25, col(v.trim:Lerp(v.robe, 0.5)), 2)
		rect(body, 0.5, 0.37, 0.24, 0.12, col(v.trim:Lerp(v.robe, 0.5)), 2, 0.3)
	end
	circle(body, 0.5, 0.255, 0.2, col(v.hair), 3)

	-- Legs, skirt and hem.
	rect(body, 0.45, 0.86, 0.06, 0.12, col(v.trim:Lerp(C.Silhouette, 0.5)), 3, 0.3)
	rect(body, 0.55, 0.86, 0.06, 0.12, col(v.trim:Lerp(C.Silhouette, 0.5)), 3, 0.3)
	rect(body, 0.5, 0.71, 0.4, 0.3, col(v.robe), 4, 0.12)
	bar(body, 0.31, 0.84, 0.36, 0.6, 0.06, col(v.robe), 4)
	bar(body, 0.69, 0.84, 0.64, 0.6, 0.06, col(v.robe), 4)
	rect(body, 0.5, 0.855, 0.46, 0.035, col(v.trim), 5, 0.5)
	rect(body, 0.5, 0.7, 0.06, 0.3, col(v.trim), 5, 0.3)

	-- Torso, cross collar and sash.
	rect(body, 0.5, 0.47, 0.32, 0.24, col(v.robe), 5, 0.25)
	bar(body, 0.43, 0.37, 0.535, 0.52, 0.035, col(v.trim), 6)
	bar(body, 0.57, 0.37, 0.48, 0.49, 0.035, col(v.trim), 6)
	rect(body, 0.5, 0.565, 0.34, 0.05, col(v.sash), 7, 0.2)
	bar(body, 0.54, 0.58, 0.56, 0.7, 0.022, col(v.sash), 7)
	bar(body, 0.57, 0.58, 0.6, 0.68, 0.02, col(v.sash), 7)

	-- Wide sleeves, cuffs and hands.
	bar(body, 0.36, 0.4, 0.28, 0.6, 0.11, col(v.robe:Lerp(v.trim, 0.12)), 7)
	bar(body, 0.64, 0.4, 0.72, 0.58, 0.11, col(v.robe:Lerp(v.trim, 0.12)), 7)
	circle(body, 0.275, 0.62, 0.07, col(v.trim), 8)
	circle(body, 0.725, 0.6, 0.07, col(v.trim), 8)
	circle(body, 0.27, 0.645, 0.045, col(v.skin), 9)

	-- Neck, head, face and hair front.
	rect(body, 0.5, 0.345, 0.06, 0.05, col(v.skin:Lerp(C.Silhouette, 0.12)), 6, 0.3)
	circle(body, 0.5, 0.27, 0.165, col(v.skin), 7)
	if not silhouette then
		rect(body, 0.465, 0.28, 0.026, 0.008, C.InkLine, 8, 1)
		rect(body, 0.535, 0.28, 0.026, 0.008, C.InkLine, 8, 1)
		rect(body, 0.5, 0.315, 0.02, 0.006, v.trim:Lerp(C.Crimson, 0.5), 8, 1)
	end
	rect(body, 0.5, 0.215, 0.17, 0.055, col(v.hair), 8, 0.5)

	-- Headgear silhouettes.
	local gold = col(rgb(214, 176, 92))
	if v.headgear == "Topknot" then
		circle(body, 0.5, 0.165, 0.075, col(v.hair), 9)
		bar(body, 0.46, 0.165, 0.54, 0.165, 0.014, col(v.ribbon), 10)
		bar(body, 0.54, 0.165, 0.6, 0.22, 0.014, col(v.ribbon), 10)
	elseif v.headgear == "Bun" then
		circle(body, 0.42, 0.18, 0.07, col(v.hair), 9)
		circle(body, 0.58, 0.18, 0.07, col(v.hair), 9)
		bar(body, 0.36, 0.2, 0.47, 0.16, 0.012, gold, 10)
	elseif v.headgear == "Crown" then
		rect(body, 0.5, 0.17, 0.08, 0.055, gold, 9, 0.2)
		bar(body, 0.42, 0.175, 0.58, 0.175, 0.012, gold, 10)
		circle(body, 0.5, 0.165, 0.025, col(v.trim), 10)
	elseif v.headgear == "Hood" then
		rect(body, 0.5, 0.19, 0.2, 0.06, col(v.trim:Lerp(v.robe, 0.5)), 9, 0.5)
	elseif v.headgear == "Veil" then
		circle(body, 0.5, 0.175, 0.09, col(v.hair), 9)
		rect(body, 0.5, 0.305, 0.15, 0.05, col(v.trim), 9, 0.4, if silhouette then 0 else 0.35)
		bar(body, 0.45, 0.17, 0.55, 0.17, 0.012, gold, 10)
	elseif v.headgear == "BambooHat" then
		local straw = col(rgb(198, 168, 108))
		rect(body, 0.5, 0.2, 0.44, 0.04, straw, 9, 1)
		rect(body, 0.5, 0.17, 0.18, 0.06, straw, 9, 0.6)
		rect(body, 0.5, 0.2, 0.44, 0.01, col(v.trim), 10, 1)
	elseif v.headgear == "LongHair" then
		bar(body, 0.43, 0.2, 0.57, 0.2, 0.014, col(v.ribbon), 10)
	elseif v.headgear == "Helm" then
		rect(body, 0.5, 0.19, 0.21, 0.08, col(v.trim:Lerp(rgb(150, 150, 156), 0.5)), 9, 0.35)
		bar(body, 0.5, 0.15, 0.5, 0.07, 0.022, col(v.ribbon), 10)
		bar(body, 0.39, 0.2, 0.61, 0.2, 0.014, gold, 10)
	end

	-- Weapon held in the right hand.
	local weapon = col(v.weaponColor)
	local hilt = col(v.trim:Lerp(C.Silhouette, 0.4))
	local z = 10
	if v.weapon == "Jian" then
		bar(body, 0.74, 0.6, 0.9, 0.12, 0.02, weapon, z)
		bar(body, 0.7, 0.57, 0.79, 0.61, 0.02, gold, z)
		bar(body, 0.73, 0.63, 0.7, 0.71, 0.024, hilt, z)
		bar(body, 0.7, 0.71, 0.66, 0.8, 0.012, col(v.ribbon), z)
	elseif v.weapon == "Saber" then
		bar(body, 0.74, 0.6, 0.8, 0.4, 0.04, weapon, z)
		bar(body, 0.8, 0.4, 0.84, 0.2, 0.034, weapon, z)
		bar(body, 0.69, 0.58, 0.78, 0.62, 0.022, gold, z)
		bar(body, 0.72, 0.64, 0.7, 0.72, 0.026, hilt, z)
	elseif v.weapon == "Spear" or v.weapon == "Guandao" or v.weapon == "Staff" then
		local shaft = col(if v.weapon == "Staff" then v.weaponColor else rgb(110, 76, 50))
		bar(body, 0.78, 0.94, 0.8, 0.1, 0.022, shaft, z)
		if v.weapon == "Spear" then
			local tip = rect(body, 0.8, 0.09, 0.05, 0.05, weapon, z, 0.1)
			tip.SizeConstraint = Enum.SizeConstraint.RelativeXX
			tip.Rotation = 45
			circle(body, 0.8, 0.15, 0.04, col(v.ribbon), z)
		elseif v.weapon == "Guandao" then
			rect(body, 0.835, 0.12, 0.06, 0.16, weapon, z, 0.5)
			circle(body, 0.8, 0.22, 0.035, col(v.ribbon), z)
		else
			rect(body, 0.8, 0.1, 0.04, 0.03, gold, z, 0.4)
			rect(body, 0.78, 0.94, 0.04, 0.03, gold, z, 0.4)
		end
	elseif v.weapon == "Fan" then
		local px, py = 0.76, 0.58
		for i = 0, 6 do
			local angle = math.rad(-135 + i * 15)
			bar(body, px, py, px + math.cos(angle) * 0.16, py + math.sin(angle) * 0.16, 0.012, weapon, z)
		end
		local leaf = circle(body, px + 0.0, py - 0.09, 0.16, weapon, z - 1, if silhouette then 0 else 0.25)
		leaf.Rotation = 0
	elseif v.weapon == "Needles" then
		for i = 0, 2 do
			bar(body, 0.75, 0.6, 0.82 + i * 0.03, 0.46 - i * 0.02, 0.01, weapon, z)
		end
		for i = 0, 3 do
			bar(body, 0.78 + i * 0.03, 0.3 - i * 0.04, 0.82 + i * 0.03, 0.26 - i * 0.04, 0.008, weapon, z)
		end
	elseif v.weapon == "Claw" then
		for i = 0, 2 do
			bar(body, 0.73, 0.62, 0.78 + i * 0.025, 0.72 + i * 0.015, 0.014, weapon, z)
			bar(body, 0.27, 0.66, 0.22 - i * 0.025, 0.76 + i * 0.015, 0.014, weapon, z)
		end
	elseif v.weapon == "Chain" then
		for i = 0, 6 do
			local t = i / 6
			circle(body, 0.76 + t * 0.14, 0.6 - math.sin(t * math.pi) * 0.12 + t * 0.1, 0.03, weapon, z)
		end
		local dart = rect(body, 0.91, 0.72, 0.05, 0.05, col(v.ribbon), z, 0.1)
		dart.SizeConstraint = Enum.SizeConstraint.RelativeXX
		dart.Rotation = 45
	end
	circle(body, 0.73, 0.62, 0.045, col(v.skin), 11)

	return root
end

-- Root layout ------------------------------------------------------------------------------------

local screenGui = new("ScreenGui", {
	Name = "HeroesLineupUI",
	ResetOnSpawn = false,
	ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets,
	DisplayOrder = 6,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, playerGui)

-- A plain Frame, not a CanvasGroup faded in from GroupTransparency = 1: the panel must be on screen the
-- moment PanelRouter shows it, even if the first render fails.
local panel = new("Frame", {
	Name = "Panel",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(PANEL_SIZE.X, PANEL_SIZE.Y),
	BackgroundColor3 = C.Parchment,
	Active = true,
}, screenGui)
local backdrop = PanelRouter.backdrop(screenGui)
WebtoonPanel.dress(panel, {
	surface = "paper",
	borderThickness = UITheme.Webtoon.Sizes.BorderHeavy,
	borderColor = C.RosterBorder,
})
panel.BackgroundColor3 = C.Shell
local panelScale = new("UIScale", {}, panel)

WebtoonPanel.shadow(panel, panelScale)

local GoalUI = {
	current = nil :: GoalTracker.Goal?,
	buttonHeight = 0,
	controlsHeight = 0,
	tabs = { level = "Upgrade", star = "Star Up", ascend = "Ascend", awaken = "Star Up" },
	targets = { Heroes = "Heroes", SummoningHall = "Recruit", IdleSpoils = "Idle Rewards", Storyline = "Campaign" },
}

function GoalUI.stripHeight(): number
	return if GoalUI.current then GoalUI.buttonHeight + 8 else 0
end

function GoalUI.captionHeight(text: string, width: number, textSize: number): number
	local columns = math.max(1, math.floor(width / (0.5 * textSize)))
	local lines = 0
	for paragraph in text:gmatch("[^\n]+") do
		lines += 1
		local used = 0
		for word in paragraph:gmatch("%S+") do
			local length = utf8.len(word) or #word
			if used > 0 then
				if used + 1 + length > columns then
					lines += 1
					used = 0
				else
					used += 1
				end
			end
			-- A word wider than the caption can itself span several lines.
			local extra = math.floor((length - 1) / columns)
			lines += extra
			used += length - extra * columns
		end
	end
	return lines * (textSize + 5)
end

function GoalUI.extraHeight(): number
	return GoalUI.stripHeight() + (if view == "detail" then GoalUI.controlsHeight + Narrow.desktopDetailExtra else 0)
end

function GoalUI.fitScale(): number
	local camera = Workspace.CurrentCamera
	if not camera or Viewport.isPhone() then
		return 1
	end
	local viewport = camera.ViewportSize
	return math.min(1, (viewport.X - 24) / PANEL_SIZE.X, (viewport.Y - 24) / (PANEL_SIZE.Y + GoalUI.extraHeight()))
end

local header = frame(panel, {
	Name = "Header",
	Size = UDim2.new(1, 0, 0, HEADER_HEIGHT),
	BackgroundColor3 = C.RosterDark,
	ZIndex = 5,
})
frame(header, {
	Position = UDim2.new(0, 0, 1, -2),
	Size = UDim2.new(1, 0, 0, 2),
	BackgroundColor3 = C.Brass,
	ZIndex = 6,
})
local titleLabel = label(header, "Heroines", {
	Size = UDim2.new(1, 0, 1, 0),
	TextXAlignment = Enum.TextXAlignment.Center,
	FontFace = SERIF_BOLD,
	TextSize = TS.ModalTitle,
	ZIndex = 6,
}, "dark")
local walletLabel = label(header, "", {
	AnchorPoint = Vector2.new(1, 0),
	-- Stops short of the info seal, which sits left of the close seal.
	Position = UDim2.new(1, -100, 0, 0),
	Size = UDim2.fromOffset(300, HEADER_HEIGHT),
	TextXAlignment = Enum.TextXAlignment.Right,
	FontFace = NUMBERS,
	TextSize = TS.Button,
	RichText = true,
	TextWrapped = false,
	ZIndex = 6,
}, "dark")

local function walletText(): string
	-- The purse's Gems (the ones the arena wallet shows) plus any Archive reserve not yet moved into it.
	local gems = (storyGems or 0) + (if snapshot then snapshot.reserveGems else 0)
	return `<font color="#C5ECFF">₩ {formatNumber(totalGold())}</font>   ·   <font color="#85D7FF">◆</font> {formatNumber(
		gems
	)} Gems`
end

local body = frame(panel, {
	Name = "Body",
	Position = UDim2.fromOffset(0, HEADER_HEIGHT),
	Size = UDim2.new(1, 0, 1, -HEADER_HEIGHT),
	BackgroundTransparency = 1,
})

local lineupView = frame(body, { Name = "Lineup", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 })
local detailView =
	frame(body, { Name = "Detail", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false })
local archiveView =
	frame(body, { Name = "Archive", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false })

local toast = new("TextLabel", {
	Name = "Toast",
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, HEADER_HEIGHT + 8),
	Size = UDim2.fromOffset(520, 44),
	TextWrapped = true,
	BackgroundColor3 = C.Lacquer,
	BackgroundTransparency = 1,
	TextTransparency = 1,
	FontFace = SANS_BOLD,
	TextSize = TS.Body,
	Text = "",
	ZIndex = 40,
}, panel)
toast.TextColor3 = UITheme.webtoonTextOn("dark")
corner(toast, 6)
local noticeState = {
	token = 0,
	fade = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
	stroke = stroke(toast, C.Gold, 1.5, 1),
}

local function showNotice(notice: Notice)
	noticeState.token += 1
	local token = noticeState.token
	local message = notice.text:gsub("%f[%a]Coins%f[%A]", "Won")
	if not notice.ok then
		if message:find("No deployed hero", 1, true) then
			message = "Deploy a fighter who can train, or raise a level cap with Ascend or Star Up."
		elseif message:find("costs", 1, true) and message:find("Won", 1, true) then
			message ..= " Claim Idle Rewards for more Won."
		elseif message:find("Jade Gems", 1, true) then
			message = "Need more Gems. Recruit with Won instead."
		elseif
			message:find("needs ", 1, true)
				and message:find("shards", 1, true)
				and not message:find("reserved", 1, true)
			or message:find("Star Up needs", 1, true)
			or message:match("^Need %d+ .- shards")
		then
			message ..= " Get shards from Recruit or Archive chests."
		elseif message:match("^Need %d+ .- from Act 6") then
			message ..= " Play Act 6 to earn more."
		elseif message:find("after Storyline stage", 1, true) then
			message ..= " Clear it in Campaign."
		elseif message:find("Every acupoint", 1, true) or message:find("complete", 1, true) then
			message ..= " Train a fighter next."
		elseif
			message:find("already", 1, true)
			or message:find("has mastered", 1, true)
			or message:find("final ascension", 1, true)
			or message:find("does not have an Awakening", 1, true)
			or message:find("shards to exchange", 1, true)
			or message:find("shards reserved for Awakening", 1, true)
		then
			message ..= " Pick another fighter."
		end
	end
	toast.Text = message
	toast.TextColor3 = if notice.ok then UITheme.webtoonTextOn("dark") else rgb(255, 190, 170)
	noticeState.stroke.Color = if notice.ok then C.Gold else C.Crimson
	TweenService:Create(toast, noticeState.fade, { BackgroundTransparency = 0.08, TextTransparency = 0 }):Play()
	TweenService:Create(noticeState.stroke, noticeState.fade, { Transparency = 0.1 }):Play()
	task.delay(2.6, function()
		if token == noticeState.token then
			TweenService:Create(toast, noticeState.fade, { BackgroundTransparency = 1, TextTransparency = 1 }):Play()
			TweenService:Create(noticeState.stroke, noticeState.fade, { Transparency = 1 }):Play()
		end
	end)
end

-- Clears the toast at once: a notice about the team must not sit on top of a hero's detail card.
local function hideNotice()
	noticeState.token += 1
	toast.BackgroundTransparency = 1
	toast.TextTransparency = 1
	noticeState.stroke.Transparency = 1
end

local Milestone = {}
do
	local banner = new("CanvasGroup", {
		Name = "AwakeningBanner",
		AnchorPoint = Vector2.new(0.5, 0),
		Size = UDim2.new(1, -16, 0, 58),
		BackgroundColor3 = C.RosterDark,
		BorderSizePixel = 0,
		Active = false,
		Visible = false,
		ZIndex = 41,
	}, panel) :: CanvasGroup
	corner(banner, 6)
	local accent = frame(banner, {
		Size = UDim2.new(0, 4, 1, 0),
		BackgroundTransparency = 0,
		BackgroundColor3 = C.Gold,
		Active = false,
	})
	local tag = label(banner, "", {
		Position = UDim2.fromOffset(14, 5),
		Size = UDim2.new(1, -28, 0, 19),
		FontFace = SANS_BOLD,
		TextSize = TS.Caption,
		Active = false,
	}, "dark")
	local name = label(banner, "", {
		Position = UDim2.fromOffset(14, 24),
		Size = UDim2.new(1, -28, 0, 28),
		FontFace = SERIF_BOLD,
		TextScaled = true,
		Active = false,
	}, "dark")
	new("UITextSizeConstraint", { MaxTextSize = TS.Heading }, name)

	local showToken = 0
	local tweens: { Tween } = {}
	local scrollConnection: RBXScriptConnection? = nil

	function Milestone.reposition()
		-- On phones, the player may have scrolled past the header to reach Awakening.
		local window = banner.Visible and panel:FindFirstAncestorWhichIsA("ScrollingFrame")
		local top = if window then math.max(body.Position.Y.Offset, window.CanvasPosition.Y) else body.Position.Y.Offset
		banner.Position = UDim2.new(0.5, 0, 0, top + 8)
	end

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
		if scrollConnection then
			scrollConnection:Disconnect()
			scrollConnection = nil
		end
		banner.Visible = false
		banner.GroupTransparency = 0
		Milestone.reposition()
	end

	function Milestone.show(content: AwakeningFeedback.Banner)
		Milestone.teardown()
		local token = showToken
		local motion = AwakeningFeedback.motionSpec(WebtoonPanel.isReducedMotion())
		tag.Text = content.tag
		tag.TextColor3 = content.accent
		accent.BackgroundColor3 = content.accent
		name.Text = content.name
		banner.GroupTransparency = if motion.animated then 1 else 0
		banner.Visible = true
		Milestone.reposition()
		local window = panel:FindFirstAncestorWhichIsA("ScrollingFrame")
		if window then
			scrollConnection = window:GetPropertyChangedSignal("CanvasPosition"):Connect(Milestone.reposition)
		end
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
				if token == showToken then
					Milestone.teardown()
				end
			end)
		end)
	end
end

local render: () -> ()
-- Re-measures the panel and its phone sheet; on phones the roster's row count sets the panel height.
local resizePanel: () -> ()
local setOpen: (boolean) -> ()

function PreviewUI.clear()
	PreviewUI.selected = nil
	PreviewUI.hover = nil
	PreviewUI.focus = nil
end

function PreviewUI.candidate(heroId: string?): LineupPreview.Preview?
	if
		heroId
		and not PreviewUI.switchingTo
		and #PreviewUI.pending.entries == 0
		and LineupPreview.hasActiveTeam(snapshot)
	then
		return LineupPreview.forHero(snapshot, heroId)
	end
	return nil
end

function PreviewUI.strip(parent: Instance, position: UDim2, size: UDim2): Frame
	local strip = frame(parent, {
		Name = "LineupChangePreview",
		Position = position,
		Size = size,
		BackgroundColor3 = C.RosterDark,
		Visible = false,
	})
	corner(strip, 6)
	stroke(strip, C.Brass, 1, 0.15)
	for index = 1, 3 do
		label(strip, "", {
			Name = tostring(index),
			Position = UDim2.fromOffset(9, 5 + (index - 1) * 17),
			Size = UDim2.new(1, -18, 0, 17),
			FontFace = if index == 1 then SANS_BOLD else SANS,
			TextSize = TS.Caption,
			TextColor3 = C.Shell,
			TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd,
		}, "dark")
	end
	return strip
end

function PreviewUI.show(strip: Frame, preview: LineupPreview.Preview?)
	local lines = if preview then LineupPreview.describe(preview) else {}
	for index = 1, 3 do
		local row = strip:FindFirstChild(tostring(index)) :: TextLabel
		row.Text = lines[index] or ""
	end
	strip.Visible = preview ~= nil
end

function PreviewUI.commit(preview: LineupPreview.Preview, action: string, argument: string | number)
	if actionRemote and not PreviewUI.switchingTo then
		local serial, pending = LineupPreview.begin(PreviewUI.pending, snapshot, preview)
		PreviewUI.pending = pending
		if serial then
			PreviewUI.clear()
			render()
		end
		send(action, argument)
	end
end

function PreviewUI.commitHero(heroId: string)
	local slot = table.find(getActiveTeam(), heroId)
	PreviewUI.commit(
		LineupPreview.forHero(snapshot, heroId),
		if slot then Actions.RemoveSlot else Actions.Deploy,
		slot or heroId
	)
end

local function setView(name: string)
	if view ~= name then
		Milestone.teardown()
	end
	view = name
	render()
end

local backButton = button(header, "‹  Back", C.Rosewood, UDim2.fromOffset(96, 34), UDim2.fromOffset(12, 9), function()
	setView("lineup")
end)
backButton.Name = "DetailBack"
backButton.ZIndex = 7
backButton.TextColor3 = UITheme.webtoonTextOn("dark")

local closeButton = button(header, "X", C.Lacquer, UDim2.fromOffset(36, 36), UDim2.new(1, -48, 0, 8), function() end)
WebtoonPanel.dress(header, { surface = "system", borderColor = C.JadeDeep })
closeButton.Name = "Close"
closeButton.ZIndex = 7
closeButton.TextSize = TS.Button
InfoTip.attachBeside(closeButton, "Heroes")

function GoalUI.openDetail(heroId: string, tab: string?)
	RecruitFocus.pending = nil
	hideNotice()
	local nextTab = tab or "Upgrade"
	if selectedHeroId ~= heroId or detailTab ~= nextTab then
		Milestone.teardown()
	end
	selectedHeroId = heroId
	PreviewUI.selected = heroId
	selectedSkill = 0
	detailTab = nextTab
	setView("detail")
end

do
	local stripInset = 16
	local jumpInset = 84
	local strip = frame(panel, {
		Name = "PinnedGoalStrip",
		Position = UDim2.fromOffset(8, HEADER_HEIGHT + 4),
		BackgroundTransparency = 1,
		Visible = false,
	})
	local jump = button(strip, "", C.RosterDark, UDim2.new(1, -jumpInset, 1, 0), UDim2.new(), function()
		local goal = GoalUI.current
		if not goal then
			return
		end
		if goal.panel == "Storyline" then
			playerGui:SetAttribute("StorylineCampaignIntent", "tower")
		elseif goal.panel == PANEL_NAME then
			local tab = GoalUI.tabs[goal.kind]
			local missing = goal.missing
			if missing then
				if missing.resource == "stars" then
					tab = "Star Up"
				elseif missing.resource == "level" then
					tab = "Upgrade"
				elseif missing.resource == "level cap" then
					local state = getHeroState(goal.heroId)
					tab = if state
							and (
								(state.ascension or 0) >= HeroUpgradeConfig.MAX_ASCENSION
								or state.stars < HeroUpgradeConfig.getRequiredStars(state.ascension)
							)
						then "Star Up"
						else "Ascend"
				end
			end
			GoalUI.openDetail(goal.heroId, tab)
		end
		PanelRouter.open(goal.panel)
	end)
	jump.Name = "JumpToGoalSource"
	jump.FontFace = SANS_BOLD
	jump.TextSize = TS.Caption
	jump.TextWrapped = true
	local unpin =
		button(strip, "Unpin", C.RosterDark, UDim2.new(0, 76, 1, 0), UDim2.new(1, -76, 0, 0), GoalTracker.unpin)
	unpin.Name = "UnpinGoal"
	unpin.FontFace = SANS_BOLD

	function GoalUI.refreshStrip()
		local pin = GoalTracker.getPin()
		local goal = if pin then GoalTracker.evaluate(snapshot, totalGold(), pin) else nil
		GoalUI.current = goal
		strip.Visible = goal ~= nil
		jump.Text = if goal then `{goal.summary}\nOpen {GoalUI.targets[goal.panel]}` else ""
		local height = touch(44)
		if goal and Narrow.width > 0 then
			local jumpWidth = Narrow.width - stripInset - jumpInset
			height = math.max(height, GoalUI.captionHeight(jump.Text, jumpWidth, jump.TextSize))
		end
		GoalUI.buttonHeight = height
		strip.Size = UDim2.new(1, -stripInset, 0, height)
		body.Position = UDim2.fromOffset(0, HEADER_HEIGHT + GoalUI.stripHeight())
		body.Size = UDim2.new(1, 0, 1, -body.Position.Y.Offset)
		toast.Position = UDim2.new(0.5, 0, 0, body.Position.Y.Offset + 8)
		Milestone.reposition()
	end
end

-- View 1: Lineup ---------------------------------------------------------------------------------

local MAP_SIZE = Vector2.new(476, 290)
local SLOT_POSITIONS = {
	Vector2.new(0.32, 0.34),
	Vector2.new(0.68, 0.34),
	Vector2.new(0.18, 0.76),
	Vector2.new(0.5, 0.77),
	Vector2.new(0.82, 0.76),
}

local leftPanel = frame(lineupView, {
	Position = UDim2.fromOffset(14, 12),
	Size = UDim2.fromOffset(476, 544),
	BackgroundTransparency = 1,
})

local teamTabs = frame(leftPanel, { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1 })
new("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, teamTabs)

-- Two tactical lanes preserve slot order for front- and back-line formation effects.
local map = frame(leftPanel, {
	Name = "FormationMap",
	Position = UDim2.fromOffset(0, 42),
	Size = UDim2.fromOffset(MAP_SIZE.X, MAP_SIZE.Y),
	BackgroundColor3 = C.RosterDark,
	ClipsDescendants = true,
})
corner(map, 4)
stroke(map, C.RosterBorder, 1.5, 0)
do
	for index, name in { "Front line", "Back line" } do
		local y = (index - 1) * 140 + 9
		local lane = frame(map, {
			Name = if index == 1 then "FrontLane" else "BackLane",
			Position = UDim2.fromOffset(8, y),
			Size = UDim2.new(1, -16, 0, 132),
			BackgroundColor3 = if index == 1 then rgb(25, 62, 92) else rgb(20, 51, 78),
		})
		stroke(lane, C.RosterBorder, 1, 0.45)
		local nameplate = frame(lane, {
			Position = UDim2.fromOffset(2, 2),
			Size = UDim2.fromOffset(93, 22),
			BackgroundColor3 = C.RosterDark,
		})
		label(nameplate, name, {
			TextSize = TS.Caption,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextColor3 = C.RosterPaper,
		}, "dark")
		frame(lane, {
			Position = UDim2.new(0, 104, 0, 12),
			Size = UDim2.new(1, -116, 0, 1),
			BackgroundColor3 = C.Brass,
			BackgroundTransparency = 0.65,
		})
	end
end

local slotHolders: { Frame } = {}
for slot, spot in SLOT_POSITIONS do
	local holder = frame(map, {
		Name = `Slot{slot}`,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(spot.X, spot.Y),
		Size = UDim2.fromOffset(112, 124),
		BackgroundTransparency = 1,
		ZIndex = 3,
	})
	slotHolders[slot] = holder
end

local cpRow = frame(leftPanel, {
	Position = UDim2.fromOffset(0, 340),
	Size = UDim2.new(1, 0, 0, 46),
	BackgroundTransparency = 1,
})
local cpBox = frame(cpRow, { Size = UDim2.fromOffset(160, 46), BackgroundColor3 = C.Lacquer })
corner(cpBox, 4)
stroke(cpBox, C.Gold, 1.5, 0.1)
gradient(cpBox, C.LacquerSoft, C.Lacquer)
local cpValue = label(cpBox, "CP 0", {
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -10, 0, 0),
	Size = UDim2.new(1, -20, 1, 0),
	TextXAlignment = Enum.TextXAlignment.Center,
	FontFace = NUMBERS,
	TextSize = TS.CP,
	TextWrapped = false,
}, "dark", "accent")
Narrow.controls[1] = button(cpRow, "Auto", C.JadeButton, UDim2.fromOffset(88, 46), UDim2.fromOffset(168, 0), function()
	send(Actions.Auto)
end)
-- 齊修 Levels the deployed team, lowest hero first, as far as the Coins go.
Narrow.controls[2] = button(cpRow, "Train", C.Crimson, UDim2.fromOffset(88, 46), UDim2.fromOffset(264, 0), function()
	send(Actions.TrainTeam)
end)
Narrow.controls[3] = button(
	cpRow,
	"Remove all",
	C.Cinnabar,
	UDim2.fromOffset(116, 46),
	UDim2.fromOffset(360, 0),
	function()
		send(Actions.RemoveAll)
	end
)

-- Active bonds: parchment slips under an ink-brush rule.
local bondsBox = frame(leftPanel, {
	Position = UDim2.fromOffset(0, 394),
	Size = UDim2.fromOffset(476, 150),
	BackgroundColor3 = C.Parchment,
})
corner(bondsBox, 4)
stroke(bondsBox, C.LacquerSoft, 2, 0)
gradient(bondsBox, C.Paper, C.Tan)
Narrow.bondTitle = label(bondsBox, "Series Bonds", {
	Position = UDim2.fromOffset(12, 4),
	Size = UDim2.fromOffset(220, 32),
	FontFace = SERIF_BOLD,
	TextSize = TS.Body,
}, "paper")
local bondsButtonHolder = frame(bondsBox, {
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -10, 0, 2),
	Size = UDim2.fromOffset(96, 30),
	BackgroundTransparency = 1,
})
Viewport.touchRow(bondsButtonHolder, 30)
Narrow.bondRule = inkRule(bondsBox, UDim2.fromOffset(10, 39), UDim2.new(1, -20, 0, 3))
local bondPills = frame(bondsBox, {
	Position = UDim2.fromOffset(10, 48),
	Size = UDim2.new(1, -20, 1, -54),
	BackgroundTransparency = 1,
})
Narrow.bondGrid = new("UIGridLayout", {
	CellSize = UDim2.fromOffset(224, 44),
	CellPadding = UDim2.fromOffset(8, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, bondPills)

PreviewUI.lineupStrip = PreviewUI.strip(leftPanel, UDim2.fromOffset(0, 552), UDim2.new(1, 0, 0, PreviewUI.height))

function PreviewUI.update()
	local control = PreviewUI.hover or PreviewUI.focus
	local heroId = if control then control:GetAttribute("PreviewHero") :: string else PreviewUI.selected
	PreviewUI.show(PreviewUI.lineupStrip, PreviewUI.candidate(heroId))
end

function PreviewUI.bind(control: GuiButton, heroId: string)
	control:SetAttribute("PreviewHero", heroId)
	local function enter()
		if not Viewport.isPhone() then
			PreviewUI.hover = control
			PreviewUI.update()
		end
	end
	local function leave()
		if PreviewUI.hover == control then
			PreviewUI.hover = nil
			PreviewUI.update()
		end
	end
	control.MouseEnter:Connect(enter)
	control.MouseLeave:Connect(leave)
	control.SelectionGained:Connect(function()
		PreviewUI.focus = control
		PreviewUI.update()
	end)
	control.SelectionLost:Connect(function()
		if PreviewUI.focus == control then
			PreviewUI.focus = nil
			PreviewUI.update()
		end
	end)
end

local rightPanel = frame(lineupView, {
	Position = UDim2.fromOffset(502, 12),
	Size = UDim2.fromOffset(484, 544),
	BackgroundColor3 = C.RosterPaper,
})
corner(rightPanel, 12)
stroke(rightPanel, C.RosterBorder, 1.5, 0)

local searchStrip = frame(rightPanel, {
	Name = "SearchStrip",
	Position = UDim2.fromOffset(10, 10),
	Size = UDim2.fromOffset(144, 34),
	BackgroundColor3 = C.Paper,
})
corner(searchStrip, 10)
stroke(searchStrip, C.ParchmentDim, 1.5, 0)
inkRule(searchStrip, UDim2.new(0, 8, 1, -6), UDim2.new(1, -16, 0, 2))
local searchBox = new("TextBox", {
	Size = UDim2.fromScale(1, 1),
	BackgroundTransparency = 1,
	PlaceholderText = "Search heroes",
	PlaceholderColor3 = UITheme.webtoonTextOn("paper", "soft"),
	Text = "",
	FontFace = SANS,
	TextSize = TS.Small,
	TextColor3 = UITheme.webtoonTextOn("paper"),
	ClearTextOnFocus = false,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextTruncate = Enum.TextTruncate.AtEnd,
}, searchStrip)
new("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 6) }, searchBox)

local ownedPill = frame(rightPanel, {
	Position = UDim2.fromOffset(160, 10),
	Size = UDim2.fromOffset(98, 34),
	BackgroundColor3 = C.Lacquer,
})
corner(ownedPill, 10)
stroke(ownedPill, C.BrassDark, 1.5, 0)
gradient(ownedPill, C.LacquerSoft, C.Lacquer)
local ownedLabel = label(ownedPill, `Owned 0 / {#HeroRoster.LaunchHeroes + #HeroRoster.Heroes}`, {
	TextXAlignment = Enum.TextXAlignment.Center,
	FontFace = NUMBERS,
	TextSize = TS.Body,
	RichText = true,
	TextWrapped = false,
}, "dark")

local archiveButton = button(
	rightPanel,
	"Archive",
	C.Rosewood,
	UDim2.fromOffset(88, 34),
	UDim2.fromOffset(264, 10),
	function()
		setView("archive")
	end
)
archiveButton.TextColor3 = UITheme.webtoonTextOn("dark", "accent")

local recruitButton = button(
	rightPanel,
	"",
	C.JadeButton,
	UDim2.fromOffset(116, 34),
	UDim2.fromOffset(358, 10),
	function()
		send(Actions.Recruit, "gold")
	end
)
do
	-- Its own holder, so the list layout never touches the button's bevel pieces.
	local content = frame(recruitButton, {
		Name = "Content",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
	})
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 5),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, content)
	label(content, "Recruit", {
		Size = UDim2.fromOffset(0, 22),
		AutomaticSize = Enum.AutomaticSize.X,
		FontFace = NUMBERS,
		TextSize = TS.Body,
		TextWrapped = false,
		LayoutOrder = 1,
	}, "dark")
	local price = label(content, `₩{formatNumber(HeroRoster.RECRUIT_GOLD_COST)}`, {
		Size = UDim2.fromOffset(0, 22),
		AutomaticSize = Enum.AutomaticSize.X,
		FontFace = NUMBERS,
		TextSize = TS.Body,
		TextWrapped = false,
		LayoutOrder = 2,
	}, "dark")
	price.TextColor3 = rgb(197, 236, 255)
end

local seriesFilters = frame(rightPanel, {
	Name = "SeriesFilters",
	Position = UDim2.fromOffset(10, 52),
	Size = UDim2.new(1, -20, 0, 78),
	BackgroundTransparency = 1,
})
local seriesGrid = new("UIGridLayout", {
	CellSize = UDim2.fromOffset(86, 36),
	CellPadding = UDim2.fromOffset(6, 6),
	FillDirectionMaxCells = 5,
	SortOrder = Enum.SortOrder.LayoutOrder,
}, seriesFilters)

local CARD_SIZE = Vector2.new(148, 214)
local CARD_GAP = Vector2.new(6, 8)
local PORTRAIT_HEIGHT = 104
local grid = new("ScrollingFrame", {
	Name = "Roster",
	Position = UDim2.fromOffset(8, 138),
	Size = UDim2.new(1, -16, 1, -146),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ScrollBarThickness = 6,
	ScrollBarImageColor3 = C.Lacquer,
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollingDirection = Enum.ScrollingDirection.Y,
}, rightPanel)
new("UIGridLayout", {
	CellSize = UDim2.fromOffset(CARD_SIZE.X, CARD_SIZE.Y),
	CellPadding = UDim2.fromOffset(CARD_GAP.X, CARD_GAP.Y),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, grid)
new("UIPadding", { PaddingLeft = UDim.new(0, 2), PaddingTop = UDim.new(0, 2) }, grid)
-- Phone: the sheet is the only thing that scrolls, so the roster is a plain two-column frame that is as tall
-- as its cards and the panel grows with it.
local PHONE_ROSTER_COLUMNS = 2
local PHONE_ROSTER_TOP = 162
local rosterFlow = frame(rightPanel, {
	Name = "RosterFlow",
	Position = UDim2.fromOffset(8, PHONE_ROSTER_TOP),
	Size = UDim2.new(1, -16, 0, 0),
	BackgroundTransparency = 1,
	Visible = false,
})
Narrow.rosterGrid = new("UIGridLayout", {
	CellSize = UDim2.fromOffset(CARD_SIZE.X, CARD_SIZE.Y),
	CellPadding = UDim2.fromOffset(CARD_GAP.X, CARD_GAP.Y),
	FillDirectionMaxCells = PHONE_ROSTER_COLUMNS,
	HorizontalAlignment = Enum.HorizontalAlignment.Center,
	SortOrder = Enum.SortOrder.LayoutOrder,
}, rosterFlow)
local rosterCount = 0
local function rosterFlowHeight(): number
	local rows = math.ceil(rosterCount / PHONE_ROSTER_COLUMNS)
	return math.max(CARD_SIZE.Y, rows * (CARD_SIZE.Y + CARD_GAP.Y) - CARD_GAP.Y)
end

local function matchesSearch(hero: Hero, query: string): boolean
	if query == "" then
		return true
	end
	local lowered = query:lower()
	return hero.name:lower():find(lowered, 1, true) ~= nil
		or hero.chineseName:find(query, 1, true) ~= nil
		or hero.roles:lower():find(lowered, 1, true) ~= nil
end

local function heroCP(heroId: string): number
	local state = getHeroState(heroId)
	if not state then
		return 0
	end
	return HeroRoster.computeCP(HeroRoster.computeStats(heroId, fightLevel(state), state.stars, nil, state.ascension))
end

-- "Sword / Assassin" -> "Sword".
local function weaponOf(hero: Hero): string
	return string.match(hero.roles, "^%s*(.-)%s*/") or hero.roles
end

local function renderTeamTabs()
	clear(teamTabs)
	for index = 1, HeroRoster.TEAM_COUNT do
		local active = snapshot ~= nil and snapshot.activeTeam == index
		local size = if Narrow.width > 0 then UDim2.new(0.25, -5, 0, touch(34)) else UDim2.fromOffset(113, touch(34))
		local tab = plaqueTab(teamTabs, `Team {index}`, active, size, function()
			if actionRemote then
				PreviewUI.clear()
				PreviewUI.switchingTo = index
				PreviewUI.update()
				send(Actions.SetActiveTeam, index)
			end
		end)
		tab.LayoutOrder = index
	end
end

local function renderSlots()
	local team = getActiveTeam()
	for slot, holder in slotHolders do
		clear(holder)
		local heroId = team[slot] or EMPTY
		local hero = if heroId ~= EMPTY then HeroRoster.getHero(heroId) else nil
		local state = if heroId ~= EMPTY then getHeroState(heroId) else nil
		local selected = hero ~= nil and state ~= nil and selectedHeroId == heroId

		local platform = frame(holder, {
			Name = "SlotPlatform",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, 84),
			Size = if Narrow.width > 0 then UDim2.new(1, -4, 0, 34) else UDim2.fromOffset(94, 34),
			BackgroundColor3 = if hero then SeriesUI.color(hero.series) else C.RosterBorder,
			BackgroundTransparency = if hero then 0.53 else 0.82,
		})
		corner(platform, 4)
		stroke(
			platform,
			if selected then C.Gold else C.Brass,
			if selected then 3 else 1,
			if selected then 0 elseif hero then 0.45 else 0.72
		)

		if hero and state then
			local figure = buildFigure(hero)
			figure.AnchorPoint = Vector2.new(0.5, 1)
			figure.Position = UDim2.new(0.5, 0, 0, 94)
			figure.Size = UDim2.fromOffset(88, 88)
			figure.ZIndex = 2
			figure.Parent = holder

			-- Long names wrap inside their slot.
			local plaque = frame(holder, {
				Name = "NamePlaque",
				AnchorPoint = Vector2.new(0.5, 1),
				Position = UDim2.fromScale(0.5, 1),
				Size = if Narrow.width > 0 then UDim2.new(1, -2, 0, 0) else UDim2.fromOffset(110, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				BackgroundColor3 = C.RosterDark,
				ZIndex = 4,
			})
			corner(plaque, 9)
			stroke(plaque, if selected then C.Gold else C.RosterBorder, if selected then 2.5 else 1.5, 0.15)
			new("UIListLayout", {
				HorizontalAlignment = Enum.HorizontalAlignment.Center,
				SortOrder = Enum.SortOrder.LayoutOrder,
			}, plaque)
			new("UIPadding", { PaddingTop = UDim.new(0, 1), PaddingBottom = UDim.new(0, 2) }, plaque)
			label(plaque, hero.name, {
				Size = UDim2.new(1, -8, 0, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				TextXAlignment = Enum.TextXAlignment.Center,
				FontFace = SERIF_BOLD,
				TextSize = TS.CardLine,
				LayoutOrder = 1,
				ZIndex = 5,
			}, "dark")
			label(plaque, if selected then `Selected · Lv {fightLevel(state)}` else `Lv {fightLevel(state)}`, {
				Size = UDim2.new(1, -8, 0, 17),
				TextXAlignment = Enum.TextXAlignment.Center,
				FontFace = NUMBERS,
				TextSize = TS.CardLine,
				TextWrapped = false,
				LayoutOrder = 2,
				ZIndex = 5,
			}, "dark", "accent")

			local open = new("TextButton", {
				BackgroundTransparency = 1,
				Text = "",
				Size = UDim2.fromScale(1, 1),
				ZIndex = 6,
			}, holder)
			open.Activated:Connect(function()
				GoalUI.openDetail(heroId)
			end)
			-- Cinnabar seal remove button (ASCII X: the multiplication sign renders as a box).
			local remove = button(
				holder,
				UITheme.Glyphs.Close,
				C.Cinnabar,
				-- Touch-sized on a phone; it sits on the slot's own corner, clear of the neighbouring slots.
				if Viewport.isPhone()
					then UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN)
					else UDim2.fromOffset(28, 28),
				if Viewport.isPhone() then UDim2.new(1, -Viewport.TOUCH_MIN, 0, 0) else UDim2.new(1, -28, 0, 0),
				function()
					PreviewUI.commit(LineupPreview.forRemove(snapshot, slot), Actions.RemoveSlot, slot)
				end
			)
			PreviewUI.bind(open, heroId)
			PreviewUI.bind(remove, heroId)
			remove.ZIndex = 7
			remove.TextSize = TS.Small
			remove.TextColor3 = Color3.new(1, 1, 1)
			rim(remove, C.Brass, UITheme.Webtoon.Sizes.Border)
		else
			label(holder, "Empty\nTap + on a fighter", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0.5, 0, 0, 84),
				Size = UDim2.new(1, -8, 0, 56),
				TextXAlignment = Enum.TextXAlignment.Center,
				FontFace = SANS_BOLD,
				TextSize = TS.Caption,
				ZIndex = 2,
			}, "dark")
		end
	end
end

local function renderActiveBonds()
	clear(bondPills)
	local ids: { string } = {}
	for _, heroId in getActiveTeam() do
		if heroId ~= EMPTY then
			table.insert(ids, heroId)
		end
	end
	local active: { BondConfig.ActiveBond } = {}
	for _, bond in BondConfig.evaluate(ids) do
		if bond.kind == "Series" or bond.kind == "Alliance" then
			table.insert(active, bond)
		end
	end
	Narrow.activeBondCount = #active
	if #active == 0 then
		label(bondPills, "Deploy heroes from the same series or build a Rift Alliance.", {
			FontFace = SANS,
			TextSize = TS.Caption,
		}, "paper", "soft")
		return
	end
	for order, bond in active do
		local slip = frame(bondPills, { Name = bond.id, BackgroundColor3 = C.Paper, LayoutOrder = order })
		corner(slip, 3)
		stroke(slip, C.ParchmentDim, 1.5, 0)
		local seal = frame(slip, {
			Position = UDim2.fromOffset(6, 3),
			Size = UDim2.fromOffset(22, 18),
			BackgroundColor3 = bond.color:Lerp(C.Lacquer, 0.2),
		})
		corner(seal, 3)
		stroke(seal, C.Brass, 1, 0.2)
		label(seal, tostring(bond.tierCount), {
			TextXAlignment = Enum.TextXAlignment.Center,
			FontFace = NUMBERS,
			TextSize = TS.Caption,
		}, "dark")
		label(slip, bond.name, {
			Position = UDim2.fromOffset(34, 2),
			Size = UDim2.new(1, -40, 0, 20),
			FontFace = SERIF_BOLD,
			TextSize = TS.Caption,
			TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd,
		}, "paper")
		label(slip, BondConfig.describeBonus(bond.bonus), {
			Position = UDim2.fromOffset(6, 21),
			Size = UDim2.new(1, -12, 0, 20),
			FontFace = NUMBERS,
			TextSize = TS.Caption,
			TextWrapped = false,
		}, "paper", "accent")
	end
end

local AwakenUI = {
	campaign = require(ReplicatedStorage.Shared.TowerCampaignConfig),
	isAwakened = function(heroId: string): boolean
		return snapshot ~= nil and snapshot.awakened ~= nil and snapshot.awakened[heroId] == true
	end,
	displayHero = function(hero: Hero): Hero
		if snapshot ~= nil and snapshot.awakened ~= nil and snapshot.awakened[hero.id] == true then
			local path = HeroRoster.getAwakening(hero.id)
			if path then
				return path.evolved
			end
		end
		return hero
	end,
	roster = function(): { Hero }
		local list: { Hero } = {}
		for _, hero in HeroRoster.LaunchHeroes do
			table.insert(list, hero)
		end
		for _, hero in HeroRoster.Heroes do
			table.insert(list, hero)
		end
		return list
	end,
}

do
	local m = ReplicatedStorage.Shared:FindFirstChild("AwakeningSources")
	local AwakeningSources = if m then require(ReplicatedStorage.Shared.AwakeningSources) else nil
	AwakenUI.sources = AwakeningSources
end

-- The portrait and status occupy separate layers so a locked portrait stays legible.
local function buildHeroCard(parent: Instance, hero: Hero, order: number)
	local state = getHeroState(hero.id)
	local inTeam = state ~= nil and isInTeam(hero.id)
	local shown = AwakenUI.displayHero(hero)
	local rarity = HeroRoster.Rarities[shown.rarity]
	local accent = rarity.color
	local card = new("TextButton", {
		Name = hero.id,
		Text = "",
		AutoButtonColor = true,
		BackgroundColor3 = C.RosterPaper,
		BorderSizePixel = 0,
		LayoutOrder = order,
	}, parent)
	corner(card, 12)
	stroke(card, if inTeam then C.JadeButton else C.RosterBorder, if inTeam then 2.5 else 1, 0)

	local portrait = RosterPortraits.create(
		shown.id,
		if state then C.RosterDark:Lerp(SeriesUI.color(shown.series), 0.22) else C.PortraitLocked,
		2
	)
	portrait.Name = "Portrait"
	portrait.Position = UDim2.fromOffset(5, 5)
	portrait.Size = UDim2.new(1, -10, 0, PORTRAIT_HEIGHT)
	portrait.ClipsDescendants = true
	portrait.Parent = card
	corner(portrait, 9)

	local rarityTag = pill(portrait, rarity.label, C.RosterDark, 72, 18)
	rarityTag.Name = "Rarity"
	rarityTag.AnchorPoint = Vector2.new(1, 0)
	rarityTag.Position = UDim2.new(1, -4, 0, 4)
	rarityTag.ZIndex = 6
	frame(rarityTag, {
		Position = UDim2.fromOffset(0, 2),
		Size = UDim2.new(0, 3, 1, -4),
		BackgroundColor3 = accent,
		ZIndex = 7,
	})

	local have = if snapshot then snapshot.shards[hero.id] or 0 else 0
	local status = label(
		portrait,
		if state then (if inTeam then "In team" else "Owned") else `Locked · {have}/{rarity.unlockShards} shards`,
		{
			Name = if state then (if inTeam then "InTeam" else "Owned") else "Locked",
			Position = UDim2.new(0, 4, 1, -22),
			Size = UDim2.new(1, if state then -touch(30) - 8 else -8, 0, 18),
			BackgroundColor3 = if inTeam then C.JadeButton else C.RosterDark,
			BackgroundTransparency = 0,
			FontFace = SANS_BOLD,
			TextSize = TS.Badge,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextWrapped = false,
			ZIndex = 6,
		},
		"dark"
	)
	status.TextColor3 = C.RosterPaper
	if state then
		label(portrait, "Train ready", {
			Name = "TrainReady",
			Position = UDim2.new(0, 4, 1, -42),
			Size = UDim2.new(1, -touch(30) - 8, 0, 17),
			BackgroundColor3 = C.RosterDark,
			BackgroundTransparency = 0,
			FontFace = SANS_BOLD,
			TextSize = TS.Badge,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextWrapped = false,
			Visible = RewardFollowUp.canTrain(state, totalGold()),
			ZIndex = 6,
		}, "dark", "accent")
	end

	local plate = frame(card, {
		Name = "NamePlate",
		Position = UDim2.fromOffset(9, PORTRAIT_HEIGHT + 9),
		Size = UDim2.new(1, -18, 1, -(PORTRAIT_HEIGHT + 16)),
		BackgroundTransparency = 1,
	})
	new("UIListLayout", {
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 2),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, plate)
	label(plate, shown.name, {
		Name = "HeroName",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = SERIF_BOLD,
		TextSize = TS.HeroName,
		LayoutOrder = 1,
	}, "paper")
	label(plate, shown.series or SeriesUI.legacy, {
		Name = "Series",
		Size = UDim2.new(1, 0, 0, 14),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextSize = TS.Badge,
		TextWrapped = false,
		TextTruncate = Enum.TextTruncate.AtEnd,
		LayoutOrder = 2,
	}, "paper", "soft")
	local tierSuffix = if shown.stars and shown.tier then ` · {shown.stars}★ {shown.tier}` else ""
	label(plate, (if state then `Lv {fightLevel(state)} · ` else "") .. weaponOf(shown) .. tierSuffix, {
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = SANS,
		TextSize = TS.CardLine,
		LayoutOrder = 3,
	}, "paper")
	local stars = starRow(plate, if state then state.stars else 0, TS.Small, nil, true)
	stars.LayoutOrder = 4

	if state then
		local actionSize = touch(30)
		local action = button(
			card,
			if inTeam then "-" else "+",
			if inTeam then C.Cinnabar else C.JadeButton,
			UDim2.fromOffset(actionSize, actionSize),
			if Narrow.width > 0
				then UDim2.new(1, -5 - actionSize, 0, PORTRAIT_HEIGHT + 5 - actionSize)
				else UDim2.fromOffset(CARD_SIZE.X - 5 - actionSize, PORTRAIT_HEIGHT + 5 - actionSize),
			function()
				PreviewUI.commitHero(hero.id)
			end
		)
		PreviewUI.bind(action, hero.id)
		action.Name = if inTeam then "RemoveFromTeam" else "DeployToTeam"
		action.ZIndex = 8
		action.TextSize = TS.Heading
		rim(action, C.Brass, UITheme.Webtoon.Sizes.Border)
	end

	PreviewUI.bind(card, hero.id)
	card.Activated:Connect(function()
		GoalUI.openDetail(hero.id)
	end)
end

local function sortedHeroes(filter: (Hero) -> boolean): { Hero }
	local list: { Hero } = {}
	for _, hero in AwakenUI.roster() do
		if filter(hero) then
			table.insert(list, hero)
		end
	end
	table.sort(list, function(a, b)
		local aOwned, bOwned = getHeroState(a.id) ~= nil, getHeroState(b.id) ~= nil
		if aOwned ~= bOwned then
			return aOwned
		end
		local aTeam, bTeam = isInTeam(a.id), isInTeam(b.id)
		if aTeam ~= bTeam then
			return aTeam
		end
		local aCP, bCP = heroCP(a.id), heroCP(b.id)
		if aCP ~= bCP then
			return aCP > bCP
		end
		local aRank, bRank = HeroRoster.Rarities[a.rarity].order, HeroRoster.Rarities[b.rarity].order
		if aRank ~= bRank then
			return aRank > bRank
		end
		return a.id < b.id
	end)
	return list
end

local function renderGrid()
	PreviewUI.hover = nil
	PreviewUI.focus = nil
	PreviewUI.update()
	clear(grid)
	clear(rosterFlow)
	local list = sortedHeroes(function(hero)
		return SeriesUI.matches(hero, seriesFilter) and matchesSearch(hero, searchText)
	end)
	local phone = Viewport.isPhone()
	rosterCount = #list
	grid.Visible = not phone
	rosterFlow.Visible = phone
	for order, hero in list do
		buildHeroCard(if phone then rosterFlow else grid, hero, order)
	end
end

local function renderSeriesFilters()
	local function addFilter(controlName: string, value: string, displayName: string, order: number, accent: Color3)
		local active = seriesFilter == value
		local existing = seriesFilters:FindFirstChild(controlName)
		local control: TextButton
		if existing and existing:IsA("TextButton") then
			control = existing
		else
			control = button(seriesFilters, displayName, C.RosterDark, UDim2.new(), UDim2.new(), function()
				if seriesFilter == value then
					return
				end
				seriesFilter = value
				renderSeriesFilters()
				renderGrid()
				resizePanel()
			end)
			control.Name = controlName
			control.LayoutOrder = order
			control.TextSize = TS.Filter
			control.TextColor3 = C.RosterPaper
		end
		control.BackgroundColor3 = if active then C.JadeButton else C.RosterDark
		rim(control, if active then C.Brass else accent, if active then 2 else 1)
	end
	addFilter("AllSeriesFilter", SeriesUI.all, SeriesUI.all, 1, C.RosterBorder)
	for order, bond in BondConfig.SeriesBonds do
		addFilter(bond.id, bond.key, SeriesUI.labels[bond.key] or bond.key, order + 1, bond.color)
	end
	addFilter("LegacyFilter", SeriesUI.legacy, SeriesUI.legacy, #BondConfig.SeriesBonds + 2, C.RosterBorder)
end

-- The deployed team's power as the arena fights with it (passives and bonds included): the
-- same figure as the arena HUD and the Storyline. Falls back to the roster sum until the arena reports.
local function teamPower(): number
	local power = player:GetAttribute(HeroLineupRemotes.Attributes.BattlePower)
	if typeof(power) ~= "number" then
		power = player:GetAttribute(HeroLineupRemotes.Attributes.CP)
	end
	return if typeof(power) == "number" then power else 0
end

local function renderLineup()
	renderTeamTabs()
	renderSlots()
	renderActiveBonds()
	renderSeriesFilters()
	renderGrid()
	cpValue.Text = `CP {formatNumber(teamPower())}`
	ownedLabel.Text = `Owned {goldNumber(`{ownedCount()} / {#AwakenUI.roster()}`)}`
end

searchBox:GetPropertyChangedSignal("Text"):Connect(function()
	searchText = searchBox.Text
	if isOpen and view == "lineup" then
		renderGrid()
		resizePanel()
	end
end)

-- Bonds popup ------------------------------------------------------------------------------------

local bondsOverlay = frame(panel, {
	Name = "BondsOverlay",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = C.Lacquer,
	BackgroundTransparency = 0.45,
	Visible = false,
	ZIndex = 30,
})
local bondsModal = frame(bondsOverlay, {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.52),
	Size = UDim2.fromOffset(660, 500),
	BackgroundColor3 = C.Parchment,
	ZIndex = 31,
})
corner(bondsModal, 6)
stroke(bondsModal, C.Gold, 3, 0)
gradient(bondsModal, C.Paper, C.Parchment)
local bondsHeader = frame(bondsModal, {
	Size = UDim2.new(1, 0, 0, 46),
	BackgroundColor3 = C.Lacquer,
	ZIndex = 32,
})
WebtoonPanel.dress(bondsHeader, { surface = "dark" })
Narrow.bondsHeading = label(bondsHeader, "FORMATIONS & SERIES BONDS", {
	TextXAlignment = Enum.TextXAlignment.Center,
	FontFace = SERIF_BOLD,
	TextSize = TS.Heading,
	ZIndex = 33,
}, "dark", "accent")
local bondsClose = button(bondsHeader, "X", C.Crimson, UDim2.fromOffset(32, 32), UDim2.new(1, -40, 0, 7), function()
	Milestone.teardown()
	bondsOverlay.Visible = false
	if Narrow.bonds then
		Narrow.bonds = false
		render()
		local window = panel:FindFirstAncestorWhichIsA("ScrollingFrame")
		if window then
			window.CanvasPosition = Vector2.new(0, Narrow.returnScroll)
		end
	end
end)

bondsClose.ZIndex = 34
local bondsList = new("ScrollingFrame", {
	Position = UDim2.fromOffset(12, 56),
	Size = UDim2.new(1, -24, 1, -68),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ScrollBarThickness = 6,
	ScrollBarImageColor3 = C.Lacquer,
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ZIndex = 32,
}, bondsModal)
new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, bondsList)

-- 陣法 One row per formation at the head of the Bonds list, with the button that puts the team in it.
local function renderFormations()
	local inUse = if snapshot then snapshot.formation else 0
	local cleared = player:GetAttribute(StorylineConfig.STAGE_ATTRIBUTE)
	local count = #FormationConfig.Formations
	local compact = Narrow.width > 0
	for index, formation in FormationConfig.Formations do
		local active = index == inUse
		local unlocked = FormationConfig.isUnlocked(index, cleared)
		local row = frame(bondsList, {
			Name = `Formation{index}`,
			Size = UDim2.new(1, -8, 0, if compact then 114 else 54),
			BackgroundColor3 = if active then C.Paper else C.Tan,
			LayoutOrder = index - count - 1,
			ZIndex = 33,
		})
		corner(row, 3)
		stroke(row, if active then C.Gold else C.ParchmentDim, if active then 2 else 1, 0)
		label(row, `{formation.name} formation`, {
			Position = UDim2.fromOffset(12, 4),
			Size = UDim2.new(1, if compact then -24 else -180, 0, 22),
			FontFace = SERIF_BOLD,
			TextSize = TS.Small,
			TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 34,
		}, "paper")
		label(row, FormationConfig.describe(index), {
			Position = UDim2.fromOffset(12, 28),
			Size = UDim2.new(1, if compact then -24 else -180, 0, if compact then 32 else 20),
			FontFace = NUMBERS,
			TextSize = TS.Caption,
			TextWrapped = compact,
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 34,
		}, "paper", if active then "accent" else "soft")
		local use = button(
			row,
			if active then "In use" elseif unlocked then "Use" else `Clear Stage {formation.stage}`,
			if active then C.LacquerSoft elseif unlocked then C.JadeButton else C.LacquerSoft,
			if compact then UDim2.new(1, -24, 0, touch(38)) else UDim2.fromOffset(150, touch(38)),
			if compact then UDim2.fromOffset(12, 62) else UDim2.new(1, -160, 0.5, -touch(38) / 2),
			function()
				if unlocked and not active then
					send(Actions.SetFormation, index)
				end
			end
		)
		use.TextSize = TS.Caption
		use.ZIndex = 34
	end
end

local function renderBondsPopup()
	clear(bondsList)
	local compact = Narrow.width > 0
	label(
		bondsList,
		`Heroes start each battle with +{BondConfig.CAMPAIGN_STARTING_ENERGY} Energy in their own Manhwa World.`,
		{
			Name = "CampaignSeriesPerk",
			Size = UDim2.new(1, -8, 0, if compact then 58 else 42),
			LayoutOrder = -#FormationConfig.Formations - 2,
			TextSize = TS.Caption,
			TextWrapped = true,
			ZIndex = 33,
		},
		"paper",
		"soft"
	)
	renderFormations()
	local ids: { string } = {}
	for _, heroId in getActiveTeam() do
		if heroId ~= EMPTY then
			table.insert(ids, heroId)
		end
	end
	for order, entry in BondConfig.getProgress(ids) do
		local bond = entry.bond
		if bond.kind ~= "Series" and bond.kind ~= "Alliance" then
			continue
		end
		local maxCount = bond.tiers[#bond.tiers].count
		local row = frame(bondsList, {
			Name = bond.id,
			Size = UDim2.new(1, -8, 0, if compact then 54 + 36 * #bond.tiers else 22 * math.max(2, #bond.tiers) + 10),
			BackgroundColor3 = if entry.activeTier then C.Paper else C.Tan,
			LayoutOrder = order,
			ZIndex = 33,
		})
		corner(row, 3)
		stroke(row, if entry.activeTier then bond.color else C.ParchmentDim, if entry.activeTier then 2 else 1, 0)
		local seal = frame(row, {
			AnchorPoint = Vector2.new(0, 0.5),
			Position = if compact then UDim2.fromOffset(8, 26) else UDim2.new(0, 8, 0.5, 0),
			Size = UDim2.fromOffset(40, 40),
			BackgroundColor3 = bond.color:Lerp(C.Lacquer, 0.2),
			BackgroundTransparency = if entry.activeTier then 0 else 0.35,
			ZIndex = 34,
		})
		corner(seal, 3)
		stroke(seal, C.Brass, 1, 0.2)
		label(seal, tostring(entry.count), {
			TextXAlignment = Enum.TextXAlignment.Center,
			FontFace = NUMBERS,
			TextSize = TS.Body,
			ZIndex = 35,
		}, "dark")
		inkRule(row, UDim2.fromOffset(55, 6), UDim2.new(0, 2, 1, -12), true)
		label(row, bond.name, {
			Position = UDim2.fromOffset(64, 4),
			Size = if compact then UDim2.new(1, -72, 0, 22) else UDim2.fromOffset(236, 22),
			FontFace = SERIF_BOLD,
			TextSize = TS.Small,
			TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 34,
		}, "paper")
		local unit = if bond.kind == "Alliance" then "different series" else "heroes in lineup"
		label(row, `{entry.count} / {maxCount} {unit}`, {
			Position = UDim2.fromOffset(64, 26),
			Size = if compact then UDim2.new(1, -72, 0, 20) else UDim2.fromOffset(236, 20),
			FontFace = NUMBERS,
			TextSize = TS.Caption,
			ZIndex = 34,
		}, "paper", "soft")
		for index, tier in bond.tiers do
			local reached = entry.count >= tier.count
			label(row, `({tier.count}) {BondConfig.describeBonus(tier.bonus)}`, {
				Position = if compact
					then UDim2.fromOffset(64, 48 + (index - 1) * 36)
					else UDim2.fromOffset(306, 4 + (index - 1) * 22),
				Size = if compact then UDim2.new(1, -72, 0, 36) else UDim2.fromOffset(320, 22),
				FontFace = NUMBERS,
				TextSize = TS.Small,
				TextWrapped = compact,
				ZIndex = 34,
			}, "paper", if reached then "accent" else "soft")
		end
	end
end

local bondsButton = button(bondsButtonHolder, "Bonds", C.JadeButton, UDim2.fromScale(1, 1), UDim2.new(), function()
	Milestone.teardown()
	renderBondsPopup()
	-- The phone panel is as tall as the whole roster, so its centre is far below the screen: open the popup
	-- at the top of what the sheet is showing instead.
	local window = if Viewport.isPhone() then panel:FindFirstAncestorWhichIsA("ScrollingFrame") else nil
	if Narrow.width > 0 then
		Narrow.bonds = true
		Narrow.returnScroll = if window then window.CanvasPosition.Y else 0
		bondsOverlay.Visible = true
		render()
		if window then
			window.CanvasPosition = Vector2.zero
		end
		return
	end
	if window then
		bondsModal.AnchorPoint = Vector2.new(0.5, 0)
		bondsModal.Position = UDim2.new(0.5, 0, 0, window.CanvasPosition.Y + Viewport.GAP_MIN)
	else
		bondsModal.AnchorPoint = Vector2.new(0.5, 0.5)
		bondsModal.Position = UDim2.fromScale(0.5, 0.52)
	end
	bondsOverlay.Visible = true
end)
bondsButton.TextSize = TS.Body

-- View 2: Hero detail ----------------------------------------------------------------------------

local STAT_COLORS: { [string]: Color3 } = { ATK = C.ATK, HP = C.HP, DEF = C.DEF, SPD = C.SPD }
-- The same hues deepened so they stay legible as text on the tan parchment tabs.
local STAT_TEXT: { [string]: Color3 } = {}
for stat, color in STAT_COLORS do
	STAT_TEXT[stat] = color:Lerp(C.InkLine, 0.35)
end
local DETAIL_TABS = { "Upgrade", "Star Up", "Ascend", "Arts" }

local function buildStage(parent: Instance, hero: Hero, owned: boolean, stars: number, narrowWidth: number?)
	local lift = if narrowWidth then 148 else 0
	local stage = frame(parent, {
		Name = "Stage",
		Position = UDim2.fromOffset(14, 12),
		Size = UDim2.fromOffset(narrowWidth or 330, 544 - lift),
		BackgroundColor3 = C.RosterDark,
		ClipsDescendants = true,
	})
	corner(stage, 10)
	stroke(stage, C.RosterBorder, 1.5)
	frame(stage, { Size = UDim2.new(1, 0, 0, 3), BackgroundColor3 = C.Brass })

	label(stage, hero.name, {
		Name = "HeroName",
		Position = UDim2.fromOffset(16, 12),
		Size = UDim2.new(1, -32, 0, 64),
		FontFace = SERIF_BOLD,
		TextSize = 26,
		TextWrapped = true,
	}, "dark")
	label(stage, hero.series or SeriesUI.legacy, {
		Position = UDim2.fromOffset(16, 78),
		Size = UDim2.new(1, -32, 0, 23),
		FontFace = SANS,
		TextSize = TS.Body,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, "dark", "soft")

	local portrait = RosterPortraits.create(
		hero.id,
		if owned then C.RosterDark:Lerp(SeriesUI.color(hero.series), 0.32) else C.PortraitLocked,
		2
	)
	portrait.Position = UDim2.fromOffset(14, 111)
	portrait.Size = UDim2.new(1, -28, 0, 346 - lift)
	portrait.Parent = stage
	corner(portrait, 9)
	stroke(portrait, C.RosterBorder, 1)
	label(stage, hero.title, {
		Position = UDim2.fromOffset(16, 466 - lift),
		Size = UDim2.new(1, -32, 0, 34),
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = SERIF,
		TextSize = TS.Body,
		TextWrapped = true,
	}, "dark")
	if owned then
		local starsRow = starRow(stage, stars, 18)
		starsRow.AnchorPoint = Vector2.new(0.5, 0)
		starsRow.Position = UDim2.new(0.5, 0, 0, 508 - lift)
	else
		label(stage, "Locked", {
			Position = UDim2.fromOffset(16, 506 - lift),
			Size = UDim2.new(1, -32, 0, 22),
			TextXAlignment = Enum.TextXAlignment.Center,
			TextSize = TS.Small,
		}, "dark", "soft")
	end
end

local function statBox(parent: Instance, stat: string, value: number, x: number, y: number, width: number)
	local color = STAT_COLORS[stat]
	local box = frame(parent, {
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(width, 58),
		BackgroundColor3 = color,
	})
	corner(box, 6)
	stroke(box, color:Lerp(C.Lacquer, 0.5), 1.5, 0)
	gradient(box, Color3.new(1, 1, 1), Color3.new(0.8, 0.8, 0.8))
	label(box, stat, {
		Position = UDim2.fromOffset(10, 4),
		Size = UDim2.new(1, -20, 0, 18),
		FontFace = NUMBERS,
		TextSize = TS.Caption,
	}, "dark")
	label(box, formatNumber(value), {
		Position = UDim2.fromOffset(10, 22),
		Size = UDim2.new(1, -20, 0, 32),
		FontFace = NUMBERS,
		TextSize = 24,
	}, "dark")
end

local function skillMedallions(
	parent: Instance,
	hero: Hero,
	level: number,
	narrowWidth: number?,
	offset: number
): number
	local skills = {
		{ name = hero.active.name, description = hero.active.description, unlock = 0, tag = "Active" },
	}
	for _, passive in hero.passives do
		table.insert(skills, {
			name = passive.name,
			description = passive.description,
			unlock = passive.unlockLevel,
			tag = `Lv {passive.unlockLevel}`,
		})
	end
	for index, skill in skills do
		local unlocked = level >= skill.unlock
		local columnWidth = if narrowWidth then math.floor((narrowWidth - 6) / 2) else 142
		local x = if narrowWidth then ((index - 1) % 2) * (columnWidth + 6) else 20 + (index - 1) * 150
		local y = offset + (if narrowWidth then 348 + ((index - 1) // 2) * 114 else 176)
		local medallion = new("TextButton", {
			Position = UDim2.fromOffset(x + (columnWidth - 66) / 2, y),
			Size = UDim2.fromOffset(66, 66),
			BackgroundColor3 = if index == 1 then C.Crimson else SeriesUI.color(hero.series),
			Text = "",
			AutoButtonColor = true,
			BorderSizePixel = 0,
		}, parent)
		round(medallion)
		stroke(
			medallion,
			if selectedSkill == index - 1 then C.GoldPale else C.Gold,
			if selectedSkill == index - 1 then 4 else 2,
			0
		)
		gradient(medallion, Color3.new(1, 1, 1), Color3.new(0.65, 0.65, 0.65))
		label(medallion, if index == 1 then "Active" else tostring(index - 1), {
			TextXAlignment = Enum.TextXAlignment.Center,
			FontFace = SANS_BOLD,
			TextSize = TS.Caption,
		}, "dark")
		if not unlocked then
			local lock = frame(medallion, {
				Size = UDim2.fromScale(1, 1),
				BackgroundColor3 = C.Lacquer,
				BackgroundTransparency = 0.3,
				ZIndex = 3,
			})
			round(lock)
			label(lock, `Train to\nLv {skill.unlock}`, {
				TextXAlignment = Enum.TextXAlignment.Center,
				FontFace = SANS_BOLD,
				TextSize = TS.Caption,
				ZIndex = 4,
			}, "dark", "accent")
		end
		label(parent, skill.name, {
			Position = UDim2.fromOffset(x, y + 68),
			Size = UDim2.fromOffset(columnWidth, 18),
			TextXAlignment = Enum.TextXAlignment.Center,
			FontFace = SANS_BOLD,
			TextSize = 15,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextWrapped = false,
		})
		label(parent, if index == 1 then "Active" else `Passive · {skill.tag}`, {
			Position = UDim2.fromOffset(x, y + 84),
			Size = UDim2.fromOffset(columnWidth, 14),
			TextXAlignment = Enum.TextXAlignment.Center,
			FontFace = SANS,
			TextSize = 15,
			TextColor3 = UITheme.webtoonTextOn("paper", "soft"),
		})
		medallion.Activated:Connect(function()
			selectedSkill = index - 1
			render()
		end)
	end
	local chosen = skills[selectedSkill + 1]
	local descriptionY = offset + (if narrowWidth then 348 + math.ceil(#skills / 2) * 114 else 280)
	local descriptionHeight = if narrowWidth then 98 else 48
	local descBox = frame(parent, {
		Position = UDim2.fromOffset(0, descriptionY),
		Size = UDim2.fromOffset(narrowWidth or 630, descriptionHeight),
		BackgroundColor3 = C.Tan,
	})
	corner(descBox, 6)
	label(descBox, `{chosen.name}: {chosen.description}`, {
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(1, -24, 1, 0),
		FontFace = SANS,
		TextSize = 15,
	})
	return descriptionY + descriptionHeight
end

local RESET_CONFIRM_SECONDS = 4

local refreshTrainingAccent: (() -> ())? = nil

local function renderUpgradeTab(content: Frame, hero: Hero, state: HeroLineupRemotes.HeroView)
	local cap = HeroRoster.getLevelCap(state.stars, state.ascension)
	local headroom = cap - state.level
	local nextCost = if headroom > 0 then HeroRoster.getLevelCost(state.level) else 0
	local tenCost = HeroRoster.getLevelRangeCost(state.level, math.min(10, headroom))
	local maxCost = HeroRoster.getLevelRangeCost(state.level, headroom)
	label(
		content,
		(
			if headroom > 0
				then `Lv {state.level} → {state.level + 1} costs {formatNumber(nextCost)} Won. Won on hand: {formatNumber(
					totalGold()
				)}.`
				else `{hero.name} is at the Lv {cap} cap. Ascend to raise it.`
		)
			.. (
				if fightLevel(state) > state.level
					then ` Fights at Lv {fightLevel(state)}: power passed on by your five highest heroes.`
					else ""
			),
		{
			Position = UDim2.fromOffset(14, 10),
			Size = UDim2.new(1, -28, 0, 40),
			TextSize = 15,
		}
	)
	local trainButton = button(
		content,
		`Level +1\n{formatNumber(nextCost)} Won`,
		C.JadeButton,
		UDim2.fromOffset(124, 52),
		UDim2.fromOffset(14, 60),
		function()
			send(Actions.Level, hero.id, 1)
		end
	)
	trainButton.TextSize = TS.Caption
	local pulseTrain = WebtoonPanel.bindReadyPulse(trainButton, C.Brass)
	local function refreshTrain()
		pulseTrain(RewardFollowUp.canTrain(state, totalGold()))
	end
	refreshTrain()
	refreshTrainingAccent = refreshTrain
	button(
		content,
		`Level +10\n{formatNumber(tenCost)} Won`,
		C.JadeButton,
		UDim2.fromOffset(124, 52),
		UDim2.fromOffset(146, 60),
		function()
			send(Actions.Level, hero.id, 10)
		end
	).TextSize =
		TS.Caption
	button(
		content,
		`Level Max\n{formatNumber(maxCost)} Won`,
		C.JadeDeep,
		UDim2.fromOffset(124, 52),
		UDim2.fromOffset(278, 60),
		function()
			send(Actions.Level, hero.id, "max")
		end
	).TextSize =
		TS.Caption
	-- 散功 Reset: back to Lv 1 for every Coin the levels cost. A second tap confirms.
	local refund = HeroRoster.getResetRefund(state.level)
	label(content, "Level Max buys as many levels as your Won allow. Passives unlock at Lv 25, 100 and 200.", {
		Position = UDim2.fromOffset(14, 116),
		Size = if refund > 0 then UDim2.fromOffset(250, 52) else UDim2.new(1, -28, 0, 44),
		TextSize = 15,
		TextColor3 = UITheme.webtoonTextOn("paper", "soft"),
	})
	if refund > 0 then
		local armedAt = -math.huge
		local reset: TextButton
		reset = button(
			content,
			`Reset to Lv 1\n+{formatNumber(refund)} Won`,
			C.Rosewood,
			UDim2.fromOffset(130, 48),
			UDim2.fromOffset(272, 118),
			function()
				if os.clock() - armedAt < RESET_CONFIRM_SECONDS then
					armedAt = -math.huge
					send(Actions.ResetLevel, hero.id)
				else
					armedAt = os.clock()
					reset.Text = "Tap again\nto reset"
				end
			end
		)
		reset.TextSize = TS.Caption
	end
end

local function renderStarTab(content: Frame, hero: Hero, state: HeroLineupRemotes.HeroView)
	local shown = AwakenUI.displayHero(hero)
	local path = HeroRoster.getAwakening(hero.id)
	local awakened = AwakenUI.isAwakened(hero.id)
	local shardCost, goldCost = HeroRoster.getStarUpCost(state.stars)
	local current = HeroRoster.computeStats(shown.id, fightLevel(state), state.stars, nil, state.ascension)
	if not shardCost or not goldCost then
		label(content, `{shown.name} has reached {HeroRoster.MAX_STARS} stars.`, {
			Position = UDim2.fromOffset(14, 8),
			Size = UDim2.new(1, -28, 0, 24),
			FontFace = SERIF_BOLD,
			TextSize = 15,
		})
	else
		local nextStats = HeroRoster.computeStats(shown.id, fightLevel(state), state.stars + 1, nil, state.ascension)
		label(
			content,
			`{state.stars}★ → {state.stars + 1}★   ·   Cap {HeroRoster.getLevelCap(state.stars, state.ascension)} → {HeroRoster.getLevelCap(
				state.stars + 1,
				state.ascension
			)}`,
			{
				Position = UDim2.fromOffset(14, 6),
				Size = UDim2.new(1, -28, 0, 22),
				FontFace = SERIF_BOLD,
				TextSize = 15,
			}
		)
		for index, stat in HeroRoster.STAT_ORDER do
			label(content, `{stat}  {formatNumber(current[stat])} → {formatNumber(nextStats[stat])}`, {
				Position = UDim2.fromOffset(14 + ((index - 1) % 2) * 200, 30 + math.floor((index - 1) / 2) * 20),
				Size = UDim2.fromOffset(196, 20),
				FontFace = SANS_BOLD,
				TextSize = TS.Caption,
				TextColor3 = STAT_TEXT[stat],
			})
		end
		if not path then
			label(
				content,
				`Needs {shardCost} {hero.name} shards and {formatNumber(goldCost)} Won. Recruit or claim Archive chests for shards.`,
				{
					Position = UDim2.fromOffset(14, 78),
					Size = UDim2.new(1, -28, 0, 36),
					TextSize = TS.Caption,
					TextColor3 = UITheme.webtoonTextOn("paper", "soft"),
				}
			)
		end
	end

	if path then
		local evolved = path.evolved
		local tierText = if evolved.stars and evolved.tier then `{evolved.stars}★ {evolved.tier}` else "Awakened"
		local divider = frame(content, {
			Position = UDim2.fromOffset(14, 76),
			Size = UDim2.new(1, -28, 0, 1),
			BackgroundColor3 = C.TanDeep,
		})
		divider.BorderSizePixel = 0
		if awakened then
			label(content, `AWAKENED · {evolved.name} ({tierText})`, {
				Position = UDim2.fromOffset(14, 84),
				Size = UDim2.new(1, -28, 0, 24),
				FontFace = SERIF_BOLD,
				TextSize = TS.Caption,
				TextColor3 = C.JadeDeep,
			})
			label(content, `Active: {evolved.active.name} · Evolved stats, passives & art active.`, {
				Position = UDim2.fromOffset(14, 110),
				Size = UDim2.new(1, -28, 0, 36),
				TextSize = TS.Caption,
				TextColor3 = UITheme.webtoonTextOn("paper", "soft"),
			})
		else
			local AwakeningSources = AwakenUI.sources
			local campaign = AwakenUI.campaign
			local clearedThrough = player:GetAttribute(campaign.CLEARED_THROUGH_ATTRIBUTE)
			local progress = if AwakeningSources
				then AwakeningSources.progressFromClearedThrough(clearedThrough)
				else nil
			local route = if AwakeningSources then AwakeningSources.route(hero.id, progress) else nil
			local matDef = campaign.getMaterial(path.materialId)
			local world = if matDef then campaign.getWorld(matDef.worldId) else nil
			local matName = if matDef then matDef.name else path.materialId
			local ownedMat = if snapshot and snapshot.awakeningMaterials
				then snapshot.awakeningMaterials[path.materialId] or 0
				else 0
			local ownedShards = if snapshot then snapshot.shards[hero.id] or 0 else 0
			local reqs = if snapshot then snapshot.awakeningRequirements else nil
			local reqMet = HeroRoster.canAwaken(hero.id, reqs)
			local starsMet = (evolved.stars or 0) <= HeroRoster.MAX_STARS or state.stars >= HeroRoster.MAX_STARS
			local ready = starsMet and reqMet and ownedMat >= path.materialCost and ownedShards >= path.shardCost
			label(content, `AWAKEN → {evolved.name} ({tierText})`, {
				Position = UDim2.fromOffset(14, 82),
				Size = UDim2.new(1, -28, 0, 20),
				FontFace = SERIF_BOLD,
				TextSize = TS.Caption,
			})
			local statusText = if not starsMet
				then `Requires {HeroRoster.MAX_STARS}★ before 6★ Awakening`
				elseif not reqMet then `Requires Lookism Act 6 (Legend Trial) clear`
				else `{matName}: {ownedMat}/{path.materialCost}  ·  Shards: {ownedShards}/{path.shardCost}`
			if route and (not starsMet or not reqMet) then
				statusText ..= `\n{matName}: {ownedMat}/{path.materialCost}`
			end
			label(content, statusText, {
				Position = UDim2.fromOffset(14, 104),
				Size = UDim2.fromOffset(254, if route then 44 else 40),
				TextSize = TS.Caption,
				TextColor3 = if ready then C.JadeDeep else UITheme.webtoonTextOn("paper", "soft"),
			})
			button(
				content,
				"AWAKEN",
				if ready then C.Crimson else C.LacquerSoft,
				UDim2.fromOffset(130, 44),
				UDim2.fromOffset(276, 106),
				function()
					send(Actions.Awaken, hero.id)
				end
			).TextSize =
				TS.Caption
			if AwakeningSources and route then
				local source = route.source
				local farmY = 152
				local farmHeight = Viewport.TOUCH_MIN
				local sourceHeight = 60
				label(content, `Source · {source.worldName}\nAct {source.actNumber}: {source.actTitle}`, {
					Name = "AwakeningMaterialSource",
					Position = UDim2.fromOffset(14, farmY),
					Size = UDim2.fromOffset(254, sourceHeight),
					TextSize = TS.Caption,
					TextWrapped = true,
					TextTruncate = Enum.TextTruncate.None,
				}, "paper", "soft")
				local farmLink = button(
					content,
					route.buttonText,
					C.LacquerSoft,
					UDim2.fromOffset(130, farmHeight),
					UDim2.fromOffset(276, farmY),
					function()
						AwakeningSources.requestWorld(source.worldId)
						playerGui:SetAttribute("StorylineCampaignIntent", "tower")
						PanelRouter.open("Storyline")
					end
				)
				farmLink.Name = "AwakeningFarmLink"
				farmLink.TextColor3 = UITheme.Webtoon.Colors.CaptionAccent
				local bottom = farmY + math.max(sourceHeight, farmHeight)
				if route.status == "locked" and route.hint then
					local hintHeight = 44
					label(content, route.hint, {
						Name = "AwakeningFarmHint",
						Position = UDim2.fromOffset(14, bottom + 4),
						Size = UDim2.new(1, -28, 0, hintHeight),
						TextSize = TS.Caption,
					}, "paper", "soft")
					bottom += 4 + hintHeight
				end
				if Narrow.width == 0 then
					content.Size = UDim2.fromOffset(content.Size.X.Offset, bottom + 8)
				end
			elseif world then
				label(content, `Source · {world.name} Act {campaign.ACTS_PER_WORLD}`, {
					Name = "AwakeningMaterialSource",
					Position = UDim2.fromOffset(14, 152),
					Size = UDim2.new(1, -28, 0, 18),
					TextSize = TS.Caption,
					TextWrapped = false,
				}, "paper", "soft")
			end
		end
	end
end

local function renderAscendTab(content: Frame, hero: Hero, state: HeroLineupRemotes.HeroView)
	local tier = HeroUpgradeConfig.clampAscension(state.ascension)
	local pips = frame(content, {
		Position = UDim2.fromOffset(14, 10),
		Size = UDim2.fromOffset(150, 22),
		BackgroundTransparency = 1,
	})
	for index = 1, HeroUpgradeConfig.MAX_ASCENSION do
		local pip = frame(pips, {
			Position = UDim2.fromOffset((index - 1) * 26, 3),
			Size = UDim2.fromOffset(16, 16),
			Rotation = 45,
			BackgroundColor3 = if index <= tier then C.Gold else C.TanDeep,
		})
		stroke(pip, C.Lacquer, 1.5, 0)
	end
	label(content, HeroUpgradeConfig.getTierName(tier), {
		Position = UDim2.fromOffset(170, 8),
		Size = UDim2.new(1, -184, 0, 26),
		FontFace = SERIF_BOLD,
		TextSize = 16,
	})

	local cost = HeroUpgradeConfig.getAscendCost(tier)
	if not cost then
		label(content, `{hero.name} has walked every gate. Level cap {HeroRoster.getLevelCap(state.stars, tier)}.`, {
			Position = UDim2.fromOffset(14, 44),
			Size = UDim2.new(1, -28, 0, 40),
			TextSize = 15,
		})
		return
	end

	local cap = HeroRoster.getLevelCap(state.stars, tier)
	local current = HeroRoster.computeStats(hero.id, fightLevel(state), state.stars, nil, tier)
	local nextStats = HeroRoster.computeStats(hero.id, fightLevel(state), state.stars, nil, tier + 1)
	label(content, `Level cap {cap} → {HeroRoster.getLevelCap(state.stars, tier + 1)}`, {
		Position = UDim2.fromOffset(14, 38),
		Size = UDim2.fromOffset(200, 20),
		FontFace = SANS_BOLD,
		TextSize = 15,
	})
	for index, stat in { "ATK", "HP", "DEF" } do
		label(content, `{stat}  {formatNumber(current[stat])} → {formatNumber(nextStats[stat])}`, {
			Position = UDim2.fromOffset(14 + ((index - 1) % 2) * 200, 60 + math.floor((index - 1) / 2) * 20),
			Size = UDim2.fromOffset(196, 20),
			FontFace = SANS_BOLD,
			TextSize = 15,
			TextColor3 = STAT_TEXT[stat],
		})
	end

	local needStars = HeroUpgradeConfig.getRequiredStars(tier)
	local atCap = state.level >= cap
	local hasStars = state.stars >= needStars
	local requirement = if not atCap
		then `Reach Lv {cap} first (now Lv {state.level}).`
		elseif not hasStars then `Needs {needStars}★. Star Up first.`
		else `Ready. Won on hand: {formatNumber(totalGold())}.`
	label(content, requirement, {
		Position = UDim2.fromOffset(14, 104),
		Size = UDim2.fromOffset(250, 36),
		TextSize = 15,
		TextColor3 = if atCap and hasStars then C.JadeDeep else UITheme.webtoonTextOn("paper", "soft"),
	})
	button(
		content,
		`Ascend\n{formatNumber(cost)} Won`,
		if atCap and hasStars then C.Cinnabar else C.LacquerSoft,
		UDim2.fromOffset(130, 52),
		UDim2.fromOffset(276, 104),
		function()
			send(Actions.Ascend, hero.id)
		end
	).TextSize =
		TS.Caption
end

-- 參悟 The hero's technique, its rank, and the button that studies the next rank for Coins.
local function renderArtsTab(content: Frame, hero: Hero, state: HeroLineupRemotes.HeroView)
	local shown = AwakenUI.displayHero(hero)
	local technique = Techniques.get(shown.id, false)
	if not technique then
		label(content, `{hero.name} has no signature technique.`, {
			Position = UDim2.fromOffset(14, 10),
			Size = UDim2.new(1, -28, 0, 40),
			TextSize = 15,
		})
		return
	end
	local rank = Techniques.sanitizeMastery(state.mastery)
	local percent = function(value: number): number
		return math.floor((Techniques.masteryMultiplier(value) - 1) * 100 + 0.5)
	end
	local pips = frame(content, {
		Position = UDim2.fromOffset(14, 10),
		Size = UDim2.fromOffset(150, 22),
		BackgroundTransparency = 1,
	})
	for index = 1, Techniques.MAX_MASTERY do
		local pip = frame(pips, {
			Position = UDim2.fromOffset((index - 1) * 26, 3),
			Size = UDim2.fromOffset(16, 16),
			Rotation = 45,
			BackgroundColor3 = if index <= rank then C.Gold else C.TanDeep,
		})
		stroke(pip, C.Lacquer, 1.5, 0)
	end
	label(content, technique.english, {
		Position = UDim2.fromOffset(170, 8),
		Size = UDim2.new(1, -184, 0, 26),
		FontFace = SERIF_BOLD,
		TextSize = 16,
		TextWrapped = false,
		TextTruncate = Enum.TextTruncate.AtEnd,
	})
	label(
		content,
		`{Techniques.describeKind(technique)}. Rank {rank} / {Techniques.MAX_MASTERY}: +{percent(rank)}% power.`,
		{
			Position = UDim2.fromOffset(14, 40),
			Size = UDim2.new(1, -28, 0, 40),
			TextSize = 15,
		}
	)
	local cost = Techniques.masteryCost(rank)
	local needLevel = Techniques.masteryLevel(rank)
	if not cost or not needLevel then
		label(content, `{hero.name} has mastered this technique.`, {
			Position = UDim2.fromOffset(14, 104),
			Size = UDim2.new(1, -28, 0, 36),
			TextSize = 15,
			TextColor3 = C.JadeDeep,
		})
		return
	end
	local ready = state.level >= needLevel
	label(
		content,
		if ready
			then `Next rank: +{percent(rank + 1)}% power. Won on hand: {formatNumber(totalGold())}.`
			else `Train to Lv {needLevel} first (now Lv {state.level}).`,
		{
			Position = UDim2.fromOffset(14, 104),
			Size = UDim2.fromOffset(250, 36),
			TextSize = 15,
			TextColor3 = if ready then C.JadeDeep else UITheme.webtoonTextOn("paper", "soft"),
		}
	)
	button(
		content,
		`Study\n{formatNumber(cost)} Won`,
		if ready then C.Cinnabar else C.LacquerSoft,
		UDim2.fromOffset(130, 52),
		UDim2.fromOffset(276, 104),
		function()
			send(Actions.Study, hero.id)
		end
	).TextSize =
		TS.Caption
end

local function renderAscendPanel(
	parent: Instance,
	hero: Hero,
	state: HeroLineupRemotes.HeroView?,
	narrowWidth: number?,
	narrowY: number
)
	local ascend = frame(parent, {
		Position = UDim2.fromOffset(if narrowWidth then 0 else 432, if narrowWidth then narrowY else 336),
		Size = UDim2.fromOffset(narrowWidth or 198, 208),
		BackgroundColor3 = C.Lacquer,
	})
	corner(ascend, 6)
	stroke(ascend, C.Gold, 2, 0)
	gradient(ascend, C.LacquerSoft, C.Lacquer)
	label(ascend, if state then "STAR UP" else "UNLOCK", {
		Position = UDim2.fromOffset(0, 8),
		Size = UDim2.new(1, 0, 0, 26),
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = SERIF_BOLD,
		TextSize = 20,
	}, "dark", "accent")
	local have = if snapshot then snapshot.shards[hero.id] or 0 else 0
	local need: number?
	local goldCost: number?
	if state then
		need, goldCost = HeroRoster.getStarUpCost(state.stars)
	else
		need = HeroRoster.Rarities[hero.rarity].unlockShards
	end
	local stars = starRow(ascend, if state then state.stars else 0, 16)
	stars.AnchorPoint = Vector2.new(0.5, 0)
	stars.Position = UDim2.new(0.5, 0, 0, 38)

	local track = frame(ascend, {
		Position = UDim2.fromOffset(14, 66),
		Size = UDim2.new(1, -28, 0, 14),
		BackgroundColor3 = C.IndigoDeep,
	})
	round(track)
	local fill = frame(track, {
		Size = UDim2.fromScale(if need then math.clamp(have / need, 0, 1) else 1, 1),
		BackgroundColor3 = C.Gold,
	})
	round(fill)
	label(ascend, if need then `Shards {have} / {need}` else `Shards {have}`, {
		Position = UDim2.fromOffset(0, 84),
		Size = UDim2.new(1, 0, 0, 20),
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = NUMBERS,
		TextSize = TS.Small,
	}, "dark")
	local path = HeroRoster.getAwakening(hero.id)
	local reserve = if path and not AwakenUI.isAwakened(hero.id) then path.shardCost else 0
	local sellable = math.max(0, have - reserve)
	label(
		ascend,
		if goldCost
			then `{formatNumber(goldCost)} Won`
			elseif state and not need then (if sellable > 0
				then `Max stars · +{formatNumber(HeroRoster.getShardExchange(hero.id, sellable))} Won`
				elseif reserve > 0 then `Max stars · {reserve} for Awakening`
				else "Max stars")
			else "",
		{
			Position = UDim2.fromOffset(0, 104),
			Size = UDim2.new(1, 0, 0, 20),
			TextXAlignment = Enum.TextXAlignment.Center,
			FontFace = NUMBERS,
			TextSize = TS.Small,
		},
		"dark",
		"accent"
	)
	if state and not need then
		-- Max stars: the shards have no other use, so the button exchanges them for Coins.
		button(ascend, "EXCHANGE", C.JadeButton, UDim2.new(1, -28, 0, 44), UDim2.fromOffset(14, 132), function()
			send(Actions.Exchange, hero.id)
		end).TextSize =
			17
	elseif state then
		button(ascend, "STAR UP", C.Crimson, UDim2.new(1, -28, 0, 44), UDim2.fromOffset(14, 132), function()
			send(Actions.StarUp, hero.id)
		end).TextSize =
			17
	else
		-- Phone: both buttons touch-sized and 8px apart (the box grows to hold them), so a tap on Unlock
		-- can never land on Recruit.
		local phone = Viewport.isPhone()
		if phone then
			ascend.Size = UDim2.fromOffset(narrowWidth or 198, 232)
		end
		local unlockSize = if phone then UDim2.new(1, -28, 0, Viewport.TOUCH_MIN) else UDim2.new(1, -28, 0, 30)
		button(ascend, "UNLOCK", C.JadeButton, unlockSize, UDim2.fromOffset(14, if phone then 126 else 128), function()
			send(Actions.Unlock, hero.id)
		end)
		button(
			ascend,
			`Recruit · {HeroRoster.RECRUIT_GOLD_COST} Won`,
			C.Rosewood,
			if phone then UDim2.new(1, -28, 0, Viewport.TOUCH_MIN) else UDim2.new(1, -28, 0, 26),
			UDim2.fromOffset(14, if phone then 178 else 164),
			function()
				send(Actions.Recruit, "gold")
			end
		).TextSize =
			TS.Caption
	end
end

-- The desktop tabs compose small columns. On narrow phones the same controls
-- become a reading-order stack with their existing callbacks and tap heights.
function Narrow.stackDetail(content: Frame, width: number): number
	local rows: { GuiObject } = {}
	for _, child in content:GetChildren() do
		if child:IsA("GuiObject") and child.Visible then
			table.insert(rows, child)
		end
	end
	table.sort(rows, function(a, b)
		if a.Position.Y.Offset == b.Position.Y.Offset then
			return a.Position.X.Offset < b.Position.X.Offset
		end
		return a.Position.Y.Offset < b.Position.Y.Offset
	end)
	local y = 10
	for _, child in rows do
		local height = math.max(child.Size.Y.Offset, 3)
		local rowWidth = if child:IsA("Frame") and child.Size.X.Scale == 0
			then math.min(width - 20, child.Size.X.Offset)
			else width - 20
		if child:IsA("TextLabel") or child:IsA("TextButton") then
			local text = child :: TextLabel
			text.TextWrapped = true
			text.TextTruncate = Enum.TextTruncate.None
			local columns = math.max(1, math.floor((width - 32) / (text.TextSize * 0.64)))
			local lines = 0
			for line in text.Text:gmatch("[^\n]+") do
				lines += math.max(1, math.ceil((utf8.len(line) or #line) / columns))
			end
			height = math.max(height, lines * (text.TextSize + 5) + 6)
			if child:IsA("TextButton") then
				height = math.max(height, Viewport.TOUCH_MIN)
			end
		end
		child.AnchorPoint = Vector2.zero
		child.Position = UDim2.fromOffset(10, y)
		child.Size = UDim2.fromOffset(rowWidth, height)
		y += height + 6
	end
	content.Size = UDim2.fromOffset(width, y + 4)
	return y + 4
end

local function renderDetail()
	GoalUI.controlsHeight = 0
	Narrow.desktopDetailExtra = 0
	refreshTrainingAccent = nil
	clear(detailView)
	local heroId = selectedHeroId
	local hero = if heroId then HeroRoster.getHero(heroId) else nil
	if not hero then
		return
	end
	detailView:SetAttribute("HeroId", hero.id)
	local state = getHeroState(hero.id)
	local shown = AwakenUI.displayHero(hero)
	local rarity = HeroRoster.Rarities[shown.rarity]
	local narrowWidth = if Narrow.width > 0 then Narrow.width - 16 else nil
	buildStage(detailView, shown, state ~= nil, if state then state.stars else 0, narrowWidth)

	local info = frame(detailView, {
		Name = "Info",
		Position = UDim2.fromOffset(356, 12),
		Size = UDim2.fromOffset(narrowWidth or 630, 544 + PreviewUI.space),
		BackgroundTransparency = 1,
	})
	label(info, shown.name, {
		Size = UDim2.fromOffset(narrowWidth or 400, if narrowWidth then 64 else 36),
		FontFace = SERIF_BOLD,
		TextSize = 30,
		TextWrapped = narrowWidth ~= nil,
	})
	local nameWidth = math.min(380, #shown.name * 15 + 10)
	local badgeLabel = if AwakenUI.isAwakened(hero.id)
			and shown.stars
			and shown.tier
		then `{shown.stars}★ {shown.tier}`
		else rarity.label
	local badge = pill(info, badgeLabel, rarity.color, 92, 26)
	badge.Position = UDim2.fromOffset(if narrowWidth then 0 else nameWidth, if narrowWidth then 68 else 6)
	stroke(badge, C.Gold, 1, 0.3)
	local rolePill =
		pill(info, shown.roles, C.Lacquer, if narrowWidth then math.min(190, narrowWidth - 106) else 190, 24)
	rolePill.Position = UDim2.fromOffset(0, if narrowWidth then 100 else 42)
	local style = HeroRoster.Styles[shown.style]
	local stylePill = pill(info, style.name, C.LacquerSoft, 100, 24)
	stylePill.Position =
		UDim2.fromOffset(if narrowWidth then math.min(198, narrowWidth - 100) else 198, if narrowWidth then 100 else 42)

	local level = if state then fightLevel(state) else 0
	local stats = HeroRoster.computeStats(
		shown.id,
		math.max(level, 1),
		if state then state.stars else 1,
		nil,
		if state then state.ascension else nil
	)
	local shards = if snapshot then snapshot.shards[hero.id] or 0 else 0
	local cap = HeroRoster.getLevelCap(if state then state.stars else 1, if state then state.ascension else nil)
	label(
		info,
		if state
			then `Lv. {level} / {cap}     CP {formatNumber(HeroRoster.computeCP(stats))}     Shards {shards}`
			else `Locked     Base CP {formatNumber(HeroRoster.computeCP(stats))}     Shards {shards} / {rarity.unlockShards}`,
		{
			Position = UDim2.fromOffset(0, if narrowWidth then 126 else 72),
			Size = UDim2.fromOffset(narrowWidth or 470, if narrowWidth then 38 else 28),
			FontFace = NUMBERS,
			TextSize = TS.Body,
		}
	)
	if state then
		local inTeam = isInTeam(hero.id)
		local teamAction = button(
			info,
			if inTeam then "Remove from team" else "Deploy",
			if inTeam then C.Crimson else C.JadeButton,
			UDim2.fromOffset(narrowWidth or 150, touch(32)),
			UDim2.fromOffset(if narrowWidth then 0 else 480, if narrowWidth then 168 else 82 - touch(32) / 2),
			function()
				PreviewUI.commitHero(hero.id)
			end
		)
		teamAction.Name = if inTeam then "RemoveFromTeam" else "Deploy"
	end

	local preview = PreviewUI.candidate(hero.id)
	local previewOffset = if state then PreviewUI.space else 0
	if state then
		local strip = PreviewUI.strip(
			info,
			UDim2.fromOffset(0, if narrowWidth then 216 else 106),
			UDim2.fromOffset(narrowWidth or 630, PreviewUI.height)
		)
		PreviewUI.show(strip, preview)
	end
	for index, stat in HeroRoster.STAT_ORDER do
		local statWidth = if narrowWidth then math.floor((narrowWidth - 8) / 2) else 146
		local x = if narrowWidth then ((index - 1) % 2) * (statWidth + 8) else (index - 1) * 161
		local y = previewOffset + (if narrowWidth then 218 + ((index - 1) // 2) * 64 else 108)
		statBox(info, stat, stats[stat], x, y, statWidth)
	end
	local skillsBottom = skillMedallions(info, shown, level, narrowWidth, previewOffset)
	local tabsY = if narrowWidth then skillsBottom + 8 else 336 + previewOffset
	local tabsHeight = if narrowWidth and state then 2 * touch(30) + 6 else touch(30)
	local contentY = tabsY + (if narrowWidth and not state then 0 else tabsHeight + 6)
	local kind: GoalTracker.Kind? = if detailTab == "Upgrade"
		then "level"
		elseif detailTab == "Star Up" then "star"
		elseif detailTab == "Ascend" then "ascend"
		else nil
	if state and kind then
		local pin = GoalTracker.getPin()
		local function toggle(goalKind: GoalTracker.Kind, caption: string, x: number, width: number)
			local pinned = pin ~= nil and pin.heroId == hero.id and pin.kind == goalKind
			local control = button(
				info,
				if pinned then (if goalKind == "awaken" then "Unpin Awaken" else "Unpin") else caption,
				C.RosterDark,
				UDim2.fromOffset(width, touch(30)),
				UDim2.fromOffset(x, contentY),
				function()
					if pinned then
						GoalTracker.unpin()
					else
						GoalTracker.pin(hero.id, goalKind)
					end
				end
			)
			control.Name = if goalKind == "awaken" then "PinAwakenGoal" else "PinGoal"
			control.FontFace = SANS_BOLD
		end
		local width = math.min(136, math.floor(((narrowWidth or 420) - 6) / 2))
		toggle(kind, "Pin goal", 0, width)
		if kind == "star" and HeroRoster.getAwakening(hero.id) then
			toggle("awaken", "Pin Awaken", width + 6, width)
		end
		GoalUI.controlsHeight = touch(30) + 6
		contentY += GoalUI.controlsHeight
	end

	local tabs = frame(info, {
		Position = UDim2.fromOffset(0, tabsY),
		Size = UDim2.fromOffset(narrowWidth or 420, tabsHeight),
		BackgroundTransparency = 1,
	})
	local content = frame(info, {
		Position = UDim2.fromOffset(0, contentY),
		Size = UDim2.fromOffset(narrowWidth or 420, 172),
		BackgroundColor3 = C.Tan,
	})
	corner(content, 6)
	stroke(content, C.TanDeep, 2, 0)
	if state then
		for index, tabName in DETAIL_TABS do
			local active = detailTab == tabName
			local tabWidth = if narrowWidth then math.floor((narrowWidth - 12) / 3) else 80
			local tab = plaqueTab(tabs, tabName, active, UDim2.fromOffset(tabWidth, touch(30)), function()
				if detailTab ~= tabName then
					Milestone.teardown()
				end
				detailTab = tabName
				render()
			end)
			tab.Position = UDim2.fromOffset(
				if narrowWidth then ((index - 1) % 3) * (tabWidth + 6) else (index - 1) * 85,
				if narrowWidth then ((index - 1) // 3) * (touch(30) + 6) else 0
			)
		end
		if detailTab == "Star Up" then
			renderStarTab(content, hero, state)
		elseif detailTab == "Ascend" then
			renderAscendTab(content, hero, state)
		elseif detailTab == "Arts" then
			renderArtsTab(content, hero, state)
		else
			renderUpgradeTab(content, hero, state)
		end
	else
		label(
			content,
			`{hero.name} is locked. Collect {rarity.unlockShards} shards through Recruit or Archive chests, then Unlock.`,
			{
				Position = UDim2.fromOffset(14, 10),
				Size = UDim2.new(1, -28, 0, 60),
				TextSize = 15,
			}
		)
	end
	local ascendY = if narrowWidth then contentY + Narrow.stackDetail(content, narrowWidth) + 8 else 336 + previewOffset
	renderAscendPanel(info, hero, state, narrowWidth, ascendY)
	if narrowWidth then
		Narrow.detailHeight = ascendY + (if state then 208 else 232)
		info.Size = UDim2.fromOffset(narrowWidth, Narrow.detailHeight)
	else
		Narrow.desktopDetailExtra = content.Size.Y.Offset - 172
		info.Size += UDim2.fromOffset(0, GoalUI.controlsHeight + Narrow.desktopDetailExtra)
	end
end

-- View 3: Archive --------------------------------------------------------------------------------

local ARCHIVE_COLUMNS = 5
local ARCHIVE_CELL = Vector2.new(108, 184)
local ARCHIVE_GAP = Vector2.new(7, 10)
local archiveResultCount = 0

local archiveFrame = frame(archiveView, {
	Position = UDim2.fromOffset(14, 12),
	Size = UDim2.fromOffset(972, 544),
	BackgroundColor3 = C.Maroon,
})
corner(archiveFrame, 6)
stroke(archiveFrame, C.Gold, 2.5, 0)
gradient(archiveFrame, C.Maroon, C.Lacquer)
local archiveInner = frame(archiveFrame, {
	Position = UDim2.fromOffset(8, 8),
	Size = UDim2.new(1, -16, 1, -16),
	BackgroundTransparency = 1,
})
stroke(archiveInner, C.Gold, 1, 0.55)
corner(archiveInner, 6)

Narrow.archiveTitle = label(archiveInner, "Hero Archive", {
	Position = UDim2.fromOffset(14, 10),
	Size = UDim2.fromOffset(210, 32),
	FontFace = SERIF_BOLD,
	TextSize = 20,
}, "dark", "accent")
local archiveSearchBox = new("TextBox", {
	Position = UDim2.fromOffset(226, 12),
	Size = UDim2.fromOffset(170, 30),
	BackgroundColor3 = C.Parchment,
	PlaceholderText = "Search archive",
	PlaceholderColor3 = UITheme.webtoonTextOn("paper", "soft"),
	Text = "",
	FontFace = SANS,
	TextSize = 15,
	TextColor3 = UITheme.webtoonTextOn("paper"),
	ClearTextOnFocus = false,
	TextXAlignment = Enum.TextXAlignment.Left,
}, archiveInner)
corner(archiveSearchBox, 6)
new("UIPadding", { PaddingLeft = UDim.new(0, 10) }, archiveSearchBox)

local archiveCounter = label(archiveInner, "0 / 16", {
	Position = UDim2.fromOffset(408, 12),
	Size = UDim2.fromOffset(70, 30),
	TextXAlignment = Enum.TextXAlignment.Center,
	FontFace = NUMBERS,
	TextSize = 18,
}, "dark", "accent")
local archiveTrack = frame(archiveInner, {
	Position = UDim2.fromOffset(486, 20),
	Size = UDim2.fromOffset(270, 14),
	BackgroundColor3 = C.IndigoDeep,
})
round(archiveTrack)
stroke(archiveTrack, C.Gold, 1, 0.4)
local archiveFill = frame(archiveTrack, { Size = UDim2.fromScale(0, 1), BackgroundColor3 = C.Gold })
round(archiveFill)
for _, milestone in HeroRoster.ArchiveMilestones do
	local tick = frame(archiveTrack, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(math.clamp(milestone.owned / #HeroRoster.LaunchHeroes, 0, 1), 0.5),
		Size = UDim2.fromOffset(4, 20),
		BackgroundColor3 = C.GoldPale,
		ZIndex = 3,
	})
	corner(tick, 2)
end

local chestButton = new("TextButton", {
	Position = UDim2.fromOffset(772, 6),
	Size = UDim2.fromOffset(176, 44),
	BackgroundColor3 = C.Crimson,
	AutoButtonColor = true,
	BorderSizePixel = 0,
	Text = "",
}, archiveInner)
corner(chestButton, 6)
stroke(chestButton, C.Gold, 2, 0)
gradient(chestButton, Color3.new(1, 1, 1), Color3.new(0.75, 0.75, 0.75))
do
	local chest = frame(chestButton, {
		Position = UDim2.fromOffset(10, 9),
		Size = UDim2.fromOffset(34, 26),
		BackgroundColor3 = rgb(120, 70, 36),
	})
	corner(chest, 4)
	stroke(chest, C.Gold, 1.5, 0)
	frame(chest, { Position = UDim2.fromOffset(0, 9), Size = UDim2.new(1, 0, 0, 3), BackgroundColor3 = C.Gold })
	frame(chest, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 7),
		Size = UDim2.fromOffset(7, 9),
		BackgroundColor3 = C.GoldPale,
	})
end
local chestLabel = label(chestButton, "Claim reward", {
	Position = UDim2.fromOffset(52, 0),
	Size = UDim2.new(1, -58, 1, 0),
	FontFace = SANS_BOLD,
	TextSize = TS.Small,
}, "dark")
chestButton.Activated:Connect(function()
	send(Actions.ClaimArchive)
end)

-- Scrolls on desktop once the roster needs more rows than the panel has room for; on a phone the grid is
-- laid out at full height and the sheet scrolls instead.
local archiveGrid = new("ScrollingFrame", {
	Position = UDim2.fromOffset(14, 60),
	Size = UDim2.new(1, -28, 0, 380),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollingDirection = Enum.ScrollingDirection.Y,
	ScrollBarThickness = 6,
	ScrollBarImageColor3 = C.Brass,
}, archiveInner)
new("UIGridLayout", {
	CellSize = UDim2.fromOffset(ARCHIVE_CELL.X, ARCHIVE_CELL.Y),
	CellPadding = UDim2.fromOffset(ARCHIVE_GAP.X, ARCHIVE_GAP.Y),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, archiveGrid)

local archiveFooter = frame(archiveInner, {
	Position = UDim2.new(0, 14, 1, -82),
	Size = UDim2.new(1, -28, 0, 72),
	BackgroundTransparency = 1,
})

-- Stat training shows team bonuses and the next node available for Won.
local MERIDIAN_BUTTON_WIDTH = 240
local meridianRow = frame(archiveInner, {
	Name = "Meridians",
	Position = UDim2.new(0, 14, 1, -128),
	Size = UDim2.new(1, -28, 0, 36),
	BackgroundTransparency = 1,
})
local meridianLabel = label(meridianRow, "", {
	Size = UDim2.new(1, -MERIDIAN_BUTTON_WIDTH - 10, 1, 0),
	TextSize = TS.Caption,
	TextWrapped = true,
}, "dark")
local meridianButton = button(
	meridianRow,
	"",
	C.JadeButton,
	UDim2.new(0, MERIDIAN_BUTTON_WIDTH, 1, 0),
	UDim2.new(1, -MERIDIAN_BUTTON_WIDTH, 0, 0),
	function()
		send(Actions.OpenMeridian)
	end
)

local function renderMeridians()
	local opened = if snapshot then snapshot.meridians else 0
	local point = opened + 1
	local cost = MeridianConfig.cost(point)
	local nextPoint = MeridianConfig.describeNext(opened)
	meridianLabel.Text = `{MeridianConfig.describe(opened)}{if nextPoint then `. Next: {nextPoint}` else ""}`
	if not cost then
		meridianButton.Text = "Complete · Train fighters"
		return
	end
	local needed = MeridianConfig.stageNeeded(point)
	local cleared = player:GetAttribute(StorylineConfig.STAGE_ATTRIBUTE)
	if needed > 0 and not (typeof(cleared) == "number" and cleared >= needed) then
		meridianButton.Text = `Opens after stage {needed}`
	else
		meridianButton.Text = `Train · {formatNumber(cost)} Won`
	end
end

-- 靈獸 Spirit beast: the beast that is out and its bond, a button that brings out the next beast the
-- Storyline has opened, and a button that raises the bond for Coins.
local BEAST_FEED_WIDTH = 240
local BEAST_SWAP_WIDTH = 110
local beastRow = frame(archiveInner, {
	Name = "SpiritBeast",
	Position = UDim2.new(0, 14, 1, -172),
	Size = UDim2.new(1, -28, 0, 36),
	BackgroundTransparency = 1,
})
local beastLabel = label(beastRow, "", {
	Size = UDim2.new(1, -BEAST_FEED_WIDTH - BEAST_SWAP_WIDTH - 18, 1, 0),
	TextSize = TS.Caption,
	TextWrapped = true,
}, "dark")
local beastSwapButton = button(
	beastRow,
	"Change",
	C.LacquerSoft,
	UDim2.new(0, BEAST_SWAP_WIDTH, 1, 0),
	UDim2.new(1, -BEAST_FEED_WIDTH - BEAST_SWAP_WIDTH - 8, 0, 0),
	function()
		local current = if snapshot then snapshot.beast else 0
		local nextBeast = BeastConfig.nextUnlocked(current, player:GetAttribute(StorylineConfig.STAGE_ATTRIBUTE))
		if nextBeast ~= 0 and nextBeast ~= current then
			send(Actions.SetBeast, nextBeast)
		end
	end
)
local beastFeedButton = button(
	beastRow,
	"",
	C.JadeButton,
	UDim2.new(0, BEAST_FEED_WIDTH, 1, 0),
	UDim2.new(1, -BEAST_FEED_WIDTH, 0, 0),
	function()
		send(Actions.FeedBeast)
	end
)

local function renderBeast()
	local index = if snapshot then snapshot.beast else 0
	local level = if snapshot then snapshot.beastLevel else 0
	local cleared = player:GetAttribute(StorylineConfig.STAGE_ATTRIBUTE)
	local beast = BeastConfig.get(index)
	local first = BeastConfig.Beasts[1]
	local nextBeast = BeastConfig.nextUnlocked(index, cleared)
	beastLabel.Text = if beast
		then BeastConfig.describe(index, level)
		else `No spirit beast. Bond {level} / {BeastConfig.MAX_LEVEL}.`
	beastSwapButton.Text = if nextBeast == 0
		then `Clear Stage {first.stage}`
		elseif beast and nextBeast ~= index then "Change"
		elseif beast then "Clear stages"
		else "Bring out"
	local cost = BeastConfig.cost(level + 1)
	if not cost then
		beastFeedButton.Text = "Bond complete · Train fighters"
		return
	end
	local needed = BeastConfig.stageNeeded(level + 1)
	if not beast then
		beastFeedButton.Text = "Bring out a beast first"
	elseif needed > 0 and not (typeof(cleared) == "number" and cleared >= needed) then
		beastFeedButton.Text = `Opens after stage {needed}`
	else
		beastFeedButton.Text = `Feed · {formatNumber(cost)} Won`
	end
end

-- Two compact chips per row, then room for the wrapped collection and chest summary.
function Narrow.archiveRewardBounds(): (number, number)
	return 12 + math.ceil((#BondConfig.SeriesBonds + 1) / 2) * 43, 96
end

function Narrow.renderArchiveFooter(
	owned: number,
	roster: { Hero },
	nextMilestone: typeof(HeroRoster.ArchiveMilestones[1])?
)
	for index = 1, #BondConfig.SeriesBonds + 1 do
		local bond = BondConfig.SeriesBonds[index]
		local series = if bond then bond.key else SeriesUI.legacy
		local have, count = 0, 0
		for _, hero in roster do
			if SeriesUI.matches(hero, series) then
				count += 1
				if getHeroState(hero.id) then
					have += 1
				end
			end
		end
		local chip = frame(archiveFooter, {
			Position = if Narrow.width > 0
				then UDim2.new(((index - 1) % 2) * 0.5, 0, 0, 6 + ((index - 1) // 2) * 43)
				else UDim2.fromOffset(((index - 1) % 4) * 145, 6 + ((index - 1) // 4) * 43),
			Size = if Narrow.width > 0 then UDim2.new(0.5, -6, 0, 38) else UDim2.fromOffset(138, 36),
			BackgroundColor3 = C.RosterDark,
		})
		corner(chip, 4)
		stroke(chip, if bond then bond.color else C.RosterBorder, 1.5, 0)
		label(chip, `{SeriesUI.labels[series] or series}  {have}/{count}`, {
			Position = UDim2.fromOffset(6, 0),
			Size = UDim2.new(1, -12, 1, 0),
			FontFace = NUMBERS,
			TextSize = TS.Caption,
			TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd,
		}, "dark")
	end
	-- 英雄譜 Collection bonus, then the next chest.
	local reward = CollectionConfig.describe(owned)
		.. (
			if nextMilestone
				then ` Next chest at {nextMilestone.owned}: {formatNumber(nextMilestone.gold)} Won, {nextMilestone.gems} Gems, {nextMilestone.shards} shards`
				else " Every Archive chest claimed."
		)
	local compact = Narrow.width > 0
	local phone = Viewport.isPhone()
	local rewardTop, rewardHeight = Narrow.archiveRewardBounds()
	label(archiveFooter, reward, {
		Name = "ArchiveRewardSummary",
		Position = if compact
			then UDim2.fromOffset(0, rewardTop)
			elseif phone then UDim2.fromOffset(0, 96)
			else UDim2.fromOffset(594, 4),
		Size = if compact
			then UDim2.new(1, 0, 0, rewardHeight)
			elseif phone then UDim2.new(1, 0, 0, 46)
			else UDim2.new(1, -594, 1, -8),
		TextWrapped = true,
		TextSize = TS.Caption,
	}, "dark")
end

local function renderArchive()
	clear(archiveGrid)
	clear(archiveFooter)
	archiveResultCount = 0
	renderMeridians()
	renderBeast()
	local owned = ownedCount()
	local roster = AwakenUI.roster()
	local total = #roster
	archiveCounter.Text = `{owned} / {total}`
	archiveFill.Size = UDim2.fromScale(math.clamp(owned / math.max(total, 1), 0, 1), 1)

	local nextMilestone: typeof(HeroRoster.ArchiveMilestones[1])? = nil
	local claimable = false
	for index, milestone in HeroRoster.ArchiveMilestones do
		local claimed = snapshot ~= nil and snapshot.archiveClaimed[index] == true
		if not claimed then
			if owned >= milestone.owned then
				claimable = true
			end
			if not nextMilestone then
				nextMilestone = milestone
			end
		end
	end
	chestLabel.Text = if claimable
		then "Claim reward"
		elseif nextMilestone then `Next at {nextMilestone.owned}`
		else "All claimed"
	chestButton.BackgroundColor3 = if claimable then C.Crimson else C.LacquerSoft

	for order, hero in roster do
		local state = getHeroState(hero.id)
		local shown = AwakenUI.displayHero(hero)
		local visible = archiveSearch == "" or (state ~= nil and matchesSearch(shown, archiveSearch))
		if visible then
			archiveResultCount += 1
			local cell = new("TextButton", {
				Text = "",
				AutoButtonColor = false,
				BackgroundColor3 = if state then C.Parchment else C.LacquerSoft,
				BorderSizePixel = 0,
				LayoutOrder = order,
			}, archiveGrid)
			corner(cell, 10)
			stroke(cell, if state then C.Gold else C.Gold:Lerp(C.Lacquer, 0.6), 1.5, 0)
			local stage = frame(cell, {
				Position = UDim2.fromOffset(4, 4),
				Size = UDim2.new(1, -8, 0, 124),
				BackgroundColor3 = if state then C.RosterDark else C.PortraitLocked,
				ClipsDescendants = true,
			})
			corner(stage, 10)
			if state then
				local portrait = RosterPortraits.create(shown.id, C.RosterDark, 2)
				portrait.Size = UDim2.fromScale(1, 1)
				portrait.Parent = stage
			else
				local figure = buildFigure(shown, { silhouette = true })
				figure.AnchorPoint = Vector2.new(0.5, 1)
				figure.Position = UDim2.new(0.5, 0, 1, 6)
				figure.Size = UDim2.fromOffset(116, 116)
				figure.ZIndex = 2
				figure.Parent = stage
			end
			label(cell, if state then shown.name else "???", {
				Position = UDim2.fromOffset(4, 130),
				Size = UDim2.new(1, -8, 0, 20),
				TextXAlignment = Enum.TextXAlignment.Center,
				FontFace = SERIF_BOLD,
				TextSize = 15,
				TextTruncate = Enum.TextTruncate.AtEnd,
				TextWrapped = false,
			}, if state then "paper" else "dark", if state then "base" else "soft")
			label(
				cell,
				if state then (SeriesUI.labels[shown.series or ""] or shown.series or SeriesUI.legacy) else "Locked",
				{
					Position = UDim2.fromOffset(4, 154),
					Size = UDim2.new(1, -8, 0, 22),
					TextXAlignment = Enum.TextXAlignment.Center,
					TextSize = TS.Caption,
					TextWrapped = false,
					TextTruncate = Enum.TextTruncate.AtEnd,
				},
				if state then "paper" else "dark",
				"soft"
			)
			cell.Activated:Connect(function()
				GoalUI.openDetail(hero.id)
			end)
		end
	end

	Narrow.renderArchiveFooter(owned, roster, nextMilestone)
end

archiveSearchBox:GetPropertyChangedSignal("Text"):Connect(function()
	archiveSearch = archiveSearchBox.Text
	if isOpen and view == "archive" then
		renderArchive()
		if Viewport.isPhone() then
			resizePanel()
		end
	end
end)

-- Rendering and open/close -----------------------------------------------------------------------

local TITLES = { lineup = "Heroines", detail = "Hero Detail", archive = "Archive" }

-- Phone layout: the panel becomes a 648px column inside the sheet, which is the only thing that scrolls.
-- Lineup: the formation board on top, the whole roster (two columns of cards, as tall as it needs) below it.
-- Detail: the hero stage over the info page. Archive: one narrow page, five portraits to a row.
-- Every static button is given its phone size here; the rebuilt ones use touch() where they are made.
local function archiveGridHeight(): number
	local columns = if Narrow.width > 0
		then math.max(1, math.floor((Narrow.width - 60 + ARCHIVE_GAP.X) / (ARCHIVE_CELL.X + ARCHIVE_GAP.X)))
		else ARCHIVE_COLUMNS
	local rows = math.ceil(archiveResultCount / columns)
	return math.max(0, rows * (ARCHIVE_CELL.Y + ARCHIVE_GAP.Y) - ARCHIVE_GAP.Y)
end

-- Keep the wide layout as the baseline. Narrow uses the same controls and
-- reflows every view into the PhoneSheet's outer scroll area.
function Narrow.layout(width: number): Vector2
	local inner = width - 16
	local row = Viewport.TOUCH_MIN
	local height = 0
	Narrow.set(walletLabel, { Visible = false })
	Narrow.set(backButton, { Size = UDim2.fromOffset(96, row), Position = UDim2.fromOffset(12, 4) })
	Narrow.set(titleLabel, { Position = UDim2.fromOffset(110, 0), Size = UDim2.new(1, -164, 1, 0), TextSize = 24 })
	Narrow.set(toast, { Size = UDim2.new(1, -16, 0, 62), TextWrapped = true })
	if Narrow.bonds then
		local rowsHeight = 0
		for _, item in bondsList:GetChildren() do
			if item:IsA("GuiObject") then
				rowsHeight += item.Size.Y.Offset + 6
			end
		end
		height = rowsHeight + 86
		Narrow.set(bondsModal, {
			AnchorPoint = Vector2.zero,
			Position = UDim2.fromOffset(8, body.Position.Y.Offset),
			Size = UDim2.fromOffset(inner, height - 8),
		})
		Narrow.set(Narrow.bondsHeading, {
			Size = UDim2.new(1, -56, 1, 0),
			TextWrapped = true,
		})
		Narrow.set(bondsClose, {
			Size = UDim2.fromOffset(row, row),
			Position = UDim2.new(1, -row - 2, 0, 1),
		})
		Narrow.set(bondsList, { Active = false, ScrollingEnabled = false, ScrollBarThickness = 0 })
	elseif view == "detail" then
		local stage = detailView:FindFirstChild("Stage") :: GuiObject?
		local info = detailView:FindFirstChild("Info") :: GuiObject?
		if stage and info then
			stage.Position = UDim2.fromOffset(8, Narrow.sectionGap)
			local infoTop = Narrow.sectionGap * 2 + stage.Size.Y.Offset
			info.Position = UDim2.fromOffset(8, infoTop)
			height = infoTop + Narrow.detailHeight + Narrow.sectionGap
		end
	elseif view == "archive" then
		local gridTop = 172
		local gridHeight = archiveGridHeight()
		local beastTop = gridTop + gridHeight + 10
		local meridianTop = beastTop + 154
		local footerTop = meridianTop + 102
		local rewardTop, rewardHeight = Narrow.archiveRewardBounds()
		local footerHeight = rewardTop + rewardHeight + 8
		local pageHeight = footerTop + footerHeight + 16
		height = Narrow.sectionGap * 2 + pageHeight
		Narrow.set(
			archiveFrame,
			{ Position = UDim2.fromOffset(8, Narrow.sectionGap), Size = UDim2.fromOffset(inner, pageHeight) }
		)
		Narrow.set(Narrow.archiveTitle, { Size = UDim2.new(1, -92, 0, 32) })
		Narrow.set(archiveCounter, { Position = UDim2.new(1, -84, 0, 12) })
		Narrow.set(archiveSearchBox, { Position = UDim2.fromOffset(14, 47), Size = UDim2.new(1, -28, 0, row) })
		Narrow.set(archiveTrack, { Position = UDim2.fromOffset(14, 102), Size = UDim2.new(1, -28, 0, 14) })
		Narrow.set(chestButton, { Position = UDim2.fromOffset(14, 124), Size = UDim2.new(1, -28, 0, row) })
		Narrow.set(archiveGrid, {
			Position = UDim2.fromOffset(14, gridTop),
			Size = UDim2.new(1, -28, 0, gridHeight),
			Active = false,
			ScrollingEnabled = false,
			ScrollBarThickness = 0,
		})
		Narrow.set(beastRow, { Position = UDim2.fromOffset(14, beastTop), Size = UDim2.new(1, -28, 0, 146) })
		Narrow.set(beastLabel, { Size = UDim2.new(1, 0, 0, 52) })
		Narrow.set(beastSwapButton, { Position = UDim2.fromOffset(0, 54), Size = UDim2.new(1, 0, 0, row) })
		Narrow.set(beastFeedButton, { Position = UDim2.fromOffset(0, 102), Size = UDim2.new(1, 0, 0, row) })
		Narrow.set(meridianRow, { Position = UDim2.fromOffset(14, meridianTop), Size = UDim2.new(1, -28, 0, 98) })
		Narrow.set(meridianLabel, { Size = UDim2.new(1, 0, 0, 52) })
		Narrow.set(meridianButton, { Position = UDim2.fromOffset(0, 54), Size = UDim2.new(1, 0, 0, row) })
		Narrow.set(
			archiveFooter,
			{ Position = UDim2.fromOffset(14, footerTop), Size = UDim2.new(1, -28, 0, footerHeight) }
		)
	else
		local extraBondHeight = math.max(0, Narrow.activeBondCount - 2) * (row + 6)
		local boardHeight = 602 + extraBondHeight
		local boardTop = Narrow.sectionGap + Narrow.phoneTabLift
		local rosterTop = boardTop + boardHeight + Narrow.sectionGap
		local filterColumns = math.max(1, math.floor((inner - 14) / 92))
		local filtersHeight = math.ceil((#BondConfig.SeriesBonds + 2) / filterColumns) * (row + 6) - 6
		local previewTop = 118 + filtersHeight
		local flowTop = previewTop + PreviewUI.space
		local flowHeight = rosterFlowHeight()
		local rosterHeight = flowTop + flowHeight + 10
		height = rosterTop + rosterHeight + Narrow.sectionGap
		Narrow.set(leftPanel, { Position = UDim2.fromOffset(8, boardTop), Size = UDim2.fromOffset(inner, boardHeight) })
		Narrow.set(teamTabs, { Position = UDim2.fromOffset(0, -Narrow.phoneTabLift), Size = UDim2.new(1, 0, 0, row) })
		Narrow.set(map, { Size = UDim2.new(1, 0, 0, MAP_SIZE.Y) })
		for _, holder in slotHolders do
			Narrow.set(holder, { Size = UDim2.fromOffset(math.min(112, math.floor(inner * 0.30)), 124) })
		end
		Narrow.set(cpRow, { Size = UDim2.new(1, 0, 0, 52 + row) })
		Narrow.set(cpBox, { Size = UDim2.new(1, 0, 0, 46) })
		for index, control in Narrow.controls do
			Narrow.set(control, {
				Position = UDim2.new((index - 1) / 3, 0, 0, 52),
				Size = UDim2.new(1 / 3, -4, 0, row),
			})
		end
		Narrow.set(bondsBox, {
			Position = UDim2.fromOffset(0, 444),
			Size = UDim2.new(1, 0, 0, 152 + extraBondHeight),
		})
		Narrow.set(Narrow.bondTitle, { Size = UDim2.new(1, -118, 0, row) })
		Narrow.set(Narrow.bondRule, { Position = UDim2.fromOffset(10, 48) })
		Narrow.set(bondPills, {
			Position = UDim2.fromOffset(10, 54),
			Size = UDim2.new(1, -20, 0, 94 + extraBondHeight),
		})
		Narrow.set(Narrow.bondGrid, { CellSize = UDim2.new(1, 0, 0, row), FillDirectionMaxCells = 1 })
		Narrow.set(
			rightPanel,
			{ Position = UDim2.fromOffset(8, rosterTop), Size = UDim2.fromOffset(inner, rosterHeight) }
		)
		Narrow.set(searchStrip, { Position = UDim2.fromOffset(10, 8), Size = UDim2.new(1, -120, 0, row) })
		Narrow.set(ownedPill, { Position = UDim2.new(1, -106, 0, 8), Size = UDim2.fromOffset(96, row) })
		Narrow.set(archiveButton, { Position = UDim2.fromOffset(10, 58), Size = UDim2.new(0.5, -13, 0, row) })
		Narrow.set(recruitButton, { Position = UDim2.new(0.5, 3, 0, 58), Size = UDim2.new(0.5, -13, 0, row) })
		Narrow.set(seriesGrid, { CellSize = UDim2.fromOffset(86, row), FillDirectionMaxCells = filterColumns })
		Narrow.set(seriesFilters, { Position = UDim2.fromOffset(10, 110), Size = UDim2.new(1, -20, 0, filtersHeight) })
		Narrow.set(Narrow.rosterGrid, {
			CellSize = UDim2.fromOffset(math.min(CARD_SIZE.X, math.floor((inner - 16 - CARD_GAP.X) / 2)), CARD_SIZE.Y),
		})
		Narrow.set(PreviewUI.lineupStrip, {
			Parent = rightPanel,
			Position = UDim2.fromOffset(8, previewTop),
			Size = UDim2.new(1, -16, 0, PreviewUI.height),
		})
		Narrow.set(rosterFlow, { Position = UDim2.fromOffset(8, flowTop), Size = UDim2.new(1, -16, 0, flowHeight) })
	end
	local size = Vector2.new(width, body.Position.Y.Offset + height)
	panel.Size = UDim2.fromOffset(size.X, size.Y)
	return size
end

local function layoutPanel(): Vector2
	if Narrow.width > 0 then
		return Narrow.layout(Narrow.width)
	end
	local stacked = Viewport.isPhone()
	local size = PANEL_SIZE + Vector2.new(0, GoalUI.extraHeight())
	local second = Narrow.sectionGap * 2 + Narrow.sectionHeight

	-- Header and bonds popup.
	walletLabel.Visible = not stacked
	backButton.Size = UDim2.fromOffset(96, if stacked then Viewport.TOUCH_MIN else 34)
	backButton.Position = UDim2.fromOffset(12, if stacked then 4 else 9)
	bondsClose.Size = if stacked
		then UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN)
		else UDim2.fromOffset(32, 32)
	bondsClose.Position = if stacked then UDim2.new(1, -Viewport.TOUCH_MIN - 2, 0, 1) else UDim2.new(1, -40, 0, 7)

	-- Lineup: taller team tabs and touch-height tools and series filters on a phone.
	local lift = if stacked then Narrow.phoneTabLift else 0
	local rowHeight = if stacked then Viewport.TOUCH_MIN else 34
	local rowTop = if stacked then 8 else 10
	teamTabs.Size = UDim2.new(1, 0, 0, 34 + lift)
	teamTabs.Position = UDim2.fromOffset(0, -lift)
	leftPanel.Position = if stacked
		then UDim2.fromOffset((PHONE_WIDTH - 476) / 2, Narrow.sectionGap + lift)
		else UDim2.fromOffset(14, Narrow.sectionGap)
	local rosterTop = second + lift + PreviewUI.space
	local rosterHeight = PHONE_ROSTER_TOP + rosterFlowHeight() + 10
	rightPanel.Position = if stacked
		then UDim2.fromOffset((PHONE_WIDTH - 484) / 2, rosterTop)
		else UDim2.fromOffset(502, Narrow.sectionGap)
	rightPanel.Size = UDim2.fromOffset(484, if stacked then rosterHeight else Narrow.sectionHeight)
	rosterFlow.Size = UDim2.new(1, -16, 0, rosterFlowHeight())
	searchStrip.Size = UDim2.fromOffset(144, rowHeight)
	searchStrip.Position = UDim2.fromOffset(10, rowTop)
	ownedPill.Size = UDim2.fromOffset(98, rowHeight)
	ownedPill.Position = UDim2.fromOffset(160, rowTop)
	archiveButton.Size = UDim2.fromOffset(88, rowHeight)
	archiveButton.Position = UDim2.fromOffset(264, rowTop)
	recruitButton.Size = UDim2.fromOffset(116, rowHeight)
	recruitButton.Position = UDim2.fromOffset(358, rowTop)
	local filterHeight = if stacked then Viewport.TOUCH_MIN else 36
	seriesGrid.CellSize = UDim2.fromOffset(86, filterHeight)
	seriesFilters.Size = UDim2.new(1, -20, 0, filterHeight * 2 + 6)
	seriesFilters.Position = UDim2.fromOffset(10, if stacked then 60 else 52)

	-- Detail.
	local stage = detailView:FindFirstChild("Stage")
	if stage and stage:IsA("GuiObject") then
		stage.Position = if stacked
			then UDim2.fromOffset((PHONE_WIDTH - 330) / 2, Narrow.sectionGap)
			else UDim2.fromOffset(14, Narrow.sectionGap)
	end
	local info = detailView:FindFirstChild("Info")
	if info and info:IsA("GuiObject") then
		info.Position = if stacked
			then UDim2.fromOffset((PHONE_WIDTH - 630) / 2, second)
			else UDim2.fromOffset(356, Narrow.sectionGap)
	end

	-- Archive: on a phone the progress track and chest drop to a second row and the footer stacks.
	local archiveWidth = if stacked then PHONE_WIDTH - 28 else 972
	local gridTop = if stacked then 116 else 60
	-- The Meridians row sits between the grid and the footer.
	local meridianHeight = if stacked then Viewport.TOUCH_MIN else 36
	-- The Spirit Beast row sits above it, at the same height.
	local rowsHeight = 2 * (meridianHeight + 8)
	local gridHeight = if stacked then archiveGridHeight() else 356 - rowsHeight
	local footerHeight = if stacked then 148 else 96
	local archiveHeight = if stacked then gridTop + gridHeight + rowsHeight + footerHeight + 36 else 544
	meridianRow.Position = UDim2.new(0, 14, 1, -footerHeight - 10 - meridianHeight - 4)
	meridianRow.Size = UDim2.new(1, -28, 0, meridianHeight)
	beastRow.Position = UDim2.new(0, 14, 1, -footerHeight - 10 - 2 * meridianHeight - 12)
	beastRow.Size = UDim2.new(1, -28, 0, meridianHeight)
	archiveFrame.Size = UDim2.fromOffset(archiveWidth, archiveHeight)
	archiveTrack.Position = if stacked then UDim2.fromOffset(14, 77) else UDim2.fromOffset(486, 20)
	archiveTrack.Size = UDim2.fromOffset(if stacked then 380 else 270, 14)
	chestButton.Position = if stacked then UDim2.fromOffset(410, 62) else UDim2.fromOffset(772, 6)
	archiveGrid.Position = UDim2.fromOffset(14, gridTop)
	archiveGrid.Size = UDim2.new(1, -28, 0, gridHeight)
	-- On a phone the grid is at full height and the sheet scrolls: the grid must not catch the drag.
	archiveGrid.ScrollingEnabled = not stacked
	archiveGrid.ScrollBarThickness = if stacked then 0 else 6
	archiveFooter.Position = UDim2.new(0, 14, 1, -footerHeight - 10)
	archiveFooter.Size = UDim2.new(1, -28, 0, footerHeight)

	if stacked then
		local height: number
		if view == "archive" then
			height = Narrow.sectionGap * 2 + archiveHeight
		elseif view == "detail" then
			-- The extra gaps leave room for the taller tabs and Unlock / Recruit box at the foot of the info page.
			height = Narrow.sectionGap * 6 + Narrow.sectionHeight * 2 + PreviewUI.space
		else
			height = rosterTop + rosterHeight + Narrow.sectionGap
		end
		size = Vector2.new(PHONE_WIDTH, HEADER_HEIGHT + height + GoalUI.extraHeight())
	end
	panel.Size = UDim2.fromOffset(size.X, size.Y)
	return size
end

local sheet = PhoneSheet.attach({
	panel = panel,
	designSize = PANEL_SIZE,
	title = TITLES.lineup,
	style = "webtoon",
	scale = panelScale,
	hide = closeButton,
	measure = function(): Vector2
		return layoutPanel()
	end,
	onClose = function()
		PanelRouter.close(PANEL_NAME)
	end,
})

resizePanel = function()
	layoutPanel()
	sheet.refresh()
end

local renderedView = view
render = function()
	if not isOpen then
		return
	end
	local width = Narrow.room() or 0
	if width == 0 and Narrow.width > 0 then
		Narrow.restore()
		if Narrow.bonds then
			Narrow.bonds = false
			bondsOverlay.Visible = false
		end
	elseif width > 0 and Narrow.width == 0 and bondsOverlay.Visible then
		bondsOverlay.Visible = false
	end
	Narrow.width = width
	GoalUI.refreshStrip()
	titleLabel.Text = TITLES[view] or TITLES.lineup
	backButton.Visible = view ~= "lineup"
	lineupView.Visible = view == "lineup" and not Narrow.bonds
	detailView.Visible = view == "detail" and not Narrow.bonds
	archiveView.Visible = view == "archive" and not Narrow.bonds
	walletLabel.Text = walletText()
	if Narrow.bonds then
		renderBondsPopup()
		resizePanel()
		return
	elseif view == "detail" then
		renderDetail()
	elseif view == "archive" then
		renderArchive()
	else
		renderLineup()
	end
	if bondsOverlay.Visible then
		renderBondsPopup()
	end
	-- The view (and so the panel's phone size) may have changed, and renderDetail rebuilt its pieces.
	resizePanel()
	if not Viewport.isPhone() then
		panelScale.Scale = GoalUI.fitScale()
	end
	if view ~= renderedView then
		renderedView = view
		if sheet.hosted() then
			local window = panel:FindFirstAncestorWhichIsA("ScrollingFrame")
			if window then
				window.CanvasPosition = Vector2.zero
			end
		end
	end
end

GoalTracker.onChanged(function()
	render()
end)

function RecruitFocus.apply(): boolean
	local heroId = RecruitFocus.pending
	if not isOpen or not heroId or not getHeroState(heroId) then
		return false
	end
	GoalUI.openDetail(heroId)
	return true
end

function RecruitFocus.read(): boolean
	local attribute = RecruitFocus.attribute
	local heroId = playerGui:GetAttribute(attribute)
	if type(heroId) ~= "string" then
		return false
	end
	playerGui:SetAttribute(attribute, nil)
	if not HeroRoster.getHero(heroId) then
		return false
	end
	RecruitFocus.pending = heroId
	return RecruitFocus.apply()
end

setOpen = function(open: boolean)
	if open == isOpen then
		return
	end
	isOpen = open
	if open then
		panelScale.Scale = GoalUI.fitScale()
		view = "lineup"
		selectedHeroId = nil
		send(Actions.Sync)
		if not RecruitFocus.read() then
			render()
		end
	else
		Milestone.teardown()
		PreviewUI.clear()
		PreviewUI.pending = { serial = PreviewUI.pending.serial, entries = {} }
		PreviewUI.switchingTo = nil
		RecruitFocus.pending = nil
		bondsOverlay.Visible = false
		Narrow.bonds = false
	end
end

playerGui:GetAttributeChangedSignal(RecruitFocus.attribute):Connect(function()
	if isOpen then
		RecruitFocus.read()
	end
end)

player:GetAttributeChangedSignal(AwakenUI.campaign.CLEARED_THROUGH_ATTRIBUTE):Connect(function()
	if isOpen and view == "detail" and detailTab == "Star Up" then
		render()
	end
end)

do
	local camera = Workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			panelScale.Scale = GoalUI.fitScale()
		end)
	end
end

Viewport.onChanged(function()
	if isOpen and (Narrow.room() or 0) ~= Narrow.width then
		render()
	end
end)

for _, attribute in { HeroLineupRemotes.Attributes.BattlePower, HeroLineupRemotes.Attributes.CP } do
	player:GetAttributeChangedSignal(attribute):Connect(function()
		if isOpen and view == "lineup" then
			cpValue.Text = `CP {formatNumber(teamPower())}`
		end
	end)
end

-- A Storyline win can open the next acupoint or bond level while the Archive is open: the buttons must show
-- the price before a tap spends it.
player:GetAttributeChangedSignal(StorylineConfig.STAGE_ATTRIBUTE):Connect(function()
	if isOpen then
		renderMeridians()
		renderBeast()
	end
end)

task.spawn(function()
	local folder = ReplicatedStorage:WaitForChild(StoryEconomyNet.FOLDER_NAME, 30)
	if not folder then
		return
	end
	local economySync = folder:WaitForChild(StoryEconomyNet.StoryEconomySync, 10) :: RemoteEvent?
	if not economySync then
		return
	end
	economySync.OnClientEvent:Connect(function(economy: StoryEconomyNet.Snapshot)
		local coinsChanged = storyCoins ~= economy.coins
		storyCoins = economy.coins
		storyGems = economy.gems
		if isOpen then
			walletLabel.Text = walletText()
			local stripHeight = GoalUI.stripHeight()
			GoalUI.refreshStrip()
			if GoalUI.stripHeight() ~= stripHeight then
				resizePanel()
			end
			if coinsChanged and view == "detail" and refreshTrainingAccent then
				refreshTrainingAccent()
			elseif coinsChanged and view == "lineup" then
				local visibleGrid = if grid.Visible then grid else rosterFlow
				local won = totalGold()
				for _, card in visibleGrid:GetChildren() do
					local portrait = card:FindFirstChild("Portrait")
					local badge = if portrait then portrait:FindFirstChild("TrainReady") else nil
					if badge and badge:IsA("TextLabel") then
						badge.Visible = RewardFollowUp.canTrain(getHeroState(card.Name), won)
					end
				end
			end
		end
	end)
	task.wait(2)
	economySync:FireServer()
end)

do
	local popPanel = WebtoonPanel.bindPop(panel, panelScale, GoalUI.fitScale)
	PanelRouter.register(PANEL_NAME, {
		roots = { backdrop, panel },
		close = { closeButton, backdrop },
		closeDelay = WebtoonPanel.PopCloseTime,
		onOpen = function()
			setOpen(true)
			popPanel(true)
		end,
		onClose = function()
			setOpen(false)
			PanelRouter.hide(backdrop)
			popPanel(false, function()
				PanelRouter.hide(panel)
			end)
		end,
	})
end

task.spawn(function()
	local syncRemote = HeroLineupRemotes.getRemote(HeroLineupRemotes.SYNC)
	syncRemote.OnClientEvent:Connect(function(nextSnapshot: Snapshot?, notice: Notice?)
		local previous = snapshot
		snapshot = nextSnapshot
		if previous and nextSnapshot and nextSnapshot.awakened then
			for heroId, awakened in nextSnapshot.awakened do
				if awakened == true and (not previous.awakened or previous.awakened[heroId] ~= true) then
					AudioConfig.cue("hero_awakening")
					break
				end
			end
		end
		if selectedHeroId and view == "detail" and not HeroRoster.getHero(selectedHeroId) then
			Milestone.teardown()
			view = "lineup"
		end
		local reconciliation = LineupPreview.reconcile(PreviewUI.pending, nextSnapshot, notice ~= nil and not notice.ok)
		local finished = #reconciliation.stillPending.entries < #PreviewUI.pending.entries
		PreviewUI.pending = reconciliation.stillPending
		if not nextSnapshot or nextSnapshot.activeTeam == PreviewUI.switchingTo then
			PreviewUI.switchingTo = nil
		end
		if
			finished
			or not LineupPreview.hasActiveTeam(nextSnapshot)
			or (previous and nextSnapshot and previous.activeTeam ~= nextSnapshot.activeTeam)
		then
			PreviewUI.clear()
		end
		local focusApplied = RecruitFocus.apply()
		local shownBanner: AwakeningFeedback.Banner? = nil
		if isOpen and (not notice or notice.ok) then
			local awakenedHeroId = AwakeningFeedback.detectNewAwakening(
				previous and previous.awakened,
				nextSnapshot and nextSnapshot.awakened,
				previous ~= nil,
				selectedHeroId
			)
			local banner = if awakenedHeroId then AwakeningFeedback.buildBanner(awakenedHeroId) else nil
			if banner then
				hideNotice()
				Milestone.show(banner)
				shownBanner = banner
			end
		end
		if not focusApplied then
			render()
		end
		if notice and isOpen then
			-- The banner replaces the standard toast for the same confirmed milestone.
			if not (shownBanner and notice.ok and notice.text:find(` awakened into {shownBanner.name} (`, 1, true)) then
				showNotice(notice)
			end
		end
	end)
	actionRemote = HeroLineupRemotes.getRemote(HeroLineupRemotes.ACTION)
	send(Actions.Sync)
end)
