--[[
	Headless test of the audio rules (run with Lune from the repo root):

	  lune run tools/verify/audio.luau

	Loads Shared/IntroGate and AudioConfig straight from source with small stubs. Checks that the intro
	gate stays shut through the prologue and Elder Shen's welcome and opens afterwards, that every arena
	cue is gated while UI and prologue cues are not, that the hit sound has pitch-varied variants with a
	cooldown, and that every asset id in use is recorded in AudioConfig.Library with a name and creator.
	Exercises the campaign and awakening cue dispatches and the route-scoped world music selection.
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

local function readSource(path: string): string
	local source = string.gsub(fs.readFile(path), "\r\n", "\n")
	return source
end

local function loadModule(path: string, environment: { [string]: any }): any
	return luau.load(readSource(path), { debugName = path, environment = environment })()
end

local function sourceBetween(source: string, startText: string, endText: string): string
	local first = assert(string.find(source, startText, 1, true), startText)
	local last = assert(string.find(source, endText, first + #startText, true), endText)
	return string.sub(source, first, last - 1)
end

local CLIENT = "src/StarterPlayer/StarterPlayerScripts/"
local audioManager = readSource(CLIENT .. "AudioManager.client.luau")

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
check(IntroGate.isFinished(true, 0), "the first arrow must leave the arena open")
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
	check(IntroGate.isOpen(player), "new player: audio opens on the first guide step")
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
	"sword_hit",
	"crit_hit",
	"crit_impact",
	"boss_clear",
	"wave_clear",
	"gong",
	"thunder",
	"breakthrough",
	"webtoon_panel_open",
	"campaign_panel_flip",
	"campaign_comic_impact",
	"hero_awakening",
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
local combatFX = readSource(CLIENT .. "CombatFeelFX.luau")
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
for name, fallback in
	{
		campaign_panel_flip = "webtoon_panel_open",
		campaign_comic_impact = "crit_impact",
		hero_awakening = "summon_reveal",
	}
do
	local settings, ids = AudioConfig.resolve(name)
	local existing = AudioConfig.Cues[fallback]
	check(settings.id == "" and #settings.variants == 0, `{name} needs an empty primary slot`)
	check(settings.maxVoices == 1 and settings.minInterval > 0, `{name} needs a cooldown and one voice`)
	check(settings.fallback == fallback and #ids == 1 and ids[1] == existing.id, `{name} needs the existing fallback`)
	local function namedOverride(candidate: string): string?
		return if candidate == name then clickId else nil
	end
	local _, loaded = AudioConfig.resolve(name, namedOverride, function()
		return true
	end)
	check(#loaded == 1 and loaded[1] == clickId, `{name} needs its own loaded override`)
	local _, failed = AudioConfig.resolve(name, namedOverride, function(id)
		return id == existing.id
	end)
	check(#failed == 1 and failed[1] == existing.id, `{name} must fall back when its override fails`)
end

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
			check(
				AudioConfig.shouldPlayWorldBgm(route, introOpen, muted)
					== (route == "Battle" and introOpen and not muted),
				`wrong world BGM gate: route={route}, introOpen={introOpen}, muted={muted}`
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

local worlds = {
	"world_boxer",
	"world_lookism",
	"world_unordinary",
	"world_eleceed",
	"world_tbate",
	"world_orv",
	"world_sololeveling",
}
local worldCount = 0
for _ in AudioConfig.WORLD_BGM do
	worldCount += 1
end
check(worldCount == #worlds, "world BGM must have exactly the canonical world keys")
for _, world in worlds do
	check(AudioConfig.WORLD_BGM[world] and AudioConfig.WORLD_BGM[world].id == "", `{world} needs an empty primary id`)
end

do
	local function override(name: string): string?
		return if name == "world_boxer" then " " .. clickId else nil
	end
	local function available(_: string): boolean
		return true
	end
	check(AudioConfig.worldBgmId(nil, override, available) == nil, "legacy fights must leave Battle music silent")
	check(AudioConfig.worldBgmId("unknown", override, available) == nil, "unknown worlds must stay silent")
	check(AudioConfig.worldBgmId("world_lookism", override, available) == nil, "empty worlds must stay silent")
	local boxer = AudioConfig.WORLD_BGM.world_boxer
	local primary = AudioConfig.Cues.summon_reveal.id
	boxer.id = primary
	check(AudioConfig.worldBgmId("world_boxer", override, available) == clickId, "the loaded world override wins")
	check(AudioConfig.worldBgmId("world_boxer", override, function(id)
		return id == primary
	end) == primary, "the loaded world primary wins when its override fails")
	check(AudioConfig.worldBgmId("world_boxer", override, function()
		return false
	end) == nil, "failed world assets must stay silent")
	boxer.id = ""
end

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
check(libraryCount == 13, "the verified audio library must keep its existing size")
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
	local scenes = {}
	local buttons = {}
	local cues = {}
	local elapsed = 0
	local step: () -> ()
	local function newInstance()
		local instance = fakePlayer()
		function instance:Destroy()
			self.Parent = nil
		end
		return instance
	end
	local function press(name: string, expectedCue: string?)
		local button = buttons[name]
		check(
			button:GetAttribute(AudioConfig.BUTTON_CUE_ATTRIBUTE) == expectedCue,
			`{name} ({button.Text}) has the wrong automatic click setting`
		)
		button.activate()
	end
	luau.load(
		sourceBetween(
			readSource(CLIENT .. "TowerCampaignScenes.luau"),
			"function TowerCampaignScenes.play",
			"return TowerCampaignScenes"
		),
		{
			debugName = "Campaign scene audio",
			environment = {
				TowerCampaignScenes = scenes,
				SCENE_TIMEOUT = 24,
				AudioConfig = {
					BUTTON_CUE_ATTRIBUTE = AudioConfig.BUTTON_CUE_ATTRIBUTE,
					cue = function(name)
						table.insert(cues, name)
					end,
				},
				audioLoaded = true,
				UserInputService = {
					InputBegan = {
						Connect = function()
							return { Disconnect = function() end }
						end,
					},
				},
				Instance = { new = newInstance },
				Color3 = roblox.Color3,
				Enum = roblox.Enum,
				UDim = roblox.UDim,
				UDim2 = roblox.UDim2,
				Vector2 = roblox.Vector2,
				renderPanel = newInstance,
				WebtoonPanel = { reveal = function() end },
				makeButton = function(_, name, text)
					local button = newInstance()
					button.Text = text
					button.Activated = {
						Connect = function(_, callback)
							button.activate = callback
						end,
					}
					buttons[name] = button
					return button
				end,
				os = {
					clock = function()
						return elapsed
					end,
				},
				task = {
					wait = function()
						elapsed += 1
						step()
					end,
				},
				warn = error,
			},
		}
	)()
	local panels = { { kind = "caption" }, { kind = "entrance" } }
	step = function()
		press("Advance", if elapsed == 1 then "none" else nil)
	end
	scenes.play({}, panels, roblox.Color3.new(), "Finish")
	check(elapsed == 2, "Advance dismisses the last campaign card")
	check(table.concat(cues, ",") == "campaign_panel_flip,campaign_comic_impact", "only rendered cards dispatch cues")

	table.clear(cues)
	step = function()
		press("Skip", nil)
	end
	scenes.play({}, panels, roblox.Color3.new(), "Finish")
	check(#cues == 1 and cues[1] == "campaign_panel_flip", "Skip dismisses the scene without another card cue")

	table.clear(cues)
	step = function()
		press("Advance", nil)
	end
	scenes.play({}, { panels[1] }, roblox.Color3.new(), "Finish")
	check(#cues == 1 and cues[1] == "campaign_panel_flip", "a single-card scene keeps its finish click")
end

do
	local heroes = readSource(CLIENT .. "HeroesLineupUI.client.luau")
	local sync = sourceBetween(heroes, "syncRemote.OnClientEvent:Connect", "\n\t\tif selectedHeroId")
	local _, awakeningDispatches = string.gsub(heroes, 'AudioConfig%.cue%("hero_awakening"%)', "")
	check(awakeningDispatches == 1, "awakening audio must be confined to the snapshot handler")
	local awakenings = 0
	local event = {
		Connect = function(_, callback)
			return callback
		end,
	}
	local apply = luau.load("local snapshot\nreturn " .. sync .. "\nend)", {
		debugName = "Heroes snapshot audio",
		environment = {
			syncRemote = { OnClientEvent = event },
			AudioConfig = {
				cue = function(name)
					check(name == "hero_awakening", "snapshot handler must dispatch the awakening cue")
					awakenings += 1
				end,
			},
		},
	})()
	apply({ awakened = { first = true } })
	check(awakenings == 0, "the first confirmed snapshot is silent")
	apply({ awakened = { first = true, second = true, third = true } })
	check(awakenings == 1, "multiple newly confirmed awakenings produce one cue per sync")
	apply({ awakened = { first = true, second = true, third = true } })
	check(awakenings == 1, "retrying the same snapshot is silent")
	apply({})
	apply({ awakened = { fourth = true } })
	check(awakenings == 2, "an absent previous awakened map is treated as empty")
end

do
	local scenery = loadModule(CLIENT .. "ArenaScenery.luau", {
		game = {
			GetService = function()
				return {}
			end,
		},
		script = { Parent = { WaitForChild = function() end } },
		require = function()
			return { Palette = { Cyan = roblox.Color3.new() } }
		end,
		Color3 = roblox.Color3,
		ColorSequence = roblox.ColorSequence,
	})
	local player = fakePlayer()
	local arena = readSource(CLIENT .. "MurimArenaUI.client.luau")
	local start = sourceBetween(arena, "local worldId = ArenaScenery.worldIdForBattle", "\n\tlocal farmWorld")
	local resume = sourceBetween(arena, "local previous = current", "\n\tlocal reuse")
	local finish = sourceBetween(arena, "local function onEnd(", "\n\tarenaHud.setRound(active, active.round, nil)")
	local startBattle, endBattle = luau.load(
		"local current\nlocal function onStart(payload)\n"
			.. resume
			.. "\n"
			.. start
			.. "\nend\n"
			.. finish
			.. "\nend\nreturn onStart, onEnd",
		{
			debugName = "Arena battle audio publication",
			environment = {
				ArenaScenery = scenery,
				AudioConfig = AudioConfig,
				player = player,
				scenery = { setWorld = function() end },
			},
		}
	)()

	local routeAttr = "ActivePanel"
	local bgmMuteAttr = AudioConfig.BGM_MUTED_ATTRIBUTE
	local sfxMuteAttr = AudioConfig.SFX_MUTED_ATTRIBUTE
	player:SetAttribute(routeAttr, "Battle")
	local hubId = AudioConfig.Cues.seal_stamp.id
	local boxerId = AudioConfig.Cues.ui_click.id
	local lookismId = AudioConfig.Cues.summon_reveal.id
	local overrides = {
		[AudioConfig.HUB_BGM_CUE] = { SoundId = hubId, Volume = 0.3 },
		world_boxer = { SoundId = boxerId, Volume = 0.3 },
		world_lookism = { SoundId = lookismId, Volume = 0.3 },
	}
	local status = { [hubId] = "ok", [lookismId] = "ok" }
	local preloadCallbacks = {}
	local fadeTrack, fadeSynth
	local starts = 0
	local bgm = { IsPlaying = false, TimePosition = 0, SoundId = "" }
	function bgm:Play()
		starts += 1
		self.IsPlaying = true
	end
	function bgm:Pause()
		self.IsPlaying = false
	end
	function bgm:Stop()
		self:Pause()
		self.TimePosition = 0
	end
	bgm.Resume = bgm.Play
	local synth = false
	local sfxStops = 0
	local arenaGroup = { Volume = 0 }
	luau.load(
		"local ambientActive, ambientFadingOut, ambientToken = false, false, 0\nlocal ambientVoices = {}\n"
			.. sourceBetween(audioManager, "local function setAmbient", "local function isBgmOverride")
			.. sourceBetween(audioManager, "local lastPanel = PanelRouter.current()", "-- SFX / BGM toggle"),
		{
			debugName = "AudioManager world BGM selection",
			environment = {
				AudioConfig = AudioConfig,
				PanelRouter = {
					ATTRIBUTE = routeAttr,
					current = function()
						return player:GetAttribute(routeAttr)
					end,
				},
				IntroGate = IntroGate,
				player = player,
				bgm = bgm,
				BGM_MUTED = bgmMuteAttr,
				SFX_MUTED = sfxMuteAttr,
				arenaGroup = arenaGroup,
				voices = { { sound = {
					Stop = function()
						sfxStops += 1
					end,
				} } },
				playCue = function() end,
				AMBIENT = AudioConfig.AMBIENT,
				ambientLoop = function()
					check(not bgm.IsPlaying, "synth cannot start over an uploaded track")
					synth = true
				end,
				task = {
					spawn = function(callback, token)
						callback(token)
					end,
				},
				fadeAmbient = function(_, _, onDone)
					fadeSynth = if onDone
						then function()
							synth = false
							onDone()
						end
						else nil
				end,
				fadeBgm = function(_, _, onDone)
					check(not synth, "uploaded track cannot start over the synth")
					fadeTrack = onDone
				end,
				overrideSound = function(name)
					return overrides[name]
				end,
				overrideId = function(name)
					return overrides[name] and overrides[name].SoundId
				end,
				preload = function(id, onDone)
					if status[id] == nil or status[id] == "pending" then
						status[id] = "pending"
						preloadCallbacks[id] = onDone
					end
				end,
				status = status,
			},
		}
	)()
	local battleAttr = AudioConfig.ACTIVE_BATTLE_ID_ATTRIBUTE
	local worldAttr = AudioConfig.ACTIVE_WORLD_ID_ATTRIBUTE
	player:SetAttribute(IntroGate.ATTRIBUTE, true)
	startBattle({ id = 1, mode = "story", stage = 1, stageName = "Legacy challenge" })
	check(
		player:GetAttribute(battleAttr) == 1 and player:GetAttribute(worldAttr) == nil,
		"legacy fight publishes nil world"
	)
	check(starts == 0 and not synth, "legacy fight leaves Battle music silent")
	local campaign = { id = 2, mode = "story", storyline = true, stage = 1, stageName = "W1 Act 1" }
	startBattle(campaign)
	check(player:GetAttribute(worldAttr) == "world_boxer" and starts == 0, "campaign fight waits for its world music")
	player:SetAttribute(routeAttr, "Tower")
	check(bgm.IsPlaying and bgm.SoundId == hubId, "Tower selects the hub override during a Manhwa battle")
	status[boxerId] = "ok"
	preloadCallbacks[boxerId]()
	check(
		starts == 1 and bgm.IsPlaying and bgm.SoundId == hubId and fadeTrack == nil,
		"late preload respects the route"
	)
	player:SetAttribute(routeAttr, "Battle")
	check(starts == 1 and fadeTrack ~= nil, "the hub track fades out before world music starts")
	fadeTrack()
	check(bgm.IsPlaying and bgm.SoundId == boxerId, "Battle selects the campaign world track")
	bgm.TimePosition = 0.5
	local startsBeforeResend, positionBeforeResend, idBeforeResend = starts, bgm.TimePosition, bgm.SoundId
	startBattle(campaign)
	check(
		player:GetAttribute(battleAttr) == campaign.id
			and bgm.IsPlaying
			and bgm.SoundId == idBeforeResend
			and starts == startsBeforeResend
			and bgm.TimePosition == positionBeforeResend,
		"resending the same battle keeps the world track playing at the same position"
	)

	startBattle({ id = 3, mode = "idle", stage = 1, stageName = "World encounter", worldId = "world_lookism" })
	endBattle({ id = 2 })
	check(
		player:GetAttribute(battleAttr) == 3 and player:GetAttribute(worldAttr) == "world_lookism",
		"stale end keeps the replacement world"
	)
	fadeTrack()
	check(
		bgm.IsPlaying and bgm.SoundId == lookismId,
		"a different encounter at the same stage can select another world"
	)
	endBattle({ id = 3 })
	fadeTrack()
	check(
		player:GetAttribute(battleAttr) == nil and player:GetAttribute(worldAttr) == nil,
		"matching end clears battle and world"
	)
	check(not bgm.IsPlaying and not synth, "matching end returns the Battle route to silence")

	local encounters = {
		{ gate = bgmMuteAttr, blocked = true, id = AudioConfig.Cues.scroll_open.id },
		{ gate = IntroGate.ATTRIBUTE, blocked = false, id = AudioConfig.Cues.ui_confirm.id },
	}
	player:SetAttribute(sfxMuteAttr, true)
	check(sfxStops == 1, "SFX mute stops pooled effects")
	for index, encounter in encounters do
		overrides.world_lookism.SoundId = encounter.id
		local battleId = 3 + index
		startBattle({
			id = battleId,
			mode = "idle",
			stage = 1,
			stageName = "World encounter",
			worldId = "world_lookism",
		})
		player:SetAttribute(encounter.gate, encounter.blocked)
		local startsBeforeLoad = starts
		status[encounter.id] = "ok"
		preloadCallbacks[encounter.id]()
		check(starts == startsBeforeLoad and not bgm.IsPlaying, `late preload respects {encounter.gate}`)
		player:SetAttribute(encounter.gate, not encounter.blocked)
		check(bgm.IsPlaying and bgm.SoundId == encounter.id, "world music starts with SFX muted when its gate opens")
		local startsBeforeSfxToggle = starts
		player:SetAttribute(sfxMuteAttr, false)
		check(
			bgm.IsPlaying and starts == startsBeforeSfxToggle and fadeTrack == nil,
			"SFX toggle leaves world music playing"
		)
		player:SetAttribute(encounter.gate, encounter.blocked)
		fadeTrack()
		check(not bgm.IsPlaying and sfxStops == index, `{encounter.gate} silences world music without muting SFX`)
		endBattle({ id = battleId })
		player:SetAttribute(encounter.gate, not encounter.blocked)
		player:SetAttribute(sfxMuteAttr, true)
	end

	overrides.world_lookism.SoundId = AudioConfig.Cues.summon_reveal.id
	overrides[AudioConfig.HUB_BGM_CUE] = nil
	player:SetAttribute(routeAttr, "Tower")
	check(synth, "Tower uses the synth when the hub override is absent")
	startBattle({ id = 6, mode = "idle", stage = 1, stageName = "World encounter", worldId = "world_lookism" })
	player:SetAttribute(routeAttr, "Battle")
	check(not bgm.IsPlaying and fadeSynth ~= nil, "the synth fades out before world music starts")
	fadeSynth()
	check(bgm.IsPlaying and bgm.SoundId == lookismId, "world music starts once the synth stops")

	local pendingBoxerId = AudioConfig.Cues.thunder.id
	overrides.world_boxer.SoundId = pendingBoxerId
	startBattle({ id = 7, mode = "idle", stage = 1, stageName = "World encounter", worldId = "world_boxer" })
	check(fadeTrack ~= nil, "a pending replacement track fades out the previous world")
	startBattle({ id = 8, mode = "idle", stage = 1, stageName = "World encounter", worldId = "world_lookism" })
	check(fadeTrack == nil, "returning to the current track cancels its fade-out")
	local startsBeforeReplacementLoad = starts
	status[pendingBoxerId] = "ok"
	preloadCallbacks[pendingBoxerId]()
	check(
		bgm.IsPlaying and bgm.SoundId == lookismId and starts == startsBeforeReplacementLoad and fadeTrack == nil,
		"late preload respects the replacement battle"
	)
end

do
	local changed: () -> () = function() end
	local phone = true
	local camera = { ViewportSize = roblox.Vector2.new(844, 390) }
	local fallback = luau.load(
		sourceBetween(audioManager, "local function fallbackRoot", "local function buildToggle")
			.. "return fallbackRoot",
		{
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
		}
	)()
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
