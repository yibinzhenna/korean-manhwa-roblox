--!strict

-- Versioned, DataStore-serializable player profile. Every read from storage goes through
-- `ProfileSchema.migrate`, which fills missing keys with defaults and drops invalid values.
--
-- New systems add an optional top-level key without a version bump. So that a server still running an
-- older build does not erase such a key when it saves, `migrate` carries top-level keys it does not know
-- through untouched (up to MAX_CARRIED_KEYS); the build that knows the key sanitizes it on its next load.
-- This covers whole keys only: a new field inside a key this build sanitizes is still dropped by it.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AlchemyConfig = require(ReplicatedStorage.Shared.AlchemyConfig)
local ArchiveConfig = require(ReplicatedStorage.Shared.ArchiveConfig)
local BossRushConfig = require(ReplicatedStorage.Shared.BossRushConfig)
local RealmConfig = require(ReplicatedStorage.Shared.RealmConfig)
local SectTrialConfig = require(ReplicatedStorage.Shared.SectTrialConfig)
local AllianceConfig = require(ReplicatedStorage.Shared.AllianceConfig)
local PlaytimeConfig = require(ReplicatedStorage.Shared.PlaytimeConfig)
local SignInConfig = require(ReplicatedStorage.Shared.SignInConfig)
local ExpeditionConfig = require(ReplicatedStorage.Shared.ExpeditionConfig)
local RaidConfig = require(ReplicatedStorage.Shared.RaidConfig)
local DuelConfig = require(ReplicatedStorage.Shared.DuelConfig)
local FeatConfig = require(ReplicatedStorage.Shared.FeatConfig)
local BountyConfig = require(ReplicatedStorage.BountyConfig)
local Characters = require(ReplicatedStorage.Shared.Characters)
local ClientSettings = require(ReplicatedStorage.Shared.ClientSettings)
local Economy = require(ReplicatedStorage.Shared.Economy)
local Gear = require(ReplicatedStorage.Shared.Gear)
local GearConfig = require(ReplicatedStorage.GearConfig)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local OnboardingConfig = require(ReplicatedStorage.Shared.OnboardingConfig)
local Realms = require(ReplicatedStorage.Shared.Realms)
local RebirthConfig = require(ReplicatedStorage.RebirthConfig)
local LeaderboardConfig = require(ReplicatedStorage.Shared.LeaderboardConfig)
local RedeemConfig = require(ReplicatedStorage.Shared.RedeemConfig)
local SectConfig = require(ReplicatedStorage.Shared.SectConfig)
local StageConfig = require(ReplicatedStorage.StageConfig)
local StarterDraftConfig = require(ReplicatedStorage.Shared.StarterDraftConfig)
local StoryActs = require(ReplicatedStorage.Shared.StoryActs)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local SummoningConfig = require(ReplicatedStorage.Shared.SummoningConfig)
local Summons = require(ReplicatedStorage.Shared.Summons)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)
local TowerConfig = require(ReplicatedStorage.Shared.TowerConfig)

local LineupSaveData = require(script.Parent.Parent.Lineup.LineupSaveData)

export type StoryProgress = {
	prologueDone: boolean,
	clearedEpisodes: { [string]: number },
	clearedActs: { [string]: boolean },
}

export type Profile = {
	version: number,
	clientSettings: ClientSettings.Snapshot,
	qi: number,
	realm: number,
	coins: number,
	gems: number,
	spiritStones: number,
	spiritStonesPurchased: number,
	-- How many of the purchased Spirit Stones have been added to `spiritStones`. Never above the purchased
	-- total; the difference is owed and is paid on the next load (CultivationService).
	spiritStonesCredited: number,
	-- How many of the purchased Spirit Stones have been repaid as Recruitment Edicts
	-- (Economy.edictsForStones): nothing can spend the stones since the Martial Summon was retired.
	spiritStonesRefunded: number,
	refinementScrolls: number,
	-- The UTC day (Economy.dayId) of the last Daily Deal bought in the shop; 0 = never.
	shopDealDay: number,
	manuals: { [string]: number },
	characters: { [string]: number },
	story: StoryProgress,
	gear: Gear.GearLevels,
	tutorialDone: boolean,
	lastSeen: number,
	sect: SectConfig.Sect,
	alchemy: AlchemyConfig.Alchemy,
	summoning: SummoningConfig.Summoning,
	limitedSummoning: SummoningConfig.LimitedSave?,
	heroes: LineupSaveData.SaveData?,
	awakenedHeroes: { [string]: boolean },
	heroGear: GearConfig.Armory,
	stages: StageConfig.SaveData,
	storyline: StorylineConfig.Progress,
	towerCampaign: TowerCampaignConfig.Progress,
	towerCampaignBestStars: TowerCampaignConfig.BestStars,
	towerCampaignDifficultyStars: TowerCampaignConfig.DifficultyStars,
	towerCampaignDifficulties: TowerCampaignConfig.DifficultyProgress,
	bounties: BountyConfig.SaveData,
	tower: TowerConfig.SaveData,
	rebirth: RebirthConfig.SaveData,
	archive: ArchiveConfig.SaveData,
	redeem: RedeemConfig.SaveData,
	-- The last week whose ranking prizes were paid.
	rankPrizes: LeaderboardConfig.PrizeSave,
	bossRush: BossRushConfig.SaveData,
	secretRealm: RealmConfig.SaveData,
	sectTrials: SectTrialConfig.SaveData,
	alliance: AllianceConfig.SaveData,
	raid: RaidConfig.SaveData,
	playtime: PlaytimeConfig.SaveData,
	signIn: SignInConfig.SaveData,
	expedition: ExpeditionConfig.SaveData,
	duels: DuelConfig.SaveData,
	feats: FeatConfig.SaveData,
	onboardingStep: number,
	onboardingGuideVersion: number,
	starterDraft: StarterDraftConfig.SaveData,
}

local ProfileSchema = {
	VERSION = 1,
	-- Unknown top-level keys kept per profile; more than any real build gap adds.
	MAX_CARRIED_KEYS = 32,
}

-- Profile keys this build owns that `createDefault` leaves nil.
local NIL_BY_DEFAULT: { [string]: boolean } = { heroes = true, limitedSummoning = true }

local MAX_AMOUNT = 1e15
local MAX_COUNT = 1e6

local function deepCopy(value: any): any
	if typeof(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, child in value do
		copy[key] = deepCopy(child)
	end
	return copy
end

function ProfileSchema.createDefault(): Profile
	return {
		version = ProfileSchema.VERSION,
		clientSettings = table.clone(ClientSettings.DEFAULTS),
		qi = 0,
		realm = 1,
		coins = Economy.STARTING_COINS,
		gems = Economy.STARTING_GEMS,
		spiritStones = Summons.STARTER_GRANT,
		spiritStonesPurchased = 0,
		spiritStonesCredited = 0,
		spiritStonesRefunded = 0,
		refinementScrolls = 0,
		shopDealDay = 0,
		manuals = {},
		characters = {},
		story = {
			prologueDone = false,
			clearedEpisodes = {},
			clearedActs = {},
		},
		gear = Gear.createDefaultLevels(),
		tutorialDone = false,
		lastSeen = 0,
		sect = SectConfig.createDefault(),
		alchemy = AlchemyConfig.createDefault(),
		summoning = SummoningConfig.createDefault(),
		awakenedHeroes = {},
		heroGear = GearConfig.createDefault(),
		stages = StageConfig.createDefault(),
		storyline = StorylineConfig.createDefault(),
		towerCampaign = TowerCampaignConfig.createDefault(),
		towerCampaignBestStars = {},
		towerCampaignDifficultyStars = { hard = {}, nightmare = {} },
		towerCampaignDifficulties = { hard = {}, nightmare = {} },
		bounties = BountyConfig.createDefault(),
		tower = TowerConfig.defaultSave(),
		rebirth = RebirthConfig.createDefault(),
		archive = ArchiveConfig.createDefault(),
		redeem = RedeemConfig.createDefault(),
		rankPrizes = LeaderboardConfig.defaultPrizeSave(),
		bossRush = BossRushConfig.defaultSave(),
		secretRealm = RealmConfig.defaultSave(),
		sectTrials = SectTrialConfig.defaultSave(),
		alliance = AllianceConfig.defaultSave(),
		raid = RaidConfig.defaultSave(),
		playtime = PlaytimeConfig.defaultSave(),
		signIn = SignInConfig.defaultSave(),
		expedition = ExpeditionConfig.defaultSave(),
		duels = DuelConfig.defaultSave(),
		feats = FeatConfig.defaultSave(),
		onboardingStep = 0,
		onboardingGuideVersion = OnboardingConfig.VERSION,
		starterDraft = StarterDraftConfig.createDefault(),
	}
end

local function isFiniteNumber(value: any): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function readNumber(value: any, fallback: number, minValue: number, maxValue: number): number
	if not isFiniteNumber(value) then
		return fallback
	end
	return math.clamp(value, minValue, maxValue)
end

local function readInteger(value: any, fallback: number, minValue: number, maxValue: number): number
	return math.floor(readNumber(value, fallback, minValue, maxValue))
end

-- A new release starts from these defaults, including a pending Starter Draft.
-- Keep only the ledgers that prevent a historical purchase from being settled twice.
function ProfileSchema.createFreshFromArchive(archived: unknown): Profile
	local profile = ProfileSchema.createDefault()
	if typeof(archived) == "table" then
		local data = archived :: { [string]: unknown }
		profile.spiritStonesPurchased = readInteger(data.spiritStonesPurchased, 0, 0, MAX_AMOUNT)
		profile.spiritStonesCredited = readInteger(data.spiritStonesCredited, 0, 0, MAX_AMOUNT)
		profile.spiritStonesRefunded = readInteger(data.spiritStonesRefunded, 0, 0, MAX_AMOUNT)
	end
	return profile
end

local function readBoolean(value: any, fallback: boolean): boolean
	if typeof(value) == "boolean" then
		return value
	end
	return fallback
end

local function readCounts(value: any, isKnown: (string) -> boolean): { [string]: number }
	local counts: { [string]: number } = {}
	if typeof(value) ~= "table" then
		return counts
	end
	for key, count in value do
		if typeof(key) == "string" and isKnown(key) then
			local amount = readInteger(count, 0, 0, MAX_COUNT)
			if amount > 0 then
				counts[key] = amount
			end
		end
	end
	return counts
end

local function readClearedActs(value: any): { [string]: boolean }
	local acts: { [string]: boolean } = {}
	if typeof(value) ~= "table" then
		return acts
	end
	for key, cleared in value do
		if typeof(key) == "string" and cleared == true then
			local actNumber = tonumber(string.match(key, "^act(%d+)$"))
			if actNumber and StoryActs.getAct(actNumber) then
				acts[key] = true
			end
		end
	end
	return acts
end

local function readGear(value: any): Gear.GearLevels
	local levels = Gear.createDefaultLevels()
	if typeof(value) ~= "table" then
		return levels
	end
	for characterId, slotLevels in levels do
		local stored = value[characterId]
		if typeof(stored) == "table" then
			for slotId in slotLevels do
				slotLevels[slotId] = readInteger(stored[slotId], 0, 0, Gear.MAX_LEVEL)
			end
		end
	end
	return levels
end

local function isKnownManual(manualId: string): boolean
	return Summons.getManual(manualId) ~= nil
end

local function isKnownCharacter(characterId: string): boolean
	return Characters.get(characterId) ~= nil
end

local function isKnownEpisode(episodeId: string): boolean
	return StoryActs.getEpisode(episodeId) ~= nil
end

local function readAwakenedHeroes(value: any): { [string]: boolean }
	local awakened: { [string]: boolean } = {}
	if typeof(value) ~= "table" then
		return awakened
	end
	for heroId, flag in value do
		if typeof(heroId) == "string" and flag == true and HeroRoster.getAwakening(heroId) ~= nil then
			awakened[heroId] = true
		end
	end
	return awakened
end

-- Returns a sanitized profile at the current VERSION, plus whether this server may write it back.
-- Data written by a newer schema version is loaded read-only so an older server never downgrades it.
function ProfileSchema.migrate(raw: unknown): (Profile, boolean)
	local defaults = ProfileSchema.createDefault()
	if typeof(raw) ~= "table" then
		return defaults, true
	end

	local data = raw :: any
	local storedVersion = readInteger(data.version, 0, 0, math.huge)
	local story = if typeof(data.story) == "table" then data.story else {}
	local towerCampaign = TowerCampaignConfig.sanitize(data.towerCampaign)
	local towerCampaignDifficulties =
		TowerCampaignConfig.sanitizeDifficulties(data.towerCampaignDifficulties, towerCampaign)

	-- Version 0 -> 1: first versioned schema; every key is read with a default below.
	-- Future migrations go here as `if storedVersion < N then ... end` before sanitizing.

	local profile: Profile = {
		version = ProfileSchema.VERSION,
		clientSettings = ClientSettings.sanitize(data.clientSettings),
		qi = readNumber(data.qi, defaults.qi, 0, MAX_AMOUNT),
		realm = readInteger(data.realm, defaults.realm, 1, #Realms),
		coins = readInteger(data.coins, defaults.coins, 0, MAX_AMOUNT),
		gems = readInteger(data.gems, defaults.gems, 0, MAX_AMOUNT),
		spiritStones = readInteger(data.spiritStones, defaults.spiritStones, 0, MAX_AMOUNT),
		spiritStonesPurchased = readInteger(data.spiritStonesPurchased, 0, 0, MAX_AMOUNT),
		spiritStonesCredited = readInteger(data.spiritStonesCredited, 0, 0, MAX_AMOUNT),
		spiritStonesRefunded = readInteger(data.spiritStonesRefunded, 0, 0, MAX_AMOUNT),
		refinementScrolls = readInteger(data.refinementScrolls, 0, 0, MAX_COUNT),
		shopDealDay = readInteger(data.shopDealDay, 0, 0, MAX_COUNT),
		manuals = readCounts(data.manuals, isKnownManual),
		characters = readCounts(data.characters, isKnownCharacter),
		story = {
			prologueDone = readBoolean(story.prologueDone, false),
			clearedEpisodes = readCounts(story.clearedEpisodes, isKnownEpisode),
			clearedActs = readClearedActs(story.clearedActs),
		},
		gear = readGear(data.gear),
		tutorialDone = readBoolean(data.tutorialDone, false),
		lastSeen = readInteger(data.lastSeen, 0, 0, math.huge),
		sect = SectConfig.createDefault(),
		alchemy = AlchemyConfig.sanitize(data.alchemy, os.time()),
		-- Optional key added without a version bump; missing data gets the starter Edict grant.
		summoning = SummoningConfig.sanitize(data.summoning, os.time()),
		limitedSummoning = SummoningConfig.sanitizeLimited(data.limitedSummoning),
		-- Optional 6* S+ Awakening evolution key added without a version bump; missing data means none awakened.
		awakenedHeroes = readAwakenedHeroes(data.awakenedHeroes),
		-- Optional hero gear key; missing data starts an empty armory.
		heroGear = GearConfig.sanitize(data.heroGear),
		-- Optional Story Stage / idle spoils key; missing data starts at stage 1 with an empty pot.
		stages = StageConfig.sanitize(data.stages),
		-- Optional key added without a version bump; missing data starts Act I from stage 1.
		storyline = StorylineConfig.sanitize(data.storyline),
		-- Optional Tower crossover campaign key added without a version bump; missing data starts unstarted.
		towerCampaign = towerCampaign,
		-- The separate top-level key lets older v1 servers carry the scores through unchanged.
		towerCampaignBestStars = TowerCampaignConfig.sanitizeBestStars(data.towerCampaignBestStars, towerCampaign),
		towerCampaignDifficulties = towerCampaignDifficulties,
		towerCampaignDifficultyStars = TowerCampaignConfig.sanitizeDifficultyStars(
			data.towerCampaignDifficultyStars,
			towerCampaign,
			towerCampaignDifficulties
		),
		-- Optional Daily Bounties key added without a version bump; missing data starts a fresh board.
		bounties = BountyConfig.sanitize(data.bounties),
		tower = TowerConfig.sanitize(data.tower, os.time()),
		-- Optional Sect Rebirth key added without a version bump; missing data starts at 0 rebirths / 0 Dao Seals.
		-- `bestStage` and `curve` were added later: a save without `curve` has its seals converted once to the
		-- compounding curve (same power) and gets an estimated record.
		rebirth = RebirthConfig.sanitize(data.rebirth),
		-- Optional Archive of Deeds key added without a version bump; missing data starts with no deeds sealed.
		archive = ArchiveConfig.sanitize(data.archive),
		-- Optional Gift codes key added without a version bump; missing data starts with no code used.
		redeem = RedeemConfig.sanitize(data.redeem),
		rankPrizes = LeaderboardConfig.sanitizePrizeSave(data.rankPrizes, os.time()),
		bossRush = BossRushConfig.sanitize(data.bossRush, os.time()),
		-- Optional Secret Realm key added without a version bump; missing data starts with no run.
		secretRealm = RealmConfig.sanitize(data.secretRealm, os.time()),
		sectTrials = SectTrialConfig.sanitize(data.sectTrials, os.time()),
		-- Optional Alliance key added without a version bump; missing data means no alliance.
		alliance = AllianceConfig.sanitize(data.alliance, os.time()),
		raid = RaidConfig.sanitize(data.raid, os.time()),
		-- Optional Play-time gifts key added without a version bump; missing data starts the day at 0.
		playtime = PlaytimeConfig.sanitize(data.playtime, os.time()),
		-- Optional Daily sign-in key added without a version bump; missing data starts at day 1.
		signIn = SignInConfig.sanitize(data.signIn, os.time()),
		-- Optional Expedition key added without a version bump; missing data means none is away.
		expedition = ExpeditionConfig.sanitize(data.expedition, os.time()),
		duels = DuelConfig.sanitize(data.duels, os.time()),
		feats = FeatConfig.sanitize(data.feats),
		onboardingStep = 0,
		onboardingGuideVersion = OnboardingConfig.VERSION,
		starterDraft = StarterDraftConfig.createDefault(),
	}
	-- Optional key added without a version bump; missing or invalid data falls back to an empty sect.
	profile.sect = SectConfig.sanitize(data.sect, profile.characters, profile.realm)
	-- Optional Heroes / Lineup key; nil means the default starter roster.
	profile.heroes = LineupSaveData.sanitize(data.heroes)
	-- Optional onboarding key added without a version bump; missing data starts the guide unless the player
	-- already cleared Stage 1, who skips it.
	profile.onboardingStep =
		OnboardingConfig.migrate(data.onboardingStep, profile.stages.highestCleared, data.onboardingGuideVersion)
	-- Optional one-time starter recruit draft key; existing saves without it are marked skipped.
	local isExistingPlayer = next(data) ~= nil
		and (
			data.version ~= nil
			or profile.lastSeen > 0
			or profile.stages.highestCleared >= 1
			or profile.onboardingStep >= OnboardingConfig.DONE
			or profile.summoning.totalPulls > 0
		)
	profile.starterDraft = StarterDraftConfig.sanitize(data.starterDraft, isExistingPlayer)

	-- Shop Spirit Stones not yet repaid as Edicts. Marked repaid here and saved with the Edicts, so a load
	-- that is never saved repays again from the same stored numbers rather than twice.
	if profile.spiritStonesPurchased > profile.spiritStonesRefunded then
		local owed = Economy.edictsForStones(profile.spiritStonesPurchased - profile.spiritStonesRefunded)
		-- Edicts earned while away are settled first; a stack at the accrual cap banks none of them.
		SummoningConfig.accrue(profile.summoning, os.time())
		profile.summoning.edicts = math.min(profile.summoning.edicts + owed, SummoningConfig.MAX_EDICTS)
	end
	profile.spiritStonesRefunded = profile.spiritStonesPurchased

	-- Keys written by a newer build are carried through as stored (see the header). Sorted so the same
	-- keys are kept on every load when there are too many.
	local unknown: { string } = {}
	for key in data do
		if typeof(key) == "string" and (defaults :: any)[key] == nil and not NIL_BY_DEFAULT[key] then
			table.insert(unknown, key)
		end
	end
	table.sort(unknown)
	for index = 1, math.min(#unknown, ProfileSchema.MAX_CARRIED_KEYS) do
		(profile :: any)[unknown[index]] = deepCopy(data[unknown[index]])
	end

	return profile, storedVersion <= ProfileSchema.VERSION
end

function ProfileSchema.clone(profile: Profile): Profile
	return deepCopy(profile) :: Profile
end

return ProfileSchema
