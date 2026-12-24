--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CrewConfig = require(ReplicatedStorage.Shared.CrewConfig)
local CrewRemotes = require(ReplicatedStorage.Shared.CrewRemotes)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

local player = Players.LocalPlayer
local theme = UITheme.Webtoon
local Chrome = theme.Chrome
local TOUCH = theme.Sizes.TouchMin
local PAD = 12
local GAP = 12
local HEADER = 58
local FOOTER = 58
local PANE_HEIGHT = 168
local DEFENSE_TEXT_HEIGHT = 62
local DEFENSE_HEIGHT = DEFENSE_TEXT_HEIGHT + 4 + TOUCH

local gui = Instance.new("ScreenGui")
gui.Name = "CrewUI"
gui.ResetOnSpawn = false
gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.DisplayOrder = 7

local shade = PanelRouter.backdrop(gui)
shade.Selectable = false
PanelRouter.hide(shade)

local panel = WebtoonPanel.frame(shade, {
	name = "CrewBoard",
	surface = "dark" :: "dark",
	anchorPoint = Vector2.new(0.5, 0.5),
	position = UDim2.new(0.5, 0, 0.5, 16),
	size = UDim2.new(1, -28, 1, -60),
	active = true,
})
panel.ClipsDescendants = false
-- The defender fixture supplies a basic GUI without named-child lookup or animated effects.
local supportsChrome = panel.FindFirstChild ~= nil
if supportsChrome then
	WebtoonPanel.chunkyFrame(panel, { fill = Chrome.NavyPanel, bevel = Chrome.GoldBevel })
	local ribbon = WebtoonPanel.titlePlaque(panel, "CREWS", { width = 220 })
	ribbon.plaque.AnchorPoint = Vector2.new(0, 0.5)
	ribbon.plaque.Position = UDim2.fromOffset(PAD, 0)
	ribbon.plaque.Size = UDim2.new(1, -174, 0, Chrome.RibbonHeight)
end
local bounds = Instance.new("UISizeConstraint")
bounds.MaxSize = Vector2.new(730, 480)
bounds.Parent = panel

local function label(parent: Instance, text: string, x: number, y: number, size: UDim2): TextLabel
	local item = Instance.new("TextLabel")
	item.BackgroundTransparency = 1
	item.Position = UDim2.fromOffset(x, y)
	item.Size = size
	item.FontFace = theme.Faces.Caption
	item.TextSize = theme.TextSize.Caption
	item.TextColor3 = theme.Colors.TextLight
	item.TextXAlignment = Enum.TextXAlignment.Left
	item.TextTruncate = Enum.TextTruncate.AtEnd
	item.Text = text
	item.Parent = parent
	return item
end

local function button(
	parent: Instance,
	text: string,
	position: UDim2,
	size: UDim2,
	surface: WebtoonPanel.Surface
): TextButton
	local item = Instance.new("TextButton")
	item.Name = text
	item.Position = position
	item.Size = size
	item.Parent = parent
	if supportsChrome then
		-- The shared press feedback checks the current reduced-motion preference on activation.
		local tone: WebtoonPanel.ChunkyTone = if text == "X"
			then "Crimson"
			elseif surface == "system" then "Ice"
			else "Navy"
		WebtoonPanel.chunkyButton(item, {
			tone = tone,
			text = text,
			textSize = if tone == "Crimson" then 22 else nil,
			bevel = if tone == "Crimson" then Chrome.CloseRedHighlight else Chrome.IceBevel,
		})
		if tone == "Crimson" then
			item.BackgroundColor3 = Chrome.CloseRed
		end
	else
		WebtoonPanel.button(item, { surface = surface, text = text, minTouch = false, radius = 6 })
	end
	return item
end

local function textBox(parent: Instance, name: string, y: number, editable: boolean): TextBox
	local item = Instance.new("TextBox")
	item.Name = name
	item.Position = UDim2.fromOffset(0, y)
	item.Size = UDim2.new(1, -2, 0, TOUCH)
	item.FontFace = theme.Faces.Caption
	item.TextSize = theme.TextSize.Dialogue
	item.TextColor3 = UITheme.webtoonTextOn("paper")
	item.PlaceholderColor3 = UITheme.webtoonTextOn("paper", "soft")
	item.TextEditable = editable
	item.ClearTextOnFocus = false
	item.Text = ""
	WebtoonPanel.dress(item, { surface = "paper", radius = 6 })
	item.Parent = parent
	return item
end

local close = button(panel, "X", UDim2.new(1, -PAD - TOUCH, 0, 8), UDim2.fromOffset(TOUCH, TOUCH), "dark")
close.Name = "Close"

local status = label(panel, "", PAD, 0, UDim2.new(1, -2 * PAD, 0, TOUCH))
status.Name = "Status"
status.AnchorPoint = Vector2.new(0, 1)
status.Position = UDim2.new(0, PAD, 1, -8)
status.TextTruncate = Enum.TextTruncate.None
status.TextWrapped = true
WebtoonPanel.dress(status, { surface = "caption", radius = 6, borderThickness = 1 })
local statusPadding = Instance.new("UIPadding")
statusPadding.PaddingLeft = UDim.new(0, 8)
statusPadding.PaddingRight = UDim.new(0, 8)
statusPadding.Parent = status

local refresh = button(panel, "Refresh", UDim2.new(1, -PAD - 142, 0, 8), UDim2.fromOffset(88, TOUCH), "dark")

local function scroller(parent: Instance, name: string): ScrollingFrame
	local frame = Instance.new("ScrollingFrame")
	frame.Name = name
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.CanvasSize = UDim2.fromOffset(0, 0)
	frame.ScrollingDirection = Enum.ScrollingDirection.Y
	frame.ScrollBarThickness = 4
	frame.ScrollBarImageColor3 = theme.Colors.TextLightMuted
	frame.Parent = parent
	return frame
end

local content = scroller(panel, "CrewContent")
content.Position = UDim2.fromOffset(PAD, HEADER)
content.Size = UDim2.new(1, -2 * PAD, 1, -HEADER - FOOTER)
content.AutomaticCanvasSize = Enum.AutomaticSize.Y

local function pane(name: string): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.BackgroundTransparency = 1
	frame.Parent = content
	return frame
end

local createPane = pane("Create")
local joinPane = pane("Join")
local detailsPane = pane("Details")
local defensePane = pane("Defender")
local rosterPane = pane("Members")

local preview = label(createPane, "", 0, 0, UDim2.new(1, 0, 0, 27))
preview.FontFace = theme.Faces.Heading
preview.TextSize = theme.TextSize.Heading
local wordA, wordB = 1, 1
local function renderPreview()
	preview.Text = assert(CrewConfig.formatName(wordA, wordB), "Invalid Crew name selection")
end

local function selector(y: number, words: { string }, isFirst: boolean)
	local value = label(createPane, words[1], TOUCH + 4, y, UDim2.new(1, -2 * TOUCH - 8, 0, TOUCH))
	value.TextSize = theme.TextSize.Button
	value.TextXAlignment = Enum.TextXAlignment.Center
	local previous = button(createPane, "<", UDim2.fromOffset(0, y), UDim2.fromOffset(TOUCH, TOUCH), "dark")
	local nextWord = button(createPane, ">", UDim2.new(1, -TOUCH - 2, 0, y), UDim2.fromOffset(TOUCH, TOUCH), "dark")
	previous.Name = if isFirst then "PreviousFirstWord" else "PreviousSecondWord"
	nextWord.Name = if isFirst then "NextFirstWord" else "NextSecondWord"
	local function cycle(step: number)
		local index = ((if isFirst then wordA else wordB) + step - 1) % #words + 1
		if isFirst then
			wordA = index
		else
			wordB = index
		end
		value.Text = words[index]
		renderPreview()
	end
	previous.Activated:Connect(function()
		cycle(-1)
	end)
	nextWord.Activated:Connect(function()
		cycle(1)
	end)
end
selector(27, CrewConfig.WORD_A, true)
selector(75, CrewConfig.WORD_B, false)
local create = button(createPane, "Create Crew", UDim2.fromOffset(0, 124), UDim2.new(1, -2, 0, TOUCH), "system")

label(joinPane, "Join with a share code", 0, 0, UDim2.new(1, 0, 0, 27))
local joinCode = textBox(joinPane, "JoinCode", 27, true)
joinCode.PlaceholderText = "Enter Crew code"
local join = button(joinPane, "Join Crew", UDim2.fromOffset(0, 75), UDim2.new(1, -2, 0, TOUCH), "system")
label(joinPane, "Free to create. Up to 20 seats.", 0, 125, UDim2.new(1, 0, 0, 34))

local crewName = label(detailsPane, "", 0, 0, UDim2.new(1, 0, 0, 27))
crewName.FontFace = theme.Faces.Heading
crewName.TextSize = theme.TextSize.Heading
local role = label(detailsPane, "", 0, 29, UDim2.fromOffset(70, 24))
role.TextXAlignment = Enum.TextXAlignment.Center
WebtoonPanel.dress(role, { surface = "system", radius = 6, borderThickness = 1 })
local seats = label(detailsPane, "", 82, 29, UDim2.new(1, -82, 0, 24))
label(detailsPane, "Share code", 0, 54, UDim2.new(1, 0, 0, 21))
local shareCode = textBox(detailsPane, "ShareCode", 75, false)
local leave = button(detailsPane, "Leave Crew", UDim2.fromOffset(0, 124), UDim2.new(1, -2, 0, TOUCH), "system")

local defenseLabel = label(defensePane, "", 0, 0, UDim2.new(1, -2, 0, DEFENSE_TEXT_HEIGHT))
defenseLabel.Name = "Readiness"
defenseLabel.TextTruncate = Enum.TextTruncate.None
defenseLabel.TextWrapped = true
local publish = button(
	defensePane,
	"Publish Defender",
	UDim2.fromOffset(0, DEFENSE_TEXT_HEIGHT + 4),
	UDim2.new(1, -2, 0, TOUCH),
	"system"
)

label(rosterPane, "Members", 0, 0, UDim2.new(1, 0, 0, 27))
local roster = scroller(rosterPane, "Roster")
roster.Position = UDim2.fromOffset(0, 27)
roster.Size = UDim2.new(1, -2, 1, -27)
roster.AutomaticCanvasSize = Enum.AutomaticSize.Y
local rosterLayout = Instance.new("UIListLayout")
rosterLayout.SortOrder = Enum.SortOrder.LayoutOrder
rosterLayout.Padding = UDim.new(0, 4)
rosterLayout.Parent = roster

local snapshot: CrewConfig.Snapshot? = nil
local defense: CrewRemotes.Defense? = nil
local pending = false

local function layout()
	local split = content.AbsoluteSize.X >= 644
	local available = math.max(PANE_HEIGHT, content.AbsoluteSize.Y - 2)
	local width = if split then UDim.new(0.5, -GAP / 2 - 4) else UDim.new(1, -10)
	createPane.Size = UDim2.new(width, UDim.new(0, PANE_HEIGHT))
	joinPane.Size = createPane.Size
	detailsPane.Size = createPane.Size
	defensePane.Size = UDim2.new(width, UDim.new(0, DEFENSE_HEIGHT))
	defensePane.Position = UDim2.fromOffset(0, if snapshot and snapshot.crew then PANE_HEIGHT + GAP else 0)
	rosterPane.Size = UDim2.new(width, UDim.new(0, if split then available else PANE_HEIGHT))
	local second = if split then UDim2.new(0.5, GAP / 2, 0, 0) else UDim2.fromOffset(0, PANE_HEIGHT + GAP)
	joinPane.Position = second
	rosterPane.Position = if split then second else UDim2.fromOffset(0, PANE_HEIGHT + DEFENSE_HEIGHT + 2 * GAP)
end
content:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
layout()

local function setEnabled(item: TextButton, enabled: boolean)
	item.Interactable = enabled
	item.Selectable = enabled
	item.AutoButtonColor = false
	item.TextColor3 = if enabled then theme.Colors.TextLight else theme.Colors.TextLightMuted
	item.BackgroundColor3 = if enabled then Chrome.Ice else Chrome.Navy
end

local function ownerBlocked(crew: CrewConfig.Crew?): boolean
	return crew ~= nil and crew.ownerUserId == player.UserId and #crew.members > 1
end

local function canPublish(): boolean
	return snapshot ~= nil
		and snapshot.crew ~= nil
		and not pending
		and defense ~= nil
		and (defense.state == "ready" or defense.state == "needs-publish")
end

local function render(message: string?, isError: boolean)
	local crew = if snapshot then snapshot.crew else nil
	local showGuest = snapshot ~= nil and crew == nil
	createPane.Visible = showGuest
	joinPane.Visible = showGuest
	detailsPane.Visible = crew ~= nil
	rosterPane.Visible = crew ~= nil
	defensePane.Visible = crew ~= nil or (not showGuest and (pending or defense ~= nil))
	if pending or not defense or defense.state == "pending" then
		defenseLabel.Text = "Checking your defender..."
	elseif defense.state == "unavailable" then
		defenseLabel.Text = "Defender info unavailable. Refresh to try again."
	elseif defense.state == "ready" then
		local count = defense.unitCount
		local heroes = if count == 1 then "hero" else "heroes"
		defenseLabel.Text = `Defender ready: {count} {heroes}, week {defense.weekId}, preview power {defense.power}`
	else
		defenseLabel.Text = "No defender published for this week."
	end
	publish.Visible = crew ~= nil
	setEnabled(publish, canPublish())
	setEnabled(refresh, not pending)
	setEnabled(create, showGuest and not pending)
	setEnabled(join, showGuest and not pending)
	setEnabled(leave, crew ~= nil and not pending and not ownerBlocked(crew))
	status.Text = if ownerBlocked(crew)
		then if message then message .. "\n" .. CrewConfig.OWNER_BLOCKED else CrewConfig.OWNER_BLOCKED
		else message or " "
	status.TextColor3 = UITheme.webtoonTextOn("caption", if isError or ownerBlocked(crew) then "accent" else "base")
end

local function updateSnapshot(view: CrewConfig.Snapshot?)
	local previous = if snapshot and snapshot.crew then snapshot.crew.code else nil
	snapshot = view
	layout()
	local crew = if view then view.crew else nil
	if not crew then
		return
	end
	crewName.Text = crew.name
	if shareCode.Text ~= crew.code then
		shareCode.Text = crew.code
	end
	local owner = crew.ownerUserId == player.UserId
	role.Text = if owner then "Owner" else "Member"
	seats.Text = `{#crew.members} / {crew.capacity} seats`
	leave.Text = if owner then "Retire Crew" else "Leave Crew"
	for _, child in roster:GetChildren() do
		if child:IsA("TextLabel") then
			child:Destroy()
		end
	end
	for index, member in crew.members do
		local name = if member.userId == crew.ownerUserId then member.displayName .. " (Owner)" else member.displayName
		local row = label(roster, name, 0, 0, UDim2.new(1, -8, 0, 28))
		row.LayoutOrder = index
	end
	if previous ~= crew.code then
		roster.CanvasPosition = Vector2.zero
		content.CanvasPosition = Vector2.zero
	end
end

local function request(action: string, ...: any)
	if pending then
		return
	end
	pending = true
	render("Loading Crew membership...", false)
	local args = table.pack(...)
	task.spawn(function()
		local remote = CrewRemotes.getRemote()
		local ok, result = pcall(function(): CrewRemotes.Response?
			return if remote then remote:InvokeServer(action, table.unpack(args, 1, args.n)) else nil
		end)
		pending = false
		if not ok or not result then
			defense = { state = "unavailable", revision = 0 }
			updateSnapshot(nil)
			render("Crew service is unavailable. Refresh to try again.", true)
			return
		end
		defense = result.defense
		updateSnapshot(result.snapshot)
		if result.ok and action == "Join" then
			joinCode.Text = ""
		end
		local message = result.message
		if result.ok and not message and action ~= "Sync" then
			message = if action == "PublishDefense"
				then "Defender published."
				elseif action == "Leave" then "Crew membership ended."
				else "Crew membership updated."
		end
		-- The owner restriction is already shown in the banner when the snapshot confirms it.
		render(if message == CrewConfig.OWNER_BLOCKED and result.snapshot then nil else message, not result.ok)
	end)
end

refresh.Activated:Connect(function()
	request("Sync")
end)
publish.Activated:Connect(function()
	if canPublish() and snapshot and defense then
		request("PublishDefense", snapshot.generation, defense.revision)
	end
end)
create.Activated:Connect(function()
	if snapshot and not snapshot.crew then
		request("Create", wordA, wordB, snapshot.generation)
	end
end)
join.Activated:Connect(function()
	if snapshot and not snapshot.crew then
		local code = CrewConfig.normalizeCode(joinCode.Text)
		if code then
			request("Join", code, snapshot.generation)
		elseif not pending then
			render("Enter a valid 32-character Crew code.", true)
		end
	end
end)
leave.Activated:Connect(function()
	if snapshot and snapshot.crew and not ownerBlocked(snapshot.crew) then
		request("Leave", snapshot.generation)
	end
end)

renderPreview()
render(nil, false)
gui.Parent = player:WaitForChild("PlayerGui")
PanelRouter.register(CrewRemotes.PANEL_NAME, {
	roots = { shade },
	close = { close, shade },
	onOpen = function()
		request("Sync")
	end,
})
