local addonName, ns = ...
local L = ns.L

-- Profiles and wheels: the data behind the emote wheel, no UI.
-- A profile holds up to MAX_WHEELS wheels and the colors of single emotes. Every character remembers
-- its profile (EmoteForeverCharDB.profile); all other settings are shared by all characters.
--
-- EmoteForeverDB.profiles[id] = {
--     name = "…",                                 -- nil for the default profile (translated name)
--     wheels = { { name = "…" or nil, emotes = { token, … } }, … }, -- emotes clockwise from the top
--     colors = { [token] = "ffRRGGBB" },
-- }

local Profiles = {}
ns.Profiles = Profiles

local DEFAULT_ID = 1 -- always exists, can't be deleted; characters of a deleted profile end up here
local NEW_WHEEL_SLOTS = 8
Profiles.DEFAULT_WHEEL = { "WAVE", "THANK", "DANCE", "KISS", "LAUGH", "CHEER", "BOW", "HELLO" }
Profiles.MIN_SLOTS, Profiles.MAX_SLOTS = 4, 12
Profiles.MAX_WHEELS = 6

-- Emotes cut off by making a wheel smaller, so making it larger again brings them back (this session only).
local trimmed = setmetatable({}, { __mode = "k" })

local function NewProfile(name, emotes)
    return { name = name, wheels = { { emotes = CopyTable(emotes or Profiles.DEFAULT_WHEEL) } }, colors = {} }
end

-- Called once the saved variables are loaded. Versions before 2.0 had a single wheel in
-- EmoteForeverDB.wheel: it becomes the first wheel of the default profile. The old value stays, so going
-- back to an older version doesn't lose it.
function Profiles.Init()
    local db = EmoteForeverDB
    if not db.profiles then
        db.profiles = { [DEFAULT_ID] = NewProfile(nil, db.wheel) }
        db.nextProfileID = DEFAULT_ID + 1
    end
end

-- Profiles ------------------------------------------------------------------------------------------

function Profiles.CurrentID()
    local id = EmoteForeverCharDB.profile
    return EmoteForeverDB.profiles[id] and id or DEFAULT_ID
end

function Profiles.Current()
    return EmoteForeverDB.profiles[Profiles.CurrentID()]
end

function Profiles.Name(id)
    return EmoteForeverDB.profiles[id].name or L.profileDefault
end

function Profiles.CanDelete(id)
    return id ~= DEFAULT_ID
end

-- All profile ids: the default profile first, the others by name.
function Profiles.List()
    local ids = {}
    for id in pairs(EmoteForeverDB.profiles) do table.insert(ids, id) end
    table.sort(ids, function(a, b)
        if a == DEFAULT_ID or b == DEFAULT_ID then return a == DEFAULT_ID and b ~= DEFAULT_ID end
        local nameA, nameB = Profiles.Name(a):lower(), Profiles.Name(b):lower()
        if nameA == nameB then return a < b end
        return nameA < nameB
    end)
    return ids
end

function Profiles.FindByName(name)
    name = name:lower()
    for _, id in ipairs(Profiles.List()) do
        if Profiles.Name(id):lower() == name then return id end
    end
end

function Profiles.Select(id)
    EmoteForeverCharDB.profile = id
    ns.Wheel:Close()
    ns.ApplySettings()
end

-- Creates a profile and switches this character to it. copyFromID: start with that profile's wheels.
function Profiles.Create(name, copyFromID)
    local db = EmoteForeverDB
    local id = db.nextProfileID
    db.nextProfileID = id + 1
    db.profiles[id] = copyFromID and CopyTable(db.profiles[copyFromID]) or NewProfile()
    db.profiles[id].name = name
    Profiles.Select(id)
    return id
end

function Profiles.Rename(id, name)
    EmoteForeverDB.profiles[id].name = name
    ns.ApplySettings()
end

function Profiles.Delete(id)
    if not Profiles.CanDelete(id) then return end
    EmoteForeverDB.profiles[id] = nil
    Profiles.Select(Profiles.CurrentID())
end

-- Wheels of the current profile ---------------------------------------------------------------------

function Profiles.Wheels()
    return Profiles.Current().wheels
end

function Profiles.WheelName(index)
    return Profiles.Wheels()[index].name or L.wheelNumber:format(index)
end

-- Fills a wheel up to `size` slots: first what was cut off before, then catalog emotes that aren't on
-- any wheel of the profile, then catalog emotes that are only on other wheels.
local function Fill(wheel, size)
    local emotes = wheel.emotes
    local onThisWheel, onAnyWheel = {}, {}
    for _, other in ipairs(Profiles.Wheels()) do
        for _, token in ipairs(other.emotes) do onAnyWheel[token] = true end
    end
    for _, token in ipairs(emotes) do onThisWheel[token] = true end

    local function Add(token)
        if #emotes >= size or onThisWheel[token] then return end
        table.insert(emotes, token)
        onThisWheel[token] = true
    end
    for _, token in ipairs(trimmed[wheel] or {}) do Add(token) end
    for _, skip in ipairs({ onAnyWheel, {} }) do
        for _, emote in ipairs(ns.Emotes.list) do
            if not skip[emote.token] and ns.Emotes.IsAvailable(emote) then Add(emote.token) end
        end
    end
end

function Profiles.Resize(index, size)
    size = math.max(Profiles.MIN_SLOTS, math.min(Profiles.MAX_SLOTS, size))
    local wheel = Profiles.Wheels()[index]
    local emotes = wheel.emotes
    if size < #emotes then
        local cut = trimmed[wheel] or {}
        for i = #emotes, size + 1, -1 do
            table.insert(cut, 1, emotes[i]) -- in slot order, so they come back on the same slots
            emotes[i] = nil
        end
        trimmed[wheel] = cut
    elseif size > #emotes then
        Fill(wheel, size) -- leaves `trimmed` alone: emotes already back are skipped next time
    end
    ns.ApplySettings()
end

-- Adds a wheel with popular emotes that aren't on another wheel yet; returns its index.
function Profiles.AddWheel()
    local wheels = Profiles.Wheels()
    if #wheels >= Profiles.MAX_WHEELS then return nil end
    local wheel = { emotes = {} }
    table.insert(wheels, wheel)
    Fill(wheel, NEW_WHEEL_SLOTS)
    ns.ApplySettings()
    return #wheels
end

function Profiles.DeleteWheel(index)
    local wheels = Profiles.Wheels()
    if #wheels <= 1 then return end
    table.remove(wheels, index)
    ns.ApplySettings()
end

-- Swaps a wheel with its neighbor; returns the new index.
function Profiles.MoveWheel(index, delta)
    local wheels = Profiles.Wheels()
    local target = index + delta
    if not wheels[target] then return index end
    wheels[index], wheels[target] = wheels[target], wheels[index]
    ns.ApplySettings()
    return target
end

function Profiles.RenameWheel(index, name)
    Profiles.Wheels()[index].name = name
    ns.ApplySettings()
end

function Profiles.ResetWheel(index)
    Profiles.Wheels()[index].emotes = CopyTable(Profiles.DEFAULT_WHEEL)
    ns.ApplySettings()
end

-- Puts an emote on a slot. If it already sits on another slot of this wheel, the two slots swap.
function Profiles.SetEmote(index, slot, token)
    local emotes = Profiles.Wheels()[index].emotes
    for i, existing in ipairs(emotes) do
        if existing == token and i ~= slot then emotes[i] = emotes[slot] end
    end
    emotes[slot] = token
    ns.ApplySettings()
end

-- Colors of single emotes ---------------------------------------------------------------------------

-- Own color of an emote ("ffRRGGBB"), or nil for the color of the wheel.
function Profiles.GetEmoteColor(token)
    return Profiles.Current().colors[token]
end

function Profiles.SetEmoteColor(token, hex)
    Profiles.Current().colors[token] = hex
    ns.ApplySettings()
end
