-- Run with: lune run tools/verify/rostertowerhub.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local source = fs.readFile("src/StarterPlayer/StarterPlayerScripts/TowerUI.client.luau")

local start = assert(string.find(source, "local function route(", 1, true))
local finish = assert(string.find(source, "local agendaDot", start, true))
local children = {}
local function register(parent, control)
	children[control.Name or control.name] = control
	control.Parent = parent
	return control
end

local hub = { Name = "Scroll" }
local opened = {}
local colors = { muted = "muted" }
luau.load(string.sub(source, start, finish - 1), {
	debugName = "Tower hub actions",
	environment = {
		hub = hub,
		GUTTER = 12,
		SURFACE = "slate",
		BORDER = "border",
		ICE = "ice",
		DIM = colors.muted,
		Faces = { Heading = "heading" },
		Viewport = { GAP_MIN = 8 },
		UDim2 = roblox.UDim2,
		TowerCampaignConfig = { WORLD_COUNT = 7 },
		PANEL_NAME = "Tower",
		AgendaConfig = { PANEL_NAME = "Agenda" },
		page = function(name, title, _, contentHeight)
			assert(name == "Hub" and title == "Tower Hub")
			hub.CanvasHeight = contentHeight
			return {}, {}, hub, {}
		end,
		button = function(parent, name, text, position, size, surface)
			return register(parent, { Name = name, Text = text, Position = position, Size = size, Surface = surface })
		end,
		label = function(parent, text, properties)
			properties.Text = text
			return register(parent, properties)
		end,
		WebtoonPanel = {
			frame = function(parent, properties)
				properties.Position, properties.Size = properties.position, properties.size
				return register(parent, properties)
			end,
		},
		PanelRouter = {
			opener = function(control, routeName)
				control.activate = function()
					table.insert(opened, routeName)
				end
			end,
		},
	},
})()

local story = children.Storyline
assert(story.Text == "Manhwa Worlds", "the campaign entry should name Manhwa Worlds")
assert(story.Parent == children.Campaign and story.Surface == "system", "the campaign is the primary action")
assert(children.CampaignDescription.Text == "Challenge bosses across 7 worlds.")
assert(children.Campaign.Position.Y.Offset < children.Challenges.Position.Y.Offset)
assert(children.Challenges.Position.Y.Offset < children.Roster.Position.Y.Offset)
assert(children.Roster.Position.Y.Offset < children.SideModes.Position.Y.Offset)
assert(children.WeeklyClimb.Position.Y.Offset == children.Raid.Position.Y.Offset, "weekly and Raid are grouped")

local routes = {
	Storyline = "Storyline",
	WeeklyClimb = "Tower",
	Raid = "Raid",
	SummoningHall = "SummoningHall",
	Heroes = "Heroes",
	Rankings = "Rankings",
	BossRush = "BossRush",
	Duels = "Duels",
	Feats = "Feats",
	Realm = "Realm",
	Alliance = "Alliance",
	SectTrials = "SectTrials",
	Agenda = "Agenda",
}

for name, routeName in routes do
	local control = assert(children[name], "missing hub action " .. name)
	control.activate()
	assert(opened[#opened] == routeName, name .. " must use its original route")
	assert(control.Size.Y.Offset >= 44, name .. " has a short touch target")
	for _, available in { 284, 512 } do
		local parentWidth = if control.Parent == hub then available else available + control.Parent.Size.X.Offset
		local w = control.Size.X.Scale * parentWidth + control.Size.X.Offset
		local x = control.Position.X.Scale * parentWidth + control.Position.X.Offset
		assert(w >= 44 and x >= 0 and x + w <= parentWidth, name .. " does not fit")
	end
	local y = control.Position.Y.Offset
	if control.Parent ~= hub then
		y += control.Parent.Position.Y.Offset
	end
	assert(y + control.Size.Y.Offset <= hub.CanvasHeight, name .. " is outside the scroll canvas")
end

print("rostertowerhub: primary campaign action, all 13 routes, section order, and touch layout OK")
