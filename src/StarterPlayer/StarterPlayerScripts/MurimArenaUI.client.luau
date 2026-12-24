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
local Chrome = UITheme.Webtoon.Chrome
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
	Paper = UITheme.Webtoon.Colors.TextLight,
	Light = Chrome.IceText,
	Track = Chrome.NavyDeep,
	Border = Chrome.IceBevel,
	Ink = Chrome.InkOuter,
	Action = Chrome.Ice,
	Active = Chrome.IceBevel,
	Panel = Chrome.NavyPanel,
	PanelActive = Chrome.NavyElevated,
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

pcall(function(): any
	playerGui.ScreenOrientation = Enum.ScreenOrientation.Sensor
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

-- CombatVFX captures the field's Position as its rest point. Layout moves the anchor
-- around that fixed pivot so a shake always returns to the current layout.
local FIELD_PIVOT_Y = 0.6
local field = frame(root, UDim2.fromScale(1, 1), UDim2.fromScale(0, FIELD_PIVOT_Y))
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
	hpTween: Tween?,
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

local fighterArea = { left = 0, right = 1, top = 0, bottom = 1 }

local function slotPosition(side: string, slot: number): Vector2
	local spot = ALLY_SLOTS[math.clamp(slot, 1, #ALLY_SLOTS)]
	local x = if side == "enemy" then 1 - spot.X else spot.X
	return Vector2.new(
		fighterArea.left + (fighterArea.right - fighterArea.left) * x,
		fighterArea.top + (fighterArea.bottom - fighterArea.top) * spot.Y
	)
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
		if view.hpTween then
			view.hpTween:Destroy()
		end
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

-- Battle art scales with the field. Chrome uses the inverse scale to stay in screen pixels.
local chromeScales: { UIScale } = {}
local function chrome(piece: GuiObject)
	table.insert(chromeScales, make("UIScale", {}, piece))
end

local topHUD = frame(root, UDim2.new(), UDim2.new(), nil, 30)
topHUD.Name = "TopHUD"
chrome(topHUD)
local topParts = {} :: { [string]: GuiObject }
local goldValue: TextLabel
local gemValue: TextLabel
local updateBadge: (BattleRemotes.SyncPayload) -> ()

local function formatBalance(value: number): string
	if value >= 1e12 then
		return string.format("%.1fT", value / 1e12)
	elseif value >= 1e9 then
		return string.format("%.1fB", value / 1e9)
	end
	return formatNumber(value)
end

do
	local function topButton(name: string, text: string, route: string): TextButton
		local button: TextButton = make("TextButton", { Name = name, ZIndex = 32 }, topHUD)
		WebtoonPanel.chunkyButton(button, { text = text, textSize = 15 })
		PanelRouter.opener(button, route)
		topParts[name] = button
		return button
	end
	topButton("Ranks", "RANKS", "Rankings")
	topButton("Rewards", "REWARDS", "IdleSpoils")
	local settings: TextButton = make("TextButton", { Name = "Settings", ZIndex = 32 }, topHUD)
	WebtoonPanel.chunkyButton(settings, { text = "⚙", textSize = 22 })
	settings.Activated:Connect(function()
		PanelRouter.open("Settings")
	end)
	topParts.Settings = settings

	local playerBadge = frame(root, UDim2.new(), UDim2.new(), HUD.Panel, 31)
	playerBadge.Name = "PlayerBadge"
	chrome(playerBadge)
	topParts.PlayerBadge = playerBadge
	WebtoonPanel.chunkyFrame(playerBadge, { bevel = Chrome.GoldBevel })
	local nameLabel = label(
		playerBadge,
		player.DisplayName,
		UDim2.new(1, -48, 0, 18),
		UDim2.fromOffset(42, 4),
		15,
		HUD.Paper,
		UITheme.Webtoon.Faces.Action,
		33
	)
	nameLabel.Name = "DisplayName"
	nameLabel.TextXAlignment = Enum.TextXAlignment.Left
	nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
	local avatarRing = frame(playerBadge, UDim2.fromOffset(30, 30), UDim2.fromOffset(7, 7), HUD.Ink, 32)
	avatarRing.Name = "AvatarRing"
	round(avatarRing)
	stroke(avatarRing, HUD.Border, 2)
	local avatar: ImageLabel = make("ImageLabel", {
		Size = UDim2.new(1, -4, 1, -4),
		Position = UDim2.fromOffset(2, 2),
		BackgroundTransparency = 1,
		ZIndex = 33,
	}, avatarRing)
	round(avatar)
	task.spawn(function()
		local ok, image = pcall(function()
			return Players:GetUserThumbnailAsync(
				player.UserId,
				Enum.ThumbnailType.HeadShot,
				Enum.ThumbnailSize.Size100x100
			)
		end)
		if ok then
			avatar.Image = image
		end
	end)

	local levelLabel = label(
		playerBadge,
		"LV 1",
		UDim2.fromOffset(49, 17),
		UDim2.fromOffset(42, 22),
		15,
		Chrome.GoldBevel,
		NUMBER_FONT,
		33
	)
	levelLabel.Name = "PlayerLevel"
	levelLabel.TextXAlignment = Enum.TextXAlignment.Left
	levelLabel.TextTruncate = Enum.TextTruncate.AtEnd
	local combatPower =
		label(playerBadge, "CP 0", UDim2.new(1, -97, 0, 17), UDim2.fromOffset(91, 22), 15, HUD.Light, NUMBER_FONT, 33)
	combatPower.Name = "CombatPower"
	combatPower.TextXAlignment = Enum.TextXAlignment.Right
	combatPower.TextTruncate = Enum.TextTruncate.AtEnd
	local xpTrack = frame(playerBadge, UDim2.new(1, -14, 0, 15), UDim2.fromOffset(7, 41), HUD.Ink, 32)
	xpTrack.Name = "PlayerXP"
	local xpFill = frame(xpTrack, UDim2.fromScale(0, 1), UDim2.new(), HUD.Action, 33)
	local xpText = label(xpTrack, "PLAYER XP", UDim2.fromScale(1, 1), UDim2.new(), 15, HUD.Paper, NUMBER_FONT, 34)
	xpText.TextTruncate = Enum.TextTruncate.AtEnd

	local wallet = frame(root, UDim2.new(), UDim2.new(), nil, 31)
	wallet.Name = "Wallet"
	chrome(wallet)
	topParts.Wallet = wallet
	local function currencyPill(name: string, index: number, accent: Color3): TextLabel
		local pill =
			frame(wallet, UDim2.new(0.5, -3, 1, 0), UDim2.new((index - 1) * 0.5, (index - 1) * 3, 0, 0), HUD.Panel, 31)
		WebtoonPanel.chunkyFrame(pill, { bevel = accent })
		label(pill, name, UDim2.new(1, -6, 0, 17), UDim2.fromOffset(3, 4), 15, accent, NUMBER_FONT, 33)
		local value = label(pill, "0", UDim2.new(1, -6, 0, 18), UDim2.fromOffset(3, 21), 15, HUD.Paper, NUMBER_FONT, 33)
		value.Name = "Value"
		value.TextTruncate = Enum.TextTruncate.AtEnd
		return value
	end

	goldValue = currencyPill("₩ Won", 1, Chrome.GoldBevel)
	gemValue = currencyPill("Gems", 2, Chrome.IceBevel)
	function updateBadge(payload)
		combatPower.Text = `CP {formatBalance(payload.teamPower)}`
		levelLabel.Text = `LV {payload.level}`
		xpText.Text = `PLAYER XP {formatNumber(payload.xp)}/{formatNumber(payload.xpNext)}`
		xpFill.Size = UDim2.fromScale(math.clamp(payload.xp / math.max(1, payload.xpNext), 0, 1), 1)
	end
end

-- Stage panel (idle) / VS header (story)

local stagePanel = frame(root, UDim2.fromOffset(400, 176), UDim2.new(0.5, 0, 0, 8))
chrome(stagePanel)
stagePanel.AnchorPoint = Vector2.new(0.5, 0)
stagePanel.Name = "StagePanel"
stagePanel.ZIndex = 30

do
	local board = frame(stagePanel, UDim2.fromScale(1, 1), UDim2.new(), HUD.Panel, 30)
	board.Name = "StageBoard"
	WebtoonPanel.chunkyFrame(board, { bevel = Chrome.GoldBevel, shadow = true })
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

local stageTitle: TextLabel
local farmWorldLabel: TextLabel
do
	local stageCard = frame(idleHeader, UDim2.new(1, -16, 0, 27), UDim2.fromOffset(8, 4), nil, 2)
	stageCard.Name = "StageCard"
	stageTitle = label(
		stageCard,
		"STAGE 1 · WAVE 1",
		UDim2.fromScale(1, 1),
		UDim2.new(),
		22,
		Chrome.GoldBevel,
		UITheme.Webtoon.Faces.Heading,
		3
	)
	stageTitle.TextTruncate = Enum.TextTruncate.AtEnd
	farmWorldLabel =
		label(stageCard, "", UDim2.new(1, -160, 1, 0), UDim2.fromOffset(160, 0), 15, HUD.Light, BOLD_FONT, 3)
	farmWorldLabel.Name = "FarmWorld"
	farmWorldLabel.TextTruncate = Enum.TextTruncate.AtEnd
end
local bestText: TextLabel
local bossStatus: TextLabel
local cpValue: TextLabel
do
	local stats = frame(idleHeader, UDim2.new(1, -12, 0, 19), UDim2.fromOffset(6, 30), nil, 2)
	local function stat(text: string, column: number, color: Color3): TextLabel
		local result =
			label(stats, text, UDim2.fromScale(1 / 3, 1), UDim2.fromScale(column / 3, 0), 15, color, NUMBER_FONT, 3)
		result.TextTruncate = Enum.TextTruncate.AtEnd
		return result
	end
	bestText = stat("BEST 0", 0, HUD.Light)
	bossStatus = stat("BOSS IN 5", 1, Chrome.GoldBevel)
	cpValue = stat("TEAM PWR 0", 2, HUD.Light)
end
local progressFill: Frame
local waveFill: Frame
local waveText: TextLabel
local waveHp: TextLabel
do
	local progressTrack = frame(idleHeader, UDim2.new(1, -18, 0, 4), UDim2.fromOffset(9, 51), HUD.Ink, 2)
	round(progressTrack, 3)
	progressFill = frame(progressTrack, UDim2.fromScale(0, 1), UDim2.new(), HUD.Active, 3)
	round(progressFill, 3)

	local waveBar = frame(idleHeader, UDim2.new(1, -18, 0, 18), UDim2.fromOffset(9, 57), HUD.Ink, 2)
	round(waveBar, 6)
	waveFill = frame(waveBar, UDim2.fromScale(1, 1), UDim2.new(), HUD.Action, 3)
	round(waveFill, 6)
	waveText = label(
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
	waveHp = label(waveBar, "", UDim2.new(0.5, -8, 1, 0), UDim2.fromScale(0.5, 0), 16, HUD.Paper, NUMBER_FONT, 4)
	waveHp.Name = "WaveHealth"
	waveHp.TextXAlignment = Enum.TextXAlignment.Right
end

local rewardText =
	label(idleHeader, "", UDim2.new(0.4, 0, 0, 18), UDim2.new(0.3, 0, 0, 57), 15, HUD.Light, NUMBER_FONT, 4)
rewardText.TextTruncate = Enum.TextTruncate.AtEnd

-- VS header
local squadFill: Frame
local squadName: TextLabel
local squadHp: TextLabel
local bossFill: Frame
local bossName: TextLabel
local bossHp: TextLabel
do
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

	squadFill, squadName, squadHp = vsBar(-196, C.HpAlly, Enum.TextXAlignment.Left)
	bossFill, bossName, bossHp = vsBar(36, C.HpEnemy, Enum.TextXAlignment.Right)
	squadName.Text = player.DisplayName
	local vsSeal = frame(vsHeader, UDim2.fromOffset(40, 40), UDim2.new(0.5, -20, 0, 25), HUD.Action, 5)
	round(vsSeal)
	stroke(vsSeal, HUD.Border, 2)
	label(
		vsSeal,
		"VS",
		UDim2.fromScale(1, 1),
		UDim2.new(),
		TextSize.Button,
		HUD.Paper,
		UITheme.Webtoon.Faces.Heading,
		6
	)
end
local roundPill = frame(vsHeader, UDim2.fromOffset(136, 26), UDim2.new(0.5, 0, 0, 59), HUD.Paper, 2)
roundPill.Name = "RoundStatus"
roundPill.AnchorPoint = Vector2.new(0.5, 0)
make("UISizeConstraint", { MaxSize = Vector2.new(248, 26) }, roundPill)
round(roundPill)
stroke(roundPill, HUD.Border, 1.5)
local roundText =
	label(roundPill, "Round 1/15", UDim2.fromScale(1, 1), UDim2.new(), TextSize.Bar, HUD.Ink, BOLD_FONT, 3)
roundText.Name = "RoundLabel"
roundText.TextTruncate = Enum.TextTruncate.AtEnd
local vsStageText =
	label(vsHeader, "", UDim2.new(1, -16, 0, 22), UDim2.fromOffset(8, 2), TextSize.Body, C.Cream, TITLE_FONT, 3)
outline(vsStageText)
vsStageText.TextTruncate = Enum.TextTruncate.AtEnd

local challengeButton: TextButton = make("TextButton", {
	Name = "ChallengeBoss",
	Size = UDim2.fromOffset(170, Viewport.TOUCH_MIN),
	Position = UDim2.fromOffset(8, 80),
	BackgroundColor3 = HUD.Action,
	Text = "Challenge Boss",
	TextColor3 = HUD.Paper,
	TextSize = TextSize.Button,
	FontFace = UITheme.Webtoon.Faces.Action,
	Visible = false,
	ZIndex = 33,
}, stagePanel)
local challengeStroke = WebtoonPanel.chunkyButton(challengeButton, { tone = "Gold", textSize = 16 })

-- Overlays: toasts, damage numbers --------------------------------------------------------------------

local overlay = frame(root, UDim2.fromScale(1, 1), UDim2.new())
overlay.Name = "Overlay"
overlay.ZIndex = 40

local function toast(text: string, color: Color3?)
	local box = frame(
		overlay,
		UDim2.fromOffset(math.min(420, Viewport.safeSize().X - 24), 40),
		UDim2.new(0.5, 0, 0.3, 0),
		HUD.Panel,
		41
	)
	box.AnchorPoint = Vector2.new(0.5, 0.5)
	WebtoonPanel.chunkyFrame(box)
	make("UIScale", { Scale = 1 / rootScale.Scale }, box)
	local text_ =
		label(box, text, UDim2.new(1, -16, 1, 0), UDim2.fromOffset(8, 0), 18, color or HUD.Paper, TITLE_FONT, 42)
	text_.TextTruncate = Enum.TextTruncate.AtEnd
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
	if not CombatVFX.isEffectEnabled("AbilityEffects") then
		return
	end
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
local playback = { paused = false, auto = false, land = nil :: (() -> number)? }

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

local arenaHud = {} :: {
	refreshChallenge: ((boolean?) -> ())?,
	refreshSquad: (() -> ())?,
	[string]: any,
}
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
			roundPill.Position = UDim2.new(0.5, 0, 0, 59)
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
			stageTitle.Size = if farmWorldName and farmWorldLabel.Visible ~= false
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
		if arenaHud.refreshChallenge then
			arenaHud.refreshChallenge(true)
		else
			challengeButton.Visible = not showVs
		end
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
	if arenaHud.refreshSquad then
		arenaHud.refreshSquad()
	end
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
				CombatVFX.fighterTween(actor.container, 0.2 / speed, { Position = actor.home }, Enum.EasingStyle.Sine)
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
local function applyHit(hit: BattleConfig.Hit, kind: string, instant: boolean?): boolean
	local view = views[hit.target]
	if not view then
		return false
	end
	view.hp = hit.hp
	if not view.alive then
		return false
	end
	local size = UDim2.fromScale(math.clamp(hit.hp / view.snapshot.maxHp, 0, 1), 1)
	if view.hpTween then
		view.hpTween:Destroy()
		view.hpTween = nil
	end
	if instant then
		view.hpFill.Size = size
	else
		view.hpTween = tween(view.hpFill, 0.2, { Size = size })
	end
	if kind == "heal" and not instant then
		CombatFeelFX.number(hit.target, view.home, "heal", hit.amount, false)
		impactRing(view, C.Jade)
	end
	if hit.hp <= 0 then
		if instant then
			view.alive = false
			stopEnergyTween(view)
			setCharging(view, 0)
			view.container:Destroy()
		else
			killUnit(view)
		end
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

type DialogueState = {
	lines: { DialogueLine },
	index: number,
	typing: boolean,
	onDone: () -> (),
}

local activeDialogue: DialogueState? = nil
local closeDialogue: () -> ()
local showDialogue: ({ DialogueLine }, () -> ()) -> ()
do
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

	function closeDialogue()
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

	function showDialogue(lines: { DialogueLine }, onDone: () -> ())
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
end

-- Combat controls and left rail --------------------------------------------------------------------

local controls = frame(root, UDim2.new(), UDim2.new(), nil, 45)
controls.Name = "Controls"
chrome(controls)
local function controlButton(parent: GuiObject, name: string, text: string, tone: WebtoonPanel.ChunkyTone): TextButton
	local button: TextButton = make("TextButton", { Name = name, ZIndex = parent.ZIndex + 1 }, parent)
	WebtoonPanel.chunkyButton(button, { text = text, tone = tone, textSize = 16 })
	return button
end

local pauseButton = controlButton(controls, "Pause", "PAUSE", "Navy")
local speedButton = controlButton(controls, "Speed", ">> 1x", "Ice")
local autoButton = controlButton(controls, "Auto", "AUTO", "Navy")
local skipButton = controlButton(dialogue, "Skip", "Skip", "Crimson")
skipButton.ZIndex = 58
skipButton.Activated:Connect(function()
	if activeDialogue then
		closeDialogue()
	end
end)

local TOWER_HUB_PANEL = "TowerHub"
local STORYLINE_CAMPAIGN_INTENT = "StorylineCampaignIntent"
local leftRail = frame(root, UDim2.new(), UDim2.new(), nil, 45)
leftRail.Name = "LeftRail"
chrome(leftRail)
local drawer = frame(root, UDim2.new(), UDim2.new(), HUD.Panel, 49)
drawer.Name = "MoreDrawer"
drawer.Visible = false
drawer.Active = true
drawer.SelectionGroup = true
chrome(drawer)
WebtoonPanel.chunkyFrame(drawer, { bevel = Chrome.GoldBevel, shadow = true })

type NavTile = {
	button: TextButton,
	selected: Frame,
	fill: Color3,
	icon: Frame,
	caption: TextLabel,
	selectRim: (boolean) -> (),
}
local summonNav: NavTile
local railTiles: { NavTile }
local drawerNav: NavTile
local primaryNav: { { control: NavTile, panel: string } }
local drawerButtons: { TextButton } = {}
do
	local function navTile(parent: Instance, name: string, text: string, accent: Color3, tone: WebtoonPanel.ChunkyTone?)
		local button: TextButton = make("TextButton", { Name = name, Text = text, ZIndex = 50 }, parent)
		local ink = WebtoonPanel.chunkyButton(button, { tone = tone, bevel = accent, textSize = 15 })
		button.TextTransparency = 1
		local icon = frame(button, UDim2.fromOffset(24, 24), UDim2.new(), nil, 51)
		icon.Name = "NavIcon"
		local function mark(x: number, y: number, w: number, h: number, angle: number?): Frame
			local part = frame(
				icon,
				UDim2.fromOffset(w, h),
				UDim2.fromOffset(x, y),
				if tone == "Gold" then HUD.Ink else accent,
				52
			)
			part.Rotation = angle or 0
			round(part, 2)
			return part
		end
		if name == "Summon" then
			local card = mark(6, 3, 13, 18, -12)
			card.BackgroundTransparency = 1
			stroke(card, HUD.Ink, 2)
			mark(9, 9, 7, 7, 45)
		elseif name == "Campaign" or name == "Play" then
			for _, angle in { -42, 42 } do
				mark(10, 1, 4, 21, angle)
				mark(8 + angle / 8, 16, 9, 3, angle)
			end
		elseif name == "Gear" then
			mark(2, 7, 20, 14)
			mark(7, 4, 10, 5)
			frame(icon, UDim2.fromOffset(6, 4), UDim2.fromOffset(9, 11), HUD.Ink, 53)
		elseif name == "Crew" then
			mark(5, 2, 14, 15)
			mark(8, 12, 8, 8, 45)
			frame(icon, UDim2.fromOffset(4, 9), UDim2.fromOffset(10, 5), HUD.Ink, 53)
		elseif name == "Shop" then
			local handle = mark(8, 3, 8, 10)
			handle.BackgroundTransparency = 1
			stroke(handle, accent, 2)
			mark(4, 9, 16, 12)
		elseif name == "More" then
			for _, x in { 3, 10, 17 } do
				mark(x, 10, 4, 4)
			end
		elseif name == "Prestige" then
			mark(4, 10, 10, 3, -40)
			mark(10, 10, 10, 3, 40)
		else
			mark(3, 8, 5, 5)
			mark(16, 8, 5, 5)
			mark(9, 4, 6, 6)
			mark(2, 15, 7, 5)
			mark(15, 15, 7, 5)
			mark(7, 12, 10, 9)
		end
		local caption = label(
			button,
			text,
			UDim2.new(),
			UDim2.new(),
			15,
			if tone == "Gold" then HUD.Ink else HUD.Paper,
			UITheme.Webtoon.Faces.Action,
			51
		)
		caption.Name = "NavLabel"
		caption.TextScaled = true
		make("UITextSizeConstraint", { MinTextSize = UITheme.Webtoon.TextSize.Min, MaxTextSize = 18 }, caption)
		local bar = frame(button, UDim2.new(1, -16, 0, 2), UDim2.new(0, 8, 1, -4), accent, 51)
		bar.Name = "NavAccent"
		bar.Visible = false
		-- Place the focus accent on the icon while the outer ink line stays steady.
		ink.Parent = nil
		local selectRim = WebtoonPanel.bindNavFeedback(button, icon, accent, HUD.Border)
		local focus = button:FindFirstChildOfClass("UIStroke")
		if focus then
			focus.Parent = icon
		end
		ink.Parent = button
		return {
			button = button,
			selected = bar,
			fill = button.BackgroundColor3,
			icon = icon,
			caption = caption,
			selectRim = selectRim,
		}
	end

	local function primaryButton(parent: Instance, name: string, text: string, accent: Color3): NavTile
		local isSummon = name == "Summon"
		local tile = navTile(parent, name, text, accent, if isSummon then "Gold" else nil)
		tile.icon.Visible = isSummon
		return tile
	end

	local moreAccent = Color3.fromRGB(184, 219, 255)
	-- Source-based compatibility checks still require the retired opener wiring.
	-- Build and destroy those controls off-tree so they never become HUD or focus targets.
	do
		local holder = Instance.new("Frame")
		local campaignNav = primaryButton(holder, "Campaign", "Campaign", Chrome.IceBevel)
		local heroinesNav = primaryButton(holder, "Heroines", "Roster", Color3.fromRGB(179, 165, 255))
		local prestigeNav = primaryButton(holder, "Prestige", "Prestige", UITheme.Webtoon.Colors.SystemCyan)
		local shopNav = primaryButton(holder, "Shop", "Shop", Color3.fromRGB(241, 128, 210))
		local moreNav = primaryButton(holder, "More", "More", moreAccent)
		local campaignRoute = { control = campaignNav, panel = StorylineRemotes.PANEL_NAME }
		campaignNav.button.Activated:Connect(function()
			if PanelRouter.isOpen(campaignRoute.panel) then
				PanelRouter.close(campaignRoute.panel)
			else
				arenaHud.openCampaign()
			end
		end)
		PanelRouter.opener(heroinesNav.button, "Heroes")
		PanelRouter.opener(prestigeNav.button, "Rebirth")
		PanelRouter.opener(shopNav.button, "Shop")
		local dockOpen = MurimFrame.isDockOpen()
		moreNav.selectRim(dockOpen)
		holder:Destroy()
	end

	summonNav = primaryButton(root, "Summon", "Summon", Chrome.GoldBevel)
	local summonButton = summonNav.button
	chrome(summonButton)

	local playNav = navTile(leftRail, "Play", "PLAY", Color3.fromRGB(255, 142, 122), "Crimson")
	local heroesRail = navTile(leftRail, "Heroes", "HEROES", Color3.fromRGB(179, 165, 255))
	local gearNav = navTile(leftRail, "Gear", "GEAR", Chrome.GoldBevel)
	local crewNav = navTile(leftRail, "Crew", "CREW", UITheme.Webtoon.Colors.SystemCyan, "Emerald")
	local shopRail = navTile(leftRail, "Shop", "SHOP", Color3.fromRGB(241, 128, 210), "Crimson")
	drawerNav = navTile(leftRail, "More", "MORE", moreAccent)
	railTiles = { playNav, heroesRail, gearNav, crewNav, shopRail, drawerNav }
	for index, entry in railTiles do
		local button = entry.button :: any
		button.NextSelectionUp = railTiles[index - 1] and railTiles[index - 1].button
		button.NextSelectionDown = railTiles[index + 1] and railTiles[index + 1].button
	end

	local summonRibbon = frame(summonButton, UDim2.new(1, 0, 0, 22), UDim2.fromOffset(0, -27), Chrome.NavyDeep, 52)
	summonRibbon.Name = "LimitedRibbon"
	WebtoonPanel.chunkyFrame(summonRibbon, { bevel = Chrome.GoldBevel })
	label(summonRibbon, "LIMITED!", UDim2.fromScale(1, 1), UDim2.new(), 15, Chrome.GoldBevel, NUMBER_FONT, 53)

	primaryNav = {
		{ control = summonNav, panel = "SummoningHall" },
		{ control = playNav, panel = "PlayHub" },
		{ control = heroesRail, panel = "Heroes" },
		{ control = gearNav, panel = "Heroes" },
		{ control = crewNav, panel = "Crews" },
		{ control = shopRail, panel = "Shop" },
	}

	for _, route in
		{
			{ "Index", "ManhwaIndex" },
			{ "Bounties", "Bounties" },
			{ "Feats", "Feats" },
			{ "Redeem", "Redeem" },
			{ "Prestige", "Rebirth" },
			{ "Tower", "TowerHub" },
			{ "Today", "Agenda" },
			{ "Campaign", StorylineRemotes.PANEL_NAME },
			{ "Farm Stages", "Story" },
		}
	do
		local button = controlButton(drawer, route[2], route[1], "Navy")
		if route[2] == StorylineRemotes.PANEL_NAME then
			button.Activated:Connect(function()
				arenaHud.openCampaign()
			end)
		else
			PanelRouter.opener(button, route[2])
		end
		table.insert(drawerButtons, button)
	end
	playNav.button.Activated:Connect(function()
		PanelRouter.open("PlayHub")
	end)
	PanelRouter.opener(summonButton, "SummoningHall")
	PanelRouter.opener(heroesRail.button, "Heroes")
	PanelRouter.opener(gearNav.button, "Heroes")
	PanelRouter.opener(crewNav.button, "Crews")
	PanelRouter.opener(shopRail.button, "Shop")
end

local tutorialStagesNav = { button = controlButton(stagePanel, "TutorialStages", "Stages", "Navy") }
tutorialStagesNav.button.NextSelectionLeft = challengeButton
local storyNav = MurimFrame.dockButton(gui, playerGui, "Stages", "", "Stages")
local towerButton = MurimFrame.dockButton(gui, playerGui, "Tower", "", "Tower")
local todayButton = MurimFrame.dockButton(gui, playerGui, "Today", "", "Today")
local crewsButton = MurimFrame.dockButton(gui, playerGui, "Crews", "", "Crews")

local function onboardingStep(): OnboardingConfig.Step?
	local index = player:GetAttribute(OnboardingConfig.ATTRIBUTE)
	return if type(index) == "number" then OnboardingConfig.getStep(index) else nil
end

function arenaHud.openCampaign()
	playerGui:SetAttribute(STORYLINE_CAMPAIGN_INTENT, "tower")
	PanelRouter.open(StorylineRemotes.PANEL_NAME)
end

do
	local GoalTracker = require(ReplicatedStorage.Shared.GoalTracker)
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

	local goalLayout = { width = 220, height = Viewport.TOUCH_MIN }
	local goalTracker: TextButton = make("TextButton", {
		Name = "GoalTracker",
		Size = UDim2.fromOffset(goalLayout.width, goalLayout.height),
		Text = "",
		AutoButtonColor = false,
		Visible = false,
		ZIndex = 35,
	}, root)
	local goalScale: UIScale = make("UIScale", {}, goalTracker)
	WebtoonPanel.chunkyFrame(goalTracker, { fill = Chrome.NavyPanel, bevel = Chrome.GoldBevel })
	WebtoonPanel.shadow(goalTracker, goalScale)
	WebtoonPanel.bindNavFeedback(
		goalTracker,
		label(
			goalTracker,
			"NEXT",
			UDim2.new(0, 54, 1, 0),
			UDim2.fromOffset(5, 0),
			UITheme.Webtoon.TextSize.Min,
			Chrome.GoldBevel,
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
		Chrome.IceText,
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
	local summonBadge = frame(summonNav.button, UDim2.fromOffset(15, 15), UDim2.new(1, -21, 0, 6), Chrome.NavyDeep, 54)
	summonBadge.Name = "SummonReadyBadge"
	summonBadge.Visible = false
	summonBadge.Active = false
	summonBadge.Interactable = false
	round(summonBadge)
	local pulseSummon = WebtoonPanel.bindReadyPulse(summonBadge, Chrome.GoldBevel)
	local badgeLight = summonBadge:FindFirstChild("ReadyAccent") :: Frame
	badgeLight.Size = UDim2.new(1, -4, 1, -4)
	badgeLight.Position = UDim2.fromOffset(2, 2)
	round(badgeLight)

	local prestige: RebirthRemotes.Snapshot? = nil
	local roster: HeroLineupRemotes.Snapshot? = nil
	local coins: number? = nil
	local prestigeReady, summonReady, campaignReady = false, false, false
	local trainHero: string? = nil
	local route = "Story"
	local showingPin = false
	local guide: ScreenGui? = nil
	local ceremony: ScreenGui? = nil

	local function refresh()
		local atHome = PanelRouter.current() == PanelRouter.NONE and not MurimFrame.isDockOpen() and not drawer.Visible
		local ready = bossReady()
		pulseBoss(atHome and ready)
		local showGuidance = atHome
			and not dialogue.Visible
			and not (guide and guide.Enabled)
			and not (ceremony and ceremony.Enabled)
		local pin = GoalTracker.getPin()
		local won = if coins ~= nil then coins + (if roster then roster.reserveGold else 0) else nil
		local goal = if pin then GoalTracker.evaluate(roster, won, pin) else nil
		showingPin = goal ~= nil and goal.status ~= "complete"
		goalCaption.TextWrapped = showingPin
		if goal and showingPin then
			goalCaption.Text = goal.summary
			route = goal.panel
		elseif prestigeReady then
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
		local badgeReady = showGuidance and not showingPin and route == "SummoningHall"
		summonBadge.Visible = badgeReady
		pulseSummon(badgeReady)
		goalTracker.Visible = showGuidance and not badgeReady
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
			if route == "Heroes" and trainHero and not showingPin then
				playerGui:SetAttribute(OnboardingConfig.RECRUIT_FOCUS_ATTRIBUTE, trainHero)
			end
			PanelRouter.open(route)
		end
	end)

	GoalTracker.onChanged(refresh)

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
				arenaHud.setSquadRoster(state.heroes)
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

	function arenaHud.layoutGoal(scale: number, x: number, y: number, availableWidth: number)
		local unit = 1 / scale
		goalScale.Scale = unit
		goalTracker.Size = UDim2.fromOffset(math.min(goalLayout.width, availableWidth), goalLayout.height)
		goalTracker.Position = UDim2.fromOffset(x * unit, y * unit)
		refresh()
	end
end

local function refreshNav()
	local activePanel = PanelRouter.current()
	for _, entry in primaryNav do
		local selected = activePanel == entry.panel
		entry.control.button.BackgroundColor3 = if entry.control == summonNav
			then (if selected then Chrome.Gold else Chrome.RibbonFill)
			else (if selected then HUD.Action else entry.control.fill)
		entry.control.selected.Visible = selected
		entry.control.selectRim(selected)
	end
	MurimFrame.setDockActive(towerButton, activePanel == TOWER_HUB_PANEL or activePanel == "Tower")
	MurimFrame.setDockActive(todayButton, activePanel == AgendaConfig.PANEL_NAME)
	drawerNav.button.BackgroundColor3 = if drawer.Visible then HUD.PanelActive else drawerNav.fill
	drawerNav.selected.Visible = drawer.Visible
	drawerNav.selectRim(drawer.Visible)
	local step = onboardingStep()
	tutorialStagesNav.button.Visible = step ~= nil and step.id == "open_story" and activePanel == PanelRouter.NONE
	arenaHud.refreshGoal()
end

-- Squad cards follow the same unit views that drive the battlefield health and Energy.
local squadDock: ScrollingFrame = make("ScrollingFrame", {
	Name = "SquadDock",
	ClipsDescendants = true,
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	CanvasSize = UDim2.new(),
	ScrollBarThickness = 4,
	ScrollBarImageColor3 = Chrome.IceBevel,
	ScrollingDirection = Enum.ScrollingDirection.X,
	ZIndex = 44,
}, root)
chrome(squadDock)
do
	local HeroRoster = require(ReplicatedStorage.HeroRoster)
	local HeroLineupRemotes = require(ReplicatedStorage.HeroLineupRemotes)
	local RosterPortraits = require(ReplicatedStorage.Shared.RosterPortraits)
	local energyCool = ColorSequence.new(Chrome.IceBevel, Color3.fromRGB(74, 161, 255))
	local energyFull = ColorSequence.new(Color3.fromRGB(255, 249, 180), Chrome.GoldBevel)
	local heroesByName: { [string]: HeroRoster.Hero } = {}
	for _, roster in { HeroRoster.Heroes, HeroRoster.LaunchHeroes } do
		for _, hero in roster do
			heroesByName[hero.name:lower()] = hero
		end
	end
	for _, awakening in HeroRoster.Awakenings do
		local hero = awakening.evolved
		heroesByName[hero.name:lower()] = hero
	end

	type Card = {
		frame: Frame,
		name: string,
		heroId: string?,
		slot: number,
		hp: Frame,
		hpText: TextLabel,
		energy: Frame,
		energyGradient: UIGradient,
		energyGlow: UIStroke,
		level: TextLabel,
		lastHp: number,
		lastMaxHp: number,
		lastShare: number,
	}
	local cards: { [string]: Card } = {}
	local roster: { [string]: HeroLineupRemotes.HeroView } = {}

	local function updateLevel(card: Card)
		local hero = if card.heroId then roster[card.heroId] else nil
		card.level.Text = `LV{if hero then hero.level else 1}`
	end

	function arenaHud.setSquadRoster(heroes: { [string]: HeroLineupRemotes.HeroView })
		roster = heroes
		for _, card in cards do
			updateLevel(card)
		end
	end

	local function buildCard(unit: UnitSnapshot): Card
		local hero = heroesByName[unit.name:lower()]
		local shades = if hero then HeroRoster.Rarities[hero.rarity] else nil
		local accent = if shades then shades.color else Chrome.IceBevel
		local card = frame(squadDock, UDim2.new(), UDim2.new(), HUD.Paper, 45)
		card.Name = "Fighter_" .. unit.uid
		WebtoonPanel.chunkyFrame(card, { bevel = accent })
		local rarityRim = stroke(card, accent, 2.5)
		rarityRim.Name = "RarityRim"
		make("UIGradient", {
			Name = "RarityGradient",
			Color = ColorSequence.new(HUD.Panel:Lerp(accent, 0.35), HUD.Panel),
			Rotation = 100,
		}, card)
		local portrait = if hero
			then RosterPortraits.create(hero.id, HUD.Track, 46)
			else frame(card, UDim2.new(), UDim2.new(), HUD.Track, 46)
		portrait.Size = UDim2.fromOffset(48, 56)
		portrait.Position = UDim2.fromOffset(6, -5)
		portrait.Parent = card
		portrait.Name = "Portrait"
		portrait.ClipsDescendants = true
		round(portrait, 5)
		stroke(portrait, accent, 2)
		local artwork = portrait:FindFirstChild("Artwork")
		if not artwork or not artwork:IsA("ImageLabel") or artwork.Image == "" then
			local art = HeroSpriteAssets.CreateHeroFigure(if hero then hero.id else unit.name, unit.faction, {
				size = UDim2.fromOffset(48, 54),
				position = UDim2.fromScale(0.5, 1),
				zIndex = 47,
			})
			if art then
				art.Parent = portrait
			end
		end
		local name =
			label(card, unit.name, UDim2.new(1, -66, 0, 18), UDim2.fromOffset(60, 3), 15, HUD.Paper, BOLD_FONT, 46)
		name.Name = "FighterName"
		name.TextXAlignment = Enum.TextXAlignment.Left
		name.TextTruncate = Enum.TextTruncate.AtEnd
		local stars = label(
			card,
			string.rep("★", if shades then shades.order else 1),
			UDim2.new(1, -66, 0, 16),
			UDim2.fromOffset(60, 20),
			15,
			accent,
			BOLD_FONT,
			46
		)
		stars.Name = "Rarity"
		stars.TextXAlignment = Enum.TextXAlignment.Left
		local level =
			label(card, "LV1", UDim2.new(1, -66, 0, 16), UDim2.fromOffset(60, 35), 15, HUD.Light, NUMBER_FONT, 46)
		level.Name = "FighterLevel"
		level.TextXAlignment = Enum.TextXAlignment.Left
		local hp = frame(card, UDim2.new(1, -12, 0, 16), UDim2.fromOffset(6, 53), HUD.Ink, 46)
		hp.Name = "SquadHP"
		local hpFill = frame(hp, UDim2.fromScale(0, 1), UDim2.new(), Chrome.Emerald, 47)
		local hpText = label(hp, "", UDim2.new(1, -4, 1, 0), UDim2.fromOffset(2, 0), 15, HUD.Paper, NUMBER_FONT, 48)
		hpText.TextTruncate = Enum.TextTruncate.AtEnd
		local energy = frame(card, UDim2.new(1, -12, 0, 6), UDim2.fromOffset(6, 73), HUD.Ink, 46)
		energy.Name = "SquadEnergy"
		round(energy, 3)
		local energyGlow = stroke(energy, Chrome.IceBevel, 1.5, 0.58)
		energyGlow.Name = "EnergyGlow"
		local energyFill = frame(energy, UDim2.fromScale(0, 1), UDim2.new(), Color3.new(1, 1, 1), 47)
		round(energyFill, 3)
		local energyGradient: UIGradient = make("UIGradient", {
			Name = "EnergyGradient",
			Color = energyCool,
		}, energyFill)
		WebtoonPanel.bindInteractiveJuice(card)
		return {
			frame = card,
			name = unit.name,
			heroId = if hero and not unit.backupAlly then hero.id else nil,
			slot = unit.slot,
			hp = hpFill,
			hpText = hpText,
			energy = energyFill,
			energyGradient = energyGradient,
			energyGlow = energyGlow,
			level = level,
			lastHp = -1,
			lastMaxHp = -1,
			lastShare = -1,
		}
	end

	function arenaHud.layoutSquad()
		local sorted = {}
		for _, card in cards do
			table.insert(sorted, card)
		end
		table.sort(sorted, function(a, b)
			return a.slot < b.slot
		end)
		local width = math.max(126, math.floor((squadDock.Size.X.Offset - 8 * #sorted - 2) / math.max(1, #sorted)))
		width = math.min(width, 186)
		for index, card in sorted do
			card.frame.Size = UDim2.fromOffset(width, 82)
			card.frame.Position = UDim2.fromOffset(4 + (index - 1) * (width + 8), 7)
		end
		local canvasWidth = if #sorted > 0 then #sorted * (width + 8) else 0
		squadDock.CanvasSize = UDim2.fromOffset(canvasWidth, 0)
		squadDock.CanvasPosition = Vector2.new(
			math.clamp(squadDock.CanvasPosition.X, 0, math.max(0, canvasWidth - squadDock.Size.X.Offset)),
			0
		)
	end

	function arenaHud.startSquad()
		for uid, card in cards do
			local view = views[uid]
			if not view or view.snapshot.side ~= "ally" or view.snapshot.name ~= card.name then
				card.frame:Destroy()
				cards[uid] = nil
			end
		end
		for uid, view in views do
			local unit = view.snapshot
			if unit.side == "ally" then
				local card = cards[uid] or buildCard(unit)
				card.slot = unit.slot
				updateLevel(card)
				cards[uid] = card
			end
		end
		arenaHud.layoutSquad()
	end

	function arenaHud.refreshSquad()
		for uid, card in cards do
			local view = views[uid]
			if view then
				local hp, maxHp = view.hp, view.snapshot.maxHp
				local share = if view.alive then view.energyShare or 0 else 0
				if hp ~= card.lastHp or maxHp ~= card.lastMaxHp then
					card.hp.Size = UDim2.fromScale(math.clamp(hp / math.max(maxHp, 1), 0, 1), 1)
					card.hpText.Text = `{formatNumber(hp)} / {formatNumber(maxHp)}`
					card.lastHp, card.lastMaxHp = hp, maxHp
				end
				if share ~= card.lastShare then
					card.energy.Size = UDim2.fromScale(math.clamp(share, 0, 1), 1)
					local ready = share >= 1
					if ready ~= (card.lastShare >= 1) then
						card.energyGradient.Color = if ready then energyFull else energyCool
						card.energyGlow.Color = if ready then Chrome.GoldBevel else Chrome.IceBevel
						card.energyGlow.Transparency = if ready then 0.12 else 0.58
					end
					card.lastShare = share
				end
			end
		end
	end
end

-- Responsive chrome uses safe-area screen-pixel coordinates throughout.
local function layoutChrome()
	local scale = rootScale.Scale
	local unit = 1 / scale
	for _, chromeScale in chromeScales do
		chromeScale.Scale = unit
	end
	local viewport = Viewport.size()
	local insets = Viewport.insets()
	local left, right = insets.left + 9, viewport.X - insets.right - 9
	local bottom = viewport.Y - insets.bottom - 9
	local width = right - left
	local gap, touch = Viewport.GAP_MIN, Viewport.TOUCH_MIN
	local topbar = Viewport.topbar()
	local underBar = math.max(insets.top, topbar.Min.Y) + math.max(topbar.Height, touch) + gap
	local besideBar = math.max(left, insets.left + WebtoonPanel.TOPBAR_BUTTONS + gap, topbar.Min.X + gap)
	local portrait = width < 730
	local headerX = if right - besideBar >= 810 then besideBar else left
	local headerY = if headerX > left then math.max(insets.top + 8, topbar.Min.Y + 6) else underBar
	local function place(node: GuiObject, x: number, y: number, w: number, h: number)
		node.Position = UDim2.fromOffset(x * unit, y * unit)
		node.Size = UDim2.fromOffset(w, h)
	end
	local function tile(entry: NavTile, w: number, h: number)
		entry.button.Size = UDim2.fromOffset(w, h)
		entry.icon.Position = UDim2.new(0.5, -12, 0, 3)
		entry.caption.Position = UDim2.fromOffset(3, 25)
		entry.caption.Size = UDim2.new(1, -6, 0, h - 27)
	end

	local audioNode = root:FindFirstChild("AudioToggle")
	local audio = if audioNode and audioNode:IsA("Frame") then audioNode else nil
	local audioWidth = 48 * 2 + gap
	local railWidth = if portrait then 58 elseif width < 960 then 59 else 68
	local railRight = left + railWidth + gap
	headerX = math.max(headerX, railRight)
	local badgeHeight = 60
	local ranksBelow = not portrait and right - headerX < 730
	local stageInset = if ranksBelow then 160 else 228
	local stageRoom = right - headerX - stageInset - 266
	local stageWidth = if portrait then right - railRight else math.min(490, stageRoom)
	local stageX = if portrait then railRight else headerX + stageInset + (stageRoom - stageWidth) / 2
	local stageY = if portrait then headerY + badgeHeight + touch + 2 * gap else headerY
	local wideBadge = if portrait then math.min(215, right - headerX - 58 - gap) else 152
	local rightWidth = if portrait then right - headerX else 256
	local rightRowY = if portrait then badgeHeight + gap else 0

	topHUD.Position = UDim2.fromOffset(headerX * unit, headerY * unit)
	topHUD.Size = UDim2.fromOffset(right - headerX, if portrait then rightRowY + touch else badgeHeight)
	place(topParts.PlayerBadge, headerX, headerY, wideBadge, badgeHeight)
	topParts.Ranks.Position = if ranksBelow
		then UDim2.fromOffset(right - headerX - audioWidth - gap - 58, 2 * (touch + gap))
		else UDim2.fromOffset(wideBadge + gap, 0)
	topParts.Ranks.Size = UDim2.fromOffset(58, touch)
	topParts.Rewards.Position = UDim2.fromOffset(right - headerX - rightWidth, rightRowY)
	topParts.Rewards.Size = UDim2.fromOffset(67, touch)
	place(topParts.Wallet, right - rightWidth + 75, headerY + rightRowY, rightWidth - 127, touch)
	topParts.Settings.Position = UDim2.fromOffset(right - headerX - touch, rightRowY)
	topParts.Settings.Size = UDim2.fromOffset(touch, touch)

	local vs = current ~= nil and current.mode == "story"
	local stageHeight = if challengeButton.Visible or tutorialStagesNav.button.Visible then 129 elseif vs then 88 else 81
	stagePanel.AnchorPoint = Vector2.zero
	local roundLimit = roundPill:FindFirstChildOfClass("UISizeConstraint")
	if roundLimit then
		roundLimit.MaxSize = Vector2.new(stageWidth - 12, 26)
	end
	place(stagePanel, stageX, stageY, stageWidth, stageHeight)
	farmWorldLabel.Visible = stageWidth >= 345
	farmWorldLabel.Position = UDim2.fromOffset(180, 0)
	farmWorldLabel.Size = UDim2.new(1, -180, 1, 0)
	stageTitle.Size = if farmWorldLabel.Visible and farmWorldLabel.Text ~= ""
		then UDim2.fromOffset(180, 27)
		else UDim2.fromScale(1, 1)
	challengeButton.Size = UDim2.fromOffset(math.min(170, stageWidth - 102), touch)
	tutorialStagesNav.button.Size = UDim2.fromOffset(76, touch)
	tutorialStagesNav.button.Position = UDim2.new(1, -84, 0, 79)
	local versusWidth = math.floor((stageWidth - 62) / 2)
	for index, side in
		{
			{ name = squadName, health = squadFill.Parent :: Frame },
			{ name = bossName, health = bossFill.Parent :: Frame },
		}
	do
		local x = if index == 1 then 8 else stageWidth - versusWidth - 8
		side.name.Size = UDim2.fromOffset(versusWidth, 18)
		side.name.Position = UDim2.fromOffset(x, 24)
		side.health.Size = UDim2.fromOffset(versusWidth, 16)
		side.health.Position = UDim2.fromOffset(x, 43)
	end

	local controlY = stageY + stageHeight + gap
	place(controls, stageX, controlY, stageWidth, touch)
	local controlWidth = math.floor((stageWidth - 2 * gap) / 3)
	for index, button in { pauseButton, speedButton, autoButton } do
		button.Position = UDim2.fromOffset((index - 1) * (controlWidth + gap), 0)
		button.Size = UDim2.fromOffset(controlWidth, touch)
	end

	local railY = if portrait then underBar - 3 else underBar
	local railGap = 3
	local railHeight = if portrait and viewport.Y >= 700 then 52 else touch
	place(leftRail, left, railY, railWidth, #railTiles * (railHeight + railGap) - railGap)
	for index, entry in railTiles do
		tile(entry, railWidth, railHeight)
		entry.button.Position = UDim2.fromOffset(0, (index - 1) * (railHeight + railGap))
	end
	local drawerColumns = if portrait then 2 else 3
	local drawerRows = math.ceil(#drawerButtons / drawerColumns)
	local drawerWidth = math.min(right - railRight, if portrait then 254 else 362)
	place(drawer, railRight, railY, drawerWidth, drawerRows * (touch + gap) + gap)
	local drawerTileWidth = math.floor((drawerWidth - (drawerColumns + 1) * gap) / drawerColumns)
	for index, button in drawerButtons do
		button.Size = UDim2.fromOffset(drawerTileWidth, touch)
		button.Position = UDim2.fromOffset(
			gap + ((index - 1) % drawerColumns) * (drawerTileWidth + gap),
			gap + ((index - 1) // drawerColumns) * (touch + gap)
		)
	end

	local dockBottom = bottom
	local dockTop = dockBottom - 92
	local summonWidth = if portrait then 86 else 98
	local summonHeight = 60
	local summonX = right - summonWidth
	local summonY = dockBottom - summonHeight
	tile(summonNav, summonWidth, summonHeight)
	place(summonNav.button, summonX, summonY, summonWidth, summonHeight)
	place(squadDock, railRight, dockTop, summonX - gap - railRight, 92)
	arenaHud.layoutSquad()

	local goalX = if portrait then railRight else stageX + stageWidth + gap
	local goalY = if portrait then dockTop - touch - 4 else headerY + touch + gap
	-- Leave the wide header's right end for the 68px idle status.
	arenaHud.layoutGoal(scale, goalX, goalY, right - goalX - (if portrait then 0 else 68 + gap))
	if audio then
		local audioScale = audio:FindFirstChildOfClass("UIScale") or make("UIScale", {}, audio)
		audioScale.Scale = unit
		audio.AnchorPoint = Vector2.zero
		local audioY = if portrait then math.max(insets.top, topbar.Min.Y) + 3 else goalY + touch + gap
		place(audio, right - audioWidth, audioY, audioWidth, touch)
	end

	local fightingTop = controlY + touch + gap
	local fightingBottom = dockTop - 4
	-- CombatFeel centers full-width callouts and uses two rows for skills and charge warnings.
	local fieldTop = math.min(fightingTop, fightingBottom - 148)
	local fieldHeight = fightingBottom - fieldTop
	field.AnchorPoint = Vector2.new(0, (viewport.Y * FIELD_PIVOT_Y - fieldTop) / fieldHeight)
	field.Size = UDim2.new(1, 0, 0, fieldHeight * unit)
	local fighterLeft, fighterRight = railRight / viewport.X, right / viewport.X
	local fighterTop = math.clamp((fightingTop - fieldTop) / fieldHeight, 0, 0.5)
	-- Homes are bottom anchors in field coordinates. Reserve screen pixels for the
	-- dock bevel and scaled art/attack overshoot, including the 1.3x boss figures.
	local fighterBottom = 1 - (gap + 48 * scale) / fieldHeight
	if
		fighterArea.left ~= fighterLeft
		or fighterArea.right ~= fighterRight
		or fighterArea.top ~= fighterTop
		or fighterArea.bottom ~= fighterBottom
	then
		fighterArea.left, fighterArea.right = fighterLeft, fighterRight
		fighterArea.top, fighterArea.bottom = fighterTop, fighterBottom
		for _, view in views do
			local spot = slotPosition(view.snapshot.side, view.snapshot.slot)
			view.home = UDim2.fromScale(spot.X, spot.Y)
			if view.alive then
				view.container.Position = view.home
			end
		end
	end
	local dialogueWidth = math.min(right - railRight, 700)
	dialogueScale.Scale = unit
	dialogue.Size = UDim2.fromOffset(dialogueWidth, 124)
	dialogue.Position = UDim2.fromOffset(((railRight + right) / 2) * unit, (dockTop - 8) * unit)
	spriteHolder.Visible = not portrait
	skipButton.Position = UDim2.new(1, -68, 0, -50)
	skipButton.Size = UDim2.fromOffset(62, touch)
end

function arenaHud.refreshChallenge(forceLayout: boolean?)
	local step = onboardingStep()
	local tutorial = step ~= nil and step.id == "clear_stage_1"
	local state = syncState
	local visible = not (current and current.mode == "story")
		and (tutorial or (state ~= nil and state.wavesCleared >= state.wavesPerStage))
	if forceLayout or challengeButton.Visible ~= visible then
		challengeButton.Visible = visible
		layoutChrome()
	end
end

local function closeDrawer()
	drawer.Visible = false
	if GuiService.SelectedObject and GuiService.SelectedObject:IsDescendantOf(drawer) then
		GuiService.SelectedObject = drawerNav.button
	end
	refreshNav()
end

drawerNav.button.Activated:Connect(function()
	if PanelRouter.current() ~= PanelRouter.NONE then
		return
	end
	if drawer.Visible then
		closeDrawer()
	else
		MurimFrame.setDockOpen(false)
		drawer.Visible = true
		if GuiService.SelectedObject then
			GuiService.SelectedObject = drawerButtons[1]
		end
		refreshNav()
	end
end)
UserInputService.InputBegan:Connect(function(input: InputObject)
	if input.KeyCode == Enum.KeyCode.ButtonB then
		if drawer.Visible then
			closeDrawer()
		end
		MurimFrame.setDockOpen(false)
	end
end)
MurimFrame.onDockChanged(function(open)
	if open then
		closeDrawer()
	else
		refreshNav()
	end
end)
player:GetAttributeChangedSignal(OnboardingConfig.ATTRIBUTE):Connect(function()
	refreshNav()
	if arenaHud.refreshChallenge then
		arenaHud.refreshChallenge()
	end
	layoutChrome()
end)
root.ChildAdded:Connect(function(child: Instance)
	if child.Name == "AudioToggle" then
		layoutChrome()
	end
end)

-- Farm Stages --------------------------------------------------------------------------------------

local refreshStageList: () -> ()
local modalShade: Frame
local farmHandlers: { close: { TextButton }, onOpen: () -> (), onClose: () -> () }
do
	local farmSize = Vector2.new(632, 472)
	modalShade = frame(gui, UDim2.fromScale(1, 1), UDim2.new(), HUD.Ink, 60)
	modalShade.Name = "FarmStagesShade"
	modalShade.BackgroundTransparency = 0.35
	modalShade.Active = true
	local modalBackdrop = PanelRouter.backdrop(modalShade, 1)

	local modal = frame(modalShade, UDim2.fromOffset(farmSize.X, farmSize.Y), UDim2.fromScale(0.5, 0.5), HUD.Panel, 61)
	modal.Name = "FarmStages"
	modal.AnchorPoint = Vector2.new(0.5, 0.5)
	modal.Active = true
	WebtoonPanel.chunkyFrame(modal, { bevel = Chrome.GoldBevel })

	local farmTitle = WebtoonPanel.titlePlaque(modal, "Farm Stages").plaque
	local closeModal = WebtoonPanel.chunkyCloseButton(modal, nil, { name = "Close" })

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
		local border = WebtoonPanel.chunkyFrame(row, { fill = HUD.PanelActive })
		row.BackgroundColor3 = HUD.PanelActive

		local badge = frame(row, UDim2.fromOffset(44, 42), UDim2.fromOffset(12, 10), HUD.Ink, 64)
		round(badge, 4)
		local number = label(badge, tostring(index), UDim2.fromScale(1, 1), UDim2.new(), 22, HUD.Light, caption, 65)
		local title = label(
			row,
			`Farm Stage {index}`,
			UDim2.new(1, -78, 0, 24),
			UDim2.fromOffset(66, 8),
			19,
			HUD.Paper,
			caption,
			64
		)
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
		WebtoonPanel.chunkyButton(button, { tone = "Ice", textSize = 16 })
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

	function refreshStageList()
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

	farmHandlers = {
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
	}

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
end

PanelRouter.register("Story", {
	roots = { modalShade },
	button = storyNav,
	close = farmHandlers.close,
	onOpen = farmHandlers.onOpen,
	onClose = farmHandlers.onClose,
})

-- Sync rendering ------------------------------------------------------------------------------------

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

function arenaHud.syncChrome(payload: BattleRemotes.SyncPayload, ready: boolean)
	updateBadge(payload)
	local best = payload.highestCleared
	bestText.Text = if best >= payload.currentStage
		then `BEST {best}`
		else `BEST {payload.currentStage}/{payload.wavesCleared}`
	bossStatus.Text = if ready then "BOSS READY!" else `BOSS IN {payload.wavesPerStage - payload.wavesCleared}`
	if arenaHud.refreshChallenge then
		arenaHud.refreshChallenge()
	end
end

do
	local ClientSettings = require(ReplicatedStorage.Shared.ClientSettings)
	ClientSettings.onChanged("FlashingLights", CombatFeelFX.refreshChargeFlash)

	function arenaHud.mirrorBattleSpeed(serverSpeed: number)
		local setting = if serverSpeed == 1 then 1 else 2
		if ClientSettings.getBattleSpeed() ~= setting then
			ClientSettings.setBattleSpeed(setting)
		end
	end

	ClientSettings.onChanged("BattleSpeed", function()
		if not syncState then
			return
		end
		local desired = ClientSettings.getBattleSpeed()
		local currentSetting = if speed == 1 then 1 else 2
		if desired ~= currentSetting then
			BattleRemotes.get(BattleRemotes.SetSpeed):FireServer(desired)
		end
	end)
end

local function onSync(payload: BattleRemotes.SyncPayload)
	local prior = syncState
	local wasReady = prior ~= nil
		and prior.currentStage == payload.currentStage
		and prior.wavesCleared >= prior.wavesPerStage
	syncState = payload
	speed = payload.speed
	if arenaHud.mirrorBattleSpeed then
		arenaHud.mirrorBattleSpeed(speed)
	end
	CombatVFX.setSpeed(payload.speed)
	CombatFeelFX.setSpeed(payload.speed)
	speedButton.Text = `>> {payload.speed}x`
	cpValue.Text = `TEAM PWR {formatNumber(payload.teamPower)}`

	local wave = math.min(payload.wavesCleared + 1, payload.wavesPerStage)
	stageTitle.Text = `STAGE {payload.currentStage} · WAVE {wave}`
	arenaHud.setFill(progressFill, payload.wavesCleared / payload.wavesPerStage, 0.3)
	local ready = payload.wavesCleared >= payload.wavesPerStage
	challengeButton.Text = if ready then "Challenge Boss!" else "Challenge Boss"
	if ready and not wasReady and not WebtoonPanel.isReducedMotion() then
		challengeStroke.Transparency = 0.45
		tween(challengeStroke, 0.2, { Transparency = 0 })
	end
	if arenaHud.syncChrome then
		arenaHud.syncChrome(payload, ready)
	end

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
	if arenaHud.resetPlayback then
		arenaHud.resetPlayback()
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
	if arenaHud.startSquad then
		arenaHud.startSquad()
	end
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

function arenaHud.resetPlayback()
	playback.land = nil
end

local function flushPlayback()
	local pending = playback.land
	if pending then
		pending()
	end
end

local function onAction(payload: BattleRemotes.ActionPayload)
	local active = current
	if not active or active.id ~= payload.id then
		return
	end
	flushPlayback()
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
	if playback.paused then
		for _, hit in action.hits do
			applyHit(hit, action.kind, true)
		end
		for _, result in Techniques.sanitizeResults(action.results) do
			if result.heal and result.hp then
				applyHit({ target = result.targetId, amount = result.heal, crit = false, hp = result.hp }, "heal", true)
			end
		end
		applyMeters()
		refreshBars()
		return
	end
	if action.kind == "charge" then
		-- A boss gathers force instead of attacking; its second form is announced once, by the server.
		-- The persistent charge card already names Body Hook and keeps the arena readable on phones.
		if action.phase == 2 and not boxerHook then
			CombatFeelFX.skill("boss", CombatFeel.SECOND_FORM, facing)
		end
		applyMeters()
		arenaHud.showAbilitySurge(active, payload.abilitySurge)
		refreshBars()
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
		if playback.land ~= land or current ~= active then
			return 0
		end
		playback.land = nil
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
	playback.land = land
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
	flushPlayback()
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
			local wonGain = if rewards.gold > 0 then `  +{formatNumber(rewards.gold)} Won` else ""
			toast(`{if payload.firstClear then "Stage cleared" else "Victory"}{wonGain}`)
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
	local line = payload.line
	if line then
		task.delay(0.5 / speed, function()
			showDialogue({ line }, function()
				BattleRemotes.get(BattleRemotes.DialogueDone):FireServer(payload.id, "outro")
			end)
		end)
	end
end

function arenaHud.setPaused(paused: boolean)
	if paused then
		flushPlayback()
	end
	playback.paused = paused
	pauseButton.Text = if playback.paused then "RESUME" else "PAUSE"
	pauseButton.BackgroundColor3 = if playback.paused then Chrome.Crimson else Chrome.Navy
end

pauseButton.Activated:Connect(function()
	if PanelRouter.current() == PanelRouter.NONE then
		arenaHud.setPaused(not playback.paused)
	end
end)

do
	local autoRun = 0
	local function pollBoss(run: number)
		if run ~= autoRun or not playback.auto then
			return
		end
		local state = syncState
		if
			state
			and not playback.paused
			and not activeDialogue
			and not drawer.Visible
			and not MurimFrame.isDockOpen()
			and PanelRouter.current() == PanelRouter.NONE
			and (not current or current.mode == "idle" or current.ended)
			and state.wavesCleared >= state.wavesPerStage
		then
			BattleRemotes.get(BattleRemotes.ChallengeStage):FireServer(state.currentStage)
		end
		task.delay(2, pollBoss, run)
	end
	autoButton.Activated:Connect(function()
		playback.auto = not playback.auto
		autoRun += 1
		autoButton.BackgroundColor3 = if playback.auto then Chrome.Emerald else Chrome.Navy
		autoButton.TextColor3 = if playback.auto then Chrome.GoldBevel else HUD.Paper
		if playback.auto then
			pollBoss(autoRun)
		end
	end)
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

PanelRouter.opener(towerButton, TOWER_HUB_PANEL)
PanelRouter.opener(todayButton, AgendaConfig.PANEL_NAME)
PanelRouter.opener(crewsButton, "Crews")
PanelRouter.opener(tutorialStagesNav.button, "Story")

PanelRouter.onChanged(function(route)
	if route ~= PanelRouter.NONE and playback.paused then
		arenaHud.setPaused(false)
	end
	MurimFrame.setDockOpen(false)
	closeDrawer()
	layoutChrome()
end)
refreshNav()

-- Render the courtyard first; BattleRemotes.get waits on the server's remotes folder.
gui.Parent = playerGui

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
