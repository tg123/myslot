local _, MySlot = ...

local L = MySlot.L
local RegEvent = MySlot.regevent
local MAX_PROFILES_COUNT = 100
local IMPORT_BACKUP_COUNT = 3


local f = CreateFrame("Frame", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
f:SetWidth(650)
-- Room for the talent string row below the text area (retail and Forever).
f:SetHeight((MySlot:IsTalentStringSupported() or MySlot:IsTalentViewSupported()) and 620 or 600)
f:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true,
    tileSize = 32,
    edgeSize = 32,
    insets = {left = 8, right = 8, top = 10, bottom = 10}
})

f:SetBackdropColor(0, 0, 0)
f:SetPoint("CENTER", 0, 0)
f:SetToplevel(true)
f:EnableMouse(true)
f:SetMovable(true)
f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", f.StartMoving)
f:SetScript("OnDragStop", f.StopMovingOrSizing)
f:SetScript("OnKeyDown", function (_, key)
    if key == "ESCAPE" then
        f:Hide()
    end
end)
f:Hide()

MySlot.MainFrame = f

-- {{{ Gamepad UI (WoW Forever)
-- The gamepad UI only lets the controller navigate frames registered with its
-- frame controls manager. Blizzard panels register through ShowUIPanel; addon
-- frames call FrameShown/FrameHidden themselves, which Blizzard allows out of
-- combat only (in combat it reports a blocked action), so a change made in
-- combat is synced once combat ends.
--
-- Blizzard's gamepad input bindings take the taint of whatever code (re)binds
-- them, and every later D-pad or face button press then runs tainted (the cursor
-- stops moving, protected calls get blocked). Anything that changes those
-- bindings must therefore happen inside Blizzard's protected calls, never in code
-- Myslot runs: static popups and Menu frames do it in the caller's context, so
-- see Dialogs and GamepadMenu below for their replacements.
local function GamepadFrameControlsManager()
    local manager = GamepadMode and GamepadMode.FrameControlsManager
    if manager and InputUtil and InputUtil.IsGamepadUIEnabled and InputUtil.IsGamepadUIEnabled() then
        return manager
    end
end

-- Blizzard's "(A) Select  (B) <backLabel>" button legend, shown under parent by
-- footer:ShowAndActivateBindings(). Prompt-only footers draw the legend without
-- creating binding groups (Smart Navigation already handles A and B), so they
-- leave the gamepad bindings alone.
local function CreateGamepadLegend(parent, backLabel, debugName)
    if not (GamepadSharedUtility and GamepadSharedUtility.CreatePromptedBindingFooter) then
        return nil
    end
    local footer = GamepadSharedUtility.CreatePromptedBindingFooter(parent, debugName)
    footer:AddStandardSelectPrompt()
    footer:AddStandardBackPrompt(backLabel)
    footer:Finalize()
    return footer
end

-- Registers frame with the gamepad UI while it is shown. B calls onBack (default:
-- hide); backLabel names it in the button legend (default: Blizzard's "Back"),
-- false for no legend. A popup hands the controller back to the frame that had it
-- when it closes. Other frames get frame:MyslotIsGamepadRegistered(), telling
-- whether the frame is registered (see RefocusGamepadFrame).
local function AttachGamepadFrame(frame, onBack, backLabel, isPopup)
    local registered = false

    local function Sync()
        local shown = frame:IsShown() and true or false
        if shown == registered then
            return
        end

        local manager = GamepadFrameControlsManager()
        if not manager then
            registered = false
            return
        end
        if InCombatLockdown() then
            return
        end

        if shown then
            if isPopup then
                manager:HandlePopupShown(frame)
            else
                manager:FrameShown(frame)
            end
        else
            manager:FrameHidden(frame)
        end
        registered = shown
    end

    frame:HookScript("OnShow", Sync)
    frame:HookScript("OnHide", Sync)
    RegEvent("PLAYER_REGEN_ENABLED", Sync)

    -- Hiding the focused frame from Myslot code would run the gamepad cursor's
    -- OnHide in Myslot's context, tainting the gamepad bindings. Release the
    -- controller through the protected FrameHidden first, so the cursor hides
    -- securely.
    local HideFrame = frame.Hide
    function frame:Hide()
        if registered and self:IsShown() and not InCombatLockdown() then
            local manager = GamepadFrameControlsManager()
            if manager then
                manager:FrameHidden(self)
            end
            registered = false
        end
        HideFrame(self)
    end

    -- The gamepad's back button (B) closes the focused frame through this handler.
    frame.SmartNavigationCloseHandler = function()
        if onBack then
            onBack()
        else
            frame:Hide()
        end
        return true
    end

    -- The "(A) Select  (B) Back" button legend under the focused frame, like
    -- Blizzard's windows. A menu opened from the frame hides it meanwhile.
    local footer
    local function SetLegendShown(_, shown)
        if backLabel == false then
            return
        end
        footer = footer or CreateGamepadLegend(frame, backLabel, "MyslotFooter")
        if not footer then
            return
        end
        if shown then
            footer:ShowAndActivateBindings()
        else
            footer:HideAndDeactivateBindings()
        end
    end
    frame.MyslotSetGamepadLegendShown = SetLegendShown
    function frame:FocusGamepad()
        SetLegendShown(self, true)
    end
    function frame:UnfocusGamepad()
        SetLegendShown(self, false)
    end

    if not isPopup then
        function frame:MyslotIsGamepadRegistered()
            return registered
        end
    end
end

AttachGamepadFrame(f, nil, CLOSE)

MySlot.AttachGamepadFrame = AttachGamepadFrame
function MySlot:IsGamepadUI()
    return GamepadFrameControlsManager() ~= nil
end
-- }}}

-- {{{ Dialogs
-- Myslot's confirmation and input dialogs. Myslot shows them in a frame of its
-- own instead of Blizzard's StaticPopup, so it doesn't add entries to the global
-- StaticPopupDialogs table, and the gamepad UI stays clean: static popups
-- (de)activate their gamepad bindings in the context of whoever shows or hides
-- them. Definitions use the StaticPopupDialogs fields Myslot needs: text (with
-- %s), button1/button2, hasEditBox/editBoxWidth/maxLetters, OnShow, OnAccept
-- (return true to stay open), OnCancel, OnHide and EditBoxOnEscapePressed.
-- Always go through MySlot:ShowPopup / MySlot:HidePopup.
local Dialogs = {}
MySlot.Dialogs = Dialogs

local popup = CreateFrame("Frame", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
popup:SetWidth(420)
popup:SetPoint("TOP", 0, -135)
popup:SetFrameStrata("FULLSCREEN_DIALOG")
popup:SetToplevel(true)
popup:EnableMouse(true)
popup:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true,
    tileSize = 32,
    edgeSize = 32,
    insets = {left = 11, right = 11, top = 11, bottom = 11}
})
popup:SetBackdropColor(0, 0, 0)
-- Opaque like Blizzard's popups (the dialog texture alone is see-through).
do
    local bg = popup:CreateTexture(nil, "BACKGROUND", nil, -8)
    bg:SetPoint("TOPLEFT", 11, -11)
    bg:SetPoint("BOTTOMRIGHT", -11, 11)
    bg:SetColorTexture(0, 0, 0, 1)
end
popup:Hide()

local popupText = popup:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
popupText:SetPoint("TOP", 0, -20)
popupText:SetWidth(380)

local popupEdit = CreateFrame("EditBox", nil, popup, "InputBoxTemplate")
popupEdit:SetHeight(20)
popupEdit:SetAutoFocus(false)
popup.editBox = popupEdit
function popup:GetEditBox()
    return popupEdit
end

local popupButton1 = CreateFrame("Button", nil, popup, "GameMenuButtonTemplate")
popupButton1:SetSize(120, 22)
local popupButton2 = CreateFrame("Button", nil, popup, "GameMenuButtonTemplate")
popupButton2:SetSize(120, 22)
popup.button1, popup.button2 = popupButton1, popupButton2

local function PopupInfo()
    return popup.which and Dialogs[popup.which]
end

-- Like StaticPopup: OnAccept returning true keeps the dialog open.
local function AcceptPopup()
    local which, info = popup.which, PopupInfo()
    local keep = info and info.OnAccept and info.OnAccept(popup, popup.data)
    if not keep and popup:IsShown() and popup.which == which then
        popup:Hide()
    end
end

local function CancelPopup()
    local which, info = popup.which, PopupInfo()
    if info and info.OnCancel then
        info.OnCancel(popup, popup.data, "clicked")
    end
    if popup:IsShown() and popup.which == which then
        popup:Hide()
    end
end

popupButton1:SetScript("OnClick", AcceptPopup)
popupButton2:SetScript("OnClick", CancelPopup)
popupEdit:SetScript("OnEnterPressed", AcceptPopup)
popupEdit:SetScript("OnEscapePressed", function()
    local info = PopupInfo()
    if info and info.EditBoxOnEscapePressed then
        info.EditBoxOnEscapePressed(popupEdit, popup.data)
    else
        CancelPopup()
    end
end)

popup:HookScript("OnHide", function()
    local info, data = PopupInfo(), popup.data
    popupEdit:ClearFocus()
    if info and info.OnHide then
        info.OnHide(popup, data)
    end
end)

AttachGamepadFrame(popup, CancelPopup, false, true)

-- Esc cancels, like Blizzard's popups. The dialog handles the key itself:
-- registering with Blizzard's shared Esc lists (RegisterGameMenuEscHandler,
-- UISpecialFrames) writes into tables every Esc reads, so the game menu would
-- open tainted afterwards. Other keys pass through to the game. Choosing whether
-- a key passes through is restricted in combat; then Esc also reaches the game.
-- So pass-through stays on whenever the dialog is idle: a dialog shown in combat
-- must not swallow the keys.
local function RestorePopupKeyPassThrough()
    if not InCombatLockdown() then
        popup:SetPropagateKeyboardInput(true)
    end
end
popup:EnableKeyboard(true)
RestorePopupKeyPassThrough()
popup:SetScript("OnKeyDown", function(self, key)
    local isEscape = key == "ESCAPE"
    if not InCombatLockdown() then
        self:SetPropagateKeyboardInput(not isEscape)
    end
    if isEscape then
        CancelPopup()
        -- The choice applies when this handler returns, so restore it after.
        if C_Timer and C_Timer.After then
            C_Timer.After(0, RestorePopupKeyPassThrough)
        end
    end
end)

-- On the gamepad UI, like Blizzard's popups: A and B icons on the buttons, and A
-- always accepts. The cursor (Smart Navigation, which handles A) starts on
-- Accept and skips Cancel, which B (the close handler) takes care of.
local popupIconsAdded = false
local function SetupPopupForGamepad()
    if InCombatLockdown() or not GamepadFrameControlsManager() then
        return
    end
    if not popupIconsAdded and GamepadMode and GamepadMode.AddGamepadIconToButton
        and GAMEPAD_FACE_BOTTOM and GAMEPAD_FACE_RIGHT then
        popupIconsAdded = true
        GamepadMode.AddGamepadIconToButton(popupButton1, GAMEPAD_FACE_BOTTOM)
        GamepadMode.AddGamepadIconToButton(popupButton2, GAMEPAD_FACE_RIGHT)
        if SmartNavigation_MarkFrameIgnored then
            SmartNavigation_MarkFrameIgnored(popupButton2)
        end
    end
    if SmartNavigation then
        SmartNavigation:SetTargetButtonForFrame(popup, popupButton1)
    end
end

-- Returns the dialog frame, or nil if which is unknown or (for dialogs marked
-- waitIfBusy) another dialog is open; others replace the open dialog.
function MySlot:ShowPopup(which, textArg1, textArg2, data)
    local info = Dialogs[which]
    if not info then
        return nil
    end

    if popup:IsShown() then
        if info.waitIfBusy and popup.which ~= which then
            return nil
        end
        popup:Hide()
    end
    popup.which, popup.data = which, data

    local ok, text = pcall(string.format, info.text or "", textArg1, textArg2)
    popupText:SetText(ok and text or info.text or "")
    local height = 20 + (popupText:GetStringHeight() or 0) + 16

    if info.hasEditBox then
        popupEdit:SetWidth(info.editBoxWidth or 200)
        popupEdit:SetMaxLetters(info.maxLetters or 0)
        popupEdit:SetText("")
        popupEdit:ClearAllPoints()
        popupEdit:SetPoint("TOP", popupText, "BOTTOM", 0, -12)
        popupEdit:Show()
        height = height + 32
    else
        popupEdit:Hide()
    end

    popupButton1:SetText(info.button1 or OKAY)
    popupButton1:ClearAllPoints()
    if info.button2 then
        popupButton2:SetText(info.button2)
        popupButton2:ClearAllPoints()
        popupButton1:SetPoint("BOTTOMRIGHT", popup, "BOTTOM", -6, 16)
        popupButton2:SetPoint("BOTTOMLEFT", popup, "BOTTOM", 6, 16)
        popupButton2:Show()
    else
        popupButton1:SetPoint("BOTTOM", popup, "BOTTOM", 0, 16)
        popupButton2:Hide()
    end
    popup:SetHeight(height + 22 + 16)

    popup:Show()
    SetupPopupForGamepad()
    -- Like StaticPopup (and the chat box on the gamepad UI), input dialogs take
    -- keyboard focus right away; on the gamepad UI, A still accepts.
    if info.hasEditBox then
        popupEdit:SetFocus()
    end
    if info.OnShow then
        info.OnShow(popup, data)
    end
    return popup
end

function MySlot:HidePopup(which)
    if popup:IsShown() and popup.which == which then
        popup:Hide()
    end
end

Dialogs["MYSLOT_MSGBOX"] = {
    text = L["Are you SURE you want to import?"],
    button1 = ACCEPT,
    button2 = CANCEL,
}

Dialogs["MYSLOT_EXPORT_TITLE"] = {
    text = L["Profile name"],
    button1 = ACCEPT,
    button2 = CANCEL,
    hasEditBox = true,
}

Dialogs["MYSLOT_CONFIRM_DELETE"] = {
    text = L["Are you SURE you want to delete '%s'?"],
    button1 = ACCEPT,
    button2 = CANCEL,
}

Dialogs["MYSLOT_RELOAD_COOLDOWN"] = {
    text = L["Cooldown Manager changes take effect after you reload the UI. Reload now?"],
    button1 = RELOADUI,
    button2 = L["Later"],
    OnAccept = function()
        C_UI.Reload()
    end,
}

Dialogs["MYSLOT_RELOAD_CHAT"] = {
    text = L["Chat window changes take effect after you reload the UI. Reload now?"],
    button1 = RELOADUI,
    button2 = L["Later"],
    OnAccept = function()
        C_UI.Reload()
    end,
}

Dialogs["MYSLOT_RELOAD_EDIT_MODE"] = {
    text = L["Edit Mode layout changes take effect after you reload the UI. Reload now?"],
    button1 = RELOADUI,
    button2 = L["Later"],
    OnAccept = function()
        C_UI.Reload()
    end,
}

Dialogs["MYSLOT_COOLDOWN_APPLY_NOW"] = {
    text = L["To apply your current specialization's Cooldown Manager layout now: copy the text below (Ctrl+C), open the Cooldown Manager (/cdm), choose Import Layout from its settings menu, paste it, name it, then select it and click Save. Otherwise the whole imported layout takes effect the next time you log in or /reload."],
    button1 = CLOSE,
    hasEditBox = true,
    editBoxWidth = 350,
    maxLetters = 0,
    OnShow = function(self, data)
        local editBox = self:GetEditBox()
        editBox:SetText(data or "")
        editBox:HighlightText()
        editBox:SetFocus()
    end,
    EditBoxOnEscapePressed = function(editBox)
        editBox:GetParent():Hide()
    end,
}

-- Waits for another open dialog to close instead of replacing it (see
-- ShowImportText).
Dialogs["MYSLOT_REPLACE_TEXT"] = {
    text = L["Replace the unsaved text with the received profile '%s'? Your unsaved changes will be lost."],
    button1 = ACCEPT,
    button2 = CANCEL,
    waitIfBusy = true,
}
-- }}}

-- {{{ Import progress bar
-- Shown while a large profile is restored. RecoverData now runs across frames
-- (MySlot:RunAsync) so it can't trip the "script ran too long" watchdog on big
-- profiles (notably WoW Classic Era 1.15, which has a stricter script budget).
local progressFrame = CreateFrame("Frame", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
progressFrame:SetSize(360, 70)
progressFrame:SetPoint("CENTER", 0, 0)
progressFrame:SetFrameStrata("FULLSCREEN_DIALOG")
progressFrame:SetToplevel(true)
progressFrame:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true,
    tileSize = 32,
    edgeSize = 32,
    insets = {left = 8, right = 8, top = 8, bottom = 8}
})
progressFrame:SetBackdropColor(0, 0, 0)
progressFrame:Hide()

local progressText = progressFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
progressText:SetPoint("TOP", 0, -14)

local progressBar = CreateFrame("StatusBar", nil, progressFrame)
progressBar:SetSize(320, 18)
progressBar:SetPoint("BOTTOM", 0, 16)
progressBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
progressBar:SetStatusBarColor(0.2, 0.6, 1.0)
progressBar:SetMinMaxValues(0, 1)
progressBar:SetValue(0)

local progressBg = progressBar:CreateTexture(nil, "BACKGROUND")
progressBg:SetAllPoints(progressBar)
progressBg:SetColorTexture(0, 0, 0, 0.6)

local function ShowImportProgress()
    progressBar:SetValue(0)
    progressText:SetText(L["Importing..."])
    progressFrame:Show()
end

local function SetImportProgress(frac)
    frac = frac or 0
    if frac < 0 then frac = 0 elseif frac > 1 then frac = 1 end
    progressBar:SetValue(frac)
    progressText:SetText(("%s %d%%"):format(L["Importing..."], math.floor(frac * 100 + 0.5)))
end

local function HideImportProgress(ok)
    progressFrame:Hide()
    if ok == false then
        MySlot:Print(L["Import failed"])
    end
end
-- }}}

local menuFrame = CreateFrame("Frame", nil, UIParent, "UIDropDownMenuTemplate")

-- title
do
    local t = f:CreateTexture(nil, "ARTWORK")
    t:SetTexture("Interface/DialogFrame/UI-DialogBox-Header")
    t:SetWidth(256)
    t:SetHeight(64)
    t:SetPoint("TOP", f, 0, 12)
    f.texture = t
end

do
    local t = f:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    t:SetText(L["Myslot"])
    t:SetPoint("TOP", f.texture, 0, -14)
end

local exportEditbox

-- Talent string row below the text area. It is only built on ADDON_LOADED, so
-- everything driving it has to tolerate a nil before that.
local RefreshTalentBar

-- Reading the player's own talent string spins up the talent UI, so cache it
-- and drop the cache whenever the window is shown or an import is attempted.
local currentTalent

local function InvalidateCurrentTalent()
    currentTalent = nil
end

local function CurrentTalentString()
    -- Reading it on retail pulls in Blizzard's talent UI, which is not
    -- something to trigger while the player is locked in combat.
    if InCombatLockdown() then
        return nil
    end

    if currentTalent == nil then
        currentTalent = MySlot:GetTalentString() or false
    end

    return currentTalent or nil
end

-- Where the Settings panel supports gamepad focus groups (Forever, 12.1.7+),
-- OpenToCategory calls the secure-only SmartNavigation:EnterFocusGroup, which
-- shows "Interface action failed" when an addon triggers it (#144). Open the
-- panel and select the category ourselves to skip that focus step.
local function OpenSettings()
    -- On the gamepad UI, selecting a Settings category from addon code makes the
    -- category list call the secure-only SmartNavigation:SelectButton ("Interface
    -- action failed"), so show the options in Myslot's own window (options.lua).
    if MySlot:IsGamepadUI() and MySlot.ShowOptionsWindow then
        MySlot:ShowOptionsWindow()
        return
    end

    local id = MySlot.settingcategory.ID
    local panel = SettingsPanel
    if panel and panel.FocusContainer and panel.Open and panel.SelectCategory and panel.GetCategoryList then
        panel:Open()
        local categoryTbl = panel:GetCategoryList():GetCategory(id)
        if categoryTbl then
            categoryTbl:SetExpanded(true)
            panel:SelectCategory(categoryTbl)
        end
        return
    end

    Settings.OpenToCategory(id)
end

-- options
do
    local b = CreateFrame("Button", nil, f, "GameMenuButtonTemplate")
    b:SetWidth(100)
    b:SetHeight(25)
    b:SetPoint("BOTTOMRIGHT", -145, 15)
    b:SetText(OPTIONS)
    b:SetScript("OnClick", OpenSettings)
end

-- close
do
    local b = CreateFrame("Button", nil, f, "GameMenuButtonTemplate")
    b:SetWidth(100)
    b:SetHeight(25)
    b:SetPoint("BOTTOMRIGHT", -40, 15)
    b:SetText(CLOSE)
    b:SetScript("OnClick", function() f:Hide() end)
end

-- onChanged(key, subkey) is told which opt field (and, for a single child entry,
-- which sub-entry) was toggled.
local function CreateSettingMenu(opt, onChanged)

    local tablekey = {
        action = "ignoreActionBars",
        binding = "ignoreBindings",
        macro = "ignoreMacros",
    }

    local tableref = function (name)
        if name == "action" then
            return opt.ignoreActionBars
        end

        if name == "binding" then
            return opt.ignoreBindings
        end

        if name == "macro" then
            return opt.ignoreMacros
        end
    end

    local childchecked = function (self)
        return tableref(self.arg1)[self.arg2]
    end

    local childclicked = function (self)
        local t = tableref(self.arg1)
        t[self.arg2] = not t[self.arg2]
        UIDropDownMenu_RefreshAll(menuFrame)

        if onChanged then
            onChanged(tablekey[self.arg1], self.arg2)
        end
    end

    local parentchecked = function (self)
        local t = tableref(self.arg1)
        for _, v in pairs(t) do
            if v then
                return true
            end
        end

        return false
    end

    local parentclicked  = function (self)
        local checkedany = parentchecked(self)
        local t = tableref(self.arg1)

        for i in pairs(t) do
            t[i] = not checkedany
        end

        UIDropDownMenu_RefreshAll(menuFrame)

        if onChanged then
            onChanged(tablekey[self.arg1])
        end
    end

    opt.ignoreActionBars = opt.ignoreActionBars or {
        [1] = false,
        [2] = false,
        [3] = false,
        [4] = false,
        [5] = false,
        [6] = false,
        [7] = false,
        [8] = false,
        [9] = false,
        [10] = false,
        [11] = false,
        [12] = false,
        [13] = false,
        [14] = false,
        [15] = false,
    }

    opt.ignoreBindings = opt.ignoreBindings or {
        ["KEYBOARD"] = false,
        ["GAMEPAD"] = false,
    }

    opt.ignoreMacros = opt.ignoreMacros or {
        ["ACCOUNT"] = false,
        ["CHARACTOR"] = false,
    }

    opt.ignorePetActionBar = opt.ignorePetActionBar or false

    opt.ignoreCooldownManager = opt.ignoreCooldownManager or false

    opt.ignoreClickBindings = opt.ignoreClickBindings or false

    -- These are opt-in (but see CreateExportMenu): ignored unless a saved default or
    -- the user unticks them. An Edit Mode import moves everything on screen.
    if opt.ignoreEditMode == nil then
        opt.ignoreEditMode = true
    end

    if opt.ignoreCVars == nil then
        opt.ignoreCVars = true
    end
    if opt.ignoreSystemCVars == nil then
        opt.ignoreSystemCVars = true
    end
    if opt.ignoreChat == nil then
        opt.ignoreChat = true
    end

    -- https://warcraft.wiki.gg/wiki/Action_slot
    local actionbarlist = {
        {
            text = L["Main Action Bar Page"] .. " 1",
            isNotRadio = true,
            keepShownOnClick = true,
            arg1 = "action",
            arg2 = 1,
            checked = childchecked,
            func = childclicked,
        },
        {
            text = L["Main Action Bar Page"] .. " 2",
            isNotRadio = true,
            keepShownOnClick = true,
            arg1 = "action",
            arg2 = 2,
            checked = childchecked,
            func = childclicked,
        },
        {
            text = OPTION_SHOW_ACTION_BAR:format(2), -- MultiBarBottomLeft
            isNotRadio = true,
            keepShownOnClick = true,
            arg1 = "action",
            arg2 = BOTTOMLEFT_ACTIONBAR_PAGE,
            checked = childchecked,
            func = childclicked,
        },
        {
            text = OPTION_SHOW_ACTION_BAR:format(3), -- MultiBarBottomRight
            isNotRadio = true,
            keepShownOnClick = true,
            arg1 = "action",
            arg2 = BOTTOMRIGHT_ACTIONBAR_PAGE,
            checked = childchecked,
            func = childclicked,
        },
        {
            text = OPTION_SHOW_ACTION_BAR:format(4), -- MultiBarRight
            isNotRadio = true,
            keepShownOnClick = true,
            arg1 = "action",
            arg2 = RIGHT_ACTIONBAR_PAGE,
            checked = childchecked,
            func = childclicked,
        },
        {
            text = OPTION_SHOW_ACTION_BAR:format(5), -- MultiBarLeft
            isNotRadio = true,
            keepShownOnClick = true,
            arg1 = "action",
            arg2 = LEFT_ACTIONBAR_PAGE,
            checked = childchecked,
            func = childclicked,
        },
    }

    if MULTIBAR_5_ACTIONBAR_PAGE then

        table.insert(actionbarlist, {
            text = OPTION_SHOW_ACTION_BAR:format(6),
            isNotRadio = true,
            keepShownOnClick = true,
            arg1 = "action",
            arg2 = MULTIBAR_5_ACTIONBAR_PAGE,
            checked = childchecked,
            func = childclicked,
        })
    end

    if MULTIBAR_6_ACTIONBAR_PAGE then
        table.insert(actionbarlist, {
            text = OPTION_SHOW_ACTION_BAR:format(7),
            isNotRadio = true,
            keepShownOnClick = true,
            arg1 = "action",
            arg2 = MULTIBAR_6_ACTIONBAR_PAGE,
            checked = childchecked,
            func = childclicked,
        })
    end

    if  MULTIBAR_7_ACTIONBAR_PAGE then
        table.insert(actionbarlist, {
            text = OPTION_SHOW_ACTION_BAR:format(8),
            isNotRadio = true,
            keepShownOnClick = true,
            arg1 = "action",
            arg2 = MULTIBAR_7_ACTIONBAR_PAGE,
            checked = childchecked,
            func = childclicked,
        })
    end

    -- 10.0
    if select(4, GetBuildInfo()) > 100000 then
        table.insert(actionbarlist, {
            text = L["Skyriding Bar"],
            isNotRadio = true,
            keepShownOnClick = true,
            arg1 = "action",
            arg2 = 11,
            checked = childchecked,
            func = childclicked,
        })
    end

    for i = 1, 4 do

        -- local _, _, _, spell = GetShapeshiftFormInfo(i)
        -- TODO better name

        -- if spell then
        table.insert(actionbarlist, {
            text = L["Stance Action Bar"] .. " " .. i,
            isNotRadio = true,
            keepShownOnClick = true,
            arg1 = "action",
            arg2 = 6 + i,
            checked = childchecked,
            func = childclicked,
        })
        -- end
    end

    local menu = {
        {
            text = ACTIONBARS_LABEL,
            hasArrow = true,
            notCheckable = false,
            isNotRadio = true,
            keepShownOnClick = true,
            menuList = actionbarlist,
            func = parentclicked,
            checked = parentchecked,
            arg1 = "action",
        }, -- 1
        {
            text = L["Key Bindings"],
            hasArrow = true,
            notCheckable = false,
            isNotRadio = true,
            keepShownOnClick = true,
            func = parentclicked,
            checked = parentchecked,
            arg1 = "binding",
            menuList = {
                {
                    text = L["Keyboard"],
                    isNotRadio = true,
                    keepShownOnClick = true,
                    arg1 = "binding",
                    arg2 = "KEYBOARD",
                    checked = childchecked,
                    func = childclicked,
                },
                {
                    text = L["Gamepad"],
                    isNotRadio = true,
                    keepShownOnClick = true,
                    arg1 = "binding",
                    arg2 = "GAMEPAD",
                    checked = childchecked,
                    func = childclicked,
                },
            }
        }, -- 2
        {
            text = MACRO,
            hasArrow = true,
            notCheckable = false,
            isNotRadio = true,
            keepShownOnClick = true,
            func = parentclicked,
            checked = parentchecked,
            arg1 = "macro",
            menuList = {
                {
                    text = GENERAL_MACROS,
                    isNotRadio = true,
                    keepShownOnClick = true,
                    arg1 = "macro",
                    arg2 = "ACCOUNT",
                    checked = childchecked,
                    func = childclicked,
                },
                {
                    text = CHARACTER_SPECIFIC_MACROS:format(""),
                    isNotRadio = true,
                    keepShownOnClick = true,
                    arg1 = "macro",
                    arg2 = "CHARACTOR",
                    checked = childchecked,
                    func = childclicked,
                },
            }
        }, -- 3
        {
            text = PET .. " " .. ACTIONBARS_LABEL,
            notCheckable = false,
            isNotRadio = true,
            keepShownOnClick = true,
            func = function ()
                opt.ignorePetActionBar = not opt.ignorePetActionBar

                if onChanged then
                    onChanged("ignorePetActionBar")
                end
            end,
            checked = function ()
                return opt.ignorePetActionBar
            end,
        }, -- 4
        {
            text = L["Cooldown Manager"],
            notCheckable = false,
            isNotRadio = true,
            keepShownOnClick = true,
            func = function ()
                opt.ignoreCooldownManager = not opt.ignoreCooldownManager

                if onChanged then
                    onChanged("ignoreCooldownManager")
                end
            end,
            checked = function ()
                return opt.ignoreCooldownManager
            end,
        }, -- 5
        {
            text = L["Click Cast Bindings"],
            notCheckable = false,
            isNotRadio = true,
            keepShownOnClick = true,
            func = function ()
                opt.ignoreClickBindings = not opt.ignoreClickBindings

                if onChanged then
                    onChanged("ignoreClickBindings")
                end
            end,
            checked = function ()
                return opt.ignoreClickBindings
            end,
        }, -- 6
        {
            text = L["Edit Mode Layout"],
            notCheckable = false,
            isNotRadio = true,
            keepShownOnClick = true,
            func = function()
                opt.ignoreEditMode = not opt.ignoreEditMode
                if onChanged then onChanged("ignoreEditMode") end
            end,
            checked = function()
                return opt.ignoreEditMode
            end,
        },
        {
            text = L["CVars"],
            notCheckable = false,
            isNotRadio = true,
            keepShownOnClick = true,
            func = function()
                opt.ignoreCVars = not opt.ignoreCVars
                if onChanged then onChanged("ignoreCVars") end
            end,
            checked = function()
                return opt.ignoreCVars
            end,
        },
        {
            text = L["CVars (graphics, sound, hardware)"],
            notCheckable = false,
            isNotRadio = true,
            keepShownOnClick = true,
            func = function()
                opt.ignoreSystemCVars = not opt.ignoreSystemCVars
                if onChanged then onChanged("ignoreSystemCVars") end
            end,
            checked = function()
                return opt.ignoreSystemCVars
            end,
        },
        {
            text = L["Chat Windows"],
            notCheckable = false,
            isNotRadio = true,
            keepShownOnClick = true,
            func = function()
                opt.ignoreChat = not opt.ignoreChat
                if onChanged then onChanged("ignoreChat") end
            end,
            checked = function()
                return opt.ignoreChat
            end,
        },
    }

    -- Some categories are retail-only; drop their entries where the client
    -- doesn't support them (e.g. Classic) so we never offer an option that
    -- can't apply.
    local unsupported = {}
    if not MySlot:IsCooldownManagerSupported() then
        unsupported[L["Cooldown Manager"]] = true
    end
    if not MySlot:IsClickBindingSupported() then
        unsupported[L["Click Cast Bindings"]] = true
    end
    if not MySlot:IsEditModeSupported() then
        unsupported[L["Edit Mode Layout"]] = true
    end
    if not MySlot:IsCVarSupported() then
        unsupported[L["CVars"]] = true
    end
    if not MySlot:IsSystemCVarSupported() then
        unsupported[L["CVars (graphics, sound, hardware)"]] = true
    end
    if not MySlot:IsChatSupported() then
        unsupported[L["Chat Windows"]] = true
    end
    if not MySlot:IsPetActionBarSupported() then
        unsupported[PET .. " " .. ACTIONBARS_LABEL] = true
    end
    for i = #menu, 1, -1 do
        if menu[i].text and unsupported[menu[i].text] then
            table.remove(menu, i)
        end
    end

    return menu
end

-- Exporting ignores nothing by default: whoever imports the profile chooses.
local function CreateExportMenu(opt, onChanged)
    for _, key in ipairs({ "ignoreEditMode", "ignoreCVars", "ignoreSystemCVars", "ignoreChat" }) do
        if opt[key] == nil then
            opt[key] = false
        end
    end
    return CreateSettingMenu(opt, onChanged)
end

local function AllSettingMenuIgnored(opt)
    if not opt then
        return false
    end

    if not opt.ignoreActionBars then
        return false
    end
    for _, v in pairs(opt.ignoreActionBars) do
        if not v then
            return false
        end
    end

    if not opt.ignoreBinding then
        if not opt.ignoreBindings then
            return false
        end
        for _, v in pairs(opt.ignoreBindings) do
            if not v then
                return false
            end
        end
    end

    if not opt.ignoreMacros then
        return false
    end
    for _, v in pairs(opt.ignoreMacros) do
        if not v then
            return false
        end
    end

    if MySlot:IsPetActionBarSupported() and not opt.ignorePetActionBar then
        return false
    end

    if MySlot:IsCooldownManagerSupported() and not opt.ignoreCooldownManager then
        return false
    end

    if MySlot:IsClickBindingSupported() and not opt.ignoreClickBindings then
        return false
    end

    if MySlot:IsEditModeSupported() and opt.ignoreEditMode == false then
        return false
    end

    if MySlot:IsCVarSupported() and opt.ignoreCVars == false then
        return false
    end

    if MySlot:IsSystemCVarSupported() and opt.ignoreSystemCVars == false then
        return false
    end

    if MySlot:IsChatSupported() and opt.ignoreChat == false then
        return false
    end

    return true
end

-- Export-only entries that keep identifying details (the "# Player/Class/
-- Talents" headers and the character name in the payload) out of the profile.
local function CreateExportInfoMenu(opt, onChanged)
    local function entry(text, key)
        return {
            text = text,
            notCheckable = false,
            isNotRadio = true,
            keepShownOnClick = true,
            func = function()
                opt[key] = not opt[key]
                if onChanged then onChanged(key) end
            end,
            checked = function()
                return opt[key]
            end,
        }
    end

    return {
        entry(L["Character Name"], "ignorePlayerName"),
        entry(CLASS, "ignoreClass"),
        entry(TALENTS, "ignoreTalent"),
    }
end

-- Names of the checked entries of an IGNORE menu. A group that is only partly
-- checked is followed by the entries that are: "Macro (General Macros)".
local function CheckedMenuNames(menuData)
    local names, all = {}, true
    for _, m in ipairs(menuData) do
        if not m.isTitle then
            if m.checked(m) then
                local name = strtrim(m.text)
                if m.menuList then
                    local children, allChildren = CheckedMenuNames(m.menuList)
                    if not allChildren then
                        name = name .. " (" .. table.concat(children, ", ") .. ")"
                    end
                end
                names[#names + 1] = name
            else
                all = false
            end
        end
    end
    return names, all
end

local function DrawMenu(root, menuData)
    for _, m in ipairs(menuData) do
        if m.isTitle then
            root:CreateTitle(m.text)
        else
            local c = root:CreateCheckbox(m.text, m.checked, function ()

            end, {
                arg1 = m.arg1,
                arg2 = m.arg2,
            })
            c:SetResponder(function(data, menuInputData, menu)
                m.func({
                    arg1 = m.arg1,
                    arg2 = m.arg2,
                })
                -- Your handler here...
                return MenuResponse.Refresh;
            end)

            if m.menuList then
                DrawMenu(c, m.menuList)
            end
        end
    end

end

-- {{{ GamepadMenu
-- On the gamepad UI (WoW Forever), Blizzard's gamepad hooks for Menu frames
-- (MenuProxy.OnShow/OnClose) run in the context of whoever opened the menu. A
-- menu opened by Myslot taints the gamepad focus and binding state that way, and
-- Blizzard then blocks SetPreferredGamepadInteractTarget, blaming Myslot. Legacy
-- UIDropDownMenu lists register with the gamepad UI through a protected call
-- instead, so menus use those there, flattened to one level for the D-pad.
local GAMEPAD_MENU_INDENT = "    "

local function UseGamepadMenus()
    return GamepadFrameControlsManager() ~= nil
        and UIDropDownMenu_Initialize and ToggleDropDownMenu and UIDropDownMenu_AddButton
        and true or false
end

-- A closing list hides the controller cursor, and Blizzard does not hand it back
-- to a window that is already focused, so re-register the Myslot window that had
-- the controller when the list opened (and point the cursor at our list if a
-- rebuild reopened it). Only when nothing else holds the controller, e.g. a static
-- popup opened from a menu entry. Blizzard's windows (the Settings panel) are
-- left to Blizzard.
local menuFocusOwner

local function RefocusGamepadFrame()
    local manager = GamepadFrameControlsManager()
    local owner = menuFocusOwner
    if not (manager and owner and owner.MyslotIsGamepadRegistered) or InCombatLockdown() then
        return
    end
    if not (owner:MyslotIsGamepadRegistered() and owner:IsShown()) then
        return
    end
    if manager:GetActiveFrame() ~= owner or (SmartNavigation and SmartNavigation:IsShown()) then
        return
    end
    manager:FrameHidden(owner)
    manager:FrameShown(owner)

    local list = DropDownList1
    if list and list:IsShown() and list.dropdown == menuFrame and SmartNavigation then
        SmartNavigation:OnDropDownShown(list)
    end
end

-- Like Blizzard's menus, the open list gets its own "(A) Select  (B) Close"
-- legend underneath, replacing the legend of the window that opened it.
local menuLegend, menuLegendOwner

local function SetMenuLegendShown(shown)
    local owner = menuLegendOwner
    if shown then
        local manager = GamepadFrameControlsManager()
        owner = manager and manager:GetActiveFrame()
        menuLegendOwner = owner
        if DropDownList1 then
            menuLegend = menuLegend or CreateGamepadLegend(DropDownList1, CLOSE, "MyslotMenuFooter")
        end
    else
        menuLegendOwner = nil
    end
    if owner and owner.MyslotSetGamepadLegendShown then
        owner:MyslotSetGamepadLegendShown(not shown)
    end
    if menuLegend then
        if shown then
            menuLegend:ShowAndActivateBindings()
            if menuLegend.inputLegend then
                menuLegend.inputLegend:SetClampedToScreen(true)
            end
        else
            menuLegend:HideAndDeactivateBindings()
        end
    end
end

-- Wait for the list to finish hiding: Blizzard hides the cursor after this runs.
local function OnGamepadMenuHidden()
    SetMenuLegendShown(false)
    if C_Timer and C_Timer.After then
        C_Timer.After(0, RefocusGamepadFrame)
    else
        RefocusGamepadFrame()
    end
end

-- Closing the list from Myslot code while the cursor is on it would hide the
-- cursor in Myslot's context, tainting Blizzard's gamepad bindings (like hiding
-- the window, see f:Hide). Move the cursor back to the window that opened the
-- list through the protected HandlePanelOpen first, then close the list.
local function CloseGamepadMenu()
    local manager = GamepadFrameControlsManager()
    local owner = manager and manager:GetActiveFrame()
    if owner and SmartNavigation and not InCombatLockdown() then
        SmartNavigation:HandlePanelOpen(owner)
    end
    CloseDropDownMenus()
end

-- The gamepad's back button (B) closes the list through this handler. Lists of
-- other addons share the frame; leave those alone.
local function OnGamepadMenuBack(list)
    if list.dropdown ~= menuFrame then
        return false
    end
    CloseGamepadMenu()
    return true
end

-- Long lists (the import menu with CLEAR before import, up to 100 loadouts) would
-- run off the screen, and the legacy list does not scroll, so they are split into
-- pages of at most this many entries, plus Previous/Next entries. Keeps the list
-- within half the screen, so the room under or above its button fits it.
local GAMEPAD_MENU_PAGE_SIZE = 15

local function PaginateMenu(list)
    local pages, page = {}, {}
    for i, info in ipairs(list) do
        page[#page + 1] = info
        if #page >= GAMEPAD_MENU_PAGE_SIZE and list[i + 1] then
            -- Don't leave a section title at the bottom of a page.
            local carry
            if info.isTitle and #page > 1 then
                carry = table.remove(page)
            end
            pages[#pages + 1] = page
            page = { carry }
        end
    end
    pages[#pages + 1] = page
    return pages
end

local function ShowGamepadMenu(list, owner, page, focus)
    -- Entries close the list themselves (see CloseGamepadMenu) instead of letting
    -- UIDropDownMenu do it.
    for _, info in ipairs(list) do
        if info.func and not info.keepShownOnClick then
            local func = info.func
            info.keepShownOnClick = true
            info.func = function(...)
                func(...)
                CloseGamepadMenu()
            end
        end
    end

    local entries, focusIndex = list, nil
    if #list > GAMEPAD_MENU_PAGE_SIZE then
        local pages = PaginateMenu(list)
        page = math.min(math.max(page or 1, 1), #pages)
        entries = {}

        -- Rebuilt like the loadout menu's sort/filter entries: closed, then
        -- reopened a frame later, with the cursor back on the paging entry.
        local function PageEntry(text, to, which)
            return {
                text = ("%s (%d/%d)"):format(text, to, #pages),
                notCheckable = true,
                keepShownOnClick = true,
                func = function()
                    CloseGamepadMenu()
                    local function Reopen()
                        if type(owner) == "table" and owner.IsVisible and not owner:IsVisible() then
                            return
                        end
                        ShowGamepadMenu(list, owner, to, which)
                    end
                    if C_Timer and C_Timer.After then
                        C_Timer.After(0, Reopen)
                    else
                        Reopen()
                    end
                end,
            }
        end

        local prevIndex, nextIndex
        if page > 1 then
            entries[1] = PageEntry(PREVIOUS or "Previous", page - 1, "prev")
            prevIndex = 1
        end
        for _, info in ipairs(pages[page]) do
            entries[#entries + 1] = info
        end
        if page < #pages then
            entries[#entries + 1] = PageEntry(NEXT or "Next", page + 1, "next")
            nextIndex = #entries
        end
        if focus == "prev" then
            focusIndex = prevIndex or nextIndex
        elseif focus == "next" then
            focusIndex = nextIndex or prevIndex
        end
    end

    -- The Myslot window that has the controller now gets it back when the list
    -- closes (see RefocusGamepadFrame).
    local manager = GamepadFrameControlsManager()
    menuFocusOwner = manager and manager:GetActiveFrame()

    menuFrame.onHide = OnGamepadMenuHidden
    UIDropDownMenu_Initialize(menuFrame, function(_, level)
        for _, info in ipairs(entries) do
            UIDropDownMenu_AddButton(info, level)
        end
    end, "MENU")
    ToggleDropDownMenu(1, nil, menuFrame, owner or "cursor", 0, 0)
    local dropdown = DropDownList1
    if dropdown then
        dropdown.SmartNavigationCloseHandler = OnGamepadMenuBack

        -- SmartNavigation re-anchors lists about 220px beside the selected button
        -- (AnchorDropDown). Pin it under the button that opened it instead, or
        -- above it when there is no room below.
        if type(owner) == "table" and owner.GetBottom and dropdown:IsShown() then
            local bottom, height = owner:GetBottom(), dropdown:GetHeight()
            local scale = (owner:GetEffectiveScale() or 1) / (dropdown:GetEffectiveScale() or 1)
            dropdown:ClearAllPoints()
            if bottom and height and bottom * scale - height < 0 then
                dropdown:SetPoint("BOTTOMLEFT", owner, "TOPLEFT", 0, 0)
            else
                dropdown:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, 0)
            end
        end

        local target = focusIndex and _G["DropDownList1Button" .. focusIndex]
        if target and dropdown:IsShown() and SmartNavigation and not InCombatLockdown() then
            SmartNavigation:SetTargetButtonForFrame(dropdown, target)
        end

        if dropdown:IsShown() then
            SetMenuLegendShown(true)
        end
    end
end

-- EasyMenu-style entries (what CreateSettingMenu builds), with submenus inlined.
local function FlattenMenu(settings, list, indent)
    list = list or {}
    indent = indent or ""
    for _, m in ipairs(settings) do
        local info = {}
        for k, v in pairs(m) do
            info[k] = v
        end
        info.hasArrow, info.menuList = nil, nil
        info.text = indent .. (m.text or "")
        list[#list + 1] = info
        if m.menuList then
            FlattenMenu(m.menuList, list, indent .. GAMEPAD_MENU_INDENT)
        end
    end
    return list
end

-- Runs a Menu generator against a stand-in for the parts of the description API
-- Myslot's generators use, producing a flat UIDropDownMenu list.
local function RecordMenu(generator, owner)
    local list = {}

    local function Node(indent)
        local node = {}
        local function Add(info)
            info.text = indent .. (info.text or "")
            list[#list + 1] = info
            local child = Node(indent .. GAMEPAD_MENU_INDENT)
            function child:SetEnabled(enabled) info.disabled = not enabled end
            function child:SetShouldRespondIfSubmenu() end
            return child
        end
        local function Checked(isSelected)
            return function() return isSelected() and true or false end
        end

        function node:CreateTitle(text)
            return Add({ text = text, isTitle = true, notCheckable = true })
        end
        function node:CreateDivider()
            return Add({ text = "", isTitle = true, notCheckable = true })
        end
        function node:CreateButton(text, onClick)
            local info = { text = text, notCheckable = true }
            if onClick then
                info.func = function() onClick() end
            else
                info.isTitle = true
            end
            return Add(info)
        end
        function node:CreateCheckbox(text, isSelected, onSelect)
            return Add({ text = text, isNotRadio = true, checked = Checked(isSelected), func = function() onSelect() end })
        end
        function node:CreateRadio(text, isSelected, onSelect)
            return Add({ text = text, checked = Checked(isSelected), func = function() onSelect() end })
        end
        return node
    end

    generator(owner, Node(""))
    return list
end
-- }}}

-- Always use the modern Menu API (Blizzard_Menu ships on every flavor, 1.x ->
-- retail), so the import/export popups match the loadout dropdown's look, except
-- on the gamepad UI (see GamepadMenu).
local EasyMenu = function (settings, owner)
    if UseGamepadMenus() then
        ShowGamepadMenu(FlattenMenu(settings), owner)
        return
    end
    MenuUtil.CreateContextMenu(owner or UIParent, function(ownerRegion, rootDescription)
        DrawMenu(rootDescription, settings)
    end)
end

-- Default IGNORE options (set in the options panel) seed the import/export
-- dropdowns. kind is "import", "export" or "clear".
local ignoreDefaultTargets = {}

-- The defaults and "Allow CLEAR before import" live in the account-wide
-- MyslotAccountSettings unless a character opts into its own copy in
-- MyslotSettings (MyslotSettings.characterDefaults).
local function DeepCopy(v)
    if type(v) ~= "table" then
        return v
    end
    local t = {}
    for k, vv in pairs(v) do
        t[k] = DeepCopy(vv)
    end
    return t
end

-- Compares two values, counting an unset value as false.
local function LooseEqual(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then
        return (a or false) == (b or false)
    end
    for k, v in pairs(a) do
        if not LooseEqual(v, b[k]) then
            return false
        end
    end
    for k, v in pairs(b) do
        if a[k] == nil and not LooseEqual(nil, v) then
            return false
        end
    end
    return true
end

-- Compares the effective defaults, so a missing or empty kind matches one that
-- the defaults menu has filled with the built-in values. Never mutates its inputs.
local function DefaultIgnoreEqual(a, b)
    a, b = a or {}, b or {}
    local kinds = { import = true, export = true, clear = true }
    for k in pairs(a) do kinds[k] = true end
    for k in pairs(b) do kinds[k] = true end
    for kind in pairs(kinds) do
        local x, y = DeepCopy(a[kind] or {}), DeepCopy(b[kind] or {})
        local seed = kind == "export" and CreateExportMenu or CreateSettingMenu
        seed(x)
        seed(y)
        if not LooseEqual(x, y) then
            return false
        end
    end
    return true
end

local defaultSettingsReady = false

-- Runs once saved variables are loaded. The first character to load seeds the
-- account defaults with its own; any other character whose existing defaults
-- differ keeps using them until it turns "Character-specific defaults" off.
local function InitDefaultSettings()
    if defaultSettingsReady then
        return
    end
    defaultSettingsReady = true

    MyslotSettings = MyslotSettings or {}
    local char = MyslotSettings
    local configured = char.defaultIgnore ~= nil or char.allowclearonimport ~= nil

    if not MyslotAccountSettings then
        MyslotAccountSettings = {
            defaultIgnore = DeepCopy(char.defaultIgnore),
            allowclearonimport = char.allowclearonimport,
        }
    end

    if char.characterDefaults == nil then
        local account = MyslotAccountSettings
        char.characterDefaults = configured and not (
            DefaultIgnoreEqual(char.defaultIgnore, account.defaultIgnore)
            and (char.allowclearonimport and true or false) == (account.allowclearonimport and true or false)
        )
    end
end

function MySlot:IsCharacterDefaults()
    InitDefaultSettings()
    return MyslotSettings.characterDefaults and true or false
end

-- The table holding defaultIgnore and allowclearonimport for this character.
function MySlot:GetDefaultSettings()
    if self:IsCharacterDefaults() then
        return MyslotSettings
    end
    return MyslotAccountSettings
end

function MySlot:IsClearOnImportAllowed()
    return self:GetDefaultSettings().allowclearonimport and true or false
end

function MySlot:SetClearOnImportAllowed(allowed)
    self:GetDefaultSettings().allowclearonimport = allowed and true or false
end

-- Switches between account-wide and character-specific defaults and reseeds
-- the dropdowns from the newly active defaults.
function MySlot:SetCharacterDefaults(enabled)
    InitDefaultSettings()
    MyslotSettings.characterDefaults = enabled and true or false
    for kind, target in pairs(ignoreDefaultTargets) do
        if target.reset then
            target.reset()
        end
        self:ApplyIgnoreDefaults(kind)
    end
end

function MySlot:GetIgnoreDefaults(kind)
    local settings = self:GetDefaultSettings()
    settings.defaultIgnore = settings.defaultIgnore or {}
    settings.defaultIgnore[kind] = settings.defaultIgnore[kind] or {}
    return settings.defaultIgnore[kind]
end

-- Copies the saved defaults of kind into its dropdown's opt. When key (and
-- optionally subkey) is given, only that option is copied, so a change in the
-- defaults menu doesn't undo unrelated one-off selections in the dropdown.
function MySlot:ApplyIgnoreDefaults(kind, key, subkey)
    local target = ignoreDefaultTargets[kind]
    if not target then
        return
    end

    local dst = target.opt
    for k, v in pairs(self:GetIgnoreDefaults(kind)) do
        if key == nil or k == key then
            if type(v) == "table" then
                dst[k] = dst[k] or {}
                for kk, vv in pairs(v) do
                    if subkey == nil or kk == subkey then
                        dst[k][kk] = vv
                    end
                end
            else
                dst[k] = v
            end
        end
    end

    if target.onChanged then
        target.onChanged()
    end
end

-- Entries for the "CLEAR before Import" section. Pet Action Bar, Cooldown Manager,
-- Edit Mode, CVars and Chat Windows have no per-category clear here (pet isn't
-- supported yet; cooldown and chat are offered as explicit "Remove all" entries
-- below), so drop them by identity rather than by position to stay robust against
-- any future change to CreateSettingMenu's entry order.
local function CreateClearMenu(opt, onChanged)
    local menu = CreateSettingMenu(opt, onChanged)
    local excluded = {
        [PET .. " " .. ACTIONBARS_LABEL] = true,
        [L["Cooldown Manager"]] = true,
        [L["Edit Mode Layout"]] = true,
        [L["CVars"]] = true,
        [L["CVars (graphics, sound, hardware)"]] = true,
        [L["Chat Windows"]] = true,
    }
    for i = #menu, 1, -1 do
        if menu[i].text and excluded[menu[i].text] then
            table.remove(menu, i)
        end
    end

    -- Cooldown Manager "remove all" only makes sense on clients that have it.
    if MySlot:IsCooldownManagerSupported() then
        table.insert(menu, {
            text = L["Cooldown Manager"],
            notCheckable = false,
            isNotRadio = true,
            keepShownOnClick = true,
            func = function ()
                opt.removeCooldownManager = not opt.removeCooldownManager
                if onChanged then
                    onChanged("removeCooldownManager")
                end
            end,
            checked = function ()
                return opt.removeCooldownManager
            end,
        })
    end

    if MySlot:IsChatSupported() then
        table.insert(menu, {
            text = L["Chat Windows"],
            notCheckable = false,
            isNotRadio = true,
            keepShownOnClick = true,
            func = function ()
                opt.removeChat = not opt.removeChat
                if onChanged then
                    onChanged("removeChat")
                end
            end,
            checked = function ()
                return opt.removeChat
            end,
        })
    end

    return menu
end

-- Empties a dropdown's opt in place (menus keep a reference to it) and reseeds
-- it with seed's built-in defaults.
local function ResetOpt(opt, seed)
    for k in pairs(opt) do
        opt[k] = nil
    end
    seed(opt)
end

function MySlot:ShowIgnoreDefaultsMenu(kind, owner)
    local title = kind == "import" and L["%s during import"] or L["%s during export"]
    local settings = {
        {
            isTitle = true,
            text = (DEFAULT or "Default") .. ": " .. title:format("|cffff0000" .. L["IGNORE"] .. "|r"),
            notCheckable = true,
        }
    }
    local createMenu = kind == "export" and CreateExportMenu or CreateSettingMenu
    tAppendAll(settings, createMenu(self:GetIgnoreDefaults(kind), function(key, subkey)
        self:ApplyIgnoreDefaults(kind, key, subkey)
    end))

    if kind == "export" then
        tAppendAll(settings, CreateExportInfoMenu(self:GetIgnoreDefaults(kind), function(key)
            self:ApplyIgnoreDefaults(kind, key)
        end))
    end

    if kind == "import" and MySlot:IsClearOnImportAllowed() then
        table.insert(settings, {
            isTitle = true,
            text = (DEFAULT or "Default") .. ": " .. L["%s before import"]:format("|cffff0000" .. L["CLEAR"] .. "|r"),
            notCheckable = true,
        })
        tAppendAll(settings, CreateClearMenu(self:GetIgnoreDefaults("clear"), function(key, subkey)
            self:ApplyIgnoreDefaults("clear", key, subkey)
        end))
    end

    EasyMenu(settings, owner)
end

-- import
do

    local actionOpt = {}
    local clearOpt  = {}
    local forceImport = false

    -- The backup must cover everything about to be cleared, even categories
    -- the import itself ignores, or those clears could not be undone.
    local function BackupOpt()
        local opt = {}
        for k, v in pairs(actionOpt) do
            if type(v) == "table" then
                opt[k] = {}
                for kk, vv in pairs(v) do
                    opt[k][kk] = vv
                end
            else
                opt[k] = v
            end
        end

        if not MySlot:IsClearOnImportAllowed() then
            return opt
        end

        for _, key in ipairs({ "ignoreMacros", "ignoreActionBars", "ignoreBindings" }) do
            for kk, vv in pairs(clearOpt[key] or {}) do
                if vv then
                    opt[key] = opt[key] or {}
                    opt[key][kk] = false
                    if key == "ignoreBindings" then
                        opt.ignoreBinding = nil
                    end
                end
            end
        end
        if clearOpt.removeCooldownManager then
            opt.ignoreCooldownManager = false
        end
        if clearOpt.removeChat then
            opt.ignoreChat = false
        end
        if clearOpt.ignoreClickBindings then
            opt.ignoreClickBindings = false
        end

        -- Action slots and click bindings reference macros through msg.macro, so
        -- the backup needs the macro definitions to restore them.
        local refsMacros = clearOpt.ignoreClickBindings
        for _, vv in pairs(clearOpt.ignoreActionBars or {}) do
            refsMacros = refsMacros or vv
        end
        if refsMacros then
            opt.ignoreMacros = opt.ignoreMacros or {}
            opt.ignoreMacros["ACCOUNT"] = false
            opt.ignoreMacros["CHARACTOR"] = false
        end
        return opt
    end

    local b = CreateFrame("Button", nil, f, "GameMenuButtonTemplate")
    b:SetWidth(125)
    b:SetHeight(25)
    b:SetPoint("BOTTOMLEFT", 200, 15)
    b:SetText(L["Import"])
    b:SetScript("OnClick", function()
        local text = exportEditbox:GetText()
        local msg = MySlot:Import(text, {
            force = forceImport,
        })

        if not msg then
            return
        end

        -- The profile's talents are not restored by the import (that is what the
        -- "Apply talents" button is for), so warn when the action bars about to
        -- be restored were built for a different build than the one in use.
        local warning
        if MySlot:IsTalentStringSupported() then
            InvalidateCurrentTalent()
            local profileTalent = MySlot:ParseTalentString(text)
            local myTalent = CurrentTalentString()
            if profileTalent and myTalent and not MySlot:IsSameTalentString(profileTalent, myTalent) then
                warning = L["The talents of this profile are different from your current talents."]
            end
        end

        if warning then
            MySlot:Print(warning)
        end

        if RefreshTalentBar then
            RefreshTalentBar()
        end

        Dialogs["MYSLOT_MSGBOX"].text = warning
            and (L["Are you SURE you want to import?"] .. "\n\n" .. RED_FONT_COLOR:WrapTextInColorCode(warning))
            or L["Are you SURE you want to import?"]

        Dialogs["MYSLOT_MSGBOX"].OnAccept = function()
            MySlot:HidePopup("MYSLOT_MSGBOX")

            -- The dialog may have been accepted after combat started.
            if InCombatLockdown() then
                MySlot:Print(L["You can't import while in combat"])
                return
            end

            MySlot:Print(L["Starting backup..."])
            -- Chat can't be read everywhere (e.g. in dungeons), so a profile that
            -- doesn't change it must not fail over it.
            local clearsChat = clearOpt.removeChat and MySlot:IsClearOnImportAllowed()
            local changesChat = MySlot:IsChatSupported()
                and (clearsChat or (actionOpt.ignoreChat == false and not MySlot:IsEmptyChat(msg.chat)))
            local changesEditMode = actionOpt.ignoreEditMode == false and msg.editMode ~= nil
                and MySlot:IsEditModeSupported() and MySlot:CanReadEditModeLayout(msg.editMode)
            local backupOpt = BackupOpt()
            backupOpt.backupCVars = msg.cvar
            backupOpt.backupEditMode = changesEditMode
            backupOpt.ignoreChat = not changesChat
            backupOpt.backupChat = changesChat
            backupOpt.allowEmpty = true
            local backup = MySlot:Export(backupOpt)

            if not backup then
                MySlot:Print(L["Backup failed"])

                if not forceImport or MySlot:GetCVarKinds(actionOpt) or changesChat or changesEditMode then
                    return
                end
            end

            if backup then
                table.insert(MyslotExports["backups"], { value = backup, time = time() })
                while #MyslotExports["backups"] > IMPORT_BACKUP_COUNT do
                    table.remove(MyslotExports["backups"], 1)
                end
            end

            -- Saved CLEAR defaults must not wipe anything once the user has
            -- turned "Allow CLEAR before import" off.
            if MySlot:IsClearOnImportAllowed() then
                MySlot:Clear("MACRO", clearOpt.ignoreMacros)
                MySlot:Clear("ACTION", clearOpt.ignoreActionBars)
                if clearOpt.ignoreBindings.KEYBOARD or clearOpt.ignoreBindings.GAMEPAD then
                    MySlot:Clear("BINDING", clearOpt.ignoreBindings)
                end
                if clearOpt.removeCooldownManager then
                    MySlot:Clear("COOLDOWNMANAGER")
                end
                if clearOpt.removeChat then
                    MySlot:Clear("CHAT")
                end
                if clearOpt.ignoreClickBindings then
                    MySlot:Clear("CLICKBINDING")
                end
            end

            ShowImportProgress()
            MySlot:RunAsync(function()
                MySlot:RecoverData(msg, {
                    actionOpt = actionOpt,
                    clearOpt = clearOpt,
                })
            end, SetImportProgress, HideImportProgress)
        end
        MySlot:ShowPopup("MYSLOT_MSGBOX")
    end)

    local ba = CreateFrame("Button", nil, f, "GameMenuButtonTemplate")
    ba:SetWidth(25)
    ba:SetHeight(25)
    ba:SetPoint("LEFT", b, "RIGHT", 0, 0)
    ba:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    do
        local icon = ba:CreateTexture(nil, 'ARTWORK')
        icon:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
        icon:SetPoint('CENTER', 1, 0)
        icon:SetSize(16, 16)
    end

    -- Built on every open (not once at load) so the entries track current
    -- client support, e.g. Blizzard_CooldownViewer loading after this file.
    local function BuildMenu()
        local settings = {
            {
                isTitle = true,
                text = L["%s during import"]:format("|cffff0000" .. L["IGNORE"] .. "|r"),
                notCheckable = true,
            }
        }

        tAppendAll(settings, CreateSettingMenu(actionOpt))

        if MySlot:IsClearOnImportAllowed() then
            table.insert(settings, {
                isTitle = true,
                text = L["%s before import"]:format("|cffff0000" .. L["CLEAR"] .. "|r"),
                notCheckable = true,
            })
            tAppendAll(settings, CreateClearMenu(clearOpt))
        end

        tAppendAll(settings, {
            {
                isTitle = true,
                text = OTHER,
                notCheckable = true,
            },
            {
                text = L["Force Import"],
                isNotRadio = true,
                keepShownOnClick = true,
                checked = function()
                    return forceImport
                end,
                func = function()
                    forceImport = not forceImport
                end
            }
        })
        return settings
    end

    -- Seed the option tables with their defaults before anything reads them.
    CreateSettingMenu(actionOpt)
    CreateClearMenu(clearOpt)
    ignoreDefaultTargets.import = { opt = actionOpt, reset = function()
        ResetOpt(actionOpt, CreateSettingMenu)
    end }
    ignoreDefaultTargets.clear = { opt = clearOpt, reset = function()
        ResetOpt(clearOpt, CreateClearMenu)
    end }

    ba:SetScript("OnClick", function(self, button)
        EasyMenu(BuildMenu(), self);
    end)
end

local infolabel


-- export
do
    local actionOpt = {}

    local b = CreateFrame("Button", nil, f, "GameMenuButtonTemplate")
    b:SetWidth(125)
    b:SetHeight(25)
    b:SetPoint("BOTTOMLEFT", 40, 15)
    b:SetText(L["Export"])

    local function UpdateExportButtonState()
        if AllSettingMenuIgnored(actionOpt) then
            b:Disable()
        else
            b:Enable()
        end
    end

    local settings

    b:SetScript("OnClick", function()
        local s = MySlot:Export(actionOpt)
        local ignored = CheckedMenuNames(settings)
        if #ignored > 0 and not InCombatLockdown() then
            MySlot:Print(L["Ignored in this export: %s"]:format(table.concat(ignored, ", ")))
        end
        if not s then return end
        exportEditbox:SetText(s)
        infolabel.ShowUnsaved()
    end)

    local ba = CreateFrame("Button", nil, f, "GameMenuButtonTemplate")
    ba:SetWidth(25)
    ba:SetHeight(25)
    ba:SetPoint("LEFT", b, "RIGHT", 0, 0)
    ba:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    do
        local icon = ba:CreateTexture(nil, 'ARTWORK')
        icon:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
        icon:SetPoint('CENTER', 1, 0)
        icon:SetSize(16, 16)
    end

    settings = {
        {
            isTitle = true,
            text = L["%s during export"]:format("|cffff0000" .. L["IGNORE"] .. "|r"),
            notCheckable = true,
        }
    }

    tAppendAll(settings, CreateExportMenu(actionOpt, UpdateExportButtonState))
    tAppendAll(settings, CreateExportInfoMenu(actionOpt))
    ignoreDefaultTargets.export = { opt = actionOpt, onChanged = UpdateExportButtonState, reset = function()
        ResetOpt(actionOpt, CreateExportMenu)
    end }

    UpdateExportButtonState()

    ba:SetScript("OnClick", function(self, button)
        EasyMenu(settings, self);
    end)
end

RegEvent("ADDON_LOADED", function()
    MySlot:ApplyIgnoreDefaults("import")
    MySlot:ApplyIgnoreDefaults("export")
    MySlot:ApplyIgnoreDefaults("clear")

    do
        local t = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate" or nil)
        t:SetWidth(600)
        t:SetHeight(455)
        t:SetPoint("TOPLEFT", f, 25, -75)
        t:SetBackdrop({
            bgFile = "Interface/Tooltips/UI-Tooltip-Background",
            edgeFile = "Interface/Tooltips/UI-Tooltip-Border",
            tile = true,
            tileEdge = true,
            tileSize = 16,
            edgeSize = 16,
            insets = { left = -2, right = -2, top = -2, bottom = -2 },
        })
        t:SetBackdropColor(0, 0, 0, 0)

        local s = CreateFrame("ScrollFrame", nil, t, "UIPanelScrollFrameTemplate")
        s:SetWidth(560)
        s:SetHeight(440)
        s:SetPoint("TOPLEFT", 10, -10)


        local edit = CreateFrame("EditBox", nil, s)
        s.cursorOffset = 0
        edit:SetWidth(550)
        s:SetScrollChild(edit)
        edit:SetAutoFocus(false)
        edit:EnableMouse(true)
        edit:SetMaxLetters(99999999)
        edit:SetMultiLine(true)
        edit:SetFontObject(GameTooltipText)
        edit:SetScript("OnEscapePressed", edit.ClearFocus)
        edit:SetScript("OnMouseUp", function()
            edit:HighlightText(0, -1)
        end)

        -- edit:SetScript("OnTextChanged", function()
        --     infolabel:SetText(L["Unsaved"])
        -- end)
        edit:SetScript("OnTextSet", function()
            edit.savedtxt = edit:GetText()
            infolabel:SetText("")
        end)
        edit:SetScript("OnChar", function(self, c)
            infolabel.ShowUnsaved()
        end)

        t:SetScript("OnMouseDown", function()
            edit:SetFocus()
        end)

        -- Also fires for SetText (export, loadout pick, backup restore) and for
        -- pasted text, so the talent row always matches the profile on screen.
        edit:SetScript("OnTextChanged", function()
            if RefreshTalentBar then
                RefreshTalentBar()
            end
        end)

        exportEditbox = edit
    end

    -- {{{ Talent string row (issue #129)
    -- Exports carry the talent loadout string in a "# Talents: ..." header, so
    -- surface it in its own single line box that is easy to select and copy,
    -- flag when it does not describe the build currently in use, and offer to
    -- switch to it. WoW Forever can only show a loadout string, so there the row
    -- just offers that. Classic flavors have none and get no row at all.
    local viewOnly = MySlot:IsTalentViewSupported()
    if viewOnly or MySlot:IsTalentStringSupported() then
        local label = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        label:SetPoint("TOPLEFT", f, 25, -543)
        label:SetText(TALENTS .. ":")

        -- Only shown while the profile's talents differ from the player's and
        -- can be applied. When they can't, the status text says why instead.
        local apply = CreateFrame("Button", nil, f, "GameMenuButtonTemplate")
        apply:SetSize(110, 22)
        apply:SetPoint("RIGHT", f, "TOPRIGHT", -25, -550)
        apply:SetText(L["Apply talents"])
        apply:Hide()

        local view
        if viewOnly then
            view = CreateFrame("Button", nil, f, "GameMenuButtonTemplate")
            view:SetSize(130, 22)
            view:SetPoint("RIGHT", f, "TOPRIGHT", -25, -550)
            view:SetText(L["View talents"])
            view:SetScript("OnClick", function()
                local link, detail = MySlot:GetTalentLink(exportEditbox and exportEditbox:GetText())
                if not link then
                    MySlot:Print(detail)
                    return
                end
                MySlot:Print(L["Click to view this profile's talents: %s"]:format(link))
                if detail then
                    MySlot:Print(ORANGE_FONT_COLOR:WrapTextInColorCode(L["These talents were saved from an older talent tree. Check them before applying."]))
                end
            end)
            view:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                GameTooltip:AddLine(L["View talents"])
                GameTooltip:AddLine(L["Prints a link in chat. Click it to see this profile's talents in the talent window. Your own talents don't change."], 1, 1, 1, true)
                GameTooltip:Show()
            end)
            view:SetScript("OnLeave", function()
                GameTooltip:Hide()
            end)
        end

        -- Sized to its text, so the box takes whatever room is left.
        local status = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        status:SetJustifyH("RIGHT")
        status:SetWordWrap(false)

        -- Font strings take no mouse input; this carries the status tooltip.
        local statusHover = CreateFrame("Frame", nil, f)
        statusHover:SetAllPoints(status)
        statusHover:SetScript("OnEnter", function(self)
            if not self.reason then
                return
            end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(status:GetText())
            GameTooltip:AddLine(self.reason, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        statusHover:SetScript("OnLeave", function()
            GameTooltip:Hide()
        end)

        local box = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
        box:SetHeight(20)
        box:SetPoint("LEFT", label, "RIGHT", 14, 0)
        box:SetPoint("RIGHT", status, "LEFT", -10, 0)
        box:SetAutoFocus(false)
        box:SetMaxLetters(0)
        box:SetScript("OnEscapePressed", box.ClearFocus)
        box:SetScript("OnEnterPressed", box.ClearFocus)
        -- Select everything on click so the string is one Ctrl+C away.
        box:SetScript("OnEditFocusGained", function(self)
            self:HighlightText()
        end)
        box:SetScript("OnMouseUp", function(self)
            self:HighlightText()
        end)

        local placeholder = box:CreateFontString(nil, "ARTWORK", "GameFontDisable")
        placeholder:SetPoint("LEFT", box, "LEFT", 6, 0)
        placeholder:SetPoint("RIGHT", box, "RIGHT", -6, 0)
        placeholder:SetJustifyH("LEFT")
        placeholder:SetWordWrap(false)
        placeholder:SetText(L["No talent string in this profile"])

        box:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(TALENTS)
            if not viewOnly then
                GameTooltip:AddLine(L["Copy this string and import it in the talent window"], 1, 1, 1, true)
            end
            GameTooltip:Show()
        end)
        box:SetScript("OnLeave", function()
            GameTooltip:Hide()
        end)

        -- The box only ever mirrors the profile, so undo any typing in it.
        box:SetScript("OnEditFocusLost", function()
            RefreshTalentBar()
        end)

        -- Short status label for why a string can't be applied (see
        -- MySlot:CheckTalentString); the full reason is in its tooltip.
        local BLOCKED_STATUS = {
            format = L["Talents out of date"],
            spec = L["Talents for another spec"],
        }

        RefreshTalentBar = function()
            local profileTalent = exportEditbox and MySlot:ParseTalentString(exportEditbox:GetText())

            box:SetText(profileTalent or "")
            box:SetCursorPosition(0)
            placeholder:SetShown(not profileTalent)

            if viewOnly then
                view:SetShown(profileTalent ~= nil)
                -- The box ends at the (empty) status text.
                status:ClearAllPoints()
                if profileTalent then
                    status:SetPoint("RIGHT", view, "LEFT", 0, 0)
                else
                    status:SetPoint("RIGHT", f, "TOPRIGHT", -25, -550)
                end
                return
            end

            local myTalent = profileTalent and CurrentTalentString()
            local differ = myTalent and not MySlot:IsSameTalentString(profileTalent, myTalent)

            local canApply, why, reason = true, nil, nil
            if differ and not apply.applying then
                canApply, why, reason = MySlot:CheckTalentString(profileTalent)
            end

            if not myTalent then
                status:SetText("")
            elseif not differ then
                status:SetText(GREEN_FONT_COLOR:WrapTextInColorCode(L["Talents match"]))
            elseif canApply and reason == "outdated" then
                -- Loadable, but saved from an older talent tree.
                status:SetText(ORANGE_FONT_COLOR:WrapTextInColorCode(L["Talents out of date"]))
                why = why .. "\n\n" .. L["'Apply talents' can still load it, but talents have changed since it was saved. Check the loadout in the talent window before you click 'Apply Changes'."]
            elseif canApply then
                status:SetText(RED_FONT_COLOR:WrapTextInColorCode(L["Talents differ"]))
            else
                status:SetText(ORANGE_FONT_COLOR:WrapTextInColorCode(BLOCKED_STATUS[reason] or L["Talents differ"]))
            end

            statusHover.reason = why
            statusHover:EnableMouse(statusHover.reason ~= nil)

            -- Keep the button up while applying, it shows the progress.
            apply:SetShown(apply.applying or (differ and canApply) or false)

            -- The status text sits left of the button while that is shown.
            status:ClearAllPoints()
            if apply:IsShown() then
                status:SetPoint("RIGHT", apply, "LEFT", -8, 0)
            else
                status:SetPoint("RIGHT", f, "TOPRIGHT", -25, -550)
            end
        end

        local function SetApplying(applying)
            apply.applying = applying
            apply:SetEnabled(not applying)
            apply:SetText(applying and L["Applying..."] or L["Apply talents"])
        end

        apply:SetScript("OnClick", function()
            local talent = exportEditbox and MySlot:ParseTalentString(exportEditbox:GetText())
            local _, _, reason = MySlot:CheckTalentString(talent)

            -- Set first: the callback may already run before Apply returns.
            SetApplying(true)
            local started, err = MySlot:ApplyTalentString(talent, function(ok, doneErr)
                SetApplying(false)
                if ok then
                    MySlot:Print(L["Talent loadout 'Myslot' is ready. Open the talent window, pick 'Myslot' in the loadout list and click 'Apply Changes'."])
                    if reason == "outdated" then
                        MySlot:Print(ORANGE_FONT_COLOR:WrapTextInColorCode(L["These talents were saved from an older talent tree. Check them before applying."]))
                    end
                else
                    MySlot:Print(L["Failed to apply talents"] .. (doneErr and doneErr ~= "" and (": " .. doneErr) or ""))
                end
                InvalidateCurrentTalent()
                RefreshTalentBar()
            end)

            if not started then
                SetApplying(false)
                MySlot:Print(L["Failed to apply talents"] .. (err and err ~= "" and (": " .. err) or ""))
            end
        end)

        apply:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(L["Apply talents"])
            GameTooltip:AddLine(L["Save this profile's talents as the talent loadout 'Myslot', replacing the previous one. Then pick it in the loadout list of the talent window and click 'Apply Changes' to use it."], 1, 1, 1, true)
            GameTooltip:Show()
        end)
        apply:SetScript("OnLeave", function()
            GameTooltip:Hide()
        end)

        -- Talents can change while the window is closed (respec, loadout swap).
        f:HookScript("OnShow", function()
            InvalidateCurrentTalent()
            RefreshTalentBar()
        end)

        -- Or while it is open, e.g. by clicking "Apply Changes" in the talent
        -- window for a loadout opened with the Apply talents button.
        RegEvent("TRAIT_CONFIG_UPDATED", function()
            if f:IsShown() then
                InvalidateCurrentTalent()
                RefreshTalentBar()
            end
        end)

        RefreshTalentBar()
    end
    -- }}}


    do
        -- Gold "binding button" look (UIMenuButtonStretchTemplate, the same family
        -- as the keybinding selector). The menu itself is opened via
        -- MenuUtil.CreateContextMenu on click, so its border matches the
        -- import/export popups exactly.
        local t = CreateFrame("Button", nil, f, "UIMenuButtonStretchTemplate")
        t:SetPoint("TOPLEFT", f, 25, -45)
        t:SetSize(240, 26)

        -- Scroll icon on the left, downward dropdown arrow on the right.
        do
            local icon = t:CreateTexture(nil, "OVERLAY")
            icon:SetTexture("Interface\\Icons\\inv_scroll_03")
            icon:SetSize(18, 18)
            icon:SetPoint("LEFT", t, "LEFT", 6, 0)

            local arrow = t:CreateTexture(nil, "OVERLAY")
            arrow:SetPoint("RIGHT", t, "RIGHT", -6, 0)
            local atlas
            for _, name in ipairs({ "common-dropdown-classic-a-buttonDown", "common-dropdown-a-buttonDown" }) do
                if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) then
                    atlas = name
                    break
                end
            end
            if atlas then
                arrow:SetAtlas(atlas)
                arrow:SetSize(16, 16)
            else
                -- Rotate the right-pointing expand arrow to point down.
                arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
                arrow:SetSize(16, 16)
                arrow:SetRotation(-math.pi / 2)
            end
        end

        -- This template ships no text region, so add a left-aligned label of our
        -- own, sitting between the scroll icon and the arrow.
        local label = t:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        label:SetPoint("LEFT", t, "LEFT", 28, 0)
        label:SetPoint("RIGHT", t, "RIGHT", -22, 0)
        label:SetJustifyH("LEFT")
        label:SetWordWrap(false)

        -- Drives the gold button's label (selected loadout name). When nothing is
        -- selected, show a greyed placeholder instead of an empty bar.
        local function setButtonText(s)
            if s and s ~= "" then
                label:SetText(s)
                label:SetTextColor(1, 0.82, 0)
            else
                label:SetText(L["Select a profile"])
                label:SetTextColor(0.5, 0.5, 0.5)
            end
        end
        do
            local tt = t:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            tt:SetPoint("BOTTOMLEFT", t, "TOPLEFT", 20, 0)

            tt.ShowUnsaved = function()
                tt:SetText(YELLOW_FONT_COLOR:WrapTextInColorCode(L["Unsaved"]))
            end

            infolabel = tt
        end

        if not MyslotExports then
            MyslotExports = {}
        end
        if not MyslotExports["exports"] then
            MyslotExports["exports"] = {}
        end
        if not MyslotExports["backups"] then
            MyslotExports["backups"] = {}
        end
        local exports = MyslotExports["exports"]
        local backups = MyslotExports["backups"]

        -- Currently selected loadout, identified by its storage index in
        -- `exports`. The modern dropdown has no built-in selection model for our
        -- index-as-identity scheme, so we track it ourselves and drive the text.
        local selectedIdx
        local updateShareButton -- defined with the share button below

        local function setSelected(idx)
            selectedIdx = idx
            setButtonText(idx and exports[idx] and exports[idx].name or "")
            if updateShareButton then
                updateShareButton()
            end
        end

        local function selectLoadout(idx)
            setSelected(idx)
            local v = exports[idx] and exports[idx].value or ""
            exportEditbox:SetText(v)
        end

        -- Nothing is selected on load, so show the greyed placeholder immediately.
        setSelected(nil)

        local create = function(name)
            if #exports >= MAX_PROFILES_COUNT then
                MySlot:Print(L["Too many profiles. Delete one before creating a new one."])
                return
            end

            local txt = {
                name = name,
                class = select(2, UnitClass("player")),
            }
            table.insert(exports, txt)

            return true
        end

        local save = function(force)
            local c = selectedIdx
            local v = exportEditbox:GetText()
            if not force and v == "" then
                return
            end
            if (not c) or (not exports[c]) then
                local n = date()
                if not create(n) then
                    return
                end
                c = #exports
                setSelected(c)
            end

            exports[c].value = v
            infolabel:SetText("")
            if updateShareButton then
                updateShareButton()
            end
        end

        -- Localized, class-colored label for a class group header. token may be
        -- false/nil for the legacy/unknown group.
        local function classHeaderText(token)
            if not token then
                return OTHER
            end
            local name = (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[token]) or token
            local color = RAID_CLASS_COLORS and RAID_CLASS_COLORS[token]
            if color then
                if color.WrapTextInColorCode then
                    return color:WrapTextInColorCode(name)
                elseif color.colorStr then
                    return "|c" .. color.colorStr .. name .. "|r"
                end
            end
            return name
        end

        local SORT_MODES = {
            { value = "date", text = L["By date"] },
            { value = "name", text = L["By name"] },
            { value = "class", text = L["By class"] },
        }

        -- Inline icon prefix so menu items carry the scroll icons the original
        -- UIDropDownMenu put in the check slot (inv_scroll_03 for loadouts,
        -- inv_scroll_04 for the pre-import backup).
        local function withIcon(texture, text)
            return ("|T%s:16:16|t %s"):format(texture, text)
        end

        -- Forward declaration: the generator's responders reopen the menu, but
        -- opening needs the finished generator.
        local openMenu

        -- MenuResponse.Refresh only re-runs the initializers of the frames that
        -- are already built, so it can update a checkbox tick but never adds,
        -- removes or reorders entries. Changing the sort mode or the class
        -- filter has to rebuild the description through the generator, i.e.
        -- close and reopen the dropdown. The reopen is deferred by a frame
        -- because the menu is still being torn down while the responder runs.
        local function rebuildMenu()
            if C_Timer and C_Timer.After then
                C_Timer.After(0, function()
                    openMenu()
                end)
            else
                openMenu()
            end
            return MenuResponse.CloseAll
        end

        -- Rebuilt every time the dropdown opens.
        local function generator(_, root)
            root:CreateCheckbox(L["Only my class"], function()
                return MyslotSettings and MyslotSettings.loadoutFilterClass and true or false
            end, function()
                MyslotSettings.loadoutFilterClass = not (MyslotSettings.loadoutFilterClass and true or false)
                return rebuildMenu()
            end)

            local sortSub = root:CreateButton(L["Sort by"])
            for _, mode in ipairs(SORT_MODES) do
                local value = mode.value
                sortSub:CreateRadio(mode.text, function()
                    return ((MyslotSettings and MyslotSettings.loadoutSort) or "date") == value
                end, function()
                    MyslotSettings.loadoutSort = value
                    return rebuildMenu()
                end)
            end

            root:CreateDivider()

            local backupIcon = "Interface\\Icons\\inv_scroll_04"
            local function restoreBackup(val)
                if val then
                    exportEditbox:SetText(val)
                    infolabel:SetText("")
                    setSelected(nil)
                    setButtonText(L["Before Last Import"])
                end
            end

            if #backups == 0 then
                -- Nothing backed up yet: show the entry greyed/disabled.
                local none = root:CreateButton(withIcon(backupIcon, L["Before Last Import"]))
                none:SetEnabled(false)
            else
                -- Clicking "Before Last Import" restores the newest backup by
                -- default; the submenu arrow lists all recent backups (newest
                -- first) so an older snapshot can be picked instead.
                local newest = backups[#backups]
                local newestVal = type(newest) == "table" and newest.value or newest
                local backupSub = root:CreateButton(
                    withIcon(backupIcon, L["Before Last Import"]),
                    function()
                        restoreBackup(newestVal)
                    end)
                backupSub:SetShouldRespondIfSubmenu(true)
                for i = #backups, 1, -1 do
                    local b = backups[i]
                    local val = type(b) == "table" and b.value or b
                    local when = type(b) == "table" and b.time
                    local lbl = when and date("%Y-%m-%d %H:%M", when)
                        or (L["Backup"] .. " " .. tostring(#backups - i + 1))
                    backupSub:CreateButton(lbl, function()
                        restoreBackup(val)
                    end)
                end
            end

            local sort = (MyslotSettings and MyslotSettings.loadoutSort) or "date"
            local filterClass = MyslotSettings and MyslotSettings.loadoutFilterClass or false
            local myClass = select(2, UnitClass("player"))
            local rows = MySlot:OrderLoadouts(exports, sort, filterClass, myClass)

            for _, dispRow in ipairs(rows) do
                if dispRow.header ~= nil then
                    root:CreateTitle(classHeaderText(dispRow.header))
                else
                    local idx = dispRow.index
                    root:CreateButton(withIcon("Interface\\Icons\\inv_scroll_03", exports[idx].name), function()
                        selectLoadout(idx)
                    end)
                end
            end
        end

        openMenu = function()
            -- Don't resurrect the dropdown for a window that was closed between
            -- the responder running and the deferred reopen.
            if not t:IsVisible() then
                return
            end
            if UseGamepadMenus() then
                ShowGamepadMenu(RecordMenu(generator, t), t)
                return
            end
            -- Pin the menu directly below the button (left-aligned), like the
            -- keybinding dropdown, instead of cursor-anchoring it.
            ---@type RootMenuDescriptionProxy
            local description = MenuUtil.CreateRootMenuDescription(MenuVariants.GetDefaultMenuMixin())
            description:SetMinimumWidth(t:GetWidth())
            Menu.PopulateDescription(generator, t, description)
            -- Match Blizzard's DropdownButton default anchor (TOPLEFT -> BOTTOMLEFT,
            -- flush, left-aligned), as used by the system/settings menu dropdowns.
            local anchor = AnchorUtil.CreateAnchor("TOPLEFT", t, "BOTTOMLEFT", 0, 0)
            Menu.GetManager():OpenMenu(t, description, anchor)
        end

        t:SetScript("OnClick", function()
            openMenu()
        end)

        local popctx = {}

        Dialogs["MYSLOT_EXPORT_TITLE"].OnShow = function(self)
            local c = popctx.current
            local editBox = self:GetEditBox()
            if c and exports[c] then
                editBox:SetText(exports[c].name or "")
            end
            editBox:SetFocus()
        end


        Dialogs["MYSLOT_EXPORT_TITLE"].OnAccept = function(self)
            local c = popctx.current
            local editBox = self:GetEditBox()
            -- if c then rename
            if c and exports[c] then
                local n = editBox:GetText()
                if n ~= "" then
                    exports[c].name = n
                    if selectedIdx == c then
                        setButtonText(n)
                    end
                end
                return
            end

            if create(editBox:GetText()) then
                selectLoadout(#exports)
            end
        end

        do
            local b = CreateFrame("Button", nil, f, "GameMenuButtonTemplate")
            b:SetWidth(70)
            b:SetHeight(25)
            b:SetPoint("TOPLEFT", t, 280, 0)
            b:SetText(NEW)
            b:SetScript("OnClick", function()
                popctx.current = nil
                MySlot:ShowPopup("MYSLOT_EXPORT_TITLE")
            end)
        end

        do
            local b = CreateFrame("Button", nil, f, "GameMenuButtonTemplate")
            b:SetWidth(70)
            b:SetHeight(25)
            b:SetPoint("TOPLEFT", t, 355, 0)
            b:SetText(SAVE)
            b:SetScript("OnClick", function() save(true) end)
        end

        do
            local b = CreateFrame("Button", nil, f, "GameMenuButtonTemplate")
            b:SetWidth(70)
            b:SetHeight(25)
            b:SetPoint("TOPLEFT", t, 430, 0)
            b:SetText(DELETE)
            b:SetScript("OnClick", function()
                local c = selectedIdx

                if c then
                    Dialogs["MYSLOT_CONFIRM_DELETE"].OnAccept = function()
                        MySlot:HidePopup("MYSLOT_CONFIRM_DELETE")
                        table.remove(exports, c)

                        if #exports == 0 then
                            setSelected(nil)
                            exportEditbox:SetText("")
                        else
                            selectLoadout(#exports)
                        end
                    end
                    MySlot:ShowPopup("MYSLOT_CONFIRM_DELETE", exports[c].name)
                end
            end)
        end

        do
            local b = CreateFrame("Button", nil, f, "GameMenuButtonTemplate")
            b:SetWidth(70)
            b:SetHeight(25)
            b:SetPoint("TOPLEFT", t, 505, 0)
            b:SetText(L["Rename"])
            b:SetScript("OnClick", function()
                local c = selectedIdx

                if c and exports[c] then
                    popctx.current = c
                    MySlot:ShowPopup("MYSLOT_EXPORT_TITLE")
                end
            end)
        end

        -- Link the selected saved profile in chat (see share.lua). Only the saved
        -- version can be shared, so the button is greyed out while nothing
        -- saved is selected or the text box has unsaved changes.
        do
            local chatIcon = "Interface\\ChatFrame\\UI-ChatIcon-Chat-Up"
            local b = CreateFrame("Button", nil, f)
            b:SetSize(24, 24)
            b:SetPoint("LEFT", t, "RIGHT", 8, 0)
            b:SetNormalTexture(chatIcon)
            b:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIcon-Chat-Down")
            b:SetDisabledTexture(chatIcon)
            b:GetDisabledTexture():SetDesaturated(true)
            b:GetDisabledTexture():SetAlpha(0.5)
            b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
            if b.SetMotionScriptsWhileDisabled then
                b:SetMotionScriptsWhileDisabled(true)
            end

            -- Why the selected profile can't be shared right now, or nil.
            local function blockedReason()
                local c = selectedIdx
                if not (c and exports[c]) then
                    return L["Select a saved profile to share it."]
                end
                local v = exports[c].value
                if not v or v == "" then
                    return L["Save the profile before sharing it."]
                end
                if exportEditbox:GetText() ~= v then
                    return L["Save your changes before sharing. Only saved profiles can be shared."]
                end
            end

            updateShareButton = function()
                b:SetEnabled(blockedReason() == nil)
            end
            exportEditbox:HookScript("OnTextChanged", updateShareButton)
            updateShareButton()

            b:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                GameTooltip:SetText(L["Link in chat"])
                GameTooltip:AddLine(L["Post a link to the selected profile in chat. Other Myslot users can click it to get a copy."], 1, 1, 1, true)
                local reason = blockedReason()
                if reason then
                    GameTooltip:AddLine(reason, 1, 0.2, 0.2, true)
                end
                GameTooltip:Show()
            end)
            b:SetScript("OnLeave", function()
                GameTooltip:Hide()
            end)
            b:SetScript("OnClick", function()
                if blockedReason() then
                    return
                end
                MySlot.share.LinkProfile(exports[selectedIdx].name, exports[selectedIdx].value)
            end)
        end

        -- Used by share.lua to hand a received profile to the user. Only fills
        -- the text box; importing still requires clicking Import. Unsaved text
        -- is never replaced without asking, and profiles that arrive while the
        -- user is deciding wait in line instead of overwriting each other.
        local incoming = {}
        local prompting = false

        local function hasUnsavedText()
            local text = exportEditbox:GetText()
            if text == "" then
                return false
            end
            local c = selectedIdx
            return not (c and exports[c] and exports[c].value == text)
        end

        local function showIncoming(item)
            exportEditbox:SetText(item.text)
            setSelected(nil)
            setButtonText(item.title)
            infolabel.ShowUnsaved()
        end

        local processIncoming
        processIncoming = function()
            if prompting then
                return
            end
            local item = table.remove(incoming, 1)
            if not item then
                return
            end
            f:Show()
            if not hasUnsavedText() then
                showIncoming(item)
                return processIncoming()
            end

            local dialog = Dialogs["MYSLOT_REPLACE_TEXT"]
            local function done()
                prompting = false
                C_Timer.After(0, processIncoming)
            end
            dialog.OnAccept = function()
                showIncoming(item)
                done()
            end
            dialog.OnCancel = function()
                MySlot:Print((L["Kept your text and discarded the received profile '%s'."]):format(item.title))
                done()
            end
            -- Hidden some other way (e.g. by another popup): treat as cancel.
            dialog.OnHide = function()
                if prompting then
                    dialog.OnCancel()
                end
            end

            prompting = true
            if not MySlot:ShowPopup("MYSLOT_REPLACE_TEXT", item.title) then
                -- No popup slot free right now; try again shortly.
                prompting = false
                table.insert(incoming, 1, item)
                C_Timer.After(1, processIncoming)
            end
        end

        function MySlot:ShowImportText(text, title)
            table.insert(incoming, { text = text, title = title })
            processIncoming()
        end

    end

end)

RegEvent("ADDON_LOADED", function()
    local ldb = LibStub("LibDataBroker-1.1")
    local icon = LibStub("LibDBIcon-1.0")

    MyslotSettings = MyslotSettings or {}
    MyslotSettings.minimap = MyslotSettings.minimap or { hide = false }
    local config = MyslotSettings.minimap

    icon:Register("Myslot", ldb:NewDataObject("Myslot", {
            type = "launcher",
            icon = "Interface\\MacroFrame\\MacroFrame-Icon",
            OnClick = function()
                if f:IsShown() then
                    f:Hide()
                else
                    f:Show()
                end
            end,
            OnTooltipShow = function(tooltip)
                tooltip:AddLine(L["Myslot"])
            end,
        }), config)


    local lib = LibStub:NewLibrary("Myslot-5.0", 1)

    if lib then
        lib.MainFrame = MySlot.MainFrame
    end

end)

SlashCmdList["MYSLOT"] = function(msg, editbox)
    local cmd, what = msg:match("^(%S*)%s*(%S*)%s*$")

    if cmd == "load" then

        if not MyslotExports then
            MyslotExports = {}
        end
        if not MyslotExports["exports"] then
            MyslotExports["exports"] = {}
        end
        local exports = MyslotExports["exports"]
        local profileString = ""

        for i, profile in ipairs(exports) do

            if profile.name == what then
                MySlot:Print(L["Loading profile '%s'"]:format(profile.name))
                profileString = profile.value
            end
        end

        if profileString == "" then
            MySlot:Print(L["No profile named '%s' found"]:format(what))
        else
            local importMsg = MySlot:Import(profileString, { force = false })

            if not importMsg then
                return
            end

            local opt = {}
            CreateSettingMenu(opt)

            MySlot:RecoverData(importMsg, {
                actionOpt = opt,
                clearOpt = opt,
            })
        end

    elseif cmd == "clear" then
        local opt = {
            [1] = true,
            [2] = true,
            [3] = true,
            [4] = true,
            [5] = true,
            [6] = true,
            [7] = true,
            [8] = true,
            [9] = true,
            [10] = true,
            [11] = true,
            [12] = true,
            [13] = true,
            [14] = true,
            [15] = true,
            ["ACCOUNT"] = true,
            ["CHARACTOR"] = true,
            ["KEYBOARD"] = true,
            ["GAMEPAD"] = true,
        }
        if what == "action" then
            MySlot:Clear("ACTION", opt)
        elseif what == "macro" then
            MySlot:Clear("MACRO", opt)
        elseif what == "binding" then
            MySlot:Clear("BINDING", opt)
        elseif what == "talents" then
            MySlot:Clear("TALENTLOADOUT")
        elseif what == "chat" then
            MySlot:Clear("CHAT")
            MySlot:AnnounceChatPending()
        else
            OpenSettings()
        end
    elseif cmd == "trim" then
        if not MyslotExports then
            MyslotExports = {}
        end
        if not MyslotExports["exports"] then
            MyslotExports["exports"] = {}
        end
        local exports = MyslotExports["exports"]
        local n = tonumber(what) or MAX_PROFILES_COUNT
        n = math.max(n, 0)
        while #exports > n do
            table.remove(exports, 1)
        end
        C_UI.Reload()
    else
        f:Show()
    end
end
SLASH_MYSLOT1 = "/MYSLOT"

-- Shows the current spec's Cooldown Manager layout as text to paste into
-- Blizzard's own Import Layout dialog, which applies it without a reload.
-- (CopyToClipboard is protected, so the user copies it with Ctrl+C.)
function MySlot:ShowCooldownApplyNow()
    local importString = self:GetCooldownLayoutImportString()
    if not importString then
        self:Print(L["Nothing to apply: the imported profile has no Cooldown Manager layout for your current specialization."])
        return
    end
    MySlot:ShowPopup("MYSLOT_COOLDOWN_APPLY_NOW", nil, nil, importString)
end
