--!strict

--[[
	Murim audio tuning: one calm ambient BGM loop plus short SFX cues, all played client-side by
	AudioManager.client. Any client script can request a cue with `AudioConfig.cue("sword_hit")`, which
	fires the local BindableEvent ReplicatedStorage.MurimAudioCue; unknown names are ignored.

	Asset ids: `id` accepts "rbxassetid://123", "rbxasset://sounds/x.wav" or a bare number; a missing or
	unavailable id falls back along `fallback` (or stays silent). To swap in uploaded sounds without code,
	put a Sound named after a cue (or "bgm") in SoundService.MurimAudio; a loaded override takes precedence.
	AudioManager preloads every id once and silently disables any that fail to load.

	Background music: BGM.id loops softly in the Music SoundGroup. If it is empty or fails to load,
	AudioManager plays the AMBIENT fallback instead, a slow generative D-major-pentatonic phrase played on
	a built-in `rbxasset://sounds/` tone through soft EQ and temple reverb. A Sound named "bgm" in
	SoundService.MurimAudio replaces the track; one named "bgm_pluck" swaps the fallback's pluck sample.

	Intro gate: music and every cue marked `arena` stay silent until Shared/IntroGate reports that the
	prologue and Elder Shen's welcome are over. The arena fights from the moment the player joins, so
	this is the one place that keeps it quiet; cue senders never check the intro themselves.

	Library: every numeric asset id lives in AudioConfig.Library with the Creator Store name and creator
	it was checked against. Never paste an id that was not looked up; leave the slot at "0" instead.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

export type Cue = {
	id: string,
	volume: number,
	pitch: number,
	jitter: boolean,
	-- Random pitch range is 1 +/- jitterSpread.
	jitterSpread: number,
	minInterval: number,
	maxVoices: number,
	fallback: string?,
	-- Extra ids for the same cue; one of the loaded ids is picked at random each time.
	variants: { string },
	-- Arena sound: silent until the intro gate opens.
	arena: boolean,
}

export type Asset = {
	id: number,
	name: string,
	creator: string,
}

export type Bgm = {
	id: string,
	volume: number,
	fadeSeconds: number,
}

export type Ambient = {
	enabled: boolean,
	-- Pluck candidates; the first one that preloads is used.
	samples: { string },
	-- PlaybackSpeed that sounds the scale root (D); notes are equal-tempered ratios above it.
	rootPlaybackSpeed: number,
	-- Semitones above the root: D4 E4 F#4 A4 B4 D5 E5 F#5.
	scale: { number },
	volume: number,
	noteVolume: number,
	fadeSeconds: number,
	startDelay: number,
	phraseMinNotes: number,
	phraseMaxNotes: number,
	noteGapMin: number,
	noteGapMax: number,
	restMin: number,
	restMax: number,
	graceChance: number,
	harmonyChance: number,
	droneChance: number,
	-- Soft high cut + long, quiet reverb tail so the tone reads as a plucked string, not a beep.
	eqLowGain: number,
	eqMidGain: number,
	eqHighGain: number,
	reverbDecay: number,
	reverbWet: number,
	reverbDry: number,
}

local AudioConfig = {}

AudioConfig.CUE_EVENT = "MurimAudioCue"
AudioConfig.OVERRIDE_FOLDER = "MurimAudio"
AudioConfig.SFX_MUTED_ATTRIBUTE = "MurimAudioSFXMuted"
AudioConfig.BGM_MUTED_ATTRIBUTE = "MurimAudioBGMMuted"
-- GuiButtons may set this attribute to a cue name, or to "none" to stay silent on click.
AudioConfig.BUTTON_CUE_ATTRIBUTE = "AudioCue"

AudioConfig.MAX_VOLUME = 0.6
AudioConfig.DEFAULT_JITTER_SPREAD = 0.06
AudioConfig.POOL_SIZE = 8
-- Global ceiling across all SFX so 3x battles never stack into a wall of sound.
AudioConfig.MAX_SFX_PER_SECOND = 12
AudioConfig.MAX_FALLBACK_DEPTH = 3

-- Roblox-licensed Creator Store audio. Each entry was looked up by id through the Creator Store
-- (toolbox-service item details): `name` and `creator` are what it returned, and the file behind the id
-- was downloaded and decoded as Ogg Vorbis audio. Both creators are Roblox's licensed-library accounts
-- (@ProSoundEffects for sound effects, @APMOfficial for APM Music).
AudioConfig.Library = {
	-- Two sabers striking: one bright ring, 0.6-0.8s, no second hit.
	SaberClashA = {
		id = 9119742750,
		name = "Sword Draw Clang Unsheathing Two Sabers 6 (SFX)",
		creator = "ProSoundEffects",
	},
	SaberClashB = {
		id = 9119742967,
		name = "Sword Draw Clang Unsheathing Two Sabers 7 (SFX)",
		creator = "ProSoundEffects",
	},
	SaberClashC = {
		id = 9119743883,
		name = "Sword Draw Clang Unsheathing Two Sabers 19 (SFX)",
		creator = "ProSoundEffects",
	},
	-- Heavier, lower clang layered under critical hits.
	ShieldClang = {
		id = 9119072660,
		name = "Shield Clang As Hit Metal Sword Hubcap 1 (SFX)",
		creator = "ProSoundEffects",
	},
	Gong = { id = 9114630450, name = "Gong Hit Resonant Trail 3 (SFX)", creator = "ProSoundEffects" },
	WaterDrop = { id = 9120519525, name = "Water Drip Into Wood Bowl Light Blip 6 (SFX)", creator = "ProSoundEffects" },
	GlassShard = { id = 9114032006, name = "Debris Glass 3 (SFX)", creator = "ProSoundEffects" },
	PaperRip = {
		id = 9125724621,
		name = "Paper Tear Fast Harsh Rip Rustling Movement  (SFX)",
		creator = "ProSoundEffects",
	},
	LowThump = { id = 9119872797, name = "Synth Whomps 8 (SFX)", creator = "ProSoundEffects" },
	ThunderCrack = {
		id = 9126082854,
		name = "Synth Thunder Cracks Individual Explosion Bo (SFX)",
		creator = "ProSoundEffects",
	},
	ScrollUnroll = { id = 9117231544, name = "Paper Scroll Unroll Handle 3 (SFX)", creator = "ProSoundEffects" },
	CoinDrop = {
		id = 9125445376,
		name = "Coins Drop 3 Inch Medallions Metal Hits To W (SFX)",
		creator = "ProSoundEffects",
	},
	SealStamp = { id = 9119907907, name = "Table Hit Hand Smacks On Wood Table 1 (SFX)", creator = "ProSoundEffects" },
	-- "Simple and atmospheric plucked guzheng track (single instrument)", 88s, instrumental.
	Guzheng = { id = 1837116223, name = "Guzheng", creator = "APMOfficial" },
} :: { [string]: Asset }

local function asset(key: string): string
	return `rbxassetid://{AudioConfig.Library[key].id}`
end

-- Loops in the Music SoundGroup once the intro gate opens. SoundService.MurimAudio.bgm overrides it;
-- if the track cannot load, the AMBIENT pentatonic fallback below plays instead.
AudioConfig.BGM = {
	id = asset("Guzheng"),
	volume = 0.35,
	fadeSeconds = 2,
} :: Bgm

AudioConfig.AMBIENT_OVERRIDE = "bgm_pluck"

AudioConfig.AMBIENT = {
	enabled = true,
	samples = { "rbxasset://sounds/electronicpingshort.wav" },
	rootPlaybackSpeed = 0.5,
	scale = { 0, 2, 4, 7, 9, 12, 14, 16 },
	volume = 0.32,
	noteVolume = 0.55,
	fadeSeconds = 2,
	startDelay = 1.2,
	phraseMinNotes = 3,
	phraseMaxNotes = 6,
	noteGapMin = 0.9,
	noteGapMax = 1.7,
	restMin = 3.5,
	restMax = 7,
	graceChance = 0.18,
	harmonyChance = 0.22,
	droneChance = 0.45,
	eqLowGain = 2,
	eqMidGain = -2,
	eqHighGain = -18,
	reverbDecay = 5,
	reverbWet = -3,
	reverbDry = -6,
} :: Ambient

local function cue(id: string, volume: number, minInterval: number, maxVoices: number, extra: { [string]: any }?): Cue
	local options: { [string]: any } = extra or {}
	return {
		id = id,
		volume = volume,
		pitch = if type(options.pitch) == "number" then options.pitch else 1,
		jitter = options.jitter ~= false,
		jitterSpread = if type(options.jitterSpread) == "number"
			then options.jitterSpread
			else AudioConfig.DEFAULT_JITTER_SPREAD,
		minInterval = minInterval,
		maxVoices = maxVoices,
		fallback = if type(options.fallback) == "string" then options.fallback else nil,
		variants = if type(options.variants) == "table" then options.variants else {},
		arena = options.arena == true,
	}
end

AudioConfig.Cues = {
	ui_click = cue("rbxasset://sounds/clickfast.wav", 0.22, 0.06, 2),
	scroll_open = cue(asset("ScrollUnroll"), 0.16, 0.35, 1, { fallback = "ui_click", pitch = 1.2, jitter = false }),
	ui_confirm = cue("rbxasset://sounds/electronicpingshort.wav", 0.16, 0.25, 1, {
		fallback = "ui_click",
		pitch = 0.9,
		jitter = false,
	}),
	seal_stamp = cue(asset("SealStamp"), 0.22, 0.35, 1, { fallback = "ui_click", pitch = 0.88, jitter = false }),
	-- Steel on steel: three takes, pitch 0.92-1.08. At most two ring at once and one starts per 0.12s, so
	-- a full squad landing together reads as a clash, not a wall of noise.
	sword_hit = cue(asset("SaberClashA"), 0.3, 0.12, 2, {
		variants = { asset("SaberClashB"), asset("SaberClashC") },
		jitterSpread = 0.08,
		arena = true,
	}),
	-- Crits and ultimates: the same blades pitched down and louder; crits add crit_impact underneath.
	crit_hit = cue(asset("SaberClashA"), 0.42, 0.2, 2, {
		variants = { asset("SaberClashC") },
		pitch = 0.8,
		jitterSpread = 0.05,
		arena = true,
	}),
	boss_clear = cue("", 0.3, 2, 1, { fallback = "summon_reveal", pitch = 0.88, jitter = false, arena = true }),
	summon_reveal = cue("rbxasset://sounds/unsheath.wav", 0.26, 0.15, 2),
	loot_collect = cue(asset("CoinDrop"), 0.22, 0.4, 1, { fallback = "ui_confirm", pitch = 1.12, jitter = false }),
	breakthrough = cue("", 0.3, 2, 1, { fallback = "summon_reveal", pitch = 0.8, jitter = false, arena = true }),
	gong = cue(asset("Gong"), 0.34, 1.5, 1, { jitter = false, arena = true }),
	crit_impact = cue(asset("ShieldClang"), 0.2, 0.25, 1, { pitch = 0.9, arena = true }),
	thunder = cue(asset("ThunderCrack"), 0.24, 0.35, 2, { pitch = 1.15, jitter = false, arena = true }),
	prologue_ink_drop = cue(asset("WaterDrop"), 0.32, 0.2, 1, { jitter = false }),
	prologue_cup_shatter = cue(asset("GlassShard"), 0.24, 0.5, 1, { jitter = false }),
	prologue_blade = cue(asset("SaberClashA"), 0.3, 0.5, 1, { fallback = "summon_reveal", jitter = false }),
	prologue_paper_tear = cue(asset("PaperRip"), 0.24, 0.5, 1, { fallback = "scroll_open", jitter = false }),
	prologue_heartbeat = cue(asset("LowThump"), 0.26, 0.3, 1, { jitter = false, pitch = 0.85 }),
	prologue_title_slam = cue(asset("Gong"), 0.32, 1, 1, { fallback = "seal_stamp", jitter = false }),
} :: { [string]: Cue }

function AudioConfig.normalizeId(value: unknown): string?
	if type(value) == "number" then
		return if value > 0 and value % 1 == 0 then `rbxassetid://{value}` else nil
	end
	if type(value) ~= "string" then
		return nil
	end
	local id = string.gsub(value, "^%s+", "")
	id = string.gsub(id, "%s+$", "")
	-- Asset id 0 is the "not chosen yet" placeholder: treated as no sound at all.
	local digits = string.match(id, "^%d+$") or string.match(id, "^rbxassetid://(%d+)$")
	if digits then
		return if string.match(digits, "[1-9]") then `rbxassetid://{digits}` else nil
	end
	if string.match(id, "^rbxasset://[%w_%-%./]+$") then
		return id
	end
	return nil
end

function AudioConfig.clampVolume(value: unknown): number
	if type(value) ~= "number" or value ~= value then
		return 0
	end
	return math.clamp(value, 0, AudioConfig.MAX_VOLUME)
end

-- Returns the asking cue's settings and the first available set of ids. A loaded override wins
-- at each step; unavailable ids are skipped without changing the asking cue's mix or limits.
function AudioConfig.resolve(
	name: string,
	override: ((string) -> string?)?,
	isAvailable: ((string) -> boolean)?
): (Cue?, { string })
	local settings = AudioConfig.Cues[name]
	if not settings then
		return nil, {}
	end
	local current: string? = name
	local seen: { [string]: boolean } = {}
	for _ = 1, AudioConfig.MAX_FALLBACK_DEPTH + 1 do
		if not current or seen[current] then
			break
		end
		local step = current :: string
		seen[step] = true
		local entry = AudioConfig.Cues[step]
		if not entry then
			break
		end
		local overridden = if override then AudioConfig.normalizeId(override(step)) else nil
		if overridden and (not isAvailable or isAvailable(overridden)) then
			return settings, { overridden }
		end
		local ids: { string } = {}
		for _, value in { entry.id, table.unpack(entry.variants) } do
			local id = AudioConfig.normalizeId(value)
			if id and (not isAvailable or isAvailable(id)) then
				table.insert(ids, id)
			end
		end
		if #ids > 0 then
			return settings, ids
		end
		current = entry.fallback
	end
	return settings, {}
end

local cueEvent: BindableEvent? = nil

-- Client-only local BindableEvent; created on first use by either AudioManager or a cue sender.
function AudioConfig.getCueEvent(): BindableEvent?
	if cueEvent and cueEvent.Parent then
		return cueEvent
	end
	if not RunService:IsClient() then
		return nil
	end
	local existing = ReplicatedStorage:FindFirstChild(AudioConfig.CUE_EVENT)
	if existing and existing:IsA("BindableEvent") then
		cueEvent = existing
		return existing
	end
	if existing then
		return nil
	end
	local created = Instance.new("BindableEvent")
	created.Name = AudioConfig.CUE_EVENT
	created.Parent = ReplicatedStorage
	cueEvent = created
	return created
end

function AudioConfig.cue(name: string)
	if AudioConfig.Cues[name] == nil then
		return
	end
	local event = AudioConfig.getCueEvent()
	if event then
		event:Fire(name)
	end
end

return AudioConfig
