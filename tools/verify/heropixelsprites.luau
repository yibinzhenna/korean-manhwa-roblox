--!strict

-- Run with: lune run tools/verify/heropixelsprites.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local root = "src/ReplicatedStorage"
local pixelPath = `{root}/Shared/HeroPixelSprites`
local rowJoins = 0
local rowReads = 0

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
			Instance = roblox.Instance,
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

-- Fingerprint the sorted grid, palette and aura data from the original eager catalog.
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

local catalog = pixels.Sprites
assert(rowJoins == pixels.HEIGHT * 66, "catalog read did not generate each remaining crossover grid once")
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
assert(count == 71 and #sortedKeys(clone) == count, "catalog is incomplete")
local actual = fingerprint(catalog)
assert(actual == 127293765, `eager catalog fingerprint changed: {actual}`)

catalog[id] = nil
assert(not pixels.has(id) and pixels.render(id) == nil, "catalog removal silently regenerated the sprite")
catalog[id] = clone[id]
assert(pixels.has(id), "catalog insert was not visible to lookups")
print(`heropixelsprites: lazy lookup, rectangle reuse, flip/tint, and {count} catalog entries OK`)
