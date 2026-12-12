--!strict

-- 江湖傳聞 Jianghu Herald: one-line news of rare deeds (a Mythic summon, a Rebirth, every tenth Tower floor),
-- shown to everyone in the server and, through MessagingService, in every other server.
-- The server builds each line from its own records; clients only display. Nothing is saved.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HeroRoster = require(ReplicatedStorage.HeroRoster)

export type News = {
	kind: string,
	name: string, -- the player's display name
	detail: string | number, -- Mythic: hero id; Tower: floor; Rebirth: count
}

local HeraldConfig = {
	FOLDER_NAME = "HeraldRemotes",
	REMOTE = "HeraldNews",
	TOPIC = "JianghuHerald",
	MYTHIC_RARITY = "Mythic",
	-- A Tower floor is news when it is a multiple of this.
	TOWER_STEP = 10,
	MAX_NAME_LENGTH = 40,
	MAX_NUMBER = 1e6,
	-- Seconds a server waits between two cross-server sends; news inside the gap stays in its own server.
	PUBLISH_GAP = 5,
	-- Client: seconds one line stays up, and how many may wait behind it (older ones are dropped).
	SHOW_SECONDS = 5,
	MAX_QUEUE = 3,
}

HeraldConfig.Kinds = {
	Mythic = "Mythic",
	Tower = "Tower",
	Rebirth = "Rebirth",
}

local function wholeNumber(value: unknown): number?
	if type(value) ~= "number" or value ~= value or value < 1 or value > HeraldConfig.MAX_NUMBER then
		return nil
	end
	return if value == math.floor(value) then value else nil
end

-- A name is shown as given or not at all: valid UTF-8, no control characters, a sane length.
local function cleanName(value: unknown): string?
	if type(value) ~= "string" or value == "" or string.find(value, "%c") then
		return nil
	end
	local length = utf8.len(value)
	if not length or length > HeraldConfig.MAX_NAME_LENGTH then
		return nil
	end
	return value
end

-- Returns the news if `raw` is a well-formed, newsworthy item, else nil. Used by the server before it sends,
-- on what arrives from other servers, and by the client on what it receives.
function HeraldConfig.sanitize(raw: unknown): News?
	if type(raw) ~= "table" then
		return nil
	end
	local data = raw :: any
	local name = cleanName(data.name)
	if not name then
		return nil
	end
	local kind = data.kind
	if kind == HeraldConfig.Kinds.Mythic then
		local hero = if type(data.detail) == "string" then HeroRoster.getHero(data.detail) else nil
		if not hero or hero.rarity ~= HeraldConfig.MYTHIC_RARITY then
			return nil
		end
		return { kind = kind, name = name, detail = hero.id }
	elseif kind == HeraldConfig.Kinds.Tower then
		local floor = wholeNumber(data.detail)
		if not floor or floor % HeraldConfig.TOWER_STEP ~= 0 then
			return nil
		end
		return { kind = kind, name = name, detail = floor }
	elseif kind == HeraldConfig.Kinds.Rebirth then
		local count = wholeNumber(data.detail)
		if not count then
			return nil
		end
		return { kind = kind, name = name, detail = count }
	end
	return nil
end

-- The line shown for a sanitized news item.
function HeraldConfig.format(news: News): string
	if news.kind == HeraldConfig.Kinds.Mythic then
		local hero = HeroRoster.getHero(news.detail :: string)
		return `{news.name} summoned the Mythic hero {if hero then hero.name else "of legend"}!`
	elseif news.kind == HeraldConfig.Kinds.Tower then
		return `{news.name} reached Floor {news.detail} of the Tower!`
	end
	return `{news.name} completed Rebirth {news.detail}!`
end

return HeraldConfig
