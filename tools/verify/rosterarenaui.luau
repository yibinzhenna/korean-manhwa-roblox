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
assert(next(portraits.Images) == nil, "release must start with no artwork URIs")
local gun = assert(portraits.resolve("char_0001"))
local jinwoo = assert(portraits.resolve("char_0100"))
assert(gun.name == "Gun Park" and gun.series == "Lookism" and gun.initials == "GP" and gun.image == nil)
assert(
	jinwoo.name == "Sung Jinwoo"
		and jinwoo.series == "Solo Leveling"
		and jinwoo.initials == "SJ"
		and jinwoo.image == nil
)
assert(portraits.resolve("fake_hero") == nil, "unknown hero resolved")

local color = roblox.Color3.new(1, 1, 1)
local holder = portraits.create("char_0001", color, color, 10)
local artwork, placeholder = instances[2], instances[3]
assert(holder.HeroId == "char_0001" and artwork.Parent == holder and placeholder.Parent == holder)
assert(artwork.Image == "" and placeholder.Text == "GP" and placeholder.Visible)
local uri = "rbxasset://textures/ui/GuiImagePlaceholder.png"
artwork.Image = uri
artwork.callbacks.Image()
assert(placeholder.Visible, "placeholder disappeared before artwork loaded")
artwork.IsLoaded = true
artwork.callbacks.IsLoaded()
assert(not placeholder.Visible, "placeholder still showing over loaded artwork")
artwork.Image = ""
artwork.callbacks.Image()
assert(placeholder.Visible, "empty artwork did not restore the placeholder")

portraits.Images.char_0600 = uri
assert(portraits.resolve("char_0600_awakened").image == uri, "base artwork did not carry to the awakened hero")
portraits.Images.char_0600_awakened = ""
assert(portraits.resolve("char_0600_awakened").image == nil, "empty awakening override did not restore placeholder")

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
