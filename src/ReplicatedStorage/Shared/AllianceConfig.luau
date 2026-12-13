--!strict

-- 同盟 Alliance: a guild of up to MAX_MEMBERS players with one shared weekly goal.
--
-- An alliance is one record in the data store STORE under `recordKey(id)`: its name, its leader, its
-- members (user id -> name and points earned this week) and the week's total. Its name is two words picked
-- from fixed lists (NAME_FIRST, NAME_LAST), so no player-typed text is ever shown to another player. The
-- store also holds the id counter (NEXT_KEY) and a short list of alliances with a free seat (OPEN_KEY), the
-- ones a player without an alliance is offered.
--
-- Points: the daily modes add to the member's and the alliance's weekly points (POINTS, by the metric
-- names the services pass to FeatProgress.add). The week is the Tower's (Monday 00:00 UTC); `rollover`
-- zeroes the points lazily.
--
-- Rewards: Milestones are claimed in order, once per player per week whatever alliance they are in, when
-- the alliance's weekly points reach the milestone and the member's own reach their share of it
-- (`share`: the milestone split between MAX_MEMBERS). A player who leaves waits REJOIN_SECONDS to join or
-- found another.
--
-- Saved per player as the optional profile key `alliance` (SaveData). The record is the truth for who is
-- a member; the profile's `id` only says where to look.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BondConfig = require(ReplicatedStorage.BondConfig)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local TowerConfig = require(script.Parent.TowerConfig)

export type Member = {
	name: string,
	-- Points earned for this alliance in `Record.week`.
	points: number,
	-- os.time() when the member joined; the longest-standing member inherits the leadership.
	joined: number,
	-- os.time() when the member joined, last earned points or was last seen in the game (to within
	-- SEEN_SECONDS). A record written before this was kept reads as seen now.
	seen: number,
}

export type Record = {
	id: number,
	first: number,
	last: number,
	-- Key (`memberKey`) of the leader.
	leader: string,
	week: number,
	points: number,
	-- 威望 Every point the alliance has ever earned; never reset. A record written before this was kept
	-- starts from the points of its current week.
	renown: number,
	members: { [string]: Member },
}

export type OpenEntry = { id: number, first: number, last: number, count: number }

-- One row of the weekly ranking of alliances.
export type RankEntry = { id: number, first: number, last: number, points: number }

export type SaveData = {
	-- 0 when the player has no alliance.
	id: number,
	-- The week `claimed` counts for.
	week: number,
	-- Milestones claimed this week.
	claimed: number,
	-- os.time() the player last left an alliance; 0 if never.
	leftAt: number,
	-- 進貢 UTC day (`dayId`) of the player's last tribute; 0 if never.
	tributeDay: number,
}

export type Milestone = { points: number, gems: number }

local AllianceConfig = {
	STORE = "AllianceV1",
	NEXT_KEY = "next",
	OPEN_KEY = "open",
	UNLOCK_STAGE = 20,
	MAX_MEMBERS = 20,
	-- Coins to found an alliance.
	CREATE_COINS = 2000,
	REJOIN_SECONDS = 3600,
	-- 逐出 A member not seen for this long is idle: any other member may dismiss them.
	IDLE_SECONDS = 7 * 86400,
	-- A member who enters the game is marked as seen when their mark is at least this old.
	SEEN_SECONDS = 86400,
	-- Alliances with a free seat kept in the list offered to players.
	OPEN_MAX = 12,
	-- The weekly ranking of alliances: one ordered data store a week (RANK_STORE .. "_" .. week id), keyed
	-- by rankKey, holding the alliance's points. An alliance that disbands stays ranked until the week ends.
	RANK_STORE = "AllianceRankV1",
	RANK_MAX = 10,
	-- Seconds a server keeps its copy of the ranking.
	RANK_SECONDS = 60,
	NAME_MAX = 20,
	POINTS_MAX = 1e7,
	-- Seconds between two rounds that send this server's points to the store.
	SYNC_SECONDS = 60,
	-- Seconds a record read from the store is trusted on this server.
	CACHE_SECONDS = 20,

	NAME_FIRST = {
		"Azure Dragon",
		"White Tiger",
		"Vermilion Bird",
		"Black Tortoise",
		"Jade Emperor",
		"Iron Blood",
		"Heavenly Sword",
		"Silent Moon",
		"Nine Suns",
		"Thousand Peaks",
		"Crimson Lotus",
		"Drifting Cloud",
	},
	NAME_LAST = { "Alliance", "Pavilion", "Brotherhood", "Hall", "Sect", "Clan", "Escort", "Valley" },

	-- 威望 Renown needed for each alliance level; level 1 is where every alliance starts.
	LEVELS = { 0, 150, 500, 1200, 2500, 5000, 9000, 15000, 24000, 36000 },
	-- Share of ATK, HP and DEF every member's team gains per alliance level above the first.
	LEVEL_BONUS = 0.01,
	LEVEL_STATS = { "ATK", "HP", "DEF" },
	RENOWN_MAX = 1e9,
	-- Player attribute set by the Alliance service: the level of the player's alliance, 0 with none.
	LEVEL_ATTRIBUTE = "AllianceLevel",

	-- 進貢 Tribute: once a UTC day a member pays their respects, for Coins and alliance points.
	TRIBUTE_COINS = 300,
	TRIBUTE_POINTS = 5,

	-- Weekly points per counted action.
	POINTS = {
		storyWin = 1,
		floor = 1,
		rush = 2,
		duel = 2,
		expedition = 2,
		raid = 3,
	} :: { [string]: number },

	Milestones = {
		{ points = 40, gems = 10 },
		{ points = 120, gems = 15 },
		{ points = 300, gems = 20 },
		{ points = 600, gems = 30 },
		{ points = 1200, gems = 50 },
	} :: { Milestone },
}

local function whole(value: unknown, max: number): number
	if type(value) ~= "number" or value ~= value or value <= 0 then
		return 0
	end
	return math.floor(math.min(value, max))
end

local function index(value: unknown, list: { string }): number
	local n = whole(value, #list)
	return if n >= 1 then n else 1
end

function AllianceConfig.getWeekId(now: number): number
	return TowerConfig.getWeekId(now)
end

function AllianceConfig.getResetTime(now: number): number
	return TowerConfig.getResetTime(now)
end

function AllianceConfig.isUnlocked(highest: unknown): boolean
	return type(highest) == "number" and highest == highest and highest >= AllianceConfig.UNLOCK_STAGE
end

function AllianceConfig.recordKey(id: number): string
	return `a{id}`
end

function AllianceConfig.memberKey(userId: number): string
	return tostring(userId)
end

function AllianceConfig.readId(value: unknown): number
	return whole(value, 2 ^ 31)
end

-- "Azure Dragon Pavilion"
function AllianceConfig.name(first: unknown, last: unknown): string
	local a = AllianceConfig.NAME_FIRST[index(first, AllianceConfig.NAME_FIRST)]
	local b = AllianceConfig.NAME_LAST[index(last, AllianceConfig.NAME_LAST)]
	return `{a} {b}`
end

function AllianceConfig.cleanName(value: unknown): string
	if type(value) ~= "string" or value == "" then
		return "Wanderer"
	end
	if not utf8.len(value) then
		return "Wanderer"
	end
	-- Cut between characters: half a character is not valid UTF-8 and the data store refuses it.
	local cut = string.sub(value, 1, AllianceConfig.NAME_MAX)
	while cut ~= "" and not utf8.len(cut) do
		cut = string.sub(cut, 1, -2)
	end
	return if cut == "" then "Wanderer" else cut
end

-- The member's own points a milestone asks for: the milestone split between a full alliance.
function AllianceConfig.share(milestone: Milestone): number
	return math.ceil(milestone.points / AllianceConfig.MAX_MEMBERS)
end

function AllianceConfig.memberCount(record: Record): number
	local count = 0
	for _ in record.members do
		count += 1
	end
	return count
end

-- Zeroes the points when the week has turned. True when it did.
function AllianceConfig.rollRecord(record: Record, now: number): boolean
	local week = AllianceConfig.getWeekId(now)
	-- A record already in a later week (this server's clock is behind) is left alone.
	if record.week >= week then
		return false
	end
	record.week = week
	record.points = 0
	for _, member in record.members do
		member.points = 0
	end
	return true
end

-- A stored record made safe and rolled to this week; nil when there is none or it has no members (an
-- alliance everyone left is gone).
function AllianceConfig.sanitizeRecord(stored: unknown, now: number): Record?
	if type(stored) ~= "table" then
		return nil
	end
	local raw = stored :: any
	local id = AllianceConfig.readId(raw.id)
	if id <= 0 or type(raw.members) ~= "table" then
		return nil
	end
	local record: Record = {
		id = id,
		first = index(raw.first, AllianceConfig.NAME_FIRST),
		last = index(raw.last, AllianceConfig.NAME_LAST),
		leader = "",
		week = whole(raw.week, 2 ^ 31),
		points = 0,
		renown = 0,
		members = {},
	}
	local count = 0
	local eldest: string? = nil
	for key, value in raw.members do
		if count >= AllianceConfig.MAX_MEMBERS then
			break
		end
		if type(key) == "string" and tonumber(key) and type(value) == "table" then
			local member: Member = {
				name = AllianceConfig.cleanName(value.name),
				points = whole(value.points, AllianceConfig.POINTS_MAX),
				joined = whole(value.joined, 2 ^ 40),
				seen = if type(value.seen) == "number"
						and value.seen == value.seen
						and value.seen >= 1
					then whole(value.seen, 2 ^ 40)
					else math.max(0, math.floor(now)),
			}
			record.members[key] = member
			count += 1
			local best = if eldest then record.members[eldest] else nil
			if not best or member.joined < best.joined or (member.joined == best.joined and key < eldest :: string) then
				eldest = key
			end
		end
	end
	if not eldest then
		return nil
	end
	-- The total is stored on its own: it keeps the points of members who have left.
	record.points = whole(raw.points, AllianceConfig.POINTS_MAX)
	record.renown = if type(raw.renown) == "number" then whole(raw.renown, AllianceConfig.RENOWN_MAX) else record.points
	record.leader = if type(raw.leader) == "string" and record.members[raw.leader] then raw.leader else eldest
	AllianceConfig.rollRecord(record, now)
	return record
end

function AllianceConfig.newRecord(
	id: number,
	first: unknown,
	last: unknown,
	key: string,
	name: string,
	now: number
): Record
	return {
		id = id,
		first = index(first, AllianceConfig.NAME_FIRST),
		last = index(last, AllianceConfig.NAME_LAST),
		leader = key,
		week = AllianceConfig.getWeekId(now),
		points = 0,
		renown = 0,
		members = { [key] = { name = AllianceConfig.cleanName(name), points = 0, joined = now, seen = now } },
	}
end

-- Seats the member. True when they are a member afterwards (already one, or newly seated).
function AllianceConfig.addMember(record: Record, key: string, name: string, now: number): boolean
	local existing = record.members[key]
	if existing then
		existing.name = AllianceConfig.cleanName(name)
		existing.seen = math.max(existing.seen, now)
		return true
	end
	if AllianceConfig.memberCount(record) >= AllianceConfig.MAX_MEMBERS then
		return false
	end
	record.members[key] = { name = AllianceConfig.cleanName(name), points = 0, joined = now, seen = now }
	return true
end

-- Removes the member; their points stay in the week's total. The longest-standing member left leads.
function AllianceConfig.removeMember(record: Record, key: string)
	if not record.members[key] then
		return
	end
	record.members[key] = nil
	if record.leader ~= key then
		return
	end
	local eldest: string? = nil
	for other, member in record.members do
		local best = if eldest then record.members[eldest] else nil
		if not best or member.joined < best.joined or (member.joined == best.joined and other < eldest :: string) then
			eldest = other
		end
	end
	record.leader = eldest or ""
end

-- Adds each member's new points; points of someone who is no longer a member are dropped.
-- True when the member `key` enters the game with a mark old enough to be written again.
function AllianceConfig.isStale(record: Record, key: string, now: number): boolean
	local member = record.members[key]
	return member ~= nil and now - member.seen >= AllianceConfig.SEEN_SECONDS
end

-- True when `key` is a member not seen for IDLE_SECONDS.
function AllianceConfig.isIdle(record: Record, key: string, now: number): boolean
	local member = record.members[key]
	return member ~= nil and now - member.seen >= AllianceConfig.IDLE_SECONDS
end

-- Removes the idle member `target` on behalf of the member `by`. False (and nothing changes) unless both
-- are members, they differ and `target` is idle.
function AllianceConfig.dismiss(record: Record, by: string, target: string, now: number): boolean
	if by == target or not record.members[by] or not AllianceConfig.isIdle(record, target, now) then
		return false
	end
	AllianceConfig.removeMember(record, target)
	return true
end

-- Adds the members' earned points. With `now`, the members who earned any are marked as seen then.
function AllianceConfig.addPoints(record: Record, earned: { [string]: number }, now: number?)
	for key, amount in earned do
		local member = record.members[key]
		local points = whole(amount, AllianceConfig.POINTS_MAX)
		if member and points > 0 then
			if now then
				member.seen = math.max(member.seen, now)
			end
			member.points = math.min(member.points + points, AllianceConfig.POINTS_MAX)
			record.points = math.min(record.points + points, AllianceConfig.POINTS_MAX)
			record.renown = math.min(record.renown + points, AllianceConfig.RENOWN_MAX)
		end
	end
end

-- 威望 The alliance level for `renown`: 1 up to #LEVELS. Junk counts as no renown.
function AllianceConfig.level(renown: unknown): number
	local have = whole(renown, AllianceConfig.RENOWN_MAX)
	local level = 1
	for step, needed in AllianceConfig.LEVELS do
		if have >= needed then
			level = step
		end
	end
	return level
end

-- Renown the next level needs; nil at the last level.
function AllianceConfig.nextLevelRenown(renown: unknown): number?
	return AllianceConfig.LEVELS[AllianceConfig.level(renown) + 1]
end

-- An alliance level as the LEVEL_ATTRIBUTE carries it: 0 (no alliance) up to #LEVELS.
function AllianceConfig.sanitizeLevel(value: unknown): number
	return whole(value, #AllianceConfig.LEVELS)
end

-- Share of each LEVEL_STATS stat a member's team gains at alliance level `level`.
function AllianceConfig.levelBonus(level: unknown): number
	return math.max(0, AllianceConfig.sanitizeLevel(level) - 1) * AllianceConfig.LEVEL_BONUS
end

-- "+2% ATK/HP/DEF"
function AllianceConfig.describeBonus(level: unknown): string
	local percent = math.max(0, AllianceConfig.sanitizeLevel(level) - 1)
		* math.floor(AllianceConfig.LEVEL_BONUS * 100 + 0.5)
	return `+{percent}% {table.concat(AllianceConfig.LEVEL_STATS, "/")}`
end

-- Scales every deployed hero's LEVEL_STATS in place and keeps the team totals and CP consistent. Whole
-- numbers, rounded down.
function AllianceConfig.applyToTeam(result: BondConfig.TeamResult, level: unknown)
	local steps = math.max(0, AllianceConfig.sanitizeLevel(level) - 1)
	if steps <= 0 then
		return
	end
	local hundredths = steps * math.floor(AllianceConfig.LEVEL_BONUS * 100 + 0.5)
	local teamStats = result.stats :: any
	local cp = 0
	for _, stats in result.heroStats do
		local heroStats = stats :: any
		for _, stat in AllianceConfig.LEVEL_STATS do
			local before: number = heroStats[stat]
			local after = before + before * hundredths // 100
			heroStats[stat] = after
			teamStats[stat] += after - before
		end
		cp += HeroRoster.computeCP(stats)
	end
	result.cp = cp
end

-- Members, most points first (then longest-standing, then by key).
function AllianceConfig.ranked(record: Record): { { key: string, name: string, points: number, leader: boolean } }
	local rows = {}
	for key, member in record.members do
		table.insert(rows, { key = key, name = member.name, points = member.points, leader = key == record.leader })
	end
	table.sort(rows, function(a, b): boolean
		if a.points ~= b.points then
			return a.points > b.points
		end
		local ja, jb = record.members[a.key].joined, record.members[b.key].joined
		if ja ~= jb then
			return ja < jb
		end
		return a.key < b.key
	end)
	return rows
end

-- The open list ---------------------------------------------------------------------------------------

function AllianceConfig.sanitizeOpen(stored: unknown): { OpenEntry }
	local list: { OpenEntry } = {}
	if type(stored) ~= "table" then
		return list
	end
	local seen: { [number]: boolean } = {}
	for _, value in stored :: { any } do
		if #list >= AllianceConfig.OPEN_MAX then
			break
		end
		if type(value) == "table" then
			local id = AllianceConfig.readId(value.id)
			local count = whole(value.count, AllianceConfig.MAX_MEMBERS)
			if id > 0 and not seen[id] and count >= 1 and count < AllianceConfig.MAX_MEMBERS then
				seen[id] = true
				table.insert(list, {
					id = id,
					first = index(value.first, AllianceConfig.NAME_FIRST),
					last = index(value.last, AllianceConfig.NAME_LAST),
					count = count,
				})
			end
		end
	end
	return list
end

-- The list with alliance `id` as it now stands: listed (in place, or at the front, the oldest entry
-- dropping off the end) while it has members and a free seat, unlisted otherwise. `record` nil: gone.
function AllianceConfig.listOpen(stored: unknown, id: number, record: Record?): { OpenEntry }
	local list = AllianceConfig.sanitizeOpen(stored)
	local count = if record then AllianceConfig.memberCount(record) else 0
	local entry: OpenEntry? = if record
			and count >= 1
			and count < AllianceConfig.MAX_MEMBERS
		then { id = id, first = record.first, last = record.last, count = count }
		else nil
	for position, existing in list do
		if existing.id == id then
			if entry then
				list[position] = entry
			else
				table.remove(list, position)
			end
			return list
		end
	end
	if entry then
		table.insert(list, 1, entry)
		while #list > AllianceConfig.OPEN_MAX do
			table.remove(list)
		end
	end
	return list
end

-- The player's save ------------------------------------------------------------------------------------

function AllianceConfig.rankStore(week: number): string
	return `{AllianceConfig.RANK_STORE}_{week}`
end

-- The ranking key carries the name words, so the ranking is read without opening any record.
function AllianceConfig.rankKey(record: Record): string
	return `{record.id}_{record.first}_{record.last}`
end

function AllianceConfig.readRank(key: unknown, points: unknown): RankEntry?
	if type(key) ~= "string" or type(points) ~= "number" or points ~= points or points < 1 then
		return nil
	end
	local id, first, last = string.match(key, "^(%d+)_(%d+)_(%d+)$")
	local number = AllianceConfig.readId(tonumber(id))
	if number <= 0 then
		return nil
	end
	return {
		id = number,
		first = index(tonumber(first), AllianceConfig.NAME_FIRST),
		last = index(tonumber(last), AllianceConfig.NAME_LAST),
		points = math.min(math.floor(points), AllianceConfig.POINTS_MAX),
	}
end

function AllianceConfig.defaultSave(): SaveData
	return { id = 0, week = 0, claimed = 0, leftAt = 0, tributeDay = 0 }
end

-- 進貢 The UTC day of `now`, counted from 1970; 0 for junk.
function AllianceConfig.dayId(now: unknown): number
	return whole(now, 2 ^ 40) // 86400
end

-- True when the player has not paid tribute on the UTC day of `now`. The day belongs to the player, not
-- the alliance, so changing alliance earns no second tribute.
function AllianceConfig.canTribute(save: SaveData, now: number): boolean
	local today = AllianceConfig.dayId(now)
	return save.id > 0 and today > 0 and save.tributeDay < today
end

function AllianceConfig.rollover(save: SaveData, now: number): boolean
	local week = AllianceConfig.getWeekId(now)
	if save.week == week then
		return false
	end
	save.week = week
	save.claimed = 0
	return true
end

function AllianceConfig.sanitize(data: unknown, now: number): SaveData
	local save = AllianceConfig.defaultSave()
	save.week = AllianceConfig.getWeekId(now)
	if type(data) ~= "table" then
		return save
	end
	local raw = data :: any
	save.id = AllianceConfig.readId(raw.id)
	save.leftAt = whole(raw.leftAt, 2 ^ 40)
	-- A day ahead of this server's clock is kept for one day at most, so a bad clock locks nobody out.
	save.tributeDay = math.min(whole(raw.tributeDay, 2 ^ 31), AllianceConfig.dayId(now) + 1)
	-- Claims of a week this server has not reached yet (its clock is behind) are kept, never paid twice.
	local week = whole(raw.week, 2 ^ 31)
	if week >= save.week then
		save.week = week
		save.claimed = whole(raw.claimed, #AllianceConfig.Milestones)
	end
	return save
end

function AllianceConfig.rejoinRemaining(save: SaveData, now: number): number
	if save.leftAt <= 0 then
		return 0
	end
	return math.clamp(save.leftAt + AllianceConfig.REJOIN_SECONDS - now, 0, AllianceConfig.REJOIN_SECONDS)
end

export type ClaimRefusal = "none" | "done" | "alliance" | "share"

-- The next milestone the player may claim, or why not: "none" (no alliance), "done" (all claimed),
-- "alliance" (the alliance has not reached it), "share" (the member's own points are short).
function AllianceConfig.planClaim(save: SaveData, record: Record?, key: string): (Milestone?, ClaimRefusal?)
	local member = if record then record.members[key] else nil
	if not record or not member then
		return nil, "none"
	end
	local milestone = AllianceConfig.Milestones[save.claimed + 1]
	if not milestone then
		return nil, "done"
	end
	if record.points < milestone.points then
		return nil, "alliance"
	end
	if member.points < AllianceConfig.share(milestone) then
		return nil, "share"
	end
	return milestone, nil
end

-- Milestones the player could claim right now, one after another.
function AllianceConfig.claimable(save: SaveData, record: Record?, key: string): number
	local member = if record then record.members[key] else nil
	if not record or not member then
		return 0
	end
	local count = 0
	for position = save.claimed + 1, #AllianceConfig.Milestones do
		local milestone = AllianceConfig.Milestones[position]
		if record.points < milestone.points or member.points < AllianceConfig.share(milestone) then
			break
		end
		count += 1
	end
	return count
end

return AllianceConfig
