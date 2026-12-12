--!strict

-- Calm parchment "welcome back" panel for the server's offline (seclusion) cultivation summary.
-- Display only: Qi was already applied server-side, and nothing is sent back to the server.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local OfflineGainsConfig = require(ReplicatedStorage.Shared.OfflineGainsConfig)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

type Summary = OfflineGainsConfig.Summary

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local Colors = UITheme.Colors
local PANEL_SIZE = UDim2.fromOffset(420, 236)
local GIFT_EXTRA_HEIGHT = 46
local SHOWN_POSITION = UDim2.new(0.5, 0, 0, 96)
local HIDDEN_POSITION = UDim2.new(0.5, 0, 0, 84)
local FADE = TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local AUTO_DISMISS_SECONDS = 20

local screenGui: ScreenGui? = nil
local showToken = 0

local function corner(parent: GuiObject, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function stroke(parent: GuiObject, color: Color3, transparency: number)
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Thickness = 1
	s.Transparency = transparency
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
end

local function label(parent: Instance, props: { [string]: any }): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.TextWrapped = true
	l.FontFace = UITheme.Faces.Serif
	l.TextColor3 = Colors.Lacquer
	l.TextSize = UITheme.Sizes.BodyText
	for key, value in props do
		(l :: any)[key] = value
	end
	l.Parent = parent
	return l
end

-- Server -> client data is still checked: anything malformed is ignored rather than rendered.
local function readSummary(payload: unknown): Summary?
	if typeof(payload) ~= "table" then
		return nil
	end
	local data = payload :: any
	if typeof(data.title) ~= "string" or typeof(data.text) ~= "string" then
		return nil
	end
	local function number(value: any): number
		if typeof(value) == "number" and value == value and value >= 0 and value < math.huge then
			return value
		end
		return 0
	end
	return {
		title = string.sub(data.title, 1, 80),
		text = string.sub(data.text, 1, 240),
		elapsedSeconds = number(data.elapsedSeconds),
		qiGained = number(data.qiGained),
		capped = data.capped == true,
		efficiency = number(data.efficiency),
		giftGems = math.floor(number(data.giftGems)),
		giftDays = math.floor(number(data.giftDays)),
	}
end

local function getScreenGui(): ScreenGui
	if screenGui and screenGui.Parent then
		return screenGui
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "WelcomeBackUI"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 15
	gui.Parent = playerGui
	screenGui = gui
	return gui
end

local function statRow(parent: Instance, order: number, caption: string, value: string, valueColor: Color3)
	local row = Instance.new("Frame")
	row.Name = caption
	row.BackgroundTransparency = 1
	row.Size = UDim2.new(1, 0, 0, 22)
	row.LayoutOrder = order
	row.Parent = parent

	label(row, {
		Text = caption,
		Size = UDim2.new(0.55, 0, 1, 0),
		TextColor3 = Colors.ParchmentDim:Lerp(Colors.Lacquer, 0.45),
		TextSize = UITheme.Sizes.SmallText + 1,
	})
	label(row, {
		Text = value,
		Position = UDim2.new(0.55, 0, 0, 0),
		Size = UDim2.new(0.45, 0, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = valueColor,
		FontFace = UITheme.Faces.Title,
		TextSize = UITheme.Sizes.BodyText,
	})
end

local function hide(panel: CanvasGroup)
	if panel:GetAttribute("Closing") then
		return
	end
	panel:SetAttribute("Closing", true)
	local fade = TweenService:Create(panel, FADE, { GroupTransparency = 1, Position = HIDDEN_POSITION })
	fade.Completed:Connect(function()
		panel:Destroy()
	end)
	fade:Play()
end

local function show(summary: Summary)
	local gui = getScreenGui()
	local existing = gui:FindFirstChild("WelcomeBackPanel")
	if existing then
		existing:Destroy()
	end
	showToken += 1
	local token = showToken

	local panel = Instance.new("CanvasGroup")
	panel.Name = "WelcomeBackPanel"
	panel.AnchorPoint = Vector2.new(0.5, 0)
	-- Phone: a touch-sized Continue button, and the plaque starts higher so it clears the bottom bar.
	local phone = Viewport.isPhone()
	local lift = if phone then UDim2.fromOffset(0, -36) else UDim2.new()
	panel.Size = if phone then PANEL_SIZE + UDim2.fromOffset(0, 12) else PANEL_SIZE
	if summary.giftGems > 0 then
		-- One more row, and a third line of text.
		panel.Size += UDim2.fromOffset(0, GIFT_EXTRA_HEIGHT)
	end
	panel.Position = HIDDEN_POSITION + lift
	panel.BackgroundColor3 = Colors.Parchment
	panel.GroupTransparency = 1
	panel.Parent = gui
	corner(panel, UITheme.Sizes.CornerRadius)
	stroke(panel, Colors.GoldMuted, 0.2)

	local accent = Instance.new("Frame")
	accent.Name = "JadeRule"
	accent.BorderSizePixel = 0
	accent.BackgroundColor3 = Colors.JadeDark
	accent.Size = UDim2.new(1, 0, 0, 4)
	accent.Parent = panel

	local seal = Instance.new("TextLabel")
	seal.Name = "Seal"
	seal.AnchorPoint = Vector2.new(1, 0)
	seal.Position = UDim2.new(1, -18, 0, 20)
	seal.Size = UDim2.fromOffset(72, 40)
	seal.BackgroundColor3 = Colors.Cinnabar
	seal.BackgroundTransparency = 0.1
	seal.Text = "閉關"
	seal.TextColor3 = Colors.Parchment
	UITheme.applyHanzi(seal, 28)
	seal.Parent = panel
	corner(seal, 4)

	local body = Instance.new("Frame")
	body.Name = "Body"
	body.BackgroundTransparency = 1
	body.Position = UDim2.fromOffset(22, 20)
	body.Size = UDim2.new(1, -44, 1, -36)
	body.Parent = panel

	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 6)
	layout.Parent = body

	label(body, {
		Name = "Title",
		Text = summary.title,
		Size = UDim2.new(1, -48, 0, 28),
		TextSize = UITheme.Sizes.TitleText,
		FontFace = UITheme.Faces.Serif,
		LayoutOrder = 1,
	})
	label(body, {
		Name = "Text",
		Text = summary.text,
		Size = UDim2.new(1, -48, 0, if summary.giftGems > 0 then 58 else 40),
		TextColor3 = Colors.Lacquer:Lerp(Colors.ParchmentDim, 0.25),
		TextSize = UITheme.Sizes.SmallText + 1,
		TextYAlignment = Enum.TextYAlignment.Top,
		LayoutOrder = 2,
	})

	local away = OfflineGainsConfig.formatDuration(summary.elapsedSeconds)
	statRow(body, 3, "Time in seclusion", if summary.capped then `{away} (limit)` else away, Colors.Lacquer)
	statRow(body, 4, "Qi gathered", `+{OfflineGainsConfig.formatNumber(summary.qiGained)}`, Colors.JadeDark)
	statRow(
		body,
		5,
		"Seclusion efficiency",
		`{math.floor(summary.efficiency * 100 + 0.5)}%`,
		Colors.GoldMuted:Lerp(Colors.Lacquer, 0.3)
	)

	if summary.giftGems > 0 then
		statRow(
			body,
			6,
			`Return gift ({summary.giftDays} days)`,
			`+{OfflineGainsConfig.formatNumber(summary.giftGems)} Gems`,
			Colors.Cinnabar
		)
	end

	local button = Instance.new("TextButton")
	button.Name = "Continue"
	button.LayoutOrder = 7
	button.Size = UDim2.new(1, 0, 0, if phone then Viewport.TOUCH_MIN else 32)
	button.AutoButtonColor = false
	button.BackgroundColor3 = Colors.JadeDark
	button.Text = "Continue cultivating"
	button.TextColor3 = Colors.Parchment
	button.FontFace = UITheme.Faces.Serif
	button.TextSize = UITheme.Sizes.BodyText
	button.Parent = body
	corner(button, 6)

	button.MouseEnter:Connect(function()
		TweenService:Create(button, FADE, { BackgroundColor3 = Colors.Jade:Lerp(Colors.JadeDark, 0.5) }):Play()
	end)
	button.MouseLeave:Connect(function()
		TweenService:Create(button, FADE, { BackgroundColor3 = Colors.JadeDark }):Play()
	end)
	button.Activated:Connect(function()
		hide(panel)
	end)

	TweenService:Create(panel, FADE, { GroupTransparency = 0, Position = SHOWN_POSITION + lift }):Play()

	task.delay(AUTO_DISMISS_SECONDS, function()
		if token == showToken and panel.Parent then
			hide(panel)
		end
	end)
end

local folder = ReplicatedStorage:WaitForChild(OfflineGainsConfig.REMOTES_FOLDER_NAME)
local remote = folder:WaitForChild(OfflineGainsConfig.SUMMARY_REMOTE_NAME) :: RemoteEvent

remote.OnClientEvent:Connect(function(payload: unknown)
	local summary = readSummary(payload)
	if summary then
		show(summary)
	end
end)
