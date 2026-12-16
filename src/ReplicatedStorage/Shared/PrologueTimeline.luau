--!strict

-- The prologue cinematic as data plus a pure state machine: beats, their timed cues (subtitles, sound
-- hooks, shakes and named visual effects), the hold-to-skip gate and the "does this player see it" rule.
-- No Roblox APIs are used, so tools/verify/prologue.luau runs the whole thing headless. PrologueCinematic
-- (client) only draws what `step` reports; nothing here or there touches saved data or rewards.

local PrologueTimeline = {}

export type CueKind = "subtitle" | "sfx" | "shake" | "fx"

export type Cue = {
	at: number,
	kind: CueKind,
	-- sfx: AudioConfig cue name. fx: effect name drawn by PrologueCinematic.
	name: string?,
	-- subtitle
	speaker: string?,
	text: string?,
	hold: number?,
	-- A cry: drawn larger, in cinnabar-lit gold.
	shout: boolean?,
	-- shake: widest nudge in pixels.
	pixels: number?,
}

export type Beat = {
	id: string,
	duration: number,
	cues: { Cue },
}

export type Event = {
	kind: "beat" | "cue" | "done",
	beat: string?,
	cue: Cue?,
	skipped: boolean?,
}

export type Status = "playing" | "done"

export type Machine = {
	status: Status,
	beatIndex: number,
	beatTime: number,
	elapsed: number,
	reduceMotion: boolean,
	skipped: boolean,
	started: boolean,
	fired: number,
}

export type Hold = {
	seconds: number,
	held: boolean,
	progress: number,
	fired: boolean,
}

export type PlayerFacts = {
	prologueCompleted: boolean?,
	onboardingStep: unknown,
}

-- Seconds the Skip plaque must be held before it fires.
PrologueTimeline.HOLD_SECONDS = 1

PrologueTimeline.TITLE_HANZI = "江湖傳說"
PrologueTimeline.TITLE_LATIN = "JIANGHU LEGENDS"
PrologueTimeline.TITLE_TAGLINE = "Idle Adventures"

-- Every piece of text has its own window: a subtitle is on screen from its cue for `hold` seconds, then
-- fades for SUBTITLE_FADE. The window must close before the next subtitle starts and before the beat ends;
-- the title card (titleSlam, titleLatin, titleTagline) leaves on "titleOut" and is gone TITLE_FADE later,
-- inside the title beat. tools/verify/prologue.luau checks all of it.
PrologueTimeline.SUBTITLE_FADE = 0.3
PrologueTimeline.TITLE_FADE = 0.6

-- Sound hooks. Every name is an AudioConfig cue; the prologue ones ship with id "0" (silent) until a
-- real asset id is pasted in AudioConfig or a Sound of that name is authored in SoundService.MurimAudio.
PrologueTimeline.Sfx = {
	InkDrop = "prologue_ink_drop",
	CupShatter = "prologue_cup_shatter",
	Blade = "prologue_blade",
	PaperTear = "prologue_paper_tear",
	Heartbeat = "prologue_heartbeat",
	TitleSlam = "prologue_title_slam",
}

local function fx(at: number, name: string): Cue
	return { at = at, kind = "fx", name = name }
end
local function sfx(at: number, name: string): Cue
	return { at = at, kind = "sfx", name = name }
end
local function shake(at: number, pixels: number): Cue
	return { at = at, kind = "shake", pixels = pixels }
end
local function say(at: number, hold: number, speaker: string?, text: string, shout: boolean?): Cue
	return { at = at, kind = "subtitle", speaker = speaker, text = text, hold = hold, shout = shout }
end

local Sfx = PrologueTimeline.Sfx

-- Four painted panels (Shared/PrologueArt), then the title. Passive time is kept short: about 23s from the
-- first ink drop to Elder Shen, every line on screen long enough to read.
PrologueTimeline.Beats = {
	{
		-- Panel 1: ink drops bloom into the palace at night.
		id = "ink",
		duration = 4.4,
		cues = {
			fx(0.2, "inkDrop"),
			sfx(0.2, Sfx.InkDrop),
			fx(0.6, "inkDrop"),
			fx(0.9, "inkDrop"),
			fx(1.2, "palace"),
			say(1.4, 2.7, nil, "The Azure Dragon Dynasty. Tonight, Crown Prince Long Tianyu comes of age."),
			fx(1.6, "lanterns"),
		},
	},
	{
		-- Panel 2: the uncle's toast, a crimson flash, a shattered cup, a slow fall.
		id = "betrayal",
		duration = 7.2,
		cues = {
			fx(0, "throne"),
			say(0.3, 2.2, "Regent Long Zhenhai", "Drink, nephew. A throne is heavy. Let family carry it for you."),
			fx(2.9, "cup"),
			sfx(2.9, Sfx.CupShatter),
			fx(3.2, "flash"),
			sfx(3.2, Sfx.Blade),
			shake(3.2, 6),
			fx(3.4, "fall"),
			say(3.4, 1, "Mei Lan", "YOUR HIGHNESS!", true),
			say(4.7, 2.2, "Mei Lan", "Behind me, Tianyu. That is the only order I will ever give you."),
		},
	},
	{
		-- Panel 3: the painting tears like paper; the sky behind it is crimson.
		id = "tear",
		duration = 2.6,
		cues = {
			fx(0, "tear"),
			sfx(0, Sfx.PaperTear),
			shake(0, 8),
			fx(0.4, "crimsonSky"),
			say(0.6, 1.7, nil, "The dragon died owing one life, and one promise."),
		},
	},
	{
		-- Panel 4: jade light descends; a small heartbeat starts.
		id = "rebirth",
		duration = 4.6,
		cues = {
			fx(0, "jadeLight"),
			fx(0.4, "heartbeat"),
			sfx(0.4, Sfx.Heartbeat),
			say(0.4, 1.4, nil, "Death is a door. Someone left it open."),
			fx(1.2, "heartbeat"),
			sfx(1.2, Sfx.Heartbeat),
			fx(2, "heartbeat"),
			sfx(2, Sfx.Heartbeat),
			say(2.1, 2.2, nil, "Sixteen years later, a servant boy wakes with a name he cannot say."),
			fx(2.8, "heartbeat"),
			sfx(2.8, Sfx.Heartbeat),
		},
	},
	{
		-- 江湖傳說 slams in (gold on a dark stroke, shake, embers), the Latin title and the tagline follow on
		-- their own rows, and the whole card fades before the handoff.
		id = "title",
		duration = 3.6,
		cues = {
			fx(0.2, "titleSlam"),
			sfx(0.2, Sfx.TitleSlam),
			shake(0.2, 12),
			fx(0.3, "embers"),
			fx(0.6, "titleLatin"),
			fx(1, "titleTagline"),
			fx(3, "titleOut"),
		},
	},
	{
		-- Fade into Elder Shen.
		id = "handoff",
		duration = 1,
		cues = {
			fx(0, "handoff"),
		},
	},
} :: { Beat }

local total = 0
for _, beat in PrologueTimeline.Beats do
	total += beat.duration
	local previous = 0
	for _, cue in beat.cues do
		assert(cue.at >= previous and cue.at <= beat.duration, `prologue beat {beat.id}: cues out of order`)
		previous = cue.at
	end
end
PrologueTimeline.TOTAL_SECONDS = total

-- New players only. Client-side read of state the server already replicates: the StateSync
-- `prologueCompleted` flag and the `OnboardingStep` attribute (0 = Elder Shen has not begun).
function PrologueTimeline.shouldPlay(facts: PlayerFacts): boolean
	if facts.prologueCompleted == true then
		return false
	end
	local step = facts.onboardingStep
	if type(step) == "number" and step > 0 then
		return false
	end
	return true
end

function PrologueTimeline.new(reduceMotion: boolean?): Machine
	return {
		status = "playing",
		beatIndex = 1,
		beatTime = 0,
		elapsed = 0,
		reduceMotion = reduceMotion == true,
		skipped = false,
		started = false,
		fired = 0,
	}
end

function PrologueTimeline.currentBeat(machine: Machine): Beat?
	if machine.status == "done" then
		return nil
	end
	return PrologueTimeline.Beats[machine.beatIndex]
end

-- Reduced motion never shakes the screen.
local function allowed(machine: Machine, cue: Cue): boolean
	return not (machine.reduceMotion and cue.kind == "shake")
end

-- Advances the clock and returns everything that happened, in order. Safe with any `dt`: a long frame
-- (or a headless 25x clock) reports every beat and cue it crossed rather than dropping them.
function PrologueTimeline.step(machine: Machine, dt: number): { Event }
	local events: { Event } = {}
	if machine.status == "done" then
		return events
	end
	local beats = PrologueTimeline.Beats
	if not machine.started then
		machine.started = true
		table.insert(events, { kind = "beat", beat = beats[1].id })
	end
	local remaining = math.max(dt, 0)
	while true do
		local beat = beats[machine.beatIndex]
		local advance = math.min(remaining, beat.duration - machine.beatTime)
		machine.beatTime += advance
		machine.elapsed += advance
		remaining -= advance
		while machine.fired < #beat.cues and beat.cues[machine.fired + 1].at <= machine.beatTime do
			machine.fired += 1
			local cue = beat.cues[machine.fired]
			if allowed(machine, cue) then
				table.insert(events, { kind = "cue", beat = beat.id, cue = cue })
			end
		end
		if machine.beatTime < beat.duration then
			break
		end
		if machine.beatIndex >= #beats then
			machine.status = "done"
			table.insert(events, { kind = "done", skipped = false })
			break
		end
		machine.beatIndex += 1
		machine.beatTime = 0
		machine.fired = 0
		table.insert(events, { kind = "beat", beat = beats[machine.beatIndex].id })
	end
	return events
end

-- Ends the cinematic at once (the hold-to-skip plaque fired).
function PrologueTimeline.skip(machine: Machine): { Event }
	if machine.status == "done" then
		return {}
	end
	machine.status = "done"
	machine.skipped = true
	return { { kind = "done", skipped = true } }
end

-- Hold-to-skip gate: fires once after `seconds` of unbroken holding; letting go empties the ring.
function PrologueTimeline.newHold(seconds: number?): Hold
	return { seconds = seconds or PrologueTimeline.HOLD_SECONDS, held = false, progress = 0, fired = false }
end

function PrologueTimeline.press(hold: Hold)
	if not hold.fired then
		hold.held = true
	end
end

function PrologueTimeline.release(hold: Hold)
	hold.held = false
	if not hold.fired then
		hold.progress = 0
	end
end

-- Lets the plaque be used again (the next scene).
function PrologueTimeline.resetHold(hold: Hold)
	hold.held = false
	hold.progress = 0
	hold.fired = false
end

-- Returns true on the one step that completes the hold.
function PrologueTimeline.stepHold(hold: Hold, dt: number): boolean
	if hold.fired or not hold.held then
		return false
	end
	hold.progress = math.min(1, hold.progress + math.max(dt, 0) / hold.seconds)
	if hold.progress >= 1 then
		hold.fired = true
		hold.held = false
		return true
	end
	return false
end

return PrologueTimeline
