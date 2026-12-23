--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CrewConfig = require(ReplicatedStorage.Shared.CrewConfig)
local CrewBattleRules = require(script.Parent.CrewBattleRules)
local CrewBattleRunner = require(script.Parent.CrewBattleRunner)
local CrewDefenseSnapshot = require(script.Parent.CrewDefenseSnapshot)

export type Backend = {
	get: (scope: string, key: string) -> any,
	update: (scope: string, key: string, transform: (any) -> any) -> any,
}
export type Fixture = {
	weekId: string,
	attackerCrewId: string,
	defenderCrewId: string,
	attackerUserId: number,
	defenderUserId: number,
}
export type Address = {
	scope: string,
	key: string,
	matchId: string,
	lowerCrewId: string,
	higherCrewId: string,
	fixture: Fixture,
}
export type Participant = {
	crewId: string,
	userId: number,
	seatToken: string,
	defenseRevision: number,
	memberAuthorityRevision: number,
	crewRevision: number,
	snapshot: CrewDefenseSnapshot.Snapshot,
}
type BattleResult = CrewBattleRunner.BattleResult
export type Row = {
	schemaVersion: number,
	rulesVersion: number,
	state: "pending" | "settled",
	matchId: string,
	weekId: string,
	lowerCrewId: string,
	higherCrewId: string,
	fixture: Fixture,
	reservationToken: string,
	seed: number,
	capturedAt: number,
	attacker: Participant,
	defender: Participant,
	result: BattleResult?,
	settledAt: number?,
}
export type Status = {
	ok: boolean,
	status: "invalidFixture"
		| "missing"
		| "pending"
		| "reserved"
		| "settled"
		| "conflict"
		| "malformed"
		| "unavailable",
	matchId: string?,
	row: Row?,
	result: BattleResult?,
	invariantConflict: boolean?,
	error: string?,
}

local CrewBattleStore = {
	DATASTORE_NAME = "CrewBattlesV1",
	STUDIO_DATASTORE_NAME = "CrewBattlesV1_Studio",
	SCHEMA_VERSION = 1,
}

local function integer(value: unknown, minimum: number): boolean
	return type(value) == "number" and value >= minimum and value <= 2 ^ 53 - 1 and value % 1 == 0
end

local function record(value: any): boolean
	return type(value) == "table" and getmetatable(value) == nil
end

function CrewBattleStore.address(fixture: unknown): Address?
	if not record(fixture) then
		return nil
	end
	local input = fixture :: Fixture
	local weekId = input.weekId
	local attacker = CrewConfig.normalizeCode(input.attackerCrewId)
	local defender = CrewConfig.normalizeCode(input.defenderCrewId)
	if
		type(weekId) ~= "string"
		or not string.match(weekId, "^%d+$")
		or not attacker
		or not defender
		or attacker == defender
		or not integer(input.attackerUserId, 1)
		or not integer(input.defenderUserId, 1)
		or input.attackerUserId == input.defenderUserId
	then
		return nil
	end
	attacker, defender = string.lower(attacker), string.lower(defender)
	local lower = if attacker < defender then attacker else defender
	local higher = if attacker < defender then defender else attacker
	local scope = "w" .. weekId .. "_" .. lower
	return {
		scope = scope,
		key = higher,
		matchId = scope .. ":" .. higher,
		lowerCrewId = lower,
		higherCrewId = higher,
		fixture = {
			weekId = weekId,
			attackerCrewId = attacker,
			defenderCrewId = defender,
			attackerUserId = input.attackerUserId,
			defenderUserId = input.defenderUserId,
		},
	}
end

local function sameFixture(a: Fixture, b: Fixture): boolean
	return a.weekId == b.weekId
		and a.attackerCrewId == b.attackerCrewId
		and a.defenderCrewId == b.defenderCrewId
		and a.attackerUserId == b.attackerUserId
		and a.defenderUserId == b.defenderUserId
end

local function decodeParticipant(
	raw: any,
	crewId: string,
	userId: number,
	weekId: string,
	rulesVersion: number
): Participant?
	if
		not record(raw)
		or raw.crewId ~= crewId
		or raw.userId ~= userId
		or not integer(raw.defenseRevision, 0)
		or not integer(raw.memberAuthorityRevision, 0)
		or not integer(raw.crewRevision, 0)
	then
		return nil
	end
	local snapshot = CrewDefenseSnapshot.validate(raw.snapshot)
	local snapshotCode = snapshot and CrewConfig.normalizeCode(snapshot.crewId)
	if
		not snapshot
		or not snapshotCode
		or string.lower(snapshotCode) ~= crewId
		or snapshot.userId ~= userId
		or snapshot.weekId ~= weekId
		or snapshot.seatToken ~= raw.seatToken
		or snapshot.defenseRevision ~= raw.defenseRevision
		or (CrewBattleRules.isSupportedRulesVersion(rulesVersion) and snapshot.rulesVersion ~= rulesVersion)
	then
		return nil
	end
	return {
		crewId = crewId,
		userId = userId,
		seatToken = snapshot.seatToken,
		defenseRevision = snapshot.defenseRevision,
		memberAuthorityRevision = raw.memberAuthorityRevision,
		crewRevision = raw.crewRevision,
		snapshot = snapshot,
	}
end

local function decodeResult(raw: any, rulesVersion: number): BattleResult?
	if
		not record(raw)
		or raw.rulesVersion ~= rulesVersion
		or not integer(raw.rounds, 1)
		or not integer(raw.attackerHp, 0)
		or not integer(raw.defenderHp, 0)
	then
		return nil
	end
	if CrewBattleRules.isSupportedRulesVersion(rulesVersion) and raw.rounds > CrewBattleRules.MAX_ROUNDS then
		return nil
	end
	local outcome, reason = raw.outcome, raw.reason
	local attackerAlive, defenderAlive = raw.attackerHp > 0, raw.defenderHp > 0
	local valid = if reason == "elimination"
		then (outcome == "attackerWin" and attackerAlive and not defenderAlive)
			or (outcome == "defenderWin" and defenderAlive and not attackerAlive)
		elseif reason == "doubleKO" then outcome == "draw" and not attackerAlive and not defenderAlive
		elseif reason == "roundCap" then outcome == "draw"
			and attackerAlive
			and defenderAlive
			and (not CrewBattleRules.isSupportedRulesVersion(rulesVersion) or raw.rounds == CrewBattleRules.MAX_ROUNDS)
		else false
	if not valid then
		return nil
	end
	return {
		outcome = outcome,
		reason = reason,
		rounds = raw.rounds,
		attackerHp = raw.attackerHp,
		defenderHp = raw.defenderHp,
		rulesVersion = rulesVersion,
	}
end

local function decodeRow(raw: any, address: Address): Row?
	if
		not record(raw)
		or raw.schemaVersion ~= CrewBattleStore.SCHEMA_VERSION
		or (raw.state ~= "pending" and raw.state ~= "settled")
		or not integer(raw.rulesVersion, 1)
		or type(raw.reservationToken) ~= "string"
		or #raw.reservationToken == 0
		or not CrewBattleRules.isValidSeed(raw.seed)
		or not integer(raw.capturedAt, 0)
		or raw.matchId ~= address.matchId
		or raw.weekId ~= address.fixture.weekId
		or raw.lowerCrewId ~= address.lowerCrewId
		or raw.higherCrewId ~= address.higherCrewId
	then
		return nil
	end
	local storedAddress = CrewBattleStore.address(raw.fixture)
	if
		not storedAddress
		or storedAddress.matchId ~= address.matchId
		or not sameFixture(raw.fixture, storedAddress.fixture)
	then
		return nil
	end
	local fixture = storedAddress.fixture
	local attacker = decodeParticipant(
		raw.attacker,
		fixture.attackerCrewId,
		fixture.attackerUserId,
		fixture.weekId,
		raw.rulesVersion
	)
	local defender = decodeParticipant(
		raw.defender,
		fixture.defenderCrewId,
		fixture.defenderUserId,
		fixture.weekId,
		raw.rulesVersion
	)
	if not attacker or not defender then
		return nil
	end
	local result: BattleResult?
	if raw.state == "settled" then
		result = decodeResult(raw.result, raw.rulesVersion)
		if not result or not integer(raw.settledAt, 0) then
			return nil
		end
	elseif raw.result ~= nil or raw.settledAt ~= nil then
		return nil
	end
	return {
		schemaVersion = raw.schemaVersion,
		rulesVersion = raw.rulesVersion,
		state = raw.state,
		matchId = address.matchId,
		weekId = fixture.weekId,
		lowerCrewId = address.lowerCrewId,
		higherCrewId = address.higherCrewId,
		fixture = fixture,
		reservationToken = raw.reservationToken,
		seed = raw.seed,
		capturedAt = raw.capturedAt,
		attacker = attacker,
		defender = defender,
		result = result,
		settledAt = raw.settledAt,
	}
end

local function classify(address: Address, readable: boolean, raw: any): Status
	if not readable then
		return { ok = false, status = "unavailable", matchId = address.matchId }
	end
	if raw == nil then
		return { ok = false, status = "missing", matchId = address.matchId }
	end
	local row = decodeRow(raw, address)
	if not row then
		return { ok = false, status = "malformed", matchId = address.matchId }
	end
	if not sameFixture(row.fixture, address.fixture) then
		return { ok = false, status = "conflict", matchId = address.matchId }
	end
	return { ok = true, status = row.state, matchId = address.matchId, row = row, result = row.result }
end

local function sameResult(a: BattleResult, b: BattleResult): boolean
	return a.outcome == b.outcome
		and a.reason == b.reason
		and a.rounds == b.rounds
		and a.attackerHp == b.attackerHp
		and a.defenderHp == b.defenderHp
		and a.rulesVersion == b.rulesVersion
end

function CrewBattleStore.robloxBackend(dataStoreService: DataStoreService, storeName: string): Backend
	local readOptions = Instance.new("DataStoreGetOptions")
	readOptions.UseCache = false
	return {
		get = function(scope, key)
			return dataStoreService:GetDataStore(storeName, scope):GetAsync(key, readOptions)
		end,
		update = function(scope, key, transform)
			return dataStoreService:GetDataStore(storeName, scope):UpdateAsync(key, transform)
		end,
	}
end

function CrewBattleStore.new(backend: Backend, logWarning: ((string) -> ())?)
	local store = {}
	local report: (string) -> () = logWarning or warn

	local function read(address: Address): Status
		local ok, raw = pcall(backend.get, address.scope, address.key)
		return classify(address, ok, raw)
	end

	function store.readStatus(fixture: unknown): Status
		local address = CrewBattleStore.address(fixture)
		return if address then read(address) else { ok = false, status = "invalidFixture" }
	end

	function store.reserve(candidate: Row): Status
		local address = CrewBattleStore.address(candidate.fixture)
		if not address then
			return { ok = false, status = "invalidFixture" }
		end
		local pending = decodeRow(candidate, address)
		if
			not pending
			or pending.state ~= "pending"
			or not CrewBattleRules.isSupportedRulesVersion(pending.rulesVersion)
		then
			return { ok = false, status = "malformed", matchId = address.matchId }
		end

		local ok, raw = pcall(backend.update, address.scope, address.key, function(current)
			return if current == nil then pending else nil
		end)
		local status = if ok and raw ~= nil then classify(address, true, raw) else read(address)
		if status.ok then
			status.status = "reserved"
		elseif status.status == "missing" then
			status.status = "unavailable"
		end
		return status
	end

	function store.settle(
		address: Address,
		reservationToken: string,
		rulesVersion: number,
		result: BattleResult,
		settledAt: number
	): Status
		local outcome = decodeResult(result, rulesVersion)
		if not outcome or not integer(settledAt, 0) then
			return { ok = false, status = "malformed", matchId = address.matchId }
		end

		local ok, raw = pcall(backend.update, address.scope, address.key, function(current: any): any
			if
				not record(current)
				or current.state ~= "pending"
				or current.reservationToken ~= reservationToken
				or current.rulesVersion ~= rulesVersion
			then
				return nil
			end
			local row = decodeRow(current, address)
			if not row or not sameFixture(row.fixture, address.fixture) then
				return nil
			end
			local settled = table.clone(current)
			settled.state = "settled"
			settled.result = outcome
			settled.settledAt = settledAt
			return settled
		end)
		local status = if ok and raw ~= nil then classify(address, true, raw) else read(address)
		if status.result then
			if not sameResult(status.result, outcome) then
				status.invariantConflict = true
				report("[Crew Battles] Settlement invariant failed for " .. address.matchId)
			end
		elseif status.row then
			local row = status.row
			status.ok = false
			status.status = if row.reservationToken == reservationToken and row.rulesVersion == rulesVersion
				then "unavailable"
				else "conflict"
		elseif not ok and status.status == "missing" then
			status.status = "unavailable"
		end
		return status
	end

	return store
end

return table.freeze(CrewBattleStore)
