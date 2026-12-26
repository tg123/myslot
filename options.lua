local _, MySlot = ...
local L = MySlot.L
local RegEvent = MySlot.regevent


local f = CreateFrame("Frame", nil, UIParent)
f.name = L["Myslot"]

local category = Settings.RegisterCanvasLayoutCategory(f, L["Myslot"])
MySlot.settingcategory = category
Settings.RegisterAddOnCategory(category)

-- {{{ Gamepad UI (WoW Forever)
-- The controller cursor moves to the nearest control whose center lies within 45
-- degrees of the pressed direction, so going down from a wide button skips the
-- small checkbox at the left edge below it. Link the page's visible controls up
-- and down explicitly, top to bottom. Links are plain frames: function links run
-- tainted and would taint the cursor. Setting them is allowed out of combat.
local navColumn = {} -- left column, top to bottom
local navExport, navImport -- Import sits right of Export
local navScope -- "Character-specific defaults", above Import
local navOpen -- "Open Myslot", hidden in Myslot's own options window
local win -- Myslot's own options window, below

local function LinkGamepadNavigation()
    if InCombatLockdown() or not (SmartNavigation_AddBidirectionalJumpNavigationOverride
        and SmartNavigation_AddJumpNavigationOverride and SMART_NAV_INPUT_DIRECTION
        and SmartNavigation_ClearJumpNavigationOverridesInDirection) then
        return
    end

    local column = {}
    for _, frame in ipairs(navColumn) do
        if frame:IsShown() then
            column[#column + 1] = frame
        end
    end
    if #column == 0 then
        return
    end

    local up, down = SMART_NAV_INPUT_DIRECTION.UP, SMART_NAV_INPUT_DIRECTION.DOWN
    SmartNavigation_ClearJumpNavigationOverridesInDirection(column[1], up)
    SmartNavigation_ClearJumpNavigationOverridesInDirection(column[#column], down)
    for i = 1, #column - 1 do
        SmartNavigation_AddBidirectionalJumpNavigationOverride(column[i], down, column[i + 1])
    end
    if navImport then
        for i, frame in ipairs(column) do
            if frame == navExport then
                local above = column[i - 1]
                SmartNavigation_ClearJumpNavigationOverridesInDirection(navImport, up)
                if navScope then
                    SmartNavigation_ClearJumpNavigationOverridesInDirection(navScope, up)
                    SmartNavigation_AddJumpNavigationOverride(navScope, up, above)
                    SmartNavigation_AddBidirectionalJumpNavigationOverride(navScope, down, navImport)
                else
                    SmartNavigation_AddJumpNavigationOverride(navImport, up, above)
                end
                SmartNavigation_AddJumpNavigationOverride(navImport, down, column[i + 1])
            end
        end
    end
end

-- Blizzard's Settings panel only scans the canvas for controller targets when the
-- panel opens, before this page is shown, so the cursor never reaches these
-- options. Rescan once the page is in place (RefreshButtonGroups is allowed out
-- of combat).
local function SetupGamepadNavigation()
    if not MySlot:IsGamepadUI() then
        return
    end
    -- Opening Myslot from its own options window makes no sense.
    if navOpen then
        navOpen:SetShown(f:GetParent() ~= win)
    end
    LinkGamepadNavigation()
    if not (SettingsPanel and SmartNavigation and C_Timer) then
        return
    end
    C_Timer.After(0, function()
        if f:IsVisible() and SettingsPanel:IsShown() and not InCombatLockdown() then
            SmartNavigation:RefreshButtonGroups(SettingsPanel)
        end
    end)
end
f:HookScript("OnShow", SetupGamepadNavigation)

-- Both steps are skipped in combat; redo them if the page is still open after.
RegEvent("PLAYER_REGEN_ENABLED", function()
    if f:IsVisible() then
        SetupGamepadNavigation()
    end
end)

-- Myslot's own window for these options (the main window's Options button): the
-- Settings panel can't be opened to a category from addon code on the gamepad UI.
-- It shows this same page, borrowed from the Settings panel while open, and
-- closes with B like Blizzard's gamepad windows (see the legend below it).
win = CreateFrame("Frame", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
win:SetSize(440, 480)
win:SetPoint("CENTER")
win:SetFrameStrata("DIALOG")
win:SetToplevel(true)
win:EnableMouse(true)
win:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true,
    tileSize = 32,
    edgeSize = 32,
    insets = {left = 8, right = 8, top = 10, bottom = 10}
})
win:SetBackdropColor(0, 0, 0)
-- The dialog background texture is see-through; the main window's text behind
-- made the options hard to read. Back it with solid black.
do
    local bg = win:CreateTexture(nil, "BACKGROUND", nil, -8)
    bg:SetPoint("TOPLEFT", 8, -8)
    bg:SetPoint("BOTTOMRIGHT", -8, 8)
    bg:SetColorTexture(0, 0, 0, 1)
end
win:Hide()

win:HookScript("OnHide", function()
    if f:GetParent() == win then
        f:Hide()
        f:SetParent(nil)
        if navOpen then
            navOpen:Show()
        end
    end
end)

MySlot.AttachGamepadFrame(win)

-- The options window belongs to the main window: close it with the main window,
-- and when the controller moves back to the main window (LB/RB paging or a mouse
-- click). The focus change is still in progress then, so close it a frame later.
do
    local main = MySlot.MainFrame
    main:HookScript("OnHide", function()
        if win:IsShown() then
            win:Hide()
        end
    end)

    local FocusMain = main.FocusGamepad
    function main:FocusGamepad(...)
        if FocusMain then
            FocusMain(self, ...)
        end
        if win:IsShown() and C_Timer then
            C_Timer.After(0, function()
                -- Skip a transient focus (RefocusGamepadFrame re-registering the
                -- options window): only close if the main window still has it.
                local manager = GamepadMode and GamepadMode.FrameControlsManager
                if win:IsShown() and manager and manager:GetActiveFrame() == main then
                    win:Hide()
                end
            end)
        end
    end
end

function MySlot:ShowOptionsWindow()
    f:SetParent(win)
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", 10, -10)
    f:SetPoint("BOTTOMRIGHT", -10, 10)
    f:Show()
    win:Show()
end
-- }}}

RegEvent("ADDON_LOADED", function()
    do
        local t = f:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
        t:SetText(L["Myslot"])
        t:SetPoint("TOPLEFT", f, 15, -15)
    end

    do
        local t = f:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        t:SetText(L["Feedback"] .. "  farmer1992@gmail.com")
        t:SetPoint("TOPLEFT", f, 15, -50)
    end


    do
        local b = CreateFrame("Button", nil, f, "GameMenuButtonTemplate")
        b:SetWidth(240)
        b:SetHeight(25)
        b:SetPoint("TOPLEFT", 15, -80)
        b:SetText(L["Open Myslot"])
        b:SetScript("OnClick", function()
            MySlot.MainFrame:Show()
        end)
        navOpen = b
        table.insert(navColumn, b)
    end

    MyslotSettings = MyslotSettings or {}

    do
        MyslotSettings.minimap = MyslotSettings.minimap or { hide = false }
        local config = MyslotSettings.minimap

        local b = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
        b:SetPoint("TOPLEFT", f, 15, -110)

        b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        b.text:SetPoint("LEFT", b, "RIGHT", 0, 1)
        b.text:SetText(L["Minimap Icon"])
        b:SetChecked(not config.hide)
        b:SetScript("OnClick", function()
            config.hide = not b:GetChecked()

            local icon = LibStub("LibDBIcon-1.0")
            if b:GetChecked() then
                icon:Show("Myslot")
            else
                icon:Hide("Myslot")
            end
        end)
        table.insert(navColumn, b)
    end

    do
        local t = f:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        t:SetText((DEFAULT or "Default") .. " " .. RED_FONT_COLOR:WrapTextInColorCode(L["IGNORE"]))
        t:SetPoint("TOPLEFT", f, 15, -145)
    end

    -- Defaults are account-wide unless this character keeps its own. Created
    -- before the Allow CLEAR checkbox below, which follows the same scope.
    local allowClearCheck
    do
        local b = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
        b:SetSize(24, 24)
        b:SetPoint("TOPLEFT", f, 175, -139)

        b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        b.text:SetPoint("LEFT", b, "RIGHT", 0, 1)
        b.text:SetText(L["Character-specific defaults"])
        b:SetChecked(MySlot:IsCharacterDefaults())
        b:SetScript("OnClick", function()
            MySlot:SetCharacterDefaults(b:GetChecked())
            if allowClearCheck then
                allowClearCheck:SetChecked(MySlot:IsClearOnImportAllowed())
            end
        end)
        navScope = b
    end

    -- Mirrors the main window: Export on the left, Import on the right.
    local function AddIgnoreDefaultsButton(kind, text, x)
        local b = CreateFrame("Button", nil, f, "GameMenuButtonTemplate")
        b:SetWidth(150)
        b:SetHeight(25)
        b:SetPoint("TOPLEFT", x, -165)
        b:SetText(text)

        local icon = b:CreateTexture(nil, "ARTWORK")
        icon:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
        icon:SetPoint("RIGHT", -6, 0)
        icon:SetSize(16, 16)

        b:SetScript("OnClick", function(self)
            MySlot:ShowIgnoreDefaultsMenu(kind, self)
        end)
        return b
    end

    navExport = AddIgnoreDefaultsButton("export", L["Export"], 15)
    navImport = AddIgnoreDefaultsButton("import", L["Import"], 175)
    table.insert(navColumn, navExport)

    local doffset = -210
    do
        local t = f:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        t:SetText(RED_FONT_COLOR:WrapTextInColorCode(L["DANGEROUS"]))
        t:SetPoint("TOPLEFT", f, 15, doffset)
    end

    -- Running vertical cursor so hidden rows (e.g. Cooldown Manager on Classic)
    -- don't leave a gap; each row advances the offset by 30px.
    local rowy = doffset - 20
    local function AddClearButton(text, what)
        local b = CreateFrame("Button", nil, f, "GameMenuButtonTemplate")
        b:SetHeight(25)
        b:SetPoint("TOPLEFT", 15, rowy)
        b:SetText(text)
        b:SetWidth(math.max(240, b:GetTextWidth() + 30)) -- some translations are long
        b:SetScript("OnClick", function()
            MySlot:ShowPopup("MYSLOT_CONFIRM_CLEAR", what, nil, what)
        end)
        table.insert(navColumn, b)
        rowy = rowy - 30
    end

    AddClearButton(L["Remove everything in Action Bars"], "ACTION")
    AddClearButton(L["Remove all Key Bindings"], "BINDING")
    AddClearButton(L["Remove all Macros"], "MACRO")

    -- Cooldown Manager is retail-only; only offer it where supported.
    if MySlot:IsCooldownManagerSupported() then
        AddClearButton(L["Remove everything in Cooldown Manager"], "COOLDOWNMANAGER")
    end

    -- Click Cast Bindings are retail-only; only offer it where supported.
    if MySlot:IsClickBindingSupported() then
        AddClearButton(L["Remove all Click Cast Bindings"], "CLICKBINDING")
    end

    if MySlot:IsChatSupported() then
        AddClearButton(L["Remove all extra Chat Windows"], "CHAT")
    end

    -- Talent loadouts are retail-only; this only removes the "Myslot" loadouts
    -- that "Apply talents" created.
    if MySlot:IsTalentStringSupported() then
        AddClearButton(L["Remove 'Myslot' talent loadouts"], "TALENTLOADOUT")
    end

    do
        local b = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
        b:SetPoint("TOPLEFT", f, 15, rowy)

        b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        b.text:SetPoint("LEFT", b, "RIGHT", 0, 1)
        b.text:SetText(L["Allow %s before import"]:format("|cffff0000" .. L["CLEAR"] .. "|r"))
        b:SetChecked(MySlot:IsClearOnImportAllowed())
        b:SetScript("OnClick", function()
            MySlot:SetClearOnImportAllowed(b:GetChecked())
        end)
        allowClearCheck = b
        table.insert(navColumn, b)
    end
end)

local function ClearAll(what)
    MySlot:Clear(what, {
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
    })
    MySlot:AnnounceChatPending(MySlot:AnnounceCooldownManagerPending())
end

MySlot.Dialogs["MYSLOT_CONFIRM_CLEAR"] = {
    text = L["Please type %s to confirm"],
    button1 = ACCEPT,
    button2 = CANCEL,
    hasEditBox = true,
    OnAccept = function(self, data)
        local editBox = self:GetEditBox()
        local tx = editBox:GetText()

        if tx == data then
            ClearAll(data)
        else
            MySlot:Print(L["Please type %s to confirm"]:format(data))
        end

    end,
}