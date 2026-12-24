--!strict

-- Welcome Back card for the server's offline gain summary.
-- Rewards are applied server-side. The controls only dismiss this card.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local OfflineGainsConfig = require(ReplicatedStorage.Shared.OfflineGainsConfig)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

type Summary = OfflineGainsConfig.Summary

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local Colors = UITheme.Webtoon.Colors
local Faces = UITheme.Webtoon.Faces
local PANEL_WIDTH = 420
local Chrome = UITheme.Webtoon.Chrome
local PANEL_PADDING = 14
local HEADER_HEIGHT = 52
local SCREEN_GAP = 12
local FADE = TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local AUTO_DISMISS_SECONDS = 20

local screenGui: ScreenGui? = nil
local showToken = 0
local refreshLayout: (() -> ())? = nil

local function panelMetrics(safe: Vector2, contentHeight: number, phone: boolean): (number, number, number, number)
	local buttonHeight = if phone then Viewport.TOUCH_MIN else 36
	local chrome = buttonHeight + PANEL_PADDING * 3 + HEADER_HEIGHT
	local preferredTop = if phone then 60 else 96
	local top = math.min(preferredTop, math.max(SCREEN_GAP, safe.Y - chrome - 64 - SCREEN_GAP))
	local width = math.clamp(safe.X - SCREEN_GAP * 2, 1, PANEL_WIDTH)
	local height = math.min(math.max(contentHeight, 64) + chrome, math.max(1, safe.Y - top - SCREEN_GAP))
	return width, height, top, buttonHeight
end

local function label(parent: Instance, props: { [string]: any }): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.TextWrapped = true
	l.FontFace = UITheme.Faces.Body
	l.TextColor3 = Colors.TextLight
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
	row.Size = UDim2.new(1, -8, 0, 36)
	row.LayoutOrder = order
	row.Parent = parent

	label(row, {
		Text = caption,
		Size = UDim2.new(0.55, 0, 1, 0),
		TextColor3 = Colors.TextLightMuted,
		TextSize = UITheme.TextSize.Caption,
	})
	label(row, {
		Text = value,
		Position = UDim2.new(0.55, 0, 0, 0),
		Size = UDim2.new(0.45, 0, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = valueColor,
		FontFace = Faces.Action,
		TextSize = UITheme.Sizes.BodyText,
	})
end

local function hide(panel: CanvasGroup)
	if panel:GetAttribute("Closing") then
		return
	end
	panel:SetAttribute("Closing", true)
	local fade = TweenService:Create(panel, FADE, { GroupTransparency = 1 })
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
	panel.GroupTransparency = 1
	-- The return-gift layout verifier supplies only the original styling helpers.
	if WebtoonPanel.chunkyFrame then
		WebtoonPanel.chunkyFrame(panel, { fill = Chrome.NavyDeep, bevel = Chrome.GoldBevel })
		local ribbon = WebtoonPanel.titlePlaque(panel, "WELCOME BACK", { width = 320 })
		ribbon.plaque.AnchorPoint = Vector2.new(0, 0.5)
		ribbon.plaque.Position = UDim2.fromOffset(PANEL_PADDING, 28)
		ribbon.plaque.Size = UDim2.new(1, -76, 0, Chrome.RibbonHeight)
		WebtoonPanel.chunkyCloseButton(panel, function()
			hide(panel)
		end, { name = "Close" })
	end

	local body = Instance.new("ScrollingFrame")
	body.Name = "Body"
	body.BackgroundTransparency = 1
	body.BorderSizePixel = 0
	body.Position = UDim2.fromOffset(PANEL_PADDING, PANEL_PADDING + HEADER_HEIGHT)
	body.ScrollingDirection = Enum.ScrollingDirection.Y
	body.ScrollBarThickness = 5
	body.ScrollBarImageColor3 = Colors.SystemCyan
	body.Active = true
	body.Parent = panel

	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 8)
	layout.Parent = body

	label(body, {
		Name = "Title",
		Text = summary.title
			:gsub("The sect welcomes you back", "Welcome back")
			:gsub("You cultivated in seclusion", "Welcome back"),
		Size = UDim2.new(1, -8, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextSize = UITheme.Webtoon.TextSize.Heading,
		FontFace = Faces.Heading,
		LayoutOrder = 1,
	})
	label(body, {
		Name = "Text",
		Text = summary.text
			:gsub("Your meridians gathered ([%d,.]+) Qi", "Your squad earned %1 training points while you were away")
			:gsub("seclusion is limited to", "offline training is limited to")
			:gsub("The sect welcomes you back after (%d+) days with", "Your %1-day return gift is"),
		Size = UDim2.new(1, -8, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextColor3 = Colors.TextLightMuted,
		TextSize = UITheme.Sizes.SmallText + 1,
		TextYAlignment = Enum.TextYAlignment.Top,
		LayoutOrder = 2,
	})

	local away = OfflineGainsConfig.formatDuration(summary.elapsedSeconds)
	statRow(body, 3, "Time away", if summary.capped then `{away} (limit)` else away, Colors.TextLight)
	statRow(body, 4, "Progress earned", `+{OfflineGainsConfig.formatNumber(summary.qiGained)}`, Colors.SystemCyan)
	statRow(body, 5, "Offline efficiency", `{math.floor(summary.efficiency * 100 + 0.5)}%`, Colors.TextLight)

	if summary.giftGems > 0 then
		statRow(
			body,
			6,
			`Return gift ({summary.giftDays} days)`,
			`+{OfflineGainsConfig.formatNumber(summary.giftGems)} Gems`,
			Colors.CaptionAccent
		)
	end

	local button = Instance.new("TextButton")
	button.Name = "Continue"
	button.Text = "Continue"
	button.Selectable = true
	button.Parent = panel
	if WebtoonPanel.chunkyButton then
		WebtoonPanel.chunkyButton(button, { tone = "Gold", text = "Continue", minTouch = false })
	end
	button.Activated:Connect(function()
		hide(panel)
	end)

	local function relayout()
		local contentHeight = math.ceil(layout.AbsoluteContentSize.Y)
		local width, height, top, buttonHeight = panelMetrics(Viewport.safeSize(), contentHeight, Viewport.isPhone())
		panel.Position = UDim2.new(0.5, 0, 0, top)
		panel.Size = UDim2.fromOffset(width, height)
		body.Size = UDim2.new(1, -PANEL_PADDING * 2, 1, -buttonHeight - PANEL_PADDING * 3 - HEADER_HEIGHT)
		body.CanvasSize = UDim2.fromOffset(0, contentHeight)
		button.Size = UDim2.new(1, -PANEL_PADDING * 2, 0, buttonHeight)
		button.Position = UDim2.new(0, PANEL_PADDING, 1, -buttonHeight - PANEL_PADDING)
	end
	refreshLayout = relayout
	panel.Destroying:Once(function()
		if refreshLayout == relayout then
			refreshLayout = nil
		end
	end)
	layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(relayout)
	panel.Parent = gui
	relayout()
	TweenService:Create(panel, FADE, { GroupTransparency = 0 }):Play()

	task.delay(AUTO_DISMISS_SECONDS, function()
		if token == showToken and panel.Parent then
			hide(panel)
		end
	end)
end

Viewport.onChanged(function()
	local reflow = refreshLayout
	if reflow then
		reflow()
	end
end)

local folder = ReplicatedStorage:WaitForChild(OfflineGainsConfig.REMOTES_FOLDER_NAME)
local remote = folder:WaitForChild(OfflineGainsConfig.SUMMARY_REMOTE_NAME) :: RemoteEvent

remote.OnClientEvent:Connect(function(payload: unknown)
	local summary = readSummary(payload)
	if summary then
		show(summary)
	end
end)
