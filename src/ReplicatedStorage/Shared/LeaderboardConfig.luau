--!strict

-- 英雄榜 Rankings: the global boards, as pure data and rules. The Leaderboards service (server) owns the
-- scores; each board is one OrderedDataStore keyed by user id. Nothing here is saved in the player profile:
-- a board entry is rewritten from the profile every time the player joins.
--
-- A weekly board gets a new store every TowerConfig week, so it starts empty each Monday 00:00 UTC.
-- Store names are permanent once shipped. Add boards at the end; never rename a store.

local TowerConfig = require(script.Parent.TowerConfig)

local LeaderboardConfig = {}

export type Board = {
	id: string,
	-- Tab label.
	title: string,
	-- One line under the tabs.
	caption: string,
	-- Printed before the score ("Stage 42"); empty for a plain count.
	unit: string,
	store: string,
	weekly: boolean,
	-- True when the ranked number can pass MAX_SCORE: the board then stores `logScore` of it.
	log: boolean?,
}

LeaderboardConfig.Boards = {
	{
		id = "stage",
		title = "Story",
		caption = "Highest story stage ever cleared.",
		unit = "Stage",
		store = "RankStageV1",
		weekly = false,
	},
	{
		id = "tower",
		title = "Tower",
		caption = "Highest Tower floor this week.",
		unit = "Floor",
		store = "RankTowerV1",
		weekly = true,
	},
	{
		id = "rebirth",
		title = "Rebirth",
		caption = "Most Rebirths.",
		unit = "",
		store = "RankRebirthV1",
		weekly = false,
	},
	{
		id = "duel",
		title = "Duels",
		caption = "Most Duel points this week.",
		unit = "",
		store = "RankDuelV1",
		weekly = true,
	},
	{
		id = "raid",
		title = "Raid",
		caption = "Most Demon Raid damage this week.",
		unit = "",
		store = "RankRaidV1",
		weekly = true,
		log = true,
	},
	{
		id = "power",
		title = "Power",
		caption = "Highest team power ever reached.",
		unit = "",
		store = "RankPowerV1",
		weekly = false,
		log = true,
	},
} :: { Board }

-- Rows shown per board.
LeaderboardConfig.TOP_COUNT = 50
-- Seconds between two reads of a board from the store (per server).
LeaderboardConfig.REFRESH_SECONDS = 120
-- Minimum seconds between two writes of one player's score on one board.
LeaderboardConfig.WRITE_SECONDS = 90
LeaderboardConfig.MAX_SCORE = 1e9
-- Score steps per power of ten on a `log` board.
LeaderboardConfig.LOG_STEPS = 1e7

-- 榜賞 Ranking prizes: when a week ends, each weekly board pays Gems by final rank. The prize is paid by the
-- server the next time the player joins (profile key `rankPrizes`), once per week.
export type PrizeTier = { maxRank: number, gems: number }
LeaderboardConfig.Prizes = {
	{ maxRank = 1, gems = 300 },
	{ maxRank = 3, gems = 200 },
	{ maxRank = 10, gems = 120 },
	{ maxRank = 50, gems = 60 },
} :: { PrizeTier }
-- Seconds after a week ends before its boards are read as final (servers are still writing last scores).
LeaderboardConfig.PRIZE_GRACE_SECONDS = 600
-- Seconds after a week ends during which its last unwritten scores may still be written. Shorter than the
-- grace period, so a board never changes once any server has read it as final.
LeaderboardConfig.LATE_WRITE_SECONDS = 300

-- The last week whose prizes this save has been paid (or checked for); 0 = never.
export type PrizeSave = { week: number }

local byId: { [string]: Board } = {}
for _, board in LeaderboardConfig.Boards do
	byId[board.id] = board
end

function LeaderboardConfig.get(id: unknown): Board?
	return if type(id) == "string" then byId[id] else nil
end

-- A whole score in 0..MAX_SCORE; anything else (nil, NaN, text) is 0.
-- Gems for finishing a week at `rank` on one weekly board; 0 outside the prize ranks.
function LeaderboardConfig.prizeGems(rank: unknown): number
	if type(rank) ~= "number" or rank ~= rank or rank < 1 or rank ~= math.floor(rank) then
		return 0
	end
	for _, tier in LeaderboardConfig.Prizes do
		if rank <= tier.maxRank then
			return tier.gems
		end
	end
	return 0
end

function LeaderboardConfig.defaultPrizeSave(): PrizeSave
	return { week = 0 }
end

-- A stamp that is not a whole week, or is later than the week `now` is in, is dropped.
function LeaderboardConfig.sanitizePrizeSave(data: unknown, now: number): PrizeSave
	local week = if type(data) == "table" then (data :: any).week else nil
	if type(week) ~= "number" or week ~= week or week < 0 or week > TowerConfig.getWeekId(now) then
		return { week = 0 }
	end
	return { week = math.floor(week) }
end

-- Whether a weekly board's `period` no longer takes scores: every week before the last one, and the last
-- one once LATE_WRITE_SECONDS of the new week have passed.
function LeaderboardConfig.periodClosed(board: Board, period: number, now: number): boolean
	if not board.weekly then
		return false
	end
	local current = TowerConfig.getWeekId(now)
	local weekStart = TowerConfig.getResetTime(now) - TowerConfig.SECONDS_PER_WEEK
	return period < current - 1
		or (period == current - 1 and math.floor(now) >= weekStart + LeaderboardConfig.LATE_WRITE_SECONDS)
end

-- Seconds until the week that just ended can be read as final; 0 once it can.
function LeaderboardConfig.prizeWait(now: number): number
	local weekStart = TowerConfig.getResetTime(now) - TowerConfig.SECONDS_PER_WEEK
	return math.max(0, weekStart + LeaderboardConfig.PRIZE_GRACE_SECONDS - math.floor(now))
end

-- The ended week this save is still to be paid for: always the one just before the current week (older
-- weeks are not paid), and only once its grace period is over. Nil when there is nothing to pay yet.
function LeaderboardConfig.payableWeek(save: PrizeSave, now: number): number?
	local lastWeek = TowerConfig.getWeekId(now) - 1
	if lastWeek < 1 or save.week >= lastWeek or LeaderboardConfig.prizeWait(now) > 0 then
		return nil
	end
	return lastWeek
end

-- "300 for rank 1, 200 for the top 3, ..."
function LeaderboardConfig.describePrizes(): string
	local parts = {}
	for _, tier in LeaderboardConfig.Prizes do
		table.insert(
			parts,
			if tier.maxRank == 1 then `{tier.gems} for rank 1` else `{tier.gems} for the top {tier.maxRank}`
		)
	end
	return table.concat(parts, ", ")
end

export type PrizePlace = { board: string, title: string, rank: number, gems: number }

-- The prize for a set of final ranks ({ [boardId]: rank }), in board order.
function LeaderboardConfig.prizeFor(ranks: { [string]: number }): (number, { PrizePlace })
	local total = 0
	local places: { PrizePlace } = {}
	for _, board in LeaderboardConfig.Boards do
		local rank = if board.weekly then ranks[board.id] else nil
		local gems = LeaderboardConfig.prizeGems(rank)
		if rank and gems > 0 then
			total += gems
			table.insert(places, { board = board.id, title = board.title, rank = rank, gems = gems })
		end
	end
	return total, places
end

function LeaderboardConfig.sanitizeScore(value: unknown): number
	if type(value) ~= "number" or value ~= value then
		return 0
	end
	return math.clamp(math.floor(value), 0, LeaderboardConfig.MAX_SCORE)
end

-- The period a score belongs to: the Tower week for a weekly board, 0 for a permanent one.
function LeaderboardConfig.period(board: Board, now: number): number
	return if board.weekly then TowerConfig.getWeekId(now) else 0
end

function LeaderboardConfig.storeName(board: Board, period: number): string
	return if board.weekly then `{board.store}_W{period}` else board.store
end

-- os.time() at which a weekly board starts over; nil for a permanent board.
function LeaderboardConfig.resetsAt(board: Board, now: number): number?
	return if board.weekly then TowerConfig.getResetTime(now) else nil
end

-- The score a `log` board stores for a ranked number: it rises with the number and stays under MAX_SCORE
-- for anything a double can hold exactly. 0 for anything that is not a positive number.
function LeaderboardConfig.logScore(value: unknown): number
	if type(value) ~= "number" or value ~= value or value < 1 then
		return 0
	end
	local whole = math.min(math.floor(value), 2 ^ 53)
	return LeaderboardConfig.sanitizeScore(math.log10(1 + whole) * LeaderboardConfig.LOG_STEPS)
end

-- The ranked number behind a `log` board's score, to within the score's precision (about 1 part in 4
-- million; exact for whole numbers under a million).
function LeaderboardConfig.fromLogScore(score: number): number
	return math.max(math.round(10 ^ (LeaderboardConfig.sanitizeScore(score) / LeaderboardConfig.LOG_STEPS) - 1), 0)
end

local SUFFIXES = { "M", "B", "T", "Qa" }

-- "0", "123,456", "12.3M", "4.56B", "789T", "1.20Qa"
function LeaderboardConfig.formatCompact(value: number): string
	if value < 1e6 then
		local text = string.format("%d", math.max(value, 0))
		local grouped = string.gsub(string.reverse(text), "(%d%d%d)", "%1,")
		return (string.gsub(string.reverse(grouped), "^,", ""))
	end
	local tier = math.min(math.floor(math.log10(value) / 3) - 1, #SUFFIXES)
	local scaled = value / 1000 ^ (tier + 1)
	-- Three significant digits; a value that rounds up to 1000 moves to the next suffix.
	if scaled >= 999.5 and tier < #SUFFIXES then
		tier += 1
		scaled /= 1000
	end
	local decimals = if scaled >= 99.95 then 0 elseif scaled >= 9.995 then 1 else 2
	return string.format(`%.{decimals}f%s`, scaled, SUFFIXES[tier])
end

function LeaderboardConfig.formatScore(board: Board, score: number): string
	if board.log then
		return LeaderboardConfig.formatCompact(LeaderboardConfig.fromLogScore(score))
	end
	return if board.unit == "" then `{score}` else `{board.unit} {score}`
end

return LeaderboardConfig
