--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")

local BattleConfig = require(ReplicatedStorage.BattleConfig)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local HeroUpgradeConfig = require(ReplicatedStorage.HeroUpgradeConfig)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local PlayerData = require(ServerScriptService.Persistence.PlayerData)

export type Context = {
	weekId: string,
	crewId: string,
	seatToken: string,
	defenseRevision: number,
	operationId: string,
	capturedAt: number,
}

export type Fighter = { template: BattleConfig.UnitTemplate, level: number }
export type Snapshot = Context & {
	schemaVersion: number,
	rulesVersion: number,
	userId: number,
	squadLevel: number,
	fighters: { Fighter },
}

export type CaptureDependencies = {
	findBridge: () -> Instance?,
}

local CrewDefenseSnapshot = {
	SCHEMA_VERSION = 1,
	RULES_VERSION = 1,
	SQUAD_LEVEL = 1, -- Archived for schema compatibility.
}

local MAX_STRING_BYTES = 128
local MAX_SAFE_INTEGER = 2 ^ 53 - 1
local MAX_LEVEL = HeroRoster.getLevelCap(HeroRoster.MAX_STARS, HeroUpgradeConfig.MAX_ASCENSION)
local FACTIONS = { jade = true, azure = true, crimson = true, blood = true }
local WEAPONS =
	{ sword = true, spear = true, guandao = true, fan = true, bow = true, saber = true, staff = true, fists = true }
local ROLES = { support = true, guardian = true, ranged = true, striker = true }

local CONTEXT_FIELDS = {
	weekId = true,
	crewId = true,
	seatToken = true,
	defenseRevision = true,
	operationId = true,
	capturedAt = true,
}
local SNAPSHOT_FIELDS = table.clone(CONTEXT_FIELDS) :: { [string]: boolean }
SNAPSHOT_FIELDS.schemaVersion = true
SNAPSHOT_FIELDS.rulesVersion = true
SNAPSHOT_FIELDS.userId = true
SNAPSHOT_FIELDS.squadLevel = true
SNAPSHOT_FIELDS.fighters = true

local FIGHTER_FIELDS = { template = true, level = true }
local TEMPLATE_FIELDS = {
	id = true,
	name = true,
	faction = true,
	weapon = true,
	role = true,
	hp = true,
	atk = true,
	def = true,
	spd = true,
	mastery = true,
	startingEnergy = true,
}

local function hasOnlyFields(value: unknown, fields: { [string]: boolean }): boolean
	if typeof(value) ~= "table" or getmetatable(value :: any) ~= nil then
		return false
	end
	local record = value :: { [any]: unknown }
	for key in record do
		if typeof(key) ~= "string" or not fields[key] then
			return false
		end
	end
	return true
end

local function boundedString(value: unknown): boolean
	return typeof(value) == "string" and #value > 0 and #value <= MAX_STRING_BYTES and utf8.len(value) ~= nil
end

local function integer(value: unknown, minimum: number, maximum: number): boolean
	return typeof(value) == "number" and value >= minimum and value <= maximum and value % 1 == 0
end

local function validContext(data: Context): boolean
	return boundedString(data.weekId)
		and boundedString(data.crewId)
		and boundedString(data.seatToken)
		and boundedString(data.operationId)
		and integer(data.defenseRevision, 0, MAX_SAFE_INTEGER)
		and integer(data.capturedAt, 0, MAX_SAFE_INTEGER)
end

local function arraySize(value: unknown): number?
	if typeof(value) ~= "table" or getmetatable(value :: any) ~= nil then
		return nil
	end
	local array = value :: { [any]: unknown }
	local size = #array
	if size < 1 or size > BattleConfig.MAX_SQUAD then
		return nil
	end
	local count = 0
	for key in array do
		if not integer(key, 1, size) then
			return nil
		end
		count += 1
	end
	return if count == size then size else nil
end

local function validStats(hp: unknown, atk: unknown, def: unknown, spd: unknown): boolean
	local max = BattleConfig.MAX_TEMPLATE_STAT
	return integer(hp, 1, max) and integer(atk, 1, max) and integer(def, 1, max) and integer(spd, 1, max)
end

local function templateIdentity(value: unknown): string?
	if not hasOnlyFields(value, TEMPLATE_FIELDS) then
		return nil
	end
	local template = value :: BattleConfig.UnitTemplate
	if
		not boundedString(template.id)
		or not boundedString(template.name)
		or not FACTIONS[template.faction]
		or not WEAPONS[template.weapon]
		or not ROLES[template.role]
		or not validStats(template.hp, template.atk, template.def, template.spd)
		or not integer(template.mastery, 0, Techniques.MAX_MASTERY)
	then
		return nil
	end
	local energy = template.startingEnergy
	if energy ~= nil and not (typeof(energy) == "number" and energy >= 0 and energy <= Techniques.ENERGY_CAP) then
		return nil
	end
	local hero = HeroRoster.getHero(template.id)
	return if hero then hero.awakensFrom or hero.id else nil
end

local function buildSquad(fighters: { Fighter }): { BattleConfig.Unit }
	local templates: { BattleConfig.UnitTemplate } = {}
	for index, fighter in fighters do
		templates[index] = table.clone(fighter.template)
	end
	return BattleConfig.buildSquad(templates, CrewDefenseSnapshot.SQUAD_LEVEL)
end

-- Validates a stored record and returns an independent, deeply frozen copy.
function CrewDefenseSnapshot.validate(record: unknown): (Snapshot?, string?)
	if not hasOnlyFields(record, SNAPSHOT_FIELDS) then
		return nil, "invalidRecord"
	end
	local data = record :: Snapshot
	if
		data.schemaVersion ~= CrewDefenseSnapshot.SCHEMA_VERSION
		or data.rulesVersion ~= CrewDefenseSnapshot.RULES_VERSION
		or data.squadLevel ~= CrewDefenseSnapshot.SQUAD_LEVEL
		or not validContext(data)
		or not integer(data.userId, 1, MAX_SAFE_INTEGER)
	then
		return nil, "invalidMetadata"
	end
	local count = arraySize(data.fighters)
	if not count then
		return nil, "invalidSquad"
	end
	local fighters: { Fighter } = {}
	local seen: { [string]: boolean } = {}
	for index = 1, count do
		local fighter = data.fighters[index]
		if not hasOnlyFields(fighter, FIGHTER_FIELDS) or not integer(fighter.level, 1, MAX_LEVEL) then
			return nil, "invalidFighter"
		end
		local identity = templateIdentity(fighter.template)
		if not identity or seen[identity] then
			return nil, "invalidTemplate"
		end
		seen[identity] = true
		fighters[index] =
			table.freeze({ template = table.freeze(table.clone(fighter.template)), level = fighter.level })
	end

	local units = buildSquad(fighters)
	if #units ~= count then
		return nil, "invalidBattleSquad"
	end
	for _, unit in units do
		if
			not validStats(unit.hp, unit.atk, unit.def, unit.spd)
			or not integer(unit.maxHp, 1, BattleConfig.MAX_TEMPLATE_STAT)
		then
			return nil, "invalidBattleStats"
		end
	end
	local snapshot = table.clone(data)
	snapshot.fighters = table.freeze(fighters)
	return table.freeze(snapshot) :: Snapshot, nil
end

-- Reads the live lineup under the player's writable lease. The caller supplies confirmed seat context.
-- Headless tests can supply a non-yielding bridge lookup.
function CrewDefenseSnapshot.capture(player: Player, context: Context, deps: CaptureDependencies?): (Snapshot?, string?)
	if not PlayerData.hasWritableSession(player) then
		return nil, "noWritableSession"
	end
	if not hasOnlyFields(context, CONTEXT_FIELDS) or not validContext(context) then
		return nil, "invalidContext"
	end
	local record = table.clone(context) :: Snapshot
	local bridge = if deps then deps.findBridge() else ServerStorage:FindFirstChild("HeroLineupBridge")
	local getter = if bridge then bridge:FindFirstChild("GetCrewDefenseInput") else nil
	if not getter or not getter:IsA("BindableFunction") then
		return nil, "lineupUnavailable"
	end
	local ok, input = pcall(function()
		return getter:Invoke(player)
	end)
	if not PlayerData.hasWritableSession(player) then
		return nil, "noWritableSession"
	end
	if not ok or typeof(input) ~= "table" then
		return nil, "lineupUnavailable"
	end
	local count = arraySize(input.templates)
	if not count or arraySize(input.levels) ~= count then
		return nil, "invalidLineup"
	end
	local fighters: { Fighter } = {}
	for index = 1, count do
		fighters[index] = { template = input.templates[index], level = input.levels[index] }
	end
	record.schemaVersion = CrewDefenseSnapshot.SCHEMA_VERSION
	record.rulesVersion = CrewDefenseSnapshot.RULES_VERSION
	record.userId = player.UserId
	record.squadLevel = CrewDefenseSnapshot.SQUAD_LEVEL
	record.fighters = fighters
	return CrewDefenseSnapshot.validate(record)
end

-- Derives the display summary from a validated snapshot and fresh battle units.
function CrewDefenseSnapshot.summary(snapshot: Snapshot): { unitCount: number, weekId: string, power: number }
	local units = buildSquad(snapshot.fighters)
	local power = 0
	for _, unit in units do
		power += BattleConfig.unitPower(unit)
	end
	return { unitCount = #units, weekId = snapshot.weekId, power = power }
end

return table.freeze(CrewDefenseSnapshot)
