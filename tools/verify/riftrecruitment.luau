--!strict

-- Run with: lune run tools/verify/riftrecruitment.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local function signal()
	local handlers: { (...any) -> () } = {}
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

local instances: { any } = {}
local function instance(className: string): any
	local self = {
		ClassName = className,
		Name = className,
		AbsoluteSize = roblox.Vector2.new(844, 390),
		Activated = signal(),
		MouseEnter = signal(),
		MouseLeave = signal(),
		Event = signal(),
	}
	local object: any = self
	function object:FindFirstChild(name: string): any
		for _, child in instances do
			if child.Parent == self and child.Name == name then
				return child
			end
		end
		return nil
	end
	object.WaitForChild = object.FindFirstChild
	function object:FindFirstChildOfClass(class: string): any
		for _, child in instances do
			if child.Parent == self and child.ClassName == class then
				return child
			end
		end
		return nil
	end
	function object:GetPropertyChangedSignal(_key: string)
		return signal()
	end
	function object:Destroy()
		for _, child in instances do
			if child.Parent == self then
				child:Destroy()
			end
		end
		object.Parent = nil
	end
	function object:Fire(...)
		self.Event:Fire(...)
	end
	table.insert(instances, object)
	return object
end

local env: { [string]: any } = {
	Color3 = roblox.Color3,
	ColorSequence = roblox.ColorSequence,
	Enum = roblox.Enum,
	Font = roblox.Font,
	NumberSequence = roblox.NumberSequence,
	NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
	UDim = roblox.UDim,
	UDim2 = roblox.UDim2,
	Vector2 = roblox.Vector2,
	Instance = { new = instance },
	TweenInfo = { new = function() end },
	task = { wait = function() end },
}
local function load(path: string): any
	return luau.load(fs.readFile(path), { debugName = path, environment = env })()
end

local theme = load("src/ReplicatedStorage/Shared/UITheme.luau")
local summons = load("src/ReplicatedStorage/Shared/Summons.luau")
local getManual = summons.getManual
local resolutions, vfx, tweens = 0, 0, 0
summons.getManual = function(id: string)
	resolutions += 1
	return getManual(id)
end

local player = instance("Player")
local playerGui = instance("PlayerGui")
playerGui.Parent = player
player.GetAttribute = function(_self: any, name: string)
	return name == "ReduceMotion"
end
local results = signal()
local requests: { string } = {}
local remotes = {
	SummonResult = { OnClientEvent = results },
	RequestSummon = {
		FireServer = function(_self: any, kind: string)
			table.insert(requests, kind)
		end,
	},
}
local function countVfx()
	vfx += 1
end
local services: { [string]: any } = {
	GuiService = {},
	Players = { LocalPlayer = player },
	ReplicatedStorage = {
		Shared = {
			CharacterArt = {
				GetRarityStyle = function()
					return { frame = theme.Colors.Gold, glow = theme.Colors.Gold }
				end,
				BuildSealStamp = function()
					return instance("TextLabel")
				end,
			},
			Characters = {
				get = function()
					error("tutorial pulled legacy companion metadata")
				end,
			},
			MurimVFX = { PlayPetalScatter = countVfx, PlayInkRipple = countVfx },
			Remotes = {
				RequestSummon = "RequestSummon",
				SummonResult = "SummonResult",
				GetRemote = function(name: string)
					return remotes[name]
				end,
			},
			UITheme = theme,
			Summons = summons,
		},
	},
	TweenService = {
		Create = function(_self: any, object: any, _info: any, props: { [string]: any })
			return {
				Play = function()
					tweens += 1
					for key, value in props do
						object[key] = value
					end
				end,
			}
		end,
	},
}
env.game = {
	GetService = function(_self: any, name: string)
		return services[name]
	end,
}
env.require = function(module: any)
	return module
end

local ui = load("src/StarterPlayer/StarterPlayerScripts/SummonUI.luau")
local closures: { boolean } = {}
ui.AnimationClosed:Connect(function(isTutorial: boolean)
	assert(not playerGui:FindFirstChild("SummonReveal"), "completion fired before the reveal was removed")
	table.insert(closures, isTutorial)
end)

local tutorial = {
	isTutorial = true,
	highestRarity = "legendary",
	pulls = { { kind = "manual", id = "iron_palm" }, { kind = "character", id = "legacy_companion" } },
}
local normal = { isTutorial = false, highestRarity = "common", pulls = { { kind = "manual", id = "iron_palm" } } }
results:Fire(tutorial)
local reveal = assert(playerGui:FindFirstChild("SummonReveal"))
local overlay = assert(reveal:FindFirstChild("RecruitmentOverlay"))
local panel = assert(overlay:FindFirstChild("RecruitmentConfirmation"))
local continueButton = assert(panel:FindFirstChild("ContinueButton"))
assert(panel:FindFirstChild("Title").Text == "Recruitment active")
assert(string.find(panel:FindFirstChild("NextStep").Text, "Starter Draft", 1, true))
assert(reveal:FindFirstChild("AnimationOverlay") == nil, "tutorial displayed the legacy reveal")
assert(resolutions == 0 and vfx == 0, "tutorial entered legacy pull resolution or VFX")
assert(panel.GroupTransparency == 0 and tweens == 0, "tutorial ignored reduced motion")
assert(continueButton.Size.Y.Scale == 0 and continueButton.Size.Y.Offset >= 44, "Continue is under 44px tall")
local constraint = assert(panel:FindFirstChildOfClass("UISizeConstraint"))
for _, viewport in { roblox.Vector2.new(320, 568), roblox.Vector2.new(844, 390), roblox.Vector2.new(1366, 768) } do
	local panelWidth = math.min(panel.Size.X.Scale * viewport.X + panel.Size.X.Offset, constraint.MaxSize.X)
	local panelHeight = math.min(panel.Size.Y.Scale * viewport.Y + panel.Size.Y.Offset, constraint.MaxSize.Y)
	local buttonWidth = continueButton.Size.X.Scale * panelWidth + continueButton.Size.X.Offset
	assert(panelWidth <= viewport.X and panelHeight <= viewport.Y and buttonWidth >= 44, "recruitment overflows")
end

results:Fire(tutorial)
results:Fire(normal)
assert(playerGui:FindFirstChild("SummonReveal") == reveal and resolutions == 0 and #closures == 0)
continueButton.Activated:Fire()
continueButton.Activated:Fire()
results:Fire(tutorial)
assert(#closures == 1 and closures[1] == true and not playerGui:FindFirstChild("SummonReveal"))

ui.ToggleSummonUI()
local legacyPanel = assert(playerGui:FindFirstChild("SummonPanel")):FindFirstChild("PanelFrame")
assert(legacyPanel:FindFirstChild("TitleLabel").Text == "Martial Summon")
legacyPanel:FindFirstChild("SingleButton").Activated:Fire()
legacyPanel:FindFirstChild("MultiButton").Activated:Fire()
assert(table.concat(requests, ",") == "single,multi", "legacy summon requests changed")
results:Fire(normal)
local legacyReveal = assert(playerGui:FindFirstChild("SummonReveal")):FindFirstChild("AnimationOverlay")
local card = legacyReveal:FindFirstChild("CenterFrame"):FindFirstChild("Card_iron_palm")
assert(card and resolutions == 1 and vfx > 0, "the normal summon lost its card reveal")
legacyReveal:FindFirstChild("CloseButton").Activated:Fire()
assert(#closures == 2 and closures[2] == false, "the normal reveal did not report its own completion")

print("rift recruitment: tutorial confirmation, mobile bounds, one completion and legacy summon verified")
