--!strict

--[[
	Murim audio: calm background music and a small pooled SFX player. Client-only and display-only;
	nothing is sent to the server and mute choices last for the session (no saved data).

	Cues arrive through ReplicatedStorage.MurimAudioCue (see AudioConfig.cue), from any GuiButton click
	in PlayerGui, and when Player.ActivePanel opens a panel. Each cue has its own minimum interval and
	voice cap, plus a global per-second ceiling, so 3x battles stay soft. Ids that fail to preload are
	disabled quietly. A small SFX / BGM toggle sits beside the arena's Skip / Speed controls.

	Intro gate: the arena fights from the moment the player joins, under the prologue film and Elder
	Shen's opening scene. Until Shared/IntroGate opens, cues marked `arena` are dropped, their Arena
	SoundGroup sits at volume 0 and no music plays. UI and prologue cues are not gated.

	SoundGroups (in SoundService.MurimAudioRuntime): SFX > Arena, and Music > MurimAmbient.

	BGM: a configured / overridden track loops when it loads; otherwise a generative pentatonic
	guzheng-style phrase (AudioConfig.AMBIENT) plays through a soft EQ + reverb SoundGroup. Both fade
	in after the intro and with the BGM toggle, and an override in SoundService.MurimAudio takes over live.
]]

local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local AudioConfig = require(ReplicatedStorage.AudioConfig)
local IntroGate = require(ReplicatedStorage.Shared.IntroGate)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

local SFX_MUTED = AudioConfig.SFX_MUTED_ATTRIBUTE
local BGM_MUTED = AudioConfig.BGM_MUTED_ATTRIBUTE
local BGM_FADE_OUT = 0.6

local rng = Random.new()

local runtime = Instance.new("Folder")
runtime.Name = "MurimAudioRuntime"
runtime.Parent = SoundService

local function soundGroup(name: string, parent: Instance): SoundGroup
	local group = Instance.new("SoundGroup")
	group.Name = name
	group.Parent = parent
	return group
end

local sfxGroup = soundGroup("SFX", runtime)
local arenaGroup = soundGroup("Arena", sfxGroup)
local musicGroup = soundGroup("Music", runtime)
arenaGroup.Volume = 0

-- Asset availability --------------------------------------------------------------------------------

type Status = "pending" | "ok" | "failed"
local status: { [string]: Status } = {}

local function preload(id: string, onDone: (() -> ())?)
	if status[id] then
		return
	end
	status[id] = "pending"
	task.spawn(function()
		local probe = Instance.new("Sound")
		probe.SoundId = id
		local loaded = false
		local ok = pcall(function()
			ContentProvider:PreloadAsync({ probe }, function(_: string, fetch: Enum.AssetFetchStatus)
				if fetch == Enum.AssetFetchStatus.Success then
					loaded = true
				end
			end)
		end)
		probe:Destroy()
		status[id] = if ok and loaded then "ok" else "failed"
		if onDone then
			onDone()
		end
	end)
end

local function overrideSound(name: string): Sound?
	local folder = SoundService:FindFirstChild(AudioConfig.OVERRIDE_FOLDER)
	local sound = if folder then folder:FindFirstChild(name) else nil
	if sound and sound:IsA("Sound") then
		return sound
	end
	return nil
end

local function overrideId(name: string): string?
	local sound = overrideSound(name)
	return if sound then AudioConfig.normalizeId(sound.SoundId) else nil
end

local function isAvailable(id: string): boolean
	if status[id] == nil then
		preload(id)
	end
	return status[id] == "ok"
end

-- SFX pool ------------------------------------------------------------------------------------------

type Voice = { sound: Sound, cue: string, startedAt: number }

local voices: { Voice } = {}
for index = 1, AudioConfig.POOL_SIZE do
	local sound = Instance.new("Sound")
	sound.Name = `SFX{index}`
	sound.SoundGroup = sfxGroup
	sound.Parent = runtime
	table.insert(voices, { sound = sound, cue = "", startedAt = -math.huge })
end

local lastPlayed: { [string]: number } = {}
local recent: { number } = {}

local function playCue(name: string)
	if player:GetAttribute(SFX_MUTED) == true then
		return
	end
	local settings = AudioConfig.Cues[name]
	if not settings or (settings.arena and not IntroGate.isOpen(player)) then
		return
	end

	local now = os.clock()
	if now - (lastPlayed[name] or -math.huge) < settings.minInterval then
		return
	end
	while recent[1] and now - recent[1] > 1 do
		table.remove(recent, 1)
	end
	if #recent >= AudioConfig.MAX_SFX_PER_SECOND then
		return
	end
	local _, loaded = AudioConfig.resolve(name, overrideId, isAvailable)
	if #loaded == 0 then
		return
	end
	local id = loaded[rng:NextInteger(1, #loaded)]

	local sameCue = 0
	local free: Voice? = nil
	local oldest: Voice? = nil
	for _, voice in voices do
		if voice.sound.IsPlaying then
			if voice.cue == name then
				sameCue += 1
			end
			if not oldest or voice.startedAt < oldest.startedAt then
				oldest = voice
			end
		elseif not free then
			free = voice
		end
	end
	if sameCue >= settings.maxVoices then
		return
	end
	local voice = free or oldest
	if not voice then
		return
	end

	lastPlayed[name] = now
	table.insert(recent, now)
	local sound = voice.sound
	sound:Stop()
	sound.SoundGroup = if settings.arena then arenaGroup else sfxGroup
	if sound.SoundId ~= id then
		sound.SoundId = id
	end
	local override = overrideSound(name)
	sound.Volume = AudioConfig.clampVolume(
		if override and AudioConfig.normalizeId(override.SoundId) == id then override.Volume else settings.volume
	)
	local pitch = settings.pitch
	if settings.jitter then
		pitch *= rng:NextNumber(1 - settings.jitterSpread, 1 + settings.jitterSpread)
	end
	sound.PlaybackSpeed = pitch
	sound.TimePosition = 0
	voice.cue = name
	voice.startedAt = now
	sound:Play()
end

-- BGM -----------------------------------------------------------------------------------------------

local bgm = Instance.new("Sound")
bgm.Name = "BGM"
bgm.Looped = true
bgm.Volume = 0
bgm.SoundGroup = musicGroup
bgm.Parent = runtime

local bgmTween: Tween? = nil

local function fadeBgm(volume: number, seconds: number, onDone: (() -> ())?)
	local previous = bgmTween
	if previous then
		previous:Cancel()
	end
	local tween = TweenService:Create(bgm, TweenInfo.new(seconds, Enum.EasingStyle.Sine), { Volume = volume })
	bgmTween = tween
	tween.Completed:Once(function(state: Enum.PlaybackState)
		if state == Enum.PlaybackState.Completed and onDone then
			onDone()
		end
	end)
	tween:Play()
end

local function bgmId(): string?
	return overrideId("bgm") or AudioConfig.normalizeId(AudioConfig.BGM.id)
end

local function bgmVolume(): number
	local override = overrideSound("bgm")
	return AudioConfig.clampVolume(if override then override.Volume else AudioConfig.BGM.volume)
end

-- Ambient pentatonic fallback -----------------------------------------------------------------------

local AMBIENT = AudioConfig.AMBIENT
local AMBIENT_VOICES = 6
local GRACE_LEAD = 0.14

local ambientGroup = soundGroup("MurimAmbient", musicGroup)
ambientGroup.Volume = 0

local ambientEq = Instance.new("EqualizerSoundEffect")
ambientEq.LowGain = AMBIENT.eqLowGain
ambientEq.MidGain = AMBIENT.eqMidGain
ambientEq.HighGain = AMBIENT.eqHighGain
ambientEq.Priority = 2
ambientEq.Parent = ambientGroup

local ambientReverb = Instance.new("ReverbSoundEffect")
ambientReverb.DecayTime = AMBIENT.reverbDecay
ambientReverb.Density = 0.85
ambientReverb.Diffusion = 0.9
ambientReverb.WetLevel = AMBIENT.reverbWet
ambientReverb.DryLevel = AMBIENT.reverbDry
ambientReverb.Priority = 1
ambientReverb.Parent = ambientGroup

local ambientVoices: { Sound } = {}
for index = 1, AMBIENT_VOICES do
	local sound = Instance.new("Sound")
	sound.Name = `Pluck{index}`
	sound.SoundGroup = ambientGroup
	sound.Parent = runtime
	table.insert(ambientVoices, sound)
end

local nextVoice = 1
local ambientActive = false
local ambientToken = 0
local ambientTween: Tween? = nil

local function ambientSample(): string?
	local candidates: { string } = {}
	local override = overrideId(AudioConfig.AMBIENT_OVERRIDE)
	if override then
		table.insert(candidates, override)
	end
	for _, value in AMBIENT.samples do
		local id = AudioConfig.normalizeId(value)
		if id then
			table.insert(candidates, id)
		end
	end
	for _, id in candidates do
		local state = status[id]
		if state == nil then
			preload(id)
			return nil
		elseif state == "pending" then
			return nil
		elseif state == "ok" then
			return id
		end
	end
	return nil
end

local function pluck(sample: string, semitones: number, volume: number)
	local sound = ambientVoices[nextVoice]
	nextVoice = nextVoice % #ambientVoices + 1
	sound:Stop()
	if sound.SoundId ~= sample then
		sound.SoundId = sample
	end
	local override = overrideSound(AudioConfig.AMBIENT_OVERRIDE)
	local base = if override then override.Volume else AMBIENT.noteVolume
	sound.Volume = AudioConfig.clampVolume(base * volume)
	sound.PlaybackSpeed = AMBIENT.rootPlaybackSpeed * 2 ^ (semitones / 12)
	sound.TimePosition = 0
	sound:Play()
end

-- Gentle stepwise walk; phrases settle on the root, fifth or upper root.
local STEPS = { -2, -1, -1, 1, 1, 2 }

local function cadence(index: number): number
	local best = 1
	for _, target in { 1, 4, 6 } do
		if target <= #AMBIENT.scale and math.abs(target - index) < math.abs(best - index) then
			best = target
		end
	end
	return best
end

local function ambientLoop(token: number)
	local scale = AMBIENT.scale
	local index = 1
	task.wait(AMBIENT.startDelay)
	while ambientToken == token do
		local sample = ambientSample()
		if not sample then
			task.wait(1)
			continue
		end
		if rng:NextNumber() < AMBIENT.droneChance then
			pluck(sample, scale[1] - 12, 0.6)
			task.wait(rng:NextNumber(AMBIENT.noteGapMin, AMBIENT.noteGapMax))
		end
		local length = rng:NextInteger(AMBIENT.phraseMinNotes, AMBIENT.phraseMaxNotes)
		for step = 1, length do
			if ambientToken ~= token then
				return
			end
			local last = step == length
			index = if last then cadence(index) else math.clamp(index + STEPS[rng:NextInteger(1, #STEPS)], 1, #scale)
			if not last and index > 1 and rng:NextNumber() < AMBIENT.graceChance then
				pluck(sample, scale[index - 1], 0.35)
				task.wait(GRACE_LEAD)
			end
			pluck(sample, scale[index], rng:NextNumber(0.7, 1))
			if index > 2 and rng:NextNumber() < AMBIENT.harmonyChance then
				pluck(sample, scale[index - 2], 0.4)
			end
			local gap = rng:NextNumber(AMBIENT.noteGapMin, AMBIENT.noteGapMax)
			task.wait(if last then gap * 1.6 else gap)
		end
		task.wait(rng:NextNumber(AMBIENT.restMin, AMBIENT.restMax))
	end
end

local function fadeAmbient(volume: number, seconds: number, onDone: (() -> ())?)
	local previous = ambientTween
	if previous then
		previous:Cancel()
	end
	local tween = TweenService:Create(ambientGroup, TweenInfo.new(seconds, Enum.EasingStyle.Sine), { Volume = volume })
	ambientTween = tween
	tween.Completed:Once(function(state: Enum.PlaybackState)
		if state == Enum.PlaybackState.Completed and onDone then
			onDone()
		end
	end)
	tween:Play()
end

local function setAmbient(active: boolean)
	if active == ambientActive then
		return
	end
	ambientActive = active
	if active then
		ambientToken += 1
		task.spawn(ambientLoop, ambientToken)
		fadeAmbient(AudioConfig.clampVolume(AMBIENT.volume), AMBIENT.fadeSeconds)
	else
		local token = ambientToken
		fadeAmbient(0, BGM_FADE_OUT, function()
			if not ambientActive and ambientToken == token then
				ambientToken += 1
				for _, sound in ambientVoices do
					sound:Stop()
				end
			end
		end)
	end
end

local function refreshBgm()
	local id = bgmId()
	if id and status[id] == nil then
		preload(id, refreshBgm)
	end
	-- No music under the prologue film or Elder Shen's opening scene; it fades in when the gate opens.
	local muted = player:GetAttribute(BGM_MUTED) == true or not IntroGate.isOpen(player)
	local trackState = if id then status[id] else nil
	-- The fallback covers "no track" and "track failed"; a track still preloading gets a moment first.
	setAmbient(AMBIENT.enabled and not muted and (trackState == nil or trackState == "failed"))
	if muted or not id or trackState ~= "ok" then
		if bgm.IsPlaying then
			fadeBgm(0, BGM_FADE_OUT, function()
				bgm:Pause()
			end)
		end
		return
	end
	if bgm.SoundId ~= id then
		bgm:Stop()
		bgm.SoundId = id
		bgm.Volume = 0
	end
	if not bgm.IsPlaying then
		if bgm.TimePosition > 0 then
			bgm:Resume()
		else
			bgm:Play()
		end
	end
	fadeBgm(bgmVolume(), AudioConfig.BGM.fadeSeconds)
end

-- Uploaded overrides (SoundService.MurimAudio.bgm / bgm_pluck) take over without a rejoin.
local function isBgmOverride(instance: Instance): boolean
	local parent = instance.Parent
	return instance:IsA("Sound")
		and (instance.Name == "bgm" or instance.Name == AudioConfig.AMBIENT_OVERRIDE)
		and parent ~= nil
		and parent.Name == AudioConfig.OVERRIDE_FOLDER
		and parent.Parent == SoundService
end

local watchedOverrides: { [Instance]: boolean } = setmetatable({}, { __mode = "k" }) :: any

local function watchOverride(instance: Instance)
	if not isBgmOverride(instance) then
		return
	end
	if not watchedOverrides[instance] then
		watchedOverrides[instance] = true
		local sound = instance :: Sound
		sound:GetPropertyChangedSignal("SoundId"):Connect(function()
			task.defer(refreshBgm)
		end)
	end
	task.defer(refreshBgm)
end

for _, descendant in SoundService:GetDescendants() do
	watchOverride(descendant)
end
SoundService.DescendantAdded:Connect(watchOverride)
SoundService.DescendantRemoving:Connect(function(instance: Instance)
	if isBgmOverride(instance) then
		task.defer(refreshBgm)
	end
end)

-- Cue sources ---------------------------------------------------------------------------------------

local cueEvent = AudioConfig.getCueEvent()
if cueEvent then
	cueEvent.Event:Connect(function(name: unknown)
		if type(name) == "string" then
			playCue(name)
		end
	end)
end

local hooked: { [Instance]: boolean } = setmetatable({}, { __mode = "k" }) :: any

local function hookButton(instance: Instance)
	if hooked[instance] or not instance:IsA("GuiButton") then
		return
	end
	hooked[instance] = true
	local button = instance :: GuiButton
	button.Activated:Connect(function()
		local custom = button:GetAttribute(AudioConfig.BUTTON_CUE_ATTRIBUTE)
		if custom == "none" then
			return
		end
		playCue(if type(custom) == "string" and AudioConfig.Cues[custom] then custom else "ui_click")
	end)
end

for _, descendant in playerGui:GetDescendants() do
	hookButton(descendant)
end
playerGui.DescendantAdded:Connect(hookButton)

local lastPanel = player:GetAttribute("ActivePanel")
player:GetAttributeChangedSignal("ActivePanel"):Connect(function()
	local panel = player:GetAttribute("ActivePanel")
	if panel ~= lastPanel and type(panel) == "string" and panel ~= "" and panel ~= "Battle" then
		playCue("scroll_open")
	end
	lastPanel = panel
end)

player:GetAttributeChangedSignal(BGM_MUTED):Connect(refreshBgm)
player:GetAttributeChangedSignal(SFX_MUTED):Connect(function()
	if player:GetAttribute(SFX_MUTED) == true then
		for _, voice in voices do
			voice.sound:Stop()
		end
	end
end)

-- Intro gate ----------------------------------------------------------------------------------------

local function applyIntroGate()
	local open = IntroGate.isOpen(player)
	arenaGroup.Volume = if open then 1 else 0
	if not open then
		for _, voice in voices do
			if voice.sound.SoundGroup == arenaGroup then
				voice.sound:Stop()
			end
		end
	end
	refreshBgm()
end
player:GetAttributeChangedSignal(IntroGate.ATTRIBUTE):Connect(applyIntroGate)

-- SFX / BGM toggle ----------------------------------------------------------------------------------

local Palette = {
	Parchment = Color3.fromHex("#F7E7C4"),
	Espresso = Color3.fromHex("#3A1E14"),
	Trim = Color3.fromHex("#C99E52"),
	Crimson = Color3.fromHex("#B93728"),
}
local BOLD_FONT = Enum.Font.GothamBold
local REF_HEIGHT = 720
local MIN_WIDTH = 1280

local function toggleButton(parent: Instance, text: string, attribute: string, z: number)
	local button = Instance.new("TextButton")
	button.Name = `{text}Toggle`
	button.Size = UDim2.fromOffset(48, 30)
	button.AutoButtonColor = true
	button.Text = text
	button.TextSize = 15
	button.Font = BOLD_FONT
	button.ZIndex = z
	button:SetAttribute(AudioConfig.BUTTON_CUE_ATTRIBUTE, "none")
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = button
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 2
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = button
	local slash = Instance.new("Frame")
	slash.Name = "MutedSlash"
	slash.AnchorPoint = Vector2.new(0.5, 0.5)
	slash.Position = UDim2.fromScale(0.5, 0.5)
	slash.Size = UDim2.fromOffset(34, 2)
	slash.Rotation = -24
	slash.BorderSizePixel = 0
	slash.BackgroundColor3 = Palette.Crimson
	slash.ZIndex = z + 1
	slash.Parent = button

	local function render()
		local muted = player:GetAttribute(attribute) == true
		button.BackgroundColor3 = if muted then Palette.Espresso else Palette.Parchment
		button.TextColor3 = if muted then Palette.Parchment else Palette.Espresso
		button.TextTransparency = if muted then 0.4 else 0
		stroke.Color = if muted then Palette.Trim else Palette.Espresso
		slash.Visible = muted
	end
	render()
	player:GetAttributeChangedSignal(attribute):Connect(render)

	button.Activated:Connect(function()
		player:SetAttribute(attribute, player:GetAttribute(attribute) ~= true)
		playCue("ui_click")
	end)
	button.Parent = parent
end

local function fallbackRoot(): Frame
	local gui = Instance.new("ScreenGui")
	gui.Name = "MurimAudioToggle"
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 1
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	local root = Instance.new("Frame")
	root.BackgroundTransparency = 1
	root.Parent = gui
	local scale = Instance.new("UIScale")
	scale.Parent = root
	local function rescale()
		local camera = Workspace.CurrentCamera
		local viewport = if camera then camera.ViewportSize else Vector2.new(1280, 720)
		local value = math.clamp(viewport.Y / REF_HEIGHT, 0.6, 2)
		if viewport.X / value < MIN_WIDTH then
			value = viewport.X / MIN_WIDTH
		end
		scale.Scale = value
		root.Size = UDim2.fromOffset(viewport.X / value, viewport.Y / value)
	end
	rescale()
	local camera = Workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
	end
	gui.Parent = playerGui
	return root
end

local function buildToggle()
	local arena = playerGui:WaitForChild("MurimArena", 15)
	local arenaRoot = if arena then arena:FindFirstChild("Root") else nil
	local parent: Instance = if arenaRoot and arenaRoot:IsA("Frame") then arenaRoot else fallbackRoot()

	-- Same row as the arena's Skip / Speed controls (x 124..284), left of the bottom nav (x 463 at 1280 wide).
	local holder = Instance.new("Frame")
	holder.Name = "AudioToggle"
	holder.AnchorPoint = Vector2.new(0, 1)
	holder.Position = UDim2.new(0, 296, 1, -58)
	holder.Size = UDim2.fromOffset(104, 30)
	holder.BackgroundTransparency = 1
	holder.ZIndex = 45
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.Padding = UDim.new(0, 8)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = holder
	toggleButton(holder, "SFX", SFX_MUTED, 46)
	toggleButton(holder, "BGM", BGM_MUTED, 46)
	-- Touch-sized on a phone; the arena's layoutChrome places the holder in the bottom bar.
	local function fit()
		local height = if Viewport.isPhone() then Viewport.TOUCH_MIN else 30
		for _, child in holder:GetChildren() do
			if child:IsA("GuiButton") then
				child.Size = UDim2.fromOffset(48, height)
			end
		end
	end
	Viewport.onChanged(fit)
	fit()
	holder.Parent = parent
end

-- Startup -------------------------------------------------------------------------------------------

for name in AudioConfig.Cues do
	local override = overrideId(name)
	if override then
		preload(override)
	end
	local _, ids = AudioConfig.resolve(name)
	for _, id in ids do
		preload(id)
	end
end
IntroGate.watch(player)
applyIntroGate()
task.spawn(buildToggle)
