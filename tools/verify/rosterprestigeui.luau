-- Run with: lune run tools/verify/rosterprestigeui.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local source = fs.readFile("src/StarterPlayer/StarterPlayerScripts/RebirthUI.client.luau")
local function section(first: string, last: string): string
	local start = assert(string.find(source, first, 1, true))
	local finish = assert(string.find(source, last, start, true))
	return string.sub(source, start, finish - 1)
end

local modules = {}
local environment = {
	script = { Parent = modules },
	require = function(module)
		return module
	end,
}
for _, module in { "DaoTreeConfig", "RebirthConfig", "RebirthPreview" } do
	modules[module] = luau.load(fs.readFile(`src/ReplicatedStorage/{module}.luau`), { environment = environment })()
end

local actions = {}
local delays = {}
local liveStage: number? = nil
local function node()
	return { Position = roblox.UDim2.new(), Size = roblox.UDim2.fromOffset(44, 44) }
end

local button = node()
button.Activated = {
	Connect = function(self, callback)
		self.press = callback
	end,
}

local rowNames, rowValues = {}, {}
for _, id in modules.RebirthPreview.ROW_ORDER do
	rowNames[id], rowValues[id] = node(), node()
end
local refs = {
	preview = node(),
	resets = node(),
	kept = node(),
	spoilsButton = node(),
	treeButton = node(),
	rebirthButton = button,
	subtitle = node(),
	sealsLabel = node(),
	bonusLabel = node(),
	countLabel = node(),
	readyDot = node(),
	stageLabel = node(),
	trackFill = node(),
	cueLabel = node(),
}
refs.preview.Position = roblox.UDim2.fromOffset(16, 300)
local env = table.clone(refs)
env.previewLabels, env.previewValues = rowNames, rowValues
env.RebirthConfig, env.RebirthPreview = modules.RebirthConfig, modules.RebirthPreview
env.STAGE_ATTRIBUTE = "BattleHighestStage"
env.player = {
	GetAttribute = function(_, key)
		assert(key == "BattleHighestStage")
		return liveStage
	end,
}
env.UDim, env.UDim2, env.Vector2 = roblox.UDim, roblox.UDim2, roblox.Vector2
env.SCROLL_SIZE = roblox.Vector2.new(460, 756)
env.scroll = node()
env.Actions = { Rebirth = "Rebirth" }
env.actionRemote = {
	FireServer = function(_, action)
		table.insert(actions, action)
	end,
}
env.task = {
	delay = function(seconds, callback)
		table.insert(delays, { seconds = seconds, callback = callback })
	end,
}
env.pulsePrestige = function() end
env.CONFIRM_SECONDS, env.NOTICE_SECONDS = 5, 3
env.Webtoon = { Colors = { TextLight = "light" } }
for _, color in { "MUTED", "SUCCESS", "WARNING", "DANGER", "SURFACE", "ICE", "PRIMARY" } do
	env[color] = color
end

local harness = luau.load([[
	local snapshot
	local confirming, confirmToken = false, 0
	local noticeActive, noticeToken = false, 0
]] .. section("local function measure(", "-- Rendering") .. section(
	"local function currentCleared()",
	"local function setOpen("
) .. [[
	return {
		setSnapshot = function(value)
			snapshot = value
			render()
		end,
		render = render,
		measure = measure,
		showNotice = showNotice,
	}
]], { debugName = "Prestige interface", environment = env })()

local saved = {
	daoSeals = 30,
	count = 2,
	bestStage = 40,
	ranks = {},
	runStart = 0,
	requiredStage = 10,
	insight = 2,
	highestCleared = 8,
}

harness.setSnapshot(nil)
assert(refs.sealsLabel.Text == "Prestige Seals", "the empty ledger uses the current currency")
assert(button.Text == "Loading…" and not button.Selectable, "loading is not actionable")
button.Activated.press()
assert(#actions == 0, "a loading panel cannot request Prestige")

harness.setSnapshot(saved)
assert(refs.sealsLabel.Text == "30 Prestige Seals", "the ledger uses the existing saved balance")
assert(string.find(refs.bonusLabel.Text, "Team Power & Idle Rewards", 1, true))
assert(not string.find(source, "Squad level & XP", 1, true), "the reset card omits retired progression")
assert(button.Text == "Clear Stage 10" and not button.Selectable, "the unlock goal is visible")
assert(math.abs(refs.trackFill.Size.X.Scale - 0.8) < 0.001, "the stage track shows partial progress")
button.Activated.press()
assert(#actions == 0, "a locked panel cannot request Prestige")

liveStage = 60
harness.render()
assert(button.Text == "Prestige" and button.Selectable, "the live stage attribute opens Prestige")
assert(refs.trackFill.Size.X.Scale == 1, "the stage track caps at full")
local preview = modules.RebirthPreview.build({
	daoSeals = saved.daoSeals,
	bestStage = saved.bestStage,
	runStart = saved.runStart,
	ranks = saved.ranks,
	cleared = liveStage,
})
for _, row in preview.rows do
	assert(rowValues[row.id].Text == row.value, `{row.id} must use the authoritative preview math`)
end
assert(string.find(rowValues.now.Text, "Prestige Seals", 1, true))
assert(string.find(rowValues.next.Text, "Prestige Seals", 1, true))
assert(refs.treeButton.Text == "Prestige Tree · 2 Insight", "the upgrade route shows available Insight")

button.Activated.press()
assert(button.Text == "Confirm Prestige", "the first press prompts for confirmation")
assert(refs.subtitle.Text == "Confirm to reset your Arena run.", "confirmation explains what happens")
assert(#actions == 0, "the first press cannot request a reset")
assert(delays[#delays].seconds == 5, "the confirmation window lasts five seconds")
delays[#delays].callback()
assert(button.Text == "Prestige", "an expired confirmation returns to the preview")
button.Activated.press()
button.Activated.press()
assert(#actions == 1 and actions[1] == "Rebirth", "one confirmed press sends the original remote action")

harness.showNotice({ ok = true, text = "Rebirth complete" })
assert(refs.subtitle.Text == "Prestige complete", "server feedback uses visible Prestige terminology")
harness.showNotice({ ok = true, text = "Reborn. +35 Dao Seals (20 record bonus)." })
assert(refs.subtitle.Text == "Prestige complete. +35 Prestige Seals (20 record bonus).")
harness.showNotice({ ok = true, text = "Prestige complete. +1 Prestige Seal." })
assert(refs.subtitle.Text == "Prestige complete. +1 Prestige Seal.")
delays[#delays].callback()
assert(refs.subtitle.Text == "", "feedback clears after its allotted time")

local phone = harness.measure(roblox.Vector2.new(320, 640))
assert(phone.X == 320 and phone.Y > 756, "a narrow sheet expands vertically without shrinking controls")
assert(rowValues.record.Size.Y.Offset >= 36, "a narrow phone has room for a wrapped preview")
assert(refs.preview.Position.Y.Offset + refs.preview.Size.Y.Offset < refs.resets.Position.Y.Offset)
assert(button.Position.Y.Offset + button.Size.Y.Offset < refs.subtitle.Position.Y.Offset)
assert(refs.treeButton.Position.Y.Offset + refs.treeButton.Size.Y.Offset < phone.Y - 20)
local desktop = harness.measure(roblox.Vector2.new(1280, 720))
assert(desktop == roblox.Vector2.new(460, 756), "desktop restores the compact layout")
assert(rowValues.record.Size.Y.Offset == 20, "desktop restores the compact preview rows")

assert(string.find(source, 'PRESTIGE_HERO_ID = "char_0100"', 1, true))
assert(string.find(source, "RosterPortraits.create(PRESTIGE_HERO_ID", 1, true))
assert(string.find(source, '"OpenIdleSpoils", "Collect rewards"', 1, true))
assert(string.find(source, 'PANEL_NAME = "Rebirth"', 1, true))
print("rosterprestigeui: hero identity, progress, previews, confirmation, feedback, and phone layout OK")
