--!strict

-- Exercise the opt-in press response without allocating a render tree in headless verification.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local function signal(): any
	local callbacks = {}
	return {
		Connect = function(_: any, callback: () -> ())
			table.insert(callbacks, callback)
		end,
		fire = function()
			for _, callback in callbacks do
				callback()
			end
		end,
	}
end

local reduceMotion = false
local instanceCount, tweenCount, playCount, destroyCount = 0, 0, 0, 0
local button: any = { Activated = signal(), Destroying = signal(), ZIndex = 10 }
local accent: any = nil
function button:FindFirstChild(name: string): any
	return if accent and accent.Name == name then accent else nil
end

local services = {
	Players = { LocalPlayer = {
		GetAttribute = function()
			return reduceMotion
		end,
	} },
	GuiService = { ReducedMotionEnabled = false },
	TweenService = {
		Create = function(_: any, target: any, _: any, goals: any)
			assert(target == accent and goals.BackgroundTransparency == 1)
			tweenCount += 1
			return {
				Play = function()
					assert(accent.BackgroundTransparency < 1)
					playCount += 1
				end,
				Cancel = function() end,
				Destroy = function()
					destroyCount += 1
				end,
			}
		end,
	},
}

local theme = { Webtoon = { Colors = { SystemCyan = roblox.Color3.fromRGB(103, 215, 255) } } }
local path = "src/ReplicatedStorage/Shared/WebtoonPanel.luau"
local panel = luau.load(fs.readFile(path), {
	debugName = path,
	environment = {
		game = {
			GetService = function(_: any, name: string): any
				return (services :: any)[name]
			end,
		},
		script = { Parent = { UITheme = theme, Viewport = {} } },
		require = function(value: any): any
			return value
		end,
		Instance = {
			new = function(className: string): any
				assert(className == "Frame")
				instanceCount += 1
				accent = {}
				return accent
			end,
		},
		UDim2 = roblox.UDim2,
		Enum = roblox.Enum,
		TweenInfo = {
			new = function(seconds: number, easing: Enum.EasingStyle): any
				assert(seconds == 0.18 and easing == roblox.Enum.EasingStyle.Quad)
				return {}
			end,
		},
	},
})()

panel.bindPress(button)
panel.bindPress(button)
assert(accent.Parent == button and not accent.Active and not accent.Selectable)
for _ = 1, 200 do
	button.Activated.fire()
end
assert(instanceCount == 1 and tweenCount == 1 and playCount == 200, "repeat presses reuse one accent and tween")

reduceMotion = true
button.Activated.fire()
assert(playCount == 200 and accent.BackgroundTransparency == 1, "reduced motion skips and clears the accent")
reduceMotion = false
services.GuiService.ReducedMotionEnabled = true
button.Activated.fire()
assert(playCount == 200, "Roblox reduced motion also skips the accent")

button.Destroying.fire()
assert(destroyCount == 1, "destroying the control releases its tween")
print("webtoonpress: 200 presses reuse one accent and tween; reduced motion and cleanup pass")
