--!strict

--[[
	Hero Signature Techniques (絕招). Pure Luau (no Roblox APIs), so tools/verify/techniques.luau runs it
	headless. One technique per hero id; BattleConfig.act (server sim) fills each hero's Inner Energy (內力)
	meter, casts at full meter and applies what `resolve` returns. Meters live in battle state only.

	Story bosses have one each in `ByBoss`, same shape plus `chargeTurns`: a boss gathers force for that
	many turns before it unleashes, and a hero's stun landing meanwhile staggers it.

	Steadfast (抗), the one stun-resistance rule: a unit's `stunGuard` counts the actions it stays steadfast,
	and a stun aimed at a steadfast unit is resisted (the damage lands, nothing else). A unit becomes
	steadfast for STEADFAST_TURNS actions when it wakes from a stun, and when it is staggered: a stun on a
	boss that is gathering force no longer stops it cold. The boss keeps its turn and its force, gathers
	again, and that technique lands at STAGGER_POWER.

	To remove: delete this module and tools/verify/techniques.luau, then the `Techniques` uses in
	BattleConfig, AutoBattleService, MurimArenaUI and CombatFeelFX.
]]

-- "rage" is boss-only: a strike that also raises the boss's ATK by RAGE_MULTIPLIER, once per battle.
export type Kind = "strike" | "sweep" | "heal" | "shield" | "stun" | "rage"

export type Technique = {
	hanzi: string,
	english: string,
	kind: Kind,
	-- Multiplier: of a basic attack's damage (strike / sweep / stun), of the caster's ATK (heal / shield).
	power: number,
	energyCost: number,
	-- Heal only: the cast also wards each ally with a shield of this multiple of the caster's ATK.
	shield: number?,
	-- Bosses only: turns spent gathering force before the technique lands (1..2).
	chargeTurns: number?,
}

-- The fields of a battle unit the resolver reads. It never writes to them.
export type Fighter = {
	uid: string,
	hp: number,
	maxHp: number,
	atk: number,
	def: number,
	stun: number?,
	stunGuard: number?,
	charging: number?,
	raged: boolean?,
}

-- `hp` is the target's HP after the server applied the result; the resolver leaves it nil.
export type Result = {
	targetId: string,
	damage: number?,
	heal: number?,
	shield: number?,
	stunTurns: number?,
	-- ATK multiplier the caster gains (rage).
	rage: number?,
	-- Set by the server when the stun staggered a target that was gathering force.
	interrupt: boolean?,
	-- The target was steadfast (抗), so the stun did not take. Display only.
	resisted: boolean?,
	hp: number?,
}

local Techniques = {}

Techniques.ENERGY_CAP = 100
Techniques.ENERGY_PER_ATTACK = 25
Techniques.ENERGY_PER_HIT_TAKEN = 10
-- Must match BattleConfig.DAMAGE_SCALE (checked by the verifier).
Techniques.DAMAGE_SCALE = 1.8
Techniques.STUN_TURNS = 1
-- Actions a unit stays steadfast (抗) after waking from a stun or being staggered: stuns on it are
-- resisted, so they never chain. Long enough to cover a boss gathering force again (MAX_CHARGE_TURNS + 1).
Techniques.STEADFAST_TURNS = 3
-- Damage share of a technique unleashed by a boss that was staggered while gathering it.
Techniques.STAGGER_POWER = 0.55
Techniques.RAGE_MULTIPLIER = 1.3
-- A boss below this share of its HP enters its second form and starts gathering force at once (one time).
Techniques.PHASE_TWO_HP = 0.5
Techniques.MAX_CHARGE_TURNS = 2
Techniques.MAX_RESULTS = 10
-- Kept level with BattleConfig.MAX_TEMPLATE_STAT so techniques scale as far as basic attacks do.
Techniques.MAX_AMOUNT = 1e15

Techniques.KINDS = { "strike", "sweep", "heal", "shield", "stun" } :: { Kind }

local function define(
	hanzi: string,
	english: string,
	kind: Kind,
	power: number,
	energyCost: number,
	shield: number?
): Technique
	return { hanzi = hanzi, english = english, kind = kind, power = power, energyCost = energyCost, shield = shield }
end

-- Names match HeroRoster.techniqueHanzi / techniqueName for roster heroes (checked by the verifier).
Techniques.ByHero = {
	-- Mount Hua
	lin_mei = define("二十四梅花", "Twenty-Four Plum Blossoms", "strike", 2, 100),
	elder_yun = define("雲海陣", "Cloud Sea Formation", "shield", 0.9, 100),
	bai_song = define("松根樁", "Pine Root Stance", "shield", 1.1, 90),
	hua_xian = define("梅雨劍陣", "Plum Rain Sword Array", "sweep", 0.7, 100),
	-- Wudang
	elder_shen = define("太極雲手", "Taiji Cloud Hands", "heal", 1, 100),
	zhang_qing = define("山門掃", "Mountain Gate Sweep", "sweep", 0.6, 90),
	song_yuan = define("北斗陣", "Big Dipper Array", "stun", 1.2, 100),
	feng_yu = define("梯雲縱", "Ladder to the Clouds", "strike", 2.2, 100),
	he_lan = define("白鶴亮翅", "White Crane Spreads Wings", "strike", 2, 100),
	-- Tang Clan
	tang_lian = define("暴雨梨花", "Rain of Pear Blossoms", "sweep", 0.65, 100),
	tang_gang = define("縛鐵網", "Binding Iron Web", "stun", 1.1, 90),
	tang_yao = define("百草霧", "Hundred Herb Mist", "heal", 1.1, 100),
	tang_patriarch = define("封天武庫", "Heaven-Sealing Arsenal", "sweep", 0.75, 100),
	tang_xiu = define("繡花針", "Embroidery Needles", "stun", 1, 90),
	-- Blood Sect
	general_wei = define("血旗衝鋒", "Blood Banner Charge", "strike", 1.9, 90),
	xue_ying = define("赤月斬", "Crimson Crescent", "strike", 2.1, 100),
	mo_gu = define("白骨牢", "Bone Cage", "stun", 1.1, 90),
	xue_mo = define("血海掌", "Sea of Blood Palm", "sweep", 0.75, 100),
	-- Arc IV heroes. Mei Lan's heal also leaves a jade ward (the last argument, a multiple of her ATK).
	mei_lan = define("玉瓣護心", "Jade Petals Guard the Heart", "heal", 0.8, 100, 0.5),
	ah_yu = define("據實", "As It Is", "stun", 1.15, 90),
	wuchen = define("還蓮掌", "Lotus Returned", "strike", 2.05, 100),
	luo_jing = define("八門解印", "Eight Gates Unsealed", "sweep", 0.65, 100),
	qiao_ren = define("橫江護陣", "River Holds the Line", "shield", 1.05, 100),
	-- Starter squad heroes outside the roster
	iron_monk = define("金鐘罩", "Golden Bell Guard", "shield", 1.1, 90),
	jade_archer = define("穿雲箭", "Cloud-Piercing Arrow", "strike", 2, 100),
	-- Lookism
	char_0001 = define("", "Black-Eyed Counter", "strike", 2.15, 100),
	char_0002 = define("", "Perfect Form", "sweep", 0.73, 100),
	char_0003 = define("", "Improvised Blade", "strike", 2.15, 100),
	char_0004 = define("", "First-Body Resolve", "strike", 1.9, 90),
	char_0005 = define("", "Copied Footwork", "strike", 1.9, 90),
	char_0006 = define("", "Muay Thai Barrage", "sweep", 0.6, 90),
	char_0007 = define("", "Iron Boxing", "strike", 1.9, 90),
	char_0008 = define("", "Wild Instinct", "sweep", 0.6, 90),
	char_0009 = define("", "Silent Counter", "strike", 1.75, 90),
	char_0010 = define("", "Heart Strike", "stun", 1, 90),
	char_0011 = define("", "Last-Ditch Punch", "strike", 1.65, 90),
	char_0012 = define("", "Wrestling Clinch", "shield", 0.76, 90),
	char_0013 = define("", "Unbridled Strength", "strike", 2, 100),
	-- Solo Leveling
	char_0100 = define("", "Arise", "sweep", 0.73, 100),
	char_0101 = define("", "Ant King's Rush", "strike", 2, 100),
	char_0102 = define("", "Crimson Blade", "strike", 2, 100),
	char_0103 = define("", "Sword Dance", "sweep", 0.67, 100),
	char_0104 = define("", "Fire Dragon", "sweep", 0.6, 90),
	char_0105 = define("", "Hunter's Guard", "shield", 0.9, 90),
	char_0106 = define("", "Shield Formation", "shield", 0.82, 90),
	char_0107 = define("", "Iron Wall", "shield", 0.82, 90),
	char_0108 = define("", "Dungeon Slash", "strike", 1.65, 90),
	char_0109 = define("", "Supply Run", "heal", 0.7, 90),
	-- unOrdinary
	char_0200 = define("", "Time Freeze", "stun", 1.25, 100),
	char_0201 = define("", "Aura Mimicry", "sweep", 0.73, 100),
	char_0202 = define("", "Barrier", "shield", 1, 100),
	char_0203 = define("", "Lightning Arc", "sweep", 0.6, 90),
	char_0204 = define("", "Energy Beam", "strike", 1.9, 90),
	char_0205 = define("", "Hunter Lock", "strike", 1.9, 90),
	char_0206 = define("", "Energy Vines", "stun", 1, 90),
	char_0207 = define("", "Phase Shift", "strike", 1.75, 90),
	char_0208 = define("", "Hold the Block", "shield", 0.76, 90),
	-- Omniscient Reader's Viewpoint
	char_0300 = define("", "Omniscient Viewpoint", "stun", 1.15, 100),
	char_0301 = define("", "Breaking the Sky", "strike", 2, 100),
	char_0302 = define("", "Avatar", "sweep", 0.6, 90),
	char_0303 = define("", "Hour of Judgment", "strike", 1.9, 90),
	char_0304 = define("", "Steel Transformation", "shield", 0.9, 90),
	char_0305 = define("", "Insect Command", "sweep", 0.54, 90),
	char_0306 = define("", "Beast Taming", "heal", 0.77, 90),
	char_0307 = define("", "Last Train", "strike", 1.65, 90),
	-- Eleceed
	char_0400 = define("", "Electric Domain", "sweep", 0.73, 100),
	char_0401 = define("", "Recovery Field", "heal", 0.86, 90),
	char_0402 = define("", "Supersonic Dash", "strike", 2, 100),
	char_0403 = define("", "Gale Cutter", "sweep", 0.6, 90),
	char_0404 = define("", "Ice Bind", "stun", 1.1, 90),
	char_0405 = define("", "Psychokinetic Lift", "stun", 1.1, 90),
	char_0406 = define("", "Gravity Field", "shield", 0.82, 90),
	char_0407 = define("", "Practice Strike", "strike", 1.65, 90),
	-- The Beginning After the End
	char_0500 = define("", "Lightning Blade", "strike", 2, 100),
	char_0501 = define("", "Elderwood Surge", "sweep", 0.6, 90),
	char_0502 = define("", "Asuran Ward", "heal", 0.86, 90),
	char_0503 = define("", "Windstep Blades", "strike", 1.9, 90),
	char_0504 = define("", "Earth Spikes", "stun", 1, 90),
	char_0505 = define("", "Mana Bolt", "strike", 1.65, 90),
	-- The Boxer
	char_0600 = define("", "Slip and Jab", "strike", 1.9, 90),
	char_0601 = define("", "Sunlit Counter", "strike", 2, 100),
	-- Awakening forms
	char_0003_awakened = define("", "50 Technique Moonlight", "sweep", 0.81, 100),
	char_0002_awakened = define("", "Ultra Instinct", "sweep", 0.81, 100),
	char_0201_awakened = define("", "Berserk Mimicry", "sweep", 0.81, 100),
	char_0005_awakened = define("", "Infinite Technique", "strike", 2.3, 100),
	char_0009_awakened = define("", "Systema", "stun", 1.1, 90),
	char_0006_awakened = define("", "Justice Barrage", "sweep", 0.67, 100),
	char_0008_awakened = define("", "Hostel's Fang", "strike", 2, 100),
	char_0010_awakened = define("", "CQC Heart Strike", "stun", 1.25, 100),
	char_0600_awakened = define("", "Perfect Counter", "strike", 2.3, 100),
	char_0004_awakened = define("", "Refined Copy", "strike", 2.3, 100),
	char_0100_awakened = define("", "Shadow Legion", "sweep", 0.81, 100),
	char_0300_awakened = define("", "Final Scenario", "stun", 1.3, 100),
	char_0400_awakened = define("", "Thunderfall", "sweep", 0.81, 100),
	char_0500_awakened = define("", "Aether Edge", "strike", 2.3, 100),
} :: { [string]: Technique }

-- Heroes who cannot be stunned at all: BattleConfig starts them steadfast (抗) for the whole battle.
-- Ah Yu is a witness of record; he cannot shut his eyes.
Techniques.Unblinking = { ah_yu = true } :: { [string]: boolean }
-- Steadfast actions an unblinking unit starts with: more than any battle has.
Techniques.UNBLINKING_GUARD = 1e9

local function boss(hanzi: string, english: string, kind: Kind, power: number, chargeTurns: number): Technique
	return {
		hanzi = hanzi,
		english = english,
		kind = kind,
		power = power,
		energyCost = Techniques.ENERGY_CAP,
		chargeTurns = chargeTurns,
	}
end

-- Keyed by Story boss id. English names match the boss's `skill` in BattleConfig / StorylineConfig (checked
-- by the verifier).
Techniques.ByBoss = {
	-- Arena story stages (BattleConfig)
	iron_fang_gou = boss("狼牙突", "Fang Rush", "strike", 2.4, 1),
	river_serpent_lu = boss("盤潮槍", "Coiling Tide", "sweep", 0.9, 1),
	fallen_abbot_kong = boss("灰鐘擊", "Ash Bell Strike", "stun", 1.6, 1),
	poison_widow_hua = boss("夜毒紗", "Nightshade Veil", "sweep", 0.9, 1),
	iron_blood_warlord = boss("鐵血橫掃", "Iron Blood Sweep", "sweep", 0.95, 1),
	shadow_blade_mo = boss("千葉斬", "Thousand Leaf Cut", "strike", 2.4, 1),
	frost_palm_bai = boss("寒霜掌", "Frost Palm", "stun", 1.6, 1),
	desert_hawk_khan = boss("鷹羽雨", "Hawk Rain", "sweep", 0.9, 1),
	bellkeeper_ruan = boss("第九鐘", "Ninth Bell", "stun", 1.6, 1),
	crimson_lotus_elder = boss("蓮華刃", "Lotus Bloom Blade", "rage", 1.6, 1),
	thunder_fist_lei = boss("裂天拳", "Heaven Splitting Fist", "strike", 2.5, 1),
	lantern_witch_yin = boss("引魂燈", "Soul Lantern", "stun", 1.6, 1),
	sword_saint_shade = boss("天劍雨", "Heavenly Sword Rain", "sweep", 0.95, 1),
	demon_herald = boss("血月祭", "Blood Moon Rite", "rage", 1.6, 1),
	demon_sovereign = boss("十獄橫掃", "Ten Hells Sweep", "sweep", 1.2, 2),
	-- Farm boss presentation uses these names. BattleConfig supplies each gate's original tuning.
	farm_boxer_boss = boss("", "Championship Hook", "strike", 2.4, 1),
	farm_lookism_boss = boss("", "Crew Breaker", "strike", 2.4, 1),
	farm_unordinary_boss = boss("", "Aura Break", "strike", 2.4, 1),
	farm_eleceed_boss = boss("", "Force Burst", "strike", 2.4, 1),
	farm_tbate_boss = boss("", "Mana Edge", "strike", 2.4, 1),
	farm_orv_boss = boss("", "Scenario Verdict", "strike", 2.4, 1),
	farm_sololeveling_boss = boss("", "Gate Cleaver", "strike", 2.4, 1),
	-- Storyline Act I
	steward_gou = boss("潑桶式", "Bucket Toss", "strike", 2.2, 1),
	ding_the_elder = boss("借膽拳", "Borrowed Courage", "rage", 1.5, 1),
	warden_ma = boss("止水斬", "Still Water Cut", "strike", 2.4, 1),
	zhao_kun = boss("偷蓮掌", "Borrowed Lotus Palm", "strike", 2.4, 1),
	proctor_he = boss("九十九階", "Ninety-Nine Steps", "sweep", 0.9, 1),
	tie_heng = boss("三十杖", "Thirty Strokes", "stun", 1.6, 1),
	attendant_ruo = boss("滅燈刀", "Snuffed Lantern", "strike", 2.4, 1),
	deacon_kun = boss("旗稅杖", "Banner Toll", "sweep", 0.9, 1),
	lotus_shadow_yan = boss("喪鐘花雨", "Tolling Petals", "sweep", 0.95, 1),
	bai_wuchen = boss("血蓮掌第九式", "Blood Lotus Palm, Ninth Form", "rage", 1.8, 2),
	-- Storyline Act II
	viper_mo = boss("落葉擊", "Falling Leaf Strike", "strike", 2.4, 1),
	tang_hui = boss("七步霧", "Seven-Step Mist", "stun", 1.6, 1),
	ye_qing = boss("斷板劍", "Severed Plank", "strike", 2.4, 1),
	commander_hong = boss("赤潮斬", "Crimson Tide", "sweep", 0.95, 1),
	yan_wuying = boss("千影竹", "Thousand Shadow Bamboo", "sweep", 1.2, 2),
	-- Storyline Act III
	gate_warden_tang_su = boss("疊針屏", "Folded Needle Screen", "stun", 1.6, 1),
	needle_master_tang_ji = boss("無聲針雨", "Rain of Silent Needles", "sweep", 0.95, 1),
	lotus_alchemist_tang_wan = boss("枯蓮散", "Withering Lotus", "stun", 1.6, 1),
	envoy_xue_ling = boss("血契槍", "Crimson Bargain", "rage", 1.6, 1),
	matriarch_tang_ruo = boss("千蓮輓歌", "Thousand Lotus Requiem", "sweep", 1.2, 2),
	-- Storyline Act IV (Bai Wuchen returns with his Act I technique)
	ferryman_hei = boss("沉舟槳", "Sinking Oar", "strike", 2.4, 1),
	ledger_keeper_qiu = boss("朱筆判", "Red Ink Verdict", "stun", 1.6, 1),
	jailer_sha = boss("鐵蓮鎖", "Iron Lotus Chain", "sweep", 0.95, 1),
	matriarch_yin_furong = boss("血蓮盛放", "Blood Lotus in Full Bloom", "sweep", 1.25, 2),
	-- Storyline Act V (Bai Wuchen again). The Censor's is the reveal: two turns gathering the Lotus under
	-- the Regent's seal, then a blow that leaves her enraged.
	captain_han_lie = boss("朱門箭雨", "Vermilion Gate Volley", "sweep", 0.95, 1),
	censor_yin_suhe = boss("龍印血蓮", "Lotus Under Dragon Seal", "rage", 1.7, 2),
	chamberlain_gao = boss("睡蓮敬酒", "Sleeping Lotus Toast", "stun", 1.6, 1),
	sworn_blade_gu_canghai = boss("封天誓斬", "Oath That Seals Heaven", "sweep", 1.3, 2),
	-- Storyline Act VI. The Regent gathers for two turns, like every act boss since the Matriarch.
	commander_tie_heng = boss("斷階斬", "Oath-Line Cleaver", "strike", 2.4, 1),
	watchmaster_qin_wuyan = boss("檐雨", "Rain From the Eaves", "sweep", 0.95, 1),
	grand_tutor_pei = boss("焚詔成灰", "Ashes of the Edict", "rage", 1.7, 1),
	bellmaster_lu_chen = boss("鎮魂鐘", "Soul-Stilling Peal", "stun", 1.6, 1),
	regent_long_zhenhai = boss("九龍朝闕", "Nine Dragons Bow", "sweep", 1.3, 2),
	-- Storyline Act VII. The Astronomer gathers for two turns.
	warden_huo_tieshan = boss("封關槍", "Pass-Sealing Spear", "strike", 2.4, 1),
	collector_wu_shuang = boss("千里雪債", "Debt Across the Snow", "sweep", 0.95, 1),
	first_sword_leng_qiushuang = boss("鶴唳九霄", "Crane Cries to Heaven", "rage", 1.7, 1),
	abbot_xuanji = boss("寒潭凝雪", "Still Pool Freezes", "stun", 1.6, 1),
	astronomer_ximen_guhe = boss("星墜鶴起", "Stars Fall, Crane Rises", "sweep", 1.3, 2),
	-- Storyline Act VIII. The Steward gathers for two turns.
	reeve_ge_laosan = boss("滅燈棍", "Lamps Out", "strike", 2.4, 1),
	registrar_mu_shouzhuo = boss("一筆勾銷", "Struck From the Ledger", "sweep", 0.95, 1),
	bailiff_hei_sang = boss("追債鎖魂", "Chains for the Debtor", "rage", 1.7, 1),
	notary_kuang_wen = boss("畫押為憑", "Signed and Witnessed", "stun", 1.6, 1),
	steward_gui_yuan = boss("萬根歸墟", "Ten Thousand Roots Return", "sweep", 1.3, 2),
	-- Storyline Act IX. The First Emperor gathers for two turns.
	granny_meng = boss("退盞", "The Cup You Sent Back", "stun", 1.6, 1),
	magistrate_cui_heng = boss("陰司勾簿", "Audit of the Dead", "sweep", 0.95, 1),
	sixth_blade_qiu = boss("屏後六刃", "Six Were Counted", "strike", 2.4, 1),
	the_entered_prince = boss("未盡之杯", "The Toast Unfinished", "rage", 1.7, 1),
	first_emperor_long_taizu = boss("開國之債", "The Founding Debt", "sweep", 1.3, 2),
	-- Storyline Act X. The Azure Dragon gathers for two turns.
	marshal_of_arrears_tu = boss("傾家追欠", "Everything Is the New Rate", "strike", 2.4, 1),
	abbess_chi_lian = boss("紅蓮足數", "Never Once Sent Light", "sweep", 0.95, 1),
	sealkeeper_du_heng = boss("龍印副署", "Countersigned", "stun", 1.6, 1),
	guard_at_the_last_post = boss("此崗有人", "The Post Is Covered", "rage", 1.7, 1),
	azure_dragon_landlord = boss("收名歸天", "The Name Recalled", "sweep", 1.3, 2),
	-- Storyline Act XI. The Vermilion envoy gathers for two turns.
	assessor_chi_sui = boss("照現估價", "Valued As It Stands", "strike", 2.4, 1),
	bursar_huo_lian = boss("預支成灰", "Paid in Advance", "rage", 1.7, 1),
	counsel_yan_zhuo = boss("誘供", "Leading the Witness", "stun", 1.6, 1),
	scribe_zhu_bi = boss("朱筆入冊", "Entered in Red", "strike", 2.4, 1),
	vermilion_envoy_dan_zhu = boss("九百長夏", "Nine Hundred Summers", "sweep", 1.3, 2),
	-- Storyline Act XII. The White Tiger's marshal gathers for two turns.
	usher_han_lu = boss("告示已達", "Notice Is Served", "strike", 2.4, 1),
	armourer_tie_ren = boss("萬刃歸籍", "Every Edge Returns", "sweep", 0.95, 1),
	provost_qiu_sha = boss("見證成權", "Witnessed, Therefore Lawful", "stun", 1.6, 1),
	bailiff_ding_the_nailer = boss("釘影留人", "Pinned Where It Falls", "rage", 1.7, 1),
	white_tiger_marshal_geng = boss("西方據有", "The West Takes Possession", "sweep", 1.3, 2),
	-- Storyline Act XIII. The Black Tortoise's pillar gathers for two turns.
	wellwarden_he_gan = boss("水先去", "The Water Goes First", "strike", 2.4, 1),
	hauler_tuo_shan = boss("負來負去", "What It Carried In", "rage", 1.7, 1),
	recorder_ming_shui = boss("錄靜如水", "Let the Record Hold Still", "stun", 1.6, 1),
	lady_teng_the_coil = boss("萬物不動", "Nothing Moves Again", "strike", 2.4, 1),
	black_tortoise_pillar_xuan_ming = boss("卸城", "The City Is Set Down", "sweep", 1.3, 2),
	-- Storyline Act XIV. The Blood Lotus's auctioneer calls twice before the hammer falls.
	crier_hong_luo = boss("初喚", "First Call", "strike", 2.4, 1),
	bondsman_jin_ya = boss("沒收押金", "Forfeit", "rage", 1.7, 1),
	executor_gu_ming = boss("遺筆猶縛", "The Hand Still Binds", "stun", 1.6, 1),
	reader_zhao_ye = boss("錄入夜簿", "Read Into the Record", "strike", 2.4, 1),
	lotus_auctioneer_hong_lian = boss("一槌再槌", "Going Once, Going Twice", "sweep", 1.3, 2),
	-- Storyline Act XV. The judge of the lower bench loads his brush for two turns.
	constable_niu_tou = boss("押解歸案", "Return of Service", "strike", 2.4, 1),
	usher_ma_mian = boss("一人一影", "One Shadow Each", "rage", 1.7, 1),
	proctor_xun_zheng = boss("三問", "Three Questions", "stun", 1.6, 1),
	advocate_hong_ou = boss("好意相勸", "Kindly Meant", "strike", 2.4, 1),
	judge_lu_of_the_lower_bench = boss("一筆勾銷", "Struck at One Stroke", "sweep", 1.3, 2),
	-- Storyline Act XVI. The Mother of the Rooms tips the bowl for two turns.
	cupbearer_qing_he = boss("一口", "One Swallow", "strike", 2.4, 1),
	well_sister_jing_lian = boss("三十九口", "Thirty-Nine Swallows", "rage", 1.7, 1),
	registrar_ku_fang = boss("隊不動", "The Queue Does Not Move", "stun", 1.6, 1),
	prior_wang_chuan = boss("無案可審", "No Case to Answer", "strike", 2.4, 1),
	mother_wu_you = boss("無可問", "Nothing to Ask About", "sweep", 1.3, 2),
	-- Storyline Act XVII. The Keeper of the Mirror turns it on the whole squad over two turns.
	polisher_mo_jing = boss("定睛", "Hold Still and Look", "strike", 2.4, 1),
	ice_sister_po_bing = boss("破冰", "Break the Surface", "rage", 1.7, 1),
	defender_qi_hei = boss("筆在童手", "The Hand Was the Boy's", "stun", 1.6, 1),
	the_reflected_matriarch = boss("尚可而已", "Adequate, Never More", "strike", 2.4, 1),
	lord_qin_guang = boss("鏡不容辯", "The Mirror Needs No Counsel", "sweep", 1.3, 2),
	-- Storyline Act XVIII. The judge of the bench above rules her three columns for two turns.
	caller_dian_ming = boss("應名", "Answer to Your Name", "strike", 2.4, 1),
	paymaster_chou_jin = boss("按頭計酬", "Paid by the Head", "rage", 1.7, 1),
	engrosser_mo_hao = boss("好墨入冊", "Entered in Good Ink", "stun", 1.6, 1),
	marshal_gui_ju = boss("不入紀錄", "Off the Record", "strike", 2.4, 1),
	judge_yin_furong = boss("名用價", "Name, Use, Price", "sweep", 1.3, 2),
	-- Storyline Act XIX. The Keeper of the Wheel brings it round for two turns.
	registrar_sheng_ji = boss("奉時而生", "Born When Told", "strike", 2.4, 1),
	nurse_ru_niang = boss("死則續訂", "Renew on Death", "rage", 1.7, 1),
	modeller_ni_ren = boss("形似即欠", "Near Enough to Owe", "stun", 1.6, 1),
	hour_keeper_shi_chen = boss("時辰已書", "The Hour Is Written", "strike", 2.4, 1),
	keeper_zhuan_lun = boss("落處由我", "Where the Next One Lands", "sweep", 1.3, 2),
	-- Storyline Act XX. The Grand Secretary inks the heir's seal for two turns.
	factor_shou_ju = boss("預付", "Paid in Advance", "strike", 2.4, 1),
	seizer_bo_duo = boss("一夜據有", "Possession by Morning", "rage", 1.7, 1),
	assignee_zhai_zhu = boss("交貨或退款", "Deliver or Refund", "stun", 1.6, 1),
	herald_xuan_gao = boss("午時宣告", "Proclaimed at Noon", "strike", 2.4, 1),
	grand_secretary_cheng_gui = boss("儲君之印", "By the Heir's Own Seal", "sweep", 1.3, 2),
	-- Storyline Act XXI. The Azure Dragon draws the water back for two turns.
	tide_herald_chao_xin = boss("潮至如期", "High Water as Posted", "strike", 2.4, 1),
	receiver_feng_tiao = boss("查封", "Taken in Hand", "rage", 1.7, 1),
	clerk_lu_shi = boss("據實入冊", "Entered Where It Lies", "stun", 1.6, 1),
	harbourmaster_gui_xu = boss("測深入冊", "Sounded and Entered", "strike", 2.4, 1),
	azure_dragon_at_high_water = boss("萬川歸海", "All Rivers Return", "sweep", 1.3, 2),
	-- Storyline Act XXII. The White Tiger closes its hand over two turns.
	pacer_xun_jie = boss("立足為據", "Stood On, Therefore Held", "strike", 2.4, 1),
	chamberlain_qi_zi = boss("棄子", "The Piece Given Up", "rage", 1.7, 1),
	sleepless_wu_mian = boss("一瞬", "One Blink", "stun", 1.6, 1),
	roadclearer_qing_dao = boss("清道", "Make Way", "strike", 2.4, 1),
	white_tiger_in_possession = boss("握者有之", "What Is Held Is Owned", "sweep", 1.3, 2),
	-- Storyline Act XXIII. The south's purse closes over two turns.
	bailiff_na_ren = boss("拿人", "Taken in Execution", "strike", 2.4, 1),
	keeper_shou_cang = boss("守藏", "Under Lock", "rage", 1.7, 1),
	broker_zhe_jia = boss("三折", "Three in Ten", "stun", 1.6, 1),
	admiral_lian_huan = boss("連環", "Ship to Ship", "strike", 2.4, 1),
	dan_zhu_holder_of_the_debt = boss("朱契", "Bought and Held", "sweep", 1.3, 2),
	-- Storyline Act XXIV. The Vermilion Bird spends all her summers over two turns.
	toll_keeper_shu_qi = boss("收費", "Summer's Toll", "strike", 2.4, 1),
	orchardist_guo_shu = boss("催果", "Forced Harvest", "rage", 1.7, 1),
	bursar_chou_nian = boss("抽年", "One Slip in Ten", "stun", 1.6, 1),
	ash_warden_yu_hui = boss("餘灰", "Nine Hundred Years of Ash", "strike", 2.4, 1),
	vermilion_bird_last_summer = boss("朱夏", "All My Summers at Once", "sweep", 1.3, 2),
	-- Manhwa Worlds Campaign: World 1 — The Boxer
	boxer_rookie = boss("", "Body Hook", "strike", 2.0, 1),
	boxer_ryu = boss("", "Wild Counter", "rage", 1.4, 1),
	boxer_jean = boss("", "Precision Flurry", "sweep", 0.9, 1),
	boxer_yuto = boss("", "Relentless Rush", "rage", 1.55, 1),
	boxer_aaron = boss("", "Shockwave Cross", "stun", 1.55, 1),
	boxer_yu = boss("", "Zero-Frame Counter", "strike", 2.6, 2),
	-- Manhwa Worlds Campaign: World 2 — Lookism
	lookism_logan = boss("", "Bear Slam", "stun", 1.45, 1),
	lookism_vasco = boss("", "Forbidden Muay Thai", "strike", 2.2, 1),
	lookism_johan = boss("", "Mirrored Combo", "sweep", 1.0, 1),
	lookism_eli = boss("", "Animal Instinct", "rage", 1.6, 1),
	lookism_goo = boss("", "Moonlight Slash", "strike", 2.4, 1),
	lookism_gun = boss("", "Ultra Instinct Barrage", "sweep", 1.25, 2),
	-- Manhwa Worlds Campaign: World 3 — unOrdinary
	unord_zeke = boss("", "Defense-Offense Shift", "rage", 1.5, 1),
	unord_isen = boss("", "Target Lock", "strike", 2.1, 1),
	unord_blyke = boss("", "Pulse Beam", "sweep", 1.05, 1),
	unord_remi = boss("", "Chain Voltage", "stun", 1.55, 1),
	unord_arlo = boss("", "Reflective Dome", "rage", 1.65, 1),
	unord_john = boss("", "Amped Quartet", "sweep", 1.3, 2),
	-- Manhwa Worlds Campaign: World 4 — Eleceed
	eleceed_wooin = boss("", "Gravity Crush", "stun", 1.5, 1),
	eleceed_subin = boss("", "Glacier Lance", "strike", 2.25, 1),
	eleceed_jisuk = boss("", "Gale Cutter", "sweep", 1.05, 1),
	eleceed_sucheon = boss("", "Gravity Domain", "stun", 1.65, 1),
	eleceed_jiwoo = boss("", "Max Speed Punch", "strike", 2.45, 1),
	eleceed_kayden = boss("", "Divine Judgement", "sweep", 1.35, 2),
	-- Manhwa Worlds Campaign: World 5 — The Beginning After the End
	tbate_jasmine = boss("", "Windstep Twin-Cut", "strike", 2.2, 1),
	tbate_tessia = boss("", "Elderwood Vine", "stun", 1.55, 1),
	tbate_uto = boss("", "Iron Shadow Impale", "strike", 2.35, 1),
	tbate_nico = boss("", "Black Flame Barrage", "sweep", 1.15, 1),
	tbate_cadell = boss("", "Soulfire Cleave", "rage", 1.75, 1),
	tbate_arthur = boss("", "Destruction Blade", "strike", 2.75, 2),
	-- Manhwa Worlds Campaign: World 6 — Omniscient Reader's Viewpoint
	orv_hyunsung = boss("", "Great Mountain Smash", "stun", 1.6, 1),
	orv_heewon = boss("", "Hell Flames Ignition", "rage", 1.7, 1),
	orv_sooyoung = boss("", "Avatar Ambush", "sweep", 1.15, 1),
	orv_yoosung = boss("", "Chimera Swarm", "sweep", 1.2, 1),
	orv_joonghyuk = boss("", "Breaking the Sky", "strike", 2.55, 1),
	orv_dokja = boss("", "Bookmark: Omniscient", "sweep", 1.35, 2),
	-- Manhwa Worlds Campaign: World 7 — Solo Leveling
	sl_statue = boss("", "Temple Judgment", "sweep", 1.2, 1),
	sl_baruka = boss("", "Glacial Blink", "stun", 1.65, 1),
	sl_igris = boss("", "Crimson Slash", "strike", 2.5, 1),
	sl_cha = boss("", "Sword of Light", "strike", 2.45, 1),
	sl_beru = boss("", "Venomous Blitz", "rage", 1.8, 1),
	sl_jinwoo = boss("", "Ruler's Authority", "sweep", 1.4, 2),
} :: { [string]: Technique }

-- A unit's technique: bosses read `ByBoss`, everyone else `ByHero`.
function Techniques.get(id: string?, isBoss: boolean?): Technique?
	if not id then
		return nil
	end
	return if isBoss then Techniques.ByBoss[id] else Techniques.ByHero[id]
end

local function finite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 參悟 Mastery: a hero studies their own technique, rank by rank, for Coins. Each rank adds MASTERY_POWER
-- to the technique's damage, healing and shield. The rank is saved per hero (`heroes.heroes[id].mastery`),
-- travels with the battle lineup and is applied by BattleConfig when the technique is cast. Bosses and
-- foes have none.
Techniques.MAX_MASTERY = 5
Techniques.MASTERY_POWER = 0.1
-- Index = the rank being studied: its Coin cost, and the hero's own trained level it needs.
Techniques.MASTERY_COSTS = { 3000, 9000, 25000, 60000, 150000 }
Techniques.MASTERY_LEVELS = { 20, 50, 90, 140, 200 }

-- A rank inside 0..MAX_MASTERY, whatever is passed in.
function Techniques.sanitizeMastery(value: unknown): number
	if type(value) ~= "number" or value ~= value or value < 1 then
		return 0
	end
	return math.min(math.floor(value), Techniques.MAX_MASTERY)
end

-- Multiplier on what a technique deals, heals and shields at `rank`.
function Techniques.masteryMultiplier(rank: unknown): number
	return 1 + Techniques.sanitizeMastery(rank) * Techniques.MASTERY_POWER
end

-- Coins to study the rank after `rank`; nil at the last rank.
function Techniques.masteryCost(rank: unknown): number?
	return Techniques.MASTERY_COSTS[Techniques.sanitizeMastery(rank) + 1]
end

-- Trained level the hero needs to study the rank after `rank`; nil at the last rank.
function Techniques.masteryLevel(rank: unknown): number?
	return Techniques.MASTERY_LEVELS[Techniques.sanitizeMastery(rank) + 1]
end

local KIND_TEXT: { [string]: string } = {
	strike = "Strikes one foe",
	sweep = "Strikes every foe",
	heal = "Heals the team",
	shield = "Shields the team",
	stun = "Strikes and stuns one foe",
	rage = "Strikes and enrages",
}

-- "Strikes every foe" for the hero detail card.
function Techniques.describeKind(technique: Technique): string
	return KIND_TEXT[technique.kind] or "Technique"
end

-- Meter after gaining `amount`, held inside 0..ENERGY_CAP.
function Techniques.gain(energy: number, amount: number): number
	local now = if finite(energy) then energy else 0
	local add = if finite(amount) then amount else 0
	return math.clamp(now + add, 0, Techniques.ENERGY_CAP)
end

-- Share of the meter filled, 0..1, for the client bar.
function Techniques.ratio(energy: number, energyCost: number): number
	if not finite(energy) or not finite(energyCost) or energyCost <= 0 then
		return 0
	end
	return math.clamp(energy / energyCost, 0, 1)
end

local function damage(caster: Fighter, target: Fighter, power: number, roll: number): number
	local atk = math.max(0, caster.atk)
	local def = math.max(0, target.def)
	if atk <= 0 then
		return 1
	end
	local amount = atk * atk / (atk + def) * Techniques.DAMAGE_SCALE * (0.92 + roll * 0.16) * power
	return math.clamp(math.floor(amount), 1, Techniques.MAX_AMOUNT)
end

local function lowestHp(units: { Fighter }): Fighter?
	local pick: Fighter? = nil
	for _, unit in units do
		if unit.hp > 0 and (pick == nil or unit.hp < pick.hp) then
			pick = unit
		end
	end
	return pick
end

-- What a cast does, in target order. Pure: reads its arguments, mutates nothing, and with the same `rng`
-- sequence returns the same results. `allies` includes the caster; `rng` returns a float in [0, 1).
function Techniques.resolve(
	technique: Technique,
	caster: Fighter,
	allies: { Fighter },
	enemies: { Fighter },
	rng: () -> number
): { Result }
	local results: { Result } = {}
	local kind = technique.kind
	if kind == "sweep" then
		for _, enemy in enemies do
			if enemy.hp > 0 then
				table.insert(results, { targetId = enemy.uid, damage = damage(caster, enemy, technique.power, rng()) })
			end
		end
	elseif kind == "heal" or kind == "shield" then
		local atk = math.max(0, caster.atk)
		local amount = math.clamp(math.floor(atk * technique.power), 1, Techniques.MAX_AMOUNT)
		local ward = technique.shield
		for _, ally in allies do
			if ally.hp > 0 then
				table.insert(
					results,
					if kind == "heal"
						then {
							targetId = ally.uid,
							heal = amount,
							shield = if ward and ward > 0
								then math.clamp(math.floor(atk * ward), 1, Techniques.MAX_AMOUNT)
								else nil,
						}
						else { targetId = ally.uid, shield = amount }
				)
			end
		end
	elseif kind == "strike" or kind == "rage" then
		local target = lowestHp(enemies)
		if target then
			table.insert(results, { targetId = target.uid, damage = damage(caster, target, technique.power, rng()) })
			if kind == "rage" and not caster.raged then
				table.insert(results, { targetId = caster.uid, rage = Techniques.RAGE_MULTIPLIER })
			end
		end
	else
		-- Stun: an enemy that can still be stunned, one gathering force first (the stun staggers it), then
		-- the most dangerous; with nobody open, the most dangerous one takes the damage and resists the stun.
		local target: Fighter? = nil
		local best = -1
		for _, enemy in enemies do
			if enemy.hp > 0 then
				local free = (enemy.stun or 0) <= 0 and (enemy.stunGuard or 0) <= 0
				local rank = if not free then 0 elseif (enemy.charging or 0) > 0 then 2 else 1
				if target == nil or rank > best or (rank == best and enemy.atk > target.atk) then
					target = enemy
					best = rank
				end
			end
		end
		local open = best > 0
		if target then
			table.insert(results, {
				targetId = target.uid,
				damage = damage(caster, target, technique.power, rng()),
				stunTurns = if open then Techniques.STUN_TURNS else nil,
				resisted = if not open then true else nil,
			})
		end
	end
	return results
end

local function amountOf(value: any): number?
	if not finite(value) or value <= 0 then
		return nil
	end
	return math.min(math.floor(value), Techniques.MAX_AMOUNT)
end

-- Client side: a technique event's `results` as they arrived over the remote, reduced to well-formed
-- entries with clamped numbers. Anything malformed is dropped.
function Techniques.sanitizeResults(raw: any): { Result }
	local clean: { Result } = {}
	if type(raw) ~= "table" then
		return clean
	end
	for index = 1, Techniques.MAX_RESULTS do
		local entry = raw[index]
		if type(entry) ~= "table" then
			break
		end
		if type(entry.targetId) == "string" then
			local stun = amountOf(entry.stunTurns)
			table.insert(clean, {
				targetId = entry.targetId,
				damage = amountOf(entry.damage),
				heal = amountOf(entry.heal),
				shield = amountOf(entry.shield),
				stunTurns = if stun then math.min(stun, Techniques.STUN_TURNS) else nil,
				rage = if finite(entry.rage) and entry.rage > 1 then Techniques.RAGE_MULTIPLIER else nil,
				interrupt = if entry.interrupt == true then true else nil,
				resisted = if entry.resisted == true then true else nil,
				hp = if finite(entry.hp) then math.clamp(entry.hp, 0, Techniques.MAX_AMOUNT) else nil,
			})
		end
	end
	return clean
end

return Techniques
