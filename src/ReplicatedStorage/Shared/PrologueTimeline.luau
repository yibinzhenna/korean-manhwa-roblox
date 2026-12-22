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
	-- A cry: drawn as an impact line.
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

PrologueTimeline.TITLE_MAIN = "MANHWA"
PrologueTimeline.TITLE_SERIES = "RIFT TOWER"
PrologueTimeline.SUBTITLE_FADE = 0.25
PrologueTimeline.TITLE_FADE = 0.4
PrologueTimeline.SHOT_FADE = 0.26

-- Existing ungated intro cues. One quiet hit marks each reveal.
PrologueTimeline.Sfx = {
	Fracture = "prologue_paper_tear",
	Threshold = "prologue_heartbeat",
	TitleSlam = "prologue_title_slam",
}

local function fx(at: number, name: string): Cue
	return { at = at, kind = "fx", name = name }
end

local function sfx(at: number, name: string): Cue
	return { at = at, kind = "sfx", name = name }
end

local function say(at: number, hold: number, speaker: string, text: string): Cue
	return { at = at, kind = "subtitle", speaker = speaker, text = text, hold = hold }
end

local Sfx = PrologueTimeline.Sfx

PrologueTimeline.Beats = {
	{
		id = "last_train",
		duration = 3.4,
		cues = { say(0.28, 2.45, "Gun Park", "Last train's gone. If you can stand, keep up.") },
	},
	{
		id = "fracture",
		duration = 3.4,
		cues = {
			sfx(0.18, Sfx.Fracture),
			say(0.28, 2.45, "Gun Park", "You saw the rift. Good. Keep your eyes on it."),
		},
	},
	{
		id = "title",
		duration = 6,
		cues = {
			sfx(0.18, Sfx.Threshold),
			say(0.3, 2.25, "Gun Park", "That's your first test. Show me what you've got."),
			fx(2.9, "titleIn"),
			sfx(2.9, Sfx.TitleSlam),
			fx(5.46, "titleOut"),
		},
	},
	{
		id = "handoff",
		duration = 0.45,
		cues = {},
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
