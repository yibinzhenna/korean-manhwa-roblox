--!strict

local fs = require("@lune/fs")
local luau = require("@lune/luau")

local root = "src/StarterPlayer/StarterPlayerScripts"
local draft = fs.readFile(root .. "/StarterDraftUI.client.luau")
local arena = fs.readFile(root .. "/MurimArenaUI.client.luau")
local start = assert(draft:find("local function canOpenDraft()", 1, true))
local ending = assert(draft:find("local RESUME_LABEL", start, true))
local refreshStart = assert(draft:find("local function refreshHandoff()", 1, true))
local refreshEnd = assert(draft:find("PanelRouter.register", refreshStart, true))

local flags = { active = "Battle", ready = false }
local button = { Visible = false }
local snapshot = { status = "pending" }
local reconsider =
	luau.load(draft:sub(start, ending - 1) .. draft:sub(refreshStart, refreshEnd - 1) .. "return refreshHandoff", {
		environment = {
			snapshot = snapshot,
			IntroGate = {
				isOpen = function()
					return flags.ready
				end,
			},
			PanelRouter = {
				NONE = "Battle",
				current = function()
					return flags.active
				end,
			},
			resumeButton = button,
		},
	})()
reconsider()
assert(not button.Visible, "draft should wait for the arena guide")
flags.ready = true
reconsider()
assert(button.Visible, "the pending draft can be opened manually")
flags.active = "Heroes"
reconsider()
assert(not button.Visible, "the draft shortcut does not cover another panel")
flags.active = "Battle"
snapshot.status = "claimed"
reconsider()
assert(not button.Visible, "a completed draft does not open again")
assert(not arena:find("tryOpenInitialTower", 1, true), "the arena does not auto-open Tower")
print("starter draft: optional entry, dismissal, and arena landing verified")
