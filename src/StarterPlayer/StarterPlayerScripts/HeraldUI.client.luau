--!strict

-- Herald banner: shows the server's news lines one at a time at the top of the screen.
-- Display only: it cannot be clicked, sends nothing, and drops anything malformed.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local HeraldConfig = require(ReplicatedStorage.Shared.HeraldConfig)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

local Colors = UITheme.Webtoon.Colors
local Chrome = UITheme.Webtoon.Chrome
local BANNER_SIZE = Vector2.new(440, 30)
local FADE = TweenInfo.new(0.4, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "HeraldUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
-- Under every panel, so an open board always covers the banner.
screenGui.DisplayOrder = 2
screenGui.Enabled = false
screenGui.Parent = playerGui

local banner = Instance.new("Frame")
banner.Name = "Banner"
banner.AnchorPoint = Vector2.new(0.5, 0)
banner.Position = UDim2.new(0.5, 0, 0, 6)
banner.Size = UDim2.fromOffset(BANNER_SIZE.X, BANNER_SIZE.Y)
banner.BorderSizePixel = 0
banner.Active = false
banner.Parent = screenGui

local bannerStroke = WebtoonPanel.chunkyFrame(banner, { fill = Chrome.NavyDeep, bevel = Chrome.GoldBevel })
banner.BackgroundColor3 = Colors.PanelDark
bannerStroke.Color = Colors.SystemCyan
local bevel = banner:WaitForChild("ChunkyInnerBevel")
local bevelStroke = assert(bevel:FindFirstChildOfClass("UIStroke"), "Missing banner bevel")
local highlight = bevel:WaitForChild("ChunkyHighlight") :: Frame

banner.BackgroundTransparency = 1
bannerStroke.Transparency = 1
bevelStroke.Transparency = 1
highlight.BackgroundTransparency = 1

local bannerScale = Instance.new("UIScale")
bannerScale.Parent = banner

local text = Instance.new("TextLabel")
text.BackgroundTransparency = 1
text.Position = UDim2.fromOffset(10, 4)
text.Size = UDim2.new(1, -20, 1, -4)
text.FontFace = UITheme.Webtoon.Faces.Caption
text.TextSize = UITheme.Sizes.BodyText
text.TextColor3 = Colors.TextLight
text.TextTransparency = 1
text.TextTruncate = Enum.TextTruncate.AtEnd
text.Text = ""
text.Parent = banner

local function fit()
	bannerScale.Scale = math.min(1, (Viewport.size().X - 24) / BANNER_SIZE.X)
	bannerScale.Scale = math.min(bannerScale.Scale, (Viewport.safeSize().X - 24) / BANNER_SIZE.X)
end
fit()
Viewport.onChanged(fit)

local function fade(shown: boolean)
	TweenService:Create(banner, FADE, { BackgroundTransparency = if shown then 0.15 else 1 }):Play()
	TweenService:Create(bannerStroke, FADE, { Transparency = if shown then 0.2 else 1 }):Play()
	TweenService:Create(bevelStroke, FADE, { Transparency = if shown then 0 else 1 }):Play()
	TweenService:Create(highlight, FADE, { BackgroundTransparency = if shown then 0.25 else 1 }):Play()
	TweenService:Create(text, FADE, { TextTransparency = if shown then 0 else 1 }):Play()
end

local queue: { string } = {}
local showing = false

local function run()
	showing = true
	screenGui.Enabled = true
	while #queue > 0 do
		text.Text = table.remove(queue, 1) :: string
		fade(true)
		task.wait(HeraldConfig.SHOW_SECONDS)
		fade(false)
		task.wait(FADE.Time)
	end
	screenGui.Enabled = false
	showing = false
end

local remote = ReplicatedStorage:WaitForChild(HeraldConfig.FOLDER_NAME):WaitForChild(HeraldConfig.REMOTE) :: RemoteEvent
remote.OnClientEvent:Connect(function(payload: unknown)
	local news = HeraldConfig.sanitize(payload)
	if not news then
		return
	end
	table.insert(queue, HeraldConfig.format(news))
	while #queue > HeraldConfig.MAX_QUEUE do
		table.remove(queue, 1)
	end
	if not showing then
		task.spawn(run)
	end
end)
