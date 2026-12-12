--!strict

-- 結義 Sworn Companions: counts, for every player, how many of their Roblox friends are in this server and
-- publishes it as the CompanionConfig.COUNT_ATTRIBUTE Player attribute. AutoBattleService reads it when an
-- arena wave pays. Friendship is asked of Roblox once per pair, when the later of the two joins.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CompanionConfig = require(ReplicatedStorage.Shared.CompanionConfig)

-- friends[a][b] is true when a and b are friends and both are here.
local friends: { [Player]: { [Player]: boolean } } = {}

local function publish(player: Player)
	local count = 0
	local mine = friends[player]
	if mine then
		for _ in pairs(mine) do
			count += 1
		end
	end
	player:SetAttribute(CompanionConfig.COUNT_ATTRIBUTE, CompanionConfig.readCount(count))
end

local function onPlayerAdded(player: Player)
	if friends[player] then
		return
	end
	friends[player] = {}
	publish(player)
	for _, other in Players:GetPlayers() do
		if other ~= player then
			task.spawn(function()
				local ok, isFriend = pcall(function(): boolean
					return player:IsFriendsWith(other.UserId)
				end)
				-- Either may have left while Roblox answered.
				local mine, theirs = friends[player], friends[other]
				if ok and isFriend == true and mine and theirs then
					mine[other] = true
					theirs[player] = true
					publish(player)
					publish(other)
				end
			end)
		end
	end
end

local function onPlayerRemoving(player: Player)
	local mine = friends[player]
	friends[player] = nil
	if not mine then
		return
	end
	for other in pairs(mine) do
		local theirs = friends[other]
		if theirs then
			theirs[player] = nil
			publish(other)
		end
	end
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	onPlayerAdded(player)
end
