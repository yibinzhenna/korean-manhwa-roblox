--!strict

--[[
	Tower hub and world music, plus a small pooled SFX player. Client-only and display-only;
	nothing is sent to the server and mute choices last for the session (no saved data).

	Cues arrive through ReplicatedStorage.MurimAudioCue (see AudioConfig.cue), from any GuiButton click
	in PlayerGui, and when Player.ActivePanel opens a panel. Each cue has its own minimum interval and
	voice cap, plus a global per-second ceiling, so 3x battles stay soft. Ids that fail to preload are
	disabled quietly. A small SFX / BGM toggle sits beside the arena's Skip / Speed controls.

	Intro gate: the arena fights from the moment the player joins, under the prologue film and Elder
	Shen's opening scene. Until Shared/IntroGate opens, cues marked `arena` are dropped, their Arena
	SoundGroup sits at volume 0 and no music plays. UI and prologue cues are not gated.

	SoundGroups (in SoundService.MurimAudioRuntime): SFX > Arena, and Music > TowerAmbient.

	On the Tower route, a loaded track takes priority over the procedural synth bed.
]]

local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local AudioConfig = require(ReplicatedStorage.AudioConfig)
local IntroGate = require(ReplicatedStorage.Shared.IntroGate)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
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
local onLoaded: { [string]: () -> () } = {}

local function preload(id: string, onDone: (() -> ())?)
	if onDone and (status[id] == nil or status[id] == "pending") then
		onLoaded[id] = onDone
	end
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
		local callback = onLoaded[id]
		onLoaded[id] = nil
		if callback then
			task.defer(callback)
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
		if bgmTween == tween and state == Enum.PlaybackState.Completed and onDone then
			onDone()
		end
	end)
	tween:Play()
end

-- Tower synth bed -----------------------------------------------------------------------------------

local AMBIENT = AudioConfig.AMBIENT
local AMBIENT_VOICES = 6
local ambientGroup = soundGroup("TowerAmbient", musicGroup)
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
	sound.Name = `Synth{index}`
	sound.SoundGroup = ambientGroup
	sound.Parent = runtime
	table.insert(ambientVoices, sound)
end

local nextVoice = 1
local ambientActive = false
local ambientFadingOut = false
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

local function playNote(sample: string, semitones: number, volume: number)
	local sound = ambientVoices[nextVoice]
	nextVoice = nextVoice % #ambientVoices + 1
	sound:Stop()
	if sound.SoundId ~= sample then
		sound.SoundId = sample
	end
	local override = overrideSound(AudioConfig.AMBIENT_OVERRIDE)
	local base = if override and AudioConfig.normalizeId(override.SoundId) == sample
		then override.Volume
		else AMBIENT.noteVolume
	sound.Volume = AudioConfig.clampVolume(base * volume)
	sound.PlaybackSpeed = AMBIENT.rootPlaybackSpeed * 2 ^ (semitones / 12)
	sound.TimePosition = 0
	sound:Play()
end

local function ambientLoop(token: number)
	while ambientToken == token do
		local sample = ambientSample()
		if not sample then
			task.wait(1)
			continue
		end
		for _, step in AMBIENT.pattern do
			if ambientToken ~= token then
				return
			end
			for _, note in step.notes do
				playNote(sample, note, step.gain)
			end
			task.wait(AMBIENT.beatSeconds * step.beats)
		end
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

local function setAmbient(active: boolean, onStopped: () -> ())
	if active == ambientActive then
		return
	end
	ambientActive = active
	ambientFadingOut = not active
	ambientToken += 1
	if active then
		task.spawn(ambientLoop, ambientToken)
		fadeAmbient(AudioConfig.clampVolume(AMBIENT.volume), AMBIENT.fadeSeconds)
	else
		local token = ambientToken
		fadeAmbient(0, BGM_FADE_OUT, function()
			if not ambientActive and ambientToken == token then
				for _, sound in ambientVoices do
					sound:Stop()
				end
				ambientFadingOut = false
				onStopped()
			end
		end)
	end
end

local bgmFadingOut = false

local function refreshBgm()
	local route = PanelRouter.current()
	local introOpen = IntroGate.isOpen(player)
	local muted = player:GetAttribute(BGM_MUTED) == true
	local hub = AudioConfig.shouldPlayHubBgm(route, introOpen, muted)
	local id: string? = nil
	local volume = AudioConfig.BGM.volume

	local function available(candidate: string): boolean
		preload(candidate, refreshBgm)
		return status[candidate] == "ok"
	end

	if hub then
		for _, name in { AudioConfig.HUB_BGM_CUE, "bgm" } do
			local override = overrideSound(name)
			if override then
				local candidate = AudioConfig.normalizeId(override.SoundId)
				if candidate and available(candidate) then
					id = candidate
					volume = override.Volume
					break
				end
			end
		end
		local default = AudioConfig.normalizeId(AudioConfig.BGM.id)
		if not id and default and available(default) then
			id = default
		end
	elseif
		AudioConfig.shouldPlayWorldBgm(route, introOpen, muted)
		and type(player:GetAttribute(AudioConfig.ACTIVE_BATTLE_ID_ATTRIBUTE)) == "number"
	then
		local worldId = player:GetAttribute(AudioConfig.ACTIVE_WORLD_ID_ATTRIBUTE)
		if type(worldId) == "string" then
			id = AudioConfig.worldBgmId(worldId, overrideId, available)
			local override = if id then overrideSound(worldId) else nil
			if override and AudioConfig.normalizeId(override.SoundId) == id then
				volume = override.Volume
			end
		end
	end
	-- Fade out the current source before starting the next one. Re-read the route after the fade.
	if bgm.IsPlaying and bgm.SoundId ~= id then
		if not bgmFadingOut then
			bgmFadingOut = true
			fadeBgm(0, BGM_FADE_OUT, function()
				bgm:Pause()
				bgmFadingOut = false
				refreshBgm()
			end)
		end
		return
	end
	setAmbient(AMBIENT.enabled and #AMBIENT.pattern > 0 and hub and id == nil, refreshBgm)
	if not id or ambientFadingOut then
		return
	end
	bgmFadingOut = false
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
	fadeBgm(AudioConfig.clampVolume(volume), AudioConfig.BGM.fadeSeconds)
end

local function isBgmOverride(instance: Instance): boolean
	local parent = instance.Parent
	return instance:IsA("Sound")
		and (instance.Name == AudioConfig.HUB_BGM_CUE or instance.Name == "bgm" or instance.Name == AudioConfig.AMBIENT_OVERRIDE or AudioConfig.WORLD_BGM[instance.Name] ~= nil)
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

local lastPanel = PanelRouter.current()
player:GetAttributeChangedSignal(PanelRouter.ATTRIBUTE):Connect(function()
	local panel = PanelRouter.current()
	if panel ~= lastPanel and panel ~= PanelRouter.NONE then
		playCue(if panel == AudioConfig.HUB_ROUTE then AudioConfig.PANEL_OPEN_CUE else "scroll_open")
	end
	lastPanel = panel
	refreshBgm()
end)

player:GetAttributeChangedSignal(BGM_MUTED):Connect(refreshBgm)
player:GetAttributeChangedSignal(AudioConfig.ACTIVE_BATTLE_ID_ATTRIBUTE):Connect(refreshBgm)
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
	Light = Color3.fromHex("#ECF7FF"),
	Ink = Color3.fromHex("#152F4C"),
	Border = Color3.fromHex("#5689B5"),
	MutedMark = Color3.fromHex("#9AD9FC"),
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
	slash.BackgroundColor3 = Palette.MutedMark
	slash.ZIndex = z + 1
	slash.Parent = button

	local function render()
		local muted = player:GetAttribute(attribute) == true
		button.BackgroundColor3 = if muted then Palette.Ink else Palette.Light
		button.TextColor3 = if muted then Palette.Light else Palette.Ink
		button.TextTransparency = 0
		stroke.Color = Palette.Border
		slash.Visible = muted
	end
	render()
	player:GetAttributeChangedSignal(attribute):Connect(render)

	button.Activated:Connect(function()
		player:SetAttribute(attribute, player:GetAttribute(attribute) ~= true)
		playCue("ui_click")
	end)
	button.Parent = parent
	return button
end

local function buildTowerToggle()
	local gui = Instance.new("ScreenGui")
	gui.Name = "TowerAudioToggle"
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 7 -- Above the Tower shade (6), below cinematic UI.
	local button = toggleButton(gui, "BGM", BGM_MUTED, 1)
	local gap = Viewport.GAP_MIN
	local function fit()
		local phone = Viewport.isPhone()
		local height = if phone then Viewport.TOUCH_MIN else 30
		button.Size = UDim2.fromOffset(48, height)
		button.AnchorPoint = Vector2.new(1, if phone then 0 else 1)
		button.Position = if phone
			then UDim2.new(1, -(Viewport.TOUCH_MIN + 2 * gap), 0, (PhoneSheet.HEADER - height) / 2)
			else UDim2.new(1, -gap, 1, -gap)
	end
	local function refresh()
		gui.Enabled = AudioConfig.shouldPlayHubBgm(PanelRouter.current(), IntroGate.isOpen(player), false)
	end
	Viewport.onChanged(fit)
	player:GetAttributeChangedSignal(PanelRouter.ATTRIBUTE):Connect(refresh)
	player:GetAttributeChangedSignal(IntroGate.ATTRIBUTE):Connect(refresh)
	fit()
	refresh()
	gui.Parent = playerGui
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
		if Viewport.isPhone() then
			-- The fallback has no arena layoutChrome to counteract its UIScale.
			scale.Scale = 1
			root.Size = UDim2.fromScale(1, 1)
			return
		end
		local camera = Workspace.CurrentCamera
		local viewport = if camera then camera.ViewportSize else Vector2.new(1280, 720)
		local value = math.clamp(viewport.Y / REF_HEIGHT, 0.6, 2)
		if viewport.X / value < MIN_WIDTH then
			value = viewport.X / MIN_WIDTH
		end
		scale.Scale = value
		root.Size = UDim2.fromOffset(viewport.X / value, viewport.Y / value)
	end
	Viewport.onChanged(rescale)
	rescale()
	gui.Parent = playerGui
	return root
end

local function buildToggle()
	local arena = playerGui:WaitForChild("MurimArena", 15)
	local arenaRoot = if arena then arena:FindFirstChild("Root") else nil
	local parent: Instance = if arenaRoot and arenaRoot:IsA("Frame") then arenaRoot else fallbackRoot()
	local fallback = parent ~= arenaRoot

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
	local gap = Viewport.GAP_MIN
	layout.Padding = UDim.new(0, gap)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = holder
	toggleButton(holder, "SFX", SFX_MUTED, 46)
	toggleButton(holder, "BGM", BGM_MUTED, 46)
	-- Touch-sized on a phone; the arena's layoutChrome places the holder in the bottom bar.
	local function fit()
		local phone = Viewport.isPhone()
		local height = if phone then Viewport.TOUCH_MIN else 30
		if fallback then
			holder.AnchorPoint = Vector2.new(if phone then 1 else 0, 1)
			holder.Position = if phone
				then UDim2.new(1, -gap, 1, -(Viewport.PHONE_BAR + gap))
				else UDim2.new(0, 296, 1, -58)
			holder.Size = UDim2.fromOffset(48 * 2 + gap, height)
		end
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
-- The arena guide is the only remaining gate before open play.
player:SetAttribute(IntroGate.STORY_DONE_ATTRIBUTE, true)
IntroGate.watch(player)
applyIntroGate()
buildTowerToggle()
task.spawn(buildToggle)
