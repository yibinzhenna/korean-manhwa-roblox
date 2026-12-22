--[[
	Headless test of the Prestige ceremony timeline and Prestige preview (run with Lune
	from the repo root):

	  lune run tools/verify/rebirthcinematic.luau

	Shared/RebirthCinematic and RebirthPreview are pure Luau, so both are loaded straight from source.
	Cinematic: beat order, 3-6s, skippable from 1s, ReduceMotion has no wheel turn / ink / flash / counting,
	the screen never brightens faster than 3 Hz, the seal count rises to exactly the new total, hostile
	summaries are safe. Preview: seals now, record share, next milestone, restart stage and the cue agree with
	RebirthConfig for every stage. Drawing is covered by smoke.luau.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local Cinematic =
	luau.load(fs.readFile("src/ReplicatedStorage/Shared/RebirthCinematic.luau"), { debugName = "RebirthCinematic" })()
local Tree = luau.load(fs.readFile("src/ReplicatedStorage/DaoTreeConfig.luau"), { debugName = "DaoTreeConfig" })()
local function withSiblings(name: string, siblings: { [string]: any }): any
	local markers = {}
	for key in siblings do
		markers[key] = key
	end
	return luau.load(fs.readFile(`src/ReplicatedStorage/{name}.luau`), {
		debugName = name,
		environment = {
			script = { Parent = markers },
			require = function(marker: string): any
				return siblings[marker]
			end,
		},
	})()
end
local Rebirth = withSiblings("RebirthConfig", { DaoTreeConfig = Tree })
local Preview = withSiblings("RebirthPreview", { DaoTreeConfig = Tree, RebirthConfig = Rebirth })

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end
local function equal(actual: any, expected: any, what: string)
	check(actual == expected, `{what}: got "{tostring(actual)}", expected "{tostring(expected)}"`)
end
local function count(spec: any, kind: string): number
	local total = 0
	for _, beat in spec.beats do
		if beat.kind == kind then
			total += 1
		end
	end
	return total
end

-- Cinematic ---------------------------------------------------------------------------------------
local KINDS = {
	darken = true,
	ink = true,
	wheel = true,
	count = true,
	flash = true,
	record = true,
	seal = true,
	plaque = true,
	fade = true,
}
equal(Cinematic.SKIP_AFTER, 1, "skip window")
equal(Cinematic.MAX_FLASH_HZ, 3, "flash cap")
equal(Cinematic.TITLE, "PRESTIGE", "ceremony title")
local specs = 0
for _, phone in { false, true } do
	for _, still in { false, true } do
		for _, case in
			{
				{ gained = 1, record = 0, total = 1, newRecord = false },
				{ gained = 35, record = 20, total = 80, newRecord = true },
				{ gained = 107, record = 80, total = 107, newRecord = true },
				{ gained = 4, record = 0, total = 330, newRecord = false },
				{ gained = 12, record = 5, total = 40, newRecord = false },
			}
		do
			specs += 1
			local what = `{if phone then "phone" else "desktop"}{if still then " still" else ""} +{case.gained}`
			local spec = Cinematic.build({
				sealsGained = case.gained,
				recordSeals = case.record,
				daoSeals = case.total,
				count = 3,
				fromStage = 60,
				newRecord = case.newRecord,
				restartStage = 6,
				reduceMotion = still,
				phone = phone,
			})
			check(
				spec.duration >= Cinematic.MIN_SECONDS and spec.duration <= Cinematic.MAX_SECONDS,
				`{what}: lasts {spec.duration}s`
			)
			equal(spec.skipAfter, 1, `{what}: skip window`)
			check(spec.skipAfter < spec.duration, `{what}: can not be skipped before it ends`)
			equal(spec.reduceMotion, still, `{what}: reduceMotion flag`)
			local previous = -1
			for index, beat in spec.beats do
				check(KINDS[beat.kind], `{what}: unknown beat {tostring(beat.kind)}`)
				check(
					beat.t >= previous and beat.t >= 0 and beat.t <= spec.duration,
					`{what}: beat {index} out of order`
				)
				previous = beat.t
			end
			equal(spec.beats[1].kind, "darken", `{what}: first beat`)
			equal(spec.beats[#spec.beats].kind, "fade", `{what}: last beat`)
			local fade = spec.beats[#spec.beats]
			check(
				math.abs(fade.t + fade.params.seconds - spec.duration) < 1e-6,
				`{what}: the fade does not end the timeline`
			)
			for _, kind in { "darken", "count", "seal", "plaque", "fade" } do
				equal(count(spec, kind), 1, `{what}: {kind} beats`)
			end
			if still then
				for _, kind in { "ink", "wheel", "flash", "record" } do
					equal(count(spec, kind), 0, `{what}: {kind} beats under ReduceMotion`)
				end
				for _, beat in spec.beats do
					check(beat.params.slam ~= true, `{what}: the seal slams under ReduceMotion`)
					if beat.kind == "count" then
						equal(beat.params.seconds, 0, `{what}: counting time under ReduceMotion`)
					end
				end
				equal(Cinematic.countAt(spec, 0), case.total, `{what}: count shown at once`)
			else
				equal(count(spec, "wheel"), 1, `{what}: wheel beats`)
				equal(count(spec, "ink"), 1, `{what}: ink beats`)
				equal(count(spec, "record"), if case.newRecord then 1 else 0, `{what}: record beats`)
				equal(Cinematic.countAt(spec, 0), case.total - case.gained, `{what}: count at the start`)
			end
			-- Photosensitivity: never brighter more often than 3 Hz, never brighter than the cap.
			local times = Cinematic.luminanceTimes(spec)
			for index = 2, #times do
				check(
					times[index] - times[index - 1] >= 1 / Cinematic.MAX_FLASH_HZ - 1e-6,
					`{what}: flashes {times[index] - times[index - 1]}s apart`
				)
			end
			for _, beat in spec.beats do
				if beat.kind == "flash" then
					check(
						beat.params.alpha > 0 and beat.params.alpha <= Cinematic.MAX_FLASH_ALPHA,
						`{what}: flash alpha {beat.params.alpha}`
					)
				end
			end
			-- The count only rises, in whole numbers, and lands exactly on the new total.
			local last = -1
			for step = 0, math.ceil(spec.duration * 60) do
				local value = Cinematic.countAt(spec, step / 60)
				check(
					value == math.floor(value) and value >= last and value <= case.total,
					`{what}: count {value} at {step / 60}s`
				)
				last = value
			end
			equal(last, case.total, `{what}: final count`)
			equal(Cinematic.countAt(spec, spec.duration + 10), case.total, `{what}: count after the end`)
			equal(spec.seals.to, case.total, `{what}: seals.to`)
			equal(spec.seals.gained, case.gained, `{what}: seals.gained`)
			-- Text: sizes legible, lines short enough for a phone, the facts on them.
			equal(spec.title.text, "PRESTIGE", `{what}: title`)
			check(spec.title.size >= Cinematic.MIN_TITLE_PIXELS, `{what}: title size {spec.title.size}`)
			check(
				spec.text.count >= Cinematic.MIN_TEXT_PIXELS and spec.text.line >= Cinematic.MIN_TEXT_PIXELS,
				`{what}: text sizes`
			)
			check(#spec.lines >= 3 and #spec.lines <= 4, `{what}: {#spec.lines} lines`)
			for _, line in spec.lines do
				check(#line >= 6 and #line <= 40, `{what}: line "{line}" does not fit`)
			end
			-- The text sits under the ring and above the "Tap to continue" band, down to a 280px safe height.
			check(#spec.lines <= Cinematic.MAX_LINES, `{what}: more lines than labels`)
			for _, height in if phone then { 280, 320, 360, 390, 430 } else { 600, 768, 1080 } do
				local at = Cinematic.textLayout(phone, height, #spec.lines)
				check(at.center - at.ring / 2 >= 0, `{what}: the ring leaves a {height}px screen`)
				check(at.caption >= at.center + at.ring / 2, `{what}: caption overlaps the ring at {height}px`)
				check(at.count >= at.caption + at.lineHeight, `{what}: count over its caption at {height}px`)
				check(at.lines >= at.count + spec.text.count, `{what}: lines over the count at {height}px`)
				check(
					at.bottom <= height - Cinematic.HINT_BAND,
					`{what}: text ends at {at.bottom} on a {height}px screen, behind the skip hint`
				)
			end
			equal(spec.lines[1], "Prestiges completed: 3", `{what}: first line`)
			equal(
				spec.lines[2],
				`+{case.gained} Prestige Seal{if case.gained == 1 then "" else "s"}`,
				`{what}: gain line`
			)
			equal(spec.lines[#spec.lines], "Arena resumes at Stage 7", `{what}: restart line`)
			if case.newRecord then
				equal(spec.lines[3], `New record: Stage 60 (+{case.record})`, `{what}: record line`)
			end
		end
	end
end
-- Hostile summaries (the payload crosses a remote): never an error, never a count out of range.
for _, bad in { 0 / 0, math.huge, -math.huge, -5, "9", {}, false } do
	local ok, spec = pcall(
		Cinematic.build,
		{
			sealsGained = bad,
			recordSeals = bad,
			daoSeals = bad,
			count = bad,
			fromStage = bad,
			newRecord = bad,
			restartStage = bad,
			reduceMotion = bad,
			phone = bad,
		} :: any
	)
	check(ok, `build fails on {tostring(bad)}`)
	if ok then
		check(
			spec.duration >= Cinematic.MIN_SECONDS and spec.duration <= Cinematic.MAX_SECONDS,
			`{tostring(bad)}: duration`
		)
		check(spec.seals.from >= 0 and spec.seals.from <= spec.seals.to, `{tostring(bad)}: seal range`)
		for _, line in spec.lines do
			check(
				string.find(line, "nan", 1, true) == nil and string.find(line, "inf", 1, true) == nil,
				`{tostring(bad)}: line "{line}"`
			)
		end
		local okCount, value = pcall(Cinematic.countAt, spec, bad)
		check(okCount and value >= spec.seals.from and value <= spec.seals.to, `{tostring(bad)}: countAt`)
	end
end
do
	-- A summary that claims more seals gained than held, or more record seals than gained, is cut down.
	local spec = Cinematic.build({
		sealsGained = 500,
		recordSeals = 900,
		daoSeals = 40,
		count = 1,
		fromStage = 20,
		newRecord = true,
		restartStage = 0,
		reduceMotion = false,
		phone = false,
	})
	equal(spec.seals.from, 0, "over-claimed gain: start of the count")
	equal(spec.seals.gained, 40, "over-claimed gain")
	equal(spec.seals.record, 40, "over-claimed record share")
end

-- Preview -----------------------------------------------------------------------------------------
local REQUIRED = Rebirth.REQUIRED_STAGE
local previews = 0
for _, setup in
	{
		{ seals = 0, best = 0, runStart = 0, ranks = {} },
		{ seals = 30, best = 40, runStart = 0, ranks = {} },
		{ seals = 120, best = 90, runStart = 45, ranks = { dao_heart = 1, past_life = 5 } },
		{ seals = 326, best = 100, runStart = 0, ranks = {} },
		{ seals = 330, best = 100, runStart = 0, ranks = {} },
	}
do
	for cleared = 0, 140 do
		previews += 1
		local what = `{setup.seals} seals, best {setup.best}, start {setup.runStart}, stage {cleared}`
		local view = Preview.build({
			daoSeals = setup.seals,
			bestStage = setup.best,
			runStart = setup.runStart,
			ranks = setup.ranks,
			cleared = cleared,
		})
		local yield = Rebirth.sealsForRebirth(cleared, setup.best, setup.runStart)
		local now = Rebirth.sealsGranted(setup.seals, yield.total)
		equal(view.sealsNow, now, `{what}: seals now`)
		equal(view.eligible, now > 0, `{what}: eligible`)
		check(
			view.recordSeals <= view.sealsNow and view.recordSeals <= yield.record,
			`{what}: record share {view.recordSeals}`
		)
		equal(view.requiredStage, setup.runStart + REQUIRED, `{what}: required stage`)
		equal(view.restartStage, Rebirth.restartStage(setup.ranks, setup.best, cleared), `{what}: restart stage`)
		check(view.restartStage <= cleared, `{what}: restarts above the run`)
		-- Next milestone: the first later stage that pays more, and nothing earlier does.
		if view.nextStage then
			check(
				view.nextStage > cleared and view.nextSeals > view.sealsNow,
				`{what}: next milestone {view.nextStage} pays {view.nextSeals}`
			)
			equal(
				view.nextSeals,
				Rebirth.sealsGranted(
					setup.seals,
					Rebirth.sealsForRebirth(view.nextStage, setup.best, setup.runStart).total
				),
				`{what}: next milestone seals`
			)
			for stage = cleared + 1, view.nextStage - 1 do
				local earlier =
					Rebirth.sealsGranted(setup.seals, Rebirth.sealsForRebirth(stage, setup.best, setup.runStart).total)
				check(earlier <= view.sealsNow, `{what}: stage {stage} already pays more than now`)
			end
		else
			check(setup.seals + view.sealsNow >= Rebirth.MAX_DAO_SEALS, `{what}: no next milestone below the seal cap`)
		end
		-- Cue.
		if setup.seals >= Rebirth.MAX_DAO_SEALS then
			equal(view.cue, "complete", `{what}: cue`)
		elseif now <= 0 then
			equal(view.cue, "locked", `{what}: cue`)
			check(
				string.find(view.cueText, `Stage {view.requiredStage}`, 1, true),
				`{what}: locked cue "{view.cueText}"`
			)
		else
			local factor = Rebirth.getMultiplier(setup.seals + now) / Rebirth.getMultiplier(setup.seals)
			-- Good when the bonus jumps, or when no later stage can pay more (the last seals).
			local good = factor >= Preview.GOOD_BONUS_FACTOR or view.nextStage == nil
			equal(view.cue, if good then "good" else "wait", `{what}: cue`)
			if view.cue == "wait" then
				check(string.find(view.cueText, `Stage {view.nextStage}`, 1, true), `{what}: wait cue "{view.cueText}"`)
			end
			check(math.abs(view.bonusFactor - factor) < 1e-9, `{what}: bonus factor`)
		end
		check(#view.cueText >= 10 and #view.cueText <= 52, `{what}: cue "{view.cueText}" does not fit one line`)
		equal(#view.rows, #Preview.ROW_ORDER, `{what}: rows`)
		for index, row in view.rows do
			equal(row.id, Preview.ROW_ORDER[index], `{what}: row {index}`)
			check(#row.label >= 5 and #row.label <= 16, `{what}: label "{row.label}"`)
			check(#row.value >= 4 and #row.value <= 30, `{what}: value "{row.value}" does not fit`)
			check(
				string.find(row.value, "nan", 1, true) == nil and string.find(row.value, "inf", 1, true) == nil,
				`{what}: value "{row.value}"`
			)
		end
		equal(view.rows[4].value, `Stage {view.restartStage + 1}`, `{what}: restart row`)
	end
end
do
	-- The cases the PR describes.
	local view = Preview.build({ daoSeals = 30, bestStage = 40, runStart = 0, ranks = {}, cleared = 60 })
	equal(view.sealsNow, 35, "stage 60 over a record of 40: seals now")
	equal(view.recordSeals, 20, "stage 60 over a record of 40: record share")
	equal(view.cue, "good", "stage 60 over a record of 40: cue")
	equal(view.nextStage, 61, "stage 60 over a record of 40: next milestone")
	equal(view.rows[2].value, "+20 (new best: Stage 60)", "record row")
	-- A rebirth that fills the last seals is never told to climb on: nothing later pays more.
	local last = Preview.build({ daoSeals = 326, bestStage = 100, runStart = 0, ranks = {}, cleared = 40 })
	equal(last.sealsNow, 4, "326 seals at stage 40: seals now")
	equal(last.nextStage, nil, "326 seals at stage 40: next milestone")
	equal(last.cue, "good", "326 seals at stage 40: cue")
	local low = Preview.build({ daoSeals = 200, bestStage = 90, runStart = 0, ranks = {}, cleared = 12 })
	equal(low.cue, "wait", "stage 12 with 200 seals: cue")
	equal(low.rows[2].value, "None (best: Stage 90)", "record row below the record")
	for _, bad in { 0 / 0, math.huge, -3, "5", {}, false } do
		local ok, hostile =
			pcall(Preview.build, { daoSeals = bad, bestStage = bad, runStart = bad, ranks = bad, cleared = bad } :: any)
		check(
			ok and hostile.sealsNow >= 0 and hostile.restartStage >= 0 and #hostile.rows == 4,
			`preview of {tostring(bad)} is not safe`
		)
	end
end

-- The panel and the ceremony are display only: neither module may reach a remote.
for _, path in
	{
		"src/ReplicatedStorage/Shared/RebirthCinematic.luau",
		"src/ReplicatedStorage/RebirthPreview.luau",
		"src/StarterPlayer/StarterPlayerScripts/RebirthCinematicFX.luau",
	}
do
	local source = fs.readFile(path)
	check(
		string.find(source, "FireServer", 1, true) == nil and string.find(source, "InvokeServer", 1, true) == nil,
		`{path} talks to the server`
	)
	check(string.find(source, "rbxassetid", 1, true) == nil, `{path} names an asset id`)
end

if #failures > 0 then
	for index, message in failures do
		if index <= 40 then
			print(`FAIL  {message}`)
		end
	end
	print(`rebirth ceremony: {#failures} of {checks} checks failed`)
	process.exit(1)
end
print(`rebirth ceremony: {specs} timelines, {previews} previews, {checks} checks passed`)
