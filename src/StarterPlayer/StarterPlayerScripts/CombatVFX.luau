--!strict

--[[
	Calm 2D combat effects for the Murim Arena courtyard, driven by MurimArenaUI on each landed action:
	faction-styled slash arcs, brief hit-flash rings and a throttled technique tag on crits. A technique
	gathers qi on the caster first, and the blow sheds petals in the school's colour. Styles and caps live in
	CombatVFXConfig. MurimVFX draws the new shapes.

	The mechanisms of combat juice live here too: hit-stop over the fighters' tweens, a small screen shake
	and the ink puff of a fallen unit. CombatFeelFX decides how hard each blow hits and draws the damage
	numbers, the skill banner and the wave-clear stamp.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local UITheme = require(ReplicatedStorage.Shared.UITheme)
local AudioConfig = require(ReplicatedStorage.AudioConfig)
local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
local IntroGate = require(ReplicatedStorage.Shared.IntroGate)
local MurimVFX = require(ReplicatedStorage.Shared.MurimVFX)
script.Parent:WaitForChild("SignatureCastStyles")
local SignatureCastStyles = require(script.Parent.SignatureCastStyles)

type Style = CombatVFXConfig.Style
export type SignatureStyle = SignatureCastStyles.Style

export type HitInfo = {
	at: UDim2,
	amount: number,
	crit: boolean,
}

export type StrikeInfo = {
	style: Style,
	from: UDim2,
	facing: number,
	hits: { HitInfo },
	crit: boolean,
	ultimate: boolean,
	signature: boolean?,
}

local P = CombatVFXConfig.Palette
local T = CombatVFXConfig.Timing
local TITLE_FONT = UITheme.Faces.Title

local CombatVFX = {}
CombatVFX.resolveSignature = SignatureCastStyles.resolve

local layer: Frame? = nil
local figureHeight = 150
local speed = 1
local active: { [Instance]: boolean } = {}
local signatureTweens: { [Instance]: Tween } = {}
local signatureGeneration = 0
local activeCount = 0
local lastTechniqueTag = -math.huge

local function seconds(base: number): number
	return CombatVFXConfig.duration(base, speed)
end

local function tween(
	instance: Instance,
	duration: number,
	goals: { [string]: any },
	style: Enum.EasingStyle?,
	direction: Enum.EasingDirection?
): Tween
	local t = TweenService:Create(
		instance,
		TweenInfo.new(duration, style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.Out),
		goals
	)
	t:Play()
	return t
end

-- True when the player asked for less motion, through Roblox's setting or the ReduceMotion attribute.
local function reducedMotion(): boolean
	local player = Players.LocalPlayer
	if player and player:GetAttribute(CombatVFXConfig.REDUCE_MOTION_ATTRIBUTE) == true then
		return true
	end
	local ok, enabled = pcall(function(): boolean
		return GuiService.ReducedMotionEnabled
	end)
	return ok and enabled == true
end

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

local function release(instance: Instance)
	local running = signatureTweens[instance]
	if running then
		signatureTweens[instance] = nil
		running:Cancel()
		running:Destroy()
	end
	if active[instance] then
		active[instance] = nil
		activeCount -= 1
		instance:Destroy()
	end
end

-- Parents a transient effect to the layer and destroys it after `lifetime` seconds.
local function track(instance: GuiObject, lifetime: number)
	local parent = layer
	if not parent then
		instance:Destroy()
		return
	end
	instance.Parent = parent
	active[instance] = true
	activeCount += 1
	task.delay(lifetime, release, instance)
end

local function hasRoom(): boolean
	return activeCount < CombatVFXConfig.MAX_ACTIVE_EFFECTS
end

local function body(at: UDim2): UDim2
	return at + UDim2.fromOffset(0, -math.floor(figureHeight * 0.45))
end

local function blank(size: UDim2, position: UDim2, z: number): Frame
	return make("Frame", {
		Size = size,
		Position = position,
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = z,
	})
end

local function corner(parent: Instance)
	make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, parent)
end

-- Arcs ----------------------------------------------------------------------------------------------

-- A ring whose stroke is masked by a linear gradient, leaving one tapered crescent that sweeps and fades.
local function crescent(style: Style, center: UDim2, facing: number, color: Color3, thickness: number, scale: number)
	local size = style.size * scale
	local duration = seconds(T.SLASH_SECONDS)
	local ring = blank(UDim2.fromOffset(size * 0.85, size * 0.85), center, 3)
	corner(ring)
	local line: UIStroke = make("UIStroke", { Color = color, Thickness = thickness, Transparency = 0 }, ring)
	local base = if facing > 0 then -35 else 215
	local gradient: UIGradient = make("UIGradient", {
		Color = ColorSequence.new(style.edge, color),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.05),
			NumberSequenceKeypoint.new(0.22, 0.15),
			NumberSequenceKeypoint.new(0.42, 1),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Rotation = base,
	}, line)
	track(ring, duration + 0.05)
	tween(gradient, duration, { Rotation = base + style.sweep * facing }, Enum.EasingStyle.Sine)
	tween(ring, duration, { Size = UDim2.fromOffset(size, size) })
	tween(line, duration, { Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
end

local function palm(style: Style, center: UDim2)
	local duration = seconds(T.SLASH_SECONDS)
	local orb = blank(UDim2.fromOffset(style.size * 0.3, style.size * 0.3), center, 2)
	orb.BackgroundColor3 = style.arc
	orb.BackgroundTransparency = 0.55
	corner(orb)
	make("UIStroke", { Color = style.edge, Thickness = style.thickness, Transparency = 0.2 }, orb)
	track(orb, duration + 0.05)
	tween(orb, duration, { Size = UDim2.fromOffset(style.size, style.size), BackgroundTransparency = 1 })
	local edge = orb:FindFirstChildOfClass("UIStroke")
	if edge then
		tween(edge, duration, { Transparency = 1 })
	end
end

local function burst(style: Style, center: UDim2, facing: number)
	local duration = seconds(T.SLASH_SECONDS)
	local length = style.size * 0.45
	for index, angle in { -28, -9, 9, 28 } do
		local radians = math.rad(angle)
		local dx, dy = math.cos(radians) * facing, math.sin(radians)
		local needle = blank(
			UDim2.fromOffset(length, style.thickness),
			center - UDim2.fromOffset(dx * length * 0.9, dy * length * 0.9),
			3
		)
		needle.BackgroundColor3 = if index % 2 == 0 then style.arc else style.edge
		needle.BackgroundTransparency = 0.1
		needle.Rotation = if facing > 0 then angle else 180 - angle
		track(needle, duration + 0.05)
		tween(needle, duration, {
			Position = center + UDim2.fromOffset(dx * length * 0.35, dy * length * 0.35),
			BackgroundTransparency = 1,
		})
	end
	local ink = blank(UDim2.fromOffset(10, 10), center, 2)
	ink.BackgroundColor3 = style.edge
	ink.BackgroundTransparency = 0.4
	corner(ink)
	track(ink, duration + 0.05)
	tween(ink, duration, { Size = UDim2.fromOffset(style.size * 0.5, style.size * 0.5), BackgroundTransparency = 1 })
end

local function slash(style: Style, center: UDim2, facing: number)
	local duration = seconds(T.SLASH_SECONDS)
	local line = blank(UDim2.fromOffset(style.size * 0.3, style.thickness), center, 3)
	line.BackgroundColor3 = Color3.new(1, 1, 1)
	line.BackgroundTransparency = 0
	line.Rotation = 35 * facing
	make("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, style.edge),
			ColorSequenceKeypoint.new(0.5, style.arc),
			ColorSequenceKeypoint.new(1, style.edge),
		}),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.25, 0.05),
			NumberSequenceKeypoint.new(0.75, 0.05),
			NumberSequenceKeypoint.new(1, 1),
		}),
	}, line)
	track(line, duration + 0.05)
	tween(line, duration * 0.4, { Size = UDim2.fromOffset(style.size, style.thickness) }, Enum.EasingStyle.Quart)
	task.delay(duration * 0.4, function()
		if line.Parent then
			tween(line, duration * 0.6, { BackgroundTransparency = 1, Size = UDim2.fromOffset(style.size, 1) })
		end
	end)
end

local function arc(style: Style, center: UDim2, facing: number)
	local shape = style.shape
	if shape == "palm" then
		palm(style, center)
	elseif shape == "burst" then
		burst(style, center, facing)
	elseif shape == "slash" then
		slash(style, center, facing)
	elseif shape == "cleave" then
		crescent(style, center, facing, style.arc, style.thickness, 1)
		crescent(style, center, facing, style.edge, math.max(1, style.thickness - 3), 1.18)
	else
		crescent(style, center, facing, style.arc, style.thickness, 1)
	end
end

-- Hit feedback --------------------------------------------------------------------------------------

local function flash(color: Color3, center: UDim2, crit: boolean)
	local duration = seconds(T.FLASH_SECONDS)
	local ring = blank(UDim2.fromOffset(14, 14), center, 4)
	corner(ring)
	local line: UIStroke = make("UIStroke", {
		Color = color,
		Thickness = if crit then 3.5 else 2.5,
		Transparency = 0.1,
	}, ring)
	local goal = if crit then 74 else 56
	track(ring, duration + 0.05)
	tween(ring, duration, { Size = UDim2.fromOffset(goal, goal) })
	tween(line, duration, { Transparency = 1 })
end

local function techniqueTag(style: Style, from: UDim2)
	local now = os.clock()
	if now - lastTechniqueTag < T.TECHNIQUE_TAG_COOLDOWN or not hasRoom() then
		return
	end
	lastTechniqueTag = now
	local duration = seconds(T.TECHNIQUE_TAG_SECONDS)
	local start = from + UDim2.fromOffset(0, -figureHeight * 1.2 - 18)
	local tag: CanvasGroup = make("CanvasGroup", {
		Size = UDim2.fromOffset(0, 24),
		AutomaticSize = Enum.AutomaticSize.X,
		Position = start,
		AnchorPoint = Vector2.new(0.5, 1),
		BackgroundColor3 = P.Parchment,
		GroupTransparency = 1,
		ZIndex = 7,
	})
	corner(tag)
	make("UIStroke", { Color = P.Crimson, Thickness = 1.5 }, tag)
	make("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }, tag)
	make("TextLabel", {
		Size = UDim2.fromScale(0, 1),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundTransparency = 1,
		Text = `{style.glyph}  {style.technique}`,
		TextSize = 15,
		TextColor3 = P.Lacquer,
		FontFace = TITLE_FONT,
		ZIndex = 8,
	}, tag)
	track(tag, duration + 0.05)
	tween(tag, duration * 0.25, { GroupTransparency = 0, Position = start + UDim2.fromOffset(0, -6) })
	task.delay(duration * 0.7, function()
		if tag.Parent then
			tween(tag, duration * 0.3, { GroupTransparency = 1 })
		end
	end)
end

-- Hit-stop -----------------------------------------------------------------------------------------

local fighterTweens: { [Tween]: boolean } = {}
local frozenUntil = 0
local freezeToken = 0

-- Screen shake --------------------------------------------------------------------------------------

local shakeTarget: GuiObject? = nil
local shakeRest = UDim2.new()
local shakeToken = 0
-- Decaying offsets as fractions of the shake strength.
local SHAKE_STEPS = { { 1, -0.6 }, { -0.8, 0.5 }, { 0.5, 0.3 }, { -0.25, -0.15 } }

-- Ink dissolve ----------------------------------------------------------------------------------------

local puffPool: { Frame } = {}
-- { x, y, size } each blot drifts to, in field pixels.
local PUFF_SPREAD = { { -26, -18, 40 }, { 24, -24, 34 }, { -8, -44, 30 }, { 14, 6, 26 } }

local function fillPuffPool(parent: Frame)
	table.clear(puffPool)
	for index = 1, CombatVFXConfig.PUFF_POOL_SIZE do
		local blot: Frame = make("Frame", {
			Name = "InkPuff",
			Size = UDim2.fromOffset(10, 10),
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundColor3 = UITheme.Colors.HanziInk,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Visible = false,
			ZIndex = 5,
		}, parent)
		corner(blot)
		puffPool[index] = blot
	end
end

local function inkPuff(center: UDim2, duration: number)
	for index = 1, CombatVFXConfig.PUFF_BLOTS do
		local blot = table.remove(puffPool)
		if not blot then
			return
		end
		local spread = PUFF_SPREAD[(index - 1) % #PUFF_SPREAD + 1]
		blot.Position = center
		blot.Size = UDim2.fromOffset(10, 10)
		blot.BackgroundTransparency = 0.3
		blot.Visible = true
		tween(blot, duration, {
			Position = center + UDim2.fromOffset(spread[1], spread[2]),
			Size = UDim2.fromOffset(spread[3], spread[3]),
			BackgroundTransparency = 1,
		})
		task.delay(duration + 0.02, function()
			if blot.Parent then
				blot.Visible = false
				table.insert(puffPool, blot)
			end
		end)
	end
end

-- Public API ----------------------------------------------------------------------------------------

-- `shakeRoot` is the frame nudged by CombatVFX.shake (the arena root); it must rest at a fixed Position.
function CombatVFX.mount(field: Frame, figHeight: number, shakeRoot: GuiObject?)
	if layer then
		layer:Destroy()
	end
	figureHeight = figHeight
	shakeTarget = shakeRoot
	if shakeRoot then
		shakeRest = shakeRoot.Position
	end
	local created: Frame = make("Frame", {
		Name = "CombatVFX",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 118,
	}, field)
	layer = created
	fillPuffPool(created)
end

function CombatVFX.isReducedMotion(): boolean
	return reducedMotion()
end

-- A tween on a fighter (lunge out / back) that CombatVFX.hitStop can freeze. Created paused while a
-- hit-stop is running, and started when it ends.
function CombatVFX.fighterTween(
	instance: Instance,
	duration: number,
	goals: { [string]: any },
	style: Enum.EasingStyle?
): Tween
	local t = TweenService:Create(
		instance,
		TweenInfo.new(duration, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		goals
	)
	fighterTweens[t] = true
	t.Completed:Once(function()
		fighterTweens[t] = nil
	end)
	if os.clock() >= frozenUntil then
		t:Play()
	end
	return t
end

-- Freezes every fighter tween in flight for `base` seconds (shortened at 2x / 3x), then resumes them.
-- Returns the real seconds frozen so the caller can hold its own follow-up for as long. With `exact` the
-- caller has already scaled `base` for the battle speed.
function CombatVFX.hitStop(base: number, exact: boolean?): number
	local duration = if exact then base else seconds(base)
	local now = os.clock()
	if now + duration <= frozenUntil then
		return math.max(0, frozenUntil - now)
	end
	frozenUntil = now + duration
	freezeToken += 1
	local token = freezeToken
	for t in fighterTweens do
		t:Pause()
	end
	task.delay(duration, function()
		if token ~= freezeToken then
			return
		end
		frozenUntil = 0
		for t in fighterTweens do
			t:Play()
		end
	end)
	return duration
end

-- Small decaying nudge of the arena root, `pixels` at its widest. Skipped under reduced motion.
function CombatVFX.shake(pixels: number)
	local target = shakeTarget
	if not target or reducedMotion() then
		return
	end
	shakeToken += 1
	local token = shakeToken
	local step = T.SHAKE_SECONDS / (#SHAKE_STEPS + 1)
	task.spawn(function()
		for _, offset in SHAKE_STEPS do
			if token ~= shakeToken then
				return
			end
			tween(
				target,
				step,
				{ Position = shakeRest + UDim2.fromOffset(offset[1] * pixels, offset[2] * pixels) },
				Enum.EasingStyle.Sine
			)
			task.wait(step)
		end
		if token == shakeToken then
			tween(target, step, { Position = shakeRest }, Enum.EasingStyle.Sine)
		end
	end)
end

-- Death of a unit: its figure fades and shrinks into a small ink puff, then `onDone` runs so the
-- caller can remove the unit. `onDone` is scheduled by time, never by a tween's Completed signal, so a
-- cancelled or overwritten tween can not leave a half-faded figure behind.
function CombatVFX.dissolve(figure: CanvasGroup, scale: UIScale?, at: UDim2, onDone: () -> (), exact: number?)
	local duration = exact or seconds(T.DISSOLVE_SECONDS)
	tween(figure, duration, { GroupTransparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	if scale then
		tween(scale, duration, { Scale = scale.Scale * 0.82 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	end
	inkPuff(body(at), duration)
	task.delay(duration, onDone)
end

function CombatVFX.setSpeed(value: number)
	speed = math.max(1, value)
end

function CombatVFX.clear()
	signatureGeneration += 1
	for instance in active do
		release(instance)
	end
	-- Fighters of the previous battle are gone: drop their tweens and any hit-stop over them.
	for t in fighterTweens do
		t:Cancel()
	end
	table.clear(fighterTweens)
	freezeToken += 1
	frozenUntil = 0
end

local function castPiece(
	holder: CanvasGroup,
	size: Vector2,
	offset: Vector2,
	color: Color3,
	angle: number,
	round: boolean?
): Frame
	local piece = blank(UDim2.fromOffset(size.X, size.Y), UDim2.new(0.5, offset.X, 0.5, offset.Y), holder.ZIndex)
	piece.BackgroundColor3 = color
	piece.BackgroundTransparency = 0
	piece.Rotation = angle
	if round then
		corner(piece)
	end
	piece.Parent = holder
	return piece
end

type CastPhase = "anticipation" | "release" | "impact"

local function drawSignature(
	style: SignatureStyle,
	phase: CastPhase,
	center: UDim2,
	goal: UDim2,
	facing: number,
	lifetime: number,
	move: boolean
)
	local player = Players.LocalPlayer
	if not layer or not hasRoom() or not player or not IntroGate.isOpen(player) then
		return
	end
	local ink, light = Color3.fromHex(style.ink), Color3.fromHex(style.light)
	local holder: CanvasGroup = make("CanvasGroup", {
		Name = style.motif .. "_" .. phase,
		Size = UDim2.fromOffset(126, 94),
		Position = center,
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		GroupTransparency = 0.05,
		ZIndex = 5,
	})
	local turn: number
	if style.motif == "plum" then
		if phase ~= "impact" then
			local length = if phase == "release" then 86 else 48
			castPiece(holder, Vector2.new(length, 10), Vector2.zero, ink, -28 * facing, true)
			castPiece(holder, Vector2.new(length - 8, 4), Vector2.zero, light, -28 * facing, true)
		else
			castPiece(holder, Vector2.new(15, 15), Vector2.zero, ink, 0, true)
		end
		local radius = if phase == "impact" then 24 else 14
		for index = 1, 5 do
			local angle = index * 2 * math.pi / 5
			local x = math.cos(angle) * radius
			local y = math.sin(angle) * radius
			castPiece(
				holder,
				Vector2.new(13, 7),
				Vector2.new(x, y),
				if phase == "impact" then light else ink,
				math.deg(angle),
				true
			)
		end
		turn = 24 * facing
	elseif style.motif == "taiji" then
		local diameter = if phase == "release" then 64 elseif phase == "impact" then 46 else 40
		local disc = castPiece(holder, Vector2.new(diameter, diameter), Vector2.zero, Color3.new(1, 1, 1), 0, true)
		make("UIStroke", { Color = light, Thickness = 2 }, disc)
		make("UIGradient", {
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, ink),
				ColorSequenceKeypoint.new(0.49, ink),
				ColorSequenceKeypoint.new(0.51, light),
				ColorSequenceKeypoint.new(1, light),
			}),
		}, disc)
		local half = diameter * 0.5
		castPiece(holder, Vector2.new(half, half), Vector2.new(0, -half * 0.5), light, 0, true)
		castPiece(holder, Vector2.new(half, half), Vector2.new(0, half * 0.5), ink, 0, true)
		castPiece(holder, Vector2.new(8, 8), Vector2.new(0, -half * 0.5), ink, 0, true)
		castPiece(holder, Vector2.new(8, 8), Vector2.new(0, half * 0.5), light, 0, true)
		turn = if phase == "release" then 105 else 45
	else
		local range = if phase == "impact" then 1 else 2
		for index = -range, range do
			local x = index * (if phase == "release" then 21 else 13)
			local y = math.abs(index) * 8
			local angle = (60 - index * 9) * facing
			local offset = Vector2.new(x, y)
			local length = if phase == "release" then 35 else 21
			castPiece(holder, Vector2.new(length, 6), offset, ink, angle, true)
			castPiece(holder, Vector2.new(length - 8, 2), offset, light, angle, true)
		end
		turn = -14 * facing
	end
	track(holder, lifetime)
	local goals: { [string]: any } = {}
	if move then
		goals.Position = goal
		goals.Rotation = turn
	end
	if phase == "impact" then
		goals.GroupTransparency = 1
	end
	if next(goals) then
		signatureTweens[holder] = tween(holder, lifetime, goals, Enum.EasingStyle.Sine)
	end
end

function CombatVFX.playSignature(
	style: SignatureStyle,
	caster: GuiObject,
	from: UDim2,
	facing: number,
	targets: { UDim2 },
	onImpact: () -> ()
)
	local timing = SignatureCastStyles.timing(style, speed, reducedMotion())
	local token = signatureGeneration
	local center = body(from)
	local target = targets[1]
	local destination = if target then body(target) else center
	if style.motif == "pear" and #targets > 1 then
		for index = 2, #targets do
			destination = destination:Lerp(body(targets[index]), 1 / index)
		end
	end
	drawSignature(style, "anticipation", center, center, facing, timing.anticipation, timing.move)
	local player = Players.LocalPlayer
	local canLunge = timing.move and style.motif == "plum" and player ~= nil and IntroGate.isOpen(player)
	local recovery = 0.12 / speed
	task.delay(timing.anticipation, function()
		if token ~= signatureGeneration then
			return
		end
		local launch = center
		local landing = destination
		if style.motif == "taiji" then
			landing = center
		elseif style.motif == "pear" then
			launch = destination + UDim2.fromOffset(0, -36)
		end
		drawSignature(
			style,
			"release",
			if timing.move then launch else landing,
			landing,
			facing,
			timing.release,
			timing.move
		)
		local foe = target
		if canLunge and foe and caster.Parent then
			CombatVFX.fighterTween(caster, timing.release, { Position = from:Lerp(foe, 0.2) }, Enum.EasingStyle.Quart)
		end
	end)
	task.delay(timing.anticipation + timing.release, function()
		if token ~= signatureGeneration then
			return
		end
		for index = 1, math.min(#targets, CombatVFXConfig.MAX_ARCS_PER_ACTION) do
			local at = body(targets[index])
			drawSignature(style, "impact", at, at, facing, timing.impact, timing.move)
		end
		onImpact()
		if canLunge and caster.Parent then
			CombatVFX.fighterTween(caster, recovery, { Position = from }, Enum.EasingStyle.Sine)
		end
	end)
end

-- Qi drawing into the caster as a signature technique begins. A still ring under ReduceMotion.
-- The holder stays until the effect's own cleanup, so the last staggered stroke can finish fading.
-- CombatVFX.clear still removes it at once.
function CombatVFX.qiGathering(at: UDim2, style: Style)
	if not layer or not hasRoom() then
		return
	end
	local holder = blank(UDim2.fromOffset(150, 150), body(at), 3)
	holder.Name = "QiGathering"
	local _, life = MurimVFX.PlayQiGathering(holder, style.arc, seconds(0.7), reducedMotion())
	track(holder, life)
end

local function petalScatter(at: UDim2, color: Color3)
	if not layer or not hasRoom() then
		return
	end
	local holder = blank(UDim2.fromOffset(200, 200), body(at), 2)
	holder.Name = "PetalScatter"
	local _, life = MurimVFX.PlayPetalScatter(holder, 8, color, seconds(1.1), reducedMotion())
	track(holder, life)
end

-- Called when an attack lands: one styled arc and a flash ring per target (capped).
function CombatVFX.strike(info: StrikeInfo)
	local style = info.style
	if #info.hits > 0 then
		AudioConfig.cue(if info.crit or info.ultimate then "crit_hit" else "sword_hit")
		if info.crit then
			AudioConfig.cue("crit_impact")
		end
	end
	if info.signature then
		return
	end
	for index, hit in info.hits do
		local center = body(hit.at)
		if index <= CombatVFXConfig.MAX_ARCS_PER_ACTION and hasRoom() then
			arc(style, center, info.facing)
			flash(if hit.crit then CombatVFXConfig.Callouts.crit.color else style.flash, center, hit.crit)
		end
		if index == 1 and info.ultimate then
			petalScatter(hit.at, style.arc)
		end
	end
	if info.crit and not info.ultimate then
		techniqueTag(style, info.from)
	end
end

return CombatVFX
