-- Run from the repo root with lune run tools/verify/energytween.luau.
-- Exercise the arena's own meter code with tweens that wait for an explicit update.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local source = fs.readFile(process.args[1] or "src/StarterPlayer/StarterPlayerScripts/MurimArenaUI.client.luau")
local start = source:find("local function stopEnergyTween", 1, true)
	or source:find("local function clearField", 1, true)
local finish = source:find("-- A boss starts or stops gathering force", start, true)
local reducedMotion = false
local animations = {}
local views = {}
local setEnergy, clearField = luau.load(source:sub(start, finish - 1) .. "\nreturn setEnergy, clearField", {
	environment = {
		views = views,
		UDim2 = {
			fromScale = function(x)
				return x
			end,
		},
		UITheme = { Colors = { Gold = "gold" } },
		C = { Jade = "jade" },
		WebtoonPanel = {
			isReducedMotion = function()
				return reducedMotion
			end,
		},
		tween = function(target, _, goals)
			local animation = {}
			function animation:Cancel()
				self.cancelled = true
			end
			function animation:Destroy()
				self.destroyed = true
			end
			function animation:finish()
				if not self.cancelled then
					target.Size = goals.Size
				end
			end
			table.insert(animations, animation)
			return animation
		end,
	},
})()

local view = { energyFill = { Size = 0 }, alive = true }
setEnergy(view, 0)
setEnergy(view, 1)
setEnergy(view, 1)
assert(#animations == 1, "an identical target allocated another tween")
setEnergy(view, 0)
animations[1]:finish()
assert(view.energyFill.Size == 0 and animations[1].destroyed, "superseded tween overwrote the displayed size")
setEnergy(view, 1)
reducedMotion = true
setEnergy(view, 0.25)
animations[2]:finish()
assert(view.energyFill.Size == 0.25 and animations[2].destroyed, "superseded tween overwrote the reduced-motion size")
reducedMotion = false
setEnergy(view, 0.5)
view.container = {
	Destroy = function()
		assert(animations[3].destroyed, "field was destroyed before stopping its energy tween")
	end,
}
views.a1 = view
clearField()
assert(next(views) == nil)
view.alive = false
setEnergy(view, 0.9)
assert(#animations == 3, "dead unit started a tween")
print("Energy meter: latest target, deduplication, reduced motion, and teardown checks passed")
