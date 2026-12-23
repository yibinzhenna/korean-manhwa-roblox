--!strict

local fs = require("@lune/fs")
local luau = require("@lune/luau")

local ROOT = "src/ReplicatedStorage"
local loaded: { [string]: any } = {}

local function node(path: string): any
	return setmetatable({ path = path }, {
		__index = function(_, key: string): any
			if key == "Parent" then
				return node((string.gsub(path, "/[^/]+$", "")))
			end
			return node(`{path}/{key}`)
		end,
	})
end

local function load(path: string): any
	if not loaded[path] then
		loaded[path] = luau.load(fs.readFile(`{path}.luau`), {
			debugName = path,
			environment = {
				script = node(path),
				game = {
					GetService = function(_, name: string): any
						assert(name == "ReplicatedStorage", name)
						return node(ROOT)
					end,
				},
				Color3 = {
					fromRGB = function(r: number, g: number, b: number): any
						return { R = r / 255, G = g / 255, B = b / 255 }
					end,
				},
				require = function(target: any): any
					return load(target.path)
				end,
			},
		})()
	end
	return loaded[path]
end

local roster = load(`{ROOT}/HeroRoster`)
local campaign = load(`{ROOT}/Shared/TowerCampaignConfig`)
local sources = load(`{ROOT}/Shared/AwakeningSources`)
local actNumber = campaign.ACTS_PER_WORLD

local function checkCopy(copy: string)
	for _, banned in { "murim", "edict", "spoils", "squad level" } do
		assert(not copy:lower():find(banned, 1, true), copy)
	end
	for _, point in utf8.codes(copy) do
		assert(
			not (
					point >= 0x3400 and point <= 0x9FFF
					or point >= 0xF900 and point <= 0xFAFF
					or point >= 0x20000 and point <= 0x323AF
				),
			copy
		)
	end
end

local seenSeries = {}
local heroCount = 0
for heroId, path in roster.Awakenings do
	local hero = assert(roster.getHero(heroId))
	local series = assert(hero.series)
	local source = assert(sources.sourceForHero(heroId))
	local world = assert(campaign.getWorld(source.worldId))
	local boss = world.stages[actNumber]
	assert(world.heroSeries == series and world.awakeningMaterial.id == roster.AWAKENING_MATERIAL_BY_SERIES[series])
	assert(source.heroId == heroId and source.materialCost == path.materialCost)
	assert(source.materialId == path.materialId and source.materialId == world.awakeningMaterial.id)
	assert(source.materialName == world.awakeningMaterial.name)
	assert(
		source.worldName == world.name and source.worldShortName == world.shortName and source.worldOrder == world.order
	)
	assert(
		boss.isWorldBoss
			and source.actNumber == actNumber
			and source.stageId == boss.id
			and source.actTitle == boss.name
	)
	assert(source.firstClearAmount == boss.firstClearRewards.awakeningMaterialAmount)
	assert(source.reclearAmount == boss.reclearRewards.awakeningMaterialAmount)
	local materialSource = assert(sources.sourceForMaterial(path.materialId))
	for key, value in source do
		if key ~= "heroId" and key ~= "materialCost" then
			assert(materialSource[key] == value, `{heroId}: {key}`)
		end
	end
	assert(materialSource.heroId == nil and materialSource.materialCost == nil)
	checkCopy(`Source · {source.worldName} · Act {source.actNumber}: {source.actTitle} · {source.materialName}`)
	seenSeries[series] = heroId
	heroCount += 1
end
assert(#campaign.Worlds == 7 and heroCount == 14)
assert(sources.sourceForHero("invalid") == nil and sources.sourceForMaterial("invalid") == nil)
assert(sources.route("invalid", nil) == nil)
for series in roster.AWAKENING_MATERIAL_BY_SERIES do
	assert(seenSeries[series], series)
end

for clearedThrough = 0, campaign.TOTAL_ACTS do
	local progress = assert(sources.progressFromClearedThrough(clearedThrough))
	local clearCount = 0
	for _, cleared in progress.clearedStages do
		assert(cleared == true)
		clearCount += 1
	end
	assert(clearCount == clearedThrough)
	for index, stage in campaign.Stages do
		assert(progress.clearedStages[stage.id] == (if index <= clearedThrough then true else nil), stage.id)
	end
	for _, world in campaign.Worlds do
		local unlocked = clearedThrough >= (world.order - 1) * actNumber
		local route = assert(sources.route(assert(seenSeries[world.heroSeries]), progress))
		assert(route.status == (if unlocked then "unlocked" else "locked"), world.id)
		assert((route.hint == nil) == unlocked, world.id)
	end
end

assert(sources.progressFromClearedThrough(nil) == nil)
for _, invalid in { false, "6", {}, -1, 5.5, campaign.TOTAL_ACTS + 1, math.huge, -math.huge, 0 / 0 } do
	local progress = sources.progressFromClearedThrough(invalid)
	assert(progress == nil)
	local route = assert(sources.route(assert(seenSeries[campaign.Worlds[2].heroSeries]), progress))
	assert(route.status == "unknown" and route.hint == nil)
end

local worldCount = 0
for _, world in campaign.Worlds do
	local heroId = assert(seenSeries[world.heroSeries])
	local progress = campaign.createDefault()
	local previous = campaign.Worlds[world.order - 1]
	local status = if previous then "locked" else "unlocked"
	local hint = if previous then `Locked · Clear {previous.name} Act {actNumber} to enter` else ""
	assert(sources.worldStatus(progress, world.id) == status)
	assert(sources.worldStatus(nil, world.id) == "unknown")
	assert(sources.worldStatus(false, world.id) == "unknown")
	assert(sources.worldStatus({}, world.id) == "unknown")
	assert(sources.worldStatus({ clearedStages = true }, world.id) == "unknown")
	assert(sources.unlockHint(world.id) == hint)

	progress.awakeningMaterials[world.awakeningMaterial.id] = 4
	progress.awakened = table.freeze({ [heroId] = true })
	table.freeze(progress.awakeningMaterials)
	local route = assert(sources.route(heroId, progress))
	assert(route.status == status and route.source.worldId == world.id and route.buttonText ~= "")
	assert(route.hint == (if previous then hint else nil))
	checkCopy(route.buttonText)
	checkCopy(hint)
	assert(sources.route(heroId, nil).hint == nil and sources.route(heroId, nil).status == "unknown")

	if previous then
		progress.clearedStages[previous.stages[actNumber].id] = true
	end
	table.freeze(progress.clearedStages)
	table.freeze(progress)
	assert(sources.worldStatus(progress, world.id) == "unlocked" and sources.route(heroId, progress).hint == nil)
	assert(progress.awakeningMaterials[world.awakeningMaterial.id] == 4 and progress.awakened[heroId] == true)

	assert(sources.takeRequestedWorld() == nil)
	sources.requestWorld(route.source.worldId)
	sources.requestWorld("invalid")
	assert(sources.takeRequestedWorld() == world.id)
	assert(sources.takeRequestedWorld() == nil)
	worldCount += 1
end
assert(worldCount == 7)
sources.requestWorld("invalid")
assert(sources.takeRequestedWorld() == nil)

local scripts = "src/StarterPlayer/StarterPlayerScripts"
local heroes = fs.readFile(`{scripts}/HeroesLineupUI.client.luau`)
local storyline = fs.readFile(`{scripts}/StorylineUI.client.luau`)

local function has(source: string, fragment: string)
	assert(source:find(fragment, 1, true), `Missing {fragment}`)
end

for _, client in { heroes, storyline } do
	luau.load(client)
	has(client, 'local m = ReplicatedStorage.Shared:FindFirstChild("AwakeningSources")')
	has(client, "local AwakeningSources = if m then require(ReplicatedStorage.Shared.AwakeningSources) else nil")
end

local farm = assert(heroes:match("if AwakeningSources and route then(.-)elseif world then"))
has(heroes, "local campaign = AwakenUI.campaign")
has(heroes, "local clearedThrough = player:GetAttribute(campaign.CLEARED_THROUGH_ATTRIBUTE)")
has(
	(heroes:gsub("%s+", " ")),
	"local progress = if AwakeningSources then AwakeningSources.progressFromClearedThrough(clearedThrough)"
)
has(heroes, "AwakeningSources.route(hero.id, progress)")
has(farm, 'Name = "AwakeningMaterialSource"')
has(farm, "UDim2.fromOffset(14, farmY)")
has(farm, "UDim2.fromOffset(276, farmY)")
has(farm, 'farmLink.Name = "AwakeningFarmLink"')
has(farm, "AwakeningSources.requestWorld(source.worldId)")
has(farm, 'playerGui:SetAttribute("StorylineCampaignIntent", "tower")')
has(farm, 'PanelRouter.open("Storyline")')
has(farm, "farmHeight = Viewport.TOUCH_MIN")
has(farm, "UDim2.fromOffset(130, farmHeight)")
local locked = assert(farm:match('if route.status == "locked" and route.hint then(.-)end'))
has(locked, "label(content, route.hint,")
has(locked, 'Name = "AwakeningFarmHint"')
has(locked, "bottom += 4 + hintHeight")
has(farm, "content.Size = UDim2.fromOffset(content.Size.X.Offset, bottom + 8)")
has(heroes, "GoalUI.controlsHeight + Narrow.desktopDetailExtra")
local viewport = fs.readFile(`{ROOT}/Shared/Viewport.luau`)
assert(tonumber(viewport:match("Viewport%.TOUCH_MIN = (%d+)")) >= 44)
has(storyline, "if AwakeningSources then AwakeningSources.takeRequestedWorld() else nil")
has(storyline, "selectedWorld = world.order")
has(storyline, "needsTowerProgressFocus = false")
checkCopy(farm)
checkCopy(fs.readFile(`{ROOT}/Shared/AwakeningSources.luau`))

print("Awakening sources, reward amounts, unlock hints, focus handoff and farm link verified")
