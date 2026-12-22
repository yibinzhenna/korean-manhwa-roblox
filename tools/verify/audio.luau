--[[
	Headless test of the audio rules (run with Lune from the repo root):

	  lune run tools/verify/audio.luau

	Loads Shared/IntroGate and AudioConfig straight from source with small stubs. Checks that the intro
	gate stays shut through the prologue and Elder Shen's welcome and opens afterwards, that every arena
	cue is gated while UI and prologue cues are not, that the hit sound has pitch-varied variants with a
	cooldown, and that every asset id in use is recorded in AudioConfig.Library with a name and creator.
	The live wiring (Arena SoundGroup volume during the real intro) is covered by smoke.luau.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end

local function loadModule(path: string, environment: { [string]: any }): any
	return luau.load(fs.readFile(path), { debugName = path, environment = environment })()
end

-- Intro gate ----------------------------------------------------------------------------------------

local ONBOARDING = { ATTRIBUTE = "OnboardingStep", DONE = 999 }
local IntroGate = loadModule("src/ReplicatedStorage/Shared/IntroGate.luau", {
	script = { Parent = { OnboardingConfig = ONBOARDING } },
	require = function(module: any)
		return module
	end,
})

check(not IntroGate.isFinished(nil, nil), "nothing known yet must be gated")
check(not IntroGate.isFinished(nil, ONBOARDING.DONE), "opening scene still running must be gated")
check(not IntroGate.isFinished(true, nil), "onboarding step not replicated yet must be gated")
check(not IntroGate.isFinished(true, 0), "Elder Shen's welcome scroll must be gated")
check(IntroGate.isFinished(true, 1), "welcome answered must open the gate")
check(IntroGate.isFinished(true, ONBOARDING.DONE), "finished or skipped onboarding must open the gate")

-- A Player stand-in with attributes and changed signals, to run IntroGate.watch for real.
local function fakePlayer()
	local attributes: { [string]: any } = {}
	local listeners: { [string]: { () -> () } } = {}
	local player = {}
	function player:GetAttribute(name: string)
		return attributes[name]
	end
	function player:SetAttribute(name: string, value: any)
		if attributes[name] ~= value then
			attributes[name] = value
			for _, listener in listeners[name] or {} do
				listener()
			end
		end
	end
	function player:GetAttributeChangedSignal(name: string)
		return {
			Connect = function(_, listener: () -> ())
				listeners[name] = listeners[name] or {}
				table.insert(listeners[name], listener)
			end,
		}
	end
	return player
end

do
	local player = fakePlayer()
	IntroGate.watch(player)
	check(not IntroGate.isOpen(player), "new player: gate must start shut")
	player:SetAttribute(ONBOARDING.ATTRIBUTE, 0)
	check(not IntroGate.isOpen(player), "new player: shut during the prologue and opening scene")
	player:SetAttribute(IntroGate.STORY_DONE_ATTRIBUTE, true)
	check(not IntroGate.isOpen(player), "new player: shut while the welcome scroll is up")
	player:SetAttribute(ONBOARDING.ATTRIBUTE, 1)
	check(IntroGate.isOpen(player), "new player: open once the welcome scroll is answered")

	local skipper = fakePlayer()
	IntroGate.watch(skipper)
	skipper:SetAttribute(IntroGate.STORY_DONE_ATTRIBUTE, true)
	skipper:SetAttribute(ONBOARDING.ATTRIBUTE, 0)
	skipper:SetAttribute(ONBOARDING.ATTRIBUTE, ONBOARDING.DONE)
	check(IntroGate.isOpen(skipper), "Skip Tutorial must open the gate")

	local returning = fakePlayer()
	returning:SetAttribute(ONBOARDING.ATTRIBUTE, ONBOARDING.DONE)
	returning:SetAttribute(IntroGate.STORY_DONE_ATTRIBUTE, true)
	IntroGate.watch(returning)
	check(IntroGate.isOpen(returning), "returning player: open as soon as both inputs are known")

	local broken = fakePlayer()
	broken:SetAttribute(ONBOARDING.ATTRIBUTE, 0)
	IntroGate.watch(broken)
	check(not IntroGate.isOpen(broken), "broken intro: shut until the fault is reported")
	broken:SetAttribute(IntroGate.ABORTED_ATTRIBUTE, true)
	check(IntroGate.isOpen(broken), "an intro that failed and was cleared must open the gate")
end

-- Audio config --------------------------------------------------------------------------------------

local AudioConfig = loadModule("src/ReplicatedStorage/AudioConfig.luau", {
	game = {
		GetService = function()
			return {}
		end,
	},
})

local ARENA = {
	"sword_hit", "crit_hit", "crit_impact", "boss_clear", "wave_clear", "gong", "thunder", "breakthrough", "webtoon_panel_open",
}
for _, name in ARENA do
	local cue = AudioConfig.Cues[name]
	check(cue ~= nil and cue.arena == true, `cue {name} must be marked arena so the intro gate silences it`)
end
for name, cue in AudioConfig.Cues do
	if string.find(name, "^prologue_") or name == "ui_click" or name == "summon_reveal" then
		check(not cue.arena, `cue {name} plays during the intro and must not be gated`)
	end
end

local hit, hitIds = AudioConfig.resolve("sword_hit")
check(#hitIds >= 2 and #hitIds <= 3, `sword_hit needs 2-3 variants, has {#hitIds}`)
check(hit.jitter and math.abs(hit.jitterSpread - 0.08) < 1e-6, "sword_hit pitch needs 8% variation")
check(hit.minInterval >= 0.1 and hit.maxVoices <= 2, "sword_hit needs a cooldown and a voice cap")
local crit = AudioConfig.Cues.crit_hit
check(crit.pitch < hit.pitch and crit.volume > hit.volume, "crit_hit must be lower and louder than sword_hit")
local wave, waveIds = AudioConfig.resolve("wave_clear")
local bossClear = AudioConfig.Cues.boss_clear
check(wave ~= bossClear and bossClear.minInterval == 2, "wave clears must not share the boss-clear cooldown")
check(wave.minInterval > 0 and wave.minInterval <= 1.6 / 3, "wave cue must allow the 3x idle wave cadence")
check(wave.maxVoices == 1 and #waveIds > 0, "wave cue needs a default sample and a one-voice cap")
local combatFX = fs.readFile("src/StarterPlayer/StarterPlayerScripts/CombatFeelFX.luau")
check(
	string.find(combatFX, 'if kind == "wave" then\n\t\tAudioConfig.cue("wave_clear")', 1, true) ~= nil,
	"idle victory stamps must dispatch the dedicated wave cue"
)

local FOLEY = {
	"ui_click",
	"scroll_open",
	"ui_confirm",
	"loot_collect",
	"seal_stamp",
	"prologue_ink_drop",
	"prologue_cup_shatter",
	"prologue_blade",
	"prologue_paper_tear",
	"prologue_heartbeat",
	"prologue_title_slam",
	"thunder",
}
local foleyIds: { [string]: boolean } = {}
for _, name in FOLEY do
	local settings = AudioConfig.Cues[name]
	local id = if settings then AudioConfig.normalizeId(settings.id) else nil
	check(id ~= nil and not foleyIds[id], `{name} needs its own default sample in the foley pack`)
	if id then
		foleyIds[id] = true
		check(settings.arena == (name == "thunder"), `{name} has the wrong intro gate behavior`)
		check(settings.minInterval > 0, `{name} needs a cooldown`)
		if name == "thunder" then
			check(
				settings.minInterval == 0.35 and settings.maxVoices == 2,
				"thunder needs two voices for rapid strikes"
			)
		elseif name ~= "ui_click" then
			check(settings.maxVoices == 1, `{name} must not overlap itself`)
		end
	end
end

local clickId = AudioConfig.Cues.ui_click.id
local scrollId = AudioConfig.Cues.scroll_open.id
local overrideId = "rbxasset://sounds/unsheath.wav"
local function scrollOverride(name: string): string?
	return if name == "scroll_open" then overrideId else nil
end
local _, overridden = AudioConfig.resolve("scroll_open", scrollOverride, function(id)
	return id == overrideId
end)
check(#overridden == 1 and overridden[1] == overrideId, "a loaded override should win")
local _, defaultIds = AudioConfig.resolve("scroll_open", scrollOverride, function(id)
	return id == scrollId
end)
check(#defaultIds == 1 and defaultIds[1] == scrollId, "an unavailable override should use the loaded default")
local loot, fallbackIds = AudioConfig.resolve("loot_collect", nil, function(id)
	return id == clickId
end)
check(
	#fallbackIds == 1 and fallbackIds[1] == clickId,
	"a failed loot sample and confirmation ping should fall back to click"
)
check(loot == AudioConfig.Cues.loot_collect, "fallback must keep the asking cue's mix and limits")
local thunder, silent = AudioConfig.resolve("thunder", nil, function()
	return false
end)
check(thunder.arena and #silent == 0, "unavailable thunder should stay silent and gated")
local _, loadedHits = AudioConfig.resolve("sword_hit", nil, function(id)
	return id == hitIds[2]
end)
check(#loadedHits == 1 and loadedHits[1] == hitIds[2], "a loaded variant should play when the primary is unavailable")

local bgm = AudioConfig.BGM
check(bgm.volume >= 0.3 and bgm.volume <= 0.4, "BGM volume must sit at 0.3-0.4")
check(bgm.fadeSeconds == 2, "BGM must crossfade in over 2s")
check(AudioConfig.HUB_ROUTE == "Tower", "the Tower route owns hub BGM")
check(AudioConfig.HUB_BGM_CUE == "tower_hub_bgm", "the Tower track override must use the shared cue name")
check(AudioConfig.PANEL_OPEN_CUE == "webtoon_panel_open", "the Tower entry cue must use the shared cue name")
for _, route in { "Tower", "Battle", "Storyline", "SummoningHall", "" } do
	for _, introOpen in { true, false } do
		for _, muted in { true, false } do
			check(
				AudioConfig.shouldPlayHubBgm(route, introOpen, muted) == (route == "Tower" and introOpen and not muted),
				`wrong hub BGM gate: route={route}, introOpen={introOpen}, muted={muted}`
			)
		end
	end
end
local _, panelFallback = AudioConfig.resolve("webtoon_panel_open", nil, function(id)
	return id == clickId
end)
check(#panelFallback == 1 and panelFallback[1] == clickId, "Tower entry falls back to the built-in click")
local _, missingPanel = AudioConfig.resolve("webtoon_panel_open", nil, function()
	return false
end)
check(#missingPanel == 0, "Tower entry stays silent when no sample loads")
check(AudioConfig.normalizeId(bgm.id) == nil, "default hub music must use the built-in synth instead of a stock track")
check(AudioConfig.AMBIENT.enabled and #AudioConfig.AMBIENT.samples > 0, "default hub needs a synth sample")
local beats = 0
for _, step in AudioConfig.AMBIENT.pattern do
	check(step.beats > 0 and #step.notes <= 2 and step.gain <= 1, "the synth step must have bounded timing and gain")
	beats += step.beats
end
check(beats == 8, "the synth loop must fill two four-beat bars")

-- Every numeric asset id in use is a recorded Library entry (name and creator from the Creator Store).
local known: { [string]: boolean } = {}
local libraryCount = 0
for key, asset in AudioConfig.Library do
	libraryCount += 1
	check(type(asset.id) == "number" and asset.id > 0 and asset.id % 1 == 0, `Library.{key}: bad id`)
	check(type(asset.name) == "string" and asset.name ~= "", `Library.{key}: missing asset name`)
	check(type(asset.creator) == "string" and asset.creator ~= "", `Library.{key}: missing creator`)
	known[`rbxassetid://{asset.id}`] = true
end
local function checkId(where: string, value: string)
	local id = AudioConfig.normalizeId(value)
	if id and string.find(id, "^rbxassetid://") then
		check(known[id], `{where} uses {id}, which is not recorded in AudioConfig.Library`)
	end
end
checkId("BGM", bgm.id)
for _, sample in AudioConfig.AMBIENT.samples do
	checkId("Tower synth", sample)
end
for name, cue in AudioConfig.Cues do
	checkId(name, cue.id)
	for _, variant in cue.variants do
		checkId(name, variant)
	end
end

do
	local source = fs.readFile("src/StarterPlayer/StarterPlayerScripts/AudioManager.client.luau")
	local first = assert(string.find(source, "local function fallbackRoot", 1, true))
	local last = assert(string.find(source, "local function buildToggle", first, true))
	local changed: () -> () = function() end
	local phone = true
	local camera = { ViewportSize = roblox.Vector2.new(844, 390) }
	local fallback = luau.load(string.sub(source, first, last - 1) .. "return fallbackRoot", {
		debugName = "Audio fallback scale",
		environment = {
			Enum = roblox.Enum,
			Instance = roblox.Instance,
			UDim2 = roblox.UDim2,
			Vector2 = roblox.Vector2,
			REF_HEIGHT = 720,
			MIN_WIDTH = 1280,
			playerGui = roblox.Instance.new("Folder"),
			Workspace = { CurrentCamera = camera },
			Viewport = {
				isPhone = function()
					return phone
				end,
				onChanged = function(callback: () -> ())
					changed = callback
				end,
			},
		},
	})()
	local root = fallback()
	local scale = root:FindFirstChildOfClass("UIScale")
	check(scale.Scale == 1, "phone fallback preserves a 44px logical touch target in rendered pixels")
	check(root.Size == roblox.UDim2.fromScale(1, 1), "phone fallback fits the device-safe canvas")
	check(root.Parent.ScreenInsets == roblox.Enum.ScreenInsets.DeviceSafeInsets, "fallback uses device safe insets")

	phone = false
	camera.ViewportSize = roblox.Vector2.new(1920, 1080)
	changed()
	check(scale.Scale == 1.5, "rotating out of phone mode restores desktop scaling")
	check(root.Size == roblox.UDim2.fromOffset(1280, 720), "desktop keeps the 1280x720 reference canvas")

	phone = true
	camera.ViewportSize = roblox.Vector2.new(844, 390)
	changed()
	check(scale.Scale == 1, "returning to phone mode restores unscaled touch targets")
end

print(`audio: {libraryCount} library assets, {#ARENA} arena cues, {checks} checks`)
if #failures > 0 then
	print(`audio: {#failures} failure(s)`)
	for _, message in failures do
		print("  " .. message)
	end
	process.exit(1)
end
print("audio: OK")
