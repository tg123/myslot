-- Macro restore must survive macro index shifts (issue #142).
--
-- WoW keeps account macros (1..MAX_ACCOUNT_MACROS) and character macros
-- (MAX_ACCOUNT_MACROS+1..) sorted by name, so CreateMacro can move existing
-- macros to new indices. Action slots follow the macro, but any index cached
-- before the create now points at a different macro. These CI-only cases
-- emulate that behaviour on top of the WoW stubs and drive RecoverData.

local _, MySlot = ...
local T = MySlot.test
local Host = MySlot.host

if Host.in_wow then return end

local S = _G.WowStub
local MAX_ACCOUNT = _G.Constants.MacroConsts.MAX_ACCOUNT_MACROS
local MAX_CHARACTER = _G.Constants.MacroConsts.MAX_CHARACTER_MACROS

-- Re-sort one macro range by name, keeping action slots attached to the same
-- macro (as the real client does) and returning the new index of `track`.
local function resort(first, last, track)
    local list = {}
    for i = first, last do
        if S.macros[i] then
            list[#list + 1] = { m = S.macros[i], old = i }
            S.macros[i] = nil
        end
    end
    table.sort(list, function(a, b)
        local na, nb = a.m.name:lower(), b.m.name:lower()
        if na == nb then return a.old < b.old end
        return na < nb
    end)

    local remap, tracked = {}, nil
    for n, e in ipairs(list) do
        local id = first + n - 1
        S.macros[id] = e.m
        remap[e.old] = id
        if e.m == track then tracked = id end
    end
    for _, a in pairs(S.action_bars) do
        if a.type == "macro" and remap[a.index] then
            a.index = remap[a.index]
        end
    end
    return tracked
end

local function create_macro(name, icon, body, perCharacter)
    local first = perCharacter and MAX_ACCOUNT + 1 or 1
    local last = perCharacter and MAX_ACCOUNT + MAX_CHARACTER or MAX_ACCOUNT
    local m = { name = name, icon = icon, body = body }
    -- Park it in a free slot, then let resort() move it into name order.
    for i = first, last do
        if not S.macros[i] then
            S.macros[i] = m
            return resort(first, last, m)
        end
    end
end

local function count_macros()
    local g, c = 0, 0
    for i in pairs(S.macros) do
        if i <= MAX_ACCOUNT then g = g + 1 else c = c + 1 end
    end
    return g, c
end

local function with_macro_api(fn)
    local names = { "CreateMacro", "GetNumMacros", "PickupMacro", "PickupAction",
        "PlaceAction", "GetCursorInfo", "ClearCursor", "C_Timer" }
    local saved = {}
    for _, k in ipairs(names) do saved[k] = _G[k] end

    local cursor = nil
    _G.CreateMacro = create_macro
    _G.GetNumMacros = count_macros
    _G.PickupMacro = function(id)
        cursor = S.macros[id] and { type = "macro", index = id } or nil
    end
    _G.PickupAction = function(slot)
        local a = S.action_bars[slot]
        S.action_bars[slot] = nil
        cursor = a and { type = a.type, index = a.index } or nil
    end
    _G.PlaceAction = function(slot)
        if cursor then
            S.action_bars[slot] = { type = cursor.type, index = cursor.index }
            cursor = nil
        end
    end
    _G.GetCursorInfo = function()
        if cursor then return cursor.type, cursor.index end
    end
    _G.ClearCursor = function() cursor = nil end

    Host.reset()
    local ok, err = pcall(fn)
    for _, k in ipairs(names) do _G[k] = saved[k] end
    if not ok then error(err, 0) end
end

local function export_opt()
    return {
        ignoreActionBars = {},
        ignoreMacros = {},
        ignoreBinding = true,
        ignorePetActionBar = true,
        ignoreCooldownManager = true,
    }
end

local function recover_opt()
    local o = export_opt()
    o.ignoreClickBindings = true
    return { actionOpt = o }
end

-- Export from a "source" character whose bars hold the given macros (slot n
-- holds macro n), then wipe state so the caller can seed the target.
local function export_bars(macros)
    for i, m in ipairs(macros) do
        S.macros[i] = { name = m, icon = "INV_MISC_QUESTIONMARK", body = "/say " .. m }
        S.action_bars[i] = { type = "macro", index = i }
    end
    local msg = MySlot:Import(MySlot:Export(export_opt()), { force = true })
    T.assert.not_nil(msg)
    Host.reset()
    return msg
end

local function seed_macro(name)
    return create_macro(name, "INV_MISC_QUESTIONMARK", "/say " .. name)
end

local function macro_on_slot(slot)
    local a = S.action_bars[slot]
    T.assert.not_nil(a, "slot " .. slot .. " is empty")
    T.assert.equal("macro", a.type)
    return S.macros[a.index] and S.macros[a.index].name
end

T.describe("Macro restore across index shifts (issue #142)", function()

    T.it("places existing macros correctly after creating one that sorts before them", function()
        with_macro_api(function()
            local msg = export_bars({ "Alpha", "Zeta" })

            -- Target already has Zeta at index 1; Alpha is missing, so the
            -- import creates it at index 1 and pushes Zeta to index 2.
            seed_macro("Zeta")
            MySlot:RecoverData(msg, recover_opt())

            T.assert.equal("Alpha", macro_on_slot(1))
            T.assert.equal("Zeta", macro_on_slot(2))
        end)
    end)

    T.it("places macros correctly when another addon creates a macro mid-import", function()
        with_macro_api(function()
            local msg = export_bars({ "Alpha", "Zeta" })
            seed_macro("Alpha")
            seed_macro("Zeta")

            -- RecoverData runs across frames; once the first macro is on the
            -- bar, an "other addon" (e.g. Naowh) creates Beta between frames,
            -- shifting Zeta from index 2 to 3.
            local injected = false
            _G.C_Timer = {
                After = function(_, cb)
                    if not injected and S.action_bars[1] then
                        injected = true
                        seed_macro("Beta")
                    end
                    cb()
                end,
            }

            local done
            MySlot:RunAsync(function()
                MySlot:RecoverData(msg, recover_opt())
            end, nil, function(ok) done = ok end)

            T.assert.is_true(injected, "external macro was never injected")
            T.assert.equal(true, done)
            T.assert.equal("Alpha", macro_on_slot(1))
            T.assert.equal("Zeta", macro_on_slot(2))
        end)
    end)

    T.it("does not duplicate a macro another addon creates mid-import", function()
        with_macro_api(function()
            local msg = export_bars({ "Alpha", "Zeta" })
            seed_macro("Alpha")

            -- Zeta is missing when the index is built, but another addon
            -- creates it between frames; the cache miss must be refreshed.
            local injected = false
            _G.C_Timer = {
                After = function(_, cb)
                    if not injected and S.action_bars[1] then
                        injected = true
                        seed_macro("Zeta")
                    end
                    cb()
                end,
            }

            local done
            MySlot:RunAsync(function()
                MySlot:RecoverData(msg, recover_opt())
            end, nil, function(ok) done = ok end)

            T.assert.is_true(injected, "external macro was never injected")
            T.assert.equal(true, done)
            local zetas = 0
            for _, m in pairs(S.macros) do
                if m.name == "Zeta" then zetas = zetas + 1 end
            end
            T.assert.equal(1, zetas)
            T.assert.equal("Zeta", macro_on_slot(2))
        end)
    end)
end)

T.describe("Action bars are left alone in combat (issue #157)", function()

    -- Runs fn, then leaves combat even when it fails.
    local function in_combat_safe(fn)
        local ok, err = pcall(fn)
        S.in_combat = false
        if not ok then error(err, 0) end
    end

    T.it("stops an import that combat interrupts between frames", function()
        with_macro_api(function()
            in_combat_safe(function()
                local msg = export_bars({ "Alpha", "Zeta" })

                -- Combat starts once the first macro is on the bar.
                _G.C_Timer = {
                    After = function(_, cb)
                        if S.action_bars[1] then S.in_combat = true end
                        cb()
                    end,
                }

                local done
                MySlot:RunAsync(function()
                    MySlot:RecoverData(msg, recover_opt())
                end, nil, function(ok) done = ok end)

                T.assert.equal(true, done)
                T.assert.equal("Alpha", macro_on_slot(1))
                T.assert.equal(nil, S.action_bars[2], "slot placed in combat")
                T.assert.is_true(S.printed[#S.printed]:find("Import stopped", 1, true) ~= nil,
                    S.printed[#S.printed])
            end)
        end)
    end)

    T.it("stops an import that combat interrupts while indexing macros", function()
        with_macro_api(function()
            in_combat_safe(function()
                local msg = export_bars({ "Alpha", "Zeta" })

                -- The first yield is inside BuildMacroIndex, before any
                -- macro is created or action placed.
                _G.C_Timer = {
                    After = function(_, cb)
                        S.in_combat = true
                        cb()
                    end,
                }

                local done
                MySlot:RunAsync(function()
                    MySlot:RecoverData(msg, recover_opt())
                end, nil, function(ok) done = ok end)

                T.assert.equal(true, done)
                T.assert.equal(nil, next(S.macros), "macro created in combat")
                T.assert.equal(nil, next(S.action_bars), "action placed in combat")
                T.assert.is_true(S.printed[#S.printed]:find("Import stopped", 1, true) ~= nil,
                    S.printed[#S.printed])
            end)
        end)
    end)

    T.it("stops an export that combat interrupts between action bars", function()
        with_macro_api(function()
            in_combat_safe(function()
                -- A macro with a subtype on bar 2 is read through the
                -- protected PickupAction/PlaceAction.
                S.macros[1] = { name = "Alpha", icon = "INV_MISC_QUESTIONMARK", body = "/say Alpha" }
                S.action_bars[13] = { type = "macro", index = 1, subType = "spell" }

                local pickup, place = _G.PickupAction, _G.PlaceAction
                local protectedInCombat = 0
                _G.PickupAction = function(...)
                    if S.in_combat then protectedInCombat = protectedInCombat + 1 end
                    return pickup(...)
                end
                _G.PlaceAction = function(...)
                    if S.in_combat then protectedInCombat = protectedInCombat + 1 end
                    return place(...)
                end

                -- Combat starts during the yield after bar 1.
                _G.C_Timer = {
                    After = function(_, cb)
                        S.in_combat = true
                        cb()
                    end,
                }

                local done, result = nil, "unset"
                MySlot:RunAsync(function()
                    result = MySlot:Export(export_opt())
                end, nil, function(ok) done = ok end)

                T.assert.equal(true, done)
                T.assert.equal(nil, result)
                T.assert.equal(0, protectedInCombat, "protected action call in combat")
                T.assert.equal("Alpha", macro_on_slot(13))
                T.assert.is_true(S.printed[#S.printed]:find("Export is not allowed", 1, true) ~= nil,
                    S.printed[#S.printed])
            end)
        end)
    end)

    T.it("refuses to export or clear action bars in combat", function()
        with_macro_api(function()
            in_combat_safe(function()
                S.macros[1] = { name = "Alpha", icon = "INV_MISC_QUESTIONMARK", body = "/say Alpha" }
                S.action_bars[1] = { type = "macro", index = 1 }
                S.in_combat = true

                T.assert.equal(nil, MySlot:Export(export_opt()))
                MySlot:Clear("ACTION", { [1] = true })
                MySlot:RecoverData({ slot = {} }, recover_opt())
                T.assert.equal("Alpha", macro_on_slot(1))
            end)
        end)
    end)
end)
