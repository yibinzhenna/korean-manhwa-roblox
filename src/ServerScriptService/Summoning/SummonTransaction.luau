--!strict

local SummonTransaction = {}

export type Session = { revision: number, busy: boolean, closed: boolean }
export type Request = { heroId: string, shards: number }
export type Grant = { heroId: string, isNew: boolean, shardsGained: number, shardsOwned: number, stars: number }
type Prepare = (Player, { Request }) -> ((() -> ())?, { Grant }?)

local prepare: Prepare? = nil

function SummonTransaction.registerGrant(handler: Prepare)
	assert(prepare == nil, "Hall lineup grant already registered")
	prepare = handler
end

function SummonTransaction.newSession(): Session
	return { revision = 0, busy = false, closed = false }
end

function SummonTransaction.close(session: Session)
	session.closed = true
end

-- The adapter stages without touching live state. Commit callbacks must only update in-memory state
-- without yielding or raising; publication is deferred. Profile writers then see either both changes or neither.
function SummonTransaction.execute(
	session: Session,
	player: Player,
	revision: unknown,
	requests: { Request },
	settle: () -> boolean
): ({ Grant }?, string?)
	if session.closed or session.busy then
		return nil, "busy"
	end
	if revision ~= nil and revision ~= session.revision then
		return nil, "stale"
	end
	local handler = prepare
	if not handler then
		return nil, "unavailable"
	end
	session.busy = true
	local ok, commit, grants = pcall(handler, player, requests)
	if session.closed or not ok or not commit or not grants or #grants ~= #requests or not settle() then
		session.busy = false
		return nil, "failed"
	end
	commit()
	session.revision += 1
	session.busy = false
	return grants, nil
end

return SummonTransaction
