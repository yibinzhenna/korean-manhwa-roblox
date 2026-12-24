--!strict

--[[
	2D webtoon combat effects driven by MurimArenaUI: faction-accented ink cuts, signature frames,
	and a throttled technique tag on crits. Styles and caps live in CombatVFXConfig.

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
local TITLE_FONT = UITheme.Webtoon.Faces.Heading

local CombatVFX = {}
CombatVFX.resolveSignature = SignatureCastStyles.resolve

type EffectSetting = "ScreenShake" | "DamageNumbers" | "AbilityEffects" | "FlashingLights"
local getEffectSetting: ((EffectSetting) -> boolean)? = nil

function CombatVFX.isEffectEnabled(key: EffectSetting): boolean
	if not Players.LocalPlayer then
		return true
	end
	if not getEffectSetting then
		-- Combat can also run in preview environments that omit the settings module.
		local ok, settings = pcall(function()
			return require(ReplicatedStorage.Shared.ClientSettings)
		end)
		if ok and type(settings) == "table" and type(settings.getBool) == "function" then
			getEffectSetting = settings.getBool
		end
	end
	local getBool = getEffectSetting
	return getBool == nil or getBool(key) ~= false
end

local layer: Frame? = nil
local figureHeight = 150
local speed = 1
local active: { [Instance]: boolean } = {}
local signatureTweens: { [Instance]: Tween } = {}
local signatureGeneration = 0
local activeCount = 0
local lastTechniqueTag = -math.huge

type ImpactCut = { ink: Frame, edge: Frame, gradient: UIGradient }
type ImpactSlot = {
	holder: CanvasGroup,
	cuts: { ImpactCut },
	point: Frame?,
	animation: Tween?,
	token: number,
}
local impactSlots: { [Instance]: ImpactSlot } = {}
local freeImpacts: { ImpactSlot } = {}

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
	return not ok or enabled == true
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
		local impact = impactSlots[instance]
		if impact then
			impact.token += 1
			local animation = impact.animation
			if animation then
				animation:Cancel()
				animation:Destroy()
				impact.animation = nil
			end
			instance.Parent = nil
			table.insert(freeImpacts, impact)
		else
			instance:Destroy()
		end
	end
end

-- Parents a transient effect to the layer until its lifetime expires.
local function track(instance: GuiObject, lifetime: number, impact: ImpactSlot?)
	local parent = layer
	if not parent then
		instance:Destroy()
		return
	end
	instance.Parent = parent
	active[instance] = true
	activeCount += 1
	if impact then
		local token = impact.token
		task.delay(lifetime, function()
			if impact.token == token then
				release(instance)
			end
		end)
	else
		task.delay(lifetime, release, instance)
	end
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

-- Impact cuts --------------------------------------------------------------------------------------

local function acquireImpact(): ImpactSlot
	local reusable = table.remove(freeImpacts)
	if reusable then
		return reusable
	end
	local holder: CanvasGroup = make("CanvasGroup", {
		Name = "ImpactCuts",
		Size = UDim2.fromOffset(210, 160),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		ZIndex = 4,
	})
	local slot: ImpactSlot = { holder = holder, cuts = {}, token = 0 }
	impactSlots[holder] = slot
	return slot
end

local function buildImpactPoint(holder: CanvasGroup): Frame
	local point = blank(UDim2.fromOffset(12, 12), UDim2.fromScale(0.5, 0.5), 6)
	point.Rotation = 45
	point.BackgroundTransparency = 0.05
	point.Parent = holder
	return point
end

local function impactCuts(style: Style, center: UDim2, facing: number, crit: boolean)
	if not layer then
		return
	end
	local still = reducedMotion()
	local duration = seconds(T.SLASH_SECONDS)
	local slot = acquireImpact()
	local holder = slot.holder
	holder.Position = center
	holder.GroupTransparency = 0
	local accent = if crit then CombatVFXConfig.Callouts.crit.color else style.arc
	local cuts = CombatVFXConfig.impactCuts(style.shape, still)
	for index, cut in cuts do
		local parts = slot.cuts[index]
		if not parts then
			local ink = blank(UDim2.new(), UDim2.new(), 4)
			ink.BackgroundColor3 = P.Ink
			ink.BackgroundTransparency = 0.06
			ink.Parent = holder
			local edge = blank(UDim2.new(), UDim2.new(), 5)
			edge.BackgroundColor3 = P.Paper
			edge.BackgroundTransparency = 0
			local gradient: UIGradient = make("UIGradient", {}, edge)
			edge.Parent = holder
			parts = { ink = ink, edge = edge, gradient = gradient }
			slot.cuts[index] = parts
		end
		local length = style.size * cut.length * (if crit then 1.18 else 1)
		local width = math.max(2, style.thickness + (if crit then 2 else 0) - index + 1)
		local offset = UDim2.new(0.5, 0, 0.5, cut.offset)
		local rotation = cut.angle * facing
		parts.ink.Size = UDim2.fromOffset(length + 8, width + 4)
		parts.ink.Position = offset
		parts.ink.Rotation = rotation
		parts.ink.Visible = true
		parts.edge.Size = UDim2.fromOffset(length, width)
		parts.edge.Position = offset
		parts.edge.Rotation = rotation
		parts.edge.Visible = true
		parts.gradient.Color = ColorSequence.new(accent, style.edge)
		parts.gradient.Rotation = if facing > 0 then 0 else 180
	end
	for index = #cuts + 1, #slot.cuts do
		local parts = slot.cuts[index]
		parts.ink.Visible = false
		parts.edge.Visible = false
	end
	if not still and CombatVFX.isEffectEnabled("FlashingLights") then
		local point = slot.point or buildImpactPoint(holder)
		slot.point = point
		point.BackgroundColor3 = if crit then P.Signal else style.flash
		point.Visible = true
	elseif slot.point then
		slot.point.Visible = false
	end
	track(holder, duration + 0.05, slot)
	local goal: { [string]: any } = { GroupTransparency = 1 }
	if not still then
		goal.Position = center + UDim2.fromOffset(20 * facing, 0)
	end
	slot.animation = tween(holder, duration, goal, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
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
		BackgroundColor3 = P.Ink,
		GroupTransparency = 1,
		ZIndex = 7,
	})
	make("UIStroke", { Color = P.Signal, Thickness = 1.5 }, tag)
	make("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }, tag)
	make("TextLabel", {
		Size = UDim2.fromScale(0, 1),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundTransparency = 1,
		Text = `{CombatVFXConfig.Callouts.crit.text}  //  {style.technique}`,
		TextSize = 15,
		TextColor3 = P.Paper,
		FontFace = TITLE_FONT,
		ZIndex = 8,
	}, tag)
	track(tag, duration + 0.05)
	local rest = if reducedMotion() then start else start + UDim2.fromOffset(0, -6)
	tween(tag, duration * 0.25, { GroupTransparency = 0, Position = rest })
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

-- `shakeRoot` is the battlefield frame nudged by CombatVFX.shake; it must rest at a fixed Position.
function CombatVFX.mount(field: Frame, figHeight: number, shakeRoot: GuiObject?)
	if layer then
		CombatVFX.clear()
		for _, impact in freeImpacts do
			impact.holder:Destroy()
		end
		table.clear(impactSlots)
		table.clear(freeImpacts)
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

-- Small decaying nudge of the battlefield, `pixels` at its widest. Skipped under reduced motion.
function CombatVFX.shake(pixels: number)
	local target = shakeTarget
	if not target or reducedMotion() or not CombatVFX.isEffectEnabled("ScreenShake") then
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
	local player = Players.LocalPlayer
	if player and IntroGate.isOpen(player) and not reducedMotion() then
		if scale then
			tween(scale, duration, { Scale = scale.Scale * 0.82 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		end
		inkPuff(body(at), duration)
	end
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

local function castPiece(holder: CanvasGroup, size: Vector2, offset: Vector2, color: Color3, angle: number): Frame
	local piece = blank(UDim2.fromOffset(size.X, size.Y), UDim2.new(0.5, offset.X, 0.5, offset.Y), holder.ZIndex)
	piece.BackgroundColor3 = color
	piece.BackgroundTransparency = 0
	piece.Rotation = angle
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
	if
		not layer
		or not hasRoom()
		or not player
		or not IntroGate.isOpen(player)
		or not CombatVFX.isEffectEnabled("AbilityEffects")
	then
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
			castPiece(holder, Vector2.new(length, 10), Vector2.zero, ink, -28 * facing)
			castPiece(holder, Vector2.new(length - 8, 4), Vector2.zero, light, -28 * facing)
		else
			castPiece(holder, Vector2.new(15, 15), Vector2.zero, ink, 45)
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
				math.deg(angle)
			)
		end
		turn = 24 * facing
	elseif style.motif == "taiji" then
		local diameter = if phase == "release" then 58 elseif phase == "impact" then 42 else 34
		local field = castPiece(holder, Vector2.new(diameter, diameter), Vector2.zero, ink, 45)
		field.BackgroundTransparency = 0.25
		make("UIStroke", { Color = light, Thickness = 2 }, field)
		for _, offset in { -1, 1 } do
			castPiece(holder, Vector2.new(30, 3), Vector2.new(offset * diameter * 0.58, 0), light, 0)
		end
		turn = 18 * facing
	else
		local range = if phase == "impact" then 1 else 2
		for index = -range, range do
			local x = index * (if phase == "release" then 21 else 13)
			local y = math.abs(index) * 8
			local angle = (60 - index * 9) * facing
			local offset = Vector2.new(x, y)
			local length = if phase == "release" then 35 else 21
			castPiece(holder, Vector2.new(length, 6), offset, ink, angle)
			castPiece(holder, Vector2.new(length - 8, 2), offset, light, angle)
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

-- Focus marks around the caster as a signature technique begins.
function CombatVFX.qiGathering(at: UDim2, style: Style)
	local player = Players.LocalPlayer
	if
		not layer
		or not hasRoom()
		or not player
		or not IntroGate.isOpen(player)
		or not CombatVFX.isEffectEnabled("AbilityEffects")
	then
		return
	end
	local holder = blank(UDim2.fromOffset(96, 96), body(at), 3)
	holder.Name = "QiGathering"
	local duration = seconds(0.45)
	local still = reducedMotion()
	for _, sign in { -1, 1 } do
		local rail = blank(UDim2.fromOffset(3, 30), UDim2.new(0.5, sign * 30, 0.5, 0), 3)
		rail.BackgroundColor3 = style.arc
		rail.BackgroundTransparency = 0.2
		rail.Rotation = sign * 16
		rail.Parent = holder
		local goal: { [string]: any } = { BackgroundTransparency = 1 }
		if not still then
			goal.Position = UDim2.new(0.5, sign * 12, 0.5, 0)
		end
		tween(rail, duration, goal)
	end
	track(holder, duration + 0.05)
end

-- Called when an attack lands: one grouped impact per target (capped).
function CombatVFX.strike(info: StrikeInfo)
	local player = Players.LocalPlayer
	if not player or not IntroGate.isOpen(player) then
		return
	end
	local style = info.style
	if #info.hits > 0 then
		AudioConfig.cue(if info.crit or info.ultimate then "crit_hit" else "sword_hit")
		if info.crit then
			AudioConfig.cue("crit_impact")
		end
	end
	if info.signature or not CombatVFX.isEffectEnabled("AbilityEffects") then
		return
	end
	for index, hit in info.hits do
		local center = body(hit.at)
		if index <= CombatVFXConfig.MAX_ARCS_PER_ACTION and hasRoom() then
			impactCuts(style, center, info.facing, hit.crit or info.ultimate)
		end
	end
	if info.crit and not info.ultimate then
		techniqueTag(style, info.from)
	end
end

return CombatVFX
