--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SeasonArcConfig = require(ReplicatedStorage.Shared.SeasonArcConfig)
local StudioStores = require(script.Parent.Persistence.StudioStores)

local DataStoreService = StudioStores.service()
local registry = SeasonArcConfig.Registry
local state: SeasonArcConfig.ReadState = {}
local published: string? = nil

local function publish()
	local value = SeasonArcConfig.encode(SeasonArcConfig.active(registry, state, os.time(), os.clock()))
	if value ~= published then
		ReplicatedStorage:SetAttribute(SeasonArcConfig.ACTIVE_ATTRIBUTE, value)
		published = value
	end
end

-- This check keeps running even when the store call yields indefinitely.
publish()
task.spawn(function()
	while true do
		task.wait(1)
		publish()
	end
end)

task.spawn(function()
	local warned = false
	while true do
		local ok, result = pcall(function(): unknown
			return DataStoreService:GetDataStore("LiveConfigV1"):GetAsync("seasonArc")
		end)
		if ok then
			state = SeasonArcConfig.acceptRead(registry, state, result, os.time(), os.clock())
			publish()
		elseif not warned then
			warned = true
			warn(`[SeasonArc] reading the live season failed: {result}`)
		end
		task.wait(SeasonArcConfig.REFRESH_SECONDS)
	end
end)
