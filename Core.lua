local addonName, ns = ...
local L = ns.L

-- Entry point: saved variables, branding, chat output and slash commands.
-- Load order (see .toc): embeds.xml (libs) → Locale → Core → Emotes → Profiles → Colors → Wheel → Preview
-- → MinimapButton → Dialogs → Editor → KeyBinding → Options. Bindings.xml loads automatically.

local TEST_DELAY = 1 -- seconds; /emf testdelay performs without a key press in the call stack
local MAX_LOGGED_TESTS = 20 -- EmoteForeverDB.probe.tests keeps only the latest attempts
local DEFAULT_KEY = "BUTTON3" -- middle mouse button
local MAX_KEY_HINTS = 3 -- logins that remind the player that the wheel has no key
ns.BINDING = "EMOTEFOREVER_WHEEL"
-- All bindings by wheel; the first one opens the first wheel (see Bindings.xml).
ns.BINDINGS = { ns.BINDING, "EMOTEFOREVER_WHEEL2", "EMOTEFOREVER_WHEEL3", "EMOTEFOREVER_WHEEL4" }

-- Settings shared by all characters. Wheels and emote colors live in profiles (Profiles.lua).
ns.defaults = {
    wheelColor = "bronze", -- "bronze" | "class" | "faction" | "custom"
    wheelCustomColor = "ff9966ff", -- for wheelColor = "custom"
    wheelScale = 100, -- percent
    wheelClickMode = false, -- every press opens the click mode instead of hold-and-release
    wheelFixed = false, -- open at wheelX/wheelY instead of at the mouse cursor
    wheelX = 0, wheelY = 0, -- fixed position: offset of the wheel center from the screen center
    showMinimapButton = true,
    minimap = {}, -- minimap button position, managed by LibDBIcon
}

-- Name in Blizzard's key binding menu (Options → Keybindings → AddOns) and on our settings page.
BINDING_NAME_EMOTEFOREVER_WHEEL = L.bindingWheel
BINDING_NAME_EMOTEFOREVER_WHEEL2 = L.bindingWheelNumber:format(2)
BINDING_NAME_EMOTEFOREVER_WHEEL3 = L.bindingWheelNumber:format(3)
BINDING_NAME_EMOTEFOREVER_WHEEL4 = L.bindingWheelNumber:format(4)

-- Branding: author and brand color in one place so all Palanim addons look the same.
ns.AUTHOR = "Palanim"
ns.BRAND_COLOR = CreateColorFromHexString("ff9966ff")
-- The packager replaces @project-version@ with the git tag on release; locally the placeholder remains.
local version = C_AddOns.GetAddOnMetadata(addonName, "Version") or ""
ns.VERSION = version:find("^@") and "dev" or version

-- "EmoteForever by Palanim", addon name in the brand color.
function ns.BrandLine()
    return ns.BRAND_COLOR:WrapTextInColorCode(addonName) .. " " .. L.byAuthor:format(ns.AUTHOR)
end

function ns.Print(message)
    print(ns.BRAND_COLOR:WrapTextInColorCode(addonName) .. " " .. message)
end

-- Mouse icons from Blizzard's new player tutorial for usage hints in tooltips.
local MOUSE_ATLAS = {
    LeftButton = "newplayertutorial-icon-mouse-leftbutton",
    RightButton = "newplayertutorial-icon-mouse-rightbutton",
}
local HINT_ICON_HEIGHT = 16

-- Usage hint like "[mouse]  Settings". If the mouse icon is missing in the client, the plain text
-- (fallback) is returned.
function ns.ClickHint(button, action, fallback)
    local atlas = MOUSE_ATLAS[button]
    local info = atlas and C_Texture.GetAtlasInfo(atlas)
    if not info then return fallback end
    local width = math.floor(HINT_ICON_HEIGHT * info.width / info.height + 0.5)
    return CreateAtlasMarkup(atlas, width, HINT_ICON_HEIGHT) .. "  " .. action
end

-- Default value of a setting; tables are copied so the defaults are never modified.
function ns.GetDefault(key)
    local value = ns.defaults[key]
    return type(value) == "table" and CopyTable(value) or value
end

function ns.ApplySettings()
    ns.Colors.Update()
    ns.Wheel:ApplySettings()
    ns.MinimapButton:ApplySettings()
    ns.Editor:Refresh()
end

-- Performs an emote at the current target (the game picks the target when no name is given).
-- PerformEmote returns false even when the emote plays (Forever beta, 2026-10), so the return value
-- is only logged, not shown. The latest attempts go to EmoteForeverDB.probe.tests (readable after /reload).
function ns.PerformEmote(token, source)
    local ok, result = pcall(C_ChatInfo.PerformEmote, token)
    local tests = EmoteForeverDB.probe.tests
    table.insert(tests, {
        time = date("%H:%M:%S"),
        token = token,
        source = source,
        ok = ok,
        result = tostring(result),
        inCombat = InCombatLockdown(),
        chatLockdown = tostring(C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown()),
    })
    while #tests > MAX_LOGGED_TESTS do table.remove(tests, 1) end
    if not ok then
        ns.Print(L.testResult:format(ns.Emotes.GetLabel(token), L.testError:format(tostring(result))))
    end
end

local frame = CreateFrame("Frame")
local handlers = {}

function handlers.ADDON_LOADED(name)
    if name ~= addonName then return end
    frame:UnregisterEvent("ADDON_LOADED")

    EmoteForeverDB = EmoteForeverDB or {}
    for key in pairs(ns.defaults) do
        if EmoteForeverDB[key] == nil then EmoteForeverDB[key] = ns.GetDefault(key) end
    end
    EmoteForeverDB.probe = EmoteForeverDB.probe or {}
    EmoteForeverDB.probe.tests = EmoteForeverDB.probe.tests or {}
    EmoteForeverCharDB = EmoteForeverCharDB or {}
    ns.Profiles.Init()
    EmoteForeverDB.wheelSize, EmoteForeverDB.wheelStyle = nil, nil -- removed options

    ns.Options:Register()
    ns.MinimapButton:Init()
end

-- Where to remember that the wheel had a key: with the account's or the character's key bindings.
local function KeyStore()
    return GetCurrentBindingSet() == Enum.BindingSet.Character and EmoteForeverCharDB or EmoteForeverDB
end

-- From now on a missing key means the player removed it.
function ns.RememberKey()
    KeyStore().hadKey = true
end

-- Puts the wheel on the middle mouse button if neither is bound yet. If the button is in use, this is
-- tried again on every login (with a few reminders), in case the player clears it later. Once the wheel
-- had a key, a player who removes it keeps it removed.
function handlers.PLAYER_LOGIN()
    if InCombatLockdown() then return end
    local store = KeyStore()
    if GetBindingKey(ns.BINDING) then ns.RememberKey() end
    if store.hadKey then return end
    if GetBindingAction(DEFAULT_KEY) == "" then
        SetBinding(DEFAULT_KEY, ns.BINDING)
        SaveBindings(GetCurrentBindingSet())
        ns.RememberKey()
        ns.Print(L.bindingSet)
    else
        store.keyHints = (store.keyHints or 0) + 1
        if store.keyHints <= MAX_KEY_HINTS then ns.Print(L.bindingMissing) end
    end
end

frame:SetScript("OnEvent", function(_, event, ...) handlers[event](...) end)
for event in pairs(handlers) do frame:RegisterEvent(event) end

local function RunTest(arg, delayed)
    local token = ns.Emotes.FindToken(arg)
    if not token then
        ns.Print(L.unknownEmote:format(arg))
        return
    end
    if delayed then
        C_Timer.After(TEST_DELAY, function() ns.PerformEmote(token, "timer") end)
    else
        ns.PerformEmote(token, "slash")
    end
end

-- "/emf profile" lists the profiles, "/emf profile <name>" switches to one.
local function SwitchProfile(name)
    if name == "" then
        ns.Print(L.profileList)
        for _, id in ipairs(ns.Profiles.List()) do
            local current = id == ns.Profiles.CurrentID()
            ns.Print("  " .. (current and L.profileActive or "%s"):format(ns.Profiles.Name(id)))
        end
        return
    end
    local id = ns.Profiles.FindByName(name)
    if not id then
        ns.Print(L.profileUnknown:format(name))
        return
    end
    ns.Profiles.Select(id)
    ns.Print(L.profileSelected:format(ns.Profiles.Name(id)))
end

SLASH_EMOTEFOREVER1 = "/emf"
SLASH_EMOTEFOREVER2 = "/emoteforever"
SlashCmdList.EMOTEFOREVER = function(msg)
    local command, arg = strtrim(msg):match("^(%S*)%s*(.-)$")
    command = command:lower()
    if command == "" then
        ns.Options:Open()
    elseif command == "edit" then
        ns.Options:OpenEditor()
    elseif command == "profile" then
        SwitchProfile(arg)
    elseif command == "preview" then
        ns.Preview:Toggle()
    elseif command == "test" and arg ~= "" then
        RunTest(arg, false)
    elseif command == "testdelay" and arg ~= "" then
        RunTest(arg, true)
    elseif command == "probe" then
        ns.Emotes.Probe()
    else
        ns.Print(L.helpWheel)
        ns.Print("/emf  –  " .. L.helpOptions)
        ns.Print("/emf edit  –  " .. L.helpEdit)
        ns.Print("/emf profile <name>  –  " .. L.helpProfile)
    end
end
