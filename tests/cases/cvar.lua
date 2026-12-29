local _, MySlot = ...
local T = MySlot.test
local Host = MySlot.host
local Proto = MySlot.luapb.load_proto_ast(MySlot.ast)

local function options(selected)
    local opt = {
        ignoreActionBars = {},
        ignoreMacros = { ACCOUNT = true, CHARACTOR = true },
        ignoreBinding = true,
        ignorePetActionBar = true,
        ignoreCooldownManager = true,
        ignoreClickBindings = true,
        ignoreCVars = selected,
        allowEmpty = true,
    }
    for i = 1, 15 do opt.ignoreActionBars[i] = true end
    return opt
end

local function ci(fn)
    return function()
        if Host.in_wow then T.skip("CI-only (stub-backed)") end
        local api, info, setter = C_CVar, _G.GetCVarInfo, _G.SetCVar
        Host.reset()
        local ok, err = pcall(fn, _G.WowStub)
        _G.C_CVar, _G.GetCVarInfo, _G.SetCVar = api, info, setter
        _G.ConsoleGetAllCommands = nil
        if not ok then error(err, 0) end
    end
end

local function seed(stub, name, value, flags)
    flags = flags or {}
    flags.value = value
    stub.cvars[name] = flags
end

-- Seeds { name, value, default, category } rows and lets the client list them.
local function catalog(stub, rows)
    local commands = { { command = "reloadui", commandType = Enum.ConsoleCommandType.Command,
        category = Enum.ConsoleCategory.Game } }
    for _, row in ipairs(rows) do
        seed(stub, row[1], row[2], { default = row[3] })
        commands[#commands + 1] = { command = row[1], category = Enum.ConsoleCategory[row[4]],
            commandType = Enum.ConsoleCommandType.Cvar }
    end
    _G.ConsoleGetAllCommands = function() return commands end
end

local function values_by_name(entries)
    local out = {}
    for _, entry in ipairs(entries) do out[entry.name] = entry.value end
    return out
end

local function notices(stub, text)
    for _, msg in ipairs(stub.printed) do
        if msg:find(text, 1, true) then return true end
    end
    return false
end

-- Real gui.lua menus/buttons on fakes; see ci/gui_harness.lua.
local function gui()
    return MySlot.guiHarness(MySlot)
end

T.describe("CVars", function()
    T.it("round-trips names and exact string values", function()
        local msg = Proto.Charactor()
        local entry = Proto.CVar()
        entry.name, entry.value = "statusTextDisplay", "BOTH"
        msg.cvar = { entry }
        local out = Proto.Charactor():Parse(msg:Serialize())
        T.assert.equal("statusTextDisplay", out.cvar[1].name)
        T.assert.equal("BOTH", out.cvar[1].value)
        entry.value = ""
        out = Proto.Charactor():Parse(msg:Serialize())
        T.assert.equal("", out.cvar[1].value)
    end)

    T.it("parses entries missing a name or value without rejecting the profile", function()
        local msg = Proto.Charactor()
        msg.ver, msg.name = 42, "Partial"
        local nameOnly, valueOnly = Proto.CVar(), Proto.CVar()
        nameOnly.name = "autoLootDefault"
        valueOnly.value = "1"
        msg.cvar = { nameOnly, valueOnly }
        local out = Proto.Charactor():Parse(msg:Serialize())
        T.assert.not_nil(out)
        T.assert.equal(42, out.ver)
        T.assert.equal(2, #out.cvar)
        T.assert.equal("autoLootDefault", out.cvar[1].name)
        T.assert.equal(nil, out.cvar[1].value)
        T.assert.equal(nil, out.cvar[2].name)
        T.assert.equal("1", out.cvar[2].value)
    end)

    T.it("keeps legacy protobuf fields and profiles compatible", ci(function(stub)
        seed(stub, "autoLootDefault", "1")
        local legacy = MySlot:Import(MySlot:Export(options(nil)), { force = true })
        T.assert.equal(42, legacy.ver)
        T.assert.equal(nil, legacy.cvar)
        MySlot:RecoverData(legacy, { actionOpt = options(false) })
        T.assert.equal(0, #stub.cvar_writes)
        -- A reader with the pre-CVar schema must ignore the new field.
        local ast = { types = {} }
        for _, node in ipairs(MySlot.ast.types) do
            if node.name ~= "CVar" then
                local copy = {}
                for k, value in pairs(node) do copy[k] = value end
                if node.name == "Charactor" then
                    copy.fields = {}
                    for _, field in ipairs(node.fields) do
                        if field.name ~= "cvar" then
                            copy.fields[#copy.fields + 1] = field
                            copy.fields[field.name] = field
                        end
                    end
                end
                ast.types[#ast.types + 1] = copy
                ast.types[copy.name] = copy
            end
        end
        local old = MySlot.luapb.load_proto_ast(ast)
        local msg = Proto.Charactor()
        msg.ver, msg.name = 42, "Legacy"
        local entry = Proto.CVar()
        entry.name, entry.value = "autoLootDefault", "1"
        msg.cvar = { entry }
        local out = old.Charactor():Parse(msg:Serialize())
        T.assert.equal(42, out.ver)
        T.assert.equal("Legacy", out.name)
        T.assert.equal(nil, rawget(out, ".data").cvar)
    end))

    T.it("exports only explicitly selected CVars, including defaults", ci(function(stub)
        seed(stub, "autoLootDefault", "0", { default = "0" })
        seed(stub, "statusTextDisplay", "BOTH")
        seed(stub, "spellActivationOverlayOpacity", "0.500000")
        for _, opt in ipairs({ options(nil), options(true) }) do
            local msg = MySlot:Import(MySlot:Export(opt), { force = true })
            T.assert.equal(nil, msg.cvar)
        end
        local text = MySlot:Export(options(false))
        local msg = MySlot:Import(text, { force = false })
        T.assert.not_nil(msg, "CVar-only profiles must not be treated as empty")
        T.assert.equal(3, #msg.cvar)
        T.assert.equal("autoLootDefault", msg.cvar[1].name)
        T.assert.equal("0", msg.cvar[1].value)
        T.assert.equal("0.500000", msg.cvar[2].value)
        T.assert.equal("BOTH", msg.cvar[3].value)
        T.assert.same(msg.cvar, MySlot:Import(MySlot:Export(options(false)), {}).cvar)
    end))

    T.it("omits disallowed, absent, and protected CVars on export", ci(function(stub)
        seed(stub, "gxResolution", "1920x1080")
        seed(stub, "Sound_MasterVolume", "0.5")
        seed(stub, "accountName", "not-exported")
        seed(stub, "nameplateUnlistedSetting", "1")
        seed(stub, "autoLootDefault", "1", { locked = true })
        seed(stub, "autoSelfCast", "1", { secure = true })
        seed(stub, "lockActionBars", "1", { readOnly = true })
        seed(stub, "statusTextDisplay", "NUMERIC")
        local entries = MySlot:GetCVars()
        T.assert.equal(1, #entries)
        T.assert.equal("statusTextDisplay", entries[1].name)
    end))

    T.it("ignores missing or explicitly disabled recovery options", ci(function(stub)
        seed(stub, "autoLootDefault", "1")
        local msg = MySlot:Import(MySlot:Export(options(false)), {})
        stub.cvars.autoLootDefault.value = "0"
        MySlot:RecoverData(msg, { actionOpt = options(nil) })
        MySlot:RecoverData(msg, { actionOpt = options(true) })
        T.assert.equal("0", stub.cvars.autoLootDefault.value)
        T.assert.equal(0, #stub.cvar_writes)
        MySlot:RecoverData(msg, { actionOpt = options(false) })
        T.assert.equal("1", stub.cvars.autoLootDefault.value)
        T.assert.equal(1, #stub.cvar_writes)
    end))

    T.it("rechecks destination permissions and reports each skipped entry", ci(function(stub)
        local names = { "autoLootDefault", "autoSelfCast", "lockActionBars", "statusText" }
        local entries = {}
        for _, name in ipairs(names) do
            seed(stub, name, "0")
            entries[#entries + 1] = { name = name, value = "1" }
        end
        stub.cvars.autoLootDefault.locked = true
        stub.cvars.autoSelfCast.secure = true
        stub.cvars.lockActionBars.readOnly = true
        stub.cvars.statusText = nil
        local applied, skipped, failed = MySlot:ApplyCVars(entries)
        T.assert.equal(0, applied)
        T.assert.equal(4, skipped)
        T.assert.equal(0, failed)
        T.assert.equal(0, #stub.cvar_writes)
        for _, name in ipairs(names) do T.assert.is_true(notices(stub, "Skipped CVar " .. name)) end
    end))

    T.it("rejects untrusted names and malformed values and keeps the first duplicate", ci(function(stub)
        seed(stub, "autoLootDefault", "0")
        seed(stub, "autoSelfCast", "0")
        local applied, skipped = MySlot:ApplyCVars({
            { name = "AUTOLOOTDEFAULT", value = "1" },
            { name = "autoLootDefault", value = "0" },
            { name = "autoSelfCast", value = 1 },
            { name = "autoSelfCast", value = "1\0junk" },
            { name = "Sound_MasterVolume", value = "0" },
            { name = "gxResolution", value = "1x1" },
            { name = "accountName", value = "other" },
            { name = "nameplateUnlistedSetting", value = "1" },
            { value = "1" },
            "not an entry",
        })
        T.assert.equal(1, applied)
        T.assert.equal(9, skipped)
        T.assert.equal("1", stub.cvars.autoLootDefault.value)
        T.assert.equal("0", stub.cvars.autoSelfCast.value)
        T.assert.equal(1, #stub.cvar_writes)
        T.assert.is_true(notices(stub, "Duplicate CVar entry"))
    end))

    T.it("imports profiles with incomplete CVar entries and skips only those entries", ci(function(stub)
        Host.set_action(1, "spell", 100)
        seed(stub, "autoLootDefault", "1")
        seed(stub, "autoSelfCast", "1")
        seed(stub, "statusTextDisplay", "BOTH")
        local getCVars = MySlot.GetCVars
        MySlot.GetCVars = function(self)
            local entries = getCVars(self)
            for _, entry in ipairs(entries) do
                if entry.name == "autoSelfCast" then
                    entry.value = nil
                elseif entry.name == "statusTextDisplay" then
                    entry.name = nil
                end
            end
            return entries
        end
        local opt = options(false)
        opt.ignoreActionBars = {}
        local ok, text = pcall(MySlot.Export, MySlot, opt)
        MySlot.GetCVars = getCVars
        if not ok then error(text, 0) end

        local msg = MySlot:Import(text, {})
        T.assert.not_nil(msg, "incomplete CVar entries must not reject the profile")
        T.assert.equal(1, #msg.slot)
        T.assert.equal(1, msg.slot[1].id)
        T.assert.equal(100, msg.slot[1].index)
        T.assert.equal(3, #msg.cvar)

        stub.cvars.autoLootDefault.value = "0"
        stub.cvars.autoSelfCast.value = "0"
        stub.cvars.statusTextDisplay.value = "NONE"
        MySlot:RecoverData(msg, { actionOpt = options(nil) })
        MySlot:RecoverData(msg, { actionOpt = options(true) })
        T.assert.equal(0, #stub.cvar_writes)

        stub.printed = {}
        MySlot:RecoverData(msg, { actionOpt = options(false) })
        T.assert.equal("1", stub.cvars.autoLootDefault.value)
        T.assert.equal("0", stub.cvars.autoSelfCast.value)
        T.assert.equal("NONE", stub.cvars.statusTextDisplay.value)
        T.assert.equal(1, #stub.cvar_writes)
        T.assert.is_true(notices(stub, "Skipped CVar autoSelfCast"))
        T.assert.is_true(notices(stub, "Skipped CVar ?"))
        T.assert.is_true(notices(stub, "CVars: 1 applied, 2 skipped, 0 failed."))
    end))

    T.it("applies coupled presentation CVars in canonical order", ci(function(stub)
        seed(stub, "statusText", "0")
        seed(stub, "statusTextDisplay", "NONE")
        seed(stub, "displaySpellActivationOverlays", "0")
        seed(stub, "spellActivationOverlayOpacity", "0")
        MySlot:ApplyCVars({
            { name = "statusText", value = "1" },
            { name = "displaySpellActivationOverlays", value = "1" },
            { name = "statusTextDisplay", value = "BOTH" },
            { name = "spellActivationOverlayOpacity", value = "0.500000" },
        })
        T.assert.equal("spellActivationOverlayOpacity", stub.cvar_writes[1].name)
        T.assert.equal("displaySpellActivationOverlays", stub.cvar_writes[2].name)
        T.assert.equal("statusTextDisplay", stub.cvar_writes[3].name)
        T.assert.equal("statusText", stub.cvar_writes[4].name)
    end))

    T.it("reports setter errors, false returns, and ineffective writes without stopping", ci(function(stub)
        seed(stub, "autoLootDefault", "0", { write_error = "setter failure" })
        seed(stub, "autoSelfCast", "0", { reject = true })
        seed(stub, "lockActionBars", "0", { ignore_write = true })
        seed(stub, "statusText", "0")
        local applied, skipped, failed = MySlot:ApplyCVars({
            { name = "autoLootDefault", value = "1" },
            { name = "autoSelfCast", value = "1" },
            { name = "lockActionBars", value = "1" },
            { name = "statusText", value = "1" },
        })
        T.assert.equal(1, applied)
        T.assert.equal(0, skipped)
        T.assert.equal(3, failed)
        T.assert.equal("1", stub.cvars.statusText.value)
        T.assert.is_true(notices(stub, "setter failure"))
        T.assert.is_true(notices(stub, "Could not apply CVar autoSelfCast"))
        T.assert.is_true(notices(stub, "Could not apply CVar lockActionBars"))
        T.assert.is_true(notices(stub, "CVars: 1 applied, 0 skipped, 3 failed."))
    end))

    T.it("blocks CVar writes in combat, including combat starting mid-import", ci(function(stub)
        seed(stub, "autoLootDefault", "0")
        seed(stub, "statusText", "0")
        local entries = {
            { name = "autoLootDefault", value = "1" },
            { name = "statusText", value = "1" },
        }
        stub.in_combat = true
        local applied, skipped = MySlot:ApplyCVars(entries)
        T.assert.equal(0, applied)
        T.assert.equal(0, skipped)
        T.assert.is_true((select(4, MySlot:ApplyCVars(entries))))
        T.assert.equal(0, #stub.cvar_writes)
        stub.in_combat = false
        local set = C_CVar.SetCVar
        _G.C_CVar = {
            GetCVarInfo = C_CVar.GetCVarInfo,
            SetCVar = function(name, value)
                local result = set(name, value)
                stub.in_combat = true
                return result
            end,
        }
        MySlot:RecoverData({ cvar = entries }, { actionOpt = options(false) })
        T.assert.equal(1, #stub.cvar_writes)
        T.assert.is_true(notices(stub, "CVars: 1 applied, 0 skipped, 0 failed."))
        T.assert.is_true(notices(stub, "Import stopped: you entered combat"))
        T.assert.is_false(notices(stub, "All slots were restored"))
    end))

    T.it("disables unsupported APIs, accepts absent read-only metadata, and skips missing locked/secure", ci(function(stub)
        seed(stub, "autoLootDefault", "0")
        local entries = { { name = "autoLootDefault", value = "1" } }
        _G.C_CVar = nil
        _G.GetCVarInfo, _G.SetCVar = nil, nil
        T.assert.is_false(MySlot:IsCVarSupported())
        stub.macros[1] = { name = "Kept", icon = "INV_MISC_QUESTIONMARK", body = "/dance" }
        local opt = options(false)
        opt.ignoreMacros = {}
        local text = MySlot:Export(opt)
        T.assert.not_nil(text, "a missing CVar API must not stop the rest of the export")
        local msg = MySlot:Import(text, {})
        T.assert.equal(0, #(msg.cvar or {}))
        T.assert.equal("Kept", msg.macro[1].name)
        local applied, skipped = MySlot:ApplyCVars(entries)
        T.assert.equal(0, applied)
        T.assert.equal(1, skipped)

        local current = "0"
        _G.GetCVarInfo = function() return current, "0", false, false, false, false end
        _G.SetCVar = function(_, value) current = value end
        T.assert.is_true(MySlot:IsCVarSupported())
        local exported = false
        for _, entry in ipairs(MySlot:GetCVars()) do
            if entry.name == "autoLootDefault" and entry.value == "0" then exported = true end
        end
        T.assert.is_true(exported)
        applied, skipped = MySlot:ApplyCVars(entries)
        T.assert.equal(1, applied)
        T.assert.equal(0, skipped)
        T.assert.equal("1", current)

        local cases = {
            function() return "0", "0", false, false, false end,
            function() return "0", "0", false, false, false, true end,
            function() return "0", "0", false, false, false, false, nil end,
        }
        for _, getter in ipairs(cases) do
            local before = #stub.printed
            _G.GetCVarInfo = getter
            _G.SetCVar = function() error("must not set without complete permission metadata") end
            T.assert.equal(0, #MySlot:GetCVars())
            applied, skipped = MySlot:ApplyCVars(entries)
            T.assert.equal(0, applied)
            T.assert.equal(1, skipped)
            local found = false
            for i = before + 1, #stub.printed do
                if stub.printed[i]:find("permissions are unavailable", 1, true) then found = true end
            end
            T.assert.is_true(found)
        end
    end))

    T.it("supports legacy APIs with complete metadata and nil setter returns", ci(function(stub)
        seed(stub, "autoLootDefault", "0")
        local api = C_CVar
        _G.C_CVar = nil
        _G.GetCVarInfo = api.GetCVarInfo
        _G.SetCVar = function(name, value) api.SetCVar(name, value) end
        T.assert.is_true(MySlot:IsCVarSupported())
        local applied = MySlot:ApplyCVars({ { name = "autoLootDefault", value = "1" } })
        T.assert.equal(1, applied)
        T.assert.equal("1", stub.cvars.autoLootDefault.value)
    end))

    T.it("leaves unreadable CVars out of an export but not a backup, and reports import read errors", ci(function(stub)
        seed(stub, "autoLootDefault", "0", { read_error = "read failure" })
        T.assert.not_nil(MySlot:Export(options(false)))
        T.assert.is_true(notices(stub, "Could not read CVar autoLootDefault"))
        T.assert.is_true(notices(stub, "1 CVars could not be read"))
        local backup = options(false)
        backup.backupCVars = { { name = "statusText", value = "1" } }
        T.assert.equal(nil, MySlot:Export(backup))
        seed(stub, "statusText", "0")
        local applied, skipped = MySlot:ApplyCVars({
            { name = "autoLootDefault", value = "1" },
            { name = "statusText", value = "1" },
        })
        T.assert.equal(1, applied)
        T.assert.equal(1, skipped)
        T.assert.is_true(notices(stub, "read failure"))
    end))

    T.it("restores selected CVars from a pre-import backup", ci(function(stub)
        seed(stub, "autoLootDefault", "1")
        seed(stub, "statusTextDisplay", "BOTH")
        local opt = options(false)
        local profile = MySlot:Import(MySlot:Export(opt), {})
        stub.cvars.autoLootDefault.value = "0"
        stub.cvars.statusTextDisplay.value = "NONE"
        local backup = MySlot:Export(opt)
        MySlot:RecoverData(profile, { actionOpt = opt })
        T.assert.equal("1", stub.cvars.autoLootDefault.value)
        T.assert.equal("BOTH", stub.cvars.statusTextDisplay.value)
        MySlot:RecoverData(MySlot:Import(backup, {}), { actionOpt = opt })
        T.assert.equal("0", stub.cvars.autoLootDefault.value)
        T.assert.equal("NONE", stub.cvars.statusTextDisplay.value)
    end))

    T.it("defaults GUI and slash-load menu options to opt-out", ci(function()
        local ui = gui()
        local opt = options(nil)
        local menu = ui.createMenu(opt)
        T.assert.equal(true, opt.ignoreCVars)
        opt.ignorePetActionBar, opt.ignoreCooldownManager, opt.ignoreClickBindings = true, true, true
        opt.ignoreTalent = true
        opt.ignoreBindings.KEYBOARD, opt.ignoreBindings.GAMEPAD = true, true
        T.assert.is_true(ui.allIgnored(opt))
        local cvar
        for _, item in ipairs(menu) do
            if item.text == MySlot.L["CVars"] then cvar = item end
        end
        T.assert.not_nil(cvar)
        T.assert.is_true(cvar.checked())
        cvar.func()
        T.assert.equal(false, opt.ignoreCVars)
        T.assert.is_false(ui.allIgnored(opt))
        _G.C_CVar, _G.GetCVarInfo, _G.SetCVar = nil, nil, nil
        for _, item in ipairs(ui.createMenu(options(nil))) do
            T.assert.is_false(item.text == MySlot.L["CVars"])
        end
    end))

    T.it("seeds the import and export menus from saved default IGNORE options", ci(function()
        local ui = gui()
        ui.MyslotSettings.defaultIgnore = {
            import = { ignoreCVars = false, ignoreMacros = { ACCOUNT = true } },
            export = { ignoreCVars = true },
        }
        ui.addon:ApplyIgnoreDefaults("import")
        ui.addon:ApplyIgnoreDefaults("export")

        ui.importArrow.scripts.OnClick(ui.importArrow)
        T.assert.is_false(ui.menu:Find(MySlot.L["CVars"]).checked())
        T.assert.is_true(ui.menu:Find(_G.MACRO or "MACRO").checked())
        ui.exportArrow.scripts.OnClick(ui.exportArrow)
        T.assert.is_true(ui.menu:Find(MySlot.L["CVars"]).checked())
    end))

    T.it("enables CVar-only export through the real export menu and button", ci(function(stub)
        seed(stub, "autoLootDefault", "1")
        local ui = gui()
        ui.exportArrow.scripts.OnClick(ui.exportArrow)
        for _, item in ipairs(ui.menu.children) do
            if item.checked and not item.checked() then item:Click() end
        end
        T.assert.is_false(ui.exportButton.enabled)
        ui.menu:Find(MySlot.L["CVars"]):Click()
        T.assert.is_true(ui.exportButton.enabled)
        ui.exportButton.scripts.OnClick()
        local msg = MySlot:Import(ui.harnessEdit:GetText(), {})
        T.assert.not_nil(msg)
        T.assert.equal(1, #msg.cvar)
        T.assert.equal("autoLootDefault", msg.cvar[1].name)
        T.assert.equal(nil, msg.slot)
        T.assert.equal(nil, msg.bind)
        T.assert.equal(nil, msg.macro)
    end))

    T.it("backs up selected CVars through the real GUI import callback", ci(function(stub)
        seed(stub, "autoLootDefault", "1")
        local text = MySlot:Export(options(false))
        seed(stub, "autoLootDefault", "0")
        local ui = gui()
        ui.harnessEdit:SetText(text)
        ui.importArrow.scripts.OnClick(ui.importArrow)
        local cvar = ui.menu:Find(MySlot.L["CVars"])
        T.assert.is_true(cvar.checked())
        for _, item in ipairs(ui.menu.children) do
            if item == cvar then item:Click(); break end
            if item.checked and not item.checked() then item:Click() end
        end
        local clearHeaders = 0
        for _, item in ipairs(ui.menu.children) do
            if item.text == MySlot.L["CVars"] then clearHeaders = clearHeaders + 1 end
        end
        T.assert.equal(1, clearHeaders, "CVars must not appear in the clear menu")
        ui.importButton.scripts.OnClick()
        ui.addon.Dialogs.MYSLOT_MSGBOX.OnAccept()
        T.assert.equal("1", stub.cvars.autoLootDefault.value)
        T.assert.equal(1, #ui.MyslotExports.backups)
        local backup = MySlot:Import(ui.MyslotExports.backups[1].value, {})
        T.assert.equal("0", backup.cvar[1].value)
        MySlot:RecoverData(backup, { actionOpt = options(false) })
        T.assert.equal("0", stub.cvars.autoLootDefault.value)
    end))

    T.it("does not force past a failed selected CVar backup or erase export text", ci(function(stub)
        seed(stub, "autoLootDefault", "1")
        local text = MySlot:Export(options(false))
        seed(stub, "autoLootDefault", "0", { read_error = "backup read failure" })
        local ui = gui()
        ui.harnessEdit:SetText(text)
        ui.importArrow.scripts.OnClick(ui.importArrow)
        ui.menu:Find(MySlot.L["CVars"]):Click()
        ui.menu:Find(MySlot.L["Force Import"]):Click()
        ui.importButton.scripts.OnClick()
        ui.addon.Dialogs.MYSLOT_MSGBOX.OnAccept()
        T.assert.equal(0, #stub.cvar_writes)
        T.assert.equal(0, #ui.MyslotExports.backups)
        T.assert.is_true(notices(stub, "Backup failed"))
        stub.in_combat = true
        ui.exportButton.scripts.OnClick()
        stub.in_combat = false
        T.assert.equal(text, ui.harnessEdit:GetText())
    end))

    T.it("exports every changed CVar of the selected kinds only", ci(function(stub)
        catalog(stub, {
            { "autoLootDefault", "0", "0", "Game" },
            { "cameraDistanceMaxZoomFactor", "2.6", "1.9", "Game" },
            { "SpellQueueWindow", "400", "400", "Game" },
            { "GamePadCursorSpeedMax", "2", "1", "Default" },
            { "Sound_MasterVolume", "0.5", "1.0", "Sound" },
            { "graphicsQuality", "7", "5", "Default" },
            { "mouseSpeed", "1.5", "1.0", "Game" },
        })
        local ui = { autoLootDefault = "0", cameraDistanceMaxZoomFactor = "2.6", GamePadCursorSpeedMax = "2" }
        local sys = { Sound_MasterVolume = "0.5", graphicsQuality = "7", mouseSpeed = "1.5" }
        T.assert.same(ui, values_by_name(MySlot:GetCVars({ ui = true })))
        T.assert.same(sys, values_by_name(MySlot:GetCVars({ system = true })))

        local opt = options(true)
        opt.ignoreSystemCVars = false
        T.assert.same(sys, values_by_name(MySlot:Import(MySlot:Export(opt), {}).cvar))
    end))

    T.it("never exports or applies private, state, debug and device CVars", ci(function(stub)
        local rows = {
            { "lastCharacterGuid", "Player-1-0001", "", "Game" },
            { "agentUID", "secret", "", "Game" },
            { "trackedQuests", "v11", "", "Game" },
            { "autoQuestPopUps", "v11", "", "Game" },
            { "eventReminders", "v11", "", "Game" },
            { "majorFactionRenownMap", "v11", "", "Game" },
            { "timeMgrAlarmMessage", "call mom", "", "Game" },
            { "lfGuildComment", "Bob, resto druid, EU evenings", "", "Game" },
            { "currencyTokensBackpack1", "12", "0", "Game" },
            { "showTokenFrame", "1", "0", "Game" },
            { "assistedCombatHighlightRPE", "1", "0", "Game" },
            { "displayedRAFFriendInfo", "1", "0", "Game" },
            { "heardChoiceSFX", "1", "0", "Game" },
            { "pendingInviteInfoShown_WowLabs", "1", "0", "Game" },
            { "housingDecorDyeCopyConfirmationShown", "1", "0", "Game" },
            { "textLocale", "deDE", "enUS", "Game" },
            { "scriptErrors", "1", "0", "Game" },
            { "addonCombatRestrictionsForced", "1", "0", "Game" },
            { "portal", "EU", "US", "Net" },
            { "taintLog", "2", "0", "Debug" },
            { "synchronizeConfig", "0", "1", "Default" },
            { "GxApi", "D3D11", "auto", "Graphics" },
            { "Sound_OutputDriverName", "Bob's AirPods", "", "Sound" },
            { "Sound_OutputDriverIndex", "2", "0", "Sound" },
            { "Sound_VoiceChatInputDriverIndex", "2", "0", "Sound" },
            { "Sound_VoiceChatOutputDriverIndex", "2", "0", "Sound" },
            { "GxMonitor", "2", "0", "Graphics" },
            { "GamePadSingleActiveID", "2", "0", "Default" },
        }
        catalog(stub, rows)
        local both = { ui = true, system = true }
        T.assert.equal(0, #MySlot:GetCVars(both))
        local entries = {}
        for _, row in ipairs(rows) do entries[#entries + 1] = { name = row[1], value = "x" } end
        local applied, skipped = MySlot:ApplyCVars(entries, both)
        T.assert.equal(0, applied)
        T.assert.equal(#rows, skipped)
        T.assert.equal(0, #stub.cvar_writes)
        T.assert.is_true(notices(stub, "...and 18 more CVar messages"))
    end))

    T.it("lists CVars through C_Console on clients without the global", ci(function(stub)
        catalog(stub, {
            { "autoQuestWatch", "0", "1", "Game" },
            { "autoQuestProgress", "0", "1", "Game" },
            { "Sound_MasterVolume", "0.5", "1.0", "Sound" },
        })
        local before = _G.C_Console
        _G.C_Console = { GetAllCommands = _G.ConsoleGetAllCommands }
        _G.ConsoleGetAllCommands = nil
        local ok, supported, entries = pcall(function()
            return MySlot:IsSystemCVarSupported(), MySlot:GetCVars({ ui = true, system = true })
        end)
        _G.C_Console = before
        T.assert.is_true(ok, supported)
        T.assert.is_true(supported)
        T.assert.same({ autoQuestWatch = "0", autoQuestProgress = "0", Sound_MasterVolume = "0.5" },
            values_by_name(entries))
        T.assert.is_false(MySlot:IsSystemCVarSupported())
    end))

    T.it("applies only the selected kinds, quality presets before individual settings", ci(function(stub)
        catalog(stub, {
            { "cameraFollowTest", "0", "0", "Game" },
            { "farclip", "1000", "1000", "Graphics" },
            { "graphicsShadowQuality", "1", "1", "Graphics" },
            { "graphicsQuality", "1", "1", "Default" },
        })
        local entries = {
            { name = "farclip", value = "5000" },
            { name = "graphicsShadowQuality", value = "3" },
            { name = "graphicsQuality", value = "7" },
            { name = "cameraFollowTest", value = "1" },
        }
        local applied, skipped = MySlot:ApplyCVars(entries, { ui = true })
        T.assert.equal(1, applied)
        T.assert.equal(0, skipped)
        T.assert.equal("cameraFollowTest", stub.cvar_writes[1].name)
        T.assert.equal(1, #stub.cvar_writes)

        T.assert.equal(3, (MySlot:ApplyCVars(entries, { system = true })))
        T.assert.equal("graphicsQuality", stub.cvar_writes[2].name)
        T.assert.equal("graphicsShadowQuality", stub.cvar_writes[3].name)
        T.assert.equal("farclip", stub.cvar_writes[4].name)
    end))

    T.it("backs up CVars the import changes even when they are at their default", ci(function(stub)
        catalog(stub, { { "Sound_MasterVolume", "0.5", "1.0", "Sound" } })
        local opt = options(true)
        opt.ignoreSystemCVars = false
        local text = MySlot:Export(opt)
        stub.cvars.Sound_MasterVolume.value = "1.0"
        local ui = gui()
        ui.harnessEdit:SetText(text)
        ui.importArrow.scripts.OnClick(ui.importArrow)
        ui.menu:Find(MySlot.L["CVars (graphics, sound, hardware)"]):Click()
        ui.importButton.scripts.OnClick()
        ui.addon.Dialogs.MYSLOT_MSGBOX.OnAccept()
        T.assert.equal("0.5", stub.cvars.Sound_MasterVolume.value)
        local backup = MySlot:Import(ui.MyslotExports.backups[1].value, {})
        MySlot:RecoverData(backup, { actionOpt = opt })
        T.assert.equal("1.0", stub.cvars.Sound_MasterVolume.value)
    end))

    -- A client where graphicsQuality sets the individual settings, and shadow
    -- quality sets the CVar behind it.
    local function preset_client(stub)
        catalog(stub, {
            { "graphicsQuality", "3", "5", "Default" },
            { "graphicsShadowQuality", "1", "1", "Graphics" },
            { "graphicsSSAO", "2", "2", "Graphics" },
            { "shadowTextureSize", "1500", "1500", "Graphics" },
            { "farclip", "1000", "1000", "Graphics" },
        })
        local set = C_CVar.SetCVar
        _G.C_CVar = {
            GetCVarInfo = C_CVar.GetCVarInfo,
            SetCVar = function(name, value)
                local result = set(name, value)
                local cvars = stub.cvars
                if name == "graphicsQuality" then
                    cvars.graphicsShadowQuality.value = value
                    cvars.graphicsSSAO.value = value
                    cvars.farclip.value = value .. "000"
                    cvars.shadowTextureSize.value = value .. "024"
                elseif name == "graphicsShadowQuality" and result then
                    cvars.shadowTextureSize.value = value .. "024"
                end
                return result
            end,
        }
        return function()
            local out = {}
            for name, cvar in pairs(stub.cvars) do out[name] = cvar.value end
            return out
        end
    end

    T.it("keeps CVars a quality preset changes, on import and on restoring the backup", ci(function(stub)
        local values = preset_client(stub)
        local before = values()
        local opt = options(true)
        opt.ignoreSystemCVars = false
        stub.cvars.graphicsQuality.value = "7"
        stub.cvars.farclip.value = "5000"
        local text = MySlot:Export(opt)
        T.assert.same({ graphicsQuality = "7", farclip = "5000" },
            values_by_name(MySlot:Import(text, {}).cvar))
        stub.cvars.graphicsQuality.value = "3"
        stub.cvars.farclip.value = "1000"

        local ui = gui()
        ui.harnessEdit:SetText(text)
        ui.importArrow.scripts.OnClick(ui.importArrow)
        ui.menu:Find(MySlot.L["CVars (graphics, sound, hardware)"]):Click()
        ui.importButton.scripts.OnClick()
        ui.addon.Dialogs.MYSLOT_MSGBOX.OnAccept()
        T.assert.same({ graphicsQuality = "7", farclip = "5000", graphicsShadowQuality = "1",
            graphicsSSAO = "2", shadowTextureSize = "1500" }, values())

        local backup = MySlot:Import(ui.MyslotExports.backups[1].value, {})
        T.assert.same(before, values_by_name(backup.cvar))
        -- As if the import could not put these back.
        stub.cvars.graphicsSSAO.value = "7"
        stub.cvars.shadowTextureSize.value = "7024"
        MySlot:RecoverData(backup, { actionOpt = opt })
        T.assert.same(before, values())
    end))

    T.it("lets an imported graphics level set the CVars behind it", ci(function(stub)
        local values = preset_client(stub)
        local entries = { { name = "graphicsShadowQuality", value = "7" } }
        MySlot:ApplyCVars(entries, { system = true })
        T.assert.equal("7024", stub.cvars.shadowTextureSize.value)

        stub.cvars.graphicsShadowQuality.value = "1"
        stub.cvars.shadowTextureSize.value = "1500"
        entries[2] = { name = "graphicsQuality", value = "7" }
        MySlot:ApplyCVars(entries, { system = true })
        T.assert.same({ graphicsQuality = "7", graphicsShadowQuality = "7", shadowTextureSize = "7024",
            graphicsSSAO = "2", farclip = "1000" }, values())
    end))

    T.it("returns a CVar to its old value when a preset changed it and the profile's is rejected", ci(function(stub)
        local values = preset_client(stub)
        stub.cvars.graphicsShadowQuality.value = "2"
        stub.cvars.shadowTextureSize.value = "2024"
        local set = C_CVar.SetCVar
        _G.C_CVar = {
            GetCVarInfo = C_CVar.GetCVarInfo,
            SetCVar = function(name, value)
                if value == "bad" then return false end
                return set(name, value)
            end,
        }
        local applied, skipped, failed, stopped = MySlot:ApplyCVars({
            { name = "farclip", value = "bad" },
            { name = "graphicsShadowQuality", value = "bad" },
            { name = "graphicsQuality", value = "7" },
        }, { system = true })
        T.assert.same({ 1, 0, 2, false }, { applied, skipped, failed, stopped })
        T.assert.same({ graphicsQuality = "7", graphicsShadowQuality = "2", graphicsSSAO = "2",
            shadowTextureSize = "2024", farclip = "1000" }, values())
    end))

    T.it("stops applying CVars for good when combat starts during a yield", ci(function(stub)
        local rows, entries = {}, {}
        for i = 1, 120 do
            rows[i] = { ("cameraTest%03d"):format(i), "0", "0", "Game" }
            entries[i] = { name = rows[i][1], value = "1" }
        end
        catalog(stub, rows)
        local import = coroutine.create(function()
            MySlot:RecoverData({ cvar = entries }, { actionOpt = options(false) })
        end)
        while #stub.cvar_writes == 0 do assert(coroutine.resume(import)) end
        T.assert.equal("suspended", coroutine.status(import))
        local written = #stub.cvar_writes
        stub.in_combat = true
        assert(coroutine.resume(import))
        T.assert.equal("dead", coroutine.status(import))
        T.assert.equal(written, #stub.cvar_writes)
        T.assert.is_true(notices(stub, "Import stopped: you entered combat"))
        T.assert.is_false(notices(stub, "All slots were restored"))
    end))

    T.it("reports unreadable CVars but still exports, unless the import needs them", ci(function(stub)
        local rows = { { "cameraDistanceMaxZoomFactor", "2.6", "1.9", "Game" } }
        for i = 1, 12 do rows[#rows + 1] = { "cameraTest" .. i, "1", "0", "Game" } end
        catalog(stub, rows)
        for i = 1, 12 do stub.cvars["cameraTest" .. i].read_error = "broken" end
        local opt = options(false)
        local msg = MySlot:Import(MySlot:Export(opt), {})
        T.assert.same({ cameraDistanceMaxZoomFactor = "2.6" }, values_by_name(msg.cvar))
        T.assert.is_true(notices(stub, "Could not read CVar cameraTest1: "))
        T.assert.is_true(notices(stub, "...and 2 more CVar messages"))
        T.assert.is_true(notices(stub, "12 CVars could not be read"))

        opt.backupCVars = { { name = "cameraTest1", value = "1" } }
        T.assert.equal(nil, MySlot:Export(opt))
    end))

    T.it("fails the backup when a CVar that an imported preset may change is unreadable", ci(function(stub)
        preset_client(stub)
        stub.cvars.farclip.read_error = "broken"
        local opt = options(true)
        opt.ignoreSystemCVars = false
        T.assert.not_nil(MySlot:Export(opt))
        opt.backupCVars = { { name = "shadowTextureSize", value = "7024" } }
        T.assert.not_nil(MySlot:Export(opt))

        opt.backupCVars = { { name = "graphicsQuality", value = "7" } }
        T.assert.equal(nil, MySlot:Export(opt))
        T.assert.is_true(notices(stub, "Could not read CVar farclip: "))

        -- The preset is not applied when its kind is not selected.
        opt.ignoreCVars, opt.ignoreSystemCVars = false, true
        T.assert.not_nil(MySlot:Export(opt))
    end))

    T.it("round-trips a real CVar and always restores its original value", function()
        if not Host.in_wow then T.skip("in-game only") end
        if not MySlot:IsCVarSupported() then T.skip("CVar API unavailable") end
        local original
        for _, entry in ipairs(MySlot:GetCVars() or {}) do
            if entry.name == "autoLootDefault" then original = entry.value end
        end
        if original == nil then T.skip("autoLootDefault is not safely writable on this client") end
        local ok, err = T.safe_run(function()
            local opt = options(false)
            local profile = MySlot:Import(MySlot:Export(opt), {})
            T.assert.not_nil(profile)
            local other = original == "1" and "0" or "1"
            T.assert.equal(1, MySlot:ApplyCVars({ { name = "autoLootDefault", value = other } }))
            MySlot:RecoverData(profile, { actionOpt = opt })
            local value = C_CVar and C_CVar.GetCVarInfo or _G.GetCVarInfo
            T.assert.equal(original, value("autoLootDefault"))
        end)
        local restored = MySlot:ApplyCVars({ { name = "autoLootDefault", value = original } })
        T.assert.equal(1, restored, "failed to restore original autoLootDefault")
        if not ok then error(err, 0) end
    end)
end)
