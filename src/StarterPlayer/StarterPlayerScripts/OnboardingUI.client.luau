--!strict

-- The arena guide shows the current onboarding step and points to the next control.
-- Progress comes from the server-owned `OnboardingStep` attribute. The guide forwards observed
-- actions to the server and leaves the rest of the game interactive.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local BattleRemotes = require(ReplicatedStorage.BattleRemotes)
local Economy = require(ReplicatedStorage.Shared.Economy)
local FocusHighlight = require(ReplicatedStorage.Shared.FocusHighlight)
local RosterPortraits = require(ReplicatedStorage.Shared.RosterPortraits)
local HeroSpriteAssets = require(ReplicatedStorage.HeroSpriteAssets)
local OnboardingConfig = require(ReplicatedStorage.Shared.OnboardingConfig)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local WebtoonPanel = require(ReplicatedStorage.Shared.WebtoonPanel)

type Step = OnboardingConfig.Step

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
local Theme = UITheme.Webtoon
local TextSize = Theme.TextSize
local Faces = Theme.Faces
local guide = OnboardingConfig.GUIDE
local guidePortrait = assert(RosterPortraits.resolve(guide.heroId), "The arena guide must be a roster hero")

local PANEL_WIDTH = 640
local FOLDED_WIDTH = 420
local PORTRAIT = 116
local PHONE_PORTRAIT = 32
local SCAN_INTERVAL = 0.25
local HEADER_HEIGHT = 26
local SPEAKER_WIDTH = 156
-- Room around the highlighted button for its glow, so the glow never lies on a neighbour.
local BUTTON_GAP = 16
local PHONE_TOP = 136
local PHONE_COLUMN = 142
local SKIP_WIDTH = 124
local GUIDE_HEIGHT = 212
local COMPACT_PADDING = 16

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local instance = Instance.new(className) :: any
	for key, value in props do
		instance[key] = value
	end
	if parent then
		instance.Parent = parent
	end
	return instance
end

local function text(
	parent: Instance,
	name: string,
	size: number,
	face: Font,
	tone: ("base" | "accent" | "soft")?
): TextLabel
	local label: TextLabel = make("TextLabel", {
		Name = name,
		BackgroundTransparency = 1,
		FontFace = face,
		TextSize = size,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextWrapped = true,
		TextColor3 = UITheme.webtoonTextOn("paper", tone),
		Text = "",
	}, parent)
	return label
end

-- Overlay ------------------------------------------------------------------------------------------------------

local gui: ScreenGui = make("ScreenGui", {
	Name = "Onboarding",
	ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets,
	ResetOnSpawn = false,
	DisplayOrder = 12,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Enabled = false,
}, playerGui)

local panel = WebtoonPanel.frame(gui, {
	name = "GuidePanel",
	anchorPoint = Vector2.new(0.5, 0),
	surface = "paper" :: WebtoonPanel.Surface,
	borderThickness = Theme.Sizes.BorderHeavy,
	active = false,
	zIndex = 2,
})

local portraitFrame = WebtoonPanel.frame(panel, {
	name = "Portrait",
	anchorPoint = Vector2.new(0, 0.5),
	surface = "dark" :: WebtoonPanel.Surface,
	clipsDescendants = true,
	active = false,
	zIndex = 3,
})
local rosterFigure = HeroSpriteAssets.CreateHeroFigure(guide.heroId, nil, {
	name = "GuideFigure",
	exact = true,
	size = UDim2.fromScale(0.92, 0.92),
	position = UDim2.fromScale(0.5, 0.98),
	zIndex = 4,
})
if rosterFigure then
	rosterFigure.Parent = portraitFrame
end
if guidePortrait.image then
	local portrait: ImageLabel = make("ImageLabel", {
		Name = "GuidePortrait",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Image = guidePortrait.image,
		ScaleType = Enum.ScaleType.Crop,
		ZIndex = 5,
	}, portraitFrame)
	if rosterFigure then
		local function refreshPortrait()
			rosterFigure.Visible = not portrait.IsLoaded
		end
		portrait:GetPropertyChangedSignal("IsLoaded"):Connect(refreshPortrait)
		refreshPortrait()
	end
end

local content: Frame = make("Frame", {
	Name = "Content",
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 3,
}, panel)
local contentPadding: UIPadding = make("UIPadding", {}, content)

local speaker: TextLabel = make("TextLabel", {
	Name = "Speaker",
	Size = UDim2.fromOffset(SPEAKER_WIDTH, HEADER_HEIGHT),
	FontFace = Faces.Caption,
	TextSize = TextSize.Caption,
	Text = `{guidePortrait.name} · {guide.title}`,
	TextColor3 = UITheme.webtoonTextOn("caption"),
	ZIndex = 3,
}, content)
WebtoonPanel.dress(speaker, { surface = "caption", borderColor = Theme.Colors.Border })
local counter = text(content, "Counter", TextSize.Caption, Faces.Caption, "soft")
counter.AnchorPoint = Vector2.new(1, 0)
counter.Size = UDim2.fromOffset(56, HEADER_HEIGHT)
counter.TextXAlignment = Enum.TextXAlignment.Right
counter.TextYAlignment = Enum.TextYAlignment.Center
counter.TextWrapped = false
local title = text(content, "Title", TextSize.Heading, Faces.Heading)
local body = text(content, "Body", TextSize.Dialogue, Faces.Dialogue)
local status = text(content, "Status", TextSize.Caption, Faces.Caption, "soft")
status.TextYAlignment = Enum.TextYAlignment.Center
status.TextTruncate = Enum.TextTruncate.AtEnd

local skipButton: TextButton = make("TextButton", {
	Name = "SkipTutorial",
	AnchorPoint = Vector2.new(1, 1),
	Text = "Skip Tutorial",
	ZIndex = 4,
}, content)
WebtoonPanel.button(skipButton, { surface = "dark", textSize = TextSize.Caption, minTouch = false })

local primary: TextButton = make("TextButton", {
	Name = "Primary",
	AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.fromScale(1, 1),
	Text = "",
	Visible = false,
	ZIndex = 4,
}, content)
WebtoonPanel.button(primary, { surface = "system", minTouch = false })

local focus = FocusHighlight.new(gui)

-- State --------------------------------------------------------------------------------------------------------

local actionRemote =
	ReplicatedStorage:WaitForChild(OnboardingConfig.FOLDER_NAME):WaitForChild(OnboardingConfig.ACTION) :: RemoteEvent

type CultivationState = {
	qi: number,
	realmIndex: number,
	nextRealmName: string?,
	nextRealmQiRequired: number?,
	prologueCompleted: boolean?,
	tutorialSummonClaimed: boolean?,
}

local stepIndex = OnboardingConfig.DONE
local prologueDone = false
local cultivation: CultivationState? = nil
local lastGold: number? = nil
local goldBaseline: number? = nil
local folded = false
local portraitCompact = false

local function currentStep(): Step?
	return if prologueDone then OnboardingConfig.getStep(stepIndex) else nil
end

local function report(step: Step)
	actionRemote:FireServer(OnboardingConfig.Actions.Complete, step.id)
end

local function shown(object: GuiObject): boolean
	local node: Instance? = object
	while node and node ~= playerGui do
		if node:IsA("GuiObject") and not node.Visible then
			return false
		elseif node:IsA("ScreenGui") and not node.Enabled then
			return false
		end
		node = node.Parent
	end
	return node == playerGui and object.AbsoluteSize.X > 0 and object.AbsoluteSize.Y > 0
end

local function findPath(path: string): GuiObject?
	local node: Instance? = playerGui
	for part in string.gmatch(path, "[^/]+") do
		node = node and node:FindFirstChild(part)
	end
	return if node and node:IsA("GuiObject") then node else nil
end

local function findButton(prefix: string): GuiObject?
	for _, screen in playerGui:GetChildren() do
		if screen:IsA("ScreenGui") and screen.Enabled and screen ~= gui then
			for _, object in screen:GetDescendants() do
				if
					object:IsA("TextButton")
					and string.sub(object.Text, 1, #prefix) == prefix
					and object.Active
					and shown(object)
				then
					return object
				end
			end
		end
	end
	return nil
end

-- The arena wallet is the top-right list of currency pills; gold is its first pill.
local function findGoldPill(): GuiObject?
	local root = findPath("MurimArena/Root")
	if not root then
		return nil
	end
	for _, child in root:GetChildren() do
		if child:IsA("Frame") and child.AnchorPoint.X == 1 and child:FindFirstChildOfClass("UIListLayout") then
			for _, pill in child:GetChildren() do
				if pill:IsA("Frame") and pill.LayoutOrder == 1 then
					return pill
				end
			end
		end
	end
	return nil
end

local function resolve(key: string): GuiObject?
	local kind, value = string.match(key, "^(%w+):(.+)$")
	local found: GuiObject? = nil
	if kind == "self" then
		found = if primary.Visible and not folded then primary else nil
	elseif kind == "nav" then
		local nav = findPath("MurimArena/Root/BottomNav")
		local button = nav and nav:FindFirstChild(value :: string, true)
		found = if button and button:IsA("GuiObject") then button else nil
	elseif kind == "button" then
		found = findButton(value :: string)
	elseif kind == "wallet" then
		found = findGoldPill()
	elseif kind == "path" then
		found = findPath(value :: string)
	end
	return if found and shown(found) then found else nil
end

local function updateStatus(step: Step)
	if step.kind == "realm" then
		local state = cultivation
		if state and state.nextRealmQiRequired then
			local qi = math.floor(state.qi)
			status.Text = `Qi {qi} / {state.nextRealmQiRequired} · {state.nextRealmName or "Next realm"}`
			primary.AutoButtonColor = qi >= state.nextRealmQiRequired
		else
			status.Text = "Building Qi…"
		end
	elseif step.kind == "goldGained" and lastGold then
		status.Text = `Coins {lastGold}`
	else
		status.Text = ""
	end
end

local function setPadding(top: number, left: number, right: number)
	contentPadding.PaddingTop = UDim.new(0, top)
	contentPadding.PaddingBottom = UDim.new(0, top)
	contentPadding.PaddingLeft = UDim.new(0, left)
	contentPadding.PaddingRight = UDim.new(0, right)
end

-- Keep the hint and Skip Tutorial above a routed panel without covering its controls.
local function layoutFolded(phone: boolean, safeWidth: number)
	local buttonHeight = if phone then Viewport.TOUCH_MIN else 36
	panel.Size = UDim2.fromOffset(math.min(FOLDED_WIDTH, safeWidth - 16), buttonHeight + COMPACT_PADDING)
	panel.Position = UDim2.new(0.5, 0, 0, 10)
	portraitFrame.Size = UDim2.fromOffset(40, 40)
	portraitFrame.Position = UDim2.new(0, 8, 0.5, 0)
	setPadding(8, if phone then 12 else 60, 12)
	title.Position = UDim2.new()
	title.Size = UDim2.new(1, -(SKIP_WIDTH + BUTTON_GAP), 1, 0)
	title.TextSize = if phone then TextSize.Dialogue else TextSize.Heading
	title.TextYAlignment = Enum.TextYAlignment.Center
	skipButton.Size = UDim2.fromOffset(SKIP_WIDTH, buttonHeight)
	skipButton.Position = UDim2.fromScale(1, 1)
end

-- Move the actions beside the copy on landscape phones to leave room for the arena controls.
local function layoutExpanded(phone: boolean, safe: Vector2, hasPrimary: boolean)
	local width = math.min(PANEL_WIDTH, safe.X - 16)
	local sideActions = phone and width >= 520
	local buttonHeight = if phone then Viewport.TOUCH_MIN else 36
	local height = GUIDE_HEIGHT
	local top = if phone then PHONE_TOP else 112
	if sideActions then
		height = math.clamp(safe.Y - Viewport.PHONE_BAR - top, 140, 172)
	end
	panel.Size = UDim2.fromOffset(width, height)
	panel.Position = UDim2.new(0.5, 0, 0, top)
	local portraitSize = if phone then PHONE_PORTRAIT else PORTRAIT
	portraitFrame.Size = UDim2.fromOffset(portraitSize, portraitSize)
	portraitFrame.Position = if phone then UDim2.fromOffset(12, 10 + HEADER_HEIGHT / 2) else UDim2.new(0, 14, 0.5, 0)
	setPadding(if phone then 10 else 14, if phone then 12 else PORTRAIT + 28, if phone then 12 else 14)
	speaker.Position = UDim2.fromOffset(if phone then PHONE_PORTRAIT + 6 else 0, 0)

	local actionColumn = if sideActions then PHONE_COLUMN + BUTTON_GAP else 0
	local actionRow = if sideActions then 0 else buttonHeight + 8
	local bodyTop = HEADER_HEIGHT + 32
	counter.Position = UDim2.new(1, -actionColumn, 0, 0)
	title.Position = UDim2.fromOffset(0, HEADER_HEIGHT + 4)
	title.Size = UDim2.new(1, -actionColumn, 0, 26)
	title.TextSize = TextSize.Heading
	title.TextYAlignment = Enum.TextYAlignment.Top
	body.Position = UDim2.fromOffset(0, bodyTop)
	body.Size = UDim2.new(1, -actionColumn, 1, -(bodyTop + actionRow + 20))
	status.AnchorPoint = Vector2.new(0, 1)
	status.Position = UDim2.new(0, 0, 1, -actionRow)
	status.Size = UDim2.new(1, -actionColumn, 0, 20)
	local primaryWidth = if phone and not sideActions
		then math.min(PHONE_COLUMN, math.floor((width - 24 - BUTTON_GAP) / 2))
		else PHONE_COLUMN
	primary.Size = UDim2.fromOffset(primaryWidth, buttonHeight)
	skipButton.Size =
		UDim2.fromOffset(if sideActions then PHONE_COLUMN else math.min(SKIP_WIDTH, primaryWidth), buttonHeight)
	local skipX = if hasPrimary and not sideActions then -(primaryWidth + BUTTON_GAP) else 0
	local skipY = if hasPrimary and sideActions then -(buttonHeight + BUTTON_GAP) else 0
	skipButton.Position = UDim2.new(1, skipX, 1, skipY)
end

local function layoutGuide(step: Step, phone: boolean, safe: Vector2, compact: boolean)
	if compact then
		layoutFolded(phone, safe.X)
	else
		layoutExpanded(phone, safe, step.button ~= nil)
	end
	portraitFrame.Visible = not (phone and compact)
	speaker.Visible = not compact
	counter.Visible = not compact
	body.Visible = not compact
	status.Visible = not compact
	title.Text = if compact then step.hint else step.title
	primary.Visible = step.button ~= nil and not compact
end

local function positionPortraitGuide(step: Step, target: GuiObject?)
	if folded or not Viewport.isPhone() then
		return
	end
	local safe = Viewport.safeSize()
	if safe.X >= safe.Y then
		return
	end

	local top, compact = PHONE_TOP, false
	if target and target:IsA("GuiButton") and not target:IsDescendantOf(gui) then
		local targetMin = target.AbsolutePosition - gui.AbsolutePosition
		local targetMax = targetMin + target.AbsoluteSize
		local left = (safe.X - math.min(PANEL_WIDTH, safe.X - 16)) / 2
		local right = safe.X - left
		if targetMin.X < right and targetMax.X > left and targetMin.Y < top + GUIDE_HEIGHT and targetMax.Y > top then
			local gap = Viewport.GAP_MIN
			local below = math.ceil(targetMax.Y + gap)
			local above = math.floor(targetMin.Y - gap)
			if below + GUIDE_HEIGHT <= safe.Y - gap then
				top = below
			elseif above - GUIDE_HEIGHT >= gap then
				top = above - GUIDE_HEIGHT
			elseif step.button == nil then
				-- Keep the hint and Skip Tutorial reachable without covering the Arena action.
				local compactHeight = Viewport.TOUCH_MIN + COMPACT_PADDING
				if below + compactHeight <= safe.Y - gap then
					top, compact = below, true
				elseif above - compactHeight >= gap then
					top, compact = above - compactHeight, true
				end
			end
		end
	end
	if portraitCompact ~= compact then
		portraitCompact = compact
		layoutGuide(step, true, safe, compact)
	end
	if panel.Position.Y.Offset ~= top then
		panel.Position = UDim2.new(0.5, 0, 0, top)
	end
end

local function refreshTarget()
	local step = currentStep()
	local found: GuiObject? = nil
	local pointer = false
	if step then
		for _, key in step.targets do
			found = resolve(key)
			if found then
				-- Only the bottom bar has clear space beside it for the pointer; other targets sit among text.
				pointer = string.sub(key, 1, 4) == "nav:"
				break
			end
		end
		positionPortraitGuide(step, found)
	end
	focus.setTarget(found, { pointer = pointer })
end

-- The summon reveal covers the whole screen and draws above the guide; the guide waits for it to close
-- so its card never opens unseen behind the reveal.
local REVEAL_GUI = "SummonReveal"

local function render()
	local step = currentStep()
	if step and playerGui:FindFirstChild(REVEAL_GUI) then
		step = nil
	end
	gui.Enabled = step ~= nil
	if not step then
		focus.setTarget(nil)
		return
	end
	folded = PanelRouter.current() ~= PanelRouter.NONE
	local phone = Viewport.isPhone()
	local safe = Viewport.safeSize()
	portraitCompact = false
	layoutGuide(step, phone, safe, folded)
	counter.Text = `{stepIndex + 1} / {#OnboardingConfig.Steps}`
	body.Text = step.body
	primary.Text = step.button or ""
	updateStatus(step)
	refreshTarget()
end

local function arm()
	local step = currentStep()
	goldBaseline = lastGold
	render()
	if not step then
		return
	end
	local panelOpen = step.kind == "panelOpened"
		and step.panels ~= nil
		and table.find(step.panels, PanelRouter.current()) ~= nil
	local realmReached = step.kind == "realm" and cultivation ~= nil and cultivation.realmIndex >= (step.realm or 2)
	if panelOpen or realmReached then
		report(step)
	end
end

-- Real game signals -> reports ---------------------------------------------------------------------------------

primary.Activated:Connect(function()
	local step = currentStep()
	if not step then
		return
	end
	if step.kind == "ack" then
		report(step)
	elseif step.kind == "realm" then
		local state = cultivation
		if state and state.nextRealmQiRequired and state.qi >= state.nextRealmQiRequired then
			Remotes.GetRemote(Remotes.RequestBreakthrough):FireServer()
		else
			status.Text = "Keep fighting to build Qi."
		end
	end
end)

skipButton.Activated:Connect(function()
	actionRemote:FireServer(OnboardingConfig.Actions.Skip)
	stepIndex = OnboardingConfig.DONE
	render()
end)

local function onStepAttribute()
	local value = player:GetAttribute(OnboardingConfig.ATTRIBUTE)
	stepIndex = if type(value) == "number" then value else OnboardingConfig.DONE
	arm()
end
player:GetAttributeChangedSignal(OnboardingConfig.ATTRIBUTE):Connect(onStepAttribute)

Remotes.GetRemote(Remotes.StateSync).OnClientEvent:Connect(function(state: CultivationState)
	cultivation = state
	local ready = state.prologueCompleted == true and state.tutorialSummonClaimed == true
	if ready ~= prologueDone then
		prologueDone = ready
		arm()
		return
	end
	local step = currentStep()
	if step and step.kind == "realm" then
		if state.realmIndex >= (step.realm or 2) then
			report(step)
		end
		updateStatus(step)
	end
end)

PanelRouter.onChanged(function(name: string)
	local step = currentStep()
	if step and step.kind == "panelOpened" and step.panels and table.find(step.panels, name) then
		report(step)
	end
	render()
end)

task.spawn(function()
	BattleRemotes.get(BattleRemotes.BattleEnd).OnClientEvent:Connect(function(payload: BattleRemotes.EndPayload)
		local step = currentStep()
		if step and step.kind == "battleVictory" and payload.result == "victory" then
			report(step)
		end
	end)
end)

-- Coins are the purse's own attribute (Shared/Economy), the number the arena wallet shows.
local function onCoinsChanged()
	local coins = player:GetAttribute(Economy.COINS_ATTRIBUTE)
	if typeof(coins) ~= "number" then
		return
	end
	lastGold = coins
	local step = currentStep()
	if not step or step.kind ~= "goldGained" then
		return
	end
	-- Coins spent during the step lower the mark, so the next Coins earned still count.
	if goldBaseline ~= nil and coins > goldBaseline then
		report(step)
	else
		goldBaseline = coins
	end
	updateStatus(step)
end
player:GetAttributeChangedSignal(Economy.COINS_ATTRIBUTE):Connect(onCoinsChanged)
onCoinsChanged()

-- The focus glow follows its target every frame by itself; which control is the target is re-resolved a few
-- times a second, because panels and their buttons come and go.
local sinceScan = 0
RunService.Heartbeat:Connect(function(dt: number)
	sinceScan += dt
	if gui.Enabled and sinceScan >= SCAN_INTERVAL then
		sinceScan = 0
		refreshTarget()
	end
end)

local function onRevealChanged(child: Instance)
	if child.Name == REVEAL_GUI then
		-- Deferred: on removal the child is still in PlayerGui while this runs.
		task.defer(render)
	end
end
playerGui.ChildAdded:Connect(onRevealChanged)
playerGui.ChildRemoved:Connect(onRevealChanged)

-- Rotation, window resize and safe-area changes reflow the guide.
Viewport.onChanged(function()
	render()
end)

onStepAttribute()
