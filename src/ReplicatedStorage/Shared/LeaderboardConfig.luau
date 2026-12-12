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
} :: { Board }

-- Rows shown per board.
LeaderboardConfig.TOP_COUNT = 50
-- Seconds between two reads of a board from the store (per server).
LeaderboardConfig.REFRESH_SECONDS = 120
-- Minimum seconds between two writes of one player's score on one board.
LeaderboardConfig.WRITE_SECONDS = 60
LeaderboardConfig.MAX_SCORE = 1e9

local byId: { [string]: Board } = {}
for _, board in LeaderboardConfig.Boards do
	byId[board.id] = board
end

function LeaderboardConfig.get(id: unknown): Board?
	return if type(id) == "string" then byId[id] else nil
end

-- A whole score in 0..MAX_SCORE; anything else (nil, NaN, text) is 0.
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

function LeaderboardConfig.formatScore(board: Board, score: number): string
	return if board.unit == "" then `{score}` else `{board.unit} {score}`
end

return LeaderboardConfig
