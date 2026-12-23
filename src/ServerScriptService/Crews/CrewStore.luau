--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CrewConfig = require(ReplicatedStorage.Shared.CrewConfig)

type Intent = {
	kind: "create" | "join" | "leave",
	intentId: string,
	crewId: string,
	seatToken: string,
	startedAt: number,
	expectedGeneration: number,
	nameWordA: number?,
	nameWordB: number?,
	displayName: string?,
	admissionRevision: number?,
}
type Membership = { generation: number, crewId: string?, seatToken: string?, intent: Intent? }
type Seat = { seatToken: string, joinedAt: number, displayName: string? }
type Crew = {
	capacity: number,
	ownerUserId: number,
	nameWordA: number,
	nameWordB: number,
	revision: number,
	admissionRevision: number,
	rejectedOwnerGeneration: number?,
	retired: false,
	seats: { [string]: Seat },
}
type CrewRow = Crew | { retired: true, revision: number }

export type Backend = {
	get: (key: string) -> any,
	update: (key: string, transform: (any) -> any) -> any,
}
type Snapshot = CrewConfig.Snapshot
type Response = CrewConfig.Response

local CrewStore = {}
local UNAVAILABLE = "Crew data is temporarily unavailable. Refresh to try again."
local RETRY = "Your Crew state changed. Refresh and try again."
local EMPTY: Membership = table.freeze({ generation = 0 })

local function countSeats(crew: Crew): number
	local count = 0
	for _ in crew.seats do
		count += 1
	end
	return count
end

local function matches(row: CrewRow?, userKey: string, token: string): boolean
	if row and not row.retired then
		local seat = row.seats[userKey]
		return seat ~= nil and seat.seatToken == token
	end
	return false
end

local function snapshot(member: Membership, row: CrewRow?): Snapshot
	local view: Snapshot = { generation = member.generation }
	if member.crewId and row and not row.retired then
		local members: { CrewConfig.Member } = {}
		for userKey, seat in row.seats do
			table.insert(members, {
				userId = tonumber(userKey) :: number,
				displayName = seat.displayName or ("Player " .. userKey),
				joinedAt = seat.joinedAt,
			})
		end
		table.sort(members, function(a, b)
			if a.userId == row.ownerUserId or b.userId == row.ownerUserId then
				return a.userId == row.ownerUserId and b.userId ~= row.ownerUserId
			end
			return a.joinedAt < b.joinedAt or (a.joinedAt == b.joinedAt and a.userId < b.userId)
		end)
		view.crew = {
			name = assert(CrewConfig.formatName(row.nameWordA, row.nameWordB), "Invalid stored Crew name"),
			code = member.crewId,
			ownerUserId = row.ownerUserId,
			capacity = row.capacity,
			members = members,
		}
	end
	return view
end

local function seatFor(intent: Intent): Seat
	return { seatToken = intent.seatToken, joinedAt = intent.startedAt, displayName = intent.displayName }
end

local function applyCrew(row: CrewRow?, userKey: string, userId: number, intent: Intent, recovering: boolean): CrewRow?
	if intent.kind == "create" then
		if row then
			return row
		end
		if recovering then
			-- Fence a delayed create before releasing the user's intent.
			return { retired = true, revision = 1 }
		end
		return {
			retired = false,
			revision = 1,
			admissionRevision = 1,
			seats = { [userKey] = seatFor(intent) },
			ownerUserId = userId,
			capacity = CrewConfig.MAX_SEATS,
			nameWordA = assert(intent.nameWordA, "Missing first Crew name word"),
			nameWordB = assert(intent.nameWordB, "Missing second Crew name word"),
		}
	end
	if not row or row.retired then
		return row
	end

	local seat = row.seats[userKey]
	if intent.kind == "join" then
		if seat or row.admissionRevision ~= intent.admissionRevision then
			return row
		end
		if recovering then
			-- Cancel an uncommitted claim atomically with fencing any delayed writer.
			local nextRow = table.clone(row)
			nextRow.revision += 1
			nextRow.admissionRevision += 1
			return nextRow
		end
		if countSeats(row) >= row.capacity then
			return row
		end
		local nextRow = table.clone(row)
		nextRow.revision += 1
		nextRow.seats = table.clone(row.seats)
		nextRow.seats[userKey] = seatFor(intent)
		return nextRow
	end

	if not seat or seat.seatToken ~= intent.seatToken then
		return row
	end
	if userId == row.ownerUserId then
		if intent.expectedGeneration <= (row.rejectedOwnerGeneration or -1) then
			return row
		end
		if countSeats(row) == 1 then
			return { retired = true, revision = row.revision + 1 }
		end
		-- A refused owner departure must stay refused even if everyone else later leaves.
		local nextRow = table.clone(row)
		nextRow.revision += 1
		nextRow.rejectedOwnerGeneration = intent.expectedGeneration
		return nextRow
	end
	local nextRow = table.clone(row)
	nextRow.revision += 1
	-- Older join intents must never be able to restore a seat after it leaves.
	nextRow.admissionRevision += 1
	nextRow.seats = table.clone(row.seats)
	nextRow.seats[userKey] = nil
	return nextRow
end

function CrewStore.new(backend: Backend, now: () -> number, guid: () -> string)
	local function settle(userId: number, member: Membership, recovering: boolean): (Snapshot?, string?, string?)
		local intent = assert(member.intent, "Expected a pending Crew intent")
		local userKey = tostring(userId)
		local crewKey = "crew:" .. intent.crewId
		local row: CrewRow? = nil
		local settled = false
		if recovering then
			local readable, observed = pcall(backend.get, crewKey)
			if not readable then
				return nil, UNAVAILABLE
			end
			row = observed
			local seated = matches(row, userKey, intent.seatToken)
			settled = if intent.kind == "leave" then not seated else seated
		end
		if not settled then
			local ok, result = pcall(backend.update, crewKey, function(current: CrewRow?): CrewRow?
				return applyCrew(current, userKey, userId, intent, recovering)
			end)
			if not ok then
				return nil, UNAVAILABLE
			end
			row = result
		end
		local seated = matches(row, userKey, intent.seatToken)
		local nextMember: Membership = { generation = member.generation }
		if seated then
			nextMember.crewId = intent.crewId
			nextMember.seatToken = intent.seatToken
		end
		local finalized, final = pcall(backend.update, "member:" .. userKey, function(current: Membership?): Membership?
			if not current or current.generation ~= member.generation then
				return nil
			end
			-- Two servers can settle the same intent. The first finalization wins.
			if not current.intent then
				return current
			end
			return if current.intent.intentId == intent.intentId then nextMember else nil
		end)
		if not finalized then
			return nil, UNAVAILABLE
		end
		local finalMember: Membership? = final
		if
			not finalMember
			or finalMember.generation ~= member.generation
			or finalMember.intent
			or finalMember.crewId ~= nextMember.crewId
			or finalMember.seatToken ~= nextMember.seatToken
		then
			return nil, RETRY
		end

		local rejection: string?
		if intent.kind == "leave" then
			if seated then
				rejection = CrewConfig.OWNER_BLOCKED
			end
		elseif not seated then
			if intent.kind == "create" then
				rejection = "Crew creation did not complete. Try again."
			elseif not row or row.retired then
				rejection = "This Crew code is unavailable."
			elseif countSeats(row) >= row.capacity then
				rejection = "This Crew is full."
			else
				rejection = "Crew seats changed. Try joining again."
			end
		end
		return snapshot(finalMember, row), nil, rejection
	end

	local function readMember(userId: number): (Membership?, string?)
		local ok, row = pcall(backend.get, "member:" .. tostring(userId))
		if not ok then
			return nil, UNAVAILABLE
		end
		return row or EMPTY
	end

	local store = {}

	function store.sync(userId: number): Response
		local member, readError = readMember(userId)
		if not member then
			return { ok = false, message = readError }
		end
		if member.intent then
			local view, settleError = settle(userId, member, true)
			return { ok = view ~= nil, snapshot = view, message = settleError }
		end
		local row: CrewRow? = nil
		if member.crewId then
			local ok, result = pcall(backend.get, "crew:" .. member.crewId)
			if not ok then
				return { ok = false, message = UNAVAILABLE }
			end
			row = result
			-- A concurrent leave can remove the crew seat after our member read.
			if not member.seatToken or not matches(row, tostring(userId), member.seatToken) then
				return { ok = false, message = RETRY }
			end
		end
		return { ok = true, snapshot = snapshot(member, row) }
	end

	function store.mutate(userId: number, displayName: string, request: CrewConfig.Mutation): Response
		local member, readError = readMember(userId)
		if not member then
			return { ok = false, message = readError }
		end
		if member.intent then
			local view, settleError = settle(userId, member, true)
			return {
				ok = false,
				message = if view then "Crew state refreshed. Try again." else settleError,
				snapshot = view,
			}
		end
		if member.generation ~= request.expectedGeneration then
			return { ok = false, message = RETRY }
		end
		if request.action == "Leave" then
			if not member.crewId then
				return { ok = false, message = "You are not in a Crew." }
			end
		elseif member.crewId then
			return { ok = false, message = "You already belong to a Crew." }
		end

		local startedAt = now()
		local intentId = guid()
		local intent: Intent
		if request.action == "Create" then
			local crewId = assert(CrewConfig.normalizeCode((string.gsub(guid(), "-", ""))), "Invalid generated Crew ID")
			intent = {
				kind = "create",
				intentId = intentId,
				crewId = crewId,
				seatToken = intentId,
				startedAt = startedAt,
				expectedGeneration = member.generation,
				displayName = displayName,
				nameWordA = request.nameWordA,
				nameWordB = request.nameWordB,
			}
		elseif request.action == "Join" then
			-- Capture which admission epoch this claim can use. Other additions can proceed
			-- concurrently. Removals and canceled claims fence outstanding older admissions.
			local ok, result = pcall(backend.get, "crew:" .. request.crewCode)
			if not ok then
				return { ok = false, message = UNAVAILABLE }
			end
			local row: CrewRow? = result
			intent = {
				kind = "join",
				intentId = intentId,
				crewId = request.crewCode,
				seatToken = intentId,
				startedAt = startedAt,
				expectedGeneration = member.generation,
				displayName = displayName,
				admissionRevision = if row and not row.retired then row.admissionRevision else nil,
			}
		else
			intent = {
				kind = "leave",
				intentId = intentId,
				crewId = assert(member.crewId, "Missing Crew ID"),
				seatToken = assert(member.seatToken, "Missing Crew seat token"),
				startedAt = startedAt,
				expectedGeneration = member.generation,
			}
		end

		local pending: Membership = { generation = member.generation + 1, intent = intent }
		local ok, written = pcall(
			backend.update,
			"member:" .. tostring(userId),
			function(current: Membership?): Membership?
				local latest = current or EMPTY
				return if not latest.intent and latest.generation == intent.expectedGeneration then pending else nil
			end
		)
		if not ok then
			return { ok = false, message = UNAVAILABLE }
		end
		-- Studio's memory backend can return the old row for a canceled write.
		local saved: Membership? = written
		if
			not saved
			or not saved.intent
			or saved.generation ~= pending.generation
			or saved.intent.intentId ~= intent.intentId
		then
			return { ok = false, message = RETRY }
		end

		local view, settleError, rejection = settle(userId, pending, false)
		return { ok = view ~= nil and rejection == nil, snapshot = view, message = settleError or rejection }
	end

	return store
end

return CrewStore
