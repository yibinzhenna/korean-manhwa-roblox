--!strict

-- 英雄榜 Rankings: the rules of the server side, with the Roblox services passed in (Leaderboards.server.luau
-- passes the real ones, tools/verify/leaderboards.luau fakes).
--
-- Scores only ever come from other server systems (`report`); they only go up within a period. A changed
-- score is written to the board's OrderedDataStore at most once every LeaderboardConfig.WRITE_SECONDS per
-- player and board (`flush`), and once more when the player leaves (`forget`). Each board's top rows are
-- read from the store by `refresh` and cached; `snapshot` answers a client from that cache alone, so a
-- client request never touches the store. Every store call is protected: a failure keeps the last rows.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LeaderboardConfig = require(ReplicatedStorage.Shared.LeaderboardConfig)
local LeaderboardRemotes = require(ReplicatedStorage.Shared.LeaderboardRemotes)

local LeaderboardService = {}

export type Deps = {
	-- Returns an OrderedDataStore (UpdateAsync, GetSortedAsync). May throw.
	getStore: (name: string) -> any,
	-- A user's name for a board row. May throw.
	getName: (userId: number) -> string,
	now: () -> number,
	warn: (message: string) -> (),
}

type Entry = {
	score: number,
	period: number,
	dirty: boolean,
	writtenAt: number?,
}

type TopRow = {
	userId: number,
	name: string,
	score: number,
}

type Top = {
	period: number,
	rows: { TopRow },
}

local UNKNOWN_NAME = "Wandering Cultivator"

function LeaderboardService.new(deps: Deps)
	local entries: { [number]: { [string]: Entry } } = {}
	local tops: { [string]: Top } = {}
	local names: { [number]: string } = {}
	local warned: { [string]: boolean } = {}
	-- Final ranks of an ended week, by `board:week`, then by user id. Read once per server.
	local finals: { [string]: { [number]: number } } = {}
	-- Unwritten scores of a period that has ended, set aside when the new period's first score arrives.
	local late: { { userId: number, board: LeaderboardConfig.Board, entry: Entry } } = {}
	local service = {}

	local function warnOnce(key: string, message: string)
		if not warned[key] then
			warned[key] = true
			deps.warn(message)
		end
	end

	local function nameOf(userId: number): string
		local known = names[userId]
		if known then
			return known
		end
		local ok, name = pcall(deps.getName, userId)
		if ok and type(name) == "string" and name ~= "" then
			names[userId] = name
			return name
		end
		return UNKNOWN_NAME
	end

	local function write(userId: number, board: LeaderboardConfig.Board, entry: Entry)
		local score = entry.score
		entry.writtenAt = deps.now()
		if LeaderboardConfig.periodClosed(board, entry.period, entry.writtenAt :: number) then
			-- Too late: servers may already have paid prizes from that week's final ranks.
			entry.dirty = false
			return
		end
		local ok, err = pcall(function()
			local store = deps.getStore(LeaderboardConfig.storeName(board, entry.period))
			-- Never lowers a stored score: a session that loaded an older profile must not undo a record.
			store:UpdateAsync(tostring(userId), function(stored: unknown): number
				return math.max(score, LeaderboardConfig.sanitizeScore(stored))
			end)
		end)
		if not ok then
			warnOnce(`write:{board.id}`, `[Leaderboards] writing {board.id} failed: {err}`)
		elseif entry.score == score then
			entry.dirty = false
		end
	end

	-- Raises a player's score on a board. Unknown boards and scores that are not higher are ignored.
	function service.report(userId: number, boardId: unknown, value: unknown)
		local board = LeaderboardConfig.get(boardId)
		if not board then
			return
		end
		local score = LeaderboardConfig.sanitizeScore(value)
		local period = LeaderboardConfig.period(board, deps.now())
		local mine = entries[userId]
		if not mine then
			mine = {}
			entries[userId] = mine
		end
		local existing = mine[board.id]
		if existing and existing.period ~= period and existing.dirty then
			-- The week turned before this score was written: it still belongs on last week's board.
			table.insert(late, { userId = userId, board = board, entry = existing })
		end
		local entry: Entry = if existing and existing.period == period
			then existing
			else { score = 0, period = period, dirty = false }
		mine[board.id] = entry
		if score > entry.score then
			entry.score = score
			entry.dirty = true
		end
	end

	-- The player's live score for the board's current period.
	function service.score(userId: number, board: LeaderboardConfig.Board): number
		local mine = entries[userId]
		local entry = if mine then mine[board.id] else nil
		if entry and entry.period == LeaderboardConfig.period(board, deps.now()) then
			return entry.score
		end
		return 0
	end

	-- Writes every changed score whose last write is at least WRITE_SECONDS old.
	function service.flush()
		local overdue = late
		late = {}
		for _, item in overdue do
			write(item.userId, item.board, item.entry)
			if item.entry.dirty then
				table.insert(late, item)
			end
		end
		for userId, mine in entries do
			for _, board in LeaderboardConfig.Boards do
				local entry = mine[board.id]
				local writtenAt = if entry then entry.writtenAt else nil
				if
					entry
					and entry.dirty
					and (not writtenAt or deps.now() - writtenAt >= LeaderboardConfig.WRITE_SECONDS)
				then
					write(userId, board, entry)
				end
			end
		end
	end

	-- The player left: write what is still unwritten, then drop them.
	function service.forget(userId: number)
		local mine = entries[userId]
		entries[userId] = nil
		if not mine then
			return
		end
		for _, board in LeaderboardConfig.Boards do
			local entry = mine[board.id]
			if entry and entry.dirty then
				write(userId, board, entry)
			end
		end
	end

	-- Reads every board's top rows from its store.
	function service.refresh()
		for _, board in LeaderboardConfig.Boards do
			local period = LeaderboardConfig.period(board, deps.now())
			local ok, result = pcall(function(): { TopRow }
				local store = deps.getStore(LeaderboardConfig.storeName(board, period))
				local page = store:GetSortedAsync(false, LeaderboardConfig.TOP_COUNT):GetCurrentPage()
				local rows: { TopRow } = {}
				for _, item in page do
					local userId = tonumber(item.key)
					local score = LeaderboardConfig.sanitizeScore(item.value)
					if userId and score > 0 and #rows < LeaderboardConfig.TOP_COUNT then
						table.insert(rows, { userId = userId, name = nameOf(userId), score = score })
					end
				end
				return rows
			end)
			if ok then
				tops[board.id] = { period = period, rows = result }
			else
				warnOnce(`read:{board.id}`, `[Leaderboards] reading {board.id} failed: {result}`)
			end
		end
	end

	-- The player's final rank on each weekly board for the ended week `week` ({ [boardId]: rank }; a board
	-- they did not place on is absent). Nil when a board could not be read: ask again later. Yields on the
	-- first call for a week; the caller must only ask once the week's boards are final.
	function service.finalRanks(userId: number, week: number): { [string]: number }?
		local ranks: { [string]: number } = {}
		for _, board in LeaderboardConfig.Boards do
			if not board.weekly then
				continue
			end
			local key = `{board.id}:{week}`
			local final = finals[key]
			if not final then
				local ok, result = pcall(function(): { [number]: number }
					local store = deps.getStore(LeaderboardConfig.storeName(board, week))
					local page = store:GetSortedAsync(false, LeaderboardConfig.TOP_COUNT):GetCurrentPage()
					local read: { [number]: number } = {}
					local rank = 0
					for _, item in page do
						local id = tonumber(item.key)
						if
							id
							and LeaderboardConfig.sanitizeScore(item.value) > 0
							and rank < LeaderboardConfig.TOP_COUNT
						then
							rank += 1
							read[id] = rank
						end
					end
					return read
				end)
				if not ok then
					warnOnce(`final:{board.id}`, `[Leaderboards] reading last week's {board.id} failed: {result}`)
					return nil
				end
				final = finals[key] or result
				finals[key] = final
			end
			ranks[board.id] = final[userId]
		end
		return ranks
	end

	-- What one player sees on one board. Nil for an unknown board.
	function service.snapshot(userId: number, boardId: unknown): LeaderboardRemotes.Snapshot?
		local board = LeaderboardConfig.get(boardId)
		if not board then
			return nil
		end
		local now = deps.now()
		local top = tops[board.id]
		-- Rows read before the week turned belong to last week's board.
		local current = top ~= nil and top.period == LeaderboardConfig.period(board, now)
		local rows: { LeaderboardRemotes.Row } = {}
		if top and current then
			for rank, row in top.rows do
				rows[rank] = { rank = rank, name = row.name, score = row.score, you = row.userId == userId }
			end
		end
		return {
			board = board.id,
			rows = rows,
			yourScore = service.score(userId, board),
			available = top ~= nil,
			resetsAt = LeaderboardConfig.resetsAt(board, now),
		}
	end

	return service
end

return LeaderboardService
