--!strict

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end
local function equal(actual: any, expected: any, message: string)
	check(actual == expected, `{message}: expected {tostring(expected)}, got {tostring(actual)}`)
end

local shared = "src/ReplicatedStorage/Shared/"
local configSource = fs.readFile(shared .. "SeasonArcConfig.luau")
local serverSource = fs.readFile("src/ServerScriptService/SeasonArc.server.luau")
local agendaSource = fs.readFile("src/StarterPlayer/StarterPlayerScripts/AgendaUI.client.luau")
local phoneSource = fs.readFile(shared .. "PhoneSheet.luau")

local function load(source: string, name: string, environment: { [string]: any }?)
	return luau.load(source, { debugName = name, environment = environment })()
end

local Config = load(configSource, "SeasonArcConfig") :: any
local registry = Config.Registry
local id = "seoul_crossing_r1"
local run = assert(Config.getRun(registry, id))
local arc = registry.arcs[run.arcId]
local start, finish = run.startsAt, run.endsAt
local nextRun = { runId = "seoul_crossing_r2", arcId = arc.arcId, startsAt = finish, endsAt = finish + 300 }
local extended = assert(Config.validateRegistry({ arc }, { run, nextRun }))
local oldBuild = assert(Config.validateRegistry({ arc }, {}))

equal(arc.arcId, "seoul_crossing", "content ID")
equal(arc.title, "Seoul Crossing", "content title")
equal(table.concat(arc.worldIds, ","), "world_lookism,world_eleceed", "featured world IDs")
local campaignSource = fs.readFile(shared .. "TowerCampaignConfig.luau")
for _, worldId in arc.worldIds do
	check(
		campaignSource:match('id%s*=%s*"' .. worldId .. '".-%sname%s*=%s*"' .. Config.WorldNames[worldId] .. '"'),
		`world {worldId} and its display name occur in the campaign catalog`
	)
end
for _, immutable in { registry, registry.arcs, registry.runs, arc, arc.worldIds, run } do
	check(table.isfrozen(immutable), "registry data is frozen")
end
equal(Config.validateRegistry({ arc, arc }, { run }), nil, "duplicate arc IDs")
equal(Config.validateRegistry({ arc }, { run, run }), nil, "duplicate run IDs")
equal(Config.validateRegistry({}, { run }), nil, "unknown arc reference")
equal(Config.validateRegistry({ { arcId = "arc", title = "Arc", worldIds = { "other" } } }, {}), nil, "unknown world")
equal(
	Config.validateRegistry(
		{ arc },
		{ run, { runId = "overlap", arcId = arc.arcId, startsAt = start - 1, endsAt = start + 1 } }
	),
	nil,
	"overlapping windows"
)
for _, badStart in { math.huge, -math.huge, 0 / 0, start + 0.5, finish, finish + 1, "1" } do
	local invalid = table.clone(run)
	invalid.startsAt = badStart
	equal(Config.validateRegistry({ arc }, { invalid }), nil, `invalid start {tostring(badStart)}`)
end
for _, badEnd in { math.huge, 0 / 0, finish + 0.5 } do
	local invalid = table.clone(run)
	invalid.endsAt = badEnd
	equal(Config.validateRegistry({ arc }, { invalid }), nil, `invalid end {tostring(badEnd)}`)
end

local enabled = { revision = 1, runId = id }
local disabled = { revision = 2 }
local control = assert(Config.validateControl(registry, enabled))
for _, now in { start - 1, start, finish - 1, finish } do
	local expected = if start <= now and now < finish then run else nil
	equal(Config.select(registry, control, now), expected, `select at offset {now - start}`)
	equal(Config.select(oldBuild, control, now), nil, "older registry does not recognize a run")
end
for _, raw in
	{
		false,
		{},
		{ revision = 0 },
		{ revision = -1 },
		{ revision = 1.5 },
		{ revision = math.huge },
		{ revision = 0 / 0 },
		{ revision = "1" },
		{ revision = 1, runId = false },
		{ revision = 1, runId = "" },
		{ revision = 1, runId = "unknown" },
		{ revision = 1, runId = id, endsAt = finish },
	}
do
	equal(Config.validateControl(registry, raw), nil, "invalid live control")
end
equal(Config.validateControl(oldBuild, enabled), nil, "unknown on an older build")
equal(Config.validateControl(registry, disabled).revision, 2, "valid disable")

local function accept(state: any, raw: any, clock: number)
	return Config.acceptRead(registry, state, raw, start + clock, clock)
end
local function active(state: any, clock: number)
	return Config.active(registry, state, start + clock, clock)
end
local first = accept({}, enabled, 0)
equal(active(accept({}, nil, 0), 0), nil, "empty startup")
equal(Config.encode(active(first, 0)), Config.encode(active(accept({}, enabled, 0), 0)), "two servers agree")
equal(
	Config.active(oldBuild, Config.acceptRead(oldBuild, {}, enabled, start, 0), start, 0),
	nil,
	"older build stays hidden"
)
equal(active(first, 119).leaseUntil, start + 120, "cached read still usable at 119s")
equal(active(first, 120), nil, "exact lease expiry")
equal(Config.active(registry, first, start + 1, 120), nil, "wall clock moving slowly cannot extend freshness")
local renewed = accept(first, { revision = 1, runId = id }, 60)
equal(active(renewed, 120).leaseUntil, start + 180, "identical read renews freshness")
local stopped = accept(renewed, disabled, 65)
equal(active(stopped, 65), nil, "higher revision disables")
equal(accept(stopped, enabled, 70), stopped, "stale enable after disable ignored")
equal(accept(renewed, { revision = 1 - 0.5 }, 70).freshUntil, nil, "malformed successful read clears freshness")
equal(active(accept(renewed, nil, 70), 70), nil, "missing successful read clears the display")
local skew = accept(renewed, { revision = 3, runId = nextRun.runId }, 70)
equal(active(skew, 70), nil, "newer unknown selection hides previous display")
equal(accept(skew, enabled, 71), skew, "older selection cannot revive previous display")
local conflict = accept(renewed, { revision = 1 }, 70)
equal(active(conflict, 70), nil, "conflicting duplicate fails closed")
equal(active(accept(conflict, enabled, 80), 80), nil, "matching duplicate cannot clear conflict")
equal(
	active(accept(conflict, { revision = 2, runId = "unknown" }, 85), 85),
	nil,
	"unknown revision cannot clear conflict"
)
equal(active(accept(conflict, { revision = 2, runId = id }, 90), 90).runId, id, "higher valid revision clears conflict")
local nearEnd = Config.acceptRead(registry, {}, enabled, finish - 2, 0)
equal(Config.active(registry, nearEnd, finish - 1, 1).leaseUntil, finish, "lease is bounded by run end")
equal(Config.active(registry, nearEnd, finish, 2), nil, "fresh lease cannot extend run")

local encoded = Config.encode(active(first, 0))
equal(Config.decode(registry, encoded).runId, id, "wire run id")
equal(Config.decode(registry, encoded).endsAt, finish, "wire end timestamp")
equal(Config.decode(registry, encoded).leaseUntil, start + 120, "wire lease timestamp")
equal(Config.decode(oldBuild, encoded), nil, "older client rejects unknown run")
for _, raw in
	{
		false,
		"",
		"bad",
		encoded .. "|junk",
		`{id}|{finish + 1}|{finish}`,
		`{id}|{finish}|{finish + 1}`,
		`{id}|{finish}|{start}`,
		`{id}|{finish}|1.0`,
	}
do
	equal(Config.decode(registry, raw), nil, "invalid replicated value")
end

-- Drive the real server script with two coroutine loops and independently controlled wall/lease clocks.
local function bootServer(epoch: number, fetch: (number) -> any)
	local clock, reads = 0, 0
	local value: string? = nil
	local timers: { { thread: thread, wake: number } } = {}
	local function resume(thread: thread)
		local ok, delay = coroutine.resume(thread)
		assert(ok, tostring(delay))
		if type(delay) == "number" then
			table.insert(timers, { thread = thread, wake = clock + delay })
		end
	end
	local storage = { Shared = { SeasonArcConfig = Config } }
	function storage:SetAttribute(name: string, packed: string)
		assert(name == "ActiveSeasonArc" and type(packed) == "string")
		value = packed
	end
	local stores = {
		service = function()
			return {
				GetDataStore = function(_, name)
					assert(name == "LiveConfigV1")
					return {
						GetAsync = function(_, key)
							assert(key == "seasonArc")
							reads += 1
							return fetch(reads)
						end,
					}
				end,
			}
		end,
	}
	load(serverSource, "SeasonArc.server", {
		game = {
			GetService = function(_, name)
				assert(name == "ReplicatedStorage")
				return storage
			end,
		},
		script = { Parent = { Persistence = { StudioStores = stores } } },
		require = function(module)
			return module
		end,
		warn = function() end,
		os = {
			time = function()
				return epoch + clock
			end,
			clock = function()
				return clock
			end,
		},
		task = {
			spawn = function(callback)
				resume(coroutine.create(callback))
			end,
			wait = coroutine.yield,
		},
	})
	return {
		read = function()
			return value
		end,
		reads = function()
			return reads
		end,
		advance = function(to: number)
			while clock < to do
				clock += 1
				local i = #timers
				while i > 0 do
					local timer = timers[i]
					if timer.wake <= clock then
						table.remove(timers, i)
						resume(timer.thread)
					end
					i -= 1
				end
			end
		end,
	}
end

local empty = bootServer(start, function()
	return nil
end)
equal(empty.read(), "", "server starts disabled with no store data")
equal(empty.reads(), 1, "server reads on startup")
local server = bootServer(start - 1, function(reads)
	if reads == 1 then
		return enabled
	elseif reads == 2 then
		error("transient store error")
	end
	return coroutine.yield("hung fetch")
end)
equal(server.read(), "", "server hides a future run")
server.advance(1)
equal(Config.decode(registry, server.read()).runId, id, "local check shows the run at its start")
server.advance(119)
equal(server.reads(), 2, "server polls after a minute")
check(server.read() ~= "", "server keeps leased data during a transient outage")
server.advance(120)
equal(server.reads(), 3, "third read is pending")
equal(server.read(), "", "hung fetch cannot delay expiry")
server.advance(250)
equal(server.reads(), 3, "hung fetch does not overlap another read")
equal(server.read(), "", "hung fetch cannot revive the display")
local rollback = bootServer(start, function(reads)
	return if reads == 2 then disabled else enabled
end)
equal(rollback.read(), encoded, "startup republishes a known active selection")
rollback.advance(60)
equal(rollback.read(), "", "higher disable clears on next poll")
rollback.advance(120)
equal(rollback.read(), "", "stale response leaves rollback in place")
local ending = bootServer(finish - 1, function()
	return enabled
end)
check(ending.read() ~= "", "a server can start on the last second")
ending.advance(1)
equal(ending.read(), "", "local check clears the run at its end")

-- Run the real Today script and PhoneSheet against a small GUI fixture. Snapshot jobs are outside this card.
local function signal()
	local listeners = {}
	return {
		Connect = function(_, callback)
			table.insert(listeners, callback)
		end,
		fire = function(_, ...)
			for _, callback in listeners do
				callback(...)
			end
		end,
	}
end

local function bootToday(width: number, height: number, initial: string, now: number, buildRegistry: any?)
	local objects: { any } = {}
	local function new(class: string): any
		local changed: { [string]: any } = {}
		local object: any = {
			ClassName = class,
			Visible = true,
			ZIndex = 1,
			Activated = signal(),
			DescendantAdded = signal(),
			GetPropertyChangedSignal = function(_, key)
				changed[key] = changed[key] or signal()
				return changed[key]
			end,
			IsA = function(self, name)
				return self.ClassName == name
			end,
			FindFirstAncestorWhichIsA = function(self, name)
				local parent = self.Parent
				while parent do
					if parent.ClassName == name then
						return parent
					end
					parent = parent.Parent
				end
				return nil
			end,
			GetDescendants = function()
				return {}
			end,
			SetAttribute = function() end,
		}
		table.insert(objects, object)
		return object
	end
	local function find(name: string, parent: any?): any
		for _, object in objects do
			if object.Name == name and (not parent or object.Parent == parent) then
				return object
			end
		end
		error(`missing GUI object {name}`)
	end
	local function frame(parent: any, opts: any): any
		local object = new("Frame")
		object.Name, object.Parent = opts.name, parent
		object.Position, object.Size = opts.position, opts.size
		object.AnchorPoint = opts.anchorPoint
		return object
	end

	local playerGui = new("PlayerGui")
	local alertValue: number? = nil
	local writes = 0
	local player = {
		WaitForChild = function()
			return playerGui
		end,
		GetAttribute = function()
			return nil
		end,
		GetAttributeChangedSignal = signal,
		SetAttribute = function(_, name, value)
			assert(name == "TodayAlerts")
			alertValue = value
			writes += 1
		end,
	}
	local route: any
	local viewport = {
		isPhone = function()
			return math.min(width, height) <= 500
		end,
		safeSize = function()
			return roblox.Vector2.new(width, height)
		end,
		onChanged = function() end,
		topbar = function()
			return { Min = roblox.Vector2.zero }
		end,
		insets = function()
			return { top = 0, left = 0 }
		end,
		GAP_MIN = 8,
		TOUCH_MIN = 44,
	}
	local rows = {}
	for _, rowId in { "bounty", "deal", "tower", "week", "raid", "rush", "duel", "season", "feat" } do
		table.insert(rows, { id = rowId, panel = rowId, name = rowId, text = "" })
	end
	local clientConfig = table.clone(Config)
	clientConfig.Registry = buildRegistry or registry
	local sharedModules = setmetatable({
		SeasonArcConfig = clientConfig,
		AgendaConfig = {
			PANEL_NAME = "Agenda",
			ALERT_ATTRIBUTE = "TodayAlerts",
			build = function()
				return rows
			end,
			alerts = function()
				return 2
			end,
		},
		CompanionConfig = {
			readCount = function()
				return 0
			end,
			describe = function()
				return ""
			end,
		},
		TowerCampaignConfig = { WORLD_COUNT = 7 },
		UITheme = {
			Webtoon = { Colors = {}, Faces = {}, TextSize = { Caption = 15 } },
			Glyphs = {},
			TextSize = { Heading = 22 },
		},
		WebtoonPanel = {
			frame = frame,
			dress = function() end,
			button = function() end,
			isReducedMotion = function()
				return true
			end,
		},
		Viewport = viewport,
		MurimFrame = { ROLLER_HEIGHT = 16 },
		PanelRouter = {
			backdrop = function(parent)
				return frame(parent, {})
			end,
			hide = function(shade)
				shade.Visible = false
			end,
			register = function(_, attrs)
				route = attrs
			end,
		},
		InfoTip = { attachBeside = function() end },
	}, {
		__index = function()
			return {}
		end,
	})
	local changed = signal()
	local value = initial
	local heartbeat = signal()
	local services = {
		GuiService = {},
		Players = { LocalPlayer = player },
		ReplicatedStorage = {
			Shared = sharedModules,
			BountyRemotes = {},
			GetAttribute = function(_, name)
				assert(name == "ActiveSeasonArc")
				return value
			end,
			GetAttributeChangedSignal = function(_, name)
				assert(name == "ActiveSeasonArc")
				return changed
			end,
		},
		RunService = { Heartbeat = heartbeat },
		SocialService = {},
		TweenService = {},
		UserInputService = { InputBegan = signal() },
		Workspace = {
			GetServerTimeNow = function()
				return now
			end,
			GetPropertyChangedSignal = signal,
		},
	}
	local env = {
		game = {
			GetService = function(_, name)
				return assert(services[name])
			end,
		},
		script = { Parent = sharedModules },
		require = function(module)
			return assert(module)
		end,
		Instance = { new = new },
		Color3 = roblox.Color3,
		Enum = roblox.Enum,
		UDim2 = roblox.UDim2,
		Vector2 = roblox.Vector2,
		TweenInfo = {
			new = function(duration)
				return { Time = duration }
			end,
		},
		os = {
			time = function()
				error("Today used a device wall clock intentionally set to the wrong time")
			end,
			clock = function()
				return 0
			end,
		},
		task = { spawn = function() end },
	}
	sharedModules.PhoneSheet = load(phoneSource, "PhoneSheet", env)
	load(agendaSource, "AgendaUI", env)
	local board = find("AgendaBoard")
	local card = find("SeasonArc", board)
	return {
		card = card,
		board = board,
		title = find("Title", card),
		worlds = find("Worlds", card),
		countdown = find("Countdown", card),
		heading = find("DailyHeading", board),
		lastRow = find("Row9", board),
		find = find,
		open = route.onOpen,
		close = route.onClose,
		alerts = function()
			return alertValue, writes
		end,
		setNow = function(nextNow: number)
			now = nextNow
		end,
		tick = function()
			heartbeat:fire(1)
		end,
		replicate = function(packed: string)
			value = packed
			changed:fire()
		end,
	}
end

local replacement = Config.encode(
	Config.active(
		extended,
		Config.acceptRead(extended, {}, { revision = 2, runId = nextRun.runId }, finish, 0),
		finish,
		0
	)
)
for _, viewportSize in { { 1280, 720 }, { 390, 844 }, { 320, 568 } } do
	local width, height = table.unpack(viewportSize)
	local today = bootToday(width, height, encoded, start + 1)
	check(today.card.Visible, "late join reads replicated selection at boot")
	today.open()
	equal(today.title.Text, "Seoul Crossing", "card title")
	equal(today.worlds.Text, "Lookism · Eleceed", "featured worlds")
	equal(today.countdown.Text, "Ends in 59m 59s", "countdown shows the window end")
	local boardWidth = today.board.Size.X.Offset
	local cardRight = today.card.Position.X.Offset + boardWidth + today.card.Size.X.Offset
	check(cardRight <= boardWidth and boardWidth <= width, "season card fits the board and viewport")
	for _, label in { today.title, today.worlds, today.countdown } do
		check(label.TextSize >= 15, "season copy has readable text size")
		check(label.Position.Y.Offset + label.Size.Y.Offset <= today.card.Size.Y.Offset, "label fits the card")
	end
	check(
		today.heading.Position.Y.Offset > today.card.Position.Y.Offset + today.card.Size.Y.Offset,
		"rows clear the card"
	)
	if width <= 500 then
		local canvas = today.find("Scroll").CanvasSize.Y.Offset
		check(
			canvas >= today.lastRow.Position.Y.Offset + today.lastRow.Size.Y.Offset,
			"phone can scroll to the last row"
		)
		check(canvas >= today.board.Size.Y.Offset, "phone canvas contains the board")
	end
	local alerts, writes = today.alerts()
	today.setNow(start + 2)
	today.tick()
	equal(today.countdown.Text, "Ends in 59m 58s", "visible countdown ticks")
	local _, tickWrites = today.alerts()
	equal(tickWrites, writes, "season countdown does not write the Today count")
	today.close()
	today.setNow(start + 120)
	today.open()
	local _, reopenWrites = today.alerts()
	check(not today.card.Visible, "reopening checks the lease without a new attribute update")
	equal(today.heading.Position.Y.Offset, 162, "hidden card reserves no space")
	today.setNow(finish - 1)
	today.replicate(Config.encode(Config.active(registry, nearEnd, finish - 1, 1)))
	equal(today.countdown.Text, "Ends in 0m 01s", "attribute change immediately restores a valid card")
	today.setNow(finish)
	today.tick()
	check(not today.card.Visible, "client hides at the exact end before the attribute clears")
	today.replicate(replacement)
	check(not today.card.Visible, "older Today hides a replacement run it does not recognize")
	today.replicate("bad")
	check(not today.card.Visible, "malformed attribute remains hidden")
	local currentAlerts, currentWrites = today.alerts()
	equal(currentAlerts, alerts, "season card leaves the Today count alone")
	equal(currentWrites, reopenWrites, "season card transitions never write the Today count")
end

local upcoming = bootToday(390, 844, "", start - 1)
upcoming.open()
check(not upcoming.card.Visible, "unset control leaves Today inactive")
upcoming.setNow(start)
upcoming.tick()
check(not upcoming.card.Visible, "client time alone cannot activate a run")
upcoming.replicate(encoded)
check(upcoming.card.Visible, "start boundary becomes visible upon server publication")
upcoming.setNow(start + 120)
upcoming.tick()
check(not upcoming.card.Visible, "lease expiry hides the open card even without replication")

local crossing =
	bootToday(320, 568, Config.encode(Config.active(registry, nearEnd, finish - 1, 1)), finish - 1, extended)
crossing.open()
equal(crossing.countdown.Text, "Ends in 0m 01s", "Today starts with the ending run")
crossing.setNow(finish)
crossing.replicate(replacement)
check(crossing.card.Visible, "Today stays visible as one known run replaces another")
equal(crossing.countdown.Text, "Ends in 5m 00s", "new run uses its own timestamp")
crossing.replicate("bad")
check(not crossing.card.Visible, "a malformed publication clears a visible card")
crossing.replicate(replacement)
crossing.replicate("")
check(not crossing.card.Visible, "an empty publication clears a visible card")

-- Runtime fakes expose only the store read and replicated attribute. Also check dormant paths in source.
local _, publications = serverSource:gsub(":SetAttribute%(", "")
equal(publications, 1, "single server attribute publication site")
for _, forbidden in
	{
		"FireServer",
		"FireClient",
		"RemoteEvent",
		"RemoteFunction",
		"Purchase",
		"Profile",
		"Grant",
		"SetAsync",
		"UpdateAsync",
		"RemoveAsync",
		"IncrementAsync",
	}
do
	check(not serverSource:find(forbidden, 1, true), `server has no {forbidden} path`)
	check(not configSource:find(forbidden, 1, true), `config has no {forbidden} path`)
end
local _, remotes = agendaSource:gsub(":FireServer%(", "")
equal(remotes, 4, "Today still has only its four existing remote calls")
for _, source in { configSource, serverSource, agendaSource, fs.readFile("tools/verify/seasonalarc.luau") } do
	check(not source:find("rbx" .. "assetid", 1, true), "feature source has no asset references")
	local hanzi = false
	for _, code in utf8.codes(source) do
		if code >= 0x4E00 and code <= 0x9FFF then
			hanzi = true
			break
		end
	end
	check(not hanzi, "feature source has no Hanzi codepoints")
end

print(`seasonalarc: {checks} checks`)
if #failures > 0 then
	for _, failure in failures do
		print("  " .. failure)
	end
	process.exit(1)
end
print("seasonalarc: OK")
