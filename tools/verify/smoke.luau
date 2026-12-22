--[[
	Headless boot smoke test for the built place (run with Lune, no Roblox Studio needed).

	  rojo build -o build.rbxl && lune run tools/verify/smoke.luau build.rbxl [-v]

	Loads the Rojo-built place, runs every server Script, joins one fake player, runs every LocalScript and
	then opens each panel and presses every button. Instances are mocks whose members are validated against
	the Roblox API dump (roblox-api-members.json) and whose property values are type-checked by Lune's
	reflection database, so the classic "one bad line kills the whole LocalScript" failures surface here:
	nil/wrong-typed property assignments, misspelled members, missing modules, recursive requires and
	WaitForChild calls that never resolve. It is a smoke test, not a renderer: layout and visuals still need
	a Studio playtest.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")
local ltask = require("@lune/task")

local placePath = process.args[1]
local VERBOSE = table.find(process.args, "-v") ~= nil
-- Fault injection: `--skip-server=Name` leaves one server script unbooted, so its remotes never exist. The UI
-- must still open every panel (a panel that waits on the server before it listens never appears).
local SKIP_SERVER: { [string]: boolean } = {}
for _, arg in process.args do
	local name = string.match(arg, "^%-%-skip%-server=(.+)$")
	if name then
		SKIP_SERVER[name] = true
	end
end
-- `--viewport=844x390` boots at that screen size and turns on the layout pass: AbsoluteSize / AbsolutePosition
-- are then resolved from Size, Position, AnchorPoint and UIScale, and the phone / tablet layout is checked.
local VIEW_W, VIEW_H = 1280, 720
local LAYOUT = false
for _, arg in process.args do
	local w, h = string.match(arg, "^%-%-viewport=(%d+)x(%d+)$")
	if w and h then
		VIEW_W, VIEW_H = tonumber(w) :: number, tonumber(h) :: number
		LAYOUT = true
	end
end
local PHONE = math.min(VIEW_W, VIEW_H) <= 500
-- Faked device insets: a notched phone in landscape (iPhone 14: 47px each side, 21px home bar).
local SAFE_SIDE = if PHONE and VIEW_W >= 800 then 47 else 0
local SAFE_BOTTOM = if PHONE and VIEW_W >= 800 then 21 else 0
local TOPBAR = 36
if not placePath then
	print("usage: lune run tools/verify/smoke.luau <place.rbxl> [-v] [--viewport=WxH]")
	process.exit(2)
end

-- Game time runs faster than wall time so battles, cooldowns and tweens finish within a few seconds.
local TIME_SCALE = 25
local startClock = os.clock()
local startTime = os.time()

local function gameClock(): number
	return (os.clock() - startClock) * TIME_SCALE
end

local scriptDir = (string.match(process.args[0] or "", "^(.*)[/\\][^/\\]*$") or "tools/verify")
local apiPath = scriptDir .. "/roblox-api-members.json"
if not fs.isFile(apiPath) then
	apiPath = "tools/verify/roblox-api-members.json"
end
local API = serde.decode("json", fs.readFile(apiPath))

-- Failure log ---------------------------------------------------------------------------------------

type Failure = { where: string, message: string }
local failures: { Failure } = {}
local seenFailures: { [string]: boolean } = {}
local notes: { string } = {}
-- Boxes and rendered text sizes recorded for the layout report (--viewport runs).
local measurements: { string } = {}
local stubbed: { [string]: boolean } = {}

local function fail(where: string, message: string)
	local key = where .. "\n" .. message
	if seenFailures[key] then
		return
	end
	seenFailures[key] = true
	table.insert(failures, { where = where, message = message })
end

-- Thread context: which side (server/client) and which script a thread belongs to ----------------------

type Ctx = { side: string, label: string }
local ctxOf: { [thread]: Ctx } = setmetatable({}, { __mode = "k" }) :: any
local fallbackCtx: Ctx = { side = "server", label = "harness" }

local function cur(): Ctx
	return ctxOf[coroutine.running()] or fallbackCtx
end

local function guard(ctx: Ctx, fn: (...any) -> ...any, ...: any)
	ctxOf[coroutine.running()] = ctx
	local ok, err = xpcall(fn, function(message)
		return debug.traceback(tostring(message), 2)
	end, ...)
	if not ok then
		fail(`{ctx.side}: {ctx.label}`, tostring(err))
	end
end

local function spawnIn(ctx: Ctx, fn: (...any) -> ...any, ...: any): thread
	return ltask.spawn(guard, ctx, fn, ...)
end

-- API lookups ---------------------------------------------------------------------------------------

local memberCache: { [string]: { [string]: any } } = {}

local function findMember(className: string, name: string): any
	local cache = memberCache[className]
	if not cache then
		cache = {}
		memberCache[className] = cache
	end
	local hit = cache[name]
	if hit ~= nil then
		return hit or nil
	end
	local class = className
	while class and API[class] do
		local member = API[class].m[name]
		if member ~= nil then
			cache[name] = member
			return member
		end
		class = API[class].s
	end
	cache[name] = false
	return nil
end

local function classIsA(className: string, ancestor: string): boolean
	local class = className
	while class and API[class] do
		if class == ancestor then
			return true
		end
		class = API[class].s
	end
	return false
end

-- Signals -------------------------------------------------------------------------------------------

local Signal = {}
Signal.__index = Signal

local function newSignal(name: string, queued: boolean?)
	return setmetatable({ name = name, handlers = {}, waiters = {}, queue = if queued then {} else nil }, Signal)
end

function Signal.Connect(self, fn)
	if type(fn) ~= "function" then
		error(`Attempt to connect failed: Passed value is not a function ({self.name})`, 2)
	end
	local connection = { Connected = true }
	local entry = { fn = fn, ctx = cur(), connection = connection }
	function connection.Disconnect()
		connection.Connected = false
		local index = table.find(self.handlers, entry)
		if index then
			table.remove(self.handlers, index)
		end
	end
	table.insert(self.handlers, entry)
	local queue = self.queue
	if queue and #queue > 0 then
		self.queue = {}
		-- As in Roblox, a remote's backlog reaches the first listener after the connecting thread yields or
		-- ends, never inside Connect: code that runs right after Connect has not seen the server's state.
		for _, args in queue do
			ltask.defer(guard, entry.ctx, fn, table.unpack(args, 1, args.n))
		end
	end
	return connection
end
Signal.ConnectParallel = Signal.Connect

function Signal.Once(self, fn)
	local connection
	connection = self:Connect(function(...)
		connection.Disconnect()
		return fn(...)
	end)
	return connection
end

function Signal.Wait(self)
	table.insert(self.waiters, coroutine.running())
	return coroutine.yield()
end

function Signal.fire(self, ...)
	if self.queue and #self.handlers == 0 and #self.waiters == 0 then
		table.insert(self.queue, table.pack(...))
		return
	end
	for _, entry in table.clone(self.handlers) do
		if entry.connection.Connected then
			spawnIn(entry.ctx, entry.fn, ...)
		end
	end
	local waiters = self.waiters
	self.waiters = {}
	for _, thread in waiters do
		ltask.spawn(thread, ...)
	end
end

-- Mock instances ------------------------------------------------------------------------------------

local Mock = {}
local S: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any
local METHODS: { [string]: (...any) -> ...any } = {}
local game: any
local localPlayer: any = nil
local pendingWaits: { [any]: { where: string, what: string } } = {}

local function isMock(value: any): boolean
	return type(value) == "table" and getmetatable(value) == Mock
end

local function fullName(inst: any): string
	local parts = {}
	local node = inst
	while node and node ~= game do
		table.insert(parts, 1, S[node].name)
		node = S[node].parent
	end
	return if node == game then "game." .. table.concat(parts, ".") else table.concat(parts, ".")
end

local function newMock(className: string, real: any?): any
	if not API[className] then
		error(`Unable to create an Instance of type "{className}"`, 3)
	end
	if real == nil then
		local ok, created = pcall(roblox.Instance.new, className)
		real = if ok then created else nil
	end
	local proxy = setmetatable({}, Mock)
	S[proxy] = {
		class = className,
		name = className,
		real = real,
		props = {},
		children = {},
		parent = nil,
		signals = {},
		propSignals = {},
		attrs = {},
		attrSignals = {},
		destroyed = false,
	}
	return proxy
end

local function signalOf(inst: any, name: string)
	local state = S[inst]
	local signal = state.signals[name]
	if not signal then
		signal = newSignal(name, name == "OnClientEvent" or name == "OnServerEvent")
		state.signals[name] = signal
	end
	return signal
end

local function fireIfExists(inst: any, name: string, ...: any)
	local signal = S[inst].signals[name]
	if signal then
		signal:fire(...)
	end
end

local ZERO: { [string]: () -> any } = {
	Vector2 = function()
		return roblox.Vector2.new()
	end,
	Vector3 = function()
		return roblox.Vector3.new()
	end,
	UDim = function()
		return roblox.UDim.new()
	end,
	UDim2 = function()
		return roblox.UDim2.new()
	end,
	Color3 = function()
		return roblox.Color3.new()
	end,
	Rect = function()
		return roblox.Rect.new(0, 0, 0, 0)
	end,
	CFrame = function()
		return roblox.CFrame.new()
	end,
}

-- Layout pass (only with --viewport) ------------------------------------------------------------------
-- A deliberately small model of Roblox's layout: UDim2 size and position against the parent, AnchorPoint, UIPadding,
-- UIScale (own and inherited) and UIGridLayout cell sizes. Children of list / grid layouts get the right
-- size but their parent's position. It is enough to prove "fits the screen" and "big enough to tap".

type Box = { x: number, y: number, w: number, h: number, scale: number }

local layoutOf: (inst: any) -> Box

local function childOfClass(inst: any, className: string): any
	for _, child in S[inst].children do
		if S[child].class == className then
			return child
		end
	end
	return nil
end

function layoutOf(inst: any): Box
	local state = S[inst]
	if classIsA(state.class, "LayerCollector") then
		local insets = state.props.ScreenInsets
		local name = if insets ~= nil then insets.Name else "CoreUISafeInsets"
		if state.props.IgnoreGuiInset == true and insets == nil then
			name = "DeviceSafeInsets"
		end
		if name == "None" then
			return { x = 0, y = 0, w = VIEW_W, h = VIEW_H, scale = 1 }
		end
		local top = if name == "CoreUISafeInsets" then TOPBAR else 0
		return {
			x = SAFE_SIDE,
			y = top,
			w = VIEW_W - SAFE_SIDE * 2,
			h = VIEW_H - top - SAFE_BOTTOM,
			scale = 1,
		}
	end
	local parent = state.parent
	if not parent or not (classIsA(S[parent].class, "GuiBase2d")) then
		return { x = 0, y = 0, w = VIEW_W, h = VIEW_H, scale = 1 }
	end
	local outer = layoutOf(parent)
	if not classIsA(state.class, "GuiObject") then
		return outer
	end
	-- UIPadding: children are laid out in the parent's box minus its padding.
	local padding = childOfClass(parent, "UIPadding")
	if padding then
		local function pad(side: any, extent: number): number
			return side.Scale * extent + side.Offset * outer.scale
		end
		local left, right = pad(padding.PaddingLeft, outer.w), pad(padding.PaddingRight, outer.w)
		local top, bottom = pad(padding.PaddingTop, outer.h), pad(padding.PaddingBottom, outer.h)
		outer = {
			x = outer.x + left,
			y = outer.y + top,
			w = outer.w - left - right,
			h = outer.h - top - bottom,
			scale = outer.scale,
		}
	end
	local own = childOfClass(inst, "UIScale")
	local ownScale = if own then own.Scale else 1
	local size = inst.Size
	local grid = childOfClass(parent, "UIGridLayout")
	if grid then
		size = grid.CellSize
	end
	local w = (size.X.Scale * outer.w + size.X.Offset * outer.scale) * ownScale
	local h = (size.Y.Scale * outer.h + size.Y.Offset * outer.scale) * ownScale
	local automatic = inst.AutomaticSize
	local autoName = if automatic then automatic.Name else "None"
	if (autoName == "X" or autoName == "XY") and w <= 0 then
		w = 200 * outer.scale * ownScale
	end
	if (autoName == "Y" or autoName == "XY") and h <= 0 then
		h = 60 * outer.scale * ownScale
	end
	local limit = childOfClass(inst, "UISizeConstraint")
	if limit then
		local min, max = limit.MinSize, limit.MaxSize
		local total = outer.scale * ownScale
		w = math.clamp(w, min.X * total, math.max(min.X * total, max.X * total))
		h = math.clamp(h, min.Y * total, math.max(min.Y * total, max.Y * total))
	end
	local x, y = outer.x, outer.y
	if not (grid or childOfClass(parent, "UIListLayout")) then
		local position, anchor = inst.Position, inst.AnchorPoint
		x = outer.x + position.X.Scale * outer.w + position.X.Offset * outer.scale - anchor.X * w
		y = outer.y + position.Y.Scale * outer.h + position.Y.Offset * outer.scale - anchor.Y * h
	end
	return { x = x, y = y, w = w, h = h, scale = outer.scale * ownScale }
end

local function defaultValue(inst: any, name: string, member: any): any
	local state = S[inst]
	if LAYOUT and (name == "AbsoluteSize" or name == "AbsolutePosition") and classIsA(state.class, "GuiBase2d") then
		local box = layoutOf(inst)
		if name == "AbsoluteSize" then
			return roblox.Vector2.new(box.w, box.h)
		end
		-- Like Roblox, positions are measured from the corner under the top bar.
		return roblox.Vector2.new(box.x, box.y - TOPBAR)
	end
	if name == "TopbarInset" then
		-- Roblox's two top-left buttons end at x=108 (after the notch); the bar is TOPBAR tall.
		return roblox.Rect.new(SAFE_SIDE + 108, 0, VIEW_W - SAFE_SIDE, TOPBAR)
	end
	if name == "ViewportSize" and LAYOUT then
		-- Like Roblox, the camera reports the device safe area, not the whole screen.
		return roblox.Vector2.new(VIEW_W - SAFE_SIDE * 2, VIEW_H - SAFE_BOTTOM)
	end
	if name == "ViewportSize" or (name == "AbsoluteSize" and classIsA(state.class, "LayerCollector")) then
		return roblox.Vector2.new(VIEW_W, VIEW_H)
	elseif name == "AbsoluteSize" then
		return roblox.Vector2.new(200, 60)
	elseif name == "TextBounds" then
		local text = state.props.Text or ""
		local size = state.props.TextSize or 14
		return roblox.Vector2.new(#tostring(text) * size * 0.5, size)
	elseif name == "AbsoluteContentSize" then
		return roblox.Vector2.new(200, 200)
	end
	if state.real then
		local ok, value = pcall(function()
			return state.real[name]
		end)
		if ok and value ~= nil then
			return value
		end
	end
	local category, typeName = string.match(member[2], "^(%a):(.*)$")
	local default = member[4]
	if category == "P" then
		if typeName == "bool" then
			return default == "true"
		elseif typeName == "string" then
			return default or ""
		end
		return tonumber(default) or 0
	elseif category == "E" then
		local ok, item = pcall(function()
			return (roblox.Enum :: any)[typeName][default]
		end)
		return if ok then item else nil
	elseif category == "D" and ZERO[typeName] then
		return ZERO[typeName]()
	end
	return nil
end

local function setParent(inst: any, parent: any)
	local state = S[inst]
	if state.destroyed then
		error(
			`The Parent property of {state.name} is locked, current parent: NULL, new parent {parent and S[parent].name}`,
			3
		)
	end
	if parent ~= nil and not isMock(parent) then
		error(`Unable to assign property Parent. Instance expected, got {typeof(parent)}`, 3)
	end
	if parent == inst then
		error(`Attempt to set {state.name} as its own parent`, 3)
	end
	local old = state.parent
	if old == parent then
		return
	end
	if old then
		local siblings = S[old].children
		local index = table.find(siblings, inst)
		if index then
			table.remove(siblings, index)
		end
		fireIfExists(old, "ChildRemoved", inst)
	end
	state.parent = parent
	if parent then
		table.insert(S[parent].children, inst)
		fireIfExists(parent, "ChildAdded", inst)
		local added = { inst }
		for _, descendant in METHODS.GetDescendants(inst) do
			table.insert(added, descendant)
		end
		local node = parent
		while node do
			if S[node].signals.DescendantAdded then
				for _, descendant in added do
					S[node].signals.DescendantAdded:fire(descendant)
				end
			end
			node = S[node].parent
		end
	end
	fireIfExists(inst, "AncestryChanged", inst, parent)
end

local function describe(value: any): string
	return if isMock(value) then "Instance" else typeof(value)
end

local function setProperty(inst: any, name: string, member: any, value: any)
	local state = S[inst]
	if member[3] == 1 then
		error(`Unable to assign property {name}. Property is read only`, 3)
	end
	local category, typeName = string.match(member[2], "^(%a):(.*)$")
	if category == "C" then
		if value ~= nil and not (isMock(value) and classIsA(S[value].class, typeName)) then
			error(`Unable to assign property {name}. {typeName} expected, got {describe(value)}`, 3)
		end
	elseif category == "E" then
		if type(value) == "string" then
			local ok, item = pcall(function()
				return (roblox.Enum :: any)[typeName][value]
			end)
			if not ok then
				error(`Unable to assign property {name}. Invalid value "{value}" for enum {typeName}`, 3)
			end
			value = item
		elseif type(value) ~= "number" then
			local ok = typeof(value) == "EnumItem" and tostring(value.EnumType) == "Enum." .. typeName
			if not ok then
				error(
					`Unable to assign property {name}. EnumItem, number, or string expected, got {describe(value)}`,
					3
				)
			end
		end
	else
		if isMock(value) then
			error(`Unable to assign property {name}. {typeName} expected, got Instance`, 3)
		end
		if category == "P" then
			if typeName == "string" and type(value) == "number" then
				value = tostring(value)
			end
			local expected = if typeName == "bool" then "boolean" elseif typeName == "string" then "string" else "number"
			if type(value) ~= expected then
				error(`Unable to assign property {name}. {typeName} expected, got {describe(value)}`, 3)
			end
		elseif value == nil then
			error(`Unable to assign property {name}. {typeName} expected, got nil`, 3)
		end
		if state.real then
			local ok, err = pcall(function()
				state.real[name] = value
			end)
			if not ok then
				local message = tostring(err)
				if not string.find(message, "is not a valid member", 1, true) then
					local firstLine = string.match(message, "\n([^\n]+)") or message
					error(
						`Unable to assign property {name}. {typeName} expected, got {describe(value)} ({firstLine})`,
						3
					)
				end
			end
		end
	end
	if name == "Name" then
		state.name = value
	end
	local changed = state.props[name] ~= value
	state.props[name] = value
	if changed then
		local signal = state.propSignals[name]
		if signal then
			signal:fire()
		end
		fireIfExists(inst, "Changed", name)
	end
end

function Mock.__index(inst, key)
	local state = S[inst]
	if key == "Parent" then
		return state.parent
	elseif key == "ClassName" then
		return state.class
	elseif key == "Name" then
		return state.name
	elseif key == "LocalPlayer" and state.class == "Players" then
		return if cur().side == "client" then localPlayer else nil
	end
	if type(key) ~= "string" then
		error(`{tostring(key)} is not a valid member of {state.class} "{fullName(inst)}"`, 2)
	end
	local member = findMember(state.class, key)
	if member then
		if type(member) == "table" then
			local value = state.props[key]
			if value ~= nil then
				return value
			end
			return defaultValue(inst, key, member)
		elseif member == "F" then
			local method = METHODS[key]
			if method then
				return method
			end
			local label = `{state.class}:{key}`
			if not stubbed[label] then
				stubbed[label] = true
				table.insert(notes, `stubbed method {label}`)
			end
			return function() end
		elseif member == "E" then
			return signalOf(inst, key)
		elseif member == "C" then
			return state.props[key]
		end
	end
	for _, child in state.children do
		if S[child].name == key then
			return child
		end
	end
	error(`{key} is not a valid member of {state.class} "{fullName(inst)}"`, 2)
end

function Mock.__newindex(inst, key, value)
	local state = S[inst]
	if key == "Parent" then
		setParent(inst, value)
		return
	end
	local member = if type(key) == "string" then findMember(state.class, key) else nil
	if type(member) == "table" then
		setProperty(inst, key, member, value)
	elseif member == "C" then
		if value ~= nil and type(value) ~= "function" then
			error(`Unable to assign callback {key}. Function expected, got {describe(value)}`, 2)
		end
		state.props[key] = value
	else
		error(`{tostring(key)} is not a valid member of {state.class} "{fullName(inst)}"`, 2)
	end
end

function Mock.__tostring(inst)
	return S[inst].name
end

-- Methods -------------------------------------------------------------------------------------------

function METHODS.GetChildren(inst)
	return table.clone(S[inst].children)
end

function METHODS.GetDescendants(inst)
	local out = {}
	local function walk(node)
		for _, child in S[node].children do
			table.insert(out, child)
			walk(child)
		end
	end
	walk(inst)
	return out
end

function METHODS.FindFirstChild(inst, name, recursive)
	for _, child in S[inst].children do
		if S[child].name == name then
			return child
		end
	end
	if recursive then
		for _, descendant in METHODS.GetDescendants(inst) do
			if S[descendant].name == name then
				return descendant
			end
		end
	end
	return nil
end

function METHODS.FindFirstChildOfClass(inst, className)
	for _, child in S[inst].children do
		if S[child].class == className then
			return child
		end
	end
	return nil
end

function METHODS.FindFirstChildWhichIsA(inst, className, recursive)
	for _, child in if recursive then METHODS.GetDescendants(inst) else S[inst].children do
		if classIsA(S[child].class, className) then
			return child
		end
	end
	return nil
end

function METHODS.FindFirstAncestor(inst, name)
	local node = S[inst].parent
	while node do
		if S[node].name == name then
			return node
		end
		node = S[node].parent
	end
	return nil
end

function METHODS.FindFirstAncestorOfClass(inst, className)
	local node = S[inst].parent
	while node do
		if S[node].class == className then
			return node
		end
		node = S[node].parent
	end
	return nil
end

function METHODS.FindFirstAncestorWhichIsA(inst, className)
	local node = S[inst].parent
	while node do
		if classIsA(S[node].class, className) then
			return node
		end
		node = S[node].parent
	end
	return nil
end

function METHODS.WaitForChild(inst, name, timeout)
	local found = METHODS.FindFirstChild(inst, name)
	if found then
		return found
	end
	local token = {}
	local ctx = cur()
	if timeout == nil then
		pendingWaits[token] = {
			where = `{ctx.side}: {ctx.label}`,
			what = `Infinite yield possible on '{fullName(inst)}:WaitForChild("{name}")'\n{debug.traceback("", 2)}`,
		}
	end
	local deadline = if timeout then os.clock() + timeout / TIME_SCALE else math.huge
	while os.clock() < deadline do
		ltask.wait(0.005)
		found = METHODS.FindFirstChild(inst, name)
		if found then
			pendingWaits[token] = nil
			return found
		end
	end
	return nil
end

function METHODS.IsA(inst, className)
	return classIsA(S[inst].class, className)
end

function METHODS.IsDescendantOf(inst, ancestor)
	local node = S[inst].parent
	while node do
		if node == ancestor then
			return true
		end
		node = S[node].parent
	end
	return false
end

function METHODS.IsAncestorOf(inst, descendant)
	return METHODS.IsDescendantOf(descendant, inst)
end

function METHODS.GetFullName(inst)
	return fullName(inst)
end

function METHODS.Destroy(inst)
	local state = S[inst]
	if state.destroyed then
		return
	end
	setParent(inst, nil)
	state.destroyed = true
	fireIfExists(inst, "Destroying")
	for _, child in table.clone(state.children) do
		METHODS.Destroy(child)
	end
	for _, signal in state.signals do
		signal.handlers = {}
	end
	for _, signal in state.propSignals do
		signal.handlers = {}
	end
end

function METHODS.ClearAllChildren(inst)
	for _, child in table.clone(S[inst].children) do
		METHODS.Destroy(child)
	end
end

function METHODS.Clone(inst)
	local state = S[inst]
	local realClone = nil
	if state.real then
		local ok, cloned = pcall(function()
			return state.real:Clone()
		end)
		realClone = if ok then cloned else nil
	end
	local copy = newMock(state.class, realClone)
	local copyState = S[copy]
	copyState.name = state.name
	copyState.props = table.clone(state.props)
	copyState.attrs = table.clone(state.attrs)
	copyState.source = state.source
	for _, child in state.children do
		local childCopy = METHODS.Clone(child)
		S[childCopy].parent = copy
		table.insert(copyState.children, childCopy)
	end
	return copy
end

function METHODS.GetPropertyChangedSignal(inst, name)
	local state = S[inst]
	if name ~= "Parent" and name ~= "Name" and type(findMember(state.class, name)) ~= "table" then
		error(`{name} is not a valid property name.`, 2)
	end
	local signal = state.propSignals[name]
	if not signal then
		signal = newSignal(name .. "Changed")
		state.propSignals[name] = signal
	end
	return signal
end

local ATTRIBUTE_TYPES = { string = true, number = true, boolean = true, ["nil"] = true }

function METHODS.SetAttribute(inst, name, value)
	if type(name) ~= "string" then
		error("Attribute name must be a string", 2)
	end
	local kind = typeof(value)
	if isMock(value) or kind == "table" or kind == "function" then
		error(`{kind} is not a supported attribute type`, 2)
	end
	local _ = ATTRIBUTE_TYPES
	local state = S[inst]
	if state.attrs[name] == value then
		return
	end
	state.attrs[name] = value
	local signal = state.attrSignals[name]
	if signal then
		signal:fire()
	end
	fireIfExists(inst, "AttributeChanged", name)
end

function METHODS.GetAttribute(inst, name)
	return S[inst].attrs[name]
end

function METHODS.GetAttributes(inst)
	return table.clone(S[inst].attrs)
end

function METHODS.GetAttributeChangedSignal(inst, name)
	local state = S[inst]
	local signal = state.attrSignals[name]
	if not signal then
		signal = newSignal(name .. "AttributeChanged")
		state.attrSignals[name] = signal
	end
	return signal
end

-- Services
function METHODS.GetService(inst, name)
	for _, child in S[inst].children do
		if S[child].class == name then
			return child
		end
	end
	if not API[name] or not API[name].svc then
		error(`'{name}' is not a valid Service name`, 2)
	end
	local service = newMock(name)
	S[service].name = name
	S[service].parent = inst
	table.insert(S[inst].children, service)
	return service
end
METHODS.FindService = METHODS.GetService

function METHODS.IsLoaded()
	return true
end

function METHODS.BindToClose() end

function METHODS.IsServer()
	return cur().side == "server"
end

function METHODS.IsClient()
	return cur().side == "client"
end

function METHODS.IsStudio()
	return true
end

function METHODS.IsRunning()
	return true
end

function METHODS.GetPlayers(inst)
	local out = {}
	for _, child in S[inst].children do
		if S[child].class == "Player" then
			table.insert(out, child)
		end
	end
	return out
end

function METHODS.GetPlayerByUserId(inst, userId)
	for _, player in METHODS.GetPlayers(inst) do
		if player.UserId == userId then
			return player
		end
	end
	return nil
end

function METHODS.GetUserThumbnailAsync(_, userId)
	return `rbxthumb://type=AvatarHeadShot&id={userId}&w=150&h=150`, true
end

function METHODS.GetDataStore()
	error("DataStore access is not available in the smoke harness", 2)
end

function METHODS.JSONEncode(_, value)
	return serde.encode("json", value)
end

function METHODS.JSONDecode(_, text)
	return serde.decode("json", text)
end

function METHODS.GenerateGUID()
	return string.format("%08x-smoke-%08x", math.random(0, 2 ^ 31), math.random(0, 2 ^ 31))
end

function METHODS.GetGuiInset()
	return roblox.Vector2.new(0, TOPBAR), roblox.Vector2.new(0, 0)
end

function METHODS.SetCoreGuiEnabled(_, coreType, enabled)
	if typeof(coreType) ~= "EnumItem" or type(enabled) ~= "boolean" then
		error("SetCoreGuiEnabled expects (Enum.CoreGuiType, boolean)", 2)
	end
end

function METHODS.SetCore() end

function METHODS.GetTextSize(_, text, size)
	return roblox.Vector2.new(#text * size * 0.5, size)
end

function METHODS.PreloadAsync() end

function METHODS.GetServerTimeNow()
	return startTime + gameClock()
end

function METHODS.AddItem(_, item, lifetime)
	ltask.delay((lifetime or 10) / TIME_SCALE, function()
		METHODS.Destroy(item)
	end)
end

local function copyAcrossBoundary(value: any): any
	if type(value) == "table" and not isMock(value) then
		local out = {}
		for key, entry in value do
			out[key] = copyAcrossBoundary(entry)
		end
		return out
	elseif type(value) == "function" or type(value) == "thread" then
		return nil
	end
	return value
end

local function copyArgs(...: any)
	local args = table.pack(...)
	for index = 1, args.n do
		args[index] = copyAcrossBoundary(args[index])
	end
	return table.unpack(args, 1, args.n)
end

function METHODS.FireServer(inst, ...)
	if cur().side ~= "client" then
		error("FireServer can only be called from the client", 2)
	end
	signalOf(inst, "OnServerEvent"):fire(localPlayer, copyArgs(...))
end

-- Remotes whose server -> client traffic is dropped while a synthetic scenario owns them (see "combat fx").
local mutedRemotes: { [any]: boolean } = {}
local liveTechniqueId: string? = nil
-- Storyline stages fought in the arena: the server's own BattleStart / BattleEnd / StorylineResult.
local liveStoryStart: any = nil
local liveStoryEnd: any = nil
local liveStoryResult: any = nil
-- The arena's own Story fights: "running" from BattleStart to BattleEnd, then "ended".
local liveArenaStory: string? = nil

function METHODS.FireClient(inst, player, ...)
	if cur().side ~= "server" then
		error("FireClient can only be called from the server", 2)
	end
	if not isMock(player) or S[player].class ~= "Player" then
		error("FireClient: player argument must be a Player object", 2)
	end
	-- The server's own battle sim keeps running under the mute; note the first signature technique it casts.
	local sent = ...
	if S[inst].name == "BattleAction" and type(sent) == "table" and type(sent.action) == "table" then
		if sent.action.kind == "technique" and type(sent.energy) == "table" then
			liveTechniqueId = liveTechniqueId or sent.action.techniqueId
		end
	end
	if type(sent) == "table" and sent.storyline == true then
		if S[inst].name == "BattleStart" then
			liveStoryStart, liveStoryEnd = sent, nil
		elseif S[inst].name == "BattleEnd" then
			liveStoryEnd = sent
		end
	elseif S[inst].name == "StorylineResult" then
		liveStoryResult = sent
	elseif type(sent) == "table" and sent.mode == "story" then
		if S[inst].name == "BattleStart" then
			liveArenaStory = "running"
		elseif S[inst].name == "BattleEnd" then
			liveArenaStory = "ended"
		end
	end
	if mutedRemotes[inst] then
		return
	end
	signalOf(inst, "OnClientEvent"):fire(copyArgs(...))
end

function METHODS.FireAllClients(inst, ...)
	if mutedRemotes[inst] then
		return
	end
	signalOf(inst, "OnClientEvent"):fire(copyArgs(...))
end

local function invokeAs(side: string, callback: any, ...: any)
	local thread = coroutine.running()
	local previous = ctxOf[thread]
	ctxOf[thread] = { side = side, label = (previous or fallbackCtx).label }
	local results = table.pack(pcall(callback, ...))
	ctxOf[thread] = previous
	if not results[1] then
		error(results[2], 0)
	end
	return copyArgs(table.unpack(results, 2, results.n))
end

function METHODS.InvokeServer(inst, ...)
	local started = os.clock()
	while not S[inst].props.OnServerInvoke do
		if os.clock() - started > 2 then
			error(`InvokeServer: no OnServerInvoke callback on {fullName(inst)}`, 2)
		end
		ltask.wait(0.005)
	end
	return invokeAs("server", S[inst].props.OnServerInvoke, localPlayer, copyArgs(...))
end

function METHODS.Fire(inst, ...)
	signalOf(inst, "Event"):fire(copyArgs(...))
end

function METHODS.Invoke(inst, ...)
	local started = os.clock()
	while not S[inst].props.OnInvoke do
		if os.clock() - started > 2 then
			error(`Invoke: no OnInvoke callback on {fullName(inst)}`, 2)
		end
		ltask.wait(0.005)
	end
	return S[inst].props.OnInvoke(copyArgs(...))
end

-- Tweens
local TweenInfoMeta = { __type = "TweenInfo" }

local function isEnum(value: any, enumName: string): boolean
	return typeof(value) == "EnumItem" and tostring(value.EnumType) == "Enum." .. enumName
end

local TweenInfo = {
	new = function(time: any, style: any, direction: any, repeatCount: any, reverses: any, delayTime: any)
		if time ~= nil and type(time) ~= "number" then
			error("TweenInfo.new first argument expects a number for time.", 2)
		end
		if style ~= nil and not isEnum(style, "EasingStyle") then
			error("TweenInfo.new second argument expects a valid Enum.EasingStyle.", 2)
		end
		if direction ~= nil and not isEnum(direction, "EasingDirection") then
			error("TweenInfo.new third argument expects a valid Enum.EasingDirection.", 2)
		end
		if repeatCount ~= nil and type(repeatCount) ~= "number" then
			error("TweenInfo.new fourth argument expects a number.", 2)
		end
		if reverses ~= nil and type(reverses) ~= "boolean" then
			error("TweenInfo.new fifth argument expects a boolean.", 2)
		end
		if delayTime ~= nil and type(delayTime) ~= "number" then
			error("TweenInfo.new sixth argument expects a number.", 2)
		end
		return setmetatable({
			Time = time or 1,
			EasingStyle = style or roblox.Enum.EasingStyle.Quad,
			EasingDirection = direction or roblox.Enum.EasingDirection.Out,
			RepeatCount = repeatCount or 0,
			Reverses = reverses or false,
			DelayTime = delayTime or 0,
		}, TweenInfoMeta)
	end,
}

local tweenState: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any

function METHODS.Create(_, target, info, goals)
	if not isMock(target) then
		error("TweenService:Create failed because Instance is null", 2)
	end
	if getmetatable(info) ~= TweenInfoMeta then
		error("Unable to cast value to TweenInfo", 2)
	end
	if type(goals) ~= "table" then
		error("Unable to cast value to Dictionary", 2)
	end
	for property, goal in goals do
		local member = findMember(S[target].class, property)
		if type(member) ~= "table" then
			error(`TweenService:Create no property named '{property}' for object '{S[target].name}'`, 2)
		end
		local current = target[property]
		if current ~= nil and typeof(current) ~= typeof(goal) then
			error(
				`TweenService:Create property named '{property}' cannot be tweened due to type mismatch (property is a '{typeof(
					current
				)}', but given type is '{typeof(goal)}')`,
				2
			)
		end
	end
	local tween = newMock("Tween")
	tweenState[tween] = { target = target, info = info, goals = goals, token = 0 }
	return tween
end

function METHODS.Play(inst)
	local tween = tweenState[inst]
	if not tween then
		return
	end
	tween.token += 1
	local token = tween.token
	local info = tween.info
	if not info.Reverses and not S[tween.target].destroyed then
		for property, goal in tween.goals do
			tween.target[property] = goal
		end
	end
	if info.RepeatCount < 0 then
		return
	end
	local duration = (info.Time + info.DelayTime) * (1 + info.RepeatCount) * (if info.Reverses then 2 else 1)
	ltask.delay(duration / TIME_SCALE, function()
		if tween.token == token then
			fireIfExists(inst, "Completed", roblox.Enum.PlaybackState.Completed)
		end
	end)
end

function METHODS.Cancel(inst)
	local tween = tweenState[inst]
	if tween then
		tween.token += 1
	end
end
METHODS.Pause = METHODS.Cancel

-- Script environment --------------------------------------------------------------------------------

local InstanceLib = {
	new = function(className: string, parent: any?)
		if type(className) ~= "string" or not API[className] or API[className].nc then
			error(`Unable to create an Instance of type "{tostring(className)}"`, 2)
		end
		local inst = newMock(className)
		if parent ~= nil then
			setParent(inst, parent)
		end
		return inst
	end,
}

local RandomMeta = {}
RandomMeta.__index = RandomMeta
function RandomMeta.NextInteger(_, low: number, high: number): number
	return math.random(low, high)
end
function RandomMeta.NextNumber(_, low: number?, high: number?): number
	local value = math.random()
	return if low and high then low + (high - low) * value else value
end
function RandomMeta.Shuffle(_, list: { any })
	for index = #list, 2, -1 do
		local other = math.random(1, index)
		list[index], list[other] = list[other], list[index]
	end
end
function RandomMeta.Clone(self)
	return self
end
local Random = {
	new = function()
		return setmetatable({}, RandomMeta)
	end,
}

local function robloxTypeof(value: any): string
	if isMock(value) then
		return "Instance"
	end
	local meta = if type(value) == "table" then getmetatable(value) else nil
	if meta == Signal then
		return "RBXScriptSignal"
	elseif meta == TweenInfoMeta then
		return "TweenInfo"
	elseif meta == RandomMeta then
		return "Random"
	end
	return typeof(value)
end

local moduleCache: { [string]: { [any]: any } } = { server = {}, client = {} }
local makeEnv: (inst: any, side: string) -> { [string]: any }

local function loadSource(inst: any, side: string): (...any) -> ...any
	local source = S[inst].source or ""
	return luau.load(source, { debugName = fullName(inst), environment = makeEnv(inst, side) })
end

local function requireModule(target: any): any
	if not isMock(target) then
		error(`Attempted to call require with invalid argument(s): {robloxTypeof(target)}`, 2)
	end
	if S[target].class ~= "ModuleScript" then
		error(
			`Attempted to call require with a {S[target].class} ("{fullName(target)}"); only ModuleScripts can be required`,
			2
		)
	end
	local side = cur().side
	local cache = moduleCache[side]
	local entry = cache[target]
	if entry then
		if not entry.done then
			if entry.thread == coroutine.running() then
				error(`Requested module was required recursively: {fullName(target)}`, 2)
			end
			while not entry.done do
				ltask.wait(0.005)
			end
		end
		if entry.err then
			error(`Requested module experienced an error while loading: {fullName(target)}`, 2)
		end
		return entry.value
	end
	entry = { done = false, thread = coroutine.running() }
	cache[target] = entry
	local ok, result = xpcall(function()
		local results = table.pack(loadSource(target, side)())
		if results.n ~= 1 then
			error(`Module code did not return exactly one value: {fullName(target)}`, 0)
		end
		return results[1]
	end, function(message)
		return debug.traceback(tostring(message), 2)
	end)
	entry.done = true
	if not ok then
		entry.err = result
		fail(`{side}: require({fullName(target)})`, tostring(result))
		error(`Requested module experienced an error while loading: {fullName(target)}`, 2)
	end
	entry.value = result
	return result
end

local scriptOutput: { string } = {}

local function scriptTask()
	local lib = {}
	function lib.spawn(fn: any, ...: any)
		if type(fn) == "thread" then
			return ltask.spawn(fn, ...)
		end
		return spawnIn(cur(), fn, ...)
	end
	function lib.defer(fn: any, ...: any)
		if type(fn) == "thread" then
			return ltask.defer(fn, ...)
		end
		return ltask.defer(guard, cur(), fn, ...)
	end
	function lib.delay(seconds: number?, fn: any, ...: any)
		return ltask.delay((seconds or 0) / TIME_SCALE, guard, cur(), fn, ...)
	end
	function lib.wait(seconds: number?)
		local wanted = seconds or 0
		local started = os.clock()
		ltask.wait(math.max(wanted / TIME_SCALE, 0.001))
		return math.max(wanted, (os.clock() - started) * TIME_SCALE)
	end
	function lib.cancel(thread: thread)
		pcall(ltask.cancel, thread)
	end
	lib.synchronize = function() end
	lib.desynchronize = function() end
	return lib
end

local sharedTask = scriptTask()
local workspaceMock: any

function makeEnv(inst: any, _side: string): { [string]: any }
	local function emit(prefix: string, ...: any)
		local parts = table.pack(...)
		for index = 1, parts.n do
			parts[index] = tostring(parts[index])
		end
		table.insert(scriptOutput, prefix .. table.concat(parts, " "))
	end
	return {
		script = inst,
		game = game,
		workspace = workspaceMock,
		Instance = InstanceLib,
		Enum = roblox.Enum,
		Color3 = roblox.Color3,
		UDim = roblox.UDim,
		UDim2 = roblox.UDim2,
		Vector2 = roblox.Vector2,
		Vector3 = roblox.Vector3,
		CFrame = roblox.CFrame,
		Rect = roblox.Rect,
		Font = roblox.Font,
		NumberRange = roblox.NumberRange,
		NumberSequence = roblox.NumberSequence,
		NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
		ColorSequence = roblox.ColorSequence,
		ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
		BrickColor = roblox.BrickColor,
		TweenInfo = TweenInfo,
		Random = Random,
		typeof = robloxTypeof,
		require = requireModule,
		task = sharedTask,
		wait = sharedTask.wait,
		spawn = sharedTask.spawn,
		delay = sharedTask.delay,
		tick = function()
			return startTime + gameClock()
		end,
		time = gameClock,
		elapsedTime = gameClock,
		os = {
			clock = gameClock,
			time = function(value: any)
				if value then
					return os.time(value)
				end
				return startTime + math.floor(gameClock())
			end,
			date = os.date,
			difftime = os.difftime,
		},
		print = function(...)
			emit("", ...)
		end,
		warn = function(...)
			emit("[warn] ", ...)
		end,
	}
end

local function runScript(inst: any, side: string)
	local label = fullName(inst)
	spawnIn({ side = side, label = label }, function()
		loadSource(inst, side)()
	end)
end

-- Build the DataModel from the place file --------------------------------------------------------------

local function convert(real: any, parent: any?): any
	local className = real.ClassName
	local inst = newMock(className, real)
	local state = S[inst]
	state.name = real.Name
	if className == "Script" or className == "LocalScript" or className == "ModuleScript" then
		state.source = real.Source
		if className == "Script" then
			local ok, context = pcall(function()
				return real.RunContext
			end)
			state.runContext = if ok then tostring(context) else nil
		end
	end
	if parent then
		state.parent = parent
		table.insert(S[parent].children, inst)
	end
	for _, child in real:GetChildren() do
		convert(child, inst)
	end
	return inst
end

local realPlace = roblox.deserializePlace(fs.readFile(placePath))
game = convert(realPlace, nil)
S[game].name = "game"
workspaceMock = METHODS.GetService(game, "Workspace")
local camera = newMock("Camera")
S[camera].parent = workspaceMock
table.insert(S[workspaceMock].children, camera)
S[workspaceMock].props.CurrentCamera = camera

local Players = METHODS.GetService(game, "Players")
local ServerScriptService = METHODS.GetService(game, "ServerScriptService")
local StarterPlayer = METHODS.GetService(game, "StarterPlayer")
local RunService = METHODS.GetService(game, "RunService")
for _, name in { "ReplicatedStorage", "ServerStorage", "StarterGui", "Lighting", "SoundService", "TweenService" } do
	METHODS.GetService(game, name)
end

-- Heartbeat pump
ltask.spawn(function()
	while true do
		ltask.wait(1 / 30)
		local dt = TIME_SCALE / 30
		for _, name in { "Heartbeat", "RenderStepped", "PreRender", "PreSimulation", "PostSimulation" } do
			fireIfExists(RunService, name, dt)
		end
		fireIfExists(RunService, "Stepped", gameClock(), dt)
	end
end)

local function phase(title: string)
	if VERBOSE then
		print(`-- {title}`)
	end
end

-- 1. Server boot
phase("server boot")
local serverScripts = 0
for _, inst in METHODS.GetDescendants(ServerScriptService) do
	if S[inst].class == "Script" and not SKIP_SERVER[S[inst].name] then
		serverScripts += 1
		runScript(inst, "server")
	end
end
ltask.wait(0.4)

-- 2. Player joins
phase("player join")
local player = newMock("Player")
S[player].name = "SmokeTester"
S[player].props.Name = "SmokeTester"
S[player].props.UserId = 1
S[player].props.DisplayName = "SmokeTester"
local playerGui = newMock("PlayerGui")
S[playerGui].name = "PlayerGui"
setParent(playerGui, player)
local playerScripts = newMock("PlayerScripts")
S[playerScripts].name = "PlayerScripts"
setParent(playerScripts, player)
localPlayer = player
setParent(player, Players)
signalOf(Players, "PlayerAdded"):fire(player)

local starterScripts = METHODS.FindFirstChild(StarterPlayer, "StarterPlayerScripts")
local clientScripts = 0
if starterScripts then
	-- Worst-case clone order: every LocalScript starts before any sibling ModuleScript exists in
	-- PlayerScripts, so `require(script.Parent.Module)` without a WaitForChild fails here every time
	-- instead of only on unlucky Studio runs.
	local copies = {}
	for _, child in S[starterScripts].children do
		table.insert(copies, METHODS.Clone(child))
	end
	for _, copy in copies do
		if S[copy].class == "LocalScript" then
			setParent(copy, playerScripts)
			clientScripts += 1
			runScript(copy, "client")
		end
	end
	ltask.wait(0.1)
	for _, copy in copies do
		if S[copy].class ~= "LocalScript" then
			setParent(copy, playerScripts)
		end
	end
end

-- 2b. Prologue cinematic: a new player gets the film once, a tap on the Skip plaque does nothing, the
-- title lands, and the film removes itself and hands the screen to the opening dialogue.
-- On-screen size of a label's text: its TextSize times every UIScale above it.
local function renderedText(label: any): number
	return label.TextSize * layoutOf(label).scale
end

local function measureText(where: string, what: string, label: any, minimum: number)
	local size = renderedText(label)
	table.insert(
		measurements,
		string.format(
			"%-34s TextSize %d renders at %.1fpx (minimum %d)",
			`{where}: {what}`,
			label.TextSize,
			size,
			minimum
		)
	)
	if size < minimum - 0.05 then
		fail(where, string.format("%s renders at %.1fpx, under %dpx", what, size, minimum))
	end
end

phase("prologue cinematic")
local function childPath(rootInst: any, path: string): any
	local node = rootInst
	for _, part in string.split(path, "/") do
		node = node and METHODS.FindFirstChild(node, part)
	end
	return node
end
local function waitUntil(seconds: number, condition: () -> any): any
	local started = os.clock()
	while os.clock() - started < seconds do
		local value = condition()
		if value then
			return value
		end
		ltask.wait(0.005)
	end
	return condition()
end
local prologueCtx: Ctx = { side = "client", label = "harness prologue" }
local function holdInput(button: any, signal: string)
	spawnIn(prologueCtx, function()
		fireIfExists(
			button,
			signal,
			{ UserInputType = roblox.Enum.UserInputType.MouseButton1, KeyCode = roblox.Enum.KeyCode.Space }
		)
	end)
end
-- Checks the house Skip plaque inside `guiName`; returns its button.
local function checkSkipPlaque(where: string, guiName: string): any
	local gui = METHODS.FindFirstChild(playerGui, guiName)
	local button = gui and METHODS.FindFirstChild(gui, "SkipPlaque")
	if not button then
		fail(where, `no Skip plaque in PlayerGui/{guiName}`)
		return nil
	end
	local hanzi, caption = METHODS.FindFirstChild(button, "Hanzi"), METHODS.FindFirstChild(button, "Label")
	if button.Size.X.Offset < 44 or button.Size.Y.Offset < 44 then
		fail(where, `Skip plaque touch target is {button.Size}, under 44px`)
	elseif not METHODS.FindFirstChild(button, "HoldRing") then
		fail(where, "Skip plaque has no hold ring")
	elseif gui.IgnoreGuiInset or gui.ScreenInsets == roblox.Enum.ScreenInsets.None then
		fail(where, "Skip plaque ScreenGui ignores the safe-area insets")
	elseif guiName == "PrologueSkip" then
		if
			hanzi
			or not caption
			or caption.Text ~= "Hold to Skip"
			or caption.TextSize < 18
			or caption.FontFace.Weight ~= roblox.Enum.FontWeight.Bold
			or S[button].attrs.WebtoonPanel ~= true
			or not METHODS.FindFirstChildOfClass(button, "UIStroke")
		then
			fail(where, "prologue Skip needs a bordered webtoon panel and a bold English label")
		end
	elseif not hanzi or hanzi.Text ~= "跳過" or hanzi.TextSize < 26 then
		fail(where, `Skip plaque hanzi wrong: {hanzi and hanzi.Text} at {hanzi and hanzi.TextSize}px`)
	elseif not caption or caption.TextSize < 15 or caption.FontFace.Weight ~= roblox.Enum.FontWeight.Bold then
		fail(where, "Skip plaque caption must be bold Merriweather at 15px or more")
	elseif not METHODS.FindFirstChild(button, "Lacquer") or not METHODS.FindFirstChild(button, "BrassCorner") then
		fail(where, "Skip plaque lost its lacquer gradient or brass corners")
	end
	return button
end
-- Two boxes share pixels (with half a pixel of tolerance).
local function overlaps(a: Box, b: Box): boolean
	return a.x < b.x + b.w - 0.5 and b.x < a.x + a.w - 0.5 and a.y < b.y + b.h - 0.5 and b.y < a.y + a.h - 0.5
end
local function describeBox(box: Box): string
	return `{math.floor(box.w)}x{math.floor(box.h)} at ({math.floor(box.x)},{math.floor(box.y)})`
end
local function checkTitle(where: string, film: any)
	local impact = childPath(film, "Overlay/ImpactCard")
	local series = impact and METHODS.FindFirstChild(impact, "Manhwa")
	local main = impact and METHODS.FindFirstChild(impact, "RiftTower")
	if not (impact and series and main) then
		fail(where, "the Manhwa Rift Tower title card is missing")
		return
	end
	if series.Text ~= "MANHWA" or main.Text ~= "RIFT TOWER" then
		fail(where, `title rows wrong: {series.Text} / {main.Text}`)
	elseif S[impact].attrs.WebtoonPanel ~= true or not METHODS.FindFirstChildOfClass(impact, "UIStroke") then
		fail(where, "the title needs a bordered webtoon panel")
	end
	if LAYOUT then
		measureText(where, "title series", series, 19)
		measureText(where, "title main", main, 30)
		local box = layoutOf(impact)
		if
			box.x < SAFE_SIDE - 0.5
			or box.y < -0.5
			or box.x + box.w > VIEW_W - SAFE_SIDE + 0.5
			or box.y + box.h > VIEW_H - SAFE_BOTTOM + 0.5
		then
			fail(where, `title card is {describeBox(box)}, outside the device-safe canvas`)
		end
		if overlaps(layoutOf(series), layoutOf(main)) then
			fail(where, "the two title lines overlap")
		end
	end
	if not waitUntil(3, function()
		return S[film].attrs.TitleShown == true
	end) then
		fail(where, "the title never appeared")
	end
	if not waitUntil(3, function()
		return S[film].attrs.TitleCleared == true
	end) then
		fail(where, "the title did not clear before handoff")
	end
end

-- The arena fights from the moment the player joins, so AudioManager must keep it silent until
-- Shared/IntroGate opens: the gate attribute is unset and the Arena SoundGroup sits at volume 0.
local INTRO_FINISHED = "MurimIntroFinished"
local function arenaGroup(): any
	return childPath(METHODS.GetService(game, "SoundService"), "MurimAudioRuntime/SFX/Arena")
end
local function checkArenaSilent(where: string)
	local group = arenaGroup()
	if not group then
		fail(where, "SoundService.MurimAudioRuntime.SFX.Arena SoundGroup is missing")
	elseif S[player].attrs[INTRO_FINISHED] == true or group.Volume ~= 0 then
		fail(
			where,
			`arena audio is not gated (intro finished = {S[player].attrs[INTRO_FINISHED]}, volume {group.Volume})`
		)
	end
end

do
	local where = "prologue cinematic"
	local film = waitUntil(3, function()
		return METHODS.FindFirstChild(playerGui, "PrologueCinematic")
	end)
	if not film then
		fail(where, "a new player never got the PrologueCinematic ScreenGui")
	else
		checkArenaSilent(where)
		local button = checkSkipPlaque(where, "PrologueSkip")
		if button then
			-- A tap (press and release at once) must not skip.
			holdInput(button, "InputBegan")
			holdInput(button, "InputEnded")
			ltask.wait(0.05)
			if not METHODS.FindFirstChild(playerGui, "PrologueCinematic") then
				fail(where, "a single tap on the Skip plaque skipped the cinematic")
			end
		end
		local line = childPath(film, "Overlay/Subtitle/Line")
		if not line then
			fail(where, "the subtitle label is missing")
		else
			local subtitle = S[line].parent
			if S[subtitle].attrs.WebtoonPanel ~= true then
				fail(where, "the subtitle needs a bordered webtoon panel")
			end
			measureText(where, "subtitle", line, 18)
		end
		checkTitle(where, film)
		local gone = waitUntil(3, function()
			return METHODS.FindFirstChild(playerGui, "PrologueCinematic") == nil
		end)
		local dialogue = METHODS.FindFirstChild(playerGui, "DialogueUI")
		if not gone then
			fail(where, "the cinematic is still on screen long after its runtime")
		elseif METHODS.FindFirstChild(playerGui, "PrologueSkip") then
			fail(where, "the cinematic left its Skip plaque behind")
		elseif not dialogue or dialogue.Enabled ~= true then
			fail(where, "the cinematic did not hand over to the opening DialogueUI")
		else
			checkSkipPlaque("prologue dialogue", "DialogueSkip")
			checkArenaSilent("prologue dialogue")
		end
	end
end
ltask.wait(1.5)

-- 3. Expectations about the booted HUD
phase("boot expectations")
local expectPath = scriptDir .. "/smoke-expect.json"
if not fs.isFile(expectPath) then
	expectPath = "tools/verify/smoke-expect.json"
end
local expect = serde.decode("json", fs.readFile(expectPath))

local function findGui(name: string): any
	return METHODS.FindFirstChild(playerGui, name)
end

local function isShown(inst: any): boolean
	local node = inst
	while node and node ~= playerGui do
		local class = S[node].class
		if classIsA(class, "GuiObject") and node.Visible == false then
			return false
		elseif classIsA(class, "LayerCollector") and node.Enabled == false then
			return false
		end
		node = S[node].parent
	end
	return node == playerGui
end

for _, name in expect.screenGuis do
	local gui = findGui(name)
	if not gui then
		fail("boot", `ScreenGui "{name}" was never parented to PlayerGui (its LocalScript died or is still yielding)`)
	end
end
for _, name in expect.visibleAtBoot do
	local gui = findGui(name)
	if gui and not isShown(gui) then
		fail("boot", `ScreenGui "{name}" should be visible at boot but is disabled`)
	end
end
for _, name in expect.hiddenAtBoot do
	local gui = findGui(name)
	if gui and isShown(gui) then
		local anyVisible = false
		for _, child in S[gui].children do
			if classIsA(S[child].class, "GuiObject") and child.Visible then
				anyVisible = true
			end
		end
		if anyVisible then
			fail("boot", `ScreenGui "{name}" must not be on screen at boot`)
		end
	end
end
for _, path in expect.requiredDescendants do
	local node = playerGui
	for _, part in string.split(path, "/") do
		node = node and METHODS.FindFirstChild(node, part, true)
	end
	if not node then
		fail("boot", `expected GUI element "{path}" is missing`)
	end
end

-- 4. Open every panel, then press every button a few times.
phase("panels")
local clientCtx: Ctx = { side = "client", label = "harness input" }
local function asClient(fn: () -> ())
	local done = false
	spawnIn(clientCtx, function()
		fn()
		done = true
	end)
	local started = os.clock()
	while not done and os.clock() - started < 2 do
		ltask.wait(0.005)
	end
end

-- Every panel root is tagged by PanelRouter with the names of the panels it belongs to.
local PANEL_TAG = "MurimPanel"
local panelRoots: { { inst: any, names: { string } } } = {}
local panelNames: { [string]: boolean } = {}
for _, inst in METHODS.GetDescendants(playerGui) do
	local tag = S[inst].attrs[PANEL_TAG]
	if type(tag) == "string" then
		local names = string.split(tag, ",")
		table.insert(panelRoots, { inst = inst, names = names })
		for _, name in names do
			panelNames[name] = true
		end
	end
end

local function rootShown(inst: any): boolean
	if classIsA(S[inst].class, "LayerCollector") then
		return inst.Enabled ~= false
	end
	return inst.Visible ~= false
end

-- Fails unless exactly the roots of `open` (nil: none) are shown.
local function checkPanels(where: string, open: string?)
	for _, root in panelRoots do
		local owned = open ~= nil and table.find(root.names, open) ~= nil
		local shown = rootShown(root.inst)
		if owned and not shown then
			fail(where, `panel {open}: root {METHODS.GetFullName(root.inst)} is hidden`)
		elseif owned and not isShown(root.inst) then
			fail(where, `panel {open}: root {METHODS.GetFullName(root.inst)} has a hidden ancestor`)
		elseif shown and not owned then
			fail(
				where,
				`panel {table.concat(root.names, "/")} is still shown (root {METHODS.GetFullName(root.inst)}) while {open or "no panel"} is open`
			)
		end
	end
end

local function activePanel(): string?
	local value = S[player].attrs.ActivePanel
	return if type(value) == "string" and value ~= "" and value ~= "Battle" then value else nil
end

local SETTLE = 0.35
for _, panel in expect.panels do
	if panel ~= "Battle" and not panelNames[panel] then
		fail("panels", `panel {panel} is not registered with PanelRouter`)
	end
end
-- Layout checks (only with --viewport): nothing that is on screen may be larger than the viewport or hang
-- off it unless it scrolls, and on a phone every button that can be tapped is at least 44x44.
local TOUCH_MIN = 44
local layoutChecks, touchChecks = 0, 0
local smallestTouch = math.huge

local function scrolls(inst: any): boolean
	local node = S[inst].parent
	while node and node ~= playerGui do
		if S[node].class == "ScrollingFrame" then
			return true
		end
		node = S[node].parent
	end
	return false
end

-- Dims and backdrops reach past the safe area on purpose.
local function isBackdrop(inst: any): boolean
	local name = S[inst].name
	return name == "Backdrop" or name == "Shade" or S[inst].attrs.FullBleed == true
end

local function checkLayout(where: string, panel: string?, root: any?)
	if not LAYOUT then
		return
	end
	local function visit(inst: any, inPanel: boolean)
		local state = S[inst]
		if classIsA(state.class, "GuiObject") then
			-- MurimChrome is decoration (watermarks, corner knots) clipped by its own frame.
			if inst.Visible == false or state.name == "MurimChrome" then
				return
			end
			local tag = state.attrs[PANEL_TAG]
			if type(tag) == "string" and panel and table.find(string.split(tag, ","), panel) then
				inPanel = true
			end
			local box = layoutOf(inst)
			local major = state.attrs.PhoneSheet == true
				or type(tag) == "string"
				or ((state.class == "Frame" or state.class == "ScrollingFrame") and box.w >= 100 and box.h >= 100)
			local sheet = state.attrs.PhoneSheet == true
			if (sheet or (inPanel and major)) and not scrolls(inst) and not isBackdrop(inst) then
				layoutChecks += 1
				-- A dim that covers the whole screen may ride along with the arena's hit shake; only its size counts.
				local covers = box.w >= VIEW_W - 0.5 and box.h >= VIEW_H - 0.5
				local outside = box.x < -0.5
					or box.y < -0.5
					or box.x + box.w > VIEW_W + 0.5
					or box.y + box.h > VIEW_H + 0.5
				if box.w > VIEW_W + 0.5 or box.h > VIEW_H + 0.5 or (outside and not covers) then
					fail(
						where,
						`{METHODS.GetFullName(inst)} is {math.floor(box.w)}x{math.floor(box.h)} at ({math.floor(box.x)},{math.floor(
							box.y
						)}), outside the {VIEW_W}x{VIEW_H} viewport`
					)
				end
			end
			-- A phone sheet scrolls vertically only, so whatever it hosts must fit its width.
			if state.class == "ScrollingFrame" and state.parent and S[state.parent].attrs.PhoneSheet == true then
				-- A touch that starts on an Active container never drags the sheet's scroller.
				local function dragBlockers(node: any)
					for _, child in S[node].children do
						local class = S[child].class
						if classIsA(class, "GuiObject") then
							if
								child.Active == true
								and not (
									classIsA(class, "GuiButton")
									or class == "TextBox"
									or class == "ScrollingFrame"
								)
							then
								fail(
									where,
									`{METHODS.GetFullName(child)} is Active inside a phone sheet: it blocks scrolling`
								)
							end
							dragBlockers(child)
						end
					end
				end
				dragBlockers(inst)
				local function hosted(node: any)
					for _, child in S[node].children do
						if classIsA(S[child].class, "GuiObject") and child.Visible ~= false then
							local inner = layoutOf(child)
							if S[child].name == "Holder" then
								hosted(child)
							elseif inner.x < box.x - 0.5 or inner.x + inner.w > box.x + box.w + 0.5 then
								fail(
									where,
									`{METHODS.GetFullName(child)} is {math.floor(inner.w)}px wide at x={math.floor(
										inner.x
									)}: it does not fit the {math.floor(box.w)}px phone sheet, which only scrolls vertically`
								)
							end
						end
					end
				end
				hosted(inst)
			end
			local overlay = isBackdrop(inst) or (box.w >= VIEW_W * 0.5 and box.h >= VIEW_H * 0.5)
			if PHONE and classIsA(state.class, "GuiButton") and not overlay and state.attrs.TouchExempt ~= true then
				touchChecks += 1
				smallestTouch = math.min(smallestTouch, box.w, box.h)
				if box.w < TOUCH_MIN - 0.5 or box.h < TOUCH_MIN - 0.5 then
					fail(
						where,
						`{METHODS.GetFullName(inst)} is {math.floor(box.w)}x{math.floor(box.h)}, under the {TOUCH_MIN}px touch minimum`
					)
				end
			end
		elseif classIsA(state.class, "LayerCollector") and inst.Enabled == false then
			return
		end
		for _, child in state.children do
			visit(child, inPanel)
		end
	end
	visit(root or playerGui, false)
end

-- Records where an open panel's phone sheet sits and how large the panel it hosts is.
local function measureSheet(panel: string)
	if not PHONE then
		return
	end
	local function visit(inst: any)
		local state = S[inst]
		if classIsA(state.class, "GuiObject") then
			if inst.Visible == false then
				return
			end
			if state.attrs.PhoneSheet == true then
				local box = layoutOf(inst)
				local body = METHODS.FindFirstChild(inst, "Scroll")
				local holder = body and METHODS.FindFirstChild(body, "Holder")
				local window = if body then layoutOf(body) else box
				local hosted = { w = 0, h = 0 }
				if holder then
					for _, child in S[holder].children do
						if classIsA(S[child].class, "GuiObject") then
							hosted = layoutOf(child)
						end
					end
				end
				table.insert(
					measurements,
					string.format(
						"%-16s sheet %dx%d at (%d,%d); scroll window %dx%d; panel %dx%d (%s)",
						panel,
						box.w,
						box.h,
						box.x,
						box.y,
						window.w,
						window.h,
						hosted.w,
						hosted.h,
						if hosted.h > window.h + 0.5 then "scrolls vertically" else "fits"
					)
				)
				return
			end
		elseif classIsA(state.class, "LayerCollector") and inst.Enabled == false then
			return
		end
		for _, child in state.children do
			visit(child)
		end
	end
	visit(playerGui)
end

checkPanels("boot", nil)
checkLayout("boot", nil)
local allPanels: { string } = {}
for name in panelNames do
	table.insert(allPanels, name)
end
table.sort(allPanels)
for _, panel in allPanels do
	asClient(function()
		METHODS.SetAttribute(player, "ActivePanel", panel)
	end)
	ltask.wait(SETTLE)
	checkPanels(`open {panel}`, panel)
	checkLayout(`open {panel}`, panel)
	measureSheet(panel)
end
asClient(function()
	METHODS.SetAttribute(player, "ActivePanel", "Battle")
end)
ltask.wait(SETTLE)
checkPanels("close all", nil)

-- Click path: each nav medallion and dock plaque opens exactly its own panel over whatever was open, and a
-- second press closes it.
phase("panel buttons")
local function press(inst: any)
	asClient(function()
		fireIfExists(inst, "Activated", nil, 1)
	end)
	ltask.wait(SETTLE)
end
local openers: { any } = {}
for _, inst in METHODS.GetDescendants(playerGui) do
	if classIsA(S[inst].class, "GuiButton") and S[inst].attrs.MurimDock then
		table.insert(openers, inst)
	end
end
for _, path in expect.panelButtons do
	local node: any = playerGui
	for _, part in string.split(path, "/") do
		node = node and METHODS.FindFirstChild(node, part)
	end
	if node then
		table.insert(openers, node)
	else
		fail("panel buttons", `missing button PlayerGui/{path}`)
	end
end
local previous: any = nil
for _, opener in openers do
	local where = `press {METHODS.GetFullName(opener)}`
	press(opener)
	local opened = activePanel()
	if not opened then
		fail(where, "no panel opened")
	else
		checkPanels(where, opened)
	end
	previous = opener
end
if previous then
	press(previous)
	checkPanels(`second press {METHODS.GetFullName(previous)}`, nil)
end
for _, opener in openers do
	press(opener)
	press(opener)
	if activePanel() then
		fail(`press {METHODS.GetFullName(opener)} twice`, `panel {activePanel()} stayed open`)
	end
end
for path, panel in expect.buttonOpens do
	local node: any = playerGui
	for _, part in string.split(path, "/") do
		node = node and METHODS.FindFirstChild(node, part)
	end
	if node then
		press(node)
		if activePanel() ~= panel then
			fail(`press PlayerGui/{path}`, `expected panel {panel}, got {activePanel() or "none"}`)
		end
		checkPanels(`press PlayerGui/{path}`, panel)
		press(node)
	end
end
checkPanels("after panel buttons", nil)

phase("tower hub handoff and routes")
do
	local where = "tower hub"
	local more = childPath(playerGui, "MurimArena/Root/More")
	local dock = findGui("MurimDock")
	local entry = dock and childPath(dock, "Board/TowerButton")
	local hub = childPath(playerGui, "TowerUI/HubShade/Hub")
	local climb = childPath(playerGui, "TowerUI/ClimbShade/Climb")
	local hubBack = hub and childPath(hub, "Back")
	local climbBack = climb and childPath(climb, "Back")
	if not (more and entry and hub and climb and hubBack and climbBack) then
		fail(where, "the Tower entry, hub, climb or Battle buttons are missing")
	else
		if not childPath(entry, "AgendaDot") then
			fail(where, "Today's activity marker did not follow the relocated Tower entry")
		end
		local before = {
			storyDone = player:GetAttribute("MurimStoryIntroDone"),
			aborted = player:GetAttribute("MurimIntroAborted"),
			step = player:GetAttribute("OnboardingStep"),
			draft = player:GetAttribute("StarterDraftStatus"),
		}
		asClient(function()
			METHODS.SetAttribute(player, "StarterDraftStatus", "pending")
			METHODS.SetAttribute(player, "ActivePanel", "Battle")
			METHODS.SetAttribute(player, "MurimStoryIntroDone", false)
			METHODS.SetAttribute(player, "MurimIntroAborted", nil)
			METHODS.SetAttribute(player, "OnboardingStep", 0)
			METHODS.SetAttribute(player, "StarterDraftStatus", "skipped")
		end)
		ltask.wait(SETTLE)
		checkPanels("tower waits for prologue", nil)
		asClient(function()
			METHODS.SetAttribute(player, "MurimStoryIntroDone", true)
		end)
		ltask.wait(SETTLE)
		checkPanels("tower waits for welcome", nil)
		asClient(function()
			METHODS.SetAttribute(player, "StarterDraftStatus", "pending")
			METHODS.SetAttribute(player, "OnboardingStep", 1)
		end)
		ltask.wait(SETTLE)
		local resumeDraft = childPath(playerGui, "StarterDraftUI/ResumeStarterDraft")
		local draftBackdrop = childPath(playerGui, "StarterDraftUI/Backdrop")
		if activePanel() ~= "StarterDraft" and resumeDraft and isShown(resumeDraft) then
			-- Earlier smoke phases can already have opened and dismissed the one-time offer.
			checkPanels("a previous draft dismissal stays dismissed", nil)
			press(resumeDraft)
		end
		checkPanels("tower waits for pending draft", "StarterDraft")
		if draftBackdrop and resumeDraft then
			press(draftBackdrop)
			checkPanels("dismissed draft returns to Arena", nil)
			if player:GetAttribute("StarterDraftStatus") ~= "pending" or not isShown(resumeDraft) then
				fail(where, "dismissal forfeits the draft or leaves no way back")
			end
			local bounds = layoutOf(resumeDraft)
			if bounds.w < 44 or bounds.h < 44 then
				fail(where, `draft recovery touch target is only {bounds.w}x{bounds.h}`)
			end
			if bounds.x < SAFE_SIDE or bounds.x + bounds.w > VIEW_W - SAFE_SIDE then
				fail(where, "draft recovery sits outside the horizontal device safe area")
			end
			press(resumeDraft)
			checkPanels("draft recovery opens the pending draft", "StarterDraft")
		else
			fail(where, "draft recovery button or backdrop is missing")
		end
		asClient(function()
			METHODS.SetAttribute(player, "StarterDraftStatus", "claimed")
		end)
		ltask.wait(SETTLE)
		checkPanels("tower does not replace the draft", "StarterDraft")
		asClient(function()
			METHODS.SetAttribute(player, "ActivePanel", "Battle")
		end)
		ltask.wait(SETTLE)
		checkPanels("tower opens after the draft closes", "TowerHub")
		press(hubBack)
		checkPanels("tower dismisses to Battle without reopening", nil)

		for name, destination in expect.hubButtonOpens do
			press(more)
			press(entry)
			checkPanels(where, "TowerHub")
			local route = childPath(hub, "Scroll/" .. name)
			if not route or not isShown(route) then
				fail(where, `missing hub route {name}`)
				press(hubBack)
				continue
			end
			press(route)
			if activePanel() ~= destination then
				fail(where, `{name} opened {activePanel() or "Battle"}, expected {destination}`)
			end
			checkPanels(where, destination)
			if destination == "Storyline" then
				local storyline = findGui("StorylineScroll")
				local worlds = storyline and METHODS.FindFirstChild(storyline, "TowerCampaignList", true)
				if not worlds or not isShown(worlds) then
					fail(where, "Tower campaign route did not show Manhwa Worlds")
				end
			end
			if destination == "Tower" then
				press(climbBack)
				checkPanels("weekly climb backs out to Battle", nil)
			else
				asClient(function()
					METHODS.SetAttribute(player, "ActivePanel", "Battle")
				end)
				ltask.wait(SETTLE)
			end
		end
		asClient(function()
			METHODS.SetAttribute(player, "ActivePanel", "Agenda")
		end)
		ltask.wait(SETTLE)
		local agenda = findGui("AgendaUI")
		local agendaBoard = agenda and METHODS.FindFirstChild(agenda, "AgendaBoard", true)
		local climbShortcut: any = nil
		for _, row in if agendaBoard then METHODS.GetChildren(agendaBoard) else {} do
			local rowName = METHODS.FindFirstChild(row, "Name")
			if rowName and rowName.Text == "Tower" then
				climbShortcut = METHODS.FindFirstChild(row, "Go")
				break
			end
		end
		if climbShortcut and isShown(climbShortcut) then
			press(climbShortcut)
			checkPanels("Today's Tower shortcut opens Weekly Climb directly", "Tower")
			local helpButton = childPath(climb, "InfoButton")
			if helpButton then
				press(helpButton)
				local help = findGui("MurimInfoTip")
				if not help or not help.Enabled then
					fail(where, "Weekly Climb help did not open")
				else
					asClient(function()
						local gamepadBack = {
							KeyCode = roblox.Enum.KeyCode.ButtonB,
							UserInputType = roblox.Enum.UserInputType.Gamepad1,
						}
						fireIfExists(game:GetService("UserInputService"), "InputBegan", gamepadBack, false)
					end)
					ltask.wait(SETTLE)
					if help.Enabled then
						fail(where, "gamepad Back did not dismiss Weekly Climb help")
					end
					checkPanels("gamepad Back dismisses help without leaving Weekly Climb", "Tower")
				end
			else
				fail(where, "Weekly Climb help button is missing")
			end
			press(climbBack)
		else
			fail(where, "Today's Tower shortcut is missing or hidden")
			asClient(function()
				METHODS.SetAttribute(player, "ActivePanel", "Battle")
			end)
		end
		asClient(function()
			METHODS.SetAttribute(player, "StarterDraftStatus", before.draft)
			METHODS.SetAttribute(player, "OnboardingStep", before.step)
			METHODS.SetAttribute(player, "MurimStoryIntroDone", before.storyDone)
			METHODS.SetAttribute(player, "MurimIntroAborted", before.aborted)
		end)
	end
end

phase("arena navigation")
do
	local where = "arena navigation"
	local arena = childPath(playerGui, "MurimArena/Root")
	local nav = arena and childPath(arena, "BottomNav")
	local more = arena and childPath(arena, "More")
	local tutorialStages = arena and childPath(arena, "StagePanel/TutorialStages")
	local dock = findGui("MurimDock")
	local board = dock and childPath(dock, "Board")
	local stages = board and childPath(board, "StagesButton")
	local today = board and childPath(board, "TodayButton")
	local dismiss = dock and childPath(dock, "Backdrop")
	if not (nav and more and tutorialStages and board and stages and today and dismiss) then
		fail(where, "missing the primary rail, contextual tutorial shortcut, or More menu")
	else
		local previousStep = player:GetAttribute("OnboardingStep")
		local function setStep(step: number?)
			asClient(function()
				METHODS.SetAttribute(player, "OnboardingStep", step)
			end)
			ltask.wait(SETTLE)
		end

		local function checkRail(buttons: { any })
			for index, button in buttons do
				local box = layoutOf(button)
				if
					box.x < SAFE_SIDE - 0.5
					or box.x + box.w > VIEW_W - SAFE_SIDE + 0.5
					or box.y < 0
					or box.y + box.h > VIEW_H - SAFE_BOTTOM + 0.5
					or (VIEW_W <= 1024 and classIsA(S[button].class, "GuiButton") and (box.w < 43.9 or box.h < 43.9))
				then
					fail(where, `{button.Name} does not fit the safe navigation rail`)
				end
				for otherIndex = index + 1, #buttons do
					local other = layoutOf(buttons[otherIndex])
					if
						box.x < other.x + other.w - 0.5
						and other.x < box.x + box.w - 0.5
						and box.y < other.y + other.h - 0.5
						and other.y < box.y + box.h - 0.5
					then
						fail(where, `{button.Name} overlaps {buttons[otherIndex].Name}`)
					end
				end
			end
		end

		setStep(999)
		if not isShown(more) or isShown(board) or isShown(tutorialStages) then
			fail(where, "returning players should see More with the dock closed and the tutorial shortcut hidden")
		end
		local buttons = {}
		local railCount = 0
		for _, child in METHODS.GetChildren(nav) do
			if classIsA(S[child].class, "GuiButton") and isShown(child) then
				railCount += 1
			end
		end
		if railCount ~= 2 then -- Summon is the third primary entry and retains its Root/Summon path.
			fail(where, `expected two BottomNav children beside Root/Summon, found {railCount}`)
		end
		local function checkWebtoonButton(button: any, text: string)
			if button.Text ~= text or button:GetAttribute("WebtoonPanel") ~= true then
				fail(where, `{button.Name} must show the English label {text} as a Webtoon button`)
			end
		end
		checkWebtoonButton(more, "More")
		checkWebtoonButton(tutorialStages, "Stages")
		for _, route in
			{
				{ "Summon", "SummoningHall", "Summon" },
				{ "BottomNav/Prestige", "Rebirth", "Prestige" },
				{ "BottomNav/Heroines", "Heroes", "Heroines" },
			}
		do
			local button = childPath(arena, route[1])
			if not button or not isShown(button) then
				fail(where, `missing visible button for {route[2]}`)
				continue
			end
			table.insert(buttons, button)
			checkWebtoonButton(button, route[3])
			press(button)
			checkPanels(where, route[2])
			press(button)
			checkPanels(where, nil)
		end
		if #buttons == 3 then
			if buttons[1].NextSelectionUp ~= more or more.NextSelectionDown ~= buttons[1] then
				fail(where, "gamepad cannot move between the primary row and More")
			end
			local colors = {}
			for index, button in buttons do
				if
					button.NextSelectionLeft ~= buttons[index - 1]
					or button.NextSelectionRight ~= buttons[index + 1]
				then
					fail(where, `{button.Name} has incorrect directional focus`)
				end
				local accent = childPath(button, "NavAccent")
				local feedback = childPath(button, "WebtoonPress")
				if not accent or colors[accent.BackgroundColor3] then
					fail(where, `{button.Name} has no distinct accent`)
				else
					colors[accent.BackgroundColor3] = true
					if not feedback or feedback.BackgroundColor3 ~= accent.BackgroundColor3 then
						fail(where, `{button.Name} has no matching press accent`)
					end
				end
			end
		end

		local guiService = game:GetService("GuiService")
		asClient(function()
			guiService.SelectedObject = more
		end)
		press(more)
		if not isShown(board) or not isShown(stages) or not isShown(today) or guiService.SelectedObject ~= stages then
			fail(where, "opening More did not reveal its routes and move focus off the primary rail")
		end
		checkPanels(where, nil)
		press(dismiss)
		if isShown(board) or guiService.SelectedObject ~= more then
			fail(where, "closing More did not restore focus")
		end
		press(more)
		press(today)
		checkPanels(where, "Agenda")
		asClient(function()
			METHODS.SetAttribute(player, "ActivePanel", "Battle")
		end)
		ltask.wait(SETTLE)
		press(more)
		press(stages)
		checkPanels(where, "Story")
		if isShown(board) then
			fail(where, "More remained visible after opening Farm Stages")
		end
		asClient(function()
			guiService.SelectedObject = nil
			METHODS.SetAttribute(player, "ActivePanel", "Battle")
		end)
		ltask.wait(SETTLE)
		checkPanels(where, nil)

		setStep(5) -- open_story
		if not isShown(tutorialStages) then
			fail(where, "the Stages tutorial shortcut should be visible beside the boss challenge")
		end
		if LAYOUT then
			table.insert(buttons, more)
			table.insert(buttons, tutorialStages)
			table.insert(buttons, childPath(arena, "Controls"))
			table.insert(buttons, childPath(arena, "AudioToggle"))
			checkRail(buttons)
			local moreBox = layoutOf(more)
			for _, path in { "PlayerBadge", "Wallet", "IdleSpoilsButton" } do
				local control = childPath(arena, path)
				if control and overlaps(moreBox, layoutOf(control)) then
					fail(where, `More overlaps {path}`)
				end
			end
			if moreBox.y < TOPBAR then
				fail(where, "More overlaps the Roblox topbar")
			end
		end
		press(tutorialStages)
		checkPanels(where, "Story")
		asClient(function()
			METHODS.SetAttribute(player, "ActivePanel", "Battle")
		end)
		ltask.wait(SETTLE)
		checkPanels(where, nil)
		setStep(previousStep)

		if LAYOUT then
			local wallet = childPath(arena, "Wallet")
			local walletBox = layoutOf(wallet)
			local challenge = layoutOf(childPath(arena, "StagePanel/ChallengeBoss"))
			local nearChallenge = walletBox.x < challenge.x + challenge.w - 0.5
				and walletBox.y < challenge.y + challenge.h - 0.5
				and challenge.y < walletBox.y + walletBox.h - 0.5
			if nearChallenge or walletBox.x + walletBox.w > VIEW_W - SAFE_SIDE + 0.5 then
				fail(where, "wallet overlaps the boss challenge or extends beyond the safe edge")
			end
			if not PHONE and VIEW_W < 1200 then
				local badge = childPath(arena, "PlayerBadge")
				local ribbon = badge and childPath(badge, "Ribbon")
				local level = ribbon and childOfClass(ribbon, "TextLabel")
				local xp = ribbon and childOfClass(ribbon, "Frame")
				if not (level and xp and isShown(level) and isShown(xp)) then
					fail(where, "the tablet HUD does not show squad level and XP")
				else
					local box, parent = layoutOf(ribbon), layoutOf(badge)
					if box.x + box.w > parent.x + parent.w + 0.5 or box.y + box.h > parent.y + parent.h + 0.5 then
						fail(where, "the tablet squad progress ribbon extends beyond the badge")
					end
				end
			end
			local value: any = nil
			for _, pill in METHODS.GetChildren(wallet) do
				if S[pill].class == "Frame" and pill.LayoutOrder == 3 then
					value = childPath(pill, "Value")
					break
				end
			end
			if not value then
				fail(where, "Spirit Iron has no balance label")
			else
				local abbreviated = false
				local previous = player:GetAttribute("MurimSpiritIron")
				local watch = value:GetPropertyChangedSignal("Text"):Connect(function()
					abbreviated = abbreviated or value.Text == "1.0T"
				end)
				asClient(function()
					METHODS.SetAttribute(player, "MurimSpiritIron", 1e12)
				end)
				waitUntil(SETTLE, function()
					return abbreviated
				end)
				watch:Disconnect()
				if not abbreviated or layoutOf(value).w < 50 then
					fail(where, `Spirit Iron never fit the trillion balance in its {layoutOf(value).w}px label`)
				end
				asClient(function()
					if player:GetAttribute("MurimSpiritIron") == 1e12 then
						METHODS.SetAttribute(player, "MurimSpiritIron", previous)
					end
				end)
			end
		end
	end
end

phase("buttons")
local pressed = 0
for _ = 1, 3 do
	for _, inst in METHODS.GetDescendants(playerGui) do
		if
			not S[inst].destroyed
			and classIsA(S[inst].class, "GuiButton")
			and METHODS.IsDescendantOf(inst, playerGui)
		then
			pressed += 1
			asClient(function()
				fireIfExists(inst, "MouseEnter", 0, 0)
				fireIfExists(inst, "MouseButton1Down", 0, 0)
				fireIfExists(inst, "MouseButton1Click")
				fireIfExists(inst, "Activated", nil, 1)
				fireIfExists(inst, "MouseButton1Up", 0, 0)
				fireIfExists(inst, "MouseLeave", 0, 0)
			end)
		end
	end
	ltask.wait(0.4)
end
ltask.wait(1.5)

-- 5. Combat and breakthrough effects: synthetic server events fired straight at the client, so the
-- crit, boss-hit, enemy-death and breakthrough paths run whatever the live auto-battle is doing.
phase("combat fx")
local function remoteNamed(name: string): any
	for _, inst in METHODS.GetDescendants(METHODS.GetService(game, "ReplicatedStorage")) do
		if S[inst].name == name and classIsA(S[inst].class, "RemoteEvent") then
			return inst
		end
	end
	return nil
end
local function toClient(remote: any, payload: any)
	signalOf(remote, "OnClientEvent"):fire(copyAcrossBoundary(payload))
end
local function findPath(rootInst: any, path: string): any
	local node = rootInst
	for _, part in string.split(path, "/") do
		node = node and METHODS.FindFirstChild(node, part)
	end
	return node
end

do
	local where = "Hall reveal"
	local resultRemote = remoteNamed("SummoningResult")
	local actionRemote = remoteNamed("SummoningAction")
	local gui = METHODS.FindFirstChild(playerGui, "SummoningHallUI")
	local results: any = nil
	if gui then
		for _, object in METHODS.GetDescendants(gui) do
			if S[object].name == "Results" then
				results = object
				break
			end
		end
	end
	if not (resultRemote and actionRemote and results) then
		fail(where, "Hall reveal or remotes missing")
	else
		local grid = METHODS.FindFirstChild(results, "Grid")
		local seal = METHODS.FindFirstChild(results, "InkSeal")
		local summary = METHODS.FindFirstChild(results, "Summary")
		local control: any = nil
		for _, object in METHODS.GetDescendants(results) do
			if S[object].name == "RevealControl" then
				control = object
				break
			end
		end
		if not (grid and seal and summary and control) then
			fail(where, "reveal anatomy missing")
		else
			local function pull(id: string, rarity: string, new: boolean)
				return {
					heroId = id,
					rarity = rarity,
					isNew = new,
					pity = rarity == "Legendary",
					shardsGained = if new then 0 else 5,
					shardsOwned = if new then 0 else 5,
					stars = 1,
				}
			end
			local solo = { count = 1, pulls = { pull("mei_lan", "Legendary", true) } }
			local multi = {
				count = 10,
				pulls = {
					pull("lin_mei", "Epic", true),
					pull("hua_xian", "Mythic", true),
					pull("lin_mei", "Epic", false),
					pull("mei_lan", "Legendary", true),
					pull("ah_yu", "Epic", true),
					pull("hua_xian", "Mythic", false),
					pull("ah_yu", "Epic", false),
					pull("lin_mei", "Epic", false),
					pull("mei_lan", "Legendary", false),
					pull("lin_mei", "Epic", false),
				},
			}
			local requests = 0
			signalOf(actionRemote, "OnServerEvent"):Connect(function(_, action)
				if action == "Summon" then
					requests += 1
				end
			end)
			local function visibleCards(): string
				local order = {}
				for _, card in METHODS.GetChildren(grid) do
					local face = METHODS.FindFirstChild(card, "PortraitCard")
					if face and face.GroupTransparency == 0 then
						local name = METHODS.FindFirstChild(face, "HeroName", true)
						order[card.LayoutOrder] = name and name.Text or "?"
					end
				end
				return table.concat(order, "|")
			end

			asClient(function()
				METHODS.SetAttribute(player, "ActivePanel", "SummoningHall")
			end)
			ltask.wait(SETTLE)
			toClient(resultRemote, solo)
			if
				not waitUntil(1, function()
					return visibleCards() == "Mei Lan" and not seal.Visible
				end)
				or not results.Visible
				or summary.Text ~= "1 new · 0 duplicates · +0 shards"
			then
				fail(where, "normal solo reveal did not settle")
			end
			checkLayout(where, "SummoningHall", gui)

			local window = METHODS.FindFirstAncestorWhichIsA(results, "ScrollingFrame")
			if PHONE then
				if window then
					window.CanvasPosition = roblox.Vector2.new(0, 200)
				else
					fail(where, "phone reveal has no scroll host")
				end
			end
			toClient(resultRemote, multi)
			local expected = "Lin Mei|Hua Xian|Lin Mei|Mei Lan|Ah Yu|Hua Xian|Ah Yu|Lin Mei|Mei Lan|Lin Mei"
			if
				not waitUntil(1, function()
					return visibleCards() == expected and control.Text == "Replay Reveal"
				end) or summary.Text ~= "4 new · 6 duplicates · +30 shards"
			then
				fail(where, "normal 10x reveal lost pull order or the shard total")
			end
			if PHONE and window and window.CanvasPosition.Y ~= 0 then
				fail(where, "new results kept a phone scroll offset that can hide Skip Reveal")
			end
			if PHONE then
				local duplicate = METHODS.FindFirstChild(grid, "Card3")
				local progress = duplicate and METHODS.FindFirstChild(duplicate, "ShardProgress", true)
				if not progress or progress.AbsoluteSize.Y < renderedText(progress) or renderedText(progress) < 15 then
					fail(where, "duplicate shard progress has no room for a readable line")
				end
			end
			checkLayout(where, "SummoningHall", gui)
			local normal = visibleCards()
			local normalSummary = summary.Text
			asClient(function()
				fireIfExists(control, "Activated", nil, 1)
			end)
			if waitUntil(1, function()
				return control.Text == "Skip Reveal"
			end) then
				asClient(function()
					fireIfExists(control, "Activated", nil, 1)
				end)
			else
				fail(where, "replay did not start playing the reveal")
			end
			ltask.wait(SETTLE)
			if visibleCards() ~= normal or summary.Text ~= normalSummary or seal.Visible then
				fail(where, "skipped replay did not leave the same cards and summary")
			end
			asClient(function()
				METHODS.SetAttribute(player, "ReduceMotion", true)
			end)
			toClient(resultRemote, multi)
			ltask.wait(SETTLE)
			if seal.Visible or control.Interactable ~= false or visibleCards() ~= normal then
				fail(where, "reduced motion did not show a static result in pull order")
			end
			asClient(function()
				METHODS.SetAttribute(player, "ReduceMotion", nil)
				METHODS.SetAttribute(player, "ActivePanel", "Battle")
			end)
			ltask.wait(SETTLE)
			if requests ~= 0 then
				fail(where, "reveal controls issued another summon")
			end
		end
	end
end

-- Recruit webtoon UI (PR 5): earnable Edict timer, first standard 10x guarantee, separate limited
-- pity + expired rotation lock, reveal receipt, and StarterDraft bank/reroll/claim receipt.
do
	local where = "Recruit webtoon UI"
	local hallGui = METHODS.FindFirstChild(playerGui, "SummoningHallUI")
	local draftGui = METHODS.FindFirstChild(playerGui, "StarterDraftUI")
	local hallSync = remoteNamed("SummoningSync")
	local hallResult = remoteNamed("SummoningResult")
	local draftSync = remoteNamed("StarterDraftSync")
	if not hallGui or not draftGui or not hallSync or not hallResult or not draftSync then
		fail(where, "SummoningHallUI / StarterDraftUI or recruit remotes missing")
	else
		local function find(root: any, name: string): any
			return METHODS.FindFirstChild(root, name, true)
		end

		local odds = {
			base = { Rare = 80, Epic = 16, Legendary = 3.5, Mythic = 0.5 },
			multiFloor = { Rare = 80, Epic = 16, Legendary = 3.5, Mythic = 0.5 },
			pity = { Rare = 0, Epic = 0, Legendary = 93, Mythic = 7 },
			featuredShare = 0.5,
		}
		local now = METHODS.GetServerTimeNow()
		local activeSnap = {
			edicts = 12,
			nextEdictIn = 300,
			pity = 4,
			pityThreshold = 50,
			totalPulls = 4,
			featuredHeroId = "lin_mei",
			wishHeroId = nil,
			revision = 1,
			standard = {
				id = nil,
				costPerPull = 1,
				pity = 4,
				pityThreshold = 50,
				pityRarity = "Legendary",
				multiFloorRarity = "Rare",
				firstMultiSpread = true,
				featuredHeroId = "lin_mei",
				odds = odds,
			},
			limited = {
				id = "limited_test",
				costPerPull = 1,
				pity = 17,
				pityThreshold = 50,
				pityRarity = "Legendary",
				multiFloorRarity = "Rare",
				firstMultiSpread = false,
				featuredHeroId = "elder_yun",
				startsAt = now - 3600,
				endsAt = now + 7200,
				odds = odds,
			},
		}

		asClient(function()
			METHODS.SetAttribute(player, "ActivePanel", "SummoningHall")
		end)
		ltask.wait(SETTLE)

		local timerLabel = find(hallGui, "NextEdictTimer")
		local guaranteeText = find(hallGui, "GuaranteeBox")
		local pityCount = find(hallGui, "PityCount")
		local limitedTab = find(hallGui, "LimitedTab")
		local standardTab = find(hallGui, "StandardTab")
		local rotationStatus = find(hallGui, "RotationStatus")
		local singleBtn = find(hallGui, "SingleSummon")
		local multiBtn = find(hallGui, "MultiSummon")
		local receipt = find(hallGui, "Receipt")

		if
			not (
				timerLabel
				and guaranteeText
				and pityCount
				and limitedTab
				and standardTab
				and rotationStatus
				and singleBtn
				and multiBtn
				and receipt
			)
		then
			fail(where, "SummoningHallUI missing expected webtoon widgets")
		else
			toClient(hallSync, activeSnap)
			ltask.wait(SETTLE)
			asClient(function()
				press(standardTab)
			end)
			ltask.wait(SETTLE)

			local gBody = find(guaranteeText, "Body")
			if not string.find(timerLabel.Text, "Next free Edict", 1, true) then
				fail(where, `NextEdictTimer did not surface countdown ({timerLabel.Text})`)
			end
			if not gBody or not string.find(gBody.Text, "First Standard 10", 1, true) then
				fail(
					where,
					`GuaranteeBox did not surface first standard 10-pull guarantee ({if gBody then gBody.Text else "nil"})`
				)
			end
			if not string.find(pityCount.Text, "4 / 50", 1, true) then
				fail(where, `Standard pity mismatch ({pityCount.Text})`)
			end

			asClient(function()
				press(limitedTab)
			end)
			ltask.wait(SETTLE)
			if not string.find(pityCount.Text, "17 / 50", 1, true) then
				fail(where, `Limited pity did not display separately ({pityCount.Text})`)
			end
			if not string.find(rotationStatus.Text, "Ends in", 1, true) then
				fail(where, `Active limited rotation missing expiry countdown ({rotationStatus.Text})`)
			end

			local expiredSnap = table.clone(activeSnap)
			expiredSnap.limited = table.clone(activeSnap.limited)
			expiredSnap.limited.endsAt = now - 60
			toClient(hallSync, expiredSnap)
			if not string.find(rotationStatus.Text, "ROTATION ENDED", 1, true) then
				fail(where, `Expired limited rotation not labelled ({rotationStatus.Text})`)
			end
			if singleBtn.Active or multiBtn.Active then
				fail(where, "Expired limited rotation left summon buttons active")
			end

			toClient(hallSync, activeSnap)
			asClient(function()
				press(standardTab)
				METHODS.SetAttribute(player, "ReduceMotion", true)
			end)
			toClient(hallResult, {
				count = 1,
				pulls = { { heroId = "lin_mei", rarity = "Rare", isNew = true, shardsGained = 0, fromPity = false } },
			})
			ltask.wait(SETTLE)
			if
				not string.find(receipt.Text, "Standard Banner", 1, true)
				or not string.find(receipt.Text, "Pity", 1, true)
			then
				fail(where, `Post-pull receipt missing expected summary ({receipt.Text})`)
			end
			asClient(function()
				METHODS.SetAttribute(player, "ReduceMotion", nil)
			end)
		end

		asClient(function()
			METHODS.SetAttribute(player, "ActivePanel", "StarterDraft")
		end)
		ltask.wait(SETTLE)
		toClient(draftSync, {
			status = "pending",
			current = "lin_mei",
			banked = "elder_yun",
			rerollsUsed = 1,
			rerollsLeft = 4,
			maxRerolls = 5,
			claimedHeroId = "",
			autoOpen = false,
		})
		ltask.wait(SETTLE)

		local rerollsLeft = find(draftGui, "RerollsLeft")
		local claimCurrent = find(draftGui, "ClaimCurrent")
		local claimBanked = find(draftGui, "ClaimBanked")
		local bankBtn = find(draftGui, "BankButton")
		local skipDraft = find(draftGui, "SkipDraft")
		local draftRules = find(draftGui, "DraftRules")
		if not (rerollsLeft and claimCurrent and claimBanked and bankBtn and skipDraft and draftRules) then
			fail(where, "StarterDraftUI missing expected webtoon widgets")
		else
			if not string.find(rerollsLeft.Text, "4 / 5", 1, true) then
				fail(where, `StarterDraft rerolls counter mismatch ({rerollsLeft.Text})`)
			end
			if not claimCurrent.Active or not claimBanked.Active or not bankBtn.Active then
				fail(where, "StarterDraft bank/claim buttons should be active with distinct current & banked heroes")
			end

			toClient(draftSync, {
				status = "claimed",
				current = "",
				banked = "",
				rerollsUsed = 1,
				rerollsLeft = 4,
				maxRerolls = 5,
				claimedHeroId = "elder_yun",
				claimed = { heroId = "elder_yun", isNew = true, shardsGained = 0 },
				autoOpen = false,
			})
			ltask.wait(SETTLE)
			local rulesBody = find(draftRules, "Body")
			if not rulesBody or not string.find(rulesBody.Text, "Claimed", 1, true) or skipDraft.Text ~= "Done" then
				fail(where, "StarterDraft did not retain post-claim receipt state")
			end
		end

		asClient(function()
			METHODS.SetAttribute(player, "ActivePanel", "Battle")
		end)
		ltask.wait(SETTLE)
	end
end

local battleStart, battleAction = remoteNamed("BattleStart"), remoteNamed("BattleAction")
if not battleStart or not battleAction then
	fail("combat fx", "BattleStart / BattleAction remotes not found")
else
	local function unit(uid: string, side: string, slot: number, hp: number, isBoss: boolean)
		return {
			uid = uid,
			name = if side == "ally" then "Lin Mei" else if isBoss then "Smoke Boss" else "Smoke Bandit",
			faction = if side == "ally" then "MountHua" else "Bandit",
			weapon = "sword",
			side = side,
			slot = slot,
			hp = hp,
			maxHp = hp,
			isBoss = isBoss,
			energy = if side == "ally" then 0.5 else if isBoss then 0.2 else nil,
			techniqueId = if isBoss then "iron_fang_gou" else nil,
		}
	end
	local heroFx = { faction = "MountHua", heroId = "lin_mei", weapon = "sword", crit = true, ultimate = false }
	-- The live auto-battle uses the same unit ids (a1, e1, e2). A live BattleStart landing mid-scenario
	-- swaps the field for its own units, which made "e1 is still on the field" fail at random. So the
	-- battle remotes are muted server -> client for the scenario: only the synthetic events below reach
	-- the client, and every step polls for its outcome instead of sleeping a fixed slice of wall time.
	for _, remote in S[S[battleStart].parent].children do
		mutedRemotes[remote] = true
	end
	local function settled(condition: () -> any): boolean
		return waitUntil(2, condition) and true or false
	end
	-- Let any technique banner the live battle raised just before the mute fade out, so the checks below
	-- only see banners raised by the synthetic events.
	ltask.wait(3 / TIME_SCALE)
	-- Combat feel stays dark until the intro gate opens, so the scenario runs with the gate open and
	-- hands it back as it found it.
	local gateBefore = S[player].attrs[INTRO_FINISHED]
	METHODS.SetAttribute(player, INTRO_FINISHED, true)
	local problem: string? = nil
	for attempt = 1, 2 do
		local id = 900000 + attempt
		problem = nil
		toClient(battleStart, {
			id = id,
			mode = "idle",
			stage = 1,
			stageName = "Smoke",
			wave = 1,
			wavesPerStage = 3,
			roundCap = 20,
			allies = { unit("a1", "ally", 1, 500, false) },
			enemies = { unit("e1", "enemy", 1, 40, false), unit("e2", "enemy", 2, 900, true) },
			reward = { gold = 1, xp = 1 },
		})
		local field = findPath(playerGui, "MurimArena/Root/Field")
			or METHODS.FindFirstChild(METHODS.FindFirstChild(playerGui, "MurimArena"), "Field", true)
		if
			not field
			or not settled(function()
				return METHODS.FindFirstChild(field, "e1") and METHODS.FindFirstChild(field, "e2")
			end)
		then
			problem = "synthetic battle did not spawn enemy e1"
			continue
		end
		-- Crit that fells e1 (enemy death; the boss still stands, so not the killing blow).
		toClient(battleAction, {
			id = id,
			round = 1,
			action = { actor = "a1", kind = "hit", hits = { { target = "e1", amount = 40, crit = true, hp = 0 } } },
			fx = heroFx,
		})
		local e1Gone = settled(function()
			return METHODS.FindFirstChild(field, "e1") == nil
		end)
		if not METHODS.FindFirstChild(field, "e2") then
			problem = "field was cleared mid-scenario"
			continue
		end
		if not e1Gone then
			problem = "dead enemy e1 is still on the field after its dissolve"
			continue
		end
		-- A crit is not a technique: it raises no banner.
		local plate = findPath(field, "CombatFeel/SkillBanner")
		if not plate or plate.Visible then
			problem = "a hero crit raised the skill banner without a technique cast"
			continue
		end
		local meter = findPath(field, "a1/InnerEnergy/Fill")
		if not meter or meter.Size.X.Scale ~= 0.5 then
			problem = `Inner Energy meter wrong at spawn: {meter and meter.Size.X.Scale}`
			continue
		end
		-- The crit's damage number: a pooled gold numeral, never under 15px.
		local feelLayer = findPath(field, "CombatFeel")
		local function pooled(name: string): number
			local count = 0
			for _, child in METHODS.GetChildren(feelLayer) do
				count += if child.Name == name then 1 else 0
			end
			return count
		end
		local numberCount = pooled("DamageNumber")
		local critNumber = nil
		for _, child in METHODS.GetChildren(feelLayer) do
			local value = child.Name == "DamageNumber" and METHODS.FindFirstChild(child, "Value")
			if value and value.Text == "40" then
				critNumber = value
			end
		end
		if not critNumber or critNumber.TextSize < 15 then
			problem = `crit damage number wrong: {critNumber and critNumber.TextSize}px`
			continue
		end
		-- Boss hit on the hero (100ms hit-stop + shake).
		toClient(battleAction, {
			id = id,
			round = 1,
			action = { actor = "e2", kind = "hit", hits = { { target = "a1", amount = 30, crit = false, hp = 470 } } },
			fx = { faction = "Bandit", heroId = "", weapon = "sword", crit = false, ultimate = false },
			-- Out of range on purpose: the client clamps the meter to full.
			energy = { a1 = 7, nobody = 1 },
		})
		if not settled(function()
			return meter.Size.X.Scale == 1
		end) then
			problem = `Inner Energy meter not clamped to full: {meter.Size.X.Scale}`
			continue
		end
		-- The boss drops into its second form and gathers force: the one-time banner, the warning plaque
		-- naming its technique, and the vignette along the screen edges.
		toClient(battleAction, {
			id = id,
			round = 2,
			action = {
				actor = "e2",
				kind = "charge",
				hits = {},
				techniqueId = "iron_fang_gou",
				charging = 1,
				phase = 2,
			},
			fx = { faction = "Bandit", heroId = "", weapon = "sword", crit = false, ultimate = false },
			energy = { a1 = 1, e2 = 1 },
			charging = { e2 = 1 },
		})
		local plaque = findPath(field, "CombatFeel/ChargePlaque")
		local vignette = findPath(playerGui, "MurimArena/Root/ChargeVignette")
		local plaqueTitle = plaque and findPath(plaque, "Title")
		local incoming = plaque and findPath(plaque, "English")
		local english = findPath(plate, "English")
		local caption = findPath(plate, "Caption")
		if
			not (plaque and vignette and plaqueTitle and incoming)
			or not settled(function()
				return plaque.Visible and vignette.Visible and incoming.Text == "Fang Rush"
			end)
			or plaqueTitle.Text ~= "Gathering Force"
			or findPath(plaque, "Hanzi")
		then
			problem = `boss warning wrong: {plaqueTitle and plaqueTitle.Text} / {incoming and incoming.Text}`
			continue
		end
		if not (english and caption) or english.Text ~= "Second Form" or caption.Text ~= "BOSS" or findPath(plate, "Hanzi") then
			problem = `second-form banner wrong: {english and english.Text} / {caption and caption.Text}`
			continue
		end
		local warning = findPath(plaque, "Accent")
		local bossAccent = findPath(plate, "Accent")
		if not warning or not bossAccent or warning.BackgroundColor3.R <= warning.BackgroundColor3.B then
			problem = "incoming cast lost its warm warning accent"
			continue
		end
		if LAYOUT and layoutOf(plaque).y < layoutOf(plate).y + layoutOf(plate).h then
			problem = "second form banner overlaps the incoming cast"
			continue
		end
		-- A hero's stun staggers the boss: the plaque and vignette go, the "Staggered!" stamp lands.
		toClient(battleAction, {
			id = id,
			round = 2,
			action = {
				actor = "a1",
				kind = "interrupt",
				casterId = "a1",
				techniqueId = "song_yuan",
				results = { { targetId = "e2", damage = 10, hp = 890, interrupt = true } },
				hits = { { target = "e2", amount = 10, crit = false, hp = 890 } },
			},
			fx = { faction = "MountHua", heroId = "lin_mei", weapon = "sword", crit = false, ultimate = true },
			energy = { a1 = 0, e2 = 0 },
			charging = {},
		})
		local brokenText = findPath(field, "CombatFeel/ClearStamp/Text")
		if
			not brokenText
			or not settled(function()
				return not plaque.Visible and not vignette.Visible and brokenText.Text == "Staggered!"
			end)
			or findPath(field, "CombatFeel/ClearStamp/Hanzi")
			or english.Text ~= "Big Dipper Array"
			or bossAccent.BackgroundColor3.B <= bossAccent.BackgroundColor3.R
		then
			problem =
				`interrupt wrong: plaque {plaque.Visible}, stamp {brokenText and brokenText.Text}, banner {english.Text}`
			continue
		end
		-- A stun on a steadfast unit is resisted. The readable result identifies the outcome.
		toClient(battleAction, {
			id = id,
			round = 2,
			action = {
				actor = "a1",
				kind = "technique",
				casterId = "a1",
				techniqueId = "song_yuan",
				results = { { targetId = "e2", damage = 10, hp = 880, resisted = true } },
				hits = { { target = "e2", amount = 10, crit = false, hp = 880 } },
			},
			fx = { faction = "MountHua", heroId = "lin_mei", weapon = "sword", crit = false, ultimate = true },
			energy = { a1 = 0, e2 = 0 },
			charging = {},
		})
		if
			not settled(function()
				return brokenText.Text == "Resisted"
			end)
			or (LAYOUT and renderedText(brokenText) < 15)
			or brokenText.TextColor3.R < 0.85
		then
			problem = `resist cue wrong: "{brokenText.Text}" at {brokenText.TextSize}px`
			continue
		end
		-- Hero signature technique that fells the boss (named banner and killing blow). The
		-- results carry junk on purpose: the client must clamp and drop it, not crash.
		toClient(battleAction, {
			id = id,
			round = 2,
			action = {
				actor = "a1",
				kind = "technique",
				casterId = "a1",
				techniqueId = "lin_mei",
				results = {
					{ targetId = "e2", damage = 900, hp = 0, stunTurns = 99 },
					{ targetId = "ghost", heal = -5, shield = "x" },
				},
				hits = { { target = "e2", amount = 900, crit = true, hp = 0 } },
			},
			fx = { faction = "MountHua", heroId = "lin_mei", weapon = "sword", crit = true, ultimate = true },
			energy = { a1 = 0 },
		})
		if
			not settled(function()
				return english.Text == "Twenty-Four Plum Blossoms" and caption.Text == "SKILL"
			end)
			or (LAYOUT and renderedText(english) < 17)
		then
			problem = `technique banner wrong: {english.Text} at {english.TextSize}px`
			continue
		end
		if not settled(function()
			return meter.Size.X.Scale == 0
		end) then
			problem = `Inner Energy meter not emptied by the cast: {meter.Size.X.Scale}`
			continue
		end
		local e2Gone = settled(function()
			return METHODS.FindFirstChild(field, "e2") == nil
		end)
		if not METHODS.FindFirstChild(field, "a1") then
			problem = "field was cleared mid-scenario"
			continue
		end
		if not e2Gone then
			problem = "dead boss e2 is still on the field after its dissolve"
			continue
		end
		if pooled("DamageNumber") ~= numberCount then
			problem = `damage numbers are not pooled: {numberCount} labels became {pooled("DamageNumber")}`
			continue
		end
		-- Idle victory: the wave-clear callout.
		toClient(remoteNamed("BattleEnd"), {
			id = id,
			mode = "idle",
			result = "victory",
			rewards = { gold = 1, gems = 0, scrolls = 0, xp = 1 },
			firstClear = false,
		})
		local stampText = findPath(feelLayer, "ClearStamp/Text")
		if
			not stampText
			or not settled(function()
				return stampText.Text == "Wave Cleared"
			end)
			or (LAYOUT and renderedText(stampText) < 18)
		then
			problem = `wave-clear callout wrong: {stampText and stampText.Text}`
			continue
		end
		local arenaRoot = METHODS.FindFirstAncestor(field, "Root")
		local function atRest(): boolean
			local rest = arenaRoot and arenaRoot.Position
			return not rest or (rest.X.Offset == 0 and rest.Y.Offset == 0)
		end
		local rest = arenaRoot and arenaRoot.Position
		if not settled(atRest) then
			problem = `arena root did not return to rest after the shake ({rest})`
			continue
		end
		break
	end
	-- Charge plaque: every story boss's technique reads in full. Each boss spawns already gathering force;
	-- its plaque must show the attack and warning untruncated, at readable sizes and above navigation.
	if not problem then
		local source = fs.readFile("src/ReplicatedStorage/Shared/Techniques.luau")
		local byBoss = luau.load(source, { debugName = "Techniques" })().ByBoss
		local field = findPath(playerGui, "MurimArena/Root/Field")
		local plaque = field and findPath(field, "CombatFeel/ChargePlaque")
		local english = plaque and findPath(plaque, "English")
		local title = plaque and findPath(plaque, "Title")
		local bottomNav = findPath(playerGui, "MurimArena/Root/BottomNav")
		if LAYOUT and not bottomNav then
			fail("combat fx", "BottomNav not found for the charge plaque check")
		end
		local ids = {}
		for id in byBoss do
			table.insert(ids, id)
		end
		table.sort(ids)
		local function fits(label: any): boolean
			local width = plaque.Size.X.Offset * label.Size.X.Scale + label.Size.X.Offset
			-- Upper-bound the width of this condensed English font and count wrapped rows.
			local line, lines = 0, 1
			for word in string.gmatch(label.Text, "%S+") do
				local wordWidth = #word * label.TextSize * 0.7
				if wordWidth > width then
					return false
				end
				if line > 0 then
					line += label.TextSize * 0.35
				end
				if line + wordWidth > width then
					lines += 1
					line = 0
				end
				line += wordWidth
			end
			return (lines == 1 or label.TextWrapped) and label.Size.Y.Offset >= lines * label.TextSize
		end
		local shown = 0
		for index, id in ids do
			if not (plaque and english and title) then
				break
			end
			local technique = byBoss[id]
			local boss = unit("e1", "enemy", 1, 900, true)
			boss.techniqueId = id
			boss.charging = technique.chargeTurns
			toClient(battleStart, {
				id = 910000 + index,
				mode = "story",
				stage = 1,
				stageName = "Smoke",
				wave = 1,
				wavesPerStage = 3,
				roundCap = 15,
				allies = { unit("a1", "ally", 1, 500, false) },
				enemies = { boss },
				reward = { gold = 1, gems = 0, scrolls = 0, xp = 1 },
			})
			if
				not settled(function()
					return plaque.Visible and english.Text == technique.english and title.Text == "Gathering Force"
				end)
			then
				fail("combat fx", `charge plaque for {id} shows "{english.Text}" / {title.Text}`)
				continue
			end
			shown += 1
			local truncate = english.TextTruncate
			local cut = truncate ~= nil and not string.find(tostring(truncate), "None", 1, true)
			if cut or english.TextScaled or not fits(english) or not fits(title) then
				fail("combat fx", `charge plaque copy may be clipped for {id}: "{english.Text}"`)
			elseif english.Position.Y.Offset + english.Size.Y.Offset > plaque.Size.Y.Offset then
				fail("combat fx", "charge plaque name hangs below the plate")
			elseif LAYOUT then
				local box = layoutOf(plaque)
				if renderedText(english) < 16.95 or renderedText(title) < 14.95 then
					fail("combat fx", `charge plaque for {id} renders at {renderedText(english)}px / {renderedText(title)}px`)
				elseif box.x < SAFE_SIDE or box.y < 0 or box.x + box.w > VIEW_W - SAFE_SIDE or box.y + box.h > VIEW_H then
					fail("combat fx", `charge plaque is outside the safe area: {box.w}x{box.h} at ({box.x},{box.y})`)
				elseif bottomNav and box.y + box.h > layoutOf(bottomNav).y then
					fail(
						"combat fx",
						`charge plaque ends at y={box.y + box.h}, under the bottom nav at y={layoutOf(bottomNav).y}`
					)
				elseif index == 1 then
					measureText("charge plaque", "warning", title, 15)
					measureText("charge plaque", "technique", english, 17)
					table.insert(
						measurements,
						string.format(
							"%-34s %.0fx%.0f at (%.0f,%.0f)",
							"charge plaque: plate",
							box.w,
							box.h,
							box.x,
							box.y
						)
					)
				end
			end
		end
		if shown < 35 then
			fail("combat fx", `the charge plaque showed for {shown} of {#ids} story bosses`)
		end
		-- The fight ends with the boss still gathering force: the plaque goes with it.
		toClient(remoteNamed("BattleEnd"), {
			id = 910000 + #ids,
			mode = "story",
			result = "defeat",
			firstClear = false,
		})
		if plaque and not settled(function()
			return not plaque.Visible
		end) then
			fail("combat fx", "the charge plaque outlasted the battle")
		end

		local motionBefore = S[player].attrs.ReduceMotion
		METHODS.SetAttribute(player, "ReduceMotion", true)
		local stageId = 920000
		toClient(battleStart, {
			id = stageId,
			mode = "story",
			stage = 1,
			stageName = "Smoke",
			wave = 1,
			wavesPerStage = 3,
			roundCap = 15,
			allies = { unit("a1", "ally", 1, 500, false) },
			enemies = { unit("e1", "enemy", 1, 900, true) },
			reward = { gold = 1, xp = 1 },
		})
		toClient(remoteNamed("BattleEnd"), {
			id = stageId,
			mode = "story",
			result = "victory",
			rewards = { gold = 1, gems = 0, scrolls = 0, xp = 1 },
			firstClear = false,
		})
		local result = field and findPath(field, "CombatFeel/ClearStamp")
		local text = result and findPath(result, "Text")
		if not text or not settled(function()
			return result.Visible and text.Text == "Victory"
		end) then
			fail("combat fx", "stage victory did not use the English result callout")
		elseif LAYOUT then
			local scale = layoutOf(field).scale
			local readingWidth = result.Size.X.Offset * math.max(1, scale)
			if math.abs(layoutOf(result).w - readingWidth) > 1 or renderedText(text) < 18 then
				fail("combat fx", "reduced motion result is not at its reading size")
			end
		end
		METHODS.SetAttribute(player, "ReduceMotion", motionBefore)
	end
	METHODS.SetAttribute(player, INTRO_FINISHED, gateBefore)
	for remote in mutedRemotes do
		mutedRemotes[remote] = nil
	end
	if problem then
		fail("combat fx", problem)
	end
	-- The real server sim: a live battle casts at least one signature technique from the table.
	if not waitUntil(20, function()
		return liveTechniqueId ~= nil
	end) then
		fail("combat fx", "the server battle sim cast no signature technique")
	end
end

phase("breakthrough fx")
local stateSync = remoteNamed("StateSync")
if not stateSync then
	fail("breakthrough fx", "StateSync remote not found")
else
	local lastState: any = nil
	asClient(function()
		signalOf(stateSync, "OnClientEvent"):Connect(function(payload)
			lastState = payload
		end)
	end)
	local waited = os.clock()
	while not lastState and os.clock() - waited < 6 do
		ltask.wait(0.02)
	end
	if not lastState then
		fail("breakthrough fx", "no StateSync arrived to base a breakthrough on")
	else
		-- BreakthroughCinematic: the Heavenly Tribulation cinematic (BreakthroughCinematicFX) plays on a realm
		-- increase; BreakthroughFX's older ink moment must stay out of its way.
		local where = "breakthrough fx"
		local gateBefore = S[player].attrs[INTRO_FINISHED]
		local function cinematic(): any
			return findPath(playerGui, "BreakthroughCinematic")
		end
		local function playing(): boolean
			local gui = cinematic()
			return gui ~= nil and gui.Enabled == true
		end
		local function breakthrough(toIndex: number)
			local low, high = copyAcrossBoundary(lastState), copyAcrossBoundary(lastState)
			low.realmIndex, low.realmName = toIndex - 1, "Before"
			high.realmIndex, high.realmName = toIndex, "After"
			toClient(stateSync, low)
			ltask.wait(0.01)
			toClient(stateSync, high)
			waitUntil(1, playing)
		end
		local function tap()
			local catcher = findPath(playerGui, "BreakthroughCinematic/Skip")
			if catcher then
				asClient(function()
					fireIfExists(catcher, "Activated", nil, 1)
				end)
			end
		end
		local function visibleSegments(): number
			local total = 0
			local bolt = findPath(playerGui, "BreakthroughCinematic/Content/Stage/Bolt")
			for _, segment in if bolt then METHODS.GetChildren(bolt) else {} do
				if segment.Visible then
					total += 1
				end
			end
			return total
		end
		local realmsModule = findPath(METHODS.GetService(game, "ReplicatedStorage"), "Shared/Realms")
		local realms: any = nil
		asClient(function()
			realms = realmsModule and requireModule(realmsModule)
		end)
		mutedRemotes[stateSync] = true
		METHODS.SetAttribute(player, "ReduceMotion", nil)

		-- Before the intro gate opens nothing plays at all.
		METHODS.SetAttribute(player, INTRO_FINISHED, nil)
		breakthrough(2)
		if playing() or findPath(playerGui, "BreakthroughFX/Moment") then
			fail(where, "a breakthrough cinematic played before the intro gate opened")
		end
		METHODS.SetAttribute(player, INTRO_FINISHED, true)

		if not realms then
			fail(where, "Shared.Realms is missing")
		else
			local top = #realms
			breakthrough(top)
			-- A tap in the first 1.5s is ignored.
			tap()
			local gui = cinematic()
			local seal = gui and findPath(gui, "Content/Stage/Safe/SealHanzi")
			local english = gui and findPath(gui, "Content/Stage/Safe/Plaque/Face/RealmName")
			local gain = gui and findPath(gui, "Content/Stage/Safe/Plaque/Face/Gain/Value")
			local wantGain = `{realms[top - 1].passiveQiPerSec} → {realms[top].passiveQiPerSec}`
			local instances = gui and #METHODS.GetDescendants(gui)
			if not playing() then
				fail(where, "no cinematic appeared for a realm increase (or an early tap skipped it)")
			elseif findPath(playerGui, "BreakthroughFX/Moment") then
				fail(where, "the old ink moment played together with the cinematic")
			elseif not seal or seal.Text ~= realms[top].hanzi or seal.TextSize < 60 then
				fail(where, `seal hanzi wrong: {seal and seal.Text} at {seal and seal.TextSize}px`)
			elseif not english or english.Text ~= realms[top].name or english.TextSize < 15 then
				fail(where, `realm name wrong: {english and english.Text} at {english and english.TextSize}px`)
			elseif not gain or gain.Text ~= wantGain or gain.TextSize < 15 then
				fail(where, `stat gain wrong: "{gain and gain.Text}" (want "{wantGain}") at {gain and gain.TextSize}px`)
			else
				local struck = waitUntil(3, function()
					return visibleSegments() > 0
				end)
				if not struck then
					fail(where, "no lightning bolt was drawn")
				end
				-- After 1.5s a tap anywhere skips, and the layer stops taking input.
				ltask.wait(1 / TIME_SCALE)
				tap()
				if not waitUntil(1, function()
					return not playing()
				end) then
					fail(where, "cinematic still on screen after a tap to skip")
				end
				-- Left alone it ends by itself within its six seconds, and a replay builds nothing new.
				breakthrough(top)
				if not waitUntil(7, function()
					return not playing()
				end) then
					fail(where, "cinematic still blocking input 7s after it began")
				elseif #METHODS.GetDescendants(gui) ~= instances then
					fail(where, `a replay changed the Instance count ({instances} -> {#METHODS.GetDescendants(gui)})`)
				end

				-- ReduceMotion: seal and plaque only. No bolt, no flash, no shake.
				METHODS.SetAttribute(player, "ReduceMotion", true)
				breakthrough(top)
				local flash = findPath(gui, "Content/Flash")
				local stage = findPath(gui, "Content/Stage")
				local calm = true
				local shown = waitUntil(3, function()
					if visibleSegments() > 0 or flash.BackgroundTransparency < 1 or stage.Position.X.Offset ~= 0 then
						calm = false
					end
					return seal.TextTransparency == 0
				end)
				if not playing() or not shown then
					fail(where, "ReduceMotion: the seal never appeared")
				elseif not calm then
					fail(where, "ReduceMotion: lightning, a flash or a shake played")
				end
				waitUntil(7, function()
					return not playing()
				end)
				METHODS.SetAttribute(player, "ReduceMotion", nil)
			end
		end
		METHODS.SetAttribute(player, INTRO_FINISHED, gateBefore)
		mutedRemotes[stateSync] = nil
	end
end

-- 4z. Sect Rebirth: the `rebirth` profile key through the real ProfileSchema.migrate (legacy saves keep
-- their Dao Seals and gain a 破境 record, hostile values are clamped), the real server answering Sync with
-- the new fields and refusing a rebirth on a new save, and the panel showing the record share of a rebirth.
phase("sect rebirth")
do
	local where = "sect rebirth"
	local sync, action = remoteNamed("RebirthSync"), remoteNamed("RebirthAction")
	local schemaModule = findPath(game, "ServerScriptService/Persistence/ProfileSchema")
	local configModule = findPath(game, "ReplicatedStorage/RebirthConfig")
	local gui = findGui("RebirthUI")
	if not (sync and action and schemaModule and configModule and gui) then
		fail(where, "RebirthUI, the Rebirth remotes, RebirthConfig or ProfileSchema are missing")
	else
		local schema, config: any, any
		spawnIn(fallbackCtx, function()
			schema, config = requireModule(schemaModule), requireModule(configModule)
		end)
		waitUntil(4, function()
			return schema and config
		end)
		local function migrated(rebirth: any): any
			local profile = schema.createDefault()
			profile.rebirth = rebirth
			return schema.migrate(profile).rebirth
		end
		local function expect(what: string, got: any, count: number, seals: number, best: number)
			if
				got.count ~= count
				or got.daoSeals ~= seals
				or got.bestStage ~= best
				or got.curve ~= config.CURVE_VERSION
			then
				fail(
					where,
					`{what}: migrated to count {got.count}, daoSeals {got.daoSeals}, bestStage {got.bestStage}, curve {tostring(
						got.curve
					)}; expected {count}, {seals}, {best}, {config.CURVE_VERSION}`
				)
			end
		end
		if not (schema and config) then
			fail(where, "ProfileSchema / RebirthConfig could not be required")
		else
			local curve = config.CURVE_VERSION
			expect("missing key", migrated(nil), 0, 0, 0)
			-- Legacy saves (no `curve`): seals converted to the same power, once.
			expect("legacy save, no seals", migrated({ count = 0, daoSeals = 0 }), 0, 0, 0)
			expect("legacy save, 1 seal", migrated({ count = 1, daoSeals = 1 }), 1, 1, 10)
			expect("legacy save, 20 seals", migrated({ count = 4, daoSeals = 20 }), 4, 15, 30)
			expect("legacy save at the old cap", migrated({ count = 10, daoSeals = 200 }), 10, 50, 105)
			local once = migrated({ count = 10, daoSeals = 200 })
			expect("second load of a converted save", migrated(once), 10, 50, 105)
			expect("third load of a converted save", migrated(migrated(once)), 10, 50, 105)
			if config.getMultiplier(50) < 1 + 200 * 0.05 or config.getMultiplier(49) >= 1 + 200 * 0.05 then
				fail(where, "200 legacy seals do not convert to the fewest seals that keep x11")
			end
			expect("current save", migrated({ count = 3, daoSeals = 90, bestStage = 61, curve = curve }), 3, 90, 61)
			expect(
				"record without a rebirth",
				migrated({ count = 0, daoSeals = 0, bestStage = 80, curve = curve }),
				0,
				0,
				0
			)
			expect(
				"hostile values",
				migrated({ count = -5, daoSeals = math.huge, bestStage = "90", curve = "2" }),
				0,
				0,
				0
			)
			expect(
				"oversized values",
				migrated({ count = 2, daoSeals = 1e12, bestStage = 1e12, curve = curve }),
				2,
				config.MAX_DAO_SEALS,
				config.MAX_STAGE
			)
			expect(
				"fractional values",
				migrated({ count = 2.9, daoSeals = 7.9, bestStage = 33.9, curve = curve }),
				2,
				7,
				33
			)
		end

		-- The real server: a new save gets a snapshot with the record fields, and may not rebirth.
		local replies: { { any } } = {}
		local connection = signalOf(sync, "OnClientEvent"):Connect(function(snapshot, notice, summary)
			table.insert(replies, { snapshot, notice, summary })
		end)
		asClient(function()
			action:FireServer("Sync")
		end)
		waitUntil(4, function()
			return #replies >= 1
		end)
		local first = replies[1] and replies[1][1]
		if type(first) ~= "table" then
			fail(where, "the server did not answer RebirthAction Sync")
		else
			for _, key in { "count", "daoSeals", "bestStage", "sealsOnRebirth", "recordSeals", "multiplier" } do
				if type(first[key]) ~= "number" then
					fail(where, `Sync snapshot has no numeric {key}`)
				end
			end
			if first.highestCleared < first.requiredStage then
				local before = #replies
				ltask.wait(2 / TIME_SCALE) -- RebirthService drops actions sent within 0.5s of the last one
				asClient(function()
					action:FireServer("Rebirth")
					action:FireServer("Rebirth", { bestStage = 0, daoSeals = 999 })
					action:FireServer({ "Rebirth" })
				end)
				waitUntil(4, function()
					return #replies > before
				end)
				ltask.wait(0.2)
				for index = before + 1, #replies do
					local snapshot, notice, summary = replies[index][1], replies[index][2], replies[index][3]
					if summary ~= nil or (notice and notice.ok) then
						fail(where, "the server granted a rebirth below the required stage")
					end
					if notice and notice.text ~= `Clear Stage {first.requiredStage} to unlock Prestige.` then
						fail(where, `the unlock notice reads "{notice.text}"`)
					end
					if snapshot.count ~= first.count or snapshot.daoSeals ~= first.daoSeals then
						fail(where, "a refused rebirth changed count / daoSeals")
					end
					if snapshot.bestStage ~= first.bestStage then
						fail(where, "a refused rebirth changed bestStage")
					end
				end
				if #replies == before then
					fail(where, "the server did not answer a refused Rebirth")
				end
			end
		end
		connection:Disconnect()

		-- The panel: a rebirth past the record names its 破境 share and the compounded bonus.
		if schema and config and type(first) == "table" then
			mutedRemotes[sync] = true
			local prestigeButton: any = nil
			local prestigePaper: any = nil
			for _, inst in METHODS.GetDescendants(gui) do
				if S[inst].name == "RebirthConfirm" then
					prestigeButton = inst
				elseif S[inst].name == "PrestigeBody" then
					prestigePaper = inst
				end
			end
			if not prestigePaper or S[prestigePaper].attrs.WebtoonPanel ~= true then
				fail(where, "Prestige does not use WebtoonPanel chrome")
			end
			if not prestigeButton or prestigeButton.Size.Y.Offset < 44 then
				fail(where, "Prestige button is missing or shorter than 44px")
			end
			local snapshot = copyAcrossBoundary(first)
			snapshot.count, snapshot.daoSeals, snapshot.bestStage = 2, 30, 40
			snapshot.highestCleared = 60
			local yield = config.sealsForRebirth(60, 40)
			snapshot.sealsOnRebirth, snapshot.recordSeals = yield.total, yield.record
			snapshot.multiplier = config.getMultiplier(30)
			-- The panel previews from the live stage attribute, which the server keeps current.
			local stageBefore = S[player].attrs.BattleHighestStage
			METHODS.SetAttribute(player, "BattleHighestStage", 60)
			local grant, bonus = false, false
			local function read()
				for _, inst in METHODS.GetDescendants(gui) do
					if classIsA(S[inst].class, "TextLabel") then
						local text = inst.Text
						if
							string.find(text, `+{yield.total} Prestige Seals`, 1, true)
							and S[inst].name == "Value_now"
						then
							grant = true
						end
						if S[inst].name == "Value_record" and text ~= `+{yield.record} (new best: Stage 60)` then
							fail(where, `the preview's record row reads "{text}"`)
						end
						if S[inst].name == "Cue" and not string.find(text, "A good time to Prestige", 1, true) then
							fail(where, `the preview's cue reads "{text}" for a rebirth that triples the bonus`)
						end
						if string.find(text, config.formatBonus(30) .. " Team Power", 1, true) then
							bonus = true
						end
					end
				end
			end
			-- The live auto-battle rewrites the attribute after every fight, so read right after each write.
			for _ = 1, 20 do
				METHODS.SetAttribute(player, "BattleHighestStage", 60)
				toClient(sync, snapshot)
				read()
				if grant and bonus then
					break
				end
				ltask.wait(0.02)
			end
			if yield.record ~= 20 or yield.total ~= yield.stage + yield.record then
				fail(where, `record seals for stage 60 over a record of 40: {yield.record} of {yield.total}`)
			end
			if not grant then
				local shown = "nothing"
				for _, inst in METHODS.GetDescendants(gui) do
					if S[inst].name == "Value_now" then
						shown = inst.Text
					end
				end
				fail(
					where,
					`the panel does not show the rebirth yield with its 破境 record share (it shows "{shown}")`
				)
			end
			if not bonus then
				fail(where, `the panel does not show the compounded bonus {config.formatBonus(30)}`)
			end
			if prestigeButton then
				METHODS.SetAttribute(player, "BattleHighestStage", 60)
				toClient(sync, snapshot)
				asClient(function()
					fireIfExists(prestigeButton, "Activated", nil, 1)
				end)
				if prestigeButton.Text ~= "Confirm Prestige" then
					fail(where, `the Prestige action did not ask for a second press (shows "{prestigeButton.Text}")`)
				end
			end
			METHODS.SetAttribute(player, "BattleHighestStage", stageBefore)
			toClient(sync, first)
			ltask.wait(0.05)
			mutedRemotes[sync] = nil
		end
	end
end

-- 4y. 悟道 Dao Tree: the saved keys `rebirth.dao` / `rebirth.runStart` through the real ProfileSchema.migrate,
-- the real server refusing purchases and a respec it has no seals for (and ignoring junk arguments), and the
-- tree: one readable card per upgrade, a link per dependency, the selected node's
-- next rank and cost, and a Comprehend press that sends only the node id.
phase("dao tree")
do
	local where = "dao tree"
	local sync, action = remoteNamed("RebirthSync"), remoteNamed("RebirthAction")
	local schemaModule = findPath(game, "ServerScriptService/Persistence/ProfileSchema")
	local treeModule = findPath(game, "ReplicatedStorage/DaoTreeConfig")
	local gui = findGui("DaoTreeUI")
	local treeFrame = gui and METHODS.FindFirstChild(gui, "Tree", true)
	if not (sync and action and schemaModule and treeModule and gui and treeFrame) then
		fail(where, "DaoTreeUI, its Tree, the Rebirth remotes, DaoTreeConfig or ProfileSchema are missing")
	else
		local schema, tree: any, any
		spawnIn(fallbackCtx, function()
			schema, tree = requireModule(schemaModule), requireModule(treeModule)
		end)
		waitUntil(4, function()
			return schema and tree
		end)
		local function migrated(rebirth: any): any
			local profile = schema.createDefault()
			profile.rebirth = rebirth
			return schema.migrate(profile).rebirth
		end
		local function rankCount(ranks: any): number
			local total = 0
			for _ in ranks do
				total += 1
			end
			return total
		end
		if not (schema and tree) then
			fail(where, "ProfileSchema / DaoTreeConfig could not be required")
		else
			local fresh = migrated(nil)
			if rankCount(fresh.dao.ranks) ~= 0 or fresh.dao.respecAt ~= -1 or fresh.runStart ~= 0 then
				fail(where, "a save without the keys does not get an empty tree and no head start")
			end
			local kept = migrated({
				count = 3,
				daoSeals = 60,
				bestStage = 80,
				curve = 2,
				dao = { ranks = { dao_heart = 3, past_life = 3 }, respecAt = 2 },
				runStart = 24,
			})
			if
				kept.dao.ranks.dao_heart ~= 3
				or kept.dao.ranks.past_life ~= 3
				or kept.dao.respecAt ~= 2
				or kept.runStart ~= 24
			then
				fail(where, "a valid tree does not survive a load")
			end
			local hostile = migrated({
				count = 2,
				daoSeals = 20,
				bestStage = 40,
				curve = 2,
				dao = { ranks = { dao_heart = 99, nope = 5, long_seclusion = 4, full_granary = "2" }, respecAt = 1e12 },
				runStart = 1e12,
			})
			if hostile.dao.ranks.dao_heart ~= 3 or rankCount(hostile.dao.ranks) ~= 1 then
				fail(where, "hostile ranks are not clamped / dropped (unknown node, orphan, wrong type)")
			end
			if hostile.dao.respecAt ~= 2 or hostile.runStart ~= 39 then
				fail(
					where,
					`hostile respecAt / runStart load as {hostile.dao.respecAt} / {hostile.runStart}, expected 2 / 39`
				)
			end
			local overspent = migrated({
				count = 2,
				daoSeals = 5,
				bestStage = 40,
				curve = 2,
				dao = { ranks = { dao_heart = 3, full_granary = 5 } },
			})
			if rankCount(overspent.dao.ranks) ~= 0 or overspent.daoSeals ~= 5 then
				fail(where, "a tree costing more than the seals earned is not refunded whole")
			end
		end

		-- The real server, on a save with no Dao Seals: every purchase and respec is refused, junk is ignored.
		local replies: { { any } } = {}
		local connection = signalOf(sync, "OnClientEvent"):Connect(function(snapshot, notice)
			table.insert(replies, { snapshot, notice })
		end)
		local function send(...: any): { any }?
			local before = #replies
			ltask.wait(2 / TIME_SCALE) -- RebirthService drops actions sent within 0.5s of the last one
			local args = table.pack(...)
			asClient(function()
				action:FireServer(table.unpack(args, 1, args.n))
			end)
			waitUntil(3, function()
				return #replies > before
			end)
			return replies[before + 1]
		end
		local first = send("Sync")
		local base = first and first[1]
		if type(base) ~= "table" or type(base.ranks) ~= "table" or type(base.insight) ~= "number" then
			fail(where, "the Sync snapshot has no ranks / insight")
		elseif
			type(base.canRespec) ~= "boolean"
			or type(base.restartStage) ~= "number"
			or type(base.runStart) ~= "number"
		then
			fail(where, "the Sync snapshot has no canRespec / restartStage / runStart")
		elseif base.insight ~= tree.insight(base.daoSeals, base.ranks) then
			fail(where, `the server reports {base.insight} Insight for {base.daoSeals} seals`)
		elseif base.insight == 0 and rankCount(base.ranks) == 0 then
			for _, attempt in
				{
					{ "BuyNode", "dao_heart" },
					{ "BuyNode", "past_life" },
					{ "BuyNode", "nope" },
					{ "BuyNode", { id = "dao_heart", free = true } },
					{ "BuyNode", nil },
					{ "BuyNode", 1 },
					{ "Respec" },
				}
			do
				local reply = send(table.unpack(attempt))
				local label = `{attempt[1]} {tostring(attempt[2])}`
				if not reply then
					fail(where, `the server did not answer {label}`)
				elseif not reply[2] or reply[2].ok ~= false then
					fail(where, `the server did not refuse {label} on a save with no Insight`)
				elseif
					rankCount(reply[1].ranks) ~= 0
					or reply[1].insight ~= 0
					or reply[1].daoSeals ~= base.daoSeals
				then
					fail(where, `{label} changed the tree or the seals`)
				end
			end
			-- Unknown actions and non-string actions get no reply and change nothing.
			local before = #replies
			ltask.wait(2 / TIME_SCALE)
			asClient(function()
				action:FireServer("GrantInsight", 999)
				action:FireServer({ "BuyNode" }, "dao_heart")
			end)
			ltask.wait(0.2)
			if #replies ~= before then
				fail(where, "the server answered an unknown Rebirth action")
			end
		end
		connection:Disconnect()

		-- The scroll, fed a snapshot with Insight to spend.
		if tree and type(base) == "table" then
			local gateBefore = S[player].attrs[INTRO_FINISHED]
			METHODS.SetAttribute(player, INTRO_FINISHED, true)
			mutedRemotes[sync] = true
			local sent: { { any } } = {}
			local watch = signalOf(action, "OnServerEvent"):Connect(function(_, kind, argument, extra)
				table.insert(sent, { kind, argument, extra })
			end)
			asClient(function()
				METHODS.SetAttribute(player, "ActivePanel", "DaoTree")
			end)
			ltask.wait(SETTLE)
			checkPanels("open DaoTree (dao tree)", "DaoTree")
			local snapshot = copyAcrossBoundary(base)
			snapshot.count, snapshot.daoSeals, snapshot.bestStage = 3, 40, 60
			snapshot.ranks = { dao_heart = 3, full_granary = 2 }
			snapshot.insight = tree.insight(40, snapshot.ranks)
			snapshot.canRespec = true
			toClient(sync, snapshot)
			ltask.wait(0.05)

			local nodes, links = 0, 0
			for _, inst in METHODS.GetChildren(treeFrame) do
				local name = S[inst].name
				if string.sub(name, 1, 5) == "Node_" then
					nodes += 1
					local node = tree.get(string.sub(name, 6))
					local rank = METHODS.FindFirstChild(inst, "Rank")
					local title = METHODS.FindFirstChild(inst, "NodeName")
					if not (node and rank and title) then
						fail(where, `{name} is not a Prestige Tree node with a name and rank`)
					else
						if title.Text ~= node.name then
							fail(where, `{name} shows {title.Text}`)
						end
						local owned = snapshot.ranks[node.id] or 0
						if rank.Text ~= `{owned}/{#node.costs}` then
							fail(where, `{name} shows rank {rank.Text}, expected {owned}/{#node.costs}`)
						end
						measureText(where, `{node.id} name`, title, 15)
						measureText(where, `{node.id} rank`, rank, 15)
					end
				elseif string.sub(name, 1, 5) == "Link_" then
					local node = tree.get(string.sub(name, 6))
					if not node or not node.requires then
						fail(where, `{name} is not a valid prerequisite link`)
					end
					links += 1
				end
			end
			if nodes ~= #tree.NODES then
				fail(where, `the scroll draws {nodes} nodes for {#tree.NODES} in DaoTreeConfig`)
			end
			if links ~= #tree.NODES - 1 then
				fail(where, `the tree draws {links} links, expected {#tree.NODES - 1}`)
			end
			local insight = METHODS.FindFirstChild(gui, "Insight", true)
			if not insight or not string.find(insight.Text, `Insight {snapshot.insight}`, 1, true) then
				fail(where, `the scroll does not show the Insight left ({insight and insight.Text})`)
			end

			-- Select the head start node: locked behind nothing here (Dao Heart is owned), so it can be bought.
			local headButton = METHODS.FindFirstChild(treeFrame, "Node_past_life")
			local buy = METHODS.FindFirstChild(gui, "Comprehend", true)
			local respec = METHODS.FindFirstChild(gui, "Respec", true)
			local nextLine = METHODS.FindFirstChild(gui, "DetailNext", true)
			if not (headButton and buy and respec and nextLine) then
				fail(where, "Node_past_life, Comprehend, Respec or DetailNext is missing")
			else
				asClient(function()
					fireIfExists(headButton, "Activated", nil, 1)
				end)
				ltask.wait(0.05)
				local head = tree.get("past_life")
				if not string.find(nextLine.Text, `costs {head.costs[1]} Insight`, 1, true) then
					fail(where, `the detail does not show the head start's cost ({nextLine.Text})`)
				end
				if not string.find(nextLine.Text, tree.describe(head, 1), 1, true) then
					fail(where, `the detail does not describe the head start's next rank ({nextLine.Text})`)
				end
				asClient(function()
					fireIfExists(buy, "Activated", nil, 1)
				end)
				ltask.wait(0.05)
				local last = sent[#sent]
				if not last or last[1] ~= "BuyNode" or last[2] ~= "past_life" or last[3] ~= nil then
					fail(where, "Comprehend does not send BuyNode with just the node id")
				end
				-- A node the player can not afford sends nothing.
				local count = #sent
				local poor = copyAcrossBoundary(snapshot)
				poor.daoSeals, poor.insight = tree.spent(snapshot.ranks), 0
				toClient(sync, poor)
				ltask.wait(0.05)
				asClient(function()
					fireIfExists(buy, "Activated", nil, 1)
				end)
				ltask.wait(0.05)
				if #sent ~= count then
					fail(where, "Comprehend sends a purchase the player has no Insight for")
				end
				-- Respec needs a second press, and is not offered when the server says it is used.
				toClient(sync, snapshot)
				ltask.wait(0.05)
				count = #sent
				asClient(function()
					fireIfExists(respec, "Activated", nil, 1)
				end)
				ltask.wait(0.05)
				if #sent ~= count then
					fail(where, "the first Respec press already sends the respec")
				end
				asClient(function()
					fireIfExists(respec, "Activated", nil, 1)
				end)
				ltask.wait(0.05)
				if #sent ~= count + 1 or sent[#sent][1] ~= "Respec" then
					fail(where, "the second Respec press does not send Respec")
				end
				local used = copyAcrossBoundary(snapshot)
				used.canRespec = false
				toClient(sync, used)
				ltask.wait(0.05)
				count = #sent
				asClient(function()
					fireIfExists(respec, "Activated", nil, 1)
					fireIfExists(respec, "Activated", nil, 1)
				end)
				ltask.wait(0.05)
				if #sent ~= count then
					fail(where, "Respec is sent although the server says it is used up")
				end
			end

			watch:Disconnect()
			asClient(function()
				METHODS.SetAttribute(player, "ActivePanel", "Battle")
			end)
			ltask.wait(SETTLE)
			toClient(sync, base)
			ltask.wait(0.05)
			mutedRemotes[sync] = nil
			METHODS.SetAttribute(player, INTRO_FINISHED, gateBefore)
		end
	end
end

-- 4x. Prestige ceremony: plays when a RebirthSync carries a summary, ignores a tap in its first second,
-- skips after it, ends by itself, shows the seal and the final seal count, stays still with ReduceMotion, and
-- builds nothing new on a replay. Nothing is sent to the server by any of it.
phase("prestige ceremony")
do
	local where = "prestige ceremony"
	local sync, action = remoteNamed("RebirthSync"), remoteNamed("RebirthAction")
	if not (sync and action) then
		fail(where, "the Rebirth remotes are missing")
	else
		local gateBefore = S[player].attrs[INTRO_FINISHED]
		mutedRemotes[sync] = true
		local sent = 0
		local watch = signalOf(action, "OnServerEvent"):Connect(function()
			sent += 1
		end)
		local snapshot = {
			count = 3,
			daoSeals = 80,
			bestStage = 60,
			curve = 2,
			multiplier = 1,
			highestCleared = 0,
			requiredStage = 10,
			sealsOnRebirth = 0,
			recordSeals = 0,
			cooldownSeconds = 0,
			runStart = 6,
			restartStage = 6,
			insight = 80,
			ranks = {},
			canRespec = false,
		}
		local summary = {
			sealsGained = 35,
			recordSeals = 20,
			fromStage = 60,
			newRecord = true,
			count = 3,
			daoSeals = 80,
			bestStage = 60,
		}
		local function gui(): any
			return findPath(playerGui, "RebirthCinematic")
		end
		local function playing(): boolean
			local view = gui()
			return view ~= nil and view.Enabled == true
		end
		local function rebirth()
			signalOf(sync, "OnClientEvent"):fire(
				copyAcrossBoundary(snapshot),
				copyAcrossBoundary({ ok = true, text = "Prestige complete. +35 Prestige Seals." }),
				copyAcrossBoundary(summary)
			)
			waitUntil(1, playing)
		end
		local function tap()
			local catcher = findPath(playerGui, "RebirthCinematic/Skip")
			if catcher then
				asClient(function()
					fireIfExists(catcher, "Activated", nil, 1)
				end)
			end
		end
		METHODS.SetAttribute(player, "ReduceMotion", nil)

		-- Before the intro gate opens nothing plays.
		METHODS.SetAttribute(player, INTRO_FINISHED, nil)
		rebirth()
		if playing() then
			fail(where, "the ceremony played before the intro gate opened")
		end
		METHODS.SetAttribute(player, INTRO_FINISHED, true)

		rebirth()
		tap() -- inside the first second: ignored
		local view = gui()
		local title = view and findPath(view, "Content/PrestigeTitle")
		local count = view and findPath(view, "Content/SealCount")
		local currency = view and findPath(view, "Content/CountCaption")
		local ring = view and findPath(view, "Content/PrestigeRing")
		local instances = view and #METHODS.GetDescendants(view)
		if not playing() then
			fail(where, "no ceremony appeared for a granted rebirth (or a tap in the first second skipped it)")
		elseif not (title and count and currency and ring) then
			fail(where, "the ceremony is missing its title, currency, count, or ring")
		else
			if title.Text ~= "PRESTIGE" or title.TextSize < 30 then
				fail(where, `Prestige title wrong: {title.Text} at {title.TextSize}px`)
			end
			measureText(where, "Prestige title", title, 30)
			measureText(where, "seal count", count, 15)
			if currency.Text ~= "Prestige Seals" then
				fail(where, "cinematic ledger uses the wrong currency label")
			end
			local captions = {}
			for _, line in METHODS.GetChildren(findPath(view, "Content")) do
				if S[line].name == "Line" and line.Visible then
					captions[line.Text] = true
					measureText(where, `line "{line.Text}"`, line, 15)
				end
			end
			for _, expected in { "Prestiges completed: 3", "+35 Prestige Seals", "Arena resumes at Stage 7" } do
				if not captions[expected] then
					fail(where, `missing Prestige result caption "{expected}"`)
				end
			end
			local hint = findPath(view, "Content/SkipHint")
			if hint then
				measureText(where, "skip hint", hint, 15)
				if LAYOUT then
					local bounds = layoutOf(hint)
					if
						bounds.x < SAFE_SIDE
						or bounds.x + bounds.w > VIEW_W - SAFE_SIDE
						or bounds.y + bounds.h > VIEW_H - SAFE_BOTTOM
					then
						fail(where, "skip hint extends outside device-safe bounds")
					end
				end
			end
			if tonumber(count.Text) == nil or tonumber(count.Text) > 80 or tonumber(count.Text) < 45 then
				fail(where, `the seal count starts at {count.Text}, outside 45..80`)
			end
			-- The count rises to the new total and the ring turns.
			if not waitUntil(4, function()
				return count.Text == "80"
			end) then
				fail(where, `the seal count stopped at {count.Text}, not 80`)
			end
			if ring.Rotation == 0 then
				fail(where, "the ring did not turn")
			end
			-- After the first second a tap skips.
			tap()
			if not waitUntil(1, function()
				return not playing()
			end) then
				fail(where, "the ceremony is still on screen after a tap to skip")
			end
			-- Left alone it ends by itself, and a replay builds nothing new.
			rebirth()
			if not waitUntil(7, function()
				return not playing()
			end) then
				fail(where, "the ceremony did not end by itself within its six seconds")
			end
			rebirth()
			if #METHODS.GetDescendants(view) ~= instances then
				fail(where, `a replay changed the Instance count ({instances} -> {#METHODS.GetDescendants(view)})`)
			end
			waitUntil(7, function()
				return not playing()
			end)

			-- ReduceMotion: the ring stays still, nothing flashes, the final count is shown at once.
			METHODS.SetAttribute(player, "ReduceMotion", true)
			rebirth()
			local flash = findPath(view, "Content/Flash")
			local flashed, turned = false, false
			local stillCount: string? = nil
			local started = os.clock()
			while playing() and os.clock() - started < 2 do
				if flash and flash.BackgroundTransparency < 1 then
					flashed = true
				end
				if ring.Rotation ~= 0 then
					turned = true
				end
				if count.TextTransparency < 1 and stillCount == nil then
					stillCount = count.Text
				end
				ltask.wait(0.005)
			end
			if flashed or turned then
				fail(where, "ReduceMotion still flashes or turns the ring")
			end
			if stillCount ~= "80" then
				fail(where, `ReduceMotion shows the count as {tostring(stillCount)} first, not the final 80`)
			end
			if playing() then
				fail(where, "the ReduceMotion ceremony did not end by itself")
			end
			METHODS.SetAttribute(player, "ReduceMotion", nil)
		end
		if sent ~= 0 then
			fail(where, `the ceremony sent {sent} remote call(s) to the server`)
		end
		watch:Disconnect()
		mutedRemotes[sync] = nil
		METHODS.SetAttribute(player, INTRO_FINISHED, gateBefore)
		asClient(function()
			action:FireServer("Sync")
		end)
		ltask.wait(0.1)
	end
end

-- 4y. Arc IV heroes (Mei Lan, Ah Yu, Bai Wuchen): each is drawn by Shared/HeroPixelSprites through
-- HeroSpriteAssets.CreateHeroFigure (older heroes still get their ImageLabel), a summon grant from the server
-- adds one to the roster with no new saved key, and the Heroes panel shows all three.
phase("arc iv heroes")
do
	local where = "arc iv heroes"
	local ARC_IV = { "mei_lan", "ah_yu", "wuchen" }
	local assetsModule = findPath(game, "ReplicatedStorage/HeroSpriteAssets")
	local rosterModule = findPath(game, "ReplicatedStorage/HeroRoster")
	local bridge = findPath(game, "ServerStorage/HeroLineupBridge/GrantSummons")
	if SKIP_SERVER.HeroLineupService then
		-- The hero server is down in this run: there is no roster to grant into or draw.
	elseif not (assetsModule and rosterModule and bridge) then
		fail(where, "HeroSpriteAssets, HeroRoster, or HeroLineupBridge.GrantSummons is missing")
	else
		local assets: any = nil
		local rosterSize = 0
		local built: { [string]: any } = {}
		local arcNames: { [string]: string } = {}
		asClient(function()
			assets = requireModule(assetsModule)
			local rosterData = requireModule(rosterModule)
			rosterSize = #rosterData.Heroes + #rosterData.LaunchHeroes
			for _, id in ARC_IV do
				arcNames[id] = rosterData.getHero(id).name
				built[id] = assets.CreateHeroFigure(id, "MountHua", { zIndex = 4 })
				built[id .. ":locked"] = assets.CreateHeroFigure(id, "MountHua", { locked = true })
			end
			built.lin_mei = assets.CreateHeroFigure("lin_mei", "MountHua", {})
			built.bai_song = assets.CreateHeroFigure("bai_song", "MountHua", {})
			built.name = assets.CreateHeroFigure("Mei Lan", nil, { exact = true })
		end)
		for _, id in ARC_IV do
			local holder = built[id]
			local figure = holder and METHODS.FindFirstChild(holder, "HeroPixelSprite")
			if not figure then
				fail(where, `{id}: CreateHeroFigure drew no pixel sprite`)
			else
				local pixels = 0
				for _, child in METHODS.GetChildren(figure) do
					if S[child].class == "Frame" and S[child].name ~= "Aura" then
						pixels += 1
						if child.ZIndex ~= 4 then
							fail(where, `{id}: a pixel sits at ZIndex {child.ZIndex}, not the figure's 4`)
							break
						end
					end
				end
				if S[figure].attrs.SpriteKey ~= id or S[holder].attrs.SpriteKey ~= id or pixels < 100 then
					fail(where, `{id}: figure has {pixels} runs under key {tostring(S[figure].attrs.SpriteKey)}`)
				end
				if S[holder].class ~= "Frame" or holder.AnchorPoint.X ~= 0.5 or holder.AnchorPoint.Y ~= 1 then
					fail(where, `{id}: the figure is not anchored like an uploaded sprite`)
				end
			end
			-- Locked (the Archive silhouette): one dark colour, no aura.
			local locked = built[id .. ":locked"]
			local shade = locked and METHODS.FindFirstChild(locked, "HeroPixelSprite")
			if not shade then
				fail(where, `{id}: no locked silhouette`)
			else
				for _, child in METHODS.GetChildren(shade) do
					if S[child].class == "Frame" then
						if S[child].name == "Aura" or child.BackgroundColor3 ~= assets.LOCKED_TINT then
							fail(where, `{id}: the locked silhouette shows colour or an aura`)
							break
						end
					end
				end
			end
		end
		if not (built.lin_mei and S[built.lin_mei].class == "ImageLabel") then
			fail(where, "Lin Mei lost her uploaded sprite")
		end
		if not (built.bai_song and S[built.bai_song].class == "ImageLabel") then
			fail(where, "a hero without a pixel sprite lost the faction sprite")
		end
		if built.name ~= nil then
			fail(where, "a display name (story dialogue) resolved to a hero pixel sprite")
		end

		-- A server-side summon grant: the hero joins the roster, a hostile id is refused whole.
		local granted: any, refused: any = nil, "unset"
		spawnIn(fallbackCtx, function()
			granted = METHODS.Invoke(
				bridge,
				player,
				{ { heroId = "mei_lan", shards = 12 }, { heroId = "ah_yu", shards = 8 } }
			)
			refused = METHODS.Invoke(
				bridge,
				player,
				{ { heroId = "wuchen", shards = 8 }, { heroId = "bai_wuchen", shards = 8 } }
			)
		end)
		waitUntil(2, function()
			return granted ~= nil and refused ~= "unset"
		end)
		if type(granted) ~= "table" or #granted ~= 2 then
			fail(where, "GrantSummons refused Mei Lan and Ah Yu")
		end
		if refused ~= nil then
			fail(where, "GrantSummons accepted a boss id as a hero")
		end

		-- The Heroes panel draws named portrait slots for all three and counts the full roster.
		METHODS.SetAttribute(player, "ActivePanel", "Heroes")
		ltask.wait(0.3)
		-- The new default roster is series-only; older heroes remain available through Legacy.
		local rosterGui = findGui("HeroesLineupUI")
		local legacy = rosterGui and METHODS.FindFirstChild(rosterGui, "LegacyFilter", true)
		if legacy and isShown(legacy) then
			press(legacy)
		else
			fail(where, "missing the Legacy roster filter")
		end
		ltask.wait(0.2)
		local shown: { [string]: boolean } = {}
		local ownedOfAll = false
		for _, inst in (if rosterGui then METHODS.GetDescendants(rosterGui) else {}) do
			local key = S[inst].name
			if arcNames[key] and S[inst].class == "TextButton" and isShown(inst) then
				local portrait = childPath(inst, "Portrait")
				local artwork = portrait and childPath(portrait, "Artwork")
				local placeholder = portrait and childPath(portrait, "PortraitPlaceholder")
				local name = childPath(inst, "NamePlate/HeroName")
				local status = portrait
					and (childPath(portrait, "InTeam") or childPath(portrait, "Owned") or childPath(portrait, "Locked"))
				shown[key] = portrait ~= nil
					and S[portrait].attrs.HeroId == key
					and artwork ~= nil
					and S[artwork].class == "ImageLabel"
					and placeholder ~= nil
					and S[placeholder].class == "TextLabel"
					and (artwork.Image ~= "" or (placeholder.Text ~= "" and isShown(placeholder)))
					and name ~= nil
					and name.Text == arcNames[key]
					and status ~= nil
					and status.Text ~= ""
					and isShown(status)
			end
			if
				S[inst].class == "TextLabel"
				and string.find(inst.Text, "Owned", 1, true)
				and string.find(inst.Text, `/ {rosterSize}`, 1, true)
			then
				ownedOfAll = true
			end
		end
		for _, id in ARC_IV do
			if not shown[id] then
				fail(where, `the Heroes panel is missing or misidentifies the portrait card for {id}`)
			end
		end
		if not ownedOfAll then
			fail(where, `the Heroes panel does not count the roster as {rosterSize}`)
		end
		local allSeries = rosterGui and METHODS.FindFirstChild(rosterGui, "AllSeriesFilter", true)
		if allSeries then
			press(allSeries)
		end
		METHODS.SetAttribute(player, "ActivePanel", "Battle")
		ltask.wait(0.1)
	end
end

-- 5a. Heavenly Tribulation Ladder: one rung per realm in Shared/Realms, the current one marked, a sane ETA
-- with no Qi income, legible hanzi, and the climber going up a rung when a breakthrough lands.
phase("realm ladder")
do
	local where = "realm ladder"
	local sync = remoteNamed("StateSync")
	local realmsModule = findPath(METHODS.GetService(game, "ReplicatedStorage"), "Shared/Realms")
	local gui = findGui("RealmLadderUI")
	local realms: any = nil
	local live: any = nil
	if sync and realmsModule then
		asClient(function()
			realms = requireModule(realmsModule)
			signalOf(sync, "OnClientEvent"):Once(function(payload)
				live = payload
			end)
		end)
		waitUntil(6, function()
			return live
		end)
	end
	if not gui then
		fail(where, "ScreenGui RealmLadderUI is missing")
	elseif not (sync and realms and live) then
		fail(where, "no StateSync / Shared.Realms to drive the ladder with")
	else
		mutedRemotes[sync] = true
		local function send(realmIndex: number, qi: number)
			local payload = copyAcrossBoundary(live)
			payload.realmIndex, payload.realmName, payload.qi = realmIndex, realms[realmIndex].name, qi
			toClient(sync, payload)
			-- Longer than the ladder's minimum Qi/sec sample (0.4s of game time).
			ltask.wait(2 / TIME_SCALE)
		end
		send(3, 500)
		asClient(function()
			METHODS.SetAttribute(player, "ActivePanel", "Ladder")
		end)
		ltask.wait(SETTLE)
		checkPanels("open Ladder (realm ladder)", "Ladder")

		-- On a phone the scroll lives inside the phone sheet, so everything is found by name.
		local rungs = METHODS.FindFirstChild(gui, "Rungs", true)
		local climber = rungs and METHODS.FindFirstChild(rungs, "Climber")
		local function rungOf(index: number): any
			return rungs and METHODS.FindFirstChild(rungs, "Rung_" .. realms[index].id)
		end
		local function checkRungs(current: number)
			local marked = 0
			for index, realm in realms do
				local rung = rungOf(index)
				local state = rung and S[rung].attrs.RungState
				local expected = if index < current
					then "passed"
					elseif index == current then "current"
					elseif index == current + 1 then "next"
					else "locked"
				if not rung then
					fail(where, `realm {realm.id} has no rung`)
					continue
				elseif state ~= expected then
					fail(where, `rung {realm.id} is "{state}" at realm {current}, expected "{expected}"`)
				end
				local hanzi = findPath(rung, "Plaque/Hanzi")
				local status = findPath(rung, "Plaque/Status")
				local mist = findPath(rung, "Plaque/Mist")
				if not hanzi or hanzi.Text ~= realm.hanzi or hanzi.Text == "" then
					fail(where, `rung {realm.id} hanzi is "{hanzi and hanzi.Text}", config says "{realm.hanzi}"`)
				elseif current == 3 then
					measureText(where, `{realm.id} hanzi`, hanzi, 26)
				end
				if state == "current" then
					marked += 1
					if not status or status.Text ~= "You are here" then
						fail(where, `current rung {realm.id} is not marked "You are here"`)
					end
				end
				if mist and mist.Visible ~= (expected == "locked") then
					fail(where, `rung {realm.id} ({expected}) mist visible = {mist.Visible}`)
				end
			end
			if marked ~= 1 then
				fail(where, `{marked} rungs are marked current at realm {current}, expected exactly 1`)
			end
			if not climber or S[climber].attrs.Rung ~= current then
				fail(where, `climber is on rung {climber and S[climber].attrs.Rung}, expected {current}`)
			end
		end
		local function climberAt(index: number): boolean
			local rung = rungOf(index)
			return climber ~= nil
				and rung ~= nil
				and climber.Position.Y.Offset == rung.Position.Y.Offset + 46
				and climber.GroupTransparency == 0
		end
		if not rungs then
			fail(where, "the ladder has no Rungs list")
		else
			checkRungs(3)
			if not climberAt(3) then
				fail(where, "climber does not stand beside the current rung on open")
			end
			for _, name in { "TitleHanzi", "Title" } do
				local title = METHODS.FindFirstChild(gui, name, true)
				if not title or title.Text == "" then
					fail(where, `header {name} is missing`)
				elseif name == "TitleHanzi" then
					measureText(where, "header hanzi", title, 26)
				end
			end

			-- Next rung: Qi bar and ETA. Two syncs with the same Qi are 0 Qi/sec, which must read "—".
			local trial = findPath(rungOf(4), "Plaque/Trial")
			local eta = trial and METHODS.FindFirstChild(trial, "Eta")
			local fill = trial and findPath(trial, "QiBar/Fill")
			if not (eta and fill) then
				fail(where, "the next rung has no Qi bar / ETA")
			else
				send(3, 500)
				if eta.Text ~= "—" then
					fail(where, `ETA at 0 Qi/sec reads "{eta.Text}", expected "—"`)
				end
				if math.abs(fill.Size.X.Scale - 500 / realms[4].qiRequired) > 0.001 then
					fail(where, `Qi bar is at {fill.Size.X.Scale}, expected {500 / realms[4].qiRequired}`)
				end
				send(3, 600)
				if not string.match(eta.Text, "^~%d+[smhd]") then
					fail(where, `ETA with Qi income reads "{eta.Text}"`)
				end
				send(3, realms[4].qiRequired)
				if eta.Text ~= "Ready" then
					fail(where, `ETA with the threshold met reads "{eta.Text}"`)
				end
			end

			-- Lightning strikes the next rung every few seconds of game time.
			local lightning = METHODS.FindFirstChild(rungs, "Lightning")
			local struck = lightning
				and waitUntil(3, function()
					return METHODS.FindFirstChild(lightning, "Bolt") ~= nil
				end)
			if not struck then
				fail(where, "no lightning bolt was drawn above the next rung")
			end

			-- A breakthrough with the ladder open: the climber goes up one rung, by a climb or (ReduceMotion) a fade.
			for _, case in { { 4, false, "climb" }, { 5, true, "fade" } } do
				local index, still, kind = case[1], case[2], case[3]
				METHODS.SetAttribute(player, "ReduceMotion", if still then true else nil)
				send(index, realms[index].qiRequired)
				checkRungs(index)
				local arrived = waitUntil(3, function()
					return S[climber].attrs.LastClimb == kind and climberAt(index)
				end)
				if not arrived then
					fail(where, `breakthrough to realm {index}: climber did not arrive by a {kind}`)
				end
			end
			METHODS.SetAttribute(player, "ReduceMotion", nil)
			-- At the summit there is nothing left to strike.
			send(#realms, realms[#realms].qiRequired)
			checkRungs(#realms)
		end
		asClient(function()
			METHODS.SetAttribute(player, "ActivePanel", "Battle")
		end)
		ltask.wait(SETTLE)
		checkPanels("close Ladder (realm ladder)", nil)
		mutedRemotes[sync] = nil
	end
end

-- 5a2. AlchemyCinematic: the Alchemy Pavilion's furnace. The panel fits the screen with legible text, a
-- press on Refine only sends a request, and the refining cinematic is drawn from the server's reply alone
-- (which pill, its grade, its flame), with a clear refusal state, a skip, ReduceMotion and a fixed
-- Instance count.
phase("alchemy furnace")
do
	local where = "alchemy furnace"
	local sync, action = remoteNamed("AlchemySync"), remoteNamed("AlchemyAction")
	local gui = findGui("AlchemyUI")
	local stage = gui and METHODS.FindFirstChild(gui, "FurnaceStage", true)
	local panel = gui and METHODS.FindFirstChild(gui, "AlchemyPavilion", true)
	if not (sync and action and gui and stage and panel) then
		fail(where, "AlchemyUI, its FurnaceStage or the Alchemy remotes are missing")
	else
		local gateBefore = S[player].attrs[INTRO_FINISHED]
		mutedRemotes[sync] = true
		METHODS.SetAttribute(player, "ReduceMotion", nil)
		METHODS.SetAttribute(player, INTRO_FINISHED, true)
		local requests: { { any } } = {}
		signalOf(action, "OnServerEvent"):Connect(function(_, kind, pillId)
			table.insert(requests, { kind, pillId })
		end)
		local snapshot = {
			herbs = { dew_grass = 40, jade_lotus = 12, crimson_ginseng = 9, moonlit_lingzhi = 3 },
			herbRates = { dew_grass = 30, jade_lotus = 10, crimson_ginseng = 4, moonlit_lingzhi = 1 },
			pills = { jade_marrow_pill = 2 },
			buffs = {},
			multiplier = 1,
			realmIndex = 6,
		}
		local function reply(notice: any)
			signalOf(sync, "OnClientEvent"):fire(copyAcrossBoundary(snapshot), copyAcrossBoundary(notice))
			ltask.wait(0.02)
		end
		local function refined(pillId: string, rarity: string, fire: string, herbs: any): any
			return {
				ok = true,
				text = "A pill settles from the furnace.",
				effect = "craft",
				refine = { pillId = pillId, rarity = rarity, fire = fire, herbs = herbs, coins = 1, held = 2 },
			}
		end
		local function playing(): boolean
			return S[stage].attrs.Playing == true
		end
		local function ended(): boolean
			return not playing()
		end
		local function shownNamed(prefix: string): number
			local total = 0
			for _, inst in METHODS.GetDescendants(stage) do
				if string.sub(S[inst].name, 1, #prefix) == prefix and inst.Visible then
					total += 1
				end
			end
			return total
		end
		local skip = METHODS.FindFirstChild(stage, "Skip")
		local function tap()
			asClient(function()
				fireIfExists(skip, "Activated", nil, 1)
			end)
		end

		asClient(function()
			METHODS.SetAttribute(player, "ActivePanel", "Alchemy")
		end)
		ltask.wait(SETTLE)
		reply(nil)
		checkPanels("open Alchemy (alchemy furnace)", "Alchemy")

		-- Fits the screen: the furnace and the scroll are inside the viewport's width, and on a phone the
		-- whole scroll fits the sheet's window, so the cinematic is never half scrolled away.
		if LAYOUT then
			local box, furnaceBox = layoutOf(panel), layoutOf(stage)
			table.insert(
				measurements,
				string.format("%-34s panel %dx%d, furnace stage %dx%d", where, box.w, box.h, furnaceBox.w, furnaceBox.h)
			)
			for name, inner in { panel = box, ["furnace stage"] = furnaceBox } do
				if inner.x < -0.5 or inner.x + inner.w > VIEW_W + 0.5 or inner.h > VIEW_H + 0.5 then
					fail(
						where,
						`{name} is {math.floor(inner.w)}x{math.floor(inner.h)} at x={math.floor(inner.x)}: off screen`
					)
				end
			end
			local scroll = PHONE and METHODS.FindFirstAncestorOfClass(panel, "ScrollingFrame")
			if PHONE and not scroll then
				fail(where, "the pavilion is not hosted in the phone sheet")
			elseif scroll then
				local window = layoutOf(scroll)
				if box.w > window.w + 0.5 or box.h > window.h + 0.5 then
					fail(
						where,
						`the {math.floor(box.w)}x{math.floor(box.h)} pavilion does not fit the {math.floor(window.w)}x{math.floor(
							window.h
						)} phone sheet window`
					)
				end
			end
		end

		-- Legibility: nothing under 15px, hanzi at 26px or more. Run once idle and once on the pill card.
		local function checkText(when: string)
			local labels = 0
			for _, inst in METHODS.GetDescendants(gui) do
				local class = S[inst].class
				if (class == "TextLabel" or class == "TextButton") and inst.Text ~= "" and isShown(inst) then
					labels += 1
					local minimum = if string.find(inst.Text, "[\228-\233]") then 26 else 15
					if renderedText(inst) < minimum - 0.05 then
						fail(
							where,
							`{when}: {METHODS.GetFullName(inst)} "{inst.Text}" renders at {renderedText(inst)}px, under {minimum}px`
						)
					end
				end
			end
			table.insert(measurements, string.format("%-34s %s: %d labels at 15px+ (hanzi 26px+)", where, when, labels))
		end
		checkText("idle")
		for _, herbId in { "dew_grass", "jade_lotus", "crimson_ginseng", "moonlit_lingzhi" } do
			local count = findPath(stage, `Scene/Herb_{herbId}/Count`)
			if not count or count.Text ~= tostring(snapshot.herbs[herbId]) then
				fail(
					where,
					`herb bed {herbId} shows "{count and count.Text}", the server said {snapshot.herbs[herbId]}`
				)
			end
		end

		-- A press on Refine is only a request: nothing plays until the server answers.
		local refine = findPath(panel, "Recipes/Pill_heavens_breath_elixir/Refine")
		if not refine then
			fail(where, "the Heaven's Breath Elixir row has no Refine button")
		else
			table.clear(requests)
			press(refine)
			local sent = requests[1]
			if #requests ~= 1 or sent[1] ~= "craft" or sent[2] ~= "heavens_breath_elixir" then
				fail(where, `Refine sent {#requests} request(s): {sent and sent[1]}, {sent and sent[2]}`)
			elseif playing() or findPath(stage, "Scene/Pill").Visible then
				fail(where, "the furnace played before the server replied")
			end
		end

		-- The reply decides what is shown, even when it is not the pill that was pressed.
		local instances = #METHODS.GetDescendants(stage)
		if instances > 220 then
			fail(where, `the furnace stage is {instances} Instances, over the 220 mobile budget`)
		end
		reply(refined("jade_marrow_pill", "epic", "wu", { jade_lotus = 10, crimson_ginseng = 4 }))
		tap() -- a tap in the first second is ignored
		if not playing() then
			fail(where, "no cinematic for a refine reply (or an early tap skipped it)")
		elseif
			S[stage].attrs.Pill ~= "jade_marrow_pill"
			or S[stage].attrs.Grade ~= "epic"
			or S[stage].attrs.Fire ~= "wu"
		then
			fail(where, `cinematic is for {S[stage].attrs.Pill} / {S[stage].attrs.Grade} / {S[stage].attrs.Fire}`)
		elseif shownNamed("Token_") ~= 2 then
			fail(where, `{shownNamed("Token_")} herbs flew into the furnace, the server consumed 2 kinds`)
		else
			local stamped = waitUntil(3, function()
				local card = findPath(stage, "Card")
				return S[stage].attrs.Stamped == true and card.Visible
			end)
			local name = findPath(stage, "Card/Face/PillName")
			local line = findPath(stage, "Card/Face/GradeLine")
			local grade = findPath(stage, "Card/Face/Grade")
			local pill = findPath(stage, "Scene/Pill")
			local stamp = findPath(stage, "Scene/Stamp")
			if not stamped then
				fail(where, "the 丹成 stamp and pill card never appeared")
			elseif not stamp.Visible or findPath(stamp, "Hanzi").Text ~= "丹成" then
				fail(where, "the stamp does not read 丹成")
			elseif name.Text ~= "Jade Marrow Pill" or not string.find(line.Text, "held 2", 1, true) then
				fail(where, `pill card reads "{name.Text}" / "{line.Text}"`)
			elseif grade.Text ~= "極品" or not pill.Visible or pill.Text ~= "髓" then
				fail(where, `pill "{pill.Text}" (visible {pill.Visible}) with grade "{grade.Text}"`)
			elseif S[stage].attrs.Thunder ~= 0 or shownNamed("Bolt") > 0 then
				fail(where, "丹雷 crackled for a pill below the top grade")
			end
			checkText("pill card")
			tap()
			if not waitUntil(1, ended) then
				fail(where, "cinematic still playing after a tap to skip")
			end
		end

		-- Top grade: golden 丹雷 before the pill; left alone it ends by itself; a replay builds nothing new.
		reply(refined("heavens_breath_elixir", "legendary", "wu", { crimson_ginseng = 6, moonlit_lingzhi = 2 }))
		local thunder = waitUntil(3, function()
			return S[stage].attrs.Thunder == 3 and S[stage].attrs.Stamped == true
		end)
		if not thunder then
			fail(
				where,
				`top grade: {S[stage].attrs.Thunder} 丹雷 crackles (want 3), stamped {S[stage].attrs.Stamped}`
			)
		elseif not waitUntil(2, ended) then
			fail(where, "top-grade cinematic never ended by itself")
		end
		ltask.wait(1 / TIME_SCALE)
		if #METHODS.GetDescendants(stage) ~= instances then
			fail(where, `replays changed the Instance count ({instances} -> {#METHODS.GetDescendants(stage)})`)
		elseif findPath(stage, "Scene/Pill").Visible or not findPath(stage, "Status").Visible then
			fail(where, "the furnace did not return to rest after the cinematic")
		end

		-- A reply the client cannot trust (unknown pill, or success without a refine) plays nothing.
		reply(refined("philosophers_stone", "legendary", "wu", {}))
		reply({ ok = true, text = "Qi flows faster.", effect = "consume" })
		if playing() then
			fail(where, "a cinematic played without a valid refine in the reply")
		end

		-- Refused: the server's reason on the status line, the short herb bed marked, no cinematic.
		local refusal = "The furnace needs 4 more Jade Heart Lotus."
		reply({ ok = false, text = refusal, reason = "herbs", missing = { jade_lotus = 4 } })
		local status = findPath(stage, "Status")
		local bed = findPath(stage, "Scene/Herb_jade_lotus")
		if playing() then
			fail(where, "a refused refine played the cinematic")
		elseif not status.Visible or status.Text ~= refusal or S[stage].attrs.StatusOk ~= false then
			fail(where, `refusal reads "{status.Text}" (visible {status.Visible})`)
		elseif
			S[bed].attrs.HerbState ~= "short"
			or S[findPath(stage, "Scene/Herb_dew_grass")].attrs.HerbState ~= "ready"
		then
			fail(where, "the herb bed that is short is not marked")
		end

		-- Herbs that ripen afterwards make the refusal stale: the mark and the message go.
		snapshot.herbs.jade_lotus += 1
		reply(nil)
		if S[bed].attrs.HerbState ~= "ready" or status.Text == refusal then
			fail(where, "a herb bed stayed marked short after its herbs grew")
		end
		reply({ ok = false, text = refusal, reason = "herbs", missing = { jade_lotus = 3 } })

		-- ReduceMotion: the pill, stamp and card only. No herbs fly, nothing crackles or flashes.
		METHODS.SetAttribute(player, "ReduceMotion", true)
		reply(refined("qi_gathering_pill", "common", "wen", { dew_grass = 10 }))
		local flash = findPath(stage, "Flash")
		local calm = true
		local shown = waitUntil(3, function()
			if shownNamed("Token_") > 0 or shownNamed("Bolt") > 0 or flash.BackgroundTransparency < 1 then
				calm = false
			end
			return S[stage].attrs.Stamped == true
		end)
		if not playing() or not shown then
			fail(where, "ReduceMotion: the stamp never appeared")
		elseif not calm then
			fail(where, "ReduceMotion: herbs flew, 丹雷 crackled or the stage flashed")
		elseif S[bed].attrs.HerbState ~= "ready" then
			fail(where, "the short herb bed stayed marked after a successful refine")
		end
		waitUntil(2, ended)
		METHODS.SetAttribute(player, "ReduceMotion", nil)

		asClient(function()
			METHODS.SetAttribute(player, "ActivePanel", "Battle")
		end)
		ltask.wait(SETTLE)
		checkPanels("close Alchemy (alchemy furnace)", nil)
		METHODS.SetAttribute(player, INTRO_FINISHED, gateBefore)
		mutedRemotes[sync] = nil
	end
end

-- 5b. The onboarding panel and its focus glow, at the first step.
phase("onboarding")
do
	local where = "onboarding"
	local sync = remoteNamed("StateSync")
	local gui = METHODS.FindFirstChild(playerGui, "Onboarding")
	local cached: any = nil
	if sync then
		asClient(function()
			signalOf(sync, "OnClientEvent"):Connect(function(payload)
				cached = cached or payload
			end)
		end)
	end
	local base = waitUntil(6, function()
		return cached
	end)
	if not (sync and gui and base) then
		fail(where, "no Onboarding ScreenGui or StateSync to drive it")
	else
		mutedRemotes[sync] = true
		local ready = copyAcrossBoundary(base)
		ready.prologueCompleted, ready.tutorialSummonClaimed = true, true
		METHODS.SetAttribute(player, "OnboardingStep", 0)
		toClient(sync, ready)
		local primary = waitUntil(2, function()
			local button = findPath(gui, "GuidePanel/Content/Primary")
			return if gui.Enabled and button and button.Visible then button else nil
		end)
		local guide = findPath(gui, "GuidePanel")
		local content = findPath(gui, "GuidePanel/Content")
		local ring = findPath(gui, "FocusHighlight/Ring")
		local halo = findPath(gui, "FocusHighlight/Halo")
		if not primary then
			fail(where, "the guide never showed its 'I'm Ready' button for a player at step 0")
		elseif primary.Text ~= "I'm Ready" then
			fail(where, `first step button reads "{primary.Text}"`)
		elseif not guide or S[guide].attrs.WebtoonPanel ~= true then
			fail(where, "the guide has no WebtoonPanel frame")
		elseif not METHODS.FindFirstChildOfClass(content, "UIPadding") then
			fail(where, "the guide content has no UIPadding")
		elseif METHODS.FindFirstChild(gui, "Ring") or METHODS.FindFirstChild(gui, "BrushArrow") then
			fail(where, "the old cinnabar ring / arrow highlight is still built")
		elseif not (ring and halo and ring.Visible and halo.Visible) then
			fail(where, "no focus glow is shown around the 'I'm Ready' button")
		elseif LAYOUT then
			local guideBox = layoutOf(guide)
			table.insert(measurements, string.format("%-34s %s", `{where}: panel`, describeBox(guideBox)))
			if
				guideBox.x < SAFE_SIDE - 0.5
				or guideBox.x + guideBox.w > VIEW_W - SAFE_SIDE + 0.5
				or guideBox.y + guideBox.h > VIEW_H - SAFE_BOTTOM + 0.5
			then
				fail(where, `the guide is {describeBox(guideBox)}, outside the safe area`)
			end
			-- Keep copy and actions clear of the panel border and each other.
			local minimums = { Speaker = 15, Counter = 15, Title = 15, Body = 17, Primary = 15, SkipTutorial = 15 }
			local rows: { { name: string, box: Box } } = {}
			for _, name in { "Speaker", "Counter", "Title", "Body", "SkipTutorial", "Primary" } do
				local row = METHODS.FindFirstChild(content, name)
				if not row or row.Visible == false then
					fail(where, `guide row {name} is missing or hidden on the first step`)
					continue
				end
				local box = layoutOf(row)
				table.insert(rows, { name = name, box = box })
				measureText(where, name, row, minimums[name])
				table.insert(measurements, string.format("%-34s %s", `{where}: {name} box`, describeBox(box)))
				if
					box.y < guideBox.y + 3.5
					or box.y + box.h > guideBox.y + guideBox.h - 3.5
					or box.x < guideBox.x + 3.5
					or box.x + box.w > guideBox.x + guideBox.w - 3.5
				then
					fail(where, `{name} ({describeBox(box)}) touches the guide border ({describeBox(guideBox)})`)
				end
			end
			for i = 1, #rows do
				for j = i + 1, #rows do
					if overlaps(rows[i].box, rows[j].box) then
						fail(
							where,
							`{rows[i].name} ({describeBox(rows[i].box)}) overlaps {rows[j].name} ({describeBox(
								rows[j].box
							)})`
						)
					end
				end
			end
			-- The glow is anchored to the button itself: same box, grown by a few pixels on every side, and
			-- even at the top of its pulse it stays off the text rows.
			local target, glow, outer = layoutOf(primary), layoutOf(ring), layoutOf(halo)
			local grow = glow.x and (target.x - glow.x) or 0
			table.insert(
				measurements,
				string.format("%-34s %s around %s", `{where}: focus ring`, describeBox(glow), describeBox(target))
			)
			if
				grow < 1
				or grow > 8
				or math.abs((glow.y - target.y) + grow) > 0.5
				or math.abs(glow.w - target.w - grow * 2) > 0.5
				or math.abs(glow.h - target.h - grow * 2) > 0.5
			then
				fail(where, `the focus ring ({describeBox(glow)}) does not hug its target ({describeBox(target)})`)
			end
			local reach = 9
			local spread: Box = {
				x = outer.x - reach,
				y = outer.y - reach,
				w = outer.w + reach * 2,
				h = outer.h + reach * 2,
				scale = 1,
			}
			for _, row in rows do
				if row.name ~= "Primary" and overlaps(spread, row.box) then
					fail(where, `the focus glow ({describeBox(spread)}) covers {row.name} ({describeBox(row.box)})`)
				end
			end
			local pointer = findPath(gui, "FocusHighlight/Pointer")
			if pointer and pointer.Visible then
				fail(where, "the brush pointer is shown for a button inside the guide, where it would cover text")
			end
		end
		local more = childPath(playerGui, "MurimArena/Root/More")
		local dock = findGui("MurimDock")
		local board = dock and childPath(dock, "Board")
		local dockClose = board and childPath(board, "Close")
		local stages = board and childPath(board, "StagesButton")
		if more and dockClose and stages then
			press(more)
			if not isShown(guide) or not isShown(stages) or dock.DisplayOrder <= gui.DisplayOrder then
				fail(where, "More must draw above the expanded tutorial so its first row remains accessible")
			end
			press(dockClose)
			if not isShown(guide) or isShown(stages) then
				fail(where, "closing More did not return to the expanded tutorial")
			end
		else
			fail(where, "More and its close and Stages buttons are missing")
		end
		-- Skipping the tutorial takes the glow away with the guide.
		METHODS.SetAttribute(player, "OnboardingStep", 999)
		ltask.wait(0.05)
		if gui.Enabled or (ring and ring.Visible) then
			fail(where, "the guide or its focus glow stayed on screen after onboarding finished")
		end
		mutedRemotes[sync] = nil
	end
end

-- 6. Prologue replays driven straight through the module: a held Skip plaque ends it early, and under the
-- ReduceMotion attribute it still plays through without shaking the stage or tearing the painting.
phase("prologue skip / reduced motion")
do
	local module = METHODS.FindFirstChild(playerScripts, "PrologueCinematic")
	local function replay(): { done: boolean, skipped: any }
		local result = { done = false, skipped = nil :: any }
		spawnIn(prologueCtx, function()
			result.skipped = requireModule(module).play()
			result.done = true
		end)
		return result
	end
	if not module then
		fail("prologue skip", "PlayerScripts.PrologueCinematic module is missing")
	else
		local where = "prologue skip"
		local run = replay()
		local button = waitUntil(1, function()
			local gui = METHODS.FindFirstChild(playerGui, "PrologueSkip")
			return gui and METHODS.FindFirstChild(gui, "SkipPlaque")
		end)
		if not button then
			fail(where, "replay showed no Skip plaque")
		else
			holdInput(button, "InputBegan")
			waitUntil(2, function()
				return run.done
			end)
			if not run.done or run.skipped ~= true then
				fail(
					where,
					`holding the Skip plaque did not end the cinematic (done={run.done}, skipped={run.skipped})`
				)
			end
		end
		waitUntil(1, function()
			return METHODS.FindFirstChild(playerGui, "PrologueCinematic") == nil
		end)

		where = "prologue reduced motion"
		METHODS.SetAttribute(player, "ReduceMotion", true)
		run = replay()
		local moved = false
		local started = os.clock()
		while not run.done and os.clock() - started < 4 do
			local film = METHODS.FindFirstChild(playerGui, "PrologueCinematic")
			local stage = film and METHODS.FindFirstChild(film, "Stage")
			if stage then
				local scale = METHODS.FindFirstChildOfClass(stage, "UIScale")
				local size = film.AbsoluteSize
				if scale and size.X > 0 and size.Y > 0 then
					local fit = math.min(size.X / 960, size.Y / 540)
					moved = moved or math.abs(scale.Scale - fit) > 0.002
				end
				local position = stage.Position
				moved = moved or position.X.Offset ~= 0 or position.Y.Offset ~= 0
			end
			ltask.wait(0.005)
		end
		METHODS.SetAttribute(player, "ReduceMotion", nil)
		if not run.done or run.skipped ~= false then
			fail(where, `cinematic did not play through (done={run.done}, skipped={run.skipped})`)
		elseif moved then
			fail(where, "the stage moved although ReduceMotion is set")
		end
	end
end

-- 7. Act I story data and the parchment dialogue scroll.
phase("story")
do
	local where = "story data"
	local shared = METHODS.FindFirstChild(METHODS.GetService(game, "ReplicatedStorage"), "Shared")
	local configModule = shared and METHODS.FindFirstChild(shared, "StorylineConfig")
	local config: any = nil
	asClient(function()
		config = requireModule(configModule)
	end)
	if not config then
		fail(where, "StorylineConfig could not be required")
	else
		local bossSprites: any = nil
		asClient(function()
			bossSprites = requireModule(METHODS.FindFirstChild(shared, "BossSprites"))
		end)
		local act = config.getAct(1)
		local chapters = {}
		for _, episode in config.Episodes do
			if episode.actNumber == 1 then
				table.insert(chapters, episode)
			end
		end
		if #chapters < 6 or #chapters > 8 then
			fail(where, `Act I has {#chapters} chapters, expected 6-8`)
		end
		local nextStage = act.firstStage
		for _, chapter in chapters do
			if chapter.firstStage ~= nextStage or chapter.lastStage < chapter.firstStage then
				fail(where, `chapter {chapter.id} does not continue from stage {nextStage}`)
			end
			nextStage = chapter.lastStage + 1
		end
		if nextStage ~= act.lastStage + 1 then
			fail(where, `Act I chapters cover stages up to {nextStage - 1}, expected {act.lastStage}`)
		end
		local function checkLine(source: string, line: any)
			if type(line.speaker) ~= "string" or line.speaker == "" or type(line.text) ~= "string" then
				fail(where, `{source}: line without a speaker or text`)
			elseif line.side ~= "ally" and line.side ~= "enemy" and line.side ~= "narrator" then
				fail(where, `{source}: bad side "{line.side}"`)
			elseif #line.text == 0 or #line.text > 150 then
				fail(where, `{source}: line of {#line.text} characters will not fit the scroll: {line.text}`)
			elseif
				line.portrait ~= nil
				and config.Portraits[line.portrait] == nil
				and not bossSprites.has(line.portrait)
			then
				fail(where, `{source}: unknown portrait key "{line.portrait}"`)
			end
		end
		for _, chapter in chapters do
			for _, line in chapter.opening do
				checkLine(chapter.id, line)
			end
		end
		for index = act.firstStage, act.lastStage do
			local stage = config.getStage(index)
			local source = `stage {index}`
			for _, line in stage.intro do
				checkLine(source, line)
			end
			checkLine(source, stage.victory)
			checkLine(source, stage.defeat)
			for _, line in stage.outro do
				checkLine(source, line)
			end
			if config.getVersusLine(stage).side ~= "ally" then
				fail(where, `{source}: no ally line for the VS card`)
			end
		end
		local bosses = { [4] = "zhao_kun", [6] = "tie_heng", [act.lastStage] = "bai_wuchen" }
		for index, id in bosses do
			if config.getStage(index).boss.id ~= id then
				fail(where, `stage {index} boss should be {id}, got {config.getStage(index).boss.id}`)
			end
		end
		local clue = ""
		for _, line in config.getStage(act.lastStage).outro do
			clue ..= line.text
		end
		if not string.find(clue, "Regent Long Zhenhai", 1, true) or not string.find(clue, "reborn", 1, true) then
			fail(where, "Act I must end on the Regent's hunt for the reborn dragon")
		end

		-- Act IV "Blood Lotus Rising": same stage count as Act III, gated behind it, a step up in power but not
		-- a wall, the rival at the bridge, a quiet Mei Lan memory before the finale, and the Regent's seal.
		where = "story act iv"
		local actThree, actFour = config.getAct(3), config.getAct(4)
		local techniquesModule: any = nil
		asClient(function()
			techniquesModule = requireModule(METHODS.FindFirstChild(shared, "Techniques"))
		end)
		if not actFour or config.Acts[4] ~= actFour then
			fail(where, "Act IV is not the fourth registered act")
		else
			local first, last = actFour.firstStage, actFour.lastStage
			if first ~= actThree.lastStage + 1 or last ~= 25 then
				fail(where, `Act IV covers stages {first}-{last} of {config.STAGE_COUNT}`)
			elseif last - first ~= actThree.lastStage - actThree.firstStage then
				fail(where, "Act IV does not have Act III's stage count")
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 4) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act IV opens before Act III's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act III does not open Act IV's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act IV stage opens before the one before it is cleared")
			elseif config.sanitize({ highestStage = 999 }).highestStage ~= config.STAGE_COUNT then
				fail(where, "saved progress is not clamped to the last stage")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { bl_ep4 = true } }).seenEpisodes.bl_ep4 ~= true
			then
				fail(where, "an Act IV episode cannot be marked seen")
			end
			local episodes = {}
			for _, episode in config.Episodes do
				if episode.actNumber == 4 then
					table.insert(episodes, episode)
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
				end
			end
			local nextStage = first
			for _, episode in episodes do
				if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
					fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
				end
				nextStage = episode.lastStage + 1
			end
			if nextStage ~= last + 1 then
				fail(where, `Act IV episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			-- The memory scene: the finale's own episode, spoken by Mei Lan and Tianyu only, with no boss in it.
			local memory = config.getEpisodeForStage(last)
			local meiLines = 0
			for _, line in memory.opening do
				if line.side == "enemy" then
					fail(where, "the Mei Lan memory scene has an enemy speaker")
				elseif line.portrait == "mei_lan" then
					meiLines += 1
				end
			end
			if memory.firstStage ~= last or meiLines < 3 then
				fail(where, `the finale does not open on a Mei Lan memory ({meiLines} lines of hers)`)
			end
			for index = actThree.firstStage, actThree.lastStage do
				local power = config.recommendedPower(index)
				table.insert(
					measurements,
					string.format("%-34s rec. power %d", `{where}: Act III stage {index}`, power)
				)
			end
			local previousPower = config.recommendedPower(first - 1)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act III's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act III`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act III`)
				end
				-- Each stage asks for more power than the last, by no more than Act III's steepest step.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > 1.35 then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			local freeUnits = 0
			for index = first, last do
				local shards = config.getStage(index).rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" then
						fail(where, `stage {index} grants {shards.heroId}, which is unknown or top rarity`)
					end
				end
			end
			if freeUnits > 1 then
				fail(where, `Act IV grants {freeUnits} free units, at most one is allowed`)
			end
			if config.getStage(first + 2).boss.id ~= "bai_wuchen" then
				fail(where, "the mid-act rival duel is not Bai Wuchen's")
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= "matriarch_yin_furong" then
				fail(where, `the Act IV finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the Matriarch's technique is not a two-turn telegraph")
			end
			local cliffhanger = ""
			for _, line in config.getStage(last).outro do
				cliffhanger ..= line.text
			end
			if not string.find(cliffhanger, "seal", 1, true) or not string.find(cliffhanger, "Regent", 1, true) then
				fail(where, "Act IV must end on the Regent's seal")
			end
		end

		-- Act V "The Regent's Seal": gated behind Act IV. The palace gate and Mei Lan's tally, the
		-- rival's duel-then-truce, the Lotus under the Regent's seal with a two-turn telegraph, a second Mei Lan
		-- memory, and the sworn blade's two-form finale that ends on the Regent himself.
		where = "story act v"
		local actFive = config.getAct(5)
		if not actFour or not actFive or config.Acts[5] ~= actFive then
			fail(where, "Act V is not the fifth registered act")
		else
			local first, last = actFive.firstStage, actFive.lastStage
			if first ~= actFour.lastStage + 1 or first ~= 26 or last ~= 30 then
				fail(where, `Act V covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 5) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act V opens before Act IV's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act IV does not open Act V's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act V stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { rs_ep4 = true } }).seenEpisodes.rs_ep4 ~= true
			then
				fail(where, "an Act V episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 5 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act V episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			-- Memory episode #2, the night of the betrayal: stage 29's own episode, Mei Lan and Tianyu only.
			local memory = config.getEpisodeForStage(first + 3)
			local meiLines = 0
			for _, line in memory.opening do
				if line.side == "enemy" then
					fail(where, "the betrayal memory has an enemy speaker")
				elseif line.portrait == "mei_lan" then
					meiLines += 1
				end
			end
			if memory.firstStage ~= first + 3 or memory.lastStage ~= first + 3 or meiLines < 3 then
				fail(where, `stage {first + 3} does not open on a Mei Lan memory ({meiLines} lines of hers)`)
			end
			-- Stage 26: Mei Lan recognises her token.
			local tokenScene = false
			for _, line in config.getStage(first).intro do
				if line.portrait == "mei_lan" and string.find(line.text, "tally", 1, true) then
					tokenScene = true
				end
			end
			if not tokenScene then
				fail(where, `Mei Lan does not recognise the tally in stage {first}`)
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act IV's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act IV`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act IV`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > 1.35 then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act V grants {freeUnits} free units, at most one is allowed`)
			end
			if config.getStage(first + 1).boss.id ~= "bai_wuchen" then
				fail(where, "the duel-then-truce stage is not Bai Wuchen's")
			end
			local truce = ""
			for _, line in config.getStage(first + 1).outro do
				truce ..= line.text
			end
			if not string.find(truce, "truce", 1, true) then
				fail(where, "Bai Wuchen's duel does not end in a truce")
			end
			local remnant = config.getStage(first + 2).boss
			local reveal = techniquesModule.ByBoss[remnant.id]
			if remnant.faction ~= "blood" or not reveal or reveal.chargeTurns ~= 2 then
				fail(where, `{remnant.id} is not a Blood Lotus remnant with a two-turn telegraph`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= "sworn_blade_gu_canghai" then
				fail(where, `the Act V finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the sworn blade's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			local cliffhanger = ""
			for _, line in config.getStage(last).outro do
				cliffhanger ..= line.text
			end
			if not string.find(cliffhanger, "Seal", 1, true) or not string.find(cliffhanger, "Nephew", 1, true) then
				fail(where, "Act V must end on the opened seal and the Regent's own voice")
			end
		end

		-- Act VI "Bells Over the Azure Throne": gated behind Act V. Wei's old Guard on the vault
		-- stair, Bai Wuchen's arrangement, the decree carried through the fire by Lin Mei, a third Mei Lan
		-- memory, and the Regent's two-form finale that ends on the letter from beyond the Nine Passes.
		where = "story act vi"
		local actSix = config.getAct(6)
		if not actFive or not actSix or config.Acts[6] ~= actSix then
			fail(where, "Act VI is not the sixth registered act")
		else
			local first, last = actSix.firstStage, actSix.lastStage
			if first ~= actFive.lastStage + 1 or first ~= 31 or last ~= 35 then
				fail(where, `Act VI covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 6) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act VI opens before Act V's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act V does not open Act VI's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act VI stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { bz_ep4 = true } }).seenEpisodes.bz_ep4 ~= true
			then
				fail(where, "an Act VI episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 6 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act VI episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			-- Memory episode #3: stage 34's own episode, Mei Lan and Tianyu only, and she is only ever a memory.
			local memory = config.getEpisodeForStage(first + 3)
			local meiLines = 0
			for _, line in memory.opening do
				if line.side == "enemy" then
					fail(where, "the bell memory has an enemy speaker")
				elseif line.portrait == "mei_lan" then
					meiLines += 1
				end
			end
			if memory.firstStage ~= first + 3 or memory.lastStage ~= first + 3 or meiLines < 3 then
				fail(where, `stage {first + 3} does not open on a Mei Lan memory ({meiLines} lines of hers)`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 6 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "mei_lan" and line.speaker ~= "Mei Lan · a memory" then
					fail(where, `Mei Lan speaks as "{line.speaker}", not as a memory`)
				end
			end)
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			if not said(first, "captain_han_lie", "decree") then
				fail(where, `Han Lie and the old Guard do not hold stage {first}`)
			elseif not said(first + 1, "bai_wuchen", "arrangement") then
				fail(where, `Bai Wuchen does not keep it an arrangement in stage {first + 1}`)
			elseif not said(first + 2, "lin_mei", "read aloud") then
				fail(where, `Lin Mei does not carry the decree in stage {first + 2}`)
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act V's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act V`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act V`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > 1.35 then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act VI grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= "regent_long_zhenhai" then
				fail(where, `the Act VI finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the Regent's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if not said(last, nil, "Tried, not crowned") or not said(last, nil, "Nine Passes") then
				fail(where, "Act VI must end on the trial and the letter from beyond the Nine Passes")
			end
		end

		-- Act VII "The Crane Beyond the Passes": gated behind Act VI. The Warden's crane-sealed
		-- orders, Bai Wuchen's arrangement, Elder Shen and the Regent's teacher, a fourth Mei Lan memory, and
		-- the Astronomer's two-form finale that ends on the black lotus and the answering bell.
		where = "story act vii"
		local actSeven = config.getAct(7)
		if not actSix or not actSeven or config.Acts[7] ~= actSeven then
			fail(where, "Act VII is not the seventh registered act")
		else
			local first, last = actSeven.firstStage, actSeven.lastStage
			if first ~= actSix.lastStage + 1 or first ~= 36 or last ~= 40 then
				fail(where, `Act VII covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 7) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act VII opens before Act VI's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act VI does not open Act VII's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act VII stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { cp_ep4 = true } }).seenEpisodes.cp_ep4 ~= true
			then
				fail(where, "an Act VII episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 7 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act VII episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			-- Memory episode #4: stage 39's own episode, Mei Lan and Tianyu only, and she is only ever a memory.
			local memory = config.getEpisodeForStage(first + 3)
			local meiLines = 0
			for _, line in memory.opening do
				if line.side == "enemy" then
					fail(where, "the map memory has an enemy speaker")
				elseif line.portrait == "mei_lan" then
					meiLines += 1
				end
			end
			if memory.firstStage ~= first + 3 or memory.lastStage ~= first + 3 or meiLines < 3 then
				fail(where, `stage {first + 3} does not open on a Mei Lan memory ({meiLines} lines of hers)`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 7 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "mei_lan" and line.speaker ~= "Mei Lan · a memory" then
					fail(where, `Mei Lan speaks as "{line.speaker}", not as a memory`)
				end
			end)
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			if not said(first, "warden_huo_tieshan", "crane seal") then
				fail(where, `the Warden does not take his orders under a crane seal in stage {first}`)
			elseif not said(first + 1, "bai_wuchen", "arrangement") then
				fail(where, `Bai Wuchen does not keep it an arrangement in stage {first + 1}`)
			elseif not said(first + 2, "elder_shen", "Hilt first") then
				fail(where, `Elder Shen does not answer the Regent's teacher in stage {first + 2}`)
			end
			-- The Regent is in his cell: one short scene, in the first episode's opening and nowhere else.
			local regentLines, regentElsewhere = 0, 0
			for _, episode in config.Episodes do
				if episode.actNumber == 7 then
					for _, line in episode.opening do
						if line.portrait == "regent_long_zhenhai" then
							if episode.firstStage == first then
								regentLines += 1
							else
								regentElsewhere += 1
							end
						end
					end
				end
			end
			for index = first, last do
				if said(index, "regent_long_zhenhai", "") then
					regentElsewhere += 1
				end
			end
			if regentLines < 1 or regentLines > 3 or regentElsewhere > 0 then
				fail(where, `the Regent has {regentLines} lines in his cell and {regentElsewhere} scenes outside it`)
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act VI's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act V`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act V`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > 1.35 then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act VII grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= "astronomer_ximen_guhe" then
				fail(where, `the Act VII finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the Astronomer's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if not said(last, "astronomer_ximen_guhe", "Black, not red") or not said(last, nil, "rings once") then
				fail(where, "Act VII must end on the black lotus and the bell that answers")
			end
		end

		-- Act VIII "The Root Beneath the Mountains": gated behind Act VII. The root's tenants at
		-- Saltdeep, Bai Wuchen's failed buy-back, the pledge Lin Mei carries, a fifth Mei Lan memory, and the
		-- Steward's two-form finale that ends on the stair only a dead prince can walk.
		where = "story act viii"
		local actEight = config.getAct(8)
		if not actSeven or not actEight or config.Acts[8] ~= actEight then
			fail(where, "Act VIII is not the eighth registered act")
		else
			local first, last = actEight.firstStage, actEight.lastStage
			if first ~= actSeven.lastStage + 1 or first ~= 41 or last ~= 45 then
				fail(where, `Act VIII covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 8) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act VIII opens before Act VII's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act VII does not open Act VIII's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act VIII stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { rt_ep4 = true } }).seenEpisodes.rt_ep4 ~= true
			then
				fail(where, "an Act VIII episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 8 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act VIII episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			-- Memory episode #5: stage 44's own episode, Mei Lan and Tianyu only, and she is only ever a memory.
			local memory = config.getEpisodeForStage(first + 3)
			local meiLines = 0
			for _, line in memory.opening do
				if line.side == "enemy" then
					fail(where, "the purse memory has an enemy speaker")
				elseif line.portrait == "mei_lan" then
					meiLines += 1
				end
			end
			if memory.firstStage ~= first + 3 or memory.lastStage ~= first + 3 or meiLines < 3 then
				fail(where, `stage {first + 3} does not open on a Mei Lan memory ({meiLines} lines of hers)`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 8 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "mei_lan" and line.speaker ~= "Mei Lan · a memory" then
					fail(where, `Mei Lan speaks as "{line.speaker}", not as a memory`)
				end
			end)
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			if not said(first, "reeve_ge_laosan", "Tenants") then
				fail(where, `the Hermitage's servants are not the root's tenants in stage {first}`)
			elseif not said(first + 1, "bai_wuchen", "arrangement") then
				fail(where, `Bai Wuchen does not keep it an arrangement in stage {first + 1}`)
			elseif not said(first + 1, "registrar_mu_shouzhuo", "principal") then
				fail(where, `Bai Wuchen's buy-back does not go wrong in stage {first + 1}`)
			elseif not said(first + 2, "lin_mei", "carry") then
				fail(where, `Lin Mei does not carry the pledge out of the vault in stage {first + 2}`)
			end
			-- The Regent stays in his cell, off stage, and the root is spoken for but never speaks.
			eachLine(function(line)
				if type(line) == "table" and (line.portrait == "regent_long_zhenhai" or line.speaker == "The Root") then
					fail(where, `{line.speaker} has a line in Act VIII`)
				end
			end)
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act VII's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act V`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act V`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > 1.35 then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act VIII grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= "steward_gui_yuan" then
				fail(where, `the Act VIII finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the Steward's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if not said(last, "steward_gui_yuan", "first voice") or not said(last, nil, "rings again") then
				fail(where, "Act VIII must end on the stair only he can walk and the bell below")
			end
		end

		-- Act IX "The Stair the Living Cannot Descend": gated behind Act VIII. The cup he never
		-- drank, the held entry, the feast from behind the screen, a sixth Mei Lan memory and what her pledge
		-- cost, and the First Emperor's two-form finale that ends on the deed and a bell with no tongue.
		where = "story act ix"
		local actNine = config.getAct(9)
		if not actEight or not actNine or config.Acts[9] ~= actNine then
			fail(where, "Act IX is not the ninth registered act")
		else
			local first, last = actNine.firstStage, actNine.lastStage
			if first ~= actEight.lastStage + 1 or first ~= 46 or last ~= 50 then
				fail(where, `Act IX covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 9) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act IX opens before Act VIII's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act VIII does not open Act IX's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act IX stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { ds_ep4 = true } }).seenEpisodes.ds_ep4 ~= true
			then
				fail(where, "an Act IX episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 9 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act IX episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			-- Memory episode #6: stage 49's own episode, Mei Lan and Tianyu only, and she is only ever a memory.
			local memory = config.getEpisodeForStage(first + 3)
			local meiLines = 0
			for _, line in memory.opening do
				if line.side == "enemy" then
					fail(where, "the night-post memory has an enemy speaker")
				elseif line.portrait == "mei_lan" then
					meiLines += 1
				end
			end
			if memory.firstStage ~= first + 3 or memory.lastStage ~= first + 3 or meiLines < 3 then
				fail(where, `stage {first + 3} does not open on a Mei Lan memory ({meiLines} lines of hers)`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 9 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "mei_lan" and line.speaker ~= "Mei Lan · a memory" then
					fail(where, `Mei Lan speaks as "{line.speaker}", not as a memory`)
				end
			end)
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			if not said(first, "granny_meng", "cup came back full") then
				fail(where, `Granny Meng has not kept his cup in stage {first}`)
			elseif not said(first + 1, "magistrate_cui_heng", "held") then
				fail(where, `the Magistrate's book has no held entry in stage {first + 1}`)
			elseif not said(first + 1, "bai_wuchen", "loose clause") then
				fail(where, `Bai Wuchen is not playing his own game in stage {first + 1}`)
			elseif not said(first + 2, "sixth_blade_qiu", "walks back in") then
				fail(where, `the betrayal night is not shown from the other side in stage {first + 2}`)
			elseif not said(first + 3, "the_entered_prince", "Her turn") then
				fail(where, `stage {first + 3} does not say what Mei Lan's pledge cost`)
			elseif said(first + 3, nil, "deed") then
				fail(where, `stage {first + 3} gives away what the first Emperor left`)
			end
			-- The Regent is only an echo of the feast, and the root is spoken of but never speaks.
			local echoes = 0
			eachLine(function(line)
				if type(line) ~= "table" then
					return
				end
				if line.portrait == "regent_long_zhenhai" then
					echoes += 1
					if line.speaker ~= "Long Zhenhai · an echo" then
						fail(where, `the Regent speaks as "{line.speaker}", not as an echo`)
					end
				elseif line.speaker == "The Root" then
					fail(where, "the root has a line in Act IX")
				end
			end)
			if echoes > 2 then
				fail(where, `the Regent's echo has {echoes} lines, at most two are allowed`)
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act VIII's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act VIII`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act VIII`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap; the finale by no more than x1.30.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > (if index == last then 1.30 else 1.35) then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act IX grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= "first_emperor_long_taizu" then
				fail(where, `the Act IX finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the First Emperor's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if not said(last, "first_emperor_long_taizu", "deed") or not said(last, nil, "no tongue") then
				fail(where, "Act IX must end on the deed and the bell with no tongue")
			end
		end

		-- Act X "The Tongue of the Bell": gated behind Act IX. The hunt for the woman in guard's
		-- boots, the Blood Lotus and the Regent reframed, a seventh Mei Lan memory and then Mei Lan herself,
		-- Bai Wuchen's testimony as witness, and the Azure Dragon's two-form finale that opens onto four realms.
		where = "story act x"
		local actTen = config.getAct(10)
		if not actNine or not actTen or config.Acts[10] ~= actTen then
			fail(where, "Act X is not the tenth registered act")
		else
			local first, last = actTen.firstStage, actTen.lastStage
			if first ~= actNine.lastStage + 1 or first ~= 51 or last ~= 55 then
				fail(where, `Act X covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 10) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act X opens before Act IX's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act IX does not open Act X's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act X stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { tb_ep4 = true } }).seenEpisodes.tb_ep4 ~= true
			then
				fail(where, "an Act X episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 10 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act X episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			-- Memory episode #7: stage 54's own episode, Mei Lan and Tianyu only, and she is only ever a memory.
			local memory = config.getEpisodeForStage(first + 3)
			local meiLines = 0
			for _, line in memory.opening do
				if line.side == "enemy" then
					fail(where, "the first-order memory has an enemy speaker")
				elseif line.portrait == "mei_lan" then
					meiLines += 1
				end
			end
			if memory.firstStage ~= first + 3 or memory.lastStage ~= first + 3 or meiLines < 3 then
				fail(where, `stage {first + 3} does not open on a Mei Lan memory ({meiLines} lines of hers)`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 10 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			-- Mei Lan is a memory until the helmet comes off in stage 54's outro; after that she is herself.
			eachLine(function(line)
				if type(line) ~= "table" or line.portrait ~= "mei_lan" then
					return
				end
				if line.speaker ~= "Mei Lan · a memory" and line.speaker ~= "Mei Lan" then
					fail(where, `Mei Lan speaks as "{line.speaker}"`)
				end
			end)
			local function aliveLines(lines: { any }): number
				local count = 0
				for _, line in lines do
					if type(line) == "table" and line.portrait == "mei_lan" and line.speaker == "Mei Lan" then
						count += 1
					end
				end
				return count
			end
			for _, episode in config.Episodes do
				if episode.actNumber == 10 and aliveLines(episode.opening) > 0 then
					fail(where, `Mei Lan speaks as herself in the opening of {episode.id}`)
				end
			end
			for index = first, last do
				local stage = config.getStage(index)
				local early = aliveLines(stage.intro) + aliveLines({ stage.victory })
				if index < first + 3 then
					early += aliveLines(stage.outro)
				end
				if early > 0 then
					fail(where, `Mei Lan speaks as herself in stage {index}, before the helmet comes off`)
				end
			end
			if aliveLines(config.getStage(first + 3).outro) < 1 or aliveLines(config.getStage(last).outro) < 1 then
				fail(where, "Mei Lan does not speak as herself after the Bell Court and in the finale")
			end
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			if not said(first, "reeve_ge_laosan", "post is covered") then
				fail(where, `the hunt for the woman in guard's boots does not start in stage {first}`)
			elseif not said(first + 1, "abbess_chi_lian", "collection agency") then
				fail(where, `the Blood Lotus is not reframed in stage {first + 1}`)
			elseif not said(first + 1, "abbess_chi_lian", "brush") then
				fail(where, `the Regent is not reframed in stage {first + 1}`)
			elseif not said(first + 2, "regent_long_zhenhai", "chair that was never ours") then
				fail(where, `the Regent does not answer for it in stage {first + 2}`)
			elseif not said(first + 3, "guard_at_the_last_post", "loan") then
				fail(where, `the Guard does not say why she hid the bell's tongue in stage {first + 3}`)
			elseif not said(last, "bai_wuchen", "witness of record") then
				fail(where, `Bai Wuchen's signature is not paid off in stage {last}`)
			end
			-- The Regent has one stage: the cells, where he is defended and not collected.
			local regentStage = config.getStage(first + 2)
			local regentLines = 0
			for _, line in regentStage.intro do
				if line.portrait == "regent_long_zhenhai" then
					regentLines += 1
				end
			end
			for index = first, last do
				if index ~= first + 2 and said(index, "regent_long_zhenhai", "") then
					fail(where, `the Regent has a line in stage {index}`)
				end
			end
			for _, episode in config.Episodes do
				if episode.actNumber == 10 and episode.firstStage ~= first + 2 then
					for _, line in episode.opening do
						if line.portrait == "regent_long_zhenhai" then
							fail(where, `the Regent has a line in the opening of {episode.id}`)
						end
					end
				end
			end
			if regentLines < 1 then
				fail(where, `the Regent is not in the cells in stage {first + 2}`)
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act IX's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act IX`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act IX`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap; the finale by no more than x1.30.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > (if index == last then 1.30 else 1.35) then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act X grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= "azure_dragon_landlord" then
				fail(where, `the Act X finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the Azure Dragon's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if not said(last, "azure_dragon_landlord", "four of us") or not said(last, nil, "vacancy") then
				fail(where, "Act X must end on the other three landlords and the vacancy")
			end
		end

		-- Act XI "A Bid in Vermilion": gated behind Act X. The Vermilion envoy's offer, Mei Lan
		-- present in person and without a shadow, what "no debt" costs, Bai Wuchen's fear and his standing as
		-- witness, the Regent's one short scene, and a two-form finale that ends pointing west.
		where = "story act xi"
		local actEleven = config.getAct(11)
		if not actTen or not actEleven or config.Acts[11] ~= actEleven then
			fail(where, "Act XI is not the eleventh registered act")
		else
			local first, last = actEleven.firstStage, actEleven.lastStage
			if first ~= actTen.lastStage + 1 or first ~= 56 or last ~= 60 then
				fail(where, `Act XI covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 11) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act XI opens before Act X's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act X does not open Act XI's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act XI stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { vb_ep4 = true } }).seenEpisodes.vb_ep4 ~= true
			then
				fail(where, "an Act XI episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 11 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act XI episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 11 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			-- Mei Lan is present in person: never a memory again, and she has a line in every stage.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "mei_lan" and line.speaker ~= "Mei Lan" then
					fail(where, `Mei Lan speaks as "{line.speaker}"`)
				end
			end)
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			for index = first, last do
				if not said(index, "mei_lan", "") then
					fail(where, `Mei Lan has no line in stage {index}`)
				end
			end
			local function opens(index: number, portrait: string, needle: string): number
				local count = 0
				for _, line in config.getEpisodeForStage(index).opening do
					if
						(line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						count += 1
					end
				end
				return count
			end
			local envoy = "vermilion_envoy_dan_zhu"
			if opens(first, envoy, "about the vacancy") < 1 or not said(first, envoy, "no debt") then
				fail(where, `the Vermilion envoy does not make her offer in stage {first}`)
			elseif not said(first, envoy, "the ground has not noticed") then
				fail(where, `the envoy does not see that Mei Lan casts no shadow in stage {first}`)
			elseif opens(first + 1, "tang_gang", "paid in advance") < 1 then
				fail(where, `Tang Gang does not say what "no debt" costs in stage {first + 1}`)
			elseif not said(first + 2, "bai_wuchen", "I cannot be clever") then
				fail(where, `Bai Wuchen has no moment of real fear in stage {first + 2}`)
			elseif not said(first + 2, "bai_wuchen", "attested") then
				fail(where, `Bai Wuchen does not use his standing as witness in stage {first + 2}`)
			elseif opens(first + 3, envoy, "a shadow") < 1 then
				fail(where, `the envoy does not offer to write Mei Lan back into the books in stage {first + 3}`)
			elseif not said(first + 3, "mei_lan", "I spent what was mine") then
				fail(where, `Mei Lan does not refuse the Red Register herself in stage {first + 3}`)
			end
			-- The Regent has one short scene: the opening of stage 59's episode, and no line in any stage.
			local regentLines = 0
			for index = first, last do
				if said(index, "regent_long_zhenhai", "") then
					fail(where, `the Regent has a line in stage {index}`)
				end
				local count = opens(index, "regent_long_zhenhai", "")
				if index ~= first + 3 and count > 0 then
					fail(where, `the Regent has a line in the opening of stage {index}'s episode`)
				end
				regentLines += count
			end
			if regentLines < 1 or regentLines > 3 then
				fail(where, `the Regent has {regentLines} lines, expected one short scene`)
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act X's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act X`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act X`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap; the finale by no more than x1.30.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > (if index == last then 1.30 else 1.35) then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act XI grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= "vermilion_envoy_dan_zhu" then
				fail(where, `the Act XI finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the Vermilion envoy's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if not said(last, envoy, "White Tiger") or not said(last, nil, "points west") then
				fail(where, "Act XI must end on the White Tiger and the shadow that points west")
			end
		end

		-- Act XII "What Steel Remembers": gated behind Act XI. The White Tiger's notice, weapons
		-- that hesitate, Bai Wuchen picking a side, Mei Lan keeping her shadow and paying for it, the Regent's
		-- one short scene, and a two-form finale that ends on the Black Tortoise.
		where = "story act xii"
		local actTwelve = config.getAct(12)
		if not actEleven or not actTwelve or config.Acts[12] ~= actTwelve then
			fail(where, "Act XII is not the twelfth registered act")
		else
			local first, last = actTwelve.firstStage, actTwelve.lastStage
			if first ~= actEleven.lastStage + 1 or first ~= 61 or last ~= 65 then
				fail(where, `Act XII covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 12) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act XII opens before Act XI's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act XI does not open Act XII's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act XII stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { wt_ep4 = true } }).seenEpisodes.wt_ep4 ~= true
			then
				fail(where, "an Act XII episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 12 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act XII episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 12 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			-- Mei Lan is present in person: never a memory again, and she has a line in every stage.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "mei_lan" and line.speaker ~= "Mei Lan" then
					fail(where, `Mei Lan speaks as "{line.speaker}"`)
				end
			end)
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			for index = first, last do
				if not said(index, "mei_lan", "") then
					fail(where, `Mei Lan has no line in stage {index}`)
				end
			end
			local function opens(index: number, portrait: string, needle: string): number
				local count = 0
				for _, line in config.getEpisodeForStage(index).opening do
					if
						(line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						count += 1
					end
				end
				return count
			end
			local marshal = "white_tiger_marshal_geng"
			if opens(first, "bai_wuchen", "No reply is invited") < 1 then
				fail(where, `the White Tiger's notice of possession is not read in stage {first}`)
			elseif not said(first, "general_wei", "I do not think I can use it") then
				fail(where, `the allies' weapons do not hesitate in stage {first}`)
			elseif not said(first, "mei_lan", "I can be found now") then
				fail(where, `Mei Lan does not say what the shadow costs her in stage {first}`)
			elseif
				opens(first + 1, "zhang_qing", "ash wood") < 1 or not said(first + 1, nil, "The edge is toward her")
			then
				fail(where, `the city's steel does not turn on its owners in stage {first + 1}`)
			elseif not said(first + 2, "bai_wuchen", "The witness has picked a side") then
				fail(where, `Bai Wuchen does not take his turn in stage {first + 2}`)
			elseif not said(first + 3, "mei_lan", "I am keeping it") or not said(first + 3, "mei_lan", "I bleed") then
				fail(where, `Mei Lan does not keep her shadow and pay for it in stage {first + 3}`)
			end
			-- The Regent has one short scene: the opening of stage 64's episode, and no line in any stage.
			local regentLines = 0
			for index = first, last do
				if said(index, "regent_long_zhenhai", "") then
					fail(where, `the Regent has a line in stage {index}`)
				end
				local count = opens(index, "regent_long_zhenhai", "")
				if index ~= first + 3 and count > 0 then
					fail(where, `the Regent has a line in the opening of stage {index}'s episode`)
				end
				regentLines += count
			end
			if regentLines < 1 or regentLines > 3 then
				fail(where, `the Regent has {regentLines} lines, expected one short scene`)
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act XI's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act XI`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act XI`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap; the finale by no more than x1.30.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > (if index == last then 1.30 else 1.35) then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act XII grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= marshal then
				fail(where, `the Act XII finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the Marshal's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if not said(last, marshal, "Black Tortoise") or not said(last, nil, "forty paces north") then
				fail(where, "Act XII must end on the Black Tortoise and the city that has moved")
			end
		end

		-- Act XIII "The Ground That Walks": gated behind Act XII. The ground walking, Mei Lan's
		-- shadow pointing down, Bai Wuchen testifying blind, the choice to let the Tortoise go, the Regent's one
		-- short scene, and a two-form finale that ends on who called the landlords.
		where = "story act xiii"
		local actThirteen = config.getAct(13)
		if not actTwelve or not actThirteen or config.Acts[13] ~= actThirteen then
			fail(where, "Act XIII is not the thirteenth registered act")
		else
			local first, last = actThirteen.firstStage, actThirteen.lastStage
			if first ~= actTwelve.lastStage + 1 or first ~= 66 or last ~= 70 then
				fail(where, `Act XIII covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 13) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act XIII opens before Act XII's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act XII does not open Act XIII's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act XIII stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { bt_ep4 = true } }).seenEpisodes.bt_ep4 ~= true
			then
				fail(where, "an Act XIII episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 13 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act XIII episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 13 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			-- Mei Lan is present in person: never a memory again, and she has a line in every stage.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "mei_lan" and line.speaker ~= "Mei Lan" then
					fail(where, `Mei Lan speaks as "{line.speaker}"`)
				end
			end)
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			for index = first, last do
				if not said(index, "mei_lan", "") then
					fail(where, `Mei Lan has no line in stage {index}`)
				end
			end
			local function opens(index: number, portrait: string, needle: string): number
				local count = 0
				for _, line in config.getEpisodeForStage(index).opening do
					if
						(line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						count += 1
					end
				end
				return count
			end
			local pillar = "black_tortoise_pillar_xuan_ming"
			if
				opens(first, "general_wei", "Fifty-two this morning") < 1 or not said(first, nil, "It was your floor")
			then
				fail(where, `the ground does not start walking in stage {first}`)
			elseif
				opens(first, "mei_lan", "It is being left behind") < 1
				or not said(first, "mei_lan", "I weigh something")
			then
				fail(where, `Mei Lan's shadow does not point down in stage {first}`)
			elseif opens(first, "bai_wuchen", "Unfounded") < 1 then
				fail(where, `Bai Wuchen does not tie the blindfold back on in stage {first}`)
			elseif opens(first + 1, "bai_song", "I had a gate") < 1 then
				fail(where, `Bai Song does not join in stage {first + 1}`)
			elseif not said(first + 2, "bai_wuchen", "Under the witness") then
				fail(where, `Bai Wuchen does not testify without sight in stage {first + 2}`)
			elseif opens(first + 3, "lady_teng_the_coil", "let nothing move again") < 1 then
				fail(where, `the Tortoise's terms for staying are not offered in stage {first + 3}`)
			elseif not said(first + 3, "mei_lan", "I held still for sixteen years") then
				fail(where, `Mei Lan does not speak to the choice in stage {first + 3}`)
			elseif not said(first + 3, "ah_yu", "let it go") then
				fail(where, `Ah Yu does not make the choice in stage {first + 3}`)
			end
			-- The Regent has one short scene: the opening of stage 69's episode, and no line in any stage.
			local regentLines = 0
			for index = first, last do
				if said(index, "regent_long_zhenhai", "") then
					fail(where, `the Regent has a line in stage {index}`)
				end
				local count = opens(index, "regent_long_zhenhai", "")
				if index ~= first + 3 and count > 0 then
					fail(where, `the Regent has a line in the opening of stage {index}'s episode`)
				end
				regentLines += count
			end
			if regentLines < 1 or regentLines > 3 then
				fail(where, `the Regent has {regentLines} lines, expected one short scene`)
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act XII's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act XII`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act XII`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap; the finale by no more than x1.30.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > (if index == last then 1.30 else 1.35) then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act XIII grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= pillar then
				fail(where, `the Act XIII finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the Pillar's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if not said(last, pillar, "We were called") or not said(last, "ah_yu", "This is my hand") then
				fail(where, "Act XIII must end on who called the landlords")
			end
		end

		-- Act XIV "The Hammer Falls": gated behind Act XIII. Why the summonses were written, the
		-- Blood Lotus as auctioneer and sealed bidder, Bai Wuchen's ruling, Mei Lan's night log, the Regent's
		-- one short scene, and a two-form finale that ends on the name being heard below.
		where = "story act xiv"
		local actFourteen = config.getAct(14)
		if not actThirteen or not actFourteen or config.Acts[14] ~= actFourteen then
			fail(where, "Act XIV is not the fourteenth registered act")
		else
			local first, last = actFourteen.firstStage, actFourteen.lastStage
			if first ~= actThirteen.lastStage + 1 or first ~= 71 or last ~= 75 then
				fail(where, `Act XIV covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 14) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act XIV opens before Act XIII's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act XIII does not open Act XIV's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act XIV stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { hf_ep4 = true } }).seenEpisodes.hf_ep4 ~= true
			then
				fail(where, "an Act XIV episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 14 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act XIV episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 14 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			-- Mei Lan is present in person: never a memory again, and she has a line in every stage.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "mei_lan" and line.speaker ~= "Mei Lan" then
					fail(where, `Mei Lan speaks as "{line.speaker}"`)
				end
			end)
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			for index = first, last do
				if not said(index, "mei_lan", "") then
					fail(where, `Mei Lan has no line in stage {index}`)
				end
			end
			local function opens(index: number, portrait: string, needle: string): number
				local count = 0
				for _, line in config.getEpisodeForStage(index).opening do
					if
						(line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						count += 1
					end
				end
				return count
			end
			local auctioneer = "lotus_auctioneer_hong_lian"
			if not said(first, "ah_yu", "if nobody is a Long, nobody is owed") then
				fail(where, `why the summonses were written is not answered in stage {first}`)
			elseif not said(first, "crier_hong_luo", "We only hold the hammer") then
				fail(where, `the Blood Lotus does not surface as the auctioneer in stage {first}`)
			elseif not said(first + 1, "mei_lan", "I will not be put on a table") then
				fail(where, `the deposit is not refused in stage {first + 1}`)
			elseif opens(first + 1, "elder_yun", "Never bid against yourself") < 1 then
				fail(where, `Elder Yun does not join in stage {first + 1}`)
			elseif
				not said(first + 2, "bai_wuchen", "The hand binds") or not said(first + 2, "bai_wuchen", "So ruled")
			then
				fail(where, `Bai Wuchen does not rule on the dead hand in stage {first + 2}`)
			elseif
				not said(first + 3, "mei_lan", "So I posted them") or not said(first + 3, "mei_lan", "He read my line")
			then
				fail(where, `Mei Lan does not tell why she posted the summonses in stage {first + 3}`)
			elseif not said(first + 3, "ah_yu", "He poured") then
				fail(where, `the betrayal is excused, or Ah Yu does not answer, in stage {first + 3}`)
			elseif not said(last, "ah_yu", "To the occupants") or not said(last, "bai_wuchen", "It is a sale") then
				fail(where, `Ah Yu does not outbid his first-life will in stage {last}`)
			elseif opens(last, auctioneer, "The house bids") < 1 then
				fail(where, `the Blood Lotus is not the sealed bidder in stage {last}`)
			end
			-- The Regent has one short scene: the opening of stage 74's episode, and no line in any stage.
			local regentLines = 0
			for index = first, last do
				if said(index, "regent_long_zhenhai", "") then
					fail(where, `the Regent has a line in stage {index}`)
				end
				local count = opens(index, "regent_long_zhenhai", "")
				if index ~= first + 3 and count > 0 then
					fail(where, `the Regent has a line in the opening of stage {index}'s episode`)
				end
				regentLines += count
			end
			if regentLines < 1 or regentLines > 3 then
				fail(where, `the Regent has {regentLines} lines, expected one short scene`)
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act XIII's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act XIII`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act XIII`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap; the finale by no more than x1.30.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > (if index == last then 1.30 else 1.35) then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act XIV grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= auctioneer then
				fail(where, `the Act XIV finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the Auctioneer's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if not said(last, auctioneer, "It was heard") or not said(last, "general_wei", "two bowls") then
				fail(where, "Act XIV must end on the name being heard below")
			end
		end

		-- Act XV "Two Bowls": gated behind Act XIV. The correction, who the second bowl is for, the
		-- second shadow, the Blood Lotus's petition, Bai Wuchen struck as a witness, Mei Lan's refusal, the
		-- Regent's one short scene, and a two-form finale that ends on the second bowl being gone.
		where = "story act xv"
		local actFifteen = config.getAct(15)
		if not actFourteen or not actFifteen or config.Acts[15] ~= actFifteen then
			fail(where, "Act XV is not the fifteenth registered act")
		else
			local first, last = actFifteen.firstStage, actFifteen.lastStage
			if first ~= actFourteen.lastStage + 1 or first ~= 76 or last ~= 80 then
				fail(where, `Act XV covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 15) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act XV opens before Act XIV's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act XIV does not open Act XV's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act XV stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { tb_ep4 = true } }).seenEpisodes.tb_ep4 ~= true
			then
				fail(where, "an Act XV episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 15 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act XV episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 15 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			-- Mei Lan is present in person: never a memory again, and she has a line in every stage.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "mei_lan" and line.speaker ~= "Mei Lan" then
					fail(where, `Mei Lan speaks as "{line.speaker}"`)
				end
			end)
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			for index = first, last do
				if not said(index, "mei_lan", "") then
					fail(where, `Mei Lan has no line in stage {index}`)
				end
			end
			local function opens(index: number, portrait: string, needle: string): number
				local count = 0
				for _, line in config.getEpisodeForStage(index).opening do
					if
						(line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						count += 1
					end
				end
				return count
			end
			local judge = "judge_lu_of_the_lower_bench"
			local entered = "the_entered_prince"
			if opens(first, "granny_meng", "A name was called and a dead man answered") < 1 then
				fail(where, `the correction is not put in stage {first}'s opening`)
			elseif not said(first, "granny_meng", "The second is hers") then
				fail(where, `who the second bowl is for is not told in stage {first}`)
			elseif not said(first, "mei_lan", "Not behind") then
				fail(where, `Mei Lan does not walk beside him in stage {first}`)
			elseif opens(first + 1, "xue_ying", "Which way") + opens(first + 1, "xue_ying", "which way") < 1 then
				fail(where, `Xue Ying does not join in stage {first + 1}`)
			elseif not said(first + 1, entered, "I answered") then
				fail(where, `the second shadow does not stand up in stage {first + 1}`)
			elseif not said(first + 1, "lotus_auctioneer_hong_lian", "the house will take the spare") then
				fail(where, `the Blood Lotus has no new angle in stage {first + 1}`)
			elseif
				not said(first + 2, "bai_wuchen", "Strike me") or not said(first + 2, "bai_wuchen", "Deposits go down")
			then
				fail(where, `Bai Wuchen's testimony does not cut against him in stage {first + 2}`)
			elseif not said(first + 3, "mei_lan", "I will carry it standing") then
				fail(where, `Mei Lan does not refuse the second bowl in stage {first + 3}`)
			elseif not said(first + 3, "ah_yu", "I do not get to choose it for you") then
				fail(where, `Ah Yu chooses for Mei Lan in stage {first + 3}`)
			elseif not said(last, entered, "let me go where a line goes") then
				fail(where, `the entry is not closed by the boy in stage {last}`)
			elseif not said(last, "mei_lan", "The name is gone") then
				fail(where, `the correction costs nothing in stage {last}`)
			end
			-- The Regent has one short scene: the opening of stage 79's episode, and no line in any stage.
			local regentLines = 0
			for index = first, last do
				if said(index, "regent_long_zhenhai", "") then
					fail(where, `the Regent has a line in stage {index}`)
				end
				local count = opens(index, "regent_long_zhenhai", "")
				if index ~= first + 3 and count > 0 then
					fail(where, `the Regent has a line in the opening of stage {index}'s episode`)
				end
				regentLines += count
			end
			if regentLines < 1 or regentLines > 3 then
				fail(where, `the Regent has {regentLines} lines, expected one short scene`)
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act XIV's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act XIV`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act XIV`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap; the finale by no more than x1.30.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > (if index == last then 1.30 else 1.35) then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act XV grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= judge then
				fail(where, `the Act XV finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the Judge's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if
				not said(last, nil, "where a full bowl stood") or not said(last, "general_wei", "whose city this is")
			then
				fail(where, "Act XV must end on the second bowl being gone")
			end
		end

		-- Act XVI "What the Well Forgets": gated behind Act XV. The Regent's one short scene, the
		-- soup as the reason he cannot be tried, the bowl in the wells, the price of Bai Wuchen's release, Ah Yu's
		-- decision, Mei Lan's log, the Mother of the Rooms, and a two-form finale that ends on the Mirror.
		where = "story act xvi"
		local actSixteen = config.getAct(16)
		if not actFifteen or not actSixteen or config.Acts[16] ~= actSixteen then
			fail(where, "Act XVI is not the sixteenth registered act")
		else
			local first, last = actSixteen.firstStage, actSixteen.lastStage
			if first ~= actFifteen.lastStage + 1 or first ~= 81 or last ~= 85 then
				fail(where, `Act XVI covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 16) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act XVI opens before Act XV's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act XV does not open Act XVI's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act XVI stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { wf_ep4 = true } }).seenEpisodes.wf_ep4 ~= true
			then
				fail(where, "an Act XVI episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 16 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act XVI episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 16 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			-- Mei Lan is present in person: never a memory again, and she has a line in every stage.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "mei_lan" and line.speaker ~= "Mei Lan" then
					fail(where, `Mei Lan speaks as "{line.speaker}"`)
				end
			end)
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			for index = first, last do
				if not said(index, "mei_lan", "") then
					fail(where, `Mei Lan has no line in stage {index}`)
				end
			end
			local function opens(index: number, portrait: string, needle: string): number
				local count = 0
				for _, line in config.getEpisodeForStage(index).opening do
					if
						(line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						count += 1
					end
				end
				return count
			end
			local mother = "mother_wu_you"
			if opens(first, "regent_long_zhenhai", "Whose city is this") < 1 then
				fail(where, `the Regent's forgetting is not shown in stage {first}'s opening`)
			elseif not said(first, "cupbearer_qing_he", "A man answers for what he holds") then
				fail(where, `the soup is not the reason he cannot be tried in stage {first}`)
			elseif opens(first + 1, "tang_lian", "Where are the other thirty-nine") < 1 then
				fail(where, `Tang Lian does not join in stage {first + 1}`)
			elseif not said(first + 1, "general_wei", "A vacant lot") then
				fail(where, `what the Blood Lotus wants with the bowl is not told in stage {first + 1}`)
			elseif not said(first + 2, "bai_wuchen", "you can never stand up in spring") then
				fail(where, `freeing Bai Wuchen costs nothing in stage {first + 2}`)
			elseif not said(first + 2, nil, "Ah Yu signs") or not said(first + 2, "bai_wuchen", "Counsel") then
				fail(where, `Bai Wuchen is not released in stage {first + 2}`)
			elseif not said(first + 3, "ah_yu", "That is the sentence") then
				fail(where, `Ah Yu does not decide what can reach the Regent in stage {first + 3}`)
			elseif not said(first + 3, "mei_lan", "It does not take ink") then
				fail(where, `Mei Lan does not write it down in stage {first + 3}`)
			elseif opens(last, mother, "You have been meeting my hands") < 1 then
				fail(where, `the Blood Lotus does not escalate to its head in stage {last}`)
			elseif not said(last, mother, "called for the accounts") then
				fail(where, `the Mother's reason is not told in stage {last}`)
			elseif not said(last, "mei_lan", "I carry things now") then
				fail(where, `Mei Lan does not take her bowl back in stage {last}`)
			end
			-- The Regent has one short scene: the opening of stage 81's episode, and no line in any stage.
			local regentLines = 0
			for index = first, last do
				if said(index, "regent_long_zhenhai", "") then
					fail(where, `the Regent has a line in stage {index}`)
				end
				local count = opens(index, "regent_long_zhenhai", "")
				if index ~= first and count > 0 then
					fail(where, `the Regent has a line in the opening of stage {index}'s episode`)
				end
				regentLines += count
			end
			if regentLines < 1 or regentLines > 3 then
				fail(where, `the Regent has {regentLines} lines, expected one short scene`)
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act XV's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act XV`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act XV`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap; the finale by no more than x1.30.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > (if index == last then 1.30 else 1.35) then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act XVI grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= mother then
				fail(where, `the Act XVI finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the Mother's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if
				not said(last, mother, "It is being uncovered")
				or not said(last, "general_wei", "not seeing their faces")
			then
				fail(where, "Act XVI must end on the Mirror being uncovered")
			end
		end

		-- Act XVII "The Mirror Terrace": gated behind Act XVI. The Mirror's use, the Mother and the
		-- Matriarch, the heir's own seal, Mei Lan's log, Bai Wuchen as counsel, Ah Yu never accusing, the
		-- Regent's one short scene and sentence, and a two-form finale that ends on the bench above.
		where = "story act xvii"
		local actSeventeen = config.getAct(17)
		if not actSixteen or not actSeventeen or config.Acts[17] ~= actSeventeen then
			fail(where, "Act XVII is not the seventeenth registered act")
		else
			local first, last = actSeventeen.firstStage, actSeventeen.lastStage
			if first ~= actSixteen.lastStage + 1 or first ~= 86 or last ~= 90 then
				fail(where, `Act XVII covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 17) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act XVII opens before Act XVI's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act XVI does not open Act XVII's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act XVII stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { mt_ep4 = true } }).seenEpisodes.mt_ep4 ~= true
			then
				fail(where, "an Act XVII episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 17 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act XVII episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 17 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			-- Mei Lan is present in person: never a memory again, and she has a line in every stage.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "mei_lan" and line.speaker ~= "Mei Lan" then
					fail(where, `Mei Lan speaks as "{line.speaker}"`)
				end
			end)
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			for index = first, last do
				if not said(index, "mei_lan", "") then
					fail(where, `Mei Lan has no line in stage {index}`)
				end
			end
			local function opens(index: number, portrait: string, needle: string): number
				local count = 0
				for _, line in config.getEpisodeForStage(index).opening do
					if
						(line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						count += 1
					end
				end
				return count
			end
			local keeper = "lord_qin_guang"
			-- Ah Yu is a witness of record: he says what he saw, and never that his uncle is guilty.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "ah_yu" then
					for _, word in { "guilty", "murder", "killed me", "poisoned me" } do
						if string.find(string.lower(line.text), word, 1, true) then
							fail(where, `Ah Yu accuses: "{line.text}"`)
						end
					end
				end
			end)
			if not said(first, "polisher_mo_jing", "It shows what was done") then
				fail(where, `what the Mirror is for is not told in stage {first}`)
			elseif not said(first, "mei_lan", "Mirrors have no sound") then
				fail(where, `Mei Lan does not look in the kettle in stage {first}`)
			elseif not said(first + 1, "bai_wuchen", "my great-grandmother") then
				fail(where, `the Mother's relation to the Matriarch is not told in stage {first + 1}`)
			elseif opens(first + 1, "lin_mei", "I will go first") < 1 then
				fail(where, `Lin Mei does not lead onto the ice in stage {first + 1}`)
			elseif not said(first + 2, "ah_yu", "It is my seal") then
				fail(where, `the Mirror shows nothing of the heir's own in stage {first + 2}`)
			elseif not said(first + 2, "mei_lan", "a finger on each seal-place") then
				fail(where, `Mei Lan does not read from her log in stage {first + 2}`)
			elseif not said(first + 2, "bai_wuchen", "Counsel calls") then
				fail(where, `Bai Wuchen does not ask the questions in stage {first + 2}`)
			elseif not said(first + 3, "the_reflected_matriarch", "I did not write that line") then
				fail(where, `the Matriarch's part is not shown in stage {first + 3}`)
			elseif not said(first + 3, "mei_lan", "I am not having it") then
				fail(where, `Mei Lan does not keep her bowl in stage {first + 3}`)
			elseif opens(last, "regent_long_zhenhai", "Why did nobody stop him") < 1 then
				fail(where, `the Regent does not face the Mirror in stage {last}'s opening`)
			elseif not said(last, "ah_yu", "I saw a cup") then
				fail(where, `Ah Yu does not testify in stage {last}`)
			elseif not said(last, keeper, "He keeps the Mirror") then
				fail(where, `the Regent is not sentenced in stage {last}`)
			end
			-- The Regent has one short scene: the opening of stage 90's episode, and no line in any stage.
			local regentLines = 0
			for index = first, last do
				if said(index, "regent_long_zhenhai", "") then
					fail(where, `the Regent has a line in stage {index}`)
				end
				local count = opens(index, "regent_long_zhenhai", "")
				if index ~= last and count > 0 then
					fail(where, `the Regent has a line in the opening of stage {index}'s episode`)
				end
				regentLines += count
			end
			if regentLines < 1 or regentLines > 3 then
				fail(where, `the Regent has {regentLines} lines, expected one short scene`)
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act XVI's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act XVI`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act XVI`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap; the finale by no more than x1.30.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > (if index == last then 1.30 else 1.35) then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act XVII grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= keeper then
				fail(where, `the Act XVII finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the Keeper's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if not said(last, keeper, "A new judge") or not said(last, "bai_wuchen", "on the bench above") then
				fail(where, "Act XVII must end on the new judge of the bench above")
			end
		end

		-- Act XVIII "A Ledger of People": gated behind Act XVII. The roll, General Wei's regiment,
		-- Mei Lan's entry and her log, "spoken for", Bai Wuchen as counsel and not as a grandson, Ah Yu never
		-- accusing, no line for the Regent, and a two-form finale that ends on the Tenth Room.
		where = "story act xviii"
		local actEighteen = config.getAct(18)
		if not actSeventeen or not actEighteen or config.Acts[18] ~= actEighteen then
			fail(where, "Act XVIII is not the eighteenth registered act")
		else
			local first, last = actEighteen.firstStage, actEighteen.lastStage
			if first ~= actSeventeen.lastStage + 1 or first ~= 91 or last ~= 95 then
				fail(where, `Act XVIII covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 18) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act XVIII opens before Act XVII's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act XVII does not open Act XVIII's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act XVIII stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { lp_ep4 = true } }).seenEpisodes.lp_ep4 ~= true
			then
				fail(where, "an Act XVIII episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 18 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act XVIII episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 18 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			-- Mei Lan is present in person: never a memory again, and she has a line in every stage.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "mei_lan" and line.speaker ~= "Mei Lan" then
					fail(where, `Mei Lan speaks as "{line.speaker}"`)
				end
			end)
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			for index = first, last do
				if not said(index, "mei_lan", "") then
					fail(where, `Mei Lan has no line in stage {index}`)
				end
			end
			local function opens(index: number, portrait: string, needle: string): number
				local count = 0
				for _, line in config.getEpisodeForStage(index).opening do
					if
						(line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						count += 1
					end
				end
				return count
			end
			local judge = "judge_yin_furong"
			-- Ah Yu is a witness of record: he says what he saw, and never that his uncle is guilty.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "ah_yu" then
					for _, word in { "guilty", "murder", "killed me", "poisoned me" } do
						if string.find(string.lower(line.text), word, 1, true) then
							fail(where, `Ah Yu accuses: "{line.text}"`)
						end
					end
				end
			end)
			local wheelHero = config.getStage(first + 1).rewards.shards
			if opens(first, "caller_dian_ming", "When a name is read, it answers") < 1 then
				fail(where, `what the ledger does with names is not told in stage {first}'s opening`)
			elseif not said(first, "mei_lan", "I will carry you again") then
				fail(where, `Mei Lan does not carry the old woman down in stage {first}`)
			elseif not said(first + 1, "general_wei", "Three thousand and four") then
				fail(where, `General Wei does not call his regiment in stage {first + 1}`)
			elseif not wheelHero or wheelHero.heroId ~= "general_wei" then
				fail(where, `stage {first + 1} does not grant General Wei shards`)
			elseif not said(first + 2, "mei_lan", "What they were like") then
				fail(where, `Mei Lan's log is not set against the ledger in stage {first + 2}`)
			elseif not said(first + 2, nil, "Spoken for. Lin Mei") then
				fail(where, `Lin Mei does not speak for her sister in stage {first + 2}`)
			elseif not said(first + 3, "bai_wuchen", "Counsel sees the judge on the bench") then
				fail(where, `Bai Wuchen goes in as a grandson in stage {first + 3}`)
			elseif not said(first + 3, "mei_lan", "I do not decide what she keeps") then
				fail(where, `Mei Lan does not keep the kettle shut in stage {first + 3}`)
			elseif opens(last, judge, "I am Judge Yin") < 1 then
				fail(where, `Yin Furong is not on the bench in stage {last}`)
			elseif not said(last, "ah_yu", "I do not accuse this bench") then
				fail(where, `Ah Yu does not testify in stage {last}`)
			elseif not said(last, "bai_wuchen", "I did not ask") then
				fail(where, `Bai Wuchen asks his grandmother the question in stage {last}`)
			end
			-- The Regent is already sentenced: he is only reported, and has no line anywhere in the act.
			local regentLines = 0
			for index = first, last do
				if said(index, "regent_long_zhenhai", "") then
					fail(where, `the Regent has a line in stage {index}`)
				end
				local count = opens(index, "regent_long_zhenhai", "")
				if count > 0 then
					fail(where, `the Regent has a line in the opening of stage {index}'s episode`)
				end
				regentLines += count
			end
			if regentLines ~= 0 then
				fail(where, `the Regent has {regentLines} lines, expected none`)
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act XVII's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act XVII`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act XVII`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap; the finale by no more than x1.30.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > (if index == last then 1.30 else 1.35) then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act XVIII grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= judge then
				fail(where, `the Act XVIII finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the Judge's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if not said(last, judge, "Buyer: the Tenth Room") or not said(last, "mei_lan", "I know whose it is") then
				fail(where, "Act XVIII must end on the Tenth Room and the name beside the turn")
			end
		end

		-- Act XIX "The Tenth Room": gated behind Act XVIII. How the turn came loose, the standing
		-- order, Mei Lan's log, Lin Mei's refusal, Bai Wuchen as counsel, Ah Yu never accusing or choosing for
		-- her, no line for the Regent, and a two-form finale at stage 100 that ends on the unordered births.
		where = "story act xix"
		local actNineteen = config.getAct(19)
		if not actEighteen or not actNineteen or config.Acts[19] ~= actNineteen then
			fail(where, "Act XIX is not the nineteenth registered act")
		else
			local first, last = actNineteen.firstStage, actNineteen.lastStage
			if first ~= actEighteen.lastStage + 1 or first ~= 96 or last ~= 100 then
				fail(where, `Act XIX covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 19) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act XIX opens before Act XVIII's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act XVIII does not open Act XIX's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act XIX stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { tr_ep4 = true } }).seenEpisodes.tr_ep4 ~= true
			then
				fail(where, "an Act XIX episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 19 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act XIX episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 19 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			-- Mei Lan is present in person: never a memory again, and she has a line in every stage.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "mei_lan" and line.speaker ~= "Mei Lan" then
					fail(where, `Mei Lan speaks as "{line.speaker}"`)
				end
			end)
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			for index = first, last do
				if not said(index, "mei_lan", "") then
					fail(where, `Mei Lan has no line in stage {index}`)
				end
			end
			local function opens(index: number, portrait: string, needle: string): number
				local count = 0
				for _, line in config.getEpisodeForStage(index).opening do
					if
						(line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						count += 1
					end
				end
				return count
			end
			local judge = "keeper_zhuan_lun"
			-- Ah Yu is a witness of record: he says what he saw, and never that his uncle is guilty.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "ah_yu" then
					for _, word in { "guilty", "murder", "killed me", "poisoned me" } do
						if string.find(string.lower(line.text), word, 1, true) then
							fail(where, `Ah Yu accuses: "{line.text}"`)
						end
					end
				end
			end)
			if opens(first, "registrar_sheng_ji", "It was a deposit, below") < 1 then
				fail(where, `how the turn came loose is not told in stage {first}'s opening`)
			elseif not said(first, "registrar_sheng_ji", "The name beside it is the one none of you can say") then
				fail(where, `whose name is beside the turn is not told in stage {first}`)
			elseif not said(first, "ah_yu", "I freed her turn and did not know it") then
				fail(where, `Ah Yu does not own the release in stage {first}`)
			elseif not said(first + 1, "nurse_ru_niang", "Standing. Renew on death") then
				fail(where, `the standing order is not told in stage {first + 1}`)
			elseif not said(first + 2, "mei_lan", "It stays with me") then
				fail(where, `Mei Lan does not keep her log in stage {first + 2}`)
			elseif not said(first + 3, "lin_mei", "I will not sign") then
				fail(where, `Lin Mei does not refuse to countersign in stage {first + 3}`)
			elseif not said(first + 3, "bai_wuchen", "a gift is not an order") then
				fail(where, `Bai Wuchen is not counsel in stage {first + 3}`)
			elseif opens(last, judge, "I keep the Wheel") < 1 then
				fail(where, `the Keeper of the Wheel is not at the hub in stage {last}`)
			elseif not said(last, "mei_lan", "My way out") then
				fail(where, `Mei Lan's choice costs her nothing in stage {last}`)
			elseif not said(last, "ah_yu", "I will not say it is good") then
				fail(where, `Ah Yu settles Mei Lan's choice for her in stage {last}`)
			elseif last ~= 100 then
				fail(where, `the Keeper of the Wheel is at stage {last}, not stage 100`)
			end
			-- The Regent is already sentenced: he is only reported, and has no line anywhere in the act.
			local regentLines = 0
			for index = first, last do
				if said(index, "regent_long_zhenhai", "") then
					fail(where, `the Regent has a line in stage {index}`)
				end
				local count = opens(index, "regent_long_zhenhai", "")
				if count > 0 then
					fail(where, `the Regent has a line in the opening of stage {index}'s episode`)
				end
				regentLines += count
			end
			if regentLines ~= 0 then
				fail(where, `the Regent has {regentLines} lines, expected none`)
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act XVIII's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act XVIII`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act XVIII`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap; the finale by no more than x1.30.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > (if index == last then 1.30 else 1.35) then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act XIX grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= judge then
				fail(where, `the Act XIX finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the Keeper's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if
				not said(last, judge, "So they will come for all") or not said(last, "general_wei", "Every temple bell")
			then
				fail(where, "Act XIX must end on the unordered births and the buyers")
			end
		end

		-- Act XX "Every Bell at Once": gated behind Act XIX. The buyers, Ah Yu's honesty feeding the
		-- hunt, Bai Song's door and his shards, Bai Wuchen taking the Lotus seat in daylight, the Regent's old
		-- court, Lin Mei counting, no line for the Regent, and a two-form finale that ends on a dozen heirs.
		where = "story act xx"
		local actTwenty = config.getAct(20)
		if not actNineteen or not actTwenty or config.Acts[20] ~= actTwenty then
			fail(where, "Act XX is not the twentieth registered act")
		else
			local first, last = actTwenty.firstStage, actTwenty.lastStage
			if first ~= actNineteen.lastStage + 1 or first ~= 101 or last ~= 105 then
				fail(where, `Act XX covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 20) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act XX opens before Act XIX's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act XIX does not open Act XX's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act XX stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { eb_ep4 = true } }).seenEpisodes.eb_ep4 ~= true
			then
				fail(where, "an Act XX episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 20 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act XX episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 20 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			-- Mei Lan is present in person: never a memory again, and she has a line in every stage.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "mei_lan" and line.speaker ~= "Mei Lan" then
					fail(where, `Mei Lan speaks as "{line.speaker}"`)
				end
			end)
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			for index = first, last do
				if not said(index, "mei_lan", "") then
					fail(where, `Mei Lan has no line in stage {index}`)
				end
			end
			local function opens(index: number, portrait: string, needle: string): number
				local count = 0
				for _, line in config.getEpisodeForStage(index).opening do
					if
						(line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						count += 1
					end
				end
				return count
			end
			local judge = "grand_secretary_cheng_gui"
			-- Ah Yu is a witness of record: he says what he saw, and never that his uncle is guilty.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "ah_yu" then
					for _, word in { "guilty", "murder", "killed me", "poisoned me" } do
						if string.find(string.lower(line.text), word, 1, true) then
							fail(where, `Ah Yu accuses: "{line.text}"`)
						end
					end
				end
			end)
			local freeHero = config.getStage(first + 1).rewards.shards
			if opens(first, "factor_shou_ju", "I am to take delivery") < 1 then
				fail(where, `the buyers do not come for delivery in stage {first}'s opening`)
			elseif not said(first, "ah_yu", "A boy was born this morning") then
				fail(where, `Ah Yu's honesty does not feed the hunt in stage {first}`)
			elseif not freeHero or freeHero.heroId ~= "bai_song" then
				fail(where, `stage {first + 1} does not grant Bai Song shards`)
			elseif not said(first + 1, "bai_song", "still under it in the morning") then
				fail(where, `Bai Song does not hold the door in stage {first + 1}`)
			elseif not said(first + 2, "bai_wuchen", "I am the Blood Lotus, entire") then
				fail(where, `Bai Wuchen does not choose a side in stage {first + 2}`)
			elseif opens(first + 3, "mei_lan", "sixteen more years of a chair") < 1 then
				fail(where, `the Regent's faction is not named for what it wants in stage {first + 3}`)
			elseif not said(last, "ah_yu", "I cannot say it. Nor can you") then
				fail(where, `the Crown Prince's name can be proclaimed in stage {last}`)
			elseif not said(last, "lin_mei", "Day five") then
				fail(where, `Lin Mei is not counting in stage {last}`)
			end
			-- The Regent is already sentenced: he is only reported, and has no line anywhere in the act.
			local regentLines = 0
			for index = first, last do
				if said(index, "regent_long_zhenhai", "") then
					fail(where, `the Regent has a line in stage {index}`)
				end
				local count = opens(index, "regent_long_zhenhai", "")
				if count > 0 then
					fail(where, `the Regent has a line in the opening of stage {index}'s episode`)
				end
				regentLines += count
			end
			if regentLines ~= 0 then
				fail(where, `the Regent has {regentLines} lines, expected none`)
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act XIX's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act XIX`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act XIX`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap; the finale by no more than x1.30.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > (if index == last then 1.30 else 1.35) then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act XX grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= judge then
				fail(where, `the Act XX finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the Grand Secretary's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if
				not said(last, "general_wei", "proclaimed a Crown Prince reborn")
				or not said(last, nil, "the colour of a robe")
			then
				fail(where, "Act XX must end on a dozen proclaimed heirs and the eastern sky")
			end
		end

		-- Act XXI "The Tide Keeps Its Word": gated behind Act XX. The Dragon's year of river ending,
		-- Mo Gu's shards, Bai Wuchen sealed and silent from stage 108, Lin Mei arguing and counting the days,
		-- the seal given up, no line for the Regent, and a two-form finale that ends with the tide turning west.
		where = "story act xxi"
		local actTwentyOne = config.getAct(21)
		if not actTwenty or not actTwentyOne or config.Acts[21] ~= actTwentyOne then
			fail(where, "Act XXI is not the twenty-first registered act")
		else
			local first, last = actTwentyOne.firstStage, actTwentyOne.lastStage
			if first ~= actTwenty.lastStage + 1 or first ~= 106 or last ~= 110 then
				fail(where, `Act XXI covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 21) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act XXI opens before Act XX's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act XX does not open Act XXI's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act XXI stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { tw_ep4 = true } }).seenEpisodes.tw_ep4 ~= true
			then
				fail(where, "an Act XXI episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 21 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act XXI episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 21 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			-- Mei Lan is present in person: never a memory again, and she has a line in every stage.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "mei_lan" and line.speaker ~= "Mei Lan" then
					fail(where, `Mei Lan speaks as "{line.speaker}"`)
				end
			end)
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			for index = first, last do
				if not said(index, "mei_lan", "") then
					fail(where, `Mei Lan has no line in stage {index}`)
				end
			end
			local function opens(index: number, portrait: string, needle: string): number
				local count = 0
				for _, line in config.getEpisodeForStage(index).opening do
					if
						(line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						count += 1
					end
				end
				return count
			end
			local judge = "azure_dragon_at_high_water"
			-- Ah Yu is a witness of record: he says what he saw, and never that his uncle is guilty.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "ah_yu" then
					for _, word in { "guilty", "murder", "killed me", "poisoned me" } do
						if string.find(string.lower(line.text), word, 1, true) then
							fail(where, `Ah Yu accuses: "{line.text}"`)
						end
					end
				end
			end)
			local freeHero = config.getStage(first + 1).rewards.shards
			if opens(first, "tide_herald_chao_xin", "The year ended at noon") < 1 then
				fail(where, `the Dragon's year of river does not end in stage {first}'s opening`)
			elseif not freeHero or freeHero.heroId ~= "mo_gu" then
				fail(where, `stage {first + 1} does not grant Mo Gu shards`)
			elseif not said(first + 1, "bai_wuchen", "I took the seat") then
				fail(where, `Bai Wuchen does not answer for the seat in stage {first + 1}`)
			elseif not said(first + 2, "lin_mei", "Whose hand put it on") then
				fail(where, `Lin Mei does not argue in the debtor's place in stage {first + 2}`)
			elseif not said(first + 3, "ah_yu", "That jade says which boy") then
				fail(where, `the seal is not the last proof of the prince in stage {first + 3}`)
			elseif not said(last, "ah_yu", "I am asking, not telling") then
				fail(where, `Ah Yu does not give the seal up in stage {last}`)
			end
			-- From the stage after his mouth is sealed, the debtor has no line: he writes.
			for index = first + 2, last do
				if said(index, "bai_wuchen", "") or opens(index, "bai_wuchen", "") > 0 then
					fail(where, `Bai Wuchen speaks in stage {index} with a seal on his mouth`)
				end
			end
			-- Lin Mei counts the days, one to a stage.
			for offset, day in { "Day six", "Day seven", "Day eight", "Day nine", "Day ten" } do
				local index = first + offset - 1
				if not said(index, "lin_mei", day) and opens(index, "lin_mei", day) < 1 then
					fail(where, `Lin Mei does not count "{day}" in stage {index}`)
				end
			end
			-- The Regent is already sentenced: he is reported once, and has no line anywhere in the act.
			local regentLines = 0
			for index = first, last do
				if said(index, "regent_long_zhenhai", "") then
					fail(where, `the Regent has a line in stage {index}`)
				end
				local count = opens(index, "regent_long_zhenhai", "")
				if count > 0 then
					fail(where, `the Regent has a line in the opening of stage {index}'s episode`)
				end
				regentLines += count
			end
			if regentLines ~= 0 then
				fail(where, `the Regent has {regentLines} lines, expected none`)
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act XX's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act XX`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act XX`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap; the finale by no more than x1.30.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > (if index == last then 1.30 else 1.35) then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act XXI grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= judge then
				fail(where, `the Act XXI finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the Dragon's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if
				not said(last, "azure_dragon_at_high_water", "I must go west")
				or not said(last, nil, "The capital is what lies between")
			then
				fail(where, "Act XXI must end on eleven blank proclamations and the tide turning west")
			end
		end

		-- Act XXII "In the Hand": gated behind Act XXI. Possession by presence, Zhang Qing's shards
		-- and the first of the eleven children brought back, the log as Ah Yu's only proof, Bai Wuchen sealed
		-- and silent throughout, Lin Mei counting the days, no line for the Regent, and a two-form finale that
		-- ends with Ah Yu attesting the smaller hand, twelve fleets and an open cell.
		where = "story act xxii"
		local actTwentyTwo = config.getAct(22)
		if not actTwentyOne or not actTwentyTwo or config.Acts[22] ~= actTwentyTwo then
			fail(where, "Act XXII is not the twenty-second registered act")
		else
			local first, last = actTwentyTwo.firstStage, actTwentyTwo.lastStage
			if first ~= actTwentyOne.lastStage + 1 or first ~= 111 or last ~= 115 then
				fail(where, `Act XXII covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 22) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act XXII opens before Act XXI's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act XXI does not open Act XXII's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act XXII stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { ih_ep4 = true } }).seenEpisodes.ih_ep4 ~= true
			then
				fail(where, "an Act XXII episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 22 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act XXII episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 22 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			-- Mei Lan is present in person: never a memory again, and she has a line in every stage.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "mei_lan" and line.speaker ~= "Mei Lan" then
					fail(where, `Mei Lan speaks as "{line.speaker}"`)
				end
			end)
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			for index = first, last do
				if not said(index, "mei_lan", "") then
					fail(where, `Mei Lan has no line in stage {index}`)
				end
			end
			local function opens(index: number, portrait: string, needle: string): number
				local count = 0
				for _, line in config.getEpisodeForStage(index).opening do
					if
						(line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						count += 1
					end
				end
				return count
			end
			local judge = "white_tiger_in_possession"
			-- Ah Yu is a witness of record: he says what he saw, and never that his uncle is guilty.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "ah_yu" then
					for _, word in { "guilty", "murder", "killed me", "poisoned me" } do
						if string.find(string.lower(line.text), word, 1, true) then
							fail(where, `Ah Yu accuses: "{line.text}"`)
						end
					end
				end
			end)
			local freeHero = config.getStage(first + 1).rewards.shards
			if opens(first, "pacer_xun_jie", "that ground is held") < 1 then
				fail(where, `the Tiger's pacer does not state possession by presence in stage {first}'s opening`)
			elseif not freeHero or freeHero.heroId ~= "zhang_qing" then
				fail(where, `stage {first + 1} does not grant Zhang Qing shards`)
			elseif not said(first + 1, "lin_mei", "Child one of eleven") then
				fail(where, `no child of the eleven courts is brought back in stage {first + 1}`)
			elseif not said(first + 2, "ah_yu", "the only place I am written down") then
				fail(where, `the log is not Ah Yu's only proof in stage {first + 2}`)
			elseif opens(first + 3, "ah_yu", "Witnessed possession is title") < 1 then
				fail(where, `the Tiger's need for a witness is not stated in stage {first + 3}'s opening`)
			elseif not said(last, "ah_yu", "I attest the smaller hand") then
				fail(where, `Ah Yu does not attest the child's own hand in stage {last}`)
			end
			-- Act XXII sealed the debtor's mouth: he has no line anywhere in this act, he writes.
			for index = first, last do
				if said(index, "bai_wuchen", "") or opens(index, "bai_wuchen", "") > 0 then
					fail(where, `Bai Wuchen speaks in stage {index} with a seal on his mouth`)
				end
			end
			-- Lin Mei counts the days, one to a stage.
			for offset, day in { "Day eleven", "Day twelve", "Day thirteen", "Day fourteen", "Day fifteen" } do
				local index = first + offset - 1
				if not said(index, "lin_mei", day) and opens(index, "lin_mei", day) < 1 then
					fail(where, `Lin Mei does not count "{day}" in stage {index}`)
				end
			end
			-- The Regent is already sentenced: he is reported once, and has no line anywhere in the act.
			local regentLines = 0
			for index = first, last do
				if said(index, "regent_long_zhenhai", "") then
					fail(where, `the Regent has a line in stage {index}`)
				end
				local count = opens(index, "regent_long_zhenhai", "")
				if count > 0 then
					fail(where, `the Regent has a line in the opening of stage {index}'s episode`)
				end
				regentLines += count
			end
			if regentLines ~= 0 then
				fail(where, `the Regent has {regentLines} lines, expected none`)
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act XXI's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act XXI`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act XXI`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap; the finale by no more than x1.30.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > (if index == last then 1.30 else 1.35) then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act XXII grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= judge then
				fail(where, `the Act XXII finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the Tiger's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if not said(last, "tang_lian", "I count twelve colours") or not said(last, nil, "THE CELL IS OPEN") then
				fail(where, "Act XXII must end on the twelve fleets and the open cell")
			end
		end

		-- Act XXIII "Bought and Held": gated behind Act XXII. The debtor taken in execution, Tang
		-- Lian's shards and the second child brought back by the Tiger's law, the Vermilion Bird buying the claims,
		-- Mei Lan's quiet scene, Bai Wuchen sealed and silent throughout, Lin Mei counting the days, no line for
		-- the Regent, and a two-form finale that ends with the debt merged, Bai held and summer at the south gate.
		where = "story act xxiii"
		local actTwentyThree = config.getAct(23)
		if not actTwentyTwo or not actTwentyThree or config.Acts[23] ~= actTwentyThree then
			fail(where, "Act XXIII is not the twenty-third registered act")
		else
			local first, last = actTwentyThree.firstStage, actTwentyThree.lastStage
			if first ~= actTwentyTwo.lastStage + 1 or first ~= 116 or last ~= 120 then
				fail(where, `Act XXIII covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 23) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act XXIII opens before Act XXII's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act XXII does not open Act XXIII's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act XXIII stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { bh_ep4 = true } }).seenEpisodes.bh_ep4 ~= true
			then
				fail(where, "an Act XXIII episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 23 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act XXIII episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 23 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			-- Mei Lan is present in person: never a memory again, and she has a line in every stage.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "mei_lan" and line.speaker ~= "Mei Lan" then
					fail(where, `Mei Lan speaks as "{line.speaker}"`)
				end
			end)
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			for index = first, last do
				if not said(index, "mei_lan", "") then
					fail(where, `Mei Lan has no line in stage {index}`)
				end
			end
			local function opens(index: number, portrait: string, needle: string): number
				local count = 0
				for _, line in config.getEpisodeForStage(index).opening do
					if
						(line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						count += 1
					end
				end
				return count
			end
			local judge = "dan_zhu_holder_of_the_debt"
			-- Ah Yu is a witness of record: he says what he saw, and never that his uncle is guilty.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "ah_yu" then
					for _, word in { "guilty", "murder", "killed me", "poisoned me" } do
						if string.find(string.lower(line.text), word, 1, true) then
							fail(where, `Ah Yu accuses: "{line.text}"`)
						end
					end
				end
			end)
			local freeHero = config.getStage(first + 1).rewards.shards
			if opens(first, "bailiff_na_ren", "I take the person") < 1 then
				fail(where, `the twelve do not come for the debtor in stage {first}'s opening`)
			elseif not freeHero or freeHero.heroId ~= "tang_lian" then
				fail(where, `stage {first + 1} does not grant Tang Lian shards`)
			elseif not said(first + 1, "ah_yu", "she is held by the child") then
				fail(where, `the Tiger's law is not turned on a buyer in stage {first + 1}`)
			elseif not said(first + 1, "lin_mei", "Child two of eleven") then
				fail(where, `no second child is brought back in stage {first + 1}`)
			elseif opens(first + 2, "broker_zhe_jia", "broker for the south") < 1 then
				fail(where, `the Vermilion Bird does not start buying the claims in stage {first + 2}'s opening`)
			elseif not said(first + 2, "mei_lan", "I am staying until the watch changes") then
				fail(where, `Mei Lan's quiet scene is missing from stage {first + 2}`)
			elseif not said(last, "ah_yu", "I see her hand on his sleeve") then
				fail(where, `Ah Yu does not attest the merger in stage {last}`)
			end
			-- Act XXII sealed the debtor's mouth: he has no line anywhere in this act, he writes.
			for index = first, last do
				if said(index, "bai_wuchen", "") or opens(index, "bai_wuchen", "") > 0 then
					fail(where, `Bai Wuchen speaks in stage {index} with a seal on his mouth`)
				end
			end
			-- Lin Mei counts the days, one to a stage.
			for offset, day in { "Day sixteen", "Day seventeen", "Day eighteen", "Day nineteen", "Day twenty" } do
				local index = first + offset - 1
				if not said(index, "lin_mei", day) and opens(index, "lin_mei", day) < 1 then
					fail(where, `Lin Mei does not count "{day}" in stage {index}`)
				end
			end
			-- The Regent is already sentenced: he is reported once, and has no line anywhere in the act.
			for index = first, last do
				if said(index, "regent_long_zhenhai", "") or opens(index, "regent_long_zhenhai", "") > 0 then
					fail(where, `the Regent has a line in stage {index}`)
				end
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act XXII's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act XXII`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act XXII`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap; the finale by no more than x1.30.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > (if index == last then 1.30 else 1.35) then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act XXIII grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= judge then
				fail(where, `the Act XXIII finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the purse's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if
				not said(last, "mei_lan", "I am coming south")
				or not said(last, nil, "Only summer, standing in the road")
			then
				fail(where, "Act XXIII must end on Bai Wuchen held by the Bird and summer at the south gate")
			end
		end

		-- Act XXIV "The Last Summer": the last act, gated behind Act XXIII. Mei Lan goes south for Bai Wuchen,
		-- Tang Gang guides the road and grants shards at the orange groves, Bai Wuchen stays silent (tablet only),
		-- Ah Yu promises only honest witness, Lin Mei counts days 21-25, no line for the Regent, and a two-form
		-- finale that ends with the Bird burning, an unordered tenth child grabbing Bai's finger, and the north left.
		where = "story act xxiv"
		local actTwentyFour = config.getAct(24)
		if not actTwentyThree or not actTwentyFour or config.Acts[#config.Acts] ~= actTwentyFour then
			fail(where, "Act XXIV is not the last registered act")
		else
			local first, last = actTwentyFour.firstStage, actTwentyFour.lastStage
			if first ~= actTwentyThree.lastStage + 1 or first ~= 121 or last ~= 125 or last ~= config.STAGE_COUNT then
				fail(where, `Act XXIV covers stages {first}-{last} of {config.STAGE_COUNT}`)
			end
			local function progress(highest: number)
				return { highestStage = highest, seenEpisodes = {} }
			end
			if config.isActUnlocked(progress(first - 2), 24) or config.isStageUnlocked(progress(first - 2), first) then
				fail(where, "Act XXIV opens before Act XXIII's finale is cleared")
			elseif not config.isStageUnlocked(progress(first - 1), first) then
				fail(where, "clearing Act XXIII does not open Act XXIV's first stage")
			elseif
				config.isStageUnlocked(progress(first - 1), first + 1) or config.isStageUnlocked(progress(0), last)
			then
				fail(where, "an Act XXIV stage opens before the one before it is cleared")
			elseif
				config.sanitize({ highestStage = last, seenEpisodes = { ls_ep4 = true } }).seenEpisodes.ls_ep4 ~= true
			then
				fail(where, "an Act XXIV episode cannot be marked seen")
			end
			local nextStage = first
			for _, episode in config.Episodes do
				if episode.actNumber == 24 then
					for _, line in episode.opening do
						checkLine(episode.id, line)
					end
					if episode.firstStage ~= nextStage or episode.lastStage < episode.firstStage then
						fail(where, `episode {episode.id} does not continue from stage {nextStage}`)
					end
					nextStage = episode.lastStage + 1
				end
			end
			if nextStage ~= last + 1 then
				fail(where, `Act XXIV episodes cover stages up to {nextStage - 1}, expected {last}`)
			end
			local function eachLine(visit: (line: any) -> ())
				for _, episode in config.Episodes do
					if episode.actNumber == 24 then
						for _, line in episode.opening do
							visit(line)
						end
					end
				end
				for index = first, last do
					local stage = config.getStage(index)
					for _, line in stage.intro do
						visit(line)
					end
					for _, line in stage.outro do
						visit(line)
					end
					visit(stage.victory)
				end
			end
			-- Mei Lan is present in person: never a memory again, and she has a line in every stage.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "mei_lan" and line.speaker ~= "Mei Lan" then
					fail(where, `Mei Lan speaks as "{line.speaker}"`)
				end
			end)
			local function said(index: number, portrait: string?, needle: string): boolean
				local stage = config.getStage(index)
				local lines = table.clone(stage.intro)
				table.move(stage.outro, 1, #stage.outro, #lines + 1, lines)
				table.insert(lines, stage.victory)
				for _, line in lines do
					if
						type(line) == "table"
						and (portrait == nil or line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						return true
					end
				end
				return false
			end
			for index = first, last do
				if not said(index, "mei_lan", "") then
					fail(where, `Mei Lan has no line in stage {index}`)
				end
			end
			local function opens(index: number, portrait: string, needle: string): number
				local count = 0
				for _, line in config.getEpisodeForStage(index).opening do
					if
						(line.portrait == portrait or line.sprite == portrait)
						and string.find(line.text, needle, 1, true)
					then
						count += 1
					end
				end
				return count
			end
			local bird = "vermilion_bird_last_summer"
			-- Ah Yu is a witness of record: he says what he saw, and never accuses.
			eachLine(function(line)
				if type(line) == "table" and line.portrait == "ah_yu" then
					for _, word in { "guilty", "murder", "killed me", "poisoned me" } do
						if string.find(string.lower(line.text), word, 1, true) then
							fail(where, `Ah Yu accuses: "{line.text}"`)
						end
					end
				end
			end)
			local freeHero = config.getStage(first + 1).rewards.shards
			if opens(first, "toll_keeper_shu_qi", "One summer of life each") < 1 then
				fail(where, `the toll-keeper does not demand a summer of life in stage {first}'s opening`)
			elseif not freeHero or freeHero.heroId ~= "tang_gang" then
				fail(where, `stage {first + 1} does not grant Tang Gang shards`)
			elseif not said(first + 1, "tang_gang", "mother") then
				fail(where, `Tang Gang's mother is not mentioned in stage {first + 1}`)
			elseif opens(first + 2, "bursar_chou_nian", "Nine slips to the fire") < 1 then
				fail(where, `Bursar Chou Nian does not skim slips in stage {first + 2}'s opening`)
			elseif not said(first + 3, "ah_yu", "Honest witness") then
				fail(where, `Ah Yu does not promise honest witness in stage {first + 3}`)
			elseif not said(last, "ah_yu", "unordered tenth child") then
				fail(where, `Ah Yu does not attest the unordered tenth child in stage {last}`)
			end
			-- Bai Wuchen is still bound and has no line anywhere in this act: tablet only.
			for index = first, last do
				if said(index, "bai_wuchen", "") or opens(index, "bai_wuchen", "") > 0 then
					fail(where, `Bai Wuchen speaks in stage {index} while still bound`)
				end
			end
			-- Lin Mei counts the days, one to a stage.
			for offset, day in
				{ "Day twenty-one", "Day twenty-two", "Day twenty-three", "Day twenty-four", "Day twenty-five" }
			do
				local index = first + offset - 1
				if not said(index, "lin_mei", day) and opens(index, "lin_mei", day) < 1 then
					fail(where, `Lin Mei does not count "{day}" in stage {index}`)
				end
			end
			-- The Regent has no line anywhere in the act (narrator reports only).
			for index = first, last do
				if said(index, "regent_long_zhenhai", "") or opens(index, "regent_long_zhenhai", "") > 0 then
					fail(where, `the Regent has a line in stage {index}`)
				end
			end
			local previousPower = config.recommendedPower(first - 1)
			local freeUnits = 0
			local heroRoster: any = nil
			asClient(function()
				heroRoster = requireModule(findPath(game, "ReplicatedStorage/HeroRoster"))
			end)
			for index = first, last do
				local stage = config.getStage(index)
				local source = `stage {index}`
				for _, line in stage.intro do
					checkLine(source, line)
				end
				checkLine(source, stage.victory)
				checkLine(source, stage.defeat)
				for _, line in stage.outro do
					checkLine(source, line)
				end
				if config.getVersusLine(stage).side ~= "ally" then
					fail(where, `{source}: no ally line for the VS card`)
				end
				local technique = techniquesModule.ByBoss[stage.boss.id]
				if not technique or technique.english ~= stage.boss.skill then
					fail(where, `{source}: {stage.boss.id} has no ByBoss technique named "{stage.boss.skill}"`)
				end
				if #stage.minions ~= #config.getStage(index - 5).minions then
					fail(where, `{source}: squad size differs from Act XXIII's stage {index - 5}`)
				end
				local rewards, before = stage.rewards, config.getStage(index - 5).rewards
				if rewards.edicts < before.edicts or rewards.coins <= before.coins or rewards.gems <= before.gems then
					fail(where, `{source}: first-clear rewards do not step up from Act XXIII`)
				elseif rewards.edicts > 8 or rewards.coins > 3 * before.coins or rewards.gems > 3 * before.gems then
					fail(where, `{source}: first-clear rewards jump too far past Act XXIII`)
				end
				local shards = rewards.shards
				if shards then
					freeUnits += 1
					local hero = heroRoster.getHero(shards.heroId)
					if not hero or hero.rarity == "Mythic" or shards.amount ~= 15 then
						fail(
							where,
							`{source} grants {shards.amount} {shards.heroId} shards: unknown, top rarity or not 15`
						)
					end
				end
				-- Each stage asks for more power than the last, by no more than Act IV's cap; the finale by no more than x1.30.
				local power = config.recommendedPower(index)
				local step = power / previousPower
				if step <= 1 or step > (if index == last then 1.30 else 1.35) then
					fail(where, string.format("%s: recommended power steps x%.2f from the stage before", source, step))
				end
				previousPower = power
				table.insert(
					measurements,
					string.format("%-34s rec. power %d (x%.2f)", `{where}: stage {index}`, power, step)
				)
			end
			if freeUnits > 1 then
				fail(where, `Act XXIV grants {freeUnits} free units, at most one is allowed`)
			end
			local finalBoss = config.getStage(last).boss
			local ultimate = techniquesModule.ByBoss[finalBoss.id]
			if finalBoss.id ~= bird then
				fail(where, `the Act XXIV finale boss is {finalBoss.id}`)
			elseif not ultimate or ultimate.chargeTurns ~= 2 then
				fail(where, "the Vermilion Bird's technique is not a two-turn telegraph")
			elseif techniquesModule.PHASE_TWO_HP ~= 0.5 then
				fail(where, "bosses no longer enter their second form at half health")
			end
			if not said(last, nil, "grabs his finger") or not said(last, "mei_lan", "northern landlord") then
				fail(
					where,
					"Act XXIV must end on the tenth child grabbing Bai's finger and the northern landlord remaining"
				)
			end
		end

		where = "story dialogue"
		local dialogueModule = METHODS.FindFirstChild(playerScripts, "StorylineDialogue")
		local bully = config.getStage(4)
		local dialogue: any = nil
		asClient(function()
			dialogue = requireModule(dialogueModule)
		end)
		local entranceModule = METHODS.FindFirstChild(playerScripts, "BossEntrance")
		local entrance: any = nil
		asClient(function()
			entrance = requireModule(entranceModule)
		end)
		-- The button mash above may have left a stage scene open: tap through its boss entrance and hold its
		-- Skip plaque until it ends.
		for _ = 1, 12 do
			if entrance.isPlaying() then
				local entranceGui = METHODS.FindFirstChild(playerGui, "BossEntrance")
				press(METHODS.FindFirstChild(entranceGui, "SkipCatcher"))
				waitUntil(1, function()
					return not entrance.isPlaying()
				end)
			end
			if not dialogue.isPlaying() then
				break
			end
			local skipGui = METHODS.FindFirstChild(playerGui, "StorylineSkip")
			local skipButton = skipGui and METHODS.FindFirstChild(skipGui, "SkipPlaque")
			if skipButton then
				holdInput(skipButton, "InputBegan")
				ltask.wait(0.15)
				holdInput(skipButton, "InputEnded")
			end
			ltask.wait(0.1)
		end
		local finished = false
		spawnIn(clientCtx, function()
			dialogue.play({ lines = { bully.intro[1], bully.intro[3] } })
			finished = true
		end)
		local body = waitUntil(1, function()
			local label = findPath(playerGui, "StorylineDialogue/Stage/Scroll/Body")
			return if label and label.Text == bully.intro[1].text then label else nil
		end)
		if body then
			measureText(where, "parchment body", body, 17)
			local plate = findPath(playerGui, "StorylineDialogue/Stage/Scroll/NamePlate/Speaker")
			local parchment = findPath(playerGui, "StorylineDialogue/Stage/Scroll")
			if plate then
				measureText(where, "speaker", plate, 15)
			end
			if parchment then
				local box = layoutOf(parchment)
				table.insert(
					measurements,
					string.format("%-34s %dx%d at (%d,%d)", `{where}: parchment`, box.w, box.h, box.x, box.y)
				)
			end
		end
		local gui = METHODS.FindFirstChild(playerGui, "StorylineDialogue")
		local catcher = gui and METHODS.FindFirstChild(gui, "AdvanceCatcher")
		local scroll = findPath(playerGui, "StorylineDialogue/Stage/Scroll")
		local speaker = scroll and findPath(scroll, "NamePlate/Speaker")
		if not body or not catcher or not scroll or not speaker then
			fail(where, "the dialogue scroll did not show the first line")
		elseif body.TextSize < 18 or speaker.TextSize < 18 then
			fail(where, `dialogue text under 18px (body {body.TextSize}, speaker {speaker.TextSize})`)
		elseif renderedText(body) < 16.95 or renderedText(speaker) < 14.95 then
			fail(
				where,
				string.format(
					"dialogue renders too small: body %.1fpx (minimum 17), speaker %.1fpx (minimum 15)",
					renderedText(body),
					renderedText(speaker)
				)
			)
		elseif speaker.Text ~= "Zhao Kun" then
			fail(where, `nameplate shows "{speaker.Text}", expected "Zhao Kun"`)
		elseif not METHODS.FindFirstChild(scroll, "MurimChrome") then
			fail(where, "the dialogue box is not dressed as a MurimFrame scroll")
		else
			local slot = findPath(playerGui, "StorylineDialogue/Stage/PortraitSlot/Portrait")
			if S[slot].attrs.Portrait ~= "zhao_kun" then
				fail(where, `portrait slot shows "{S[slot].attrs.Portrait}", expected the zhao_kun silhouette`)
			end
			checkSkipPlaque(where, "StorylineSkip")
			-- First tap completes the typewriter, second advances to the hero's line.
			if body.MaxVisibleGraphemes ~= -1 then
				press(catcher)
			end
			if body.MaxVisibleGraphemes ~= -1 then
				fail(where, "a tap did not complete the typewriter line")
			end
			press(catcher)
			if body.Text ~= bully.intro[3].text or speaker.Text ~= "Ah Yu" then
				fail(where, `second tap did not advance (speaker "{speaker.Text}")`)
			elseif S[slot].attrs.Portrait ~= "ah_yu" then
				fail(where, "the hero's line did not swap the portrait")
			end
			press(catcher)
			press(catcher)
			waitUntil(1, function()
				return finished
			end)
			if not finished then
				fail(where, "the scene did not end after its last line")
			end
		end

		-- Boss entrance: every Storyline boss has its own pixel sprite and hanzi epithet; each act's final boss gets a flourish,
		-- and a tap ends the entrance early.
		where = "boss entrance"
		local spritesModule = findPath(game, "ReplicatedStorage/Shared/BossSprites")
		local sprites: any = nil
		local heroSprites: any = nil
		asClient(function()
			sprites = requireModule(spritesModule)
			heroSprites = requireModule(findPath(game, "ReplicatedStorage/HeroSpriteAssets"))
		end)
		-- Every Storyline boss, in every act, wears its own sprite: keyed by its boss id, shared with no other
		-- boss, never an uploaded hero sprite, and spoken with in dialogue under that same face.
		-- A boss who returns in a later act (Bai Wuchen) keeps the one sprite.
		local bossCount = 0
		local counted: { [string]: boolean } = {}
		for index = 1, #config.Stages do
			local stage = config.getStage(index)
			local boss = stage.boss
			if not counted[boss.id] then
				counted[boss.id] = true
				bossCount += 1
			end
			if type(boss.hanzi) ~= "string" or boss.hanzi == "" then
				fail(where, `{boss.id} has no hanzi epithet`)
			end
			if not sprites.has(boss.id) then
				fail(where, `{boss.id} has no BossSprites entry of its own`)
			elseif boss.portrait ~= boss.id or boss.sprite ~= boss.id then
				fail(where, `{boss.id} points at "{boss.portrait}" / "{boss.sprite}" instead of its own sprite`)
			end
			if heroSprites.GetExactSprite(boss.sprite) ~= nil or heroSprites.GetExactSprite(boss.portrait) ~= nil then
				fail(where, `{boss.id} still borrows an uploaded hero sprite`)
			end
			if not entrance.has(boss) then
				fail(where, `{boss.id} gets no boss entrance`)
			end
			local versus = config.getVersusLine(stage)
			if versus.side == "enemy" and versus.portrait ~= boss.id then
				fail(where, `{boss.id} speaks under the "{versus.portrait}" portrait`)
			end
		end
		local spriteCount = 0
		for _ in sprites.Sprites do
			spriteCount += 1
		end
		if spriteCount ~= bossCount then
			fail(where, `{spriteCount} boss sprites for {bossCount} Storyline bosses: a sprite is shared or unused`)
		end
		for key, sprite in sprites.Sprites do
			if #sprite.rows ~= sprites.HEIGHT then
				fail(where, `{key} sprite has {#sprite.rows} rows, expected {sprites.HEIGHT}`)
			end
			for y, row in sprite.rows do
				if #row ~= sprites.WIDTH then
					fail(where, `{key} sprite row {y} is {#row} wide, expected {sprites.WIDTH}`)
				end
				for char in string.gmatch(row, "[^.]") do
					if sprite.palette[char] == nil then
						fail(where, `{key} sprite row {y} uses "{char}", which is not in its palette`)
					end
				end
			end
		end
		-- Each act's final boss lands with a flourish of their own.
		for actNumber, piece in
			{
				"Petal",
				"Leaf",
				"Mist",
				"Lotus",
				"Talisman",
				"Bell",
				"Feather",
				"Root",
				"Slip",
				"Scale",
				"Ember",
				"Blade",
				"Slab",
				"Paddle",
				"Verdict",
				"Drop",
				"Shard",
				"Rule",
				"Spoke",
				"Banner",
				"Tide",
				"Claw",
				"Plume",
				"Wing",
			}
		do
			local finalBoss = config.getStage(config.getAct(actNumber).lastStage).boss
			local finished: boolean? = nil
			spawnIn(clientCtx, function()
				finished = entrance.play(finalBoss)
			end)
			local shown = waitUntil(1, function()
				local layer = findPath(playerGui, "BossEntrance/Stage/Flourish")
				return if layer and #S[layer].children > 0 then layer else nil
			end)
			if not shown then
				fail(where, `{finalBoss.id}'s entrance has no flourish`)
			elseif S[S[shown].children[1]].name ~= piece then
				fail(where, `{finalBoss.id}'s flourish is "{S[S[shown].children[1]].name}", expected "{piece}"`)
			elseif #S[shown].children > 20 then
				fail(
					where,
					`{finalBoss.id}'s flourish uses {#S[shown].children} instances, over the mobile budget of 20`
				)
			end
			-- The entrance after the finale card draws that boss's own pixel sprite.
			local drawn = findPath(playerGui, "BossEntrance/Stage/Sprite/BossSprite")
			if not drawn or S[drawn].attrs.SpriteKey ~= finalBoss.id or #S[drawn].children == 0 then
				fail(where, `{finalBoss.id}'s entrance did not draw its own sprite`)
			end
			if actNumber > 1 then
				press(METHODS.FindFirstChild(METHODS.FindFirstChild(playerGui, "BossEntrance"), "SkipCatcher"))
			end
			waitUntil(4, function()
				return finished ~= nil
			end)
		end
		local rival = config.getStage(act.lastStage).boss
		local wasSkipped: boolean? = nil
		spawnIn(clientCtx, function()
			wasSkipped = entrance.play(rival)
		end)
		local petals = waitUntil(1, function()
			local layer = findPath(playerGui, "BossEntrance/Stage/Flourish")
			return if layer and #S[layer].children > 0 then layer else nil
		end)
		local plate = findPath(playerGui, "BossEntrance/Stage/NamePlate")
		local hanzi = plate and METHODS.FindFirstChild(plate, "Hanzi")
		local bossName = plate and METHODS.FindFirstChild(plate, "BossName")
		local bossTitle = plate and METHODS.FindFirstChild(plate, "BossTitle")
		local figure = findPath(playerGui, "BossEntrance/Stage/Sprite/BossSprite")
		if not petals then
			fail(where, "Bai Wuchen's entrance scattered no blood-lotus petals")
		elseif not hanzi or not bossName or not bossTitle then
			fail(where, "the nameplate is missing its hanzi, name or title")
		elseif hanzi.Text ~= rival.hanzi or bossName.Text ~= rival.name or bossTitle.Text ~= rival.title then
			fail(where, `nameplate shows "{hanzi.Text}" / "{bossName.Text}" / "{bossTitle.Text}"`)
		elseif not figure or S[figure].attrs.SpriteKey ~= "bai_wuchen" then
			fail(where, "the entrance did not draw Bai Wuchen's own sprite")
		else
			measureText(where, "hanzi epithet", hanzi, 26)
			measureText(where, "boss name", bossName, 15)
			measureText(where, "boss title", bossTitle, 15)
			if renderedText(hanzi) < 25.95 or renderedText(bossTitle) < 14.95 then
				fail(
					where,
					string.format(
						"nameplate renders too small: hanzi %.1fpx (minimum 26), title %.1fpx (minimum 15)",
						renderedText(hanzi),
						renderedText(bossTitle)
					)
				)
			end
			press(METHODS.FindFirstChild(METHODS.FindFirstChild(playerGui, "BossEntrance"), "SkipCatcher"))
			waitUntil(1, function()
				return wasSkipped ~= nil
			end)
			if wasSkipped ~= true then
				fail(where, "a tap did not skip the entrance")
			end
		end
	end
end

-- With a server script deliberately skipped, waits on its remotes are expected to hang.
if next(SKIP_SERVER) == nil then
	for _, pending in pendingWaits do
		fail(pending.where, pending.what)
	end
end

-- Report --------------------------------------------------------------------------------------------

if VERBOSE then
	print("-- script output")
	for _, line in scriptOutput do
		print("   " .. line)
	end
	print("-- notes")
	table.sort(notes)
	for _, note in notes do
		print("   " .. note)
	end
	if LAYOUT then
		print("-- HUD boxes (x, y, width, height in screen pixels)")
		local function dump(inst: any, depth: number)
			for _, child in S[inst].children do
				if classIsA(S[child].class, "GuiObject") and child.Visible ~= false then
					local box = layoutOf(child)
					local tappable = classIsA(S[child].class, "GuiButton")
					if tappable or depth == 0 then
						print(
							string.format(
								"   %-34s %5d %5d %5d %5d%s",
								string.sub(METHODS.GetFullName(child), -34),
								box.x,
								box.y,
								box.w,
								box.h,
								if tappable then "  button" else ""
							)
						)
					end
					if depth < 1 and not tappable then
						dump(child, depth + 1)
					end
				end
			end
		end
		for _, name in { "MurimArena", "MurimDock", "IdleSpoils" } do
			local gui = findGui(name)
			local rootFrame = gui and (METHODS.FindFirstChild(gui, "Root") or gui)
			if rootFrame then
				dump(rootFrame, 0)
			end
		end
	end
	print("-- PlayerGui")
	for _, gui in S[playerGui].children do
		print(
			`   {S[gui].name} ({#METHODS.GetDescendants(gui)} descendants){if isShown(gui) then "" else " [disabled]"}`
		)
	end
end

-- Audio gate: the arena has been fighting all along; it opens only once the opening scene is done and
-- Elder Shen's welcome scroll (onboarding step 0) is answered. Runs last because it moves both inputs.
-- 7b. Storyline stages are fought on screen, in the arena.
phase("storyline arena")
do
	local where = "storyline arena"
	local config: any, techniques: any, entrance: any, dialogue: any = nil, nil, nil, nil
	asClient(function()
		config = requireModule(findPath(game, "ReplicatedStorage/Shared/StorylineConfig"))
		techniques = requireModule(findPath(game, "ReplicatedStorage/Shared/Techniques"))
		entrance = requireModule(METHODS.FindFirstChild(playerScripts, "BossEntrance"))
		dialogue = requireModule(METHODS.FindFirstChild(playerScripts, "StorylineDialogue"))
	end)
	local storyAction, storySync = remoteNamed("StorylineAction"), remoteNamed("StorylineSync")
	local storyResult = remoteNamed("StorylineResult")
	local start, action, finish = remoteNamed("BattleStart"), remoteNamed("BattleAction"), remoteNamed("BattleEnd")
	local function skipScenes()
		for _ = 1, 40 do
			if entrance.isPlaying() then
				press(findPath(playerGui, "BossEntrance/SkipCatcher"))
			elseif dialogue.isPlaying() then
				local skipButton = findPath(playerGui, "StorylineSkip/SkipPlaque")
				if skipButton then
					holdInput(skipButton, "InputBegan")
					ltask.wait(0.15)
					holdInput(skipButton, "InputEnded")
				end
			else
				break
			end
			ltask.wait(0.1)
		end
	end
	if not (config and techniques and entrance and dialogue and storyAction and storySync and storyResult) then
		fail(where, "Storyline modules or remotes not found")
	elseif not (start and action and finish) then
		fail(where, "battle remotes not found")
	else
		local gateBefore = S[player].attrs[INTRO_FINISHED]
		METHODS.SetAttribute(player, INTRO_FINISHED, true)

		-- 1. The real server. A new save has only stage 1 open, so that is the stage it is asked to fight:
		-- the fight must arrive on the arena's own remotes, and the Storyline result only after it ends.
		skipScenes()
		waitUntil(12, function()
			return liveStoryStart == nil or liveStoryEnd ~= nil
		end)
		-- 0. Reject path: with an arena Story fight queued or running, the server must not fight the
		-- Storyline stage at all, neither now nor after the arena fight ends.
		local challengeStage = remoteNamed("ChallengeStage")
		liveStoryStart, liveStoryEnd, liveStoryResult, liveArenaStory = nil, nil, nil, nil
		ltask.wait(3 / TIME_SCALE)
		asClient(function()
			challengeStage:FireServer(1)
			storyAction:FireServer("Challenge", 1)
		end)
		if not waitUntil(5, function()
			return liveArenaStory ~= nil
		end) then
			fail(where, "the arena Story challenge that should block the Storyline fight never started")
		else
			waitUntil(20, function()
				return liveArenaStory == "ended"
			end)
			ltask.wait(12 / TIME_SCALE)
			if liveArenaStory ~= "ended" then
				fail(where, "the arena Story fight never ended")
			elseif liveStoryStart ~= nil or liveStoryResult ~= nil then
				fail(where, "a Storyline stage challenged during an arena Story fight was still fought")
			end
		end
		skipScenes()
		liveStoryStart, liveStoryEnd, liveStoryResult = nil, nil, nil
		local firstBoss = config.getStage(1).boss.id
		local resultBeforeEnd = false
		local began = false
		for _ = 1, 4 do
			asClient(function()
				storyAction:FireServer("Challenge", 1)
			end)
			began = waitUntil(3, function()
				resultBeforeEnd = resultBeforeEnd or (liveStoryResult ~= nil and liveStoryEnd == nil)
				return liveStoryStart ~= nil
			end) and true or false
			if began then
				break
			end
		end
		if not began then
			fail(where, "challenging Storyline stage 1 sent no BattleStart for it")
		else
			local sent = liveStoryStart
			local boss = type(sent.enemies) == "table" and sent.enemies[1]
			if sent.mode ~= "story" or sent.stage ~= 1 then
				fail(where, `Storyline BattleStart has mode {sent.mode}, stage {sent.stage}`)
			elseif not boss or boss.isBoss ~= true or boss.techniqueId ~= firstBoss then
				fail(where, `Storyline BattleStart boss has techniqueId {boss and boss.techniqueId}, not {firstBoss}`)
			elseif not techniques.ByBoss[boss.techniqueId] then
				fail(where, `{boss.techniqueId} has no Techniques.ByBoss entry`)
			elseif sent.reward.gold ~= 0 or sent.reward.xp ~= 0 then
				fail(where, "a Storyline fight must not carry arena rewards")
			end
			local ended = waitUntil(20, function()
				resultBeforeEnd = resultBeforeEnd or (liveStoryResult ~= nil and liveStoryEnd == nil)
				return liveStoryEnd ~= nil and liveStoryResult ~= nil
			end)
			if not ended then
				fail(where, "the Storyline fight sent no BattleEnd and StorylineResult")
			elseif resultBeforeEnd then
				fail(where, "StorylineResult arrived before the fight's BattleEnd")
			elseif liveStoryResult.stage ~= 1 or liveStoryResult.outcome ~= liveStoryEnd.result then
				fail(
					where,
					`StorylineResult says {liveStoryResult.outcome}, the fight's BattleEnd says {liveStoryEnd.result}`
				)
			elseif liveStoryResult.firstClear and liveStoryResult.outcome ~= "victory" then
				fail(where, "only a victory may be a first clear")
			elseif (liveStoryResult.rewards ~= nil) ~= liveStoryResult.firstClear then
				fail(where, "rewards must come with the first clear only")
			elseif liveStoryEnd.rewards ~= nil or liveStoryEnd.levelUp ~= nil then
				fail(where, "a Storyline BattleEnd must not grant arena rewards")
			end
		end

		-- 2. The client, on an act finale. The server will not fight a finale on a new save, so the remotes
		-- are muted and the harness plays the server: a snapshot with the finale open, then its fight.
		skipScenes()
		for _, remote in S[S[start].parent].children do
			mutedRemotes[remote] = true
		end
		for _, remote in S[S[storySync].parent].children do
			mutedRemotes[remote] = true
		end
		-- The newest act's finale (Act XXIV).
		local act = config.Acts[#config.Acts]
		local finale = act.lastStage
		local stage = config.getStage(finale)
		local seen = {}
		for _, episode in config.Episodes do
			seen[episode.id] = true
		end
		local snapshot = { highestStage = finale - 1, hardStage = 0, seenEpisodes = seen, teamPower = 1 }
		toClient(storySync, snapshot)
		asClient(function()
			METHODS.SetAttribute(player, "ActivePanel", "Storyline")
		end)
		ltask.wait(SETTLE)
		toClient(storySync, snapshot)
		local storyGui = METHODS.FindFirstChild(playerGui, "StorylineScroll")
		local legacyTab = storyGui and METHODS.FindFirstChild(storyGui, "LegacyCampaignTab", true)
		if legacyTab then
			asClient(function()
				fireIfExists(legacyTab, "Activated", nil, 1)
			end)
			ltask.wait(SETTLE)
		else
			fail(where, "cannot select Legacy to test the legacy finale")
		end
		local row = storyGui and METHODS.FindFirstChild(storyGui, `Stage{finale}`, true)
		local button = row and METHODS.FindFirstChild(row, "Challenge")
		-- The finale is a Normal first clear: leave 險境 Hard mode if an earlier press switched to it, after
		-- checking the switch works both ways.
		local mode = storyGui and METHODS.FindFirstChild(storyGui, "Mode", true)
		if not mode then
			fail(where, "the Storyline panel has no Hard mode switch")
		else
			local before = mode.Text
			for _ = 1, 2 do
				spawnIn(clientCtx, function()
					fireIfExists(mode, "Activated", nil, 1)
				end)
				ltask.wait(SETTLE)
				if mode.Text == before then
					fail(where, `the Hard mode switch stayed on "{before}" with every stage cleared but the finale`)
				end
				before = mode.Text
			end
			if mode.Text == "Hard" then
				spawnIn(clientCtx, function()
					fireIfExists(mode, "Activated", nil, 1)
				end)
				ltask.wait(SETTLE)
			end
			if mode.Text ~= "Normal" then
				fail(where, `the Hard mode switch reads "{mode.Text}", not Normal`)
			end
		end
		if not button then
			fail(where, `no Challenge button for finale stage {finale}`)
		else
			spawnIn(clientCtx, function()
				fireIfExists(button, "Activated", nil, 1)
			end)
			local card = waitUntil(2, function()
				local gui = METHODS.FindFirstChild(playerGui, "BossEntrance")
				return if gui and gui.Enabled and S[gui].attrs.FinaleAct == act.number then gui else nil
			end)
			local cardHanzi = card and findPath(card, "Stage/NamePlate/Hanzi")
			if not card then
				fail(where, "the act finale showed no intro card")
			elseif
				not string.find(cardHanzi.Text, act.glyph, 1, true)
				or not string.find(cardHanzi.Text, stage.boss.hanzi, 1, true)
			then
				fail(where, `finale card reads "{cardHanzi.Text}", without the act hanzi and boss epithet`)
			else
				measureText(where, "finale card hanzi", cardHanzi, 26)
				measureText(where, "finale card act", findPath(card, "Stage/NamePlate/BossName"), 15)
				measureText(where, "finale card boss", findPath(card, "Stage/NamePlate/BossTitle"), 15)
				if card.IgnoreGuiInset or card.ScreenInsets == roblox.Enum.ScreenInsets.None then
					fail(where, "the finale card ignores the safe-area insets")
				end
				-- A tap in the first second does nothing; a tap after it skips the card.
				asClient(function()
					fireIfExists(findPath(card, "SkipCatcher"), "Activated", nil, 1)
				end)
				ltask.wait(0.5 / TIME_SCALE)
				if S[card].attrs.FinaleAct ~= act.number then
					fail(where, "the finale card was skipped inside its first second")
				end
				ltask.wait(1 / TIME_SCALE)
				asClient(function()
					fireIfExists(findPath(card, "SkipCatcher"), "Activated", nil, 1)
				end)
				if not waitUntil(1, function()
					return S[card].attrs.FinaleAct == nil
				end) then
					fail(where, "a tap after the first second did not skip the finale card")
				end
			end
			-- The boss entrance and the stage intro, then the panel steps aside for the arena.
			ltask.wait(0.05)
			skipScenes()
			if
				not waitUntil(3, function()
					return activePanel() == nil and not dialogue.isPlaying() and not entrance.isPlaying()
				end)
			then
				fail(where, `the Storyline panel stayed open over the fight (panel {activePanel()})`)
			end
			local bossId = stage.boss.id
			local technique = techniques.ByBoss[bossId]
			local id = 930001
			local function fighter(uid: string, side: string, hp: number, isBoss: boolean)
				return {
					uid = uid,
					name = if isBoss then stage.boss.name else "Lin Mei",
					faction = if isBoss then "Bandit" else "MountHua",
					weapon = "sword",
					side = side,
					slot = 1,
					hp = hp,
					maxHp = hp,
					isBoss = isBoss,
					energy = 0.5,
					techniqueId = if isBoss then bossId else nil,
				}
			end
			toClient(start, {
				id = id,
				mode = "story",
				stage = finale,
				stageName = stage.name,
				wave = 1,
				wavesPerStage = 1,
				roundCap = 15,
				allies = { fighter("a1", "ally", 500, false) },
				enemies = { fighter("e1", "enemy", 900, true) },
				reward = { gold = 0, gems = 0, scrolls = 0, xp = 0 },
				storyline = true,
			})
			toClient(action, {
				id = id,
				round = 1,
				action = {
					actor = "e1",
					kind = "charge",
					hits = {},
					techniqueId = bossId,
					charging = technique.chargeTurns,
					phase = 1,
				},
				fx = { faction = "Bandit", heroId = "", weapon = "sword", crit = false, ultimate = false },
				energy = { a1 = 0.5, e1 = 1 },
				charging = { e1 = technique.chargeTurns },
			})
			local field = findPath(playerGui, "MurimArena/Root/Field")
				or METHODS.FindFirstChild(METHODS.FindFirstChild(playerGui, "MurimArena"), "Field", true)
			local plaque = field and findPath(field, "CombatFeel/ChargePlaque")
			if
				not plaque
				or not waitUntil(2, function()
					return plaque.Visible and findPath(plaque, "Title").Text == "Gathering Force"
				end)
			then
				fail(where, `the charge plaque did not show {bossId}'s technique in the Storyline fight`)
			elseif findPath(plaque, "English").Text ~= technique.english then
				fail(where, `the charge plaque reads "{findPath(plaque, "English").Text}"`)
			end
			if activePanel() ~= nil then
				fail(where, `panel {activePanel()} is open over the Storyline fight`)
			end
			toClient(finish, {
				id = id,
				mode = "story",
				stage = finale,
				result = "victory",
				firstClear = false,
				storyline = true,
			})
			if plaque and not waitUntil(2, function()
				return not plaque.Visible
			end) then
				fail(where, "the charge plaque outlasted the Storyline fight")
			end
			if dialogue.isPlaying() or activePanel() ~= nil then
				fail(where, "the Story scene came back before the server's result")
			end
			toClient(storyResult, {
				stage = finale,
				hard = false,
				outcome = "victory",
				firstClear = true,
				rounds = 6,
				rewards = stage.rewards,
			})
			local banner = findPath(playerGui, "StorylineDialogue/Stage/Banner")
			if not waitUntil(2, function()
				return dialogue.isPlaying() and banner and banner.Visible
			end) then
				fail(where, "BattleEnd and the result did not hand back to the Story victory scene")
			elseif not string.find(banner.Text, "Victory · ", 1, true) then
				fail(where, `the victory scene shows "{banner.Text}", without the first-clear rewards`)
			elseif activePanel() ~= "Storyline" then
				fail(where, `after the fight the open panel is {activePanel()}, not Storyline`)
			end
			skipScenes()
			-- A replay of the cleared finale skips the card and keeps the boss entrance.
			waitUntil(2, function()
				return not dialogue.isPlaying() and button.Text ~= ""
			end)
			toClient(storySync, { highestStage = finale, hardStage = 0, seenEpisodes = seen, teamPower = 1 })
			ltask.wait(SETTLE)
			spawnIn(clientCtx, function()
				fireIfExists(button, "Activated", nil, 1)
			end)
			local entranceGui = METHODS.FindFirstChild(playerGui, "BossEntrance")
			if not waitUntil(2, function()
				return entrance.isPlaying()
			end) then
				fail(where, "replaying the finale played no boss entrance")
			elseif S[entranceGui].attrs.FinaleAct ~= nil then
				fail(where, "replaying a cleared finale showed the finale card again")
			end
			skipScenes()
			waitUntil(3, function()
				return activePanel() == nil and not dialogue.isPlaying() and not entrance.isPlaying()
			end)
			-- No fight follows (the remotes are muted): the client gives up and returns to the panel.
			waitUntil(3, function()
				return activePanel() == "Storyline"
			end)
		end
		asClient(function()
			METHODS.SetAttribute(player, "ActivePanel", "Battle")
		end)
		for remote in mutedRemotes do
			mutedRemotes[remote] = nil
		end
		asClient(function()
			storyAction:FireServer("Sync")
		end)
		METHODS.SetAttribute(player, INTRO_FINISHED, gateBefore)
		ltask.wait(SETTLE)
	end
end

phase("audio gate")
do
	local where = "audio gate"
	checkArenaSilent(where)
	asClient(function()
		METHODS.SetAttribute(player, "MurimStoryIntroDone", true)
		METHODS.SetAttribute(player, "OnboardingStep", 0)
	end)
	ltask.wait(0.05)
	checkArenaSilent(where .. " (welcome scroll still open)")
	asClient(function()
		METHODS.SetAttribute(player, "OnboardingStep", 1)
	end)
	ltask.wait(0.05)
	local group = arenaGroup()
	if S[player].attrs[INTRO_FINISHED] ~= true or not group or group.Volume ~= 1 then
		fail(where, "arena audio stayed gated after the opening scene and the welcome scroll were finished")
	end
end

-- Intro robustness: whatever happens to the film or the opening scene, the screen is given
-- back (nothing of the intro left in PlayerGui, the arena HUD enabled) and the audio gate opens. Each case
-- boots a fresh copy of DialogueUI, as a new join would.
phase("intro faults / returning player")
do
	local sync = remoteNamed("StateSync")
	local dialogueScript = starterScripts and METHODS.FindFirstChild(starterScripts, "DialogueUI")
	local cinematicModule = METHODS.FindFirstChild(playerScripts, "PrologueCinematic")
	local storyModule = findPath(game, "ReplicatedStorage/Shared/StoryPrologue")
	local shared = METHODS.FindFirstChild(METHODS.GetService(game, "ReplicatedStorage"), "Shared")
	local artModule = shared and METHODS.FindFirstChild(shared, "PrologueArt")
	local base: any = nil
	local latest: any = nil
	if sync then
		asClient(function()
			signalOf(sync, "OnClientEvent"):Connect(function(payload)
				base = base or payload
				latest = payload
			end)
		end)
		waitUntil(6, function()
			return base
		end)
	end
	if not (sync and dialogueScript and cinematicModule and artModule and storyModule and base) then
		fail("intro faults", "no StateSync, DialogueUI, PrologueCinematic or PrologueArt to drive")
	else
		local function known(): { [any]: boolean }
			local set = {}
			for _, child in S[playerGui].children do
				set[child] = true
			end
			return set
		end
		-- Intro screens that were not there `before`: the film, its Skip plaque, a new DialogueUI.
		local function introScreens(before: { [any]: boolean }): { any }
			local found = {}
			for _, child in S[playerGui].children do
				local name = S[child].name
				local intro = name == "PrologueCinematic"
					or name == "PrologueSkip"
					or name == "DialogueSkip"
					or name == "DialogueUI"
				if intro and not before[child] and not S[child].destroyed then
					table.insert(found, child)
				end
			end
			return found
		end
		local function names(list: { any }): string
			local out = {}
			for _, inst in list do
				table.insert(out, S[inst].name)
			end
			return table.concat(out, ", ")
		end
		local function join(prologueCompleted: boolean, tutorialSummonClaimed: boolean, onboardingStep: number)
			asClient(function()
				METHODS.SetAttribute(player, "MurimStoryIntroDone", nil)
				METHODS.SetAttribute(player, "MurimIntroAborted", nil)
				METHODS.SetAttribute(player, "OnboardingStep", onboardingStep)
			end)
			ltask.wait(0.05)
			local before = known()
			local copy = METHODS.Clone(dialogueScript)
			setParent(copy, playerScripts)
			runScript(copy, "client")
			ltask.wait(0.05)
			local payload = copyAcrossBoundary(base)
			payload.prologueCompleted, payload.tutorialSummonClaimed = prologueCompleted, tutorialSummonClaimed
			toClient(sync, payload)
			return before
		end
		local function checkPlayable(where: string)
			local arena = METHODS.FindFirstChild(playerGui, "MurimArena")
			local group = arenaGroup()
			if not arena or arena.Enabled == false then
				fail(where, "the arena HUD (PlayerGui.MurimArena) is not enabled")
			elseif S[player].attrs[INTRO_FINISHED] ~= true or not group or group.Volume ~= 1 then
				fail(
					where,
					`the audio gate stayed shut (intro finished = {S[player].attrs[INTRO_FINISHED]}, arena volume {group and group.Volume})`
				)
			end
		end
		-- Replaces one function of a client module with one that throws, as a stale or broken dependency would.
		local function breakMember(module: any, member: string, message: string): () -> ()
			local original: any = nil
			asClient(function()
				local exports = requireModule(module)
				original = exports[member]
				exports[member] = function()
					error(message)
				end
			end)
			return function()
				asClient(function()
					requireModule(module)[member] = original
				end)
			end
		end

		-- 1. The first illustration throws after the film and Skip plaque are mounted.
		-- It must clear both and still hand the screen to the opening dialogue.
		local where = "intro fault: film"
		local restore = breakMember(artModule, "draw", "injected illustration fault")
		local before = join(false, false, 0)
		local handed = waitUntil(3, function()
			local screens = introScreens(before)
			local dialogue: any = nil
			for _, screen in screens do
				local name = S[screen].name
				if name == "PrologueCinematic" or name == "PrologueSkip" then
					return nil
				elseif name == "DialogueUI" and screen.Enabled == true then
					dialogue = screen
				end
			end
			return dialogue
		end)
		restore()
		if not handed then
			fail(
				where,
				`a film that throws must clear itself and hand over to the opening dialogue; left on screen: {names(
					introScreens(before)
				)}`
			)
		end
		for _, screen in introScreens(before) do
			METHODS.Destroy(screen)
		end

		-- 2. The opening conversation fails after mounting: close the overlays and let the player proceed.
		where = "intro fault: opening scene"
		restore = breakMember(storyModule, "getSpeaker", "injected dialogue fault")
		before = join(true, false, 0)
		local cleared = waitUntil(3, function()
			return #introScreens(before) == 0 and S[player].attrs[INTRO_FINISHED] == true
		end)
		restore()
		if not cleared then
			fail(
				where,
				`a broken opening scene must be closed and open the gate; left on screen: {names(introScreens(before))}`
			)
		end
		checkPlayable(where)

		-- 3. A returning player (prologue and tutorial summon done, past the welcome scroll) gets no intro.
		-- The server is told first, so its own StateSync agrees with the profile being joined.
		where = "returning player"
		local complete, summon = remoteNamed("CompletePrologue"), remoteNamed("RequestTutorialSummon")
		if complete and summon then
			asClient(function()
				complete:FireServer()
				summon:FireServer()
			end)
		end
		local returning = waitUntil(6, function()
			return latest and latest.prologueCompleted == true and latest.tutorialSummonClaimed == true
		end)
		if not returning then
			fail(where, "the server never reported the prologue and tutorial summon as done")
		end
		before = join(true, true, 1)
		ltask.wait(0.3)
		local shown = introScreens(before)
		if #shown > 0 then
			fail(where, `a returning player was shown the intro again: {names(shown)}`)
		elseif S[player].attrs.MurimIntroAborted == true then
			fail(where, "the intro reported a fault for a returning player")
		end
		checkPlayable(where)
	end
end

if LAYOUT then
	local class = S[player].attrs.ViewportClass
	local expected = if PHONE then "phone" elseif VIEW_W < 1200 then "tablet" else "desktop"
	if class ~= expected then
		fail("viewport", `ViewportClass is {tostring(class)}, expected {expected} at {VIEW_W}x{VIEW_H}`)
	end
	print(`-- measurements at {VIEW_W}x{VIEW_H}`)
	for _, line in measurements do
		print("   " .. line)
	end
	print(
		`layout {VIEW_W}x{VIEW_H} ({tostring(class)}): {layoutChecks} panel boxes inside the viewport, {touchChecks} touch targets, smallest {if touchChecks
				> 0
			then math.floor(smallestTouch)
			else 0}px`
	)
end
print(
	`smoke: {serverScripts} server scripts, {clientScripts} client scripts, {#S[playerGui].children} ScreenGuis, {pressed} button presses, {math.floor(
		gameClock()
	)}s of game time`
)
if #failures > 0 then
	print(`smoke: {#failures} failure(s)`)
	for index, failure in failures do
		print(`\n[{index}] {failure.where}\n{failure.message}`)
	end
	process.exit(1)
end
print("smoke: OK")
process.exit(0)
