--!strict

-- Run with lune run tools/verify/rosterarenaui.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local root = "src/ReplicatedStorage"
local instances: { any } = {}
local function new(class: string): any
	local callbacks: { [string]: () -> () } = {}
	local instance = { ClassName = class, IsLoaded = false, callbacks = callbacks }
	function instance:GetPropertyChangedSignal(property: string)
		return {
			Connect = function(_, callback)
				callbacks[property] = callback
			end,
		}
	end
	function instance:SetAttribute(key: string, value: string)
		(self :: any)[key] = value
	end
	table.insert(instances, instance)
	return instance
end

local function node(path: string): any
	return setmetatable({ path = path }, {
		__index = function(_, key: string)
			return if key == "Parent" then node((path:gsub("/[^/]+$", ""))) else node(`{path}/{key}`)
		end,
	})
end
local modules: { [string]: any } = {
	[`{root}/Shared/UITheme`] = {
		Webtoon = {
			Faces = { Heading = roblox.Font.fromEnum(roblox.Enum.Font.Oswald) },
			TextSize = { Min = 15 },
		},
	},
}
local function load(target: any): any
	local path = target.path
	if modules[path] == nil then
		modules[path] = luau.load(fs.readFile(`{path}.luau`), {
			debugName = path,
			environment = {
				script = node(path),
				require = load,
				Instance = { new = new },
				Color3 = roblox.Color3,
				UDim2 = roblox.UDim2,
				Enum = roblox.Enum,
			},
		})()
	end
	return modules[path]
end

local portraits = load(node(`{root}/Shared/RosterPortraits`))
local ids = load(node(`{root}/Shared/RosterImageIds`))
local roster = load(node(`{root}/HeroRoster`))
assert(portraits.Images == ids, "portrait registry does not use the shared uploaded art")
local seen = {}
for _, hero in roster.LaunchHeroes do
	local image = assert(ids[hero.artKey], hero.id)
	assert(image:match("^rbxassetid://[1-9]%d+$") and not seen[image], hero.id)
	assert(portraits.resolve(hero.id).image == image, hero.id)
	seen[image] = true
end
for key, image in ids do
	assert(seen[image] and assert(roster.getHero(key)).artKey == key, key)
end
local gun = assert(portraits.resolve("char_0001"))
local jinwoo = assert(portraits.resolve("char_0100"))
assert(
	gun.name == "Gun Park"
		and gun.series == "Lookism"
		and gun.initials == "GP"
		and gun.image == "rbxassetid://107658834231435"
)
assert(
	jinwoo.name == "Sung Jinwoo"
		and jinwoo.series == "Solo Leveling"
		and jinwoo.initials == "SJ"
		and jinwoo.image == ids.char_0100
)
assert(portraits.resolve("fake_hero") == nil, "unknown hero resolved")

local color = roblox.Color3.new(1, 1, 1)
local holder = portraits.create("char_0001", color, color, 10)
local artwork, placeholder = instances[2], instances[3]
assert(holder.HeroId == "char_0001" and artwork.Parent == holder and placeholder.Parent == holder)
assert(artwork.Image == gun.image and placeholder.Text == "GP" and placeholder.Visible)
artwork.Image = jinwoo.image
artwork.callbacks.Image()
assert(placeholder.Visible, "placeholder disappeared before artwork loaded")
artwork.IsLoaded = true
artwork.callbacks.IsLoaded()
assert(not placeholder.Visible, "placeholder still showing over loaded artwork")
artwork.Image = ""
artwork.callbacks.Image()
assert(placeholder.Visible, "empty artwork did not restore the placeholder")

assert(
	portraits.resolve("char_0600_awakened").image == ids.char_0600,
	"base artwork did not carry to the awakened hero"
)
ids.char_0600_evolved = ""
assert(portraits.resolve("char_0600_awakened").image == nil, "empty awakening override did not restore placeholder")
ids.char_0600_evolved = nil

-- Full routing and actual viewport geometry are exercised by smoke.luau.
local arena = fs.readFile("src/StarterPlayer/StarterPlayerScripts/MurimArenaUI.client.luau")
luau.load(arena, { debugName = "MurimArenaUI.client" })
for _, contract in
	{
		'spotlight("char_0001",',
		'spotlight("char_0100",',
		"spotlightUI.setVisible(not showVs)",
		"PanelRouter.opener(towerButton, TOWER_HUB_PANEL)",
		'PanelRouter.opener(heroinesNav.button, "Heroes")',
		'PanelRouter.opener(prestigeNav.button, "Rebirth")',
		'PanelRouter.opener(summonButton, "SummoningHall")',
		'PanelRouter.opener(tutorialStagesNav.button, "Story")',
	}
do
	assert(string.find(arena, contract, 1, true), `missing Arena contract {contract}`)
end
print("rosterarenaui: named portrait slots, loading fallback, awakened art inheritance, and Arena destinations OK")
