--!strict

local BondConfig = require(script.Parent.Parent.BondConfig)
local HeroRoster = require(script.Parent.Parent.HeroRoster)
local FormationConfig = require(script.Parent.FormationConfig)
local HeroLineupRemotes = require(script.Parent.Parent.HeroLineupRemotes)

export type Snapshot = HeroLineupRemotes.Snapshot

export type Action = { kind: "deploy" | "remove", heroId: string?, slot: number? }
type Line = "front" | "back"
export type PositionChange = {
	heroId: string,
	name: string,
	role: string,
	from: number?,
	to: number?,
	fromLine: Line?,
	toLine: Line?,
}
export type BondChange = {
	id: string,
	name: string,
	kind: BondConfig.BondKind,
	change: "gained" | "lost" | "upgraded" | "downgraded",
	before: string?,
	after: string?,
}
export type Preview = {
	available: boolean,
	reason: string?,
	teamIndex: number,
	action: Action,
	before: { string },
	after: { string },
	bonds: { BondChange },
	positions: { PositionChange },
	-- Bond-adjusted CP before account and formation bonuses.
	cpBefore: number,
	cpAfter: number,
}
export type Pending = {
	teamIndex: number,
	expected: { string },
	serial: number,
	before: { string },
	superseded: { { string } },
}
export type PendingState = { serial: number, entries: { Pending } }

local LineupPreview = {}
local TEAM_SIZE = HeroRoster.TEAM_SIZE

local function validSlot(slot: number?): boolean
	return slot ~= nil and slot >= 1 and slot <= TEAM_SIZE and slot == math.floor(slot)
end

local function readTeam(snapshot: Snapshot?, index: number): { string }?
	if not snapshot or index < 1 or index > HeroRoster.TEAM_COUNT then
		return nil
	end
	local team = snapshot.teams[index]
	for slot = 1, TEAM_SIZE do
		if not team or type(team[slot]) ~= "string" then
			return nil
		end
	end
	return team
end

function LineupPreview.hasActiveTeam(snapshot: Snapshot?): boolean
	return snapshot ~= nil and readTeam(snapshot, snapshot.activeTeam) ~= nil
end

local function sameTeam(a: { string }?, b: { string }): boolean
	if not a then
		return false
	end
	for slot = 1, TEAM_SIZE do
		if a[slot] ~= b[slot] then
			return false
		end
	end
	return true
end

function LineupPreview.simulate(team: { string }, action: Action, owned: { [string]: any }?): ({ string }?, string?)
	local slot = action.slot
	if (slot ~= nil or action.kind == "remove") and not validSlot(slot) then
		return nil, "Invalid slot"
	end
	local after = table.clone(team)
	if action.kind == "remove" then
		local target = slot :: number
		if team[target] == "" then
			return nil, "Slot is empty"
		end
		after[target] = ""
		return after
	end
	local heroId = action.heroId
	if not heroId or not HeroRoster.getHero(heroId) then
		return nil, "Unknown hero"
	end
	if owned and not owned[heroId] then
		return nil, "Hero is not owned"
	end
	local current = table.find(team, heroId)
	if current then
		if not slot or slot == current then
			return nil, "Already in team"
		end
		after[current], after[slot] = team[slot], team[current]
	else
		local target = slot or table.find(team, "")
		if not target then
			return nil, "Lineup is full. Remove a hero first."
		end
		after[target] = heroId
	end
	return after
end

local function displayHero(snapshot: Snapshot, id: string): HeroRoster.Hero?
	local path = if snapshot.awakened and snapshot.awakened[id] then HeroRoster.getAwakening(id) else nil
	return if path then path.evolved else HeroRoster.getHero(id)
end

local function teamResult(snapshot: Snapshot, team: { string }, passed: number): BondConfig.TeamResult
	local entries: { BondConfig.LineupEntry } = {}
	for _, id in team do
		local state = snapshot.heroes[id]
		local hero = if state then displayHero(snapshot, id) else nil
		if state and hero then
			table.insert(entries, {
				heroId = hero.id,
				level = math.max(state.level, passed),
				stars = state.stars,
				ascension = state.ascension,
			})
		end
	end
	return BondConfig.computeTeam(entries)
end

local function bondChanges(before: { BondConfig.ActiveBond }, after: { BondConfig.ActiveBond }): { BondChange }
	local oldById: { [string]: BondConfig.ActiveBond } = {}
	local newById: { [string]: BondConfig.ActiveBond } = {}
	local changes: { BondChange } = {}
	for _, old in before do
		oldById[old.id] = old
	end
	for _, new in after do
		newById[new.id] = new
		local old = oldById[new.id]
		if not old or old.tierCount ~= new.tierCount then
			table.insert(changes, {
				id = new.id,
				name = new.name,
				kind = new.kind,
				change = if not old then "gained" elseif new.tierCount > old.tierCount then "upgraded" else "downgraded",
				before = if old then BondConfig.describeBonus(old.bonus) else nil,
				after = BondConfig.describeBonus(new.bonus),
			})
		end
	end
	for _, old in before do
		if not newById[old.id] then
			table.insert(changes, {
				id = old.id,
				name = old.name,
				kind = old.kind,
				change = "lost",
				before = BondConfig.describeBonus(old.bonus),
			})
		end
	end
	return changes
end

local function line(slot: number?): Line?
	if slot then
		return if slot <= FormationConfig.FRONT_SLOTS then "front" else "back"
	end
	return nil
end

local function positionChanges(snapshot: Snapshot, before: { string }, after: { string }): { PositionChange }
	local changes: { PositionChange } = {}
	local function add(id: string, from: number?, to: number?)
		local hero = displayHero(snapshot, id)
		if hero then
			table.insert(changes, {
				heroId = id,
				name = hero.name,
				role = hero.roles,
				from = from,
				to = to,
				fromLine = line(from),
				toLine = line(to),
			})
		end
	end
	for slot, id in before do
		if id ~= "" then
			local target = table.find(after, id)
			if target ~= slot then
				add(id, slot, target)
			end
		end
	end
	for slot, id in after do
		if id ~= "" and not table.find(before, id) then
			add(id, nil, slot)
		end
	end
	return changes
end

function LineupPreview.forAction(snapshot: Snapshot?, action: Action): Preview
	local index = if snapshot then snapshot.activeTeam else 0
	local team = readTeam(snapshot, index)
	local before = if team then table.clone(team) else {}
	local preview: Preview = {
		available = false,
		reason = "Lineup unavailable",
		teamIndex = index,
		action = table.clone(action),
		before = before,
		after = table.clone(before),
		bonds = {},
		positions = {},
		cpBefore = 0,
		cpAfter = 0,
	}
	if not snapshot or not team then
		return preview
	end
	local after, reason = LineupPreview.simulate(before, action, snapshot.heroes)
	local levels: { number } = {}
	for _, state in snapshot.heroes do
		table.insert(levels, state.level)
	end
	local passed = HeroRoster.getPassedLevel(levels)
	local oldResult = teamResult(snapshot, before, passed)
	preview.cpBefore = oldResult.cp
	preview.cpAfter = oldResult.cp
	preview.reason = reason
	if after then
		local newResult = teamResult(snapshot, after, passed)
		preview.available = true
		preview.after = after
		preview.cpAfter = newResult.cp
		preview.bonds = bondChanges(oldResult.activeBonds, newResult.activeBonds)
		preview.positions = positionChanges(snapshot, before, after)
	end
	return preview
end

function LineupPreview.forHero(snapshot: Snapshot?, heroId: string, targetSlot: number?): Preview
	local team = if snapshot then readTeam(snapshot, snapshot.activeTeam) else nil
	local slot = if team then table.find(team, heroId) else nil
	if slot and targetSlot == nil and snapshot and snapshot.heroes[heroId] and HeroRoster.getHero(heroId) then
		return LineupPreview.forRemove(snapshot, slot)
	end
	return LineupPreview.forAction(snapshot, { kind = "deploy", heroId = heroId, slot = targetSlot })
end

function LineupPreview.forRemove(snapshot: Snapshot?, slot: number): Preview
	return LineupPreview.forAction(snapshot, { kind = "remove", slot = slot })
end

function LineupPreview.describe(preview: Preview): { string }
	if not preview.available then
		return { preview.reason or "Lineup unavailable" }
	end
	local moves = {}
	for _, pos in preview.positions do
		if pos.from and pos.to then
			table.insert(moves, `Move {pos.name} to slot {pos.to} ({pos.toLine} line)`)
		elseif pos.from then
			table.insert(moves, `Remove {pos.name} from slot {pos.from} ({pos.fromLine} line)`)
		elseif pos.to then
			table.insert(moves, `Deploy {pos.name} to slot {pos.to} ({pos.toLine} line)`)
		end
	end
	local lines = { table.concat(moves, " / ") }
	-- Put series and alliance changes first in the compact display.
	for _, bond in preview.bonds do
		if bond.kind == "Series" or bond.kind == "Alliance" then
			local text = if bond.change == "gained"
				then `gained {bond.after}`
				elseif bond.change == "lost" then "lost"
				else `{bond.before} -> {bond.after}`
			table.insert(lines, `{bond.name}: {text}`)
		end
	end
	if #lines == 1 then
		table.insert(lines, "No series bond changes")
	end
	return lines
end

function LineupPreview.matches(preview: Preview, snapshot: Snapshot?): boolean
	return preview.available and sameTeam(readTeam(snapshot, preview.teamIndex), preview.after)
end

function LineupPreview.begin(state: PendingState, snapshot: Snapshot?, preview: Preview): (number?, PendingState)
	if
		not preview.available
		or not snapshot
		or snapshot.activeTeam ~= preview.teamIndex
		or not sameTeam(readTeam(snapshot, preview.teamIndex), preview.before)
	then
		return nil, state
	end
	local serial = state.serial + 1
	local entries: { Pending } = {}
	local superseded: { { string } } = {}
	for _, pending in state.entries do
		if pending.teamIndex == preview.teamIndex then
			superseded = table.clone(pending.superseded)
			table.insert(superseded, pending.expected)
		else
			table.insert(entries, pending)
		end
	end
	table.insert(entries, {
		teamIndex = preview.teamIndex,
		serial = serial,
		before = table.clone(preview.before),
		expected = table.clone(preview.after),
		superseded = superseded,
	})
	return serial, { serial = serial, entries = entries }
end

function LineupPreview.reconcile(
	state: PendingState,
	snapshot: Snapshot?,
	rejected: boolean?
): {
	resolved: { Pending },
	stillPending: PendingState,
}
	local resolved: { Pending } = {}
	local remaining: { Pending } = {}
	for _, pending in state.entries do
		local team = readTeam(snapshot, pending.teamIndex)
		if sameTeam(team, pending.expected) then
			table.insert(resolved, pending)
		elseif team and snapshot and snapshot.activeTeam == pending.teamIndex and not rejected then
			-- Unrelated syncs can echo the starting team or an earlier request's result.
			local waiting = sameTeam(team, pending.before)
			for _, expected in pending.superseded do
				waiting = waiting or sameTeam(team, expected)
			end
			if waiting then
				table.insert(remaining, pending)
			end
		end
	end
	return { resolved = resolved, stillPending = { serial = state.serial, entries = remaining } }
end

return LineupPreview
