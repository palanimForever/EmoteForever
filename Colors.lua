local addonName, ns = ...

-- Colors of the wheel (setting wheelColor): bronze like the ring of Forever's unit frames (default),
-- the class color, the faction color or an own color. Single emotes can have their own color on top.

local Colors = {}
ns.Colors = Colors

local BRONZE = CreateColor(0.82, 0.58, 0.30)
local BRONZE_BRIGHT = CreateColor(1, 0.84, 0.60) -- selected slot, emote name
local BRONZE_GLOW = CreateColor(0.9, 0.55, 0.25) -- additive glow behind the selected symbol
ns.BRONZE, ns.BRONZE_BRIGHT = BRONZE, BRONZE_BRIGHT

local FACTION_COLORS = {
    Alliance = CreateColor(0.31, 0.56, 1),
    Horde = CreateColor(0.93, 0.25, 0.19),
}
local BRIGHTEN = 0.5 -- share of white in the bright variant (selected slot, emote name)
local RING_BRIGHTEN = 0.25 -- the gray version of the bronze ring is fairly dark

local function Lighter(color, share)
    local r, g, b = color:GetRGB()
    return CreateColor(r + (1 - r) * share, g + (1 - g) * share, b + (1 - b) * share)
end

local function BaseColor()
    local mode = EmoteForeverDB.wheelColor
    if mode == "class" then
        local _, class = UnitClass("player")
        return class and C_ClassColor.GetClassColor(class)
    elseif mode == "faction" then
        return FACTION_COLORS[UnitFactionGroup("player")]
    elseif mode == "custom" then
        return CreateColorFromHexString(EmoteForeverDB.wheelCustomColor)
    end
end

-- Current colors: base (symbols), bright (selected), glow; ring = tint for the rings, nil = bronze as painted.
local palette
function Colors.Update()
    local base = BaseColor()
    if base then
        palette = { base = base, bright = Lighter(base, BRIGHTEN), glow = base, ring = Lighter(base, RING_BRIGHTEN) }
    else
        palette = { base = BRONZE, bright = BRONZE_BRIGHT, glow = BRONZE_GLOW }
    end
end

function Colors.Get()
    if not palette then Colors.Update() end
    return palette
end

-- Symbol and label color of an emote: its own color, otherwise the color of the wheel.
function Colors.ForEmote(token, isSelected)
    local hex = ns.Profiles.GetEmoteColor(token)
    if not hex then return isSelected and Colors.Get().bright or Colors.Get().base end
    local color = CreateColorFromHexString(hex)
    return isSelected and Lighter(color, BRIGHTEN) or color
end

-- The ring textures are painted in bronze; any other color needs them gray first.
function Colors.ApplyToRing(texture)
    local tint = Colors.Get().ring
    texture:SetDesaturated(tint ~= nil)
    if tint then
        texture:SetVertexColor(tint:GetRGB())
    else
        texture:SetVertexColor(1, 1, 1)
    end
end
