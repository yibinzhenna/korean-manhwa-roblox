--!strict

-- 節慶 Live festival: the server side. Reads the live festival (FestivalConfig, data store LIVE_STORE key
-- LIVE_KEY) at start and every LIVE_REFRESH_SECONDS, applies it to this server's FestivalConfig — which the
-- Tower, Duels and Boss Rush services already use to scale their grants — and shares it with clients through
-- a ReplicatedStorage attribute so their panels show the same festival. Read only: nothing is written to
-- the store, no remote is created and nothing is saved. A failed read keeps the festival as it was.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local FestivalConfig = require(ReplicatedStorage.Shared.FestivalConfig)
local StudioStores = require(script.Parent.Persistence.StudioStores)

-- Roblox's service, or an in-memory stand-in in a Studio playtest that cannot reach the data stores.
local DataStoreService = StudioStores.service()

local warned = false

local function refresh()
	local ok, result = pcall(function(): unknown
		return DataStoreService:GetDataStore(FestivalConfig.LIVE_STORE):GetAsync(FestivalConfig.LIVE_KEY)
	end)
	if ok then
		FestivalConfig.setLive(result)
		ReplicatedStorage:SetAttribute(
			FestivalConfig.LIVE_ATTRIBUTE,
			FestivalConfig.encodeLive(FestivalConfig.getLive())
		)
	elseif not warned then
		warned = true
		warn(`[Festival] reading the live festival failed: {result}`)
	end
end

task.spawn(function()
	while true do
		refresh()
		task.wait(FestivalConfig.LIVE_REFRESH_SECONDS)
	end
end)
