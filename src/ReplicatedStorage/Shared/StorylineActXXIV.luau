--!strict

-- Storyline Act XXIV "The Last Summer": stages 121-125 across five episodes, unlocked once Act XXIII is cleared.
-- Arc IV, "The Buyers", Vermilion Bird finale.
--
-- Mei Lan goes south for Bai Wuchen. Summer stands in the road at the south gate, a sharp boundary between
-- midwinter and heat: Toll-Keeper Shu Qi charges a summer of life each from the unused end (stage 121). In the
-- Tang family orange groves, trees flower, fruit and drop in a single day, and Tang Gang's mother has aged decades
-- overnight: the south is calling in every debt at once (stage 122). At the red-walled Counting House, clerks burn
-- slips in braziers while grey-coated Bursar Chou Nian skims one in ten; Bai Wuchen appears with his worn tablet.
-- The Wheel no longer takes orders, so the Bird means to be reborn inside one of the nine cradles (stage 123). On
-- a hill of white ash nine hundred years deep stands a pyre of orange wood and nine chained cradles; Ash-Warden
-- Yu Hui asks Ah Yu to attest as witness, and Ah Yu promises only honest witness (stage 124). At the pyre, the
-- Vermilion Bird spends all her summers at once and burns; from the ash rises an unordered tenth child, whom
-- Mei Lan takes in. Bai Wuchen, still bound, finds the infant has grabbed his finger. Only the northern landlord
-- remains (stage 125).
--
-- Mei Lan speaks as herself in every stage. Tang Gang guides the party south. Ah Yu is a witness of record: he
-- does not lie and does not accuse. Bai Wuchen has no line: tablet only. Long Zhenhai has no line; narrator only.
--
-- Pure data registered by StorylineConfig, like StorylineActXXIII. StorylineService grants the first-clear
-- rewards server-side through the same bridges. Nothing new is saved: `highestStage` only reaches further.
-- Shapes mirror StorylineConfig's; this module cannot require StorylineConfig.

local BattleConfig = require(script.Parent.Parent.BattleConfig)

type Side = "ally" | "enemy" | "narrator"

export type Line = {
	speaker: string,
	sprite: string?,
	portrait: string?,
	faction: string?,
	side: Side,
	text: string,
}

export type Boss = {
	id: string,
	name: string,
	title: string,
	sprite: string,
	portrait: string?,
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
	spiritIron: number?,
}

export type StageSpec = {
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

export type Episode = {
	id: string,
	actNumber: number,
	number: number,
	label: string?,
	title: string,
	synopsis: string,
	firstStage: number,
	lastStage: number,
	opening: { Line },
}

local StorylineActXXIV = {}

StorylineActXXIV.act = {
	number = 24,
	numeral = "XXIV",
	title = "The Last Summer",
	glyph = "朱夏",
	firstStage = 121,
	lastStage = 125,
}

local function ah(text: string): Line
	return { speaker = "Ah Yu", portrait = "ah_yu", side = "ally", text = text }
end
local function lin(text: string): Line
	return { speaker = "Lin Mei", sprite = "lin_mei", side = "ally", text = text }
end
local function wei(text: string): Line
	return { speaker = "General Wei", sprite = "general_wei", side = "ally", text = text }
end
local function gang(text: string): Line
	return { speaker = "Tang Gang", sprite = "tang_gang", side = "ally", text = text }
end
local function brute(text: string): Line
	return { speaker = "Mo Gu", sprite = "mo_gu", side = "ally", text = text }
end
-- Herself, on days twenty-one to twenty-five of forty years.
local function captain(text: string): Line
	return { speaker = "Mei Lan", portrait = "mei_lan", side = "ally", text = text }
end
-- The narrator also carries Bai Wuchen's worn tablet: he is bound and has no line in this act.
local function south(text: string): Line
	return { speaker = "The South", side = "narrator", text = text }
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

local function foe(who: Boss, text: string): Line
	return {
		speaker = who.name,
		sprite = who.sprite,
		portrait = who.portrait,
		faction = who.faction,
		side = "enemy",
		text = text,
	}
end

-- Base enemy stats; StorylineConfig scales them by global stage index.
local SHU = boss(
	"toll_keeper_shu_qi",
	"Toll-Keeper Shu Qi",
	"Keeper of the South Gate Toll",
	"toll_keeper_shu_qi",
	"blood",
	"staff",
	"Summer's Toll",
	3700,
	102,
	32,
	108,
	"toll_keeper_shu_qi",
	"收費"
)
local GUO = boss(
	"orchardist_guo_shu",
	"Orchardist Guo Shu",
	"Forcer of the Tang Groves",
	"orchardist_guo_shu",
	"blood",
	"fan",
	"Forced Harvest",
	3750,
	104,
	32,
	116,
	"orchardist_guo_shu",
	"催果"
)
local CHOU = boss(
	"bursar_chou_nian",
	"Bursar Chou Nian",
	"Skimmer of the Red Braziers",
	"bursar_chou_nian",
	"blood",
	"fan",
	"One Slip in Ten",
	4280,
	118,
	33,
	110,
	"bursar_chou_nian",
	"抽年"
)
local YU = boss(
	"ash_warden_yu_hui",
	"Ash-Warden Yu Hui",
	"Keeper of Nine Hundred Years of Ash",
	"ash_warden_yu_hui",
	"blood",
	"sword",
	"Nine Hundred Years of Ash",
	3700,
	102,
	34,
	108,
	"ash_warden_yu_hui",
	"餘灰"
)
-- The act boss: the Vermilion Bird herself, spending everything she holds at once.
local BIRD = boss(
	"vermilion_bird_last_summer",
	"Vermilion Bird",
	"Lady of the South, in Her Last Summer",
	"vermilion_bird_last_summer",
	"blood",
	"fan",
	"All My Summers at Once",
	4340,
	116,
	38,
	118,
	"vermilion_bird_last_summer",
	"朱夏"
)

StorylineActXXIV.episodes = {
	{
		id = "ls_ep1",
		actNumber = 24,
		number = 1,
		title = "Summer in the Road",
		synopsis = "One step past the south gate, midwinter stops. Cicadas sing in bare willow branches, and a toll-keeper waits beside a brass brazier.",
		firstStage = 121,
		lastStage = 121,
		opening = {
			south(
				"One step past the south gate, snow ends in a straight line across the flagstones. Beyond it the road shimmers with August heat."
			),
			gang("My road. Stay on the stone. Do not drink from the ditch, and do not eat what falls from the trees."),
			foe(
				SHU,
				"Shu Qi, toll-keeper. The south road is open to the capital's guests. The fee is small. One summer of life each, taken from the unused end."
			),
			lin(
				"Day twenty-one. The unused end. You mean the years we have not lived yet. That is not a toll, that is a bite."
			),
			foe(
				SHU,
				"You will not miss a summer forty years off. Nobody ever does, until it is already gone. Step up to the brazier and be warm."
			),
			captain(
				"Day twenty-one. I have forty years left and I know where every single one of them is going. Keep your brazier. We are walking through."
			),
		},
	},
	{
		id = "ls_ep2",
		actNumber = 24,
		number = 2,
		title = "The Orange Groves",
		synopsis = "The Tang family groves are white with blossom, heavy with fruit and ankle-deep in rot on the same afternoon.",
		firstStage = 122,
		lastStage = 122,
		opening = {
			south(
				"The Tang family groves. On one branch a bud opens, swells to a green orange, turns gold and drops before a man can cross the row."
			),
			gang(
				"Ten years of fruit in a morning. The roots are split. Half these trees were older than my grandfather."
			),
			foe(
				GUO,
				"Guo Shu, orchardist. My lady is closing her books. Every grove in the south owes her its summers, and today she takes the whole yield at once."
			),
			south(
				"At the gate of the Tang courtyard an old woman sits in a chair she could walk past yesterday. Her hair has gone the colour of dry grass overnight."
			),
			lin("Day twenty-two. Tang Gang. Your mother—"),
			gang(
				"I see her. She ate one orange in the famine thirty years ago. Today the bill came due. Move aside, Orchardist."
			),
			captain(
				"She paid for one winter with thirty years, and your lady still sent a man to strip the trees. Tang Gang, take the left. I have him."
			),
		},
	},
	{
		id = "ls_ep3",
		actNumber = 24,
		number = 3,
		title = "The Counting House",
		synopsis = "A compound of red walls where clerks feed wooden tallies into iron braziers. One man in grey stands behind the scales.",
		firstStage = 123,
		lastStage = 123,
		opening = {
			south(
				"Red walls, no roof over the courtyard. Clerks carry baskets of wooden slips and tip them into braziers that burn without smoke."
			),
			foe(
				CHOU,
				"Chou Nian, bursar. Nine slips to the fire, one to my sleeve. My lady does not count the tenth. She never has, and today she is in a hurry."
			),
			south(
				"Beside the far brazier stands Bai Wuchen, sleeves pinned with a red cord. He holds his worn chalk tablet against his chest and looks at Mei Lan."
			),
			lin("Day twenty-three. Bai! You are here. What are they burning?"),
			south(
				"The tablet: 'THE WHEEL NO LONGER TAKES ORDERS. SHE CANNOT BUY A BIRTH. SHE MEANS TO BE REBORN INSIDE ONE OF THE NINE CRADLES.'"
			),
			captain(
				"Nine children she bought with the claims. She is burning the whole south to heat one nest. Bursar. Empty your sleeve and step away from him."
			),
		},
	},
	{
		id = "ls_ep4",
		actNumber = 24,
		number = 4,
		title = "The Nest",
		synopsis = "A hill of white ash nine hundred years deep, a pyre of orange wood, and nine cradles chained around its rim.",
		firstStage = 124,
		lastStage = 124,
		opening = {
			south(
				"A hill of white ash nine hundred years deep. At the crest stands a pyre of dry orange wood, and around it nine cradles held by brass chains."
			),
			foe(
				YU,
				"Yu Hui, warden of the ash. Welcome, witness of record. My lady asked for you by name. Stand where you can see all nine cradles clearly."
			),
			gang(
				"Orange wood burns hot and clean. My clan's groves, stacked like kindling. I am going to break his sword over his knee."
			),
			lin(
				"Day twenty-four. Nine cradles, and the ash is warm through my boots. Ah Yu, do not promise her anything."
			),
			ah(
				"I have never promised a landlord an outcome. I promise what I always promise: I will stand here, I will look, and I will say only what is so."
			),
			captain(
				"Then look at the chains first, Ah Yu. Nine children are not kindling for an old bird's second turn. Warden. Unhook them."
			),
		},
	},
	{
		id = "ls_ep5",
		actNumber = 24,
		number = 5,
		label = "Finale",
		title = "The Last Summer",
		synopsis = "The pyre catches without a flint. The Lady of the South spreads her wings over nine cradles and calls every summer she has ever owned.",
		firstStage = 125,
		lastStage = 125,
		opening = {
			south(
				"The orange wood catches with a sound like a dry fan opening. Out of the heat steps a woman whose sleeves are made of feathers that do not burn."
			),
			foe(
				BIRD,
				"So the guard came south, and brought the witness. Good. Nine hundred years I have kept this road warm. Now I spend the last of it."
			),
			lin(
				"Day twenty-five. The air is bending. My hair is hot. Mei Lan, she is pulling every summer in the valley into the pyre."
			),
			foe(
				BIRD,
				"One cradle will hold me. The witness will attest it, and what is held is owned. Watch closely, little emperor. You will not see a phoenix twice."
			),
			south(
				"At the rim of the ash, Bai Wuchen lifts his worn tablet: 'DO NOT LET HER TOUCH A CRADLE. LET HER SPEND IT ALL ON US.'"
			),
			captain(
				"Day twenty-five. You asked for a witness, Lady of the South. Here we are. Spend your summers on me. You are not having a single one of those children."
			),
		},
	},
} :: { Episode }

StorylineActXXIV.specs = {
	{
		name = "Summer in the Road",
		boss = SHU,
		minions = { "mountain_bandit", "rogue_cultivator", "shadow_assassin", "rogue_cultivator" },
		intro = {},
		reply = captain(
			"Take your toll from the wind, Shu Qi. Not one summer off these people, not from the front end and not from the back."
		),
		scene = {
			foe(
				SHU,
				"Every traveller pays. The road south is warm because someone gave up a July to pave it. A fair exchange, entered in red."
			),
			gang("Lies. My uncle paid three summers for one dry harvest. He died at forty looking like ninety."),
			wei("Sir, the flagstones are hot through my boots. The horses will not cross the line without blinders."),
			ah(
				"I see a brass brazier and a tally stick. I see no deed signed by any of us. A toll without a gate-order is only a man in the road."
			),
			foe(
				SHU,
				"My lady's summer is order enough. Drop a year in the coals, or stand in the snow and watch your friend go south without you."
			),
			captain(
				"Take your toll from the wind, Shu Qi. Not one summer off these people, not from the front end and not from the back."
			),
		},
		victory = gang("Brazier is over. Coals went out on the snow. Told you: stay on the stone and keep walking."),
		outro = {
			foe(
				SHU,
				"Knock it over if you like. The road is already paid for, all the way to the ash hill. You are only walking through what she has already called in."
			),
			lin(
				"Day twenty-one, and the snow behind us is melting backwards. Tang Gang, how far to your clan's groves?"
			),
			gang("One day, if the road holds. Half a day, if the trees are already going."),
			captain(
				"Then we do not stop for dark. Bai Wuchen gave us a week in that market. We are not wasting a day of it on a toll-keeper."
			),
		},
		defeat = "One summer from the unused end. You will not miss it yet.",
		rewards = { edicts = 3, coins = 55194000, gems = 1820600 },
		spiritIron = true,
	},
	{
		name = "The Orange Groves",
		boss = GUO,
		minions = { "shadow_assassin", "mountain_bandit", "shadow_assassin", "rogue_cultivator" },
		intro = {},
		reply = captain(
			"You stripped a valley to feed one fire and aged a woman thirty years before noon. Put the fan down, Orchardist."
		),
		scene = {
			foe(
				GUO,
				"Look at the boughs. Three seasons of oranges before dusk. No blight, no frost. Your clan asked for warm winters, Tang Gang. This is the interest."
			),
			gang(
				"Nobody asked for a tree to flower itself to death. Nobody asked for my mother's hair to turn white in one night."
			),
			ah(
				"I see fruit falling unpicked. I see roots split through the dirt. A harvest that kills the orchard is not a harvest."
			),
			foe(
				GUO,
				"My lady will not need this orchard tomorrow. Tomorrow she begins again, and a new bird plants its own trees."
			),
			brute("Trees are crying. Smells like sweet smoke. Do not like it. Hit the man with the fan."),
			captain(
				"You stripped a valley to feed one fire and aged a woman thirty years before noon. Put the fan down, Orchardist."
			),
		},
		victory = gang(
			"Fan is in two pieces. The wind stopped. Mother says the heat is off her hands. She is making tea. Told me not to bleed on the steps."
		),
		outro = {
			foe(
				GUO,
				"Too late for the outer rows. The slips are already at the Counting House, and the braziers have been lit since dawn."
			),
			lin("Day twenty-two. She is calling in every debt in the south at once. Why today? Why not last winter?"),
			gang(
				"Because a phoenix only empties its nest when it means to burn it. The Counting House is past the ridge. I know the back wall."
			),
			captain("Take a minute with your mother, Tang Gang. We can spare a cup of tea. Then show us that wall."),
		},
		defeat = "Every season at once. Nothing left in the root.",
		rewards = { edicts = 3, coins = 59541000, gems = 1919000, shards = { heroId = "tang_gang", amount = 15 } },
		spiritIron = true,
	},
	{
		name = "The Counting House",
		boss = CHOU,
		minions = { "shadow_assassin", "rogue_cultivator", "shadow_assassin", "rogue_cultivator" },
		intro = {},
		reply = captain(
			"Nine to the fire and one to your sleeve. You are stealing from a burning house, Bursar, and you are standing between me and my friend."
		),
		scene = {
			foe(
				CHOU,
				"A modest commission. One slip in ten keeps a man young through three dynasties. What is a handful of summers to a lady who owns the south?"
			),
			lin(
				"Day twenty-three, and even the clerk is skimming. Bai—is that true? She wants to put herself in one of the nine children?"
			),
			south(
				"The tablet: 'THE WHEEL REFUSED HER. NO NEW VESSEL. SO SHE BOUGHT NINE EMPTY CRADLES AND ONE HOUSE THAT KNOWS THE LEDGER.'"
			),
			ah(
				"I see nine baskets of burnt slips, and a tenth bundle hidden in a grey coat. I see Bai Wuchen's sleeves pinned, and his hands free enough to write."
			),
			foe(
				CHOU,
				"The prisoner stays by the scales until the warden sends for him. My lady wants her bookkeeper at the nest when she turns."
			),
			wei(
				"Sir, the clerks are running for the back gate. Only the grey coat is left between us and the brazier."
			),
			captain(
				"Nine to the fire and one to your sleeve. You are stealing from a burning house, Bursar, and you are standing between me and my friend."
			),
		},
		victory = lin(
			"Day twenty-three. His sleeve tore open and fifty years of slips hit the flagstones. Somebody's grandmother just got her knees back."
		),
		outro = {
			foe(
				CHOU,
				"Take the slips, take the scales. You cannot cut that red cord without her hand, and the pyre on the ash hill is already stacked."
			),
			south(
				"Mei Lan reaches for the red cord on Bai Wuchen's sleeves. It burns cold against her fingers and will not part. He shakes his head once."
			),
			south("The tablet: 'DO NOT CUT IT. IT LEADS TO THE NINE CRADLES. FOLLOW ME UP THE HILL.'"),
			gang(
				"The ash hill. My grandfather said it was white before the first emperor built a wall. Nobody goes up it in summer."
			),
			captain(
				"Then we are the first. Stay beside me, Bai Wuchen. You do not walk up a hill alone with my fan still in my belt."
			),
		},
		defeat = "One slip in ten. Nobody counts the tenth.",
		rewards = { edicts = 3, coins = 63984000, gems = 2027000 },
		spiritIron = true,
	},
	{
		name = "The Nest",
		boss = YU,
		minions = { "rogue_cultivator", "shadow_assassin", "mountain_bandit", "shadow_assassin" },
		intro = {},
		reply = captain(
			"He will attest what happens on this hill, not what your lady wrote on a slip. Stand clear of those cradles, Warden."
		),
		scene = {
			foe(
				YU,
				"Nine hundred years of white ash under your feet. Every time my lady sheds a life, the dust rises a finger's breadth. Today it rises again."
			),
			ah(
				"I see nine cradles chained to brass stakes. I see nine children asleep in the heat. None of them has signed anything."
			),
			foe(
				YU,
				"They do not need to sign. When my lady steps into a cradle and takes hold of it, you will attest what is held. That is why you were invited."
			),
			lin("Day twenty-four. She is trying to use Ah Yu's own law to steal a child's body. Tell him no, Ah Yu."),
			ah(
				"I cannot say what I will not see. I can say that I will not lie for her, and I will not look away. Honest witness is all I have."
			),
			south(
				"Far off, on a ship anchored off the east coast, a man in a good coat wakes from a dream of red feathers and asks his shuttered cabin what month it is."
			),
			captain(
				"He will attest what happens on this hill, not what your lady wrote on a slip. Stand clear of those cradles, Warden."
			),
		},
		victory = brute(
			"Broke nine brass stakes. Chains are off. Children are warm, still breathing. Carrying two on each shoulder."
		),
		outro = {
			foe(
				YU,
				"You broke the chains, not the pyre. Listen. The orange wood is singing. She does not need brass to find a cradle."
			),
			gang("Get the cradles back past the ash line. General Wei, take the other five. I will hold the slope."),
			wei("Nine children clear of the rim, sir. Every last one of them."),
			lin("Day twenty-four is done, and the sky has gone the colour of a kiln. Mei Lan. She is coming down."),
			captain(
				"Keep the children behind the ridge. Ah Yu, stay where you can see the fire. If she wants a witness, let her have one."
			),
		},
		defeat = "Nine hundred years of ash, and room for more.",
		rewards = { edicts = 4, coins = 68931000, gems = 2147500 },
		spiritIron = true,
	},
	{
		name = "The Pyre of Orange Wood",
		boss = BIRD,
		minions = { "shadow_assassin", "rogue_cultivator", "shadow_assassin", "mountain_bandit" },
		intro = {},
		reply = captain(
			"Your cradles are empty and your summer is spent. Burn if you must, Lady of the South, but you burn alone."
		),
		scene = {
			foe(
				BIRD,
				"Nine cradles moved behind the ridge. Clever guard. Do you think a hill is wide enough to hide a child from the south?"
			),
			lin(
				"Day twenty-five! The heat is pulling the breath out of my lungs—she is folding her wings over the whole crest!"
			),
			foe(
				BIRD,
				"All my summers at once. Every orange grove, every toll, every year I bought and kept in a jar. Stand in it, mortal, and see what lasts."
			),
			gang("My mother's thirty years are in that fire. Give them back, Bird, or I drag you down with my chain."),
			ah(
				"I see a bird spending everything she holds. I see nine cradles out of her reach. I see nothing in her hands."
			),
			south(
				"The tablet, held steady in the glare: 'IF SHE HOLDS NOTHING WHEN SHE BURNS, SHE OWNS NOTHING WHEN SHE WAKES.'"
			),
			captain(
				"Your cradles are empty and your summer is spent. Burn if you must, Lady of the South, but you burn alone."
			),
		},
		victory = ah(
			"I see the wings fold shut. I see the fire go white and fall into the ash. I see that she held no cradle when she burned. That is so."
		),
		outro = {
			south(
				"The Vermilion Bird folds both wings to her chest and burns without a cry. Heat leaves the valley in one breath; snow falls on the ash."
			),
			lin("Day twenty-five. It is over. Look—in the middle of the white ash. Something moved."),
			south(
				"Where the pyre stood lies a small infant in warm soot, blinking at the snow. Nine cradles wait behind the ridge; this is a tenth."
			),
			ah(
				"I attest what I see. Nine children in nine cradles, and an unordered tenth child risen from the ash. No receipt, no claim, no debt."
			),
			captain(
				"An unordered tenth. She is freezing. Give me my cloak—there. Quiet now. You are coming with me."
			),
			south(
				"Bai Wuchen's wrists are still bound by grey ledger thread. As Mei Lan steps beside him, the infant reaches out and grabs his finger."
			),
			south(
				"Bai Wuchen looks down at the small fist around his knuckle. He does not lift the tablet. He does not pull his hand away."
			),
			gang(
				"The south road is winter again. My mother's orchard is quiet. That leaves only one landlord still sitting in his seat."
			),
			wei(
				"The north, sir. The Black Tortoise has not moved since the capital's bells rang, and the Regent's ship still lies off the coast."
			),
			captain(
				"Day twenty-five of forty years. Nine children going home, one more in my coat, and the northern landlord still waiting. Turn north."
			),
		},
		defeat = "All her summers at once. Ash to ash.",
		rewards = { edicts = 8, coins = 83320000, gems = 2829100 },
		spiritIron = true,
	},
} :: { StageSpec }

assert(
	#StorylineActXXIV.specs == StorylineActXXIV.act.lastStage - StorylineActXXIV.act.firstStage + 1,
	"StorylineActXXIV: stage specs must cover the act's stage range"
)

return StorylineActXXIV
