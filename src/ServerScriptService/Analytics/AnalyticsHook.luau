--!strict

-- Dependency-free hook other server systems call when something worth counting happens:
--   AnalyticsHook.record(player, "Rebirth", count)
-- Analytics.server.luau binds the listener at startup; records before then are dropped. The listener runs in
-- its own thread so a hook can never yield or error inside the caller.

local AnalyticsHook = {}

local listener: ((Player, string, number) -> ())? = nil

function AnalyticsHook.bind(callback: (Player, string, number) -> ())
	listener = callback
end

function AnalyticsHook.record(player: Player, eventName: string, value: number?)
	local callback = listener
	if callback then
		task.spawn(callback, player, eventName, value or 1)
	end
end

function AnalyticsHook.recordBountyProgress(player: Player, kind: unknown)
	if kind == "spoils" then
		AnalyticsHook.record(player, "FirstIdleSpoilsClaim", 1)
	end
end

return AnalyticsHook
