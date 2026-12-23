--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local BattleConfig = require(ReplicatedStorage.BattleConfig)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)

local WorldSeriesPerk = {}

function WorldSeriesPerk.apply(worldId: string?, allies: { BattleConfig.Unit })
	local world = if type(worldId) == "string" then TowerCampaignConfig.getWorld(worldId) else nil
	if not world then
		return
	end

	for _, unit in allies do
		local hero = HeroRoster.getHero(unit.id)
		if hero and hero.series ~= nil and hero.series == world.heroSeries then
			unit.atk = math.floor(unit.atk * (100 + TowerCampaignConfig.MATCHING_SERIES_ATK_PERCENT) / 100)
		end
	end
end

return WorldSeriesPerk
