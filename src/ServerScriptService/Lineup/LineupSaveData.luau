--!strict

-- Saved shape of the Heroes / Lineup system: the optional profile key `heroes`.
-- Additive and optional: profiles without it (or with invalid data) start from the default roster.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HeroRoster = require(ReplicatedStorage.HeroRoster)
local HeroUpgradeConfig = require(ReplicatedStorage.HeroUpgradeConfig)
local BeastConfig = require(ReplicatedStorage.Shared.BeastConfig)
local FormationConfig = require(ReplicatedStorage.Shared.FormationConfig)
local MeridianConfig = require(ReplicatedStorage.Shared.MeridianConfig)
local Techniques = require(ReplicatedStorage.Shared.Techniques)

export type SavedHero = {
	level: number,
	stars: number,
	gear: HeroRoster.GearLevels,
	ascension: number,
	-- 參悟 Rank of the hero's technique (Shared/Techniques); 0 = unstudied.
	mastery: number,
}

export type SaveData = {
	heroes: { [string]: SavedHero },
	shards: { [string]: number },
	teams: { { string } },
	activeTeam: number,
	reserveGold: number,
	reserveGems: number,
	archiveClaimed: { boolean },
	-- 經脈 acupoints opened (Shared/MeridianConfig).
	meridians: number,
	-- 陣法 the formation in use (Shared/FormationConfig); 0 = none.
	formation: number,
	-- 靈獸 the spirit beast that is out (Shared/BeastConfig; 0 = none) and the bond level.
	beast: number,
	beastLevel: number,
}

local EMPTY = ""
local MAX_AMOUNT = 1e15
local MAX_SHARDS = 1e6

local LineupSaveData = {}

local function readInteger(value: unknown, fallback: number, minValue: number, maxValue: number): number
	if typeof(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		return fallback
	end
	return math.floor(math.clamp(value :: number, minValue, maxValue))
end

local function readHero(raw: unknown): SavedHero?
	if typeof(raw) ~= "table" then
		return nil
	end
	local data = raw :: any
	local stars = readInteger(data.stars, 1, 1, HeroRoster.MAX_STARS)
	local ascension = HeroUpgradeConfig.clampAscension(readInteger(data.ascension, 0, 0, math.huge))
	local gear = HeroRoster.createGear()
	if typeof(data.gear) == "table" then
		for _, slot in HeroRoster.GearSlots do
			(gear :: any)[slot.id] = readInteger(data.gear[slot.id], 0, 0, HeroRoster.MAX_GEAR_LEVEL)
		end
	end
	return {
		level = readInteger(data.level, 1, 1, HeroRoster.getLevelCap(stars, ascension)),
		stars = stars,
		gear = gear,
		ascension = ascension,
		mastery = Techniques.sanitizeMastery(data.mastery),
	}
end

-- Returns sanitized save data, or nil when `raw` is missing or holds no valid heroes.
function LineupSaveData.sanitize(raw: unknown): SaveData?
	if typeof(raw) ~= "table" then
		return nil
	end
	local data = raw :: any

	local heroes: { [string]: SavedHero } = {}
	local heroCount = 0
	if typeof(data.heroes) == "table" then
		for heroId, stored in data.heroes do
			if HeroRoster.isHero(heroId) then
				local hero = readHero(stored)
				if hero then
					heroes[heroId] = hero
					heroCount += 1
				end
			end
		end
	end
	if heroCount == 0 then
		return nil
	end

	local shards: { [string]: number } = {}
	if typeof(data.shards) == "table" then
		for heroId, count in data.shards do
			local amount = readInteger(count, 0, 0, MAX_SHARDS)
			if HeroRoster.isHero(heroId) and amount > 0 then
				shards[heroId] = amount
			end
		end
	end

	-- Teams only keep owned heroes, each at most once per team.
	local teams: { { string } } = {}
	local storedTeams = if typeof(data.teams) == "table" then data.teams else {}
	for index = 1, HeroRoster.TEAM_COUNT do
		local storedTeam = if typeof(storedTeams[index]) == "table" then storedTeams[index] else {}
		local team: { string } = {}
		local seen: { [string]: boolean } = {}
		for slot = 1, HeroRoster.TEAM_SIZE do
			local heroId = storedTeam[slot]
			if typeof(heroId) == "string" and heroes[heroId] and not seen[heroId] then
				seen[heroId] = true
				team[slot] = heroId
			else
				team[slot] = EMPTY
			end
		end
		teams[index] = team
	end

	local archiveClaimed: { boolean } = {}
	local storedClaims = if typeof(data.archiveClaimed) == "table" then data.archiveClaimed else {}
	for index = 1, #HeroRoster.ArchiveMilestones do
		archiveClaimed[index] = storedClaims[index] == true
	end

	return {
		heroes = heroes,
		shards = shards,
		teams = teams,
		activeTeam = readInteger(data.activeTeam, 1, 1, HeroRoster.TEAM_COUNT),
		reserveGold = readInteger(data.reserveGold, 0, 0, MAX_AMOUNT),
		reserveGems = readInteger(data.reserveGems, 0, 0, MAX_AMOUNT),
		archiveClaimed = archiveClaimed,
		meridians = MeridianConfig.sanitize(data.meridians),
		formation = FormationConfig.sanitize(data.formation),
		beast = BeastConfig.sanitize(data.beast),
		beastLevel = BeastConfig.sanitizeLevel(data.beastLevel),
	}
end

return LineupSaveData
