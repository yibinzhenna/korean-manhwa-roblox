--!strict

-- 徽章 Awards the Roblox badges of Shared/BadgeConfig: on joining, on Storyline progress (the stage
-- attribute) and on the first counted Duel win, Demon Raid, Secret Realm floor and Inner Demon win
-- (FeatProgress.observe). A badge without an id is off, so with none set this script does nothing.
--
-- Nothing is saved: Roblox keeps who owns a badge. Each badge is tried at most once per player per visit
-- unless Roblox failed, and the badges a player already owns are asked for in one call before any award.

local BadgeService = game:GetService("BadgeService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BadgeConfig = require(ReplicatedStorage.Shared.BadgeConfig)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local AnalyticsHook = require(script.Parent.Parent.Analytics.AnalyticsHook)
local FeatProgress = require(script.Parent.Parent.Feats.FeatProgress)

local STAGE_ATTRIBUTE = StorylineConfig.STAGE_ATTRIBUTE

-- tried[player][key] is true once the badge is owned, awarded or being awarded in this visit.
local tried: { [Player]: { [string]: boolean } } = {}

-- The ids among `ids` the player already owns; none when Roblox does not answer.
local function ownedAmong(player: Player, ids: { number }): { [number]: boolean }
	local owned: { [number]: boolean } = {}
	for first = 1, #ids, BadgeConfig.CHECK_LIMIT do
		local batch = table.move(ids, first, math.min(first + BadgeConfig.CHECK_LIMIT - 1, #ids), 1, {})
		local ok, result = pcall(function(): { number }
			return BadgeService:CheckUserBadgesAsync(player.UserId, batch)
		end)
		if ok and type(result) == "table" then
			for _, id in result do
				owned[id] = true
			end
		end
	end
	return owned
end

local function award(player: Player, earned: { BadgeConfig.Badge })
	local mine = tried[player]
	if not mine then
		return
	end
	local fresh: { BadgeConfig.Badge } = {}
	local ids: { number } = {}
	for _, badge in earned do
		if not mine[badge.key] then
			mine[badge.key] = true
			table.insert(fresh, badge)
			table.insert(ids, badge.badgeId)
		end
	end
	if #fresh == 0 then
		return
	end
	task.spawn(function()
		local owned = ownedAmong(player, ids)
		for _, badge in fresh do
			if not owned[badge.badgeId] then
				if player.Parent ~= Players then
					return
				end
				local ok, awarded = pcall(function(): boolean
					return BadgeService:AwardBadge(player.UserId, badge.badgeId)
				end)
				if ok and awarded == true then
					AnalyticsHook.record(player, "BadgeAwarded", badge.badgeId)
				elseif not ok and tried[player] == mine then
					-- Roblox failed: the next milestone or visit tries again.
					mine[badge.key] = nil
				end
			end
		end
	end)
end

local function onPlayerAdded(player: Player)
	if tried[player] then
		return
	end
	tried[player] = {}
	player:GetAttributeChangedSignal(STAGE_ATTRIBUTE):Connect(function()
		award(player, BadgeConfig.earnedAt(player:GetAttribute(STAGE_ATTRIBUTE)))
	end)
	award(player, BadgeConfig.earnedAt(player:GetAttribute(STAGE_ATTRIBUTE)))
end

local function onPlayerRemoving(player: Player)
	tried[player] = nil
end

FeatProgress.observe(function(player: Player, metric: string, amount: number)
	if type(amount) == "number" and amount > 0 then
		award(player, BadgeConfig.earnedBy(metric))
	end
end)

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	onPlayerAdded(player)
end
