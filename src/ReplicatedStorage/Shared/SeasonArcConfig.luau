--!strict

local SeasonArcConfig = {}

SeasonArcConfig.ACTIVE_ATTRIBUTE = "ActiveSeasonArc"
SeasonArcConfig.REFRESH_SECONDS = 60
SeasonArcConfig.LEASE_SECONDS = 120

export type Arc = { arcId: string, title: string, worldIds: { string } }
export type Run = { runId: string, arcId: string, startsAt: number, endsAt: number }
export type Registry = { arcs: { [string]: Arc }, runs: { [string]: Run } }
export type Control = { revision: number, runId: string? }
export type ReadState = {
	control: Control?,
	conflicted: boolean?,
	freshUntil: number?,
	utcDeadline: number?,
}
export type Active = { runId: string, endsAt: number, leaseUntil: number }

-- Only campaign worlds supported by this spotlight. The verifier checks these against the campaign catalog.
SeasonArcConfig.WorldNames = table.freeze({
	world_lookism = "Lookism",
	world_eleceed = "Eleceed",
}) :: { [string]: string }

local function integer(value: unknown): boolean
	return type(value) == "number" and math.abs(value) < math.huge and value % 1 == 0
end

local function validId(id: unknown): boolean
	return type(id) == "string" and string.match(id, "^[a-z][a-z0-9_]*$") ~= nil
end

-- Validate the source lists before indexing, so duplicate IDs cannot silently overwrite a published run.
function SeasonArcConfig.validateRegistry(arcs: { Arc }, runs: { Run }): Registry?
	local byArc: { [string]: Arc } = {}
	local byRun: { [string]: Run } = {}
	for _, arc in arcs do
		if not validId(arc.arcId) or byArc[arc.arcId] or arc.title == "" or #arc.worldIds == 0 then
			return nil
		end
		local seen: { [string]: boolean } = {}
		for _, worldId in arc.worldIds do
			if seen[worldId] or not SeasonArcConfig.WorldNames[worldId] then
				return nil
			end
			seen[worldId] = true
		end
		byArc[arc.arcId] = table.freeze({
			arcId = arc.arcId,
			title = arc.title,
			worldIds = table.freeze(table.clone(arc.worldIds)),
		})
	end
	for _, run in runs do
		if
			not validId(run.runId)
			or byRun[run.runId]
			or not byArc[run.arcId]
			or not integer(run.startsAt)
			or not integer(run.endsAt)
			or run.startsAt >= run.endsAt
		then
			return nil
		end
		for _, other in byRun do
			if run.startsAt < other.endsAt and other.startsAt < run.endsAt then
				return nil
			end
		end
		byRun[run.runId] = table.freeze(table.clone(run))
	end
	return table.freeze({ arcs = table.freeze(byArc), runs = table.freeze(byRun) })
end

-- Historical test fixture. Live dates and activation require owner approval.
-- Keep published IDs and dates fixed. Any replacement or return after retirement needs a new run ID.
SeasonArcConfig.Registry = assert(SeasonArcConfig.validateRegistry({
	{ arcId = "seoul_crossing", title = "Seoul Crossing", worldIds = { "world_lookism", "world_eleceed" } },
}, {
	{ runId = "seoul_crossing_r1", arcId = "seoul_crossing", startsAt = 946684800, endsAt = 946688400 },
}))

function SeasonArcConfig.getRun(registry: Registry, runId: string): Run?
	return registry.runs[runId]
end

local function readRevision(raw: unknown): number?
	if type(raw) == "table" then
		local revision = (raw :: { [string]: unknown }).revision
		if type(revision) == "number" and integer(revision) and revision > 0 then
			return revision
		end
	end
	return nil
end

function SeasonArcConfig.validateControl(registry: Registry, raw: unknown): Control?
	local revision = readRevision(raw)
	if revision and type(raw) == "table" then
		local record = raw :: { [string]: unknown }
		local runId = record.runId
		for key in record do
			if key ~= "revision" and key ~= "runId" then
				return nil
			end
		end
		if runId == nil then
			return { revision = revision }
		elseif type(runId) == "string" and SeasonArcConfig.getRun(registry, runId) then
			return { revision = revision, runId = runId }
		end
	end
	return nil
end

function SeasonArcConfig.select(registry: Registry, control: Control?, now: number): Run?
	local runId = if control then control.runId else nil
	local run = if runId then SeasonArcConfig.getRun(registry, runId) else nil
	return if run and run.startsAt <= now and now < run.endsAt then run else nil
end

-- Reduce a successful store read. Failed or pending fetches leave state alone and cannot renew the lease.
function SeasonArcConfig.acceptRead(
	registry: Registry,
	state: ReadState,
	raw: unknown,
	now: number,
	readClock: number
): ReadState
	local previous = state.control
	local revision = readRevision(raw)
	local runId = if type(raw) == "table" then (raw :: { [string]: unknown }).runId else nil
	if previous and revision then
		if revision < previous.revision then
			return state
		elseif revision == previous.revision then
			if state.conflicted or runId ~= previous.runId then
				return { control = previous, conflicted = true }
			end
		end
	end

	local control = SeasonArcConfig.validateControl(registry, raw)
	if not control then
		-- Remember revisioned selections from newer builds so a stale response cannot revive an older run.
		if revision and type(runId) == "string" and validId(runId) then
			return { control = { revision = revision, runId = runId }, conflicted = state.conflicted }
		end
		return { control = previous, conflicted = state.conflicted }
	end
	return {
		control = control,
		freshUntil = readClock + SeasonArcConfig.LEASE_SECONDS,
		utcDeadline = now + SeasonArcConfig.LEASE_SECONDS,
	}
end

function SeasonArcConfig.active(registry: Registry, state: ReadState, now: number, readClock: number): Active?
	local freshUntil, utcDeadline = state.freshUntil, state.utcDeadline
	if state.conflicted or not freshUntil or not utcDeadline or readClock >= freshUntil or now >= utcDeadline then
		return nil
	end
	local run = SeasonArcConfig.select(registry, state.control, now)
	return if run
		then { runId = run.runId, endsAt = run.endsAt, leaseUntil = math.min(run.endsAt, utcDeadline) }
		else nil
end

-- Attribute format is runId|endsAt|leaseUntil (integer UTC seconds), or an empty string for no active run.
function SeasonArcConfig.encode(active: Active?): string
	return if active then string.format("%s|%.0f|%.0f", active.runId, active.endsAt, active.leaseUntil) else ""
end

function SeasonArcConfig.decode(registry: Registry, raw: unknown): Active?
	if type(raw) ~= "string" then
		return nil
	end
	local runId, endText, leaseText = string.match(raw, "^([a-z][a-z0-9_]*)|(-?%d+)|(-?%d+)$")
	local run = if runId then SeasonArcConfig.getRun(registry, runId) else nil
	local endsAt, leaseUntil = tonumber(endText), tonumber(leaseText)
	if not run or endsAt ~= run.endsAt or not leaseUntil or not integer(leaseUntil) then
		return nil
	end
	if leaseUntil <= run.startsAt or leaseUntil > run.endsAt then
		return nil
	end
	return { runId = run.runId, endsAt = run.endsAt, leaseUntil = leaseUntil }
end

return table.freeze(SeasonArcConfig)
