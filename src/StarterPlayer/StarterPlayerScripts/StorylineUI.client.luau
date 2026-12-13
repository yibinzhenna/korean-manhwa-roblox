--!strict

-- Storyline stage-select scroll (one tab per act) and scene flow.
-- Display only: challenges are StorylineAction requests; StorylineSync / StorylineResult are the truth.
-- Opens when LocalPlayer.ActivePanel == "Storyline" (the Act I button in MurimArenaUI's stage modal).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local InfoTip = require(ReplicatedStorage.Shared.InfoTip)
local MurimFrame = require(ReplicatedStorage.Shared.MurimFrame)
local PhoneSheet = require(ReplicatedStorage.Shared.PhoneSheet)
local Viewport = require(ReplicatedStorage.Shared.Viewport)
local UITheme = require(ReplicatedStorage.Shared.UITheme)
local PanelRouter = require(ReplicatedStorage.Shared.PanelRouter)
local BattleConfig = require(ReplicatedStorage.BattleConfig)
local HeroRoster = require(ReplicatedStorage.HeroRoster)
local StorylineConfig = require(ReplicatedStorage.Shared.StorylineConfig)
local AgendaConfig = require(ReplicatedStorage.Shared.AgendaConfig)
script.Parent:WaitForChild("StorylineDialogue") -- sibling modules may be cloned after this script starts
local StorylineDialogue = require(script.Parent.StorylineDialogue)
script.Parent:WaitForChild("BossEntrance")
local BossEntrance = require(script.Parent.BossEntrance)
local StorylineRemotes = require(ReplicatedStorage.Shared.StorylineRemotes)
local BattleRemotes = require(ReplicatedStorage.BattleRemotes)

local UNLOCK_NOTICE_SECONDS = 8

type Snapshot = StorylineRemotes.Snapshot
type Result = StorylineRemotes.Result
type Stage = StorylineConfig.Stage
type Act = StorylineConfig.Act

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local actionRemote = StorylineRemotes.getRemote(StorylineRemotes.ACTION)
local syncRemote = StorylineRemotes.getRemote(StorylineRemotes.SYNC)
local resultRemote = StorylineRemotes.getRemote(StorylineRemotes.RESULT)
local Actions = StorylineRemotes.Actions
local PANEL_NAME = StorylineRemotes.PANEL_NAME

local C = {
	Parchment = UITheme.Colors.Parchment,
	ParchmentDeep = UITheme.Colors.ParchmentDeep,
	ParchmentShade = UITheme.Colors.ParchmentShade,
	Lacquer = UITheme.Colors.LacquerLight,
	Gold = UITheme.Colors.Gold,
	GoldPale = UITheme.Colors.GoldPale,
	Ink = UITheme.Colors.Ink,
	InkSoft = UITheme.Colors.InkSoft,
	Seal = UITheme.Colors.Cinnabar,
	Jade = UITheme.Colors.Jade,
	Cream = UITheme.Colors.Text,
}
local SERIF = UITheme.Faces.Serif
local SERIF_BOLD = UITheme.Faces.Title
local SANS = UITheme.Faces.Body
local SANS_BOLD = UITheme.Faces.Button

local PANEL_SIZE = Vector2.new(600, 640)
local MODE_WIDTH = 84
-- The stage is fought in the arena: the fight must start within START_TIMEOUT of the challenge, and its
-- result must arrive within FIGHT_TIMEOUT of that (15 rounds at 1x speed run a little over a minute).
local START_TIMEOUT = 10
local FIGHT_TIMEOUT = 240
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)

local snapshot: Snapshot? = nil
local fightStarted = false
local latestResult: Result? = nil
local isOpen = false
local busy = false
local noticeToken = 0
local selectedAct = 1

-- Helpers ----------------------------------------------------------------------------------------

local function new(className: string, props: { [string]: any }?, parent: Instance?): any
	local instance = Instance.new(className) :: any
	if props then
		for key, value in props do
			instance[key] = value
		end
	end
	if parent then
		instance.Parent = parent
	end
	return instance
end

local function corner(parent: Instance, radius: number?)
	new("UICorner", { CornerRadius = UDim.new(0, radius or 10) }, parent)
end

local function stroke(parent: Instance, color: Color3, thickness: number)
	new("UIStroke", { Color = color, Thickness = thickness, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, parent)
end

local function text(parent: Instance, props: { [string]: any }): TextLabel
	local label = new("TextLabel", {
		BackgroundTransparency = 1,
		Text = "",
		FontFace = SANS,
		TextSize = 15,
		TextColor3 = C.Ink,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, parent)
	for key, value in props do
		(label :: any)[key] = value
	end
	return label
end

local function formatNumber(value: number): string
	local formatted = tostring(math.floor(value))
	while true do
		local replaced, count = string.gsub(formatted, "^(-?%d+)(%d%d%d)", "%1,%2")
		formatted = replaced
		if count == 0 then
			return formatted
		end
	end
end

local function rewardText(rewards: StorylineConfig.Rewards): string
	local parts = {}
	if rewards.edicts > 0 then
		table.insert(parts, `{rewards.edicts} Edicts`)
	end
	local currencies: { { amount: number?, label: string } } = {
		{ amount = rewards.coins, label = "Coins" },
		{ amount = rewards.gems, label = "Gems" },
		{ amount = rewards.spiritIron, label = "Spirit Iron" },
	}
	for _, currency in currencies do
		local amount = currency.amount
		if amount and amount > 0 then
			table.insert(parts, `{formatNumber(amount)} {currency.label}`)
		end
	end
	local shards = rewards.shards
	if shards then
		local hero = HeroRoster.getHero(shards.heroId)
		table.insert(parts, `{shards.amount} {if hero then hero.name else shards.heroId} shards`)
	end
	return table.concat(parts, ", ")
end

local function send(action: string, arg: any?)
	actionRemote:FireServer(action, arg)
end

-- Layout -----------------------------------------------------------------------------------------

local gui = new("ScreenGui", {
	Name = "StorylineScroll",
	ResetOnSpawn = false,
	ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets,
	DisplayOrder = 8,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
})
local shade: TextButton = new("TextButton", {
	Text = "",
	AutoButtonColor = false,
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = C.Ink,
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Active = true,
}, gui)
local panel: CanvasGroup = new("CanvasGroup", {
	Size = UDim2.fromOffset(PANEL_SIZE.X, PANEL_SIZE.Y),
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	BackgroundTransparency = 1,
	GroupTransparency = 1,
	Active = true,
}, gui)
local panelScale = new("UIScale", {}, panel)

-- Hanging scroll: lacquer rods with gold finials around a parchment sheet.
local body = new("Frame", {
	Size = UDim2.fromOffset(PANEL_SIZE.X - 60, PANEL_SIZE.Y - 40),
	Position = UDim2.fromOffset(30, 20),
	BackgroundColor3 = C.Parchment,
}, panel)
MurimFrame.dress(body, { rollers = false })
MurimFrame.roller(panel, UDim2.fromOffset(0, 6), nil, 2)
MurimFrame.roller(panel, UDim2.new(0, 0, 1, -6), Vector2.new(0, 1), 2)

local seal = new("Frame", {
	Size = UDim2.fromOffset(56, 56),
	Position = UDim2.fromOffset(22, 26),
	BackgroundColor3 = C.Seal,
}, body)
corner(seal, 6)
stroke(seal, C.Gold, 1.5)
local sealGlyph = text(seal, {
	Size = UDim2.fromScale(1, 1),
	TextXAlignment = Enum.TextXAlignment.Center,
})
UITheme.applyHanzi(sealGlyph, 26)
local actTitle = text(body, {
	Size = UDim2.fromOffset(360, 32),
	Position = UDim2.fromOffset(92, 24),
	FontFace = SERIF_BOLD,
	TextSize = 26,
})
local progressLabel = text(body, {
	Size = UDim2.fromOffset(380, 20),
	Position = UDim2.fromOffset(92, 60),
	TextColor3 = C.InkSoft,
})
local closeButton: TextButton = new("TextButton", {
	Size = UDim2.fromOffset(34, 34),
	Position = UDim2.new(1, -52, 0, 26),
	BackgroundColor3 = C.Lacquer,
	Text = UITheme.Glyphs.Close,
	FontFace = SANS_BOLD,
	TextSize = 16,
	TextColor3 = C.GoldPale,
}, body)
MurimFrame.closeSeal(closeButton)
InfoTip.attachBeside(closeButton, "Storyline")
MurimFrame.plaque(actTitle)
actTitle.TextXAlignment = Enum.TextXAlignment.Center
actTitle.TextSize = 22
new("Frame", {
	Size = UDim2.new(1, -44, 0, 1),
	Position = UDim2.fromOffset(22, 96),
	BackgroundColor3 = C.Gold,
	BorderSizePixel = 0,
}, body)

-- Act selector tabs: one fixed-width tab per act in a row that scrolls sideways. The plaque above names the act.
local tabBar = new("ScrollingFrame", {
	Size = UDim2.new(1, -44 - MODE_WIDTH - 8, 0, 32),
	Position = UDim2.fromOffset(22, 102),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ScrollBarThickness = 0,
	ScrollingDirection = Enum.ScrollingDirection.X,
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.X,
}, body)
Viewport.touchRow(tabBar, 32)
new("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 8),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, tabBar)
local tabs: { [number]: TextButton } = {}
local render: () -> ()

-- 險境 Hard mode switch, at the end of the act tabs. The server decides what Hard allows.
local hardMode = false
local modeButton: TextButton = new("TextButton", {
	Name = "Mode",
	Size = UDim2.fromOffset(MODE_WIDTH, 32),
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -22, 0, 102),
	FontFace = SANS_BOLD,
	TextSize = 15,
	Text = "Normal",
}, body)
Viewport.touchRow(modeButton, 32)
MurimFrame.button(modeButton, { textStroke = false })
modeButton.Activated:Connect(function()
	if not busy then
		hardMode = not hardMode
		render()
	end
end)
for _, act in StorylineConfig.Acts do
	local tab: TextButton = new("TextButton", {
		Size = UDim2.new(0, 84, 1, 0),
		LayoutOrder = act.number,
		FontFace = SANS_BOLD,
		TextSize = 15,
		Text = `Act {act.numeral}`,
	}, tabBar)
	MurimFrame.button(tab, { textStroke = false })
	tab.Activated:Connect(function()
		selectedAct = act.number
		render()
	end)
	tabs[act.number] = tab
end
-- Tabs are widened so a whole number of them fills the row: no tab is cut in half at the Mode button.
local TAB_GAP = 8
local tabPitch = 84 + TAB_GAP
local function fitTabs()
	-- AbsoluteSize is in screen pixels; tab sizes are in the panel's own, scaled, pixels.
	local width = math.floor(tabBar.AbsoluteSize.X / math.max(panelScale.Scale, 0.01))
	if width <= 0 then
		return
	end
	local shown = math.max(1, (width + TAB_GAP) // (84 + TAB_GAP))
	local tabWidth = (width - (shown - 1) * TAB_GAP) // shown
	tabPitch = tabWidth + TAB_GAP
	for _, tab in tabs do
		tab.Size = UDim2.new(0, tabWidth, 1, 0)
	end
	tabBar.CanvasPosition = Vector2.new(math.max(0, selectedAct - 2) * tabPitch, 0)
end
tabBar:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitTabs)
fitTabs()

local list: ScrollingFrame = new("ScrollingFrame", {
	Size = UDim2.new(1, -36, 1, -194),
	Position = UDim2.fromOffset(18, 148),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ScrollBarThickness = 5,
	ScrollBarImageColor3 = C.Lacquer,
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, body)
new("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, list)
new("UIPadding", { PaddingRight = UDim.new(0, 8), PaddingTop = UDim.new(0, 4) }, list)

local notice = text(body, {
	Size = UDim2.new(1, -44, 0, 24),
	Position = UDim2.new(0, 22, 1, -36),
	TextColor3 = C.Seal,
	TextXAlignment = Enum.TextXAlignment.Center,
})

type StageRow = {
	frame: Frame,
	button: TextButton,
	status: TextLabel,
	power: TextLabel,
	normalPower: string,
	weakness: string,
}
local rows: { [number]: StageRow } = {}
local episodeHeaders: { [Frame]: number } = {}
local onChallenge: (index: number) -> ()

local order = 0
for _, episode in StorylineConfig.Episodes do
	order += 1
	local header = new("Frame", {
		Size = UDim2.new(1, 0, 0, 52),
		BackgroundTransparency = 1,
		LayoutOrder = order,
	}, list)
	episodeHeaders[header] = episode.actNumber
	text(header, {
		Size = UDim2.new(1, -8, 0, 26),
		Position = UDim2.fromOffset(4, 4),
		Text = `{episode.label or "Episode"} {episode.number} · {episode.title}`,
		FontFace = SERIF_BOLD,
		TextSize = 20,
		TextColor3 = C.Lacquer,
	})
	text(header, {
		Size = UDim2.new(1, -8, 0, 18),
		Position = UDim2.fromOffset(4, 30),
		Text = episode.synopsis,
		FontFace = SERIF,
		TextSize = 17,
		TextColor3 = C.InkSoft,
	})

	for index = episode.firstStage, episode.lastStage do
		local stage = StorylineConfig.getStage(index) :: Stage
		order += 1
		local row = new("Frame", {
			Name = `Stage{index}`,
			Size = UDim2.new(1, 0, 0, 72),
			BackgroundColor3 = C.ParchmentDeep,
			LayoutOrder = order,
		}, list)
		MurimFrame.carve(row)
		MurimFrame.waxSeal(row, tostring(StorylineConfig.stageNumberInAct(index)), 44, UDim2.fromOffset(12, 14))
		text(row, {
			Size = UDim2.new(1, -200, 0, 24),
			Position = UDim2.fromOffset(68, 6),
			Text = stage.name,
			FontFace = SERIF_BOLD,
			TextSize = 18,
		})
		-- 相剋 The sect whose heroes deal more to this boss, so the team can be chosen before the fight.
		local hint = BattleConfig.counterHint(stage.boss.faction)
		local weakness = if hint then ` · {hint}` else ""
		local normalPower =
			`{stage.boss.name} · Rec. power {formatNumber(StorylineConfig.recommendedPower(index))}{weakness}`
		local power = text(row, {
			Size = UDim2.new(1, -200, 0, 18),
			Position = UDim2.fromOffset(68, 30),
			Text = normalPower,
			TextSize = 15,
			TextColor3 = C.InkSoft,
		})
		local status = text(row, {
			Size = UDim2.new(1, -200, 0, 16),
			Position = UDim2.fromOffset(68, 49),
			TextSize = 15,
			FontFace = SANS_BOLD,
		})
		local button: TextButton = new("TextButton", {
			Name = "Challenge",
			Size = UDim2.fromOffset(108, if Viewport.isPhone() then Viewport.TOUCH_MIN else 36),
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(1, -120, 0.5, 0),
			FontFace = SANS_BOLD,
			TextSize = 16,
		}, row)
		MurimFrame.button(button)
		button.Activated:Connect(function()
			onChallenge(index)
		end)
		rows[index] = {
			frame = row,
			button = button,
			status = status,
			power = power,
			normalPower = normalPower,
			weakness = weakness,
		}
	end
end

-- Rendering --------------------------------------------------------------------------------------

render = function()
	local s = snapshot
	local highest = if s then s.highestStage else 0
	local teamPower = if s then s.teamPower else 0
	local act = StorylineConfig.getAct(selectedAct) :: Act
	local actOpen = s ~= nil and StorylineConfig.isActUnlocked(s, act.number)
	sealGlyph.Text = act.glyph
	actTitle.Text = `Act {act.numeral} · {act.title}`
	local actCleared = math.clamp(highest - act.firstStage + 1, 0, act.lastStage - act.firstStage + 1)
	local actTotal = act.lastStage - act.firstStage + 1
	-- Act I has no act before it, and the first render runs before the server's snapshot arrives.
	local previousAct = StorylineConfig.getAct(act.number - 1)
	local hardOpen = s ~= nil and StorylineConfig.isHardOpen(s)
	local hard = hardMode and hardOpen
	local hardHighest = if s then s.hardStage else 0
	if hard then
		actCleared = math.clamp(hardHighest - act.firstStage + 1, 0, actTotal)
	end
	modeButton.Text = if hard then "Hard" else "Normal"
	modeButton.BackgroundColor3 = if hard then C.Seal elseif hardOpen then C.Lacquer else C.ParchmentShade
	modeButton.TextColor3 = if hardOpen then C.Cream else C.InkSoft
	progressLabel.Text = if hard
		then `Hard · Cleared {actCleared} / {actTotal}  ·  Team power {formatNumber(teamPower)}`
		elseif actOpen then `Cleared {actCleared} / {actTotal}  ·  Team power {formatNumber(teamPower)}`
		elseif previousAct then `Sealed · Clear Act {previousAct.numeral} to enter`
		else "Unrolling the chronicle…"
	for number, tab in tabs do
		local selected = number == selectedAct
		local open = s ~= nil and StorylineConfig.isActUnlocked(s, number)
		tab.BackgroundColor3 = if selected then C.Lacquer else C.ParchmentDeep
		tab.TextColor3 = if selected then C.GoldPale elseif open then C.Ink else C.InkSoft
	end
	-- Keep the selected tab in view, with the one before it showing.
	tabBar.CanvasPosition = Vector2.new(math.max(0, selectedAct - 2) * tabPitch, 0)
	for header, actNumber in episodeHeaders do
		header.Visible = actNumber == selectedAct
	end
	for index, row in rows do
		local stage = StorylineConfig.getStage(index) :: Stage
		row.frame.Visible = stage.actNumber == selectedAct
		if hard and s then
			-- Only the selected act's rows are worked out: the Hard squad is rebuilt for each one.
			if not row.frame.Visible then
				continue
			end
			local cleared = index <= hardHighest
			local open = StorylineConfig.isHardStageUnlocked(s, index)
			local needed = StorylineConfig.hardRecommendedPower(index)
			row.button.Text = if cleared then "Replay" elseif open then "Challenge" else "Locked"
			row.button.BackgroundColor3 = if cleared then C.Lacquer elseif open then C.Seal else C.ParchmentShade
			row.button.TextColor3 = if open then C.Cream else C.InkSoft
			row.button.AutoButtonColor = open and not busy
			row.status.Text = if cleared
				then "Hard cleared"
				elseif index > highest then "Clear it on Normal first"
				else `Hard clear: {rewardText(StorylineConfig.hardRewards(index))}`
			row.status.TextColor3 = if cleared then C.Jade else C.Seal
			row.power.Text = `{stage.boss.name} · Hard power {formatNumber(needed)}{row.weakness}`
			row.power.TextColor3 = if open and not cleared and teamPower < needed then C.Seal else C.InkSoft
			continue
		end
		row.power.Text = row.normalPower
		local cleared = index <= highest
		local open = s ~= nil and StorylineConfig.isStageUnlocked(s, index)
		row.button.Text = if cleared then "Replay" elseif open then "Challenge" else "Locked"
		row.button.BackgroundColor3 = if cleared then C.Lacquer elseif open then C.Seal else C.ParchmentShade
		row.button.TextColor3 = if open then C.Cream else C.InkSoft
		row.button.AutoButtonColor = open and not busy
		row.status.Text = if cleared then "Cleared" else `First clear: {rewardText(stage.rewards)}`
		row.status.TextColor3 = if cleared then C.Jade else C.Seal
		local weak = open and not cleared and teamPower < StorylineConfig.recommendedPower(index)
		row.power.TextColor3 = if weak then C.Seal else C.InkSoft
	end
end

local function showNotice(message: string, seconds: number?)
	noticeToken += 1
	local token = noticeToken
	notice.Text = message
	task.delay(seconds or 4, function()
		if token == noticeToken then
			notice.Text = ""
		end
	end)
end

local function rescale()
	if Viewport.isPhone() then
		panelScale.Scale = 1
		return
	end
	local camera = Workspace.CurrentCamera
	local viewport = if camera then camera.ViewportSize else PANEL_SIZE
	panelScale.Scale = math.clamp(math.min(viewport.X / (PANEL_SIZE.X + 40), viewport.Y / (PANEL_SIZE.Y + 40)), 0.5, 1)
end

local function setOpen(open: boolean)
	if open == isOpen then
		return
	end
	isOpen = open
	if open then
		local s = snapshot
		if s then
			local next = StorylineConfig.getActForStage(math.min(s.highestStage + 1, StorylineConfig.STAGE_COUNT))
			selectedAct = if next then next.number else 1
		end
		rescale()
		render()
		send(Actions.Sync)
		TweenService:Create(shade, FADE, { BackgroundTransparency = 0.45 }):Play()
		TweenService:Create(panel, FADE, { GroupTransparency = 0 }):Play()
	else
		TweenService:Create(shade, FADE, { BackgroundTransparency = 1 }):Play()
		TweenService:Create(panel, FADE, { GroupTransparency = 1 }):Play()
	end
end

-- Scene flow -------------------------------------------------------------------------------------

local function waitForResult(index: number, hard: boolean): Result?
	local start = os.clock()
	while os.clock() - start < (if fightStarted then FIGHT_TIMEOUT else START_TIMEOUT) do
		local result = latestResult
		if result and result.stage == index and result.hard == hard then
			return result
		end
		task.wait(0.1)
	end
	return nil
end

local function playScene(scene: StorylineDialogue.Scene)
	gui.Enabled = false
	StorylineDialogue.play(scene)
	gui.Enabled = true
end

onChallenge = function(index: number)
	local s = snapshot
	local stage = StorylineConfig.getStage(index)
	if busy or not s or not stage then
		return
	end
	local hard = hardMode and StorylineConfig.isHardOpen(s)
	local unlocked = if hard
		then StorylineConfig.isHardStageUnlocked(s, index)
		else StorylineConfig.isStageUnlocked(s, index)
	if not unlocked then
		return
	end
	busy = true
	render()

	local episode = StorylineConfig.getEpisodeForStage(index)
	if not hard and episode and index == episode.firstStage and not s.seenEpisodes[episode.id] then
		playScene({ lines = episode.opening })
		send(Actions.MarkEpisodeSeen, episode.id)
	end

	-- Presentation only: the server decides the fight when Actions.Challenge is sent below.
	local act = StorylineConfig.getActForStage(index)
	-- The finale card is for the first attempt on an act's last stage; replays keep only the boss entrance.
	if not hard and act and index == act.lastStage and index > s.highestStage and BossEntrance.has(stage.boss) then
		gui.Enabled = false
		BossEntrance.finaleCard(act, stage.boss)
		gui.Enabled = true
	end
	if BossEntrance.has(stage.boss) then
		gui.Enabled = false
		BossEntrance.play(stage.boss)
		gui.Enabled = true
	end

	local lastLine = StorylineConfig.getVersusLine(stage)
	playScene({
		title = if hard then `{stage.name} · Hard` else stage.name,
		subtitle = `Act {(StorylineConfig.getActForStage(index) :: Act).numeral} · Stage {StorylineConfig.stageNumberInAct(
			index
		)} · {stage.boss.name}, {stage.boss.title}`,
		versus = { ally = lastLine, enemy = stage.defeat },
		lines = stage.intro,
	})

	-- The fight plays in the arena (BattleStart / BattleAction / BattleEnd, rendered by MurimArenaUI), so
	-- this panel steps aside until the server's result arrives, then returns for the outcome scene.
	latestResult = nil
	fightStarted = false
	PanelRouter.close(PANEL_NAME)
	task.wait(0.2)
	send(if hard then Actions.ChallengeHard else Actions.Challenge, index)
	local result = waitForResult(index, hard)
	-- Come back for the outcome scene unless the player opened another panel during the fight.
	if PanelRouter.current() == PanelRouter.NONE then
		PanelRouter.open(PANEL_NAME)
	end
	if not result then
		showNotice("The mountain is silent. Try again in a moment.")
	elseif result.outcome == "victory" then
		local rewards = result.rewards
		local victoryLines = { stage.victory }
		for _, line in stage.outro do
			table.insert(victoryLines, line)
		end
		-- What this clear opened. Said as the scene's last line, which is on screen on every device, and
		-- again in the panel's notice for a player who skipped the scene.
		local opened = if not hard and result.firstClear then AgendaConfig.unlockNotice(index) else nil
		if opened then
			table.insert(victoryLines, { speaker = "", side = "narrator", text = opened })
		end
		playScene({
			banner = if rewards then `Victory · {rewardText(rewards)}` else "Victory",
			lines = victoryLines,
		})
		local nextAct = if act then StorylineConfig.getAct(act.number + 1) else nil
		if not hard and result.firstClear and act and nextAct and index == act.lastStage then
			selectedAct = nextAct.number
			showNotice(`Act {nextAct.numeral} · {nextAct.title} is open.`)
		end
		-- A mode opening matters more than the next act, whose tab is already selected.
		if opened then
			showNotice(opened, UNLOCK_NOTICE_SECONDS)
		end
	else
		local needed = if hard
			then StorylineConfig.hardRecommendedPower(index)
			else StorylineConfig.recommendedPower(index)
		local advice = StorylineConfig.defeatAdvice(result.teamPower or s.teamPower, needed, formatNumber)
		playScene({
			banner = if result.outcome == "timeout"
				then "The duel stalls · Train and return"
				else "Defeat · Train and return",
			lines = { stage.defeat, { speaker = "", side = "narrator", text = advice } },
		})
	end

	busy = false
	render()
end

-- Wiring -----------------------------------------------------------------------------------------

syncRemote.OnClientEvent:Connect(function(payload: Snapshot)
	snapshot = payload
	render()
end)

resultRemote.OnClientEvent:Connect(function(payload: Result)
	latestResult = payload
end)

BattleRemotes.get(BattleRemotes.BattleStart).OnClientEvent:Connect(function(payload: BattleRemotes.StartPayload)
	if type(payload) == "table" and payload.storyline == true then
		fightStarted = true
	end
end)

local function watchViewport()
	rescale()
	local camera = Workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
	end
end
watchViewport()
Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchViewport)

render()
gui.Parent = playerGui
PhoneSheet.attach({
	panel = panel,
	designSize = PANEL_SIZE,
	scale = panelScale,
	title = "Storyline",
	hide = closeButton,
	onClose = function()
		PanelRouter.close(PANEL_NAME)
	end,
})
send(Actions.Sync)
PanelRouter.register(PANEL_NAME, {
	roots = { shade, panel },
	close = { closeButton, shade },
	closeDelay = FADE.Time,
	onOpen = function()
		setOpen(true)
	end,
	onClose = function()
		setOpen(false)
	end,
})
