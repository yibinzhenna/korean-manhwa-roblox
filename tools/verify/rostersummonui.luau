--!strict

-- Run with: lune run tools/verify/rostersummonui.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local function signal()
	local handlers = {}
	return {
		Connect = function(_self: any, handler: (...any) -> ())
			table.insert(handlers, handler)
		end,
		Fire = function(_self: any, ...: any)
			for _, handler in handlers do
				handler(...)
			end
		end,
	}
end

local objects: { any } = {}
local function new(class: string): any
	local object = {
		Name = class,
		Visible = true,
		Activated = signal(),
		GetPropertyChangedSignal = signal,
		FindFirstAncestorWhichIsA = function()
			return nil
		end,
	}
	table.insert(objects, object)
	return object
end

local function find(name: string): any
	for _, object in objects do
		if object.Name == name then
			return object
		end
	end
	error("Missing " .. name)
end

local env: { [string]: any } = {
	Color3 = roblox.Color3,
	ColorSequence = roblox.ColorSequence,
	Enum = roblox.Enum,
	Font = roblox.Font,
	UDim = roblox.UDim,
	UDim2 = roblox.UDim2,
	Vector2 = roblox.Vector2,
	TweenInfo = {
		new = function(time: number)
			return { Time = time }
		end,
	},
	Instance = { new = new },
	require = function(module: any)
		return module
	end,
	task = { delay = function() end, spawn = function() end },
}
local function load(path: string): any
	return luau.load(fs.readFile(path), { debugName = path, environment = env })()
end

local root: { [string]: any } = { Shared = {} }
env.script = { Parent = root }
root.HeroUpgradeConfig = load("src/ReplicatedStorage/HeroUpgradeConfig.luau")
root.Shared.Techniques = load("src/ReplicatedStorage/Shared/Techniques.luau")
root.HeroRoster = load("src/ReplicatedStorage/HeroRoster.luau")
root.Shared.UITheme = load("src/ReplicatedStorage/Shared/UITheme.luau")
root.Shared.Parent = root
env.script = { Parent = root.Shared }
root.Shared.RosterImageIds = load("src/ReplicatedStorage/Shared/RosterImageIds.luau")
root.Shared.RosterPortraits = load("src/ReplicatedStorage/Shared/RosterPortraits.luau")
root.HeroSpriteAssets = {
	CreateHeroFigure = function(id: string, _faction: any, options: any)
		assert(id == "char_0001" and options.exact, "the guide must use Gun Park's exact roster figure")
		local figure = new("Frame")
		figure.Name = options.name
		return figure
	end,
}

local phone = false
local sheetOptions: any = nil
local routerOptions: any = nil
local now = 1760000000
local calls: { any } = {}
local sync, result = signal(), signal()
local requests = {
	Action = {
		FireServer = function(_self: any, ...: any)
			table.insert(calls, table.pack(...))
		end,
	},
	Sync = { OnClientEvent = sync },
	Result = { OnClientEvent = result },
}
root.Shared.SummoningRemotes = {
	PANEL_NAME = "SummoningHall",
	ACTION = "Action",
	SYNC = "Sync",
	RESULT = "Result",
	Actions = { Sync = "Sync", Summon = "Summon", Wish = "Wish" },
	getRemote = function(name: string)
		return requests[name]
	end,
}
root.Shared.SummoningConfig = {
	SINGLE_COUNT = 1,
	MULTI_COUNT = 10,
	ACCRUAL_CAP = 10,
	EDICT_INTERVAL = 600,
	getCost = function(count: number)
		return count
	end,
	nextWish = function()
		return "char_0001"
	end,
}
root.Shared.InfoTip = { attachBeside = function() end }
root.Shared.PanelRouter = {
	backdrop = function()
		return new("Frame")
	end,
	register = function(name: string, options: any)
		assert(name == "SummoningHall", "the arena summon entry point changed")
		routerOptions = options
	end,
}
root.Shared.PhoneSheet = {
	attach = function(options: any)
		sheetOptions = options
		return {
			hosted = function()
				return false
			end,
		}
	end,
}
root.Shared.Viewport = {
	isPhone = function()
		return phone
	end,
	TOUCH_MIN = 44,
}
root.Shared.WebtoonPanel = {
	dress = function() end,
	button = function(button: any, options: any)
		button.Text = options.text
	end,
	frame = function(parent: any, options: any)
		local frame = new("Frame")
		frame.Name, frame.Parent, frame.Size, frame.Position = options.name, parent, options.size, options.position
		return frame
	end,
	caption = function(parent: any, options: any)
		local frame = new("Frame")
		frame.Name, frame.Parent = options.name, parent
		return { root = frame, text = new("TextLabel"), tag = new("TextLabel"), accent = new("Frame") }
	end,
	gutterDivider = function()
		return new("Frame")
	end,
	tweenInfo = function()
		return {}
	end,
	isReducedMotion = function()
		return true
	end,
}
local reveal = new("Frame")
reveal.Visible = false
local receipt: any = nil
local repeatRecruit = function() end
env.script = {
	Parent = {
		WaitForChild = function() end,
		SummonReveal = {
			mount = function(_body: any, _onPlay: any, onRepeat: () -> ())
				repeatRecruit = onRepeat
				return {
					view = reveal,
					layout = function()
						return 300
					end,
					finish = function()
						reveal.Visible = false
					end,
					setReceipt = function(value: any)
						receipt = value
					end,
					setActions = function() end,
					present = function()
						reveal.Visible = true
					end,
				}
			end,
		},
		SummonRevealTimeline = {
			receipt = function(...: any)
				return table.pack(...)
			end,
		},
	},
}
local services: { [string]: any } = {
	Players = { LocalPlayer = {
		WaitForChild = function()
			return new("PlayerGui")
		end,
	} },
	ReplicatedStorage = root,
	TweenService = {},
	Workspace = {
		GetServerTimeNow = function()
			return now
		end,
	},
}
env.game = {
	GetService = function(_self: any, name: string)
		return services[name]
	end,
}

load("src/StarterPlayer/StarterPlayerScripts/SummoningHallUI.client.luau")
routerOptions.onOpen()
assert(sheetOptions.style == "webtoon", "Recruitment did not opt into the system phone sheet")
assert(find("GuideName").Text == "Gun Park" and find("GuideFigure").Parent ~= nil)

local odds = {
	base = { Rare = 80, Epic = 16, Legendary = 3.5, Mythic = 0.5 },
	multiFloor = { Rare = 80, Epic = 16, Legendary = 3.5, Mythic = 0.5 },
	pity = { Rare = 0, Epic = 0, Legendary = 93, Mythic = 7 },
	featuredShare = 0.5,
}
local standard = {
	featuredHeroId = "char_0002",
	costPerPull = 2,
	pity = 4,
	pityThreshold = 50,
	pityRarity = "Legendary",
	multiFloorRarity = "Rare",
	firstMultiSpread = true,
	odds = odds,
}
local limited = table.clone(standard) :: any
limited.id, limited.featuredHeroId, limited.costPerPull = "rotation", "char_0001", 3
limited.pity, limited.startsAt, limited.endsAt = 17, now - 360, now + 7200
local state = {
	edicts = 20,
	revision = 21,
	totalPulls = 4,
	nextEdictIn = 270,
	featuredHeroId = "char_0001",
	standard = standard,
	limited = limited,
}
sync:Fire(state)
assert(find("FeaturedHeroName").Text == "Daniel Park (Big)", "the card ignored its banner's featured hero")
assert(find("FeaturedHeroDetail").Text == "50% of Mythic rolls*", "the card ignored its banner's odds")
assert(find("SingleSummon").Active and find("MultiSummon").Active, "affordable recruits are disabled")
find("DestinedHero").Activated:Fire()
assert(calls[#calls][1] == "Wish" and calls[#calls][2] == "char_0001", "Wish stopped routing to the server")
find("MultiSummon").Activated:Fire()
local standardRequest = calls[#calls]
assert(standardRequest[1] == "Summon" and standardRequest[2] == 10 and standardRequest[3] == nil)
assert(standardRequest[4] == 21, "the Standard request lost the snapshot revision")

result:Fire({ count = 10 })
assert(not find("FeaturedRoster").Visible and receipt[2] == 20, "results did not replace the feature card")
repeatRecruit()
assert(calls[#calls][1] == "Summon" and calls[#calls][2] == 10, "repeat did not preserve the result count")
result:Fire({ count = 10 })
find("SkipAnimation").Activated:Fire()
routerOptions.onClose()
routerOptions.onOpen()

find("LimitedTab").Activated:Fire()
assert(find("FeaturedHeroName").Text == "Gun Park" and find("PityCount").Text == "Pity 17 / 50")
assert(find("SingleSummon").Active and not find("MultiSummon").Active, "Limited lost its own affordability")
find("SingleSummon").Activated:Fire()
local limitedRequest = calls[#calls]
assert(limitedRequest[1] == "Summon" and limitedRequest[2] == 1 and limitedRequest[3] == "rotation")
assert(limitedRequest[4] == 21, "the Limited request lost the snapshot revision")
result:Fire({ count = 1, bannerId = "rotation" })
assert(receipt[2] == 3 and receipt[6] == "Limited", "Limited receipt lost its cost or pity scope")
limited.endsAt = now
sync:Fire(state)
assert(not find("SingleSummon").Active and not find("MultiSummon").Active, "expired recruits remain enabled")

phone = true
reveal.Visible = false
local feature, controls, terms = find("FeaturedRoster"), find("Altar"), find("BannerPanel")
local wish, skip, toast = find("DestinedHero"), find("SkipAnimation"), find("Toast")
local treasury, pity = find("EdictsPanel"), find("PityPanel")
local wishHero
for _, hero in root.HeroRoster.LaunchHeroes do
	if hero.rarity == "Legendary" and (not wishHero or #hero.name > #wishHero.name) then
		wishHero = hero
	end
end
assert(wishHero, "no eligible standard Wish hero")
state.wishHeroId = wishHero.id
find("StandardTab").Activated:Fire()
sync:Fire(state)
assert(wish.Text == "Wish Target: " .. wishHero.name and wish.Active and wish.TextWrapped)

local function right(item: any, parentWidth: number): number
	return item.Position.X.Offset
		+ item.Position.X.Scale * parentWidth
		+ item.Size.X.Offset
		+ item.Size.X.Scale * parentWidth
end

local function bottom(item: any): number
	return item.Position.Y.Offset + item.Size.Y.Offset
end

for _, safeWidth in { 320, 366, 390 } do
	local roomWidth = safeWidth - 16
	local phoneSize = sheetOptions.measure(roblox.Vector2.new(roomWidth, 600))
	local contentWidth = roomWidth - 28
	assert(phoneSize.X == roomWidth and bottom(feature) < controls.Position.Y.Offset)
	assert(bottom(controls) < terms.Position.Y.Offset, "phone sections overlap")
	for _, name in { "SingleSummon", "MultiSummon", "SkipAnimation", "DestinedHero" } do
		local action = find(name)
		assert(action.Size.Y.Offset >= 44, name .. " is under the phone touch minimum")
		assert(right(action, contentWidth) <= contentWidth, name .. " extends past its column")
	end
	assert(wish.Position.X.Offset == 0 and right(wish, contentWidth) == contentWidth, "Wish text needs the full row")
	assert(skip.Position.X.Offset == 0 and right(skip, contentWidth) == contentWidth, "Skip needs the full row")
	assert(bottom(wish) < skip.Position.Y.Offset and bottom(skip) < treasury.Position.Y.Offset)
	assert(bottom(treasury) < pity.Position.Y.Offset and bottom(pity) < toast.Position.Y.Offset)
	assert(bottom(toast) < controls.Size.Y.Offset, "notice is clipped by the controls section")
end
wish.Activated:Fire()
assert(calls[#calls][1] == "Wish", "the compact Wish action lost its handler")
find("LimitedTab").Activated:Fire()
assert(wish.Text == "Wish: Standard Banner Only" and not wish.Active, "Limited incorrectly enables a Wish")
local callsBefore = #calls
wish.Activated:Fire()
assert(#calls == callsBefore, "Limited Wish sent a request")

sheetOptions.measure(roblox.Vector2.new(734, 300))
assert(wish.Position == roblox.UDim2.fromOffset(186, 152) and wish.Size == roblox.UDim2.new(1, -186, 0, 44))
assert(skip.Position == roblox.UDim2.fromOffset(0, 152) and skip.Size == roblox.UDim2.fromOffset(176, 44))
assert(treasury.Position.Y.Offset == 208 and pity.Position.Y.Offset == 324 and toast.Position.Y.Offset == 458)
phone = false
sheetOptions.measure(roblox.Vector2.new(1000, 660))
assert(wish.Position == roblox.UDim2.fromOffset(186, 402) and skip.Position == roblox.UDim2.fromOffset(0, 402))
assert(treasury.Position.Y.Offset == 56 and pity.Position.Y.Offset == 172 and toast.Position.Y.Offset == 458)

print("roster summon UI: featured choice, Gun Park, compact controls, server costs, Wish and result receipt verified")
