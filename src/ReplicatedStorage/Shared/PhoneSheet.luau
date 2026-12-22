--!strict
--[[
	PhoneSheet: hosts a desktop panel near-fullscreen on phones (client only).

	The sheet is a hanging scroll (MurimFrame.dress: rice paper, rosewood rollers, brass end-caps) filling the
	safe area. A crimson-lacquer title plaque hangs from the top roller, to the right of Roblox's own menu
	buttons, with a 44px cinnabar close seal beside it. The panel is re-parented into a ScrollingFrame that
	scrolls vertically only, at its design text size.

	Nothing inside the panel is resized here: a panel wider than the sheet, or with buttons under 44px, lays
	itself out for phones (`measure`, or its own `Viewport.isPhone()` branch). The phone smoke checks both.
]]

local MurimFrame = require(script.Parent.MurimFrame)
local UITheme = require(script.Parent.UITheme)
local Viewport = require(script.Parent.Viewport)
local WebtoonPanel = require(script.Parent.WebtoonPanel)

local PhoneSheet = {}

-- Height of the band that holds the title plaque and the close seal.
PhoneSheet.HEADER = 56
-- Roblox's menu, chat and "more" buttons at the top left. GuiService.TopbarInset has been seen to report
-- less than they cover (a Studio playtest at 844x390 hid the first letters of the title), so the title
-- plaque never starts left of this.
PhoneSheet.TOPBAR_BUTTONS = 168
-- Space kept between the sheet's edge and the panel.
PhoneSheet.MARGIN = Viewport.GAP_MIN

export type Options = {
	-- The panel as built for desktop; it is re-parented into the sheet on phones and put back otherwise.
	panel: GuiObject,
	-- Width and height the panel was drawn at.
	designSize: Vector2,
	-- For panels that re-arrange themselves: called with the room the sheet has (its width is a hard limit,
	-- its height is one screenful) on every layout, and once more with the whole screen when the sheet lets
	-- go of the panel; resizes the panel and returns the size it now has.
	measure: ((room: Vector2) -> Vector2)?,
	-- The panel's own UIScale: held at 1 while the sheet hosts it.
	scale: UIScale?,
	title: string,
	-- Optional system-blue chrome for roster screens.
	style: "webtoon"?,
	onClose: () -> (),
	-- The object whose Visible the sheet follows (the panel itself unless it sits inside a routed root).
	visibleFrom: GuiObject?,
	-- Where the sheet is parented (default: the panel's parent). Use an unscaled ancestor.
	host: Instance?,
	-- A piece of the desktop panel the sheet replaces (its small X button): hidden while hosted.
	hide: GuiObject?,
}

export type Sheet = {
	-- True while the phone sheet hosts the panel; the panel then skips its own fit-to-screen scaling.
	hosted: () -> boolean,
	refresh: () -> (),
}

-- Width a hosted panel may take on the current screen.
function PhoneSheet.room(): Vector2
	local safe = Viewport.safeSize()
	return Vector2.new(
		safe.X - PhoneSheet.MARGIN * 2,
		safe.Y - PhoneSheet.HEADER - MurimFrame.ROLLER_HEIGHT - PhoneSheet.MARGIN * 2
	)
end

function PhoneSheet.attach(options: Options): Sheet
	local panel = options.panel
	local home = panel.Parent
	local host = options.host or home
	local follow = options.visibleFrom or panel
	local webtoon = options.style == "webtoon"
	local theme = UITheme.Webtoon
	local homeAnchor, homePosition = panel.AnchorPoint, panel.Position
	local hosted = false
	local frame: Frame? = nil
	local header: Frame? = nil
	local scroll: ScrollingFrame? = nil
	local holder: Frame? = nil

	-- A touch that starts on an Active object is taken by it and never drags the ScrollingFrame, so a panel
	-- whose whole board is Active (to stop taps reaching the world) could only be scrolled by its margin.
	-- The sheet itself is Active and covers the screen, so while it hosts the panel, the panel's plain
	-- containers do not need to be. Buttons, text boxes and inner scrollers keep theirs.
	local sunk: { [GuiObject]: boolean } = {}
	local addedConnection: RBXScriptConnection? = nil
	local function passDrag(object: Instance)
		if
			object:IsA("GuiObject")
			and object.Active
			and not (object:IsA("GuiButton") or object:IsA("TextBox") or object:IsA("ScrollingFrame"))
		then
			sunk[object] = true
			object.Active = false
		end
	end
	local function passDrags()
		passDrag(panel)
		for _, object in panel:GetDescendants() do
			passDrag(object)
		end
		addedConnection = panel.DescendantAdded:Connect(passDrag)
	end
	local function restoreDrags()
		if addedConnection then
			addedConnection:Disconnect()
			addedConnection = nil
		end
		for object in sunk do
			object.Active = true
		end
		table.clear(sunk)
	end

	local function build(): Frame
		local z = panel.ZIndex
		local sheet = Instance.new("Frame")
		sheet.Name = "PhoneSheet"
		sheet.BorderSizePixel = 0
		sheet.Active = true
		sheet.ZIndex = z
		sheet:SetAttribute("PhoneSheet", true)
		if webtoon then
			WebtoonPanel.dress(sheet, { surface = "dark", borderColor = theme.Colors.SystemCyanDeep })
		else
			MurimFrame.dress(sheet, { inset = 4 })
		end

		local plaque = Instance.new("Frame")
		plaque.Name = "Header"
		plaque.ZIndex = z + 2
		plaque.Parent = sheet
		if webtoon then
			WebtoonPanel.dress(plaque, { surface = "system", borderColor = theme.Colors.SystemCyan })
		else
			MurimFrame.plaque(plaque)
		end

		local caption = Instance.new("TextLabel")
		caption.Name = "Title"
		caption.BackgroundTransparency = 1
		caption.Position = UDim2.fromOffset(14, 0)
		caption.Size = UDim2.new(1, -28, 1, 0)
		caption.Text = options.title
		caption.TextXAlignment = Enum.TextXAlignment.Left
		caption.TextTruncate = Enum.TextTruncate.AtEnd
		caption.ZIndex = z + 3
		caption.Parent = plaque
		if webtoon then
			caption.FontFace = theme.Faces.Heading
			caption.TextSize = theme.TextSize.Heading
			caption.TextColor3 = theme.Colors.TextLight
		else
			MurimFrame.title(caption, UITheme.TextSize.Heading)
		end

		local close = Instance.new("TextButton")
		close.Name = "SheetClose"
		close.AnchorPoint = Vector2.new(1, 0)
		close.Position = UDim2.new(1, -Viewport.GAP_MIN, 0, (PhoneSheet.HEADER - Viewport.TOUCH_MIN) / 2)
		close.Size = UDim2.fromOffset(Viewport.TOUCH_MIN, Viewport.TOUCH_MIN)
		close.TextSize = UITheme.TextSize.Heading
		close.ZIndex = z + 3
		close.Parent = sheet
		if webtoon then
			WebtoonPanel.button(close, {
				surface = "dark",
				text = UITheme.Glyphs.Close,
				textSize = theme.TextSize.Button,
				minTouch = false,
			})
		else
			MurimFrame.closeSeal(close)
		end
		close.Activated:Connect(options.onClose)

		local body = Instance.new("ScrollingFrame")
		body.Name = "Scroll"
		body.BackgroundTransparency = 1
		body.BorderSizePixel = 0
		body.ScrollBarThickness = 6
		body.ScrollBarImageColor3 = if webtoon then theme.Colors.SystemCyan else MurimFrame.BRASS_DARK
		body.ScrollingDirection = Enum.ScrollingDirection.Y
		body.ZIndex = z + 1
		body.Parent = sheet

		local slot = Instance.new("Frame")
		slot.Name = "Holder"
		slot.BackgroundTransparency = 1
		slot.ZIndex = z + 1
		slot.Parent = body

		header, scroll, holder = plaque, body, slot
		frame = sheet
		return sheet
	end

	local function layout()
		local sheet, plaque, body, slot = frame, header, scroll, holder
		if not (sheet and plaque and body and slot) then
			return
		end
		local gui = sheet:FindFirstAncestorWhichIsA("ScreenGui")
		local insets = Viewport.insets()
		local origin = Vector2.zero
		if gui and gui.ScreenInsets == Enum.ScreenInsets.None then
			-- Full-bleed ScreenGui: keep the sheet inside the safe area ourselves.
			origin = Vector2.new(insets.left, insets.top)
		end
		local safe = Viewport.safeSize()
		sheet.Position = UDim2.fromOffset(origin.X, origin.Y)
		sheet.Size = UDim2.fromOffset(safe.X, safe.Y)

		-- Roblox's menu buttons sit over the band's left end; the plaque starts to their right.
		local topbar = Viewport.topbar()
		local bandHeight = PhoneSheet.HEADER
		local left = math.max(
			Viewport.GAP_MIN * 3,
			topbar.Min.X - insets.left + Viewport.GAP_MIN,
			PhoneSheet.TOPBAR_BUTTONS - insets.left
		)
		local right = Viewport.TOUCH_MIN + Viewport.GAP_MIN * 2
		plaque.Position = UDim2.fromOffset(left, (bandHeight - Viewport.TOUCH_MIN) / 2)
		plaque.Size = UDim2.new(1, -(left + right), 0, Viewport.TOUCH_MIN)

		local window = Vector2.new(safe.X, safe.Y - bandHeight - MurimFrame.ROLLER_HEIGHT)
		body.Position = UDim2.fromOffset(0, bandHeight)
		body.Size = UDim2.fromOffset(window.X, window.Y)
		local design = if options.measure then options.measure(PhoneSheet.room()) else options.designSize
		local tall = design.Y + PhoneSheet.MARGIN * 2
		-- Vertical scrolling only: the canvas is never wider than the window.
		body.CanvasSize = UDim2.fromOffset(0, tall)
		slot.Size = UDim2.fromOffset(window.X, math.max(tall, window.Y))
	end

	local function refresh()
		local phone = Viewport.isPhone()
		if phone and not hosted then
			hosted = true
			local sheet = frame or build()
			sheet.Visible = follow.Visible
			sheet.Parent = host
			panel.AnchorPoint = Vector2.new(0.5, 0.5)
			panel.Position = UDim2.fromScale(0.5, 0.5)
			panel.Parent = holder
			passDrags()
			if options.hide then
				options.hide.Visible = false
			end
		elseif not phone and hosted then
			hosted = false
			restoreDrags()
			panel.Parent = home
			panel.AnchorPoint = homeAnchor
			panel.Position = homePosition
			if options.hide then
				options.hide.Visible = true
			end
			if options.measure then
				options.measure(Viewport.size())
			end
			if frame then
				frame.Parent = nil
			end
		end
		if hosted then
			if options.scale then
				options.scale.Scale = 1
			end
			layout()
		end
	end

	follow:GetPropertyChangedSignal("Visible"):Connect(function()
		if frame then
			frame.Visible = follow.Visible
		end
	end)
	Viewport.onChanged(refresh)
	refresh()

	return {
		hosted = function(): boolean
			return hosted
		end,
		refresh = refresh,
	}
end

return PhoneSheet
