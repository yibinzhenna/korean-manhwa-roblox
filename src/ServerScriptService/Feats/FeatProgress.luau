--!strict

-- Dependency-free hook other server systems call when a number a feat follows changes:
--   FeatProgress.reach(player, "tower", floor)   -- the metric is now at least `floor`
--   FeatProgress.add(player, "duel", 1)          -- the metric counts one more
-- Feats.server.luau binds the listener at startup; calls before then are dropped. The listener runs in its
-- own thread so a hook can never yield or error inside the caller. Other services may `observe` the counted
-- metrics (`add`) the same way; the Alliance service turns them into alliance points.

local FeatProgress = {}

local listener: ((Player, string, number, boolean) -> ())? = nil
local observers: { (Player, string, number) -> () } = {}

function FeatProgress.bind(callback: (Player, string, number, boolean) -> ())
	listener = callback
end

function FeatProgress.observe(callback: (Player, string, number) -> ())
	table.insert(observers, callback)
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
	for _, observer in observers do
		task.spawn(observer, player, metric, amount)
	end
end

return FeatProgress
