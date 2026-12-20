local addonName, ns = ...
local L = ns.L

-- Wheel editor: a sub page in the settings (canvas layout).
-- Top right: the profile of this character. Left: the wheels of the profile (numbers), below them a live
-- preview of the chosen wheel; click a slot to select it, the pointer turns towards it. Below that the
-- color of the selected emote and the number of slots.
-- Right: searchable list of all emotes; a click puts the emote on the selected slot (swapping if it is
-- already on the wheel), Shift-click performs it to try it out.

local Editor = {}
ns.Editor = Editor

-- The page is 665 x 569 pixels (Blizzard's settings window).
local PADDING = 16
local TITLE_TOP = 16
local PROFILE_WIDTH = 170
local CONTENT_TOP = 84 -- below title and hint
local LEFT_WIDTH = 290 -- column with the wheels
local WHEEL_BUTTON_SIZE = 28
local WHEEL_BUTTON_SPACING = 38
local WHEEL_NAME_TOP = 126
local WHEEL_HINT_TOP = 146
local VIEW_TOP, VIEW_SCALE = 164, 0.85 -- 300 px wheel → 255 px
local SLOT_NAME_TOP = 426
local COLOR_TOP = 448
local SIZE_TOP = 480
local SWATCH_SIZE = 18
local COLOR_BUTTON_WIDTH = 150
local SMALL_BUTTON_WIDTH, BUTTON_HEIGHT = 90, 22
local STEP_BUTTON_SIZE = 24
local LIST_LEFT = 330
local LIST_WIDTH = 290
local LIST_BOTTOM = 40
local SEARCH_HEIGHT = 20
local ROW_HEIGHT = 24
local HEADER_HEIGHT = 26
local ROW_ICON_SIZE = 18

local TEXTURE_GLOW = "Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight"

local currentWheel = 1
local selectedSlot = 1
local rows = {} -- list rows and section headers in display order
local wheelButtons = {}
local query = ""

local function CurrentEmotes()
    return ns.Profiles.Wheels()[currentWheel].emotes
end

-- Position of an emote on a wheel, or nil.
local function SlotOf(emotes, token)
    for i, existing in ipairs(emotes) do
        if existing == token then return i end
    end
end

-- Emote list ----------------------------------------------------------------------------------------

local function RowTooltip(row)
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetText(ns.Emotes.GetLabel(row.token))
    GameTooltip:AddLine(L.editorRowClick:format(selectedSlot), HIGHLIGHT_FONT_COLOR:GetRGB())
    GameTooltip:AddLine(L.editorRowShiftClick, GRAY_FONT_COLOR:GetRGB())
    GameTooltip:Show()
end

local function CreateRow(content, token)
    local row = CreateFrame("Button", nil, content)
    row:SetHeight(ROW_HEIGHT)
    row.token = token
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    row:GetHighlightTexture():SetVertexColor(ns.BRONZE:GetRGB())

    row.selectedBg = row:CreateTexture(nil, "BACKGROUND")
    row.selectedBg:SetAllPoints()
    row.selectedBg:SetColorTexture(ns.BRONZE.r, ns.BRONZE.g, ns.BRONZE.b, 0.25)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(ROW_ICON_SIZE, ROW_ICON_SIZE)
    row.icon:SetPoint("LEFT", 6, 0)
    row.icon:SetTexture(ns.Emotes.GetIcon(token))

    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.text:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
    row.text:SetText(ns.Emotes.GetLabel(token))
    row.searchText = (ns.Emotes.GetLabel(token) .. " " .. token):lower()

    row.slotText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.slotText:SetPoint("RIGHT", -8, 0)

    row:SetScript("OnClick", function(self)
        if IsShiftKeyDown() then
            ns.PerformEmote(self.token, "editor")
        else
            ns.Profiles.SetEmote(currentWheel, selectedSlot, self.token)
        end
    end)
    row:SetScript("OnEnter", RowTooltip)
    row:SetScript("OnLeave", GameTooltip_Hide)
    return row
end

local function CreateHeader(content, text)
    local header = CreateFrame("Frame", nil, content)
    header:SetHeight(HEADER_HEIGHT)
    header.isHeader = true
    header.text = header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    header.text:SetPoint("BOTTOMLEFT", 4, 4)
    header.text:SetText(text)
    header.text:SetTextColor(ns.BRONZE_BRIGHT:GetRGB())
    local line = header:CreateTexture(nil, "ARTWORK")
    line:SetHeight(1)
    line:SetPoint("BOTTOMLEFT", 0, 0)
    line:SetPoint("BOTTOMRIGHT", 0, 0)
    line:SetColorTexture(ns.BRONZE.r, ns.BRONZE.g, ns.BRONZE.b, 0.4)
    return header
end

local function BuildList(content)
    local function AddSection(title, tokens)
        table.insert(rows, CreateHeader(content, title))
        for _, token in ipairs(tokens) do table.insert(rows, CreateRow(content, token)) end
    end
    local anim, speech = {}, {}
    for _, emote in ipairs(ns.Emotes.list) do
        if ns.Emotes.IsAvailable(emote) then
            table.insert(emote.kind == "speech" and speech or anim, emote.token)
        end
    end
    AddSection(L.previewAnimations, anim)
    AddSection(L.previewSpeech, speech)
    AddSection(L.editorOthers, ns.Emotes.Others())
end

-- Places the rows that match the search; a section header only shows if one of its rows does.
local function LayoutList(content)
    local y = 0
    local pendingHeader
    for _, row in ipairs(rows) do
        row:Hide()
        if row.isHeader then
            pendingHeader = row
        elseif query == "" or row.searchText:find(query, 1, true) then
            if pendingHeader then
                pendingHeader:SetPoint("TOPLEFT", 0, -y)
                pendingHeader:SetPoint("RIGHT")
                pendingHeader:Show()
                y = y + HEADER_HEIGHT
                pendingHeader = nil
            end
            row:SetPoint("TOPLEFT", 0, -y)
            row:SetPoint("RIGHT")
            row:Show()
            y = y + ROW_HEIGHT
        end
    end
    content:SetHeight(math.max(y, 1))
end

-- Index of another wheel that has the emote, or nil.
local function OtherWheelWith(token)
    for i, wheel in ipairs(ns.Profiles.Wheels()) do
        if i ~= currentWheel and SlotOf(wheel.emotes, token) then return i end
    end
end

-- On the right where an emote already sits: its slot on this wheel, or (gray) another wheel.
-- The selected slot's emote is highlighted.
local function UpdateRowMarks()
    local emotes = CurrentEmotes()
    for _, row in ipairs(rows) do
        if not row.isHeader then
            local slot = SlotOf(emotes, row.token)
            local otherWheel = not slot and OtherWheelWith(row.token)
            row.slotText:SetText(slot and L.editorSlot:format(slot)
                or otherWheel and L.wheelNumber:format(otherWheel) or "")
            row.slotText:SetTextColor((slot and ns.BRONZE or GRAY_FONT_COLOR):GetRGB())
            row.selectedBg:SetShown(row.token == emotes[selectedSlot])
            row.icon:SetVertexColor(ns.Colors.ForEmote(row.token, false):GetRGB())
        end
    end
end

-- Preview -------------------------------------------------------------------------------------------

local function SlotTooltip(slot)
    GameTooltip:SetOwner(slot, "ANCHOR_RIGHT")
    GameTooltip:SetText(L.editorSlot:format(slot.index) .. ": " .. ns.Emotes.GetLabel(slot.token))
    GameTooltip:AddLine(L.editorSlotClick, HIGHLIGHT_FONT_COLOR:GetRGB())
    GameTooltip:Show()
end

-- Slots of the preview are clickable (unlike in the world, where the wheel ignores the mouse).
local function HookSlots(view)
    for _, slot in ipairs(view.slots) do
        if not slot.editorHooked then
            slot.editorHooked = true
            slot:EnableMouse(true)
            slot:SetScript("OnMouseDown", function(self)
                selectedSlot = self.index
                Editor:Refresh()
            end)
            slot:SetScript("OnEnter", SlotTooltip)
            slot:SetScript("OnLeave", GameTooltip_Hide)
        end
    end
end

-- Profile menu --------------------------------------------------------------------------------------

local function AskNewProfile(copyFromID)
    local prompt = copyFromID and L.profileCopyPrompt:format(ns.Profiles.Name(copyFromID)) or L.profileNewPrompt
    local suggestion = UnitName("player") -- most players want one profile per character
    ns.Dialogs.AskName(prompt, suggestion, function(name) ns.Profiles.Create(name, copyFromID) end)
end

local function ProfileMenu(_, root)
    local Profiles = ns.Profiles
    local current = Profiles.CurrentID()
    for _, id in ipairs(Profiles.List()) do
        root:CreateRadio(Profiles.Name(id), function(i) return i == Profiles.CurrentID() end, Profiles.Select, id)
    end
    root:CreateDivider()
    root:CreateButton(L.profileNew, function() AskNewProfile() end)
    root:CreateButton(L.profileCopy, function() AskNewProfile(current) end)
    root:CreateButton(L.menuRename, function()
        ns.Dialogs.AskName(L.profileRenamePrompt, Profiles.Name(current),
            function(name) Profiles.Rename(current, name) end)
    end)
    if Profiles.CanDelete(current) then
        root:CreateButton(RED_FONT_COLOR:WrapTextInColorCode(L.menuDelete), function()
            ns.Dialogs.Confirm(L.profileDeleteConfirm:format(Profiles.Name(current)), L.delete,
                function() Profiles.Delete(current) end)
        end)
    end
end

-- Wheel buttons and menu ----------------------------------------------------------------------------

local function SelectWheel(index)
    currentWheel, selectedSlot = index, 1
    Editor:Refresh()
end

-- How a wheel opens: with the key, with a modifier or only by scrolling.
local function WheelHint(index)
    if #ns.Profiles.Wheels() == 1 then return "" end
    if index == 1 then return L.editorOpensFirst end
    local modifier = ns.Wheel.ModifierText(index)
    return modifier and L.editorOpensModifier:format(modifier) or L.editorOpensScroll
end

local function WheelMenu(_, root)
    local Profiles, index = ns.Profiles, currentWheel
    root:CreateButton(L.menuRename, function()
        ns.Dialogs.AskName(L.wheelRenamePrompt, Profiles.WheelName(index), function(name)
            -- Left as it was: keep the automatic name, which follows the wheel's number.
            if name ~= Profiles.WheelName(index) then Profiles.RenameWheel(index, name) end
        end, true)
    end)
    if index > 1 then
        root:CreateButton(L.wheelMoveForward, function() SelectWheel(Profiles.MoveWheel(index, -1)) end)
    end
    if index < #Profiles.Wheels() then
        root:CreateButton(L.wheelMoveBack, function() SelectWheel(Profiles.MoveWheel(index, 1)) end)
    end
    root:CreateButton(L.wheelReset, function()
        ns.Dialogs.Confirm(L.wheelResetConfirm:format(Profiles.WheelName(index)), L.replace,
            function() Profiles.ResetWheel(index) end)
    end)
    if #Profiles.Wheels() > 1 then
        root:CreateButton(RED_FONT_COLOR:WrapTextInColorCode(L.menuDelete), function()
            ns.Dialogs.Confirm(L.wheelDeleteConfirm:format(Profiles.WheelName(index)), L.delete,
                function() Profiles.DeleteWheel(index) end)
        end)
    end
end

-- Round button in the style of the wheel's slots.
local function CreateWheelButton(parent, text)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(WHEEL_BUTTON_SIZE, WHEEL_BUTTON_SIZE)
    local background = button:CreateTexture(nil, "BACKGROUND")
    background:SetTexture(ns.TEXTURE_SLOT_BACKGROUND)
    background:SetAllPoints()
    local ring = button:CreateTexture(nil, "OVERLAY")
    ring:SetTexture(ns.TEXTURE_RING)
    ring:SetSize(WHEEL_BUTTON_SIZE * 1.6, WHEEL_BUTTON_SIZE * 1.6) -- the texture has a wide margin
    ring:SetPoint("CENTER")
    button.selected = button:CreateTexture(nil, "ARTWORK")
    button.selected:SetTexture(TEXTURE_GLOW)
    button.selected:SetBlendMode("ADD")
    button.selected:SetAllPoints()
    button.selected:Hide()
    button.text = button:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    button.text:SetPoint("CENTER")
    button.text:SetText(text)
    button:SetHighlightTexture(TEXTURE_GLOW, "ADD")
    button:SetScript("OnLeave", GameTooltip_Hide)
    return button
end

local function PlaceWheelButton(button, position)
    button:SetPoint("TOPLEFT", PADDING + 4 + (position - 1) * WHEEL_BUTTON_SPACING, -CONTENT_TOP)
end

function Editor:BuildWheelButtons()
    local frame = self.frame
    for i = 1, ns.Profiles.MAX_WHEELS do
        local button = CreateWheelButton(frame, tostring(i))
        PlaceWheelButton(button, i)
        button:SetScript("OnClick", function() SelectWheel(i) end)
        button:SetScript("OnEnter", function()
            GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
            GameTooltip:SetText(ns.Profiles.WheelName(i))
            local hint = WheelHint(i)
            if hint ~= "" then GameTooltip:AddLine(hint, HIGHLIGHT_FONT_COLOR:GetRGB()) end
            GameTooltip:Show()
        end)
        wheelButtons[i] = button
    end

    self.addButton = CreateWheelButton(frame, "+")
    self.addButton:SetScript("OnClick", function()
        GameTooltip:Hide()
        local index = ns.Profiles.AddWheel()
        if index then SelectWheel(index) end
    end)
    self.addButton:SetScript("OnEnter", function(button)
        GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
        GameTooltip:SetText(L.wheelAdd)
        GameTooltip:AddLine(L.wheelAddTip, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    -- Spelled out as long as there is only one wheel; later the plus is clear enough.
    self.addText = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    self.addText:SetPoint("LEFT", self.addButton, "RIGHT", 10, 0)
    self.addText:SetText(L.wheelAdd)

    local menuButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    menuButton:SetSize(SMALL_BUTTON_WIDTH, BUTTON_HEIGHT)
    menuButton:SetPoint("TOPRIGHT", frame, "TOPLEFT", PADDING + LEFT_WIDTH, -(WHEEL_NAME_TOP - 3))
    menuButton:SetText(L.wheelMenu)
    menuButton:SetScript("OnClick", function(button) MenuUtil.CreateContextMenu(button, WheelMenu) end)
    self.menuButton = menuButton

    self.wheelName = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    self.wheelName:SetPoint("TOPLEFT", PADDING, -WHEEL_NAME_TOP)
    self.wheelName:SetPoint("RIGHT", menuButton, "LEFT", -8, 0)
    self.wheelName:SetJustifyH("LEFT")
    self.wheelName:SetWordWrap(false)
    self.wheelName:SetTextColor(ns.BRONZE_BRIGHT:GetRGB())
    self.wheelHint = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    self.wheelHint:SetPoint("TOPLEFT", PADDING, -WHEEL_HINT_TOP)
    self.wheelHint:SetTextColor(GRAY_FONT_COLOR:GetRGB())
end

function Editor:RefreshWheelButtons()
    local count = #ns.Profiles.Wheels()
    for i, button in ipairs(wheelButtons) do
        button:SetShown(i <= count)
        button.selected:SetShown(i == currentWheel)
        button.text:SetTextColor((i == currentWheel and HIGHLIGHT_FONT_COLOR or ns.BRONZE):GetRGB())
    end
    self.addButton:SetShown(count < ns.Profiles.MAX_WHEELS)
    PlaceWheelButton(self.addButton, count + 1)
    self.addText:SetShown(count == 1)
    self.wheelName:SetText(ns.Profiles.WheelName(currentWheel))
    self.wheelHint:SetText(WheelHint(currentWheel))
end

-- Color of the selected emote and number of slots ---------------------------------------------------

local function PickColor()
    local token = CurrentEmotes()[selectedSlot] -- stays the same while the color picker is open
    local previous = ns.Profiles.GetEmoteColor(token)
    local r, g, b = ns.Colors.ForEmote(token, false):GetRGB()
    ColorPickerFrame:SetupColorPickerAndShow({
        r = r, g = g, b = b,
        swatchFunc = function()
            ns.Profiles.SetEmoteColor(token, CreateColor(ColorPickerFrame:GetColorRGB()):GenerateHexColor())
        end,
        cancelFunc = function() ns.Profiles.SetEmoteColor(token, previous) end,
    })
end

function Editor:BuildSlotControls()
    local frame = self.frame

    self.slotName = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    self.slotName:SetPoint("TOP", frame, "TOPLEFT", PADDING + LEFT_WIDTH / 2, -SLOT_NAME_TOP)

    self.pickColor = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    self.pickColor:SetSize(COLOR_BUTTON_WIDTH, BUTTON_HEIGHT)
    self.pickColor:SetPoint("TOPLEFT", PADDING, -COLOR_TOP)
    self.pickColor:SetText(L.emoteColor)
    self.pickColor:SetScript("OnClick", PickColor)
    self.swatch = frame:CreateTexture(nil, "ARTWORK")
    self.swatch:SetSize(SWATCH_SIZE, SWATCH_SIZE)
    self.swatch:SetPoint("LEFT", self.pickColor, "RIGHT", 10, 0)
    self.resetColor = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    self.resetColor:SetSize(SMALL_BUTTON_WIDTH, BUTTON_HEIGHT)
    self.resetColor:SetPoint("TOPRIGHT", frame, "TOPLEFT", PADDING + LEFT_WIDTH, -COLOR_TOP)
    self.resetColor:SetText(L.emoteColorReset)
    self.resetColor:SetScript("OnClick", function()
        ns.Profiles.SetEmoteColor(CurrentEmotes()[selectedSlot], nil)
    end)

    local sizeLabel = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    sizeLabel:SetPoint("TOPLEFT", PADDING, -(SIZE_TOP + 5))
    sizeLabel:SetText(L.optSize)
    local function StepButton(text, delta)
        local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        button:SetSize(STEP_BUTTON_SIZE, STEP_BUTTON_SIZE)
        button:SetText(text)
        button:SetScript("OnClick", function() ns.Profiles.Resize(currentWheel, #CurrentEmotes() + delta) end)
        return button
    end
    self.moreSlots = StepButton("+", 1)
    self.moreSlots:SetPoint("TOPRIGHT", frame, "TOPLEFT", PADDING + LEFT_WIDTH, -SIZE_TOP)
    self.sizeText = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    self.sizeText:SetPoint("CENTER", self.moreSlots, "LEFT", -18, 0)
    self.fewerSlots = StepButton("-", -1)
    self.fewerSlots:SetPoint("RIGHT", self.moreSlots, "LEFT", -36, 0)
end

function Editor:RefreshSlotControls()
    local emotes = CurrentEmotes()
    local token = emotes[selectedSlot]
    self.slotName:SetText(L.editorSlot:format(selectedSlot) .. ": " .. ns.Emotes.GetLabel(token))
    self.swatch:SetColorTexture(ns.Colors.ForEmote(token, false):GetRGB())
    self.resetColor:SetShown(ns.Profiles.GetEmoteColor(token) ~= nil)
    self.sizeText:SetText(#emotes)
    self.fewerSlots:SetEnabled(#emotes > ns.Profiles.MIN_SLOTS)
    self.moreSlots:SetEnabled(#emotes < ns.Profiles.MAX_SLOTS)
end

-- Page ----------------------------------------------------------------------------------------------

function Editor:Create()
    local frame = CreateFrame("Frame")
    frame:Hide()
    self.frame = frame

    local title = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightHuge")
    title:SetPoint("TOPLEFT", PADDING, -TITLE_TOP)
    title:SetText(L.editorTitle)

    local hint = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    hint:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -10)
    hint:SetPoint("RIGHT", -PADDING, 0)
    hint:SetJustifyH("LEFT")
    hint:SetTextColor(GRAY_FONT_COLOR:GetRGB())
    hint:SetText(L.editorHint)

    frame:SetScript("OnShow", function() Editor:Build() Editor:Refresh() end)
    return frame
end

-- Builds the content on first show, so nothing is created for players who never open the editor.
function Editor:Build()
    if self.view then return end
    local frame = self.frame

    local profile = CreateFrame("DropdownButton", nil, frame, "WowStyle1DropdownTemplate")
    profile:SetPoint("TOPRIGHT", -PADDING, -TITLE_TOP)
    profile:SetWidth(PROFILE_WIDTH)
    profile:SetupMenu(ProfileMenu)
    self.profile = profile
    local profileLabel = frame:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    profileLabel:SetPoint("RIGHT", profile, "LEFT", -8, 0)
    profileLabel:SetText(L.profile)

    self:BuildWheelButtons()

    local view = ns.Wheel.CreateView(frame, false)
    view:SetScale(VIEW_SCALE)
    view:SetPoint("TOP", frame, "TOPLEFT", (PADDING + LEFT_WIDTH / 2) / VIEW_SCALE, -VIEW_TOP / VIEW_SCALE)
    self.view = view
    frame:SetScript("OnUpdate", function(_, elapsed) view:Animate(elapsed) end)

    self:BuildSlotControls()

    local search = CreateFrame("EditBox", nil, frame, "SearchBoxTemplate")
    search:SetSize(LIST_WIDTH - 6, SEARCH_HEIGHT)
    search:SetPoint("TOPLEFT", LIST_LEFT + 6, -CONTENT_TOP)
    search:HookScript("OnTextChanged", function(box)
        query = strtrim(box:GetText()):lower()
        LayoutList(self.content)
    end)

    local scroll = CreateFrame("ScrollFrame", nil, frame, "ScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", LIST_LEFT, -(CONTENT_TOP + SEARCH_HEIGHT + 8))
    scroll:SetPoint("BOTTOMLEFT", LIST_LEFT, LIST_BOTTOM)
    scroll:SetWidth(LIST_WIDTH)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetWidth(LIST_WIDTH)
    scroll:SetScrollChild(content)
    self.content = content

    BuildList(content)
    LayoutList(content)
end

function Editor:Refresh()
    local view = self.view
    if not view or not self.frame:IsShown() then return end
    -- Wheels or slots may be gone (deleted, smaller, other profile).
    currentWheel = math.min(currentWheel, #ns.Profiles.Wheels())
    selectedSlot = math.min(selectedSlot, #CurrentEmotes())
    if view.page ~= currentWheel then view:ShowPage(currentWheel) else view:Layout() end
    HookSlots(view)
    view:SetSelected(selectedSlot)
    view:UpdatePlayerPortrait()
    self:RefreshWheelButtons()
    self:RefreshSlotControls()
    UpdateRowMarks()
    self.profile:GenerateMenu() -- shows the current profile on the button
end
