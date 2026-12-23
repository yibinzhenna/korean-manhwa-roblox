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
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local UITheme = require(ReplicatedStorage.Shared.UITheme)
local AgendaConfig = require(ReplicatedStorage.Shared.AgendaConfig)
local OnboardingConfig = require(ReplicatedStorage.Shared.OnboardingConfig)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local StorylineRemotes = require(ReplicatedStorage.Shared.StorylineRemotes)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)
local AudioConfig = require(ReplicatedStorage.AudioConfig)
local BattleConfig = require(ReplicatedStorage.BattleConfig)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)
local Economy = require(ReplicatedStorage.Shared.Economy)
local BattleRemotes = require(ReplicatedStorage.BattleRemotes)
local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
local CharacterDialogue = require(ReplicatedStorage.Shared.CharacterDialogue)
local HeroSpriteAssets = require(ReplicatedStorage.HeroSpriteAssets)
local CombatFeel = require(ReplicatedStorage.Shared.CombatFeel)
local Techniques = require(ReplicatedStorage.Shared.Techniques)

script.Parent:WaitForChild("CombatVFX") -- sibling modules may be cloned after this script starts
local CombatVFX = require(script.Parent.CombatVFX)
script.Parent:WaitForChild("CombatFeelFX")
local CombatFeelFX = require(script.Parent.CombatFeelFX)
script.Parent:WaitForChild("ArenaScenery")
local ArenaScenery = require(script.Parent.ArenaScenery)
script.Parent:WaitForChild("FarmEnemyFigures")
local FarmEnemyFigures = require(script.Parent.FarmEnemyFigures)

type UnitSnapshot = BattleRemotes.UnitSnapshot
type DialogueLine = BattleConfig.DialogueLine

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

-- Palette -------------------------------------------------------------------------------------------

local function hex(value: string): Color3
	return Color3.fromHex(value)
end

local C = {
	Parchment = UITheme.Colors.Parchment,
	Espresso = UITheme.Colors.Lacquer,
	Trim = UITheme.Colors.GoldMuted,
	Crimson = UITheme.Colors.CinnabarBright,
	CrimsonDeep = UITheme.Colors.Cinnabar,
	Cream = UITheme.Colors.Text,
	Ink = UITheme.Colors.Ink,
	HpAlly = hex("#5DAE4B"),
	HpEnemy = hex("#C23B2E"),
	BarBack = hex("#2A1710"),
	Won = hex("#91D5F5"),
	Jade = UITheme.Colors.Jade,
	Skin = hex("#E9C9A1"),
	Hair = hex("#231814"),
	Steel = hex("#D8DCE0"),
	Wood = hex("#6B4A2E"),
	Crit = hex("#FFD44D"),
	Heal = hex("#8FE0A4"),
}

local HUD = {
	Paper = hex("#F2FBFF"),
	Light = hex("#D9F1FD"),
	Track = hex("#AED8EE"),
	Border = hex("#5D93B3"),
	Ink = hex("#10263C"),
	Action = hex("#155578"),
	Active = hex("#79E8FF"),
	Panel = hex("#122A43"),
	PanelActive = hex("#155573"),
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

-- The game is a 2D idle battle with no player character to steer, so the mobile thumbstick and jump button
-- would only cover the bottom corners of the HUD (and swallow taps there). Hide them.
pcall(function(): any
	GuiService.TouchControlsEnabled = false
	return nil
end)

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

local root = frame(gui, UDim2.fromScale(1, 1), UDim2.new(), HUD.Track)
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

-- Arena backdrop ------------------------------------------------------------------------------------

local WALL_HEIGHT = 0.36
local NAV_HEIGHT = 118

local scenery = ArenaScenery.build(root, WALL_HEIGHT)

local field = frame(root, UDim2.new(1, 0, 1 - WALL_HEIGHT - 0.02, -NAV_HEIGHT), UDim2.fromScale(0, WALL_HEIGHT + 0.02))
field.Name = "Field"
field.ZIndex = 5

-- Warrior figures -----------------------------------------------------------------------------------

local FIG_W, FIG_H = 110, 150
CombatFeelFX.mount(field, FIG_H, rootScale)

local function shade(color: Color3, amount: number): Color3
	return color:Lerp(Color3.new(0, 0, 0), amount)
end

type FigureSpec = { faction: string, weapon: string, isBoss: boolean, role: string?, id: string?, name: string? }

-- Uploaded pixel-art sprite standing on a soft ground shadow; nil when no sprite applies.
local function buildSpriteFigure(
	parent: Instance,
	spec: FigureSpec,
	flip: boolean,
	retainedSprite: GuiObject?
): CanvasGroup?
	local heroId = spec.id or spec.name
	local options: HeroSpriteAssets.SpriteOptions = {
		flipX = flip,
		size = UDim2.fromOffset(FIG_H, FIG_H),
		position = UDim2.new(0.5, 0, 1, -4),
		zIndex = 3,
		exact = true,
	}
	local sprite = retainedSprite
	if not sprite and not flip and HeroSpriteAssets.GetArtKey(heroId) then
		sprite = HeroSpriteAssets.CreateSpriteLabel(heroId, spec.faction, options)
	end
	if not sprite then
		options.exact = false
		sprite = HeroSpriteAssets.CreateHeroFigure(heroId, spec.faction, options)
	end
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

local function buildFigure(parent: Instance, spec: FigureSpec, flip: boolean, retainedSprite: GuiObject?): CanvasGroup
	local spriteFigure = buildSpriteFigure(parent, spec, flip, retainedSprite)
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
	energyShare: number?,
	energyTween: Tween?,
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

local function stopEnergyTween(view: UnitView)
	local animation = view.energyTween
	if animation then
		view.energyTween = nil
		animation:Cancel()
		animation:Destroy()
	end
end

local function clearField(nextIdleAllies: { UnitSnapshot }?): { [string]: GuiObject }?
	local retained: { [string]: GuiObject }? = if nextIdleAllies then {} else nil
	if nextIdleAllies and retained then
		for index = 1, math.min(#nextIdleAllies, #ALLY_SLOTS) do
			local unit = nextIdleAllies[index]
			local view = views[unit.uid]
			local old = if view then view.snapshot else nil
			if
				view
				and old
				and unit.side == "ally"
				and old.side == "ally"
				and not unit.backupAlly
				and not old.backupAlly
				and not unit.isBoss
				and not old.isBoss
				and view.alive
				and view.hp > 0
				and unit.hp > 0
				and old.slot == unit.slot
				and old.name == unit.name
				and old.faction == unit.faction
				and old.weapon == unit.weapon
				and view.container.Parent == field
				and view.container.Visible
				and view.figure.Parent == view.container
				and view.figure.Visible
				and view.figure.GroupTransparency == 0
				and HeroSpriteAssets.GetArtKey(unit.name)
			then
				local art = view.figure:FindFirstChild("HeroSprite")
				if art and art:IsA("GuiObject") and art.Visible then
					-- Battle effects target the outer figure, which is destroyed with the old unit.
					art.Parent = nil
					retained[unit.uid] = art
				end
			end
		end
	end
	for _, view in views do
		stopEnergyTween(view)
		view.container:Destroy()
	end
	table.clear(views)
	return retained
end

-- Jade while it fills, gold when the technique is ready. `ratio` comes off the wire, so it is clamped.
local function setEnergy(view: UnitView, ratio: unknown)
	local fill = view.energyFill
	if not view.alive or not fill or type(ratio) ~= "number" or ratio ~= ratio then
		return
	end
	local share = math.clamp(ratio, 0, 1)
	if view.energyShare ~= share then
		view.energyShare = share
		stopEnergyTween(view)
		local size = UDim2.fromScale(share, 1)
		if WebtoonPanel.isReducedMotion() then
			fill.Size = size
		elseif fill.Size ~= size then
			view.energyTween = tween(fill, 0.2, { Size = size })
		end
	end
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

local function spawnUnit(snapshot: UnitSnapshot, retainedSprite: GuiObject?)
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
		stroke(aura, HUD.Active, 2, 0.4)
	end

	local figure: CanvasGroup
	if snapshot.backupAlly == true and snapshot.side == "ally" then
		figure = make("CanvasGroup", {
			Name = "BackupFigure",
			Size = UDim2.fromOffset(FIG_W, FIG_H),
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.fromScale(0.5, 1),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
		}, container)
		local shadow = frame(figure, UDim2.fromOffset(64, 10), UDim2.new(0.5, -32, 1, -12), C.Espresso, 1)
		shadow.BackgroundTransparency = 0.35
		round(shadow)
		round(frame(figure, UDim2.fromOffset(48, 44), UDim2.new(0.5, -24, 1, -60), HUD.Border, 2), 12)
		round(frame(figure, UDim2.fromOffset(26, 26), UDim2.new(0.5, -13, 1, -92), HUD.Light, 2), 13)
	else
		local farmVisual = if snapshot.farmVisualId then BattleConfig.getIdleFarmVisual(snapshot.farmVisualId) else nil
		local farmFigure = if farmVisual and snapshot.side == "enemy"
			then FarmEnemyFigures.build(container, farmVisual.worldId, farmVisual.variant, Vector2.new(FIG_W, FIG_H))
			else nil
		figure = farmFigure
			or buildFigure(container, {
				faction = snapshot.faction,
				weapon = snapshot.weapon,
				isBoss = snapshot.isBoss,
				id = snapshot.name:lower(),
				name = snapshot.name,
			}, snapshot.side == "enemy", retainedSprite)
	end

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
	local board = frame(playerBadge, UDim2.fromScale(1, 1), UDim2.new(), HUD.Panel, 30)
	board.Name = "NameBoard"
	WebtoonPanel.dress(board, { surface = "dark", borderColor = HUD.Border })
	board.BackgroundColor3 = HUD.Panel
	make("UIGradient", { Color = ColorSequence.new(Color3.new(1, 1, 1), hex("#7086B4")), Rotation = 25 }, board)
end

-- HUD chrome is drawn in arena units; on a phone each piece carries the inverse of the arena scale so its
-- text renders at its design size, and layoutChrome (below the bottom nav) re-arranges the pieces to fit.
local chromeScales: { UIScale } = {}
local function chrome(piece: GuiObject)
	table.insert(chromeScales, make("UIScale", {}, piece))
end
chrome(playerBadge)

local avatarRing = frame(playerBadge, UDim2.fromOffset(50, 50), UDim2.fromOffset(10, 9), HUD.Ink, 31)
round(avatarRing)
stroke(avatarRing, HUD.Border, 3)
do
	local rim = frame(avatarRing, UDim2.new(1, 12, 1, 12), UDim2.fromOffset(-6, -6), nil, 31)
	round(rim)
	stroke(rim, HUD.Paper, 1.5, 0.25)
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
	18,
	HUD.Paper,
	UITheme.Webtoon.Faces.Action,
	31
)
nameLabel.TextXAlignment = Enum.TextXAlignment.Left
nameLabel.TextTruncate = Enum.TextTruncate.AtEnd

local cpBar = frame(playerBadge, UDim2.fromOffset(190, 30), UDim2.fromOffset(74, 28), HUD.Action, 31)
round(cpBar)
stroke(cpBar, HUD.Border, 1.5)
local cpSeal = frame(cpBar, UDim2.fromOffset(36, 36), UDim2.new(0, -6, 0.5, -18), HUD.Ink, 32)
round(cpSeal)
stroke(cpSeal, HUD.Border, 1.5)
label(cpSeal, "CP", UDim2.fromScale(1, 1), UDim2.new(), 15, HUD.Paper, UITheme.Webtoon.Faces.Caption, 33)
local cpValue =
	label(cpBar, "0", UDim2.new(1, -36, 1, 0), UDim2.fromOffset(32, 0), TextSize.CP, HUD.Paper, NUMBER_FONT, 32)

local ribbon = frame(playerBadge, UDim2.fromOffset(156, 20), UDim2.fromOffset(70, 47), HUD.Ink, 31)
ribbon.Name = "Ribbon"
round(ribbon, 4)
stroke(ribbon, HUD.Border, 1.5)
local ribbonText =
	label(ribbon, "Level 1", UDim2.fromScale(1, 1), UDim2.new(), TextSize.LevelLine, HUD.Paper, BOLD_FONT, 32)
local xpTrack = frame(ribbon, UDim2.new(1, -8, 0, 2), UDim2.new(0, 4, 1, -3), HUD.Track, 32)
local xpFill = frame(xpTrack, UDim2.fromScale(0, 1), UDim2.new(), HUD.Active, 33)

-- Currency pills

local wallet = frame(root, UDim2.fromOffset(234, 40), UDim2.new(1, -14, 0, 14))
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

local function wonIcon(parent: Instance, z: number)
	local badge = frame(parent, UDim2.fromOffset(30, 26), UDim2.new(0, -9, 0.5, -13), C.Won, z)
	round(badge, 8)
	stroke(badge, HUD.Border, 1.5)
	label(badge, "₩", UDim2.fromScale(1, 1), UDim2.new(), 18, HUD.Ink, BOLD_FONT, z + 1)
end

local function blueGemIcon(parent: Instance, z: number)
	local gem = frame(parent, UDim2.fromOffset(20, 20), UDim2.new(0, -6, 0.5, -10), hex("#42A9F1"), z)
	gem.Rotation = 45
	round(gem, 4)
	stroke(gem, HUD.Action, 1.5)
	round(frame(gem, UDim2.fromOffset(7, 4), UDim2.fromOffset(4, 4), hex("#C9F2FF"), z + 1), 2)
end

local function currencyPill(order: number, icon: (Instance, number) -> ()): TextLabel
	local pill = frame(wallet, UDim2.fromOffset(110, 40), UDim2.new(), HUD.Panel, 31)
	pill.LayoutOrder = order
	table.insert(walletPills, pill)
	WebtoonPanel.dress(pill, { surface = "dark", borderColor = HUD.Border })
	pill.BackgroundColor3 = HUD.Panel
	icon(pill, 32)
	local value = label(pill, "0", UDim2.new(1, -26, 1, 0), UDim2.fromOffset(20, 0), 19, HUD.Paper, NUMBER_FONT, 32)
	value.Name = "Value"
	value.TextXAlignment = Enum.TextXAlignment.Right
	value.TextScaled = true
	make("UITextSizeConstraint", { MinTextSize = TextSize.Caption, MaxTextSize = 19 }, value)
	return value
end

local goldValue = currencyPill(1, wonIcon)
local gemValue = currencyPill(2, blueGemIcon)

-- Stage panel (idle) / VS header (story)

local stagePanel = frame(root, UDim2.fromOffset(400, 176), UDim2.new(0.5, 0, 0, 8))
chrome(stagePanel)
stagePanel.AnchorPoint = Vector2.new(0.5, 0)
stagePanel.Name = "StagePanel"
stagePanel.ZIndex = 30

do
	local board = frame(stagePanel, UDim2.fromScale(1, 1), UDim2.new(), HUD.Panel, 30)
	board.Name = "StageBoard"
	round(board, 18)
	stroke(board, HUD.Border, 1.5)
	WebtoonPanel.shadow(board)
	make("UIGradient", {
		Rotation = 24,
		Color = ColorSequence.new(hex("#E1F7FF"), hex("#617CAD")),
	}, board)
	round(frame(board, UDim2.fromOffset(68, 3), UDim2.fromOffset(18, 2), HUD.Active, 31), 2)
end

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

local stageCard = frame(idleHeader, UDim2.new(1, -24, 0, 32), UDim2.fromOffset(18, 9), nil, 2)
stageCard.Name = "StageCard"
local stageTitle =
	label(stageCard, "Stage 1", UDim2.fromScale(1, 1), UDim2.new(), 28, HUD.Paper, UITheme.Webtoon.Faces.Heading, 3)
stageTitle.TextXAlignment = Enum.TextXAlignment.Left
stageTitle.TextTruncate = Enum.TextTruncate.AtEnd
local farmWorldLabel =
	label(stageCard, "", UDim2.new(1, -140, 1, 0), UDim2.fromOffset(140, 0), 19, HUD.Light, BOLD_FONT, 3)
farmWorldLabel.Name = "FarmWorld"
farmWorldLabel.TextXAlignment = Enum.TextXAlignment.Left
farmWorldLabel.TextScaled = true
farmWorldLabel.TextTruncate = Enum.TextTruncate.AtEnd
make("UITextSizeConstraint", { MinTextSize = UITheme.Webtoon.TextSize.Caption, MaxTextSize = 19 }, farmWorldLabel)

local progressTrack = frame(idleHeader, UDim2.new(1, -36, 0, 5), UDim2.fromOffset(18, 47), HUD.Ink, 2)
round(progressTrack, 3)
local progressFill = frame(progressTrack, UDim2.fromScale(0, 1), UDim2.new(), HUD.Active, 3)
round(progressFill, 3)

local waveBar = frame(idleHeader, UDim2.new(1, -36, 0, 23), UDim2.fromOffset(18, 62), HUD.Ink, 2)
round(waveBar, 6)
local waveFill = frame(waveBar, UDim2.fromScale(1, 1), UDim2.new(), HUD.Action, 3)
round(waveFill, 6)
local waveText = label(
	waveBar,
	`Wave 1/{BattleConfig.WAVES_PER_STAGE}`,
	UDim2.new(0.5, -9, 1, 0),
	UDim2.fromOffset(8, 0),
	16,
	HUD.Paper,
	BOLD_FONT,
	4
)
waveText.Name = "WaveProgress"
waveText.TextXAlignment = Enum.TextXAlignment.Left
local waveHp = label(waveBar, "", UDim2.new(0.5, -8, 1, 0), UDim2.fromScale(0.5, 0), 16, HUD.Paper, NUMBER_FONT, 4)
waveHp.Name = "WaveHealth"
waveHp.TextXAlignment = Enum.TextXAlignment.Right

local rewardPill = frame(idleHeader, UDim2.fromOffset(142, 26), UDim2.new(1, -160, 0, 12), HUD.Ink, 2)
round(rewardPill, 7)
local rewardText = label(rewardPill, "Clear +₩0", UDim2.fromScale(1, 1), UDim2.new(), 16, HUD.Light, NUMBER_FONT, 4)

-- VS header
local function vsBar(x: number, color: Color3, align: Enum.TextXAlignment): (Frame, TextLabel, TextLabel)
	local nameText =
		label(vsHeader, "", UDim2.fromOffset(160, 20), UDim2.new(0.5, x, 0, 2), TextSize.Bar, C.Cream, BOLD_FONT, 3)
	nameText.TextXAlignment = align
	nameText.TextTruncate = Enum.TextTruncate.AtEnd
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
local vsSeal = frame(vsHeader, UDim2.fromOffset(40, 40), UDim2.new(0.5, -20, 0, 10), HUD.Action, 5)
round(vsSeal)
stroke(vsSeal, HUD.Border, 2)
label(vsSeal, "VS", UDim2.fromScale(1, 1), UDim2.new(), TextSize.Button, HUD.Paper, UITheme.Webtoon.Faces.Heading, 6)
local roundPill = frame(vsHeader, UDim2.fromOffset(136, 26), UDim2.new(0.5, -68, 0, 58), HUD.Paper, 2)
roundPill.Name = "RoundStatus"
round(roundPill)
stroke(roundPill, HUD.Border, 1.5)
local roundText =
	label(roundPill, "Round 1/15", UDim2.fromScale(1, 1), UDim2.new(), TextSize.Bar, HUD.Ink, BOLD_FONT, 3)
roundText.Name = "RoundLabel"
local vsStageText =
	label(vsHeader, "", UDim2.new(1, -16, 0, 22), UDim2.fromOffset(8, 90), TextSize.Body, C.Cream, TITLE_FONT, 3)
outline(vsStageText)
vsStageText.TextTruncate = Enum.TextTruncate.AtEnd

local challengeButton: TextButton = make("TextButton", {
	Name = "ChallengeBoss",
	Size = UDim2.fromOffset(190, 34),
	Position = UDim2.new(0.5, -95, 0, 138),
	BackgroundColor3 = HUD.Action,
	Text = "Challenge Boss",
	TextColor3 = HUD.Paper,
	TextSize = TextSize.Button,
	FontFace = UITheme.Webtoon.Faces.Action,
	AutoButtonColor = true,
	ZIndex = 33,
}, stagePanel)
local challengeStroke = WebtoonPanel.dress(challengeButton, { surface = "system", borderColor = HUD.Border })
challengeButton.BackgroundColor3 = HUD.Action
WebtoonPanel.bindPress(challengeButton, HUD.Active)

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
	round: number,
	roundCap: number,
	actionRound: number?,
	crewTagIn: BattleRemotes.CrewTagInPhase?,
	lightningStep: BattleRemotes.LightningStepCue?,
	ended: boolean?,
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

local arenaHud = {}
do
	local function hudTweenPlaying(animation: Tween?): boolean
		return animation ~= nil and animation.PlaybackState == Enum.PlaybackState.Playing
	end

	local function stopHudTween(animation: Tween?)
		if animation then
			if hudTweenPlaying(animation) then
				animation:Cancel()
			end
			animation:Destroy()
		end
	end

	local hudRatios: { [Frame]: number } = {}
	local hudFillTweens: { [Frame]: Tween } = {}
	function arenaHud.setFill(fill: Frame, ratio: number, seconds: number)
		local previous = hudFillTweens[fill]
		-- Compare the intended destination, since an in-flight fill has not reached it yet.
		if hudRatios[fill] == ratio and not (hudTweenPlaying(previous) and WebtoonPanel.isReducedMotion()) then
			return
		end
		stopHudTween(previous)
		hudFillTweens[fill] = nil
		hudRatios[fill] = ratio
		local size = UDim2.fromScale(ratio, 1)
		if WebtoonPanel.isReducedMotion() then
			fill.Size = size
		elseif fill.Size ~= size then
			hudFillTweens[fill] = tween(fill, seconds, { Size = size })
		end
	end

	function arenaHud.renderRound(active: Current)
		local tagIn = if active.ended then nil else active.crewTagIn
		local cue = if active.ended then nil else active.lightningStep
		local boss = if cue and cue.targetUid == active.bossUid then views[cue.targetUid] else nil
		local lightning = if cue and boss and boss.alive then cue else nil
		local roundNumber = active.round
		local width = if tagIn or lightning then 248 else 136
		local title = if lightning
			then `Round {roundNumber} · Lightning Step +{lightning.speedBonus} SPD`
			elseif tagIn == "pending" then `Round {roundNumber} · Crew Tag-In next`
			elseif tagIn == "active" then `Round {roundNumber} · Crew +15% damage`
			else `Round {roundNumber}/{active.roundCap}`
		if roundText.Text ~= title then
			roundText.Text = title
			roundPill.Size = UDim2.fromOffset(width, 26)
			roundPill.Position = UDim2.new(0.5, -width / 2, 0, 58)
			roundPill.BackgroundColor3 = if tagIn or lightning then HUD.Light else HUD.Paper
		end
	end

	function arenaHud.setRound(
		active: Current,
		roundNumber: number,
		tagIn: BattleRemotes.CrewTagInPhase?,
		fromAction: boolean?,
		lightningStep: BattleRemotes.LightningStepCue?
	)
		if roundNumber < active.round then
			return
		end
		if active.ended or roundNumber ~= active.round then
			active.crewTagIn = nil
			active.lightningStep = nil
		end
		active.round = roundNumber
		if not active.ended then
			-- Crew Tag-In is authoritative after a turn. Lightning Step comes from the round's turn order.
			if fromAction then
				active.actionRound = roundNumber
				active.crewTagIn = tagIn
			else
				if active.actionRound ~= roundNumber then
					active.crewTagIn = tagIn
				end
				active.lightningStep = lightningStep
			end
		end
		arenaHud.renderRound(active)
	end

	function arenaHud.showAbilitySurge(active: Current, cue: BattleRemotes.AbilitySurgeCue?)
		if not cue or current ~= active or active.ended or active.mode ~= "story" then
			return
		end
		local target = views[cue.targetUid]
		if not target or not target.alive or not target.snapshot.isBoss or target.snapshot.side ~= "enemy" then
			return
		end
		local gain = cue.energyGained
		local text = if gain > 0 then `Ability Surge · +{gain} Energy` else "Ability Surge · Energy full"
		CombatFeelFX.skill("boss", text, -1)
	end

	local headerMode: BattleRemotes.Mode? = nil
	local headerFadeIn: Tween? = nil
	local headerFadeOut: Tween? = nil
	function arenaHud.setHeader(mode: BattleRemotes.Mode, farmWorldName: string?)
		local worldText = farmWorldName or ""
		if farmWorldLabel.Text ~= worldText then
			farmWorldLabel.Text = worldText
			stageTitle.Size = if farmWorldName
				then UDim2.new(0, farmWorldLabel.Position.X.Offset, 1, 0)
				else UDim2.fromScale(1, 1)
		end
		local animating = hudTweenPlaying(headerFadeIn) or hudTweenPlaying(headerFadeOut)
		if mode == headerMode and not (animating and WebtoonPanel.isReducedMotion()) then
			return
		end
		headerMode = mode
		local previousIn, previousOut = headerFadeIn, headerFadeOut
		headerFadeIn, headerFadeOut = nil, nil
		stopHudTween(previousIn)
		stopHudTween(previousOut)

		local showVs = mode == "story"
		local fadeIn = if showVs then vsHeader else idleHeader
		local fadeOut = if showVs then idleHeader else vsHeader
		fadeIn.Visible = true
		challengeButton.Visible = not showVs
		if WebtoonPanel.isReducedMotion() then
			fadeIn.GroupTransparency = 0
			fadeOut.GroupTransparency = 1
			fadeOut.Visible = false
			return
		end
		if fadeIn.GroupTransparency ~= 0 then
			headerFadeIn = tween(fadeIn, 0.35, { GroupTransparency = 0 })
		end
		if fadeOut.GroupTransparency == 1 then
			fadeOut.Visible = false
		else
			local animation = tween(fadeOut, 0.35, { GroupTransparency = 1 })
			headerFadeOut = animation
			animation.Completed:Once(function(playbackState)
				if headerFadeOut == animation and playbackState == Enum.PlaybackState.Completed then
					fadeOut.Visible = false
				end
			end)
		end
	end
end

local function refreshBars()
	local active = current
	if not active then
		return
	end
	local enemyHp, enemyMax = sideTotals("enemy")
	if active.mode == "idle" then
		arenaHud.setFill(waveFill, if enemyMax > 0 then enemyHp / enemyMax else 0, 0.2)
		local s = syncState
		local waves = if s then s.wavesPerStage else BattleConfig.WAVES_PER_STAGE
		local wave = if s then math.min(s.wavesCleared + 1, waves) else 1
		waveText.Text = `Wave {wave}/{waves}`
		waveHp.Text = `{formatNumber(enemyHp)} HP`
	else
		local allyHp, allyMax = sideTotals("ally")
		arenaHud.setFill(squadFill, if allyMax > 0 then allyHp / allyMax else 0, 0.2)
		squadHp.Text = formatNumber(allyHp)
		local bossView = if active.bossUid then views[active.bossUid] else nil
		if bossView then
			local ratio = bossView.hp / bossView.snapshot.maxHp
			arenaHud.setFill(bossFill, math.clamp(ratio, 0, 1), 0.2)
			bossHp.Text = formatNumber(bossView.hp)
		end
	end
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
	stopEnergyTween(view)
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

local scrollBox = frame(dialogue, UDim2.fromScale(1, 1), UDim2.new(), nil, 53)
CharacterDialogue.style(scrollBox)

local speakerText = label(
	scrollBox,
	"",
	UDim2.new(1, -32, 0, 28),
	UDim2.fromOffset(16, 8),
	20,
	UITheme.Webtoon.Colors.TextLight,
	UITheme.Webtoon.Faces.Heading,
	54
)
speakerText.TextXAlignment = Enum.TextXAlignment.Left

local lineText = label(
	scrollBox,
	"",
	UDim2.new(1, -32, 0, 62),
	UDim2.fromOffset(16, 42),
	18,
	UITheme.Webtoon.Colors.TextLight,
	UITheme.Webtoon.Faces.Dialogue,
	54
)
lineText.TextWrapped = true
lineText.TextXAlignment = Enum.TextXAlignment.Left
lineText.TextYAlignment = Enum.TextYAlignment.Top

local advanceMark =
	label(scrollBox, "›", UDim2.fromOffset(20, 16), UDim2.new(1, -30, 1, -24), 15, HUD.Active, BODY_FONT, 54)

local dialogueButton: TextButton = make("TextButton", {
	Size = UDim2.new(1, 0, 1, 0),
	BackgroundTransparency = 1,
	Text = "",
	ZIndex = 57,
}, dialogue)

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
	spriteHolder.Position = UDim2.fromOffset(8, -106)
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

-- Skip / speed controls (bottom-left strip below the field) ---------------------------------------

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
		Text = text,
		ZIndex = 46,
	}, controls)
	WebtoonPanel.button(button, { surface = "paper", minTouch = false })
	button.BackgroundColor3 = HUD.Paper
	button.TextColor3 = HUD.Ink
	WebtoonPanel.bindPress(button, HUD.Action)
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

local NAV_BUTTON_HEIGHT = 69
local TOWER_HUB_PANEL = "TowerHub"
local STORYLINE_CAMPAIGN_INTENT = "StorylineCampaignIntent"

local nav = frame(root, UDim2.new(), UDim2.new())
chrome(nav)
nav.AnchorPoint = Vector2.new(0.5, 1)
nav.Name = "BottomNav"
nav.ZIndex = 45

type NavControl = { button: TextButton }
local function navButton(parent: Instance, name: string, text: string, surface: WebtoonPanel.Surface): NavControl
	local button: TextButton = make("TextButton", {
		Name = name,
		TextScaled = true,
		ZIndex = 46,
	}, parent)
	WebtoonPanel.button(button, { text = text, surface = surface, minTouch = false })
	make("UITextSizeConstraint", {
		MinTextSize = UITheme.Webtoon.TextSize.Min,
		MaxTextSize = UITheme.Webtoon.TextSize.Button,
	}, button)
	return { button = button }
end

local function primaryButton(parent: Instance, name: string, text: string, accent: Color3)
	local button = navButton(parent, name, text, "dark").button
	button.TextTransparency = 1
	make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(Color3.new(1, 1, 1), hex("#9DAFE4")),
	}, button)

	local icon = frame(button, UDim2.fromOffset(30, 30), UDim2.new(), HUD.Ink, 47)
	icon.Name = "NavIcon"
	round(icon, 8)
	stroke(icon, accent, 1.25, 0.2)

	local function mark(x: number, y: number, w: number, h: number, angle: number?): Frame
		local part = frame(icon, UDim2.fromOffset(w, h), UDim2.fromOffset(x, y), accent, 48)
		part.Rotation = angle or 0
		round(part, 2)
		return part
	end
	if name == "Summon" then
		local card = mark(9, 5, 12, 19, -12)
		card.BackgroundTransparency = 1
		stroke(card, accent, 1.5)
		mark(12, 11, 7, 7, 45)
		mark(21, 6, 4, 4, 45)
	elseif name == "Prestige" then
		for _, y in { 9, 16 } do
			mark(7, y, 10, 3, -39)
			mark(14, y, 10, 3, 39)
		end
		mark(10, 23, 10, 2)
	elseif name == "Campaign" then
		mark(5, 8, 9, 14)
		mark(16, 8, 9, 14)
		for _, x in { 7, 18 } do
			frame(icon, UDim2.fromOffset(5, 2), UDim2.fromOffset(x, 12), HUD.Ink, 49)
			frame(icon, UDim2.fromOffset(5, 2), UDim2.fromOffset(x, 16), HUD.Ink, 49)
		end
	elseif name == "Shop" then
		local handle = mark(11, 5, 8, 9)
		handle.BackgroundTransparency = 1
		stroke(handle, accent, 1.5)
		mark(6, 11, 18, 13)
	elseif name == "More" then
		for _, x in { 6, 13, 20 } do
			mark(x, 13, 4, 4)
		end
	else
		mark(6, 11, 4, 4)
		mark(20, 11, 4, 4)
		mark(12, 7, 6, 6)
		mark(5, 16, 6, 5)
		mark(19, 16, 6, 5)
		mark(10, 15, 10, 8)
	end
	local caption = label(
		button,
		text,
		UDim2.new(),
		UDim2.new(),
		UITheme.Webtoon.TextSize.Button,
		HUD.Paper,
		UITheme.Webtoon.Faces.Action,
		47
	)
	caption.Name = "NavLabel"
	caption.TextScaled = true
	make("UITextSizeConstraint", {
		MinTextSize = UITheme.Webtoon.TextSize.Min,
		MaxTextSize = UITheme.Webtoon.TextSize.Button,
	}, caption)

	local bar = frame(button, UDim2.new(1, -22, 0, 3), UDim2.new(0, 11, 1, -5), accent, 47)
	bar.Name = "NavAccent"
	bar.Visible = false
	round(bar, 2)
	WebtoonPanel.bindPress(button, accent)
	local selectRim = WebtoonPanel.bindNavFeedback(button, icon, accent, HUD.Border)
	return { button = button, selected = bar, icon = icon, caption = caption, selectRim = selectRim }
end

local campaignNav = primaryButton(nav, "Campaign", "Campaign", Color3.fromRGB(120, 180, 255))
-- Keep these openers at their existing Root paths.
local summonNav = primaryButton(root, "Summon", "Summon", Color3.fromRGB(94, 220, 210))
local summonButton = summonNav.button
chrome(summonButton)
local heroinesNav = primaryButton(nav, "Heroines", "Roster", Color3.fromRGB(179, 165, 255))
local prestigeNav = primaryButton(nav, "Prestige", "Prestige", UITheme.Webtoon.Colors.SystemCyan)
local shopNav = primaryButton(nav, "Shop", "Shop", Color3.fromRGB(255, 207, 115))
local moreNav = primaryButton(root, "More", "More", Color3.fromRGB(184, 219, 255))
chrome(moreNav.button)
local order = { campaignNav, summonNav, heroinesNav, prestigeNav, shopNav, moreNav }
for index, entry in order do
	local button = entry.button :: any
	button.NextSelectionLeft = if index > 1 then order[index - 1].button else nil
	button.NextSelectionRight = if index < #order then order[index + 1].button else nil
end

local tutorialStagesNav = navButton(stagePanel, "TutorialStages", "Stages", "dark")
tutorialStagesNav.button.Size = UDim2.fromOffset(76, Viewport.TOUCH_MIN)
tutorialStagesNav.button.NextSelectionLeft = challengeButton

local storyNav = MurimFrame.dockButton(gui, playerGui, "Stages", "", "Stages")
local towerButton = MurimFrame.dockButton(gui, playerGui, "Tower", "", "Tower")
local todayButton = MurimFrame.dockButton(gui, playerGui, "Today", "", "Today")
local primaryNav = {
	{ control = campaignNav, panel = StorylineRemotes.PANEL_NAME },
	{ control = shopNav, panel = "Shop" },
	{ control = summonNav, panel = "SummoningHall" },
	{ control = prestigeNav, panel = "Rebirth" },
	{ control = heroinesNav, panel = "Heroes" },
}

local function onboardingStep(): OnboardingConfig.Step?
	local index = player:GetAttribute(OnboardingConfig.ATTRIBUTE)
	return if type(index) == "number" then OnboardingConfig.getStep(index) else nil
end

function arenaHud.openCampaign()
	playerGui:SetAttribute(STORYLINE_CAMPAIGN_INTENT, "tower")
	PanelRouter.open(StorylineRemotes.PANEL_NAME)
end

do
	local StoryEconomyNet = require(ReplicatedStorage.Shared.StoryEconomyNet)
	local SummoningRemotes = require(ReplicatedStorage.Shared.SummoningRemotes)
	local HeroLineupRemotes = require(ReplicatedStorage.HeroLineupRemotes)
	local HeroRoster = require(ReplicatedStorage.HeroRoster)
	local RebirthRemotes = require(ReplicatedStorage.RebirthRemotes)
	local RebirthPreview = require(ReplicatedStorage.RebirthPreview)

	local function bossReady(): boolean
		local battle = syncState
		return battle ~= nil and battle.wavesCleared >= battle.wavesPerStage
	end

	local goalLayout = { width = 220, height = Viewport.TOUCH_MIN, fits = false }
	local goalTracker: TextButton = make("TextButton", {
		Name = "GoalTracker",
		Size = UDim2.fromOffset(goalLayout.width, goalLayout.height),
		AnchorPoint = Vector2.new(0.5, 0),
		Text = "",
		AutoButtonColor = false,
		Visible = false,
		ZIndex = 35,
	}, root)
	local goalScale: UIScale = make("UIScale", {}, goalTracker)
	WebtoonPanel.dress(goalTracker, { surface = "paper", borderColor = HUD.Border, radius = 12 })
	WebtoonPanel.shadow(goalTracker, goalScale)
	WebtoonPanel.bindNavFeedback(
		goalTracker,
		label(
			goalTracker,
			"NEXT",
			UDim2.new(0, 54, 1, 0),
			UDim2.fromOffset(5, 0),
			UITheme.Webtoon.TextSize.Min,
			HUD.Action,
			UITheme.Webtoon.Faces.Caption,
			36
		),
		HUD.Active,
		HUD.Border
	)
	local goalCaption = label(
		goalTracker,
		"Keep fighting",
		UDim2.new(1, -68, 1, 0),
		UDim2.fromOffset(61, 0),
		UITheme.Webtoon.TextSize.Button,
		HUD.Ink,
		UITheme.Webtoon.Faces.Action,
		36
	)
	goalCaption.Name = "GoalAction"
	goalCaption.TextXAlignment = Enum.TextXAlignment.Left
	goalCaption.TextScaled = true
	make("UITextSizeConstraint", {
		MinTextSize = UITheme.Webtoon.TextSize.Min,
		MaxTextSize = UITheme.Webtoon.TextSize.Button,
	}, goalCaption)

	local pulseBoss = WebtoonPanel.bindReadyPulse(challengeButton, HUD.Active)
	local pulseGoal = WebtoonPanel.bindReadyPulse(goalTracker, HUD.Action)
	local prestige: RebirthRemotes.Snapshot? = nil
	local roster: HeroLineupRemotes.Snapshot? = nil
	local coins: number? = nil
	local prestigeReady, summonReady, campaignReady = false, false, false
	local trainHero: string? = nil
	local route = "Story"
	local guide: ScreenGui? = nil
	local ceremony: ScreenGui? = nil

	local function refresh()
		local atHome = PanelRouter.current() == PanelRouter.NONE and not MurimFrame.isDockOpen()
		local ready = bossReady()
		pulseBoss(atHome and ready)
		goalTracker.Visible = goalLayout.fits
			and atHome
			and not dialogue.Visible
			and not (guide and guide.Enabled)
			and not (ceremony and ceremony.Enabled)
		if prestigeReady then
			goalCaption.Text, route = "Prestige ready", "Rebirth"
		elseif summonReady then
			goalCaption.Text, route = "Summon ready", "SummoningHall"
		elseif trainHero then
			goalCaption.Text, route = "Train a fighter", "Heroes"
		elseif campaignReady then
			goalCaption.Text, route = "Next Campaign act", StorylineRemotes.PANEL_NAME
		else
			goalCaption.Text, route = if ready then "Challenge the Boss" else "Keep fighting", "Story"
		end
		pulseGoal(route ~= "Story" or ready)
	end

	local function refreshPrestige()
		local state = prestige
		local cleared = player:GetAttribute("BattleHighestStage")
		prestigeReady = state ~= nil
			and RebirthPreview.build({
				daoSeals = state.daoSeals,
				bestStage = state.bestStage,
				runStart = state.runStart,
				ranks = state.ranks,
				cleared = if typeof(cleared) == "number" then cleared else state.highestCleared,
			}).eligible
		refresh()
	end

	local function refreshTraining()
		trainHero = nil
		local state = roster
		if state and coins ~= nil then
			local won = coins + state.reserveGold
			local bestCost = math.huge
			for id, hero in state.heroes do
				local cost = HeroRoster.getLevelCost(hero.level)
				if
					hero.level < HeroRoster.getLevelCap(hero.stars, hero.ascension)
					and won >= cost
					and (cost < bestCost or (cost == bestCost and trainHero ~= nil and id < trainHero))
				then
					trainHero, bestCost = id, cost
				end
			end
		end
		refresh()
	end

	goalTracker.Activated:Connect(function()
		MurimFrame.setDockOpen(false)
		if route == StorylineRemotes.PANEL_NAME then
			arenaHud.openCampaign()
		else
			if route == "Heroes" and trainHero then
				playerGui:SetAttribute(OnboardingConfig.RECRUIT_FOCUS_ATTRIBUTE, trainHero)
			end
			PanelRouter.open(route)
		end
	end)

	local function watchOverlay(child: Instance)
		if child:IsA("ScreenGui") and (child.Name == "Onboarding" or child.Name == "RebirthCinematic") then
			if child.Name == "Onboarding" then
				guide = child
			else
				ceremony = child
			end
			child:GetPropertyChangedSignal("Enabled"):Connect(refresh)
			child.Destroying:Connect(function()
				if guide == child then
					guide = nil
				elseif ceremony == child then
					ceremony = nil
				end
				refresh()
			end)
			refresh()
		end
	end
	for _, child in playerGui:GetChildren() do
		watchOverlay(child)
	end
	playerGui.ChildAdded:Connect(watchOverlay)
	dialogue:GetPropertyChangedSignal("Visible"):Connect(refresh)
	player:GetAttributeChangedSignal("BattleHighestStage"):Connect(refreshPrestige)

	-- Other screens request their snapshots. The tracker only listens.
	task.spawn(function()
		RebirthRemotes.getRemote(RebirthRemotes.SYNC).OnClientEvent:Connect(function(state: RebirthRemotes.Snapshot)
			prestige = state
			refreshPrestige()
		end)
	end)
	task.spawn(function()
		SummoningRemotes.getRemote(SummoningRemotes.SYNC).OnClientEvent
			:Connect(function(state: SummoningRemotes.Snapshot)
				summonReady = state.edicts >= state.standard.costPerPull
				refresh()
			end)
	end)
	task.spawn(function()
		HeroLineupRemotes.getRemote(HeroLineupRemotes.SYNC).OnClientEvent
			:Connect(function(state: HeroLineupRemotes.Snapshot)
				roster = state
				refreshTraining()
			end)
	end)
	task.spawn(function()
		StoryEconomyNet.getRemote(StoryEconomyNet.StoryEconomySync).OnClientEvent
			:Connect(function(state: StoryEconomyNet.Snapshot)
				coins = state.coins
				refreshTraining()
			end)
	end)
	task.spawn(function()
		StorylineRemotes.getRemote(StorylineRemotes.SYNC).OnClientEvent
			:Connect(function(state: StorylineRemotes.Snapshot)
				local progress = state.towerCampaign
				campaignReady = progress ~= nil
					and TowerCampaignConfig.totalCleared(progress) < TowerCampaignConfig.TOTAL_ACTS
				refresh()
			end)
	end)
	arenaHud.refreshGoal = refresh

	function arenaHud.layoutGoal(
		scale: number,
		gutterStart: Vector2,
		rail: Vector2,
		controlsTop: number,
		navTop: number,
		stageBottom: number
	)
		local unit = 1 / scale
		local gap = Viewport.GAP_MIN
		goalScale.Scale = unit
		local gutterWidth = math.floor((rail.Y - gutterStart.X) * scale - gap - 4)
		local besideStrip = gutterWidth >= 200
		local goalWidth = if besideStrip then math.min(goalLayout.width, gutterWidth) else goalLayout.width
		goalTracker.Size = UDim2.fromOffset(goalWidth, goalLayout.height)
		if besideStrip then
			goalTracker.Position = UDim2.fromOffset(gutterStart.X + (gap + goalWidth / 2) * unit, gutterStart.Y)
			goalLayout.fits = gutterStart.Y + goalLayout.height * unit <= navTop
		else
			local goalY = controlsTop - (goalLayout.height + gap) * unit
			goalTracker.Position = UDim2.fromOffset((rail.X + rail.Y) / 2, goalY)
			goalLayout.fits = rail.Y - rail.X >= goalLayout.width * unit and goalY >= stageBottom + gap * unit
		end
		refresh()
	end
end

local function refreshNav()
	local activePanel = PanelRouter.current()
	local dockOpen = MurimFrame.isDockOpen()
	for _, entry in primaryNav do
		local selected = activePanel == entry.panel
		entry.control.button.BackgroundColor3 = if selected then HUD.PanelActive else HUD.Panel
		entry.control.selected.Visible = selected
		entry.control.selectRim(selected)
	end
	MurimFrame.setDockActive(towerButton, activePanel == TOWER_HUB_PANEL or activePanel == "Tower")
	MurimFrame.setDockActive(todayButton, activePanel == AgendaConfig.PANEL_NAME)
	moreNav.button.BackgroundColor3 = if dockOpen then HUD.PanelActive else HUD.Panel
	moreNav.selected.Visible = dockOpen
	moreNav.selectRim(dockOpen)
	local step = onboardingStep()
	tutorialStagesNav.button.Visible = step ~= nil and step.id == "open_story" and activePanel == PanelRouter.NONE
	arenaHud.refreshGoal()
end

-- Responsive HUD layout -------------------------------------------------------------------------------

local PHONE_CONTROL = Vector2.new(56, Viewport.TOUCH_MIN)
local audioScale: UIScale? = nil

local function layoutChrome()
	local scale = rootScale.Scale
	local phone = Viewport.isPhone()
	local compact = Viewport.class() ~= "desktop"
	-- One rendered pixel in arena units, and the factor that undoes the scale on compact HUD chrome.
	local unit = 1 / scale
	local k = if compact then unit else 1
	local insets = Viewport.insets()
	local left, top, right, bottom = insets.left * unit, insets.top * unit, insets.right * unit, insets.bottom * unit
	local topbar = Viewport.topbar()
	for _, chromeScale in chromeScales do
		chromeScale.Scale = k
	end
	local gap = Viewport.GAP_MIN
	local usableWidth = (root.Size.X.Offset - left - right) * scale
	local badgeWidth = math.clamp(math.floor(usableWidth * 0.30), 96, 172)
	local pillWidth = math.clamp(math.floor((usableWidth - badgeWidth - 6 * gap) / #walletPills), 40, 106)

	-- Name board
	avatarRing.Visible = not compact
	ribbon.Visible = not phone
	if compact then
		playerBadge.Size = UDim2.fromOffset(badgeWidth, if phone then 46 else 62)
		nameLabel.Position = UDim2.fromOffset(6, -2)
		nameLabel.Size = UDim2.fromOffset(badgeWidth - 12, 24)
		cpBar.Position = UDim2.fromOffset(12, 24)
		cpBar.Size = UDim2.fromOffset(badgeWidth - 17, 22)
		cpSeal.Size = UDim2.fromOffset(26, 26)
		cpSeal.Position = UDim2.new(0, -4, 0.5, -13)
		ribbon.Size = UDim2.fromOffset(badgeWidth - 8, 15)
		ribbon.Position = UDim2.fromOffset(4, playerBadge.Size.Y.Offset - ribbon.Size.Y.Offset)
	else
		playerBadge.Size = UDim2.fromOffset(240, 72)
		nameLabel.Position = UDim2.fromOffset(70, 5)
		nameLabel.Size = UDim2.fromOffset(158, 23)
		cpBar.Position = UDim2.fromOffset(74, 29)
		cpBar.Size = UDim2.fromOffset(154, 20)
		cpSeal.Size = UDim2.fromOffset(27, 24)
		cpSeal.Position = UDim2.new(0, -4, 0.5, -12)
		ribbon.Size = UDim2.fromOffset(158, 17)
		ribbon.Position = UDim2.fromOffset(70, 51)
	end
	-- On compact screens: under Roblox's top bar, name board left and wallet right.
	local rowTwo = insets.top + math.max(Viewport.SHEET_HEADER, topbar.Height) + gap
	if compact then
		playerBadge.Position = UDim2.fromOffset(left + (gap + 8) * unit, rowTwo * unit)
	else
		-- Keep the badge right of Roblox's top-left menu buttons (TopbarInset is in screen pixels).
		playerBadge.Position = UDim2.fromOffset(math.max(BADGE_MIN_X + left, topbar.Min.X * unit + 12), 12 + top)
	end

	-- Wallet: two icon + number plaques
	for _, pill in walletPills do
		pill.Size = UDim2.fromOffset(if compact then pillWidth else 110, if compact then 36 else 40)
	end
	walletList.Padding = UDim.new(0, if compact then gap else 14)
	if compact then
		wallet.Size = UDim2.fromOffset(pillWidth * #walletPills + gap * (#walletPills - 1), 40)
		wallet.Position = UDim2.new(1, -(right + gap * unit), 0, rowTwo * unit)
	else
		wallet.Size = UDim2.fromOffset(110 * #walletPills + 14 * (#walletPills - 1), 40)
		wallet.Position = UDim2.new(1, -14 - right, 0, 14 + top)
	end

	-- The match strip sits below the account/wallet row and keeps its controls inside the panel.
	local stageWidth = if compact then math.min(usableWidth - 2 * gap, if phone then 300 else 390) else 490
	local stageTop = if compact then (rowTwo + (if phone then 53 else 70)) * unit else top + 76
	local stageCenter = (left - right) / 2
	stagePanel.Position = UDim2.new(0.5, stageCenter, 0, stageTop)
	stagePanel.Size = UDim2.fromOffset(stageWidth, if compact then 120 else 116)
	local meters = stageWidth - (if compact then 36 else 194)
	stageCard.Size = UDim2.fromOffset(meters, if compact then 25 else 32)
	stageTitle.TextSize = if compact then 22 else 30
	local stageTitleWidth = if compact then 112 else 140
	farmWorldLabel.Position = UDim2.fromOffset(stageTitleWidth, 0)
	farmWorldLabel.Size = UDim2.new(1, -stageTitleWidth, 1, 0)
	stageTitle.Size = if farmWorldLabel.Text ~= "" then UDim2.new(0, stageTitleWidth, 1, 0) else UDim2.fromScale(1, 1)
	progressTrack.Size = UDim2.fromOffset(meters, 5)
	progressTrack.Position = UDim2.fromOffset(18, if compact then 39 else 47)
	waveBar.Size = UDim2.fromOffset(meters, 23)
	waveBar.Position = UDim2.fromOffset(18, if compact then 48 else 65)
	rewardPill.Visible = not compact
	if compact then
		challengeButton.Size = UDim2.fromOffset(stageWidth - 112, Viewport.TOUCH_MIN)
		challengeButton.Position = UDim2.fromOffset(12, 74)
	else
		challengeButton.Size = UDim2.fromOffset(142, math.max(48, math.ceil(Viewport.TOUCH_MIN * unit)))
		challengeButton.Position = UDim2.new(1, -160, 0, 46)
	end
	challengeButton.TextSize = if compact then 17 else 19

	local versusWidth = math.floor((stageWidth - 68) / 2)
	for index, side in
		{
			{ name = squadName, health = squadFill.Parent :: Frame },
			{ name = bossName, health = bossFill.Parent :: Frame },
		}
	do
		local x = if index == 1 then 8 else stageWidth - versusWidth - 8
		side.name.Size = UDim2.fromOffset(versusWidth, 20)
		side.name.Position = UDim2.fromOffset(x, 5)
		side.health.Size = UDim2.fromOffset(versusWidth, 24)
		side.health.Position = UDim2.fromOffset(x, 26)
	end
	tutorialStagesNav.button.Position = if compact then UDim2.new(1, -88, 0, 74) else UDim2.new(1, -91, 1, 6)

	-- Center the primary row in the safe space between the arena controls and audio toggles.
	local audioNode = root:FindFirstChild("AudioToggle")
	local audio: Frame? = if audioNode and audioNode:IsA("Frame") then audioNode else nil
	if audio then
		local held = audioScale or audio:FindFirstChildOfClass("UIScale") or make("UIScale", {}, audio)
		audioScale = held
		held.Scale = k
	end

	local controlWidth = if compact then PHONE_CONTROL.X else 76
	local controlHeight = if compact then PHONE_CONTROL.Y else 36
	for _, button in { skipButton, speedButton } do
		button.Size = UDim2.fromOffset(controlWidth, controlHeight)
	end
	local controlsWidth = (controlWidth * 2 + gap) * k
	local audioWidth = if audio then (48 * 2 + gap) * k else 0
	local from = left + gap * unit
	local to = root.Size.X.Offset - right - gap * unit
	local available = to - from
	local gapWidth = gap * k
	local navCount = #order
	local sideWidth = controlsWidth + audioWidth + gapWidth * (if audio then 2 else 1)
	local minNavWidth = (navCount * 78 + (navCount - 1) * gap) * k
	local split = sideWidth + minNavWidth > available
	local navFrom = if split then from else from + controlsWidth + gapWidth
	local navTo = if split then to else to - audioWidth - (if audio then gapWidth else 0)
	local columns = if navTo - navFrom < minNavWidth then 3 else navCount
	local rows = math.ceil(navCount / columns)
	local height = if rows > 1 then 55 else NAV_BUTTON_HEIGHT
	local width = math.clamp(
		math.floor(((navTo - navFrom) / k - (columns - 1) * gap) / columns),
		Viewport.TOUCH_MIN,
		if compact then 130 else 160
	)
	local navWidth = width * columns + gap * (columns - 1)
	local navHeight = rows * height + gap * (rows - 1)
	local navCenter = (navFrom + navTo) / 2
	local barBottom = bottom + 6 * unit
	local controlBottom = barBottom + (if split then (navHeight + gap) * k else 4 * unit)
	controls.Size = UDim2.fromOffset(controlWidth * 2 + gap, controlHeight)
	controls.Position = UDim2.new(0, from, 1, -controlBottom)
	if audio then
		audio.AnchorPoint = Vector2.new(1, 1)
		audio.Size = UDim2.fromOffset(48 * 2 + gap, if phone then Viewport.TOUCH_MIN else 30)
		audio.Position = UDim2.new(1, -right - gap * unit, 1, -controlBottom)
	end

	nav.Size = UDim2.fromOffset(navWidth, navHeight)
	nav.Position = UDim2.new(0, navCenter, 1, -barBottom)
	for index, entry in order do
		local button = entry.button
		local x = ((index - 1) % columns) * (width + gap)
		local y = ((index - 1) // columns) * (height + gap)
		button.Size = UDim2.fromOffset(width, height)
		local stacked = width < 138 or rows > 1
		entry.icon.Position = if stacked then UDim2.new(0.5, -15, 0, 3) else UDim2.fromOffset(12, 18)
		entry.caption.Position = if stacked then UDim2.fromOffset(3, 33) else UDim2.fromOffset(48, 4)
		entry.caption.Size = if stacked then UDim2.new(1, -6, 0, height - 38) else UDim2.new(1, -56, 1, -9)
		button.Position = if button.Parent == root
			then UDim2.new(0, navCenter + (x - navWidth / 2) * k, 1, -barBottom + (y - navHeight) * k)
			else UDim2.fromOffset(x, y)
		local selection = button :: any
		selection.NextSelectionUp = if index > columns then order[index - columns].button else nil
		selection.NextSelectionDown = if index + columns <= navCount then order[index + columns].button else nil
	end

	-- Use the right gutter beside the strip when it fits, or the space above the bottom controls.
	local stageRight = (root.Size.X.Offset + stageWidth * k) / 2 + stageCenter
	local navTop = root.Size.Y.Offset - barBottom - navHeight * k
	local controlsTop = math.min(navTop, root.Size.Y.Offset - controlBottom - controlHeight * k)
	arenaHud.layoutGoal(
		scale,
		Vector2.new(stageRight, stageTop),
		Vector2.new(from, to),
		controlsTop,
		navTop,
		stageTop + (stagePanel.Size.Y.Offset + (if compact then 0 else 50)) * k
	)

	local clearance = math.max(navHeight + gap, if split then navHeight + controlHeight + gap * 2 else 0)
	dialogueScale.Scale = if phone then k * math.min(1, available * scale / 760) else 1
	dialogue.Position =
		UDim2.new(0.5, 0, 1, -barBottom - math.max(clearance * k, (NAV_HEIGHT + 2) * (if phone then 0 else 1)))
end

moreNav.button.Activated:Connect(function()
	if PanelRouter.current() == PanelRouter.NONE then
		MurimFrame.setDockOpen(not MurimFrame.isDockOpen())
	end
end)
UserInputService.InputBegan:Connect(function(input: InputObject)
	if input.KeyCode == Enum.KeyCode.ButtonB and MurimFrame.isDockOpen() then
		MurimFrame.setDockOpen(false)
	end
end)
MurimFrame.onDockChanged(refreshNav)
player:GetAttributeChangedSignal(OnboardingConfig.ATTRIBUTE):Connect(function()
	refreshNav()
end)
root.ChildAdded:Connect(function(child: Instance)
	if child.Name == "AudioToggle" then
		layoutChrome()
	end
end)

-- Farm Stages --------------------------------------------------------------------------------------

local farmSize = Vector2.new(632, 472)
local modalShade = frame(gui, UDim2.fromScale(1, 1), UDim2.new(), HUD.Ink, 60)
modalShade.Name = "FarmStagesShade"
modalShade.BackgroundTransparency = 0.35
modalShade.Active = true
local modalBackdrop = PanelRouter.backdrop(modalShade, 1)

local modal = frame(modalShade, UDim2.fromOffset(farmSize.X, farmSize.Y), UDim2.fromScale(0.5, 0.5), HUD.Panel, 61)
modal.Name = "FarmStages"
modal.AnchorPoint = Vector2.new(0.5, 0.5)
modal.Active = true
WebtoonPanel.dress(modal, { surface = "dark", borderColor = HUD.Border, radius = 8 })
modal.BackgroundColor3 = HUD.Panel

local farmTitle = label(
	modal,
	"Farm Stages",
	UDim2.new(1, -84, 0, Viewport.TOUCH_MIN),
	UDim2.fromOffset(16, 8),
	UITheme.Webtoon.TextSize.Heading,
	HUD.Paper,
	UITheme.Webtoon.Faces.Heading,
	62
)
farmTitle.TextXAlignment = Enum.TextXAlignment.Left

local closeModal: TextButton = make("TextButton", {
	Name = "Close",
	Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN),
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -8, 0, 8),
	Selectable = true,
	ZIndex = 63,
}, modal)
WebtoonPanel.button(closeModal, { surface = "system", text = UITheme.Glyphs.Close, minTouch = false })

local stageList: ScrollingFrame = make("ScrollingFrame", {
	Name = "StageList",
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ScrollBarThickness = 4,
	ScrollBarImageColor3 = HUD.Active,
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollingDirection = Enum.ScrollingDirection.Y,
	Selectable = false,
	ZIndex = 62,
}, modal)
local stageHeight = 112
local stageGap = Viewport.GAP_MIN
make("UIListLayout", { Padding = UDim.new(0, stageGap), SortOrder = Enum.SortOrder.LayoutOrder }, stageList)
local stagesLoading = label(
	modal,
	"Loading stage progress…",
	UDim2.new(1, -24, 0, 32),
	UDim2.fromOffset(12, 60),
	UITheme.Webtoon.TextSize.Caption,
	HUD.Light,
	UITheme.Webtoon.Faces.Caption,
	63
)

local function measureFarmStages(room: Vector2): Vector2
	local phone = Viewport.isPhone()
	local size = Vector2.new(math.min(room.X, farmSize.X), math.min(room.Y, farmSize.Y))
	local listTop = if phone then 8 else 60
	modal.Size = UDim2.fromOffset(size.X, size.Y)
	farmTitle.Visible = not phone
	stageList.Size = UDim2.new(1, -16, 1, -(listTop + 8))
	stageList.Position = UDim2.fromOffset(8, listTop)
	stagesLoading.Position = UDim2.fromOffset(12, listTop)
	return size
end

type StageRow = {
	button: TextButton,
	border: UIStroke,
	number: TextLabel,
	boss: TextLabel,
	reward: TextLabel,
}
local stageRows: { [number]: StageRow } = {}

local function ensureStageRow(index: number): StageRow
	local existing = stageRows[index]
	if existing then
		return existing
	end
	local caption = UITheme.Webtoon.Faces.Caption
	local row = frame(stageList, UDim2.new(1, -8, 0, stageHeight), UDim2.new(), HUD.PanelActive, 63)
	row.Name = `Stage{index}`
	row.LayoutOrder = index
	local border = WebtoonPanel.dress(row, { surface = "dark", borderColor = HUD.Border, radius = 6 })
	row.BackgroundColor3 = HUD.PanelActive

	local badge = frame(row, UDim2.fromOffset(44, 42), UDim2.fromOffset(12, 10), HUD.Ink, 64)
	round(badge, 4)
	local number = label(badge, tostring(index), UDim2.fromScale(1, 1), UDim2.new(), 22, HUD.Light, caption, 65)
	local title =
		label(row, `Farm Stage {index}`, UDim2.new(1, -78, 0, 24), UDim2.fromOffset(66, 8), 19, HUD.Paper, caption, 64)
	title.Name = "FarmStageTitle"
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextTruncate = Enum.TextTruncate.AtEnd
	local boss = label(row, "", UDim2.new(1, -78, 0, 22), UDim2.fromOffset(66, 32), 16, HUD.Light, caption, 64)
	boss.Name = "FarmBossName"
	boss.TextXAlignment = Enum.TextXAlignment.Left
	boss.TextTruncate = Enum.TextTruncate.AtEnd

	local reward = label(
		row,
		"",
		UDim2.new(1, -142, 0, Viewport.TOUCH_MIN),
		UDim2.fromOffset(12, 58),
		UITheme.Webtoon.TextSize.Caption,
		HUD.Light,
		caption,
		64
	)
	reward.TextXAlignment = Enum.TextXAlignment.Left
	reward.TextTruncate = Enum.TextTruncate.AtEnd

	local button: TextButton = make("TextButton", {
		Name = "Action",
		Size = UDim2.fromOffset(112, Viewport.TOUCH_MIN),
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -10, 0, 58),
		ZIndex = 64,
	}, row)
	WebtoonPanel.button(button, { surface = "system", minTouch = false, radius = 4 })
	button.Activated:Connect(function()
		local s = syncState
		if s and index <= s.currentStage and PanelRouter.isOpen("Story") then
			BattleRemotes.get(BattleRemotes.ChallengeStage):FireServer(index)
			PanelRouter.close("Story")
		end
	end)

	local entry = { button = button, border = border, number = number, boss = boss, reward = reward }
	stageRows[index] = entry
	return entry
end

local shouldRevealStage = false

local function refreshStageList()
	local s = syncState
	if not s then
		return
	end
	stagesLoading.Visible = false
	local shown = math.max(BattleConfig.STORY_STAGE_COUNT, s.currentStage)
	local farmBossName = BattleConfig.getIdleFarmRoster(s.worldId).boss.name
	for index = 1, shown do
		local entry = ensureStageRow(index)
		entry.boss.Text = farmBossName
		local story = BattleConfig.getStoryStage(index)
		local cleared = index <= s.highestCleared
		local isCurrentStage = index == s.currentStage
		local enabled = index <= s.currentStage
		local reward = if cleared then story.repeatGold else story.firstClearGold
		entry.button.Text = if cleared then "Replay" elseif isCurrentStage then "Challenge" else "Locked"
		entry.button.BackgroundColor3 = if isCurrentStage then HUD.Action elseif enabled then HUD.Ink else HUD.Panel
		entry.button.Active = enabled
		entry.button.Selectable = enabled
		entry.button.AutoButtonColor = enabled
		entry.button.TextColor3 = if enabled then HUD.Paper else HUD.Light
		entry.border.Color = if isCurrentStage then HUD.Active else HUD.Border
		entry.number.TextColor3 = if isCurrentStage then HUD.Active else HUD.Light
		entry.reward.Text = if enabled then `+{formatNumber(reward)} Won` else ""
	end

	if shouldRevealStage then
		shouldRevealStage = false
		task.defer(function()
			if not PanelRouter.isOpen("Story") then
				return
			end
			local contentHeight = shown * (stageHeight + stageGap) - stageGap
			local maxScroll = math.max(0, contentHeight - stageList.AbsoluteSize.Y)
			local currentRowOffset = (s.currentStage - 1) * (stageHeight + stageGap)
			stageList.CanvasPosition = Vector2.new(0, math.clamp(currentRowOffset, 0, maxScroll))
			local target = stageRows[s.currentStage]
			if target and UserInputService.GamepadEnabled then
				GuiService.SelectedObject = target.button
			end
		end)
	end
end

PanelRouter.register("Story", {
	roots = { modalShade },
	button = storyNav,
	close = { closeModal, modalBackdrop },
	onOpen = function()
		shouldRevealStage = true
		refreshStageList()
	end,
	onClose = function()
		shouldRevealStage = false
		local selected = GuiService.SelectedObject
		if selected and selected:IsDescendantOf(modal) then
			GuiService.SelectedObject = nil
		end
	end,
})

-- Sync rendering ------------------------------------------------------------------------------------

local function formatBalance(value: number): string
	if value >= 1e12 then
		return string.format("%.1fT", value / 1e12)
	elseif value >= 1e9 then
		return string.format("%.1fB", value / 1e9)
	end
	return formatNumber(value)
end

-- The wallet shows the balances upgrades really spend: Coins and Gems from the purse (Shared/Economy
-- attributes set by StoryEconomyService).
for attribute, textLabel in
	{
		[Economy.COINS_ATTRIBUTE] = goldValue,
		[Economy.GEMS_ATTRIBUTE] = gemValue,
	} :: { [string]: TextLabel }
do
	local function show()
		local value = player:GetAttribute(attribute)
		textLabel.Text = formatBalance(if typeof(value) == "number" then value else 0)
	end
	player:GetAttributeChangedSignal(attribute):Connect(show)
	show()
end

local function onSync(payload: BattleRemotes.SyncPayload)
	local prior = syncState
	local wasReady = prior ~= nil
		and prior.currentStage == payload.currentStage
		and prior.wavesCleared >= prior.wavesPerStage
	syncState = payload
	speed = payload.speed
	CombatVFX.setSpeed(payload.speed)
	CombatFeelFX.setSpeed(payload.speed)
	speedButton.Text = `{payload.speed}x`
	cpValue.Text = formatNumber(payload.teamPower)
	ribbonText.Text = `Level {payload.level}`
	arenaHud.setFill(xpFill, math.clamp(payload.xp / payload.xpNext, 0, 1), 0.3)

	stageTitle.Text = `Stage {payload.currentStage}`
	arenaHud.setFill(progressFill, payload.wavesCleared / payload.wavesPerStage, 0.3)
	local ready = payload.wavesCleared >= payload.wavesPerStage
	challengeButton.Text = if ready then "Challenge Boss!" else "Challenge Boss"
	if ready and not wasReady and not WebtoonPanel.isReducedMotion() then
		challengeStroke.Transparency = 0.45
		tween(challengeStroke, 0.2, { Transparency = 0 })
	end
	challengeButton.BackgroundColor3 = if ready then HUD.Light else HUD.Action
	challengeButton.TextColor3 = if ready then HUD.Ink else HUD.Paper
	challengeStroke.Color = if ready then HUD.Active else HUD.Border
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
		C.Won,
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
	if activeDialogue then
		closeDialogue()
	end
	battleGeneration += 1
	local previous = current
	local resumed = if previous and previous.id == payload.id then previous else nil
	local reuse = previous
		and previous.id ~= payload.id
		and previous.mode == "idle"
		and payload.mode == "idle"
		and not payload.storyline
	local retained = clearField(if reuse then payload.allies else nil)
	CombatVFX.clear()
	CombatFeelFX.clear()
	local bossUid: string? = nil
	for _, unit in payload.allies do
		local art = if retained then retained[unit.uid] else nil
		if retained then
			retained[unit.uid] = nil
		end
		spawnUnit(unit, art)
	end
	for _, unit in payload.enemies do
		spawnUnit(unit)
		if unit.isBoss then
			bossUid = unit.uid
			bossName.Text = unit.name
		end
	end
	scenery.setBossWave(bossUid ~= nil)
	local worldId = ArenaScenery.worldIdForBattle(
		payload.mode,
		payload.storyline,
		payload.stage,
		payload.stageName,
		payload.worldId
	)
	scenery.setWorld(worldId)
	local active: Current = {
		id = payload.id,
		mode = payload.mode,
		stage = payload.stage,
		round = if resumed then resumed.round else 1,
		roundCap = payload.roundCap,
		crewTagIn = if resumed then resumed.crewTagIn else nil,
		lightningStep = if resumed then resumed.lightningStep else nil,
		ended = if resumed then resumed.ended else nil,
		bossUid = bossUid,
	}
	current = active
	if not resumed and type(AudioConfig) == "table" then
		-- AudioManager refreshes on the battle id change, once the world is set.
		player:SetAttribute(AudioConfig.ACTIVE_WORLD_ID_ATTRIBUTE, worldId)
		player:SetAttribute(AudioConfig.ACTIVE_BATTLE_ID_ATTRIBUTE, payload.id)
	end
	local farmWorld = if worldId and not payload.storyline then TowerCampaignConfig.getWorld(worldId) else nil
	arenaHud.setHeader(payload.mode, if farmWorld and payload.mode == "idle" then farmWorld.shortName else nil)
	arenaHud.renderRound(active)
	local stageName = if farmWorld then farmWorld.name else payload.stageName
	vsStageText.Text = `Stage {payload.stage} · {stageName}`
	rewardText.Text = if payload.storyline then "" else `Clear +₩{formatNumber(payload.reward.gold)}`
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
	if active and active.id == payload.id and not active.ended then
		arenaHud.setRound(active, payload.round, payload.crewTagIn, false, payload.lightningStep)
	end
end

local function onAction(payload: BattleRemotes.ActionPayload)
	local active = current
	if not active or active.id ~= payload.id then
		return
	end
	if active.mode == "story" and not active.ended then
		arenaHud.setRound(active, payload.round, payload.crewTagIn, true)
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
	local boxerHook = active.mode == "story" and actor.snapshot.isBoss and action.techniqueId == "boxer_rookie"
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
		-- The persistent charge card already names Body Hook and keeps the arena readable on phones.
		if action.phase == 2 and not boxerHook then
			CombatFeelFX.skill("boss", CombatFeel.SECOND_FORM, facing)
		end
		applyMeters()
		arenaHud.showAbilitySurge(active, payload.abilitySurge)
		return
	end
	local cast = action.kind == "technique" or action.kind == "interrupt"
	-- Blows are drawn with the feel of a skill when they come from a signature technique.
	local feelKind: "hit" | "heal" | "skill" = if cast then "skill" elseif action.kind == "heal" then "heal" else "hit"
	local results: { Techniques.Result } = {}
	local signature: CombatVFX.SignatureStyle? = nil
	local signatureTargets: { UDim2 } = {}
	if cast then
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
			local techniqueLabel = if boxerHook and action.weakened then "Body Hook weakened" else technique.english
			CombatFeelFX.skill(banner, techniqueLabel, facing)
			signature = CombatVFX.resolveSignature(
				if fx then fx.heroId else nil,
				action.techniqueId,
				action.techniqueKind or technique.kind,
				actor.snapshot.isBoss
			)
			if signature then
				if signature.kind == "heal" then
					signatureTargets = marked.heal
				else
					for _, hit in action.hits do
						local view = views[hit.target]
						if view and view.alive then
							table.insert(signatureTargets, view.home)
						end
					end
				end
			end
			if #marked.interrupt > 0 then
				-- The stun staggered a boss gathering force: its seal shatters (it will gather again).
				CombatFeelFX.flourish("interrupt", marked.interrupt, facing)
				CombatFeelFX.stamp("broken")
			elseif not signature then
				CombatFeelFX.flourish(technique.kind, marked[technique.kind] or {}, facing)
				if resisted then
					-- Steadfast (抗): the stun did not take.
					CombatFeelFX.stamp("resisted")
				end
			end
		end
		if not signature then
			CombatVFX.qiGathering(actor.home, style)
		end
	end
	local function land(): number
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
				signature = signature ~= nil,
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
				-- 相剋 the server has already added the bonus; this only marks the numeral.
				local countered = hit.amount > 0
					and BattleConfig.counterMultiplier(actor.snapshot.faction, view.snapshot.faction) > 1
				CombatFeelFX.number(hit.target, view.home, feelKind, hit.amount, hit.crit, countered)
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
		arenaHud.showAbilitySurge(active, payload.abilitySurge)
		if current == active and active.lightningStep then
			arenaHud.renderRound(active)
		end
		refreshBars()
		return hold
	end
	if signature then
		CombatVFX.playSignature(signature, actor.container, actor.home, facing, signatureTargets, function()
			land()
		end)
	else
		lunge(actor, if action.kind == "heal" then nil else firstTarget, land)
	end
end

local function onEnd(payload: BattleRemotes.EndPayload)
	local active = current
	if not active or active.id ~= payload.id then
		return
	end
	if type(AudioConfig) == "table" and player:GetAttribute(AudioConfig.ACTIVE_BATTLE_ID_ATTRIBUTE) == payload.id then
		player:SetAttribute(AudioConfig.ACTIVE_BATTLE_ID_ATTRIBUTE, nil)
		player:SetAttribute(AudioConfig.ACTIVE_WORLD_ID_ATTRIBUTE, nil)
	end
	active.ended = true
	arenaHud.setRound(active, active.round, nil)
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
			local coins = if rewards.gold > 0 then `  +{formatNumber(rewards.gold)} Won` else ""
			toast(`{if payload.firstClear then "Stage cleared" else "Victory"}{coins}`)
		elseif payload.result == "timeout" then
			toast("Round limit reached", C.Crimson)
		elseif payload.result == "defeat" then
			toast("Defeated", C.Crimson)
		end
	elseif payload.result == "victory" and rewards then
		CombatFeelFX.stamp("wave")
		if rewards.gold > 0 then
			walletFloat(`+{formatNumber(rewards.gold)}`)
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
		BattleRemotes.get(BattleRemotes.ChallengeStage):FireServer(s.currentStage)
	end
end)

campaignNav.button.Activated:Connect(function()
	if PanelRouter.isOpen(StorylineRemotes.PANEL_NAME) then
		PanelRouter.close(StorylineRemotes.PANEL_NAME)
		return
	end
	arenaHud.openCampaign()
end)
-- StoryEconomyUI registers this same panel with the router.
PanelRouter.opener(shopNav.button, "Shop")
PanelRouter.opener(towerButton, TOWER_HUB_PANEL)
PanelRouter.opener(heroinesNav.button, "Heroes")
PanelRouter.opener(prestigeNav.button, "Rebirth")
PanelRouter.opener(summonButton, "SummoningHall")
PanelRouter.opener(todayButton, AgendaConfig.PANEL_NAME)
PanelRouter.opener(tutorialStagesNav.button, "Story")

PanelRouter.onChanged(function()
	MurimFrame.setDockOpen(false)
	refreshNav()
end)
refreshNav()

-- Render the courtyard first; BattleRemotes.get waits on the server's remotes folder.
gui.Parent = playerGui

-- On a phone the farm stages open in a near-fullscreen sheet under the unscaled ScreenGui.
measureFarmStages(Viewport.size())
PhoneSheet.attach({
	panel = modal,
	designSize = farmSize,
	measure = measureFarmStages,
	style = "webtoon",
	hide = closeModal,
	title = "Farm Stages",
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
BattleRemotes.get(BattleRemotes.BattleSync).OnClientEvent:Connect(function(payload: BattleRemotes.SyncPayload)
	onSync(payload)
	arenaHud.refreshGoal()
end)
BattleRemotes.get(BattleRemotes.RequestSync):FireServer()
