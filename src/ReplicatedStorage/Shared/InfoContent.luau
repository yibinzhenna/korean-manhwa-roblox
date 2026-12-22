--!strict
--[[
	InfoContent: the words behind every info seal (see Shared/InfoTip). There is one entry per panel, keyed by
	the panel's PanelRouter name, and one seal in that panel's header.

	Each entry is one line of "what it is", two to four short "how it works" bullets and one tip, written for
	a twelve-year-old. Every number is read from the system's own config module when this module loads, so the
	copy can never drift from the tuning. An entry whose config changed shape is skipped with a warning
	instead of breaking the panels that show its seal; tools/verify/infotip.luau fails CI when that happens.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ArchiveConfig = require(script.Parent.ArchiveConfig)
local BossRushConfig = require(script.Parent.BossRushConfig)
local RealmConfig = require(script.Parent.RealmConfig)
local SectTrialConfig = require(script.Parent.SectTrialConfig)
local AllianceConfig = require(script.Parent.AllianceConfig)
local RaidConfig = require(script.Parent.RaidConfig)
local DuelConfig = require(script.Parent.DuelConfig)
local FeatConfig = require(script.Parent.FeatConfig)
local BattleConfig = require(ReplicatedStorage.BattleConfig)
local BondConfig = require(ReplicatedStorage.BondConfig)
local BountyConfig = require(ReplicatedStorage.BountyConfig)
local Economy = require(script.Parent.Economy)
local Gear = require(script.Parent.Gear)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local HeroUpgradeConfig = require(ReplicatedStorage.HeroUpgradeConfig)
local PlaytimeConfig = require(script.Parent.PlaytimeConfig)
local SignInConfig = require(script.Parent.SignInConfig)
local ExpeditionConfig = require(script.Parent.ExpeditionConfig)
local LeaderboardConfig = require(script.Parent.LeaderboardConfig)
local DaoTreeConfig = require(ReplicatedStorage.DaoTreeConfig)
local RebirthConfig = require(ReplicatedStorage.RebirthConfig)
local RebirthPreview = require(ReplicatedStorage.RebirthPreview)
local StorylineConfig = require(script.Parent.StorylineConfig)
local StageConfig = require(ReplicatedStorage.StageConfig)
local StarterDraftConfig = require(script.Parent.StarterDraftConfig)
local SummoningConfig = require(script.Parent.SummoningConfig)
local TowerConfig = require(script.Parent.TowerConfig)
local Techniques = require(script.Parent.Techniques)

export type Entry = {
	title: string,
	what: string,
	how: { string },
	tip: string,
}

local InfoContent = {}

InfoContent.MIN_BULLETS = 2
InfoContent.MAX_BULLETS = 4

InfoContent.Entries = {} :: { [string]: Entry }

-- Formatting --------------------------------------------------------------------------------------------

-- 0.25 -> "0.25", 2 -> "2", 2200 -> "2,200".
local function num(value: number): string
	if value % 1 ~= 0 then
		return (string.gsub(string.format("%.2f", value), "%.?0+$", ""))
	end
	return ArchiveConfig.formatNumber(value)
end

-- 0.12 -> "12%".
local function percent(share: number): string
	return num(math.floor(share * 1000 + 0.5) / 10) .. "%"
end

local function minutes(seconds: number): string
	return num(math.floor(seconds / 60 + 0.5)) .. " minutes"
end

local function hours(seconds: number): string
	return num(math.floor(seconds / 360 + 0.5) / 10) .. " hours"
end

-- "a, b and c".
local function listing(parts: { string }): string
	if #parts <= 1 then
		return parts[1] or ""
	end
	return table.concat(parts, ", ", 1, #parts - 1) .. " and " .. parts[#parts]
end

-- "+12% ATK, +8% SPD" in the game's stat order.
local function bonusText(bonus: { [string]: number }): string
	local parts = {}
	for _, stat in HeroRoster.STAT_ORDER do
		local share = bonus[stat]
		if share then
			table.insert(parts, `+{percent(share)} {stat}`)
		end
	end
	return table.concat(parts, ", ")
end

local function define(id: string, build: () -> Entry)
	local ok, result = pcall(build)
	if ok then
		InfoContent.Entries[id] = result
	else
		warn(`[InfoContent] {id} could not be written: {result}`)
	end
end

define("ManhwaIndex", function(): Entry
	return {
		title = "Manhwa Index",
		what = "Browse the fighters from all seven Manhwa Worlds.",
		how = {
			"Choose a series to see its fighters and their rarities.",
			"Your roster shows which fighters you own and the shards you have collected.",
		},
		tip = "Open Heroines to manage your lineup.",
	}
end)

define("Gear", function(): Entry
	local names = {}
	for _, slotId in Gear.SlotOrder do
		table.insert(names, Gear.Slots[slotId].name)
	end
	return {
		title = "Gear",
		what = "The sect armory, where Coins temper your fighters' equipment.",
		how = {
			`{num(#Gear.Characters)} fighters each carry {num(#names)} pieces: {listing(names)}.`,
			`Every upgrade adds Power, and a piece can reach level {num(Gear.MAX_LEVEL)}.`,
			`Every {num(Gear.MILESTONE_INTERVAL)} levels a piece gives {num(Gear.MILESTONE_POWER)} bonus Power.`,
			`A Refinement Scroll cuts the Coin price of one upgrade by {percent(1 - Gear.SCROLL_COST_MULTIPLIER)}.`,
		},
		tip = "Each level costs more than the last, so spread your Coins across pieces.",
	}
end)

define("Shop", function(): Entry
	local how = {}
	for _, category in Economy.CategoryOrder do
		for _, item in Economy.ShopItems do
			if item.category == category then
				table.insert(how, `{item.name}: {Economy.describeGrant(item.grant)} for {num(item.gemCost)} Gems.`)
				break
			end
		end
	end
	return {
		title = "Shop",
		what = "The Pavilion of Treasures, where Gems buy Coins, Recruitment Edicts and Refinement Scrolls.",
		how = how,
		tip = `Each day (UTC) one item is {num(Economy.DEAL_DISCOUNT * 100)}% off, once. Its card has a gold border.`,
	}
end)

define("Storyline", function(): Entry
	local acts = {}
	for _, act in StorylineConfig.Acts do
		table.insert(acts, act.title)
	end
	local function pay(stage: StorylineConfig.Stage): string
		local rewards = stage.rewards
		local parts = {}
		if rewards.edicts > 0 then
			table.insert(parts, `{num(rewards.edicts)} Edicts`)
		end
		if rewards.coins then
			table.insert(parts, `{num(rewards.coins)} Coins`)
		end
		if rewards.gems then
			table.insert(parts, `{num(rewards.gems)} Gems`)
		end
		if rewards.spiritIron then
			table.insert(parts, `{num(rewards.spiritIron)} Spirit Iron`)
		end
		if rewards.shards then
			table.insert(parts, `{num(rewards.shards.amount)} hero shards`)
		end
		return listing(parts)
	end
	local count = StorylineConfig.STAGE_COUNT
	return {
		title = "Storyline",
		what = "The tale of your sect, told one battle at a time.",
		how = {
			`{num(count)} stages in {num(#acts)} acts, from {acts[1]} to {acts[#acts]}.`,
			"Stages are fought in order by your Heroes team. Clear a whole act to open the next.",
			`The first win on a stage pays a reward, once. Stage 1 pays {pay(StorylineConfig.Stages[1])}; Stage {num(
				count
			)} pays {pay(StorylineConfig.Stages[count])}.`,
			`After stage {num(StorylineConfig.HARD_UNLOCK_STAGE)}, the Normal button switches to Hard: cleared stages return in order with stronger foes and pay a second, smaller reward, once.`,
		},
		tip = "Stuck on a boss? Field heroes of the sect its row names as its weakness, or level up your team.",
	}
end)

define("Bounties", function(): Entry
	local first = BountyConfig.Bounties[1]
	local chests = {}
	for _, chest in BountyConfig.Chests do
		table.insert(
			chests,
			`{chest.title} ({BountyConfig.formatReward(chest.reward)}) after {num(chest.required)} claims`
		)
	end
	return {
		title = "Daily Bounties",
		what = "A notice board of small daily jobs that pay Coins, Gems and Spirit Iron.",
		how = {
			`{num(#BountyConfig.Bounties)} bounties are posted each day, such as "{first.title}" for {BountyConfig.formatReward(
				first.reward
			)}.`,
			"Finish a bounty, then press Claim to take its reward. Claim all takes every reward that is ready.",
			`Claiming bounties opens bonus chests: {listing(chests)}.`,
			"The board and the chests are wiped clean at midnight UTC.",
		},
		tip = "Claim before the reset. Unclaimed rewards do not carry over.",
	}
end)

define("DaoTree", function(): Entry
	local headStart = DaoTreeConfig.get("past_life") :: DaoTreeConfig.Node
	return {
		title = "Prestige Tree",
		what = "Spend Insight on permanent upgrades. Spending keeps the bonus from your earned seals.",
		how = {
			"Every Prestige Seal you earn is also 1 Insight. Select a node, then press Upgrade to buy its next rank.",
			"A node opens once the node above it has a rank.",
			`{headStart.name} restarts each run at up to {percent(headStart.perRank * DaoTreeConfig.maxRank(headStart))} of your best stage. Stages you skip give no seals.`,
			"Refund ranks to get all Insight back, once per Prestige.",
		},
		tip = "Upgrade Quick Charge first. Every other path starts there.",
	}
end)

define("Rebirth", function(): Entry
	return {
		title = "Prestige",
		what = "Reset your Arena run to earn permanent Prestige Seals.",
		how = {
			`Unlock Prestige by clearing Arena Stage {num(RebirthConfig.REQUIRED_STAGE)}.`,
			`Prestige resets stage progress, squad level and XP, uncollected idle spoils, and any Coins above {num(
				Economy.STARTING_COINS
			)}. You keep your heroes, gear and Gems.`,
			`Each Prestige Seal multiplies your heroes' {listing(RebirthConfig.SCALED_STATS)}, and idle spoils, by +{percent(
				RebirthConfig.BONUS_PER_SEAL
			)}, for good. Seals stack on each other, so they keep growing.`,
			`Clear more stages to earn more Prestige Seals: {num(RebirthConfig.stageSeals(30))} at Stage 30, {num(
				RebirthConfig.stageSeals(60)
			)} at Stage 60, {num(RebirthConfig.stageSeals(90))} at Stage 90. Record bonus: each stage past your best ever adds {num(
				RebirthConfig.RECORD_SEALS_PER_STAGE
			)} more, once.`,
		},
		tip = `The preview flags a bonus increase of x{RebirthPreview.GOOD_BONUS_FACTOR} or more. Claim your idle spoils before you reset.`,
	}
end)

define("Heroes", function(): Entry
	local steps: { string } = {}
	for _, bond in BondConfig.Bonds do
		if bond.kind == "Trait" then
			for _, tier in bond.tiers do
				local count = num(tier.count)
				if not table.find(steps, count) then
					table.insert(steps, count)
				end
			end
		end
	end
	local alliance = BondConfig.RiftAlliance
	local low, high = alliance.tiers[1], alliance.tiers[#alliance.tiers]
	local how = {
		`Your team holds {num(HeroRoster.TEAM_SIZE)} heroes. Train spends Coins on their levels, lowest hero first. Your {num(
			HeroRoster.PASSING_MASTERS
		)} highest heroes pass on power: every other hero fights at the level of the lowest of them.`,
		`Deploy heroes from the same manhwa to activate their series bond. {alliance.name} gives {bonusText(low.bonus)} at {num(
			low.count
		)} different series, and {bonusText(high.bonus)} at {num(high.count)}.`,
		`"!" marks a +{num(BattleConfig.COUNTER_BONUS * 100)}% faction counter: Mount Hua beats Blood, Blood beats Wudang, Wudang beats Tang, Tang beats Mount Hua.`,
		`A hero at their level cap can Ascend for Coins, up to {num(HeroUpgradeConfig.MAX_ASCENSION)} times. Each time lifts the cap by {num(
			HeroUpgradeConfig.ASCEND_LEVEL_BONUS
		)} levels and ATK, HP and DEF by {percent(HeroUpgradeConfig.ASCEND_STAT_BONUS)}. Reset returns a hero to Lv 1 and refunds its levels.`,
	}
	return {
		title = "Heroes",
		what = `Choose your team. Styles bond at {listing(steps)} heroes. Legacy heroes keep their faction and sworn bonds.`,
		how = how,
		tip = `Press Bonds for formations and bonds. A hero's Arts tab studies their technique: +{num(
			Techniques.MASTERY_POWER * 100
		)}% power a rank, up to {num(Techniques.MAX_MASTERY)} ranks.`,
	}
end)

define("StarterDraft", function(): Entry
	local maxRerolls = StarterDraftConfig.MAX_REROLLS
	local epicRate = num(StarterDraftConfig.Rates.Epic or 0)
	local legendaryRate = num(StarterDraftConfig.Rates.Legendary or 0)
	return {
		title = "Starter Recruit Draft",
		what = "A one-time free recruit draft to add one standard hero to your squad.",
		how = {
			`Roll up to {num(maxRerolls)} free rerolls ({epicRate}% Epic, {legendaryRate}% Legendary) and claim one hero.`,
			"Tap Bank Alternate to save your current roll as a backup while you keep rerolling.",
			"Free rerolls cost 0 Edicts, use no paid currency, and never change Recruitment Hall pity.",
			"Claim either your current roll or banked alternate whenever you are ready.",
		},
		tip = "Bank a strong roll before rerolling so you never lose a hero you want to claim.",
	}
end)

define("SummoningHall", function(): Entry
	local rates = {}
	for index = #HeroRoster.RarityOrder, 1, -1 do
		local rarityId = HeroRoster.RarityOrder[index]
		table.insert(rates, `{HeroRoster.Rarities[rarityId].label} {num(SummoningConfig.Rates[rarityId] or 0)}%`)
	end
	local lowest = HeroRoster.RarityOrder[1]
	local highest = HeroRoster.RarityOrder[#HeroRoster.RarityOrder]
	local pity = SummoningConfig.PITY_THRESHOLD
	return {
		title = "Recruitment Hall",
		what = "Spend earned Recruitment Edicts to recruit heroes on Standard or Limited banners.",
		how = {
			`Base rates: {table.concat(rates, ", ")}. Featured hero takes {percent(SummoningConfig.FEATURED_SHARE)} on Standard or {percent(
				SummoningConfig.LIMITED_FEATURED_SHARE
			)} on Limited.`,
			`Every {num(SummoningConfig.MULTI_COUNT)}x pull guarantees {SummoningConfig.MULTI_FLOOR_RARITY}+. Your first Standard 10x gives 10 distinct heroes with {SummoningConfig.PITY_MIN_RARITY}+.`,
			`Pity guarantees {SummoningConfig.PITY_MIN_RARITY}+ by pull {num(pity)}. Limited pity is separate, carries across rotations, and locks when a rotation ends.`,
			`Duplicates grant {num(SummoningConfig.getDuplicateShards(lowest))}-{num(
				SummoningConfig.getDuplicateShards(highest)
			)} shards for Star Up. Tap Wish Target on Standard to pick your pity {SummoningConfig.PITY_MIN_RARITY}.`,
		},
		tip = `Earn 1 free Edict every {minutes(SummoningConfig.EDICT_INTERVAL)} up to {num(
			SummoningConfig.ACCRUAL_CAP
		)}, plus more from play.`,
	}
end)

define("IdleSpoils", function(): Entry
	return {
		title = "Idle Spoils",
		what = "A chest that fills while your squad farms its current stage, even when you are away.",
		how = {
			`Every {num(StageConfig.CYCLE_SECONDS)} seconds adds Coins and Hero XP. Higher stages pay more: Stage 1 gives {num(
				StageConfig.coinsPerCycle(1)
			)} Coins each time, Stage 20 gives {num(StageConfig.coinsPerCycle(20))}.`,
			`Every {num(StageConfig.IRON_CYCLES_PER_CACHE)}th time also adds a cache of Spirit Iron.`,
			`The chest stops filling after {hours(StageConfig.IDLE_CAP_SECONDS)}.`,
			`Prestige Seals make it fill faster. Swift Hunt adds {hours(StageConfig.SWIFT_SECONDS)} of spoils at once, over the limit, once a day (midnight UTC).`,
		},
		tip = `Claim the chest before it fills or you reset. A day's first chest of {num(
			StageConfig.ENCOUNTER_MIN_SECONDS / 60
		)}+ minutes brings a chance encounter.`,
	}
end)

define("Tower", function(): Entry
	return {
		title = "Weekly Climb",
		what = "See how high your squad can climb before the weekly reset.",
		how = {
			`There are {num(TowerConfig.FLOOR_COUNT)} floors. You always fight the floor above your highest one.`,
			`A win pays that floor once, such as {TowerConfig.formatReward(TowerConfig.floorReward(1))} for Floor 1.`,
			"Each week has one trial that changes every enemy. Every Monday at midnight UTC the climb starts again from Floor 1.",
			`Swift Ascent then skips to {num(TowerConfig.SWEEP_MARGIN)} floors below last week's highest and pays every floor it passes.`,
		},
		tip = "On weekends (UTC) and some special days, a festival doubles some rewards of the Tower, Duels or Boss Rush.",
	}
end)

define("Redeem", function(): Entry
	return {
		title = "Gift Code",
		what = "Codes shared with game updates. Each one pays a small gift of Coins, Gems or Edicts.",
		how = {
			"Type the code and press Redeem. Capital letters and spaces do not matter.",
			"Each code works once per cultivator, and some stop working after a date.",
		},
		tip = "Open Gift Code from the Shop.",
	}
end)

define("BossRush", function(): Entry
	return {
		title = "Boss Rush",
		what = "Fight three stronger versions of Murim Chronicles bosses in a daily gauntlet.",
		how = {
			`{BossRushConfig.UNLOCK_HINT}. Open it from Today or the Tower board.`,
			"Beat the bosses in order. Each win pays once per day, and the last boss pays the most.",
			"The entry rotation starts at Murim Chronicles Stage 10. Later clears in that campaign advance the rotation.",
			"Every day at midnight UTC the rush starts over with new bosses.",
		},
		tip = "Lost to the last boss? The first two wins are still yours for the day.",
	}
end)

define("Alliance", function(): Entry
	local last = AllianceConfig.Milestones[#AllianceConfig.Milestones]
	return {
		title = "Alliance",
		what = `A band of up to {num(AllianceConfig.MAX_MEMBERS)} players who share one weekly goal.`,
		how = {
			`It opens once you clear story stage {num(AllianceConfig.UNLOCK_STAGE)}. Join an alliance with a free seat, or found your own for {num(
				AllianceConfig.CREATE_COINS
			)} Coins.`,
			`Story wins, Tower floors, Boss Rush, Duels, Demon Raids, Expeditions and a daily tribute (+{num(
				AllianceConfig.TRIBUTE_COINS
			)} Coins) earn alliance points. A member away for {num(AllianceConfig.IDLE_SECONDS / 86400)} days can be dismissed.`,
			`Each milestone pays Gems once the alliance reaches it and you have earned your share of it (1/{num(
				AllianceConfig.MAX_MEMBERS
			)}). The last needs {num(last.points)} points.`,
			`Points and milestones start over every Monday at midnight UTC. Ranking shows the week's top {num(
				AllianceConfig.RANK_MAX
			)} alliances; it pays no prize. After leaving, wait {minutes(AllianceConfig.REJOIN_SECONDS)} to join another.`,
		},
		tip = `Points also add renown, which never resets. Each alliance level adds +{num(
			AllianceConfig.LEVEL_BONUS * 100
		)}% team ATK, HP and DEF.`,
	}
end)

define("Realm", function(): Entry
	return {
		title = "Secret Realm",
		what = `A run of {num(RealmConfig.FLOOR_COUNT)} floors guarded by story foes you have beaten, each stronger than the last.`,
		how = {
			`It opens once you clear story stage {num(RealmConfig.UNLOCK_STAGE)}. Open it from the Tower board.`,
			`After each floor, pick one of {num(RealmConfig.OFFER_COUNT)} relics. Relics add ATK, HP or DEF to your team inside the realm.`,
			"Relics last until the realm resets. A lost floor costs nothing: try again after a short rest.",
			`Every {num(RealmConfig.PERIOD_DAYS)} days at midnight UTC the realm resets with a new run.`,
		},
		tip = "Floors 3, 6 and 9 pay Gems. The last floor also pays an Edict.",
	}
end)

define("SectTrials", function(): Entry
	return {
		title = "Sect Trials",
		what = `Four climbs of {num(SectTrialConfig.FLOOR_COUNT)} floors, one for each sect: Mount Hua, Wudang, Tang and Blood.`,
		how = {
			`They open once you clear story stage {num(SectTrialConfig.UNLOCK_STAGE)}. Open them from the Tower board.`,
			`In a trial, heroes of its sect fight as usual. Every other hero fights at {percent(
				SectTrialConfig.OUTSIDER_SCALE
			)} of their ATK, HP and DEF.`,
			`Each trial can be won {num(SectTrialConfig.DAILY_WINS)} times a day (midnight UTC). A lost floor costs nothing.`,
			"Floors are never reset: each pays its reward once.",
		},
		tip = `Every {num(SectTrialConfig.GEM_EVERY)}th floor pays {num(SectTrialConfig.GEMS)} Gems and every {num(
			SectTrialConfig.EDICT_EVERY
		)}th an Edict.`,
	}
end)

define("Duels", function(): Entry
	return {
		title = "Duels",
		what = "Fight the teams other cultivators have built. They are not online: their team fights for them.",
		how = {
			`It opens once you clear story stage {num(DuelConfig.UNLOCK_STAGE)}. Open it from the Tower board.`,
			`You are offered {num(DuelConfig.RIVAL_COUNT)} rivals near your own power. A win pays {num(
				DuelConfig.TIER_POINTS[1]
			)} to {num(DuelConfig.TIER_POINTS[3])} points and {num(DuelConfig.TIER_GEMS[1])} to {num(
				DuelConfig.TIER_GEMS[3]
			)} Gems; stronger rivals pay more.`,
			`You have {num(DuelConfig.DAILY_ATTEMPTS)} duels a day. They return at midnight UTC. Once a day you can also face your {DuelConfig.DEMON_NAME}, your own team: a win pays {num(
				DuelConfig.DEMON_GEMS
			)} Gems and uses no duel.`,
			`Points raise your weekly rank, from {DuelConfig.RANKS[1].name} to {DuelConfig.RANKS[#DuelConfig.RANKS].name}; each new rank pays Gems once a week. They also place you on the Duels board in Rankings.`,
		},
		tip = "Others fight your saved team: a loss costs nothing, a hold pays Gems. Avenge duels back a challenger who won.",
	}
end)

define("Feats", function(): Entry
	return {
		title = "Feats",
		what = "Long goals across the whole game. Each one pays Gems once when you claim it.",
		how = {
			`There are {num(#FeatConfig.Tracks)} tracks, each with rising goals. Claim them in order. Progress never falls.`,
			`This Week holds {num(#FeatConfig.Tasks)} weekly tasks. They start over every Monday at midnight UTC.`,
			`Season: fights, Secret Realm floors, your Inner Demon and summons earn points, up to {num(
				FeatConfig.SEASON_DAILY_POINTS
			)} a day. Every {num(FeatConfig.SEASON_TIER_POINTS)} points is a tier with a reward, {num(
				FeatConfig.SEASON_TIERS
			)} tiers in all.`,
			`A season lasts {num(FeatConfig.SEASON_WEEKS)} weeks. Claim its rewards before it ends.`,
		},
		tip = "What you did before Feats arrived already counts for Story, Hard and Prestige Seals.",
	}
end)

define("Rankings", function(): Entry
	return {
		title = "Rankings",
		what = "Boards that rank every cultivator in the game, not only the ones on this server.",
		how = {
			"Story ranks the highest stage you have ever cleared; a Rebirth does not lower it. Power ranks the highest team power you have reached.",
			"Tower and Duels rank this week's highest floor and Duel points. Both start empty every Monday at midnight UTC.",
			`Each board shows the top {num(LeaderboardConfig.TOP_COUNT)}. New scores can take a few minutes to appear.`,
			`Weekly boards pay Gems when the week ends: {LeaderboardConfig.describePrizes()}. They arrive when you next join.`,
		},
		tip = "Open Rankings from the Tower board.",
	}
end)

local function raidWorldGoals(): string
	local parts = {}
	for _, goal in RaidConfig.WORLD_GOALS do
		table.insert(parts, num(goal.raids))
	end
	return table.concat(parts, ", ")
end

define("Raid", function(): Entry
	return {
		title = "Demon Raid",
		what = "Deal as much damage as you can to the weekly Manhwa Raid variant. Its HP starts full every attempt.",
		how = {
			`{RaidConfig.UNLOCK_HINT}. Open Raid from Today or Tower.`,
			`Raid variants use the stats and rewards of your Murim Chronicles tier, starting at Stage {num(
				RaidConfig.UNLOCK_STAGE
			)}. All {num(RaidConfig.ATTEMPTS_PER_DAY)} daily attempts pay.`,
			"Your damage adds up over the week and ranks you on the Raid board in Rankings. It starts over every Monday.",
			`Community rewards count completed raids across all players ({raidWorldGoals()} a week). Each reached goal pays Gems to players who raided that week.`,
		},
		tip = "Damage is all that counts here: bring your hardest hitters and keep them alive.",
	}
end)

local function playtimeMarks(): string
	local marks = {}
	for _, tier in PlaytimeConfig.Tiers do
		table.insert(marks, tostring(tier.minutes))
	end
	return table.concat(marks, ", ")
end

define("Agenda", function(): Entry
	return {
		title = "Today",
		what = "One list of what is left to do and to claim across the daily and weekly modes.",
		how = {
			"Each row is a mode: Storyline, Daily Bounties, Daily Deal, Tower, Boss Rush, Secret Realm, Sect Trials, Duels, Demon Raid, Alliance, Weekly Tasks, Season and Feats.",
			"A gold row has a reward to claim or fights left today (they come back at midnight UTC). Go opens that mode.",
			`Expedition sends the heroes outside your team away for {hours(ExpeditionConfig.DURATION_SECONDS)}. They return with Coins and Gems; more heroes bring more.`,
			`Play-time Gift pays Gems at {playtimeMarks()} minutes played each day. Daily Sign-in pays once a day, more each day of its {#SignInConfig.Rewards}-day cycle, and {SignInConfig.RETURN.gems} Gems more after {SignInConfig.RETURN_DAYS} days away.`,
		},
		tip = "Each Roblox friend in your server adds 10% Coins to arena waves, up to 3 friends. Invite them from this board.",
	}
end)

function InfoContent.get(id: string): Entry?
	return InfoContent.Entries[id]
end

return InfoContent
