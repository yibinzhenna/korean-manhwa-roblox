--[[
	Headless test of the prologue cinematic's state machine (run with Lune from the repo root):

	  lune run tools/verify/prologue.luau

	Shared/PrologueTimeline is pure Luau (no Roblox APIs), so it is loaded straight from source. Checks the
	painted panels (Shared/PrologueArt), beat order, the 20-30s runtime, each text element's own window, light-on-dark text colours, that no cue is dropped or reordered at any frame rate, reduced motion,
	skipping, the 1s hold-to-skip gate and the new-players-only rule. Drawing is covered by smoke.luau.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local SOURCE = "src/ReplicatedStorage/Shared/PrologueTimeline.luau"
local Timeline = luau.load(fs.readFile(SOURCE), { debugName = "PrologueTimeline" })()

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end

local EXPECTED_BEATS = { "ink", "betrayal", "tear", "rebirth", "title", "handoff" }

-- Runs a whole playthrough at a fixed step and returns the ordered event log.
local function playthrough(dt: number, reduceMotion: boolean?)
	local machine = Timeline.new(reduceMotion)
	local log = {}
	local guard = 0
	while machine.status ~= "done" and guard < 100000 do
		guard += 1
		for _, event in Timeline.step(machine, dt) do
			table.insert(log, event)
		end
	end
	return machine, log
end

local function describe(event: any): string
	if event.kind == "cue" then
		local cue = event.cue
		return `{event.beat}:{cue.kind}:{cue.name or cue.text or cue.pixels}@{cue.at}`
	end
	return `{event.kind}:{event.beat or tostring(event.skipped)}`
end

local function signature(log: { any }): string
	local parts = {}
	for _, event in log do
		table.insert(parts, describe(event))
	end
	return table.concat(parts, "|")
end

-- Data shape
check(#Timeline.Beats == #EXPECTED_BEATS, "beat count changed")
for index, id in EXPECTED_BEATS do
	check(Timeline.Beats[index] and Timeline.Beats[index].id == id, `beat {index} should be "{id}"`)
end
check(
	Timeline.TOTAL_SECONDS >= 20 and Timeline.TOTAL_SECONDS <= 30,
	`runtime {Timeline.TOTAL_SECONDS}s is outside 20-30s`
)
check(Timeline.TITLE_HANZI == "江湖傳說", "title hanzi changed")
check(Timeline.HOLD_SECONDS == 1, "hold-to-skip must take 1s")

local cueTotal, subtitles, shakes = 0, 0, 0
local meiLanCry = false
local sfxNames: { [string]: boolean } = {}
for _, name in Timeline.Sfx do
	sfxNames[name] = true
end
for _, beat in Timeline.Beats do
	for _, cue in beat.cues do
		cueTotal += 1
		if cue.kind == "subtitle" then
			subtitles += 1
			check(type(cue.text) == "string" and #cue.text > 0, `{beat.id}: empty subtitle`)
			check(#cue.text <= 90, `{beat.id}: subtitle over 90 characters: {cue.text}`)
			check((cue.hold or 0) >= 1, `{beat.id}: subtitle held under 1s`)
			if cue.speaker == "Mei Lan" and cue.shout then
				meiLanCry = true
			end
		elseif cue.kind == "shake" then
			shakes += 1
			check((cue.pixels or 0) > 0, `{beat.id}: shake without pixels`)
		elseif cue.kind == "sfx" then
			check(sfxNames[cue.name] == true, `{beat.id}: sfx "{cue.name}" is not in PrologueTimeline.Sfx`)
		elseif cue.kind == "fx" then
			check(type(cue.name) == "string", `{beat.id}: fx without a name`)
		end
	end
end
check(meiLanCry, "Mei Lan's cry is missing from the betrayal beat")
check(shakes >= 2, "expected camera shakes on the betrayal and the title")

-- Every sound hook resolves to a default sample and can play before the arena gate opens.
local AudioConfig = luau.load(fs.readFile("src/ReplicatedStorage/AudioConfig.luau"), {
	debugName = "AudioConfig",
	environment = {
		game = {
			GetService = function()
				return {}
			end,
		},
	},
})()
for name in sfxNames do
	local cue, ids = AudioConfig.resolve(name)
	check(cue and not cue.arena and #ids > 0, `AudioConfig.Cues.{name} must have an ungated default sample`)
end

-- Every effect the timeline names is drawn by the client module.
local clientSource = fs.readFile("src/StarterPlayer/StarterPlayerScripts/PrologueCinematic.luau")
for _, beat in Timeline.Beats do
	for _, cue in beat.cues do
		if cue.kind == "fx" then
			check(
				string.find(clientSource, "%f[%w]" .. cue.name .. "%f[%W]") ~= nil,
				`PrologueCinematic has no effect for fx "{cue.name}"`
			)
		end
	end
end

-- Text windows: every subtitle has its own slot (cue, hold, fade) that closes before the next subtitle and
-- before its beat ends, so no line is ever on screen with another or left behind in the next beat.
local EPSILON = 1e-6
for _, beat in Timeline.Beats do
	local busyUntil = 0
	for _, cue in beat.cues do
		if cue.kind == "subtitle" then
			check(
				cue.at >= busyUntil - EPSILON,
				`{beat.id}: subtitle at {cue.at}s starts before the previous one has faded ({busyUntil}s)`
			)
			busyUntil = cue.at + cue.hold + Timeline.SUBTITLE_FADE
			check(
				busyUntil <= beat.duration + EPSILON,
				`{beat.id}: subtitle "{cue.text}" is still on screen at {busyUntil}s, after the beat ends ({beat.duration}s)`
			)
		end
	end
end

-- The title card: hanzi, Latin title and tagline each arrive on their own cue, in that order, with no
-- subtitle in the beat, and "titleOut" clears all of it before the handoff beat starts.
local titleBeat, handoffBeat = Timeline.Beats[5], Timeline.Beats[6]
local titleCues: { [string]: number } = {}
for _, cue in titleBeat.cues do
	check(cue.kind ~= "subtitle", "the title beat must not carry a subtitle under the title")
	if cue.kind == "fx" then
		titleCues[cue.name] = cue.at
	end
end
local slamAt, latinAt = titleCues.titleSlam, titleCues.titleLatin
local taglineAt, outAt = titleCues.titleTagline, titleCues.titleOut
check(slamAt and latinAt and taglineAt and outAt, "title beat needs titleSlam, titleLatin, titleTagline and titleOut")
if slamAt and latinAt and taglineAt and outAt then
	check(slamAt < latinAt and latinAt < taglineAt, "title text must arrive hanzi, then Latin, then tagline")
	check(outAt - taglineAt >= 2, "the full title card should hold for at least 2s")
	check(
		outAt + Timeline.TITLE_FADE <= titleBeat.duration + EPSILON,
		"titleOut must finish fading inside the title beat"
	)
end
for _, cue in handoffBeat.cues do
	check(cue.kind ~= "subtitle" and cue.name ~= "titleSlam", "the handoff beat must not show text")
end

-- No dark text on the film: every text colour the client module assigns is white (under a gold gradient),
-- a dark-surface theme colour, or a named constant that is light. Every outline is the house ink stroke.
local function luminance(r: number, g: number, b: number): number
	return (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
end
local constants: { [string]: number } = { WHITE = 1, BLACK = 0 }
for name, r, g, b in string.gmatch(clientSource, "local ([%u_]+) = Color3%.fromRGB%((%d+), (%d+), (%d+)%)") do
	constants[name] = luminance(tonumber(r) :: number, tonumber(g) :: number, tonumber(b) :: number)
end
local textColours = 0
for expression in string.gmatch(clientSource, "TextColor3 = ([^\n]+)") do
	textColours += 1
	local light = true
	for name in string.gmatch(expression, "%f[%w_]([%u_]+)%f[^%w_]") do
		if constants[name] == nil or constants[name] < 0.6 then
			light = false
		end
	end
	for surface in string.gmatch(expression, 'textOn%("(%a+)"') do
		if surface ~= "dark" then
			light = false
		end
	end
	if not (string.find(expression, "%f[%w_][%u_]+%f[^%w_]") or string.find(expression, "textOn%(")) then
		light = false
	end
	check(light, `PrologueCinematic sets a text colour that is not light-on-dark: TextColor3 = {expression}`)
end
check(textColours >= 2, "expected PrologueCinematic to set its text colours explicitly")
for surface in string.gmatch(clientSource, 'MurimFrame%.textOn%([^\n]-, "(%a+)"') do
	check(surface == "dark", `PrologueCinematic styles text for the "{surface}" surface; the film is dark`)
end
for name in string.gmatch(clientSource, "ColorSequenceKeypoint%.new%([%d%.]+, (TITLE_[%u_]+)%)") do
	check((constants[name] or 0) >= 0.45, `title gradient stop {name} is too dark to read on the crimson sky`)
end
check(
	string.find(clientSource, "local function fadeText", 1, true) ~= nil
		and string.find(clientSource, "{ TextTransparency =", 1, true)
			== string.find(clientSource, "tween(text, seconds, { TextTransparency = alpha })", 1, true) + #"tween(text, seconds, ",
	"PrologueCinematic must fade text only through fadeText, which fades the outline with it"
)

-- A normal run: beats in order, every cue once, ends unskipped at the total runtime.
local machine, log = playthrough(1 / 60)
local beatsSeen, cuesSeen = {}, 0
for _, event in log do
	if event.kind == "beat" then
		table.insert(beatsSeen, event.beat)
	elseif event.kind == "cue" then
		cuesSeen += 1
	end
end
check(table.concat(beatsSeen, ",") == table.concat(EXPECTED_BEATS, ","), "beats fired out of order at 60fps")
check(cuesSeen == cueTotal, `60fps run fired {cuesSeen} of {cueTotal} cues`)
check(log[#log].kind == "done" and log[#log].skipped == false, "run should end with an unskipped done event")
check(math.abs(machine.elapsed - Timeline.TOTAL_SECONDS) < 1e-6, "elapsed time should equal the total runtime")
check(#Timeline.step(machine, 1) == 0, "a finished machine must stay silent")

-- Frame-rate independence: a slideshow, the smoke harness's 25x clock and one giant step all report the
-- same events in the same order.
local reference = signature(log)
for _, dt in { 1 / 240, 1 / 30, 0.25, 25 / 30, 3, 1000 } do
	local _, other = playthrough(dt)
	check(signature(other) == reference, `event order differs at dt={dt}`)
end

-- Reduced motion: no shakes, everything else intact.
local _, calm = playthrough(1 / 60, true)
local calmShakes, calmCues = 0, 0
for _, event in calm do
	if event.kind == "cue" then
		calmCues += 1
		if event.cue.kind == "shake" then
			calmShakes += 1
		end
	end
end
check(calmShakes == 0, "reduced motion must not shake the screen")
check(calmCues == cueTotal - shakes, "reduced motion should only drop the shakes")

-- Skipping mid-run ends at once and reports it.
local skipping = Timeline.new(false)
Timeline.step(skipping, 7)
check(Timeline.currentBeat(skipping).id == "betrayal", "7s in should be the betrayal beat")
local skipEvents = Timeline.skip(skipping)
check(#skipEvents == 1 and skipEvents[1].kind == "done" and skipEvents[1].skipped == true, "skip should report done")
check(skipping.status == "done" and skipping.skipped, "skipped machine should be done")
check(#Timeline.skip(skipping) == 0 and #Timeline.step(skipping, 5) == 0, "skip twice / step after skip is a no-op")
check(Timeline.currentBeat(skipping) == nil, "a finished machine has no current beat")

-- Hold-to-skip: a tap never fires; a full second does, once; letting go empties the ring.
local hold = Timeline.newHold()
check(not Timeline.stepHold(hold, 5), "an unpressed plaque must never fire")
Timeline.press(hold)
check(not Timeline.stepHold(hold, 0.4) and math.abs(hold.progress - 0.4) < 1e-6, "0.4s hold should be 40%")
check(not Timeline.stepHold(hold, 0.5), "0.9s hold must not fire")
Timeline.release(hold)
check(hold.progress == 0 and not hold.held, "releasing empties the ring")
check(not Timeline.stepHold(hold, 2), "a released plaque must not fire")
Timeline.press(hold)
local fired = 0
for _ = 1, 90 do
	if Timeline.stepHold(hold, 1 / 60) then
		fired += 1
	end
end
check(fired == 1 and hold.fired and hold.progress == 1, "a 1s hold fires exactly once")
Timeline.press(hold)
check(not Timeline.stepHold(hold, 5), "a fired plaque cannot fire again until reset")
Timeline.resetHold(hold)
Timeline.press(hold)
check(not Timeline.stepHold(hold, 0.99) and Timeline.stepHold(hold, 0.02), "reset plaque needs a fresh full hold")

-- Painted panels: four of them, one per story beat before the title, each with a two-glyph seal and a
-- short verse, drawn by the client, and a backdrop only when a real asset id is configured.
local Art = luau.load(fs.readFile("src/ReplicatedStorage/Shared/PrologueArt.luau"), { debugName = "PrologueArt" })()
check(#Art.Panels == 4, "the prologue should paint four panels")
local panelBeats = {}
for _, panel in Art.Panels do
	local beatKnown = false
	for _, beat in Timeline.Beats do
		beatKnown = beatKnown or beat.id == panel.beat
	end
	check(beatKnown, `panel {panel.layer} drifts on unknown beat {panel.beat}`)
	check(not panelBeats[panel.beat], `two panels drift on beat {panel.beat}`)
	panelBeats[panel.beat] = true
	check(utf8.len(panel.seal) == 2, `panel {panel.layer} seal should be two glyphs`)
	local verseLength = utf8.len(panel.verse)
	check(
		verseLength ~= nil and verseLength >= 2 and verseLength <= 5,
		`panel {panel.layer} verse should be 2-5 glyphs`
	)
	check(string.find(clientSource, `"{panel.layer}"`, 1, true) ~= nil, `client never builds layer {panel.layer}`)
	check(Art.panel(panel.layer) == panel and Art.panelForBeat(panel.beat) == panel, `lookup lost {panel.layer}`)
end
check(not panelBeats.title and not panelBeats.handoff, "the title card is not a painted panel")
check(Art.DRIFT.far < Art.DRIFT.mid and Art.DRIFT.mid < Art.DRIFT.near, "far planes must drift least")
check(Art.DRIFT.near <= 40, "parallax must stay restrained (near plane drifts at most 40px)")
local function imageWith(id: string)
	return Art.imageFor({ layer = "Palace", beat = "ink", seal = "龍宮", verse = "九百", image = id })
end
check(imageWith("") == nil and imageWith("0") == nil and imageWith("000") == nil, "empty ids keep the painting")
check(imageWith("rbxassetid://12") == nil and imageWith("https://x/1") == nil, "only bare asset ids are used")
check(imageWith("1234567") == "rbxassetid://1234567", "a bare asset id becomes a content id")
check(Art.imageFor(nil) == nil, "no panel, no image")

-- New players only, from state the server already replicates.
check(Timeline.shouldPlay({ prologueCompleted = false, onboardingStep = 0 }), "new player should see the prologue")
check(Timeline.shouldPlay({ prologueCompleted = false, onboardingStep = nil }), "missing attribute counts as new")
check(not Timeline.shouldPlay({ prologueCompleted = true, onboardingStep = 0 }), "completed prologue must skip")
check(not Timeline.shouldPlay({ prologueCompleted = false, onboardingStep = 3 }), "onboardingStep > 0 must skip")
check(not Timeline.shouldPlay({ prologueCompleted = false, onboardingStep = 999 }), "finished onboarding must skip")

print(
	`prologue: {#Timeline.Beats} beats, {cueTotal} cues ({subtitles} subtitles), {string.format(
		"%.1f",
		Timeline.TOTAL_SECONDS
	)}s, {checks} checks`
)
if #failures > 0 then
	print(`prologue: {#failures} failure(s)`)
	for _, message in failures do
		print("  " .. message)
	end
	process.exit(1)
end
print("prologue: OK")
