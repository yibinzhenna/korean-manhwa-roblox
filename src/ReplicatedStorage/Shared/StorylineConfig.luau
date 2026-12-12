--!strict

-- Storyline acts with VS intro dialogue. Act I "Hidden Dragon": stages 1-10 across 7 chapters (data in
-- StorylineActI).
-- Act II "Shadow Bamboo Valley": stages 11-15, unlocked once Act I is cleared. Act III "Tang Clan Citadel": stages
-- 16-20 (data in StorylineActIII), unlocked once Act II is cleared. Act IV "Blood Lotus Rising": stages 21-25
-- (data in StorylineActIV), unlocked once Act III is cleared. Act V "The Regent's Seal": stages 26-30 (data in
-- StorylineActV), unlocked once Act IV is cleared. Act VI "Bells Over the Azure Throne": stages 31-35 (data in
-- StorylineActVI), unlocked once Act V is cleared. Act VII "The Crane Beyond the Passes": stages 36-40 (data in
-- StorylineActVII), unlocked once Act VI is cleared. Act VIII "The Root Beneath the Mountains": stages 41-45
-- (data in StorylineActVIII), unlocked once Act VII is cleared. Act IX "The Stair the Living Cannot Descend":
-- stages 46-50 (data in StorylineActIX), unlocked once Act VIII is cleared. Act X "The Tongue of the Bell":
-- stages 51-55 (data in StorylineActX), unlocked once Act IX is cleared. Act XI "A Bid in Vermilion": stages 56-60
-- (data in StorylineActXI), unlocked once Act X is cleared. Act XII "What Steel Remembers": stages 61-65
-- (data in StorylineActXII), unlocked once Act XI is cleared. Act XIII "The Ground That Walks": stages 66-70
-- (data in StorylineActXIII), unlocked once Act XII is cleared. Act XIV "The Hammer Falls": stages 71-75
-- (data in StorylineActXIV), unlocked once Act XIII is cleared. Act XV "Two Bowls": stages 76-80
-- (data in StorylineActXV), unlocked once Act XIV is cleared. Act XVI "What the Well Forgets": stages 81-85
-- (data in StorylineActXVI), unlocked once Act XV is cleared. Act XVII "The Mirror Terrace": stages 86-90
-- (data in StorylineActXVII), unlocked once Act XVI is cleared. Act XVIII "A Ledger of People": stages 91-95
-- (data in StorylineActXVIII), unlocked once Act XVII is cleared. Act XIX "The Tenth Room": stages 96-100
-- (data in StorylineActXIX), unlocked once Act XVIII is cleared. Act XX "Every Bell at Once": stages 101-105
-- (data in StorylineActXX), unlocked once Act XIX is cleared. Act XXI "The Tide Keeps Its Word": stages 106-110
-- (data in StorylineActXXI), unlocked once Act XX is cleared. Act XXII "In the Hand": stages 111-115
-- (data in StorylineActXXII), unlocked once Act XXI is cleared. Act XXIII "Bought and Held": stages 116-120
-- (data in StorylineActXXIII), unlocked once Act XXII is cleared. Act XXIV "The Last Summer": stages 121-125
-- (data in StorylineActXXIV), unlocked once Act XXIII is cleared. Stage indexes are global so
-- progress stays a single `highestStage`. Pure data + helpers shared by StorylineService (authoritative) and StorylineUI (display only).
-- Saved as the optional profile key `storyline` (see `sanitize`).

local BattleConfig = require(script.Parent.Parent.BattleConfig)
local EconomyConfig = require(script.Parent.Parent.EconomyConfig)
local StorylineActI = require(script.Parent.StorylineActI)
local StorylineActIII = require(script.Parent.StorylineActIII)
local StorylineActIV = require(script.Parent.StorylineActIV)
local StorylineActV = require(script.Parent.StorylineActV)
local StorylineActVI = require(script.Parent.StorylineActVI)
local StorylineActVII = require(script.Parent.StorylineActVII)
local StorylineActVIII = require(script.Parent.StorylineActVIII)
local StorylineActIX = require(script.Parent.StorylineActIX)
local StorylineActX = require(script.Parent.StorylineActX)
local StorylineActXI = require(script.Parent.StorylineActXI)
local StorylineActXII = require(script.Parent.StorylineActXII)
local StorylineActXIII = require(script.Parent.StorylineActXIII)
local StorylineActXIV = require(script.Parent.StorylineActXIV)
local StorylineActXV = require(script.Parent.StorylineActXV)
local StorylineActXVI = require(script.Parent.StorylineActXVI)
local StorylineActXVII = require(script.Parent.StorylineActXVII)
local StorylineActXVIII = require(script.Parent.StorylineActXVIII)
local StorylineActXIX = require(script.Parent.StorylineActXIX)
local StorylineActXX = require(script.Parent.StorylineActXX)
local StorylineActXXI = require(script.Parent.StorylineActXXI)
local StorylineActXXII = require(script.Parent.StorylineActXXII)
local StorylineActXXIII = require(script.Parent.StorylineActXXIII)
local StorylineActXXIV = require(script.Parent.StorylineActXXIV)

export type Side = "ally" | "enemy" | "narrator"

export type Line = {
	speaker: string,
	-- HeroSpriteAssets id or alias; when nil the speaker name / faction fallback is used.
	sprite: string?,
	-- Key into StorylineConfig.Portraits, for speakers with no uploaded sprite of their own: drawn from
	-- BossSprites pixel data when it has that key, else as an ink silhouette. When set it wins over `sprite`.
	portrait: string?,
	faction: string?,
	side: Side,
	text: string,
}

export type Portrait = StorylineActI.Portrait

export type Boss = {
	id: string,
	name: string,
	title: string,
	sprite: string,
	portrait: string?,
	-- Hanzi epithet for the boss entrance nameplate; a boss with one gets the entrance.
	hanzi: string?,
	faction: string,
	weapon: BattleConfig.Weapon,
	skill: string,
	hp: number,
	atk: number,
	def: number,
	spd: number,
}

export type Rewards = {
	edicts: number,
	shards: { heroId: string, amount: number }?,
	coins: number?,
	gems: number?,
	-- Spirit Iron paid through GearService's story first-clear cache for this stage index.
	spiritIron: number?,
}

export type Stage = {
	index: number,
	actNumber: number,
	episodeId: string,
	name: string,
	boss: Boss,
	minions: { string },
	scale: number,
	intro: { Line },
	victory: Line,
	-- Lines that follow `victory` after a win (chapter epilogues, the act's closing clue).
	outro: { Line },
	defeat: Line,
	rewards: Rewards,
}

export type Episode = {
	id: string,
	actNumber: number,
	number: number,
	-- What the UI calls it ("Chapter 3"); "Episode" when nil.
	label: string?,
	title: string,
	synopsis: string,
	firstStage: number,
	lastStage: number,
	opening: { Line },
}

export type Progress = {
	highestStage: number,
	-- Highest stage cleared on Hard, in order from stage 1. Never above highestStage.
	hardStage: number,
	seenEpisodes: { [string]: boolean },
}

export type Act = {
	number: number,
	numeral: string,
	title: string,
	glyph: string,
	firstStage: number,
	lastStage: number,
}

local StorylineConfig = {}

-- Player attribute the Storyline service sets to the highest Storyline stage cleared, for other server
-- services to read. Server-written; a client's own write never reaches the server.
StorylineConfig.STAGE_ATTRIBUTE = "StorylineHighestStage"

-- 險境 Hard mode: every cleared stage can be fought again, in order, with a stronger squad for a second,
-- smaller one-time reward. It opens once Act I is cleared.
StorylineConfig.HARD_UNLOCK_STAGE = 10
-- Multiplier on every Hard enemy's HP and ATK.
StorylineConfig.HARD_SCALE = 1.5
-- Share of the stage's first-clear Coins and Spirit Iron paid by its first Hard clear.
StorylineConfig.HARD_REWARD_SHARE = 0.5
StorylineConfig.HARD_GEMS = 10
-- An act's last stage pays more Gems and one Edict.
StorylineConfig.HARD_FINALE_GEMS = 30
StorylineConfig.HARD_FINALE_EDICTS = 1

StorylineConfig.Acts = {
	StorylineActI.act,
	{ number = 2, numeral = "II", title = "Shadow Bamboo Valley", glyph = "竹影", firstStage = 11, lastStage = 15 },
	StorylineActIII.act,
	StorylineActIV.act,
	StorylineActV.act,
	StorylineActVI.act,
	StorylineActVII.act,
	StorylineActVIII.act,
	StorylineActIX.act,
	StorylineActX.act,
	StorylineActXI.act,
	StorylineActXII.act,
	StorylineActXIII.act,
	StorylineActXIV.act,
	StorylineActXV.act,
	StorylineActXVI.act,
	StorylineActXVII.act,
	StorylineActXVIII.act,
	StorylineActXIX.act,
	StorylineActXX.act,
	StorylineActXXI.act,
	StorylineActXXII.act,
	StorylineActXXIII.act,
	StorylineActXXIV.act,
} :: { Act }

-- Ally speakers reuse the uploaded starter sprites.
local function lin(text: string): Line
	return { speaker = "Lin Mei", sprite = "lin_mei", side = "ally", text = text }
end
local function wei(text: string): Line
	return { speaker = "General Wei", sprite = "general_wei", side = "ally", text = text }
end
local function shen(text: string): Line
	return { speaker = "Elder Shen", sprite = "elder_shen", side = "ally", text = text }
end
local function valley(text: string): Line
	return { speaker = "Shadow Bamboo Valley", side = "narrator", text = text }
end

local function bossLine(boss: Boss, text: string): Line
	return {
		speaker = boss.name,
		sprite = boss.sprite,
		portrait = boss.portrait,
		faction = boss.faction,
		side = "enemy",
		text = text,
	}
end

StorylineConfig.Portraits = StorylineActI.portraits

StorylineConfig.Episodes = {} :: { Episode }
for _, episode in StorylineActI.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
table.insert(
	StorylineConfig.Episodes,
	{
		id = "sbv_ep1",
		actNumber = 2,
		number = 1,
		title = "Shadow Bamboo Valley",
		synopsis = "Xue Mo's masters wait in the silent bamboo below the summit.",
		firstStage = 11,
		lastStage = 15,
		opening = {
			valley("South of the summit, the bamboo has stopped rustling."),
			shen("Bai Wuchen did not learn that palm from a book. His teacher lives down there."),
			wei("Then we go down. Blades low, eyes open."),
		},
	} :: Episode
)
for _, episode in StorylineActIII.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActIV.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActV.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActVI.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActVII.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActVIII.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActIX.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActX.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActXI.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActXII.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActXIII.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActXIV.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActXV.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActXVI.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActXVII.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActXVIII.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActXIX.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActXX.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActXXI.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActXXII.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActXXIII.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end
for _, episode in StorylineActXXIV.episodes do
	table.insert(StorylineConfig.Episodes, episode)
end

local function boss(
	id: string,
	name: string,
	title: string,
	sprite: string,
	faction: string,
	weapon: BattleConfig.Weapon,
	skill: string,
	hp: number,
	atk: number,
	def: number,
	spd: number,
	portrait: string,
	hanzi: string
): Boss
	return {
		id = id,
		name = name,
		title = title,
		sprite = sprite,
		portrait = portrait,
		hanzi = hanzi,
		faction = faction,
		weapon = weapon,
		skill = skill,
		hp = hp,
		atk = atk,
		def = def,
		spd = spd,
	}
end

type StageSpec = {
	boss: Boss,
	name: string,
	minions: { string },
	intro: { string },
	reply: Line,
	scene: { Line }?,
	victory: Line,
	outro: { Line }?,
	defeat: string,
	rewards: Rewards,
	spiritIron: boolean?,
}

-- Enemy stats are base values; `scale` grows them stage by stage.
local SPECS: { StageSpec } = {}
for _, spec in StorylineActI.specs do
	table.insert(SPECS, spec)
end

local ACT_II_SPECS: { StageSpec } = {
	-- Act II: Shadow Bamboo Valley
	{
		name = "Bamboo Ambush",
		boss = boss(
			"viper_mo",
			"Bamboo Viper Mo",
			"Shadow Ambusher",
			"viper_mo",
			"ink",
			"saber",
			"Falling Leaf Strike",
			2400,
			80,
			20,
			126,
			"viper_mo",
			"竹葉青"
		),
		minions = { "shadow_assassin", "shadow_assassin", "mountain_bandit" },
		intro = { "Every stalk in this valley hides a blade." },
		reply = lin("Then I'll cut the forest down."),
		victory = lin("Quiet again. Too quiet. Keep moving."),
		defeat = "The bamboo keeps its dead.",
		rewards = { edicts = 0, coins = 800, gems = 40 },
		spiritIron = true,
	},
	{
		name = "Tang Poison Mist",
		boss = boss(
			"tang_hui",
			"Tang Hui",
			"Tang Clan Mistweaver",
			"tang_hui",
			"violet",
			"fan",
			"Seven-Step Mist",
			1950,
			80,
			14,
			118,
			"tang_hui",
			"毒霧"
		),
		minions = { "poison_disciple", "poison_disciple", "poison_disciple", "rogue_cultivator" },
		intro = { "The Tang Clan sells to anyone.", "Today, the Blood Sect bought the mist." },
		reply = shen("Seal your breath. Fight from the dantian."),
		victory = shen("Her poison is spent. Her loyalty never existed."),
		defeat = "Sleep sweetly.",
		rewards = { edicts = 0, coins = 950, gems = 50 },
		spiritIron = true,
	},
	{
		name = "Broken Bridge Duel",
		boss = boss(
			"ye_qing",
			"Ye Qing",
			"Bridge-Breaker Swordsman",
			"ye_qing",
			"jade",
			"sword",
			"Severed Plank",
			2200,
			78,
			22,
			112,
			"ye_qing",
			"斷橋"
		),
		minions = { "rogue_cultivator", "rogue_cultivator", "shadow_assassin" },
		intro = { "One bridge. One plank. One of us crosses." },
		reply = lin("Then step aside, or step off."),
		victory = lin("He fell like a leaf. I'll remember that stance."),
		defeat = "The river takes the loser.",
		rewards = { edicts = 0, coins = 1100, gems = 60 },
		spiritIron = true,
	},
	{
		name = "Blood Sect Vanguard",
		boss = boss(
			"commander_hong",
			"Commander Hong",
			"Blood Sect Vanguard",
			"commander_hong",
			"blood",
			"guandao",
			"Crimson Tide",
			2600,
			76,
			28,
			90,
			"commander_hong",
			"先鋒"
		),
		minions = { "blood_acolyte", "blood_acolyte", "blood_acolyte", "shadow_assassin" },
		intro = { "You took the mountain. We take the valley.", "Blood for every step." },
		reply = wei("Shields up. Let them break on us."),
		victory = wei("Vanguard broken. The valley floor is open."),
		defeat = "Your blood waters the bamboo.",
		rewards = { edicts = 0, coins = 1300, gems = 70 },
		spiritIron = true,
	},
	{
		name = "Shadow Valley Boss",
		boss = boss(
			"yan_wuying",
			"Yan Wuying",
			"Master of Shadow Bamboo Valley",
			"yan_wuying",
			"ink",
			"saber",
			"Thousand Shadow Bamboo",
			3000,
			84,
			26,
			116,
			"yan_wuying",
			"無影谷主"
		),
		minions = { "shadow_assassin", "shadow_assassin", "blood_acolyte", "poison_disciple" },
		intro = { "Bai Wuchen was my student. A proud one.", "I am not proud. I simply end things." },
		reply = shen("Then end it. We're listening."),
		victory = shen("The shadows lift. The valley breathes again."),
		defeat = "Silence. As promised.",
		rewards = { edicts = 0, coins = 2000, gems = 120 },
		spiritIron = true,
	},
}

for _, spec in ACT_II_SPECS do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActIII.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActIV.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActV.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActVI.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActVII.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActVIII.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActIX.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActX.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActXI.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActXII.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActXIII.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActXIV.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActXV.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActXVI.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActXVII.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActXVIII.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActXIX.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActXX.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActXXI.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActXXII.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActXXIII.specs do
	table.insert(SPECS, spec)
end
for _, spec in StorylineActXXIV.specs do
	table.insert(SPECS, spec)
end

local actByNumber: { [number]: Act } = {}
local actByStage: { [number]: Act } = {}
for _, act in StorylineConfig.Acts do
	actByNumber[act.number] = act
	for index = act.firstStage, act.lastStage do
		actByStage[index] = act
	end
end

local episodeByStage: { [number]: Episode } = {}
local episodeById: { [string]: Episode } = {}
for _, episode in StorylineConfig.Episodes do
	episodeById[episode.id] = episode
	for index = episode.firstStage, episode.lastStage do
		episodeByStage[index] = episode
	end
end

local STAGE_GROWTH = 1.18

local stages: { Stage } = {}
for index, spec in SPECS do
	local intro: { Line } = {}
	if spec.scene then
		intro = table.clone(spec.scene)
	else
		for _, text in spec.intro do
			table.insert(intro, bossLine(spec.boss, text))
		end
		table.insert(intro, spec.reply)
	end
	local rewards = table.clone(spec.rewards)
	if spec.spiritIron then
		rewards.spiritIron = EconomyConfig.getStageClearReward(index, true)
	end
	table.insert(stages, {
		index = index,
		actNumber = actByStage[index].number,
		episodeId = episodeByStage[index].id,
		name = spec.name,
		boss = spec.boss,
		minions = spec.minions,
		scale = STAGE_GROWTH ^ (index - 1),
		intro = intro,
		victory = spec.victory,
		outro = spec.outro or {},
		defeat = bossLine(spec.boss, spec.defeat),
		rewards = rewards,
	})
end
StorylineConfig.Stages = stages
StorylineConfig.STAGE_COUNT = #stages

function StorylineConfig.getStage(index: number): Stage?
	return stages[index]
end

function StorylineConfig.getEpisode(episodeId: string): Episode?
	return episodeById[episodeId]
end

function StorylineConfig.getEpisodeForStage(index: number): Episode?
	return episodeByStage[index]
end

function StorylineConfig.getAct(actNumber: number): Act?
	return actByNumber[actNumber]
end

function StorylineConfig.getActForStage(index: number): Act?
	return actByStage[index]
end

-- An act opens once every stage of the previous act is cleared.
function StorylineConfig.isActUnlocked(progress: Progress, actNumber: number): boolean
	local act = actByNumber[actNumber]
	return act ~= nil and progress.highestStage >= act.firstStage - 1
end

function StorylineConfig.isStageUnlocked(progress: Progress, index: number): boolean
	local act = actByStage[index]
	return act ~= nil
		and StorylineConfig.isActUnlocked(progress, act.number)
		and index >= 1
		and index <= StorylineConfig.STAGE_COUNT
		and index <= progress.highestStage + 1
end

-- Stage number within its act (Act II stage 11 shows as 1).
function StorylineConfig.stageNumberInAct(index: number): number
	local act = actByStage[index]
	return if act then index - act.firstStage + 1 else index
end

-- Scaled enemy squad in formation order; the boss is always slot 1.
function StorylineConfig.buildEnemyTemplates(index: number): { BattleConfig.UnitTemplate }
	local stage = stages[index]
	local function scaled(template: BattleConfig.UnitTemplate): BattleConfig.UnitTemplate
		return {
			id = template.id,
			name = template.name,
			faction = template.faction,
			weapon = template.weapon,
			role = template.role,
			hp = math.floor(template.hp * stage.scale),
			atk = math.floor(template.atk * stage.scale),
			def = math.floor(template.def * stage.scale),
			spd = template.spd,
		}
	end
	local b = stage.boss
	local templates = {
		scaled({
			id = b.id,
			name = b.name,
			faction = b.faction,
			weapon = b.weapon,
			role = "boss",
			hp = b.hp,
			atk = b.atk,
			def = b.def,
			spd = b.spd,
		}),
	}
	for _, mobId in stage.minions do
		table.insert(templates, scaled(BattleConfig.Mobs[mobId]))
	end
	return templates
end

function StorylineConfig.recommendedPower(index: number): number
	local total = 0
	for _, template in StorylineConfig.buildEnemyTemplates(index) do
		total += BattleConfig.unitPower(template)
	end
	return total
end

-- What to do after a lost stage, as one line: the gap to the stage's power, or a lineup change when the
-- team already has it. `format` writes a power the way the panel does.
function StorylineConfig.defeatAdvice(teamPower: number, neededPower: number, format: (number) -> string): string
	if teamPower < neededPower then
		return `Team power {format(teamPower)} against {format(neededPower)}. Level up your heroes, forge gear or summon, then return.`
	end
	return "Your power is enough for this stage. Change your lineup or raise your weakest hero, then try again."
end

-- Hard mode --------------------------------------------------------------------------------------

function StorylineConfig.isHardOpen(progress: Progress): boolean
	return progress.highestStage >= StorylineConfig.HARD_UNLOCK_STAGE
end

-- A stage can be fought on Hard once it is cleared on Normal and every stage before it is cleared on Hard.
function StorylineConfig.isHardStageUnlocked(progress: Progress, index: number): boolean
	return StorylineConfig.isHardOpen(progress)
		and stages[index] ~= nil
		and index <= progress.highestStage
		and index <= progress.hardStage + 1
end

-- The stage's squad with HARD_SCALE on HP and ATK.
function StorylineConfig.buildHardEnemyTemplates(index: number): { BattleConfig.UnitTemplate }
	local templates = StorylineConfig.buildEnemyTemplates(index)
	for _, template in templates do
		template.hp = math.floor(template.hp * StorylineConfig.HARD_SCALE)
		template.atk = math.floor(template.atk * StorylineConfig.HARD_SCALE)
	end
	return templates
end

function StorylineConfig.hardRecommendedPower(index: number): number
	local total = 0
	for _, template in StorylineConfig.buildHardEnemyTemplates(index) do
		total += BattleConfig.unitPower(template)
	end
	return total
end

-- What the first Hard clear of a stage pays. Spirit Iron here is a plain amount, not the story cache.
function StorylineConfig.hardRewards(index: number): Rewards
	local stage = stages[index]
	local act = actByStage[index]
	local finale = act ~= nil and index == act.lastStage
	local share = StorylineConfig.HARD_REWARD_SHARE
	return {
		edicts = if finale then StorylineConfig.HARD_FINALE_EDICTS else 0,
		coins = math.floor((stage.rewards.coins or 0) * share),
		gems = if finale then StorylineConfig.HARD_FINALE_GEMS else StorylineConfig.HARD_GEMS,
		spiritIron = math.floor((stage.rewards.spiritIron or 0) * share),
	}
end

-- The ally line shown on the VS card: the last thing an ally says before the fight.
function StorylineConfig.getVersusLine(stage: Stage): Line
	for index = #stage.intro, 1, -1 do
		if stage.intro[index].side == "ally" then
			return stage.intro[index]
		end
	end
	return stage.intro[#stage.intro]
end

function StorylineConfig.createDefault(): Progress
	return { highestStage = 0, hardStage = 0, seenEpisodes = {} }
end

function StorylineConfig.sanitize(raw: unknown): Progress
	local progress = StorylineConfig.createDefault()
	if typeof(raw) ~= "table" then
		return progress
	end
	local data = raw :: any
	local highest = data.highestStage
	if typeof(highest) == "number" and highest == highest then
		progress.highestStage = math.clamp(math.floor(highest), 0, StorylineConfig.STAGE_COUNT)
	end
	local hard = data.hardStage
	if typeof(hard) == "number" and hard == hard then
		progress.hardStage = math.clamp(math.floor(hard), 0, progress.highestStage)
	end
	if typeof(data.seenEpisodes) == "table" then
		for episodeId, seen in data.seenEpisodes do
			if typeof(episodeId) == "string" and seen == true and episodeById[episodeId] then
				progress.seenEpisodes[episodeId] = true
			end
		end
	end
	return progress
end

return StorylineConfig
