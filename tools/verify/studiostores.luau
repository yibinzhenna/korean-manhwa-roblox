--!strict

-- Studio stores verifier (`lune run tools/verify/studiostores.luau`).
--
-- Loads the real StudioStores against a fake `game` and checks which DataStoreService the shared stores
-- get: Roblox's own in the live game and in a Studio that can reach the stores, an in-memory stand-in
-- (announced once) in a Studio that cannot. Then checks the stand-in behaves like the calls the game makes.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local failures: { string } = {}
local checks = 0
local function check(condition: any, message: string)
	checks += 1
	if not condition then
		table.insert(failures, message)
	end
end
local function equal(actual: any, expected: any, what: string)
	check(actual == expected, `{what}: got {tostring(actual)}, expected {tostring(expected)}`)
end

local PATH = "src/ServerScriptService/Persistence/StudioStores.luau"
local source = fs.readFile(PATH)

-- One fresh copy of the module in a world that is or is not Studio, with stores that fail with `fault`.
local function boot(studio: boolean, fault: string?): (any, any, { string }, () -> number)
	local warnings: { string } = {}
	local probes = 0
	local real = {
		GetDataStore = function(): any
			return {
				GetAsync = function(): any
					probes += 1
					if fault then
						error(fault)
					end
					return nil
				end,
			}
		end,
	}
	local services: { [string]: any } = {
		RunService = {
			IsStudio = function(): boolean
				return studio
			end,
		},
		DataStoreService = real,
	}
	local module = luau.load(luau.compile(source), {
		debugName = PATH,
		environment = {
			game = {
				GetService = function(_: any, name: string): any
					return services[name]
				end,
			},
			warn = function(message: string)
				table.insert(warnings, message)
			end,
		},
	})()
	return module, real, warnings, function(): number
		return probes
	end
end

local ACCESS =
	"502: API Services rejected request with error. Error code: 7 Reason: Studio access to APIs is not allowed."

do
	local module, real, warnings, probes = boot(false, ACCESS)
	equal(module.service(), real, "live game uses Roblox's service")
	equal(probes(), 0, "live game spends no call probing")
	equal(#warnings, 0, "live game prints nothing")
end
do
	local module, real, warnings = boot(true, nil)
	equal(module.service(), real, "Studio with API access uses Roblox's service")
	equal(#warnings, 0, "Studio with API access prints nothing")
end
do
	-- A passing outage is not a reason to stop saving for the whole session.
	local module, real, warnings = boot(true, "503: Service unavailable")
	equal(module.service(), real, "Studio with an unrelated store error keeps Roblox's service")
	equal(#warnings, 0, "an unrelated store error prints nothing here")
end
for _, fault in
	{
		ACCESS,
		"StudioAccessToApisNotAllowed",
		"You must publish this place to the web to access DataStore.",
	}
do
	local module, real, warnings, probes = boot(true, fault)
	local service = module.service()
	check(service ~= real, `blocked Studio gets the stand-in ({fault})`)
	equal(module.service(), service, "the choice is made once")
	equal(probes(), 1, "one probe call")
	equal(#warnings, 1, "one line in the Output")
	check(string.find(warnings[1] or "", "Enable Studio Access to API Services", 1, true), "the line names the setting")
	equal(service:GetDataStore("A"), service:GetDataStore("A"), "the same name is the same store")
	check(service:GetDataStore("A") ~= service:GetDataStore("B"), "another name is another store")
end

-- The stand-in store.
local module = boot(true, ACCESS)
local service = module.memoryService()
local store = service:GetDataStore("Plain")
equal(store:GetAsync("k"), nil, "a missing key reads nil")
local value = { n = 1, inner = { 2 } }
store:SetAsync("k", value)
value.n = 9
value.inner[1] = 9
local read = store:GetAsync("k")
equal(read.n, 1, "SetAsync copies the value in")
equal(read.inner[1], 2, "SetAsync copies nested values in")
read.n = 7
equal(store:GetAsync("k").n, 1, "GetAsync copies the value out")
local seen: any = nil
local result = store:UpdateAsync("k", function(old: any): any
	seen = old.n
	old.n += 1
	return old
end)
equal(seen, 1, "UpdateAsync passes the stored value")
equal(result.n, 2, "UpdateAsync returns the new value")
equal(store:GetAsync("k").n, 2, "UpdateAsync stores the new value")
store:UpdateAsync("k", function(): any
	return nil
end)
equal(store:GetAsync("k").n, 2, "UpdateAsync returning nil cancels the write")
store:UpdateAsync("fresh", function(old: any): any
	equal(old, nil, "UpdateAsync on a missing key passes nil")
	return 5
end)
equal(store:GetAsync("fresh"), 5, "UpdateAsync creates a key")
equal(store:RemoveAsync("fresh"), 5, "RemoveAsync returns the old value")
equal(store:GetAsync("fresh"), nil, "RemoveAsync removes the key")

local ordered = service:GetOrderedDataStore("Rank")
for key, score in { a = 30, b = 10, c = 20, d = 40 } do
	ordered:SetAsync(key, score)
end
local pages = ordered:GetSortedAsync(false, 3)
local page = pages:GetCurrentPage()
equal(#page, 3, "page size limits the rows")
equal(page[1].key, "d", "descending: highest first")
equal(page[1].value, 40, "rows carry the value")
equal(page[3].key, "c", "descending: third")
check(pages.IsFinished, "one page only")
page = ordered:GetSortedAsync(true, 10):GetCurrentPage()
equal(#page, 4, "ascending: every row")
equal(page[1].key, "b", "ascending: lowest first")
page = ordered:GetSortedAsync(false, 10, 15, 30):GetCurrentPage()
equal(#page, 2, "min and max bound the rows")
equal(page[1].key, "a", "bounded: highest in range first")

-- Every shared store goes through StudioStores.
for _, path in
	{
		"src/ServerScriptService/Leaderboards/Leaderboards.server.luau",
		"src/ServerScriptService/Duels.server.luau",
		"src/ServerScriptService/DuelLog.luau",
		"src/ServerScriptService/RaidWorld.luau",
		"src/ServerScriptService/Alliance/Alliance.server.luau",
		"src/ServerScriptService/Festival.server.luau",
		"src/ServerScriptService/Redeem/Redeem.server.luau",
	}
do
	local text = fs.readFile(path)
	check(string.find(text, "local DataStoreService = StudioStores.service()", 1, true), `{path} uses StudioStores`)
	check(not string.find(text, 'GetService("DataStoreService")', 1, true), `{path} does not take the raw service`)
end

if #failures > 0 then
	for _, failure in failures do
		print(`  {failure}`)
	end
	print(`studiostores: {#failures} problem(s)`)
	process.exit(1)
end
print(`studiostores: a blocked Studio gets in-memory stores and one Output line, {checks} checks`)
print("studiostores: OK")
