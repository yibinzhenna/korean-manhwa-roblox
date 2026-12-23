--!strict

-- Run from the project root with lune run tools/verify/summonreceipt.luau.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local function signal(): any
	local listener: ((...any) -> ())? = nil
	return {
		Connect = function(_, callback: (...any) -> ())
			listener = callback
			return {
				Disconnect = function()
					listener = nil
				end,
			}
		end,
		fire = function(...: any)
			if listener then
				listener(...)
			end
		end,
		isConnected = function(): boolean
			return listener ~= nil
		end,
	}
end

local function instance(className: string): any
	local props: { [string]: any } = {
		Name = className,
		Activated = signal(),
		Destroying = signal(),
	}
	local children: { any } = {}
	local object = setmetatable({}, {
		__index = props,
		__newindex = function(self, key, value)
			props[key] = value
			if key == "Parent" and value then
				table.insert(value:GetChildren(), self)
			end
		end,
	})
	function props:GetChildren()
		return children
	end
	function props:Destroy()
		props.Destroying.fire()
		local siblings = props.Parent:GetChildren()
		table.remove(siblings, table.find(siblings, self))
	end
	function props:SetAttribute(_name: string, _value: any) end
	return object
end

local function find(root: any, name: string): any?
	for _, child in root:GetChildren() do
		if child.Name == name then
			return child
		end
		local found = find(child, name)
		if found then
			return found
		end
	end
	return nil
end

local timeline = luau.load(fs.readFile("src/StarterPlayer/StarterPlayerScripts/SummonRevealTimeline.luau"))()
local color = roblox.Color3.fromRGB(48, 105, 150)
local font = roblox.Font.fromEnum(roblox.Enum.Font.Gotham)
local heart = signal()
local reducedMotion = false
local assets = {
	CreateSpriteLabel = function(id: string, _faction: string?, options: any)
		assert(options.exact and options.name == "SummonArtwork")
		local portrait = instance("ImageLabel")
		portrait.Name = options.name
		portrait.Image = id
		portrait.Size = options.size
		portrait.Parent = options.parent
		return portrait
	end,
	CreateHeroFigure = function()
		error("an available exact upload must not use the battle fallback")
	end,
}
local theme = {
	Webtoon = {
		Colors = setmetatable({}, {
			__index = function()
				return color
			end,
		}),
		Faces = setmetatable({}, {
			__index = function()
				return font
			end,
		}),
		Sizes = { Border = 2, BorderHeavy = 3, CornerRadius = 5 },
		TextSize = { Caption = 15, Button = 18, Heading = 26 },
	},
	webtoonTextOn = function()
		return color
	end,
}
local roster = {
	Rarities = {
		Rare = { order = 1, label = "Rare", color = color },
		Mythic = { order = 4, label = "Mythic", color = color },
	},
	getHero = function(id: string)
		return { id = id, name = id, faction = "test", title = "Fighter" }
	end,
	getStarUpCost = function()
		return 30
	end,
}
local shared = {
	SummoningRemotes = {},
	UITheme = theme,
	WebtoonPanel = {
		isReducedMotion = function()
			return reducedMotion
		end,
		button = function() end,
	},
}
local services = {
	RunService = { Heartbeat = heart },
	ReplicatedStorage = {
		AudioConfig = { Cues = {}, cue = function() end },
		HeroRoster = roster,
		HeroSpriteAssets = assets,
		Shared = shared,
	},
}
local defaultPath = "src/StarterPlayer/StarterPlayerScripts/SummonReveal.luau"
local revealModule = luau.load(fs.readFile(defaultPath), {
	debugName = defaultPath,
	environment = {
		Color3 = roblox.Color3,
		ColorSequence = roblox.ColorSequence,
		Enum = roblox.Enum,
		UDim = roblox.UDim,
		UDim2 = roblox.UDim2,
		Vector2 = roblox.Vector2,
		Instance = { new = instance },
		game = {
			GetService = function(_, key: string)
				return (services :: any)[key]
			end,
		},
		script = { Parent = {
			WaitForChild = function() end,
			SummonRevealTimeline = timeline,
		} },
		require = function(value)
			return value
		end,
	},
})()

local root = instance("Frame")
local repeats = 0
local played = false
local tried: { string } = {}
local function onPlaying(playing: boolean)
	played = playing
end
local reveal = revealModule.mount(root, onPlaying, function()
	repeats += 1
end, function(id: string)
	assert(not (find(root, "Results") :: any).Visible, "first-fight intent preceded dismiss")
	table.insert(tried, id)
end)
local view = reveal.view
local try = assert(find(view, "TryInBattle"))
local back = assert(find(view, "ReturnToHall"))
local show = assert(find(view, "RevealControl"))
local again = assert(find(view, "SummonAgain"))
local function pull(id: string, rarity: string, new: boolean, shards: number)
	return {
		heroId = id,
		rarity = rarity,
		isNew = new,
		pity = false,
		shardsGained = shards,
		shardsOwned = shards,
		stars = 1,
	}
end
local result = {
	count = 10,
	pulls = {
		pull("First fighter", "Rare", true, 0),
		pull("Top fighter", "Mythic", true, 0),
		pull("Top fighter", "Mythic", false, 6),
		pull("Other fighter", "Rare", false, 1),
		pull("Other fighter", "Rare", false, 1),
		pull("Other fighter", "Rare", false, 1),
		pull("Other fighter", "Rare", false, 1),
		pull("Other fighter", "Rare", false, 1),
		pull("Other fighter", "Rare", false, 1),
		pull("Other fighter", "Rare", false, 1),
	},
}
reveal.setReceipt("Standard Banner · 10 Tickets spent · 5 left · Standard Pity 0/50")
reveal.setActions(true, true, 10)
reveal.present(result, false, "First fighter")
assert(view.Visible and played and try.Visible and not try.Interactable and heart.isConnected())
try.Activated.fire()
assert(#tried == 0, "first fight could start during the reveal")
show.Activated.fire()
assert(
	view.Visible and not played and try.Interactable and not heart.isConnected(),
	"skipping should finish the reveal without closing the receipt"
)
local cardOne, cardTwo, cardThree, cardFour =
	find(view, "Card1"), find(view, "Card2"), find(view, "Card3"), find(view, "Card4")
assert((find(cardOne, "HeroName") :: any).Text == "First fighter")
assert((find(cardTwo, "HeroName") :: any).Text == "Top fighter")
assert(find(cardTwo, "TopPull") and not find(cardThree, "TopPull"), "strongest ties should favor earliest pull")
assert((find(view, "ResultTitle") :: any).Text == "Top pull · Top fighter")
assert((find(cardThree, "PullOutcome") :: any).Text == "Duplicate")
assert((find(cardThree, "ShardConversion") :: any).Text == "+6 shards")
assert((find(cardThree, "SummonArtwork") :: any).Size.X.Offset >= 90, "summon art is too small")
assert((find(cardFour, "ShardConversion") :: any).Text == "+1 shard")
assert((find(cardThree, "ShardProgress") :: any).Text == "6/30 to 2★")
assert((find(view, "Summary") :: any).Text == "2 new · 8 duplicates · +13 shards")
assert(reveal.layout(920, false) <= 546, "desktop ten-pull results extend past the Hall body")
reveal.layout(320, true)
assert((find(view, "Receipt") :: any).Size.Y.Offset >= 38, "phone receipt must allow multiple lines")
for _, button in { try, show, back, again } do
	assert(button.Size.X.Offset >= 44 and button.Size.Y.Offset >= 44, "phone action is smaller than 44 px")
end
assert(again.Position.X.Offset + again.Size.X.Offset <= try.Position.X.Offset, "phone actions overlap")
again.Activated.fire()
assert(repeats == 1, "eligible Try in battle hid repeat recruitment")
reveal.setActions(false, false, 0)
assert(again.Text == "Recruit Again" and not again.Interactable, "missing quote looked like a free recruit")
try.Activated.fire()
assert(#tried == 0 and view.Visible, "pending state needs to block the handoff")
reveal.setActions(true, false, 10)
try.Activated.fire()
assert(not view.Visible and tried[1] == "First fighter" and #tried == 1)
try.Activated.fire()
assert(#tried == 1, "dismissed receipt could hand off twice")

reducedMotion = true
reveal.present(result, false, "Other fighter")
assert(view.Visible and not played and not try.Visible and not show.Interactable and not heart.isConnected())
back.Activated.fire()
assert(not view.Visible and #tried == 1, "ordinary reduced-motion dismiss triggered a handoff")
reveal.present(result, false, "Top fighter")
assert(view.Visible and try.Visible and try.Interactable and not heart.isConnected())
reveal.dismiss()
reveal.dismiss()
assert(not view.Visible and #tried == 1, "Hall-wide dismissal should close without a handoff")

local single = { count = 1, pulls = { pull("Solo fighter", "Rare", true, 0) } }
reveal.present(single, false, "Solo fighter")
assert(not find(view, "TopPull") and (find(view, "ResultTitle") :: any).Text == "Recruitment results")
try.Activated.fire()
assert(not view.Visible and tried[2] == "Solo fighter" and #tried == 2, "reduced-motion handoff did not dismiss")

print("summonreceipt: strongest pull, paid duplicate shards, phone actions, and receipt close order OK")
