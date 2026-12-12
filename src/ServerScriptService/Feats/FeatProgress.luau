--!strict

-- Dependency-free hook other server systems call when a number a feat follows changes:
--   FeatProgress.reach(player, "tower", floor)   -- the metric is now at least `floor`
--   FeatProgress.add(player, "duel", 1)          -- the metric counts one more
-- Feats.server.luau binds the listener at startup; calls before then are dropped. The listener runs in its
-- own thread so a hook can never yield or error inside the caller.

local FeatProgress = {}

local listener: ((Player, string, number, boolean) -> ())? = nil

function FeatProgress.bind(callback: (Player, string, number, boolean) -> ())
	listener = callback
end

function FeatProgress.reach(player: Player, metric: string, value: number)
	local callback = listener
	if callback then
		task.spawn(callback, player, metric, value, false)
	end
end

function FeatProgress.add(player: Player, metric: string, amount: number)
	local callback = listener
	if callback then
		task.spawn(callback, player, metric, amount, true)
	end
end

return FeatProgress
