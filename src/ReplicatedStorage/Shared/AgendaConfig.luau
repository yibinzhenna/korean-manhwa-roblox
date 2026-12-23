--!strict

-- 日程 Today: one list of what is left to do and to claim across the daily and weekly modes. Pure rules
-- over the snapshots the other services already send (Bounties, the shop, the Tower, Boss Rush, the Secret
-- Realm, Sect Trials, Duels, Demon Raid, Alliance, Feats); it
-- adds no save data, no remote and no reward. The Today board (AgendaUI) renders `build` and each row
-- opens that mode's own panel, where the server still decides everything.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BossRushConfig = require(script.Parent.BossRushConfig)
local BountyConfig = require(ReplicatedStorage.BountyConfig)
local DuelConfig = require(script.Parent.DuelConfig)
local Economy = require(script.Parent.Economy)
local FeatConfig = require(script.Parent.FeatConfig)
local FestivalConfig = require(script.Parent.FestivalConfig)
local RaidConfig = require(script.Parent.RaidConfig)
local RealmConfig = require(script.Parent.RealmConfig)
local SectTrialConfig = require(script.Parent.SectTrialConfig)
local AllianceConfig = require(script.Parent.AllianceConfig)
local StorylineConfig = require(script.Parent.StorylineConfig)
local TowerConfig = require(script.Parent.TowerConfig)

-- The fields of each service's sync snapshot that the list reads.
export type State = {
	bounty: {
		dayKey: string,
		progress: { [string]: number },
		claimed: { [string]: boolean },
		chests: { [string]: boolean },
	}?,
	-- The UTC day (Economy.dayId) on this client's copy of the server clock; the Daily Deal row needs it.
	day: number?,
	-- This client's copy of the server clock, in seconds; marks the row of a mode whose festival is running.
	now: number?,
	-- The player's StorylineConfig.STAGE_ATTRIBUTE; the Hard stage is read from the Feats snapshot.
	story: { highestStage: number }?,
	shop: { shopDealDay: number }?,
	tower: { highestFloorThisWeek: number, nextFloor: number?, sweepFloor: number? }?,
	rush: { cleared: number, highestStage: number }?,
	realm: { periodId: number, cleared: number, relics: { string }, highestStage: number }?,
	trials: { cleared: { [string]: number }, dayId: number, wins: { [string]: number }, highestStage: number }?,
	alliance: { highestStage: number, id: number, points: number, claimed: number, claimable: number, tribute: boolean? }?,
	duel: { unlocked: boolean, attemptsLeft: number, holds: number?, demonReady: boolean? }?,
	raid: { used: number, highestStage: number, fights: number?, claimed: number?, worldTotal: number? }?,
	feat: {
		best: { [string]: number },
		claimed: { [string]: number },
		week: { progress: { [string]: number }, claimed: { [string]: boolean } },
		season: { points: number, claimed: number, today: number },
	}?,
}

export type Item = {
	id: string,
	name: string,
	-- The PanelRouter panel the row opens.
	panel: string,
	text: string,
	-- Rewards to claim or fights left.
	count: number,
	-- True when `count` can always be brought to zero today, so it may light the Tower plaque's dot.
	alert: boolean,
	locked: boolean,
}

local AgendaConfig = {
	PANEL_NAME = "Agenda",
	-- LocalPlayer attribute (set by AgendaUI on this client only): how many rows are alerting.
	ALERT_ATTRIBUTE = "AgendaAlerts",
	WAITING = "...",
	-- Added to the row of the mode whose festival (FestivalConfig) is running.
	FESTIVAL_MARK = " · Festival 2x",
}

-- Row id -> the FestivalConfig mode that pays more in it.
local FESTIVAL_ROW = { tower = "tower", duel = "duel", rush = "rush" }

local function plural(count: number, one: string, many: string): string
	return if count == 1 then `1 {one}` else `{count} {many}`
end

local function whole(value: unknown): number
	if type(value) ~= "number" or value ~= value or value <= 0 then
		return 0
	end
	return math.floor(math.min(value, 1e6))
end

local function item(id: string, name: string, panel: string): Item
	return { id = id, name = name, panel = panel, text = AgendaConfig.WAITING, count = 0, alert = false, locked = false }
end

local function lock(entry: Item, stage: number)
	entry.locked = true
	entry.text = `Clear story stage {stage}`
end

local function bounties(state: State): Item
	local entry = item("bounty", "Daily Bounties", "Bounties")
	local save = state.bounty
	if not save then
		return entry
	end
	local ready = 0
	for _, bounty in BountyConfig.Bounties do
		if BountyConfig.isBountyClaimable(save, bounty) then
			ready += 1
		end
	end
	for _, chest in BountyConfig.Chests do
		if BountyConfig.isChestClaimable(save, chest) then
			ready += 1
		end
	end
	entry.count = ready
	entry.alert = ready > 0
	entry.text = if ready > 0
		then `{plural(ready, "reward", "rewards")} to claim`
		else `{BountyConfig.countClaimed(save)} of {#BountyConfig.Bounties} claimed today`
	return entry
end

-- The road ahead: the next Storyline stage, then the next Hard stage once every stage is cleared. Never an
-- alert: a stage may need more training first.
local function story(state: State): Item
	local entry = item("story", "Storyline", "Storyline")
	local snapshot = state.story
	if not snapshot then
		return entry
	end
	local total = StorylineConfig.STAGE_COUNT
	local highest = math.min(whole(snapshot.highestStage), total)
	local feat = state.feat
	if highest < total then
		local stage = StorylineConfig.getStage(highest + 1)
		entry.count = 1
		entry.text = if stage
			then `Next: stage {highest + 1} of {total} · {stage.boss.name}`
			else `Next: stage {highest + 1} of {total}`
	elseif not feat then
		entry.text = "Every stage cleared"
	else
		-- The Hard feat track follows the highest Hard stage cleared.
		local hard = math.min(whole(feat.best.hard), total)
		entry.count = if hard < total then 1 else 0
		entry.text = if hard < total
			then `Every stage cleared · Hard: stage {hard + 1} of {total}`
			else "Every stage cleared, Hard too"
	end
	return entry
end

-- 每日特惠: today's discounted shop item, until it is bought. Never an alert: it costs Gems.
local function deal(state: State): Item
	local entry = item("deal", "Daily Deal", "Shop")
	local snapshot = state.shop
	local day = whole(state.day)
	if not snapshot or day <= 0 then
		return entry
	end
	if Economy.dealOpen(day, whole(snapshot.shopDealDay)) then
		local offer = Economy.dailyDeal(day)
		entry.count = 1
		entry.text = `{offer.name}: {Economy.dealCost(offer)} Gems, was {offer.gemCost}`
	else
		entry.text = "Bought today"
	end
	return entry
end

-- The weekly climb. A Swift Ascent (free, one tap) is the only alert: a floor the team cannot beat yet
-- would leave the dot lit all week.
local function tower(state: State): Item
	local entry = item("tower", "Tower", "Tower")
	local snapshot = state.tower
	if not snapshot then
		return entry
	end
	local floor = math.min(whole(snapshot.highestFloorThisWeek), TowerConfig.FLOOR_COUNT)
	local sweep = math.min(whole(snapshot.sweepFloor), TowerConfig.FLOOR_COUNT)
	if sweep > floor then
		entry.count = 1
		entry.alert = true
		entry.text = `Swift Ascent to Floor {sweep} is ready`
	elseif floor >= TowerConfig.FLOOR_COUNT then
		entry.text = "Summit reached this week"
	else
		entry.text = if floor > 0 then `Floor {floor} this week` else "Not climbed this week"
	end
	return entry
end

local function rush(state: State): Item
	local entry = item("rush", "Boss Rush", "BossRush")
	local snapshot = state.rush
	if not snapshot then
		return entry
	end
	if not BossRushConfig.isUnlocked(snapshot.highestStage) then
		entry.locked = true
		entry.text = BossRushConfig.UNLOCK_HINT
		return entry
	end
	-- Never an alert: a boss the team cannot beat yet would leave the dot lit all day.
	entry.count = math.max(BossRushConfig.RUNG_COUNT - whole(snapshot.cleared), 0)
	entry.text = if entry.count > 0 then `{plural(entry.count, "boss", "bosses")} left today` else "Done for today"
	return entry
end

-- 門派試煉: the wins left today across the four sect climbs. Never an alert: a floor the team cannot beat
-- yet would leave the dot lit all day.
local function trials(state: State): Item
	local entry = item("trials", "Faction Trials", "SectTrials")
	local snapshot = state.trials
	if not snapshot then
		return entry
	end
	if not SectTrialConfig.isUnlocked(snapshot.highestStage) then
		lock(entry, SectTrialConfig.UNLOCK_STAGE)
		return entry
	end
	local cleared = if type(snapshot.cleared) == "table" then snapshot.cleared else {}
	local wins = if type(snapshot.wins) == "table" then snapshot.wins else {}
	local left, unconquered = 0, 0
	for _, trial in SectTrialConfig.Trials do
		local floors = math.min(whole(cleared[trial.id]), SectTrialConfig.FLOOR_COUNT)
		if floors < SectTrialConfig.FLOOR_COUNT then
			unconquered += 1
			local today = math.max(SectTrialConfig.DAILY_WINS - whole(wins[trial.id]), 0)
			left += math.min(today, SectTrialConfig.FLOOR_COUNT - floors)
		end
	end
	entry.count = left
	entry.text = if unconquered == 0
		then "All trials conquered"
		elseif left > 0 then `{plural(left, "win", "wins")} left today`
		else "Done for today"
	return entry
end

local function realm(state: State): Item
	local entry = item("realm", "Secret Realm", "Realm")
	local snapshot = state.realm
	if not snapshot then
		return entry
	end
	if not RealmConfig.isUnlocked(snapshot.highestStage) then
		lock(entry, RealmConfig.UNLOCK_STAGE)
		return entry
	end
	local cleared = math.min(whole(snapshot.cleared), RealmConfig.FLOOR_COUNT)
	local relics = if type(snapshot.relics) == "table" then #snapshot.relics else 0
	entry.count = RealmConfig.FLOOR_COUNT - cleared
	if relics < RealmConfig.maxRelics(cleared) then
		-- A relic can always be picked; a floor the team cannot beat yet must not keep the dot lit.
		entry.alert = true
		entry.text = "A relic to pick"
	elseif entry.count > 0 then
		entry.text = `{cleared} of {RealmConfig.FLOOR_COUNT} floors cleared`
	else
		entry.text = "Conquered this run"
	end
	return entry
end

-- 同盟: the week's points against the next milestone. Only a milestone to claim is an alert.
local function alliance(state: State): Item
	local entry = item("alliance", "Alliance", "Alliance")
	local snapshot = state.alliance
	if not snapshot then
		return entry
	end
	if not AllianceConfig.isUnlocked(snapshot.highestStage) then
		lock(entry, AllianceConfig.UNLOCK_STAGE)
		return entry
	end
	if whole(snapshot.id) <= 0 then
		entry.text = "Join or found an alliance"
		return entry
	end
	local claimable = whole(snapshot.claimable)
	local milestone = AllianceConfig.Milestones[whole(snapshot.claimed) + 1]
	if claimable > 0 then
		entry.count = claimable
		entry.alert = true
		entry.text = `{plural(claimable, "milestone", "milestones")} to claim`
	elseif snapshot.tribute == true then
		-- 進貢 Today's tribute is waiting.
		entry.count = 1
		entry.alert = true
		entry.text = "Pay today's tribute"
	elseif milestone then
		entry.text = `{whole(snapshot.points)} of {milestone.points} points this week`
	else
		entry.text = "Every milestone claimed this week"
	end
	return entry
end

local function duels(state: State): Item
	local entry = item("duel", "Duels", "Duels")
	local snapshot = state.duel
	if not snapshot then
		return entry
	end
	if snapshot.unlocked ~= true then
		lock(entry, DuelConfig.UNLOCK_STAGE)
		return entry
	end
	entry.count = math.min(whole(snapshot.attemptsLeft), DuelConfig.DAILY_ATTEMPTS)
	entry.alert = entry.count > 0
	entry.text = if entry.count > 0 then `{plural(entry.count, "duel", "duels")} left today` else "Done for today"
	-- 守擂 Challenges the saved team held, not yet claimed.
	local holds = math.min(whole(snapshot.holds), DuelConfig.HOLD_DAILY)
	if holds > 0 then
		entry.alert = true
		entry.text ..= ` · held reward {holds * DuelConfig.HOLD_GEMS} Gems`
	end
	-- 心魔 The Inner Demon, not yet beaten today.
	if snapshot.demonReady == true then
		entry.alert = true
		entry.text ..= ` · {DuelConfig.DEMON_NAME} waits`
	end
	return entry
end

local function raid(state: State): Item
	local entry = item("raid", "Demon Raid", "Raid")
	local snapshot = state.raid
	if not snapshot then
		return entry
	end
	if not RaidConfig.isUnlocked(snapshot.highestStage) then
		entry.locked = true
		entry.text = RaidConfig.UNLOCK_HINT
		return entry
	end
	entry.count = math.max(RaidConfig.ATTEMPTS_PER_DAY - whole(snapshot.used), 0)
	entry.alert = entry.count > 0
	entry.text = if entry.count > 0 then `{plural(entry.count, "raid", "raids")} left today` else "Done for today"
	-- 群英 Joint Subjugation: a shared goal reached and not yet claimed.
	local save = RaidConfig.defaultSave()
	save.fights = whole(snapshot.fights)
	save.claimed = whole(snapshot.claimed)
	local gems = RaidConfig.worldClaim(save, snapshot.worldTotal)
	if gems > 0 then
		entry.alert = true
		entry.text ..= ` · joint reward {gems} Gems`
	end
	return entry
end

-- The Feats board's three tabs, one row each.
local function feats(state: State): { Item }
	local week = item("week", "Weekly Tasks", "Feats")
	local season = item("season", "Season", "Feats")
	local tracks = item("feat", "Feats", "Feats")
	local snapshot = state.feat
	if not snapshot then
		return { week, season, tracks }
	end
	local save: FeatConfig.SaveData = {
		best = snapshot.best,
		claimed = snapshot.claimed,
		week = { id = 0, progress = snapshot.week.progress, claimed = snapshot.week.claimed },
		season = {
			id = 0,
			points = snapshot.season.points,
			claimed = snapshot.season.claimed,
			dayId = 0,
			today = snapshot.season.today,
		},
	}

	local claimed = 0
	for _, weekly in FeatConfig.Tasks do
		if FeatConfig.taskClaimable(save, weekly) then
			week.count += 1
		end
		if save.week.claimed[weekly.id] then
			claimed += 1
		end
	end
	week.alert = week.count > 0
	week.text = if week.count > 0
		then `{plural(week.count, "reward", "rewards")} to claim`
		else `{claimed} of {#FeatConfig.Tasks} claimed this week`

	season.count = FeatConfig.seasonClaimable(save.season)
	season.alert = season.count > 0
	local tier = FeatConfig.seasonTier(save.season.points)
	season.text = if season.count > 0
		then `{plural(season.count, "tier", "tiers")} to claim`
		elseif tier >= FeatConfig.SEASON_TIERS then "Every tier claimed"
		else `Tier {tier} · {math.min(whole(save.season.today), FeatConfig.SEASON_DAILY_POINTS)} of {FeatConfig.SEASON_DAILY_POINTS} points today`

	for _, track in FeatConfig.Tracks do
		tracks.count += math.max(FeatConfig.reached(track, save.best[track.id] or 0) - (save.claimed[track.id] or 0), 0)
	end
	tracks.alert = tracks.count > 0
	tracks.text = if tracks.count > 0
		then `{plural(tracks.count, "reward", "rewards")} to claim`
		else "Nothing to claim"
	return { week, season, tracks }
end

-- Every row, in display order. A mode whose snapshot has not arrived yet shows WAITING.
function AgendaConfig.build(state: State): { Item }
	local items = {
		story(state),
		bounties(state),
		deal(state),
		tower(state),
		rush(state),
		realm(state),
		trials(state),
		duels(state),
		raid(state),
		alliance(state),
	}
	for _, entry in feats(state) do
		table.insert(items, entry)
	end
	-- 節慶: the mode a running festival pays more in says so, once its own text is known.
	local now = state.now
	local festival = if type(now) == "number" then FestivalConfig.active(now) else nil
	if festival then
		for _, entry in items do
			if FESTIVAL_ROW[entry.id] == festival.mode and not entry.locked and entry.text ~= AgendaConfig.WAITING then
				entry.text ..= AgendaConfig.FESTIVAL_MARK
			end
		end
	end
	return items
end

local function listed(names: { string }): string
	if #names <= 1 then
		return names[1] or ""
	end
	return `{table.concat(names, ", ", 1, #names - 1)} and {names[#names]}`
end

-- What the first clear of a story stage opens, as one line for the player; nil when it opens nothing.
function AgendaConfig.unlockNotice(stage: number): string?
	local modes: { string } = {}
	if stage == BossRushConfig.UNLOCK_STAGE then
		table.insert(modes, "Boss Rush")
	end
	if stage == DuelConfig.UNLOCK_STAGE then
		table.insert(modes, "Duels")
	end
	if stage == RaidConfig.UNLOCK_STAGE then
		table.insert(modes, "Demon Raid")
	end
	if stage == RealmConfig.UNLOCK_STAGE then
		table.insert(modes, "Secret Realm")
	end
	if stage == AllianceConfig.UNLOCK_STAGE then
		table.insert(modes, "Alliance")
	end
	if stage == SectTrialConfig.UNLOCK_STAGE then
		table.insert(modes, "Faction Trials")
	end
	local parts: { string } = {}
	if #modes > 0 then
		table.insert(parts, `{listed(modes)} on the Tower board`)
	end
	if stage == StorylineConfig.HARD_UNLOCK_STAGE then
		table.insert(parts, "Hard mode here")
	end
	if #parts == 0 then
		return nil
	end
	return `Now open: {table.concat(parts, "; ")}.`
end

-- How many rows are alerting.
function AgendaConfig.alerts(items: { Item }): number
	local count = 0
	for _, entry in items do
		if entry.alert then
			count += 1
		end
	end
	return count
end

AgendaConfig.ROW_COUNT = #AgendaConfig.build({})

return AgendaConfig
