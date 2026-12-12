--!strict

-- Fire-and-forget score reports for 英雄榜 Rankings. A server system calls `report` when a ranked number
-- changes; the Leaderboards service (Leaderboards.server.luau) binds itself as the listener at startup. This
-- module requires nothing, so any service may require it without creating a dependency cycle, and a report
-- made while nothing is bound is simply dropped (the score is read from the profile on the next join).

local LeaderboardScores = {}

local listener: ((Player, string, number) -> ())? = nil

function LeaderboardScores.bind(callback: (Player, string, number) -> ())
	listener = callback
end

function LeaderboardScores.report(player: Player, boardId: string, score: number)
	local callback = listener
	if callback then
		task.spawn(callback, player, boardId, score)
	end
end

return LeaderboardScores
