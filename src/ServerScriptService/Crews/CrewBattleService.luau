--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CrewConfig = require(ReplicatedStorage.Shared.CrewConfig)
local TowerConfig = require(ReplicatedStorage.Shared.TowerConfig)
local CrewBattleRules = require(script.Parent.CrewBattleRules)
local CrewBattleRunner = require(script.Parent.CrewBattleRunner)
local CrewBattleStore = require(script.Parent.CrewBattleStore)
local CrewDefenseSnapshot = require(script.Parent.CrewDefenseSnapshot)
local CrewStore = require(script.Parent.CrewStore)

type Address = CrewBattleStore.Address
type Fixture = CrewBattleStore.Fixture
type Participant = CrewBattleStore.Participant
type Row = CrewBattleStore.Row
type MemberAuthority = CrewStore.MemberAuthority
type CrewAuthority = CrewStore.CrewAuthority
type Observation = {
	attackerMember: MemberAuthority,
	defenderMember: MemberAuthority,
	attackerCrew: CrewAuthority,
	defenderCrew: CrewAuthority,
}
type CaptureStatus = "weekMismatch" | "authorityChanged" | "ineligible" | "malformed" | "unavailable"
type Refusal = { ok: false, status: CaptureStatus | "busy", matchId: string, error: string? }
type Status = CrewBattleStore.Status | Refusal

export type Dependencies = {
	crewStore: {
		readMemberAuthority: (number) -> CrewStore.MemberAuthorityRead,
		readCrewAuthority: (string) -> CrewStore.CrewAuthorityRead,
	},
	battleStore: typeof(CrewBattleStore.new(nil :: any)),
	now: () -> number,
	guid: () -> string,
	randomSeed: (() -> number)?,
	runner: { resolve: (CrewBattleRunner.ResolveInput) -> (CrewBattleRunner.BattleResult?, string?) }?,
	maxCaptureAttempts: number?,
	warn: ((string) -> ())?,
}

local CrewBattleService = {}

local function currentWeekId(now: number): string
	return tostring(TowerConfig.getWeekId(now))
end

local function refusal(address: Address, status: CaptureStatus | "busy", reason: string?): Refusal
	return { ok = false, status = status, matchId = address.matchId, error = reason }
end

local function participant(
	member: MemberAuthority,
	crew: CrewAuthority,
	code: string,
	userId: number,
	weekId: string
): Participant?
	local crewId = CrewConfig.normalizeCode(code)
	local token = member.seatToken
	local userKey = tostring(userId)
	local seat = crew.seats[userKey]
	if
		member.userId ~= userId
		or member.hasIntent
		or crew.retired
		or member.crewId ~= crewId
		or crew.crewId ~= crewId
		or not token
		or not seat
		or seat.seatToken ~= token
	then
		return nil
	end
	local snapshot = CrewDefenseSnapshot.validate(crew.defendersByUserId[userKey])
	if
		not snapshot
		or snapshot.userId ~= userId
		or CrewConfig.normalizeCode(snapshot.crewId) ~= crewId
		or snapshot.seatToken ~= token
		or snapshot.weekId ~= weekId
		or not CrewBattleRules.isSupportedRulesVersion(snapshot.rulesVersion)
	then
		return nil
	end
	return {
		crewId = code,
		userId = userId,
		seatToken = token,
		defenseRevision = snapshot.defenseRevision,
		memberAuthorityRevision = member.authorityRevision,
		crewRevision = crew.revision,
		snapshot = snapshot,
	}
end

local function participants(observed: Observation, fixture: Fixture): (Participant?, Participant?)
	return participant(
		observed.attackerMember,
		observed.attackerCrew,
		fixture.attackerCrewId,
		fixture.attackerUserId,
		fixture.weekId
	),
		participant(
			observed.defenderMember,
			observed.defenderCrew,
			fixture.defenderCrewId,
			fixture.defenderUserId,
			fixture.weekId
		)
end

local function sameAuthority(before: Observation, after: Observation): boolean
	return before.attackerMember.authorityRevision == after.attackerMember.authorityRevision
		and before.defenderMember.authorityRevision == after.defenderMember.authorityRevision
		and before.attackerCrew.revision == after.attackerCrew.revision
		and before.defenderCrew.revision == after.defenderCrew.revision
end

local function samePublication(before: Participant, after: Participant): boolean
	return before.seatToken == after.seatToken and before.defenseRevision == after.defenseRevision
end

local function defaultSeed(): number
	return math.random(1, 2147483646)
end

function CrewBattleService.new(deps: Dependencies)
	local resolve: (CrewBattleRunner.ResolveInput) -> (CrewBattleRunner.BattleResult?, string?) = if deps.runner
		then deps.runner.resolve
		else CrewBattleRunner.resolve
	local report: (string) -> () = deps.warn or warn
	local randomSeed = deps.randomSeed or defaultSeed
	local maxCaptureAttempts = deps.maxCaptureAttempts or 3
	assert(maxCaptureAttempts >= 1 and maxCaptureAttempts % 1 == 0, "Capture attempts must be a positive integer")
	local busy: { [string]: thread } = {}
	local service = {}

	local function readAuthority(address: Address): (Observation?, Refusal?)
		local fixture = address.fixture
		local attackerMember = deps.crewStore.readMemberAuthority(fixture.attackerUserId)
		local defenderMember = deps.crewStore.readMemberAuthority(fixture.defenderUserId)
		local attackerCrew = deps.crewStore.readCrewAuthority(fixture.attackerCrewId)
		local defenderCrew = deps.crewStore.readCrewAuthority(fixture.defenderCrewId)

		local statuses: { "ok" | "missing" | "unavailable" | "malformed" } =
			{ attackerMember.status, defenderMember.status, attackerCrew.status, defenderCrew.status }
		for _, status in statuses do
			if status == "unavailable" or status == "malformed" then
				return nil, refusal(address, status, "authorityRead")
			end
			if status == "missing" then
				return nil, refusal(address, "ineligible", "missingAuthority")
			end
		end
		return {
			attackerMember = assert(attackerMember.member, "Missing attacker membership authority"),
			defenderMember = assert(defenderMember.member, "Missing defender membership authority"),
			attackerCrew = assert(attackerCrew.crew, "Missing attacker Crew authority"),
			defenderCrew = assert(defenderCrew.crew, "Missing defender Crew authority"),
		},
			nil
	end

	local function reserve(address: Address): (CrewBattleStore.Status?, Refusal?)
		local fixture = address.fixture
		for _ = 1, maxCaptureAttempts do
			if currentWeekId(deps.now()) ~= fixture.weekId then
				return nil, refusal(address, "weekMismatch")
			end
			local first, firstError = readAuthority(address)
			if currentWeekId(deps.now()) ~= fixture.weekId then
				return nil, refusal(address, "weekMismatch")
			end
			if not first then
				return nil, firstError
			end
			local firstAttacker, firstDefender = participants(first, fixture)
			if not firstAttacker or not firstDefender then
				return nil, refusal(address, "ineligible", "invalidAuthority")
			end

			local second, secondError = readAuthority(address)
			local capturedAt = deps.now()
			if currentWeekId(capturedAt) ~= fixture.weekId then
				return nil, refusal(address, "weekMismatch")
			end
			if not second then
				return nil, secondError
			end
			if not sameAuthority(first, second) then
				continue
			end
			local attacker, defender = participants(second, fixture)
			if not attacker or not defender then
				return nil, refusal(address, "ineligible", "invalidAuthority")
			end
			if samePublication(firstAttacker, attacker) and samePublication(firstDefender, defender) then
				return deps.battleStore.reserve({
					schemaVersion = CrewBattleStore.SCHEMA_VERSION,
					rulesVersion = CrewBattleRules.RULES_VERSION,
					state = "pending",
					matchId = address.matchId,
					weekId = fixture.weekId,
					lowerCrewId = address.lowerCrewId,
					higherCrewId = address.higherCrewId,
					fixture = fixture,
					reservationToken = deps.guid(),
					seed = randomSeed(),
					capturedAt = capturedAt,
					attacker = attacker,
					defender = defender,
				})
			end
		end
		return nil, refusal(address, "authorityChanged")
	end

	function service.getStatus(fixture: unknown): CrewBattleStore.Status
		local address = CrewBattleStore.address(fixture)
		if not address then
			local invalid: CrewBattleStore.Status = { ok = false, status = "invalidFixture" }
			return invalid
		end
		return deps.battleStore.readStatus(address.fixture)
	end

	function service.executeFixture(fixture: unknown): Status
		local address = CrewBattleStore.address(fixture)
		if not address then
			local invalid: CrewBattleStore.Status = { ok = false, status = "invalidFixture" }
			return invalid
		end
		local matchId = address.matchId
		local worker = busy[matchId]
		if worker and coroutine.status(worker) ~= "dead" then
			return refusal(address, "busy")
		end
		busy[matchId] = coroutine.running()
		local pending: Row?
		local function pendingError(row: Row, reason: string): CrewBattleStore.Status
			return { ok = false, status = "pending", matchId = matchId, row = row, error = reason }
		end
		local ok, response = pcall(function(): Status
			local status = deps.battleStore.readStatus(address.fixture)
			if status.status == "missing" then
				local reserved, failure = reserve(address)
				if not reserved then
					return assert(failure, "Missing capture refusal")
				end
				status = reserved
			end
			if not status.ok then
				return status
			end
			local row = status.row
			if not row or row.state == "settled" then
				if status.status == "reserved" then
					status.status = "settled"
				end
				return status
			end
			pending = row
			if not CrewBattleRules.isSupportedRulesVersion(row.rulesVersion) then
				return pendingError(row, "unsupportedRulesVersion")
			end
			local coreMatches, coreError = CrewBattleRules.checkCoreRevision()
			if not coreMatches then
				return pendingError(row, coreError or "coreRevisionMismatch")
			end
			local result, resolveError = resolve({
				attacker = row.attacker.snapshot,
				defender = row.defender.snapshot,
				seed = row.seed,
				rulesVersion = row.rulesVersion,
			})
			if not result then
				return pendingError(row, resolveError or "simulationFailed")
			end
			return deps.battleStore.settle(address, row.reservationToken, row.rulesVersion, result, deps.now())
		end)
		busy[matchId] = nil
		if ok then
			return response
		end
		report("[Crew Battles] Execution interrupted for " .. matchId .. " " .. tostring(response))
		local row = pending
		return if row
			then pendingError(row, "executionInterrupted")
			else refusal(address, "unavailable", "executionInterrupted")
	end

	return service
end

return table.freeze(CrewBattleService)
