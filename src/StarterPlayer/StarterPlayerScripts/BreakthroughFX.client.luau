--!strict

--[[
	Client-side cinematic for a realm breakthrough, about three seconds long: ink spreads from the centre
	of the screen, a diamond and the realm name appear over it, golden sparks rise and a gong
	sounds. Heavenly Tribulation adds lightning and thunder. A tap anywhere skips it, and the layer that
	catches that tap is destroyed when the moment ends, so it can never block input afterwards.

	Display only: the server validates and applies
	breakthroughs, and this script just reacts when a StateSync shows a higher realmIndex than the last.
	Nothing is ever sent back to the server.

	Optional sound hook: place Sounds named "BreakthroughRise" and "BreakthroughSettle" in a Folder
	SoundService.MurimSFX (volume authored there). Without a "BreakthroughRise" sound, the AudioManager
	"breakthrough" cue plays instead; other missing sounds are skipped silently. The "gong" and "thunder"
	cues are placeholders (id 0, silent) in AudioConfig until real sounds are chosen.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

local AudioConfig = require(ReplicatedStorage.AudioConfig)
script.Parent:WaitForChild("BreakthroughCinematicFX")
local BreakthroughCinematicFX = require(script.Parent.BreakthroughCinematicFX)
local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
local MurimVFX = require(ReplicatedStorage.Shared.MurimVFX)
local Realms = require(ReplicatedStorage.Shared.Realms)
local RemotesModule = require(ReplicatedStorage.Shared.Remotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local Colors = UITheme.Colors

-- Timeline, in seconds from the breakthrough. The whole moment is over at FADE_AT + FADE_SECONDS (3s).
local SPREAD_SECONDS = 0.6
local TITLE_AT = 0.3
local TITLE_IN = 0.35
local FADE_AT = 2.3
local FADE_SECONDS = 0.7
local SKIP_FADE_SECONDS = 0.15
local LIGHTNING_AT = { 0.5, 1.15 }

local HANZI_SIZE = 76
local ENGLISH_SIZE = 28
local STAGE_SIZE = UDim2.fromOffset(320, 320)
local CENTRE_Y = 0.42
local QI_MOTES = 14
local FALLBACK_VIEWPORT = Vector2.new(1280, 720)

local screenGui: ScreenGui? = nil
local currentMoment: GuiObject? = nil
local lastRealmIndex: number? = nil

local function tween(instance: Instance, duration: number, goals: { [string]: any }, direction: Enum.EasingDirection?)
	local t = TweenService:Create(
		instance,
		TweenInfo.new(duration, Enum.EasingStyle.Sine, direction or Enum.EasingDirection.Out),
		goals
	)
	t:Play()
end

local function playSoundHook(soundName: string): boolean
	local folder = SoundService:FindFirstChild("MurimSFX")
	local sound = if folder then folder:FindFirstChild(soundName) else nil
	if sound and sound:IsA("Sound") then
		SoundService:PlayLocalSound(sound)
		return true
	end
	return false
end

local function familyOf(realmId: string): string
	return (string.gsub(realmId, "_%d+$", ""))
end

local function isMajorBreakthrough(fromIndex: number, toIndex: number): boolean
	local fromRealm, toRealm = Realms[fromIndex], Realms[toIndex]
	if not fromRealm or not toRealm then
		return true
	end
	return familyOf(fromRealm.id) ~= familyOf(toRealm.id)
end

local function getScreenGui(): ScreenGui
	if screenGui and screenGui.Parent then
		return screenGui
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "BreakthroughFX"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.DisplayOrder = 20
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = playerGui
	screenGui = gui
	return gui
end

local function reducedMotion(): boolean
	if player:GetAttribute(CombatVFXConfig.REDUCE_MOTION_ATTRIBUTE) == true then
		return true
	end
	local ok, enabled = pcall(function(): boolean
		return GuiService.ReducedMotionEnabled
	end)
	return ok and enabled == true
end

local function makeFrame(parent: Instance, name: string, color: Color3, transparency: number, zIndex: number): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.BackgroundColor3 = color
	f.BackgroundTransparency = transparency
	f.BorderSizePixel = 0
	f.Active = false
	f.ZIndex = zIndex
	f.Parent = parent
	return f
end

local function round(target: Instance)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = target
end

-- UIGradient has no radial mode, so the spread is a round ink disc growing from the centre until it
-- covers the screen, shaded by a gradient, with a paler disc running ahead of it as the wet edge.
local function inkSpread(parent: Instance, diameter: number)
	for index, spec in { { 1.12, 0.62, 0 }, { 1, 0.24, 0.08 } } do
		local disc = makeFrame(parent, if index == 1 then "InkEdge" else "InkSpread", Colors.Ink, 1, 1 + index)
		disc.AnchorPoint = Vector2.new(0.5, 0.5)
		disc.Position = UDim2.fromScale(0.5, CENTRE_Y)
		disc.Size = UDim2.fromOffset(24, 24)
		round(disc)
		local gradient = Instance.new("UIGradient")
		gradient.Rotation = 90
		gradient.Color = ColorSequence.new(Colors.Ink, Colors.Lacquer)
		gradient.Parent = disc
		local size = diameter * spec[1]
		task.delay(spec[3], function()
			if disc.Parent then
				tween(disc, SPREAD_SECONDS, {
					Size = UDim2.fromOffset(size, size),
					BackgroundTransparency = spec[2],
				})
			end
		end)
	end
end

local function qiMotes(parent: Instance, viewport: Vector2, still: boolean)
	local rng = Random.new()
	for index = 1, QI_MOTES do
		local size = rng:NextInteger(4, 9)
		local mote = makeFrame(parent, "QiMote", MurimVFX.Colors.Gold, 1, 20)
		mote.AnchorPoint = Vector2.new(0.5, 0.5)
		mote.Size = UDim2.fromOffset(size, size)
		local x = (rng:NextNumber() - 0.5) * math.min(viewport.X * 0.6, 620)
		local y = rng:NextNumber(40, 150)
		local start = UDim2.new(0.5, x, CENTRE_Y, y)
		mote.Position = start
		round(mote)
		local rise = if still then 0 else rng:NextNumber(120, 240)
		local life = rng:NextNumber(1.1, 1.7)
		task.delay(TITLE_AT + index * 0.05, function()
			if not mote.Parent then
				return
			end
			tween(mote, 0.25, { BackgroundTransparency = 0.15 })
			TweenService:Create(
				mote,
				TweenInfo.new(life, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
				{ Position = start + UDim2.fromOffset(x * 0.12, -rise) }
			):Play()
			task.wait(life * 0.55)
			if mote.Parent then
				tween(mote, life * 0.45, { BackgroundTransparency = 1 }, Enum.EasingDirection.In)
			end
		end)
	end
end

-- One jagged bolt from the top edge down to `strike`, built from thin rotated Frames.
local function bolt(parent: Instance, strike: Vector2, rng: Random): Frame
	local holder = makeFrame(parent, "Bolt", Color3.new(1, 1, 1), 1, 30)
	holder.Size = UDim2.fromScale(1, 1)
	local segments = 7
	local from = Vector2.new(strike.X + rng:NextNumber(-90, 90), 0)
	for index = 1, segments do
		local alpha = index / segments
		local jitter = if index == segments then 0 else rng:NextNumber(-34, 34)
		local to = Vector2.new(strike.X + (from.X - strike.X) * 0.4 + jitter, strike.Y * alpha)
		local delta = to - from
		local segment = makeFrame(holder, "Segment", Color3.fromRGB(246, 244, 232), 0, 30)
		segment.AnchorPoint = Vector2.new(0.5, 0.5)
		segment.Position = UDim2.fromOffset((from.X + to.X) / 2, (from.Y + to.Y) / 2)
		segment.Size = UDim2.fromOffset(delta.Magnitude + 2, math.max(2, 5 - index * 0.4))
		segment.Rotation = math.deg(math.atan2(delta.Y, delta.X))
		from = to
	end
	return holder
end

local function lightning(parent: Instance, viewport: Vector2, still: boolean)
	local rng = Random.new()
	local flash = makeFrame(parent, "LightningFlash", Color3.new(1, 1, 1), 1, 29)
	flash.Size = UDim2.fromScale(1, 1)
	for _, at in LIGHTNING_AT do
		task.delay(at, function()
			if not flash.Parent then
				return
			end
			AudioConfig.cue("thunder")
			local strike = Vector2.new(viewport.X * rng:NextNumber(0.25, 0.75), viewport.Y * rng:NextNumber(0.3, 0.5))
			local strikeBolt = bolt(parent, strike, rng)
			-- Under reduced motion the bolt still shows but the screen never flashes white.
			if not still then
				flash.BackgroundTransparency = 0.35
				tween(flash, 0.28, { BackgroundTransparency = 1 }, Enum.EasingDirection.In)
			end
			task.wait(0.09)
			for _, segment in strikeBolt:GetChildren() do
				tween(segment, 0.22, { BackgroundTransparency = 1 }, Enum.EasingDirection.In)
			end
			task.wait(0.26)
			strikeBolt:Destroy()
		end)
	end
end

-- The realm name and diamond badge fade in as one group.
local function buildTitle(parent: Instance, realmName: string): CanvasGroup
	local title = Instance.new("CanvasGroup")
	title.Name = "RealmTitle"
	title.AnchorPoint = Vector2.new(0.5, 0.5)
	title.Size = UDim2.new(1, -32, 0, 160)
	title.BackgroundTransparency = 1
	title.BorderSizePixel = 0
	title.GroupTransparency = 1
	title.Active = false
	title.ZIndex = 40
	title.Parent = parent

	local hanzi = Instance.new("TextLabel")
	hanzi.Name = "Hanzi"
	hanzi.BackgroundTransparency = 1
	hanzi.Size = UDim2.new(1, 0, 0, 96)
	hanzi.Text = "◆"
	hanzi.FontFace = UITheme.Faces.Title
	hanzi.TextColor3 = Colors.Gold
	hanzi.TextSize = HANZI_SIZE
	hanzi.Parent = title

	local rule = makeFrame(title, "Rule", Colors.GoldMuted, 0.35, 40)
	rule.AnchorPoint = Vector2.new(0.5, 0)
	rule.Position = UDim2.new(0.5, 0, 0, 104)
	rule.Size = UDim2.fromOffset(180, 2)

	local english = Instance.new("TextLabel")
	english.Name = "RealmName"
	english.BackgroundTransparency = 1
	english.Position = UDim2.fromOffset(0, 114)
	english.Size = UDim2.new(1, 0, 0, 36)
	english.FontFace = UITheme.Faces.Serif
	english.Text = BreakthroughCinematicFX.displayRankName(realmName)
	english.TextColor3 = Colors.Gold
	english.TextSize = ENGLISH_SIZE
	english.TextTruncate = Enum.TextTruncate.AtEnd
	english.Parent = title

	return title
end

local function softenHudRealmLabel()
	local hud = playerGui:FindFirstChild("CultivationHUD")
	local mainFrame = if hud then hud:FindFirstChild("MainFrame") else nil
	local realmLabel = if mainFrame then mainFrame:FindFirstChild("RealmLabel") else nil
	if not realmLabel or not realmLabel:IsA("TextLabel") then
		return
	end
	local restColor = Colors.Gold
	realmLabel.TextColor3 = Colors.Parchment
	tween(realmLabel, 2.4, { TextColor3 = restColor })
end

local function playBreakthrough(fromIndex: number, toIndex: number, realmName: string)
	if currentMoment then
		currentMoment:Destroy()
	end

	local gui = getScreenGui()
	local major = isMajorBreakthrough(fromIndex, toIndex)
	local accent = if major then MurimVFX.Colors.Gold else MurimVFX.Colors.Jade
	local realm = Realms[toIndex]
	local tribulation = realm ~= nil and familyOf(realm.id) == "heavenly_tribulation"
	local still = reducedMotion()
	local viewport = gui.AbsoluteSize
	if viewport.X < 1 or viewport.Y < 1 then
		viewport = FALLBACK_VIEWPORT
	end

	-- The moment is one button covering the screen: a tap anywhere skips. Destroying it is the only
	-- way the moment ends, which also removes the one thing here that can take input.
	local moment = Instance.new("ImageButton")
	moment.Name = "Moment"
	moment.BackgroundTransparency = 1
	moment.ImageTransparency = 1
	moment.AutoButtonColor = false
	moment.Size = UDim2.fromScale(1, 1)
	moment.ClipsDescendants = true
	moment.Parent = gui
	currentMoment = moment

	local content = Instance.new("CanvasGroup")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.Size = UDim2.fromScale(1, 1)
	content.Active = false
	content.Parent = moment

	local stage = Instance.new("Frame")
	stage.Name = "Stage"
	stage.AnchorPoint = Vector2.new(0.5, 0.5)
	stage.Position = UDim2.fromScale(0.5, CENTRE_Y)
	stage.Size = STAGE_SIZE
	stage.BackgroundTransparency = 1
	stage.Active = false
	stage.ZIndex = 10
	stage.Parent = content

	local title = buildTitle(content, realmName)
	local titleRest = UDim2.fromScale(0.5, CENTRE_Y)
	title.Position = if still then titleRest else titleRest + UDim2.fromOffset(0, 14)

	local ended = false
	local function remove()
		moment:Destroy()
		if currentMoment == moment then
			currentMoment = nil
		end
	end
	local function finish(fade: number)
		if ended then
			return
		end
		ended = true
		tween(content, fade, { GroupTransparency = 1 }, Enum.EasingDirection.In)
		-- Timed, not tied to the tween finishing: the layer always goes away.
		task.delay(fade, remove)
	end
	moment.Activated:Connect(function()
		-- A tap while it is already fading out removes it at once.
		if ended then
			remove()
		else
			finish(SKIP_FADE_SECONDS)
		end
	end)
	task.delay(FADE_AT, finish, FADE_SECONDS)

	if not playSoundHook("BreakthroughRise") then
		AudioConfig.cue("breakthrough")
	end
	AudioConfig.cue("gong")
	inkSpread(content, viewport.Magnitude * 1.15)
	MurimVFX.PlayInkRipple(stage, accent, 1.6)
	-- Gold light with the ink. Still disc when motion is reduced; the tribulation bolts are unchanged.
	MurimVFX.PlayGoldenRays(stage, if still then 8 else 12, 1.35, still)
	qiMotes(content, viewport, still)
	if tribulation then
		lightning(content, viewport, still)
	end
	softenHudRealmLabel()

	task.delay(TITLE_AT, function()
		if ended or not moment.Parent then
			return
		end
		WebtoonPanel.comicImpact(content, accent, 39)
		if still then
			title.GroupTransparency = 0
		else
			tween(title, TITLE_IN, { GroupTransparency = 0, Position = titleRest })
			task.wait(TITLE_IN)
		end
		if not ended then
			playSoundHook("BreakthroughSettle")
		end
	end)
end

-- Server -> client data is still checked; anything malformed is ignored.
local function onStateSync(payload: unknown)
	if typeof(payload) ~= "table" then
		return
	end
	local data = payload :: any
	local realmIndex = data.realmIndex
	if typeof(realmIndex) ~= "number" or realmIndex ~= math.floor(realmIndex) or not Realms[realmIndex] then
		return
	end

	local previous = lastRealmIndex
	lastRealmIndex = realmIndex
	if previous == nil or realmIndex <= previous then
		return
	end

	local realmName = if typeof(data.realmName) == "string"
		then string.sub(data.realmName, 1, 48)
		else Realms[realmIndex].name
	-- BreakthroughCinematic: the Heavenly Tribulation cinematic takes over; the ink moment below is the fallback.
	if BreakthroughCinematicFX.play(previous, realmIndex) then
		return
	end
	playBreakthrough(previous, realmIndex, realmName)
end

RemotesModule.GetRemote(RemotesModule.StateSync).OnClientEvent:Connect(onStateSync)
