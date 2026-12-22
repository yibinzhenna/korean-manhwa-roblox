--[[
	Headless test of the prologue cinematic's state machine (run with Lune from the repo root):

	  lune run tools/verify/prologue.luau

	Shared/PrologueTimeline is pure Luau (no Roblox APIs), so it is loaded straight from source. Checks the
	artwork, cue timing, runtime, text windows, and reduced motion,
	skipping, the 1s hold-to-skip gate and the new-players-only rule. Drawing is covered by smoke.luau.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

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

local EXPECTED_BEATS = { "last_train", "fracture", "title", "handoff" }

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
	Timeline.TOTAL_SECONDS >= 10 and Timeline.TOTAL_SECONDS <= 15,
	`runtime {Timeline.TOTAL_SECONDS}s is outside 10-15s`
)
check(Timeline.TITLE_MAIN == "MANHWA" and Timeline.TITLE_SERIES == "RIFT TOWER", "English series title changed")
check(Timeline.HOLD_SECONDS == 1, "hold-to-skip must take 1s")

local cueTotal, subtitles, shakes = 0, 0, 0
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
			check(cue.speaker == "Gun Park", `{beat.id}: Gun Park should guide the player`)
			check(#cue.text <= 90, `{beat.id}: subtitle over 90 characters: {cue.text}`)
			check(
				string.find(cue.text, "[^ -~]") == nil
					and (cue.speaker == nil or string.find(cue.speaker, "[^ -~]") == nil),
				`{beat.id}: prologue cue copy should be plain English`
			)
			check((cue.hold or 0) >= 2, `{beat.id}: subtitle held under 2s`)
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
check(shakes == 0, "the cinematic uses no shaking cues")
check(subtitles == 3, "each of the three shots needs one line of dialogue")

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

-- Each caption has its own window. The title receives its own beat and clears before handoff.
for _, beat in Timeline.Beats do
	local busyUntil = 0
	for _, cue in beat.cues do
		if cue.kind == "subtitle" then
			check(cue.at >= busyUntil - 1e-6, `{beat.id}: captions overlap`)
			busyUntil = cue.at + cue.hold + Timeline.SUBTITLE_FADE
			check(
				busyUntil <= beat.duration - Timeline.SHOT_FADE + 1e-6,
				`{beat.id}: dialogue extends into the transition`
			)
		end
	end
end

local titleBeat, handoffBeat = Timeline.Beats[3], Timeline.Beats[4]
local titleCues: { [string]: number } = {}
local dialogueEnd = 0
for _, cue in titleBeat.cues do
	if cue.kind == "fx" then
		titleCues[cue.name] = cue.at
	elseif cue.kind == "subtitle" then
		dialogueEnd = cue.at + cue.hold + Timeline.SUBTITLE_FADE
	end
end
local inAt, outAt = titleCues.titleIn, titleCues.titleOut
check(inAt and outAt, "title has independent show and clear cues")
if inAt and outAt then
	check(dialogueEnd <= inAt, "the title follows the last line of dialogue")
	check(outAt - inAt >= 2.5, "the title must hold long enough to read")
	check(outAt + Timeline.TITLE_FADE <= titleBeat.duration, "title fade ends before handoff")
end
check(#handoffBeat.cues == 0, "the covered handoff adds no sound or text")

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
Timeline.step(skipping, 4)
check(Timeline.currentBeat(skipping).id == "fracture", "4s in should be the fracture beat")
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

-- All three compositions build without assets. Their individual instance counts stay bounded.
local Art = luau.load(fs.readFile("src/ReplicatedStorage/Shared/PrologueArt.luau"), {
	debugName = "PrologueArt",
	environment = {
		Color3 = roblox.Color3,
		ColorSequence = roblox.ColorSequence,
		Enum = roblox.Enum,
		Instance = roblox.Instance,
		UDim2 = roblox.UDim2,
		Vector2 = roblox.Vector2,
	},
})()
local stage = roblox.Instance.new("Frame")
local artNames = {
	last_train = "SubwayPlatform",
	fracture = "BlueRift",
	title = "TowerRises",
}
local uploadedArt = {
	SubwayPlatform = "rbxassetid://119093199241867",
	BlueRift = "rbxassetid://72551095498258",
	TowerRises = "rbxassetid://95637097707784",
}
for beat, name in artNames do
	check(Art.Beats[beat] == name, `{beat}: missing illustration`)
	local uploaded = Art.draw(stage, name)
	local image = uploaded:FindFirstChild("UploadedArt")
	check(image and image.Image == uploadedArt[name], `{beat}: draws the matching uploaded illustration`)
	uploaded:Destroy()
	Art.ASSET_IDS[name] = ""
	local panel = Art.draw(stage, name)
	check(panel.Name == name and panel.Parent == stage, `{beat}: art is mounted as one panel`)
	local count = #panel:GetDescendants()
	check(count >= 12 and count < 180, `{beat}: {count} descendants is outside the composition budget`)
	check(panel:FindFirstChild("UploadedArt") == nil, `{beat}: empty slot uses the built-in art`)
	panel:Destroy()
end
check(Art.Beats.handoff == nil and #stage:GetChildren() == 0, "the handoff can clear all artwork")
Art.ASSET_IDS.SubwayPlatform = "rbxassetid://123456789"
local custom = Art.draw(stage, "SubwayPlatform")
local image = custom:FindFirstChild("UploadedArt")
check(image and image.Image == "rbxassetid://123456789", "a configured asset overlays the fallback")
custom:Destroy()
Art.ASSET_IDS.SubwayPlatform = "https://example.com/no"
custom = Art.draw(stage, "SubwayPlatform")
check(custom:FindFirstChild("UploadedArt") == nil, "unsupported asset URLs keep the fallback")
custom:Destroy()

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
