--!strict

-- Server-side offline gains award passive Energy at reduced efficiency up to the time cap.
-- The Growth Tree raises the passive rate and the cap.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DaoTreeConfig = require(ReplicatedStorage.DaoTreeConfig)
local Characters = require(ReplicatedStorage.Shared.Characters)
local OfflineGainsConfig = require(ReplicatedStorage.Shared.OfflineGainsConfig)
local Realms = require(ReplicatedStorage.Shared.Realms)
local SectConfig = require(ReplicatedStorage.Shared.SectConfig)
local Summons = require(ReplicatedStorage.Shared.Summons)

local ProfileSchema = require(script.Parent.ProfileSchema)

export type Summary = OfflineGainsConfig.Summary

local OfflineGains = {
	MAX_SECONDS = OfflineGainsConfig.MAX_SECONDS,
	-- The most the Growth Tree may add to the cap.
	MAX_EXTRA_SECONDS = 16 * 60 * 60,
	EFFICIENCY = OfflineGainsConfig.EFFICIENCY,
	MIN_SUMMARY_SECONDS = OfflineGainsConfig.MIN_SUMMARY_SECONDS,
}

local function treeEffects(profile: ProfileSchema.Profile): DaoTreeConfig.Effects
	return DaoTreeConfig.effects(profile.rebirth.dao.ranks)
end

-- The most seconds away that count for this profile.
function OfflineGains.getMaxSeconds(profile: ProfileSchema.Profile): number
	return OfflineGains.MAX_SECONDS + math.clamp(treeEffects(profile).offlineCap, 0, OfflineGains.MAX_EXTRA_SECONDS)
end

-- Mirrors the online passive Energy rate with progression, equipment, companions, and Growth Tree bonuses,
-- plus the flat bonus from assigned allies.
function OfflineGains.getQiPerSecond(profile: ProfileSchema.Profile): number
	local realm = Realms[profile.realm] or Realms[1]
	local bestManualMultiplier = 1.0
	for manualId in profile.manuals do
		local manual = Summons.getManual(manualId)
		if manual and manual.qiMultiplier > bestManualMultiplier then
			bestManualMultiplier = manual.qiMultiplier
		end
	end
	local passive = realm.passiveQiPerSec * bestManualMultiplier * Characters.calculateQiBonus(profile.characters)
	return passive * (1 + math.max(0, treeEffects(profile).qiRate)) + SectConfig.getQiPerSecond(profile.sect)
end

-- Returns Energy gained, elapsed seconds, and the time cap. A profile that has never been saved earns nothing.
function OfflineGains.compute(profile: ProfileSchema.Profile, now: number): (number, number, number)
	local cap = OfflineGains.getMaxSeconds(profile)
	if profile.lastSeen <= 0 then
		return 0, 0, cap
	end
	local elapsed = math.clamp(now - profile.lastSeen, 0, cap)
	local qiGained = math.floor(OfflineGains.getQiPerSecond(profile) * elapsed * OfflineGains.EFFICIENCY)
	return qiGained, elapsed, cap
end

-- Returns Gems and days counted at `now` using the full time away. A profile that has never been saved gets nothing.
function OfflineGains.returnGift(profile: ProfileSchema.Profile, now: number): (number, number)
	if profile.lastSeen <= 0 then
		return 0, 0
	end
	return OfflineGainsConfig.returnGift(now - profile.lastSeen)
end

function OfflineGains.buildSummary(
	qiGained: number,
	elapsed: number,
	capSeconds: number?,
	giftGems: number?,
	giftDays: number?
): Summary?
	local cap = capSeconds or OfflineGains.MAX_SECONDS
	local gems = giftGems or 0
	if gems <= 0 and (qiGained <= 0 or elapsed < OfflineGains.MIN_SUMMARY_SECONDS) then
		return nil
	end
	local capped = elapsed >= cap
	local capNote = if capped then ` (offline gains count up to {OfflineGainsConfig.formatDuration(cap)})` else ""
	local away = OfflineGainsConfig.formatDuration(elapsed)
	local gathered = OfflineGainsConfig.formatNumber(qiGained)
	local days = giftDays or 0
	local giftNote = if gems > 0
		then ` You returned after {days} days with {OfflineGainsConfig.formatNumber(gems)} Gems waiting for you.`
		else ""
	return {
		title = if gems > 0 then "Welcome back" else "You cultivated in seclusion",
		text = `You earned {gathered} Energy over {away} of idle time{capNote}.{giftNote}`,
		elapsedSeconds = elapsed,
		qiGained = qiGained,
		capped = capped,
		efficiency = OfflineGains.EFFICIENCY,
		giftGems = gems,
		giftDays = if gems > 0 then days else 0,
	}
end

return OfflineGains
