--!strict

-- Run with: lune run tools/verify/heropixelsprites.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local root = "src/ReplicatedStorage"
local pixelPath = `{root}/Shared/HeroPixelSprites`
local authoredPath = `{root}/Shared/AuthoredHeroSpriteData`
local loadedImages: { [any]: boolean } = {}
local imageSignals: { [any]: () -> () } = {}
local rowJoins = 0
local rowReads = 0

-- Lune provides real UI properties but cannot run the engine's CDN load or property signal.
local function newInstance(className: string): any
	local instance: any = roblox.Instance.new(className)
	if className ~= "ImageLabel" then
		return instance
	end
	return setmetatable({}, {
		__index = function(_, key: string): any
			if key == "IsLoaded" then
				return loadedImages[instance] == true
			elseif key == "GetPropertyChangedSignal" then
				return function(_, property: string)
					assert(property == "IsLoaded")
					return {
						Connect = function(_, callback: () -> ())
							imageSignals[instance] = callback
						end,
					}
				end
			end
			local value = instance[key]
			return if type(value) == "function"
				then function(_, ...)
					return value(instance, ...)
				end
				else value
		end,
		__newindex = function(_, key: string, value: any)
			instance[key] = value
		end,
	})
end

local function node(path: string): any
	return setmetatable({ path = path }, {
		__index = function(_, key: string)
			return if key == "Parent" then node((path:gsub("/[^/]+$", ""))) else node(`{path}/{key}`)
		end,
	})
end

local modules: { [string]: any } = {}
local function loadModule(target: any): any
	local path: string = target.path
	if modules[path] == nil then
		local environment: { [string]: any } = {
			script = node(path),
			require = loadModule,
			Color3 = roblox.Color3,
			ColorSequence = roblox.ColorSequence,
			ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
			NumberSequence = roblox.NumberSequence,
			NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
			Instance = { new = newInstance },
			Enum = roblox.Enum,
			UDim = roblox.UDim,
			UDim2 = roblox.UDim2,
			Vector2 = roblox.Vector2,
		}
		if path == pixelPath then
			local countedTable: any = table.clone(table)
			countedTable.concat = function(row: { string }): string
				rowJoins += 1
				return table.concat(row)
			end
			environment.table = countedTable
			local countedString: any = table.clone(string)
			countedString.sub = function(row: string, first: number, last: number?): string
				rowReads += 1
				return string.sub(row, first, last)
			end
			environment.string = countedString
		end
		modules[path] = luau.load(fs.readFile(`{path}.luau`), { debugName = path, environment = environment })()
	end
	return modules[path]
end

local function sortedKeys(values: { [string]: any }): { string }
	local keys = {}
	for key in values do
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end

-- Fingerprint representative grids, palettes, and auras from the original procedural catalog.
local function fingerprint(catalog: { [string]: any }): number
	local result = 0
	local function add(value: string)
		for position = 1, #value do
			result = (result * 131 + string.byte(value, position)) % 2147483647
		end
	end
	local function addColor(color: Color3?)
		add(if color then string.format("%.9g,%.9g,%.9g;", color.R, color.G, color.B) else "nil;")
	end
	for _, id in sortedKeys(catalog) do
		local sprite = catalog[id]
		add(id .. ":")
		add(table.concat(sprite.rows, "\n"))
		for _, ink in sortedKeys(sprite.palette) do
			add(ink)
			addColor(sprite.palette[ink])
		end
		addColor(sprite.aura)
	end
	return result
end

local pixels = loadModule(node(pixelPath))
assert(rowJoins == 0 and rowReads == 0, "requiring the module generated or parsed a fallback grid")
assert(pixels.has("mei_lan") and pixels.has("char_0600") and pixels.has("char_0600_awakened"), "known sprites missing")
assert(not pixels.has("Mei Lan") and not pixels.has("not_a_hero") and not pixels.has(nil), "unknown lookup accepted")
assert(pixels.render("not_a_hero") == nil and rowJoins == 0, "looking up a sprite must not generate it")

local assets = loadModule(node(`{root}/HeroSpriteAssets`))
local uploaded = assert(assets.CreateHeroFigure("lin_mei", "azure"))
assert(uploaded:IsA("ImageLabel") and rowJoins == 0, "uploaded portrait generated a fallback")
uploaded:Destroy()
assert(modules[authoredPath] == nil, "uploaded portrait loaded the authored library")

local id = "char_0600"
local parent = roblox.Instance.new("Folder")
local normal = assert(pixels.render(id, parent))
assert(rowJoins == pixels.HEIGHT and rowReads > 0, "first render must generate and parse exactly one grid")
assert(normal.Parent == parent and normal:GetAttribute("SpriteKey") == id, "fallback metadata changed")
local coldReads = rowReads
local tint = roblox.Color3.new(0.1, 0.2, 0.3)
local flipped = assert(pixels.render(id, parent, { flipX = true, tint = tint, transparency = 0.25, zIndex = 4 }))
assert(rowJoins == pixels.HEIGHT and rowReads == coldReads, "warm render rebuilt the grid or rectangle cache")
assert(normal:FindFirstChild("Aura") and not flipped:FindFirstChild("Aura"), "tint must suppress the aura")

local normalRuns = {}
for _, child in normal:GetChildren() do
	if child:IsA("Frame") and child.Name ~= "Aura" then
		table.insert(normalRuns, child)
	end
end
local flippedRuns = 0
for _, child in flipped:GetChildren() do
	if child:IsA("Frame") then
		flippedRuns += 1
		local original = normalRuns[flippedRuns]
		assert(child.Size == original.Size and child.Position.Y == original.Position.Y, "flip resized a rectangle")
		local mirrored = 1 - original.Position.X.Scale - original.Size.X.Scale
		assert(math.abs(child.Position.X.Scale - mirrored) < 0.0001, "rectangle did not mirror in place")
		assert(child.BackgroundColor3 == tint and child.BackgroundTransparency == 0.25 and child.ZIndex == 4)
	end
end
assert(flippedRuns > 0 and flippedRuns == #normalRuns, "rendered rectangle count changed")
parent:Destroy()

local roster = loadModule(node(`{root}/HeroRoster`))
local imageIds = loadModule(node(`{root}/Shared/RosterImageIds`))
local authoredCatalog = loadModule(node(authoredPath))
local covered = {}
local authoredCount = 0
local function rows(figure: any): { any }
	local result = {}
	for _, child in figure:GetChildren() do
		if child:IsA("Frame") then
			table.insert(result, child)
		end
	end
	return result
end

local function authoredFigure(holder: any): any
	local fallback = holder:FindFirstChild("FallbackHeroSprite")
	return (fallback or holder):FindFirstChild("AuthoredHeroSprite")
end

local function checkHero(hero: any, hasUpload: boolean)
	local key = assert(assets.GetArtKey(hero.id))
	local source = assert(assets.GetArtPath(hero.id))
	local authored = fs.isFile(source)
	local normalHolder = assert(assets.CreateHeroFigure(hero.id, hero.faction))
	assert(normalHolder:GetAttribute("SpriteKey") == hero.id, hero.id)
	local image = normalHolder:FindFirstChild("UploadedHeroSprite")
	if hasUpload then
		local expected = assert(imageIds[key], hero.id)
		assert(image and image.Image == expected and assets.GetExactSprite(hero.name) == expected, hero.id)
	else
		assert(image == nil and assets.GetExactSprite(hero.id) == nil, `combat used the base upload for {hero.id}`)
	end
	local sprite = authoredFigure(normalHolder)
	if authored then
		local mirroredHolder = assert(assets.CreateHeroFigure(hero.id, hero.faction, { flipX = true }))
		local lockedHolder = assert(assets.CreateHeroFigure(hero.id, hero.faction, {
			flipX = true,
			locked = true,
			imageTransparency = 0.25,
			zIndex = 5,
		}))
		local normalRows = rows(assert(sprite, hero.id))
		local mirroredRows = rows(assert(authoredFigure(mirroredHolder), hero.id))
		local lockedRows = rows(assert(authoredFigure(lockedHolder), hero.id))
		assert(#normalRows > 0 and #normalRows <= 32, hero.id)
		assert(#normalHolder:GetDescendants() <= (if hasUpload then 68 else 66), hero.id)
		assert(#normalRows == #mirroredRows and #normalRows == #lockedRows, hero.id)
		if hasUpload then
			local lockedImage = assert(lockedHolder:FindFirstChild("UploadedHeroSprite"))
			assert(lockedImage.ImageRectOffset == roblox.Vector2.new(512, 0), hero.id)
			assert(lockedImage.ImageRectSize == roblox.Vector2.new(-512, 512), hero.id)
			assert(lockedImage.ImageColor3 == assets.LOCKED_TINT and lockedImage.ImageTransparency == 0.25, hero.id)
		end
		for index, row in normalRows do
			local mirror = mirroredRows[index]
			local lock = lockedRows[index]
			local gradient = assert(row:FindFirstChildOfClass("UIGradient"))
			local reverse = assert(mirror:FindFirstChildOfClass("UIGradient"))
			assert(gradient.Rotation == 0 and reverse.Rotation == 180, hero.id)
			assert(#gradient.Color.Keypoints <= 20 and #gradient.Transparency.Keypoints <= 20, hero.id)
			assert(mirror.Size == row.Size and mirror.Position.Y == row.Position.Y, hero.id)
			assert(math.abs(mirror.Position.X.Scale - (1 - row.Position.X.Scale - row.Size.X.Scale)) < 0.0001, hero.id)
			assert(lock.Size == mirror.Size and lock.Position == mirror.Position, hero.id)
			assert(
				lock.BackgroundColor3 == assets.LOCKED_TINT and lock.BackgroundTransparency == 0.25 and lock.ZIndex == 5
			)
			local silhouette = lock:FindFirstChildOfClass("UIGradient")
			if silhouette then
				assert(silhouette.Rotation == 180 and silhouette.Color.Keypoints[1].Value == roblox.Color3.new(1, 1, 1))
			end
		end
		mirroredHolder:Destroy()
		lockedHolder:Destroy()
		covered[key] = true
		authoredCount += 1
	else
		assert(authoredCatalog[key] == nil, hero.id)
		assert(sprite == nil and normalHolder:FindFirstChild("HeroPixelSprite"), hero.id)
	end
	if image then
		assert(authoredFigure(normalHolder), "pending or failed upload lost the local fallback")
		loadedImages[image] = true
		imageSignals[image]()
		assert(
			#normalHolder:GetChildren() == 1 and image.Parent == normalHolder,
			"loaded figure kept the fallback frames"
		)
		loadedImages[image] = false
		imageSignals[image]()
		assert(authoredFigure(normalHolder), "an unavailable upload did not restore the fallback")
		loadedImages[image] = nil
		imageSignals[image] = nil
	end
	normalHolder:Destroy()
end

for _, hero in roster.LaunchHeroes do
	assert(fs.isFile(assert(assets.GetArtPath(hero.id))), hero.id)
	checkHero(hero, true)
end
for _, path in roster.Awakenings do
	checkHero(path.evolved, false)
end
for key, sprite in authoredCatalog do
	-- Some authored alternates are staged before they have a gameplay awakening.
	if not covered[key] then
		local baseId = assert(key:match("^(char_%d+)_evolved$"), key)
		assert(roster.Awakenings[baseId] == nil and fs.isFile(`art/characters/{baseId}/evolved.png`), key)
		assert(#sprite.strips > 0 and #sprite.strips <= 32, key)
	end
end
assert(assets.CreateHeroFigure("no_hero", nil) == nil)
local byName = assert(assets.CreateHeroFigure(roster.LaunchHeroes[1].name, nil))
assert(byName:GetAttribute("SpriteKey") == roster.LaunchHeroes[1].id)
byName:Destroy()

local catalog = pixels.Sprites
local crossoverCount = #roster.LaunchHeroes
for _ in roster.Awakenings do
	crossoverCount += 1
end
assert(rowJoins == pixels.HEIGHT * crossoverCount, "catalog read did not generate each remaining crossover grid once")
assert(
	catalog == pixels.Sprites and rawget(pixels, "Sprites") == catalog,
	"catalog was not stored as an ordinary field"
)
assert(getmetatable(catalog) == nil and next(catalog) ~= nil, "catalog is not an ordinary nonempty map")
local clone = table.clone(catalog)
local count = 0
for key, sprite in pairs(catalog) do
	assert(clone[key] == sprite, key)
	count += 1
end
assert(count == crossoverCount + 5 and #sortedKeys(clone) == count, "catalog is incomplete")
local actual = fingerprint({
	mei_lan = catalog.mei_lan,
	char_0600 = catalog.char_0600,
	char_0600_awakened = catalog.char_0600_awakened,
})
assert(actual == 1362142214, `procedural sprite fingerprint changed: {actual}`)

catalog[id] = nil
assert(not pixels.has(id) and pixels.render(id) == nil, "catalog removal silently regenerated the sprite")
catalog[id] = clone[id]
assert(pixels.has(id), "catalog insert was not visible to lookups")
print(
	`heropixelsprites: {authoredCount} authored figures, flip/tint, instance budgets, and {count} procedural catalog entries OK`
)
