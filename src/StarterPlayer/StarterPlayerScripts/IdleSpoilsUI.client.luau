--!strict

-- Idle Spoils: the arena's top-right chest button and panel. Shows the uncollected idle pot (Coins, Spirit Iron,
-- Hero XP) accrued at the current Story Stage, previews it between syncs with StageConfig, and asks StageService
-- to collect. Display only: the server computes and grants every reward.
-- Opens when LocalPlayer.ActivePanel == "IdleSpoils".

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local AudioConfig = require(ReplicatedStorage.AudioConfig)
local EconomyConfig = require(ReplicatedStorage.EconomyConfig)
local OfflineGainsConfig = require(ReplicatedStorage.Shared.OfflineGainsConfig)
local StageConfig = require(ReplicatedStorage.StageConfig)
local StageRemotes = require(ReplicatedStorage.StageRemotes)

type Snapshot = StageRemotes.Snapshot

local PANEL_NAME = "IdleSpoils"
local REF_HEIGHT = 720
local MIN_WIDTH = 1280
local PANEL_SIZE = Vector2.new(440, 360)
local REFRESH_SECONDS = 0.5
local RESYNC_SECONDS = 30

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
local actionRemote = StageRemotes.getRemote(StageRemotes.ACTION)
local syncRemote = StageRemotes.getRemote(StageRemotes.SYNC)

local Colors = UITheme.Webtoon.Colors
local C = {
	Paper = Color3.fromRGB(228, 243, 255),
	Card = Color3.fromRGB(210, 231, 249),
	Border = Color3.fromRGB(79, 133, 180),
	Navy = Color3.fromRGB(21, 47, 76),
	Ink = Colors.Ink,
	MutedInk = Colors.InkMuted,
	LightText = Colors.TextLight,
	MutedText = Colors.TextLightMuted,
	Collect = Colors.SystemCyanDeep,
	Swift = Color3.fromRGB(35, 71, 114),
	Disabled = Color3.fromRGB(60, 76, 98),
	Chest = Color3.fromHex("#D5EAF9"),
}

local TITLE_FONT = UITheme.Webtoon.Faces.Heading
local BOLD_FONT = UITheme.Webtoon.Faces.Action
local BODY_FONT = UITheme.Faces.Body

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local instance = Instance.new(className :: any)
	for key, value in props do
		(instance :: any)[key] = value
	end
	if parent then
		instance.Parent = parent
	end
	return instance
end

local function frame(parent: Instance, size: UDim2, position: UDim2, color: Color3?, z: number?): Frame
	return make("Frame", {
		Size = size,
		Position = position,
		BackgroundColor3 = color or C.Paper,
		BackgroundTransparency = if color then 0 else 1,
		BorderSizePixel = 0,
		ZIndex = z or 1,
	}, parent)
end

local function round(parent: Instance, radius: number?)
	make("UICorner", { CornerRadius = if radius then UDim.new(0, radius) else UDim.new(0.5, 0) }, parent)
end

local function stroke(parent: Instance, color: Color3, thickness: number)
	make("UIStroke", { Color = color, Thickness = thickness, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, parent)
end

local function label(
	parent: Instance,
	text: string,
	size: UDim2,
	position: UDim2,
	textSize: number,
	color: Color3,
	font: Font?,
	z: number?
): TextLabel
	return make("TextLabel", {
		Text = text,
		Size = size,
		Position = position,
		BackgroundTransparency = 1,
		TextSize = textSize,
		TextColor3 = color,
		FontFace = font or BOLD_FONT,
		ZIndex = z or 1,
	}, parent)
end

local function actionButton(name: string, parent: Instance, text: string, position: UDim2): TextButton
	local button: TextButton = make("TextButton", {
		Name = name,
		Size = UDim2.fromOffset(190, 40),
		Position = position,
		Text = text,
		ZIndex = 24,
	}, parent)
	WebtoonPanel.button(button, { surface = "system", minTouch = false })
	button.Active = false
	button.AutoButtonColor = false
	button.BackgroundColor3 = C.Disabled
	button.TextColor3 = C.MutedText
	return button
end

local function formatNumber(value: number): string
	return OfflineGainsConfig.formatNumber(value)
end

-- Root & scaling (matches MurimArenaUI) ----------------------------------------------------------------

local gui: ScreenGui = make("ScreenGui", {
	Name = "IdleSpoils",
	ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets,
	ResetOnSpawn = false,
	DisplayOrder = 3,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
})

local root = frame(gui, UDim2.fromScale(1, 1), UDim2.new())
local rootScale: UIScale = make("UIScale", {}, root)
local placeChest: (scale: number) -> ()

local function rescale()
	local viewport = Viewport.size()
	local scale = math.clamp(viewport.Y / REF_HEIGHT, 0.6, 2)
	if viewport.X / scale < MIN_WIDTH then
		scale = viewport.X / MIN_WIDTH
	end
	rootScale.Scale = scale
	-- The ScreenGui is laid out inside the device safe area, so the root covers that, not the whole viewport.
	local safe = Viewport.safeSize()
	root.Size = UDim2.fromOffset(safe.X / scale, safe.Y / scale)
	placeChest(scale)
end

-- Chest button (top-right, under the arena wallet) -------------------------------------------------------

local chestButton: TextButton = make("TextButton", {
	Name = "IdleSpoilsButton",
	Size = UDim2.fromOffset(84, 96),
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -18, 0, 62),
	BackgroundTransparency = 1,
	Text = "",
	ZIndex = 10,
}, root)
local chestScale: UIScale = make("UIScale", {}, chestButton)
-- On a phone the chest keeps its design size (readable timer, touch-sized) and hangs under the wallet row.
function placeChest(scale: number)
	if Viewport.isPhone() then
		local rowTwo = math.max(Viewport.SHEET_HEADER, Viewport.topbar().Height) + Viewport.GAP_MIN
		chestScale.Scale = 1 / scale
		chestButton.Position = UDim2.new(1, -Viewport.GAP_MIN / scale, 0, (rowTwo + 40 + Viewport.GAP_MIN) / scale)
	else
		chestScale.Scale = 1
		chestButton.Position = UDim2.new(1, -18, 0, 62)
	end
end
local chestFrame = frame(chestButton, UDim2.fromOffset(68, 68), UDim2.fromOffset(8, 0), C.Chest, 11)
round(chestFrame, 6)
stroke(chestFrame, Color3.fromHex("#5689B5"), 2)
local chestInner = frame(chestFrame, UDim2.new(1, -10, 1, -10), UDim2.fromOffset(5, 5), Color3.fromHex("#185984"), 12)
round(chestInner, 6)
label(
	chestInner,
	"Idle",
	UDim2.fromScale(1, 1),
	UDim2.new(),
	18,
	Color3.fromHex("#ECF7FF"),
	UITheme.Webtoon.Faces.Action,
	13
)
local readyDot = frame(chestFrame, UDim2.fromOffset(16, 16), UDim2.new(1, -10, 0, -6), Color3.fromHex("#67D7FF"), 14)
round(readyDot)
stroke(readyDot, Color3.fromHex("#152F4C"), 2)
readyDot.Visible = false
local chestPlate = frame(chestButton, UDim2.fromOffset(84, 26), UDim2.fromOffset(0, 72), Color3.fromHex("#ECF7FF"), 13)
round(chestPlate)
stroke(chestPlate, Color3.fromHex("#5689B5"), 1.5)
local chestTimer =
	label(chestPlate, "Spoils", UDim2.fromScale(1, 1), UDim2.new(), UITheme.TextSize.NavLabel, C.Ink, BOLD_FONT, 14)

-- Panel --------------------------------------------------------------------------------------------------

local isOpen = false

local shade: TextButton = make("TextButton", {
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = C.Navy,
	BackgroundTransparency = 0.5,
	AutoButtonColor = false,
	Text = "",
	Visible = false,
	ZIndex = 20,
}, root)

local panel = frame(shade, UDim2.fromOffset(PANEL_SIZE.X, PANEL_SIZE.Y), UDim2.new(0.5, -220, 0.5, -180), C.Paper, 21)
panel.Active = true
WebtoonPanel.dress(panel, { surface = "paper", borderColor = C.Border })
panel.BackgroundColor3 = C.Paper
local body = frame(panel, UDim2.new(1, -12, 1, -12), UDim2.fromOffset(6, 6), nil, 22)

local titlePlate = frame(panel, UDim2.fromOffset(220, 36), UDim2.new(0.5, -110, 0, -16), C.Navy, 26)
WebtoonPanel.dress(titlePlate, { surface = "dark", borderColor = C.Border })
titlePlate.BackgroundColor3 = C.Navy
label(titlePlate, "Idle Spoils", UDim2.fromScale(1, 1), UDim2.new(), 20, C.LightText, TITLE_FONT, 27)
local closeButton: TextButton = make("TextButton", {
	Size = UDim2.fromOffset(32, 32),
	Position = UDim2.new(1, -40, 0, 8),
	BackgroundColor3 = C.Navy,
	Text = UITheme.Glyphs.Close,
	TextColor3 = C.LightText,
	TextSize = 16,
	FontFace = BOLD_FONT,
	ZIndex = 27,
}, panel)
WebtoonPanel.button(closeButton, { surface = "dark", minTouch = false })
InfoTip.attachBeside(closeButton, "IdleSpoils")

local stageLine = label(body, "", UDim2.new(1, -40, 0, 20), UDim2.fromOffset(20, 30), 16, C.Navy, TITLE_FONT, 23)
stageLine.TextWrapped = true

local barBack = frame(body, UDim2.new(1, -40, 0, 20), UDim2.fromOffset(20, 58), C.Navy, 23)
round(barBack, 3)
local barFill = frame(barBack, UDim2.fromScale(0, 1), UDim2.new(), C.Collect, 24)
round(barFill, 3)
local barText = label(barBack, "", UDim2.fromScale(1, 1), UDim2.new(), 15, C.LightText, BOLD_FONT, 25)

type RewardRow = { frame: Frame, title: TextLabel, amount: TextLabel, rate: TextLabel }

local function rewardRow(order: number, name: string): RewardRow
	local row = frame(body, UDim2.new(1, -40, 0, 40), UDim2.fromOffset(20, 88 + (order - 1) * 46), C.Card, 23)
	round(row, 3)
	stroke(row, C.Border, 1)
	frame(row, UDim2.fromOffset(4, 18), UDim2.fromOffset(12, 11), C.Collect, 24)
	local title = label(row, name, UDim2.fromOffset(112, 40), UDim2.fromOffset(40, 0), 15, C.Ink, BOLD_FONT, 24)
	title.TextXAlignment = Enum.TextXAlignment.Left
	local rate = label(row, "", UDim2.fromOffset(110, 40), UDim2.new(1, -230, 0, 0), 15, C.MutedInk, BODY_FONT, 24)
	rate.TextXAlignment = Enum.TextXAlignment.Right
	local amount = label(row, "0", UDim2.fromOffset(100, 40), UDim2.new(1, -112, 0, 0), 18, C.Navy, BOLD_FONT, 24)
	amount.TextXAlignment = Enum.TextXAlignment.Right
	return { frame = row, title = title, amount = amount, rate = rate }
end

local coinRow = rewardRow(1, "Coins")
local ironRow = rewardRow(2, EconomyConfig.CURRENCY_NAME)
local xpRow = rewardRow(3, "Hero XP")
local rewardRows = { coinRow, ironRow, xpRow }

local noticeText = label(body, "", UDim2.new(1, -40, 0, 54), UDim2.fromOffset(20, 228), 15, C.MutedInk, BODY_FONT, 23)
noticeText.TextWrapped = true

local SWIFT_HOURS = StageConfig.SWIFT_SECONDS / 3600
local collectButton = actionButton("Collect", body, "Collect", UDim2.new(0.5, -200, 1, -58))
local swiftButton = actionButton("SwiftHunt", body, `Swift Hunt +{SWIFT_HOURS}h`, UDim2.new(0.5, 10, 1, -58))

local function measurePanel(room: Vector2): Vector2
	local phone = Viewport.isPhone()
	local width = if phone then math.min(PANEL_SIZE.X, math.floor(room.X)) else PANEL_SIZE.X
	local compact = width < PANEL_SIZE.X
	local height = if compact then 466 else PANEL_SIZE.Y
	panel.Size = UDim2.fromOffset(width, height)
	titlePlate.Visible = not phone
	stageLine.Position = UDim2.fromOffset(20, if compact then 14 else 30)
	-- Keep the stage text clear of the info seal when the phone sheet supplies the close button.
	stageLine.Size = UDim2.new(1, if phone then -108 else -40, 0, if compact then 36 else 20)
	barBack.Position = UDim2.fromOffset(20, if compact then 54 else 58)
	for order, row in rewardRows do
		row.frame.Position = UDim2.fromOffset(20, if compact then 88 + (order - 1) * 58 else 88 + (order - 1) * 46)
		row.frame.Size = UDim2.new(1, -40, 0, if compact then 50 else 40)
		row.title.Position = UDim2.fromOffset(if compact then 26 else 40, 0)
		row.title.Size = if compact then UDim2.new(0.5, -30, 1, 0) else UDim2.fromOffset(112, 40)
		row.amount.Position = if compact then UDim2.new(0.5, 0, 0, 3) else UDim2.new(1, -112, 0, 0)
		row.amount.Size = if compact then UDim2.new(0.5, -12, 0, 24) else UDim2.fromOffset(100, 40)
		row.rate.Position = if compact then UDim2.new(0.5, 0, 0, 27) else UDim2.new(1, -230, 0, 0)
		row.rate.Size = if compact then UDim2.new(0.5, -12, 0, 20) else UDim2.fromOffset(110, 40)
	end
	noticeText.Position = UDim2.fromOffset(20, if compact then 262 else 228)
	noticeText.Size = UDim2.new(1, -40, 0, if compact then 72 else 54)
	local actionHeight = if phone then Viewport.TOUCH_MIN else 40
	local actionSize = if compact then UDim2.new(1, -40, 0, actionHeight) else UDim2.fromOffset(190, actionHeight)
	collectButton.Size = actionSize
	swiftButton.Size = actionSize
	collectButton.Position = if compact then UDim2.fromOffset(20, 346) else UDim2.new(0.5, -200, 1, -actionHeight - 18)
	swiftButton.Position = if compact then UDim2.fromOffset(20, 398) else UDim2.new(0.5, 10, 1, -actionHeight - 18)
	return Vector2.new(width, height)
end

-- State & rendering --------------------------------------------------------------------------------------

local snapshot: Snapshot? = nil
local receivedAt = 0
local lastResync = 0

local function currentPot(s: Snapshot): StageConfig.Pot
	return StageConfig.extendPot(s.pot, s.stage, os.clock() - receivedAt, s.multiplier)
end

local function perHour(perCycle: number): string
	return `{formatNumber(perCycle * 3600 / StageConfig.CYCLE_SECONDS)}/h`
end

local function render()
	local s = snapshot
	if not s then
		chestTimer.Text = "Spoils"
		return
	end
	local pot = currentPot(s)
	local ready = pot.seconds >= s.minCollectSeconds
	local capped = pot.seconds >= s.capSeconds
	readyDot.Visible = ready or s.swiftReady
	chestTimer.Text = if capped then "Full" else OfflineGainsConfig.formatDuration(pot.seconds)

	if not isOpen then
		return
	end
	local rewards = StageConfig.toRewards(pot, s.stage)
	stageLine.Text = `Stage {s.stage} · your squad farms while you are away`
	barFill.Size = UDim2.fromScale(math.clamp(pot.seconds / s.capSeconds, 0, 1), 1)
	local cap = OfflineGainsConfig.formatDuration(s.capSeconds)
	barText.Text = if capped
		then `Full · {cap} limit reached`
		else `{OfflineGainsConfig.formatDuration(pot.seconds)} / {cap}`
	coinRow.amount.Text = `+{formatNumber(rewards.coins)}`
	coinRow.rate.Text = perHour(StageConfig.coinsPerCycle(s.stage))
	ironRow.amount.Text = `+{formatNumber(rewards.spiritIron)}`
	ironRow.rate.Text = perHour(StageConfig.spiritIronPerCache(s.stage) / StageConfig.IRON_CYCLES_PER_CACHE)
	xpRow.amount.Text = `+{formatNumber(rewards.xp)}`
	xpRow.rate.Text = perHour(StageConfig.xpPerCycle(s.stage))
	collectButton.Active = ready
	collectButton.AutoButtonColor = ready
	collectButton.BackgroundColor3 = if ready then C.Collect else C.Disabled
	collectButton.TextColor3 = if ready then C.LightText else C.MutedText
	swiftButton.Text = if s.swiftReady then `Swift Hunt +{SWIFT_HOURS}h` else "Swift Hunt: tomorrow"
	swiftButton.Active = s.swiftReady
	swiftButton.AutoButtonColor = s.swiftReady
	swiftButton.BackgroundColor3 = if s.swiftReady then C.Swift else C.Disabled
	swiftButton.TextColor3 = if s.swiftReady then C.LightText else C.MutedText
end

local function showSummary(summary: StageRemotes.Summary)
	local parts = {
		`+{formatNumber(summary.coins)} Coins`,
		`+{formatNumber(summary.spiritIron)} {EconomyConfig.CURRENCY_NAME}`,
		`+{formatNumber(summary.xp)} Hero XP`,
	}
	local away = OfflineGainsConfig.formatDuration(summary.seconds)
	local text =
		`Collected {away} of spoils{if summary.capped then " (limit reached)" else ""}: {table.concat(parts, " · ")}`
	-- 奇遇 The day's chance encounter leads the line, in place of the time collected, with its Coins and Gems
	-- counted into the amounts so the line is no longer than the usual one.
	local met = summary.encounter
	if met then
		parts[1] = `+{formatNumber(summary.coins + met.coins)} Coins`
		if met.gems > 0 then
			table.insert(parts, 2, `+{formatNumber(met.gems)} Gems`)
		end
		text = `Encounter: {met.name}. {table.concat(parts, " · ")}`
	end
	if summary.levelUp then
		text ..= `. Squad reached Lv {summary.levelUp}!`
	end
	noticeText.Text = text
	noticeText.TextColor3 = C.Navy
end

local function setOpen(open: boolean)
	isOpen = open
	if open then
		noticeText.Text = ""
		actionRemote:FireServer(StageRemotes.Actions.Sync)
		lastResync = os.clock()
		render()
	end
end

syncRemote.OnClientEvent:Connect(
	function(payload: Snapshot, notice: StageRemotes.Notice?, summary: StageRemotes.Summary?)
		snapshot = payload
		receivedAt = os.clock()
		if summary then
			showSummary(summary)
			AudioConfig.cue("loot_collect")
			local pop = TweenService:Create(chestFrame, TweenInfo.new(0.25), { BackgroundColor3 = Colors.SystemCyan })
			pop.Completed:Once(function()
				TweenService:Create(chestFrame, TweenInfo.new(0.4), { BackgroundColor3 = C.Chest }):Play()
			end)
			pop:Play()
		elseif notice then
			noticeText.Text = notice.text
			noticeText.TextColor3 = if notice.ok then C.Navy else C.MutedInk
		end
		render()
	end
)

collectButton.Activated:Connect(function()
	local s = snapshot
	if s and currentPot(s).seconds >= s.minCollectSeconds then
		actionRemote:FireServer(StageRemotes.Actions.Collect)
	end
end)

swiftButton.Activated:Connect(function()
	local s = snapshot
	if s and s.swiftReady then
		actionRemote:FireServer(StageRemotes.Actions.Swift)
	end
end)

local elapsed = 0
RunService.Heartbeat:Connect(function(dt: number)
	elapsed += dt
	if elapsed < REFRESH_SECONDS then
		return
	end
	elapsed = 0
	if isOpen and os.clock() - lastResync >= RESYNC_SECONDS then
		lastResync = os.clock()
		actionRemote:FireServer(StageRemotes.Actions.Sync)
	end
	render()
end)

Viewport.onChanged(rescale)
rescale()

gui.Parent = playerGui
-- The chest draws above the arena, so on a phone it would sit on top of whichever sheet is open.
-- It also makes way for the fanned-out More plaques (they open over it on a phone) and for the Storyline
-- dialogue, whose Hold to Skip plaque sits in the same corner.
local SCENE_GUI = "StorylineDialogue"
local function sceneShowing(): boolean
	local scene = playerGui:FindFirstChild(SCENE_GUI)
	return scene ~= nil and scene:IsA("ScreenGui") and scene.Enabled
end
local function showChest()
	local phone = Viewport.isPhone()
	chestButton.Visible = not (
		sceneShowing() or (phone and (PanelRouter.current() ~= PanelRouter.NONE or MurimFrame.isDockOpen()))
	)
end
local function watchScene(child: Instance)
	if child.Name == SCENE_GUI and child:IsA("ScreenGui") then
		child:GetPropertyChangedSignal("Enabled"):Connect(showChest)
		showChest()
	end
end
playerGui.ChildAdded:Connect(watchScene)
for _, child in playerGui:GetChildren() do
	watchScene(child)
end
PanelRouter.onChanged(showChest)
Viewport.onChanged(showChest)
MurimFrame.onDockChanged(showChest)
PhoneSheet.attach({
	panel = panel,
	designSize = PANEL_SIZE,
	title = "Idle Spoils",
	style = "webtoon",
	measure = measurePanel,
	visibleFrom = shade,
	host = gui,
	hide = closeButton,
	onClose = function()
		PanelRouter.close(PANEL_NAME)
	end,
})
PanelRouter.register(PANEL_NAME, {
	roots = { shade },
	button = chestButton,
	close = { closeButton, shade },
	onOpen = function()
		setOpen(true)
	end,
	onClose = function()
		setOpen(false)
	end,
})
actionRemote:FireServer(StageRemotes.Actions.Sync)
