--!strict

local fs = require("@lune/fs")

local hall = fs.readFile("src/StarterPlayer/StarterPlayerScripts/SummoningHallUI.client.luau")
local service = fs.readFile("src/ServerScriptService/CultivationService.server.luau")
local function has(source: string, fragment: string)
	assert(string.find(source, fragment, 1, true), "missing " .. fragment)
end

has(hall, "count == SummoningConfig.SINGLE_COUNT and starterAvailable and not showLimited")
has(hall, "RemotesModule.GetRemote(RemotesModule.RequestTutorialSummon):FireServer()")
has(hall, "local availableStarter = state.tutorialSummonClaimed == false")
has(service, "if not state or state.tutorialSummonClaimed then")
has(service, "state.tutorialSummonClaimed = true")
has(service, "grantPulls(player, state, pulls, true)")
print("optional recruitment: the starter pack is deliberate and server-checked")
