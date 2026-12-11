--!strict
--[[
	SectHubUI: the client hook of the walkable sect courtyard (see Shared/SectHubConfig).

	A station's ProximityPrompt opens its panel through PanelRouter, so one panel still closes the last; the
	Arena Gate has no panel and shows the full-screen arena instead. Prompts are offered only while the
	player is walking the courtyard with no panel open, and the avatar stands still while the arena shows.
	The view switch itself (camera, painted arena) lives in MurimArenaUI.
]]

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local SectHubConfig = require(ReplicatedStorage.Shared.SectHubConfig)

local player = Players.LocalPlayer :: Player

local function refresh()
	local inHub = SectHubConfig.inHub(player)
	ProximityPromptService.Enabled = inHub and PanelRouter.current() == PanelRouter.NONE
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if humanoid then
		humanoid.WalkSpeed = if inHub then SectHubConfig.WALK_SPEED else 0
		local camera = Workspace.CurrentCamera
		if inHub and camera then
			camera.CameraSubject = humanoid
		end
	end
end

ProximityPromptService.PromptTriggered:Connect(function(prompt: ProximityPrompt)
	local station = SectHubConfig.get(prompt:GetAttribute(SectHubConfig.STATION_ATTRIBUTE))
	if not station then
		return
	end
	if station.panel == PanelRouter.NONE then
		player:SetAttribute(SectHubConfig.ATTRIBUTE, false)
		PanelRouter.close()
	else
		PanelRouter.open(station.panel)
	end
end)

player:GetAttributeChangedSignal(SectHubConfig.ATTRIBUTE):Connect(refresh)
PanelRouter.onChanged(refresh)
player.CharacterAdded:Connect(function(character: Model)
	character:WaitForChild("Humanoid")
	refresh()
end)
refresh()
