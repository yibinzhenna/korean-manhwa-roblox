--!strict

-- Dependency-free hook other server systems call when a deed may be news:
--   HeraldHook.announce(player, "Tower", floor)
-- Herald.server.luau binds the listener at startup and decides what is newsworthy; calls before then are
-- dropped. The listener runs in its own thread so a hook can never yield or error inside the caller.

local HeraldHook = {}

local listener: ((Player, string, string | number) -> ())? = nil

function HeraldHook.bind(callback: (Player, string, string | number) -> ())
	listener = callback
end

function HeraldHook.announce(player: Player, kind: string, detail: string | number)
	local callback = listener
	if callback then
		task.spawn(callback, player, kind, detail)
	end
end

return HeraldHook
