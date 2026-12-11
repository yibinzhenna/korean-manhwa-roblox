--!strict

--[[
	Murim Arena: the full-screen 5v5 idle battle courtyard.
	Renders server battle events from BattleRemotes; owns no game state of its own.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local UITheme = require(ReplicatedStorage.Shared.UITheme)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local SectHubConfig = require(ReplicatedStorage.Shared.SectHubConfig)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local AudioConfig = require(ReplicatedStorage.AudioConfig)
local BattleConfig = require(ReplicatedStorage.BattleConfig)
local BattleRemotes = require(ReplicatedStorage.BattleRemotes)
local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
local HeroSpriteAssets = require(ReplicatedStorage.HeroSpriteAssets)
local CombatFeel = require(ReplicatedStorage.Shared.CombatFeel)
local Techniques = require(ReplicatedStorage.Shared.Techniques)

script.Parent:WaitForChild("CombatVFX") -- sibling modules may be cloned after this script starts
local CombatVFX = require(script.Parent.CombatVFX)
script.Parent:WaitForChild("CombatFeelFX")
local CombatFeelFX = require(script.Parent.CombatFeelFX)
script.Parent:WaitForChild("ArenaScenery")
local ArenaScenery = require(script.Parent.ArenaScenery)

type UnitSnapshot = BattleRemotes.UnitSnapshot
type DialogueLine = BattleConfig.DialogueLine

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

-- Palette -------------------------------------------------------------------------------------------

local function hex(value: string): Color3
	return Color3.fromHex(value)
end

local C = {
	FloorA = UITheme.Colors.StoneLight,
	FloorB = UITheme.Colors.StoneDark,
	Grout = UITheme.Colors.StoneGrout,
	Step = hex("#A48B66"),
	Wall = hex("#5B1812"),
	WallDark = hex("#3E120E"),
	Shoji = hex("#F1E3C3"),
	Lattice = hex("#6B3A22"),
	Parchment = UITheme.Colors.Parchment,
	ParchmentDeep = UITheme.Colors.ParchmentDeep,
	Espresso = UITheme.Colors.Lacquer,
	Trim = UITheme.Colors.GoldMuted,
	Crimson = UITheme.Colors.CinnabarBright,
	CrimsonDeep = UITheme.Colors.Cinnabar,
	Cream = UITheme.Colors.Text,
	Ink = UITheme.Colors.Ink,
	HpAlly = hex("#5DAE4B"),
	HpEnemy = hex("#C23B2E"),
	BarBack = hex("#2A1710"),
	Coin = hex("#E0B04A"),
	Jade = UITheme.Colors.Jade,
	Skin = hex("#E9C9A1"),
	Hair = hex("#231814"),
	Steel = hex("#D8DCE0"),
	Wood = hex("#6B4A2E"),
	Crit = hex("#FFD44D"),
	Heal = hex("#8FE0A4"),
}

local FACTIONS: { [string]: { robe: Color3, trim: Color3 } } = {
	crimson = { robe = hex("#9E2B22"), trim = hex("#E3B65C") },
	azure = { robe = hex("#2F5A8A"), trim = hex("#E6D7B0") },
	jade = { robe = hex("#3F7F62"), trim = hex("#E6D7B0") },
	gold = { robe = hex("#B8873A"), trim = hex("#5B1812") },
	bandit = { robe = hex("#6B4A2E"), trim = hex("#2A1E18") },
	ink = { robe = hex("#2E2622"), trim = hex("#8E2A20") },
	blood = { robe = hex("#7A1F1A"), trim = hex("#1E1210") },
	violet = { robe = hex("#5A3A6E"), trim = hex("#D9B76A") },
}

local TITLE_FONT = UITheme.Faces.Title
local BOLD_FONT = UITheme.Faces.Button
local BODY_FONT = UITheme.Faces.Body
local NUMBER_FONT = UITheme.Faces.Numbers
local TextSize = UITheme.TextSize

local REF_HEIGHT = 720
local MIN_WIDTH = 1280

-- Instance helpers ----------------------------------------------------------------------------------

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local instance = Instance.new(className :: any)
	for key, value in props do
		(instance :: any)[key] = value
	end
	if parent then
		instance.Parent = parent
	end
	return instance
end

local function frame(parent: Instance, size: UDim2, position: UDim2, color: Color3?, z: number?): Frame
	return make("Frame", {
		Size = size,
		Position = position,
		BackgroundColor3 = color or C.Parchment,
		BackgroundTransparency = if color then 0 else 1,
		BorderSizePixel = 0,
		ZIndex = z or 1,
	}, parent)
end

local function round(parent: Instance, radius: number?)
	make("UICorner", { CornerRadius = if radius then UDim.new(0, radius) else UDim.new(0.5, 0) }, parent)
end

local function stroke(parent: Instance, color: Color3, thickness: number, transparency: number?): UIStroke
	return make("UIStroke", {
		Color = color,
		Thickness = thickness,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, parent)
end

local function label(
	parent: Instance,
	text: string,
	size: UDim2,
	position: UDim2,
	textSize: number,
	color: Color3,
	font: Font?,
	z: number?
): TextLabel
	return make("TextLabel", {
		Text = text,
		Size = size,
		Position = position,
		BackgroundTransparency = 1,
		TextSize = textSize,
		TextColor3 = color,
		FontFace = font or BOLD_FONT,
		ZIndex = z or 1,
		TextScaled = false,
	}, parent)
end

local function outline(textLabel: TextLabel, color: Color3?)
	textLabel.TextStrokeColor3 = color or C.Espresso
	textLabel.TextStrokeTransparency = 0.15
end

local function tween(instance: Instance, seconds: number, goals: { [string]: any }, style: Enum.EasingStyle?): Tween
	local t = TweenService:Create(
		instance,
		TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		goals
	)
	t:Play()
	return t
end

local function formatNumber(value: number): string
	local n = math.floor(value)
	if n >= 1e6 then
		return string.format("%.1fM", n / 1e6)
	elseif n >= 1e4 then
		return string.format("%.1fK", n / 1e3)
	end
	local text = tostring(n)
	local formatted = text:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (formatted:gsub("^,", ""))
end

-- Player shell: no avatar, locked camera, no CoreGui clutter -------------------------------------------

player:SetAttribute("MurimArenaActive", true)

for _, coreType in
	{
		Enum.CoreGuiType.PlayerList,
		Enum.CoreGuiType.Chat,
		Enum.CoreGuiType.Backpack,
		Enum.CoreGuiType.Health,
		Enum.CoreGuiType.EmotesMenu,
	}
do
	pcall(function()
		StarterGui:SetCoreGuiEnabled(coreType, false)
	end)
end

-- The HUD is composed for landscape; a portrait phone has no room for the bottom bar, so hold the screen in
-- landscape (either way up).
pcall(function(): any
	playerGui.ScreenOrientation = Enum.ScreenOrientation.LandscapeSensor
	return nil
end)

-- Two views share this screen (see SectHubConfig): the walkable sect courtyard, where the camera follows the
-- avatar and the mobile thumbstick shows, and the full-screen arena, a 2D idle battle with a locked camera
-- and no character to steer, where the thumbstick would only cover the HUD's bottom corner.

task.spawn(function()
	for _ = 1, 10 do
		local ok = pcall(function()
			StarterGui:SetCore("ResetButtonCallback", false)
		end)
		if ok then
			return
		end
		task.wait(1)
	end
end)

local function lockCamera()
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	pcall(function(): any
		GuiService.TouchControlsEnabled = SectHubConfig.inHub(player)
		return nil
	end)
	if SectHubConfig.inHub(player) then
		camera.CameraType = Enum.CameraType.Custom
		camera.FieldOfView = SectHubConfig.CAMERA_FOV
		return
	end
	camera.CameraType = Enum.CameraType.Scriptable
	camera.FieldOfView = 50
	camera.CFrame = CFrame.lookAt(Vector3.new(0, 80, 0), Vector3.new(0, 80, -10))
end
lockCamera()
Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(lockCamera)

-- Root & scaling ------------------------------------------------------------------------------------

local gui: ScreenGui = make("ScreenGui", {
	Name = "MurimArena",
	-- Full bleed on purpose: the courtyard is painted under the notch and the home bar. Everything tappable
	-- is kept inside the safe area by layoutChrome (Viewport.insets / Viewport.topbar).
	ScreenInsets = Enum.ScreenInsets.None,
	ResetOnSpawn = false,
	DisplayOrder = 1,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
})

local root = frame(gui, UDim2.fromScale(1, 1), UDim2.new(), C.FloorA)
root.Name = "Root"
local rootScale: UIScale = make("UIScale", {}, root)

local function rescale()
	-- The whole screen (this ScreenGui is full bleed), not the camera's safe-area ViewportSize.
	local viewport = Viewport.size()
	local scale = math.clamp(viewport.Y / REF_HEIGHT, 0.6, 2)
	if viewport.X / scale < MIN_WIDTH then
		scale = viewport.X / MIN_WIDTH
	end
	rootScale.Scale = scale
	root.Size = UDim2.fromOffset(viewport.X / scale, viewport.Y / scale)
end

-- Courtyard backdrop --------------------------------------------------------------------------------

local WALL_HEIGHT = 0.36
local NAV_HEIGHT = 118

local BANNERS = {
	{ x = 0.25, color = FACTIONS.jade.robe, glyph = "武" },
	{ x = 0.75, color = FACTIONS.azure.robe, glyph = "義" },
	{ x = 0.17, color = hex("#B8873A"), glyph = "龍" },
	{ x = 0.83, color = FACTIONS.crimson.robe, glyph = "劍" },
}

local function buildBanner(parent: Instance, spec: { x: number, color: Color3, glyph: string })
	local banner = frame(parent, UDim2.fromOffset(46, 150), UDim2.new(spec.x, -23, 0, 20), spec.color, 3)
	banner.Name = "Banner"
	banner.ClipsDescendants = true
	stroke(banner, C.Trim, 1.5)
	local notch = frame(banner, UDim2.fromOffset(32, 32), UDim2.new(0.5, -16, 1, -14), C.Wall, 4)
	notch.Rotation = 45
	local seal = frame(banner, UDim2.fromOffset(40, 40), UDim2.new(0.5, -20, 0, 20), C.Cream, 4)
	round(seal)
	local glyph =
		label(seal, spec.glyph, UDim2.fromScale(1, 1), UDim2.new(), TextSize.HanziMin, C.Espresso, TITLE_FONT, 5)
	UITheme.applyHanzi(glyph, TextSize.HanziMin, true)
	local rod = frame(parent, UDim2.fromOffset(60, 6), UDim2.new(spec.x, -30, 0, 17), C.Trim, 4)
	round(rod, 3)
end

local scenery = ArenaScenery.build(root, WALL_HEIGHT)
do
	local hall = root:FindFirstChild("PalaceWall") :: Frame
	local banners = frame(hall, UDim2.fromScale(1, 1), UDim2.new(), nil, 7)
	banners.Name = "Banners"
	for _, spec in BANNERS do
		buildBanner(banners, spec)
	end
end

local field = frame(root, UDim2.new(1, 0, 1 - WALL_HEIGHT - 0.02, -NAV_HEIGHT), UDim2.fromScale(0, WALL_HEIGHT + 0.02))
field.Name = "Field"
field.ZIndex = 5

-- Everything built so far is the painted arena. In the sect courtyard it is hidden, so the HUD built below
-- sits over the 3D world; the fight goes on unseen.
local arenaLayers: { GuiObject } = {}
for _, child in root:GetChildren() do
	if child:IsA("GuiObject") and child.Name ~= "Sparkles" then
		table.insert(arenaLayers, child)
	end
end
local function showView()
	local arena = not SectHubConfig.inHub(player)
	root.BackgroundTransparency = if arena then 0 else 1
	for _, layer in arenaLayers do
		layer.Visible = arena
	end
	lockCamera()
end
player:GetAttributeChangedSignal(SectHubConfig.ATTRIBUTE):Connect(showView)
showView()

-- Warrior figures -----------------------------------------------------------------------------------

local FIG_W, FIG_H = 110, 150
CombatVFX.mount(field, FIG_H, root)
CombatFeelFX.mount(field, FIG_H, rootScale)

local function shade(color: Color3, amount: number): Color3
	return color:Lerp(Color3.new(0, 0, 0), amount)
end

type FigureSpec = { faction: string, weapon: string, isBoss: boolean, role: string?, id: string?, name: string? }

-- Uploaded pixel-art sprite standing on a soft ground shadow; nil when no sprite applies.
local function buildSpriteFigure(parent: Instance, spec: FigureSpec, flip: boolean): CanvasGroup?
	local sprite = HeroSpriteAssets.CreateHeroFigure(spec.id or spec.name, spec.faction, {
		flipX = flip,
		size = UDim2.fromOffset(FIG_H, FIG_H),
		position = UDim2.new(0.5, 0, 1, -4),
		zIndex = 3,
	})
	if not sprite then
		return nil
	end
	local figure: CanvasGroup = make("CanvasGroup", {
		Name = "Figure",
		Size = UDim2.fromOffset(FIG_H, FIG_H),
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	}, parent)
	local shadow = frame(figure, UDim2.fromOffset(78, 14), UDim2.new(0.5, 0, 1, -8), Color3.new(0, 0, 0), 2)
	shadow.Name = "GroundShadow"
	shadow.AnchorPoint = Vector2.new(0.5, 0.5)
	shadow.BackgroundTransparency = 0.72
	round(shadow)
	sprite.Parent = figure
	return figure
end

local function buildFigure(parent: Instance, spec: FigureSpec, flip: boolean): CanvasGroup
	local spriteFigure = buildSpriteFigure(parent, spec, flip)
	if spriteFigure then
		return spriteFigure
	end

	local palette = FACTIONS[spec.faction] or FACTIONS.jade
	local robe, trim = palette.robe, palette.trim
	local figure: CanvasGroup = make("CanvasGroup", {
		Name = "Figure",
		Size = UDim2.fromOffset(FIG_W, FIG_H),
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	}, parent)

	local z = 1
	local function part(
		x: number,
		y: number,
		w: number,
		h: number,
		color: Color3,
		corner: number?,
		rotation: number?
	): Frame
		z += 1
		local px = if flip then FIG_W - x - w else x
		local p = frame(figure, UDim2.fromOffset(w, h), UDim2.fromOffset(px + w / 2, y + h / 2), color, z)
		p.AnchorPoint = Vector2.new(0.5, 0.5)
		p.Rotation = if flip then -(rotation or 0) else (rotation or 0)
		if corner then
			round(p, if corner < 0 then nil else corner)
		end
		return p
	end

	local shadow = part(18, 136, 74, 14, Color3.new(0, 0, 0), -1)
	shadow.BackgroundTransparency = 0.7

	local weapon = spec.weapon
	-- Long weapons sit behind the body.
	if weapon == "spear" or weapon == "guandao" or weapon == "staff" then
		local shaft = part(80, 18, 5, 120, C.Wood, 2, 8)
		shaft.Name = "Shaft"
		if weapon == "spear" then
			part(84, 6, 8, 20, C.Steel, 3, 8)
			part(84, 26, 9, 7, C.Crimson, 3, 8)
		elseif weapon == "guandao" then
			part(84, 2, 16, 32, C.Steel, 8, 8)
			part(82, 32, 12, 5, C.Trim, 2, 8)
		else
			part(81, 12, 14, 14, C.Trim, -1)
		end
	end

	part(36, 130, 16, 10, C.Hair, 4)
	part(58, 130, 16, 10, C.Hair, 4)
	part(30, 92, 50, 42, robe, 6)
	part(51, 92, 8, 42, trim, 2)
	part(26, 62, 12, 30, shade(robe, 0.25), 5)
	part(34, 58, 42, 38, shade(robe, 0.12), 8)
	part(48, 54, 14, 14, trim, 2, 45)
	part(30, 89, 50, 7, trim, 2)

	local isMonk = weapon == "fists"
	local isElder = spec.role == "support" or (spec.id ~= nil and string.find(spec.id, "elder") ~= nil)
	local skin = if spec.faction == "violet" or spec.faction == "blood" then hex("#DCC3AE") else C.Skin

	part(37, 25, 34, 34, skin, -1)
	if isMonk then
		for i = 0, 4 do
			part(38 + i * 7, 66 + i * 4, 6, 6, C.Wood, -1)
		end
	else
		local hair = if isElder then hex("#D4CDBF") else C.Hair
		part(35, 21, 38, 20, hair, 12)
		part(48, 10, 13, 13, hair, -1)
		part(46, 15, 17, 3, trim, 1)
		if isElder then
			part(46, 52, 16, 16, hair, 6)
		end
	end
	part(59, 40, 3, 4, C.Ink, 1)
	part(65, 40, 3, 4, C.Ink, 1)
	if spec.isBoss then
		part(35, 30, 38, 5, C.Trim, 2)
		part(51, 26, 6, 9, C.Crimson, 2)
	end

	part(72, 62, 12, 30, shade(robe, 0.2), 5)

	if weapon == "sword" or weapon == "saber" then
		local width = if weapon == "saber" then 9 else 5
		part(82, 34, width, 56, C.Steel, if weapon == "saber" then 4 else 2, 22)
		part(72, 84, 18, 4, C.Trim, 2, 22)
	elseif weapon == "bow" then
		local holder = part(80, 36, 18, 84, Color3.new(), nil)
		holder.BackgroundTransparency = 1
		holder.ClipsDescendants = true
		local arc = frame(holder, UDim2.fromOffset(36, 84), UDim2.fromOffset(if flip then 0 else -18, 0), nil, z + 1)
		round(arc)
		stroke(arc, C.Wood, 4)
		local bowString =
			frame(holder, UDim2.fromOffset(1, 84), UDim2.fromOffset(if flip then 17 else 0, 0), C.Cream, z + 1)
		bowString.BackgroundTransparency = 0.2
	elseif weapon == "fan" then
		local fan = part(74, 64, 26, 26, C.Cream, 4, 45)
		stroke(fan, trim, 2)
	end

	local handSize = if isMonk then 16 else 12
	local hand = part(84 - handSize / 2 - 2, 90 - handSize / 2, handSize, handSize, if isMonk then C.Trim else skin, -1)
	hand.Name = "Hand"
	return figure
end

-- Unit views ----------------------------------------------------------------------------------------

type UnitView = {
	snapshot: UnitSnapshot,
	container: Frame,
	figure: CanvasGroup,
	scale: UIScale,
	hpFill: Frame,
	-- Inner Energy (內力) meter; only heroes with a signature technique have one.
	energyFill: Frame?,
	-- Bosses: true while gathering force (the telegraph is up).
	charging: boolean,
	home: UDim2,
	hp: number,
	alive: boolean,
}

local ALLY_SLOTS = {
	Vector2.new(0.33, 0.55),
	Vector2.new(0.33, 0.9),
	Vector2.new(0.18, 0.38),
	Vector2.new(0.18, 0.72),
	Vector2.new(0.08, 1.0),
}

local views: { [string]: UnitView } = {}

local function slotPosition(side: string, slot: number): Vector2
	local spot = ALLY_SLOTS[math.clamp(slot, 1, #ALLY_SLOTS)]
	if side == "enemy" then
		return Vector2.new(1 - spot.X, spot.Y)
	end
	return spot
end

local function clearField()
	for _, view in views do
		view.container:Destroy()
	end
	table.clear(views)
end

-- Jade while it fills, gold when the technique is ready. `ratio` comes off the wire, so it is clamped.
local function setEnergy(view: UnitView, ratio: unknown)
	local fill = view.energyFill
	if not fill or type(ratio) ~= "number" or ratio ~= ratio then
		return
	end
	local share = math.clamp(ratio, 0, 1)
	tween(fill, 0.2, { Size = UDim2.fromScale(share, 1) })
	if not view.charging then
		fill.BackgroundColor3 = if share >= 1 then UITheme.Colors.Gold else C.Jade
	end
end

-- A boss starts or stops gathering force: the telegraph names its technique from the client's own table.
-- `turns` comes off the wire; anything but a positive number means "not charging".
local function setCharging(view: UnitView, turns: unknown)
	local charging = type(turns) == "number" and turns > 0 and view.alive and view.snapshot.isBoss
	if charging == view.charging then
		return
	end
	view.charging = charging
	local technique = Techniques.get(view.snapshot.techniqueId, true)
	if charging and technique then
		CombatFeelFX.telegraph(technique, view.energyFill)
	else
		CombatFeelFX.telegraph(nil)
	end
end

local function spawnUnit(snapshot: UnitSnapshot)
	local spot = slotPosition(snapshot.side, snapshot.slot)
	local home = UDim2.fromScale(spot.X, spot.Y)
	local container = frame(field, UDim2.fromOffset(FIG_W, FIG_H + 26), home)
	container.Name = snapshot.uid
	container.AnchorPoint = Vector2.new(0.5, 1)
	container.ZIndex = 10 + math.floor(spot.Y * 100)
	local scale: UIScale =
		make("UIScale", { Scale = (if snapshot.isBoss then 1.3 else 1) * (0.9 + 0.12 * spot.Y) }, container)

	if snapshot.isBoss then
		local aura = frame(container, UDim2.fromOffset(96, 26), UDim2.new(0.5, -48, 1, -22))
		round(aura)
		local ring = stroke(aura, C.Trim, 2, 0.3)
		TweenService:Create(
			ring,
			TweenInfo.new(1.4, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
			{ Transparency = 0.8 }
		):Play()
	end

	local figure = buildFigure(container, {
		faction = snapshot.faction,
		weapon = snapshot.weapon,
		isBoss = snapshot.isBoss,
		id = snapshot.name:lower(),
		name = snapshot.name,
	}, snapshot.side == "enemy")

	local bar = frame(container, UDim2.fromOffset(66, 8), UDim2.new(0.5, -33, 0, 8), C.BarBack, 2)
	round(bar, 3)
	stroke(bar, C.Espresso, 1)
	local hpFill = frame(
		bar,
		UDim2.fromScale(math.clamp(snapshot.hp / snapshot.maxHp, 0, 1), 1),
		UDim2.new(),
		if snapshot.side == "ally" then C.HpAlly else C.HpEnemy,
		3
	)
	round(hpFill, 3)

	local energyFill: Frame? = nil
	if snapshot.energy then
		local height = CombatFeel.meterHeight(rootScale.Scale * scale.Scale)
		local meter = frame(container, UDim2.fromOffset(66, height), UDim2.new(0.5, -33, 0, 18), C.BarBack, 2)
		meter.Name = "InnerEnergy"
		round(meter, 2)
		stroke(meter, C.Espresso, 1)
		local fill = frame(meter, UDim2.fromScale(0, 1), UDim2.new(), C.Jade, 3)
		fill.Name = "Fill"
		round(fill, 2)
		energyFill = fill
	end

	if snapshot.isBoss then
		local tag = frame(container, UDim2.fromOffset(44, 16), UDim2.new(0.5, -22, 0, -12), C.Crimson, 4)
		round(tag)
		stroke(tag, C.Trim, 1.5)
		label(tag, "BOSS", UDim2.fromScale(1, 1), UDim2.new(), 15, C.Cream, BOLD_FONT, 5)
	end

	views[snapshot.uid] = {
		snapshot = snapshot,
		container = container,
		figure = figure,
		scale = scale,
		hpFill = hpFill,
		energyFill = energyFill,
		charging = false,
		home = home,
		hp = snapshot.hp,
		alive = snapshot.hp > 0,
	}
	setEnergy(views[snapshot.uid], snapshot.energy)
	setCharging(views[snapshot.uid], snapshot.charging)
	if snapshot.hp <= 0 then
		-- Already fallen (mid-battle resync): the view is kept for the HP totals, the body is not drawn.
		container:Destroy()
	end
end

-- Top HUD -------------------------------------------------------------------------------------------

local BADGE_MIN_X = 140
local playerBadge = frame(root, UDim2.fromOffset(280, 92), UDim2.fromOffset(BADGE_MIN_X, 12))
playerBadge.Name = "PlayerBadge"
playerBadge.ZIndex = 30
do
	-- Carved wooden name-board: dark rosewood, brass edge, an incised inner line and two brass nails.
	local board = frame(playerBadge, UDim2.new(1, 14, 1, 14), UDim2.fromOffset(-8, -6), Color3.new(1, 1, 1), 30)
	board.Name = "NameBoard"
	round(board, 8)
	stroke(board, C.Trim, 2)
	make("UIGradient", { Rotation = 90, Color = ColorSequence.new(hex("#5A2F1E"), hex("#34180F")) }, board)
	local groove = frame(board, UDim2.new(1, -10, 1, -10), UDim2.fromOffset(5, 5), nil, 30)
	round(groove, 5)
	stroke(groove, C.Espresso, 1.5, 0.3)
	for _, x in { 0, 1 } do
		local nail = frame(board, UDim2.fromOffset(6, 6), UDim2.new(x, if x == 0 then 9 else -15, 1, -15), C.Trim, 31)
		round(nail)
	end
end

-- HUD chrome is drawn in arena units; on a phone each piece carries the inverse of the arena scale so its
-- text renders at its design size, and layoutChrome (below the bottom nav) re-arranges the pieces to fit.
local chromeScales: { UIScale } = {}
local function chrome(piece: GuiObject)
	table.insert(chromeScales, make("UIScale", {}, piece))
end
chrome(playerBadge)

local avatarRing = frame(playerBadge, UDim2.fromOffset(64, 64), UDim2.new(), C.Espresso, 31)
round(avatarRing)
stroke(avatarRing, C.Jade, 4)
do
	local rim = frame(avatarRing, UDim2.new(1, 12, 1, 12), UDim2.fromOffset(-6, -6), nil, 31)
	round(rim)
	stroke(rim, hex("#BFEBD3"), 1.5, 0.25)
end
local avatar: ImageLabel = make("ImageLabel", {
	Size = UDim2.new(1, -6, 1, -6),
	Position = UDim2.fromOffset(3, 3),
	BackgroundTransparency = 1,
	ZIndex = 32,
}, avatarRing)
round(avatar)
task.spawn(function()
	local ok, image = pcall(function()
		return Players:GetUserThumbnailAsync(player.UserId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size100x100)
	end)
	if ok then
		avatar.Image = image
	end
end)

local nameLabel = label(
	playerBadge,
	player.DisplayName,
	UDim2.fromOffset(220, 24),
	UDim2.fromOffset(74, 0),
	TextSize.PlayerName,
	C.Cream,
	BOLD_FONT,
	31
)
nameLabel.TextXAlignment = Enum.TextXAlignment.Left
outline(nameLabel)

local cpBar = frame(playerBadge, UDim2.fromOffset(190, 30), UDim2.fromOffset(74, 28), C.Crimson, 31)
round(cpBar)
stroke(cpBar, C.Trim, 1.5)
local cpSeal = frame(cpBar, UDim2.fromOffset(36, 36), UDim2.new(0, -6, 0.5, -18), C.Espresso, 32)
round(cpSeal)
stroke(cpSeal, C.Trim, 1.5)
label(cpSeal, "CP", UDim2.fromScale(1, 1), UDim2.new(), 15, C.Trim, BOLD_FONT, 33)
local cpValue =
	label(cpBar, "0", UDim2.new(1, -36, 1, 0), UDim2.fromOffset(32, 0), TextSize.CP, C.Cream, NUMBER_FONT, 32)
outline(cpValue)

local ribbon = frame(playerBadge, UDim2.fromOffset(264, 26), UDim2.fromOffset(4, 70), C.Parchment, 31)
ribbon.Name = "Ribbon"
round(ribbon, 4)
stroke(ribbon, C.Espresso, 1.5)
local ribbonText = label(
	ribbon,
	"Lv 1 · Wandering Blade",
	UDim2.fromScale(1, 1),
	UDim2.new(),
	TextSize.LevelLine,
	C.Espresso,
	BOLD_FONT,
	32
)
local xpTrack = frame(ribbon, UDim2.new(1, -8, 0, 2), UDim2.new(0, 4, 1, -3), C.ParchmentDeep, 32)
local xpFill = frame(xpTrack, UDim2.fromScale(0, 1), UDim2.new(), C.Jade, 33)

local RANK_TITLES = {
	{ level = 20, title = "Murim Overlord" },
	{ level = 15, title = "Martial Lord" },
	{ level = 10, title = "Sect Champion" },
	{ level = 5, title = "Sworn Blade" },
	{ level = 1, title = "Wandering Blade" },
}

local function rankTitle(level: number): string
	for _, rank in RANK_TITLES do
		if level >= rank.level then
			return rank.title
		end
	end
	return RANK_TITLES[#RANK_TITLES].title
end

-- Currency pills

local wallet = frame(root, UDim2.fromOffset(440, 40), UDim2.new(1, -14, 0, 14))
chrome(wallet)
wallet.Name = "Wallet"
wallet.AnchorPoint = Vector2.new(1, 0)
wallet.ZIndex = 30
local walletPills: { Frame } = {}
local walletList: UIListLayout = make("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	HorizontalAlignment = Enum.HorizontalAlignment.Right,
	Padding = UDim.new(0, 14),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, wallet)

local function coinIcon(parent: Instance, z: number)
	local coin = frame(parent, UDim2.fromOffset(30, 30), UDim2.new(0, -12, 0.5, -15), C.Coin, z)
	round(coin)
	stroke(coin, C.Espresso, 2)
	local hole = frame(coin, UDim2.fromOffset(9, 9), UDim2.new(0.5, -4.5, 0.5, -4.5), C.Espresso, z + 1)
	round(hole, 1)
end

local function jadeIcon(parent: Instance, z: number)
	local gem = frame(parent, UDim2.fromOffset(22, 22), UDim2.new(0, -8, 0.5, -11), C.Jade, z)
	gem.Rotation = 45
	round(gem, 4)
	stroke(gem, C.Espresso, 2)
	frame(gem, UDim2.fromOffset(6, 6), UDim2.fromOffset(4, 4), hex("#BFEBD3"), z + 1)
end

local function scrollIcon(parent: Instance, z: number)
	local paper = frame(parent, UDim2.fromOffset(22, 26), UDim2.new(0, -8, 0.5, -13), C.Parchment, z)
	stroke(paper, C.Espresso, 1.5)
	for _, y in { -3, 23 } do
		local rod = frame(paper, UDim2.fromOffset(28, 6), UDim2.fromOffset(-3, y), C.Wood, z + 1)
		round(rod, 3)
	end
	frame(paper, UDim2.fromOffset(12, 2), UDim2.fromOffset(5, 9), C.Crimson, z + 1)
	frame(paper, UDim2.fromOffset(12, 2), UDim2.fromOffset(5, 14), C.Crimson, z + 1)
end

local function currencyPill(order: number, icon: (Instance, number) -> ()): TextLabel
	local pill = frame(wallet, UDim2.fromOffset(132, 36), UDim2.new(), C.Espresso, 31)
	pill.LayoutOrder = order
	table.insert(walletPills, pill)
	pill.BackgroundColor3 = Color3.new(1, 1, 1)
	round(pill, 8)
	stroke(pill, C.Trim, 2)
	-- Black lacquer with a wet highlight along the top edge.
	make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, hex("#5C3A30")),
			ColorSequenceKeypoint.new(0.22, hex("#2A1512")),
			ColorSequenceKeypoint.new(1, hex("#160B0A")),
		}),
	}, pill)
	icon(pill, 32)
	local value =
		label(pill, "0", UDim2.new(1, -36, 1, 0), UDim2.fromOffset(24, 0), TextSize.Currency, C.Cream, NUMBER_FONT, 32)
	value.TextXAlignment = Enum.TextXAlignment.Right
	return value
end

local goldValue = currencyPill(1, coinIcon)
local gemValue = currencyPill(2, jadeIcon)
local scrollValue = currencyPill(3, scrollIcon)

-- Stage panel (idle) / VS header (story)

local stagePanel = frame(root, UDim2.fromOffset(400, 176), UDim2.new(0.5, 0, 0, 8))
chrome(stagePanel)
stagePanel.AnchorPoint = Vector2.new(0.5, 0)
stagePanel.Name = "StagePanel"
stagePanel.ZIndex = 30

local idleHeader: CanvasGroup = make("CanvasGroup", {
	Size = UDim2.fromScale(1, 1),
	BackgroundTransparency = 1,
	ZIndex = 31,
}, stagePanel)
local vsHeader: CanvasGroup = make("CanvasGroup", {
	Size = UDim2.fromScale(1, 1),
	BackgroundTransparency = 1,
	GroupTransparency = 1,
	Visible = false,
	ZIndex = 31,
}, stagePanel)

local plaque = frame(idleHeader, UDim2.fromOffset(240, 40), UDim2.new(0.5, -120, 0, 2), C.Crimson, 2)
round(plaque, 6)
stroke(plaque, C.Trim, 2)
make("UIGradient", { Rotation = 90, Color = ColorSequence.new(Color3.new(1, 1, 1), hex("#B8B8B8")) }, plaque)
do
	local rod = frame(idleHeader, UDim2.fromOffset(264, 6), UDim2.new(0.5, -132, 0, 0), C.Trim, 3)
	round(rod, 3)
	stroke(rod, C.Espresso, 1)
	for _, side in { -1, 1 } do
		local cord = frame(idleHeader, UDim2.fromOffset(2, 26), UDim2.new(0.5, side * 126 - 1, 0, 6), C.Trim, 3)
		cord.Name = "Cord"
		local knot = frame(idleHeader, UDim2.fromOffset(10, 10), UDim2.new(0.5, side * 126 - 5, 0, 30), C.Crimson, 3)
		knot.Rotation = 45
		stroke(knot, C.Trim, 1)
		local tassel = frame(idleHeader, UDim2.fromOffset(6, 20), UDim2.new(0.5, side * 126 - 3, 0, 40), C.Crimson, 3)
		make("UIGradient", { Rotation = 90, Transparency = NumberSequence.new(0, 0.6) }, tassel)
	end
end
local stageTitle =
	label(plaque, "Stage 1", UDim2.fromScale(1, 1), UDim2.new(), TextSize.StageTitle, C.Cream, TITLE_FONT, 3)
outline(stageTitle)

-- Pieces of the idle header a phone drops to keep the banner short.
local stageExtras: { GuiObject } = {}
local function stageNode(x: number): TextLabel
	local node = frame(idleHeader, UDim2.fromOffset(30, 30), UDim2.new(0.5, x - 15, 0, 46), C.Espresso, 3)
	table.insert(stageExtras, node)
	round(node)
	stroke(node, C.Trim, 1.5)
	return label(node, "1", UDim2.fromScale(1, 1), UDim2.new(), TextSize.Bar, C.Cream, NUMBER_FONT, 4)
end

local progressTrack = frame(idleHeader, UDim2.fromOffset(250, 10), UDim2.new(0.5, -125, 0, 56), C.Espresso, 2)
table.insert(stageExtras, progressTrack)
round(progressTrack)
stroke(progressTrack, C.Trim, 1)
local progressFill = frame(progressTrack, UDim2.fromScale(0, 1), UDim2.new(), C.Coin, 3)
round(progressFill)
local stageFrom = stageNode(-140)
local stageTo = stageNode(140)

local waveBar = frame(idleHeader, UDim2.fromOffset(238, 26), UDim2.new(0.5, -170, 0, 84), C.BarBack, 2)
waveBar.BackgroundColor3 = C.Ink
round(waveBar, 13)
-- A brush stroke: loaded with ink where the brush lands, dry and broken where it lifts.
local BRUSH = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.05),
	NumberSequenceKeypoint.new(0.72, 0.1),
	NumberSequenceKeypoint.new(0.86, 0.45),
	NumberSequenceKeypoint.new(0.93, 0.25),
	NumberSequenceKeypoint.new(1, 0.85),
})
make("UIGradient", { Transparency = BRUSH }, waveBar)
local waveFill = frame(waveBar, UDim2.fromScale(1, 1), UDim2.new(), C.HpEnemy, 3)
round(waveFill, 13)
make("UIGradient", { Transparency = BRUSH }, waveFill)
local waveText = label(waveBar, "Wave 1/5", UDim2.fromScale(1, 1), UDim2.new(), TextSize.Bar, C.Cream, BOLD_FONT, 4)
outline(waveText)

local rewardPill = frame(idleHeader, UDim2.fromOffset(104, 28), UDim2.new(0.5, 80, 0, 83), C.Parchment, 2)
table.insert(stageExtras, rewardPill)
round(rewardPill)
stroke(rewardPill, C.Espresso, 1.5)
coinIcon(rewardPill, 3)
local rewardText =
	label(rewardPill, "+0", UDim2.new(1, -22, 1, 0), UDim2.fromOffset(20, 0), TextSize.Bar, C.Espresso, NUMBER_FONT, 4)
local rewardCaption = label(
	idleHeader,
	"Clear reward",
	UDim2.fromOffset(120, 18),
	UDim2.new(0.5, 72, 0, 113),
	TextSize.Caption,
	C.Cream,
	BOLD_FONT,
	3
)
outline(rewardCaption)
table.insert(stageExtras, rewardCaption)

-- VS header
local function vsBar(x: number, color: Color3, align: Enum.TextXAlignment): (Frame, TextLabel, TextLabel)
	local nameText =
		label(vsHeader, "", UDim2.fromOffset(160, 20), UDim2.new(0.5, x, 0, 2), TextSize.Bar, C.Cream, BOLD_FONT, 3)
	nameText.TextXAlignment = align
	outline(nameText)
	local track = frame(vsHeader, UDim2.fromOffset(160, 24), UDim2.new(0.5, x, 0, 26), C.BarBack, 2)
	round(track, 4)
	stroke(track, C.Espresso, 1.5)
	local fill = frame(track, UDim2.fromScale(1, 1), UDim2.new(), color, 3)
	round(fill, 4)
	local hpText = label(track, "", UDim2.fromScale(1, 1), UDim2.new(), TextSize.Bar, C.Cream, NUMBER_FONT, 4)
	outline(hpText)
	return fill, nameText, hpText
end

local squadFill, squadName, squadHp = vsBar(-196, C.HpAlly, Enum.TextXAlignment.Left)
local bossFill, bossName, bossHp = vsBar(36, C.HpEnemy, Enum.TextXAlignment.Right)
squadName.Text = player.DisplayName
local vsSeal = frame(vsHeader, UDim2.fromOffset(40, 40), UDim2.new(0.5, -20, 0, 10), C.Crimson, 5)
round(vsSeal)
stroke(vsSeal, C.Trim, 2)
label(vsSeal, "VS", UDim2.fromScale(1, 1), UDim2.new(), TextSize.Button, C.Cream, TITLE_FONT, 6)
local roundPill = frame(vsHeader, UDim2.fromOffset(136, 26), UDim2.new(0.5, -68, 0, 58), C.Parchment, 2)
round(roundPill)
stroke(roundPill, C.Espresso, 1.5)
local roundText =
	label(roundPill, "Round 1/15", UDim2.fromScale(1, 1), UDim2.new(), TextSize.Bar, C.Espresso, BOLD_FONT, 3)
local vsStageText =
	label(vsHeader, "", UDim2.new(1, 0, 0, 22), UDim2.fromOffset(0, 90), TextSize.Body, C.Cream, TITLE_FONT, 3)
outline(vsStageText)

local challengeButton: TextButton = make("TextButton", {
	Name = "ChallengeBoss",
	Size = UDim2.fromOffset(190, 34),
	Position = UDim2.new(0.5, -95, 0, 138),
	BackgroundColor3 = C.Crimson,
	Text = "Challenge Boss",
	TextColor3 = C.Cream,
	TextSize = TextSize.Button,
	FontFace = BOLD_FONT,
	AutoButtonColor = true,
	ZIndex = 33,
}, stagePanel)
round(challengeButton)
local challengeStroke = stroke(challengeButton, C.Trim, 2)

-- Overlays: toasts, damage numbers --------------------------------------------------------------------

local overlay = frame(root, UDim2.fromScale(1, 1), UDim2.new())
overlay.Name = "Overlay"
overlay.ZIndex = 40

local function toast(text: string, color: Color3?)
	local box = frame(overlay, UDim2.fromOffset(0, 36), UDim2.new(0.5, 0, 0.3, 0), C.Parchment, 41)
	box.AnchorPoint = Vector2.new(0.5, 0.5)
	box.AutomaticSize = Enum.AutomaticSize.X
	round(box, 6)
	stroke(box, C.Espresso, 2)
	make("UIPadding", { PaddingLeft = UDim.new(0, 18), PaddingRight = UDim.new(0, 18) }, box)
	make("UIScale", { Scale = if Viewport.isPhone() then 1 / rootScale.Scale else 1 }, box)
	local text_ = label(box, text, UDim2.fromScale(0, 1), UDim2.new(), 18, color or C.Espresso, TITLE_FONT, 42)
	text_.AutomaticSize = Enum.AutomaticSize.X
	box.Position = UDim2.new(0.5, 0, 0.3, 12)
	tween(box, 0.25, { Position = UDim2.new(0.5, 0, 0.3, 0) })
	task.delay(2.2, function()
		tween(box, 0.3, { BackgroundTransparency = 1 })
		tween(text_, 0.3, { TextTransparency = 1 })
		task.wait(0.32)
		box:Destroy()
	end)
end

local function impactRing(view: UnitView, color: Color3)
	local ring = frame(field, UDim2.fromOffset(16, 16), view.container.Position + UDim2.fromOffset(0, -60))
	ring.AnchorPoint = Vector2.new(0.5, 0.5)
	ring.ZIndex = 119
	round(ring)
	local line = stroke(ring, color, 3, 0.1)
	tween(ring, 0.3, { Size = UDim2.fromOffset(70, 70) })
	tween(line, 0.3, { Transparency = 1 })
	task.delay(0.32, function()
		ring:Destroy()
	end)
end

-- Battle rendering ----------------------------------------------------------------------------------

type Current = {
	id: number,
	mode: BattleRemotes.Mode,
	stage: number,
	roundCap: number,
	bossUid: string?,
}

local current: Current? = nil
-- Bumped on every BattleStart. Unit ids ("a1", "e1", ...) repeat from battle to battle, so delayed
-- callbacks compare this before touching `views`.
local battleGeneration = 0
local syncState: BattleRemotes.SyncPayload? = nil
local speed = 1

local function sideTotals(side: string): (number, number)
	local hp, maxHp = 0, 0
	for _, view in views do
		if view.snapshot.side == side then
			hp += view.hp
			maxHp += view.snapshot.maxHp
		end
	end
	return hp, maxHp
end

local function refreshBars()
	local active = current
	if not active then
		return
	end
	local enemyHp, enemyMax = sideTotals("enemy")
	if active.mode == "idle" then
		tween(waveFill, 0.2, { Size = UDim2.fromScale(if enemyMax > 0 then enemyHp / enemyMax else 0, 1) })
		local s = syncState
		local wave = if s then math.min(s.wavesCleared + 1, BattleConfig.WAVES_PER_STAGE) else 1
		waveText.Text = `Wave {wave}/{BattleConfig.WAVES_PER_STAGE} · {formatNumber(enemyHp)} HP`
	else
		local allyHp, allyMax = sideTotals("ally")
		tween(squadFill, 0.2, { Size = UDim2.fromScale(if allyMax > 0 then allyHp / allyMax else 0, 1) })
		squadHp.Text = formatNumber(allyHp)
		local bossView = if active.bossUid then views[active.bossUid] else nil
		if bossView then
			local ratio = bossView.hp / bossView.snapshot.maxHp
			tween(bossFill, 0.2, { Size = UDim2.fromScale(math.clamp(ratio, 0, 1), 1) })
			bossHp.Text = formatNumber(bossView.hp)
		end
	end
end

local function setHeader(mode: BattleRemotes.Mode)
	local showVs = mode == "story"
	local fadeIn = if showVs then vsHeader else idleHeader
	local fadeOut = if showVs then idleHeader else vsHeader
	fadeIn.Visible = true
	tween(fadeIn, 0.35, { GroupTransparency = 0 })
	tween(fadeOut, 0.35, { GroupTransparency = 1 }).Completed:Once(function()
		if fadeOut.GroupTransparency >= 0.99 then
			fadeOut.Visible = false
		end
	end)
	challengeButton.Visible = not showVs
end

-- `onImpact` returns the seconds of hit-stop it asked for; the actor holds its pose that long.
local function lunge(actor: UnitView, target: UnitView?, onImpact: () -> number)
	local home = actor.home
	local reach = 0.06
	if target and actor.snapshot.weapon ~= "bow" and actor.snapshot.weapon ~= "fan" then
		reach = 0.35
	end
	local goal = home
	if target then
		goal = UDim2.fromScale(
			home.X.Scale + (target.home.X.Scale - home.X.Scale) * reach,
			home.Y.Scale + (target.home.Y.Scale - home.Y.Scale) * reach
		)
	end
	local generation = battleGeneration
	local out = CombatVFX.fighterTween(actor.container, 0.14 / speed, { Position = goal }, Enum.EasingStyle.Back)
	out.Completed:Once(function()
		if generation ~= battleGeneration then
			return
		end
		local hold = onImpact()
		local function back()
			if generation == battleGeneration and actor.alive then
				CombatVFX.fighterTween(actor.container, 0.2 / speed, { Position = home }, Enum.EasingStyle.Sine)
			end
		end
		if hold > 0 then
			task.delay(hold, back)
		else
			back()
		end
	end)
end

-- Ink dissolve, then the unit's body is destroyed. The view stays in `views` for the HP totals.
local function killUnit(view: UnitView)
	view.alive = false
	setCharging(view, 0)
	local container = view.container
	for _, child in container:GetChildren() do
		if child:IsA("GuiObject") and child ~= view.figure then
			child.Visible = false
		end
	end
	CombatFeelFX.dissolve(view.figure, view.scale, view.home, function()
		container:Destroy()
	end)
end

-- Returns true when this hit felled the unit.
local function applyHit(hit: BattleConfig.Hit, kind: string): boolean
	local view = views[hit.target]
	if not view then
		return false
	end
	view.hp = hit.hp
	if not view.alive then
		return false
	end
	tween(view.hpFill, 0.2, { Size = UDim2.fromScale(math.clamp(hit.hp / view.snapshot.maxHp, 0, 1), 1) })
	if kind == "heal" then
		CombatFeelFX.number(hit.target, view.home, "heal", hit.amount, false)
		impactRing(view, C.Jade)
	end
	if hit.hp <= 0 then
		killUnit(view)
		return true
	end
	return false
end

-- Dialogue overlay ----------------------------------------------------------------------------------

local dialogue = frame(root, UDim2.fromOffset(760, 124), UDim2.new(0.5, 0, 1, -NAV_HEIGHT - 8))
dialogue.AnchorPoint = Vector2.new(0.5, 1)
local dialogueScale: UIScale = make("UIScale", {}, dialogue)
dialogue.Name = "Dialogue"
dialogue.ZIndex = 50
dialogue.Visible = false

local spriteHolder = frame(dialogue, UDim2.fromOffset(FIG_W, FIG_H), UDim2.fromOffset(0, -70))
spriteHolder.ZIndex = 52
make("UIScale", { Scale = 1.35 }, spriteHolder)

local scrollBox = frame(dialogue, UDim2.fromScale(1, 1), UDim2.new(), C.Espresso, 51)
round(scrollBox, 6)
local scrollInner = frame(scrollBox, UDim2.new(1, -8, 1, -8), UDim2.fromOffset(4, 4), C.Parchment, 52)
round(scrollInner, 6)
stroke(scrollInner, C.Trim, 1.5)

local speakerPill = frame(dialogue, UDim2.fromOffset(170, 30), UDim2.fromOffset(130, -16), C.Crimson, 55)
round(speakerPill)
stroke(speakerPill, C.Trim, 2)
local speakerText = label(speakerPill, "", UDim2.fromScale(1, 1), UDim2.new(), 16, C.Cream, TITLE_FONT, 56)
outline(speakerText, C.CrimsonDeep)

local lineText =
	label(scrollInner, "", UDim2.new(1, -170, 1, -36), UDim2.fromOffset(150, 22), 20, C.Ink, TITLE_FONT, 53)
lineText.TextWrapped = true
lineText.TextXAlignment = Enum.TextXAlignment.Left
lineText.TextYAlignment = Enum.TextYAlignment.Top

local advanceMark =
	label(scrollInner, "▼", UDim2.fromOffset(20, 16), UDim2.new(1, -30, 1, -24), 15, C.Crimson, BODY_FONT, 53)

local dialogueButton: TextButton = make("TextButton", {
	Size = UDim2.new(1, 0, 1, 0),
	BackgroundTransparency = 1,
	Text = "",
	ZIndex = 57,
}, dialogue)

TweenService:Create(
	advanceMark,
	TweenInfo.new(0.5, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
	{ Position = UDim2.new(1, -30, 1, -20) }
):Play()

type DialogueState = {
	lines: { DialogueLine },
	index: number,
	typing: boolean,
	onDone: () -> (),
}

local activeDialogue: DialogueState? = nil
local speakerSprites: { [string]: { faction: string, weapon: string, role: string?, id: string } } = {}
for _, hero in BattleConfig.StarterSquad do
	speakerSprites[hero.name] = { faction = hero.faction, weapon = hero.weapon, role = hero.role, id = hero.id }
end

local function spriteFor(entry: DialogueLine): FigureSpec
	local known = speakerSprites[entry.speaker]
	if known then
		return {
			faction = known.faction,
			weapon = known.weapon,
			isBoss = false,
			role = known.role,
			id = known.id,
			name = entry.speaker,
		}
	end
	for _, view in views do
		if view.snapshot.name == entry.speaker then
			return {
				faction = view.snapshot.faction,
				weapon = view.snapshot.weapon,
				isBoss = view.snapshot.isBoss,
				name = entry.speaker,
			}
		end
	end
	return { faction = "jade", weapon = "sword", isBoss = false, name = entry.speaker }
end

local function showLine(state: DialogueState)
	local entry = state.lines[state.index]
	local onLeft = entry.side == "ally"
	spriteHolder:ClearAllChildren()
	make("UIScale", { Scale = 1.35 }, spriteHolder)
	buildFigure(spriteHolder, spriteFor(entry), not onLeft)
	spriteHolder.Position = if onLeft then UDim2.fromOffset(10, -88) else UDim2.new(1, -FIG_W - 10, 0, -88)
	speakerPill.Position = if onLeft then UDim2.fromOffset(150, -16) else UDim2.new(1, -320, 0, -16)
	lineText.Position = if onLeft then UDim2.fromOffset(150, 24) else UDim2.fromOffset(24, 24)
	speakerText.Text = entry.speaker
	lineText.Text = entry.line
	lineText.MaxVisibleGraphemes = 0
	advanceMark.Visible = false
	state.typing = true
	task.spawn(function()
		local length = utf8.len(entry.line) or #entry.line
		for count = 1, length do
			if activeDialogue ~= state or not state.typing then
				break
			end
			lineText.MaxVisibleGraphemes = count
			task.wait(0.018)
		end
		if activeDialogue == state then
			state.typing = false
			lineText.MaxVisibleGraphemes = -1
			advanceMark.Visible = true
		end
	end)
end

local function closeDialogue()
	local state = activeDialogue
	if not state then
		return
	end
	activeDialogue = nil
	dialogue.Visible = false
	state.onDone()
end

local function advanceDialogue()
	local state = activeDialogue
	if not state then
		return
	end
	if state.typing then
		state.typing = false
		lineText.MaxVisibleGraphemes = -1
		advanceMark.Visible = true
		return
	end
	if state.index >= #state.lines then
		closeDialogue()
		return
	end
	state.index += 1
	showLine(state)
end

local function showDialogue(lines: { DialogueLine }, onDone: () -> ())
	if activeDialogue then
		closeDialogue()
	end
	if #lines == 0 then
		onDone()
		return
	end
	local state: DialogueState = { lines = lines, index = 1, typing = false, onDone = onDone }
	activeDialogue = state
	dialogue.Visible = true
	showLine(state)
end

dialogueButton.Activated:Connect(advanceDialogue)

-- Skip / speed controls (bottom-left strip below the field, beside Summon) ------------------------

local controls = frame(root, UDim2.fromOffset(170, 36), UDim2.new(0, 124, 1, -58))
chrome(controls)
controls.Name = "Controls"
controls.AnchorPoint = Vector2.new(0, 1)
controls.ZIndex = 45
make("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 8),
}, controls)

local function controlButton(text: string): TextButton
	local button: TextButton = make("TextButton", {
		Size = UDim2.fromOffset(76, 36),
		BackgroundColor3 = C.Espresso,
		Text = text,
		TextColor3 = C.Parchment,
		TextSize = TextSize.Button,
		FontFace = BOLD_FONT,
		ZIndex = 46,
	}, controls)
	round(button, 4)
	stroke(button, C.Trim, 1.5)
	return button
end

local skipButton = controlButton("Skip")
skipButton.Name = "Skip"
local speedButton = controlButton("1x")
speedButton.Name = "Speed"

skipButton.Activated:Connect(function()
	if activeDialogue then
		closeDialogue()
	end
end)

-- Bottom navigation ---------------------------------------------------------------------------------

local nav = frame(root, UDim2.fromOffset(354, 116), UDim2.new(0.5, 0, 1, -6))
chrome(nav)
nav.AnchorPoint = Vector2.new(0.5, 1)
nav.Name = "BottomNav"
nav.ZIndex = 45

-- Phone face of a bottom-bar button: the dock's lacquer plaque (sheen, brass rim, carved inner line, dark
-- bottom bevel) with the seal glyph over its caption, at least 44px in both directions.
local PHONE_NAV_HEIGHT = 52
local PLAQUE_REST, PLAQUE_LIT = UITheme.Colors.LacquerHover, UITheme.Colors.Cinnabar
local function phonePlaque(button: TextButton, glyph: string, caption: string): Frame
	local face = frame(button, UDim2.fromScale(1, 1), UDim2.new(), PLAQUE_REST, 47)
	face.Name = "PhoneFace"
	face.Visible = false
	MurimFrame.plaque(face, PLAQUE_REST)
	local bevel = frame(
		face,
		UDim2.new(1, -2, 0, MurimFrame.BEVEL_HEIGHT),
		UDim2.new(0, 1, 1, -MurimFrame.BEVEL_HEIGHT),
		Color3.new(0, 0, 0),
		47
	)
	bevel.Name = "BevelEdge"
	bevel.BackgroundTransparency = 0.55
	local seal = label(face, glyph, UDim2.new(1, 0, 0, 30), UDim2.fromOffset(0, 1), TextSize.HanziMin, C.Cream, nil, 48)
	UITheme.applyHanzi(seal, TextSize.HanziMin)
	local name =
		label(face, caption, UDim2.new(1, 0, 0, 18), UDim2.new(0, 0, 1, -22), TextSize.Caption, C.Cream, BOLD_FONT, 48)
	MurimFrame.inkStroke(name)
	return face
end

type NavButton = {
	button: TextButton,
	face: Frame,
	phoneFace: Frame,
	plate: Frame,
	caption: TextLabel,
	scale: UIScale,
	glow: Frame,
	glowStroke: UIStroke,
}
local navButtons: { [string]: NavButton } = {}

local function medallion(name: string, glyph: string, index: number): TextButton
	local button: TextButton = make("TextButton", {
		Name = name,
		Size = UDim2.fromOffset(104, 116),
		Position = UDim2.fromOffset((index - 1) * 125, 0),
		BackgroundTransparency = 1,
		Text = "",
		ZIndex = 46,
	}, nav)
	local scale: UIScale = make("UIScale", {}, button)
	local phoneFace = phonePlaque(button, glyph, name)
	-- Everything below is the desktop medallion; a phone shows the plaque instead.
	local face = frame(button, UDim2.fromOffset(104, 116), UDim2.new())
	face.Name = "Medallion"
	local glow = frame(face, UDim2.fromOffset(96, 96), UDim2.new(0.5, -48, 0, -6), hex("#E0452C"), 46)
	glow.Name = "CinnabarGlow"
	glow.BackgroundTransparency = 1
	round(glow)
	local glowStroke = stroke(glow, hex("#FF6A3D"), 3)
	glowStroke.Transparency = 1
	local ring = frame(face, UDim2.fromOffset(84, 84), UDim2.new(0.5, -42, 0, 0), Color3.new(1, 1, 1), 47)
	round(ring)
	stroke(ring, C.Espresso, 2)
	-- Cast bronze: bright rim at the top, dark patina at the foot.
	make("UIGradient", { Rotation = 90, Color = ColorSequence.new(hex("#E2B866"), hex("#7A5524")) }, ring)
	local inner = frame(ring, UDim2.fromOffset(74, 74), UDim2.fromOffset(5, 5), C.Espresso, 48)
	round(inner)
	local core = frame(inner, UDim2.fromOffset(64, 64), UDim2.fromOffset(5, 5), C.Crimson, 49)
	round(core)
	stroke(core, C.Trim, 1)
	local glyphText =
		label(core, glyph, UDim2.fromScale(1, 1), UDim2.new(), TextSize.HanziSeal, C.Cream, TITLE_FONT, 50)
	UITheme.applyHanzi(glyphText, TextSize.HanziSeal)
	-- Cloth tab hanging from the medallion on two cords.
	for _, x in { -30, 30 } do
		frame(face, UDim2.fromOffset(2, 10), UDim2.new(0.5, x - 1, 0, 80), C.Trim, 46)
	end
	local plate = frame(face, UDim2.fromOffset(100, 28), UDim2.new(0.5, -50, 0, 87), C.Parchment, 50)
	round(plate, 3)
	stroke(plate, C.Espresso, 1.5)
	frame(plate, UDim2.new(1, -8, 0, 2), UDim2.fromOffset(4, 3), C.Trim, 51).BackgroundTransparency = 0.3
	local caption = label(plate, name, UDim2.fromScale(1, 1), UDim2.new(), TextSize.NavLabel, C.Espresso, BOLD_FONT, 51)
	navButtons[name] = {
		button = button,
		face = face,
		phoneFace = phoneFace,
		plate = plate,
		caption = caption,
		scale = scale,
		glow = glow,
		glowStroke = glowStroke,
	}
	return button
end

local battleNav = medallion("Battle", "戰", 1)
local heroesNav = medallion("Heroes", "將", 2)
local storyNav = medallion("Story", "卷", 3)

local function highlightNav(active: string)
	for name, entry in navButtons do
		local on = name == active
		tween(entry.scale, 0.15, { Scale = if on then 1.08 else 1 })
		tween(entry.glow, 0.2, { BackgroundTransparency = if on then 0.55 else 1 })
		tween(entry.glowStroke, 0.2, { Transparency = if on then 0 else 1 })
		entry.phoneFace.BackgroundColor3 = if on then PLAQUE_LIT else PLAQUE_REST
		entry.plate.BackgroundColor3 = if on then C.Crimson else C.Parchment
		entry.caption.TextColor3 = if on then C.Cream else C.Espresso
	end
end

-- Phone only: the eight dock plaques fold away behind this button and fan out above the bar when it is tapped.
local moreNav: TextButton = make("TextButton", {
	Name = "More",
	Size = UDim2.fromOffset(84, PHONE_NAV_HEIGHT),
	BackgroundTransparency = 1,
	Text = "",
	Visible = false,
	ZIndex = 46,
}, nav)
local moreFace = phonePlaque(moreNav, "更多", "More")
moreFace.Visible = true

local summonButton: TextButton = make("TextButton", {
	Name = "Summon",
	Size = UDim2.fromOffset(96, 102),
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 16, 1, -12),
	BackgroundTransparency = 1,
	Text = "",
	ZIndex = 45,
}, root)
chrome(summonButton)
local summonPhoneFace = phonePlaque(summonButton, "召", "Summon")
local summonFrame = frame(summonButton, UDim2.fromOffset(70, 70), UDim2.fromOffset(13, 0), C.Parchment, 46)
round(summonFrame, 6)
stroke(summonFrame, C.Espresso, 3)
local summonTrim = frame(summonFrame, UDim2.new(1, -10, 1, -10), UDim2.fromOffset(5, 5), nil, 47)
round(summonTrim, 6)
stroke(summonTrim, C.Trim, 1.5)
-- Horn: a curved brass bell with a crimson cord.
local horn = frame(summonFrame, UDim2.fromOffset(40, 16), UDim2.fromOffset(14, 30), C.Coin, 48)
horn.Rotation = -18
round(horn, 6)
stroke(horn, C.Espresso, 2)
local bell = frame(summonFrame, UDim2.fromOffset(16, 28), UDim2.fromOffset(46, 16), C.Coin, 48)
bell.Rotation = -18
round(bell, 6)
stroke(bell, C.Espresso, 2)
local cord = frame(summonFrame, UDim2.fromOffset(28, 4), UDim2.fromOffset(18, 50), C.Crimson, 48)
cord.Rotation = -18
round(cord, 2)
local summonPlate = frame(summonButton, UDim2.fromOffset(96, 28), UDim2.fromOffset(0, 74), C.Crimson, 48)
round(summonPlate)
stroke(summonPlate, C.Trim, 1.5)
label(summonPlate, "Summon", UDim2.fromScale(1, 1), UDim2.new(), TextSize.NavLabel, C.Cream, BOLD_FONT, 49)

-- Responsive HUD layout -------------------------------------------------------------------------------
-- Desktop and tablet keep the 1280x720 composition, pushed in by the device safe insets. A phone gets the
-- same pieces at their design text size, re-arranged: the stage banner (shortened) on the top row between
-- Roblox's buttons, the name board and the wallet on a second row, and one bottom bar holding Skip / Speed,
-- the five nav plaques (Summon, Battle, Heroes, Story, More) and the sound toggles.

local PHONE_CONTROL = Vector2.new(56, Viewport.TOUCH_MIN)
local audioScale: UIScale? = nil

local function layoutChrome()
	local scale = rootScale.Scale
	local phone = Viewport.isPhone()
	-- One rendered pixel in arena units, and the factor that undoes the arena scale on phone chrome.
	local unit = 1 / scale
	local k = if phone then unit else 1
	local insets = Viewport.insets()
	local left, top, right, bottom = insets.left * unit, insets.top * unit, insets.right * unit, insets.bottom * unit
	local topbar = Viewport.topbar()
	for _, chromeScale in chromeScales do
		chromeScale.Scale = k
	end
	local gap = Viewport.GAP_MIN
	-- Phones under 800px wide (667x375) get slimmer wallet plaques and a narrower Challenge button so the
	-- second row never reaches under the stage banner.
	local narrow = Viewport.size().X < 800
	local pillWidth = if narrow then 80 else 88

	-- Name board
	avatarRing.Visible = not phone
	ribbon.Visible = not phone
	if phone then
		playerBadge.Size = UDim2.fromOffset(184, 58)
		nameLabel.Position = UDim2.fromOffset(6, 0)
		nameLabel.Size = UDim2.fromOffset(172, 24)
		cpBar.Position = UDim2.fromOffset(14, 28)
		cpBar.Size = UDim2.fromOffset(164, 30)
	else
		playerBadge.Size = UDim2.fromOffset(280, 92)
		nameLabel.Position = UDim2.fromOffset(74, 0)
		nameLabel.Size = UDim2.fromOffset(220, 24)
		cpBar.Position = UDim2.fromOffset(74, 28)
		cpBar.Size = UDim2.fromOffset(190, 30)
	end
	-- Second row on a phone: under Roblox's top bar, name board left and wallet right.
	local rowTwo = insets.top + math.max(Viewport.SHEET_HEADER, topbar.Height) + gap
	if phone then
		playerBadge.Position = UDim2.fromOffset(left + (gap + 8) * unit, rowTwo * unit)
	else
		-- Keep the badge right of Roblox's top-left menu buttons (TopbarInset is in screen pixels).
		playerBadge.Position = UDim2.fromOffset(math.max(BADGE_MIN_X + left, topbar.Min.X * unit + 12), 12 + top)
	end

	-- Wallet: three icon + number plaques
	for _, pill in walletPills do
		pill.Size = UDim2.fromOffset(if phone then pillWidth else 132, 36)
	end
	walletList.Padding = UDim.new(0, if phone then 10 else 14)
	if phone then
		wallet.Size = UDim2.fromOffset(pillWidth * 3 + 20, 40)
		wallet.Position = UDim2.new(1, -(right + gap * unit), 0, rowTwo * unit)
	else
		wallet.Size = UDim2.fromOffset(440, 40)
		wallet.Position = UDim2.new(1, -14 - right, 0, 14 + top)
	end

	-- Stage banner
	for _, extra in stageExtras do
		extra.Visible = not phone
	end
	stagePanel.Position = UDim2.new(0.5, 0, 0, top + (if phone then 4 * unit else 8))
	if phone then
		stagePanel.Size = UDim2.fromOffset(400, 128)
		waveBar.Position = UDim2.new(0.5, -119, 0, 48)
		local challengeWidth = if narrow then 130 else 160
		challengeButton.Size = UDim2.fromOffset(challengeWidth, Viewport.TOUCH_MIN)
		challengeButton.Position = UDim2.new(0.5, -challengeWidth / 2, 0, 82)
	else
		stagePanel.Size = UDim2.fromOffset(400, 176)
		waveBar.Position = UDim2.new(0.5, -170, 0, 84)
		challengeButton.Size = UDim2.fromOffset(190, 34)
		challengeButton.Position = UDim2.new(0.5, -95, 0, 138)
	end

	-- Bottom bar
	local audioNode = root:FindFirstChild("AudioToggle")
	local audio: Frame? = if audioNode and audioNode:IsA("Frame") then audioNode else nil
	if audio then
		local held = audioScale or audio:FindFirstChildOfClass("UIScale") or make("UIScale", {}, audio)
		audioScale = held
		held.Scale = k
	end
	for name, entry in navButtons do
		entry.face.Visible = not phone
		entry.phoneFace.Visible = phone
		local index = if name == "Battle" then 1 elseif name == "Heroes" then 2 else 3
		if not phone then
			entry.button.Size = UDim2.fromOffset(104, 116)
			entry.button.Position = UDim2.fromOffset((index - 1) * 125, 0)
		end
	end
	moreNav.Visible = phone
	summonPhoneFace.Visible = phone
	summonFrame.Visible = not phone
	summonPlate.Visible = not phone
	for _, button in { skipButton, speedButton } do
		button.Size = if phone then UDim2.fromOffset(PHONE_CONTROL.X, PHONE_CONTROL.Y) else UDim2.fromOffset(76, 36)
	end

	if phone then
		local viewport = Viewport.size()
		local barBottom = (insets.bottom + 6) * unit
		local controlsWidth = PHONE_CONTROL.X * 2 + gap
		local audioWidth = if audio then 48 * 2 + gap else 0
		local x0 = insets.left + gap
		local x1 = viewport.X - insets.right - gap
		controls.Size = UDim2.fromOffset(controlsWidth, PHONE_CONTROL.Y)
		controls.Position = UDim2.new(0, x0 * unit, 1, -barBottom - 4 * unit)
		if audio then
			audio.AnchorPoint = Vector2.new(1, 1)
			audio.Size = UDim2.fromOffset(audioWidth, Viewport.TOUCH_MIN)
			audio.Position = UDim2.new(1, -(insets.right + gap) * unit, 1, -barBottom - 4 * unit)
		end
		-- Five plaques share what is left between the two control groups.
		local from = x0 + controlsWidth + gap * 2
		local to = x1 - audioWidth - (if audio then gap * 2 else 0)
		local plaqueWidth = math.clamp(math.floor((to - from - gap * 4) / 5), Viewport.TOUCH_MIN, 92)
		local cluster = plaqueWidth * 5 + gap * 4
		local start = math.max(from, (from + to - cluster) / 2)
		summonButton.Size = UDim2.fromOffset(plaqueWidth, PHONE_NAV_HEIGHT)
		summonButton.Position = UDim2.new(0, start * unit, 1, -barBottom)
		local order = { "Battle", "Heroes", "Story" }
		for index, name in order do
			local entry = navButtons[name]
			entry.button.Size = UDim2.fromOffset(plaqueWidth, PHONE_NAV_HEIGHT)
			entry.button.Position = UDim2.fromOffset((index - 1) * (plaqueWidth + gap), 0)
		end
		moreNav.Size = UDim2.fromOffset(plaqueWidth, PHONE_NAV_HEIGHT)
		moreNav.Position = UDim2.fromOffset(3 * (plaqueWidth + gap), 0)
		local navWidth = plaqueWidth * 4 + gap * 3
		nav.Size = UDim2.fromOffset(navWidth, PHONE_NAV_HEIGHT)
		nav.Position = UDim2.new(0, (start + plaqueWidth + gap + navWidth / 2) * unit, 1, -barBottom)
		-- In-arena dialogue sits just above the bar, as wide as the safe area allows.
		dialogueScale.Scale = k * math.min(1, (x1 - x0) / 760)
		dialogue.Position = UDim2.new(0.5, 0, 1, -barBottom - (PHONE_NAV_HEIGHT + gap) * unit)
	else
		controls.Size = UDim2.fromOffset(170, 36)
		controls.Position = UDim2.new(0, 124 + left, 1, -58 - bottom)
		if audio then
			audio.AnchorPoint = Vector2.new(0, 1)
			audio.Size = UDim2.fromOffset(104, 30)
			audio.Position = UDim2.new(0, 296 + left, 1, -58 - bottom)
		end
		summonButton.Size = UDim2.fromOffset(96, 102)
		summonButton.Position = UDim2.new(0, 16 + left, 1, -12 - bottom)
		nav.Size = UDim2.fromOffset(354, 116)
		nav.Position = UDim2.new(0.5, 0, 1, -6 - bottom)
		dialogueScale.Scale = 1
		dialogue.Position = UDim2.new(0.5, 0, 1, -NAV_HEIGHT - 8 - bottom)
		MurimFrame.setDockOpen(false)
	end
end

moreNav.Activated:Connect(function()
	MurimFrame.setDockOpen(not MurimFrame.isDockOpen())
	moreFace.BackgroundColor3 = if MurimFrame.isDockOpen() then PLAQUE_LIT else PLAQUE_REST
end)
root.ChildAdded:Connect(function(child: Instance)
	if child.Name == "AudioToggle" then
		layoutChrome()
	end
end)

-- Story stage selector ------------------------------------------------------------------------------

local modalShade = frame(root, UDim2.fromScale(1, 1), UDim2.new(), C.Ink, 60)
modalShade.BackgroundTransparency = 0.45
modalShade.Active = true
local modalBackdrop: TextButton = make("TextButton", {
	Name = "Backdrop",
	Size = UDim2.fromScale(1, 1),
	BackgroundTransparency = 1,
	Text = "",
	AutoButtonColor = false,
	ZIndex = 60,
}, modalShade)

local modal = frame(modalShade, UDim2.fromOffset(660, 500), UDim2.new(0.5, -330, 0.5, -240), C.Espresso, 61)
round(modal, 6)
modal.Active = true
local modalInner = frame(modal, UDim2.new(1, -10, 1, -10), UDim2.fromOffset(5, 5), C.Parchment, 62)
round(modalInner, 6)
stroke(modalInner, C.Trim, 2)

local modalTitle = frame(modal, UDim2.fromOffset(280, 46), UDim2.new(0.5, -140, 0, -20), C.Crimson, 66)
round(modalTitle)
stroke(modalTitle, C.Trim, 2)
local modalTitleText =
	label(modalTitle, "Story Stages", UDim2.fromScale(1, 1), UDim2.new(), TextSize.ModalTitle, C.Cream, TITLE_FONT, 67)
outline(modalTitleText, C.CrimsonDeep)

local closeModal: TextButton = make("TextButton", {
	Name = "Close",
	Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN),
	Position = UDim2.new(1, -30, 0, -14),
	BackgroundColor3 = C.Espresso,
	Text = UITheme.Glyphs.Close,
	TextColor3 = C.Cream,
	TextSize = TextSize.Heading,
	FontFace = BOLD_FONT,
	ZIndex = 67,
}, modal)
round(closeModal)
stroke(closeModal, C.Trim, 1.5)

local stageList: ScrollingFrame = make("ScrollingFrame", {
	Size = UDim2.new(1, -36, 1, -94),
	Position = UDim2.fromOffset(18, 80),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ScrollBarThickness = 5,
	ScrollBarImageColor3 = C.Espresso,
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ZIndex = 63,
}, modalInner)
make("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, stageList)

type StageRow = {
	button: TextButton,
	status: TextLabel,
	row: Frame,
	gold: TextLabel,
	jade: TextLabel,
	jadeChip: Frame,
	chips: Frame,
}

-- Lacquer reward chip: icon on the left, amount on the right.
local function rewardChip(
	parent: Instance,
	x: number,
	width: number,
	icon: (Instance, number) -> ()
): (Frame, TextLabel)
	local chip = frame(parent, UDim2.fromOffset(width, 26), UDim2.fromOffset(x, 0), C.Espresso, 65)
	round(chip, 6)
	stroke(chip, C.Trim, 1)
	local holder = frame(chip, UDim2.fromOffset(26, 26), UDim2.fromOffset(12, 0), nil, 66)
	make("UIScale", { Scale = 0.7 }, holder)
	icon(holder, 66)
	local amount = label(
		chip,
		"",
		UDim2.new(1, -34, 1, 0),
		UDim2.fromOffset(28, 0),
		TextSize.StoryReward,
		C.Cream,
		NUMBER_FONT,
		66
	)
	return chip, amount
end
local stageRows: { [number]: StageRow } = {}

local function ensureStageRow(index: number): StageRow
	local existing = stageRows[index]
	if existing then
		return existing
	end
	local story = BattleConfig.getStoryStage(index)
	-- A wooden plaque on the scroll map: pale elm with a dark edge and a carved inner line.
	local row = frame(stageList, UDim2.new(1, -8, 0, 98), UDim2.new(), Color3.new(1, 1, 1), 64)
	row.LayoutOrder = index
	round(row, 6)
	stroke(row, C.Espresso, 2)
	make("UIGradient", { Rotation = 90, Color = ColorSequence.new(hex("#E3C898"), hex("#C29A66")) }, row)
	local carved = frame(row, UDim2.new(1, -8, 1, -8), UDim2.fromOffset(4, 4), nil, 64)
	round(carved, 4)
	stroke(carved, C.Wood, 1, 0.35)
	-- Stage number pressed into a cinnabar wax seal.
	local seal = frame(row, UDim2.fromOffset(52, 52), UDim2.fromOffset(12, 23), C.Crimson, 65)
	seal.Rotation = -4
	round(seal)
	stroke(seal, C.CrimsonDeep, 2)
	local sealRim = frame(seal, UDim2.new(1, -10, 1, -10), UDim2.fromOffset(5, 5), nil, 65)
	round(sealRim)
	stroke(sealRim, C.Trim, 1, 0.3)
	local number =
		label(seal, tostring(index), UDim2.fromScale(1, 1), UDim2.new(), TextSize.Heading, C.Cream, NUMBER_FONT, 66)
	number.Rotation = 4
	local title = label(
		row,
		story.name,
		UDim2.new(1, -210, 0, 28),
		UDim2.fromOffset(78, 6),
		TextSize.StoryTitle,
		C.Ink,
		TITLE_FONT,
		65
	)
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextTruncate = Enum.TextTruncate.AtEnd
	local bossLine = label(
		row,
		story.boss.name,
		UDim2.new(1, -210, 0, 22),
		UDim2.fromOffset(78, 35),
		TextSize.StoryBoss,
		UITheme.Colors.Cinnabar,
		BOLD_FONT,
		65
	)
	bossLine.TextXAlignment = Enum.TextXAlignment.Left
	bossLine.TextTruncate = Enum.TextTruncate.AtEnd
	local chips = frame(row, UDim2.new(1, -210, 0, 26), UDim2.fromOffset(78, 63), nil, 65)
	local _, gold = rewardChip(chips, 0, 104, coinIcon)
	local jadeChip, jade = rewardChip(chips, 114, 76, jadeIcon)
	local status = label(
		chips,
		"",
		UDim2.fromOffset(90, 26),
		UDim2.fromOffset(200, 0),
		TextSize.StoryReward,
		C.Espresso,
		BOLD_FONT,
		65
	)
	status.TextXAlignment = Enum.TextXAlignment.Left
	local button: TextButton = make("TextButton", {
		Size = UDim2.fromOffset(112, if Viewport.isPhone() then Viewport.TOUCH_MIN else 38),
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(1, -122, 0.5, 0),
		BackgroundColor3 = C.Crimson,
		Text = "Challenge",
		TextColor3 = C.Cream,
		TextSize = TextSize.Button,
		FontFace = BOLD_FONT,
		ZIndex = 66,
	}, row)
	round(button)
	stroke(button, C.Trim, 1.5)
	button.Activated:Connect(function()
		local s = syncState
		if s and index <= s.currentStage then
			player:SetAttribute(SectHubConfig.ATTRIBUTE, false)
			BattleRemotes.get(BattleRemotes.ChallengeStage):FireServer(index)
			PanelRouter.close()
		end
	end)
	local entry =
		{ button = button, status = status, row = row, gold = gold, jade = jade, jadeChip = jadeChip, chips = chips }
	stageRows[index] = entry
	return entry
end

local function refreshStageList()
	local s = syncState
	if not s then
		return
	end
	local shown = math.max(BattleConfig.STORY_STAGE_COUNT, s.currentStage)
	for index = 1, shown do
		local entry = ensureStageRow(index)
		local story = BattleConfig.getStoryStage(index)
		if index <= s.highestCleared then
			entry.button.Text = "Replay"
			entry.button.BackgroundColor3 = C.Espresso
			entry.button.Active = true
			entry.chips.Visible = true
			entry.gold.Text = `+{formatNumber(story.repeatGold)}`
			entry.jadeChip.Visible = false
			entry.status.Position = UDim2.fromOffset(114, 0)
			entry.status.Text = "Cleared"
		elseif index == s.currentStage then
			entry.button.Text = "Challenge"
			entry.button.BackgroundColor3 = C.Crimson
			entry.button.Active = true
			entry.chips.Visible = true
			entry.gold.Text = `+{formatNumber(story.firstClearGold)}`
			entry.jadeChip.Visible = true
			entry.jade.Text = `+{story.firstClearGems}`
			entry.status.Text = ""
		else
			entry.button.Text = "Locked"
			entry.button.BackgroundColor3 = C.Step
			entry.button.Active = false
			entry.chips.Visible = false
		end
	end
end

local function openStages()
	refreshStageList()
	local s = syncState
	local target = if s then stageRows[s.currentStage] else nil
	if target then
		task.defer(function()
			stageList.CanvasPosition =
				Vector2.new(0, math.max(0, target.row.AbsolutePosition.Y - stageList.AbsolutePosition.Y - 80))
		end)
	end
end

PanelRouter.register("Story", {
	roots = { modalShade },
	button = storyNav,
	close = { closeModal, modalBackdrop },
	onOpen = openStages,
})

-- Sync rendering ------------------------------------------------------------------------------------

local function animateValue(textLabel: TextLabel, value: number)
	textLabel.Text = formatNumber(value)
end

local function onSync(payload: BattleRemotes.SyncPayload)
	syncState = payload
	speed = payload.speed
	CombatVFX.setSpeed(payload.speed)
	CombatFeelFX.setSpeed(payload.speed)
	speedButton.Text = `{payload.speed}x`
	animateValue(goldValue, payload.gold)
	animateValue(gemValue, payload.gems)
	animateValue(scrollValue, payload.scrolls)
	cpValue.Text = formatNumber(payload.teamPower)
	ribbonText.Text = `Lv {payload.level} · {rankTitle(payload.level)}`
	tween(xpFill, 0.3, { Size = UDim2.fromScale(math.clamp(payload.xp / payload.xpNext, 0, 1), 1) })

	stageTitle.Text = `Stage {payload.currentStage}`
	stageFrom.Text = tostring(payload.currentStage)
	stageTo.Text = tostring(payload.currentStage + 1)
	tween(progressFill, 0.3, { Size = UDim2.fromScale(payload.wavesCleared / payload.wavesPerStage, 1) })
	local ready = payload.wavesCleared >= payload.wavesPerStage
	challengeButton.Text = if ready then "Challenge Boss!" else "Challenge Boss"
	challengeStroke.Color = if ready then C.Coin else C.Trim
	challengeStroke.Thickness = if ready then 3 else 2

	if PanelRouter.isOpen("Story") then
		refreshStageList()
	end
	refreshBars()
end

-- Gold gain floats near the wallet live in the overlay, not the field.
local function walletFloat(text: string)
	local pill = goldValue.Parent :: Frame
	local floater = label(
		overlay,
		text,
		UDim2.fromOffset(120, 24),
		UDim2.fromOffset(pill.AbsolutePosition.X / rootScale.Scale, pill.AbsolutePosition.Y / rootScale.Scale + 34),
		16,
		C.Coin,
		BOLD_FONT,
		45
	)
	outline(floater)
	tween(
		floater,
		0.8,
		{ Position = floater.Position + UDim2.fromOffset(0, 18), TextTransparency = 1, TextStrokeTransparency = 1 }
	)
	task.delay(0.85, function()
		floater:Destroy()
	end)
end

-- Remote wiring -------------------------------------------------------------------------------------

local function onStart(payload: BattleRemotes.StartPayload)
	-- A Storyline Act fight is one the player just asked for (StorylineUI), so it is watched in the arena
	-- even when it was started from the sect courtyard.
	if payload.storyline then
		player:SetAttribute(SectHubConfig.ATTRIBUTE, false)
	end
	if activeDialogue then
		closeDialogue()
	end
	battleGeneration += 1
	clearField()
	CombatVFX.clear()
	CombatFeelFX.clear()
	local bossUid: string? = nil
	for _, unit in payload.allies do
		spawnUnit(unit)
	end
	for _, unit in payload.enemies do
		spawnUnit(unit)
		if unit.isBoss then
			bossUid = unit.uid
			bossName.Text = unit.name
		end
	end
	scenery.setBossWave(bossUid ~= nil)
	current = {
		id = payload.id,
		mode = payload.mode,
		stage = payload.stage,
		roundCap = payload.roundCap,
		bossUid = bossUid,
	}
	setHeader(payload.mode)
	roundText.Text = `Round 1/{payload.roundCap}`
	vsStageText.Text = `Stage {payload.stage} · {payload.stageName}`
	rewardText.Text = if payload.storyline then "" else `+{formatNumber(payload.reward.gold)}`
	refreshBars()

	local intro = payload.intro
	if intro then
		showDialogue(intro, function()
			BattleRemotes.get(BattleRemotes.DialogueDone):FireServer(payload.id, "intro")
		end)
	end
end

local function onRound(payload: BattleRemotes.RoundPayload)
	local active = current
	if active and active.id == payload.id then
		roundText.Text = `Round {payload.round}/{active.roundCap}`
	end
end

local function onAction(payload: BattleRemotes.ActionPayload)
	local active = current
	if not active or active.id ~= payload.id then
		return
	end
	local action = payload.action
	local actor = views[action.actor]
	if not actor then
		return
	end
	local firstTarget = if action.hits[1] then views[action.hits[1].target] else nil
	local fx = payload.fx
	local style = CombatVFXConfig.resolveStyle(
		if fx then fx.faction else actor.snapshot.faction,
		if fx then fx.heroId else nil,
		actor.snapshot.name
	)
	local facing = if actor.snapshot.side == "ally" then 1 else -1
	local banner: CombatFeel.BannerKind = CombatFeel.bannerKind(actor.snapshot.side, actor.snapshot.isBoss)
	-- Inner Energy meters and boss charge state after this action, both display only.
	local function applyMeters()
		-- Charge state first: the meter colour set by setEnergy depends on it.
		local charging = if type(payload.charging) == "table" then payload.charging else {}
		for uid, view in views do
			if view.snapshot.isBoss then
				setCharging(view, charging[uid])
			end
		end
		if type(payload.energy) == "table" then
			for uid, ratio in payload.energy do
				local view = views[uid]
				if view then
					setEnergy(view, ratio)
				end
			end
		end
	end
	if action.kind == "charge" then
		-- A boss gathers force instead of attacking; its second form is announced once, by the server.
		if action.phase == 2 then
			local form = CombatFeel.SECOND_FORM
			CombatFeelFX.skill("boss", form.hanzi, form.text, style.glyph, facing)
		end
		applyMeters()
		return
	end
	local cast = action.kind == "technique" or action.kind == "interrupt"
	-- Blows are drawn with the feel of a skill when they come from a signature technique.
	local feelKind: "hit" | "heal" | "skill" = if cast then "skill" elseif action.kind == "heal" then "heal" else "hit"
	local results: { Techniques.Result } = {}
	if cast then
		-- Qi draws into the caster before the lunge lands. Display only.
		CombatVFX.qiGathering(actor.home, style)
		-- A signature technique (a hero's, or a boss unleashing), cast by the server. The event is display
		-- only: an unknown technique shows nothing, and the results are clamped before anything is drawn.
		local technique = Techniques.get(action.techniqueId, actor.snapshot.isBoss)
		results = Techniques.sanitizeResults(action.results)
		local marked: { [string]: { UDim2 } } = { sweep = {}, heal = {}, shield = {}, stun = {}, interrupt = {} }
		local resisted = false
		for _, result in results do
			local view = views[result.targetId]
			if view and view.alive then
				resisted = resisted or result.resisted == true
				if result.damage then
					table.insert(marked.sweep, view.home)
				end
				if result.heal then
					table.insert(marked.heal, view.home)
				end
				if result.shield then
					table.insert(marked.shield, view.home)
				end
				if result.stunTurns then
					table.insert(marked.stun, view.home)
				end
				if result.interrupt and view.charging then
					table.insert(marked.interrupt, view.home)
				end
			end
		end
		if technique then
			CombatFeelFX.skill(banner, technique.hanzi, technique.english, style.glyph, facing)
			if #marked.interrupt > 0 then
				-- The stun staggered a boss gathering force: its seal shatters (it will gather again).
				CombatFeelFX.flourish("interrupt", marked.interrupt, facing)
				CombatFeelFX.stamp("broken")
			else
				CombatFeelFX.flourish(technique.kind, marked[technique.kind] or {}, facing)
				if resisted then
					-- Steadfast (抗): the stun did not take.
					CombatFeelFX.stamp("resisted")
				end
			end
		end
	end
	local target = if action.kind == "heal" then nil else firstTarget
	lunge(actor, target, function(): number
		local hold = 0
		local crit = if fx then fx.crit else false
		if action.kind ~= "heal" and #action.hits > 0 then
			local hits: { CombatVFX.HitInfo } = {}
			for _, hit in action.hits do
				local view = views[hit.target]
				if view then
					table.insert(hits, { at = view.home, amount = hit.amount, crit = hit.crit })
					crit = crit or hit.crit
				end
			end
			CombatVFX.strike({
				style = style,
				from = actor.home,
				facing = facing,
				hits = hits,
				crit = crit,
				ultimate = feelKind == "skill",
			})
		end
		-- Which of these hits fell a unit, and whether that ends the fight (a boss, or the last of a side).
		local felled: { [string]: boolean } = {}
		local final = false
		for _, hit in action.hits do
			local view = views[hit.target]
			if view and view.alive and hit.hp <= 0 and action.kind ~= "heal" then
				felled[hit.target] = true
				final = final or view.snapshot.isBoss
			end
		end
		for uid in felled do
			local side = views[uid].snapshot.side
			local standing = false
			for other, view in views do
				standing = standing or (view.snapshot.side == side and view.alive and not felled[other])
			end
			final = final or not standing
		end
		for _, hit in action.hits do
			local view = views[hit.target]
			if view and view.alive and action.kind ~= "heal" then
				CombatFeelFX.number(hit.target, view.home, feelKind, hit.amount, hit.crit)
				local stop = CombatFeelFX.impact(view, {
					kind = feelKind,
					amount = hit.amount,
					maxHp = view.snapshot.maxHp,
					crit = hit.crit,
					boss = actor.snapshot.isBoss,
					kill = felled[hit.target] == true,
					final = final and felled[hit.target] == true,
				}, facing)
				hold = math.max(hold, stop)
			end
			applyHit(hit, action.kind)
		end
		for _, result in results do
			local view = views[result.targetId]
			if view and result.heal and result.hp then
				applyHit({ target = result.targetId, amount = result.heal, crit = false, hp = result.hp }, "heal")
			end
		end
		applyMeters()
		refreshBars()
		return hold
	end)
end

local function onEnd(payload: BattleRemotes.EndPayload)
	local active = current
	if not active or active.id ~= payload.id then
		return
	end
	-- A boss that was still gathering force when the fight ended (defeat, round limit) stops warning.
	for _, view in views do
		setCharging(view, 0)
	end
	local rewards = payload.rewards
	if payload.storyline then
		-- A Storyline stage: StorylineUI follows with its own dialogue and rewards.
		if payload.result == "victory" then
			AudioConfig.cue("boss_clear")
			CombatFeelFX.stamp("stage")
		end
	elseif payload.mode == "story" then
		if payload.result == "victory" and rewards then
			AudioConfig.cue("boss_clear")
			CombatFeelFX.stamp("stage")
			local parts = { `+{formatNumber(rewards.gold)} gold` }
			if rewards.gems > 0 then
				table.insert(parts, `+{rewards.gems} jade`)
			end
			if rewards.scrolls > 0 then
				table.insert(parts, `+{rewards.scrolls} scroll`)
			end
			toast(`{if payload.firstClear then "Stage cleared" else "Victory"}  {table.concat(parts, "  ")}`)
		elseif payload.result == "timeout" then
			toast("Round limit reached", C.Crimson)
		elseif payload.result == "defeat" then
			toast("Defeated", C.Crimson)
		end
	elseif payload.result == "victory" and rewards then
		CombatFeelFX.stamp("wave")
		walletFloat(`+{formatNumber(rewards.gold)}`)
		if rewards.scrolls > 0 then
			toast("Summon scroll found")
		end
	end
	if payload.levelUp then
		task.delay(0.6, function()
			toast(`Squad Lv {payload.levelUp}`, C.Jade)
			scenery.sparkle(UDim2.new(0, 170, 0, 60))
		end)
	end
	local line = payload.line
	if line then
		task.delay(0.5 / speed, function()
			showDialogue({ line }, function()
				BattleRemotes.get(BattleRemotes.DialogueDone):FireServer(payload.id, "outro")
			end)
		end)
	end
end

speedButton.Activated:Connect(function()
	local speeds = BattleRemotes.SPEEDS
	local index = table.find(speeds, speed) or 0
	local nextSpeed = speeds[index % #speeds + 1]
	BattleRemotes.get(BattleRemotes.SetSpeed):FireServer(nextSpeed)
end)

challengeButton.Activated:Connect(function()
	local s = syncState
	if s then
		player:SetAttribute(SectHubConfig.ATTRIBUTE, false)
		BattleRemotes.get(BattleRemotes.ChallengeStage):FireServer(s.currentStage)
	end
end)

-- Battle closes whatever panel is open, as before. With none open it is the door between the two views:
-- from the courtyard into the arena, and from the arena back out.
battleNav.Activated:Connect(function()
	if PanelRouter.current() == PanelRouter.NONE then
		player:SetAttribute(SectHubConfig.ATTRIBUTE, not SectHubConfig.inHub(player))
	else
		PanelRouter.close()
	end
end)
PanelRouter.opener(heroesNav, "Heroes")

local storylineButton: TextButton = make("TextButton", {
	Name = "ActTab",
	Size = UDim2.fromOffset(300, 40),
	Position = UDim2.new(0.5, -150, 0, 36),
	BackgroundColor3 = Color3.new(1, 1, 1),
	Text = "Act I · Hidden Dragon",
	TextColor3 = C.Cream,
	TextSize = TextSize.Button,
	FontFace = BOLD_FONT,
	ZIndex = 67,
}, modal)
-- Carved wooden tab docked under the title, with an ink rule separating it from the stage map.
round(storylineButton, 6)
stroke(storylineButton, C.Trim, 1.5)
make("UIGradient", { Rotation = 90, Color = ColorSequence.new(hex("#6B3A22"), hex("#3E2014")) }, storylineButton)
local tabGroove = frame(storylineButton, UDim2.new(1, -8, 1, -8), UDim2.fromOffset(4, 4), nil, 67)
round(tabGroove, 4)
stroke(tabGroove, C.Espresso, 1, 0.3)
MurimFrame.inkDivider(modal, UDim2.new(0, 28, 0, 79), UDim2.new(1, -56, 0, 3), 66)
Viewport.adapt(
	storylineButton,
	{ Size = UDim2.fromOffset(300, 40), Position = UDim2.new(0.5, -150, 0, 36) },
	{ Size = UDim2.fromOffset(300, Viewport.TOUCH_MIN), Position = UDim2.new(0.5, -150, 0, 32) }
)
storylineButton.Activated:Connect(function()
	PanelRouter.toggle("Storyline")
end)

PanelRouter.opener(summonButton, "SummoningHall")

PanelRouter.onChanged(function(panel: string)
	highlightNav(if navButtons[panel] then panel else "Battle")
	-- A plaque was chosen (or the panel closed): fold the phone fan-out away again.
	MurimFrame.setDockOpen(false)
	moreFace.BackgroundColor3 = PLAQUE_REST
end)
highlightNav("Battle")

-- Render the courtyard first; BattleRemotes.get waits on the server's remotes folder.
gui.Parent = playerGui

-- On a phone the Story Stages scroll opens as a near-fullscreen sheet under the unscaled ScreenGui.
PhoneSheet.attach({
	panel = modal,
	designSize = Vector2.new(700, 540),
	title = "Story Stages",
	visibleFrom = modalShade,
	host = gui,
	onClose = function()
		PanelRouter.close("Story")
	end,
})

local function relayout()
	rescale()
	layoutChrome()
end
Viewport.onChanged(relayout)
relayout()

BattleRemotes.get(BattleRemotes.BattleStart).OnClientEvent:Connect(onStart)
BattleRemotes.get(BattleRemotes.BattleRound).OnClientEvent:Connect(onRound)
BattleRemotes.get(BattleRemotes.BattleAction).OnClientEvent:Connect(onAction)
BattleRemotes.get(BattleRemotes.BattleEnd).OnClientEvent:Connect(onEnd)
BattleRemotes.get(BattleRemotes.BattleSync).OnClientEvent:Connect(onSync)
BattleRemotes.get(BattleRemotes.RequestSync):FireServer()
