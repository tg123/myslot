local _, MySlot = ...
local T = MySlot.test
local Host = MySlot.host
local Proto = MySlot.luapb.load_proto_ast(MySlot.ast)

local PRESETS = 3

local function options(ignoreEditMode)
    local opt = {
        ignoreActionBars = {},
        ignoreMacros = { ACCOUNT = true, CHARACTOR = true },
        ignoreBinding = true,
        ignorePetActionBar = true,
        ignoreCooldownManager = true,
        ignoreClickBindings = true,
        ignoreEditMode = ignoreEditMode,
    }
    for i = 1, 15 do opt.ignoreActionBars[i] = true end
    return opt
end

local function ci(fn)
    return function()
        if Host.in_wow then T.skip("CI-only (stub-backed)") end
        Host.reset()
        local systems, interface, show = Enum.EditModeSystem, _G.WowStub.interface_version, MySlot.ShowPopup
        local popups = {}
        MySlot.ShowPopup = function(_, which) popups[#popups + 1] = which end
        local ok, err = pcall(fn, _G.WowStub, popups)
        MySlot:AnnounceEditModePending(true)
        _G.Enum.EditModeSystem, _G.WowStub.interface_version, MySlot.ShowPopup = systems, interface, show
        _G.WowStub.edit_default, _G.ACTION_BARS_RELATIVE_TO_BASE_POSITIONING = nil, nil
        if not ok then error(err, 0) end
    end
end

-- A saved layout like the modern preset, with every element moved to x.
local function layout(stub, name, layoutType, x)
    local result = stub.default_edit_presets()[1]
    result.layoutIndex, result.layoutName, result.layoutType = nil, name, layoutType
    for _, info in ipairs(result.systems) do
        info.anchorInfo.relativeTo = "UIParent"
        info.anchorInfo.offsetX = x
        info.isInDefaultPosition = false
    end
    return result
end

local function find(result, system, systemIndex)
    for _, info in ipairs(result.systems) do
        if info.system == system and info.systemIndex == systemIndex then return info end
    end
end

local function setting(info, id)
    for _, entry in ipairs(info.settings) do
        if entry.setting == id then return entry.value end
    end
end

local function entry_of(stub, source)
    local entry = Proto.EditMode()
    entry.layout = stub.encode_edit_layout(source)
    entry.interface = stub.interface_version
    local systems = {}
    for name, id in pairs(Enum.EditModeSystem) do
        local system = Proto.EditModeSystem()
        system.id, system.name = id, name
        systems[#systems + 1] = system
    end
    entry.system = systems
    return entry
end

local function printed(stub, text)
    for _, msg in ipairs(stub.printed) do
        if msg:find(text, 1, true) then return true end
    end
    return false
end

local function import(stub, source)
    local ok = MySlot:ImportEditModeLayout(entry_of(stub, source))
    return ok, stub.edit_layouts[#stub.edit_layouts]
end

T.describe("Edit Mode layouts", function()
    T.it("exports the active layout and imports it as an active 'Myslot' layout", ci(function(stub, popups)
        stub.edit_layouts = {
            layout(stub, "Shared", 1, 111),
            layout(stub, "Private name", 2, 222),
        }
        stub.edit_active = PRESETS + 2
        local text = MySlot:Export(options(false))
        local msg = MySlot:Import(text, {})
        T.assert.not_nil(msg)
        T.assert.equal(nil, msg.editMode.layout:find("Private name", 1, true))

        -- Another character with layouts of its own.
        stub.edit_layouts = { layout(stub, "Mine", 1, 1), layout(stub, "Alt", 2, 2) }
        stub.edit_active = PRESETS + 1
        MySlot:RecoverData(msg, { actionOpt = options(false) })

        T.assert.equal(3, #stub.edit_layouts)
        T.assert.equal("Mine", stub.edit_layouts[1].layoutName)
        T.assert.equal(1, find(stub.edit_layouts[1], 1).anchorInfo.offsetX)
        T.assert.equal("Alt", stub.edit_layouts[2].layoutName)
        local saved = stub.edit_layouts[3]
        T.assert.equal("Myslot", saved.layoutName)
        T.assert.equal(2, saved.layoutType)
        T.assert.equal(222, find(saved, 28).anchorInfo.offsetX)
        T.assert.equal(PRESETS + 3, stub.edit_active)
        T.assert.equal("save,added", table.concat(stub.edit_calls, ","))
        T.assert.equal(1, #popups)
        T.assert.equal("MYSLOT_RELOAD_EDIT_MODE", popups[1])
        T.assert.is_false(printed(stub, "don't fit"))
    end))

    T.it("exports an active preset as an ordinary layout", ci(function(stub)
        stub.edit_active = 2
        local entry = MySlot:GetEditModeLayout()
        T.assert.is_true(MySlot:ImportEditModeLayout(entry))
        T.assert.equal(2, stub.edit_layouts[1].layoutType)
        T.assert.equal(20, find(stub.edit_layouts[1], 0, 1).anchorInfo.offsetX)
    end))

    T.it("counts the client's own presets for the active index", ci(function(stub)
        table.remove(stub.edit_presets, 3)
        stub.edit_layouts = { layout(stub, "Mine", 1, 1) }
        T.assert.is_true((import(stub, layout(stub, "x", 2, 5))))
        T.assert.equal(4, stub.edit_active)
    end))

    T.it("does nothing unless selected", ci(function(stub)
        T.assert.equal(nil, MySlot:Import(MySlot:Export(options(nil)), { force = true }).editMode)
        T.assert.equal(nil, MySlot:Import(MySlot:Export(options(true)), { force = true }).editMode)
        local msg = MySlot:Import(MySlot:Export(options(false)), {})
        MySlot:RecoverData(msg, { actionOpt = options(true) })
        MySlot:RecoverData(msg, { actionOpt = options(nil) })
        T.assert.equal(0, #stub.edit_calls)
    end))

    T.it("replaces only the character's earlier 'Myslot' layout", ci(function(stub)
        stub.edit_layouts = {
            layout(stub, "Myslot", 1, 1),
            layout(stub, "Myslot", 2, 2),
            layout(stub, "Alt", 2, 3),
        }
        stub.edit_active = PRESETS + 3
        T.assert.is_true((import(stub, layout(stub, "x", 2, 99))))
        T.assert.equal(3, #stub.edit_layouts)
        T.assert.equal(1, find(stub.edit_layouts[1], 1).anchorInfo.offsetX)
        T.assert.equal(99, find(stub.edit_layouts[2], 1).anchorInfo.offsetX)
        T.assert.equal(3, find(stub.edit_layouts[3], 1).anchorInfo.offsetX)
        T.assert.equal(PRESETS + 2, stub.edit_active)
        T.assert.equal("save,active", table.concat(stub.edit_calls, ","))
    end))

    T.it("skips a new layout when the character has the maximum, but still replaces", ci(function(stub)
        for i = 1, 5 do stub.edit_layouts[i] = layout(stub, "Alt " .. i, 2, i) end
        T.assert.is_false((import(stub, layout(stub, "x", 2, 99))))
        T.assert.equal(0, #stub.edit_calls)
        T.assert.is_true(printed(stub, "maximum number of layouts (5)"))

        stub.edit_layouts[4].layoutName = "Myslot"
        T.assert.is_true((import(stub, layout(stub, "x", 2, 99))))
        T.assert.equal(5, #stub.edit_layouts)
    end))

    T.it("refuses in combat and while Edit Mode is open", ci(function(stub)
        stub.in_combat = true
        T.assert.is_false((import(stub, layout(stub, "x", 2, 9))))
        stub.in_combat, stub.edit_shown = false, true
        T.assert.is_false((import(stub, layout(stub, "x", 2, 9))))
        T.assert.equal(0, #stub.edit_calls)
        T.assert.equal(2, #stub.printed)
    end))

    T.it("keeps Blizzard's manager from handling the update, even after an error", ci(function(stub)
        T.assert.is_true((import(stub, layout(stub, "x", 2, 9))))
        T.assert.equal(0, stub.edit_manager_updates)
        T.assert.is_true(stub.edit_event_registered)

        stub.edit_save_error = "boom"
        T.assert.is_false((import(stub, layout(stub, "x", 2, 9))))
        T.assert.is_true(stub.edit_event_registered)
        T.assert.is_true(printed(stub, "boom"))
    end))

    T.it("matches elements by name when their numbers differ", ci(function(stub)
        local source = layout(stub, "x", 2, 50)
        find(source, 28).system = 26
        local current = Enum.EditModeSystem
        _G.Enum.EditModeSystem = { ActionBar = 0, CastBar = 1, Minimap = 2, LossOfControl = 26 }
        local entry = entry_of(stub, source)
        _G.Enum.EditModeSystem = current

        T.assert.is_true(MySlot:ImportEditModeLayout(entry))
        local saved = stub.edit_layouts[1]
        T.assert.equal(nil, find(saved, 26))
        T.assert.equal(50, find(saved, 28).anchorInfo.offsetX)
    end))

    T.it("fills in missing elements from this game's default preset and skips unknown ones", ci(function(stub)
        stub.interface_version, stub.edit_default = 11509, 1
        local source = layout(stub, "x", 2, 50)
        for i, info in ipairs(source.systems) do
            if info.system == 1 then table.remove(source.systems, i) break end
        end
        table.insert(source.systems, { system = 77, settings = {}, isInDefaultPosition = true,
            anchorInfo = source.systems[1].anchorInfo })

        local ok, saved = import(stub, source)
        T.assert.is_true(ok)
        T.assert.equal(11, #saved.systems)
        T.assert.equal(20, find(saved, 1).anchorInfo.offsetX)
        T.assert.equal(50, find(saved, 0, 1).anchorInfo.offsetX)
        T.assert.is_true(printed(stub, "1 Edit Mode element(s)"))
    end))

    T.it("only imports layouts from the same game, whatever the patch", ci(function(stub)
        local cases = {
            { 120107, 11509, false }, { 16001, 11509, false }, { 11509, 16001, false },
            { 120107, 16001, false }, { 50504, 20506, false },
            { 110000, 120107, true }, { 11508, 11509, true }, { 16001, 16002, true },
        }
        for _, case in ipairs(cases) do
            stub.interface_version = case[1]
            local entry = entry_of(stub, layout(stub, "x", 2, 50))
            stub.interface_version, stub.edit_calls, stub.printed = case[2], {}, {}
            local label = case[1] .. " to " .. case[2]
            T.assert.equal(case[3], MySlot:ImportEditModeLayout(entry), label)
            T.assert.equal(case[3], #stub.edit_calls > 0, label)
            T.assert.equal(not case[3], printed(stub, "different game version"), label)
        end
        T.assert.is_false(MySlot:ImportEditModeLayout(Proto.EditMode()))
    end))

    T.it("puts elements with unusable anchors at their default", ci(function(stub)
        local bad = {
            { "point", "MIDDLE" }, { "relativePoint", 5 }, { "relativeTo", "NoSuchFrame" },
            { "relativeTo", "WowStub" }, { "relativeTo", "MinimapContainer" },
            { "offsetX", 1e9 }, { "offsetY", "1" },
        }
        for _, case in ipairs(bad) do
            local source = layout(stub, "x", 2, 50)
            find(source, 1).anchorInfo[case[1]] = case[2]
            local ok, saved = import(stub, source)
            T.assert.is_true(ok)
            local cast = find(saved, 1)
            T.assert.equal(10, cast.anchorInfo.offsetX, case[1])
            T.assert.equal("UIParent", cast.anchorInfo.relativeTo)
            T.assert.is_true(cast.isInDefaultPosition)
            T.assert.equal(50, find(saved, 28).anchorInfo.offsetX)
        end
        -- NaN can't be written in the stub's string, so check it on the decoded table.
        local decode = C_EditMode.ConvertStringToLayoutInfo
        _G.C_EditMode.ConvertStringToLayoutInfo = function(text)
            local source = decode(text)
            find(source, 1).anchorInfo.offsetX = 0 / 0
            return source
        end
        local ok, saved = import(stub, layout(stub, "x", 2, 50))
        _G.C_EditMode.ConvertStringToLayoutInfo = decode
        T.assert.is_true(ok)
        T.assert.equal(10, find(saved, 1).anchorInfo.offsetX)
    end))

    T.it("breaks anchor loops, including ones through default anchors", ci(function(stub)
        local source = layout(stub, "x", 2, 50)
        find(source, 1).anchorInfo.relativeTo = "LossOfControlFrame"
        find(source, 28).anchorInfo.relativeTo = "CastBar"
        find(source, 2).anchorInfo.relativeTo = "MinimapCluster"
        local ok, saved = import(stub, source)
        T.assert.is_true(ok)
        for _, system in ipairs({ 1, 28 }) do
            T.assert.equal("UIParent", find(saved, system).anchorInfo.relativeTo)
        end
        T.assert.equal("MinimapContainer", find(saved, 2).anchorInfo.relativeTo)

        -- The second bar is missing from the profile and hangs off the main bar.
        source = layout(stub, "x", 2, 50)
        table.remove(source.systems, 2)
        find(source, 0, 1).anchorInfo.relativeTo = "SecondBar"
        ok, saved = import(stub, source)
        T.assert.is_true(ok)
        T.assert.equal("UIParent", find(saved, 0, 1).anchorInfo.relativeTo)
        T.assert.equal("MainBar", find(saved, 0, 2).anchorInfo.relativeTo)

        -- A chain that isn't a loop is kept.
        source = layout(stub, "x", 2, 50)
        find(source, 1).anchorInfo.relativeTo = "LossOfControlFrame"
        ok, saved = import(stub, source)
        T.assert.is_true(ok)
        T.assert.equal("LossOfControlFrame", find(saved, 1).anchorInfo.relativeTo)
    end))

    T.it("breaks loops through a cast bar locked to the player frame", ci(function(stub)
        -- Either element's setting locks the cast bar.
        for _, locked in ipairs({ { 1 }, { 3, 1 } }) do
            local source = layout(stub, "x", 2, 50)
            find(source, locked[1], locked[2]).settings = { { setting = 1, value = 1 } }
            find(source, 3, 1).anchorInfo.relativeTo = "CastBar"
            stub.printed = {}
            local ok, saved = import(stub, source)
            T.assert.is_true(ok)
            T.assert.equal("UIParent", find(saved, 3, 1).anchorInfo.relativeTo)
            T.assert.equal(0, setting(find(saved, 1), 1))
            T.assert.equal(0, setting(find(saved, 3, 1), 1))
            T.assert.is_true(printed(stub, "2 Edit Mode element(s)"))
        end

        -- An unlocked cast bar isn't tied to the player frame.
        local source = layout(stub, "x", 2, 50)
        find(source, 3, 1).anchorInfo.relativeTo = "CastBar"
        local _, saved = import(stub, source)
        T.assert.equal("CastBar", find(saved, 3, 1).anchorInfo.relativeTo)
    end))

    -- Imports a layout with one element anchored to relativeTo and another, whose saved
    -- anchor is UIParent, in its default position or not. Returns the first one as saved.
    local function import_pair(stub, first, relativeTo, second, isDefault)
        local source = layout(stub, "x", 2, 50)
        find(source, first[1], first[2]).anchorInfo.relativeTo = relativeTo
        find(source, second[1], second[2]).isInDefaultPosition = isDefault
        stub.printed = {}
        local ok, saved = import(stub, source)
        T.assert.is_true(ok)
        T.assert.equal(isDefault, find(saved, second[1], second[2]).isInDefaultPosition)
        return find(saved, first[1], first[2])
    end

    T.it("breaks loops through a default pet frame, which hangs off the player frame", ci(function(stub)
        local player, pet = { 3, 1 }, { 3, 8 }
        local saved = import_pair(stub, player, "PetFrame", pet, true)
        T.assert.equal("UIParent", saved.anchorInfo.relativeTo)
        T.assert.is_true(saved.isInDefaultPosition)
        T.assert.is_true(printed(stub, "1 Edit Mode element(s)"))

        saved = import_pair(stub, player, "PetFrame", pet, false)
        T.assert.equal("PetFrame", saved.anchorInfo.relativeTo)
        T.assert.is_false(printed(stub, "don't fit"))

        saved = import_pair(stub, player, "UIParent", pet, true)
        T.assert.equal(50, saved.anchorInfo.offsetX)
        T.assert.is_false(printed(stub, "don't fit"))
    end))

    T.it("breaks loops through default bars where they are stacked on the main bar", ci(function(stub)
        local main, bar = { 0, 3 }, { 0, 4 }
        local saved = import_pair(stub, main, "MultiBarBottomLeft", bar, true)
        T.assert.equal("MultiBarBottomLeft", saved.anchorInfo.relativeTo)

        _G.ACTION_BARS_RELATIVE_TO_BASE_POSITIONING = true
        saved = import_pair(stub, main, "MultiBarBottomLeft", bar, true)
        T.assert.equal("UIParent", saved.anchorInfo.relativeTo)
        T.assert.is_true(printed(stub, "1 Edit Mode element(s)"))
        saved = import_pair(stub, main, "MultiBarBottomLeft", bar, false)
        T.assert.equal("MultiBarBottomLeft", saved.anchorInfo.relativeTo)
    end))

    T.it("breaks loops through a default anchor inside another element", ci(function(stub)
        local minimap, queue = { 2 }, { 27 }
        local saved = import_pair(stub, minimap, "QueueStatusButton", queue, true)
        T.assert.equal("MinimapContainer", saved.anchorInfo.relativeTo)
        T.assert.is_true(printed(stub, "1 Edit Mode element(s)"))
        saved = import_pair(stub, minimap, "QueueStatusButton", queue, false)
        T.assert.equal("QueueStatusButton", saved.anchorInfo.relativeTo)
    end))

    T.it("keeps the cast bar locked when the lock isn't part of a loop", ci(function(stub)
        -- No loop, an unusable saved anchor, and a loop through the saved anchor only.
        for _, relativeTo in ipairs({ "UIParent", "NoSuchFrame", "LossOfControlFrame" }) do
            local source = layout(stub, "x", 2, 50)
            for _, info in ipairs({ find(source, 1), find(source, 3, 1) }) do
                info.settings = { { setting = 1, value = 1 } }
            end
            find(source, 1).anchorInfo.relativeTo = relativeTo
            find(source, 28).anchorInfo.relativeTo = "CastBar"
            local ok, saved = import(stub, source)
            T.assert.is_true(ok)
            T.assert.equal(1, setting(find(saved, 1), 1), relativeTo)
            T.assert.equal(1, setting(find(saved, 3, 1), 1), relativeTo)
            T.assert.equal(50, find(saved, 3, 1).anchorInfo.offsetX)
        end
    end))

    T.it("keeps the default for chat sizes outside Blizzard's limits", ci(function(stub)
        -- Width and height as hundreds and the rest, then the saved result.
        local cases = {
            { { 0, 0, 0, 0 }, { 4, 30, 1, 70 } },
            { { 2, 49, 1, 19 }, { 4, 30, 1, 70 } },
            { { 8, 1, 9, 0 }, { 4, 30, 1, 70 } },
            { { 0, 0, 3, 5 }, { 4, 30, 3, 5 } },
            { { 2, 50, 8, 0 }, { 2, 50, 8, 0 } },
        }
        for _, case in ipairs(cases) do
            local source = layout(stub, "x", 2, 50)
            for _, entry in ipairs(find(source, 8).settings) do
                entry.value = case[1][entry.setting + 1]
            end
            local _, saved = import(stub, source)
            for i, value in ipairs(case[2]) do
                T.assert.equal(value, setting(find(saved, 8), i - 1))
            end
        end
    end))

    T.it("resets an element whose second anchor is unusable", ci(function(stub)
        local source = layout(stub, "x", 2, 50)
        local second = { point = "TOP", relativeTo = "UIParent", relativePoint = "TOP", offsetX = 7, offsetY = 0 }
        find(source, 28).anchorInfo2 = second
        local _, saved = import(stub, source)
        T.assert.equal(50, find(saved, 28).anchorInfo.offsetX)
        T.assert.equal(7, find(saved, 28).anchorInfo2.offsetX)
        T.assert.is_false(printed(stub, "don't fit"))

        second.relativeTo = "NoSuchFrame"
        _, saved = import(stub, source)
        T.assert.equal(10, find(saved, 28).anchorInfo.offsetX)
        T.assert.equal(nil, find(saved, 28).anchorInfo2)
        T.assert.is_true(find(saved, 28).isInDefaultPosition)
        T.assert.is_true(printed(stub, "1 Edit Mode element(s)"))
    end))

    T.it("doesn't refuse a layout over the game's own default positions", ci(function(stub)
        for _, preset in ipairs(stub.edit_presets) do
            find(preset, 1).anchorInfo.relativeTo = "LossOfControlFrame"
            find(preset, 28).anchorInfo.relativeTo = "CastBar"
        end
        local source = layout(stub, "x", 2, 50)
        for i = #source.systems, 1, -1 do
            local system = source.systems[i].system
            if system == 1 or system == 28 then table.remove(source.systems, i) end
        end
        local ok, saved = import(stub, source)
        T.assert.is_true(ok)
        T.assert.equal("LossOfControlFrame", find(saved, 1).anchorInfo.relativeTo)
        T.assert.equal(50, find(saved, 2).anchorInfo.offsetX)
    end))

    T.it("takes over valid settings only", ci(function(stub)
        local source = layout(stub, "x", 2, 50)
        find(source, 0, 1).settings = {
            { setting = 0, value = 1 }, { setting = 3, value = 9 }, { setting = 42, value = 1 },
        }
        find(source, 0, 2).settings = { { setting = 0, value = 2 }, { setting = 3, value = "9" } }
        find(source, 1).settings = { { setting = 0, value = 3 } }
        local _, saved = import(stub, source)
        T.assert.equal(1, setting(find(saved, 0, 1), 0))
        T.assert.equal(9, setting(find(saved, 0, 1), 3))
        T.assert.equal(nil, setting(find(saved, 0, 1), 42))
        T.assert.equal(0, setting(find(saved, 0, 2), 0))
        T.assert.equal(5, setting(find(saved, 0, 2), 3))
        T.assert.equal(1, setting(find(saved, 1), 0))
    end))

    T.it("keeps a gamepad layout's style where the client has a gamepad preset", ci(function(stub)
        local source = layout(stub, "x", 2, 50)
        source.interfaceStyle = 1
        table.remove(source.systems, 3)
        local _, saved = import(stub, source)
        T.assert.equal(1, saved.interfaceStyle)
        T.assert.equal(30, find(saved, 1).anchorInfo.offsetX)

        table.remove(stub.edit_presets, 3)
        _, saved = import(stub, source)
        T.assert.equal(0, saved.interfaceStyle)
    end))

    T.it("says so when a layout for the other input style can't be made active", ci(function(stub)
        stub.edit_style = 1
        T.assert.is_true((import(stub, layout(stub, "x", 2, 50))))
        T.assert.equal(3, stub.edit_active)
        MySlot:AnnounceEditModePending(true)
        T.assert.is_true(printed(stub, "for keyboard and mouse"))
        T.assert.is_false(printed(stub, "made active"))

        stub.edit_style, stub.printed = 0, {}
        local source = layout(stub, "x", 2, 50)
        source.interfaceStyle = 1
        T.assert.is_true((import(stub, source)))
        MySlot:AnnounceEditModePending(true)
        T.assert.is_true(printed(stub, "for the gamepad interface"))
    end))

    T.it("rejects layouts it can't read without saving anything", ci(function(stub)
        local decode = C_EditMode.ConvertStringToLayoutInfo
        local cases = {
            function() end,
            function() error("bad") end,
            function() return {} end,
            function() return { systems = {} } end,
            function() return { systems = { { system = 99, settings = {} } } } end,
        }
        for _, case in ipairs(cases) do
            _G.C_EditMode.ConvertStringToLayoutInfo = case
            local ok, result = pcall(import, stub, layout(stub, "x", 2, 1))
            _G.C_EditMode.ConvertStringToLayoutInfo = decode
            T.assert.is_true(ok, tostring(result))
            T.assert.is_false(result)
        end
        T.assert.is_false(MySlot:ImportEditModeLayout(Proto.EditMode()))
        T.assert.equal(0, #stub.edit_calls)
    end))

    T.it("tells the user when Blizzard saves its old layouts over the import", ci(function(stub)
        stub.edit_layouts = { layout(stub, "Myslot", 2, 1) }
        stub.edit_manager_info = C_EditMode.GetLayouts()
        T.assert.is_true((import(stub, layout(stub, "x", 2, 99))))
        -- Another addon's save keeps the import, but Blizzard's manager is still stale.
        stub.edit_event_registered = false
        C_EditMode.SaveLayouts(C_EditMode.GetLayouts())
        stub.edit_event_registered = true
        T.assert.is_false(printed(stub, "was lost"))
        C_EditMode.SaveLayouts(stub.edit_manager_info)
        T.assert.is_true(printed(stub, "was lost"))
        T.assert.equal(nil, MySlot:AnnounceEditModePending(true))
    end))

    T.it("notices old layouts saved after repeated imports, even if edited first", ci(function(stub)
        stub.edit_layouts = { layout(stub, "Myslot", 2, 1) }
        stub.edit_manager_info = C_EditMode.GetLayouts()
        T.assert.is_true((import(stub, layout(stub, "x", 2, 50))))
        T.assert.is_true((import(stub, layout(stub, "x", 2, 99))))
        stub.edit_save_error = "boom"
        T.assert.is_false((import(stub, layout(stub, "x", 2, 70))))
        stub.edit_save_error = nil
        stub.edit_manager_info.layouts[1].systems[1].anchorInfo.offsetX = 5
        C_EditMode.SaveLayouts(stub.edit_manager_info)
        T.assert.is_true(printed(stub, "was lost"))
    end))

    T.it("reports no loss when the import is kept or the user changes it later", ci(function(stub)
        -- Importing the same layout again: Blizzard's old layouts hold it as well.
        T.assert.is_true((import(stub, layout(stub, "x", 2, 99))))
        stub.edit_manager_info = C_EditMode.GetLayouts()
        T.assert.is_true((import(stub, layout(stub, "x", 2, 99))))
        C_EditMode.SaveLayouts(stub.edit_manager_info)
        T.assert.is_false(printed(stub, "was lost"))

        -- The manager rereads the layouts, then the user edits and deletes "Myslot".
        T.assert.is_true((import(stub, layout(stub, "x", 2, 50))))
        stub.edit_manager_info = C_EditMode.GetLayouts()
        stub.edit_manager_info.layouts[1].systems[1].anchorInfo.offsetX = 5
        C_EditMode.SaveLayouts(stub.edit_manager_info)
        stub.edit_manager_info.layouts[1] = nil
        C_EditMode.SaveLayouts(stub.edit_manager_info)
        T.assert.is_false(printed(stub, "was lost"))
    end))

    T.it("keeps exporting when the layout can't be read", ci(function(stub)
        stub.edit_active = 50
        local text = MySlot:Export(options(false))
        T.assert.not_nil(text)
        T.assert.is_true(printed(stub, "Could not read the Edit Mode layout"))
    end))

    T.it("only lets an unreadable layout stop an import that changes it, even when forced", ci(function(stub)
        local L = MySlot.L
        local function run(text, force)
            local ui = MySlot.guiHarness(MySlot)
            ui.harnessEdit:SetText(text)
            ui.importArrow.scripts.OnClick(ui.importArrow)
            ui.menu:Find(L["Edit Mode Layout"]):Click()
            if force then ui.menu:Find(L["Force Import"]):Click() end
            ui.importButton.scripts.OnClick()
            ui.addon.Dialogs.MYSLOT_MSGBOX.OnAccept()
            return #ui.MyslotExports.backups
        end
        local withLayout = MySlot:Export(options(false))
        stub.action_bars[1] = { type = "spell", index = 1 }
        local bars = options(true)
        bars.ignoreActionBars[1] = false
        local withoutLayout = MySlot:Export(bars)

        stub.edit_active = 50
        T.assert.equal(0, run(withLayout, true))
        T.assert.equal(0, #stub.edit_calls)
        T.assert.is_true(printed(stub, L["Backup failed"]))

        stub.printed = {}
        T.assert.equal(1, run(withoutLayout))
        T.assert.is_false(printed(stub, L["Backup failed"]))
        T.assert.is_true(printed(stub, L["All slots were restored"]))
        T.assert.equal(0, #stub.edit_calls)

        -- Another game's layout is skipped, so it changes nothing either.
        stub.printed, stub.action_bars, stub.interface_version = {}, {}, 11509
        T.assert.equal(1, run(withLayout))
        T.assert.is_true(printed(stub, "different game version"))
        T.assert.is_true(printed(stub, L["All slots were restored"]))
        T.assert.equal(0, #stub.edit_calls)
    end))

    T.it("is ignored by readers without the field", ci(function(stub)
        local ast = { types = {} }
        for _, node in ipairs(MySlot.ast.types) do
            if not node.name:find("^EditMode") then
                local copy = {}
                for k, value in pairs(node) do copy[k] = value end
                if node.name == "Charactor" then
                    copy.fields = {}
                    for _, field in ipairs(node.fields) do
                        if field.name ~= "editMode" then
                            copy.fields[#copy.fields + 1] = field
                            copy.fields[field.name] = field
                        end
                    end
                end
                ast.types[#ast.types + 1] = copy
                ast.types[copy.name] = copy
            end
        end
        local msg = Proto.Charactor()
        msg.ver, msg.name = 42, "Legacy"
        msg.editMode = entry_of(stub, layout(stub, "x", 2, 1))
        local out = MySlot.luapb.load_proto_ast(ast).Charactor():Parse(msg:Serialize())
        T.assert.equal(42, out.ver)
        T.assert.equal("Legacy", out.name)
    end))

    T.it("is opt-in in the menus, absent from CLEAR and hidden when unsupported", ci(function()
        local label = MySlot.L["Edit Mode Layout"]
        local ui = MySlot.guiHarness(MySlot)
        local opt = options(nil)
        opt.ignoreBindings = { KEYBOARD = true, GAMEPAD = true }
        local found
        for _, item in ipairs(ui.createMenu(opt)) do
            if item.text == label then found = item end
        end
        T.assert.is_true(found.checked())
        T.assert.is_true(ui.allIgnored(opt))
        found.func()
        T.assert.is_false(opt.ignoreEditMode)
        T.assert.is_false(ui.allIgnored(opt))

        ui.importArrow.scripts.OnClick(ui.importArrow)
        local count = 0
        for _, item in ipairs(ui.menu.children) do
            if item.text == label then count = count + 1 end
        end
        T.assert.equal(1, count)

        local api = C_EditMode
        _G.C_EditMode = nil
        local ok, err = pcall(function()
            for _, item in ipairs(ui.createMenu(options(nil))) do
                T.assert.is_false(item.text == label)
            end
        end)
        _G.C_EditMode = api
        if not ok then error(err, 0) end
    end))
end)
