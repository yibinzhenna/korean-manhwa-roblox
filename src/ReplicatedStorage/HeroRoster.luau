--!strict

-- Murim Heroes: 19 martial artists across four factions, their art specs and progression math.
-- Pure data + formulas shared by HeroLineupService (authoritative) and HeroesLineupUI (display only).

local HeroUpgradeConfig = require(script.Parent.HeroUpgradeConfig)

export type StatKey = "ATK" | "HP" | "DEF" | "SPD"
export type Stats = { ATK: number, HP: number, DEF: number, SPD: number }

export type Faction = {
	id: string,
	name: string,
	short: string,
	hanzi: string,
	color: Color3,
}

export type Rarity = {
	id: string,
	label: string,
	order: number,
	color: Color3,
	statMultiplier: number,
	unlockShards: number,
	recruitWeight: number,
}

export type Style = {
	id: string,
	name: string,
	hanzi: string,
}

export type Skill = {
	name: string,
	description: string,
}

export type PassiveSkill = Skill & {
	unlockLevel: number,
	stat: string?,
	pct: number?,
	effect: string?,
	value: number?,
	threshold: number?,
	turns: number?,
	scope: string?,
}

export type WeaponShape = "Jian" | "Spear" | "Guandao" | "Fan" | "Needles" | "Saber" | "Staff" | "Claw" | "Chain"
export type Headgear = "Topknot" | "Crown" | "Hood" | "Veil" | "BambooHat" | "LongHair" | "Helm" | "Bun"

export type Visual = {
	robe: Color3,
	trim: Color3,
	sash: Color3,
	skin: Color3,
	hair: Color3,
	aura: Color3,
	ribbon: Color3,
	weapon: WeaponShape,
	weaponColor: Color3,
	headgear: Headgear,
}

export type Hero = {
	id: string,
	name: string,
	chineseName: string,
	-- Signature technique shown by the arena callout banner (display only).
	techniqueName: string,
	techniqueHanzi: string,
	title: string,
	faction: string,
	rarity: string,
	availability: ("standard" | "limited")?,
	roles: string,
	style: string,
	base: Stats,
	active: Skill,
	passives: { PassiveSkill },
	visual: Visual,
}

export type GearLevels = { weapon: number, robe: number, talisman: number }

export type GearSlot = {
	id: string,
	name: string,
	hanzi: string,
	bonus: { [string]: number },
}

local rgb = Color3.fromRGB

local HeroRoster = {
	TEAM_SIZE = 5,
	TEAM_COUNT = 4,
	MAX_STARS = 5,
	MAX_GEAR_LEVEL = 10,
	-- Level cap at each star tier (index = stars).
	LEVEL_CAPS = { 100, 125, 150, 175, 200 },
	-- Shards and Gold to go from star N to N+1 (index = current stars).
	STAR_UP_SHARDS = { 10, 20, 40, 80 },
	STAR_UP_GOLD = { 1000, 3000, 8000, 20000 },
	STAR_STAT_BONUS = 0.12,
	LEVEL_STAT_GROWTH = 0.06,
	RECRUIT_GOLD_COST = 800,
	RECRUIT_GEM_COST = 80,
	RECRUIT_SHARDS = 5,
	-- 化魂 Shard exchange: Coins for each shard of a hero already at MAX_STARS, which nothing else can
	-- spend. Every rate stays under RECRUIT_GOLD_COST / RECRUIT_SHARDS, so Recruit and exchange never
	-- make a profit loop.
	SHARD_EXCHANGE_COINS = { Rare = 40, Epic = 60, Legendary = 100, Mythic = 150 } :: { [string]: number },
	STAT_ORDER = { "ATK", "HP", "DEF", "SPD" } :: { StatKey },
	STARTERS = { "lin_mei", "elder_yun", "zhang_qing", "elder_shen", "tang_lian" },
}

HeroRoster.FactionOrder = { "MountHua", "Wudang", "Tang", "Blood" }

HeroRoster.Factions = {
	MountHua = { id = "MountHua", name = "Mount Hua", short = "Mount Hua", hanzi = "華", color = rgb(61, 139, 104) },
	Wudang = { id = "Wudang", name = "Wudang", short = "Wudang", hanzi = "武", color = rgb(58, 110, 165) },
	Tang = { id = "Tang", name = "Tang Clan", short = "Tang", hanzi = "唐", color = rgb(185, 55, 40) },
	Blood = { id = "Blood", name = "Blood Sect", short = "Blood", hanzi = "血", color = rgb(110, 59, 139) },
} :: { [string]: Faction }

HeroRoster.RarityOrder = { "Rare", "Epic", "Legendary", "Mythic" }

HeroRoster.Rarities = {
	Rare = {
		id = "Rare",
		label = "Rare",
		order = 1,
		color = rgb(88, 132, 176),
		statMultiplier = 1,
		unlockShards = 10,
		recruitWeight = 50,
	},
	Epic = {
		id = "Epic",
		label = "Epic",
		order = 2,
		color = rgb(140, 92, 170),
		statMultiplier = 1.18,
		unlockShards = 20,
		recruitWeight = 30,
	},
	Legendary = {
		id = "Legendary",
		label = "Legendary",
		order = 3,
		color = rgb(206, 150, 54),
		statMultiplier = 1.4,
		unlockShards = 30,
		recruitWeight = 15,
	},
	Mythic = {
		id = "Mythic",
		label = "Mythic",
		order = 4,
		color = rgb(196, 64, 52),
		statMultiplier = 1.7,
		unlockShards = 50,
		recruitWeight = 5,
	},
} :: { [string]: Rarity }

HeroRoster.Styles = {
	Command = { id = "Command", name = "Command", hanzi = "令" },
	Swift = { id = "Swift", name = "Swift", hanzi = "疾" },
	Bastion = { id = "Bastion", name = "Bastion", hanzi = "盾" },
	Arcane = { id = "Arcane", name = "Arcane", hanzi = "玄" },
} :: { [string]: Style }

HeroRoster.GearSlots = {
	{ id = "weapon", name = "Weapon", hanzi = "兵", bonus = { ATK = 0.05 } },
	{ id = "robe", name = "Robe", hanzi = "衣", bonus = { HP = 0.05, DEF = 0.03 } },
	{ id = "talisman", name = "Talisman", hanzi = "符", bonus = { SPD = 0.03, DEF = 0.02 } },
} :: { GearSlot }

-- Archive collection milestones (owned heroes; the roster has since grown past 16).
HeroRoster.ArchiveMilestones = {
	{ owned = 5, gold = 1500, gems = 50, shards = 10 },
	{ owned = 8, gold = 4000, gems = 120, shards = 20 },
	{ owned = 12, gold = 10000, gems = 250, shards = 30 },
	{ owned = 16, gold = 25000, gems = 500, shards = 50 },
}

local function passives(a: PassiveSkill, b: PassiveSkill, c: PassiveSkill): { PassiveSkill }
	return { a, b, c }
end

HeroRoster.Heroes = {
	-- Mount Hua ------------------------------------------------------------------------------
	{
		id = "lin_mei",
		name = "Lin Mei",
		chineseName = "林梅",
		techniqueName = "Twenty-Four Plum Blossoms",
		techniqueHanzi = "二十四梅花",
		title = "Plum Blossom Blade",
		faction = "MountHua",
		rarity = "Epic",
		roles = "Sword / Assassin",
		style = "Swift",
		base = { ATK = 128, HP = 820, DEF = 42, SPD = 118 },
		active = {
			name = "Twenty-Four Plum Blossoms",
			description = "Dashes through the rear line, dealing 260% ATK to the lowest-HP enemy.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Falling Petals",
			description = "Critical hits grant +8% SPD for 3 turns.",
			effect = "crit_spd",
			value = 0.08,
			turns = 3,
		}, {
			unlockLevel = 100,
			name = "Blossom Step",
			description = "+2% dodge against the first attack each round.",
			effect = "first_hit_dodge",
			value = 0.02,
		}, {
			unlockLevel = 200,
			name = "Plum in Winter",
			description = "Below 30% HP, ATK rises by 8%.",
			effect = "low_hp_atk",
			value = 0.08,
			threshold = 0.30,
		}),
		visual = {
			robe = rgb(238, 232, 220),
			trim = rgb(61, 139, 104),
			sash = rgb(196, 92, 112),
			skin = rgb(240, 214, 190),
			hair = rgb(28, 24, 26),
			aura = rgb(232, 168, 184),
			ribbon = rgb(214, 120, 140),
			weapon = "Jian",
			weaponColor = rgb(214, 222, 228),
			headgear = "Topknot",
		},
	},
	{
		id = "elder_yun",
		name = "Elder Yun",
		chineseName = "雲長老",
		techniqueName = "Cloud Sea Formation",
		techniqueHanzi = "雲海陣",
		title = "Cloud Peak Elder",
		faction = "MountHua",
		rarity = "Legendary",
		roles = "Sword / Commander",
		style = "Command",
		base = { ATK = 112, HP = 980, DEF = 58, SPD = 96 },
		active = {
			name = "Cloud Sea Formation",
			description = "Raises allies' ATK by 18% for 2 turns and strikes the front line for 150% ATK.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Elder's Counsel",
			description = "Allies of Mount Hua gain +2% ATK.",
			stat = "atk",
			pct = 0.02,
			scope = "faction",
		}, {
			unlockLevel = 100,
			name = "Peak Discipline",
			description = "Immune to the first control effect each battle.",
			effect = "first_control_immune",
			value = 1,
		}, {
			unlockLevel = 200,
			name = "Thousand Clouds",
			description = "Active skill also heals allies for 1% of max HP.",
			effect = "skill_heal_allies",
			value = 0.01,
		}),
		visual = {
			robe = rgb(214, 226, 214),
			trim = rgb(42, 104, 78),
			sash = rgb(184, 150, 82),
			skin = rgb(228, 200, 176),
			hair = rgb(210, 210, 206),
			aura = rgb(168, 214, 190),
			ribbon = rgb(120, 180, 150),
			weapon = "Jian",
			weaponColor = rgb(226, 214, 170),
			headgear = "Crown",
		},
	},
	{
		id = "bai_song",
		name = "Bai Song",
		chineseName = "白松",
		techniqueName = "Pine Root Stance",
		techniqueHanzi = "松根樁",
		title = "White Pine Guard",
		faction = "MountHua",
		rarity = "Rare",
		roles = "Spear / Vanguard",
		style = "Bastion",
		base = { ATK = 86, HP = 1240, DEF = 82, SPD = 78 },
		active = {
			name = "Pine Root Stance",
			description = "Taunts all enemies for 1 turn and reduces damage taken by 30%.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Evergreen",
			description = "Regenerates 3% max HP each turn.",
			effect = "turn_regen",
			value = 0.03,
		}, {
			unlockLevel = 100,
			name = "Snow-Laden Bough",
			description = "+15% DEF while above 50% HP.",
			effect = "high_hp_def",
			value = 0.15,
			threshold = 0.50,
		}, {
			unlockLevel = 200,
			name = "Unbending Pine",
			description = "Survives one fatal blow per battle with 1 HP.",
			effect = "survive_fatal",
			value = 1,
			scope = "self",
		}),
		visual = {
			robe = rgb(196, 206, 196),
			trim = rgb(52, 116, 86),
			sash = rgb(90, 78, 64),
			skin = rgb(222, 190, 160),
			hair = rgb(40, 34, 30),
			aura = rgb(150, 196, 170),
			ribbon = rgb(96, 150, 120),
			weapon = "Spear",
			weaponColor = rgb(178, 170, 156),
			headgear = "Bun",
		},
	},
	{
		id = "hua_xian",
		name = "Hua Xian",
		chineseName = "華仙",
		techniqueName = "Plum Rain Sword Array",
		techniqueHanzi = "梅雨劍陣",
		title = "Immortal of the Plum Peak",
		faction = "MountHua",
		rarity = "Mythic",
		roles = "Sword / Mage",
		style = "Arcane",
		base = { ATK = 150, HP = 900, DEF = 50, SPD = 104 },
		active = {
			name = "Plum Rain Sword Array",
			description = "Summons a rain of blade petals dealing 180% ATK to all enemies.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Immortal Bloom",
			description = "Skill damage +10%.",
			effect = "skill_damage",
			value = 0.10,
		}, {
			unlockLevel = 100,
			name = "Fragrance Lingers",
			description = "Enemies hit lose 10% DEF for 2 turns.",
			effect = "hit_shred_def",
			value = 0.10,
			turns = 2,
		}, {
			unlockLevel = 200,
			name = "Return of the Plum",
			description = "Starts each battle with 50% skill energy.",
			effect = "start_energy",
			value = 0.50,
		}),
		visual = {
			robe = rgb(246, 240, 236),
			trim = rgb(190, 60, 90),
			sash = rgb(61, 139, 104),
			skin = rgb(244, 220, 200),
			hair = rgb(20, 18, 24),
			aura = rgb(240, 186, 200),
			ribbon = rgb(226, 140, 164),
			weapon = "Jian",
			weaponColor = rgb(236, 206, 214),
			headgear = "LongHair",
		},
	},
	-- Wudang ---------------------------------------------------------------------------------
	{
		id = "elder_shen",
		name = "Elder Shen",
		chineseName = "沈長老",
		techniqueName = "Taiji Cloud Hands",
		techniqueHanzi = "太極雲手",
		title = "Taiji Palm Master",
		faction = "Wudang",
		rarity = "Epic",
		roles = "Palm / Support",
		style = "Arcane",
		base = { ATK = 96, HP = 940, DEF = 60, SPD = 92 },
		active = {
			name = "Taiji Cloud Hands",
			description = "Heals the weakest two allies for 220% ATK and cleanses one debuff.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Soft Overcomes Hard",
			description = "Reflects 2% of melee damage taken.",
			effect = "reflect_melee",
			value = 0.02,
		}, {
			unlockLevel = 100,
			name = "Yin-Yang Balance",
			description = "Healing received by allies +1%.",
			effect = "heal_received",
			value = 0.01,
			scope = "ally",
		}, {
			unlockLevel = 200,
			name = "Return to Stillness",
			description = "Healing skills are +2% stronger.",
			effect = "heal_power",
			value = 0.02,
		}),
		visual = {
			robe = rgb(206, 216, 230),
			trim = rgb(58, 110, 165),
			sash = rgb(36, 40, 52),
			skin = rgb(226, 198, 172),
			hair = rgb(196, 196, 196),
			aura = rgb(164, 194, 226),
			ribbon = rgb(120, 156, 200),
			weapon = "Fan",
			weaponColor = rgb(232, 226, 210),
			headgear = "Crown",
		},
	},
	{
		id = "zhang_qing",
		name = "Zhang Qing",
		chineseName = "張清",
		techniqueName = "Mountain Gate Sweep",
		techniqueHanzi = "山門掃",
		title = "Iron Staff Novice",
		faction = "Wudang",
		rarity = "Rare",
		roles = "Staff / Vanguard",
		style = "Bastion",
		base = { ATK = 82, HP = 1200, DEF = 86, SPD = 80 },
		active = {
			name = "Mountain Gate Sweep",
			description = "Strikes the front line for 140% ATK and stuns one target for 1 turn.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Iron Shirt",
			description = "+4% DEF.",
			stat = "def",
			pct = 0.04,
		}, {
			unlockLevel = 100,
			name = "Gate Keeper",
			description = "Takes 3% of damage aimed at the back line.",
			effect = "guard_backline",
			value = 0.03,
		}, {
			unlockLevel = 200,
			name = "Immovable Peak",
			description = "Cannot be knocked back or stunned.",
			effect = "stun_immune",
			value = 1,
		}),
		visual = {
			robe = rgb(70, 96, 136),
			trim = rgb(196, 206, 222),
			sash = rgb(150, 120, 70),
			skin = rgb(220, 186, 156),
			hair = rgb(32, 28, 26),
			aura = rgb(130, 160, 200),
			ribbon = rgb(90, 124, 170),
			weapon = "Staff",
			weaponColor = rgb(132, 96, 60),
			headgear = "Topknot",
		},
	},
	{
		id = "song_yuan",
		name = "Song Yuan",
		chineseName = "宋遠",
		techniqueName = "Big Dipper Array",
		techniqueHanzi = "北斗陣",
		title = "Seven Stars Sword Lord",
		faction = "Wudang",
		rarity = "Legendary",
		roles = "Sword / Commander",
		style = "Command",
		base = { ATK = 118, HP = 1000, DEF = 62, SPD = 94 },
		active = {
			name = "Big Dipper Array",
			description = "Links all allies: damage taken is shared and ATK +15% for 2 turns.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Seven Stars Aligned",
			description = "Allies of Wudang gain +6% DEF.",
			stat = "def",
			pct = 0.06,
			scope = "faction",
		}, {
			unlockLevel = 100,
			name = "Polaris",
			description = "+6% crit rate for the whole team.",
			effect = "crit_rate",
			value = 0.06,
			scope = "ally",
		}, {
			unlockLevel = 200,
			name = "Heaven's Pivot",
			description = "Active skill cooldown -1 turn.",
			effect = "skill_energy_refund",
			value = 0.25,
		}),
		visual = {
			robe = rgb(40, 56, 92),
			trim = rgb(206, 178, 110),
			sash = rgb(58, 110, 165),
			skin = rgb(226, 196, 168),
			hair = rgb(26, 24, 28),
			aura = rgb(150, 176, 220),
			ribbon = rgb(200, 180, 120),
			weapon = "Jian",
			weaponColor = rgb(210, 220, 236),
			headgear = "Crown",
		},
	},
	{
		id = "feng_yu",
		name = "Feng Yu",
		chineseName = "風羽",
		techniqueName = "Ladder to the Clouds",
		techniqueHanzi = "梯雲縱",
		title = "Wind Feather Swordsman",
		faction = "Wudang",
		rarity = "Mythic",
		roles = "Sword / Assassin",
		style = "Swift",
		base = { ATK = 156, HP = 860, DEF = 46, SPD = 128 },
		active = {
			name = "Ladder to the Clouds",
			description = "Leaps across the field striking three enemies for 200% ATK each.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Featherweight",
			description = "+15% SPD on the first turn.",
			effect = "first_turn_spd",
			value = 0.15,
		}, {
			unlockLevel = 100,
			name = "Wind Through Pines",
			description = "Attacks ignore 15% of enemy DEF.",
			effect = "ignore_def",
			value = 0.15,
		}, {
			unlockLevel = 200,
			name = "Gale Unbound",
			description = "Each kill grants an extra action.",
			effect = "kill_extra_action",
			value = 1,
		}),
		visual = {
			robe = rgb(226, 236, 244),
			trim = rgb(58, 110, 165),
			sash = rgb(120, 170, 210),
			skin = rgb(236, 210, 186),
			hair = rgb(18, 18, 22),
			aura = rgb(190, 214, 240),
			ribbon = rgb(150, 190, 230),
			weapon = "Jian",
			weaponColor = rgb(220, 234, 246),
			headgear = "LongHair",
		},
	},
	{
		id = "he_lan",
		name = "He Lan",
		chineseName = "鶴嵐",
		techniqueName = "White Crane Spreads Wings",
		techniqueHanzi = "白鶴亮翅",
		title = "White Crane Duelist",
		faction = "Wudang",
		rarity = "Epic",
		roles = "Sword / Duelist",
		style = "Swift",
		base = { ATK = 126, HP = 830, DEF = 44, SPD = 116 },
		active = {
			name = "White Crane Spreads Wings",
			description = "Steps inside one enemy's guard and strikes for 200% ATK.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Crane Step",
			description = "+8% dodge.",
			effect = "dodge",
			value = 0.08,
		}, {
			unlockLevel = 100,
			name = "Soft Overcomes Hard",
			description = "Attacks ignore 8% of enemy DEF.",
			effect = "ignore_def",
			value = 0.08,
		}, {
			unlockLevel = 200,
			name = "Wings Unfurled",
			description = "+6% crit damage.",
			effect = "crit_damage",
			value = 0.06,
		}),
		visual = {
			robe = rgb(236, 238, 232),
			trim = rgb(58, 110, 165),
			sash = rgb(34, 40, 52),
			skin = rgb(238, 212, 188),
			hair = rgb(20, 20, 24),
			aura = rgb(206, 224, 240),
			ribbon = rgb(196, 64, 52),
			weapon = "Jian",
			weaponColor = rgb(226, 232, 240),
			headgear = "Bun",
		},
	},
	-- Tang Clan ------------------------------------------------------------------------------
	{
		id = "tang_lian",
		name = "Tang Lian",
		chineseName = "唐蓮",
		techniqueName = "Rain of Pear Blossoms",
		techniqueHanzi = "暴雨梨花",
		title = "Lotus Needle Archer",
		faction = "Tang",
		rarity = "Rare",
		roles = "Hidden Weapon / Archer",
		style = "Swift",
		base = { ATK = 108, HP = 760, DEF = 40, SPD = 116 },
		active = {
			name = "Rain of Pear Blossoms",
			description = "Fires a needle storm dealing 120% ATK to all enemies.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Lotus Poison",
			description = "Hits apply poison for 2% ATK for 1 turn.",
			effect = "hit_poison",
			value = 0.02,
			turns = 1,
		}, {
			unlockLevel = 100,
			name = "Hidden Sleeve",
			description = "+5% crit damage.",
			effect = "crit_damage",
			value = 0.05,
		}, {
			unlockLevel = 200,
			name = "Thousand Needles",
			description = "Active skill hits a second time for 5% damage.",
			effect = "skill_double_hit",
			value = 0.05,
		}),
		visual = {
			robe = rgb(64, 30, 30),
			trim = rgb(185, 55, 40),
			sash = rgb(210, 170, 90),
			skin = rgb(238, 210, 186),
			hair = rgb(24, 20, 20),
			aura = rgb(214, 120, 104),
			ribbon = rgb(196, 80, 64),
			weapon = "Needles",
			weaponColor = rgb(220, 200, 150),
			headgear = "Bun",
		},
	},
	{
		id = "tang_gang",
		name = "Tang Gang",
		chineseName = "唐鋼",
		techniqueName = "Binding Iron Web",
		techniqueHanzi = "縛鐵網",
		title = "Iron Chain Warden",
		faction = "Tang",
		rarity = "Epic",
		roles = "Chain / Vanguard",
		style = "Bastion",
		base = { ATK = 90, HP = 1280, DEF = 84, SPD = 76 },
		active = {
			name = "Binding Iron Web",
			description = "Roots the enemy front line for 1 turn and gains a 20% HP shield.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Clan Armory",
			description = "+8% HP.",
			stat = "hp",
			pct = 0.08,
		}, {
			unlockLevel = 100,
			name = "Barbed Links",
			description = "Attackers take 8% of their damage back.",
			effect = "reflect_damage",
			value = 0.08,
		}, {
			unlockLevel = 200,
			name = "Fortress of Tang",
			description = "Allies behind him take 10% less damage.",
			effect = "behind_dmg_reduce",
			value = 0.10,
			scope = "behind",
		}),
		visual = {
			robe = rgb(90, 44, 36),
			trim = rgb(150, 140, 130),
			sash = rgb(185, 55, 40),
			skin = rgb(210, 176, 146),
			hair = rgb(30, 26, 24),
			aura = rgb(190, 110, 90),
			ribbon = rgb(160, 70, 56),
			weapon = "Chain",
			weaponColor = rgb(160, 160, 168),
			headgear = "Helm",
		},
	},
	{
		id = "tang_yao",
		name = "Tang Yao",
		chineseName = "唐瑤",
		techniqueName = "Hundred Herb Mist",
		techniqueHanzi = "百草霧",
		title = "Jade Poison Physician",
		faction = "Tang",
		rarity = "Legendary",
		roles = "Poison / Support",
		style = "Arcane",
		base = { ATK = 104, HP = 900, DEF = 52, SPD = 100 },
		active = {
			name = "Hundred Herb Mist",
			description = "Poisons all enemies for 60% ATK per turn and heals allies for 80% ATK.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Antidote",
			description = "Allies are immune to poison.",
			effect = "poison_immune",
			value = 1,
			scope = "ally",
		}, {
			unlockLevel = 100,
			name = "Bitter Medicine",
			description = "Poisoned enemies deal 10% less damage.",
			effect = "poison_weaken",
			value = 0.10,
		}, {
			unlockLevel = 200,
			name = "Heart of the Herbalist",
			description = "Healing +25%.",
			effect = "heal_power",
			value = 0.25,
		}),
		visual = {
			robe = rgb(230, 218, 206),
			trim = rgb(185, 55, 40),
			sash = rgb(86, 150, 120),
			skin = rgb(242, 218, 196),
			hair = rgb(30, 22, 24),
			aura = rgb(170, 210, 180),
			ribbon = rgb(200, 90, 76),
			weapon = "Fan",
			weaponColor = rgb(185, 55, 40),
			headgear = "Veil",
		},
	},
	{
		id = "tang_patriarch",
		name = "Patriarch Tang",
		chineseName = "唐門主",
		techniqueName = "Heaven-Sealing Arsenal",
		techniqueHanzi = "封天武庫",
		title = "Master of the Hidden Arsenal",
		faction = "Tang",
		rarity = "Mythic",
		roles = "Hidden Weapon / Commander",
		style = "Command",
		base = { ATK = 146, HP = 1040, DEF = 64, SPD = 102 },
		active = {
			name = "Heaven-Sealing Arsenal",
			description = "Unleashes every hidden weapon: 160% ATK to all enemies and silences them.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Clan Patriarch",
			description = "Allies of the Tang Clan gain +8% SPD.",
			stat = "spd",
			pct = 0.08,
			scope = "faction",
		}, {
			unlockLevel = 100,
			name = "Venom Ledger",
			description = "Poisons on enemies deal +20% damage.",
			effect = "poison_amp",
			value = 0.20,
		}, {
			unlockLevel = 200,
			name = "No Escape",
			description = "Executes non-bosses below 12% HP (+12% bonus damage to low-HP bosses).",
			effect = "execute_below",
			value = 0.12,
		}),
		visual = {
			robe = rgb(48, 20, 22),
			trim = rgb(214, 172, 86),
			sash = rgb(185, 55, 40),
			skin = rgb(222, 190, 162),
			hair = rgb(120, 116, 114),
			aura = rgb(206, 96, 76),
			ribbon = rgb(214, 172, 86),
			weapon = "Needles",
			weaponColor = rgb(230, 196, 110),
			headgear = "BambooHat",
		},
	},
	{
		id = "tang_xiu",
		name = "Tang Xiu",
		chineseName = "唐繡",
		techniqueName = "Embroidery Needles",
		techniqueHanzi = "繡花針",
		title = "Silk Needle Seamstress",
		faction = "Tang",
		rarity = "Rare",
		roles = "Needles / Controller",
		style = "Arcane",
		base = { ATK = 98, HP = 880, DEF = 52, SPD = 104 },
		active = {
			name = "Embroidery Needles",
			description = "Pins one enemy's meridians for 100% ATK and stuns it for 1 turn.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Dipped Thread",
			description = "Hits apply poison for 2% ATK for 1 turn.",
			effect = "hit_poison",
			value = 0.02,
			turns = 1,
		}, {
			unlockLevel = 100,
			name = "Unpicked Seams",
			description = "Enemies hit lose 6% DEF for 2 turns.",
			effect = "hit_shred_def",
			value = 0.06,
			turns = 2,
		}, {
			unlockLevel = 200,
			name = "Threaded Needle",
			description = "Starts each battle with 25% skill energy.",
			effect = "start_energy",
			value = 0.25,
		}),
		visual = {
			robe = rgb(150, 44, 48),
			trim = rgb(214, 186, 120),
			sash = rgb(36, 30, 34),
			skin = rgb(240, 214, 190),
			hair = rgb(28, 20, 22),
			aura = rgb(214, 140, 150),
			ribbon = rgb(226, 200, 140),
			weapon = "Needles",
			weaponColor = rgb(214, 220, 228),
			headgear = "Bun",
		},
	},
	-- Blood Sect -----------------------------------------------------------------------------
	{
		id = "general_wei",
		name = "General Wei",
		chineseName = "魏將軍",
		techniqueName = "Blood Banner Charge",
		techniqueHanzi = "血旗衝鋒",
		title = "Crimson Halberd General",
		faction = "Blood",
		rarity = "Legendary",
		roles = "Spear / Vanguard",
		style = "Command",
		base = { ATK = 124, HP = 1120, DEF = 70, SPD = 86 },
		active = {
			name = "Blood Banner Charge",
			description = "Charges the front line for 190% ATK; allies gain 12% ATK for 2 turns.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "War Drums",
			description = "Allies of the Blood Sect gain +6% HP.",
			stat = "hp",
			pct = 0.06,
			scope = "faction",
		}, {
			unlockLevel = 100,
			name = "Iron Discipline",
			description = "+12% DEF for each ally still standing.",
			effect = "def_per_ally",
			value = 0.12,
		}, {
			unlockLevel = 200,
			name = "Lord of the Field",
			description = "Active skill also strikes all other enemies for 40% damage.",
			effect = "skill_aoe",
			value = 0.40,
		}),
		visual = {
			robe = rgb(58, 28, 64),
			trim = rgb(206, 170, 96),
			sash = rgb(150, 40, 44),
			skin = rgb(214, 180, 150),
			hair = rgb(22, 18, 20),
			aura = rgb(160, 100, 180),
			ribbon = rgb(150, 40, 44),
			weapon = "Guandao",
			weaponColor = rgb(196, 190, 186),
			headgear = "Helm",
		},
	},
	{
		id = "xue_ying",
		name = "Xue Ying",
		chineseName = "血影",
		techniqueName = "Crimson Crescent",
		techniqueHanzi = "赤月斬",
		title = "Blood Shadow",
		faction = "Blood",
		rarity = "Epic",
		roles = "Saber / Assassin",
		style = "Swift",
		base = { ATK = 136, HP = 800, DEF = 40, SPD = 122 },
		active = {
			name = "Crimson Crescent",
			description = "Strikes the back line for 240% ATK and drains 30% of damage as HP.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Shadow Step",
			description = "+10% dodge.",
			effect = "dodge",
			value = 0.10,
		}, {
			unlockLevel = 100,
			name = "Thirsting Blade",
			description = "Lifesteal +10%.",
			effect = "lifesteal",
			value = 0.10,
		}, {
			unlockLevel = 200,
			name = "Moonless Night",
			description = "Untargetable for the first turn.",
			effect = "first_turn_untargetable",
			value = 1,
		}),
		visual = {
			robe = rgb(30, 22, 34),
			trim = rgb(150, 40, 44),
			sash = rgb(110, 59, 139),
			skin = rgb(230, 204, 184),
			hair = rgb(14, 12, 16),
			aura = rgb(170, 70, 90),
			ribbon = rgb(150, 40, 44),
			weapon = "Saber",
			weaponColor = rgb(200, 180, 190),
			headgear = "Hood",
		},
	},
	{
		id = "mo_gu",
		name = "Mo Gu",
		chineseName = "魔骨",
		techniqueName = "Bone Cage",
		techniqueHanzi = "白骨牢",
		title = "Demon Bone Brute",
		faction = "Blood",
		rarity = "Rare",
		roles = "Claw / Vanguard",
		style = "Bastion",
		base = { ATK = 94, HP = 1260, DEF = 78, SPD = 74 },
		active = {
			name = "Bone Cage",
			description = "Grabs one enemy for 150% ATK and taunts it for 2 turns.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Thick Hide",
			description = "+10% HP.",
			stat = "hp",
			pct = 0.10,
		}, {
			unlockLevel = 100,
			name = "Blood Frenzy",
			description = "+3% ATK per 10% HP missing.",
			effect = "missing_hp_atk",
			value = 0.03,
			threshold = 0.10,
		}, {
			unlockLevel = 200,
			name = "Undying Bones",
			description = "Revives once at 25% HP.",
			effect = "revive_self",
			value = 0.25,
		}),
		visual = {
			robe = rgb(76, 44, 74),
			trim = rgb(190, 180, 160),
			sash = rgb(120, 34, 40),
			skin = rgb(196, 160, 136),
			hair = rgb(60, 30, 34),
			aura = rgb(140, 80, 130),
			ribbon = rgb(120, 34, 40),
			weapon = "Claw",
			weaponColor = rgb(224, 214, 196),
			headgear = "LongHair",
		},
	},
	{
		id = "xue_mo",
		name = "Blood Demon Xue Mo",
		chineseName = "血魔",
		techniqueName = "Sea of Blood Palm",
		techniqueHanzi = "血海掌",
		title = "Sovereign of the Blood Sect",
		faction = "Blood",
		rarity = "Mythic",
		roles = "Palm / Mage",
		style = "Arcane",
		base = { ATK = 160, HP = 940, DEF = 52, SPD = 98 },
		active = {
			name = "Sea of Blood Palm",
			description = "Deals 200% ATK to all enemies and lowers their healing by 40%.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Demonic Core",
			description = "Skill damage +12%.",
			effect = "skill_damage",
			value = 0.12,
		}, {
			unlockLevel = 100,
			name = "Crimson Tide",
			description = "Each enemy defeated heals 10% max HP.",
			effect = "kill_heal",
			value = 0.10,
		}, {
			unlockLevel = 200,
			name = "Heaven-Defying Art",
			description = "ATK +30% when the team holds Blood Sect Dominion (4).",
			effect = "dominion_atk",
			value = 0.30,
			threshold = 4,
		}),
		visual = {
			robe = rgb(44, 16, 30),
			trim = rgb(206, 60, 60),
			sash = rgb(110, 59, 139),
			skin = rgb(236, 214, 206),
			hair = rgb(214, 214, 220),
			aura = rgb(190, 60, 80),
			ribbon = rgb(206, 60, 60),
			weapon = "Claw",
			weaponColor = rgb(206, 60, 60),
			headgear = "Crown",
		},
	},
	-- Arc IV: people of the story, summonable. They have no uploaded sprite; Shared/HeroPixelSprites draws them.
	{
		id = "mei_lan",
		name = "Mei Lan",
		chineseName = "梅蘭",
		techniqueName = "Jade Petals Guard the Heart",
		techniqueHanzi = "玉瓣護心",
		title = "Captain of the Guard",
		faction = "MountHua",
		rarity = "Legendary",
		roles = "Sword / Support",
		style = "Arcane",
		base = { ATK = 100, HP = 960, DEF = 56, SPD = 98 },
		active = {
			name = "Jade Petals Guard the Heart",
			description = "Jade petals heal every ally for 80% ATK and ward each with a shield of 50% ATK.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Stands in the Way",
			description = "Allies behind her take 6% less damage.",
			effect = "behind_dmg_reduce",
			value = 0.06,
			scope = "behind",
		}, {
			unlockLevel = 100,
			name = "The Log of the Guard",
			description = "Her heals are 10% stronger on allies below half HP.",
			effect = "heal_power",
			value = 0.10,
			threshold = 0.50,
		}, {
			unlockLevel = 200,
			name = "A Small Neat Hand",
			description = "The first ally to fall each battle is left at 1 HP instead.",
			effect = "survive_fatal",
			value = 1,
			scope = "ally",
		}),
		visual = {
			robe = rgb(74, 150, 116),
			trim = rgb(240, 236, 224),
			sash = rgb(170, 58, 62),
			skin = rgb(240, 214, 190),
			hair = rgb(30, 26, 30),
			aura = rgb(150, 214, 176),
			ribbon = rgb(150, 214, 176),
			weapon = "Jian",
			weaponColor = rgb(214, 222, 228),
			headgear = "Bun",
		},
	},
	{
		id = "ah_yu",
		name = "Ah Yu",
		chineseName = "阿語",
		techniqueName = "As It Is",
		techniqueHanzi = "據實",
		title = "Witness of Record",
		faction = "MountHua",
		rarity = "Epic",
		roles = "Brush / Witness",
		style = "Command",
		base = { ATK = 102, HP = 940, DEF = 58, SPD = 100 },
		active = {
			name = "As It Is",
			description = "Attests what he sees: 115% of a strike on the most dangerous enemy, stunned for 1 turn.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Cannot Shut His Eyes",
			description = "Cannot be stunned, at any level.",
			effect = "stun_immune",
			value = 1,
		}, {
			unlockLevel = 100,
			name = "Does Not Accuse",
			description = "+8% DEF while an ally is below half HP.",
			effect = "ally_low_hp_def",
			value = 0.08,
			threshold = 0.50,
		}, {
			unlockLevel = 200,
			name = "That Is So",
			description = "His first technique each battle costs 20% less Inner Energy.",
			effect = "start_energy",
			value = 0.20,
		}),
		visual = {
			robe = rgb(98, 118, 146),
			trim = rgb(246, 244, 236),
			sash = rgb(38, 36, 46),
			skin = rgb(236, 208, 182),
			hair = rgb(34, 28, 30),
			aura = rgb(190, 200, 224),
			ribbon = rgb(232, 214, 160),
			weapon = "Staff",
			weaponColor = rgb(150, 102, 60),
			headgear = "Topknot",
		},
	},
	{
		id = "wuchen",
		name = "Bai Wuchen",
		chineseName = "白無塵",
		techniqueName = "Lotus Returned",
		techniqueHanzi = "還蓮掌",
		title = "The Lotus in Default",
		faction = "Blood",
		rarity = "Epic",
		roles = "Palm / Duelist",
		style = "Arcane",
		base = { ATK = 138, HP = 790, DEF = 40, SPD = 112 },
		active = {
			name = "Lotus Returned",
			description = "Turns the Blood Lotus Palm on its makers: 205% of a strike on the lowest-HP enemy.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Sue Me",
			description = "+10% ATK against bosses.",
			effect = "boss_atk",
			value = 0.10,
		}, {
			unlockLevel = 100,
			name = "His Grandmother's Seat",
			description = "+8% crit chance.",
			effect = "crit_rate",
			value = 0.08,
		}, {
			unlockLevel = 200,
			name = "The Chalk Tablet",
			description = "Silenced or not, his technique cannot be delayed.",
			effect = "stun_immune",
			value = 1,
		}),
		visual = {
			robe = rgb(246, 242, 234),
			trim = rgb(176, 34, 44),
			sash = rgb(176, 34, 44),
			skin = rgb(244, 224, 206),
			hair = rgb(28, 22, 30),
			aura = rgb(190, 60, 80),
			ribbon = rgb(226, 92, 100),
			weapon = "Claw",
			weaponColor = rgb(226, 92, 100),
			headgear = "LongHair",
		},
	},
	{
		id = "luo_jing",
		name = "Luo Jing",
		chineseName = "羅鏡",
		techniqueName = "Eight Gates Unsealed",
		techniqueHanzi = "八門解印",
		title = "Keeper of Broken Seals",
		faction = "Tang",
		rarity = "Legendary",
		availability = "limited",
		roles = "Fan / Wardbreaker",
		style = "Command",
		base = { ATK = 114, HP = 880, DEF = 49, SPD = 104 },
		active = {
			name = "Eight Gates Unsealed",
			description = "Sweeps all enemies for 65% of a strike.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Find the Seam",
			description = "Attacks and techniques deal 30% extra damage to wards, up to the ward's remaining strength.",
			effect = "ward_damage",
			value = 0.30,
		}, {
			unlockLevel = 100,
			name = "Trace the Fault",
			description = "Hits reduce enemy DEF by 8% for 2 turns.",
			effect = "hit_shred_def",
			value = 0.08,
			turns = 2,
		}, {
			unlockLevel = 200,
			name = "Read the Array",
			description = "Starts with 15% of his technique's Inner Energy.",
			effect = "start_energy",
			value = 0.15,
		}),
		visual = {
			robe = rgb(109, 62, 133),
			trim = rgb(235, 199, 120),
			sash = rgb(65, 31, 78),
			skin = rgb(226, 179, 146),
			hair = rgb(36, 25, 43),
			aura = rgb(220, 149, 236),
			ribbon = rgb(184, 111, 192),
			weapon = "Fan",
			weaponColor = rgb(235, 199, 120),
			headgear = "BambooHat",
		},
	},
	{
		id = "qiao_ren",
		name = "Qiao Ren",
		chineseName = "喬仁",
		techniqueName = "River Holds the Line",
		techniqueHanzi = "橫江護陣",
		title = "Shield of the Ferry Crossing",
		faction = "Wudang",
		rarity = "Legendary",
		availability = "limited",
		roles = "Staff / Protector",
		style = "Bastion",
		base = { ATK = 98, HP = 1100, DEF = 66, SPD = 84 },
		active = {
			name = "River Holds the Line",
			description = "Wards all living allies for 105% of her ATK.",
		},
		passives = passives({
			unlockLevel = 25,
			name = "Hold the Crossing",
			description = "Takes 12% of damage aimed at other back-line allies while she is alive.",
			effect = "guard_backline",
			value = 0.12,
		}, {
			unlockLevel = 100,
			name = "Feet in the Riverbed",
			description = "+5% DEF.",
			stat = "def",
			pct = 0.05,
		}, {
			unlockLevel = 200,
			name = "Steady Breath",
			description = "Recovers 2% of max HP at the start of her turn.",
			effect = "turn_regen",
			value = 0.02,
		}),
		visual = {
			robe = rgb(36, 113, 127),
			trim = rgb(172, 226, 216),
			sash = rgb(180, 103, 53),
			skin = rgb(196, 148, 116),
			hair = rgb(27, 40, 49),
			aura = rgb(107, 217, 215),
			ribbon = rgb(172, 226, 216),
			weapon = "Staff",
			weaponColor = rgb(180, 103, 53),
			headgear = "Helm",
		},
	},
} :: { Hero }

local heroesById: { [string]: Hero } = {}
local exclusiveIds: { string } = {}
for _, hero in HeroRoster.Heroes do
	heroesById[hero.id] = hero
	if hero.availability == "limited" then
		table.insert(exclusiveIds, hero.id)
	end
end
HeroRoster.EXCLUSIVE_IDS = table.freeze(exclusiveIds)

function HeroRoster.getHero(heroId: string): Hero?
	return heroesById[heroId]
end

function HeroRoster.isHero(heroId: unknown): boolean
	return typeof(heroId) == "string" and heroesById[heroId] ~= nil
end

function HeroRoster.isLimitedExclusive(heroId: unknown): boolean
	local hero = if typeof(heroId) == "string" then heroesById[heroId] else nil
	return hero ~= nil and hero.availability == "limited"
end

function HeroRoster.getLevelCap(stars: number, ascension: number?): number
	local index = math.clamp(math.floor(stars), 1, HeroRoster.MAX_STARS)
	return HeroRoster.LEVEL_CAPS[index] + HeroUpgradeConfig.getLevelBonus(ascension)
end

-- 傳功 Passing on power: the five highest-level heroes pass their strength on, so every other owned hero
-- fights as if at the level of the lowest of those five. Returns that level from the owned heroes' own
-- levels; 0 (nothing passed on) with fewer than PASSING_MASTERS heroes. Level caps do not hold it back.
HeroRoster.PASSING_MASTERS = 5

function HeroRoster.getPassedLevel(levels: { number }): number
	if #levels < HeroRoster.PASSING_MASTERS then
		return 0
	end
	local sorted = table.clone(levels)
	table.sort(sorted, function(a: number, b: number): boolean
		return a > b
	end)
	return sorted[HeroRoster.PASSING_MASTERS]
end

-- Gold to go from `level` to `level + 1`.
function HeroRoster.getLevelCost(level: number): number
	return math.floor(15 + 6 * level + 0.08 * level * level)
end

-- Total Gold to gain `count` levels starting at `level`.
function HeroRoster.getLevelRangeCost(level: number, count: number): number
	local total = 0
	for current = level, level + count - 1 do
		total += HeroRoster.getLevelCost(current)
	end
	return total
end

-- 散功 Gold returned when a hero at `level` is reset to Lv 1: every level's price, in full. 0 for a
-- level that is not a whole number above 1.
function HeroRoster.getResetRefund(level: unknown): number
	if type(level) ~= "number" or level ~= level or level == math.huge or level < 2 then
		return 0
	end
	return HeroRoster.getLevelRangeCost(1, math.floor(level) - 1)
end

-- 齊修 Gold to bring every hero of a team that is below `target` up to it, each stopping at its own cap.
-- `levels[i]` and `caps[i]` describe one hero.
function HeroRoster.getTeamTrainCost(levels: { number }, caps: { number }, target: number): number
	local total = 0
	for index, level in levels do
		local goal = math.min(target, caps[index])
		if level < goal then
			total += HeroRoster.getLevelRangeCost(level, goal - level)
		end
	end
	return total
end

-- Gold to raise a gear slot from `level` to `level + 1`, or nil at max.
function HeroRoster.getGearCost(level: number): number?
	if level >= HeroRoster.MAX_GEAR_LEVEL then
		return nil
	end
	return math.floor(120 * (level + 1) ^ 1.6)
end

function HeroRoster.getStarUpCost(stars: number): (number?, number?)
	if stars >= HeroRoster.MAX_STARS then
		return nil, nil
	end
	return HeroRoster.STAR_UP_SHARDS[stars], HeroRoster.STAR_UP_GOLD[stars]
end

-- Coins for exchanging `shards` shards of a hero at MAX_STARS; 0 for an unknown hero or no shards.
function HeroRoster.getShardExchange(heroId: string, shards: number): number
	local hero = heroesById[heroId]
	local rate = if hero then HeroRoster.SHARD_EXCHANGE_COINS[hero.rarity] else nil
	if not rate or shards ~= shards or shards < 1 then
		return 0
	end
	return math.floor(shards) * rate
end

function HeroRoster.createGear(): GearLevels
	return { weapon = 0, robe = 0, talisman = 0 }
end

function HeroRoster.computeStats(
	heroId: string,
	level: number,
	stars: number,
	gear: GearLevels?,
	ascension: number?
): Stats
	local hero = heroesById[heroId]
	if not hero then
		return { ATK = 0, HP = 0, DEF = 0, SPD = 0 }
	end
	local rarity = HeroRoster.Rarities[hero.rarity]
	local levelMult = 1 + HeroRoster.LEVEL_STAT_GROWTH * (level - 1)
	local starMult = 1 + HeroRoster.STAR_STAT_BONUS * (stars - 1)
	local ascendMult = HeroUpgradeConfig.getStatMultiplier(ascension)
	local gearBonus: { [string]: number } = { ATK = 0, HP = 0, DEF = 0, SPD = 0 }
	if gear then
		for _, slot in HeroRoster.GearSlots do
			local slotLevel = (gear :: any)[slot.id] or 0
			for stat, perLevel in slot.bonus do
				gearBonus[stat] += perLevel * slotLevel
			end
		end
	end
	local function scaled(stat: StatKey, growth: number): number
		local value = hero.base[stat] * rarity.statMultiplier * starMult * (1 + gearBonus[stat])
		if stat ~= "SPD" then
			value *= ascendMult
		end
		return math.floor(value * (1 + (levelMult - 1) * growth))
	end
	-- SPD grows slowly with level so turn order stays readable.
	return {
		ATK = scaled("ATK", 1),
		HP = scaled("HP", 1),
		DEF = scaled("DEF", 1),
		SPD = scaled("SPD", 0.1),
	}
end

function HeroRoster.computeCP(stats: Stats): number
	return math.floor(stats.ATK * 1.6 + stats.HP * 0.25 + stats.DEF * 1.8 + stats.SPD * 2.2)
end

function HeroRoster.getUnlockedPassiveCount(level: number): number
	local count = 0
	for _, threshold in { 25, 100, 200 } do
		if level >= threshold then
			count += 1
		end
	end
	return count
end

return HeroRoster
