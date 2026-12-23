--!strict

local fs = require("@lune/fs")
local luau = require("@lune/luau")

local ROOT = "src/ReplicatedStorage"
local loaded: { [string]: any } = {}

local function node(path: string): any
	return setmetatable({ path = path }, {
		__index = function(_, key: string): any
			if key == "Parent" then
				return node((string.gsub(path, "/[^/]+$", "")))
			end
			return node(`{path}/{key}`)
		end,
	})
end

local function load(path: string): any
	if not loaded[path] then
		loaded[path] = luau.load(fs.readFile(`{path}.luau`), {
			debugName = path,
			environment = {
				script = node(path),
				game = {
					GetService = function(_, name: string): any
						assert(name == "ReplicatedStorage", name)
						return node(ROOT)
					end,
				},
				Color3 = {
					fromRGB = function(r: number, g: number, b: number): any
						return { R = r / 255, G = g / 255, B = b / 255 }
					end,
				},
				require = function(target: any): any
					return load(target.path)
				end,
			},
		})()
	end
	return loaded[path]
end

local roster = load(`{ROOT}/HeroRoster`)
local bonds = load(`{ROOT}/BondConfig`)
local formation = load(`{ROOT}/Shared/FormationConfig`)
local previewer = load(`{ROOT}/Shared/LineupPreview`)
local ids = roster.RIFT_STARTERS
local size = roster.TEAM_SIZE
local base = "char_0600"
for _, hero in roster.LaunchHeroes do
	if hero.series == "The Boxer" and roster.getAwakening(hero.id) then
		base = hero.id
		break
	end
end
local evolved = assert(roster.getAwakening(base)).evolved.id

local function team(...: string): { string }
	local slots = table.create(size, "")
	for index, id in { ... } do
		slots[index] = id
	end
	return slots
end

local function equal(a: { string }, b: { string }): boolean
	for index = 1, size do
		if a[index] ~= b[index] then
			return false
		end
	end
	return true
end

local function snapshot(index: number, slots: { string }): any
	local heroes: { [string]: any } = {}
	for _, hero in roster.LaunchHeroes do
		heroes[hero.id] = table.freeze({ level = 18 + #hero.id, stars = 1 })
	end
	heroes[evolved] = table.freeze({ level = 31, stars = 2 })
	local teams = { team(ids[1]), team(ids[2]), team(ids[3]), team(ids[4]) }
	teams[index] = table.clone(slots)
	for _, lineup in teams do
		table.freeze(lineup)
	end
	return table.freeze({
		teams = table.freeze(teams),
		activeTeam = index,
		heroes = table.freeze(heroes),
		awakened = table.freeze({ [base] = true }),
	})
end

type Action = { kind: string, heroId: string?, slot: number? }

-- Return the actual slots even when the server ignores the action.
local function serverResult(snap: any, action: Action): { string }
	local slots = table.clone(snap.teams[snap.activeTeam]) :: { string }
	local slot = action.slot
	if slot and (slot ~= math.floor(slot) or slot < 1 or slot > size) then
		return slots
	end
	if action.kind == "remove" then
		if slot then
			slots[slot] = ""
		end
		return slots
	end
	local id = action.heroId
	if not id or not snap.heroes[id] then
		return slots
	end
	for at = 1, size do
		if slots[at] == id then
			if slot and slot ~= at then
				slots[at], slots[slot] = slots[slot], slots[at]
			end
			return slots
		end
	end
	if not slot then
		for at = 1, size do
			if slots[at] == "" then
				slot = at
				break
			end
		end
	end
	if slot then
		slots[slot] = id
	end
	return slots
end

local function teamResult(snap: any, slots: { string }): any
	local levels, entries = {}, {}
	for _, state in snap.heroes do
		table.insert(levels, state.level)
	end
	local passed = roster.getPassedLevel(levels)
	for _, id in slots do
		local state = snap.heroes[id]
		if state then
			local path = roster.getAwakening(id)
			table.insert(entries, {
				heroId = if snap.awakened[id] and path then path.evolved.id else id,
				level = math.max(state.level, passed),
				stars = state.stars,
			})
		end
	end
	return bonds.computeTeam(entries)
end

local function byId(rows: { any }): { [string]: any }
	local result = {}
	for _, row in rows do
		assert(not result[row.id], `Duplicate bond {row.id}`)
		result[row.id] = row
	end
	return result
end

local cases = 0
local function check(snap: any, action: Action)
	local before = snap.teams[snap.activeTeam]
	local expected = serverResult(snap, action)
	local preview = previewer.forAction(snap, table.freeze(action))
	local changed = not equal(before, expected)
	assert(preview.teamIndex == snap.activeTeam and equal(preview.before, before))
	assert(equal(preview.after, expected) and preview.available == changed, "Slot parity")
	assert(changed or preview.reason, "No reason for unchanged lineup")
	assert(previewer.matches(preview, snapshot(snap.activeTeam, expected)) == changed, "Applied snapshot comparison")

	local old, new = teamResult(snap, before), teamResult(snap, expected)
	assert(preview.cpBefore == old.cp and preview.cpAfter == new.cp, "Bond-adjusted CP parity")
	local oldBonds, newBonds, actual = byId(old.activeBonds), byId(new.activeBonds), byId(preview.bonds)
	for id, previous in oldBonds do
		local nextBond = newBonds[id]
		local delta = actual[id]
		if not nextBond then
			assert(
				delta
					and delta.change == "lost"
					and delta.before == bonds.describeBonus(previous.bonus)
					and not delta.after,
				id
			)
			actual[id] = nil
		elseif previous.tierCount ~= nextBond.tierCount then
			local direction = if previous.tierCount < nextBond.tierCount then "upgraded" else "downgraded"
			assert(delta and delta.change == direction and delta.name == nextBond.name, id)
			assert(
				delta.before == bonds.describeBonus(previous.bonus)
					and delta.after == bonds.describeBonus(nextBond.bonus),
				id
			)
			actual[id] = nil
		end
	end
	for id, nextBond in newBonds do
		if not oldBonds[id] then
			local delta = actual[id]
			assert(
				delta
					and delta.change == "gained"
					and not delta.before
					and delta.after == bonds.describeBonus(nextBond.bonus),
				id
			)
			actual[id] = nil
		end
	end
	assert(next(actual) == nil, "Unexpected bond change")

	local function line(slot: number?): string?
		return if not slot then nil elseif slot <= formation.FRONT_SLOTS then "front" else "back"
	end
	local seen = {}
	for _, position in preview.positions do
		local id = position.heroId
		local from, to = table.find(before, id), table.find(expected, id)
		assert(not seen[id] and from ~= to and id ~= "")
		assert(
			position.from == from
				and position.to == to
				and position.fromLine == line(from)
				and position.toLine == line(to)
		)
		seen[id] = true
	end
	for _, lineup in { before, expected } do
		for _, id in lineup do
			if id ~= "" then
				assert((seen[id] == true) == (table.find(before, id) ~= table.find(expected, id)), id)
			end
		end
	end
	cases += 1
end

local solo = team("char_0100", "char_0101", "char_0102", "char_0103")
local lineups = {
	team(),
	team("", ids[1], "", ids[2]),
	team(table.unpack(ids)),
	team(base, evolved, ids[1], "", ids[2]),
	solo,
}
for index = 1, roster.TEAM_COUNT do
	for _, slots in lineups do
		local snap = snapshot(index, slots)
		for _, id in { ids[1], ids[3], ids[5], base, evolved, "missing_hero", "elder_shen", "char_0103" } do
			check(snap, { kind = "deploy", heroId = id })
			for _, slot in { 0, 1, 2, 3, 4, 5, 6, 2.5 } do
				check(snap, { kind = "deploy", heroId = id, slot = slot })
			end
		end
		for slot = 0, size + 1 do
			check(snap, { kind = "remove", slot = slot })
		end
	end
end

local function allianceUpgrade(count: number, change: string, expected: string)
	local snap = snapshot(1, team(table.unpack(ids, 1, count)))
	local preview = previewer.forHero(snap, ids[count + 1])
	local alliance = byId(preview.bonds)[bonds.RiftAlliance.id]
	assert(alliance and alliance.change == change and alliance.after == expected)
	assert(table.concat(previewer.describe(preview), "\n"):find(expected, 1, true))
end
allianceUpgrade(2, "gained", "+10% DEF")
allianceUpgrade(4, "upgraded", "+12% ATK, +10% DEF")

local full = team(table.unpack(ids))
local empty = team()
local function unavailable(preview: any, unchanged: { string })
	assert(not preview.available and #preview.reason > 0 and equal(preview.after, unchanged))
end
unavailable(previewer.forHero(nil, ids[1]), {})
unavailable(previewer.forHero({ teams = {}, heroes = {}, activeTeam = 1 }, ids[1]), {})
unavailable(previewer.forHero(snapshot(1, empty), "elder_shen"), empty)
unavailable(previewer.forHero(snapshot(1, empty), "missing_hero"), empty)
unavailable(previewer.forHero(snapshot(1, full), "char_0101"), full)
unavailable(previewer.forRemove(snapshot(1, full), 1.5), full)
unavailable(previewer.forRemove(snapshot(1, empty), 1), empty)
unavailable(previewer.forAction(snapshot(1, full), { kind = "deploy", heroId = ids[1] }), full)
assert(previewer.forHero(snapshot(1, full), ids[1]).action.kind == "remove")

local initial = snapshot(3, empty)
local first = previewer.forHero(initial, ids[1])
local second = previewer.forHero(initial, ids[2])
local serial, state = previewer.begin(table.freeze({ serial = 0, entries = table.freeze({}) }), initial, first)
assert(serial == 1 and #state.entries == 1)
table.freeze(state.entries)
local newer, both = previewer.begin(state, initial, second)
assert(newer == 2 and #both.entries == 1 and #state.entries == 1 and state.entries[1].serial == serial)

local function reconcile(pending: any, snap: any, resolved: number?, stillPending: boolean, rejected: boolean?): any
	local result = previewer.reconcile(pending, snap, rejected)
	assert(#result.resolved == (if resolved then 1 else 0))
	assert(not resolved or result.resolved[1].serial == resolved)
	assert(#result.stillPending.entries == (if stillPending then 1 else 0))
	return result.stillPending
end
local firstReply = snapshot(3, first.after)
local secondReply = snapshot(3, second.after)
local waiting = reconcile(both, initial, nil, true)
waiting = reconcile(waiting, firstReply, nil, true)
reconcile(waiting, secondReply, newer, false)
local finished = reconcile(both, secondReply, newer, false)
reconcile(finished, firstReply, nil, false)
reconcile(both, snapshot(3, team(ids[3])), nil, false)
reconcile(state, initial, nil, false, true)
reconcile(state, nil, nil, false)
reconcile(state, { teams = {}, activeTeam = 3 }, nil, false)
local switched = table.clone(initial)
switched.activeTeam = 4
local stale = reconcile(state, switched, nil, false)
reconcile(stale, firstReply, nil, false)
local switchedApplied = table.clone(firstReply)
switchedApplied.activeTeam = 4
reconcile(state, switchedApplied, serial, false)

local helper = fs.readFile(`{ROOT}/Shared/LineupPreview.luau`)
local ui = fs.readFile("src/StarterPlayer/StarterPlayerScripts/HeroesLineupUI.client.luau")
luau.load(ui, { debugName = "HeroesLineupUI" })
assert(helper:find("BondConfig.computeTeam", 1, true))
assert(ui:find("require(ReplicatedStorage.Shared.LineupPreview)", 1, true))
assert(ui:find('Name = "LineupChangePreview"', 1, true))
local sync = assert(ui:find("syncRemote.OnClientEvent:Connect", 1, true))
assert(ui:find("LineupPreview.reconcile", sync, true))

local additions = { helper }
for _, name in { "function PreviewUI.clear", "PreviewUI.lineupStrip = " } do
	local start = assert(ui:find(name, 1, true))
	local ending = assert(
		ui:find(
			if name == "function PreviewUI.clear" then "local function setView" else "local rightPanel",
			start,
			true
		)
	)
	table.insert(additions, ui:sub(start, ending - 1))
end
for _, source in additions do
	for _, literal in { "distinctSeries", "0.10", "0.12", "murim", "hanzi", "squad level", "spoils" } do
		assert(not source:lower():find(literal:lower(), 1, true), `Unexpected preview source text: {literal}`)
	end
	for _, codepoint in utf8.codes(source) do
		assert(codepoint < 0x2E80 or codepoint > 0x9FFF, "CJK character in preview source")
		assert(codepoint < 0x20000 or codepoint > 0x323AF, "CJK character in preview source")
	end
end

local function checkCrew(path: string)
	for _, name in fs.readDir(path) do
		local child = `{path}/{name}`
		if fs.isDir(child) then
			checkCrew(child)
		elseif name:match("^Crew") then
			assert(not fs.readFile(child):find("LineupPreview", 1, true), child)
		end
	end
end
checkCrew("src")

print(`lineuppreview: PASS ({cases} server parity cases, bond tiers, unavailable lineups, late replies and UI guards)`)
