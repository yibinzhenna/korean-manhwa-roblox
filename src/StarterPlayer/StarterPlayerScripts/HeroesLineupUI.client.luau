--!strict

-- Heroes / Lineup / Hero Detail / Archive: parchment-and-lacquer panels for the Murim hero roster.
-- Display only: every change is a HeroAction request; the server's HeroSync snapshot is the truth.
-- Opens when LocalPlayer.ActivePanel == "Heroes" (the Heroes medallion in MurimArenaUI's bottom nav).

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
local BondConfig = require(ReplicatedStorage.BondConfig)
local CollectionConfig = require(ReplicatedStorage.Shared.CollectionConfig)
local BeastConfig = require(ReplicatedStorage.Shared.BeastConfig)
local FormationConfig = require(ReplicatedStorage.Shared.FormationConfig)
local MeridianConfig = require(ReplicatedStorage.Shared.MeridianConfig)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local HeroLineupRemotes = require(ReplicatedStorage.HeroLineupRemotes)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local HeroSpriteAssets = require(ReplicatedStorage.HeroSpriteAssets)
local HeroUpgradeConfig = require(ReplicatedStorage.HeroUpgradeConfig)
local StoryEconomyNet = require(ReplicatedStorage.Shared.StoryEconomyNet)

script.Parent:WaitForChild("GearPanel") -- sibling modules may be cloned after this script starts
local GearPanel = require(script.Parent.GearPanel)

type Hero = HeroRoster.Hero
type Snapshot = HeroLineupRemotes.Snapshot
type Notice = HeroLineupRemotes.Notice
type TextSurface = "parchment" | "dark" -- mirrors UITheme.textOn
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
	Parchment = UITheme.Colors.Parchment,
	Paper = MurimFrame.PAPER_TOP,
	Tan = UITheme.Colors.ParchmentDeep,
	TanDeep = UITheme.Colors.ParchmentShade,
	ParchmentDim = UITheme.Colors.ParchmentDim,
	Lacquer = UITheme.Colors.Lacquer,
	LacquerSoft = UITheme.Colors.LacquerLight,
	Maroon = UITheme.Colors.LacquerLight,
	Rosewood = MurimFrame.ROSEWOOD,
	Brass = MurimFrame.BRASS,
	BrassDark = MurimFrame.BRASS_DARK,
	Gold = UITheme.Colors.Gold,
	GoldPale = UITheme.Colors.GoldPale,
	Crimson = UITheme.Colors.CinnabarBright,
	Cinnabar = UITheme.Colors.Cinnabar,
	JadeButton = UITheme.Colors.JadeDark,
	JadeDeep = UITheme.Colors.JadeDark,
	Indigo = rgb(30, 32, 62),
	IndigoDeep = rgb(14, 14, 32),
	Silhouette = rgb(30, 22, 20),
	White = UITheme.Colors.Text,
	InkLine = UITheme.Colors.HanziInk,
	-- Temple courtyard flagstones, the ArenaScenery stone palette.
	StoneLight = rgb(176, 170, 158),
	Stone = rgb(150, 144, 134),
	Pillar = rgb(150, 34, 28),
	ATK = rgb(178, 52, 40),
	HP = rgb(52, 138, 96),
	DEF = rgb(58, 104, 160),
	SPD = rgb(204, 144, 40),
}
local SERIF = UITheme.Faces.Serif
local SERIF_BOLD = UITheme.Faces.Title
local SANS = UITheme.Faces.Body
local SANS_BOLD = UITheme.Faces.Button
local NUMBERS = UITheme.Faces.Numbers
local TS = UITheme.TextSize
local GOLD_HEX = "#E8C36A"

-- Sect banner colours for this hall: plum-red Mount Hua, indigo Wudang, jade Tang, deep crimson Blood.
local SECT_COLORS: { [string]: Color3 } = {
	MountHua = rgb(140, 44, 70),
	Wudang = rgb(44, 52, 112),
	Tang = rgb(38, 106, 80),
	Blood = rgb(112, 20, 26),
}

-- Card frame trim per rarity: outer edge, inner line, and an optional soft glow over the portrait.
type Trim = { edge: Color3, inner: Color3, glow: Color3?, brackets: boolean }
local RARITY_TRIM: { [string]: Trim } = {
	Rare = { edge = rgb(96, 150, 120), inner = UITheme.Colors.JadePale, glow = nil, brackets = false },
	Epic = { edge = rgb(122, 78, 168), inner = UITheme.Colors.Gold, glow = nil, brackets = true },
	Legendary = {
		edge = UITheme.Colors.Gold,
		inner = UITheme.Colors.GoldPale,
		glow = rgb(240, 200, 110),
		brackets = true,
	},
	Mythic = {
		edge = UITheme.Colors.CinnabarBright,
		inner = UITheme.Colors.Gold,
		glow = rgb(232, 120, 80),
		brackets = true,
	},
}

local PANEL_SIZE = Vector2.new(1000, 620)
local HEADER_HEIGHT = 52
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local BOB = TweenInfo.new(1.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
local SWAY = TweenInfo.new(2.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)

local snapshot: Snapshot? = nil
local storyCoins: number? = nil
local storyGems: number? = nil
local isOpen = false
local view = "lineup"
local selectedHeroId: string? = nil
local selectedSkill = 0
local detailTab = "Upgrade"
local factionFilter = "All"
local searchText = ""
local archiveSearch = ""
local noticeToken = 0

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

local function stroke(parent: Instance, color: Color3, thickness: number, transparency: number?): UIStroke
	return new("UIStroke", {
		Color = color,
		Thickness = thickness,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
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

-- Every label takes its colour from UITheme.textOn: ink only on parchment, cream/gold + ink outline on
-- anything darker. `props.TextColor3` may still pick a light accent on a dark surface.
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
	MurimFrame.textOn(l, surface or "parchment", tone)
	if props then
		for key, value in props do
			(l :: any)[key] = value
		end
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

-- Bevelled lacquer button with cream (or gold) Oswald text and a brass rim.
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
	MurimFrame.button(b, { textStroke = true })
	MurimFrame.textOn(b, "dark")
	rim(b, C.BrassDark, MurimFrame.STROKE)
	b.Activated:Connect(onClick)
	return b
end

-- Height of a button in this panel: its desktop height, or the 44px touch minimum on a phone.
local function touch(height: number): number
	return if Viewport.isPhone() then math.max(height, Viewport.TOUCH_MIN) else height
end

-- Carved rosewood plaque tab; the active one is crimson lacquer with a bright gold edge and cream text.
local function plaqueTab(parent: Instance, text: string, active: boolean, size: UDim2, onClick: () -> ()): TextButton
	local b = button(parent, text, if active then C.Cinnabar else C.Rosewood, size, UDim2.new(), onClick)
	b.FontFace = SERIF_BOLD
	b.TextSize = TS.Tab
	MurimFrame.textOn(b, "dark", if active then "base" else "accent")
	rim(b, if active then C.Brass else C.BrassDark, if active then 2 else MurimFrame.STROKE)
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

local function sectColor(factionId: string): Color3
	return SECT_COLORS[factionId] or HeroRoster.Factions[factionId].color
end

local function starRow(parent: Instance, stars: number, size: number, props: { [string]: any }?): Frame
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
			TextColor3 = if lit then UITheme.Colors.TextGold else rgb(110, 92, 74),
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

-- Square sect seal stamp: the sect's hanzi in cream on its banner colour, brass rim. At least 30px so the
-- glyph keeps the 26px hanzi minimum.
local function factionSeal(parent: Instance, factionId: string, diameter: number, dim: boolean?): Frame
	local faction = HeroRoster.Factions[factionId]
	local size = math.max(diameter, 30)
	local seal = frame(parent, {
		Name = "SectSeal",
		Size = UDim2.fromOffset(size, size),
		BackgroundColor3 = if dim then C.Silhouette else sectColor(factionId):Lerp(C.Lacquer, 0.25),
	})
	corner(seal, 3)
	stroke(seal, C.Brass, 1.5, if dim then 0.6 else 0.15)
	local glyph = label(seal, faction.hanzi, { TextXAlignment = Enum.TextXAlignment.Center }, "dark")
	UITheme.applyHanzi(glyph, TS.HanziMin)
	glyph.TextTransparency = if dim then 0.5 else 0
	return seal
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

-- A vertical or horizontal brush stroke in sumi ink, faded at both ends.
local function inkRule(parent: Instance, position: UDim2, size: UDim2, vertical: boolean?): Frame
	local rule = MurimFrame.inkDivider(parent, position, size)
	if vertical then
		local fade = rule:FindFirstChildOfClass("UIGradient")
		if fade then
			fade.Rotation = 90
		end
	end
	return rule
end

-- Ink-wash portrait backdrop tinted by sect: pale wash at the top, a sect-coloured foot, two misty peaks.
local function inkWash(parent: Frame, factionId: string, dim: boolean)
	local tint = if dim then C.Silhouette else sectColor(factionId)
	parent.BackgroundColor3 = Color3.new(1, 1, 1)
	gradient(parent, if dim then rgb(70, 60, 54) else C.Paper:Lerp(tint, 0.22), tint:Lerp(C.Lacquer, 0.35))
	for _, peak in { { 0.22, 0.62, 0.78 }, { 0.78, 0.7, 0.84 } } do
		local mountain = frame(parent, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(peak[1], peak[2]),
			Size = UDim2.fromScale(0.7, 0.7),
			SizeConstraint = Enum.SizeConstraint.RelativeXX,
			Rotation = 45,
			BackgroundColor3 = C.InkLine,
			BackgroundTransparency = peak[3],
			ZIndex = parent.ZIndex,
		})
		corner(mountain, 8)
	end
	local mist = frame(parent, {
		Position = UDim2.fromScale(0, 0.55),
		Size = UDim2.new(1, 0, 0, 10),
		BackgroundColor3 = C.Paper,
		BackgroundTransparency = if dim then 0.92 else 0.75,
		ZIndex = parent.ZIndex,
	})
	new("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.5, 0),
			NumberSequenceKeypoint.new(1, 1),
		}),
	}, mist)
end

-- Layered Murim figure ---------------------------------------------------------------------------
-- Every part is a Frame placed in the square figure's scale space (x, y = centre).

type FigureOptions = { silhouette: boolean?, animate: boolean? }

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

	-- Uploaded pixel-art sprite: soft aura, ground shadow and a gentle idle bob.
	local sprite = HeroSpriteAssets.CreateHeroFigure(hero.id, hero.faction, {
		locked = silhouette,
		size = UDim2.fromScale(0.94, 0.94),
		position = UDim2.fromScale(0.5, 0.95),
		zIndex = 2,
	})
	if sprite then
		local spriteAura = if silhouette then nil else circle(root, 0.5, 0.5, 0.78, v.aura, 1, 0.84)
		rect(root, 0.5, 0.94, 0.5, 0.06, C.Silhouette, 1, 1, 0.6)
		sprite.Parent = root
		if opts.animate and not silhouette then
			TweenService:Create(sprite, BOB, { Position = UDim2.fromScale(0.5, 0.935) }):Play()
			if spriteAura then
				TweenService
					:Create(spriteAura, BOB, { BackgroundTransparency = 0.74, Size = UDim2.fromScale(0.82, 0.82) })
					:Play()
			end
		end
		return root
	end

	-- Aura and ground (outside the bobbing body).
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

	if opts.animate and not silhouette then
		TweenService:Create(body, BOB, { Position = UDim2.fromScale(0.5, 0.485) }):Play()
		TweenService:Create(ribbons, SWAY, { Rotation = 3 }):Play()
		TweenService:Create(aura, BOB, { BackgroundTransparency = 0.66, Size = UDim2.fromScale(0.84, 0.84) }):Play()
	end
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
corner(panel, 4)
stroke(panel, C.Lacquer, 3, 0)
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
frame(header, {
	Position = UDim2.new(0, 0, 1, -2),
	Size = UDim2.new(1, 0, 0, 2),
	BackgroundColor3 = C.Gold,
	ZIndex = 6,
})
local titleLabel = label(header, "GENERALS / HEROES", {
	Size = UDim2.new(1, 0, 1, 0),
	TextXAlignment = Enum.TextXAlignment.Center,
	FontFace = SERIF_BOLD,
	TextSize = TS.Title,
	ZIndex = 6,
}, "dark", "accent")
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
	return `Coins {goldNumber(formatNumber(totalGold()))}   ·   Jade Gems {goldNumber(formatNumber(gems))}`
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
	Size = UDim2.fromOffset(520, 36),
	BackgroundColor3 = C.Lacquer,
	BackgroundTransparency = 1,
	TextTransparency = 1,
	FontFace = SANS_BOLD,
	TextSize = TS.Body,
	Text = "",
	ZIndex = 40,
}, panel)
MurimFrame.textOn(toast, "dark")
corner(toast, 6)
local toastStroke = stroke(toast, C.Gold, 1.5, 1)

local function showNotice(notice: Notice)
	noticeToken += 1
	local token = noticeToken
	toast.Text = notice.text
	toast.TextColor3 = if notice.ok then UITheme.textOn("dark") else rgb(255, 190, 170)
	toastStroke.Color = if notice.ok then C.Gold else C.Crimson
	TweenService:Create(toast, FADE, { BackgroundTransparency = 0.08, TextTransparency = 0 }):Play()
	TweenService:Create(toastStroke, FADE, { Transparency = 0.1 }):Play()
	task.delay(2.6, function()
		if token == noticeToken then
			TweenService:Create(toast, FADE, { BackgroundTransparency = 1, TextTransparency = 1 }):Play()
			TweenService:Create(toastStroke, FADE, { Transparency = 1 }):Play()
		end
	end)
end

-- Clears the toast at once: a notice about the team must not sit on top of a hero's detail card.
local function hideNotice()
	noticeToken += 1
	toast.BackgroundTransparency = 1
	toast.TextTransparency = 1
	toastStroke.Transparency = 1
end

local render: () -> ()
-- Re-measures the panel and its phone sheet; on phones the roster's row count sets the panel height.
local resizePanel: () -> ()
local setOpen: (boolean) -> ()

local function setView(name: string)
	view = name
	render()
end

local backButton = button(header, "‹  Back", C.Rosewood, UDim2.fromOffset(96, 34), UDim2.fromOffset(12, 9), function()
	setView("lineup")
end)
backButton.ZIndex = 7
MurimFrame.textOn(backButton, "dark", "accent")

local closeButton = button(header, "X", C.Crimson, UDim2.fromOffset(36, 36), UDim2.new(1, -48, 0, 8), function() end)
MurimFrame.closeSeal(closeButton)
MurimFrame.plaque(header)
closeButton.ZIndex = 7
closeButton.TextSize = TS.Button
InfoTip.attachBeside(closeButton, "Heroes")

local function openDetail(heroId: string)
	hideNotice()
	selectedHeroId = heroId
	selectedSkill = 0
	detailTab = "Upgrade"
	setView("detail")
end

-- View 1: Lineup ---------------------------------------------------------------------------------

local MAP_SIZE = Vector2.new(476, 290)
local RAIL_HEIGHT = 22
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

-- Formation courtyard: flagstones with ink joints under a lacquered eave, framed by vermilion pillars.
local map = frame(leftPanel, {
	Name = "FormationMap",
	Position = UDim2.fromOffset(0, 42),
	Size = UDim2.fromOffset(MAP_SIZE.X, MAP_SIZE.Y),
	BackgroundColor3 = Color3.new(1, 1, 1),
	ClipsDescendants = true,
})
corner(map, 6)
stroke(map, C.Lacquer, 3, 0)
gradient(map, C.StoneLight, C.Stone)
do
	local rowHeight, stoneWidth = 32, 60
	local rows = math.ceil((MAP_SIZE.Y - RAIL_HEIGHT) / rowHeight)
	for row = 0, rows do
		local y = RAIL_HEIGHT + row * rowHeight
		frame(map, {
			Name = "Joint",
			Position = UDim2.fromOffset(0, y),
			Size = UDim2.new(1, 0, 0, 1),
			BackgroundColor3 = C.InkLine,
			BackgroundTransparency = 0.6,
		})
		local offset = if row % 2 == 0 then 0 else stoneWidth / 2
		for col = 0, math.ceil(MAP_SIZE.X / stoneWidth) do
			frame(map, {
				Name = "Joint",
				Position = UDim2.fromOffset(offset + col * stoneWidth, y),
				Size = UDim2.fromOffset(1, rowHeight),
				BackgroundColor3 = C.InkLine,
				BackgroundTransparency = 0.65,
			})
		end
	end

	-- A faint formation circle painted across the courtyard.
	local rings: { { size: Vector2, color: Color3, transparency: number } } = {
		{ size = Vector2.new(330, 190), color = C.InkLine, transparency = 0.72 },
		{ size = Vector2.new(270, 150), color = C.Cinnabar, transparency = 0.78 },
	}
	for _, ring in rings do
		local circle = frame(map, {
			Name = "FormationCircle",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, RAIL_HEIGHT + (MAP_SIZE.Y - RAIL_HEIGHT) / 2),
			Size = UDim2.fromOffset(ring.size.X, ring.size.Y),
			BackgroundTransparency = 1,
		})
		round(circle)
		stroke(circle, ring.color, 2, ring.transparency)
	end

	for _, x in { 0, 1 } do
		local pillar = frame(map, {
			Name = "Pillar",
			AnchorPoint = Vector2.new(x, 0),
			Position = UDim2.new(x, 0, 0, RAIL_HEIGHT),
			Size = UDim2.new(0, 12, 1, -RAIL_HEIGHT),
			BackgroundColor3 = C.Pillar,
		})
		gradient(pillar, C.Pillar, C.Pillar:Lerp(C.Lacquer, 0.5))
		frame(pillar, { Size = UDim2.new(1, 0, 0, 4), BackgroundColor3 = C.Brass })
	end

	local eave = frame(map, { Name = "Eave", Size = UDim2.new(1, 0, 0, RAIL_HEIGHT), BackgroundColor3 = C.Lacquer })
	gradient(eave, C.LacquerSoft, C.Lacquer)
	for i = 0, 15 do
		local tile = frame(eave, {
			Position = UDim2.fromOffset(i * 31 - 2, 0),
			Size = UDim2.fromOffset(27, 8),
			BackgroundColor3 = rgb(54, 50, 50),
		})
		corner(tile, 3)
	end
	frame(map, {
		Name = "EaveTrim",
		Position = UDim2.fromOffset(0, RAIL_HEIGHT),
		Size = UDim2.new(1, 0, 0, 2),
		BackgroundColor3 = C.Gold,
	})
	local shadow = frame(map, {
		Position = UDim2.fromOffset(0, RAIL_HEIGHT + 2),
		Size = UDim2.new(1, 0, 0, 8),
		BackgroundColor3 = C.InkLine,
		BackgroundTransparency = 0.6,
	})
	new("UIGradient", {
		Rotation = 90,
		Transparency = NumberSequence.new(0, 1),
	}, shadow)

	for _, x in { 0.08, 0.92 } do
		local lantern = frame(map, {
			Name = "Lantern",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(x, 0, 0, RAIL_HEIGHT + 4),
			Size = UDim2.fromOffset(14, 20),
			BackgroundColor3 = C.Crimson,
		})
		corner(lantern, 5)
		stroke(lantern, C.Gold, 1, 0.3)
		frame(lantern, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 1, 0),
			Size = UDim2.fromOffset(2, 7),
			BackgroundColor3 = C.Gold,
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
button(cpRow, "Auto", C.JadeButton, UDim2.fromOffset(88, 46), UDim2.fromOffset(168, 0), function()
	send(Actions.Auto)
end)
-- 齊修 Levels the deployed team, lowest hero first, as far as the Coins go.
button(cpRow, "Train", C.Crimson, UDim2.fromOffset(88, 46), UDim2.fromOffset(264, 0), function()
	send(Actions.TrainTeam)
end)
button(cpRow, "Remove all", C.Cinnabar, UDim2.fromOffset(116, 46), UDim2.fromOffset(360, 0), function()
	send(Actions.RemoveAll)
end)

-- Active bonds: parchment slips under an ink-brush rule.
local bondsBox = frame(leftPanel, {
	Position = UDim2.fromOffset(0, 394),
	Size = UDim2.fromOffset(476, 150),
	BackgroundColor3 = C.Parchment,
})
corner(bondsBox, 4)
stroke(bondsBox, C.LacquerSoft, 2, 0)
gradient(bondsBox, C.Paper, C.Tan)
label(bondsBox, "Active Bonds", {
	Position = UDim2.fromOffset(12, 4),
	Size = UDim2.fromOffset(220, 32),
	FontFace = SERIF_BOLD,
	TextSize = TS.Body,
}, "parchment")
local bondsButtonHolder = frame(bondsBox, {
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -10, 0, 2),
	Size = UDim2.fromOffset(96, 30),
	BackgroundTransparency = 1,
})
Viewport.touchRow(bondsButtonHolder, 30)
inkRule(bondsBox, UDim2.fromOffset(10, 39), UDim2.new(1, -20, 0, 3))
local bondPills = frame(bondsBox, {
	Position = UDim2.fromOffset(10, 48),
	Size = UDim2.new(1, -20, 1, -54),
	BackgroundTransparency = 1,
})
new("UIGridLayout", {
	CellSize = UDim2.fromOffset(224, 44),
	CellPadding = UDim2.fromOffset(8, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, bondPills)

local rightPanel = frame(lineupView, {
	Position = UDim2.fromOffset(502, 12),
	Size = UDim2.fromOffset(484, 544),
	BackgroundColor3 = C.Tan,
})
corner(rightPanel, 4)
stroke(rightPanel, C.LacquerSoft, 2, 0)
gradient(rightPanel, C.Tan, C.TanDeep)

local searchStrip = frame(rightPanel, {
	Name = "SearchStrip",
	Position = UDim2.fromOffset(10, 10),
	Size = UDim2.fromOffset(144, 34),
	BackgroundColor3 = C.Paper,
})
corner(searchStrip, 4)
stroke(searchStrip, C.ParchmentDim, 1.5, 0)
inkRule(searchStrip, UDim2.new(0, 8, 1, -6), UDim2.new(1, -16, 0, 2))
local searchBox = new("TextBox", {
	Size = UDim2.fromScale(1, 1),
	BackgroundTransparency = 1,
	PlaceholderText = "Search heroes",
	PlaceholderColor3 = UITheme.textOn("parchment", "soft"),
	Text = "",
	FontFace = SANS,
	TextSize = TS.Small,
	TextColor3 = UITheme.textOn("parchment"),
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
corner(ownedPill, 4)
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
MurimFrame.textOn(archiveButton, "dark", "accent")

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
	-- Square-holed bronze cash coin.
	local coin = frame(content, { Size = UDim2.fromOffset(16, 16), BackgroundColor3 = C.Gold, LayoutOrder = 2 })
	round(coin)
	stroke(coin, C.BrassDark, 1.5, 0)
	frame(coin, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(5, 5),
		BackgroundColor3 = C.JadeButton,
	})
	label(content, tostring(HeroRoster.RECRUIT_GOLD_COST), {
		Size = UDim2.fromOffset(0, 22),
		AutomaticSize = Enum.AutomaticSize.X,
		FontFace = NUMBERS,
		TextSize = TS.Body,
		TextWrapped = false,
		LayoutOrder = 3,
	}, "dark", "accent")
end

local factionPills = frame(rightPanel, {
	Position = UDim2.fromOffset(10, 52),
	Size = UDim2.new(1, -20, 0, 36),
	BackgroundTransparency = 1,
})
new("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, factionPills)

local CARD_SIZE = Vector2.new(148, 214)
local CARD_GAP = Vector2.new(6, 8)
local PORTRAIT_HEIGHT = 104
local grid = new("ScrollingFrame", {
	Name = "Roster",
	Position = UDim2.fromOffset(8, 96),
	Size = UDim2.new(1, -16, 1, -104),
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
local PHONE_ROSTER_TOP = 112
local rosterFlow = frame(rightPanel, {
	Name = "RosterFlow",
	Position = UDim2.fromOffset(8, PHONE_ROSTER_TOP),
	Size = UDim2.new(1, -16, 0, 0),
	BackgroundTransparency = 1,
	Visible = false,
})
new("UIGridLayout", {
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

local FACTION_FILTERS = {
	{ id = "All", text = "All", width = 52 },
	{ id = "MountHua", text = "Mount Hua", width = 112 },
	{ id = "Wudang", text = "Wudang", width = 98 },
	{ id = "Tang", text = "Tang", width = 80 },
	{ id = "Blood", text = "Blood", width = 86 },
}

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
	return HeroRoster.computeCP(
		HeroRoster.computeStats(heroId, fightLevel(state), state.stars, state.gear, state.ascension)
	)
end

-- "Sword / Assassin" -> "Sword".
local function weaponOf(hero: Hero): string
	return string.match(hero.roles, "^%s*(.-)%s*/") or hero.roles
end

local function renderTeamTabs()
	clear(teamTabs)
	for index = 1, HeroRoster.TEAM_COUNT do
		local active = snapshot ~= nil and snapshot.activeTeam == index
		local tab = plaqueTab(teamTabs, `Team {index}`, active, UDim2.fromOffset(113, touch(34)), function()
			send(Actions.SetActiveTeam, index)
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

		-- Formation seal painted on the flagstones under the slot.
		local seal = frame(holder, {
			Name = "FormationSeal",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, 84),
			Size = UDim2.fromOffset(94, 34),
			BackgroundColor3 = C.Cinnabar,
			BackgroundTransparency = if hero then 0.72 else 0.86,
		})
		round(seal)
		stroke(seal, C.InkLine, 2, 0.25)
		local ring = frame(seal, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(66, 20),
			BackgroundTransparency = 1,
		})
		round(ring)
		stroke(ring, C.Gold, 1, 0.3)

		if hero and state then
			local figure = buildFigure(hero, { animate = true })
			figure.AnchorPoint = Vector2.new(0.5, 1)
			figure.Position = UDim2.new(0.5, 0, 0, 94)
			figure.Size = UDim2.fromOffset(88, 88)
			figure.ZIndex = 2
			figure.Parent = holder

			-- Lacquer name plaque; long names wrap and the plaque grows upward.
			local plaque = frame(holder, {
				Name = "NamePlaque",
				AnchorPoint = Vector2.new(0.5, 1),
				Position = UDim2.fromScale(0.5, 1),
				Size = UDim2.fromOffset(110, 0),
				AutomaticSize = Enum.AutomaticSize.Y,
				BackgroundColor3 = C.Lacquer,
				ZIndex = 4,
			})
			corner(plaque, 4)
			stroke(plaque, C.Gold, 1.5, 0.15)
			gradient(plaque, C.LacquerSoft, C.Lacquer)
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
			label(plaque, `Lv {fightLevel(state)}`, {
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
				openDetail(heroId)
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
					send(Actions.RemoveSlot, slot)
				end
			)
			remove.ZIndex = 7
			remove.TextSize = TS.Small
			remove.TextColor3 = Color3.new(1, 1, 1)
			rim(remove, C.Brass, MurimFrame.STROKE)
		else
			label(holder, "+", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0.5, 0, 0, 84),
				Size = UDim2.fromOffset(30, 30),
				TextXAlignment = Enum.TextXAlignment.Center,
				TextTransparency = 0.1,
				FontFace = NUMBERS,
				TextSize = TS.Heading,
				ZIndex = 2,
			}, "dark")
		end
	end
end

local MAX_BOND_SLIPS = 4

local function renderActiveBonds()
	clear(bondPills)
	local ids: { string } = {}
	for _, heroId in getActiveTeam() do
		if heroId ~= EMPTY then
			table.insert(ids, heroId)
		end
	end
	local active = BondConfig.evaluate(ids)
	if #active == 0 then
		label(bondPills, "No bonds yet. Field 2 heroes of one faction or style.", {
			FontFace = SANS,
			TextSize = TS.Caption,
		}, "parchment", "soft")
		return
	end
	-- The box holds four slips (two rows). A fifth bond (two sects, two styles and a sworn bond) folds the
	-- last slip into a pointer to the Bonds list, which shows every one.
	local shown = if #active > MAX_BOND_SLIPS then MAX_BOND_SLIPS - 1 else #active
	for order, bond in active do
		if order > shown then
			break
		end
		local slip = frame(bondPills, { BackgroundColor3 = C.Paper, LayoutOrder = order })
		corner(slip, 3)
		stroke(slip, C.ParchmentDim, 1.5, 0)
		local seal = frame(slip, {
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 4, 0.5, 0),
			Size = UDim2.fromOffset(36, 36),
			BackgroundColor3 = bond.color:Lerp(C.Lacquer, 0.2),
		})
		corner(seal, 3)
		stroke(seal, C.Brass, 1, 0.2)
		local glyph = label(seal, bond.hanzi, { TextXAlignment = Enum.TextXAlignment.Center }, "dark")
		UITheme.applyHanzi(glyph, TS.HanziMin)
		inkRule(slip, UDim2.fromOffset(45, 5), UDim2.new(0, 2, 1, -10), true)
		label(slip, bond.name, {
			Position = UDim2.fromOffset(52, 2),
			Size = UDim2.new(1, -56, 0, 20),
			FontFace = SERIF_BOLD,
			TextSize = TS.Caption,
			TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd,
		}, "parchment")
		label(slip, `{BondConfig.describeBonus(bond.bonus)}  ({bond.tierCount})`, {
			Position = UDim2.fromOffset(52, 21),
			Size = UDim2.new(1, -56, 0, 20),
			FontFace = NUMBERS,
			TextSize = TS.Small,
			TextWrapped = false,
		}, "parchment", "accent")
	end
	if #active > shown then
		local more = frame(bondPills, { Name = "MoreBonds", BackgroundColor3 = C.Paper, LayoutOrder = shown + 1 })
		corner(more, 3)
		stroke(more, C.ParchmentDim, 1.5, 0)
		label(more, `+{#active - shown} more bonds awake`, {
			Position = UDim2.fromOffset(8, 2),
			Size = UDim2.new(1, -12, 0, 20),
			FontFace = SERIF_BOLD,
			TextSize = TS.Caption,
			TextWrapped = false,
		}, "parchment")
		label(more, "Press Bonds to see all", {
			Position = UDim2.fromOffset(8, 21),
			Size = UDim2.new(1, -12, 0, 20),
			FontFace = SANS,
			TextSize = TS.Small,
			TextWrapped = false,
		}, "parchment", "soft")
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

-- Hero card: rarity-trimmed lacquer frame, ink-wash portrait, dark name plate.
local function buildHeroCard(parent: Instance, hero: Hero, order: number)
	local state = getHeroState(hero.id)
	local owned = state ~= nil
	local inTeam = owned and isInTeam(hero.id)
	local rarity = HeroRoster.Rarities[hero.rarity]
	local trim = RARITY_TRIM[hero.rarity] or RARITY_TRIM.Rare

	local card = new("TextButton", {
		Name = hero.id,
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = C.Lacquer,
		BorderSizePixel = 0,
		LayoutOrder = order,
	}, parent)
	corner(card, 6)
	stroke(card, trim.edge, if inTeam then 3 else 2.5, 0)
	local innerLine = frame(card, {
		Name = "TrimLine",
		Position = UDim2.fromOffset(2, 2),
		Size = UDim2.new(1, -4, 1, -4),
		BackgroundTransparency = 1,
	})
	corner(innerLine, 5)
	stroke(innerLine, trim.inner, 1, 0.35)
	if trim.brackets then
		for _, spot in { Vector2.new(0, 0), Vector2.new(1, 0), Vector2.new(0, 1), Vector2.new(1, 1) } do
			frame(card, {
				Name = "Bracket",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(spot.X, if spot.X == 0 then 3 else -3, spot.Y, if spot.Y == 0 then 3 else -3),
				Size = UDim2.fromOffset(8, 8),
				Rotation = 45,
				BackgroundColor3 = trim.edge,
				ZIndex = 10,
			})
		end
	end

	local portrait = frame(card, {
		Name = "Portrait",
		Position = UDim2.fromOffset(5, 5),
		Size = UDim2.new(1, -10, 0, PORTRAIT_HEIGHT),
		ClipsDescendants = true,
	})
	corner(portrait, 4)
	inkWash(portrait, hero.faction, not owned)
	if trim.glow and owned then
		local glow = frame(portrait, {
			Name = "Glow",
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = trim.glow,
		})
		new("UIGradient", {
			Rotation = 90,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.45),
				NumberSequenceKeypoint.new(0.55, 0.9),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}, glow)
	end
	local shown = AwakenUI.displayHero(hero)
	local figure = buildFigure(shown, { silhouette = not owned })
	figure.AnchorPoint = Vector2.new(0.5, 1)
	figure.Position = UDim2.new(0.5, 0, 1, 6)
	figure.Size = UDim2.fromOffset(110, 110)
	figure.ZIndex = 2
	figure.Parent = portrait

	if not owned then
		local need = rarity.unlockShards
		local have = if snapshot then snapshot.shards[hero.id] or 0 else 0
		local veil = frame(portrait, {
			Name = "Locked",
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = C.Lacquer,
			BackgroundTransparency = 0.35,
			ZIndex = 4,
		})
		label(veil, "LOCKED", {
			Position = UDim2.fromOffset(0, 34),
			Size = UDim2.new(1, 0, 0, 22),
			TextXAlignment = Enum.TextXAlignment.Center,
			FontFace = SERIF_BOLD,
			TextSize = TS.Small,
			ZIndex = 5,
		}, "dark")
		label(veil, `{have} / {need} shards`, {
			Position = UDim2.fromOffset(0, 56),
			Size = UDim2.new(1, 0, 0, 20),
			TextXAlignment = Enum.TextXAlignment.Center,
			FontFace = NUMBERS,
			TextSize = TS.Small,
			ZIndex = 5,
		}, "dark", "accent")
	end

	local seal = factionSeal(portrait, hero.faction, 30, not owned)
	seal.Position = UDim2.fromOffset(3, 3)
	seal.ZIndex = 5
	local badge = frame(portrait, {
		Name = "Rarity",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -3, 0, 4),
		Size = UDim2.fromOffset(80, 22),
		BackgroundColor3 = trim.edge:Lerp(C.Lacquer, 0.45),
		ZIndex = 5,
	})
	corner(badge, 3)
	stroke(badge, trim.edge, 1.5, 0)
	label(badge, string.upper(rarity.label), {
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = NUMBERS,
		TextSize = TS.Badge,
		TextWrapped = false,
		ZIndex = 6,
	}, "dark")

	if inTeam then
		local ribbon = frame(portrait, {
			Name = "InTeam",
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 0, 1, -4),
			Size = UDim2.new(1, -38, 0, 22),
			BackgroundColor3 = C.Cinnabar,
			ZIndex = 6,
		})
		gradient(ribbon, C.Crimson, C.Cinnabar)
		for _, y in { 0, 1 } do
			frame(ribbon, {
				AnchorPoint = Vector2.new(0, y),
				Position = UDim2.fromScale(0, y),
				Size = UDim2.new(1, 0, 0, 1),
				BackgroundColor3 = C.Gold,
				ZIndex = 7,
			})
		end
		label(ribbon, "IN TEAM", {
			TextXAlignment = Enum.TextXAlignment.Center,
			FontFace = NUMBERS,
			TextSize = TS.Badge,
			TextWrapped = false,
			ZIndex = 7,
		}, "dark")
	end

	-- Name plate on dark lacquer: cream name, gold level, bright gold stars.
	local plate = frame(card, {
		Name = "NamePlate",
		Position = UDim2.fromOffset(5, PORTRAIT_HEIGHT + 7),
		Size = UDim2.new(1, -10, 1, -(PORTRAIT_HEIGHT + 12)),
		BackgroundColor3 = C.Lacquer,
	})
	corner(plate, 4)
	gradient(plate, C.LacquerSoft, C.Lacquer)
	frame(plate, { Size = UDim2.new(1, 0, 0, 1), BackgroundColor3 = C.Gold, BackgroundTransparency = 0.3 })
	local rows = frame(plate, {
		Position = UDim2.fromOffset(5, 2),
		Size = UDim2.new(1, -10, 1, -4),
		BackgroundTransparency = 1,
	})
	new("UIListLayout", {
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 2),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, rows)
	label(rows, shown.name, {
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = SERIF_BOLD,
		TextSize = TS.HeroName,
		LayoutOrder = 1,
	}, "dark")
	local tierSuffix = if shown.stars and shown.tier then `  ·  {shown.stars}★ {shown.tier}` else ""
	label(
		rows,
		if state
			then `{goldNumber(`Lv {fightLevel(state)}`)}  ·  {weaponOf(shown)}{tierSuffix}`
			else `{weaponOf(shown)}{tierSuffix}`,
		{
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			TextXAlignment = Enum.TextXAlignment.Center,
			FontFace = SANS,
			TextSize = TS.CardLine,
			RichText = true,
			LayoutOrder = 2,
		},
		"dark"
	)
	local stars = starRow(rows, if state then state.stars else 0, TS.Small)
	stars.LayoutOrder = 3

	if owned then
		local action = button(
			card,
			if inTeam then "-" else "+",
			if inTeam then C.Cinnabar else C.JadeButton,
			UDim2.fromOffset(touch(28), touch(28)),
			UDim2.fromOffset(CARD_SIZE.X - 7 - touch(28), PORTRAIT_HEIGHT + 1 - touch(28)),
			function()
				if inTeam then
					local slot = table.find(getActiveTeam(), hero.id)
					if slot then
						send(Actions.RemoveSlot, slot)
					end
				else
					send(Actions.Deploy, hero.id)
				end
			end
		)
		action.ZIndex = 8
		action.TextSize = TS.Heading
		rim(action, C.Brass, MurimFrame.STROKE)
	end

	card.Activated:Connect(function()
		openDetail(hero.id)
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
	clear(grid)
	clear(rosterFlow)
	local list = sortedHeroes(function(hero)
		return (factionFilter == "All" or hero.faction == factionFilter) and matchesSearch(hero, searchText)
	end)
	local phone = Viewport.isPhone()
	rosterCount = #list
	grid.Visible = not phone
	rosterFlow.Visible = phone
	for order, hero in list do
		buildHeroCard(if phone then rosterFlow else grid, hero, order)
	end
end

-- Sect banners: each sect's colour with its hanzi seal and a cream label.
local function renderFactionPills()
	clear(factionPills)
	for order, filter in FACTION_FILTERS do
		local active = factionFilter == filter.id
		local isAll = filter.id == "All"
		local color = if isAll then C.Rosewood else sectColor(filter.id)
		local b = button(
			factionPills,
			"",
			if active then color else color:Lerp(C.Lacquer, 0.45),
			UDim2.fromOffset(filter.width, touch(36)),
			UDim2.new(),
			function()
				factionFilter = filter.id
				render()
			end
		)
		b.LayoutOrder = order
		rim(b, if active then C.Brass else C.BrassDark, if active then 2 else MurimFrame.STROKE)
		local x = 6
		if not isAll then
			local seal = factionSeal(b, filter.id, 30)
			seal.Position = UDim2.fromOffset(3, 3)
			x = 38
		end
		label(b, filter.text, {
			Position = UDim2.fromOffset(x, 0),
			Size = UDim2.new(1, -x - 6, 1, -2),
			TextXAlignment = if isAll then Enum.TextXAlignment.Center else Enum.TextXAlignment.Left,
			FontFace = NUMBERS,
			TextSize = TS.Filter,
			TextWrapped = false,
			TextTransparency = if active then 0 else 0.1,
		}, "dark")
	end
end

-- The deployed team's power as the arena fights with it (passives, bonds and squad level included): the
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
	renderFactionPills()
	renderGrid()
	cpValue.Text = `CP {formatNumber(teamPower())}`
	ownedLabel.Text = `Owned {goldNumber(`{ownedCount()} / {#AwakenUI.roster()}`)}`
end

searchBox:GetPropertyChangedSignal("Text"):Connect(function()
	searchText = searchBox.Text
	if view == "lineup" then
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
corner(bondsHeader, 6)
MurimFrame.plaque(bondsHeader, C.Rosewood)
label(bondsHeader, "FORMATION & BONDS", {
	TextXAlignment = Enum.TextXAlignment.Center,
	FontFace = SERIF_BOLD,
	TextSize = TS.Heading,
	ZIndex = 33,
}, "dark", "accent")
local bondsClose = button(bondsHeader, "X", C.Crimson, UDim2.fromOffset(32, 32), UDim2.new(1, -40, 0, 7), function()
	bondsOverlay.Visible = false
end)
MurimFrame.closeSeal(bondsClose)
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
	for index, formation in FormationConfig.Formations do
		local active = index == inUse
		local unlocked = FormationConfig.isUnlocked(index, cleared)
		local row = frame(bondsList, {
			Name = `Formation{index}`,
			Size = UDim2.new(1, -8, 0, 54),
			BackgroundColor3 = if active then C.Paper else C.Tan,
			LayoutOrder = index - count - 1,
			ZIndex = 33,
		})
		corner(row, 3)
		stroke(row, if active then C.Gold else C.ParchmentDim, if active then 2 else 1, 0)
		label(row, `{formation.hanzi} {formation.name} formation`, {
			Position = UDim2.fromOffset(12, 4),
			Size = UDim2.new(1, -180, 0, 22),
			FontFace = SERIF_BOLD,
			TextSize = TS.Small,
			TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 34,
		}, "parchment")
		label(row, FormationConfig.describe(index), {
			Position = UDim2.fromOffset(12, 28),
			Size = UDim2.new(1, -180, 0, 20),
			FontFace = NUMBERS,
			TextSize = TS.Caption,
			TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 34,
		}, "parchment", if active then "accent" else "soft")
		local use = button(
			row,
			if active then "In use" elseif unlocked then "Use" else `Stage {formation.stage}`,
			if active then C.LacquerSoft elseif unlocked then C.JadeButton else C.LacquerSoft,
			UDim2.fromOffset(150, touch(38)),
			UDim2.new(1, -160, 0.5, -touch(38) / 2),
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
	renderFormations()
	local ids: { string } = {}
	for _, heroId in getActiveTeam() do
		if heroId ~= EMPTY then
			table.insert(ids, heroId)
		end
	end
	for order, entry in BondConfig.getProgress(ids) do
		local bond = entry.bond
		local maxCount = bond.tiers[#bond.tiers].count
		local row = frame(bondsList, {
			Size = UDim2.new(1, -8, 0, 22 * math.max(2, #bond.tiers) + 10),
			BackgroundColor3 = if entry.activeTier then C.Paper else C.Tan,
			LayoutOrder = order,
			ZIndex = 33,
		})
		corner(row, 3)
		stroke(row, if entry.activeTier then bond.color else C.ParchmentDim, if entry.activeTier then 2 else 1, 0)
		local seal = frame(row, {
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 8, 0.5, 0),
			Size = UDim2.fromOffset(40, 40),
			BackgroundColor3 = bond.color:Lerp(C.Lacquer, 0.2),
			BackgroundTransparency = if entry.activeTier then 0 else 0.35,
			ZIndex = 34,
		})
		corner(seal, 3)
		stroke(seal, C.Brass, 1, 0.2)
		local glyph = label(seal, bond.hanzi, { TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 35 }, "dark")
		UITheme.applyHanzi(glyph, TS.HanziMin)
		inkRule(row, UDim2.fromOffset(55, 6), UDim2.new(0, 2, 1, -12), true)
		label(row, `{bond.name}  ·  {bond.kind}`, {
			Position = UDim2.fromOffset(64, 4),
			Size = UDim2.fromOffset(236, 22),
			FontFace = SERIF_BOLD,
			TextSize = TS.Small,
			TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 34,
		}, "parchment")
		label(row, `{entry.count} / {maxCount} in lineup`, {
			Position = UDim2.fromOffset(64, 26),
			Size = UDim2.fromOffset(236, 20),
			FontFace = NUMBERS,
			TextSize = TS.Caption,
			ZIndex = 34,
		}, "parchment", "soft")
		for index, tier in bond.tiers do
			local reached = entry.count >= tier.count
			label(row, `({tier.count}) {BondConfig.describeBonus(tier.bonus)}`, {
				Position = UDim2.fromOffset(306, 4 + (index - 1) * 22),
				Size = UDim2.fromOffset(320, 22),
				FontFace = NUMBERS,
				TextSize = TS.Small,
				TextWrapped = false,
				ZIndex = 34,
			}, "parchment", if reached then "accent" else "soft")
		end
	end
end

local bondsButton = button(bondsButtonHolder, "Bonds", C.JadeButton, UDim2.fromScale(1, 1), UDim2.new(), function()
	renderBondsPopup()
	-- The phone panel is as tall as the whole roster, so its centre is far below the screen: open the popup
	-- at the top of what the sheet is showing instead.
	local window = if Viewport.isPhone() then panel:FindFirstAncestorWhichIsA("ScrollingFrame") else nil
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
	STAT_TEXT[stat] = color:Lerp(UITheme.Colors.HanziInk, 0.35)
end
local DETAIL_TABS = { "Upgrade", "Gear", "Star Up", "Ascend", "Arts" }

local function buildStage(parent: Instance, hero: Hero, owned: boolean, stars: number)
	local faction = HeroRoster.Factions[hero.faction]
	local stage = frame(parent, {
		Name = "Stage",
		Position = UDim2.fromOffset(14, 12),
		Size = UDim2.fromOffset(330, 544),
		BackgroundColor3 = C.Indigo,
		ClipsDescendants = true,
	})
	corner(stage, 6)
	stroke(stage, C.Gold, 2.5, 0)
	gradient(stage, C.Indigo:Lerp(sectColor(hero.faction), 0.18), C.IndigoDeep)

	local moon = frame(stage, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(232, 120),
		Size = UDim2.fromOffset(120, 120),
		BackgroundColor3 = C.GoldPale,
		BackgroundTransparency = 0.82,
	})
	round(moon)
	for index, peak in { { 40, 150, 0.7 }, { 170, 190, 0.6 }, { 290, 160, 0.72 } } do
		local mountain = frame(stage, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(peak[1], 430),
			Size = UDim2.fromOffset(peak[2], peak[2]),
			Rotation = 45,
			BackgroundColor3 = C.IndigoDeep:Lerp(sectColor(hero.faction), 0.12 * index),
			BackgroundTransparency = peak[3] - 0.4,
		})
		corner(mountain, 6)
	end

	local chars = {}
	for _, codepoint in utf8.codes(hero.chineseName) do
		table.insert(chars, utf8.char(codepoint))
	end
	local nameColumn = label(stage, table.concat(chars, "\n"), {
		Position = UDim2.fromOffset(16, 18),
		Size = UDim2.fromOffset(60, 200),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Top,
		FontFace = SERIF_BOLD,
		TextSize = 46,
		TextTransparency = 0.05,
		ZIndex = 3,
	}, "dark")
	UITheme.applyHanzi(nameColumn, 46)
	nameColumn.TextYAlignment = Enum.TextYAlignment.Top

	local factionTag = pill(stage, faction.name, sectColor(hero.faction), 124, 26)
	factionTag.AnchorPoint = Vector2.new(1, 0)
	factionTag.Position = UDim2.new(1, -14, 0, 16)
	factionTag.ZIndex = 3
	stroke(factionTag, C.Gold, 1, 0.3)
	local starsRow = starRow(stage, stars, 18)
	starsRow.AnchorPoint = Vector2.new(1, 0)
	starsRow.Position = UDim2.new(1, -14, 0, 50)
	starsRow.ZIndex = 3

	local ground = frame(stage, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(165, 478),
		Size = UDim2.fromOffset(230, 46),
		BackgroundColor3 = sectColor(hero.faction),
		BackgroundTransparency = 0.55,
	})
	round(ground)
	local figure = buildFigure(hero, { silhouette = not owned, animate = owned })
	figure.AnchorPoint = Vector2.new(0.5, 1)
	figure.Position = UDim2.fromOffset(165, 500)
	figure.Size = UDim2.fromOffset(320, 320)
	figure.ZIndex = 2
	figure.Parent = stage

	label(stage, hero.title, {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -10),
		Size = UDim2.new(1, -20, 0, 24),
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = SERIF,
		TextSize = TS.Body,
		ZIndex = 3,
	}, "dark")
end

local function statBox(parent: Instance, stat: string, value: number, x: number)
	local color = STAT_COLORS[stat]
	local box = frame(parent, {
		Position = UDim2.fromOffset(x, 108),
		Size = UDim2.fromOffset(146, 58),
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

local function skillMedallions(parent: Instance, hero: Hero, level: number)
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
		local x = 20 + (index - 1) * 150
		local medallion = new("TextButton", {
			Position = UDim2.fromOffset(x + 38, 176),
			Size = UDim2.fromOffset(66, 66),
			BackgroundColor3 = if index == 1 then C.Crimson else sectColor(hero.faction),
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
		local styleGlyph = label(medallion, if index == 1 then "技" else HeroRoster.Styles[hero.style].hanzi, {
			TextXAlignment = Enum.TextXAlignment.Center,
			TextSize = 30,
		}, "dark")
		UITheme.applyHanzi(styleGlyph, 30)
		if not unlocked then
			local lock = frame(medallion, {
				Size = UDim2.fromScale(1, 1),
				BackgroundColor3 = C.Lacquer,
				BackgroundTransparency = 0.3,
				ZIndex = 3,
			})
			round(lock)
			label(lock, `LOCKED\n{skill.tag}`, {
				TextXAlignment = Enum.TextXAlignment.Center,
				FontFace = SANS_BOLD,
				TextSize = TS.Caption,
				ZIndex = 4,
			}, "dark", "accent")
		end
		label(parent, skill.name, {
			Position = UDim2.fromOffset(x, 244),
			Size = UDim2.fromOffset(142, 18),
			TextXAlignment = Enum.TextXAlignment.Center,
			FontFace = SANS_BOLD,
			TextSize = 15,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextWrapped = false,
		})
		label(parent, if index == 1 then "Active" else `Passive · {skill.tag}`, {
			Position = UDim2.fromOffset(x, 260),
			Size = UDim2.fromOffset(142, 14),
			TextXAlignment = Enum.TextXAlignment.Center,
			FontFace = SANS,
			TextSize = 15,
			TextColor3 = UITheme.textOn("parchment", "soft"),
		})
		medallion.Activated:Connect(function()
			selectedSkill = index - 1
			render()
		end)
	end
	local chosen = skills[selectedSkill + 1]
	local descBox = frame(parent, {
		Position = UDim2.fromOffset(0, 280),
		Size = UDim2.fromOffset(630, 48),
		BackgroundColor3 = C.Tan,
	})
	corner(descBox, 6)
	label(descBox, `{chosen.name}: {chosen.description}`, {
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(1, -24, 1, 0),
		FontFace = SANS,
		TextSize = 15,
	})
end

local RESET_CONFIRM_SECONDS = 4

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
				then `Lv {state.level} → {state.level + 1} costs {formatNumber(nextCost)} Coins. Coins on hand: {formatNumber(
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
	button(
		content,
		`Level +1\n{formatNumber(nextCost)} Coins`,
		C.JadeButton,
		UDim2.fromOffset(124, 52),
		UDim2.fromOffset(14, 60),
		function()
			send(Actions.Level, hero.id, 1)
		end
	).TextSize =
		TS.Caption
	button(
		content,
		`Level +10\n{formatNumber(tenCost)} Coins`,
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
		`Level Max\n{formatNumber(maxCost)} Coins`,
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
	label(content, "Level Max buys as many levels as your Coins allow. Passives unlock at Lv 25, 100 and 200.", {
		Position = UDim2.fromOffset(14, 116),
		Size = if refund > 0 then UDim2.fromOffset(250, 52) else UDim2.new(1, -28, 0, 44),
		TextSize = 15,
		TextColor3 = UITheme.textOn("parchment", "soft"),
	})
	if refund > 0 then
		local armedAt = -math.huge
		local reset: TextButton
		reset = button(
			content,
			`Reset to Lv 1\n+{formatNumber(refund)} Coins`,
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

local function renderGearTab(content: Frame, hero: Hero, state: HeroLineupRemotes.HeroView)
	for index, slot in HeroRoster.GearSlots do
		local level = (state.gear :: any)[slot.id] :: number
		local cost = HeroRoster.getGearCost(level)
		local y = 8 + (index - 1) * 54
		local seal = frame(content, {
			Position = UDim2.fromOffset(12, y + 4),
			Size = UDim2.fromOffset(40, 40),
			BackgroundColor3 = C.Lacquer,
		})
		round(seal)
		stroke(seal, C.Gold, 1.5, 0.1)
		UITheme.applyHanzi(label(seal, slot.hanzi, { TextXAlignment = Enum.TextXAlignment.Center }, "dark"))
		label(content, `{slot.name}  +{level} / {HeroRoster.MAX_GEAR_LEVEL}`, {
			Position = UDim2.fromOffset(62, y),
			Size = UDim2.fromOffset(140, 18),
			FontFace = SANS_BOLD,
			TextSize = 15,
		})
		label(content, `{BondConfig.describeBonus(slot.bonus)} per level`, {
			Position = UDim2.fromOffset(62, y + 18),
			Size = UDim2.fromOffset(140, 16),
			TextSize = 15,
			TextColor3 = UITheme.textOn("parchment", "soft"),
		})
		label(content, GearPanel.getEquippedName(hero.id, slot.id), {
			Position = UDim2.fromOffset(62, y + 34),
			Size = UDim2.fromOffset(140, 16),
			TextSize = 15,
			TextColor3 = C.Maroon,
			TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd,
		})
		button(
			content,
			"Armory",
			C.Rosewood,
			UDim2.fromOffset(62, touch(38)),
			UDim2.fromOffset(204, y + 24 - touch(38) / 2),
			function()
				GearPanel.open(hero.id, slot.id)
			end
		).TextSize =
			TS.Caption
		button(
			content,
			if cost then `Upgrade {formatNumber(cost)}` else "MAX",
			if cost then C.JadeButton else C.LacquerSoft,
			UDim2.fromOffset(130, touch(38)),
			UDim2.fromOffset(272, y + 24 - touch(38) / 2),
			function()
				send(Actions.Gear, hero.id, slot.id)
			end
		).TextSize =
			TS.Caption
	end
end

local function renderStarTab(content: Frame, hero: Hero, state: HeroLineupRemotes.HeroView)
	local shown = AwakenUI.displayHero(hero)
	local path = HeroRoster.getAwakening(hero.id)
	local awakened = AwakenUI.isAwakened(hero.id)
	local shardCost, goldCost = HeroRoster.getStarUpCost(state.stars)
	local current = HeroRoster.computeStats(shown.id, fightLevel(state), state.stars, state.gear, state.ascension)
	if not shardCost or not goldCost then
		label(content, `{shown.name} has reached {HeroRoster.MAX_STARS} stars.`, {
			Position = UDim2.fromOffset(14, 8),
			Size = UDim2.new(1, -28, 0, 24),
			FontFace = SERIF_BOLD,
			TextSize = 15,
		})
	else
		local nextStats =
			HeroRoster.computeStats(shown.id, fightLevel(state), state.stars + 1, state.gear, state.ascension)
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
				`Needs {shardCost} {hero.name} shards and {formatNumber(goldCost)} Coins. Recruit or claim Archive chests for shards.`,
				{
					Position = UDim2.fromOffset(14, 78),
					Size = UDim2.new(1, -28, 0, 36),
					TextSize = TS.Caption,
					TextColor3 = UITheme.textOn("parchment", "soft"),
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
				TextColor3 = UITheme.textOn("parchment", "soft"),
			})
		else
			local matDef = AwakenUI.campaign.getMaterial(path.materialId)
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
			label(content, statusText, {
				Position = UDim2.fromOffset(14, 104),
				Size = UDim2.fromOffset(254, 40),
				TextSize = TS.Caption,
				TextColor3 = if ready then C.JadeDeep else UITheme.textOn("parchment", "soft"),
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
	local current = HeroRoster.computeStats(hero.id, fightLevel(state), state.stars, state.gear, tier)
	local nextStats = HeroRoster.computeStats(hero.id, fightLevel(state), state.stars, state.gear, tier + 1)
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
		else `Ready. Coins on hand: {formatNumber(totalGold())}.`
	label(content, requirement, {
		Position = UDim2.fromOffset(14, 104),
		Size = UDim2.fromOffset(250, 36),
		TextSize = 15,
		TextColor3 = if atCap and hasStars then C.JadeDeep else UITheme.textOn("parchment", "soft"),
	})
	button(
		content,
		`Ascend\n{formatNumber(cost)} Coins`,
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
			then `Next rank: +{percent(rank + 1)}% power. Coins on hand: {formatNumber(totalGold())}.`
			else `Train to Lv {needLevel} first (now Lv {state.level}).`,
		{
			Position = UDim2.fromOffset(14, 104),
			Size = UDim2.fromOffset(250, 36),
			TextSize = 15,
			TextColor3 = if ready then C.JadeDeep else UITheme.textOn("parchment", "soft"),
		}
	)
	button(
		content,
		`Study\n{formatNumber(cost)} Coins`,
		if ready then C.Cinnabar else C.LacquerSoft,
		UDim2.fromOffset(130, 52),
		UDim2.fromOffset(276, 104),
		function()
			send(Actions.Study, hero.id)
		end
	).TextSize =
		TS.Caption
end

local function renderAscendPanel(parent: Instance, hero: Hero, state: HeroLineupRemotes.HeroView?)
	local ascend = frame(parent, {
		Position = UDim2.fromOffset(432, 336),
		Size = UDim2.fromOffset(198, 208),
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
			then `{formatNumber(goldCost)} Coins`
			elseif state and not need then (if sellable > 0
				then `Max stars · +{formatNumber(HeroRoster.getShardExchange(hero.id, sellable))} Coins`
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
			ascend.Size = UDim2.fromOffset(198, 232)
		end
		local unlockSize = if phone then UDim2.new(1, -28, 0, Viewport.TOUCH_MIN) else UDim2.new(1, -28, 0, 30)
		button(ascend, "UNLOCK", C.JadeButton, unlockSize, UDim2.fromOffset(14, if phone then 126 else 128), function()
			send(Actions.Unlock, hero.id)
		end)
		button(
			ascend,
			`Recruit · {HeroRoster.RECRUIT_GOLD_COST} Coins`,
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

local function renderDetail()
	clear(detailView)
	local heroId = selectedHeroId
	local hero = if heroId then HeroRoster.getHero(heroId) else nil
	if not hero then
		return
	end
	local state = getHeroState(hero.id)
	local shown = AwakenUI.displayHero(hero)
	local rarity = HeroRoster.Rarities[shown.rarity]
	buildStage(detailView, shown, state ~= nil, if state then state.stars else 0)

	local info = frame(detailView, {
		Name = "Info",
		Position = UDim2.fromOffset(356, 12),
		Size = UDim2.fromOffset(630, 544),
		BackgroundTransparency = 1,
	})
	label(info, shown.name, {
		Size = UDim2.fromOffset(400, 36),
		FontFace = SERIF_BOLD,
		TextSize = 30,
		TextWrapped = false,
	})
	local nameWidth = math.min(380, #shown.name * 15 + 10)
	local badgeLabel = if AwakenUI.isAwakened(hero.id)
			and shown.stars
			and shown.tier
		then `{shown.stars}★ {shown.tier}`
		else rarity.label
	local badge = pill(info, badgeLabel, rarity.color, 92, 26)
	badge.Position = UDim2.fromOffset(nameWidth, 6)
	stroke(badge, C.Gold, 1, 0.3)
	local rolePill = pill(info, shown.roles, C.Lacquer, 190, 24)
	rolePill.Position = UDim2.fromOffset(0, 42)
	local style = HeroRoster.Styles[shown.style]
	local stylePill = pill(info, style.name, C.LacquerSoft, 100, 24)
	stylePill.Position = UDim2.fromOffset(198, 42)

	local level = if state then fightLevel(state) else 0
	local stats = HeroRoster.computeStats(
		shown.id,
		math.max(level, 1),
		if state then state.stars else 1,
		if state then state.gear else nil,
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
			Position = UDim2.fromOffset(0, 72),
			Size = UDim2.fromOffset(470, 28),
			FontFace = NUMBERS,
			TextSize = TS.Body,
		}
	)
	if state then
		local inTeam = isInTeam(hero.id)
		button(
			info,
			if inTeam then "Remove from team" else "Deploy",
			if inTeam then C.Crimson else C.JadeButton,
			UDim2.fromOffset(150, touch(32)),
			UDim2.fromOffset(480, 82 - touch(32) / 2),
			function()
				if inTeam then
					local slot = table.find(getActiveTeam(), hero.id)
					if slot then
						send(Actions.RemoveSlot, slot)
					end
				else
					send(Actions.Deploy, hero.id)
				end
			end
		)
	end

	for index, stat in HeroRoster.STAT_ORDER do
		statBox(info, stat, stats[stat], (index - 1) * 161)
	end
	skillMedallions(info, shown, level)

	local tabs = frame(info, {
		Position = UDim2.fromOffset(0, 336),
		Size = UDim2.fromOffset(420, touch(30)),
		BackgroundTransparency = 1,
	})
	local content = frame(info, {
		Position = UDim2.fromOffset(0, 342 + touch(30)),
		Size = UDim2.fromOffset(420, 172),
		BackgroundColor3 = C.Tan,
	})
	corner(content, 6)
	stroke(content, C.TanDeep, 2, 0)
	if state then
		for index, tabName in DETAIL_TABS do
			local active = detailTab == tabName
			local tab = plaqueTab(tabs, tabName, active, UDim2.fromOffset(80, touch(30)), function()
				detailTab = tabName
				render()
			end)
			tab.Position = UDim2.fromOffset((index - 1) * 85, 0)
		end
		if detailTab == "Gear" then
			renderGearTab(content, hero, state)
		elseif detailTab == "Star Up" then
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
	renderAscendPanel(info, hero, state)
end

-- View 3: Archive --------------------------------------------------------------------------------

local ARCHIVE_COLUMNS = 5
local ARCHIVE_CELL = Vector2.new(108, 184)
local ARCHIVE_GAP = Vector2.new(7, 10)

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

label(archiveInner, "Hero Archive  名冊", {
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
	PlaceholderColor3 = UITheme.textOn("parchment", "soft"),
	Text = "",
	FontFace = SANS,
	TextSize = 15,
	TextColor3 = UITheme.textOn("parchment"),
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

-- 經脈 Meridians: the bonus so far and the next acupoint, with the button that opens it for Coins.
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
	meridianLabel.Text = `經脈 {MeridianConfig.describe(opened)}{if nextPoint then `. Next: {nextPoint}` else ""}`
	if not cost then
		meridianButton.Text = "Every acupoint open"
		return
	end
	local needed = MeridianConfig.stageNeeded(point)
	local cleared = player:GetAttribute(StorylineConfig.STAGE_ATTRIBUTE)
	if needed > 0 and not (typeof(cleared) == "number" and cleared >= needed) then
		meridianButton.Text = `Opens after stage {needed}`
	else
		meridianButton.Text = `Open · {formatNumber(cost)} Coins`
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
		then `靈獸 {beast.hanzi} {BeastConfig.describe(index, level)}`
		else `靈獸 No spirit beast. Bond {level} / {BeastConfig.MAX_LEVEL}.`
	beastSwapButton.Text = if nextBeast == 0
		then `Stage {first.stage}`
		elseif beast and nextBeast ~= index then "Change"
		elseif beast then "Only one"
		else "Bring out"
	local cost = BeastConfig.cost(level + 1)
	if not cost then
		beastFeedButton.Text = "Bond complete"
		return
	end
	local needed = BeastConfig.stageNeeded(level + 1)
	if not beast then
		beastFeedButton.Text = "Feed"
	elseif needed > 0 and not (typeof(cleared) == "number" and cleared >= needed) then
		beastFeedButton.Text = `Opens after stage {needed}`
	else
		beastFeedButton.Text = `Feed · {formatNumber(cost)} Coins`
	end
end

local function renderArchive()
	clear(archiveGrid)
	clear(archiveFooter)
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
			local cell = new("TextButton", {
				Text = "",
				AutoButtonColor = false,
				BackgroundColor3 = if state then C.Parchment else C.LacquerSoft,
				BorderSizePixel = 0,
				LayoutOrder = order,
			}, archiveGrid)
			corner(cell, 6)
			stroke(cell, if state then C.Gold else C.Gold:Lerp(C.Lacquer, 0.6), 1.5, 0)
			local stage = frame(cell, {
				Position = UDim2.fromOffset(4, 4),
				Size = UDim2.new(1, -8, 0, 124),
				BackgroundColor3 = C.Lacquer,
				ClipsDescendants = true,
			})
			corner(stage, 6)
			if state then
				inkWash(stage, hero.faction, false)
			end
			local figure = buildFigure(shown, { silhouette = state == nil })
			figure.AnchorPoint = Vector2.new(0.5, 1)
			figure.Position = UDim2.new(0.5, 0, 1, 6)
			figure.Size = UDim2.fromOffset(116, 116)
			figure.ZIndex = 2
			figure.Parent = stage
			label(cell, if state then shown.name else "???", {
				Position = UDim2.fromOffset(4, 130),
				Size = UDim2.new(1, -8, 0, 20),
				TextXAlignment = Enum.TextXAlignment.Center,
				FontFace = SERIF_BOLD,
				TextSize = 15,
				TextTruncate = Enum.TextTruncate.AtEnd,
				TextWrapped = false,
			}, if state then "parchment" else "dark", if state then "base" else "soft")
			local seal = factionSeal(cell, hero.faction, 24, state == nil)
			seal.AnchorPoint = Vector2.new(0.5, 0)
			seal.Position = UDim2.new(0.5, 0, 0, 154)
			cell.Activated:Connect(function()
				openDetail(hero.id)
			end)
		end
	end

	for index, factionId in HeroRoster.FactionOrder do
		local faction = HeroRoster.Factions[factionId]
		local have, count = 0, 0
		for _, hero in roster do
			if hero.faction == factionId then
				count += 1
				if getHeroState(hero.id) then
					have += 1
				end
			end
		end
		-- Phone: two rows of chips with the next-chest line under them.
		local narrow = Viewport.isPhone()
		local perRow = if narrow then 3 else #HeroRoster.FactionOrder
		local chip = frame(archiveFooter, {
			Position = UDim2.fromOffset(((index - 1) % perRow) * 160, 10 + ((index - 1) // perRow) * 48),
			Size = UDim2.fromOffset(150, 40),
			BackgroundColor3 = C.Lacquer,
		})
		corner(chip, 6)
		stroke(chip, sectColor(factionId), 2, 0)
		local seal = factionSeal(chip, factionId, 30)
		seal.Position = UDim2.fromOffset(5, 5)
		label(chip, `{faction.short}  {have}/{count}`, {
			Position = UDim2.fromOffset(42, 0),
			Size = UDim2.new(1, -46, 1, 0),
			FontFace = NUMBERS,
			TextSize = TS.Small,
		}, "dark")
	end
	-- 英雄譜 Collection bonus, then the next chest.
	local reward = CollectionConfig.describe(owned)
		.. (
			if nextMilestone
				then ` Next chest at {nextMilestone.owned}: {formatNumber(nextMilestone.gold)} Coins, {nextMilestone.gems} Jade Gems, {nextMilestone.shards} shards`
				else " Every Archive chest claimed."
		)
	local narrow = Viewport.isPhone()
	label(archiveFooter, reward, {
		Position = if narrow then UDim2.fromOffset(0, 108) else UDim2.fromOffset(650, 4),
		Size = if narrow then UDim2.new(1, 0, 0, 36) else UDim2.new(1, -650, 1, -8),
		TextSize = TS.Caption,
	}, "dark")
end

archiveSearchBox:GetPropertyChangedSignal("Text"):Connect(function()
	archiveSearch = archiveSearchBox.Text
	if view == "archive" then
		renderArchive()
	end
end)

-- Rendering and open/close -----------------------------------------------------------------------

local TITLES = { lineup = "GENERALS / HEROES", detail = "HERO DETAIL", archive = "ARCHIVE" }

-- Phone layout: the panel becomes a 648px column inside the sheet, which is the only thing that scrolls.
-- Lineup: the formation board on top, the whole roster (two columns of cards, as tall as it needs) below it.
-- Detail: the hero stage over the info page. Archive: one narrow page, five portraits to a row.
-- Every static button is given its phone size here; the rebuilt ones use touch() where they are made.
local PHONE_WIDTH = 648
local SECTION_HEIGHT = 544
local SECTION_GAP = 12
local PHONE_TAB_LIFT = Viewport.TOUCH_MIN - 34

local function archiveGridHeight(): number
	local rows = math.ceil(#AwakenUI.roster() / ARCHIVE_COLUMNS)
	return rows * (ARCHIVE_CELL.Y + ARCHIVE_GAP.Y) - ARCHIVE_GAP.Y
end

local function layoutPanel(): Vector2
	local stacked = Viewport.isPhone()
	local size = PANEL_SIZE
	local second = SECTION_GAP * 2 + SECTION_HEIGHT

	-- Header and bonds popup.
	walletLabel.Visible = not stacked
	backButton.Size = UDim2.fromOffset(96, if stacked then Viewport.TOUCH_MIN else 34)
	backButton.Position = UDim2.fromOffset(12, if stacked then 4 else 9)
	bondsClose.Size = if stacked
		then UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN)
		else UDim2.fromOffset(32, 32)
	bondsClose.Position = if stacked then UDim2.new(1, -Viewport.TOUCH_MIN - 2, 0, 1) else UDim2.new(1, -40, 0, 7)

	-- Lineup: taller team tabs above the board, a touch-height tool row and sect row above the roster.
	local lift = if stacked then PHONE_TAB_LIFT else 0
	local rowHeight = if stacked then Viewport.TOUCH_MIN else 34
	local rowTop = if stacked then 8 else 10
	teamTabs.Size = UDim2.new(1, 0, 0, 34 + lift)
	teamTabs.Position = UDim2.fromOffset(0, -lift)
	leftPanel.Position = if stacked
		then UDim2.fromOffset((PHONE_WIDTH - 476) / 2, SECTION_GAP + lift)
		else UDim2.fromOffset(14, SECTION_GAP)
	local rosterTop = second + lift
	local rosterHeight = PHONE_ROSTER_TOP + rosterFlowHeight() + 10
	rightPanel.Position = if stacked
		then UDim2.fromOffset((PHONE_WIDTH - 484) / 2, rosterTop)
		else UDim2.fromOffset(502, SECTION_GAP)
	rightPanel.Size = UDim2.fromOffset(484, if stacked then rosterHeight else SECTION_HEIGHT)
	rosterFlow.Size = UDim2.new(1, -16, 0, rosterFlowHeight())
	searchStrip.Size = UDim2.fromOffset(144, rowHeight)
	searchStrip.Position = UDim2.fromOffset(10, rowTop)
	ownedPill.Size = UDim2.fromOffset(98, rowHeight)
	ownedPill.Position = UDim2.fromOffset(160, rowTop)
	archiveButton.Size = UDim2.fromOffset(88, rowHeight)
	archiveButton.Position = UDim2.fromOffset(264, rowTop)
	recruitButton.Size = UDim2.fromOffset(116, rowHeight)
	recruitButton.Position = UDim2.fromOffset(358, rowTop)
	factionPills.Size = UDim2.new(1, -20, 0, if stacked then Viewport.TOUCH_MIN else 36)
	factionPills.Position = UDim2.fromOffset(10, if stacked then 60 else 52)

	-- Detail.
	local stage = detailView:FindFirstChild("Stage")
	if stage and stage:IsA("GuiObject") then
		stage.Position = if stacked
			then UDim2.fromOffset((PHONE_WIDTH - 330) / 2, SECTION_GAP)
			else UDim2.fromOffset(14, SECTION_GAP)
	end
	local info = detailView:FindFirstChild("Info")
	if info and info:IsA("GuiObject") then
		info.Position = if stacked
			then UDim2.fromOffset((PHONE_WIDTH - 630) / 2, second)
			else UDim2.fromOffset(356, SECTION_GAP)
	end

	-- Archive: on a phone the progress track and chest drop to a second row and the footer stacks.
	local archiveWidth = if stacked then PHONE_WIDTH - 28 else 972
	local gridTop = if stacked then 116 else 60
	-- The Meridians row sits between the grid and the footer.
	local meridianHeight = if stacked then Viewport.TOUCH_MIN else 36
	-- The Spirit Beast row sits above it, at the same height.
	local rowsHeight = 2 * (meridianHeight + 8)
	local gridHeight = if stacked then archiveGridHeight() else 380 - rowsHeight
	local footerHeight = if stacked then 148 else 72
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
			height = SECTION_GAP * 2 + archiveHeight
		elseif view == "detail" then
			-- The extra gaps leave room for the taller tabs and Unlock / Recruit box at the foot of the info page.
			height = SECTION_GAP * 6 + SECTION_HEIGHT * 2
		else
			height = rosterTop + rosterHeight + SECTION_GAP
		end
		size = Vector2.new(PHONE_WIDTH, HEADER_HEIGHT + height)
	end
	panel.Size = UDim2.fromOffset(size.X, size.Y)
	return size
end

local sheet = PhoneSheet.attach({
	panel = panel,
	designSize = PANEL_SIZE,
	title = "Heroes",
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

render = function()
	if not isOpen then
		return
	end
	titleLabel.Text = TITLES[view] or TITLES.lineup
	backButton.Visible = view ~= "lineup"
	lineupView.Visible = view == "lineup"
	detailView.Visible = view == "detail"
	archiveView.Visible = view == "archive"
	walletLabel.Text = walletText()
	if view == "detail" then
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
end

setOpen = function(open: boolean)
	if open == isOpen then
		return
	end
	isOpen = open
	if open then
		updateScale()
		view = "lineup"
		send(Actions.Sync)
		render()
	else
		bondsOverlay.Visible = false
	end
end

local camera = Workspace.CurrentCamera
if camera then
	camera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale)
end

local function onSync(nextSnapshot: Snapshot, notice: Notice?)
	snapshot = nextSnapshot
	if selectedHeroId and view == "detail" and not HeroRoster.getHero(selectedHeroId) then
		view = "lineup"
	end
	render()
	if notice and isOpen then
		showNotice(notice)
	end
end

GearPanel.onChanged(function()
	if isOpen and view == "detail" and detailTab == "Gear" then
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
		storyCoins = economy.coins
		storyGems = economy.gems
		if isOpen then
			walletLabel.Text = walletText()
		end
	end)
	task.wait(2)
	economySync:FireServer()
end)

PanelRouter.register(PANEL_NAME, {
	roots = { backdrop, panel },
	close = { closeButton, backdrop },
	onOpen = function()
		setOpen(true)
	end,
	onClose = function()
		setOpen(false)
	end,
})

task.spawn(function()
	local syncRemote = HeroLineupRemotes.getRemote(HeroLineupRemotes.SYNC)
	syncRemote.OnClientEvent:Connect(onSync)
	actionRemote = HeroLineupRemotes.getRemote(HeroLineupRemotes.ACTION)
	send(Actions.Sync)
end)
