--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BattleConfig = require(ReplicatedStorage.BattleConfig)
local CrewDefenseSnapshot = require(script.Parent.CrewDefenseSnapshot)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local Techniques = require(ReplicatedStorage.Shared.Techniques)

local CrewBattleRules = {
	RULES_VERSION = 1,
	MAX_ROUNDS = 15,
	SEED_MIN = 1,
	SEED_MAX = 2147483646,
	RNG_MULTIPLIER = 16807,
	RNG_MODULUS = 2147483647,
	HERO_PASSIVES_ENABLED = false,
	PINNED_CORE_REVISION = "4619e976",
}

function CrewBattleRules.isSupportedRulesVersion(version: unknown): boolean
	return version == CrewBattleRules.RULES_VERSION
end

function CrewBattleRules.isValidSeed(seed: unknown): boolean
	return type(seed) == "number"
		and seed >= CrewBattleRules.SEED_MIN
		and seed <= CrewBattleRules.SEED_MAX
		and seed % 1 == 0
end

function CrewBattleRules.createRng(seed: unknown): ((() -> number)?, string?)
	if not CrewBattleRules.isValidSeed(seed) then
		return nil, "invalidSeed"
	end
	local state = seed :: number
	return function()
		state = (state * CrewBattleRules.RNG_MULTIPLIER) % CrewBattleRules.RNG_MODULUS
		return (state - 1) / CrewBattleRules.SEED_MAX
	end
end

function CrewBattleRules.newRng(seed: number): () -> number
	local rng, err = CrewBattleRules.createRng(seed)
	return assert(rng, err)
end

type CoreFields = { [string]: unknown }
type CoreInputs = { [string]: CoreFields }

local function encode(value: unknown, chunks: { string })
	if type(value) == "table" then
		local fields = value :: CoreFields
		local keys = {}
		for key in fields do
			table.insert(keys, key)
		end
		table.sort(keys)
		table.insert(chunks, "{")
		for _, key in keys do
			encode(key, chunks)
			encode(fields[key], chunks)
		end
		table.insert(chunks, "}")
	elseif type(value) == "string" then
		table.insert(chunks, string.format("s%d:%s", #value, value))
	elseif type(value) == "number" then
		table.insert(chunks, string.format("n%.17g;", value))
	elseif type(value) == "boolean" then
		table.insert(chunks, if value then "t" else "f")
	else
		error("Invalid core revision field")
	end
end

-- Overrides replace fields in a fresh copy of the inputs for balance checks.
function CrewBattleRules.computeCoreRevision(overrides: CoreInputs?): string
	local identities: CoreFields = {}
	local heroTechniques: CoreFields = {}
	for _, hero in HeroRoster.Heroes do
		identities[hero.id] = hero.awakensFrom or false
		heroTechniques[hero.id] = Techniques.get(hero.id, false) or false
	end
	local inputs: CoreInputs = {
		CrewBattleRules = {
			RULES_VERSION = CrewBattleRules.RULES_VERSION,
			MAX_ROUNDS = CrewBattleRules.MAX_ROUNDS,
			SEED_MIN = CrewBattleRules.SEED_MIN,
			SEED_MAX = CrewBattleRules.SEED_MAX,
			RNG_MULTIPLIER = CrewBattleRules.RNG_MULTIPLIER,
			RNG_MODULUS = CrewBattleRules.RNG_MODULUS,
			HERO_PASSIVES_ENABLED = CrewBattleRules.HERO_PASSIVES_ENABLED,
		},
		CrewDefenseSnapshot = {
			SCHEMA_VERSION = CrewDefenseSnapshot.SCHEMA_VERSION,
			RULES_VERSION = CrewDefenseSnapshot.RULES_VERSION,
			SQUAD_LEVEL = CrewDefenseSnapshot.SQUAD_LEVEL,
		},
		BattleConfig = {
			MAX_SQUAD = BattleConfig.MAX_SQUAD,
			MAX_TEMPLATE_STAT = BattleConfig.MAX_TEMPLATE_STAT,
			CRIT_CHANCE = BattleConfig.CRIT_CHANCE,
			CRIT_MULTIPLIER = BattleConfig.CRIT_MULTIPLIER,
			DAMAGE_SCALE = BattleConfig.DAMAGE_SCALE,
			SUPPORT_HEAL_THRESHOLD = BattleConfig.SUPPORT_HEAL_THRESHOLD,
			COUNTER_BONUS = BattleConfig.COUNTER_BONUS,
			COUNTERS = BattleConfig.COUNTERS,
			-- Pin the behavior of the inline variance and defense math.
			damageLow = BattleConfig.damage(1000000000, 1000000000, 0, false),
			damageHigh = BattleConfig.damage(1000000000, 1000000000, 1, false),
			damageHighDefense = BattleConfig.damage(1000000000, 4000000000, 0.5, true),
		},
		Techniques = {
			ENERGY_CAP = Techniques.ENERGY_CAP,
			ENERGY_PER_ATTACK = Techniques.ENERGY_PER_ATTACK,
			ENERGY_PER_HIT_TAKEN = Techniques.ENERGY_PER_HIT_TAKEN,
			DAMAGE_SCALE = Techniques.DAMAGE_SCALE,
			MAX_AMOUNT = Techniques.MAX_AMOUNT,
			MAX_MASTERY = Techniques.MAX_MASTERY,
			MASTERY_POWER = Techniques.MASTERY_POWER,
			STUN_TURNS = Techniques.STUN_TURNS,
			STEADFAST_TURNS = Techniques.STEADFAST_TURNS,
			STAGGER_POWER = Techniques.STAGGER_POWER,
			UNBLINKING_GUARD = Techniques.UNBLINKING_GUARD,
			Unblinking = Techniques.Unblinking,
			ByHero = heroTechniques,
		},
		HeroRoster = identities,
	}
	if overrides then
		for section, fields in overrides do
			local original = assert(inputs[section], "Unknown core revision section")
			for key, value in fields do
				original[key] = value
			end
		end
	end

	local chunks = {}
	encode(inputs, chunks)
	local bytes = table.concat(chunks)
	-- Keep every multiplication exact in a double.
	local hash = 0
	for index = 1, #bytes do
		hash = (hash * 65599 + string.byte(bytes, index)) % 4294967296
	end
	return string.format("%08x", hash)
end

function CrewBattleRules.checkCoreRevision(): (boolean, string?)
	if CrewBattleRules.computeCoreRevision() ~= CrewBattleRules.PINNED_CORE_REVISION then
		return false, "coreRevisionMismatch"
	end
	return true
end

return table.freeze(CrewBattleRules)
