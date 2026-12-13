--!strict

-- Elder Shen's onboarding overlay: a parchment scroll with his portrait, plus a gold focus glow
-- (Shared/FocusHighlight) around the exact control to press. Steps come from Shared/OnboardingConfig; progress is the server-owned
-- `OnboardingStep` attribute. The client only reports what it saw (never rewards), never writes ActivePanel and
-- never touches the battle: the overlay sinks no input except its own two buttons.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local BattleRemotes = require(ReplicatedStorage.BattleRemotes)
local Economy = require(ReplicatedStorage.Shared.Economy)
local FocusHighlight = require(ReplicatedStorage.Shared.FocusHighlight)
local HeroSpriteAssets = require(ReplicatedStorage.HeroSpriteAssets)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local OnboardingConfig = require(ReplicatedStorage.Shared.OnboardingConfig)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local Viewport = require(ReplicatedStorage.Shared.Viewport)

type Step = OnboardingConfig.Step

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
local Colors = UITheme.Colors
local TextSize = UITheme.TextSize
local Faces = UITheme.Faces

local SCROLL_SIZE = Vector2.new(640, 252)
local FOLDED_SIZE = UDim2.fromOffset(420, 76)
local PORTRAIT = 132
local SCAN_INTERVAL = 0.25
-- Clear space between a roller and the content, and between the content and the scroll's side edges.
local ROLLER_GAP = 12
local SIDE_GAP = 24
local HEADER_HEIGHT = 26
local PLAQUE_WIDTH = 252
-- Room around the highlighted button for its glow, so the glow never lies on a neighbour.
local BUTTON_GAP = 16
-- The step counter stops this far short of the content's right edge, clear of the brass cloud corner.
local CORNER_CLEAR = 40
-- Phone: the scroll fits between the stage banner and the bottom bar, with both buttons in a right-hand column.
local PHONE_TOP = 136
local PHONE_BAR = 64
local PHONE_COLUMN = 156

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
		Text = "",
	}, parent)
	MurimFrame.textOn(label, "parchment", tone)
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

local scroll: Frame = make("Frame", {
	Name = "Scroll",
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 112),
	Size = UDim2.fromOffset(SCROLL_SIZE.X, SCROLL_SIZE.Y),
	BackgroundTransparency = 1,
	ZIndex = 2,
}, gui)
MurimFrame.dress(scroll, { inset = 4 })

local portraitFrame: Frame = make("Frame", {
	Name = "Portrait",
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, -PORTRAIT // 3, 0.5, 0),
	Size = UDim2.fromOffset(PORTRAIT, PORTRAIT),
	BackgroundColor3 = Colors.Lacquer,
	ZIndex = 3,
}, scroll)
make("UICorner", { CornerRadius = UDim.new(1, 0) }, portraitFrame)
make("UIStroke", { Color = Colors.Gold, Thickness = 3 }, portraitFrame)
local portrait: ImageLabel = make("ImageLabel", {
	Name = "ElderShen",
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	Image = HeroSpriteAssets.GetExactSprite(OnboardingConfig.GUIDE.spriteKey) or OnboardingConfig.GUIDE.image,
	ScaleType = Enum.ScaleType.Crop,
	ZIndex = 4,
}, portraitFrame)
make("UICorner", { CornerRadius = UDim.new(1, 0) }, portrait)

local content: Frame = make("Frame", {
	Name = "Content",
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 3,
}, scroll)
-- Keeps every row clear of the rollers, the portrait and the side frame.
local contentPadding: UIPadding = make("UIPadding", {}, content)

-- Nameplate: a crimson-lacquer plaque on its own row.
local speaker: TextLabel = make("TextLabel", {
	Name = "Speaker",
	Size = UDim2.fromOffset(PLAQUE_WIDTH, HEADER_HEIGHT),
	FontFace = Faces.Button,
	TextSize = TextSize.Caption,
	Text = `{string.upper(OnboardingConfig.GUIDE.name)}  ·  {OnboardingConfig.GUIDE.title}`,
	ZIndex = 3,
}, content)
MurimFrame.plaque(speaker, Colors.Cinnabar)
speaker.TextColor3 = UITheme.textOn("dark")
local counter = text(content, "Counter", TextSize.Caption, Faces.Numbers, "soft")
counter.AnchorPoint = Vector2.new(1, 0)
counter.Size = UDim2.fromOffset(56, HEADER_HEIGHT)
counter.TextXAlignment = Enum.TextXAlignment.Right
counter.TextYAlignment = Enum.TextYAlignment.Center
counter.TextWrapped = false
local title = text(content, "Title", TextSize.Heading, Faces.Title)
local body = text(content, "Body", TextSize.Body, Faces.Body)
local status = text(content, "Status", TextSize.Caption, Faces.Numbers, "soft")
status.TextYAlignment = Enum.TextYAlignment.Center
status.TextTruncate = Enum.TextTruncate.AtEnd

local skipButton: TextButton = make("TextButton", {
	Name = "SkipTutorial",
	AnchorPoint = Vector2.new(1, 1),
	BackgroundColor3 = Colors.Lacquer,
	FontFace = Faces.Button,
	TextSize = TextSize.Small,
	Text = "Skip Tutorial",
	AutoButtonColor = true,
	ZIndex = 4,
}, content)
MurimFrame.button(skipButton)
skipButton.TextColor3 = UITheme.textOn("dark", "soft")

local primary: TextButton = make("TextButton", {
	Name = "Primary",
	AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.fromScale(1, 1),
	BackgroundColor3 = Colors.Cinnabar,
	FontFace = Faces.Button,
	TextSize = TextSize.Button,
	Text = "",
	AutoButtonColor = true,
	Visible = false,
	ZIndex = 4,
}, content)
MurimFrame.button(primary)
primary.TextColor3 = UITheme.textOn("dark")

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
	end
	focus.setTarget(found, { pointer = pointer })
end

local function updateStatus(step: Step)
	if step.kind == "realm" then
		local state = cultivation
		if state and state.nextRealmQiRequired then
			local qi = math.floor(state.qi)
			status.Text = `Qi {qi} / {state.nextRealmQiRequired}  ·  next: {state.nextRealmName or "?"}`
			primary.AutoButtonColor = qi >= state.nextRealmQiRequired
		else
			status.Text = "Qi gathers..."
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

-- Folded (a panel is open): a slim strip at the top with the hint and Skip Tutorial only.
local function layoutFolded(phone: boolean)
	scroll.Size = FOLDED_SIZE
	scroll.Position = UDim2.new(0.5, 0, 0, 10)
	portraitFrame.Size = UDim2.fromOffset(64, 64)
	portraitFrame.Position = UDim2.new(0, -18, 0.5, 0)
	setPadding(12, if phone then 20 else 60, 12)
	title.Position = UDim2.new()
	title.Size = UDim2.new(1, -132, 1, 0)
	title.TextYAlignment = Enum.TextYAlignment.Center
	skipButton.Position = UDim2.fromScale(1, 1)
end

-- Desktop and tablet: nameplate row, title, body, then a button row along the foot.
local function layoutWide()
	local buttonHeight = 34
	scroll.Size = UDim2.fromOffset(SCROLL_SIZE.X, SCROLL_SIZE.Y)
	scroll.Position = UDim2.new(0.5, 0, 0, 112)
	portraitFrame.Size = UDim2.fromOffset(PORTRAIT, PORTRAIT)
	portraitFrame.Position = UDim2.new(0, -PORTRAIT // 3, 0.5, 0)
	setPadding(MurimFrame.ROLLER_HEIGHT + ROLLER_GAP, PORTRAIT - PORTRAIT // 3 + 16, SIDE_GAP)
	counter.Position = UDim2.new(1, -CORNER_CLEAR, 0, 0)
	title.Position = UDim2.fromOffset(0, HEADER_HEIGHT + 10)
	title.Size = UDim2.new(1, 0, 0, 28)
	title.TextYAlignment = Enum.TextYAlignment.Top
	body.Position = UDim2.fromOffset(0, HEADER_HEIGHT + 42)
	body.Size = UDim2.new(1, 0, 1, -(HEADER_HEIGHT + 42 + buttonHeight + 20))
	status.AnchorPoint = Vector2.new(0, 1)
	status.Position = UDim2.fromScale(0, 1)
	status.Size = UDim2.new(1, -(156 + 124 + BUTTON_GAP * 2), 0, buttonHeight)
	primary.Size = UDim2.fromOffset(156, buttonHeight)
	skipButton.Size = UDim2.fromOffset(124, buttonHeight)
	skipButton.Position = UDim2.new(1, -(156 + BUTTON_GAP), 1, 0)
end

-- Phone: no portrait, text on the left and the two touch-sized buttons stacked on the right.
local function layoutPhone()
	local safe = Viewport.safeSize()
	local touch = Viewport.TOUCH_MIN
	local column = PHONE_COLUMN + BUTTON_GAP + 4
	local height = math.clamp(safe.Y - PHONE_BAR - PHONE_TOP, 160, 172)
	scroll.Size = UDim2.fromOffset(math.min(safe.X - 16, 734), height)
	scroll.Position = UDim2.new(0.5, 0, 0, PHONE_TOP)
	setPadding(MurimFrame.ROLLER_HEIGHT + 4, SIDE_GAP, SIDE_GAP - 4)
	counter.Position = UDim2.new(1, -column, 0, 0)
	title.Position = UDim2.fromOffset(0, HEADER_HEIGHT + 3)
	title.Size = UDim2.new(1, -column, 0, 26)
	title.TextYAlignment = Enum.TextYAlignment.Top
	body.Position = UDim2.fromOffset(0, HEADER_HEIGHT + 30)
	body.Size = UDim2.new(1, -column, 1, -(HEADER_HEIGHT + 30))
	-- The status line shares the nameplate row, between the plaque and the counter.
	status.AnchorPoint = Vector2.new()
	status.Position = UDim2.fromOffset(PLAQUE_WIDTH + 10, 0)
	status.Size = UDim2.new(1, -(PLAQUE_WIDTH + 10 + column + 60), 0, HEADER_HEIGHT)
	primary.Size = UDim2.fromOffset(PHONE_COLUMN, touch)
	skipButton.Size = UDim2.fromOffset(PHONE_COLUMN, touch)
	skipButton.Position = UDim2.new(1, 0, 1, -(touch + BUTTON_GAP))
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
	if folded then
		layoutFolded(phone)
	elseif phone then
		layoutPhone()
	else
		layoutWide()
	end
	portraitFrame.Visible = not phone
	speaker.Visible = not folded
	counter.Visible = not folded
	body.Visible = not folded
	status.Visible = not folded
	title.Text = if folded then step.hint else step.title
	counter.Text = `{stepIndex + 1} / {#OnboardingConfig.Steps}`
	body.Text = step.body
	primary.Text = step.button or ""
	primary.Visible = step.button ~= nil and not folded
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
			status.Text = "Your vessel is not yet full. Fight on; Qi gathers on its own."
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

-- Rotation, window resizes and safe-area changes re-flow the scroll.
Viewport.onChanged(function()
	render()
end)

onStepAttribute()
