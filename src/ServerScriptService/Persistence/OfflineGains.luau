--!strict

-- Server-side offline cultivation: passive Qi at reduced efficiency for time spent away, capped.
-- The Dao Tree (profile.rebirth.dao) raises the passive rate and the cap.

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
	-- The most the Dao Tree may add to the cap.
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

-- Mirrors CultivationService's passive rate: realm passive Qi/s * best manual * companion bonus * Dao Tree,
-- plus the flat Qi/s from assigned sect disciples.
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

-- Returns (qiGained, elapsedSeconds, capSeconds). A profile that has never been saved earns nothing.
function OfflineGains.compute(profile: ProfileSchema.Profile, now: number): (number, number, number)
	local cap = OfflineGains.getMaxSeconds(profile)
	if profile.lastSeen <= 0 then
		return 0, 0, cap
	end
	local elapsed = math.clamp(now - profile.lastSeen, 0, cap)
	local qiGained = math.floor(OfflineGains.getQiPerSecond(profile) * elapsed * OfflineGains.EFFICIENCY)
	return qiGained, elapsed, cap
end

-- 歸來 Return gift for this profile at `now`: (gems, days counted). Uses the whole time away, not the
-- seclusion cap. A profile that has never been saved gets nothing.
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
	local capNote = if capped then ` (seclusion is limited to {OfflineGainsConfig.formatDuration(cap)})` else ""
	local away = OfflineGainsConfig.formatDuration(elapsed)
	local gathered = OfflineGainsConfig.formatNumber(qiGained)
	local days = giftDays or 0
	local giftNote = if gems > 0
		then ` The sect welcomes you back after {days} days with {OfflineGainsConfig.formatNumber(gems)} Gems.`
		else ""
	return {
		title = if gems > 0 then "The sect welcomes you back" else "You cultivated in seclusion",
		text = `Away {away}{capNote}. Your meridians gathered {gathered} Qi.{giftNote}`,
		elapsedSeconds = elapsed,
		qiGained = qiGained,
		capped = capped,
		efficiency = OfflineGains.EFFICIENCY,
		giftGems = gems,
		giftDays = if gems > 0 then days else 0,
	}
end

return OfflineGains
