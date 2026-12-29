local _, MySlot = ...
local T = MySlot.test
local Host = MySlot.host

local function ci(fn)
    return function()
        if Host.in_wow then T.skip("CI-only (stub-backed)") end
        Host.reset()
        fn(MySlot.guiHarness(MySlot))
    end
end

local CLEAR_TITLE = MySlot.L["%s before import"]:format("|cffff0000" .. MySlot.L["CLEAR"] .. "|r")

local function clearItem(ui, title, label)
    local seen = false
    for _, child in ipairs(ui.menu.children) do
        if child.text == title then seen = true end
        if seen and child.text == label then return child end
    end
end

T.describe("GUI", function()
    T.it("seeds the CLEAR before import menu from saved defaults", ci(function(ui)
        ui.MyslotAccountSettings.defaultIgnore = { clear = { ignoreMacros = { ACCOUNT = true } } }
        ui.addon:ApplyIgnoreDefaults("clear")
        ui.importArrow.scripts.OnClick(ui.importArrow)
        T.assert.is_true(clearItem(ui, CLEAR_TITLE, _G.MACRO or "MACRO").checked())
        T.assert.is_false(clearItem(ui, CLEAR_TITLE, MySlot.L["Key Bindings"]).checked())
    end))

    T.it("offers default CLEAR options only when CLEAR before import is allowed", ci(function(ui)
        local title = (_G.DEFAULT or "DEFAULT") .. ": " .. CLEAR_TITLE
        ui.addon:ShowIgnoreDefaultsMenu("import")
        T.assert.not_nil(ui.menu:Find(title))
        ui.addon:ShowIgnoreDefaultsMenu("export")
        T.assert.equal(nil, ui.menu:Find(title))
        ui.MyslotAccountSettings.allowclearonimport = false
        ui.addon:ShowIgnoreDefaultsMenu("import")
        T.assert.equal(nil, ui.menu:Find(title))
    end))

    T.it("clears before import only while CLEAR before import is allowed", ci(function(ui)
        local cleared = {}
        ui.addon.Import = function() return {} end
        ui.addon.IsTalentStringSupported = function() return false end
        ui.addon.Export = function() return "backup" end
        ui.addon.Clear = function(_, what) cleared[#cleared + 1] = what end
        ui.addon.RecoverData = function() end
        ui.MyslotAccountSettings.defaultIgnore = { clear = { ignoreMacros = { ACCOUNT = true } } }
        ui.addon:ApplyIgnoreDefaults("clear")

        ui.MyslotAccountSettings.allowclearonimport = false
        ui.importButton.scripts.OnClick()
        ui.addon.Dialogs.MYSLOT_MSGBOX.OnAccept()
        T.assert.equal(0, #cleared)

        ui.MyslotAccountSettings.allowclearonimport = true
        ui.importButton.scripts.OnClick()
        ui.addon.Dialogs.MYSLOT_MSGBOX.OnAccept()
        T.assert.is_true(#cleared > 0)
    end))

    T.it("clears before importing just talents only when forced", ci(function(ui)
        local cleared, exported = 0, nil
        ui.addon.Import = function() return { talent = { loadout = "x" } } end
        ui.addon.IsTalentStringSupported = function() return false end
        ui.addon.IsChatSupported = function() return true end
        ui.addon.Export = function(_, opt) exported = opt; return "backup" end
        ui.addon.Clear = function() cleared = cleared + 1 end
        ui.addon.RecoverData = function() end
        ui.MyslotAccountSettings.allowclearonimport = true
        ui.MyslotAccountSettings.defaultIgnore = {
            clear = { ignoreActionBars = { [1] = true }, removeChat = true },
        }
        ui.addon:ApplyIgnoreDefaults("clear")

        ui.importButton.scripts.OnClick()
        ui.addon.Dialogs.MYSLOT_MSGBOX.OnAccept()
        T.assert.equal(0, cleared)
        T.assert.is_false(exported.backupChat)

        ui.importArrow.scripts.OnClick(ui.importArrow)
        ui.menu:Find(MySlot.L["Force Import"]):Click()
        ui.importButton.scripts.OnClick()
        ui.addon.Dialogs.MYSLOT_MSGBOX.OnAccept()
        T.assert.is_true(cleared > 0)
        T.assert.is_true(exported.backupChat)
    end))

    T.it("prints what an export ignored", ci(function(ui)
        local L, stub = MySlot.L, _G.WowStub
        local macro, account = _G.MACRO or "MACRO", _G.GENERAL_MACROS or "GENERAL_MACROS"
        local prefix = L["Ignored in this export: %s"]:format("")
        local function export()
            stub.printed = {}
            ui.exportButton.scripts.OnClick()
            local printed = table.concat(stub.printed, "\n")
            local _, stop = printed:find(prefix, 1, true)
            return stop and printed:sub(stop + 1):match("[^\n]*")
        end

        T.assert.equal(nil, export())
        ui.exportArrow.scripts.OnClick(ui.exportArrow)
        ui.menu:Find(L["Key Bindings"]):Click()
        ui.menu:Find(macro):Find(account):Click()
        ui.menu:Find(L["Character Name"]):Click()
        T.assert.equal(("%s, %s (%s), %s"):format(L["Key Bindings"], macro, account, L["Character Name"]), export())

        stub.in_combat = true
        T.assert.equal(nil, export())
        stub.in_combat = false
    end))

    T.it("imports even when there is nothing to back up", ci(function(ui)
        local recovered = false
        ui.addon.Import = function() return {} end
        ui.addon.IsTalentStringSupported = function() return false end
        ui.addon.RecoverData = function() recovered = true end
        ui.importButton.scripts.OnClick()
        ui.addon.Dialogs.MYSLOT_MSGBOX.OnAccept()
        T.assert.is_true(recovered)
        T.assert.equal(1, #ui.MyslotExports.backups)
    end))

    T.it("backs up categories selected for CLEAR even when the import ignores them", ci(function(ui)
        local exported, recovered
        ui.addon.Import = function() return {} end
        ui.addon.IsTalentStringSupported = function() return false end
        ui.addon.Export = function(_, opt) exported = opt; return "backup" end
        ui.addon.Clear = function() end
        ui.addon.RecoverData = function(_, _, opt) recovered = opt end
        ui.MyslotAccountSettings.defaultIgnore = {
            import = { ignoreMacros = { ACCOUNT = true } },
            clear = { ignoreMacros = { ACCOUNT = true } },
        }
        ui.addon:ApplyIgnoreDefaults("import")
        ui.addon:ApplyIgnoreDefaults("clear")
        ui.importButton.scripts.OnClick()
        ui.addon.Dialogs.MYSLOT_MSGBOX.OnAccept()
        T.assert.is_false(exported.ignoreMacros.ACCOUNT)
        T.assert.is_true(recovered.actionOpt.ignoreMacros.ACCOUNT)
    end))

    T.it("backs up macros referenced by click bindings selected for CLEAR", ci(function(ui)
        local exported, recovered
        ui.addon.Import = function() return {} end
        ui.addon.IsTalentStringSupported = function() return false end
        ui.addon.Export = function(_, opt) exported = opt; return "backup" end
        ui.addon.Clear = function() end
        ui.addon.RecoverData = function(_, _, opt) recovered = opt end
        ui.MyslotAccountSettings.defaultIgnore = {
            import = { ignoreMacros = { ACCOUNT = true, CHARACTOR = true } },
            clear = { ignoreClickBindings = true },
        }
        ui.addon:ApplyIgnoreDefaults("import")
        ui.addon:ApplyIgnoreDefaults("clear")
        ui.importButton.scripts.OnClick()
        ui.addon.Dialogs.MYSLOT_MSGBOX.OnAccept()
        T.assert.is_false(exported.ignoreMacros.ACCOUNT)
        T.assert.is_false(exported.ignoreMacros.CHARACTOR)
        T.assert.is_true(recovered.actionOpt.ignoreMacros.ACCOUNT)
        T.assert.is_true(recovered.actionOpt.ignoreMacros.CHARACTOR)
    end))

    T.it("keeps one-off CLEAR selections when an unrelated CLEAR default changes", ci(function(ui)
        local macro = _G.MACRO or "MACRO"
        local account = _G.GENERAL_MACROS or "GENERAL_MACROS"
        ui.MyslotAccountSettings.defaultIgnore = { clear = { ignoreMacros = { ACCOUNT = true } } }
        ui.addon:ApplyIgnoreDefaults("clear")
        ui.importArrow.scripts.OnClick(ui.importArrow)
        clearItem(ui, CLEAR_TITLE, macro):Find(account):Click()
        ui.addon:ShowIgnoreDefaultsMenu("import")
        clearItem(ui, (_G.DEFAULT or "DEFAULT") .. ": " .. CLEAR_TITLE, MySlot.L["Key Bindings"])
            :Find(MySlot.L["Keyboard"]):Click()
        ui.importArrow.scripts.OnClick(ui.importArrow)
        T.assert.is_false(clearItem(ui, CLEAR_TITLE, macro):Find(account).checked())
        T.assert.is_true(clearItem(ui, CLEAR_TITLE, MySlot.L["Key Bindings"]):Find(MySlot.L["Keyboard"]).checked())
    end))

    T.it("ignores nothing by default when exporting, and opt-in categories when importing", ci(function()
        local L = MySlot.L
        local optIn = { L["Edit Mode Layout"], L["CVars"], L["CVars (graphics, sound, hardware)"], L["Chat Windows"] }
        local system, chat = MySlot.IsSystemCVarSupported, MySlot.IsChatSupported
        MySlot.IsSystemCVarSupported = function() return true end
        MySlot.IsChatSupported = MySlot.IsSystemCVarSupported
        local ok, err = pcall(function()
            local ui = MySlot.guiHarness(MySlot)
            local function check(expected)
                for _, item in ipairs(ui.menu.children) do
                    if item.checked and not expected then
                        T.assert.is_false(item.checked() or false, item.text)
                    end
                end
                for _, text in ipairs(optIn) do
                    T.assert.equal(expected, ui.menu:Find(text).checked(), text)
                end
            end
            ui.exportArrow.scripts.OnClick(ui.exportArrow)
            check(false)
            ui.importArrow.scripts.OnClick(ui.importArrow)
            check(true)
            ui.addon:ShowIgnoreDefaultsMenu("export")
            check(false)
            ui.addon:ShowIgnoreDefaultsMenu("import")
            check(true)

            -- Saved defaults win, and switching scope brings the built-in ones back.
            ui.MyslotAccountSettings.defaultIgnore = { export = { ignoreChat = true } }
            ui.addon:ApplyIgnoreDefaults("export")
            ui.exportArrow.scripts.OnClick(ui.exportArrow)
            T.assert.is_true(ui.menu:Find(L["Chat Windows"]).checked())
            ui.addon:SetCharacterDefaults(true)
            ui.exportArrow.scripts.OnClick(ui.exportArrow)
            check(false)
        end)
        MySlot.IsSystemCVarSupported, MySlot.IsChatSupported = system, chat
        if not ok then error(err, 0) end
    end))

    T.it("offers talents for import where they can be imported, and for export by themselves", ci(function(ui)
        local talents = _G.TALENTS
        local supported = false
        ui.addon.IsTalentStringSupported = function() return supported end
        ui.importArrow.scripts.OnClick(ui.importArrow)
        T.assert.equal(nil, ui.menu:Find(talents))
        supported = true
        ui.importArrow.scripts.OnClick(ui.importArrow)
        T.assert.is_false(ui.menu:Find(talents).checked() or false)
        ui.addon:ShowIgnoreDefaultsMenu("import")
        T.assert.not_nil(ui.menu:Find(talents))

        -- Ignore everything: talents are the last thing left to export.
        ui.exportArrow.scripts.OnClick(ui.exportArrow)
        local export = ui.menu
        for _, item in ipairs(export.children) do
            if item.checked and item.text ~= talents then item:Click() end
        end
        T.assert.is_true(ui.exportButton.enabled)
        export:Find(talents):Click()
        T.assert.is_false(ui.exportButton.enabled)
    end))

    T.it("switches the dropdowns between account-wide and character defaults", ci(function(ui)
        local macro = _G.MACRO or "MACRO"
        local account = _G.GENERAL_MACROS or "GENERAL_MACROS"
        ui.MyslotAccountSettings.defaultIgnore = { import = { ignoreMacros = { ACCOUNT = true } } }
        ui.MyslotSettings.defaultIgnore = { import = { ignoreMacros = { CHARACTOR = true } } }
        ui.MyslotSettings.characterDefaults = false
        ui.addon:ApplyIgnoreDefaults("import")
        T.assert.is_true(ui.addon:IsClearOnImportAllowed())
        ui.importArrow.scripts.OnClick(ui.importArrow)
        T.assert.is_true(ui.menu:Find(macro):Find(account).checked())

        ui.addon:SetCharacterDefaults(true)
        T.assert.is_false(ui.addon:IsClearOnImportAllowed())
        ui.importArrow.scripts.OnClick(ui.importArrow)
        T.assert.is_false(ui.menu:Find(macro):Find(account).checked())
        T.assert.equal(nil, clearItem(ui, CLEAR_TITLE, macro))

        ui.addon:SetClearOnImportAllowed(true)
        T.assert.is_true(ui.MyslotSettings.allowclearonimport)
        ui.addon:SetCharacterDefaults(false)
        ui.importArrow.scripts.OnClick(ui.importArrow)
        T.assert.is_true(ui.menu:Find(macro):Find(account).checked())
    end))

    T.it("seeds account defaults from the first character and keeps differing ones per character", ci(function(ui)
        ui.MyslotAccountSettings = nil
        ui.MyslotSettings = { defaultIgnore = { export = { ignoreCVars = false } }, allowclearonimport = true }
        T.assert.is_false(ui.addon:IsCharacterDefaults())
        T.assert.is_false(ui.MyslotAccountSettings.defaultIgnore.export.ignoreCVars)
        T.assert.is_true(ui.MyslotAccountSettings.allowclearonimport)

        local other = MySlot.guiHarness(MySlot)
        other.MyslotAccountSettings = ui.MyslotAccountSettings
        other.MyslotSettings = { allowclearonimport = false }
        T.assert.is_true(other.addon:IsCharacterDefaults())

        local fresh = MySlot.guiHarness(MySlot)
        fresh.MyslotAccountSettings = ui.MyslotAccountSettings
        fresh.MyslotSettings = {}
        T.assert.is_false(fresh.addon:IsCharacterDefaults())
        T.assert.is_true(fresh.addon:IsClearOnImportAllowed())
    end))

    T.it("keeps legacy defaults account-wide after the account menu fills in built-in values", ci(function(ui)
        ui.MyslotAccountSettings = nil
        ui.MyslotSettings = { defaultIgnore = {}, allowclearonimport = true }
        T.assert.is_false(ui.addon:IsCharacterDefaults())
        ui.addon:ShowIgnoreDefaultsMenu("import")
        ui.addon:ShowIgnoreDefaultsMenu("export")
        T.assert.is_false(ui.MyslotAccountSettings.defaultIgnore.import.ignoreActionBars[1])

        local legacy = { import = {}, export = {}, clear = {} }
        local other = MySlot.guiHarness(MySlot)
        other.MyslotAccountSettings = ui.MyslotAccountSettings
        other.MyslotSettings = { defaultIgnore = legacy, allowclearonimport = true }
        T.assert.is_false(other.addon:IsCharacterDefaults())
        T.assert.equal(nil, next(legacy.import))
    end))

    T.it("offers the Cooldown Manager CLEAR entry once it becomes supported", function()
        if Host.in_wow then T.skip("CI-only (stub-backed)") end
        Host.reset()
        local supported = false
        local original = MySlot.IsCooldownManagerSupported
        MySlot.IsCooldownManagerSupported = function() return supported end
        local ok, err = pcall(function()
            local ui = MySlot.guiHarness(MySlot)
            ui.importArrow.scripts.OnClick(ui.importArrow)
            T.assert.equal(nil, clearItem(ui, CLEAR_TITLE, MySlot.L["Cooldown Manager"]))
            supported = true
            ui.importArrow.scripts.OnClick(ui.importArrow)
            T.assert.not_nil(clearItem(ui, CLEAR_TITLE, MySlot.L["Cooldown Manager"]))
        end)
        MySlot.IsCooldownManagerSupported = original
        assert(ok, err)
    end)

    local function gamepadUI(ui)
        local calls = {}
        local state = { enabled = true, combat = false, navShown = false }
        local function record(name)
            return function(_, frame)
                calls[#calls + 1] = { name, frame, frame and frame.IsShown and frame:IsShown() }
            end
        end
        ui.InputUtil = { IsGamepadUIEnabled = function() return state.enabled end }
        ui.GamepadMode = { FrameControlsManager = {
            FrameShown = record("FrameShown"), FrameHidden = record("FrameHidden"),
            HandlePopupShown = record("HandlePopupShown"),
            GetActiveFrame = function() return state.active end,
        } }
        ui.SmartNavigation = {
            IsShown = function() return state.navShown end,
            OnDropDownShown = record("OnDropDownShown"),
            HandlePanelOpen = record("HandlePanelOpen"),
            SetTargetButtonForFrame = function(_, frame, button)
                calls[#calls + 1] = { "SetTargetButtonForFrame", frame, button }
            end,
        }
        ui.CloseDropDownMenus = function()
            calls[#calls + 1] = { "CloseDropDownMenus" }
            if ui.DropDownList1 then ui.DropDownList1.shown = false end
        end
        ui.C_Timer = { After = function(_, fn) fn() end }
        ui.InCombatLockdown = function() return state.combat end
        return calls, state
    end

    -- Fake legacy UIDropDownMenu; fails the test if the Menu API is used instead.
    local function legacyMenus(ui)
        local shown = {}
        ui.UIDropDownMenu_Initialize = function(frame, init)
            shown.frame, shown.items = frame, {}
            init(frame, 1)
        end
        ui.UIDropDownMenu_AddButton = function(info) shown.items[#shown.items + 1] = info end
        ui.DropDownList1 = { shown = false, height = 100 }
        function ui.DropDownList1:IsShown() return self.shown end
        function ui.DropDownList1:GetHeight() return self.height end
        function ui.DropDownList1:GetEffectiveScale() return 1 end
        function ui.DropDownList1:ClearAllPoints() self.point = nil end
        function ui.DropDownList1:SetPoint(...) self.point = { ... } end
        ui.ToggleDropDownMenu = function(_, _, frame, anchor)
            shown.anchor, shown.onHide = anchor, frame.onHide
            ui.DropDownList1.shown, ui.DropDownList1.dropdown = true, frame
        end
        ui.MenuUtil.CreateContextMenu = function() error("Menu API used on the gamepad UI") end
        function shown:Find(text)
            for i, info in ipairs(self.items) do
                if info.text == text then return info, i end
            end
        end
        return shown
    end

    -- How UIDropDownMenu calls an entry: the button carries arg1/arg2.
    local function click(info)
        info.func({ arg1 = info.arg1, arg2 = info.arg2 })
    end
    local function checked(info)
        return info.checked({ arg1 = info.arg1, arg2 = info.arg2 })
    end

    local function regenEnabled(ui)
        for _, cb in ipairs(ui.events.PLAYER_REGEN_ENABLED) do cb() end
    end

    T.it("registers the window with the gamepad UI while it is shown", ci(function(ui)
        local calls = gamepadUI(ui)
        local f = ui.addon.MainFrame
        f:Show()
        T.assert.equal(1, #calls)
        T.assert.equal("FrameShown", calls[1][1])
        T.assert.equal(f, calls[1][2])

        -- The gamepad's back button closes it through the close handler. The
        -- controller is released while the window is still shown, so the gamepad
        -- cursor hides through Blizzard's protected call, not Myslot's Hide (taint).
        T.assert.is_true(f.SmartNavigationCloseHandler(f))
        T.assert.is_false(f:IsShown())
        T.assert.equal(2, #calls)
        T.assert.equal("FrameHidden", calls[2][1])
        T.assert.equal(f, calls[2][2])
        T.assert.is_true(calls[2][3])
    end))

    T.it("leaves the gamepad UI alone when it is off", ci(function(ui)
        local calls, state = gamepadUI(ui)
        state.enabled = false
        ui.addon.MainFrame:Show()
        ui.addon.MainFrame:Hide()
        T.assert.equal(0, #calls)
    end))

    T.it("syncs gamepad registration changed in combat once combat ends", ci(function(ui)
        local calls, state = gamepadUI(ui)
        local f = ui.addon.MainFrame
        state.combat = true
        f:Show()
        T.assert.equal(0, #calls)
        state.combat = false
        regenEnabled(ui)
        T.assert.equal("FrameShown", calls[1] and calls[1][1])

        state.combat = true
        f:Hide()
        T.assert.equal(1, #calls)
        state.combat = false
        regenEnabled(ui)
        T.assert.equal("FrameHidden", calls[2] and calls[2][1])

        -- Shown and hidden again within one combat: nothing to do afterwards.
        state.combat = true
        f:Show()
        f:Hide()
        state.combat = false
        regenEnabled(ui)
        T.assert.equal(2, #calls)
    end))

    T.it("opens flat legacy dropdowns instead of Menu on the gamepad UI (taint)", ci(function(ui)
        gamepadUI(ui)
        local shown = legacyMenus(ui)
        ui.importArrow.scripts.OnClick(ui.importArrow)
        T.assert.equal(ui.importArrow, shown.anchor)
        for _, info in ipairs(shown.items) do
            T.assert.equal(nil, info.hasArrow)
            T.assert.equal(nil, info.menuList)
        end

        -- Submenus are inlined, indented, below their parent, and still toggle.
        local parent, at = shown:Find(MySlot.L["Key Bindings"])
        while not parent do
            local nextPage = shown.items[#shown.items]
            T.assert.is_true(nextPage.text:find("^NEXT") ~= nil)
            click(nextPage)
            for _, info in ipairs(shown.items) do
                T.assert.equal(nil, info.hasArrow)
                T.assert.equal(nil, info.menuList)
            end
            parent, at = shown:Find(MySlot.L["Key Bindings"])
        end
        local child = shown:Find("    " .. MySlot.L["Keyboard"])
        T.assert.not_nil(parent)
        T.assert.equal(child, shown.items[at + 1])
        T.assert.is_false(checked(child))
        click(child)
        T.assert.is_true(checked(child))
        T.assert.is_true(checked(parent))
    end))

    T.it("keeps using the Menu API when the gamepad UI is off", ci(function(ui)
        local _, state = gamepadUI(ui)
        state.enabled = false
        local shown = legacyMenus(ui)
        local opened = false
        ui.MenuUtil.CreateContextMenu = function() opened = true end
        ui.importArrow.scripts.OnClick(ui.importArrow)
        T.assert.is_true(opened)
        T.assert.equal(nil, shown.items)
    end))

    T.it("hands the controller back to the window when a gamepad menu closes", ci(function(ui)
        local calls, state = gamepadUI(ui)
        local shown = legacyMenus(ui)
        local f = ui.addon.MainFrame
        f:Show()
        state.active = f
        ui.importArrow.scripts.OnClick(ui.importArrow)

        -- Something else holds the controller: leave it alone.
        state.navShown = true
        shown.onHide(2)
        T.assert.equal(1, #calls)

        state.navShown = false
        ui.DropDownList1 = { IsShown = function() return true end, dropdown = shown.frame }
        shown.onHide(2)
        T.assert.equal(4, #calls)
        T.assert.equal("FrameHidden", calls[2][1])
        T.assert.equal("FrameShown", calls[3][1])
        T.assert.equal(f, calls[3][2])
        -- A rebuild reopened our list: the cursor goes to it.
        T.assert.equal("OnDropDownShown", calls[4][1])
        T.assert.equal(ui.DropDownList1, calls[4][2])
    end))

    -- Gamepad menu closes must move the cursor off the list (protected call)
    -- before the list hides, or the cursor hides in Myslot's context (taint).
    local function assertClosedSecurely(calls, from, owner)
        T.assert.equal("HandlePanelOpen", calls[from] and calls[from][1])
        T.assert.equal(owner, calls[from][2])
        T.assert.equal("CloseDropDownMenus", calls[from + 1] and calls[from + 1][1])
    end

    T.it("hands the controller back to the options window when its gamepad menu closes", ci(function(ui)
        local calls, state = gamepadUI(ui)
        local shown = legacyMenus(ui)
        local list = { { text = "Pick", notCheckable = true, func = function() end } }
        local win = ui.CreateFrame()
        win:Hide()
        ui.addon.AttachGamepadFrame(win)
        win:Show()
        state.active = win
        ui.showGamepadMenu(list, ui.CreateFrame())
        local before = #calls
        shown.onHide(2)
        T.assert.equal("FrameHidden", calls[before + 1] and calls[before + 1][1])
        T.assert.equal(win, calls[before + 1][2])
        T.assert.equal("FrameShown", calls[before + 2] and calls[before + 2][1])
        T.assert.equal(win, calls[before + 2][2])

        -- Blizzard's windows (the Settings panel) are left to Blizzard.
        state.active = ui.CreateFrame()
        ui.showGamepadMenu(list, ui.CreateFrame())
        before = #calls
        shown.onHide(2)
        T.assert.equal(before, #calls)
    end))

    T.it("pages long gamepad menus so they stay on screen", ci(function(ui)
        local calls, state = gamepadUI(ui)
        local shown = legacyMenus(ui)
        local f = ui.addon.MainFrame
        f:Show()
        state.active = f
        local picked
        local list = {}
        for i = 1, 40 do
            list[i] = { text = "Item " .. i, notCheckable = true, func = function() picked = i end }
        end
        list[15] = { text = "Section", isTitle = true, notCheckable = true }
        local function texts()
            local out = {}
            for i, info in ipairs(shown.items) do out[i] = info.text end
            return table.concat(out, "|", 1, 2) .. "|" .. out[#out] .. "|" .. #out
        end

        ui.showGamepadMenu(list, ui.importArrow)
        -- A section title is not left at the bottom of a page.
        T.assert.equal("Item 1|Item 2|NEXT (2/3)|15", texts())

        local nextButton = {}
        local ok, err = pcall(function()
            rawset(_G, "DropDownList1Button17", nextButton)
            local before = #calls
            click(shown.items[15])
            assertClosedSecurely(calls, before + 1, f)
            T.assert.equal("PREVIOUS (1/3)|Section|NEXT (3/3)|17", texts())
            T.assert.equal(ui.importArrow, shown.anchor)
            -- The cursor stays on the paging entry, to page on with A.
            T.assert.equal("SetTargetButtonForFrame", calls[#calls][1])
            T.assert.equal(nextButton, calls[#calls][3])
        end)
        rawset(_G, "DropDownList1Button17", nil)
        assert(ok, err)

        click(shown.items[17])
        T.assert.equal("PREVIOUS (2/3)|Item 30|Item 40|12", texts())
        local before = #calls
        click(shown:Find("Item 30"))
        T.assert.equal(30, picked)
        assertClosedSecurely(calls, before + 1, f)

        -- Not reopened for a window closed in the meantime.
        ui.importArrow:Hide()
        click(shown.items[1])
        T.assert.is_false(ui.DropDownList1:IsShown())
    end))

    T.it("closes a gamepad menu with the back button", ci(function(ui)
        local calls, state = gamepadUI(ui)
        legacyMenus(ui)
        local f = ui.addon.MainFrame
        f:Show()
        state.active = f
        ui.importArrow.scripts.OnClick(ui.importArrow)
        local list = ui.DropDownList1
        T.assert.is_true(list.SmartNavigationCloseHandler(list))
        assertClosedSecurely(calls, 2, f)
        T.assert.is_false(list:IsShown())

        -- Another addon's list in the shared frame is left alone.
        list.shown, list.dropdown = true, {}
        T.assert.is_false(list.SmartNavigationCloseHandler(list))
        T.assert.equal(3, #calls)
    end))

    T.it("pins a gamepad menu to its button, above it when there is no room below", ci(function(ui)
        gamepadUI(ui)
        legacyMenus(ui)
        local owner = ui.CreateFrame()
        owner.GetEffectiveScale = function() return 1 end
        local list = { { text = "Pick", notCheckable = true, func = function() end } }

        owner.GetBottom = function() return 500 end
        ui.showGamepadMenu(list, owner)
        local point = ui.DropDownList1.point
        T.assert.equal("TOPLEFT", point[1])
        T.assert.equal(owner, point[2])
        T.assert.equal("BOTTOMLEFT", point[3])

        owner.GetBottom = function() return 50 end
        ui.showGamepadMenu(list, owner)
        point = ui.DropDownList1.point
        T.assert.equal("BOTTOMLEFT", point[1])
        T.assert.equal("TOPLEFT", point[3])
    end))

    T.it("closes a gamepad menu itself after an entry is picked", ci(function(ui)
        local calls, state = gamepadUI(ui)
        local shown = legacyMenus(ui)
        local f = ui.addon.MainFrame
        f:Show()
        state.active = f
        local picked, toggled = 0, 0
        ui.showGamepadMenu({
            { text = "Pick", notCheckable = true, func = function() picked = picked + 1 end },
            { text = "Toggle", keepShownOnClick = true, func = function() toggled = toggled + 1 end },
        }, ui.importArrow)

        local pick, toggle = shown:Find("Pick"), shown:Find("Toggle")
        T.assert.is_true(pick.keepShownOnClick) -- UIDropDownMenu must not close it
        click(toggle)
        T.assert.equal(1, toggled)
        T.assert.equal(1, #calls)
        click(pick)
        T.assert.equal(1, picked)
        assertClosedSecurely(calls, 2, f)
    end))

    T.it("records a Menu generator as a flat legacy dropdown list", ci(function(ui)
        local sort, filter, picked = "date", false, nil
        local list = ui.recordMenu(function(_, root)
            root:CreateCheckbox("Only mine", function() return filter end, function() filter = not filter end)
            local sub = root:CreateButton("Sort by")
            sub:CreateRadio("Name", function() return sort == "name" end, function() sort = "name" end)
            root:CreateDivider()
            root:CreateButton("Empty"):SetEnabled(false)
            local backups = root:CreateButton("Backup", function() picked = "newest" end)
            backups:SetShouldRespondIfSubmenu(true)
            backups:CreateButton("Older", function() picked = "older" end)
            root:CreateTitle("Mage")
        end)

        local texts = {}
        for i, info in ipairs(list) do texts[i] = info.text end
        T.assert.equal(table.concat({ "Only mine", "Sort by", "    Name", "", "Empty",
            "Backup", "    Older", "Mage" }, "|"), table.concat(texts, "|"))

        T.assert.is_true(list[2].isTitle) -- a submenu without its own action
        T.assert.is_true(list[5].disabled)
        T.assert.is_true(list[8].isTitle)

        T.assert.is_false(list[1].checked())
        list[1].func()
        T.assert.is_true(list[1].checked())
        list[3].func()
        T.assert.is_true(list[3].checked())
        list[6].func()
        T.assert.equal("newest", picked)
        list[7].func()
        T.assert.equal("older", picked)
    end))

    local function importStubs(ui)
        local imported = 0
        ui.addon.Import = function() return {} end
        ui.addon.IsTalentStringSupported = function() return false end
        ui.addon.Export = function() return "backup" end
        ui.addon.Clear = function() end
        ui.addon.RecoverData = function() imported = imported + 1 end
        return function() return imported end
    end

    local function fakeLegends(ui)
        local footers = {}
        ui.GamepadSharedUtility = { CreatePromptedBindingFooter = function(parent)
            local footer = { parent = parent, prompts = {}, shown = false }
            function footer:AddStandardSelectPrompt(label) self.prompts[#self.prompts + 1] = { "select", label } end
            function footer:AddStandardBackPrompt(label) self.prompts[#self.prompts + 1] = { "back", label } end
            -- Bindings the footer would own would take Myslot's taint.
            function footer:AddPromptedBinding() error("footer bindings used") end
            function footer:AddFunctionBinding() error("footer bindings used") end
            function footer:Finalize() self.finalized = true end
            function footer:ShowAndActivateBindings() self.shown = true end
            function footer:HideAndDeactivateBindings() self.shown = false end
            footers[#footers + 1] = footer
            return footer
        end }
        return footers
    end

    T.it("shows Blizzard's Select/Close legend while the window has the controller", ci(function(ui)
        gamepadUI(ui)
        local footers = fakeLegends(ui)
        local f = ui.addon.MainFrame
        f:FocusGamepad()
        f:UnfocusGamepad()
        f:FocusGamepad()
        T.assert.equal(1, #footers) -- created once, reused
        local footer = footers[1]
        T.assert.equal(f, footer.parent)
        T.assert.is_true(footer.finalized)
        T.assert.is_true(footer.shown)
        T.assert.equal("select", footer.prompts[1][1])
        T.assert.equal("back", footer.prompts[2][1])
        T.assert.equal("CLOSE", footer.prompts[2][2])
        f:UnfocusGamepad()
        T.assert.is_false(footer.shown)
    end))

    T.it("moves the legend under an open gamepad menu, like Blizzard's menus", ci(function(ui)
        local _, state = gamepadUI(ui)
        local footers = fakeLegends(ui)
        local shown = legacyMenus(ui)
        local f = ui.addon.MainFrame
        f:Show()
        state.active = f
        f:FocusGamepad()
        local windowLegend = footers[1]

        ui.importArrow.scripts.OnClick(ui.importArrow)
        local menuLegend = footers[2]
        T.assert.equal(ui.DropDownList1, menuLegend.parent)
        T.assert.equal("CLOSE", menuLegend.prompts[2][2])
        T.assert.is_true(menuLegend.shown)
        T.assert.is_false(windowLegend.shown)

        shown.onHide(2)
        T.assert.is_false(menuLegend.shown)
        T.assert.is_true(windowLegend.shown)
    end))

    T.it("puts A/B icons on the confirm dialog's buttons like Blizzard's popups", ci(function(ui)
        local calls, state = gamepadUI(ui)
        local footers = fakeLegends(ui)
        local icons = {}
        ui.GamepadMode.AddGamepadIconToButton = function(button, key) icons[#icons + 1] = { button, key } end
        local ignored = {}
        ui.SmartNavigation_MarkFrameIgnored = function(frame) ignored[frame] = true end
        ui.addon.Import = function() return {} end
        ui.addon.IsTalentStringSupported = function() return false end
        local popup = ui.gamepadPopup
        ui.importButton.scripts.OnClick()
        ui.importButton.scripts.OnClick() -- icons are added once

        T.assert.equal(2, #icons)
        T.assert.equal(popup.button1, icons[1][1])
        T.assert.equal("GAMEPAD_FACE_BOTTOM", icons[1][2])
        T.assert.equal(popup.button2, icons[2][1])
        T.assert.equal("GAMEPAD_FACE_RIGHT", icons[2][2])
        -- B cancels, so the cursor stays on Accept for A.
        T.assert.is_true(ignored[popup.button2])
        T.assert.equal("SetTargetButtonForFrame", calls[#calls][1])
        T.assert.equal(popup.button1, calls[#calls][3])
        -- Dialogs asking for input focus the text box, like the chat box; A
        -- still accepts.
        local focused = false
        popup.editBox.SetFocus = function() focused = true end
        ui.addon.Dialogs.MYSLOT_TEST_INPUT = { text = "Type %s", button1 = "OK", hasEditBox = true }
        ui.addon:ShowPopup("MYSLOT_TEST_INPUT", "ACTION")
        T.assert.is_true(focused)
        T.assert.equal(popup.button1, calls[#calls][3])
        -- No legend under the dialog: the buttons carry the icons.
        popup:FocusGamepad()
        T.assert.equal(0, #footers)
        T.assert.is_true(state.enabled)
    end))

    T.it("opens Myslot's own options window from Options on the gamepad UI (taint)", ci(function(ui)
        local _, state = gamepadUI(ui)
        local shown = 0
        ui.addon.ShowOptionsWindow = function() shown = shown + 1 end
        -- Selecting a Settings category from Myslot code taints the gamepad cursor.
        ui.SettingsPanel = setmetatable({}, { __index = function() error("Settings panel used on the gamepad UI") end })
        ui.optionsButton.scripts.OnClick()
        T.assert.equal(1, shown)

        state.enabled = false
        local opened
        ui.SettingsPanel = nil
        ui.Settings = { OpenToCategory = function(id) opened = id end }
        ui.addon.settingcategory = { ID = 42 }
        ui.optionsButton.scripts.OnClick()
        T.assert.equal(1, shown)
        T.assert.equal(42, opened)
    end))

    T.it("confirms import in Myslot's own dialog on the gamepad UI (taint)", ci(function(ui)
        local calls, state = gamepadUI(ui)
        local imported = importStubs(ui)
        local f, popup = ui.addon.MainFrame, ui.gamepadPopup
        f:Show()
        state.active = f
        local function last(name)
            for i = #calls, 1, -1 do
                if calls[i][1] == name then return calls[i] end
            end
        end

        -- B cancels: released through the protected FrameHidden while still shown.
        -- Registered as a popup, so the controller returns to the window that
        -- opened it (e.g. the options window) when it closes.
        ui.importButton.scripts.OnClick()
        T.assert.is_true(popup:IsShown())
        T.assert.equal(popup, last("HandlePopupShown")[2])
        T.assert.is_true(popup.SmartNavigationCloseHandler(popup))
        T.assert.is_false(popup:IsShown())
        T.assert.equal(popup, last("FrameHidden")[2])
        T.assert.is_true(last("FrameHidden")[3])
        T.assert.equal(0, imported())

        -- A on Accept imports and closes the dialog the same way.
        local before = #calls
        ui.importButton.scripts.OnClick()
        popup.button1.scripts.OnClick()
        T.assert.equal(1, imported())
        T.assert.is_false(popup:IsShown())
        T.assert.is_true(#calls > before)
        T.assert.equal(popup, last("FrameHidden")[2])
        T.assert.is_true(last("FrameHidden")[3])
    end))

    T.it("uses Myslot's own dialog without gamepad bits when the gamepad UI is off", ci(function(ui)
        local calls, state = gamepadUI(ui)
        state.enabled = false
        local imported = importStubs(ui)
        local popup = ui.gamepadPopup
        ui.importButton.scripts.OnClick()
        T.assert.is_true(popup:IsShown())
        T.assert.equal(0, #calls) -- no gamepad registration or cursor placement
        popup.button1.scripts.OnClick()
        T.assert.equal(1, imported())
        T.assert.is_false(popup:IsShown())
        T.assert.equal(nil, rawget(_G, "StaticPopupDialogs") and _G.StaticPopupDialogs.MYSLOT_MSGBOX)
    end))

    T.it("closes the dialog on Esc itself, without Blizzard's shared Esc lists (taint)", ci(function(ui)
        local _, state = gamepadUI(ui)
        state.enabled = false
        local cancelled = 0
        ui.addon.Dialogs.MYSLOT_TEST_ESC = { text = "T", button1 = "OK", button2 = "No",
            OnCancel = function() cancelled = cancelled + 1 end }
        local popup = ui.gamepadPopup
        local propagate = {}
        popup.SetPropagateKeyboardInput = function(_, on) propagate[#propagate + 1] = on end
        T.assert.equal(nil, rawget(_G, "MyslotDialogFrame"))

        ui.addon:ShowPopup("MYSLOT_TEST_ESC")
        popup.scripts.OnKeyDown(popup, "A") -- other keys reach the game
        T.assert.is_true(propagate[1])
        T.assert.is_true(popup:IsShown())
        local timers = {}
        ui.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
        popup.scripts.OnKeyDown(popup, "ESCAPE") -- Esc is consumed and cancels
        T.assert.equal(2, #propagate)
        T.assert.is_false(propagate[2])
        T.assert.is_false(popup:IsShown())
        T.assert.equal(1, cancelled)
        timers[1]() -- after the key, pass-through is back on for the next dialog
        T.assert.is_true(propagate[3])

        -- In combat the pass-through choice is restricted: leave it alone.
        ui.addon:ShowPopup("MYSLOT_TEST_ESC")
        state.combat = true
        popup.scripts.OnKeyDown(popup, "ESCAPE")
        timers[2]()
        T.assert.equal(3, #propagate)
        T.assert.is_false(popup:IsShown())
    end))

    T.it("lets a waiting dialog wait instead of replacing the open one", ci(function(ui)
        local popup = ui.gamepadPopup
        ui.addon.Dialogs.MYSLOT_TEST_A = { text = "A", button1 = "OK" }
        ui.addon.Dialogs.MYSLOT_TEST_B = { text = "B", button1 = "OK" }
        ui.addon.Dialogs.MYSLOT_TEST_WAIT = { text = "W", button1 = "OK", waitIfBusy = true }
        T.assert.equal(nil, ui.addon:ShowPopup("MYSLOT_UNKNOWN"))
        ui.addon:ShowPopup("MYSLOT_TEST_A")
        T.assert.equal(nil, ui.addon:ShowPopup("MYSLOT_TEST_WAIT"))
        T.assert.equal("MYSLOT_TEST_A", popup.which)
        T.assert.equal(popup, ui.addon:ShowPopup("MYSLOT_TEST_B")) -- others replace it
        T.assert.equal("MYSLOT_TEST_B", popup.which)
        ui.addon:HidePopup("MYSLOT_TEST_B")
        T.assert.equal(popup, ui.addon:ShowPopup("MYSLOT_TEST_WAIT"))
    end))

    T.it("shows dialog definitions like StaticPopup does", ci(function(ui)
        gamepadUI(ui)
        local events = {}
        ui.addon.Dialogs.MYSLOT_TEST = {
            text = "Delete '%s'?",
            button1 = "Yes",
            hasEditBox = true,
            OnShow = function(self, data) events[#events + 1] = "show " .. data; self:GetEditBox():SetText("x") end,
            OnAccept = function(self, data) events[#events + 1] = "accept " .. self.editBox:GetText(); return data == "keep" end,
            OnHide = function() events[#events + 1] = "hide" end,
        }
        local popup = ui.addon:ShowPopup("MYSLOT_TEST", "Foo", nil, "keep")
        T.assert.equal(ui.gamepadPopup, popup)
        T.assert.is_false(popup.button2:IsShown()) -- no button2
        popup.button1.scripts.OnClick()
        T.assert.is_true(popup:IsShown()) -- OnAccept returned true
        ui.addon:HidePopup("MYSLOT_TEST")
        T.assert.is_false(popup:IsShown())
        T.assert.equal("show keep|accept x|hide", table.concat(events, "|"))
    end))
end)
