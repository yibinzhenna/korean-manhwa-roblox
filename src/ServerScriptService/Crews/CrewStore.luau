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
type Membership = { generation: number, authorityRevision: number?, crewId: string?, seatToken: string?, intent: Intent? }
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
	-- Stored Stage 1 snapshots. Decode each record as untrusted data.
	defendersByUserId: { [string]: unknown }?,
}
type CrewRow = Crew | { retired: true, revision: number }

export type Backend = {
	get: (key: string) -> any,
	update: (key: string, transform: (any) -> any) -> any,
}
export type MemberAuthority = {
	userId: number,
	generation: number,
	authorityRevision: number,
	crewId: string?,
	seatToken: string?,
	hasIntent: boolean,
}
export type CrewAuthority = {
	crewId: string,
	revision: number,
	retired: boolean,
	seats: { [string]: Seat },
	defendersByUserId: { [string]: unknown },
}
export type MemberAuthorityRead = { ok: boolean, status: "ok" | "unavailable" | "malformed", member: MemberAuthority? }
export type CrewAuthorityRead = {
	ok: boolean,
	status: "ok" | "missing" | "unavailable" | "malformed",
	crew: CrewAuthority?,
}
type Snapshot = CrewConfig.Snapshot
type DefenseState = "pending" | "unavailable" | "ready" | "needs-publish"
type Response = CrewConfig.Response & {
	defense: { state: DefenseState, revision: number, weekId: string?, unitCount: number?, power: number? }?,
}

local CrewStore = {}
local UNAVAILABLE = "Crew data is temporarily unavailable. Refresh to try again."
local RETRY = "Your Crew state changed. Refresh and try again."
local DEFENSE_RETRY = "Your defender changed. Refresh and try again."
local EMPTY: Membership = table.freeze({ generation = 0, authorityRevision = 0 })

local function validRevision(value: unknown): boolean
	return type(value) == "number" and value >= 0 and value <= 2 ^ 53 - 1 and value % 1 == 0
end

local function authorityRevisionOf(member: Membership): number
	local revision = member.authorityRevision
	return if revision and validRevision(revision) then revision else member.generation
end

local function nonemptyString(value: unknown): boolean
	return type(value) == "string" and #value > 0
end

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

local function defenderAt(row: CrewRow?, userKey: string): unknown
	if row and not row.retired and type(row.defendersByUserId) == "table" then
		return row.defendersByUserId[userKey]
	end
	return nil
end

local function defenseRevision(record: unknown, seatToken: string): number
	if type(record) == "table" then
		local fields = record :: { [string]: unknown }
		local revision = fields.defenseRevision
		local token = fields.seatToken
		if
			(type(token) ~= "string" or token == seatToken)
			and type(revision) == "number"
			and revision >= 0
			and revision <= 2 ^ 53 - 1
			and revision % 1 == 0
		then
			return revision
		end
	end
	return 0
end

local function copyDefenders(row: Crew, excluded: string?): { [string]: unknown }
	local defenders = {}
	if type(row.defendersByUserId) == "table" then
		for userKey in row.seats do
			if userKey ~= excluded then
				defenders[userKey] = row.defendersByUserId[userKey]
			end
		end
	end
	return defenders
end

local function weekId(timestamp: number): string
	local TowerConfig = require(ReplicatedStorage.Shared.TowerConfig)
	return tostring(TowerConfig.getWeekId(timestamp))
end

local function failed(message: string?, state: DefenseState, revision: number?): Response
	return { ok = false, message = message, defense = { state = state, revision = revision or 0 } }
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
			if row.defendersByUserId then
				nextRow.defendersByUserId = copyDefenders(row)
			end
			return nextRow
		end
		if countSeats(row) >= row.capacity then
			return row
		end
		local nextRow = table.clone(row)
		nextRow.revision += 1
		nextRow.seats = table.clone(row.seats)
		nextRow.seats[userKey] = seatFor(intent)
		if row.defendersByUserId then
			nextRow.defendersByUserId = copyDefenders(row, userKey)
		end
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
		if row.defendersByUserId then
			nextRow.defendersByUserId = copyDefenders(row)
		end
		return nextRow
	end
	local nextRow = table.clone(row)
	nextRow.revision += 1
	-- Older join intents must never be able to restore a seat after it leaves.
	nextRow.admissionRevision += 1
	nextRow.seats = table.clone(row.seats)
	nextRow.seats[userKey] = nil
	if row.defendersByUserId then
		nextRow.defendersByUserId = copyDefenders(nextRow)
	end
	return nextRow
end

function CrewStore.new(backend: Backend, now: () -> number, guid: () -> string)
	local function view(userId: number, member: Membership, row: CrewRow?, message: string?): Response
		local response: Response = { ok = message == nil, message = message, snapshot = snapshot(member, row) }
		local token = member.seatToken
		if not token or not matches(row, tostring(userId), token) then
			return response
		end
		local record = defenderAt(row, tostring(userId))
		local revision = defenseRevision(record, token)
		response.defense = { state = "needs-publish", revision = revision }
		if record == nil then
			return response
		end
		local CrewDefenseSnapshot = require(script.Parent.CrewDefenseSnapshot)
		local defender, reason = CrewDefenseSnapshot.validate(record)
		if not defender or defender.userId ~= userId or defender.crewId ~= member.crewId then
			warn("[Crews] Invalid defender:", member.crewId, userId, reason or "invalidIdentity")
		elseif defender.seatToken == token and defender.weekId == weekId(now()) then
			local summary = CrewDefenseSnapshot.summary(defender)
			response.defense = {
				state = "ready",
				revision = revision,
				weekId = summary.weekId,
				unitCount = summary.unitCount,
				power = summary.power,
			}
		end
		return response
	end

	local function settle(userId: number, member: Membership, recovering: boolean): Response
		local intent = assert(member.intent, "Expected a pending Crew intent")
		local userKey = tostring(userId)
		local crewKey = "crew:" .. intent.crewId
		local row: CrewRow? = nil
		local settled = false
		if recovering then
			local readable, observed = pcall(backend.get, crewKey)
			if not readable then
				return failed(UNAVAILABLE, "unavailable")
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
				return failed(UNAVAILABLE, "unavailable")
			end
			row = result
		end
		local seated = matches(row, userKey, intent.seatToken)
		local nextMember: Membership =
			{ generation = member.generation, authorityRevision = authorityRevisionOf(member) + 1 }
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
			return failed(UNAVAILABLE, "pending")
		end
		local finalMember: Membership? = final
		if
			not finalMember
			or finalMember.generation ~= member.generation
			or finalMember.intent
			or finalMember.crewId ~= nextMember.crewId
			or finalMember.seatToken ~= nextMember.seatToken
		then
			return failed(RETRY, "pending")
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
		return view(userId, finalMember, row, if recovering then nil else rejection)
	end

	local function readMember(userId: number): (Membership?, string?)
		local ok, row = pcall(backend.get, "member:" .. tostring(userId))
		if not ok then
			return nil, UNAVAILABLE
		end
		return row or EMPTY
	end

	local function readCrew(userId: number, crewId: string, token: string?): (CrewRow?, Response?)
		local ok, row = pcall(backend.get, "crew:" .. crewId)
		if not ok then
			return nil, failed(UNAVAILABLE, "unavailable")
		end
		-- A concurrent leave can remove the crew seat after our member read.
		if not token or not matches(row, tostring(userId), token) then
			return nil, failed(RETRY, "pending")
		end
		return row
	end

	local function confirmedView(userId: number, member: Membership, message: string?): Response
		if member.crewId then
			local row, failure = readCrew(userId, member.crewId, member.seatToken)
			return failure or view(userId, member, row, message)
		end
		return view(userId, member, nil, message)
	end

	local store = {}

	function store.readMemberAuthority(userId: number): MemberAuthorityRead
		local ok, row = pcall(backend.get, "member:" .. tostring(userId))
		if not ok then
			return { ok = false, status = "unavailable" }
		end
		local member = if row == nil then EMPTY else row
		if
			type(member) ~= "table"
			or not validRevision(member.generation)
			or (member.crewId == nil) ~= (member.seatToken == nil)
			or (member.crewId ~= nil and not CrewConfig.normalizeCode(member.crewId))
			or (member.seatToken ~= nil and not nonemptyString(member.seatToken))
			or (member.intent ~= nil and type(member.intent) ~= "table")
		then
			return { ok = false, status = "malformed" }
		end
		return {
			ok = true,
			status = "ok",
			member = {
				userId = userId,
				generation = member.generation,
				authorityRevision = authorityRevisionOf(member),
				crewId = CrewConfig.normalizeCode(member.crewId),
				seatToken = member.seatToken,
				hasIntent = member.intent ~= nil,
			},
		}
	end

	function store.readCrewAuthority(crewId: string): CrewAuthorityRead
		local code = CrewConfig.normalizeCode(crewId)
		if not code then
			return { ok = false, status = "malformed" }
		end
		local ok, row = pcall(backend.get, "crew:" .. code)
		if not ok then
			return { ok = false, status = "unavailable" }
		end
		if row == nil then
			return { ok = false, status = "missing" }
		end
		if type(row) ~= "table" or type(row.retired) ~= "boolean" or not validRevision(row.revision) then
			return { ok = false, status = "malformed" }
		end
		if not row.retired then
			if
				type(row.seats) ~= "table"
				or (row.defendersByUserId ~= nil and type(row.defendersByUserId) ~= "table")
			then
				return { ok = false, status = "malformed" }
			end
			for userKey, seat in row.seats do
				if type(userKey) ~= "string" or type(seat) ~= "table" or not nonemptyString(seat.seatToken) then
					return { ok = false, status = "malformed" }
				end
			end
		end
		return {
			ok = true,
			status = "ok",
			crew = {
				crewId = code,
				revision = row.revision,
				retired = row.retired,
				seats = if row.retired then {} else row.seats,
				defendersByUserId = if row.retired then {} else row.defendersByUserId or {},
			},
		}
	end

	function store.sync(userId: number): Response
		local member, readError = readMember(userId)
		if not member then
			return failed(readError, "unavailable")
		end
		return if member.intent then settle(userId, member, true) else confirmedView(userId, member)
	end

	function store.publishDefense(
		player: Player,
		expectedGeneration: number,
		expectedRevision: number,
		isPresent: () -> boolean
	): Response
		local userId = player.UserId
		local member, readError = readMember(userId)
		if not member then
			return failed(readError, "unavailable")
		end
		if member.intent then
			return failed(RETRY, "pending")
		end
		if member.generation ~= expectedGeneration then
			return confirmedView(userId, member, RETRY)
		end
		local crewId, token = member.crewId, member.seatToken
		if not crewId or not token then
			return view(userId, member, nil, "You are not in a Crew.")
		end
		local row, failure = readCrew(userId, crewId, token)
		if failure then
			return failure
		end
		local userKey = tostring(userId)
		if defenseRevision(defenderAt(row, userKey), token) ~= expectedRevision then
			return view(userId, member, row, DEFENSE_RETRY)
		end
		if not isPresent() then
			return failed(RETRY, "pending")
		end

		local CrewDefenseSnapshot = require(script.Parent.CrewDefenseSnapshot)
		local capturedAt = now()
		local candidate = CrewDefenseSnapshot.capture(player, {
			weekId = weekId(capturedAt),
			crewId = crewId,
			seatToken = token,
			defenseRevision = expectedRevision + 1,
			operationId = guid(),
			capturedAt = capturedAt,
		})
		local function changed(latest: Membership): boolean
			return latest.intent ~= nil
				or latest.generation ~= expectedGeneration
				or latest.crewId ~= crewId
				or latest.seatToken ~= token
		end

		local latest, checkError = readMember(userId)
		if not latest then
			return failed(checkError, "unavailable")
		end
		if not isPresent() or changed(latest) then
			return failed(RETRY, "pending")
		end
		if not candidate then
			local observed, readFailure = readCrew(userId, crewId, token)
			if readFailure then
				return readFailure
			end
			local revision = defenseRevision(defenderAt(observed, userKey), token)
			local response = failed("Your active lineup is unavailable. Refresh to try again.", "unavailable", revision)
			response.snapshot = snapshot(latest, observed)
			return response
		end

		local function sameOperation(record: unknown): boolean
			return type(record) == "table" and (record :: { [string]: unknown }).operationId == candidate.operationId
		end

		local ok, written = pcall(backend.update, "crew:" .. crewId, function(current: CrewRow?): CrewRow?
			if not current or current.retired or not matches(current, userKey, token) then
				return nil
			end
			local previous = defenderAt(current, userKey)
			if sameOperation(previous) or defenseRevision(previous, token) ~= expectedRevision then
				return nil
			end
			local plain = table.clone(candidate)
			plain.fighters = {}
			for index, fighter in candidate.fighters do
				plain.fighters[index] = { template = table.clone(fighter.template), level = fighter.level }
			end
			local nextRow = table.clone(current)
			local defenders = copyDefenders(current)
			defenders[userKey] = plain
			nextRow.defendersByUserId = defenders
			nextRow.revision += 1
			return nextRow
		end)

		-- A canceled update or lost acknowledgment needs an uncached read. The
		-- stored operation ID and revision tell us whether this capture committed.
		local finalRow: CrewRow? = if ok then written else nil
		if not matches(finalRow, userKey, token) then
			local observed, readFailure = readCrew(userId, crewId, token)
			if readFailure then
				return readFailure
			end
			finalRow = observed
		end
		local finalMember, finalError = readMember(userId)
		if not finalMember then
			return failed(finalError, "unavailable")
		end
		if not isPresent() or changed(finalMember) then
			return failed(RETRY, "pending")
		end
		local saved = defenderAt(finalRow, userKey)
		local committed = sameOperation(saved) and defenseRevision(saved, token) == candidate.defenseRevision
		return view(userId, finalMember, finalRow, if committed then nil else if ok then DEFENSE_RETRY else UNAVAILABLE)
	end

	function store.mutate(userId: number, displayName: string, request: CrewConfig.Mutation): Response
		local member, readError = readMember(userId)
		if not member then
			return failed(readError, "unavailable")
		end
		if member.intent then
			local response = settle(userId, member, true)
			response.ok = false
			response.message = response.message or "Crew state refreshed. Try again."
			return response
		end
		if member.generation ~= request.expectedGeneration then
			return confirmedView(userId, member, RETRY)
		end
		if request.action == "Leave" then
			if not member.crewId then
				return { ok = false, message = "You are not in a Crew." }
			end
		elseif member.crewId then
			return confirmedView(userId, member, "You already belong to a Crew.")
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

		local revision = authorityRevisionOf(member)
		local pending: Membership =
			{ generation = member.generation + 1, authorityRevision = revision + 1, intent = intent }
		local ok, written = pcall(
			backend.update,
			"member:" .. tostring(userId),
			function(current: Membership?): Membership?
				local latest = current or EMPTY
				return if not latest.intent
						and latest.generation == intent.expectedGeneration
						and authorityRevisionOf(latest) == revision
					then pending
					else nil
			end
		)
		if not ok then
			return failed(UNAVAILABLE, "pending")
		end
		-- Studio's memory backend can return the old row for a canceled write.
		local saved: Membership? = written
		if
			not saved
			or not saved.intent
			or saved.generation ~= pending.generation
			or saved.intent.intentId ~= intent.intentId
		then
			return failed(RETRY, "pending")
		end

		return settle(userId, pending, false)
	end

	return store
end

return CrewStore
