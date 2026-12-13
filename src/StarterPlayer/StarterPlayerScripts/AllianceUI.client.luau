--!strict

-- 同盟 Alliance: a dark lacquer board. With an alliance it shows the week's points, the next milestone with
-- its Claim button, the members by points and a Leave button; without one it lists the alliances with a
-- free seat (Join) and lets the player found one from two name words. Opened from the Tower board. Display
-- only: the client sends an action name (and the name words or the alliance id) and renders whatever the
-- server syncs back.
-- Opens when LocalPlayer.ActivePanel == "Alliance".

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local AllianceConfig = require(ReplicatedStorage.Shared.AllianceConfig)
local AllianceRemotes = require(ReplicatedStorage.Shared.AllianceRemotes)
local CombatVFXConfig = require(ReplicatedStorage.CombatVFXConfig)
local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

type Snapshot = AllianceRemotes.Snapshot

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = AllianceRemotes.getRemote(AllianceRemotes.ACTION)
local syncRemote = AllianceRemotes.getRemote(AllianceRemotes.SYNC)

local Colors = UITheme.Colors
local Faces = UITheme.Faces
local TextSize = UITheme.TextSize
local Actions = AllianceRemotes.Actions

local PANEL_NAME = AllianceRemotes.PANEL_NAME
local PANEL_TITLE = "Alliance"
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local NOTICE_SECONDS = 4
local RESYNC_SECONDS = 20
-- PLACEHOLDER (art is paused): a text glyph drawn in code stands in for the board's header art. No images,
-- no asset ids.
local PLACEHOLDER_ALLIANCE_BANNER = "同盟"
local ROW_HEIGHT = Viewport.TOUCH_MIN
local ROW_GAP = 6
local ROWS_TOP = 112
local SUMMARY_HEIGHT = 72
local GOAL_HEIGHT = 56
local LIST_ROWS = 4
local LIST_HEIGHT = LIST_ROWS * (ROW_HEIGHT + ROW_GAP) - ROW_GAP
local GOAL_TOP = ROWS_TOP + SUMMARY_HEIGHT + ROW_GAP
local LIST_TOP = GOAL_TOP + GOAL_HEIGHT + ROW_GAP + 24
local FOOT_TOP = LIST_TOP + LIST_HEIGHT + 10
local BOARD_SIZE = Vector2.new(460, FOOT_TOP + 2 * (Viewport.TOUCH_MIN + ROW_GAP) + 10)
-- Seconds the Leave button waits for its second tap.
local CONFIRM_SECONDS = 4

local CREAM = UITheme.textOn("dark")
local GOLD = UITheme.textOn("dark", "accent")
local DIM = UITheme.textOn("dark", "soft")

local snapshot: Snapshot? = nil
local isOpen = false
local noticeToken = 0
local lastResync = 0
-- The two name words picked for a new alliance.
local pickFirst = 1
local pickLast = 1
local leaveArmedAt = -math.huge
-- True while the list shows the week's ranking of alliances.
local showRanking = false

local function reducedMotion(): boolean
	if player:GetAttribute(CombatVFXConfig.REDUCE_MOTION_ATTRIBUTE) == true then
		return true
	end
	local ok, enabled = pcall(function(): boolean
		return GuiService.ReducedMotionEnabled
	end)
	return ok and enabled == true
end

local function corner(parent: GuiObject, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function stroke(parent: GuiObject, color: Color3, transparency: number, thickness: number?)
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Transparency = transparency
	s.Thickness = thickness or 1
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
end

local function frame(parent: Instance, size: UDim2, position: UDim2, color: Color3?): Frame
	local f = Instance.new("Frame")
	f.Size = size
	f.Position = position
	f.BorderSizePixel = 0
	if color then
		f.BackgroundColor3 = color
	else
		f.BackgroundTransparency = 1
	end
	f.Parent = parent
	return f
end

local function label(parent: Instance, text: string, props: { [string]: any }): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.FontFace = Faces.Serif
	l.TextColor3 = CREAM
	l.TextSize = TextSize.Body
	l.TextTruncate = Enum.TextTruncate.AtEnd
	l.Text = text
	for key, value in props do
		(l :: any)[key] = value
	end
	l.Parent = parent
	return l
end

-- "2d 03h", "4h 12m", "3m 05s"
local function formatDuration(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	if s >= 86400 then
		return string.format("%dd %02dh", s // 86400, (s % 86400) // 3600)
	elseif s >= 3600 then
		return string.format("%dh %02dm", s // 3600, (s % 3600) // 60)
	end
	return string.format("%dm %02ds", s // 60, s % 60)
end

local function formatNumber(value: number): string
	local text = string.format("%d", value)
	local grouped = string.gsub(string.reverse(text), "(%d%d%d)", "%1,")
	return (string.gsub(string.reverse(grouped), "^,", ""))
end

-- Root ------------------------------------------------------------------------------------------------

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "AllianceUI"
screenGui.ResetOnSpawn = false
screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.DisplayOrder = 6

local shade = Instance.new("TextButton")
shade.Name = "AllianceShade"
shade.Size = UDim2.fromScale(1, 1)
shade.BackgroundColor3 = Colors.Lacquer
shade.BackgroundTransparency = 1
shade.AutoButtonColor = false
shade.Text = ""
PanelRouter.hide(shade)
shade.Parent = screenGui

local board = frame(shade, UDim2.fromOffset(BOARD_SIZE.X, BOARD_SIZE.Y), UDim2.fromScale(0.5, 0.5), Colors.Lacquer)
board.Name = "AllianceBoard"
board.AnchorPoint = Vector2.new(0.5, 0.5)
board.Active = true
corner(board, UITheme.Sizes.CornerRadius)
stroke(board, Colors.GoldMuted, 0.15, 2)
local boardScale = Instance.new("UIScale")
boardScale.Parent = board

local function fitScale(): number
	if Viewport.isPhone() then
		-- The phone sheet shows the board at its design size and scrolls instead of shrinking it.
		return 1
	end
	local viewport = Viewport.size()
	return math.min(1, (viewport.Y - 32) / BOARD_SIZE.Y, (viewport.X - 32) / BOARD_SIZE.X)
end

local titleSeal = label(board, PLACEHOLDER_ALLIANCE_BANNER, {
	Name = "TitleSeal",
	Position = UDim2.fromOffset(0, 14),
	Size = UDim2.new(1, 0, 0, 34),
	TextXAlignment = Enum.TextXAlignment.Center,
})
UITheme.applyHanzi(titleSeal, TextSize.Hanzi)
local title = label(board, PANEL_TITLE, {
	Name = "Title",
	Position = UDim2.fromOffset(48, 50),
	Size = UDim2.new(1, -96, 0, 24),
	TextXAlignment = Enum.TextXAlignment.Center,
})
MurimFrame.title(title, TextSize.Heading)
local subtitle = label(board, "", {
	Name = "Subtitle",
	Position = UDim2.fromOffset(20, 78),
	Size = UDim2.new(1, -40, 0, 20),
	TextXAlignment = Enum.TextXAlignment.Center,
	TextColor3 = DIM,
	TextSize = TextSize.Caption,
})

local closeButton = Instance.new("TextButton")
closeButton.AutoButtonColor = false
closeButton.Size = UDim2.fromOffset(28, 28)
closeButton.Position = UDim2.new(1, -42, 0, 14)
closeButton.BackgroundColor3 = Colors.Cinnabar
closeButton.FontFace = Faces.Title
closeButton.TextSize = TextSize.Caption
closeButton.TextColor3 = Colors.Parchment
closeButton.Text = UITheme.Glyphs.Close
closeButton.Parent = board
MurimFrame.closeSeal(closeButton)
InfoTip.attachBeside(closeButton, "Alliance")

local rule = frame(board, UDim2.new(1, -32, 0, 1), UDim2.fromOffset(16, 104), Colors.GoldMuted)
rule.BackgroundTransparency = 0.3

-- The alliance: its name and number, the week's points and the player's own.
local summary = frame(board, UDim2.new(1, -32, 0, SUMMARY_HEIGHT), UDim2.fromOffset(16, ROWS_TOP), Colors.LacquerLight)
summary.Name = "Summary"
corner(summary, UITheme.Sizes.CornerRadiusSmall)
stroke(summary, Colors.GoldMuted, 0.6)
local summaryName = label(summary, "", {
	Name = "AllianceName",
	Position = UDim2.fromOffset(12, 6),
	Size = UDim2.new(1, -112, 0, 22),
	TextSize = TextSize.Body,
})
local summaryState = label(summary, "", {
	Name = "State",
	Position = UDim2.new(1, -96, 0, 6),
	Size = UDim2.fromOffset(84, 22),
	TextXAlignment = Enum.TextXAlignment.Right,
	TextSize = TextSize.Small,
})
local summaryDetail = label(summary, "", {
	Name = "Detail",
	Position = UDim2.fromOffset(12, 30),
	Size = UDim2.new(1, -24, 0, 38),
	TextColor3 = DIM,
	TextSize = TextSize.Caption,
	TextWrapped = true,
	TextYAlignment = Enum.TextYAlignment.Top,
})

-- The next weekly milestone and its Claim button.
local goal = frame(board, UDim2.new(1, -32, 0, GOAL_HEIGHT), UDim2.fromOffset(16, GOAL_TOP), Colors.LacquerLight)
goal.Name = "Milestone"
corner(goal, UITheme.Sizes.CornerRadiusSmall)
stroke(goal, Colors.GoldMuted, 0.6)
local goalText = label(goal, "", {
	Name = "Text",
	Position = UDim2.fromOffset(12, 4),
	Size = UDim2.new(1, -128, 1, -8),
	TextSize = TextSize.Caption,
	TextWrapped = true,
})
local claimButton = Instance.new("TextButton")
claimButton.Name = "Claim"
claimButton.AutoButtonColor = false
claimButton.Size = UDim2.fromOffset(100, Viewport.TOUCH_MIN)
claimButton.AnchorPoint = Vector2.new(1, 0.5)
claimButton.Position = UDim2.new(1, -6, 0.5, 0)
claimButton.BackgroundColor3 = Colors.LacquerHover
claimButton.FontFace = Faces.Button
claimButton.TextSize = TextSize.Small
claimButton.TextColor3 = DIM
claimButton.Text = "Claim"
claimButton.Parent = goal
corner(claimButton, UITheme.Sizes.CornerRadiusSmall)
stroke(claimButton, Colors.GoldMuted, 0.4)

-- The members by points, or the alliances with a free seat.
local listCaption = label(board, "", {
	Name = "ListCaption",
	Position = UDim2.fromOffset(20, LIST_TOP - 22),
	Size = UDim2.new(1, -40, 0, 20),
	TextColor3 = DIM,
	TextSize = TextSize.Caption,
})
local list = Instance.new("ScrollingFrame")
list.Name = "List"
list.Size = UDim2.new(1, -32, 0, LIST_HEIGHT)
list.Position = UDim2.fromOffset(16, LIST_TOP)
list.BackgroundTransparency = 1
list.BorderSizePixel = 0
list.ScrollBarThickness = 4
list.ScrollBarImageColor3 = Colors.GoldMuted
list.ScrollingDirection = Enum.ScrollingDirection.Y
list.CanvasSize = UDim2.fromOffset(0, 0)
list.Parent = board

-- `id` is the alliance the row's button joins; `key` the idle member it dismisses. One of them at most.
type ListRow = {
	root: Frame,
	name: TextLabel,
	value: TextLabel,
	join: TextButton,
	id: number,
	key: string,
	armedAt: number,
}
local listRows: { ListRow } = {}
local sendJoin: (number) -> ()
local sendDismiss: (ListRow) -> ()
for index = 1, AllianceConfig.MAX_MEMBERS do
	local root = frame(
		list,
		UDim2.new(1, -8, 0, ROW_HEIGHT),
		UDim2.fromOffset(0, (index - 1) * (ROW_HEIGHT + ROW_GAP)),
		Colors.LacquerLight
	)
	root.Name = `Row{index}`
	root.Visible = false
	corner(root, UITheme.Sizes.CornerRadiusSmall)
	stroke(root, Colors.GoldMuted, 0.6)
	local name = label(root, "", {
		Name = "Name",
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(1, -120, 1, 0),
		TextSize = TextSize.Small,
	})
	local value = label(root, "", {
		Name = "Value",
		Position = UDim2.new(1, -104, 0, 0),
		Size = UDim2.fromOffset(92, ROW_HEIGHT),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextSize = TextSize.Small,
	})
	local join = Instance.new("TextButton")
	join.Name = "Join"
	join.AutoButtonColor = false
	join.Size = UDim2.fromOffset(84, ROW_HEIGHT)
	join.Position = UDim2.new(1, -84, 0, 0)
	join.BackgroundColor3 = Colors.Cinnabar
	join.FontFace = Faces.Button
	join.TextSize = TextSize.Small
	join.TextColor3 = CREAM
	join.Text = "Join"
	join.Visible = false
	join.Parent = root
	corner(join, UITheme.Sizes.CornerRadiusSmall)
	local row: ListRow =
		{ root = root, name = name, value = value, join = join, id = 0, key = "", armedAt = -math.huge }
	join.Activated:Connect(function()
		if row.id > 0 then
			sendJoin(row.id)
		elseif row.key ~= "" then
			sendDismiss(row)
		end
	end)
	listRows[index] = row
end

local function footButton(name: string, size: UDim2, position: UDim2): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.AutoButtonColor = false
	button.Size = size
	button.Position = position
	button.BackgroundColor3 = Colors.LacquerLight
	button.FontFace = Faces.Button
	button.TextSize = TextSize.Small
	button.TextColor3 = CREAM
	button.Text = ""
	button.TextTruncate = Enum.TextTruncate.AtEnd
	button.Parent = board
	corner(button, UITheme.Sizes.CornerRadiusSmall)
	stroke(button, Colors.GoldMuted, 0.4)
	return button
end

-- Without an alliance: the two name words (a tap shows the next word) and the Found button.
local THIRD = (BOARD_SIZE.X - 32 - 2 * ROW_GAP) / 3
local firstButton = footButton("NameFirst", UDim2.fromOffset(THIRD, Viewport.TOUCH_MIN), UDim2.fromOffset(16, FOOT_TOP))
local lastButton = footButton(
	"NameLast",
	UDim2.fromOffset(THIRD, Viewport.TOUCH_MIN),
	UDim2.fromOffset(16 + THIRD + ROW_GAP, FOOT_TOP)
)
-- Switches the list between the week's ranking of alliances and the members (or the free seats).
local rankButton = footButton(
	"Ranking",
	UDim2.fromOffset(THIRD, Viewport.TOUCH_MIN),
	UDim2.fromOffset(16 + 2 * (THIRD + ROW_GAP), FOOT_TOP)
)
-- 進貢 With an alliance: today's tribute, beside the Ranking button.
local HALF = (BOARD_SIZE.X - 32 - ROW_GAP) / 2
local tributeButton =
	footButton("Tribute", UDim2.fromOffset(HALF, Viewport.TOUCH_MIN), UDim2.fromOffset(16 + HALF + ROW_GAP, FOOT_TOP))
-- Found an alliance, or leave the one the player is in.
local mainButton = footButton(
	"Main",
	UDim2.new(1, -32, 0, Viewport.TOUCH_MIN),
	UDim2.fromOffset(16, FOOT_TOP + Viewport.TOUCH_MIN + ROW_GAP)
)

-- Rendering --------------------------------------------------------------------------------------------

local function rejoinLeft(s: Snapshot): number
	return math.max(0, math.ceil(s.rejoinAt - Workspace:GetServerTimeNow()))
end

local function leaveArmed(): boolean
	return os.clock() - leaveArmedAt < CONFIRM_SECONDS
end

local function renderList(s: Snapshot?)
	local shown = 0
	if s and showRanking then
		listCaption.Text = if #s.ranking > 0
			then "Top alliances · points this week"
			else "No alliance has earned points this week."
		for index, entry in s.ranking do
			local row = listRows[index]
			if not row then
				break
			end
			shown = index
			row.id = 0
			row.key = ""
			row.root.Visible = true
			row.join.Visible = false
			row.name.Text = `{index}. {AllianceConfig.name(entry.first, entry.last)} #{entry.id}`
			row.name.TextColor3 = if entry.id == s.id then GOLD else CREAM
			row.value.Visible = true
			row.value.Text = formatNumber(entry.points)
		end
	elseif s and s.id > 0 then
		listCaption.Text = `Members {#s.members} of {AllianceConfig.MAX_MEMBERS} · points this week`
		for index, member in s.members do
			local row = listRows[index]
			if not row then
				break
			end
			shown = index
			row.id = 0
			-- An idle member's row has a Dismiss button in place of their points; a second tap confirms.
			if row.key ~= member.key then
				row.armedAt = -math.huge
			end
			row.key = if member.idle then member.key else ""
			row.root.Visible = true
			row.join.Visible = member.idle
			row.join.Text = if os.clock() - row.armedAt < CONFIRM_SECONDS then "Sure?" else "Dismiss"
			row.name.Text = `{index}. {member.name}{if member.leader then " · Leader" else ""}{if member.idle
				then " · idle"
				else ""}`
			row.name.TextColor3 = if member.me then GOLD else CREAM
			row.value.Visible = not member.idle
			row.value.Text = formatNumber(member.points)
		end
	else
		local open: { AllianceConfig.OpenEntry } = if s then s.open else {}
		listCaption.Text = if not s
			then "..."
			elseif #open > 0 then "Alliances with a free seat"
			else "No alliance has a free seat. Found your own below."
		for index, entry in open do
			local row = listRows[index]
			if not row then
				break
			end
			shown = index
			row.id = entry.id
			row.key = ""
			row.root.Visible = true
			row.join.Visible = true
			row.join.Text = "Join"
			row.name.Text =
				`{AllianceConfig.name(entry.first, entry.last)} #{entry.id} · {entry.count}/{AllianceConfig.MAX_MEMBERS}`
			row.name.TextColor3 = CREAM
			row.value.Visible = false
		end
	end
	for index = shown + 1, #listRows do
		listRows[index].root.Visible = false
		listRows[index].id = 0
		listRows[index].key = ""
	end
	list.CanvasSize = UDim2.fromOffset(0, math.max(0, shown * (ROW_HEIGHT + ROW_GAP) - ROW_GAP))
end

local function renderGoal(s: Snapshot?)
	local ready = s ~= nil and s.claimable > 0
	claimButton.BackgroundColor3 = if ready then Colors.Cinnabar else Colors.LacquerHover
	claimButton.TextColor3 = if ready then CREAM else DIM
	local milestone = if s then AllianceConfig.Milestones[s.claimed + 1] else nil
	if not s then
		goalText.Text = "..."
	elseif not milestone then
		goalText.Text = "Every milestone is claimed this week."
	else
		local share = AllianceConfig.share(milestone)
		goalText.Text =
			`Milestone {s.claimed + 1} of {#AllianceConfig.Milestones}: {formatNumber(milestone.points)} alliance points, {share} of them yours. Pays {milestone.gems} Gems.`
	end
	goalText.TextColor3 = if ready then GOLD else CREAM
end

local function renderFoot()
	local s = snapshot
	local member = s ~= nil and s.id > 0
	firstButton.Visible = not member
	lastButton.Visible = not member
	rankButton.Text = if showRanking then (if member then "Members" else "Free seats") else "Ranking"
	rankButton.Size = UDim2.fromOffset(if member then HALF else THIRD, Viewport.TOUCH_MIN)
	tributeButton.Visible = member
	local canTribute = s ~= nil and s.tribute
	tributeButton.Text = if canTribute
		then `Pay tribute (+{formatNumber(AllianceConfig.TRIBUTE_COINS)} Coins)`
		else "Tribute paid today"
	tributeButton.BackgroundColor3 = if canTribute then Colors.Cinnabar else Colors.LacquerLight
	tributeButton.TextColor3 = if canTribute then CREAM else DIM
	rankButton.Position = UDim2.fromOffset(if member then 16 else 16 + 2 * (THIRD + ROW_GAP), FOOT_TOP)
	firstButton.Text = AllianceConfig.NAME_FIRST[pickFirst]
	lastButton.Text = AllianceConfig.NAME_LAST[pickLast]
	local ready = false
	if not s then
		mainButton.Text = "..."
	elseif member then
		ready = true
		mainButton.Text = if leaveArmed() then "Tap again to leave" else "Leave the alliance"
	elseif not AllianceConfig.isUnlocked(s.highestStage) then
		mainButton.Text = `Clear story stage {AllianceConfig.UNLOCK_STAGE}`
	elseif rejoinLeft(s) > 0 then
		mainButton.Text = `You may join again in {formatDuration(rejoinLeft(s))}`
	else
		ready = true
		mainButton.Text =
			`Found {AllianceConfig.name(pickFirst, pickLast)} ({formatNumber(AllianceConfig.CREATE_COINS)} Coins)`
	end
	mainButton.BackgroundColor3 = if ready and not member then Colors.Cinnabar else Colors.LacquerLight
	mainButton.TextColor3 = if ready then CREAM else DIM
end

local function render()
	local s = snapshot
	renderList(s)
	renderGoal(s)
	renderFoot()
	if not s then
		summaryName.Text = "..."
		summaryState.Text = ""
		summaryDetail.Text = "..."
	elseif s.id > 0 then
		summaryName.Text = `{s.name} #{s.id} · Lv {s.level}`
		summaryName.TextColor3 = CREAM
		summaryState.Text = `{formatNumber(s.points)} pts`
		summaryState.TextColor3 = GOLD
		local nextRenown = AllianceConfig.nextLevelRenown(s.renown)
		local renown = if nextRenown
			then `{formatNumber(s.renown)} / {formatNumber(nextRenown)} renown`
			else `{formatNumber(s.renown)} renown`
		summaryDetail.Text =
			`Lv {s.level} · {AllianceConfig.describeBonus(s.level)} · {renown}\nYours this week: {formatNumber(s.mine)} · New week in {formatDuration(
				s.resetsAt - Workspace:GetServerTimeNow()
			)}`
	else
		summaryName.Text = "No alliance"
		summaryName.TextColor3 = DIM
		summaryState.Text = if AllianceConfig.isUnlocked(s.highestStage) then "" else "Locked"
		summaryState.TextColor3 = DIM
		summaryDetail.Text = if AllianceConfig.isUnlocked(s.highestStage)
			then "Join an alliance below or found your own. Members share one weekly goal."
			else `Clear story stage {AllianceConfig.UNLOCK_STAGE} to join an alliance.`
	end
end

local function showSubtitle()
	subtitle.Text = "Fight in any mode to earn points for your alliance."
	subtitle.TextColor3 = DIM
end

local function showNotice(notice: AllianceRemotes.Notice)
	noticeToken += 1
	local token = noticeToken
	subtitle.Text = notice.message
	subtitle.TextColor3 = if notice.ok then Colors.JadePale else GOLD
	task.delay(NOTICE_SECONDS, function()
		if noticeToken == token then
			showSubtitle()
		end
	end)
end

local function setOpen(open: boolean)
	if open == isOpen then
		return
	end
	isOpen = open
	local still = reducedMotion()
	if open then
		if still then
			shade.BackgroundTransparency = 0.45
			boardScale.Scale = fitScale()
		else
			boardScale.Scale = fitScale() * 0.96
			TweenService:Create(shade, FADE, { BackgroundTransparency = 0.45 }):Play()
			TweenService:Create(boardScale, FADE, { Scale = fitScale() }):Play()
		end
		lastResync = os.clock()
		leaveArmedAt = -math.huge
		actionRemote:FireServer(Actions.Refresh)
		render()
	elseif still then
		shade.BackgroundTransparency = 1
	else
		TweenService:Create(shade, FADE, { BackgroundTransparency = 1 }):Play()
	end
end

sendDismiss = function(row: ListRow)
	local s = snapshot
	local key = row.key
	if not s or s.id <= 0 or key == "" then
		return
	end
	if os.clock() - row.armedAt < CONFIRM_SECONDS then
		row.armedAt = -math.huge
		actionRemote:FireServer(Actions.Dismiss, key)
	else
		row.armedAt = os.clock()
	end
	renderList(snapshot)
end

sendJoin = function(id: number)
	local s = snapshot
	if s and s.id <= 0 and AllianceConfig.isUnlocked(s.highestStage) and rejoinLeft(s) <= 0 then
		actionRemote:FireServer(Actions.Join, id)
	end
end

claimButton.Activated:Connect(function()
	local s = snapshot
	if s and s.claimable > 0 then
		actionRemote:FireServer(Actions.Claim)
	end
end)

tributeButton.Activated:Connect(function()
	local s = snapshot
	if s and s.tribute then
		actionRemote:FireServer(Actions.Tribute)
	end
end)

rankButton.Activated:Connect(function()
	showRanking = not showRanking
	renderList(snapshot)
	renderFoot()
end)

firstButton.Activated:Connect(function()
	pickFirst = pickFirst % #AllianceConfig.NAME_FIRST + 1
	renderFoot()
end)

lastButton.Activated:Connect(function()
	pickLast = pickLast % #AllianceConfig.NAME_LAST + 1
	renderFoot()
end)

mainButton.Activated:Connect(function()
	local s = snapshot
	if not s then
		return
	end
	if s.id > 0 then
		if leaveArmed() then
			leaveArmedAt = -math.huge
			actionRemote:FireServer(Actions.Leave)
		else
			leaveArmedAt = os.clock()
		end
		renderFoot()
	elseif AllianceConfig.isUnlocked(s.highestStage) and rejoinLeft(s) <= 0 then
		actionRemote:FireServer(Actions.Create, pickFirst, pickLast)
	end
end)

syncRemote.OnClientEvent:Connect(function(newSnapshot: Snapshot, notice: AllianceRemotes.Notice?)
	snapshot = newSnapshot
	render()
	if notice then
		showNotice(notice)
	end
end)

local elapsed = 0
RunService.Heartbeat:Connect(function(dt: number)
	elapsed += dt
	if elapsed < 1 or not isOpen then
		return
	end
	elapsed = 0
	if os.clock() - lastResync >= RESYNC_SECONDS then
		lastResync = os.clock()
		actionRemote:FireServer(Actions.Refresh)
	end
	renderFoot()
end)

local function onViewportChanged()
	if isOpen then
		boardScale.Scale = fitScale()
	end
end
Viewport.onChanged(onViewportChanged)

local function watchViewport()
	onViewportChanged()
	local camera = Workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(onViewportChanged)
	end
end
watchViewport()
Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchViewport)

screenGui.Parent = playerGui
PhoneSheet.attach({
	panel = board,
	designSize = BOARD_SIZE,
	scale = boardScale,
	title = PANEL_TITLE,
	visibleFrom = shade,
	hide = closeButton,
	onClose = function()
		PanelRouter.close(PANEL_NAME)
	end,
})
showSubtitle()
render()
PanelRouter.register(PANEL_NAME, {
	roots = { shade },
	close = { closeButton, shade },
	closeDelay = FADE.Time,
	onOpen = function()
		setOpen(true)
	end,
	onClose = function()
		setOpen(false)
	end,
})
actionRemote:FireServer(Actions.Refresh)
