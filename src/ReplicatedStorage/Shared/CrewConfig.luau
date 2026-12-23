--!strict

local CrewConfig = {
	MAX_SEATS = 20,
	DATASTORE_NAME = "CrewsV1",
	STUDIO_DATASTORE_NAME = "CrewsV1_Studio",
	WORD_A = table.freeze({ "Afterdark", "Blackout", "Crimson", "Glass", "Midnight", "Neon", "Silver", "Wild" }),
	WORD_B = table.freeze({ "Circuit", "District", "Echo", "Front", "Guard", "Horizon", "Signal", "Vanguard" }),
	OWNER_BLOCKED = "Owner cannot leave while other members are in the Crew.",
}

export type Mutation =
	{ action: "Create", nameWordA: number, nameWordB: number, expectedGeneration: number }
	| { action: "Join", crewCode: string, expectedGeneration: number }
	| { action: "Leave", expectedGeneration: number }

export type Member = { userId: number, displayName: string, joinedAt: number }

export type Crew = {
	name: string,
	code: string,
	ownerUserId: number,
	capacity: number,
	members: { Member },
}

export type Snapshot = { generation: number, crew: Crew? }
export type Response = { ok: boolean, message: string?, snapshot: Snapshot? }

local function validIndex(value: unknown, count: number): boolean
	return type(value) == "number" and value >= 1 and value <= count and value % 1 == 0
end

function CrewConfig.validNameWords(wordA: unknown, wordB: unknown): boolean
	return validIndex(wordA, #CrewConfig.WORD_A) and validIndex(wordB, #CrewConfig.WORD_B)
end

function CrewConfig.formatName(wordA: number, wordB: number): string?
	if not CrewConfig.validNameWords(wordA, wordB) then
		return nil
	end
	return CrewConfig.WORD_A[wordA] .. " " .. CrewConfig.WORD_B[wordB]
end

-- A 32-character uppercase GUID without separators fits within the DataStore key limit.
function CrewConfig.isCrewCode(value: unknown): boolean
	return type(value) == "string" and #value == 32 and string.match(value, "^[0-9A-F]+$") ~= nil
end

function CrewConfig.normalizeCode(value: unknown): string?
	if type(value) ~= "string" or #value ~= 32 then
		return nil
	end
	local code = string.upper(value)
	return if CrewConfig.isCrewCode(code) then code else nil
end

function CrewConfig.validGeneration(value: unknown): boolean
	return type(value) == "number" and value >= 0 and value < 2 ^ 53 - 1 and value % 1 == 0
end

return table.freeze(CrewConfig)
