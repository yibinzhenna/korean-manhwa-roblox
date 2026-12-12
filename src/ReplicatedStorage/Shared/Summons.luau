--!strict

export type RarityTier = {
	id: string,
	name: string,
	weight: number,
	color: Color3,
	glowColor: Color3,
	titlePrefix: string,
}

export type SummonPull = {
	kind: string,
	id: string,
}

export type SummonResult = {
	pulls: { SummonPull },
	highestRarity: string,
	isTutorial: boolean,
}

export type Manual = {
	id: string,
	name: string,
	rarity: string,
	qiMultiplier: number,
	lore: string,
}

local Summons = {
	SINGLE_COST = 50,
	MULTI_COST = 450,
	MULTI_COUNT = 10,
	STARTER_GRANT = 100,
	BREAKTHROUGH_REWARD = 25,
	TUTORIAL_REGULAR_PULLS = 7,
	-- The most Spirit Stones a save holds (the profile's own ceiling).
	MAX_SPIRIT_STONES = 1e15,
}

Summons.RarityTiers = {
	{
		id = "common",
		name = "Common",
		weight = 60,
		color = Color3.fromRGB(120, 120, 130),
		glowColor = Color3.fromRGB(150, 150, 160),
		titlePrefix = "",
	},
	{
		id = "rare",
		name = "Rare",
		weight = 25,
		color = Color3.fromRGB(85, 180, 140),
		glowColor = Color3.fromRGB(100, 220, 170),
		titlePrefix = "Superior ",
	},
	{
		id = "epic",
		name = "Epic",
		weight = 10,
		color = Color3.fromRGB(150, 100, 200),
		glowColor = Color3.fromRGB(180, 130, 240),
		titlePrefix = "Profound ",
	},
	{
		id = "legendary",
		name = "Legendary",
		weight = 4,
		color = Color3.fromRGB(220, 180, 70),
		glowColor = Color3.fromRGB(255, 220, 100),
		titlePrefix = "Imperial ",
	},
	{
		id = "heavenly",
		name = "Heavenly",
		weight = 1,
		color = Color3.fromRGB(220, 60, 60),
		glowColor = Color3.fromRGB(255, 200, 100),
		titlePrefix = "Celestial ",
	},
} :: { RarityTier }

Summons.Manuals = {
	{
		id = "iron_palm",
		name = "Iron Palm Manual",
		rarity = "common",
		qiMultiplier = 1.05,
		lore = "A basic palm technique for hardening the body.",
	},
	{
		id = "stone_fist",
		name = "Stone Fist Technique",
		rarity = "common",
		qiMultiplier = 1.05,
		lore = "Fundamental striking method used by outer disciples.",
	},
	{
		id = "meditation_scroll",
		name = "Meditation Scroll",
		rarity = "common",
		qiMultiplier = 1.08,
		lore = "Teaches basic breathing patterns for cultivation.",
	},
	{
		id = "cloud_step",
		name = "Cloud Step Scroll",
		rarity = "rare",
		qiMultiplier = 1.12,
		lore = "A light footwork technique that lets one tread upon air.",
	},
	{
		id = "swift_blade",
		name = "Swift Blade Arts",
		rarity = "rare",
		qiMultiplier = 1.15,
		lore = "Inner sect sword technique focused on speed.",
	},
	{
		id = "jade_body",
		name = "Jade Body Method",
		rarity = "rare",
		qiMultiplier = 1.18,
		lore = "Strengthens meridians with refined jade Qi.",
	},
	{
		id = "azure_dragon",
		name = "Azure Dragon Breath",
		rarity = "epic",
		qiMultiplier = 1.25,
		lore = "Channel the essence of the Azure Dragon of the East.",
	},
	{
		id = "thunder_palm",
		name = "Thunder God Palm",
		rarity = "epic",
		qiMultiplier = 1.30,
		lore = "Strike with the fury of heavenly tribulation lightning.",
	},
	{
		id = "void_steps",
		name = "Void Steps Manual",
		rarity = "epic",
		qiMultiplier = 1.28,
		lore = "Walk between shadows and fold space with each stride.",
	},
	{
		id = "nine_heavens_sword",
		name = "Nine Heavens Sword Intent",
		rarity = "legendary",
		qiMultiplier = 1.50,
		lore = "The pinnacle sword art of the Nine Heavens Sect.",
	},
	{
		id = "immortal_emperor",
		name = "Immortal Emperor Scripture",
		rarity = "legendary",
		qiMultiplier = 1.60,
		lore = "An ancient tome said to be penned by the Immortal Emperor himself.",
	},
	{
		id = "heavenly_demon",
		name = "Heavenly Demon Scripture",
		rarity = "heavenly",
		qiMultiplier = 2.00,
		lore = "Forbidden art that defies the heavens and shatters dao.",
	},
	{
		id = "primordial_chaos",
		name = "Primordial Chaos Codex",
		rarity = "heavenly",
		qiMultiplier = 2.50,
		lore = "Birthed from the void before creation, this codex contains unfathomable power.",
	},
} :: { Manual }

function Summons.getRarityTier(rarityId: string): RarityTier?
	for _, tier in Summons.RarityTiers do
		if tier.id == rarityId then
			return tier
		end
	end
	return nil
end

function Summons.getRarityRank(rarityId: string): number
	for index, tier in Summons.RarityTiers do
		if tier.id == rarityId then
			return index
		end
	end
	return 0
end

function Summons.getManual(manualId: string): Manual?
	for _, manual in Summons.Manuals do
		if manual.id == manualId then
			return manual
		end
	end
	return nil
end

-- Shop purchases ---------------------------------------------------------------------------------------

local function wholeAmount(value: unknown): number
	if type(value) ~= "number" or value ~= value or value <= 0 or value == math.huge then
		return 0
	end
	return math.floor(value)
end

-- A Spirit Stone amount the shop granted: a whole number of at least 1, or nil.
function Summons.readGrant(amount: unknown): number?
	local stones = wholeAmount(amount)
	return if stones >= 1 and stones <= Summons.MAX_SPIRIT_STONES then stones else nil
end

-- Given the save's bought and credited totals, returns the new credited total and the stones still owed.
-- A credited total above the bought one (a damaged save) owes nothing and is pulled back down.
function Summons.settlePurchased(purchased: unknown, credited: unknown): (number, number)
	local bought = wholeAmount(purchased)
	local paid = math.min(wholeAmount(credited), bought)
	return bought, bought - paid
end

return Summons
