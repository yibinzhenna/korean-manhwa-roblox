--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BattleConfig = require(ReplicatedStorage.BattleConfig)
local BondConfig = require(ReplicatedStorage.BondConfig)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local TowerCampaignConfig = require(ReplicatedStorage.Shared.TowerCampaignConfig)

local CampaignLineupPerks = {}

local WORLD_SERIES: { [string]: string } = {
	world_boxer = "The Boxer",
	world_lookism = "Lookism",
	world_unordinary = "unOrdinary",
	world_eleceed = "Eleceed",
	world_tbate = "The Beginning After the End",
	world_orv = "Omniscient Reader's Viewpoint",
	world_sololeveling = "Solo Leveling",
}

-- Called once as the arena assembles a fresh campaign squad, after other starting resources.
function CampaignLineupPerks.applyStartingEnergy(allies: { BattleConfig.Unit }, stageId: string, stageNumber: number)
	local stage = TowerCampaignConfig.getStage(stageId)
	if not stage or stage.globalOrder ~= stageNumber then
		return
	end
	local series = WORLD_SERIES[stage.worldId]
	if not series then
		return
	end
	for _, unit in allies do
		local hero = HeroRoster.getHero(unit.id)
		if unit.side == "ally" and hero and hero.series == series and Techniques.get(unit.id, unit.isBoss) then
			unit.energy = Techniques.gain(unit.energy, BondConfig.CAMPAIGN_STARTING_ENERGY)
		end
	end
end

return CampaignLineupPerks
