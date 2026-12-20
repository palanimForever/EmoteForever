local addonName, ns = ...

-- The two dialogs of the wheel editor: enter a name, confirm something that can't be undone.

local Dialogs = {}
ns.Dialogs = Dialogs

local MAX_NAME_LETTERS = 24

local function AcceptName(editBox, data)
    local name = strtrim(editBox:GetText())
    if name ~= "" or data.allowEmpty then data.onAccept(name ~= "" and name or nil) end
end

StaticPopupDialogs["EMOTEFOREVER_NAME"] = {
    text = "%s",
    button1 = OKAY,
    button2 = CANCEL,
    hasEditBox = 1,
    maxLetters = MAX_NAME_LETTERS,
    OnShow = function(dialog, data)
        local editBox = dialog:GetEditBox()
        editBox:SetText(data.value or "")
        editBox:HighlightText()
        editBox:SetFocus()
    end,
    OnAccept = function(dialog, data) AcceptName(dialog:GetEditBox(), data) end,
    EditBoxOnEnterPressed = function(editBox, data)
        AcceptName(editBox, data)
        editBox:GetParent():Hide()
    end,
    EditBoxOnEscapePressed = function(editBox) editBox:GetParent():Hide() end,
    OnHide = function(dialog) dialog:GetEditBox():SetText("") end,
    timeout = 0,
    whileDead = 1,
    hideOnEscape = 1,
}

StaticPopupDialogs["EMOTEFOREVER_CONFIRM"] = {
    text = "%s",
    button1 = YES,
    button2 = CANCEL,
    OnShow = function(dialog, data) dialog:GetButton1():SetText(data.acceptText) end,
    OnAccept = function(_, data) data.onAccept() end,
    showAlert = 1,
    timeout = 0,
    whileDead = 1,
    hideOnEscape = 1,
}

-- onAccept(name); name is nil if the field was left empty (only with allowEmpty).
function Dialogs.AskName(text, value, onAccept, allowEmpty)
    StaticPopup_Show("EMOTEFOREVER_NAME", text, nil,
        { value = value, onAccept = onAccept, allowEmpty = allowEmpty })
end

-- acceptText: the verb on the button ("Delete"), so nobody has to guess what "Yes" does.
function Dialogs.Confirm(text, acceptText, onAccept)
    StaticPopup_Show("EMOTEFOREVER_CONFIRM", text, nil, { acceptText = acceptText, onAccept = onAccept })
end
