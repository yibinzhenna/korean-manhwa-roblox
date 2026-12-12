--!strict

-- Gear set verifier (`lune run tools/verify/gearsets.luau`).
--
-- Loads GearConfig and checks the 套裝 Matched set: no bonus until every slot holds an item, the bonus follows
-- the lowest tier, it never lowers a stat, a better item never lowers the total, saved gear needs no new
-- field, and the panel shows the rule from GearConfig.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local ROOT = "src/ReplicatedStorage"

local loaded: { [string]: any } = {}
local function node(path: string): any
	return setmetatable({ __path = path }, {
		__index = function(_, key: string): any
			if key == "Parent" then
				return node((string.gsub(path, "/[^/]+$", "")))
			end
			return node(`{path}/{key}`)
		end,
	})
end
local function load(path: string): any
	if loaded[path] == nil then
		loaded[path] = luau.load(fs.readFile(`{path}.luau`), {
			debugName = path,
			environment = {
				script = node(path),
				game = {
					GetService = function(_, name: string): any
						return node(`src/{name}`)
					end,
				},
				Color3 = {
					fromRGB = function(r: number, g: number, b: number): any
						return { R = r / 255, G = g / 255, B = b / 255 }
					end,
				},
				require = function(target: any): any
					return load(target.__path)
				end,
			},
		})()
	end
	return loaded[path]
end

local GearConfig = load(`{ROOT}/GearConfig`)

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end

local SLOTS: { string } = GearConfig.SLOT_IDS
local TIERS = #GearConfig.TIER_NAMES
local STATS = { "ATK", "HP", "DEF", "SPD" }

-- Rules ------------------------------------------------------------------------------------------------

check(#GearConfig.SET_BONUS == TIERS, "SET_BONUS needs one share per item tier")
local previous = 0
for tier, share in GearConfig.SET_BONUS do
	check(share > previous, `SET_BONUS[{tier}] must be above the tier before it`)
	check(share <= 0.25, `SET_BONUS[{tier}] is over 25%: a set must not outweigh a tier of items`)
	check(GearConfig.getSetBonus(tier) == share, `getSetBonus({tier}) must be SET_BONUS[{tier}]`)
	previous = share
end
for _, junk in { 0, -1, TIERS + 1, 1.5, 0 / 0, math.huge } do
	check(GearConfig.getSetBonus(junk) == 0, `getSetBonus({junk}) must be 0`)
end
check(GearConfig.getSetTier(nil) == 0, "no gear is no set")
check(GearConfig.getSetTier({}) == 0, "empty gear is no set")

-- One item per slot and tier, so every combination can be built.
local itemAt: { [string]: { [number]: string } } = {}
for _, item in GearConfig.Items do
	itemAt[item.slot] = itemAt[item.slot] or {}
	itemAt[item.slot][item.tier] = item.id
end
for _, slotId in SLOTS do
	for tier = 1, TIERS do
		check(itemAt[slotId] and itemAt[slotId][tier] ~= nil, `slot {slotId} has no tier {tier} item`)
	end
end

-- Stats without the set, summed the way getHeroBonus did before sets.
local function plain(heroGear: any): { [string]: number }
	local total = { ATK = 0, HP = 0, DEF = 0, SPD = 0 }
	for _, slotId in SLOTS do
		local slot = heroGear[slotId]
		if slot and slot.item ~= "" then
			for stat, value in GearConfig.getItemStats(slot.item, slot.refine) do
				total[stat] += value
			end
		end
	end
	return total
end

-- Every combination of empty (0) or tier 1..TIERS per slot, at three refine levels.
local function build(tiers: { number }, refine: number): any
	local heroGear = {}
	for index, slotId in SLOTS do
		heroGear[slotId] = { item = if tiers[index] == 0 then "" else itemAt[slotId][tiers[index]], refine = refine }
	end
	return heroGear
end
local function total(bonus: { [string]: number }): number
	local sum = 0
	for _, stat in STATS do
		sum += bonus[stat]
	end
	return sum
end

assert(#SLOTS == 3, "the combination walk below assumes three slots")
for _, refine in { 0, 4, GearConfig.MAX_REFINE } do
	for a = 0, TIERS do
		for b = 0, TIERS do
			for c = 0, TIERS do
				local tiers = { a, b, c }
				local heroGear = build(tiers, refine)
				local lowest = math.min(a, b, c)
				local name = `tiers {a}/{b}/{c} +{refine}`
				check(GearConfig.getSetTier(heroGear) == lowest, `{name}: set tier must be {lowest}`)
				local base = plain(heroGear)
				local bonus = GearConfig.getHeroBonus(heroGear)
				local share = GearConfig.getSetBonus(lowest)
				for _, stat in STATS do
					local want = base[stat] + math.floor(base[stat] * share)
					check(bonus[stat] == want, `{name}: {stat} is {bonus[stat]}, expected {want}`)
					check(bonus[stat] >= base[stat], `{name}: the set lowered {stat}`)
					check(bonus[stat] == math.floor(bonus[stat]), `{name}: {stat} is not a whole number`)
				end
				if lowest == 0 then
					check(total(bonus) == total(base), `{name}: an unfilled slot must give no set bonus`)
				end
				-- Raising any one slot by a tier never lowers a stat.
				for index = 1, #SLOTS do
					if tiers[index] < TIERS then
						local better = table.clone(tiers)
						better[index] += 1
						local after = GearConfig.getHeroBonus(build(better, refine))
						check(total(after) >= total(bonus), `{name}: a better item in slot {index} lowered the total`)
					end
				end
			end
		end
	end
end

-- A partly stored hero (a missing slot table) is no set, and a set survives sanitize with no new field.
check(GearConfig.getSetTier({ weapon = { item = itemAt.weapon[4], refine = 0 } }) == 0, "one slot is no set")
do
	local stored = { spiritIron = 5, inventory = {}, heroes = { lin_mei = build({ 2, 3, 4 }, 2) } }
	local armory = GearConfig.sanitize(stored)
	local heroId = next(armory.heroes)
	check(heroId ~= nil, "sanitize dropped a geared hero")
	if heroId then
		check(GearConfig.getSetTier(armory.heroes[heroId]) == 2, "a saved set must keep its tier after sanitize")
		for key in armory.heroes[heroId] do
			check(table.find(SLOTS, key) ~= nil, `sanitize kept an unknown hero gear key {key}`)
		end
	end
	for key in armory do
		check(key == "spiritIron" or key == "inventory" or key == "heroes", `the set added a save field {key}`)
	end
end

-- Wiring -----------------------------------------------------------------------------------------------

local service = fs.readFile("src/ServerScriptService/Gear/GearService.luau")
check(
	string.find(service, "GearConfig.getHeroBonus(armory.heroes[heroId])", 1, true) ~= nil,
	"GearService must take a hero's gear stats, set included, from GearConfig.getHeroBonus"
)
local panel = fs.readFile("src/StarterPlayer/StarterPlayerScripts/GearPanel.luau")
check(string.find(panel, "GearConfig.getSetTier(", 1, true) ~= nil, "GearPanel must read the set tier from GearConfig")
check(string.find(panel, "GearConfig.getSetBonus(", 1, true) ~= nil, "GearPanel must read set shares from GearConfig")
check(string.find(panel, "GearPanel.describeSet(heroId)", 1, true) ~= nil, "GearPanel must show the set line")

local shares = {}
for tier, share in GearConfig.SET_BONUS do
	table.insert(shares, `{GearConfig.TIER_NAMES[tier]} +{math.floor(share * 100 + 0.5)}%`)
end
print(`gearsets: {table.concat(shares, ", ")} gear stats, {checks} checks`)
if #failures > 0 then
	for index = 1, math.min(#failures, 25) do
		print(`  {failures[index]}`)
	end
	print(`gearsets: {#failures} problem(s)`)
	process.exit(1)
end
print("gearsets: OK")
