--!strict

-- Run with: lune run tools/verify/rostermoremenu.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local function signal()
	local handlers: { () -> () } = {}
	return {
		Connect = function(_self: any, handler: () -> ())
			table.insert(handlers, handler)
		end,
		Fire = function()
			for _, handler in handlers do
				handler()
			end
		end,
	}
end

local objects: { any } = {}
local function instance(className: string): any
	local object: any = { ClassName = className, Name = className }
	local attributes: { [string]: any } = {}
	object.Activated = signal()
	object.Destroying = signal()
	object.SelectionGained = signal()
	object.SelectionLost = signal()
	function object:SetAttribute(name: string, value: any)
		attributes[name] = value
	end
	function object:GetAttribute(name: string)
		return attributes[name]
	end
	function object:IsDescendantOf(other: any): boolean
		local parent = self.Parent
		while parent do
			if parent == other then
				return true
			end
			parent = parent.Parent
		end
		return false
	end
	function object:FindFirstChild(name: string): any
		for _, child in objects do
			if child.Parent == self and child.Name == name then
				return child
			end
		end
		return nil
	end
	function object:FindFirstChildOfClass(class: string): any
		for _, child in objects do
			if child.Parent == self and child.ClassName == class then
				return child
			end
		end
		return nil
	end
	table.insert(objects, object)
	return object
end

local env: { [string]: any } = {
	Color3 = roblox.Color3,
	Enum = roblox.Enum,
	Font = roblox.Font,
	Instance = { new = instance },
	UDim2 = roblox.UDim2,
	Vector2 = roblox.Vector2,
	task = {
		spawn = function(callback: (...any) -> (), ...: any)
			callback(...)
		end,
	},
	require = function(module: any)
		return module
	end,
}
local function load(path: string): any
	return luau.load(fs.readFile(path), { debugName = path, environment = env })()
end
local theme = load("src/ReplicatedStorage/Shared/UITheme.luau")
local guiService: any = {}
local changed = signal()
local safe = roblox.Vector2.new(844, 390)
local viewport = {
	GAP_MIN = 8,
	TOUCH_MIN = 44,
	safeSize = function()
		return safe
	end,
	onChanged = function(callback: () -> ())
		changed:Connect(callback)
	end,
}
local function dress(object: any, options: any)
	object:SetAttribute("WebtoonPanel", true)
	local border = object:FindFirstChildOfClass("UIStroke") or instance("UIStroke")
	border.Color = options.borderColor or theme.Webtoon.Colors.BorderLight
	border.Parent = object
end
env.game = {
	GetService = function(_self: any, name: string)
		assert(name == "GuiService")
		return guiService
	end,
}
env.script = {
	Parent = {
		UITheme = theme,
		Viewport = viewport,
		WebtoonPanel = {
			dress = dress,
			button = function(object: any, options: any)
				dress(object, options)
				object.Text = options.text or object.Text
			end,
			bindPress = function() end,
			shadow = function(board: any, scale: any)
				assert(board.Name == "Board" and scale.Parent == board)
			end,
			bindPop = function(board: any, scale: any, fit: () -> number)
				return function(open: boolean, hide: (() -> ())?)
					board.Interactable = open
					scale.Scale = fit()
					if open then
						assert(board.Visible, "the dock must show its board before opening")
					else
						assert(hide, "the dock must provide its pop close callback")()
					end
				end
			end,
			bindNavFeedback = function(button: any, visual: any, accent: any, neutral: any)
				assert(visual == button)
				local rim = button:FindFirstChildOfClass("UIStroke")
				local focused, selected = false, false
				local function update()
					rim.Color = if focused or selected then accent else neutral
				end
				button.SelectionGained:Connect(function()
					focused = true
					update()
				end)
				button.SelectionLost:Connect(function()
					focused = false
					update()
				end)
				return function(active: boolean)
					selected = active
					update()
				end
			end,
		},
	},
}

local dock = load("src/ReplicatedStorage/Shared/MurimFrame.luau")
local gui, playerGui = instance("ScreenGui"), instance("PlayerGui")
local routes = { "Stages", "Bounty", "Tower", "ManhwaIndex", "Today", "Crews" }
local buttons = {}
-- Routes are registered by independent scripts and can arrive in a different order.
for i = #routes, 1, -1 do
	local route = routes[i]
	local label = if route == "ManhwaIndex" then "Index" else route
	local button = dock.dockButton(gui, playerGui, route, "", label)
	buttons[i] = button
	assert(
		button.Name == route .. "Button" and button.Text == label,
		route .. " lost its public route or English label"
	)
	assert(button:GetAttribute("MurimDock") and button:GetAttribute("WebtoonPanel"))
	assert(not button:FindFirstChild("Seal"), "the legacy seal is still visible")
end
for _, retired in { "Codex", "Deeds", "Ladder", "Gear", "Alchemy", "Sect", "SectHall" } do
	assert(not pcall(dock.dockButton, gui, playerGui, retired, "", retired), retired .. " still owns a dock slot")
end
local overlay = assert(playerGui:FindFirstChild("MurimDock"))
local board = assert(overlay:FindFirstChild("Board"))
assert(board:FindFirstChild("CrewsButton") == buttons[6] and buttons[6].Visible, "Crews must be a visible More tile")
for _, route in { "Shop", "Rebirth" } do
	local button = dock.dockButton(gui, playerGui, route, "", route)
	assert(button.Name == route .. "Button" and button:GetAttribute("MurimDock"))
	assert(not button:IsDescendantOf(board) and not button.Visible and not button.Selectable)
end
local close = assert(board:FindFirstChild("Close"))
local backdrop = assert(overlay:FindFirstChild("Backdrop"))
assert(close.Size.X.Offset >= 44 and close.Size.Y.Offset >= 44 and not backdrop.Selectable)
assert(board.SelectionGroup and board.SelectionBehaviorRight == roblox.Enum.SelectionBehavior.Stop)
assert(board:FindFirstChild("Title").Text == "More")
assert(board.BackgroundColor3 ~= theme.Colors.Lacquer and buttons[1].BackgroundColor3 ~= theme.Colors.LacquerHover)

local function assertLayout(columns: number)
	assert(board.Size.X.Offset <= safe.X and board.Size.Y.Offset <= safe.Y, "More exceeds the safe viewport")
	for index, button in buttons do
		local column = (index - 1) % columns
		assert(button.Size.X.Offset >= 44 and button.Size.Y.Offset >= 44, "More tile is below the touch minimum")
		assert(button.NextSelectionLeft == (if column > 0 then buttons[index - 1] else nil))
		assert(button.NextSelectionRight == (if column < columns - 1 then buttons[index + 1] else nil))
		assert(button.NextSelectionUp == (if index <= columns then close else buttons[index - columns]))
		assert(button.NextSelectionDown == buttons[index + columns])
		local left, top = button.Position.X.Offset, button.Position.Y.Offset
		local right, bottom = left + button.Size.X.Offset, top + button.Size.Y.Offset
		assert(left >= 0 and top >= 0 and right <= board.Size.X.Offset and bottom <= board.Size.Y.Offset)
		for otherIndex = index + 1, #buttons do
			local other = buttons[otherIndex]
			local otherLeft, otherTop = other.Position.X.Offset, other.Position.Y.Offset
			local otherRight, otherBottom = otherLeft + other.Size.X.Offset, otherTop + other.Size.Y.Offset
			assert(
				right <= otherLeft or otherRight <= left or bottom <= otherTop or otherBottom <= top,
				`{button.Name} overlaps {other.Name}`
			)
		end
	end
	assert(close.NextSelectionDown == buttons[columns])
end
assertLayout(6)
safe = roblox.Vector2.new(390, 844)
changed:Fire()
assertLayout(4)
safe = roblox.Vector2.new(320, 568)
changed:Fire()
assertLayout(3)
safe = roblox.Vector2.new(320, 238)
changed:Fire()
assertLayout(4)
safe = roblox.Vector2.new(1280, 720)
changed:Fire()
assertLayout(6)

local more = instance("TextButton")
more.Parent = gui
guiService.SelectedObject = more
dock.setDockOpen(true)
assert(dock.isDockOpen() and board.Visible and board.Interactable and guiService.SelectedObject == buttons[1])
buttons[1].SelectionGained:Fire()
assert(buttons[1]:FindFirstChildOfClass("UIStroke").Color == theme.Webtoon.Colors.SystemCyan)
local ordinary = buttons[1].BackgroundColor3
dock.setDockActive(buttons[1], true)
assert(buttons[1].BackgroundColor3 ~= ordinary, "the active route has no distinct state")
close.Activated:Fire()
assert(not dock.isDockOpen() and not board.Visible and not board.Interactable and guiService.SelectedObject == more)

guiService.SelectedObject = nil
dock.setDockOpen(true)
assert(board.Visible and guiService.SelectedObject == nil, "touch opening stole selection")
guiService.SelectedObject = buttons[4]
backdrop.Activated:Fire()
assert(not board.Visible and guiService.SelectedObject == nil, "closing left focus on a hidden route")

print("More menu: six routes and responsive touch targets, directional focus and dismissal verified")
