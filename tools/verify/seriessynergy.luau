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

local function findBond(rows: { any }, id: string): any
	for _, bond in rows do
		if bond.id == id then
			return bond
		end
	end
	return nil
end

local function progress(ids: { string }, id: string)
	for _, row in bonds.getProgress(ids) do
		if row.bond.id == id then
			return row
		end
	end
	error(`Missing bond progress for {id}`)
end

local function computeTeam(ids: { string })
	local entries = {}
	for _, id in ids do
		table.insert(entries, { heroId = id, level = 25, stars = 1 })
	end
	return bonds.computeTeam(entries)
end

local members: { [string]: { string } } = {}
for _, hero in roster.LaunchHeroes do
	local ids = members[hero.series] or {}
	members[hero.series] = ids
	table.insert(ids, hero.id)
end

local seenIds: { [string]: boolean } = {}
for _, bond in bonds.Bonds do
	seenIds[bond.id] = true
end
local seenSeries: { [string]: boolean } = {}
for _, bond in bonds.SeriesBonds do
	assert(bond.kind == "Series" and not seenIds[bond.id], `Invalid series bond {bond.id}`)
	assert(not seenSeries[bond.key], `Duplicate bond for {bond.key}`)
	seenIds[bond.id] = true
	seenSeries[bond.key] = true
	local ids = assert(members[bond.key], `Unknown series {bond.key}`)
	assert(#bond.tiers == (if #ids >= 4 then 2 else 1), `{bond.key}: tier coverage`)
	assert(bond.tiers[1].count == 2, `{bond.key}: first tier`)
	assert(progress({}, bond.id).count == 0, `{bond.key}: empty lineup`)
	assert(progress({ ids[1] }, bond.id).activeTier == nil, `{bond.key}: lone member`)
	for index, tier in bond.tiers do
		assert(tier.count == 2 * index and tier.count <= math.min(#ids, roster.TEAM_SIZE), `{bond.key}: tier threshold`)
		local lineup = table.move(ids, 1, tier.count, 1, {})
		local row = progress(lineup, bond.id)
		local active = assert(findBond(bonds.evaluate(lineup), bond.id), `{bond.key}: missing active bond`)
		local nextTier = bond.tiers[index + 1]
		assert(row.count == tier.count and row.activeTier == tier, `{bond.key}: progress tier`)
		assert(active.tierCount == tier.count and active.bonus == tier.bonus, `{bond.key}: active tier`)
		assert(active.nextCount == (nextTier and nextTier.count), `{bond.key}: next tier`)
		for stat, bonus in tier.bonus do
			assert(table.find(roster.STAT_ORDER, stat) and bonus > 0 and bonus <= 0.08, `{bond.key}: {stat} bonus`)
		end
	end
end
for series in members do
	assert(seenSeries[series], `Missing bond for {series}`)
end
assert(#bonds.getProgress({}) == #bonds.Bonds + #bonds.SeriesBonds, "Bonds popup row coverage")

local boxer = "series_the_boxer"
local yu, j = table.unpack(members["The Boxer"])
local awakened = assert(roster.getAwakening(yu)).evolved.id
assert(progress({ yu, yu, awakened, "missing_hero" }, boxer).count == 1, "Duplicate forms or unknown hero counted")
assert(not findBond(bonds.evaluate({ yu, awakened }), boxer), "Two forms activated the Boxer bond")
assert(not findBond(bonds.evaluate({ awakened, yu }), boxer), "Duplicate form count depends on slot order")
local preview = assert(findBond(bonds.evaluate({ yu, j }), boxer), "Base-ID preview missed the Boxer bond")
local lookismA, lookismB = table.unpack(members.Lookism)
local deployed = { awakened, j, lookismA, lookismB }
local team = computeTeam({ awakened, j, lookismA, lookismB, awakened, "missing_hero" })
local effective = assert(findBond(team.activeBonds, boxer), "Effective-ID team missed the Boxer bond")
assert(preview.count == effective.count and preview.bonus == effective.bonus, "Preview and effective-ID bond differ")
assert(findBond(team.activeBonds, "series_lookism"), "A mixed team omitted its second series bond")
assert(team.heroStats[awakened] and team.heroStats[j] and not team.heroStats[yu], "Team stats must use effective IDs")
local expectedCP = 0
for _, stat in roster.STAT_ORDER do
	local multiplier = 1
	for _, bond in team.activeBonds do
		multiplier += bond.bonus[stat] or 0
	end
	assert(team.multipliers[stat] == multiplier, `Team multiplier omitted a bond for {stat}`)
	local expectedBase = 0
	local expectedTotal = 0
	for _, id in deployed do
		local raw = roster.computeStats(id, 25, 1)[stat]
		local boosted = math.floor(raw * multiplier)
		assert(team.heroStats[id][stat] == boosted, `{id} did not receive its {stat} bonus`)
		expectedBase += raw
		expectedTotal += boosted
	end
	assert(team.baseStats[stat] == expectedBase and team.stats[stat] == expectedTotal, `Incorrect team totals for {stat}`)
end
for _, stats in team.heroStats do
	expectedCP += roster.computeCP(stats)
end
assert(team.cp == expectedCP, "Team CP omitted its boosted stats")

for _, bond in bonds.evaluate({ "ah_yu", "lin_mei", "mei_lan" }) do
	assert(bond.kind ~= "Series", "Legacy heroes activated a series bond")
end
assert(findBond(bonds.evaluate({ "ah_yu", "lin_mei", "mei_lan" }), "witness_and_keeper"), "Legacy sworn bond missing")

print(`seriessynergy: {#bonds.SeriesBonds} series, reachable tiers, distinct forms, preview/team math and legacy bonds OK`)
