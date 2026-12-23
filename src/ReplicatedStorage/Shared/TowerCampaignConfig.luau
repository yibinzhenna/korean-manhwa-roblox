--!strict

-- ASTD-style Manhwa Worlds campaign: 7 crossover worlds ordered by lore power scaling
-- (street-level up to cosmic), 6 acts per world (42 acts total).
--
-- Progression & rewards:
--   - World 1 Act 1 is selectable right after intro without clearing legacy Murim stages.
--   - First clear of each act pays one-time Gems (with a larger bonus + Edicts on Act 6),
--     plus Coins, Spirit Iron, and (on Act 6) 3x series Awakening Materials.
--   - Re-clears pay reduced Coins and Spirit Iron ONLY (strictly 0 Gems, 0 Edicts).
--   - Act 6 re-clears also drop +1 series Awakening Material for 6* evolutions.
--
-- Pure data + helpers shared by StorylineService (authoritative) and StorylineUI (display only).
-- Saved under optional profile key `towerCampaign` (see `sanitize`).

local BattleConfig = require(script.Parent.Parent.BattleConfig)

export type AwakeningMaterial = {
	id: string,
	name: string,
	worldId: string,
}

export type Rewards = {
	coins: number,
	gems: number,
	spiritIron: number,
	edicts: number,
	awakeningMaterialId: string?,
	awakeningMaterialAmount: number,
}

export type Boss = {
	id: string,
	name: string,
	title: string,
	faction: string,
	weapon: BattleConfig.Weapon,
	skill: string,
	hp: number,
	atk: number,
	def: number,
	spd: number,
}

export type Stage = {
	id: string,
	worldId: string,
	worldOrder: number,
	actNumber: number, -- 1..6 within its world
	globalOrder: number, -- 1..42 across all 7 worlds
	isWorldBoss: boolean,
	name: string,
	boss: Boss,
	escortCount: number,
	escortNames: { string },
	firstClearRewards: Rewards,
	reclearRewards: Rewards,
}

export type World = {
	id: string,
	order: number, -- 1..7
	code: string,
	name: string,
	heroSeries: string,
	shortName: string,
	tierLabel: string,
	synopsis: string,
	accent: Color3,
	awakeningMaterial: AwakeningMaterial,
	stages: { Stage },
}

export type Progress = {
	clearedStages: { [string]: boolean },
	awakeningMaterials: { [string]: number },
}

export type BestStars = { [string]: number }
export type ReplayDifficulty = "hard" | "nightmare"
export type DifficultyStars = { hard: BestStars, nightmare: BestStars }
export type DifficultyProgress = { hard: { [string]: number }, nightmare: { [string]: number } }
export type Rule =
	"boxer_ring_tempo"
	| "lookism_crew_tag_in"
	| "unordinary_ability_surge"
	| "eleceed_lightning_step"
	| "tbate_aether_lattice"
	| "orv_scenario_directive"
	| "solo_shadow_wave"

local TowerCampaignConfig = {}

TowerCampaignConfig.CAMPAIGN_KEY = "towerCampaign"
TowerCampaignConfig.ACTS_PER_WORLD = 6
TowerCampaignConfig.WORLD_COUNT = 7
TowerCampaignConfig.TOTAL_ACTS = 42
TowerCampaignConfig.MAX_MATERIAL_COUNT = 1e6
TowerCampaignConfig.QUICK_CLEAR_ROUNDS = 8
TowerCampaignConfig.MATCHING_SERIES_ATK_PERCENT = 5
-- Published by StorylineService from the contiguous Normal clears, independent of legacy Storyline.
TowerCampaignConfig.CLEARED_THROUGH_ATTRIBUTE = "ManhwaClearedThrough"

TowerCampaignConfig.ReplayDifficultyNames = table.freeze({
	hard = "Hard",
	nightmare = "Nightmare",
})

local rulesByWorld: { [string]: Rule? } = {
	world_boxer = "boxer_ring_tempo",
	world_lookism = "lookism_crew_tag_in",
	world_unordinary = "unordinary_ability_surge",
	world_eleceed = "eleceed_lightning_step",
	world_tbate = "tbate_aether_lattice",
	world_orv = "orv_scenario_directive",
}

function TowerCampaignConfig.ruleForStage(stage: Stage): Rule?
	if stage.id == "world_sololeveling_6" then
		return "solo_shadow_wave"
	end
	return rulesByWorld[stage.worldId]
end

local DIFFICULTY_SCALE = {
	hard = { hp = 1.40, atk = 1.25 },
	nightmare = { hp = 1.80, atk = 1.55 },
}

-- Scaling constants calibrated to starter squad power (~1,150 on World 1 Act 1) and smooth progression:
--   - Within a world: +17% per act (Acts 1->5), +29% World Boss step on Act 6.
--   - Across worlds:  World (W+1) Act 1 is ~1.10x World W Act 6 (strictly monotonic, no cliffs).
local BASE_BOSS_HP = 850
local BASE_BOSS_ATK = 38
local BASE_BOSS_DEF = 10
local ACT_GROWTH = 1.17
local BOSS_ACT_MULTIPLIER = 1.10
local WORLD_GROWTH = 4.15
local RECLEAR_COIN_RATIO = 0.30
local RECLEAR_IRON_RATIO = 0.35

type ActSpec = {
	name: string,
	bossId: string,
	bossName: string,
	bossTitle: string,
	weapon: BattleConfig.Weapon,
	skill: string,
}

type WorldSpec = {
	id: string,
	order: number,
	code: string,
	name: string,
	heroSeries: string,
	shortName: string,
	tierLabel: string,
	synopsis: string,
	accent: Color3,
	faction: string,
	materialId: string,
	materialName: string,
	escortNames: { string },
	acts: { ActSpec },
}

local WORLD_SPECS: { WorldSpec } = {
	{
		id = "world_boxer",
		order = 1,
		code = "W1",
		name = "The Boxer",
		heroSeries = "The Boxer",
		shortName = "Boxer",
		tierLabel = "Street Tier · Boxing Ring",
		synopsis = "Step into the championship ring from rookie sparring bouts to the untouchable monster.",
		accent = Color3.fromRGB(230, 57, 70),
		faction = "iron",
		materialId = "boxer_tape",
		materialName = "Champion's Tape",
		escortNames = { "Sparring Partner", "Corner Second", "Ring Contender", "Title Challenger" },
		acts = {
			{
				name = "Back-Alley Gym",
				bossId = "boxer_rookie",
				bossName = "Rookie Brawler",
				bossTitle = "Gym Enforcer",
				weapon = "fists",
				skill = "Body Hook",
			},
			{
				name = "Amateur Qualifier",
				bossId = "boxer_ryu",
				bossName = "Ryu Baek-San",
				bossTitle = "Street Prodigy",
				weapon = "fists",
				skill = "Wild Counter",
			},
			{
				name = "Featherweight Title",
				bossId = "boxer_jean",
				bossName = "Jean-Pierre Manuel",
				bossTitle = "Phantom Jab",
				weapon = "fists",
				skill = "Precision Flurry",
			},
			{
				name = "Lightweight War",
				bossId = "boxer_yuto",
				bossName = "Yuto Takeda",
				bossTitle = "Iron Will",
				weapon = "fists",
				skill = "Relentless Rush",
			},
			{
				name = "Heavyweight Monster",
				bossId = "boxer_aaron",
				bossName = "Aaron Tide",
				bossTitle = "Untouchable Titan",
				weapon = "fists",
				skill = "Shockwave Cross",
			},
			{
				name = "Center of the Ring",
				bossId = "boxer_yu",
				bossName = "Yu",
				bossTitle = "The Monster",
				weapon = "fists",
				skill = "Zero-Frame Counter",
			},
		},
	},
	{
		id = "world_lookism",
		order = 2,
		code = "W2",
		name = "Lookism",
		heroSeries = "Lookism",
		shortName = "Lookism",
		tierLabel = "Gang Tier · Four Major Crews",
		synopsis = "Crew Tag-In gives surviving crew members 15% more damage in the round after their boss falls.",
		accent = Color3.fromRGB(246, 200, 68),
		faction = "blood",
		materialId = "lookism_emblem",
		materialName = "Crew Emblem",
		escortNames = { "Turf Guard", "Crew Executive", "Affiliate Enforcer", "First Gen Disciple" },
		acts = {
			{
				name = "J-High Courtyard",
				bossId = "lookism_logan",
				bossName = "Logan Lee",
				bossTitle = "Heavyweight Bully",
				weapon = "fists",
				skill = "Bear Slam",
			},
			{
				name = "Burn Knuckles Turf",
				bossId = "lookism_vasco",
				bossName = "Vasco",
				bossTitle = "Hero of Justice",
				weapon = "fists",
				skill = "Forbidden Muay Thai",
			},
			{
				name = "God Dog Territory",
				bossId = "lookism_johan",
				bossName = "Johan Seong",
				bossTitle = "Copy Genius",
				weapon = "fists",
				skill = "Mirrored Combo",
			},
			{
				name = "Hostel Backstreet",
				bossId = "lookism_eli",
				bossName = "Eli Jang",
				bossTitle = "Wildness",
				weapon = "staff",
				skill = "Animal Instinct",
			},
			{
				name = "Workers First Affiliate",
				bossId = "lookism_goo",
				bossName = "Goo Kim",
				bossTitle = "Weapon Genius",
				weapon = "sword",
				skill = "Moonlight Slash",
			},
			{
				name = "Hunt for Big Deal",
				bossId = "lookism_gun",
				bossName = "Gun Park",
				bossTitle = "Shiro Oni",
				weapon = "fists",
				skill = "Ultra Instinct Barrage",
			},
		},
	},
	{
		id = "world_unordinary",
		order = 3,
		code = "W3",
		name = "unOrdinary",
		heroSeries = "unOrdinary",
		shortName = "unOrdinary",
		tierLabel = "Ability Tier · Wellston Turf",
		synopsis = "Ability Surge gives the boss 25 Energy once when a hit leaves it at 75% health or less.",
		accent = Color3.fromRGB(168, 85, 247),
		faction = "jade",
		materialId = "unordinary_crystal",
		materialName = "Aura Crystal",
		escortNames = { "Mid-Tier Enforcer", "Turf Scout", "Elite-Tier Striker", "Bureau Agent" },
		acts = {
			{
				name = "Hallway Ambush",
				bossId = "unord_zeke",
				bossName = "Zeke",
				bossTitle = "Phase Shift",
				weapon = "fists",
				skill = "Defense-Offense Shift",
			},
			{
				name = "Press Room Raid",
				bossId = "unord_isen",
				bossName = "Isen",
				bossTitle = "Hunter",
				weapon = "fists",
				skill = "Target Lock",
			},
			{
				name = "Rooftop Crossfire",
				bossId = "unord_blyke",
				bossName = "Blyke",
				bossTitle = "Energy Discharge",
				weapon = "bow",
				skill = "Pulse Beam",
			},
			{
				name = "Lightning Charge",
				bossId = "unord_remi",
				bossName = "Remi",
				bossTitle = "Queen of Wellston",
				weapon = "fan",
				skill = "Chain Voltage",
			},
			{
				name = "Golden Barrier",
				bossId = "unord_arlo",
				bossName = "Arlo",
				bossTitle = "King of Wellston",
				weapon = "spear",
				skill = "Reflective Dome",
			},
			{
				name = "Joker's Reign",
				bossId = "unord_john",
				bossName = "John Doe",
				bossTitle = "Aura Manipulation",
				weapon = "fists",
				skill = "Amped Quartet",
			},
		},
	},
	{
		id = "world_eleceed",
		order = 4,
		code = "W4",
		name = "Eleceed",
		heroSeries = "Eleceed",
		shortName = "Eleceed",
		tierLabel = "Awakener Tier · Force Control",
		synopsis = "Lightning Step gives the boss +20 Speed when turn order is set in rounds 1 and 3.",
		accent = Color3.fromRGB(56, 189, 248),
		faction = "azure",
		materialId = "eleceed_core",
		materialName = "Force Control Core",
		escortNames = { "Academy Sparrer", "Shinhwa Guard", "Union Striker", "Frame Assassin" },
		acts = {
			{
				name = "Alleyway Awakening",
				bossId = "eleceed_wooin",
				bossName = "Wooin",
				bossTitle = "Telekinetic",
				weapon = "fan",
				skill = "Gravity Crush",
			},
			{
				name = "Frost Arena",
				bossId = "eleceed_subin",
				bossName = "Subin Lee",
				bossTitle = "Cryo Heir",
				weapon = "staff",
				skill = "Glacier Lance",
			},
			{
				name = "Wind Duel",
				bossId = "eleceed_jisuk",
				bossName = "Jisuk Yoo",
				bossTitle = "Tempest Blade",
				weapon = "saber",
				skill = "Gale Cutter",
			},
			{
				name = "World Academy Spar",
				bossId = "eleceed_sucheon",
				bossName = "Sucheon Kang",
				bossTitle = "Baekdu Heir",
				weapon = "spear",
				skill = "Gravity Domain",
			},
			{
				name = "Lightning Sprint",
				bossId = "eleceed_jiwoo",
				bossName = "Jiwoo Seo",
				bossTitle = "Velocity Awakener",
				weapon = "fists",
				skill = "Max Speed Punch",
			},
			{
				name = "Thunder Over Seoul",
				bossId = "eleceed_kayden",
				bossName = "Kayden Break",
				bossTitle = "Master of Lightning",
				weapon = "staff",
				skill = "Divine Judgement",
			},
		},
	},
	{
		id = "world_tbate",
		order = 5,
		code = "W5",
		name = "The Beginning After the End",
		heroSeries = "The Beginning After the End",
		shortName = "TBATE",
		tierLabel = "Mana & Aether · Dicathen",
		synopsis = "Aether Lattice absorbs 15% of the first direct hit against the boss in rounds 2 and 4.",
		accent = Color3.fromRGB(52, 211, 153),
		faction = "jade",
		materialId = "tbate_aether",
		materialName = "Aether Shard",
		escortNames = { "Dungeon Stalker", "Alacryan Mage", "Blood Relic Guard", "Vritra Disciple" },
		acts = {
			{
				name = "Xyrus Dungeon Gate",
				bossId = "tbate_jasmine",
				bossName = "Jasmine Flamesworth",
				bossTitle = "Twin Horns Scout",
				weapon = "saber",
				skill = "Windstep Twin-Cut",
			},
			{
				name = "Elshire Canopy",
				bossId = "tbate_tessia",
				bossName = "Tessia Eralith",
				bossTitle = "Beast Will",
				weapon = "sword",
				skill = "Elderwood Vine",
			},
			{
				name = "Retainer's Ambush",
				bossId = "tbate_uto",
				bossName = "Retainer Uto",
				bossTitle = "Black Spike",
				weapon = "spear",
				skill = "Iron Shadow Impale",
			},
			{
				name = "Wall of Dicathen",
				bossId = "tbate_nico",
				bossName = "Scythe Nico",
				bossTitle = "Soulfire",
				weapon = "staff",
				skill = "Black Flame Barrage",
			},
			{
				name = "Victoriad Arena",
				bossId = "tbate_cadell",
				bossName = "Scythe Cadell",
				bossTitle = "Vritra's Hound",
				weapon = "guandao",
				skill = "Soulfire Cleave",
			},
			{
				name = "Relictombs Sanctum",
				bossId = "tbate_arthur",
				bossName = "Arthur Leywin",
				bossTitle = "Aether Core",
				weapon = "sword",
				skill = "Destruction Blade",
			},
		},
	},
	{
		id = "world_orv",
		order = 6,
		code = "W6",
		name = "Omniscient Reader's Viewpoint",
		heroSeries = "Omniscient Reader's Viewpoint",
		shortName = "ORV",
		tierLabel = "Constellation Tier · Star Stream",
		synopsis = "In round 1, Scenario Directive makes the boss aim basic attacks at the lowest-HP target.",
		accent = Color3.fromRGB(99, 102, 241),
		faction = "azure",
		materialId = "orv_fable",
		materialName = "Fable Fragment",
		escortNames = { "Subway Survivor", "Scenario Raider", "Incarnation Guard", "Nebula Envoy" },
		acts = {
			{
				name = "Subway Line 3",
				bossId = "orv_hyunsung",
				bossName = "Lee Hyunsung",
				bossTitle = "Steel Sword",
				weapon = "fists",
				skill = "Great Mountain Smash",
			},
			{
				name = "Chungmuro Defense",
				bossId = "orv_heewon",
				bossName = "Jung Heewon",
				bossTitle = "Judge of Destruction",
				weapon = "sword",
				skill = "Hell Flames Ignition",
			},
			{
				name = "King's Road",
				bossId = "orv_sooyoung",
				bossName = "Han Sooyoung",
				bossTitle = "Black Flame Empress",
				weapon = "saber",
				skill = "Avatar Ambush",
			},
			{
				name = "Disaster of Floods",
				bossId = "orv_yoosung",
				bossName = "Disaster Shin Yoosung",
				bossTitle = "Beast Lord",
				weapon = "staff",
				skill = "Chimera Swarm",
			},
			{
				name = "Regressor's Blade",
				bossId = "orv_joonghyuk",
				bossName = "Yoo Joonghyuk",
				bossTitle = "Supreme King",
				weapon = "sword",
				skill = "Breaking the Sky",
			},
			{
				name = "Dark Castle Scenario",
				bossId = "orv_dokja",
				bossName = "Kim Dokja",
				bossTitle = "Demon King of Salvation",
				weapon = "sword",
				skill = "Bookmark: Omniscient",
			},
		},
	},
	{
		id = "world_sololeveling",
		order = 7,
		code = "W7",
		name = "Solo Leveling",
		heroSeries = "Solo Leveling",
		shortName = "Solo Leveling",
		tierLabel = "Cosmic Tier · Monarch's Gate",
		synopsis = "Enter the Red Gate, challenge Jeju Island, and face the Army of Shadows at the apex of the Tower.",
		accent = Color3.fromRGB(147, 51, 234),
		faction = "blood",
		materialId = "sololeveling_essence",
		materialName = "Shadow Monarch Essence",
		escortNames = { "Shadow Infantry", "Red Gate Beast", "Ant Royal Guard", "Monarch Vanguard" },
		acts = {
			{
				name = "Double Dungeon",
				bossId = "sl_statue",
				bossName = "Architect's Sentinel",
				bossTitle = "Cartenon Guard",
				weapon = "spear",
				skill = "Temple Judgment",
			},
			{
				name = "Red Gate Winter",
				bossId = "sl_baruka",
				bossName = "Ice Elf Baruka",
				bossTitle = "Frost Assassin",
				weapon = "saber",
				skill = "Glacial Blink",
			},
			{
				name = "Job Change Throne",
				bossId = "sl_igris",
				bossName = "Blood-Red Commander Igris",
				bossTitle = "Marshal of Shadows",
				weapon = "sword",
				skill = "Crimson Slash",
			},
			{
				name = "Hunters Guild Raid",
				bossId = "sl_cha",
				bossName = "Cha Hae-In",
				bossTitle = "S-Rank Dancer",
				weapon = "sword",
				skill = "Sword of Light",
			},
			{
				name = "Jeju Island Nest",
				bossId = "sl_beru",
				bossName = "Ant King Beru",
				bossTitle = "Marshal Grade",
				weapon = "fists",
				skill = "Venomous Blitz",
			},
			{
				name = "Sovereign of Shadows",
				bossId = "sl_jinwoo",
				bossName = "Sung Jinwoo",
				bossTitle = "Shadow Monarch",
				weapon = "saber",
				skill = "Ruler's Authority",
			},
		},
	},
}

local function computeStageScale(worldOrder: number, actNumber: number): number
	local worldFactor = WORLD_GROWTH ^ (worldOrder - 1)
	local actFactor = ACT_GROWTH ^ (actNumber - 1)
	if actNumber == TowerCampaignConfig.ACTS_PER_WORLD then
		actFactor *= BOSS_ACT_MULTIPLIER
	end
	return worldFactor * actFactor
end

local function computeFirstClearRewards(
	worldOrder: number,
	actNumber: number,
	globalOrder: number,
	materialId: string
): Rewards
	local isBoss = actNumber == TowerCampaignConfig.ACTS_PER_WORLD
	local baseGems = 40 + (worldOrder - 1) * 20 + (actNumber - 1) * 10
	local gems = if isBoss then math.floor((baseGems * 2.2) / 10 + 0.5) * 10 else baseGems
	local coins = math.floor(350 * (1.35 ^ (worldOrder - 1)) * (1 + 0.18 * (actNumber - 1)))
	if isBoss then
		coins = math.floor(coins * 1.5)
	end
	local spiritIron = 45 + globalOrder * 12
	if isBoss then
		spiritIron = math.floor(spiritIron * 1.5)
	end
	local edicts = if isBoss then 2 + math.floor((worldOrder + 1) / 2) elseif actNumber == 5 then 2 else 1
	return {
		coins = coins,
		gems = gems,
		spiritIron = spiritIron,
		edicts = edicts,
		awakeningMaterialId = if isBoss then materialId else nil,
		awakeningMaterialAmount = if isBoss then 3 else 0,
	}
end

local function computeReclearRewards(firstClear: Rewards, isBoss: boolean, materialId: string): Rewards
	return {
		coins = math.max(50, math.floor(firstClear.coins * RECLEAR_COIN_RATIO)),
		gems = 0, -- Re-clears NEVER grant Gems.
		spiritIron = math.max(10, math.floor(firstClear.spiritIron * RECLEAR_IRON_RATIO)),
		edicts = 0, -- Re-clears NEVER grant Edicts.
		awakeningMaterialId = if isBoss then materialId else nil,
		awakeningMaterialAmount = if isBoss then 1 else 0,
	}
end

local worlds: { World } = {}
local worldById: { [string]: World } = {}
local stageById: { [string]: Stage } = {}
local stageOrderList: { Stage } = {}
local materialById: { [string]: AwakeningMaterial } = {}

for _, spec in WORLD_SPECS do
	local material: AwakeningMaterial = {
		id = spec.materialId,
		name = spec.materialName,
		worldId = spec.id,
	}
	materialById[material.id] = material

	local worldStages: { Stage } = {}
	for actNumber, actSpec in spec.acts do
		local globalOrder = (spec.order - 1) * TowerCampaignConfig.ACTS_PER_WORLD + actNumber
		local isBoss = actNumber == TowerCampaignConfig.ACTS_PER_WORLD
		local scale = computeStageScale(spec.order, actNumber)
		local speed = 94 + (spec.order - 1) * 4 + (actNumber - 1)
		local boss: Boss = {
			id = actSpec.bossId,
			name = actSpec.bossName,
			title = actSpec.bossTitle,
			faction = spec.faction,
			weapon = actSpec.weapon,
			skill = actSpec.skill,
			hp = math.floor(BASE_BOSS_HP * scale),
			atk = math.floor(BASE_BOSS_ATK * scale),
			def = math.floor(BASE_BOSS_DEF * scale),
			spd = speed,
		}
		local escortCount = if actNumber <= 2 then 2 elseif actNumber <= 4 then 3 else 4
		local firstClear = computeFirstClearRewards(spec.order, actNumber, globalOrder, material.id)
		local reclear = computeReclearRewards(firstClear, isBoss, material.id)

		local stage: Stage = {
			id = `{spec.id}_{actNumber}`,
			worldId = spec.id,
			worldOrder = spec.order,
			actNumber = actNumber,
			globalOrder = globalOrder,
			isWorldBoss = isBoss,
			name = actSpec.name,
			boss = boss,
			escortCount = escortCount,
			escortNames = spec.escortNames,
			firstClearRewards = firstClear,
			reclearRewards = reclear,
		}
		table.insert(worldStages, stage)
		stageById[stage.id] = stage
		table.insert(stageOrderList, stage)
	end

	local world: World = {
		id = spec.id,
		order = spec.order,
		code = spec.code,
		name = spec.name,
		heroSeries = spec.heroSeries,
		shortName = spec.shortName,
		tierLabel = spec.tierLabel,
		synopsis = spec.synopsis,
		accent = spec.accent,
		awakeningMaterial = material,
		stages = worldStages,
	}
	table.insert(worlds, world)
	worldById[world.id] = world
end

TowerCampaignConfig.Worlds = worlds
TowerCampaignConfig.Stages = stageOrderList
TowerCampaignConfig.Materials = materialById

function TowerCampaignConfig.getWorld(worldId: string): World?
	return worldById[worldId]
end

function TowerCampaignConfig.getStage(stageId: string): Stage?
	return stageById[stageId]
end

function TowerCampaignConfig.getMaterial(materialId: string): AwakeningMaterial?
	return materialById[materialId]
end

function TowerCampaignConfig.isStageCleared(progress: Progress, stageId: string): boolean
	return progress.clearedStages[stageId] == true
end

function TowerCampaignConfig.starsForVictory(rounds: number, allAlliesAlive: boolean?): number
	local quickClear = rounds >= 1 and rounds <= TowerCampaignConfig.QUICK_CLEAR_ROUNDS and rounds % 1 == 0
	return 1 + (if quickClear then 1 else 0) + (if allAlliesAlive == true then 1 else 0)
end

function TowerCampaignConfig.getBestStars(progress: Progress, bestStars: BestStars, stageId: string): number
	return if TowerCampaignConfig.isStageCleared(progress, stageId) then bestStars[stageId] or 1 else 0
end

function TowerCampaignConfig.sanitizeBestStars(raw: unknown, progress: Progress): BestStars
	local clean: BestStars = {}
	if typeof(raw) ~= "table" then
		return clean
	end
	local saved = raw :: { [string]: unknown }
	for _, stage in stageOrderList do
		if not TowerCampaignConfig.isStageCleared(progress, stage.id) then
			break
		end
		local stars = saved[stage.id]
		if typeof(stars) == "number" and stars >= 1 and stars <= 3 and stars % 1 == 0 then
			clean[stage.id] = stars
		end
	end
	return clean
end

function TowerCampaignConfig.isStageUnlocked(progress: Progress, stageId: string): boolean
	local stage = stageById[stageId]
	if not stage then
		return false
	end
	if stage.globalOrder == 1 then
		return true
	end
	local previous = stageOrderList[stage.globalOrder - 1]
	return previous ~= nil and progress.clearedStages[previous.id] == true
end

function TowerCampaignConfig.isDifficultyOpen(
	progress: Progress,
	difficulties: DifficultyProgress,
	world: World,
	difficulty: ReplayDifficulty
): boolean
	return TowerCampaignConfig.isStageCleared(progress, world.stages[TowerCampaignConfig.ACTS_PER_WORLD].id)
		and (
			difficulty == "hard"
			or (difficulty == "nightmare" and difficulties.hard[world.id] == TowerCampaignConfig.ACTS_PER_WORLD)
		)
end

function TowerCampaignConfig.isReplayUnlocked(
	progress: Progress,
	difficulties: DifficultyProgress,
	stageId: string,
	difficulty: ReplayDifficulty
): boolean
	local stage = stageById[stageId]
	return stage ~= nil
		and TowerCampaignConfig.isDifficultyOpen(progress, difficulties, worldById[stage.worldId], difficulty)
		and stage.actNumber <= (difficulties[difficulty][stage.worldId] or 0) + 1
end

function TowerCampaignConfig.sanitizeDifficulties(raw: unknown, progress: Progress): DifficultyProgress
	local clean: DifficultyProgress = { hard = {}, nightmare = {} }
	if typeof(raw) ~= "table" then
		return clean
	end
	local saved = raw :: { [string]: unknown }
	local function readPlayheads(difficulty: ReplayDifficulty)
		local bucket = saved[difficulty]
		if typeof(bucket) ~= "table" then
			return
		end
		local playheads = bucket :: { [string]: unknown }
		for _, world in worlds do
			local act = playheads[world.id]
			if
				typeof(act) == "number"
				and act >= 1
				and act <= TowerCampaignConfig.ACTS_PER_WORLD
				and act % 1 == 0
				and TowerCampaignConfig.isDifficultyOpen(progress, clean, world, difficulty)
			then
				clean[difficulty][world.id] = act
			end
		end
	end
	readPlayheads("hard")
	readPlayheads("nightmare")
	return clean
end

function TowerCampaignConfig.sanitizeDifficultyStars(
	raw: unknown,
	progress: Progress,
	difficulties: DifficultyProgress?
): DifficultyStars
	local clean: DifficultyStars = { hard = {}, nightmare = {} }
	if typeof(raw) ~= "table" then
		return clean
	end
	local saved = raw :: { [string]: unknown }
	clean.hard = TowerCampaignConfig.sanitizeBestStars(saved.hard, progress)
	local nightmare = TowerCampaignConfig.sanitizeBestStars(saved.nightmare, progress)
	for stageId, stars in nightmare do
		local stage = stageById[stageId]
		local cleared = difficulties ~= nil and stage.actNumber <= (difficulties.nightmare[stage.worldId] or 0)
		-- Keep valid scores from the per-act replays as well as scores backed by a tier clear.
		if cleared or clean.hard[stageId] then
			clean.nightmare[stageId] = stars
		end
	end
	return clean
end

function TowerCampaignConfig.isWorldUnlocked(progress: Progress, worldId: string): boolean
	local world = worldById[worldId]
	if not world then
		return false
	end
	local first = world.stages[1]
	return first ~= nil and TowerCampaignConfig.isStageUnlocked(progress, first.id)
end

function TowerCampaignConfig.clearedCountInWorld(progress: Progress, worldId: string): number
	local world = worldById[worldId]
	if not world then
		return 0
	end
	local count = 0
	for _, stage in world.stages do
		if progress.clearedStages[stage.id] then
			count += 1
		end
	end
	return count
end

function TowerCampaignConfig.totalCleared(progress: Progress): number
	local count = 0
	for _, stage in stageOrderList do
		if progress.clearedStages[stage.id] then
			count += 1
		end
	end
	return count
end

function TowerCampaignConfig.clearedThrough(progress: Progress): number
	for index, stage in stageOrderList do
		if progress.clearedStages[stage.id] ~= true then
			return index - 1
		end
	end
	return #stageOrderList
end

function TowerCampaignConfig.getRewardsForClear(stageId: string, firstClear: boolean): Rewards?
	local stage = stageById[stageId]
	if not stage then
		return nil
	end
	return if firstClear then stage.firstClearRewards else stage.reclearRewards
end

function TowerCampaignConfig.difficultyFirstClearCoins(stage: Stage, difficulty: ReplayDifficulty): number
	return stage.reclearRewards.coins * (if difficulty == "nightmare" then 2 else 1)
end

function TowerCampaignConfig.buildEnemyTemplates(
	stageId: string,
	difficulty: ReplayDifficulty?
): { BattleConfig.UnitTemplate }
	local stage = stageById[stageId]
	if not stage then
		return {}
	end
	local boss = stage.boss
	local isFirstBoxerFight = stage.id == "world_boxer_1"
	local templates: { BattleConfig.UnitTemplate } = {
		{
			id = boss.id,
			name = boss.name,
			faction = boss.faction,
			weapon = boss.weapon,
			role = "boss",
			-- The opening Body Hook has time to land after a stagger with the starter lineup.
			hp = if isFirstBoxerFight then boss.hp + 300 else boss.hp,
			atk = if isFirstBoxerFight then boss.atk - 4 else boss.atk,
			def = boss.def,
			spd = boss.spd,
			startingEnergy = if isFirstBoxerFight then 100 else nil,
		},
	}
	local escortWeapons: { BattleConfig.Weapon } = { "fists", "sword", "spear", "bow" }
	local escortRoles: { BattleConfig.Role } = { "guardian", "striker", "ranged", "support" }
	for idx = 1, stage.escortCount do
		local name = stage.escortNames[((idx - 1) % #stage.escortNames) + 1]
		table.insert(templates, {
			id = `{stage.id}_escort_{idx}`,
			name = name,
			faction = boss.faction,
			weapon = escortWeapons[((idx - 1) % #escortWeapons) + 1],
			role = escortRoles[((idx - 1) % #escortRoles) + 1],
			hp = math.max(120, math.floor(boss.hp * 0.28)),
			atk = math.max(12, math.floor(boss.atk * 0.42)),
			def = math.max(3, math.floor(boss.def * 0.55)),
			spd = math.max(85, boss.spd - 4 + idx),
		})
	end
	if difficulty then
		local scale = DIFFICULTY_SCALE[difficulty]
		for _, template in templates do
			template.hp = math.floor(template.hp * scale.hp)
			template.atk = math.floor(template.atk * scale.atk)
		end
	end
	return templates
end

function TowerCampaignConfig.recommendedPower(stageId: string, difficulty: ReplayDifficulty?): number
	local total = 0
	for _, template in TowerCampaignConfig.buildEnemyTemplates(stageId, difficulty) do
		total += BattleConfig.unitPower(template)
	end
	return total
end

function TowerCampaignConfig.defeatAdvice(teamPower: number, neededPower: number, format: (number) -> string): string
	if teamPower < neededPower then
		return `Team power {format(teamPower)} vs {format(neededPower)} needed — upgrade heroes or farm earlier acts.`
	end
	return "Your power is enough — swap lineup counters or front-row tanks and retry."
end

function TowerCampaignConfig.createDefault(): Progress
	return {
		clearedStages = {},
		awakeningMaterials = {},
	}
end

-- Recognize old roster IDs on load. Rewards, spending, and writes use world material IDs.
local LEGACY_MATERIAL_BY_ID: { [string]: string } = {
	eleceed_core = "eleceed_spark",
	tbate_aether = "tbate_aether_shard",
	orv_fable = "orv_fable_page",
	sololeveling_essence = "solo_shadow_essence",
}

local function materialCount(amount: unknown): number
	if typeof(amount) ~= "number" or amount ~= amount or amount <= 0 then
		return 0
	end
	return math.min(TowerCampaignConfig.MAX_MATERIAL_COUNT, math.floor(amount))
end

function TowerCampaignConfig.sanitize(raw: unknown): Progress
	local clean = TowerCampaignConfig.createDefault()
	if typeof(raw) ~= "table" then
		return clean
	end
	local data = raw :: { [string]: unknown }

	if typeof(data.clearedStages) == "table" then
		local rawCleared = data.clearedStages :: { [string]: unknown }
		for _, stage in stageOrderList do
			if rawCleared[stage.id] == true then
				clean.clearedStages[stage.id] = true
			else
				break
			end
		end
	end

	if typeof(data.awakeningMaterials) == "table" then
		local rawMats = data.awakeningMaterials :: { [string]: unknown }
		for materialId in materialById do
			local count = materialCount(rawMats[materialId])
			local legacyId = LEGACY_MATERIAL_BY_ID[materialId]
			if legacyId then
				count += materialCount(rawMats[legacyId])
			end
			if count > 0 then
				clean.awakeningMaterials[materialId] = math.min(TowerCampaignConfig.MAX_MATERIAL_COUNT, count)
			end
		end
	end

	return clean
end

return TowerCampaignConfig
