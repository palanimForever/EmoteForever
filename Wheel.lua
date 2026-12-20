local addonName, ns = ...
local L = ns.L

-- The emote wheel: opens at the mouse cursor (or at a fixed position) while the key binding is held.
-- Hold mode: move the mouse towards an emote and release the key; right-click cancels.
-- Click mode: a short tap (or every press, see wheelClickMode) keeps the wheel open; click to perform,
-- right-click or click outside to close.
-- Move mode: the wheel waits at its fixed position to be dragged; right-click or click outside to finish.
-- The selection follows the direction from the wheel center, so slots never need the mouse;
-- in hold mode the wheel ignores the mouse completely, so the key release reaches the binding.
-- At a fixed position the hold mode measures the direction from where the cursor was at opening,
-- so a flick of the mouse works the same wherever the wheel sits.
--
-- With more than one wheel (Profiles.lua) the open wheel can be switched: scroll, press Shift / Ctrl / Alt
-- for wheel 2 / 3 / 4 (again for the first one), or click one of the dots above the wheel in click mode.
-- A switch always stays: letting go of Shift a moment before the wheel's key must not change the emote.
--
-- The look (disc, slots, portrait, pointer) is a reusable view: Wheel.CreateView builds it for the
-- wheel in the world and for the preview in the editor.

local Wheel = {}
ns.Wheel = Wheel

local RADIUS = 92 -- distance of the slot centers from the wheel center
local DEAD_ZONE = 24 -- pixels around the center without a selection
local TAP_TIME = 0.25 -- seconds; a shorter press opens the click mode
local REOPEN_BLOCK = 0.1 -- seconds; a click outside closes the wheel and must not reopen it via the binding
local FADE_TIME = 0.08

-- Slot: dark round background with the symbol, framed by the same bronze ring as the center.
local SLOT_SIZE = 46
local SLOT_RING_SIZE = SLOT_SIZE / 0.7 -- the ring texture's outer edge is at 70 % of its canvas
local SLOT_BACKGROUND_SIZE = 38 -- fills the ring's inner opening
local SLOT_SYMBOL_SIZE = 30
local SELECTED_SCALE = 1.15

local DISC_SIZE = 300
local DISC_ALPHA = 0.6
-- Text below the wheel at fixed positions (from the wheel center), so nothing moves when the name changes.
local NAME_OFFSET = 140 -- top of the emote name
local TARGET_OFFSET = 184 -- middle of the target line

-- Center: the player's portrait (you perform the emote) in a bronze ring like Forever's unit frames.
-- When an emote is selected, the ring with the square corner of the player frame fades in and turns to it.
local CENTER_SIZE = 120 -- ring canvas; the ring itself is smaller to leave room for the corner
local PORTRAIT_SIZE = 70 -- fills the ring's inner opening (see ring.py in the design folder)

-- Pointer motion: a critically damped spring, so the corner glides over and stops without overshooting.
local SPRING_FREQUENCY = 20 -- rad/s; higher = faster
local SPRING_DAMPING = 1 -- 1 = fastest without overshoot; below 1 would swing past the goal
local MAX_STEP = 0.05 -- seconds; longer frames are split up so the spring stays stable
local POINTER_FADE_SPEED = 8 -- alpha per second when the corner appears or disappears

-- Target below the emote name: small portrait in the same bronze ring, name next to it.
local TARGET_RING_SIZE = 48
local TARGET_PORTRAIT_SIZE = 28

-- Hold mode at a fixed position: a small ring where the cursor was at opening. Its outer edge marks the
-- dead zone, so the player can find the way back to cancel. Bright while releasing would cancel.
local ORIGIN_RING_SIZE = 2 * DEAD_ZONE / 0.7 -- the ring texture's outer edge is at 70 % of its canvas
local ORIGIN_ALPHA = 0.35 -- an emote is selected
local ORIGIN_ALPHA_CANCEL = 0.9 -- inside the dead zone: releasing performs nothing
local ORIGIN_LEVEL_OFFSET = 10 -- above the slots (child frames of the wheel), which would hide the ring

-- Above the wheel, only with more than one: a dot per wheel and the name of the open one.
local DOTS_OFFSET = 160 -- middle of the dots (from the wheel center)
local WHEEL_NAME_OFFSET = 172 -- bottom of the wheel name
local DOT_BUTTON_SIZE = 22 -- clickable area
local DOT_SIZE, DOT_SIZE_CURRENT = 8, 12
local DOT_ALPHA, DOT_ALPHA_HOVER = 0.5, 0.9

local TEXTURE_BACKGROUND = "Interface\\Minimap\\UI-Minimap-Background"
local TEXTURE_HIGHLIGHT = "Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight"
local TEXTURE_RING = "Interface\\AddOns\\" .. addonName .. "\\Media\\ring"
local TEXTURE_RING_POINTER = "Interface\\AddOns\\" .. addonName .. "\\Media\\ring-pointer" -- corner up
local TEXTURE_DISC = "Interface\\AddOns\\" .. addonName .. "\\Media\\disc" -- soft round backdrop, white
local TEXTURE_DOT = "Interface\\AddOns\\" .. addonName .. "\\Media\\dot" -- round, white
ns.TEXTURE_RING, ns.TEXTURE_SLOT_BACKGROUND = TEXTURE_RING, TEXTURE_BACKGROUND

-- Angle of slot i in radians, slot 1 at the top, clockwise.
local function SlotAngle(i, count)
    return math.pi / 2 - (i - 1) * 2 * math.pi / count
end

-- Slot index for a direction (dx, dy from the center), or nil inside the dead zone.
function Wheel.SlotAt(dx, dy, count)
    if dx * dx + dy * dy < DEAD_ZONE * DEAD_ZONE then return nil end
    local step = 2 * math.pi / count
    -- Clockwise angle from the top, shifted by half a slot so each slot owns the sector around it.
    local angle = (math.pi / 2 - math.atan2(dy, dx) + step / 2) % (2 * math.pi)
    return math.floor(angle / step) + 1
end

local function CreateSlot(parent)
    local slot = CreateFrame("Frame", nil, parent)
    slot:SetSize(SLOT_SIZE, SLOT_SIZE)

    local symbol = CreateFrame("Frame", nil, slot)
    symbol:SetSize(SLOT_SIZE, SLOT_SIZE)
    symbol:SetPoint("CENTER")
    slot.symbolFrame = symbol

    local background = symbol:CreateTexture(nil, "BACKGROUND")
    background:SetTexture(TEXTURE_BACKGROUND)
    background:SetSize(SLOT_BACKGROUND_SIZE, SLOT_BACKGROUND_SIZE)
    background:SetPoint("CENTER")

    slot.icon = symbol:CreateTexture(nil, "ARTWORK")
    slot.icon:SetSize(SLOT_SYMBOL_SIZE, SLOT_SYMBOL_SIZE)
    slot.icon:SetPoint("CENTER")

    slot.ring = symbol:CreateTexture(nil, "OVERLAY")
    slot.ring:SetTexture(TEXTURE_RING)
    slot.ring:SetSize(SLOT_RING_SIZE, SLOT_RING_SIZE)
    slot.ring:SetPoint("CENTER")

    slot.glow = symbol:CreateTexture(nil, "OVERLAY", nil, 1)
    slot.glow:SetTexture(TEXTURE_HIGHLIGHT)
    slot.glow:SetBlendMode("ADD")
    slot.glow:SetAllPoints()

    slot.label = symbol:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    slot.label:SetPoint("TOP", symbol, "BOTTOM", 0, -1)

    return slot
end

local function ApplySlotStyle(slot, isSelected)
    slot.symbolFrame:SetScale(isSelected and SELECTED_SCALE or 1)
    slot.glow:SetShown(isSelected)
    local color = ns.Colors.ForEmote(slot.token, isSelected)
    slot.icon:SetVertexColor(color:GetRGB())
    slot.label:SetTextColor(color:GetRGB())
end

-- View: methods mixed into the frame returned by Wheel.CreateView.
local View = {}

-- Emotes of the wheel this view shows. self.page = index of the wheel in the profile.
function View:Emotes()
    local wheels = ns.Profiles.Wheels()
    self.page = math.min(self.page, #wheels) -- the profile may have changed
    return wheels[self.page].emotes
end

-- Shows another wheel of the profile. Without a selection; the caller selects again if needed.
function View:ShowPage(page)
    self:SetSelected(nil)
    self.page = page
    self:Layout()
end

function View:ApplyColors()
    local colors = ns.Colors.Get()
    ns.Colors.ApplyToRing(self.roundRing)
    ns.Colors.ApplyToRing(self.pointerRing)
    for _, slot in ipairs(self.slots) do
        ns.Colors.ApplyToRing(slot.ring)
        slot.glow:SetVertexColor(colors.glow:GetRGB())
    end
    if self.name then
        self.name:SetTextColor(colors.bright:GetRGB())
        self.wheelName:SetTextColor(colors.bright:GetRGB())
        ns.Colors.ApplyToRing(self.targetRing)
    end
end

-- Builds the slots for the current wheel.
function View:Layout()
    local tokens = self:Emotes()
    for i, token in ipairs(tokens) do
        local slot = self.slots[i] or CreateSlot(self)
        self.slots[i] = slot
        slot.index, slot.token = i, token
        slot.icon:SetTexture(ns.Emotes.GetIcon(token))
        slot.label:SetText(ns.Emotes.GetLabel(token))
        local angle = SlotAngle(i, #tokens)
        slot:ClearAllPoints()
        slot:SetPoint("CENTER", RADIUS * math.cos(angle), RADIUS * math.sin(angle))
        slot:Show()
        ApplySlotStyle(slot, i == self.selected)
    end
    for i = #tokens + 1, #self.slots do self.slots[i]:Hide() end
    if self.selected and self.selected > #tokens then self:SetSelected(nil) end
    if self.selected then self.pointer.goal = SlotAngle(self.selected, #tokens) end
    self:ApplyColors()
    if self.dots then self:LayoutDots() end
end

local function StyleDot(dot)
    local colors = ns.Colors.Get()
    local color = dot.isCurrent and colors.bright or colors.base
    local size = dot.isCurrent and DOT_SIZE_CURRENT or DOT_SIZE
    dot.texture:SetSize(size, size)
    dot.texture:SetVertexColor(color:GetRGB())
    dot.texture:SetAlpha(dot.isCurrent and 1 or dot:IsMouseOver() and DOT_ALPHA_HOVER or DOT_ALPHA)
end

local function CreateDot(view, index)
    local dot = CreateFrame("Button", nil, view.dots)
    dot:SetSize(DOT_BUTTON_SIZE, DOT_BUTTON_SIZE)
    dot.texture = dot:CreateTexture(nil, "OVERLAY")
    dot.texture:SetTexture(TEXTURE_DOT)
    dot.texture:SetPoint("CENTER")
    dot:SetScript("OnClick", function() view.onDotClick(index) end)
    dot:SetScript("OnEnter", StyleDot)
    dot:SetScript("OnLeave", StyleDot)
    return dot
end

-- The row of dots and the wheel name; hidden with a single wheel.
function View:LayoutDots()
    local count = #ns.Profiles.Wheels()
    self.dots:SetShown(count > 1)
    self.dots:SetSize(count * DOT_BUTTON_SIZE, DOT_BUTTON_SIZE)
    for i = 1, count do
        local dot = self.dots[i] or CreateDot(self, i)
        self.dots[i] = dot
        dot:SetPoint("LEFT", (i - 1) * DOT_BUTTON_SIZE, 0)
        dot.isCurrent = i == self.page
        dot:Show()
        StyleDot(dot)
    end
    for i = count + 1, #self.dots do self.dots[i]:Hide() end
    self.wheelName:SetShown(count > 1)
    self.wheelName:SetText(ns.Profiles.WheelName(self.page))
end

-- The dots only take the mouse in click mode; otherwise they would swallow the release of a mouse key.
function View:EnableDots(enable)
    for _, dot in ipairs(self.dots) do dot:EnableMouse(enable) end
end

function View:SetSelected(index)
    if index == self.selected then return end
    local previous = self.slots[self.selected]
    if previous then ApplySlotStyle(previous, false) end
    self.selected = index
    local pointer = self.pointer
    if index then
        ApplySlotStyle(self.slots[index], true)
        if self.name then self.name:SetText(ns.Emotes.GetLabel(self.slots[index].token)) end
        pointer.goal = SlotAngle(index, #self:Emotes())
        if pointer.alpha == 0 then -- appearing: start at the goal instead of swinging in from the old angle
            pointer.angle, pointer.velocity = pointer.goal, 0
        end
        pointer.alphaGoal = 1
    else
        if self.name then self.name:SetText("") end
        pointer.alphaGoal = 0
    end
end

-- Hides the pointer at once (e.g. when the wheel opens).
function View:ResetPointer()
    self.pointer.alpha = 0
    self:Animate(0)
end

-- Moves the pointer ring towards its goal (spring) and fades its corner in or out.
function View:Animate(elapsed)
    local pointer = self.pointer
    local omega = SPRING_FREQUENCY
    while elapsed > 0 do
        local dt = math.min(elapsed, MAX_STEP)
        elapsed = elapsed - dt
        -- Shortest way around: the difference wrapped into -pi .. pi.
        local diff = (pointer.angle - pointer.goal + math.pi) % (2 * math.pi) - math.pi
        local acceleration = -omega * omega * diff - 2 * SPRING_DAMPING * omega * pointer.velocity
        pointer.velocity = pointer.velocity + acceleration * dt
        pointer.angle = pointer.angle + pointer.velocity * dt

        local step = POINTER_FADE_SPEED * dt
        pointer.alpha = math.max(math.min(pointer.alpha + step, pointer.alphaGoal), pointer.alpha - step)
    end
    self.pointerRing:SetRotation(pointer.angle - math.pi / 2) -- the corner points up in the texture
    self.pointerRing:SetAlpha(pointer.alpha)
    self.roundRing:SetAlpha(1 - pointer.alpha)
end

function View:UpdatePlayerPortrait()
    SetPortraitTexture(self.portrait, "player")
end

-- Shows the current target under the emote name: small portrait and name
-- (or a hint that the emote goes to no one).
-- The name can be a secret value for NPCs: no comparisons or string operations, straight to the widget.
function View:UpdateTarget()
    local name = UnitName("target")
    local hasTarget = issecretvalue(name) or name ~= nil
    if hasTarget then
        self.target:SetText(name)
        self.target:SetTextColor(HIGHLIGHT_FONT_COLOR:GetRGB())
        SetPortraitTexture(self.targetPortrait, "target") -- round by default (Blizzard mask)
    else
        self.target:SetText(L.wheelNoTarget)
        self.target:SetTextColor(GRAY_FONT_COLOR:GetRGB())
    end
    self.targetPortrait:SetShown(hasTarget)
    self.targetRing:SetShown(hasTarget)
end

-- withTexts: emote name and target below the wheel (the wheel in the world; the editor has its own).
function Wheel.CreateView(parent, withTexts)
    local view = CreateFrame("Frame", nil, parent)
    Mixin(view, View)
    view:SetSize(DISC_SIZE, DISC_SIZE)
    view.slots = {}
    view.page = 1
    view.pointer = { angle = 0, velocity = 0, goal = 0, alpha = 0, alphaGoal = 0 }

    local disc = view:CreateTexture(nil, "BACKGROUND")
    disc:SetTexture(TEXTURE_DISC)
    disc:SetAllPoints()
    disc:SetVertexColor(0, 0, 0, DISC_ALPHA)

    view.portrait = view:CreateTexture(nil, "ARTWORK")
    view.portrait:SetSize(PORTRAIT_SIZE, PORTRAIT_SIZE)
    view.portrait:SetPoint("CENTER")
    -- Round ring and pointer ring crossfade (the round arc would show inside the corner otherwise).
    view.roundRing = view:CreateTexture(nil, "OVERLAY", nil, 1)
    view.roundRing:SetSize(CENTER_SIZE, CENTER_SIZE)
    view.roundRing:SetPoint("CENTER")
    view.roundRing:SetTexture(TEXTURE_RING)
    view.pointerRing = view:CreateTexture(nil, "OVERLAY", nil, 2)
    view.pointerRing:SetSize(CENTER_SIZE, CENTER_SIZE)
    view.pointerRing:SetPoint("CENTER")
    view.pointerRing:SetTexture(TEXTURE_RING_POINTER)
    view.pointerRing:SetAlpha(0)

    if withTexts then
        view.name = view:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        view.name:SetPoint("TOP", view, "CENTER", 0, -NAME_OFFSET)
        view.target = view:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        view.target:SetPoint("CENTER", view, "CENTER", 0, -TARGET_OFFSET)
        -- Portrait left of the (centered) name; anchored instead of measured, the name may be a secret value.
        view.targetPortrait = view:CreateTexture(nil, "ARTWORK")
        view.targetPortrait:SetSize(TARGET_PORTRAIT_SIZE, TARGET_PORTRAIT_SIZE)
        view.targetPortrait:SetPoint("RIGHT", view.target, "LEFT", -6, 0)
        view.targetRing = view:CreateTexture(nil, "OVERLAY")
        view.targetRing:SetTexture(TEXTURE_RING)
        view.targetRing:SetSize(TARGET_RING_SIZE, TARGET_RING_SIZE)
        view.targetRing:SetPoint("CENTER", view.targetPortrait)

        view.dots = CreateFrame("Frame", nil, view) -- also holds the dot buttons: view.dots[i]
        view.dots:SetPoint("CENTER", view, "CENTER", 0, DOTS_OFFSET)
        view.wheelName = view:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        view.wheelName:SetPoint("BOTTOM", view, "CENTER", 0, WHEEL_NAME_OFFSET)
    end

    view:Layout()
    return view
end

-- The wheel in the world ----------------------------------------------------------------------------

local mode -- nil (closed) | "hold" | "click" | "move"
local openedAt, closedAt = 0, 0
local heldBinding -- index in ns.BINDINGS of the key that opened the wheel, nil = not opened by key
local originX, originY -- hold mode at a fixed position: cursor at opening (view coordinates)

local function GetCursor(view)
    local scale = view:GetEffectiveScale()
    local x, y = GetCursorPosition()
    return x / scale, y / scale
end

-- Selection from the mouse direction relative to the wheel center (or to the cursor at opening).
-- In click mode only while the mouse is over the wheel: a click elsewhere closes it without an emote.
local function UpdateSelection(view)
    local x, y = GetCursor(view)
    local centerX, centerY
    if mode == "hold" and originX then
        centerX, centerY = originX, originY
    elseif mode == "click" and not view:IsMouseOver() then
        view:SetSelected(nil)
        return
    else
        centerX, centerY = view:GetCenter()
    end
    view:SetSelected(Wheel.SlotAt(x - centerX, y - centerY, #view:Emotes()))
end

-- Does the key that opened the wheel match the pattern? E.g. "BUTTON2$", also with modifiers.
local function HeldKeyMatches(pattern)
    for _, key in ipairs({ GetBindingKey(ns.BINDINGS[heldBinding or 1]) }) do
        if key:find(pattern) then return true end
    end
    return false
end

-- Switching between wheels ---------------------------------------------------------------------------

-- Modifier → wheel it opens. `binding` is how the modifier shows up in a key binding ("SHIFT-E").
local MODIFIERS = {
    { page = 2, binding = "SHIFT-", text = SHIFT_KEY_TEXT, isDown = IsShiftKeyDown },
    { page = 3, binding = "CTRL-", text = CTRL_KEY_TEXT, isDown = IsControlKeyDown },
    { page = 4, binding = "ALT-", text = ALT_KEY_TEXT, isDown = IsAltKeyDown },
}
local MODIFIER_BY_KEY = {
    LSHIFT = MODIFIERS[1], RSHIFT = MODIFIERS[1],
    LCTRL = MODIFIERS[2], RCTRL = MODIFIERS[2],
    LALT = MODIFIERS[3], RALT = MODIFIERS[3],
}

-- A modifier that is part of the wheel's own key ("SHIFT-E") can't switch: it is always held.
local function CanSwitch(modifier)
    return modifier.page <= #ns.Profiles.Wheels() and not HeldKeyMatches(modifier.binding)
end

-- Wheel to start with: the one of a held modifier, otherwise the first.
local function StartPage()
    for _, modifier in ipairs(MODIFIERS) do
        if modifier.isDown() and CanSwitch(modifier) then return modifier.page end
    end
    return 1
end

-- "Shift", "Ctrl", "Alt" or nil: the modifier that opens a wheel (for the editor).
function Wheel.ModifierText(page)
    for _, modifier in ipairs(MODIFIERS) do
        if modifier.page == page and CanSwitch(modifier) then return modifier.text end
    end
end

local function SwitchTo(page)
    local view = Wheel.frame
    if page == view.page then return end
    view:ShowPage(page)
    if mode == "click" then view:EnableDots(true) end -- may have created new dots
    if mode ~= "move" then UpdateSelection(view) end
end

local function OnScroll(_, delta)
    local count = #ns.Profiles.Wheels()
    if count < 2 or not mode or mode == "move" then return end
    SwitchTo((Wheel.frame.page - 1 - delta) % count + 1) -- scrolling down = next wheel
end

local function OnModifier(key, down)
    local modifier = MODIFIER_BY_KEY[key]
    if down ~= 1 or not modifier or mode == "move" or not CanSwitch(modifier) then return end
    SwitchTo(Wheel.frame.page == modifier.page and 1 or modifier.page)
end

-- Fixed position: wheel center as offset from the screen center, saved in UIParent units so it
-- stays put when the wheel size changes (SetPoint offsets are in the wheel's own scale).
local function PlaceAtFixedPosition(view)
    local scale = view:GetScale()
    view:ClearAllPoints()
    view:SetPoint("CENTER", UIParent, "CENTER", EmoteForeverDB.wheelX / scale, EmoteForeverDB.wheelY / scale)
end

local function SaveFixedPosition(view)
    local scale = view:GetScale()
    local x, y = view:GetCenter()
    local parentX, parentY = UIParent:GetCenter()
    EmoteForeverDB.wheelX = Round(x * scale - parentX)
    EmoteForeverDB.wheelY = Round(y * scale - parentY)
    PlaceAtFixedPosition(view) -- StopMovingOrSizing leaves its own anchor behind
end

-- Move mode: hint texts instead of emote name and target.
local function ShowMoveHint(view)
    view.name:SetText(L.wheelMoveTitle)
    view.target:SetText(L.wheelMoveHint)
    view.target:SetTextColor(GRAY_FONT_COLOR:GetRGB())
    view.targetPortrait:Hide()
    view.targetRing:Hide()
end

function Wheel:Init()
    local view = Wheel.CreateView(UIParent, true)
    view:SetFrameStrata("DIALOG")
    view:SetClampedToScreen(true)
    view:Hide()

    -- Part of the wheel (fades with it), but anchored at the cursor; see ORIGIN_RING_SIZE.
    -- In its own frame: a texture of the wheel itself would be drawn below the slots.
    local originFrame = CreateFrame("Frame", nil, view)
    originFrame:SetAllPoints()
    originFrame:SetFrameLevel(view:GetFrameLevel() + ORIGIN_LEVEL_OFFSET)
    view.originRing = originFrame:CreateTexture(nil, "OVERLAY")
    view.originRing:SetTexture(TEXTURE_RING)
    view.originRing:SetSize(ORIGIN_RING_SIZE, ORIGIN_RING_SIZE)
    view.originRing:Hide()

    -- Catches the mouse wheel anywhere on the screen while the wheel is open (the cursor can be far from
    -- a wheel at a fixed position), so scrolling doesn't zoom the camera. Ignores clicks.
    local scroll = CreateFrame("Frame", nil, UIParent)
    scroll:SetAllPoints()
    scroll:SetFrameStrata("DIALOG")
    scroll:SetScript("OnMouseWheel", OnScroll)
    scroll:EnableMouse(false)
    scroll:EnableMouseWheel(true)
    scroll:Hide()
    self.scroll = scroll
    view:SetScript("OnMouseWheel", OnScroll) -- in click mode the wheel itself takes the mouse
    view.onDotClick = SwitchTo

    local fadeIn = view:CreateAnimationGroup()
    local alpha = fadeIn:CreateAnimation("Alpha")
    alpha:SetFromAlpha(0)
    alpha:SetToAlpha(1)
    alpha:SetDuration(FADE_TIME)
    view.fadeIn = fadeIn

    -- Click mode: a click on the wheel performs the selection; GLOBAL_MOUSE_DOWN closes on clicks elsewhere.
    -- Move mode: drag with the left button, right-click finishes.
    view:SetMovable(true)
    view:RegisterForDrag("LeftButton")
    view:SetScript("OnMouseDown", function(_, button)
        if mode == "move" then
            if button == "RightButton" then Wheel:Close() end
            return
        end
        if button == "LeftButton" then Wheel.Perform() end
        Wheel:Close()
    end)
    view:SetScript("OnDragStart", function()
        if mode == "move" then view:StartMoving() end
    end)
    view:SetScript("OnDragStop", function()
        view:StopMovingOrSizing()
        if mode == "move" then SaveFixedPosition(view) end
    end)
    view:SetScript("OnEvent", function(_, event, button, down)
        -- button = unit for UNIT_PORTRAIT_UPDATE, key for MODIFIER_STATE_CHANGED
        if event == "GLOBAL_MOUSE_DOWN" and (mode == "click" or mode == "move") and not view:IsMouseOver()
            and not (view.dots:IsShown() and view.dots:IsMouseOver()) then
            Wheel:Close()
        elseif event == "GLOBAL_MOUSE_DOWN" and mode == "hold" and button == "RightButton"
            and not HeldKeyMatches("BUTTON2$") then
            Wheel:Close() -- cancel without an emote; the key release then does nothing
        elseif event == "GLOBAL_MOUSE_UP" and mode == "hold" and button == "MiddleButton"
            and HeldKeyMatches("BUTTON3$") then
            -- Safety net: the binding's key-up can be lost (e.g. while the game window loses focus).
            Wheel:Release()
        elseif event == "MODIFIER_STATE_CHANGED" then
            OnModifier(button, down)
        elseif event == "PLAYER_TARGET_CHANGED" or (event == "UNIT_PORTRAIT_UPDATE" and button == "target") then
            view:UpdateTarget()
        elseif event == "UNIT_PORTRAIT_UPDATE" then
            view:UpdatePlayerPortrait()
        end
    end)
    view:SetScript("OnUpdate", function(_, elapsed) -- only runs while the wheel is shown
        if mode ~= "move" then UpdateSelection(view) end
        if view.originRing:IsShown() then
            view.originRing:SetAlpha(view.selected and ORIGIN_ALPHA or ORIGIN_ALPHA_CANCEL)
        end
        view:Animate(elapsed)
    end)

    self.frame = view
    self:ApplySettings()
end

function Wheel:ApplySettings()
    if not self.frame then return end
    self.frame:SetScale(EmoteForeverDB.wheelScale / 100)
    self.frame:Layout()
    if EmoteForeverDB.wheelFixed or mode == "move" then PlaceAtFixedPosition(self.frame) end
end

-- newMode: "hold", "click" or "move". page: wheel to start with.
local function Show(self, newMode, page)
    if not self.frame then self:Init() end
    if mode then self:Close() end
    local view = self.frame
    local x, y = GetCursor(view)
    view:ClearAllPoints()
    if EmoteForeverDB.wheelFixed or newMode == "move" then
        PlaceAtFixedPosition(view)
    else
        view:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x, y)
    end
    if EmoteForeverDB.wheelFixed and newMode == "hold" then
        originX, originY = x, y
        view.originRing:ClearAllPoints()
        view.originRing:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x, y)
        view.originRing:SetAlpha(ORIGIN_ALPHA_CANCEL)
        view.originRing:Show()
    else
        originX, originY = nil, nil
        view.originRing:Hide()
    end

    mode = newMode
    openedAt = GetTime()
    view:ShowPage(math.min(page, #ns.Profiles.Wheels()))
    view:ResetPointer()
    view:UpdatePlayerPortrait()
    view:EnableMouse(mode ~= "hold")
    view:EnableDots(mode == "click")
    view:RegisterEvent("GLOBAL_MOUSE_DOWN")
    view:RegisterUnitEvent("UNIT_PORTRAIT_UPDATE", "player", "target")
    if mode == "move" then
        ShowMoveHint(view)
    else
        view:UpdateTarget()
        view:RegisterEvent("GLOBAL_MOUSE_UP")
        view:RegisterEvent("PLAYER_TARGET_CHANGED")
        view:RegisterEvent("MODIFIER_STATE_CHANGED")
    end
    self.scroll:SetShown(mode ~= "move" and #ns.Profiles.Wheels() > 1)
    view:Show()
    view.fadeIn:Play()
end

-- Opens the first wheel to choose with a click (minimap button, settings).
function Wheel:Open()
    heldBinding = nil
    Show(self, "click", 1)
end

-- Shows the wheel at its fixed position to be dragged somewhere else.
function Wheel:StartMoving()
    heldBinding = nil
    Show(self, "move", 1)
end

function Wheel:Close()
    if not self.frame then return end
    if mode == "move" then
        self.frame:StopMovingOrSizing()
        SaveFixedPosition(self.frame)
    end
    mode = nil
    closedAt = GetTime()
    self.frame:UnregisterAllEvents()
    self.frame:EnableMouse(false)
    self.frame:EnableDots(false)
    self.frame:Hide()
    self.scroll:Hide()
end

function Wheel.Perform()
    local view = Wheel.frame
    local slot = view and view.slots[view.selected]
    if slot then ns.PerformEmote(slot.token, "wheel") end
end

-- Key released in hold mode: perform, or switch to click mode after a short tap.
function Wheel:Release()
    if mode ~= "hold" then return end
    if self.frame.selected then
        Wheel.Perform()
        self:Close()
    elseif GetTime() - openedAt < TAP_TIME then
        mode = "click"
        self.frame:EnableMouse(true)
        self.frame:EnableDots(true)
        self.frame.originRing:Hide() -- now the cursor points at the wheel itself
    else
        self:Close()
    end
end

-- binding: index in ns.BINDINGS. The first key opens the first wheel (or the one of a held modifier),
-- the others their own wheel.
function Wheel:OnKey(keystate, binding)
    if keystate ~= "down" then
        if binding == heldBinding then self:Release() end
    elseif mode == "click" and binding ~= heldBinding and binding <= #ns.Profiles.Wheels() then
        heldBinding = binding
        SwitchTo(binding) -- another wheel's key while one is open
    elseif mode then
        self:Close() -- pressing again closes the click mode
    elseif GetTime() - closedAt > REOPEN_BLOCK then
        heldBinding = binding
        Show(self, EmoteForeverDB.wheelClickMode and "click" or "hold", binding == 1 and StartPage() or binding)
    end
end

-- Called by Bindings.xml (binding code runs in the global environment).
function EmoteForever_OnWheelKey(keystate, binding)
    Wheel:OnKey(keystate, binding)
end
