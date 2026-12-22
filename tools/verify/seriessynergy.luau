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
			local cap = if bond.id == "series_solo_leveling" then 0.28 else 0.08
			assert(table.find(roster.STAT_ORDER, stat) and bonus > 0 and bonus <= cap, `{bond.key}: {stat} bonus`)
		end
	end
end
for series in members do
	assert(seenSeries[series], `Missing bond for {series}`)
end
assert(#bonds.getProgress({}) == #bonds.Bonds + #bonds.SeriesBonds + 1, "Bonds popup row coverage")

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
	assert(
		team.baseStats[stat] == expectedBase and team.stats[stat] == expectedTotal,
		`Incorrect team totals for {stat}`
	)
end
for _, stats in team.heroStats do
	expectedCP += roster.computeCP(stats)
end
assert(team.cp == expectedCP, "Team CP omitted its boosted stats")

for _, bond in bonds.evaluate({ "ah_yu", "lin_mei", "mei_lan" }) do
	assert(bond.kind ~= "Series", "Legacy heroes activated a series bond")
end
assert(findBond(bonds.evaluate({ "ah_yu", "lin_mei", "mei_lan" }), "witness_and_keeper"), "Legacy sworn bond missing")

for _, entry in bonds.getProgress(roster.RIFT_STARTERS) do
	if entry.bond.kind == "Faction" or entry.bond.kind == "Sworn" then
		assert(entry.count == 0 and entry.activeTier == nil, `Crossover starters counted toward {entry.bond.id}`)
	end
end
local legacy = computeTeam(roster.STARTERS)
assert(legacy.cp == 9196, "Legacy starter CP changed")
assert(legacy.multipliers.ATK == 1.12 and legacy.multipliers.DEF == 1.15 and legacy.multipliers.SPD == 1.10)
assert(progress({ "lin_mei", "char_0306", "char_0505" }, "mount_hua_sword_pact").count == 1)
assert(progress({ "lin_mei", "elder_yun", "char_0306" }, "mount_hua_sword_pact").activeTier.count == 2)
assert(progress({ "lin_mei", "mei_lan", "char_0306" }, "witness_and_keeper").count == 2)
assert(progress({ yu, awakened }, "swift_pursuit").count == 1, "An awakened alias duplicated its fighting style")
assert(findBond(bonds.evaluate({ "char_0306", "char_0505" }), "celestial_arts"), "Cross-series fighting styles lost")

local alliance = bonds.RiftAlliance.id
assert(progress(roster.STARTERS, alliance).count == 0)
assert(progress({ yu, awakened, j, "char_0100", "elder_shen", "unknown" }, alliance).count == 2)
assert(not findBond(bonds.evaluate({ yu, awakened, j, "char_0100", "elder_shen" }), alliance))
local mix = { "char_0100", "char_0101", yu, "char_0201", "elder_shen" }
local lowerAlliance = assert(findBond(bonds.evaluate(mix), alliance))
assert(lowerAlliance.count == 3 and lowerAlliance.tierCount == 3 and lowerAlliance.nextCount == 5)
assert(lowerAlliance.bonus.DEF == 0.10 and lowerAlliance.bonus.ATK == nil)
local higherAlliance = assert(findBond(bonds.evaluate(roster.RIFT_STARTERS), alliance))
assert(higherAlliance.count == 5 and higherAlliance.tierCount == 5 and higherAlliance.nextCount == nil)
assert(higherAlliance.bonus.ATK == 0.12 and higherAlliance.bonus.DEF == 0.10)
local fourSeries = table.move(roster.RIFT_STARTERS, 1, 4, 1, {})
table.insert(fourSeries, "elder_shen")
local atFour = assert(findBond(bonds.evaluate(fourSeries), alliance))
assert(atFour.count == 4 and atFour.tierCount == 3 and atFour.bonus == lowerAlliance.bonus)
local fresh = computeTeam(roster.RIFT_STARTERS)
assert(math.abs(fresh.multipliers.ATK - 1.22) < 1e-9 and fresh.multipliers.DEF == 1.10)
assert(bonds.CAMPAIGN_STARTING_ENERGY == 15)

local solo = "series_solo_leveling"
local soloPair = assert(findBond(bonds.evaluate(mix), solo))
assert(soloPair.tierCount == 2 and soloPair.bonus.ATK == 0.05 and soloPair.bonus.HP == 0.15)
local sameSeries = { "char_0100", "char_0101", "char_0102", "char_0103" }
local soloFour = assert(findBond(bonds.evaluate(sameSeries), solo))
assert(
	soloFour.tierCount == 4 and soloFour.bonus.ATK == 0.28 and soloFour.bonus.HP == 0.20 and soloFour.bonus.DEF == 0.05
)
assert(progress(sameSeries, alliance).count == 1, "Mono-series allies do not gain Rift Alliance")

print(
	`seriessynergy: {#bonds.SeriesBonds} series, Rift Alliance tiers, distinct forms, preview/team math and legacy bonds OK`
)
