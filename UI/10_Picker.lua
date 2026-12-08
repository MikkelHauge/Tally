-- Tally - the character picker.
--
-- Two windows share this file. The Total window reads and writes the addon's
-- one combined selection (ns.TotalIncludes); the notifications window reads
-- and writes the profession notification list (ns.ProfessionNotifyIncludes),
-- so a tick in one never changes the other.
local addonName, ns = ...

-- Helpers and constants from the files loaded above (see Tally.toc).
local ACCENT, TILE_BACKDROP, GREEN, RED, ClassColorCode, CharColor, AddPageNote =
	ns.ACCENT, ns.TILE_BACKDROP, ns.GREEN, ns.RED, ns.ClassColorCode, ns.CharColor, ns.AddPageNote
-- Forward declarations: the picker's own helpers live inside a do-block
-- below, which hands its names back at the end. What has to stay outside is
-- what other files call, and those are handed over through ns in the footer.
local RefreshCharPicker
local BuildCharPicker
local ShowCharPicker
local DailyColors
-- The characters picker, one window shared by every view that offers it. It
-- reads and writes the addon's one selection (ns.TotalIncludes), so a tick
-- anywhere means the same thing everywhere.
local charPickers = {}

-- Colours for the daily graph's lines, and the picker that picks them, in one
-- do-block so the picker's own helpers stay private; the four names declared
-- above are the only way in, and they are handed to the other files through ns
-- at the foot of this file.

-- Colours for the daily graph's lines. A class colour identifies the class, so
-- it is used for the first character of that class only: a second one of the
-- same class would be a line of exactly the same colour, which is no use, so it
-- takes one from the palette below. The pick is derived from the character's
-- key, so a line keeps its colour between redraws and across sessions.
do
	-- The characters picker. It replaces the row of per-character toggles that
	-- used to sit under the graph's title: one window listing every character
	-- Tally has read on this realm, both factions under their own heading, each
	-- with the colour its line is drawn in. Rows are ticked rather than names
	-- clicked.
	--
	-- Each side is a list of its own: a side with more characters than the
	-- column holds gets a scrollbar, and the wheel walks that side without
	-- moving the other. Fourteen rows fit under the note on a 760x580 window
	-- (the rows start 76 below the top and the quick-pick buttons sit 38 above
	-- the bottom), which is one heading plus thirteen characters.
	local DAILY_PANEL_ROWS = 14
	-- Where the two columns start, how wide their rows are, and where each
	-- column's scrollbar sits. The bar lives in the gap between the rows of a
	-- column and the edge of its wash, so it never covers a name or a figure.
	local COLUMN_LEFT = { 14, 370 }
	local ROW_TOP = -76
	local ROW_WIDTH = 326
	local ROW_HEIGHT = 20
	local ROW_STEP = 22
	local BAR_LEFT = ROW_WIDTH + 4
	local BAR_WIDTH = 10
	-- What one notch of the wheel moves, as the window's other long lists do.
	local WHEEL_ROWS = 3

	local DUPLICATE_COLORS = {
		{ 0.55, 0.55, 0.55 },  -- grey
		{ 0.32, 0.32, 0.32 },  -- charcoal
		{ 0.55, 0.38, 0.25 },  -- brown
		{ 0.50, 0.45, 0.25 },  -- olive
		{ 0.30, 0.42, 0.55 },  -- steel blue
		{ 0.45, 0.20, 0.30 },  -- dark maroon
		{ 0.46, 0.30, 0.55 },  -- plum
		{ 0.15, 0.30, 0.30 },  -- dark teal
		{ 0.52, 0.38, 0.18 },  -- dark amber
		{ 0.35, 0.55, 0.35 },  -- forest
		{ 0.35, 0.35, 0.55 },  -- dark periwinkle
		{ 0.70, 0.45, 0.45 },  -- dusty rose
		{ 0.25, 0.35, 0.48 },  -- navy
		{ 0.68, 0.32, 0.20 },  -- rust
		{ 0.45, 0.48, 0.30 },  -- sage
		{ 0.42, 0.42, 0.42 },  -- slate grey
	}

	-- Every class colour the client knows. A duplicate of a class gets a
	-- colour from the palette above only if it is not close to any of these,
	-- so a second warrior can never be mistaken for a druid (or any other
	-- class) in the graph.
	local classColorCache
	local function ClassColors()
		if classColorCache then
			return classColorCache
		end
		local list = {}
		if RAID_CLASS_COLORS then
			for _, info in pairs(RAID_CLASS_COLORS) do
				local r, g, b
				if info.GetRGB then
					r, g, b = info:GetRGB()
				else
					r, g, b = info.r, info.g, info.b
				end
				if r and g and b then
					list[#list + 1] = { r, g, b }
				end
			end
		end
		classColorCache = list
		return list
	end

	local function ColorDistanceSq(a, b)
		local dr, dg, db = a[1] - b[1], a[2] - b[2], a[3] - b[3]
		return dr * dr + dg * dg + db * db
	end

	local MIN_CLASS_DISTANCE = 0.10

	local function NearClassColor(candidate, classColors)
		for index = 1, #classColors do
			if ColorDistanceSq(candidate, classColors[index]) < MIN_CLASS_DISTANCE then
				return true
			end
		end
		return false
	end

	local function KeyHash(key)
		local hash = 7
		key = tostring(key or "?")
		for index = 1, #key do
			hash = (hash * 31 + string.byte(key, index)) % 100003
		end
		return hash
	end

	-- One colour per character, keyed by character key. `list` must be the same
	-- list both times it is used (the graph and the picker), so the two agree.
	DailyColors = function(list)
		local colors, classUsed = {}, {}
		local classColors = ClassColors()
		local function Used(candidate)
			for _, used in pairs(colors) do
				if used[1] == candidate[1] and used[2] == candidate[2] and used[3] == candidate[3] then
					return true
				end
			end
			return false
		end
		for index = 1, #list do
			local member = list[index]
			local char = member.char or {}
			local classFile = char.classFile or "?"
			local color
			if not classUsed[classFile] then
				classUsed[classFile] = true
				color = CharColor(char)
			else
				local palette = DUPLICATE_COLORS
				local start = (KeyHash(member.key) % #palette) + 1
				for step = 0, #palette - 1 do
					local candidate = palette[((start + step - 1) % #palette) + 1]
					if not Used(candidate) and not NearClassColor(candidate, classColors) then
						color = candidate
						break
					end
				end
				if not color then
					-- Every palette colour is used or too close to a class
					-- colour. Prefer an unused one over a class-like one.
					for step = 0, #palette - 1 do
						local candidate = palette[((start + step - 1) % #palette) + 1]
						if not Used(candidate) then
							color = candidate
							break
						end
					end
				end
				color = color or palette[start]
			end
			colors[member.key] = color
		end
		return colors
	end

	-- The orders the picker can list characters in. Played time is first and
	-- is the default: the character with the most time on it at the top, which
	-- is how a list of characters is usually read. Name, class and level each
	-- have both directions as well.
	local DAILY_SORTS = { "played", "playedLeast", "name", "nameDesc", "class", "classDesc", "level", "levelDesc" }

	local function NextDailySort(mode)
		for index = 1, #DAILY_SORTS do
			if DAILY_SORTS[index] == mode then
				return DAILY_SORTS[index % #DAILY_SORTS + 1]
			end
		end
		return DAILY_SORTS[1]
	end

	local function DailySortLabel(mode)
		if mode == "nameDesc" then
			return "name Z-A"
		end
		if mode == "class" then
			return "class A-Z"
		end
		if mode == "classDesc" then
			return "class Z-A"
		end
		if mode == "level" then
			return "level 1-60"
		end
		if mode == "levelDesc" then
			return "level 60-1"
		end
		if mode == "playedLeast" then
			return "played least"
		end
		if mode == "name" then
			return "name A-Z"
		end
		return "played most"
	end

	-- Each picker kind names the selection it edits. The Total tab, the graphs,
	-- the auction and the level-times chart share the combined selection; the
	-- notifications window has its own list.
	local function PickerShown(pickerInfo, key)
		return pickerInfo.includes(key)
	end

	local function PickerSet(pickerInfo, key, wanted)
		pickerInfo.setIncluded(key, wanted)
	end

	-- The window's rows: everyone Tally has read, with what is known about them
	-- whichever view opened the window. One builder, because there is one
	-- selection and one set of rows.
	local function PickerRows()
		local known = ns.KnownCharacters()
		local colors = DailyColors(known)
		local rows = {}
		for index = 1, #known do
			local entry = known[index]
			local char = entry.char or {}
			local info = (char.level or 0).." "..(ClassColorCode(char.classFile) or "")..(char.class or "?").."|r"
			local tips = {}
			if entry.live then
				info = info.."  ·  playing"
			end
			local balance = char.gold and char.gold.balance
			if balance then
				tips[#tips + 1] = { text = ns.MoneyColored(balance)..(entry.live and " - playing now" or (" - last known, seen "..ns.FormatDate(entry.seen or 0))), color = { 1, 1, 1 } }
			else
				tips[#tips + 1] = { text = "No balance recorded yet.", color = { 0.7, 0.7, 0.7 } }
			end
			local playedTotal = tonumber(char.played and char.played.total)
			if playedTotal then
				tips[#tips + 1] = { text = ns.FormatDuration(playedTotal).." played in total (the server's /played).", color = { 0.7, 0.7, 0.7 } }
			end
			tips[#tips + 1] = { text = ns.FormatDuration(char.tracked or 0).." watched by Tally, "..(char.quests or 0).." quests.", color = { 0.7, 0.7, 0.7 } }
			rows[#rows + 1] = {
				key = entry.key, char = char, faction = ns.CharFaction(char),
				name = ns.FullName(char), color = colors[entry.key] or CharColor(char),
				info = info, tips = tips,
			}
		end
		return rows
	end

	-- The window: one per selection group, with the same rows in every case
	-- because the row builder is shared.
	local PICKER_TITLE = "Characters"
	local PICKER_NOTE = "Tick the characters to use. The same ticks apply everywhere: the combined figures, the economy graph and the level-times chart. Horde is on the left, Alliance on the right. Left-click a row to tick or untick it; the balance under the cursor is in the row's own tooltip. The first character of each class uses the class colour; another character of the same class gets a colour kept clear of every class colour."
	local NOTIFY_TITLE = "Notification characters"
	local NOTIFY_NOTE = "Tick the characters whose profession cooldowns should be notified. These ticks only affect profession notifications; they do not change the Total tab, the graphs or the auction. Horde is on the left, Alliance on the right."

	local function RefreshTotalViews()
		ns.RefreshEconomyGraph()
		ns.RefreshTotalChart()
		ns.RefreshCombinedNow()
		ns.RefreshAuctionPages()
		if ns.professionsUI and ns.professionsUI.RefreshViews then
			ns.professionsUI.RefreshViews()
		end
	end

	-- Kinds that share a group share one window and one selection. `daily` and
	-- `levels` are the Total group; `notify` is its own list.
	PICKER_INFO = {
		daily = {
			group = "total",
			title = PICKER_TITLE,
			note = PICKER_NOTE,
			rows = PickerRows,
			trace = "characters",
			includes = function(key) return ns.TotalIncludes(key) end,
			setIncluded = function(key, wanted) ns.SetTotalIncluded(key, wanted) end,
			onChange = RefreshTotalViews,
		},
		levels = {
			group = "total",
			title = PICKER_TITLE,
			note = PICKER_NOTE,
			rows = PickerRows,
			trace = "characters",
			includes = function(key) return ns.TotalIncludes(key) end,
			setIncluded = function(key, wanted) ns.SetTotalIncluded(key, wanted) end,
			onChange = RefreshTotalViews,
		},
		notify = {
			group = "notify",
			title = NOTIFY_TITLE,
			note = NOTIFY_NOTE,
			rows = PickerRows,
			trace = "notification characters",
			countSuffix = " notified",
			includes = function(key) return ns.ProfessionNotifyIncludes(key) end,
			setIncluded = function(key, wanted) ns.SetProfessionNotifyIncluded(key, wanted) end,
			onChange = function()
				if ns.RefreshProfessionNotifyPanel then
					ns.RefreshProfessionNotifyPanel()
				end
				if ns.professionsUI and ns.professionsUI.RefreshViews then
					ns.professionsUI.RefreshViews()
				end
			end,
		},
	}

	-- The characters picker. It replaced the row of per-character toggles that
	-- used to sit under the daily graph's title: one window listing every
	-- character, both factions under their own heading, each with the colour its
	-- line is drawn in. Rows are ticked rather than names clicked.
	BuildCharPicker = function(page, kind)
		local pickerInfo = PICKER_INFO[kind]
		local group = pickerInfo.group or "total"
		-- One window per selection group: the second call for the same group
		-- reuses the first, so there is a single picker with a single state.
		-- Both callers pass the frame every page sits in, so it covers any tab.
		charPickers.panels = charPickers.panels or {}
		if charPickers.panels[group] then
			charPickers[kind] = charPickers.panels[group]
			return
		end
		local panel = CreateFrame("Frame", nil, page, "BackdropTemplate")
		panel:SetAllPoints(page)
		panel:EnableMouse(true)
		-- Above everything on the page: the cards' own corner buttons are
		-- raised above their cards (frame level + 4), and they used to show
		-- through this window.
		panel:SetFrameLevel(page:GetFrameLevel() + 14)
		panel:SetBackdrop(TILE_BACKDROP)
		-- Fully opaque, and solidly so: the shared tile backdrop is the game's
		-- tooltip texture and reads as translucent however its colour is set,
		-- so a plain black texture is laid behind it. The page behind this
		-- window must not show through at all.
		panel.solid = panel:CreateTexture(nil, "BACKGROUND", nil, -1)
		panel.solid:SetAllPoints(panel)
		panel.solid:SetColorTexture(0.03, 0.03, 0.04, 1)
		panel:SetBackdropColor(0.03, 0.03, 0.04, 1)
		panel:SetBackdropBorderColor(ACCENT[1], ACCENT[2], ACCENT[3], 0.35)
		panel.title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
		panel.title:SetPoint("TOPLEFT", 14, -12)
		panel.title:SetText(pickerInfo.title or PICKER_TITLE)
		panel.title:SetTextColor(ACCENT[1], ACCENT[2], ACCENT[3])
		panel.count = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
		panel.count:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -14, -14)
		panel.count:SetTextColor(0.7, 0.7, 0.7)
		panel.note = AddPageNote(panel, 14, -32, 700, pickerInfo.note)
		panel.note:SetWidth(700)
		-- Brighter than the settings page's notes: this one sits on a near
		-- black window and is the first thing read here.
		panel.note:SetTextColor(0.84, 0.84, 0.84)
		local picker = { kind = kind, group = group, panel = panel, rows = {}, sort = "played", shown = false, offsets = { 0, 0 }, hoverColumn = 1 }
		-- Each group keeps its own window; the Total group is also exposed as
		-- charPickers.panel for the callers that predate the notification list.
		charPickers.panels[group] = picker
		charPickers[kind] = picker
		if group == "total" then
			charPickers.panel = picker
		end

		-- The wheel walks one side's list, three rows a notch. The redraw
		-- clamps the offset, so scrolling past either end simply stops.
		local function WheelColumn(column, delta)
			local offsets = picker.offsets
			offsets[column] = (offsets[column] or 0) + (delta > 0 and -WHEEL_ROWS or WHEEL_ROWS)
			if offsets[column] < 0 then
				offsets[column] = 0
			end
			if GameTooltip:IsShown() then
				GameTooltip:Hide()
			end
			RefreshCharPicker(kind)
		end

		-- The empty space between and below the rows still belongs to a side:
		-- the panel answers the wheel there for the side last hovered. No
		-- invisible frame is laid over the rows - such a frame would take
		-- their clicks - so a row is always the whole clickable target.

		panel.rows = {}
		for index = 1, DAILY_PANEL_ROWS * 2 do
			local column = math.floor((index - 1) / DAILY_PANEL_ROWS) + 1
			local slot = (index - 1) % DAILY_PANEL_ROWS
			local row = CreateFrame("Button", nil, panel)
			row.column = column
			row:SetHeight(ROW_HEIGHT)
			row:SetWidth(ROW_WIDTH)
			row:SetPoint("TOPLEFT", panel, "TOPLEFT", COLUMN_LEFT[column], ROW_TOP - slot * ROW_STEP)
			row.border = row:CreateTexture(nil, "BORDER")
			row.border:SetSize(16, 16)
			row.border:SetPoint("LEFT", 0, 0)
			row.border:SetColorTexture(1, 1, 1, 0.18)
			row.box = row:CreateTexture(nil, "ARTWORK")
			row.box:SetSize(14, 14)
			row.box:SetPoint("CENTER", row.border, "CENTER", 0, 0)
			row.box:SetColorTexture(0, 0, 0, 0.6)
			row.tick = row:CreateTexture(nil, "OVERLAY")
			row.tick:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
			row.tick:SetSize(15, 15)
			row.tick:SetPoint("CENTER", row.box, "CENTER", 0, 0)
			row.tick:SetTexCoord(0.08, 0.92, 0.08, 0.92)
			row.tick:SetVertexColor(ACCENT[1], ACCENT[2], ACCENT[3])
			row.swatch = row:CreateTexture(nil, "ARTWORK")
			row.swatch:SetSize(9, 9)
			row.swatch:SetPoint("LEFT", row.border, "RIGHT", 6, 0)
			row.name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
			row.name:SetPoint("LEFT", row.swatch, "RIGHT", 6, 0)
			row.info = row:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
			row.info:SetPoint("RIGHT", -2, 0)
			row.info:SetJustifyH("RIGHT")
			row.info:SetTextColor(0.72, 0.72, 0.72)
			row.head = row:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
			row.head:SetPoint("LEFT", 0, 0)
			row.head:SetTextColor(ACCENT[1], ACCENT[2], ACCENT[3])
			row.head:Hide()
			row.hover = row:CreateTexture(nil, "HIGHLIGHT")
			row.hover:SetAllPoints(row)
			row.hover:SetColorTexture(1, 1, 1, 0.06)
			row:RegisterForClicks("LeftButtonUp")
			row:SetScript("OnClick", function(self)
				if not self.key then
					return
				end
				local shown = PickerShown(pickerInfo, self.key)
				PickerSet(pickerInfo, self.key, not shown)
				-- The picker is the selection itself: a change here ends any
				-- greyed names the chart was holding open.
				charPickers.greyed = nil
				ns.PlayUISound(shown and "IG_MAINMENU_OPTION_CHECKBOX_OFF" or "IG_MAINMENU_OPTION_CHECKBOX_ON")
				RefreshCharPicker(kind)
				pickerInfo.onChange()
			end)
			row:SetScript("OnEnter", function(self)
				-- The row answers its own wheel; this remembers which side the
				-- cursor is on, for the wheel over the space between the rows.
				picker.hoverColumn = self.column
				local entry = self.tooltipRow
				if not entry then
					return
				end
				local char = entry.char or {}
				local color = entry.color or CharColor(char)
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:AddLine(entry.name.."  ·  "..(entry.faction or "side unknown"), color[1], color[2], color[3])
				GameTooltip:AddLine(string.format("Level %d %s", char.level or 0, char.class or "?"), 1, 1, 1)
				for tipIndex = 1, #(entry.tips or {}) do
					local tipLine = entry.tips[tipIndex]
					GameTooltip:AddLine(tipLine.text, tipLine.color[1], tipLine.color[2], tipLine.color[3], true)
				end
				GameTooltip:Show()
			end)
			row:SetScript("OnLeave", function()
				GameTooltip:Hide()
			end)
			row:EnableMouseWheel(true)
			row:SetScript("OnMouseWheel", function(_, delta)
				WheelColumn(column, delta)
			end)
			panel.rows[index] = row
		end

		-- Each side has its own column and a faint wash of its colour, so the
		-- two sides are told apart at a glance: red on the left for the Horde,
		-- blue on the right for the Alliance. Kept low so the names stay clear.
		panel.washes = {}
		for column = 1, 2 do
			local wash = panel:CreateTexture(nil, "BACKGROUND", nil, 0)
			wash:SetPoint("TOPLEFT", panel, "TOPLEFT", COLUMN_LEFT[column] - 5, ROW_TOP + 10)
			wash:SetSize(ROW_WIDTH + 24, DAILY_PANEL_ROWS * ROW_STEP + 4)
			if column == 1 then
				wash:SetColorTexture(0.45, 0.08, 0.08, 0.11)
			else
				wash:SetColorTexture(0.08, 0.16, 0.38, 0.11)
			end
			panel.washes[column] = wash
		end

		-- A scrollbar per side, the same template the window's other long
		-- lists use, so it looks and drags like the recent-changes card in the
		-- ledger. It only appears while that side has more rows than the
		-- column holds, and the wheel works whether it shows or not.
		panel.bars = {}
		for column = 1, 2 do
			local bar = CreateFrame("Slider", nil, panel, "UIPanelScrollBarTemplate")
			bar:SetPoint("TOPLEFT", panel, "TOPLEFT", COLUMN_LEFT[column] + BAR_LEFT, ROW_TOP + 4)
			bar:SetPoint("BOTTOMLEFT", panel, "TOPLEFT", COLUMN_LEFT[column] + BAR_LEFT, ROW_TOP - DAILY_PANEL_ROWS * ROW_STEP + 6)
			bar:SetWidth(BAR_WIDTH)
			bar:SetValueStep(1)
			bar:SetMinMaxValues(0, 1)
			-- The template's own OnValueChanged scrolls its parent as a ScrollFrame
			-- (SetVerticalScroll), which this panel is not: clear it before the first
			-- SetValue, which would otherwise call a nil method. Ours is set below.
			bar:SetScript("OnValueChanged", nil)
			bar:SetValue(0)
			bar:Hide()
			bar:SetScript("OnValueChanged", function(self, value)
				-- The redraw below sets the bar's own value; answering that
				-- would start another redraw for nothing.
				if self.updating then
					return
				end
				picker.offsets[column] = math.floor((tonumber(value) or 0) + 0.5)
				RefreshCharPicker(kind)
			end)
			panel.bars[column] = bar
		end

		-- The wheel over a row is answered by the row. The wheel over the
		-- gaps, the space below the last row or the bar falls here, and moves
		-- the side the cursor was last seen over, so neither column needs
		-- pixel-perfect aim and no frame is laid over the rows themselves.
		panel:EnableMouseWheel(true)
		panel:SetScript("OnMouseWheel", function(_, delta)
			WheelColumn(picker.hoverColumn or 1, delta)
		end)

		-- The quick picks and the sort, along the bottom.
		local buttonX = 14
		local function PanelButton(text, width, onClick)
			local button = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
			button:SetSize(width, 22)
			button:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", buttonX, 16)
			button:SetText(text)
			button:SetScript("OnClick", onClick)
			buttonX = buttonX + width + 8
			return button
		end

		local function SetAll(wanted, faction)
			local picker = charPickers[kind]
			local rows = picker and picker.rows or nil
			if not rows then
				return
			end
			for index = 1, #rows do
				local row = rows[index]
				if faction then
					-- A side's button means that side alone: its characters are
					-- ticked and every other character is unticked, so pressing
					-- Alliance with everything already ticked changes the
					-- selection instead of doing nothing.
					PickerSet(pickerInfo, row.key, row.faction == faction)
				else
					PickerSet(pickerInfo, row.key, wanted)
				end
			end
			charPickers.greyed = nil
			ns.PlayUISound(wanted and "IG_MAINMENU_OPTION_CHECKBOX_ON" or "IG_MAINMENU_OPTION_CHECKBOX_OFF")
			if faction then
				ns.Trace(pickerInfo.trace..": "..faction.." only")
			else
				ns.Trace(pickerInfo.trace..": "..(wanted and "ticked" or "unticked").." all characters")
			end
			RefreshCharPicker(kind)
			pickerInfo.onChange()
		end

		PanelButton("all", 60, function() SetAll(true) end)
		PanelButton("alliance", 90, function() SetAll(true, "Alliance") end)
		PanelButton("horde", 90, function() SetAll(true, "Horde") end)
		PanelButton("none", 70, function() SetAll(false) end)

		local sortButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
		sortButton:SetSize(150, 22)
		sortButton:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -118, 16)
		sortButton:SetScript("OnClick", function()
			picker.sort = NextDailySort(picker.sort)
			ns.Trace(pickerInfo.trace.." list order: "..picker.sort)
			RefreshCharPicker(kind)
		end)
		panel.sortButton = sortButton

		local doneButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
		doneButton:SetSize(90, 22)
		doneButton:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -14, 16)
		doneButton:SetText("Done")
		doneButton:SetScript("OnClick", function()
			ShowCharPicker(kind, false)
			-- The notification list was opened from its panel; put the panel
			-- back so the player lands where they started.
			if (PICKER_INFO[kind].group or "total") == "notify" and ns.OpenProfessionNotifyPanel then
				ns.OpenProfessionNotifyPanel()
			end
		end)

		panel:Hide()
	end

	-- Draws a picker's rows from the chart's own data, so the two always agree
	-- about who is listed and in what colour.
	RefreshCharPicker = function(kind)
		local picker = charPickers[kind]
		if not picker then
			return
		end
		local pickerInfo = PICKER_INFO[kind]
		local panel = picker.panel
		local rows = pickerInfo.rows()
		picker.rows = rows
		local mode = picker.sort or "played"
		if panel.sortButton then
			panel.sortButton:SetText("sort: "..DailySortLabel(mode))
		end

		-- Grouped by faction, each side under its own heading.
		local groups, other = { Alliance = {}, Horde = {} }, {}
		for index = 1, #rows do
			local row = rows[index]
			if row.faction == "Alliance" or row.faction == "Horde" then
				local group = groups[row.faction]
				group[#group + 1] = row
			else
				other[#other + 1] = row
			end
		end
		local function SortGroup(list)
			table.sort(list, function(a, b)
				if mode == "class" or mode == "classDesc" then
					local one = (a.char and a.char.class) or "?"
					local two = (b.char and b.char.class) or "?"
					if one ~= two then
						if mode == "classDesc" then
							return one > two
						end
						return one < two
					end
				elseif mode == "level" or mode == "levelDesc" then
					-- Level is read as a number: an old save could still hold
					-- it as text, and "9" must sort below "10".
					local one = tonumber(a.char and a.char.level) or 0
					local two = tonumber(b.char and b.char.level) or 0
					if one ~= two then
						if mode == "levelDesc" then
							return one > two
						end
						return one < two
					end
				elseif mode == "played" or mode == "playedLeast" then
					-- Lifetime played as the server reports it: the same figure
					-- the Playtime tab puts first. A character with no /played
					-- reading counts as none, so it sits with the least played
					-- rather than pretending to a figure.
					local one = tonumber(a.char and a.char.played and a.char.played.total) or 0
					local two = tonumber(b.char and b.char.played and b.char.played.total) or 0
					if one ~= two then
						if mode == "played" then
							return one > two
						end
						return one < two
					end
				elseif mode == "nameDesc" then
					return tostring(a.name) > tostring(b.name)
				end
				return tostring(a.name) < tostring(b.name)
			end)
		end
		-- Two columns, one per side: Horde on the left, Alliance on the right,
		-- each under its own heading. A character whose side is not known goes
		-- at the foot of the left column, so the right column stays one side.
		local columns = { {}, {} }
		local function AddGroup(target, title, list)
			if #list == 0 then
				return
			end
			SortGroup(list)
			target[#target + 1] = { heading = title }
			for index = 1, #list do
				target[#target + 1] = { entry = list[index] }
			end
		end
		AddGroup(columns[1], "Horde", groups.Horde)
		AddGroup(columns[1], "Side unknown", other)
		AddGroup(columns[2], "Alliance", groups.Alliance)

		local included = 0
		for index = 1, #rows do
			if PickerShown(pickerInfo, rows[index].key) then
				included = included + 1
			end
		end
		local countText = included.." of "..#rows..(pickerInfo.countSuffix or " used")
		panel.count:SetText(countText)

		for column = 1, 2 do
			local list = columns[column]
			-- How far this side can scroll, which is how many of its rows are
			-- out of view. The offset is kept per side and per picker, and is
			-- clamped here so a sort, a tick or a character that went away can
			-- never leave a column showing nothing.
			local maxOffset = math.max(0, #list - DAILY_PANEL_ROWS)
			local offset = picker.offsets[column] or 0
			if offset < 0 then
				offset = 0
			elseif offset > maxOffset then
				offset = maxOffset
			end
			picker.offsets[column] = offset
			local bar = panel.bars and panel.bars[column]
			if bar then
				bar.updating = true
				if maxOffset > 0 then
					bar:SetMinMaxValues(0, maxOffset)
					bar:SetValue(offset)
					bar:Show()
				else
					bar:SetValue(0)
					bar:Hide()
				end
				bar.updating = false
			end
			for slot = 1, DAILY_PANEL_ROWS do
				local row = panel.rows[(column - 1) * DAILY_PANEL_ROWS + slot]
				local item = list[offset + slot]
				if row then
					if not item then
						row:Hide()
					elseif item.heading then
						row.key = nil
						row.tooltipRow = nil
						row.head:SetText(item.heading)
						row.head:Show()
						row.border:Hide()
						row.box:Hide()
						row.tick:Hide()
						row.swatch:Hide()
						row.name:Hide()
						row.info:Hide()
						row:Show()
					else
						local entry = item.entry
						local char = entry.char or {}
						local color = entry.color or CharColor(char)
						local shown = PickerShown(pickerInfo, entry.key)
						row.key = entry.key
						row.tooltipRow = entry
						row.head:Hide()
						row.border:Show()
						row.box:Show()
						row.swatch:Show()
						row.name:Show()
						row.info:Show()
						row.tick:SetShown(shown)
						if shown then
							row.border:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.9)
						else
							row.border:SetColorTexture(1, 1, 1, 0.18)
						end
						row.swatch:SetColorTexture(color[1], color[2], color[3], shown and 1 or 0.35)
						row.name:SetText(entry.name)
						row.name:SetTextColor(color[1], color[2], color[3])
						row.info:SetText(entry.info or "")
						row:Show()
					end
				end
			end
		end
	end

	ShowCharPicker = function(kind, shown)
		local picker = charPickers[kind]
		if not picker then
			return
		end
		local pickerInfo = PICKER_INFO[kind]
		picker.shown = shown and true or false
		if shown then
			-- Only one picker at a time, whichever list it edits.
			if charPickers.panels then
				for group, other in pairs(charPickers.panels) do
					if other ~= picker and other.shown then
						other.shown = false
						other.panel:Hide()
					end
				end
			end
			RefreshCharPicker(kind)
			picker.panel:Show()
		else
			picker.panel:Hide()
			-- Closing the Total list with nobody ticked re-includes the
			-- character being played, so a combined view is never left empty.
			-- The notification list may be empty without harm.
			if (pickerInfo.group or "total") == "total" then
				ns.EnsureSomeTotalIncluded()
			end
			pickerInfo.onChange()
		end
	end
end
-- Handed to the tabs that open the picker, and to the Total page, which
-- loads after this file and reads DailyColors through ns.
ns.ShowCharPicker, ns.BuildCharPicker = ShowCharPicker, BuildCharPicker
ns.RefreshCharPicker, ns.DailyColors = RefreshCharPicker, DailyColors
ns.charPickers = charPickers
--@ENDFOOTER
