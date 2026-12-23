--!strict

--[[
	Pure data + combat rules for the 5v5 Murim auto-battler. No engine services are used here so the
	same rules run on the server (authoritative) and can be read by the client for labels and previews.
]]

local Techniques = require(script.Parent.Shared.Techniques)

export type Side = "ally" | "enemy"
export type Weapon = "sword" | "saber" | "spear" | "guandao" | "staff" | "bow" | "fists" | "fan"
export type Role = "striker" | "guardian" | "ranged" | "support" | "boss"

export type UnitTemplate = {
	id: string,
	name: string,
	faction: string,
	weapon: Weapon,
	role: Role,
	hp: number,
	atk: number,
	def: number,
	spd: number,
	startingEnergy: number?,
	-- 參悟 Rank of the hero's technique (Techniques.sanitizeMastery); nil = 0.
	mastery: number?,
}

export type Unit = {
	uid: string,
	id: string,
	name: string,
	faction: string,
	weapon: Weapon,
	role: Role,
	side: Side,
	slot: number,
	hp: number,
	maxHp: number,
	atk: number,
	def: number,
	spd: number,
	isBoss: boolean,
	actions: number,
	-- Signature technique state (Shared/Techniques). Lives only for the battle; never saved.
	techniqueOverride: Techniques.Technique?,
	energy: number,
	shield: number,
	stun: number,
	-- Actions left of the steadfast (抗) window, in which stuns on this unit are resisted.
	stunGuard: number,
	-- A boss staggered while gathering force: its next technique lands at Techniques.STAGGER_POWER.
	staggered: boolean,
	-- Bosses: turns left gathering force (0 = not charging), form (1, then 2 below half HP), rage spent.
	charging: number,
	phase: number,
	raged: boolean,
	-- 參悟 Rank of the unit's technique, 0..Techniques.MAX_MASTERY. Heroes only.
	mastery: number,
}

export type DialogueLine = {
	speaker: string,
	side: Side,
	line: string,
}

export type StoryStage = {
	index: number,
	name: string,
	boss: UnitTemplate,
	skill: string,
	minions: { string },
	intro: { DialogueLine },
	victory: DialogueLine,
	defeat: DialogueLine,
	-- Coins, paid into the same purse every upgrade spends (StoryEconomyBridge.GrantCoins).
	firstClearGold: number,
	repeatGold: number,
}

export type Hit = {
	target: string,
	amount: number,
	crit: boolean,
	hp: number,
}

export type Action = {
	actor: string,
	-- "charge": a boss gathers force this turn (`charging` turns left, `phase` 2 when its second form began).
	-- "interrupt": a technique whose stun staggered a boss gathering force (see `results[n].interrupt`).
	kind: "hit" | "heal" | "technique" | "charge" | "interrupt",
	-- For "technique" / "interrupt", `hits` holds only the damage dealt; `results` is everything the cast did.
	hits: { Hit },
	charging: number?,
	phase: number?,
	casterId: string?,
	techniqueId: string?,
	techniqueKind: Techniques.Kind?,
	-- This cast used reduced power after an earlier stagger.
	weakened: boolean?,
	results: { Techniques.Result }?,
}

export type CombatHooks = {
	canTarget: ((target: Unit) -> boolean)?,
	preferWeakestBasicTarget: ((actor: Unit) -> boolean)?,
	shouldDodge: ((actor: Unit, target: Unit, random: () -> number) -> boolean)?,
	modifyTurnSpeed: ((unit: Unit, speed: number) -> number)?,
	modifyDef: ((actor: Unit, target: Unit, def: number) -> number)?,
	bonusCritRate: ((actor: Unit) -> number)?,
	bonusCritDamage: ((actor: Unit) -> number)?,
	modifyDamage: ((actor: Unit, target: Unit, amount: number, isSkill: boolean) -> number)?,
	modifyHeal: ((actor: Unit, target: Unit, amount: number) -> number)?,
	onWound: ((target: Unit, lost: number) -> ())?,
}

export type Battle = {
	units: { Unit },
	byUid: { [string]: Unit },
	round: number,
	hooks: CombatHooks?,
}

-- `gold` is Coins: the one purse shown in the arena wallet and spent on every upgrade.
export type Rewards = {
	gold: number,
	xp: number,
}

local BattleConfig = {}

BattleConfig.STORY_ROUND_CAP = 15
BattleConfig.IDLE_ROUND_CAP = 20
BattleConfig.WAVES_PER_STAGE = 5

-- Coins for one idle wave, or for replaying a cleared stage. Sized against the idle chest, which fills at
-- 2 + stage Coins a minute (StageConfig.coinsPerCycle): watching the arena adds to it, it does not replace it.
function BattleConfig.waveCoins(stage: number): number
	return 1 + math.floor(math.max(1, stage) / 6)
end

-- Coins for the first clear of a stage: half an hour of that stage's idle chest.
function BattleConfig.stageClearCoins(stage: number): number
	return 30 * (2 + math.max(1, math.floor(stage)))
end
BattleConfig.MAX_SQUAD = 5
BattleConfig.ACTION_SECONDS = 0.45
BattleConfig.ROUND_GAP_SECONDS = 0.25
BattleConfig.BETWEEN_BATTLES_SECONDS = 1.6
BattleConfig.INTRO_TIMEOUT_SECONDS = 25
BattleConfig.OUTRO_TIMEOUT_SECONDS = 8
BattleConfig.SPEEDS = { 1, 2 }

BattleConfig.DAMAGE_SCALE = 1.8
-- Unit template stats (hero stats after gear, bonds and Dao Seals) must stay below this to be fought with;
-- whole numbers stay exact in a double well past it.
BattleConfig.MAX_TEMPLATE_STAT = 1e15
BattleConfig.CRIT_CHANCE = 0.12
BattleConfig.CRIT_MULTIPLIER = 1.5
BattleConfig.SUPPORT_HEAL_THRESHOLD = 0.6

BattleConfig.LEVEL_STAT_GROWTH = 1.11
BattleConfig.STAGE_ENEMY_GROWTH = 1.16

-- Hero order doubles as formation: slots 1-2 are the front line, 3-5 the back line.
BattleConfig.StarterSquad = {
	{
		id = "general_wei",
		name = "General Wei",
		faction = "crimson",
		weapon = "spear",
		role = "guardian",
		hp = 760,
		atk = 66,
		def = 34,
		spd = 84,
	},
	{
		id = "iron_monk",
		name = "Iron Monk",
		faction = "gold",
		weapon = "fists",
		role = "guardian",
		hp = 900,
		atk = 50,
		def = 44,
		spd = 78,
	},
	{
		id = "lin_mei",
		name = "Lin Mei",
		faction = "azure",
		weapon = "sword",
		role = "striker",
		hp = 520,
		atk = 72,
		def = 18,
		spd = 112,
	},
	{
		id = "jade_archer",
		name = "Jade Archer",
		faction = "jade",
		weapon = "bow",
		role = "ranged",
		hp = 440,
		atk = 70,
		def = 14,
		spd = 120,
	},
	{
		id = "elder_shen",
		name = "Elder Shen",
		faction = "jade",
		weapon = "staff",
		role = "support",
		hp = 480,
		atk = 54,
		def = 22,
		spd = 96,
	},
} :: { UnitTemplate }

BattleConfig.Mobs = {
	mountain_bandit = {
		id = "mountain_bandit",
		name = "Mountain Bandit",
		faction = "bandit",
		weapon = "saber",
		role = "striker",
		hp = 280,
		atk = 40,
		def = 10,
		spd = 88,
	},
	rogue_cultivator = {
		id = "rogue_cultivator",
		name = "Rogue Cultivator",
		faction = "ink",
		weapon = "sword",
		role = "striker",
		hp = 240,
		atk = 46,
		def = 8,
		spd = 102,
	},
	blood_acolyte = {
		id = "blood_acolyte",
		name = "Blood Cult Acolyte",
		faction = "blood",
		weapon = "spear",
		role = "guardian",
		hp = 340,
		atk = 36,
		def = 16,
		spd = 80,
	},
	poison_disciple = {
		id = "poison_disciple",
		name = "Poison Sect Disciple",
		faction = "violet",
		weapon = "fan",
		role = "ranged",
		hp = 220,
		atk = 48,
		def = 6,
		spd = 108,
	},
	shadow_assassin = {
		id = "shadow_assassin",
		name = "Shadow Assassin",
		faction = "ink",
		weapon = "saber",
		role = "ranged",
		hp = 200,
		atk = 54,
		def = 6,
		spd = 124,
	},
} :: { [string]: UnitTemplate }

local MOB_ROTATION = { "mountain_bandit", "rogue_cultivator", "blood_acolyte", "poison_disciple", "shadow_assassin" }

-- Farm opponents have their own identities and visuals. BattleConfig assigns the combat stats.
export type FarmIdentity = {
	id: string,
	name: string,
	weapon: Weapon,
}

export type FarmRoster = {
	mobs: { FarmIdentity },
	boss: FarmIdentity,
}

export type FarmVisual = {
	worldId: string,
	variant: number,
}

local function enemy(id: string, name: string, weapon: Weapon): FarmIdentity
	return { id = id, name = name, weapon = weapon }
end

-- Mob order follows the five stat templates in BattleConfig's MOB_ROTATION.
local rosters: { [string]: FarmRoster } = {
	world_boxer = {
		mobs = {
			enemy("farm_boxer_gym_brawler", "Gym Brawler", "fists"),
			enemy("farm_boxer_counterpuncher", "Counterpuncher", "fists"),
			enemy("farm_boxer_heavyweight", "Heavyweight Sparrer", "fists"),
			enemy("farm_boxer_outboxer", "Distance Boxer", "fists"),
			enemy("farm_boxer_southpaw", "Southpaw Contender", "fists"),
		},
		boss = enemy("farm_boxer_boss", "Gym Champion", "fists"),
	},
	world_lookism = {
		mobs = {
			enemy("farm_lookism_turf_runner", "Turf Runner", "fists"),
			enemy("farm_lookism_alley_scrapper", "Alley Scrapper", "fists"),
			enemy("farm_lookism_crew_bouncer", "Crew Bouncer", "fists"),
			enemy("farm_lookism_rooftop_scout", "Rooftop Scout", "fists"),
			enemy("farm_lookism_affiliate_hitter", "Affiliate Hitter", "fists"),
		},
		boss = enemy("farm_lookism_boss", "Crew Captain", "fists"),
	},
	world_unordinary = {
		mobs = {
			enemy("farm_unordinary_aura_duelist", "Aura Duelist", "fists"),
			enemy("farm_unordinary_phase_runner", "Phase Runner", "fists"),
			enemy("farm_unordinary_barrier_guard", "Barrier Guard", "fists"),
			enemy("farm_unordinary_beam_caster", "Beam Caster", "fan"),
			enemy("farm_unordinary_volt_scout", "Volt Scout", "fan"),
		},
		boss = enemy("farm_unordinary_boss", "Elite Aura Duelist", "fists"),
	},
	world_eleceed = {
		mobs = {
			enemy("farm_eleceed_academy_sparrer", "Academy Sparrer", "fists"),
			enemy("farm_eleceed_wind_runner", "Wind Runner", "fists"),
			enemy("farm_eleceed_iron_awakened", "Iron Awakened", "fists"),
			enemy("farm_eleceed_frost_caster", "Frost Caster", "fan"),
			enemy("farm_eleceed_force_agent", "Force Agent", "fan"),
		},
		boss = enemy("farm_eleceed_boss", "Academy Ace", "fists"),
	},
	world_tbate = {
		mobs = {
			enemy("farm_tbate_dungeon_raider", "Dungeon Raider", "saber"),
			enemy("farm_tbate_mana_duelist", "Mana Duelist", "sword"),
			enemy("farm_tbate_relic_guard", "Relic Guard", "spear"),
			enemy("farm_tbate_ember_mage", "Ember Mage", "fan"),
			enemy("farm_tbate_canopy_archer", "Canopy Archer", "bow"),
		},
		boss = enemy("farm_tbate_boss", "Relic Guardian", "sword"),
	},
	world_orv = {
		mobs = {
			enemy("farm_orv_station_raider", "Station Raider", "staff"),
			enemy("farm_orv_scenario_duelist", "Scenario Duelist", "sword"),
			enemy("farm_orv_incarnation_guard", "Incarnation Guard", "spear"),
			enemy("farm_orv_stigma_caster", "Stigma Caster", "fan"),
			enemy("farm_orv_fable_hunter", "Fable Hunter", "bow"),
		},
		boss = enemy("farm_orv_boss", "Scenario Overlord", "sword"),
	},
	world_sololeveling = {
		mobs = {
			enemy("farm_sololeveling_gate_goblin", "Gate Goblin", "saber"),
			enemy("farm_sololeveling_ice_elf_skirmisher", "Ice Elf Skirmisher", "sword"),
			enemy("farm_sololeveling_dungeon_sentinel", "Dungeon Sentinel", "spear"),
			enemy("farm_sololeveling_gate_shaman", "Gate Shaman", "fan"),
			enemy("farm_sololeveling_ant_stalker", "Ant Stalker", "fists"),
		},
		boss = enemy("farm_sololeveling_boss", "Dungeon Commander", "sword"),
	},
}

function BattleConfig.getIdleFarmRoster(worldId: string?): FarmRoster
	return rosters[worldId or "world_boxer"] or rosters.world_boxer
end

local visuals: { [string]: FarmVisual } = {}
for worldId, roster in rosters do
	for variant, mob in roster.mobs do
		local visual = { worldId = worldId, variant = variant }
		visuals[mob.id] = visual
	end
	local visual = { worldId = worldId, variant = #roster.mobs + 1 }
	visuals[roster.boss.id] = visual
end

function BattleConfig.getIdleFarmVisual(id: string?): FarmVisual?
	return if id then visuals[id] else nil
end

local function boss(
	id: string,
	name: string,
	faction: string,
	weapon: Weapon,
	hp: number,
	atk: number,
	def: number,
	spd: number
): UnitTemplate
	return {
		id = id,
		name = name,
		faction = faction,
		weapon = weapon,
		role = "boss",
		hp = hp,
		atk = atk,
		def = def,
		spd = spd,
	}
end

local function line(speaker: string, side: Side, text: string): DialogueLine
	return { speaker = speaker, side = side, line = text }
end

-- Boss stats are stage-1 values; `getStoryStage` scales them by stage.
local STORY: { { any } } = {
	{
		"Black Pine Pass",
		boss("iron_fang_gou", "Iron Fang Gou", "bandit", "saber", 1500, 52, 14, 90),
		"Fang Rush",
		{ "mountain_bandit", "mountain_bandit" },
		"This pass is mine. Pay in silver or in blood.",
		"Lin Mei",
		"We brought neither. Draw.",
		"Lin Mei",
		"The pass is open. Keep moving.",
		"Cut down by children...",
	},
	{
		"Willow Ferry",
		boss("river_serpent_lu", "River Serpent Lu", "ink", "spear", 1450, 56, 14, 100),
		"Coiling Tide",
		{ "rogue_cultivator", "mountain_bandit" },
		"No one crosses the river without my leave.",
		"General Wei",
		"Then we take the ferry by force.",
		"General Wei",
		"Ferry's ours. Load the boat.",
		"The river keeps what it takes.",
	},
	{
		"Grey Ash Temple",
		boss("fallen_abbot_kong", "Fallen Abbot Kong", "gold", "staff", 1650, 50, 22, 82),
		"Ash Bell Strike",
		{ "blood_acolyte", "rogue_cultivator" },
		"The Buddha left this temple. So will you.",
		"Iron Monk",
		"You wear the robe. You forgot the vow.",
		"Iron Monk",
		"Rest now, brother. The bell is quiet.",
		"Kneel. Repent. Burn.",
	},
	{
		"Southwind Market",
		boss("poison_widow_hua", "Poison Widow Hua", "violet", "fan", 1400, 62, 12, 110),
		"Nightshade Veil",
		{ "poison_disciple", "poison_disciple" },
		"Every cup in this market is mine to sweeten.",
		"Elder Shen",
		"Hold your breath. Strike fast.",
		"Elder Shen",
		"Burn her stalls. Leave no vial whole.",
		"Sleep. The poison is kind.",
	},
	{
		"Iron Blood Fortress",
		boss("iron_blood_warlord", "Iron Blood Warlord", "blood", "guandao", 1750, 58, 20, 84),
		"Iron Blood Sweep",
		{ "blood_acolyte", "blood_acolyte", "mountain_bandit" },
		"My walls were built on the bones of heroes.",
		"General Wei",
		"Then we add one more. Yours.",
		"General Wei",
		"The fortress falls. Raise our banner.",
		"More bones for my walls.",
	},
	{
		"Misty Bamboo Grove",
		boss("shadow_blade_mo", "Shadow Blade Mo", "ink", "sword", 1650, 66, 14, 124),
		"Thousand Leaf Cut",
		{ "shadow_assassin", "shadow_assassin", "rogue_cultivator" },
		"You will not see the blade that ends you.",
		"Jade Archer",
		"I don't need to see it. Just you.",
		"Jade Archer",
		"Clear sky over the grove again.",
		"The mist swallows another fool.",
	},
	{
		"Frozen Peak Gate",
		boss("frost_palm_bai", "Frost Palm Elder Bai", "azure", "fists", 1850, 60, 24, 92),
		"Frost Palm",
		{ "rogue_cultivator", "blood_acolyte", "rogue_cultivator" },
		"The gate opens for the worthy. You are not.",
		"Lin Mei",
		"Then we prove it on your palms.",
		"Lin Mei",
		"The gate opens. Mind the ice.",
		"Freeze, and be forgotten.",
	},
	{
		"Red Sand Canyon",
		boss("desert_hawk_khan", "Desert Hawk Khan", "bandit", "bow", 1600, 70, 14, 118),
		"Hawk Rain",
		{ "mountain_bandit", "shadow_assassin", "mountain_bandit" },
		"My arrows find water before you do.",
		"Iron Monk",
		"Shoot. My skin is older than your bow.",
		"Iron Monk",
		"The canyon is quiet. Drink, then march.",
		"Bleach their bones in the sun.",
	},
	{
		"Nine Bells Tower",
		boss("bellkeeper_ruan", "Bellkeeper Ruan", "gold", "staff", 1950, 62, 26, 86),
		"Ninth Bell",
		{ "blood_acolyte", "poison_disciple", "blood_acolyte" },
		"When the ninth bell rings, your hearts stop.",
		"Elder Shen",
		"Then we finish before the eighth.",
		"Elder Shen",
		"Silence the bells. We climb on.",
		"Dong. Dong. Dong.",
	},
	{
		"Crimson Lotus Hall",
		boss("crimson_lotus_elder", "Crimson Lotus Elder", "crimson", "sword", 2100, 68, 24, 104),
		"Lotus Bloom Blade",
		{ "rogue_cultivator", "poison_disciple", "shadow_assassin" },
		"The lotus blooms red. Today it blooms for you.",
		"Lin Mei",
		"Your petals fall first, Elder.",
		"Lin Mei",
		"The Crimson Lotus wilts. Onward.",
		"Another petal for my pond.",
	},
	{
		"Thunder Cliff",
		boss("thunder_fist_lei", "Thunder Fist Lei", "azure", "fists", 2200, 72, 24, 96),
		"Heaven Splitting Fist",
		{ "blood_acolyte", "mountain_bandit", "blood_acolyte" },
		"Every storm on this cliff answers my fist.",
		"General Wei",
		"Storms pass. Soldiers stay.",
		"General Wei",
		"The cliff is ours. Hold the high ground.",
		"Thunder does not miss.",
	},
	{
		"Ghost Lantern Road",
		boss("lantern_witch_yin", "Lantern Witch Yin", "violet", "fan", 1950, 78, 16, 120),
		"Soul Lantern",
		{ "poison_disciple", "shadow_assassin", "poison_disciple" },
		"Follow the lanterns. They lead to my door.",
		"Jade Archer",
		"I'll shoot out every last one.",
		"Jade Archer",
		"The road is dark. Good. We march unseen.",
		"Another light for my road.",
	},
	{
		"Heaven's Ladder",
		boss("sword_saint_shade", "Sword Saint's Shade", "ink", "sword", 2300, 80, 26, 116),
		"Heavenly Sword Rain",
		{ "rogue_cultivator", "shadow_assassin", "rogue_cultivator", "blood_acolyte" },
		"Ten thousand steps. None of you will reach the top.",
		"Lin Mei",
		"I only need to reach you.",
		"Lin Mei",
		"The shade bows. The ladder is ours.",
		"Fall back to the bottom.",
	},
	{
		"Blood Moon Altar",
		boss("demon_herald", "Demon Sect Herald", "blood", "saber", 2400, 82, 26, 106),
		"Blood Moon Rite",
		{ "blood_acolyte", "poison_disciple", "shadow_assassin", "blood_acolyte" },
		"The Sovereign wakes at moonrise. You are the offering.",
		"Elder Shen",
		"Then we end the rite before it starts.",
		"Elder Shen",
		"The altar is broken. One gate left.",
		"The moon drinks deep tonight.",
	},
	{
		"Demon Sect Throne",
		boss("demon_sovereign", "Demon Sect Sovereign", "violet", "guandao", 2800, 86, 30, 100),
		"Ten Hells Sweep",
		{ "shadow_assassin", "blood_acolyte", "poison_disciple", "blood_acolyte" },
		"Kneel, and I may let you serve me.",
		"General Wei",
		"We came to end you. Not to kneel.",
		"General Wei",
		"The throne is empty. The murim breathes again.",
		"Kneel. As all things do.",
	},
}

BattleConfig.STORY_STAGE_COUNT = #STORY

local function stageScale(stage: number): number
	return BattleConfig.STAGE_ENEMY_GROWTH ^ (stage - 1)
end

function BattleConfig.getStoryStage(stage: number): StoryStage
	local index = math.max(1, math.floor(stage))
	local loop = (index - 1) // #STORY
	local entry = STORY[((index - 1) % #STORY) + 1]
	local template = entry[2] :: UnitTemplate
	local name = entry[1] :: string
	if loop > 0 then
		name ..= ` {string.rep("I", math.min(loop + 1, 3))}`
	end
	local bossSpeaker = template.name
	local heroSpeaker = entry[6] :: string
	local victorySpeaker = entry[8] :: string
	return {
		index = index,
		name = name,
		boss = template,
		skill = entry[3] :: string,
		minions = entry[4] :: { string },
		intro = {
			line(bossSpeaker, "enemy", entry[5] :: string),
			line(heroSpeaker, "ally", entry[7] :: string),
		},
		victory = line(victorySpeaker, "ally", entry[9] :: string),
		defeat = line(bossSpeaker, "enemy", entry[10] :: string),
		firstClearGold = BattleConfig.stageClearCoins(index),
		repeatGold = BattleConfig.waveCoins(index),
	}
end

function BattleConfig.levelMultiplier(level: number): number
	return BattleConfig.LEVEL_STAT_GROWTH ^ (math.max(1, level) - 1)
end

function BattleConfig.xpToNext(level: number): number
	return math.floor(40 * 1.12 ^ (math.max(1, level) - 1))
end

function BattleConfig.idleWaveRewards(stage: number, _wave: number): Rewards
	return {
		gold = BattleConfig.waveCoins(stage),
		xp = math.floor(12 * 1.16 ^ (stage - 1)),
	}
end

function BattleConfig.unitPower(unit: { hp: number, atk: number, def: number, spd: number }): number
	return math.floor(unit.hp * 0.25 + unit.atk * 4 + unit.def * 3 + unit.spd * 1.5)
end

local function makeUnit(template: UnitTemplate, side: Side, slot: number, scale: number, isBoss: boolean): Unit
	local hp = math.floor(template.hp * scale)
	return {
		uid = `{if side == "ally" then "a" else "e"}{slot}`,
		id = template.id,
		name = template.name,
		faction = template.faction,
		weapon = template.weapon,
		role = template.role,
		side = side,
		slot = slot,
		hp = hp,
		maxHp = hp,
		atk = math.floor(template.atk * scale),
		def = math.floor(template.def * scale),
		spd = template.spd,
		isBoss = isBoss,
		actions = 0,
		energy = Techniques.gain(0, template.startingEnergy or 0),
		shield = 0,
		stun = 0,
		-- Unblinking heroes (Ah Yu) are steadfast from the first action to the last: no stun takes.
		stunGuard = if not isBoss
				and side == "ally"
				and Techniques.Unblinking[template.id]
			then Techniques.UNBLINKING_GUARD
			else 0,
		staggered = false,
		charging = 0,
		phase = 1,
		raged = false,
		mastery = if isBoss then 0 else Techniques.sanitizeMastery(template.mastery),
	}
end

function BattleConfig.buildSquad(templates: { UnitTemplate }, level: number): { Unit }
	local scale = BattleConfig.levelMultiplier(level)
	local squad = {}
	for slot, template in templates do
		if slot > BattleConfig.MAX_SQUAD then
			break
		end
		table.insert(squad, makeUnit(template, "ally", slot, scale, false))
	end
	return squad
end

-- Multipliers on a squad's stats for one fight. 1 leaves a stat as it is. With `faction`, every unit of
-- another faction is also scaled by `outsider` on all three stats (門派試煉 Sect Trials).
export type Boost = { atk: number, hp: number, def: number, faction: string?, outsider: number? }

-- Scales a freshly built squad in place, before the battle starts. Results are whole numbers; a unit keeps
-- at least 1 ATK and 1 HP.
function BattleConfig.boostSquad(squad: { Unit }, boost: Boost)
	for _, unit in squad do
		local share = if boost.faction and unit.faction ~= boost.faction then boost.outsider or 1 else 1
		unit.atk = math.max(1, math.floor(unit.atk * boost.atk * share))
		unit.def = math.floor(unit.def * boost.def * share)
		unit.maxHp = math.max(1, math.floor(unit.maxHp * boost.hp * share))
		unit.hp = unit.maxHp
	end
end

function BattleConfig.idleWaveSize(wave: number): number
	return math.clamp(2 + math.ceil(wave / 2), 3, BattleConfig.MAX_SQUAD)
end

local function makeFarmUnit(
	base: UnitTemplate,
	identity: FarmIdentity,
	slot: number,
	scale: number,
	isBoss: boolean
): Unit
	local template = table.clone(base)
	template.id = identity.id
	template.name = identity.name
	template.weapon = identity.weapon
	return makeUnit(template, "enemy", slot, scale, isBoss)
end

function BattleConfig.buildIdleWave(stage: number, wave: number, worldId: string?): { Unit }
	local scale = stageScale(stage) * (0.9 + 0.05 * (wave - 1))
	local roster = BattleConfig.getIdleFarmRoster(worldId)
	local enemies = {}
	for slot = 1, BattleConfig.idleWaveSize(wave) do
		local index = ((stage + wave + slot - 3) % #MOB_ROTATION) + 1
		table.insert(
			enemies,
			makeFarmUnit(BattleConfig.Mobs[MOB_ROTATION[index]], roster.mobs[index], slot, scale, false)
		)
	end
	return enemies
end

function BattleConfig.buildIdleBoss(stage: number, worldId: string?): { Unit }
	local stageTemplate = BattleConfig.getStoryStage(stage)
	local scale = stageScale(stage)
	local roster = BattleConfig.getIdleFarmRoster(worldId)
	local gateBoss = makeFarmUnit(stageTemplate.boss, roster.boss, 1, scale, true)
	-- Keep the gate's original combat timing and targeting under the farm boss's name.
	gateBoss.techniqueOverride = Techniques.get(stageTemplate.boss.id, true)
	local enemies = { gateBoss }
	for index, mobId in stageTemplate.minions do
		local variant = assert(table.find(MOB_ROTATION, mobId), "Missing farm equivalent for " .. mobId)
		table.insert(enemies, makeFarmUnit(BattleConfig.Mobs[mobId], roster.mobs[variant], index + 1, scale, false))
	end
	return enemies
end

function BattleConfig.buildStoryEnemies(stage: number): { Unit }
	local story = BattleConfig.getStoryStage(stage)
	local scale = stageScale(stage)
	local enemies = { makeUnit(story.boss, "enemy", 1, scale, true) }
	for index, mobId in story.minions do
		table.insert(enemies, makeUnit(BattleConfig.Mobs[mobId], "enemy", index + 1, scale, false))
	end
	return enemies
end

function BattleConfig.newBattle(allies: { Unit }, enemies: { Unit }): Battle
	local units = {}
	local byUid = {}
	for _, unit in allies do
		table.insert(units, unit)
		byUid[unit.uid] = unit
	end
	for _, unit in enemies do
		table.insert(units, unit)
		byUid[unit.uid] = unit
	end
	return { units = units, byUid = byUid, round = 0 }
end

function BattleConfig.turnOrder(battle: Battle): { Unit }
	local order = {}
	local modifyTurnSpeed = if battle.hooks then battle.hooks.modifyTurnSpeed else nil
	local turnSpeeds: { [Unit]: number }? = if modifyTurnSpeed then {} else nil
	for _, unit in battle.units do
		if unit.hp > 0 then
			table.insert(order, unit)
			if turnSpeeds and modifyTurnSpeed then
				turnSpeeds[unit] = modifyTurnSpeed(unit, unit.spd)
			end
		end
	end
	table.sort(order, function(a, b)
		local aSpeed = if turnSpeeds then turnSpeeds[a] else a.spd
		local bSpeed = if turnSpeeds then turnSpeeds[b] else b.spd
		if aSpeed ~= bSpeed then
			return aSpeed > bSpeed
		end
		if a.side ~= b.side then
			return a.side == "ally"
		end
		return a.slot < b.slot
	end)
	return order
end

local function living(battle: Battle, side: Side): { Unit }
	local result = {}
	for _, unit in battle.units do
		if unit.side == side and unit.hp > 0 then
			table.insert(result, unit)
		end
	end
	return result
end

function BattleConfig.outcome(battle: Battle): ("victory" | "defeat")?
	if #living(battle, "enemy") == 0 then
		return "victory"
	end
	if #living(battle, "ally") == 0 then
		return "defeat"
	end
	return nil
end

-- 相剋 Sect counters: a unit deals COUNTER_BONUS more damage to the sect its own sect counters. Keys and
-- values are battle factions (LineupBattleSquad maps Mount Hua, Wudang, Tang and Blood to them); foes of
-- any other faction neither counter nor are countered.
BattleConfig.COUNTER_BONUS = 0.15
BattleConfig.COUNTERS = {
	jade = "blood", -- Mount Hua's righteous sword purges the Blood Sect
	blood = "azure", -- Blood arts corrode Wudang's soft inner force
	azure = "crimson", -- Wudang's yielding turns aside the Tang Clan's hidden weapons
	crimson = "jade", -- Tang poisons and needles outreach Mount Hua's blades
} :: { [string]: string }

-- The hero sect each battle faction stands for, as players are shown it (HeroRoster.Factions `short`).
BattleConfig.SECT_NAMES = {
	jade = "Mount Hua",
	azure = "Wudang",
	crimson = "Tang",
	blood = "Blood",
} :: { [string]: string }

-- The battle faction that counters `target`; nil when nothing does.
function BattleConfig.counteredBy(target: unknown): string?
	for attacker, countered in BattleConfig.COUNTERS do
		if countered == target then
			return attacker
		end
	end
	return nil
end

-- "Weak: Mount Hua" for a foe of `target` faction: the sect whose heroes deal COUNTER_BONUS more to it.
-- nil when no sect counters it.
function BattleConfig.counterHint(target: unknown): string?
	local attacker = BattleConfig.counteredBy(target)
	local name = if attacker then BattleConfig.SECT_NAMES[attacker] else nil
	return if name then `Weak: {name}` else nil
end

-- Damage multiplier for an attacker of `attacker` faction striking a `target` faction unit.
function BattleConfig.counterMultiplier(attacker: string, target: string): number
	return if BattleConfig.COUNTERS[attacker] == target then 1 + BattleConfig.COUNTER_BONUS else 1
end

function BattleConfig.damage(atk: number, def: number, roll: number, crit: boolean): number
	local base = atk * atk / (atk + def)
	local variance = 0.92 + roll * 0.16
	local amount = base * BattleConfig.DAMAGE_SCALE * variance * (if crit then BattleConfig.CRIT_MULTIPLIER else 1)
	return math.max(1, math.floor(amount))
end

local function filterTargetable(battle: Battle, foes: { Unit }): { Unit }
	local hooks = battle.hooks
	if not hooks or not hooks.canTarget then
		return foes
	end
	local filtered: { Unit } = {}
	for _, foe in foes do
		if hooks.canTarget(foe) then
			table.insert(filtered, foe)
		end
	end
	return if #filtered > 0 then filtered else foes
end

local function pickTarget(battle: Battle, actor: Unit, foes: { Unit }): Unit
	local pool = filterTargetable(battle, foes)
	local preferWeakest = if battle.hooks then battle.hooks.preferWeakestBasicTarget else nil
	if actor.role == "ranged" or (preferWeakest and preferWeakest(actor)) then
		local weakest = pool[1]
		for _, foe in pool do
			if foe.hp < weakest.hp then
				weakest = foe
			end
		end
		return weakest
	end
	-- Melee hits the front line first: lowest slot that is still standing.
	local front = pool[1]
	for _, foe in pool do
		if foe.slot < front.slot then
			front = foe
		end
	end
	return front
end

local function techniqueFor(unit: Unit): Techniques.Technique?
	return unit.techniqueOverride or Techniques.get(unit.id, unit.isBoss)
end

-- Inner Energy only builds on units that have a technique to spend it on.
local function charge(unit: Unit, amount: number)
	if unit.hp > 0 and techniqueFor(unit) then
		unit.energy = Techniques.gain(unit.energy, amount)
	end
end

-- Share of the unit's meter that is full (0..1); nil when it has no technique.
function BattleConfig.energyRatio(unit: Unit): number?
	local technique = techniqueFor(unit)
	return if technique then Techniques.ratio(unit.energy, technique.energyCost) else nil
end

-- Takes `amount` off the target, shield first. Returns the HP actually lost.
function BattleConfig.wound(battle: Battle, target: Unit, amount: number, noCharge: boolean?): number
	local absorbed = math.min(target.shield, amount)
	target.shield -= absorbed
	local lost = math.min(target.hp, amount - absorbed)
	target.hp -= lost
	if not noCharge then
		charge(target, Techniques.ENERGY_PER_HIT_TAKEN)
	end
	local hooks = battle.hooks
	if hooks and hooks.onWound then
		hooks.onWound(target, lost)
	end
	return lost
end

local function strike(battle: Battle, actor: Unit, target: Unit, random: () -> number, power: number): Hit
	local hooks = battle.hooks
	if hooks and hooks.shouldDodge and hooks.shouldDodge(actor, target, random) then
		return { target = target.uid, amount = 0, crit = false, hp = target.hp }
	end
	local critChance = BattleConfig.CRIT_CHANCE
		+ (if hooks and hooks.bonusCritRate then hooks.bonusCritRate(actor) else 0)
	local crit = random() < critChance
	local def = if hooks and hooks.modifyDef then hooks.modifyDef(actor, target, target.def) else target.def
	local raw = BattleConfig.damage(actor.atk, def, random(), crit)
		* power
		* BattleConfig.counterMultiplier(actor.faction, target.faction)
	if crit and hooks and hooks.bonusCritDamage then
		raw *= 1 + hooks.bonusCritDamage(actor)
	end
	if hooks and hooks.modifyDamage then
		raw = hooks.modifyDamage(actor, target, raw, false)
	end
	local amount = BattleConfig.wound(battle, target, math.max(1, math.floor(raw)))
	return { target = target.uid, amount = amount, crit = crit, hp = target.hp }
end

-- Applies a cast's results to the battle and stamps each with the target's HP afterwards.
local function cast(
	battle: Battle,
	actor: Unit,
	technique: Techniques.Technique,
	foes: { Unit },
	random: () -> number
): Action
	actor.energy = 0
	-- The resolver reads only the `Techniques.Fighter` fields of a unit; arrays are invariant, hence the casts.
	local allies = living(battle, actor.side) :: { any }
	local targetFoes = filterTargetable(battle, foes)
	local results = Techniques.resolve(technique, actor, allies, targetFoes :: { any }, random)
	local weakened = actor.staggered
	local power = if weakened then Techniques.STAGGER_POWER else 1
	actor.staggered = false
	-- 參悟 A studied technique deals, heals and shields more.
	local mastery = Techniques.masteryMultiplier(actor.mastery)
	local hooks = battle.hooks
	local hits: { Hit } = {}
	local interrupted = false
	for _, result in results do
		local target = battle.byUid[result.targetId]
		local dodged = false
		if result.damage then
			if hooks and hooks.shouldDodge and hooks.shouldDodge(actor, target, random) then
				dodged = true
				result.damage = 0
				result.stunTurns = nil
				table.insert(hits, { target = target.uid, amount = 0, crit = false, hp = target.hp })
			else
				local raw = result.damage :: number
					* power
					* mastery
					* BattleConfig.counterMultiplier(actor.faction, target.faction)
				if hooks and hooks.modifyDamage then
					raw = hooks.modifyDamage(actor, target, raw, true)
				end
				result.damage = BattleConfig.wound(battle, target, math.max(1, math.floor(raw)))
				table.insert(
					hits,
					{ target = target.uid, amount = result.damage :: number, crit = false, hp = target.hp }
				)
			end
		end
		if result.heal then
			local healAmt = math.floor(result.heal :: number * mastery)
			if hooks and hooks.modifyHeal then
				healAmt = math.max(1, math.floor(hooks.modifyHeal(actor, target, healAmt)))
			end
			result.heal = healAmt
			target.hp = math.min(target.maxHp, target.hp + healAmt)
		end
		if result.shield then
			result.shield = math.floor(result.shield * mastery)
			target.shield = math.max(target.shield, result.shield :: number)
		end
		if not dodged and result.stunTurns and target.hp > 0 then
			if target.stun > 0 or target.stunGuard > 0 then
				-- Steadfast (抗): the stun does not take.
				result.stunTurns = nil
				result.resisted = true
			elseif target.charging > 0 then
				-- Staggered, not stopped: the boss keeps its turn and its force, and gathers again
				-- steadfast, but the technique it then unleashes is weakened.
				target.charging = 0
				target.staggered = true
				target.stunGuard = Techniques.STEADFAST_TURNS
				result.stunTurns = nil
				result.interrupt = true
				interrupted = true
			else
				target.stun = result.stunTurns
			end
		end
		if result.rage and not target.raged then
			target.raged = true
			target.atk = math.floor(target.atk * result.rage)
		end
		result.hp = target.hp
	end
	return {
		actor = actor.uid,
		kind = if interrupted then "interrupt" else "technique",
		hits = hits,
		casterId = actor.uid,
		techniqueId = actor.id,
		techniqueKind = if actor.techniqueOverride then technique.kind else nil,
		weakened = if weakened then true else nil,
		results = results,
	}
end

-- Resolves one unit's turn and mutates HP in `battle`. `random` returns a float in [0, 1).
function BattleConfig.act(battle: Battle, actor: Unit, random: () -> number): Action?
	if actor.hp <= 0 then
		return nil
	end
	local foeSide: Side = if actor.side == "ally" then "enemy" else "ally"
	local foes = living(battle, foeSide)
	if #foes == 0 then
		return nil
	end
	if actor.stun > 0 then
		-- A stunned unit loses its turn, then is steadfast (抗) for STEADFAST_TURNS actions.
		actor.stun -= 1
		actor.stunGuard = Techniques.STEADFAST_TURNS
		return nil
	end
	actor.stunGuard = math.max(0, actor.stunGuard - 1)
	actor.actions += 1

	local technique = techniqueFor(actor)
	if technique and technique.chargeTurns then
		-- A boss gathers force for `chargeTurns` turns (attacking in none of them), then unleashes.
		if actor.charging > 0 then
			actor.charging -= 1
			if actor.charging == 0 then
				return cast(battle, actor, technique, foes, random)
			end
			return { actor = actor.uid, kind = "charge", hits = {}, techniqueId = actor.id, charging = actor.charging }
		end
		local secondForm = actor.phase == 1 and actor.hp < actor.maxHp * Techniques.PHASE_TWO_HP
		if secondForm then
			actor.phase = 2
		end
		if secondForm or actor.energy >= technique.energyCost then
			actor.energy = technique.energyCost
			actor.charging = technique.chargeTurns
			return {
				actor = actor.uid,
				kind = "charge",
				hits = {},
				techniqueId = actor.id,
				charging = actor.charging,
				phase = if secondForm then 2 else nil,
			}
		end
	elseif technique and actor.energy >= technique.energyCost then
		return cast(battle, actor, technique, foes, random)
	end
	charge(actor, Techniques.ENERGY_PER_ATTACK)

	if actor.role == "support" then
		local wounded: Unit? = nil
		for _, ally in living(battle, actor.side) do
			local ratio = ally.hp / ally.maxHp
			if
				ratio < BattleConfig.SUPPORT_HEAL_THRESHOLD and (wounded == nil or ratio < wounded.hp / wounded.maxHp)
			then
				wounded = ally
			end
		end
		if wounded then
			local amount = math.floor(actor.atk * 1.8)
			local hooks = battle.hooks
			if hooks and hooks.modifyHeal then
				amount = math.max(1, math.floor(hooks.modifyHeal(actor, wounded, amount)))
			end
			wounded.hp = math.min(wounded.maxHp, wounded.hp + amount)
			return {
				actor = actor.uid,
				kind = "heal",
				hits = { { target = wounded.uid, amount = amount, crit = false, hp = wounded.hp } },
			}
		end
	end

	return {
		actor = actor.uid,
		kind = "hit",
		hits = { strike(battle, actor, pickTarget(battle, actor, foes), random, 1) },
	}
end

function BattleConfig.sideHp(battle: Battle, side: Side): (number, number)
	local hp, maxHp = 0, 0
	for _, unit in battle.units do
		if unit.side == side then
			hp += unit.hp
			maxHp += unit.maxHp
		end
	end
	return hp, maxHp
end

return BattleConfig
