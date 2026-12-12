--!strict

-- Shared tuning and payload shape for offline ("seclusion") cultivation.
-- The server computes and applies gains; clients only render the summary they receive.

export type Summary = {
	title: string,
	text: string,
	elapsedSeconds: number,
	qiGained: number,
	capped: boolean,
	efficiency: number,
	-- 歸來 Return gift: Gems paid with this summary, and the whole days away they were paid for. 0 without one.
	giftGems: number,
	giftDays: number,
}

local OfflineGainsConfig = {
	MAX_SECONDS = 8 * 60 * 60,
	EFFICIENCY = 0.5,
	-- Shorter absences still earn Qi but do not show the welcome-back panel.
	MIN_SUMMARY_SECONDS = 60,

	-- 歸來 Return gift: a player back after RETURN_MIN_DAYS whole days or more is paid RETURN_GEMS_PER_DAY
	-- for each whole day away, up to RETURN_MAX_DAYS. Less per day than playing that day would have paid.
	RETURN_MIN_DAYS = 2,
	RETURN_MAX_DAYS = 7,
	RETURN_GEMS_PER_DAY = 25,

	REMOTES_FOLDER_NAME = "PersistenceRemotes",
	SUMMARY_REMOTE_NAME = "OfflineSummary",
}

-- (gems, days counted) for `awaySeconds` away. (0, 0) under RETURN_MIN_DAYS or for anything not a time.
function OfflineGainsConfig.returnGift(awaySeconds: unknown): (number, number)
	if type(awaySeconds) ~= "number" or awaySeconds ~= awaySeconds then
		return 0, 0
	end
	local days = math.floor(awaySeconds / 86400)
	if days < OfflineGainsConfig.RETURN_MIN_DAYS then
		return 0, 0
	end
	days = math.min(days, OfflineGainsConfig.RETURN_MAX_DAYS)
	return days * OfflineGainsConfig.RETURN_GEMS_PER_DAY, days
end

function OfflineGainsConfig.formatDuration(seconds: number): string
	local hours = math.floor(seconds / 3600)
	local minutes = math.floor((seconds % 3600) / 60)
	if hours > 0 then
		return `{hours}h {minutes}m`
	end
	return `{math.max(minutes, 1)}m`
end

function OfflineGainsConfig.formatNumber(value: number): string
	local text = tostring(math.floor(value))
	local formatted = string.reverse((string.gsub(string.reverse(text), "(%d%d%d)", "%1,")))
	return (string.gsub(formatted, "^,", ""))
end

return OfflineGainsConfig
