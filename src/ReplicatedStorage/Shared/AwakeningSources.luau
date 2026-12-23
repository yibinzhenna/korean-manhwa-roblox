--!strict

local HeroRoster = require(script.Parent.Parent.HeroRoster)
local TowerCampaignConfig = require(script.Parent.TowerCampaignConfig)

local AwakeningSources = {}

export type WorldStatus = "unlocked" | "locked" | "unknown"

export type MaterialSource = {
	materialId: string,
	materialName: string,
	worldId: string,
	worldOrder: number,
	worldName: string,
	worldShortName: string,
	actNumber: number,
	actTitle: string,
	stageId: string,
	firstClearAmount: number,
	reclearAmount: number,
}
export type HeroSource = MaterialSource & { heroId: string, materialCost: number }
export type Route = {
	source: HeroSource,
	status: WorldStatus,
	buttonText: string,
	hint: string?,
}

function AwakeningSources.sourceForMaterial(materialId: string): MaterialSource?
	local material = TowerCampaignConfig.getMaterial(materialId)
	local world = if material then TowerCampaignConfig.getWorld(material.worldId) else nil
	if not material or not world then
		return nil
	end

	local actNumber = TowerCampaignConfig.ACTS_PER_WORLD
	local stage = world.stages[actNumber]
	if
		not stage
		or not stage.isWorldBoss
		or stage.firstClearRewards.awakeningMaterialId ~= materialId
		or stage.reclearRewards.awakeningMaterialId ~= materialId
	then
		return nil
	end

	return {
		materialId = material.id,
		materialName = material.name,
		worldId = world.id,
		worldOrder = world.order,
		worldName = world.name,
		worldShortName = world.shortName,
		actNumber = actNumber,
		actTitle = stage.name,
		stageId = stage.id,
		firstClearAmount = stage.firstClearRewards.awakeningMaterialAmount,
		reclearAmount = stage.reclearRewards.awakeningMaterialAmount,
	}
end

function AwakeningSources.sourceForHero(heroId: string): HeroSource?
	local path = HeroRoster.getAwakening(heroId)
	if not path then
		return nil
	end
	local source = AwakeningSources.sourceForMaterial(path.materialId)
	if not source then
		return nil
	end
	local heroSource = source :: HeroSource
	heroSource.heroId = heroId
	heroSource.materialCost = path.materialCost
	return heroSource
end

function AwakeningSources.progressFromClearedThrough(clearedThrough: unknown): TowerCampaignConfig.Progress?
	if
		type(clearedThrough) ~= "number"
		or clearedThrough < 0
		or clearedThrough > TowerCampaignConfig.TOTAL_ACTS
		or clearedThrough % 1 ~= 0
	then
		return nil
	end

	local progress = TowerCampaignConfig.createDefault()
	for index = 1, clearedThrough do
		progress.clearedStages[TowerCampaignConfig.Stages[index].id] = true
	end
	return progress
end

function AwakeningSources.worldStatus(progress: unknown, worldId: string): WorldStatus
	if type(progress) ~= "table" or type((progress :: { clearedStages: unknown }).clearedStages) ~= "table" then
		return "unknown"
	end
	return if TowerCampaignConfig.isWorldUnlocked(progress :: TowerCampaignConfig.Progress, worldId)
		then "unlocked"
		else "locked"
end

function AwakeningSources.unlockHint(worldId: string): string
	local world = TowerCampaignConfig.getWorld(worldId)
	local previous = if world then TowerCampaignConfig.Worlds[world.order - 1] else nil
	return if previous then `Locked · Clear {previous.name} Act {TowerCampaignConfig.ACTS_PER_WORLD} to enter` else ""
end

function AwakeningSources.route(heroId: string, progress: unknown): Route?
	local source = AwakeningSources.sourceForHero(heroId)
	if not source then
		return nil
	end
	local status: WorldStatus = AwakeningSources.worldStatus(progress, source.worldId)
	local route: Route = {
		source = source,
		status = status,
		buttonText = `Farm Act {source.actNumber}`,
		hint = if status == "locked" then AwakeningSources.unlockHint(source.worldId) else nil,
	}
	return route
end

local pendingWorldId: string? = nil

function AwakeningSources.requestWorld(worldId: string)
	if TowerCampaignConfig.getWorld(worldId) then
		pendingWorldId = worldId
	end
end

function AwakeningSources.takeRequestedWorld(): string?
	local worldId = pendingWorldId
	pendingWorldId = nil
	return worldId
end

return AwakeningSources
