--!strict

--[[
	Prestige ceremony timeline and presentation data. Pure Luau (no Roblox APIs), so
	tools/verify/rebirthcinematic.luau runs it headless; StarterPlayerScripts/RebirthCinematicFX draws what
	it describes.

	Display only. The input is the summary the server sent after it granted a rebirth; nothing here is sent
	anywhere or changes what was granted.

	  build(input)            { beats = { { t, kind, params } }, duration, skipAfter, seals, lines, ... }
	  countAt(spec, t)        the Prestige Seal count on screen at `t` seconds (rises from the old total to the new)
	  luminanceTimes(spec)    when the screen brightens (flash beats), for the 3 Hz check

	Full motion (about 5.2s): darken, rift glow, ring rotation, seal count, record and Prestige title, then results and fade.
	Reduced motion (about 3.6s): darken, Prestige title, static results and fade.
]]

local RebirthCinematic = {}

export type BeatKind = "darken" | "ink" | "wheel" | "count" | "flash" | "record" | "seal" | "plaque" | "fade"

export type Beat = { t: number, kind: BeatKind, params: { [string]: any } }

export type Input = {
	sealsGained: number,
	recordSeals: number,
	-- Lifetime Prestige Seals after this Prestige.
	daoSeals: number,
	-- Prestiges completed, this one included.
	count: number,
	fromStage: number,
	newRecord: boolean,
	-- `highestCleared` the new Arena run starts with; the arena opens on the stage after it.
	restartStage: number,
	reduceMotion: boolean,
	phone: boolean,
}

export type Spec = {
	beats: { Beat },
	duration: number,
	-- A tap before this many seconds is ignored.
	skipAfter: number,
	reduceMotion: boolean,
	title: { text: string, size: number },
	text: { count: number, line: number },
	seals: { from: number, to: number, gained: number, record: number },
	newRecord: boolean,
	lines: { string },
}

RebirthCinematic.TITLE = "PRESTIGE"
-- Photosensitivity: the screen never brightens more often than this.
RebirthCinematic.MAX_FLASH_HZ = 3
RebirthCinematic.MAX_FLASH_ALPHA = 0.5
RebirthCinematic.SKIP_AFTER = 1
RebirthCinematic.MIN_SECONDS = 3
RebirthCinematic.MAX_SECONDS = 6
RebirthCinematic.MIN_TEXT_PIXELS = 15
RebirthCinematic.MIN_TITLE_PIXELS = 30
RebirthCinematic.MAX_SEALS = 1e6
RebirthCinematic.MAX_STAGE = 1e6

RebirthCinematic.TITLE_SIZE = { desktop = 56, phone = 36 }
RebirthCinematic.COUNT_SIZE = { desktop = 34, phone = 24 }
RebirthCinematic.LINE_SIZE = { desktop = 20, phone = 16 }
-- Where things sit: the ring's size and the height (share of the screen) of its centre, the gap between the
-- count and the lines, and the band at the bottom kept for the "Tap to continue" hint.
RebirthCinematic.LAYOUT = {
	desktop = { ring = 280, centerY = 0.38, gap = 14 },
	phone = { ring = 150, centerY = 0.3, gap = 6 },
}
RebirthCinematic.MAX_LINES = 4
RebirthCinematic.HINT_BAND = 34

-- Pixels from the top of the screen: where the caption starts, where the lines start, and where the last of
-- `lines` lines ends. The drawing half places everything from these, and the verifier checks they fit.
function RebirthCinematic.textLayout(
	phone: boolean,
	screenHeight: number,
	lines: number
): {
	ring: number,
	center: number,
	caption: number,
	count: number,
	lines: number,
	lineHeight: number,
	bottom: number,
}
	local size = if phone then "phone" else "desktop"
	local box = RebirthCinematic.LAYOUT[size]
	local lineHeight = RebirthCinematic.LINE_SIZE[size] + 4
	local stackHeight = lineHeight + RebirthCinematic.COUNT_SIZE[size] + 6 + box.gap + lines * lineHeight
	local lastCaption = screenHeight - RebirthCinematic.HINT_BAND - stackHeight
	local ring = math.min(box.ring, math.max(44, lastCaption - 12))
	local center = math.min(screenHeight * box.centerY, lastCaption - ring / 2 - 6)
	local caption = center + ring / 2 + 6
	local count = caption + lineHeight
	local first = count + RebirthCinematic.COUNT_SIZE[size] + 6 + box.gap
	return {
		ring = ring,
		center = center,
		caption = caption,
		count = count,
		lines = first,
		lineHeight = lineHeight,
		bottom = first + lines * lineHeight,
	}
end

local FADE_SECONDS = 0.6
local COUNT_START = 0.9
local COUNT_SECONDS = 1.8

local function finite(value: any): boolean
	return type(value) == "number" and value == value and math.abs(value) ~= math.huge
end

local function whole(value: any, maxValue: number): number
	if not finite(value) then
		return 0
	end
	return math.floor(math.clamp(value, 0, maxValue))
end

function RebirthCinematic.build(input: Input): Spec
	local phone = input.phone == true
	local still = input.reduceMotion == true
	local size = if phone then "phone" else "desktop"

	local to = whole(input.daoSeals, RebirthCinematic.MAX_SEALS)
	local gained = math.min(whole(input.sealsGained, RebirthCinematic.MAX_SEALS), to)
	local record = math.min(whole(input.recordSeals, RebirthCinematic.MAX_SEALS), gained)
	local from = to - gained
	local newRecord = input.newRecord == true and record > 0
	local fromStage = whole(input.fromStage, RebirthCinematic.MAX_STAGE)
	local restart = whole(input.restartStage, RebirthCinematic.MAX_STAGE)

	local beats: { Beat } = {}
	local function beat(t: number, kind: BeatKind, params: { [string]: any }?)
		table.insert(beats, { t = t, kind = kind, params = params or {} })
	end

	local duration: number
	if still then
		beat(0, "darken", { seconds = 0.8 })
		beat(0.5, "seal", { seconds = 0.6, slam = false })
		beat(0.5, "count", { from = to, to = to, seconds = 0 })
		beat(1.0, "plaque", { seconds = 0.5 })
		beat(3.0, "fade", { seconds = FADE_SECONDS })
		duration = 3.0 + FADE_SECONDS
	else
		beat(0, "darken", { seconds = 0.5 })
		beat(0.2, "ink", { seconds = 1.2 })
		beat(0.4, "wheel", { seconds = 2.6, turns = 1.5 })
		beat(COUNT_START, "count", { from = from, to = to, seconds = COUNT_SECONDS })
		if newRecord then
			beat(1.5, "flash", { alpha = 0.3, seconds = 0.25 })
			beat(1.5, "record", { seconds = 0.4 })
		end
		beat(3.0, "flash", { alpha = RebirthCinematic.MAX_FLASH_ALPHA, seconds = 0.3 })
		beat(3.0, "seal", { seconds = 0.3, slam = true })
		beat(3.3, "plaque", { seconds = 0.4 })
		beat(4.6, "fade", { seconds = FADE_SECONDS })
		duration = 4.6 + FADE_SECONDS
	end
	table.sort(beats, function(a: Beat, b: Beat): boolean
		return a.t < b.t
	end)

	local lines = {
		`Prestiges completed: {whole(input.count, 1e9)}`,
		`+{gained} Prestige Seal{if gained == 1 then "" else "s"}`,
	}
	if newRecord then
		table.insert(lines, `New record: Stage {fromStage} (+{record})`)
	end
	table.insert(lines, `Arena resumes at Stage {restart + 1}`)

	return {
		beats = beats,
		duration = duration,
		skipAfter = RebirthCinematic.SKIP_AFTER,
		reduceMotion = still,
		title = {
			text = RebirthCinematic.TITLE,
			size = RebirthCinematic.TITLE_SIZE[size],
		},
		text = { count = RebirthCinematic.COUNT_SIZE[size], line = RebirthCinematic.LINE_SIZE[size] },
		seals = { from = from, to = to, gained = gained, record = record },
		newRecord = newRecord,
		lines = lines,
	}
end

-- The seal count shown `t` seconds in: the old total until the count beat, then rising (fast, then settling)
-- to the new total, which it reaches exactly and never passes.
function RebirthCinematic.countAt(spec: Spec, t: number): number
	local from, to = spec.seals.from, spec.seals.to
	for _, entry in spec.beats do
		if entry.kind == "count" then
			local seconds = entry.params.seconds
			if not finite(t) or t < entry.t then
				return if seconds > 0 then from else to
			end
			if seconds <= 0 or t >= entry.t + seconds then
				return to
			end
			local alpha = (t - entry.t) / seconds
			local eased = 1 - (1 - alpha) ^ 3
			return math.min(to, from + math.floor((to - from) * eased))
		end
	end
	return to
end

-- Times at which the whole screen brightens.
function RebirthCinematic.luminanceTimes(spec: Spec): { number }
	local times: { number } = {}
	for _, entry in spec.beats do
		if entry.kind == "flash" then
			table.insert(times, entry.t)
		end
	end
	return times
end

return RebirthCinematic
