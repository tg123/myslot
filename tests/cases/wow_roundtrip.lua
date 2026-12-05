-- In-game end-to-end tests: seed real WoW state via Host APIs, run the full
-- Export -> Import -> RecoverData pipeline, then verify with raw WoW APIs.
-- These are skipped in CI (Host.in_wow is false) because the recovery path
-- calls PickupItem / PickupMacro / CreateMacro / SetBinding / PlaceAction /
-- SaveBindings etc.; faking all of them defeats the purpose of "verify
-- against the real game".
--
-- Safety: every test wraps its body in snapshot()/restore() inside a pcall
-- so a failure or assertion never leaves the character's bars, macros, or
-- bindings in a mutated state.

local _, MySlot = ...
local T = MySlot.test
local Host = MySlot.host

local function full_opt()
    return {
        ignoreActionBars = {},
        ignoreMacros = {},
        ignoreBinding = false,
        ignorePetActionBar = true,
        ignoreCooldownManager = true, -- dedicated test opts in explicitly
    }
end

local function recover_opt()
    return { actionOpt = full_opt() }
end

local MAX_MACROS = (MAX_ACCOUNT_MACROS or 120) + (MAX_CHARACTER_MACROS or 18)

local function find_macro_by_name(name)
    for i = 1, MAX_MACROS do
        local n, _, body = GetMacroInfo(i)
        if n == name then return i, body end
    end
    return nil
end

-- Every macro the suite creates uses one of these exact prefixes. We match only
-- these (not a broad "^Myslot") so running /myslottest never deletes a player's
-- real macros that happen to start with "Myslot".
local TEST_MACRO_PREFIXES = { "MyslotE2E", "MyslotBar", "MyslotT" }

local function is_test_macro(name)
    if not name then return false end
    for _, prefix in ipairs(TEST_MACRO_PREFIXES) do
        if name:sub(1, #prefix) == prefix then return true end
    end
    return false
end

-- RecoverData never deletes macros (removing a user's macros would be
-- destructive), so snapshot/restore can't reclaim what a test created. Without
-- this purge those macros pile up across runs until the 120-macro account cap
-- fills and CreateMacro starts failing. Collect matches in one pass, then delete
-- highest-index first so the lower indices we still need stay valid.
local function purge_test_macros()
    if not Host.in_wow then return end
    local hits = {}
    for i = 1, MAX_MACROS do
        local n = GetMacroInfo(i)
        if is_test_macro(n) then hits[#hits + 1] = i end
    end
    for j = #hits, 1, -1 do
        DeleteMacro(hits[j])
    end
end

local function in_game(fn)
    return function()
        if not Host.in_wow then T.skip("in-game only") end
        -- Drop any leftover test macros first so they never get baked into the
        -- snapshot (and thus re-created by restore).
        purge_test_macros()
        local snap = Host.snapshot()
        -- T.safe_run is a yield-aware pcall (Lua 5.1 can't yield across a
        -- real pcall). Guarantees restore() runs even on assert failure.
        local ok, err = T.safe_run(fn)
        -- Clean up whatever this test created, then restore the pristine state.
        purge_test_macros()
        Host.restore(snap)
        if not ok then error(err, 0) end
    end
end

-- ---------------------------------------------------------------------------
T.describe("in-game: action bar round-trip (via WoW API)", function()

    T.it("restores an item action slot after Import+RecoverData", in_game(function()
        local SLOT = 1
        local HEARTHSTONE = 6948

        Host.clear_action(SLOT)
        Host.set_action(SLOT, "item", HEARTHSTONE)
        local t, idx = GetActionInfo(SLOT)
        T.assert.equal("item", t)
        T.assert.equal(HEARTHSTONE, idx)

        local text = MySlot:Export(full_opt())
        T.assert.not_nil(text)

        Host.clear_action(SLOT)
        T.assert.equal(nil, GetActionInfo(SLOT))

        local msg = MySlot:Import(text, { force = true })
        T.assert.not_nil(msg)
        MySlot:RecoverData(msg, recover_opt())

        local t2, idx2 = GetActionInfo(SLOT)
        T.assert.equal("item", t2)
        T.assert.equal(HEARTHSTONE, idx2)
    end))

    T.it("clears extra slots not present in the import payload", in_game(function()
        local SLOT_KEEP = 1
        local SLOT_EXTRA = 2
        local HEARTHSTONE = 6948

        Host.clear_action(SLOT_KEEP)
        Host.clear_action(SLOT_EXTRA)
        Host.set_action(SLOT_KEEP, "item", HEARTHSTONE)

        local text = MySlot:Export(full_opt())
        Host.set_action(SLOT_EXTRA, "item", HEARTHSTONE)
        T.assert.not_nil(GetActionInfo(SLOT_EXTRA))

        local msg = MySlot:Import(text, { force = true })
        MySlot:RecoverData(msg, recover_opt())

        T.assert.not_nil(GetActionInfo(SLOT_KEEP))
        T.assert.equal(nil, GetActionInfo(SLOT_EXTRA))
    end))
end)

-- Create a test macro, reclaiming the slot if a previous run left one with
-- the same name behind. Tests should fail (not skip) if the account truly
-- has no macro slots free, otherwise we'd silently green-light a bug.
local function create_test_macro(name, icon, body)
    local existing = find_macro_by_name(name)
    if existing then Host.delete_macro(existing) end
    local id = Host.set_macro(name, icon, body)
    T.assert.not_nil(id, "CreateMacro returned nil for '" .. name ..
        "' (no free macro slots?)")
    -- Classic Era commits a new macro to GetMacroInfo only on the next frame, so
    -- yield once to let it become queryable by name/body before we (or
    -- RecoverData's macro index) look it up. No-op in CI (sync mode).
    T.yield()
    -- Trust the live macro list for the authoritative index: CreateMacro's return
    -- value is NOT the macro index on Classic Era, so deleting/placing by it would
    -- target the wrong macro. find_macro_by_name gives the real index on every
    -- client (and equals CreateMacro's return on retail).
    local index = find_macro_by_name(name)
    T.assert.not_nil(index, "macro '" .. name .. "' not queryable after create")
    return index
end

-- ---------------------------------------------------------------------------
T.describe("in-game: macro round-trip (via WoW API)", function()

    T.it("re-creates a deleted macro after Import+RecoverData", in_game(function()
        -- WoW caps macro names at 16 chars; "MyslotE2E" + 4 digits = 13.
        local NAME = "MyslotE2E" .. math.random(1000, 9999)
        local BODY = "/say myslot-e2e-" .. tostring(math.random(1, 1e9))
        local ICON = "INV_MISC_QUESTIONMARK"

        local id = create_test_macro(NAME, ICON, BODY)
        T.assert.not_nil(find_macro_by_name(NAME))

        local text = MySlot:Export(full_opt())

        Host.delete_macro(id)
        T.assert.equal(nil, find_macro_by_name(NAME))

        local msg = MySlot:Import(text, { force = true })
        T.assert.not_nil(msg)
        MySlot:RecoverData(msg, recover_opt())

        -- Let the macro RecoverData just created commit before querying it.
        T.yield()

        local found_id, found_body = find_macro_by_name(NAME)
        T.assert.not_nil(found_id)
        T.assert.equal(BODY, found_body)
    end))

    T.it("restores a macro placed on an action slot", in_game(function()
        local SLOT = 1
        -- "MyslotBar" + 4 digits = 13 chars, within WoW's 16-char limit.
        local NAME = "MyslotBar" .. math.random(1000, 9999)
        local BODY = "/say bar-" .. tostring(math.random(1, 1e9))

        local mid = create_test_macro(NAME, "INV_MISC_QUESTIONMARK", BODY)
        Host.clear_action(SLOT)
        Host.set_action(SLOT, "macro", mid)
        local t = GetActionInfo(SLOT)
        T.assert.equal("macro", t)

        local text = MySlot:Export(full_opt())

        Host.clear_action(SLOT)
        Host.delete_macro(mid)
        T.assert.equal(nil, find_macro_by_name(NAME))

        local msg = MySlot:Import(text, { force = true })
        MySlot:RecoverData(msg, recover_opt())

        -- Let the macro RecoverData just created commit before querying it.
        T.yield()

        local new_mid, new_body = find_macro_by_name(NAME)
        T.assert.not_nil(new_mid)
        T.assert.equal(BODY, new_body)

        local at, ai = GetActionInfo(SLOT)
        T.assert.equal("macro", at)
        T.assert.equal(new_mid, ai)
    end))

    -- Issue #142: WoW keeps macros sorted by name, so re-creating a macro that
    -- sorts first shifts the later one. Each slot must still get its own macro.
    T.it("places macros correctly when a created macro shifts another (#142)", in_game(function()
        -- "MyslotT" + letter + 4 digits = 12 chars, within WoW's 16-char limit.
        local suffix = tostring(math.random(1000, 9999))
        local NAME_A, NAME_Z = "MyslotTA" .. suffix, "MyslotTZ" .. suffix
        local BODY_A, BODY_Z = "/say a-" .. suffix, "/say z-" .. suffix

        create_test_macro(NAME_A, "INV_MISC_QUESTIONMARK", BODY_A)
        create_test_macro(NAME_Z, "INV_MISC_QUESTIONMARK", BODY_Z)
        -- Index lookups only after both exist: creating Z can't move A, but
        -- read both afterwards to stay independent of the sort order.
        Host.clear_action(1)
        Host.clear_action(2)
        Host.set_action(1, "macro", find_macro_by_name(NAME_A))
        Host.set_action(2, "macro", find_macro_by_name(NAME_Z))

        local text = MySlot:Export(full_opt())

        Host.clear_action(1)
        Host.clear_action(2)
        Host.delete_macro(find_macro_by_name(NAME_A))
        T.yield()
        T.assert.equal(nil, find_macro_by_name(NAME_A))

        local msg = MySlot:Import(text, { force = true })
        MySlot:RecoverData(msg, recover_opt())
        T.yield()

        local function macro_name_on(slot)
            local t, idx = GetActionInfo(slot)
            T.assert.equal("macro", t, "slot " .. slot .. " has no macro")
            return (GetMacroInfo(idx))
        end
        T.assert.equal(NAME_A, macro_name_on(1))
        T.assert.equal(NAME_Z, macro_name_on(2))
    end))
end)

-- ---------------------------------------------------------------------------
-- All-slots round-trip: fill every slot the game accepts an item on, export,
-- wipe, import, verify each slot came back identical. Uses T.yield() between
-- phases so WoW's per-script watchdog ("script ran too long") doesn't fire
-- on Export's full-payload CRC32 or RecoverData's 180 PlaceAction calls.
T.describe("in-game: all action slots round-trip", function()

    T.it("restores every populated slot 1..180", in_game(function()
        local HEARTHSTONE = 6948
        local MAX = 180

        for slot = 1, MAX do
            Host.clear_action(slot)
            if slot % 30 == 0 then T.yield() end
        end

        local expected = {}
        for slot = 1, MAX do
            Host.set_action(slot, "item", HEARTHSTONE)
            local t, idx = GetActionInfo(slot)
            if t == "item" and idx == HEARTHSTONE then
                expected[slot] = true
            end
            if slot % 30 == 0 then T.yield() end
        end
        T.assert.is_true(next(expected) ~= nil,
            "no slots accepted the test item (cannot validate)")

        T.yield()
        local text = MySlot:Export(full_opt())
        T.assert.not_nil(text)

        T.yield()
        for slot in pairs(expected) do Host.clear_action(slot) end
        T.yield()
        for slot in pairs(expected) do
            T.assert.equal(nil, GetActionInfo(slot),
                "slot " .. slot .. " should be cleared before import")
        end

        T.yield()
        local msg = MySlot:Import(text, { force = true })
        T.assert.not_nil(msg)
        T.yield()
        MySlot:RecoverData(msg, recover_opt())
        T.yield()

        local missing = {}
        for slot in pairs(expected) do
            local t, idx = GetActionInfo(slot)
            if t ~= "item" or idx ~= HEARTHSTONE then
                missing[#missing + 1] = ("%d=%s/%s"):format(
                    slot, tostring(t), tostring(idx))
            end
        end
        T.assert.equal(0, #missing,
            "slots failed to round-trip: " .. table.concat(missing, ","))
    end))
end)

-- ---------------------------------------------------------------------------
-- One test per supported slot type. Verifies via raw GetActionInfo that the
-- (type, id) tuple round-trips through Export -> Import -> RecoverData.
-- Skips cleanly when the character lacks a source (e.g. no collected mounts).
T.describe("in-game: slot type round-trip (per type)", function()

    local SLOT = 1

    local function roundtrip(place_fn)
        Host.clear_action(SLOT)
        place_fn(SLOT)
        local before_t, before_i = GetActionInfo(SLOT)
        if not before_t then T.skip("could not place test action on slot") end

        local text = MySlot:Export(full_opt())
        T.assert.not_nil(text)

        Host.clear_action(SLOT)
        T.assert.equal(nil, GetActionInfo(SLOT))

        local msg = MySlot:Import(text, { force = true })
        T.assert.not_nil(msg)
        MySlot:RecoverData(msg, recover_opt())

        local after_t, after_i = GetActionInfo(SLOT)
        T.assert.equal(before_t, after_t)
        T.assert.equal(before_i, after_i)
    end

    -- Find the first action slot already holding `wantType`. The classic
    -- GetSpellBookItemInfo/BOOKTYPE_SPELL scan was removed in 12.0, so types such
    -- as spells and flyouts reuse whatever the player already has on their bars.
    local function find_action_of_type(wantType)
        for i = 1, 180 do
            local t, id = GetActionInfo(i)
            if t == wantType then return i, id end
        end
        return nil
    end

    local function place_collected_mount(slot)
        if not (C_MountJournal and C_MountJournal.GetNumDisplayedMounts
            and C_MountJournal.GetDisplayedMountInfo and C_MountJournal.Pickup) then
            return nil
        end

        for i = 1, C_MountJournal.GetNumDisplayedMounts() do
            local _, _, _, _, _, sourceType, _, _, _, _, isCollected, mountID =
                C_MountJournal.GetDisplayedMountInfo(i)
            if isCollected and mountID then
                ClearCursor()
                C_MountJournal.Pickup(i)
                if GetCursorInfo() then
                    PlaceAction(slot)
                    ClearCursor()
                    local actionType, actionID = GetActionInfo(slot)
                    if actionType == "summonmount" and actionID == mountID then
                        return mountID, sourceType
                    end
                end
                ClearCursor()
            end
        end
        return nil
    end

    -- Round-trip a type by clearing an existing slot of that type and letting
    -- RecoverData restore it from the export. This exercises MySlot's real restore
    -- path for the type instead of re-implementing per-type pickup in the test.
    local function roundtrip_existing(wantType, label)
        local slot = find_action_of_type(wantType)
        if not slot then T.skip("no " .. (label or wantType) .. " on action bars") end
        local before_t, before_i = GetActionInfo(slot)

        local text = MySlot:Export(full_opt())
        T.assert.not_nil(text)

        Host.clear_action(slot)
        T.assert.equal(nil, GetActionInfo(slot))

        local msg = MySlot:Import(text, { force = true })
        T.assert.not_nil(msg)
        MySlot:RecoverData(msg, recover_opt())

        local after_t, after_i = GetActionInfo(slot)
        T.assert.equal(before_t, after_t)
        T.assert.equal(before_i, after_i)
    end

    T.it("type=spell", in_game(function()
        roundtrip_existing("spell")
    end))

    T.it("type=item", in_game(function()
        roundtrip(function(s) Host.set_action(s, "item", 6948) end)
    end))

    T.it("type=macro", in_game(function()
        -- "MyslotT" + 4 digits = 11 chars, within WoW's 16-char macro name limit.
        local name = "MyslotT" .. math.random(1000, 9999)
        local mid = create_test_macro(name, "INV_MISC_QUESTIONMARK", "/say type-test")
        roundtrip(function(s) Host.set_action(s, "macro", mid) end)
    end))

    T.it("type=mount", in_game(function()
        roundtrip(function(slot)
            if not place_collected_mount(slot) then
                T.skip("no placeable collected mounts")
            end
        end)
    end))

    T.it("restores a filtered collected mount", in_game(function()
        if not (C_MountJournal and C_MountJournal.SetSearch) then
            T.skip("no Mount Journal search API")
        end

        local slot = SLOT
        Host.clear_action(slot)
        local mountID = place_collected_mount(slot)
        if not mountID then T.skip("no placeable collected mounts") end
        local _, before_i = GetActionInfo(slot)

        local text = MySlot:Export(full_opt())
        T.assert.not_nil(text)
        Host.clear_action(slot)

        local msg = MySlot:Import(text, { force = true })
        T.assert.not_nil(msg)

        local mountJournal = _G.MountJournal
        local searchBox = mountJournal and mountJournal.searchBox
        local savedSearch = searchBox and searchBox:GetText() or ""
        local ok, err = T.safe_run(function()
            C_MountJournal.SetSearch("MyslotNoMatchingMount" .. math.random(1, 1e9))
            T.yield()

            local mountIsDisplayed = false
            for i = 1, C_MountJournal.GetNumDisplayedMounts() do
                local _, _, _, _, _, _, _, _, _, _, _, displayedMountID =
                    C_MountJournal.GetDisplayedMountInfo(i)
                if displayedMountID == before_i then
                    mountIsDisplayed = true
                    break
                end
            end
            T.assert.is_false(mountIsDisplayed,
                "test mount should be hidden by the active journal search")

            MySlot:RecoverData(msg, recover_opt())

            local after_t, after_i = GetActionInfo(slot)
            if after_t == "summonmount" then
                T.assert.equal(before_i, after_i,
                    "filtered collected mount was replaced by random favorite")
            else
                T.assert.equal("companion", after_t)
                T.assert.equal(before_i, C_MountJournal.GetMountFromSpell(after_i),
                    "companion action does not reference the filtered collected mount")
            end
        end)
        C_MountJournal.SetSearch(savedSearch)
        if searchBox then searchBox:SetText(savedSearch) end
        T.yield()
        if not ok then error(err, 0) end
    end))

    T.it("restores the random favorite mount action", in_game(function()
        if not (C_MountJournal and C_MountJournal.Pickup) then
            T.skip("no Mount Journal pickup API")
        end

        local slot = SLOT
        Host.clear_action(slot)
        ClearCursor()
        C_MountJournal.Pickup(0)
        if not GetCursorInfo() then T.skip("random favorite mount is unavailable") end
        PlaceAction(slot)
        ClearCursor()

        local before_t, before_i = GetActionInfo(slot)
        T.assert.equal("summonmount", before_t)

        local text = MySlot:Export(full_opt())
        T.assert.not_nil(text)
        Host.clear_action(slot)

        local msg = MySlot:Import(text, { force = true })
        T.assert.not_nil(msg)
        MySlot:RecoverData(msg, recover_opt())

        local after_t, after_i = GetActionInfo(slot)
        T.assert.equal(before_t, after_t)
        T.assert.equal(before_i, after_i)
    end))

    T.it("type=battle pet", in_game(function()
        if not (C_PetJournal and C_PetJournal.GetNumPets) then
            T.skip("no pet journal API")
        end
        local petGUID
        local total = C_PetJournal.GetNumPets()
        for i = 1, total do
            local guid, _, owned = C_PetJournal.GetPetInfoByIndex(i)
            if owned and guid then petGUID = guid; break end
        end
        if not petGUID then T.skip("no collected battle pets") end
        roundtrip(function(s)
            ClearCursor()
            C_PetJournal.PickupPet(petGUID)
            PlaceAction(s)
            ClearCursor()
        end)
    end))

    T.it("type=equipment set", in_game(function()
        if not (C_EquipmentSet and C_EquipmentSet.GetEquipmentSetIDs) then
            T.skip("no equipment set API")
        end
        local ids = C_EquipmentSet.GetEquipmentSetIDs()
        if not ids or #ids == 0 then T.skip("no equipment sets") end
        local setID = ids[1]
        roundtrip(function(s)
            ClearCursor()
            C_EquipmentSet.PickupEquipmentSet(setID)
            PlaceAction(s)
            ClearCursor()
        end)
    end))

    T.it("type=outfit", in_game(function()
        if not (C_TransmogOutfitInfo and C_TransmogOutfitInfo.GetOutfitsInfo and C_TransmogOutfitInfo.PickupOutfit) then
            T.skip("no transmog outfit API")
        end
        local outfits = C_TransmogOutfitInfo.GetOutfitsInfo()
        if not outfits or #outfits == 0 then T.skip("no saved outfits") end
        local outfitID = outfits[1].outfitID
        roundtrip(function(s)
            ClearCursor()
            C_TransmogOutfitInfo.PickupOutfit(outfitID)
            PlaceAction(s)
            ClearCursor()
        end)
    end))

    T.it("type=flyout", in_game(function()
        roundtrip_existing("flyout")
    end))
end)

-- ---------------------------------------------------------------------------
-- Use commands with no default keys so each test controls exactly which keys
-- (and in which key1/key2/extra order) are bound.
local function find_unbound_commands(n)
    local out = {}
    for i = 1, GetNumBindings() do
        local cmd, _, k1, k2 = GetBinding(i)
        if cmd and not k1 and not k2
           and not cmd:match("^HEADER_")
           and not cmd:match("^TYPE_") then
            out[#out + 1] = cmd
            if #out >= n then return out end
        end
    end
    return out
end

T.describe("in-game: key binding round-trip (via WoW API)", function()

    T.it("restores a binding after clearing it", in_game(function()
        local cmds = find_unbound_commands(1)
        if #cmds < 1 then T.skip("no unbound commands available") end
        local CMD = cmds[1]
        local KEY = "CTRL-SHIFT-F12"

        Host.set_binding(KEY, CMD)
        T.assert.equal(CMD, GetBindingAction(KEY))

        local text = MySlot:Export(full_opt())

        Host.set_binding(KEY, nil)
        local cleared = GetBindingAction(KEY)
        T.assert.is_true(cleared == "" or cleared == nil,
            "binding should be cleared before import (got " .. tostring(cleared) .. ")")

        local msg = MySlot:Import(text, { force = true })
        T.assert.not_nil(msg)
        MySlot:RecoverData(msg, recover_opt())

        T.assert.equal(CMD, GetBindingAction(KEY))
    end))

    T.it("restores a binding swapped to a different key", in_game(function()
        local cmds = find_unbound_commands(2)
        if #cmds < 2 then T.skip("need 2 unbound commands, found " .. #cmds) end
        local CMD, OTHER = cmds[1], cmds[2]
        local KEY = "CTRL-SHIFT-F11"

        Host.set_binding(KEY, CMD)
        T.assert.equal(CMD, GetBindingAction(KEY))

        local text = MySlot:Export(full_opt())

        Host.set_binding(KEY, OTHER)
        T.assert.equal(OTHER, GetBindingAction(KEY))

        local msg = MySlot:Import(text, { force = true })
        MySlot:RecoverData(msg, recover_opt())

        T.assert.equal(CMD, GetBindingAction(KEY))
    end))

    T.it("restores a third (gamepad) key on the same command", in_game(function()
        if not (C_CVar and C_CVar.GetCVar("GamePadEnable") == "1") then
            T.skip("gamepad disabled (/console GamePadEnable 1)")
        end
        local cmds = find_unbound_commands(1)
        if #cmds < 1 then T.skip("no unbound commands available") end
        local CMD = cmds[1]
        local KEYS = { "CTRL-SHIFT-F10", "CTRL-SHIFT-F9", "PADPADDLE4" }

        for _, k in ipairs(KEYS) do Host.set_binding(k, CMD) end
        T.assert.equal(CMD, GetBindingAction(KEYS[3]))

        local text = MySlot:Export(full_opt())

        for _, k in ipairs(KEYS) do Host.set_binding(k, nil) end
        T.assert.is_true((GetBindingAction(KEYS[3]) or "") == "")

        local msg = MySlot:Import(text, { force = true })
        MySlot:RecoverData(msg, recover_opt())

        for _, k in ipairs(KEYS) do
            T.assert.equal(CMD, GetBindingAction(k), k)
        end
    end))
end)

T.describe("in-game: pet action bar round-trip (#71)", function()

    -- Host.snapshot() does not cover the pet bar, so each test records the bar
    -- itself and compares against that. A failing test logs the original
    -- layout; commands can be dragged back from the pet spellbook.
    local function pet_keys()
        local keys = {}
        for i = 1, NUM_PET_ACTION_SLOTS do
            local name, _, isToken, _, _, _, spellID = GetPetActionInfo(i)
            keys[i] = isToken and name or spellID or false
        end
        return keys
    end

    local function pet_opt()
        local all = {}
        for i = 1, 15 do all[i] = true end
        return {
            ignoreActionBars = all,
            ignoreMacros = { ACCOUNT = true, CHARACTOR = true },
            ignoreBinding = true,
            ignorePetActionBar = false,
            ignoreCooldownManager = true,
            ignoreClickBindings = true,
        }
    end

    local function require_pet()
        if not (IsPetActive and IsPetActive()) then T.skip("no active pet") end
        if InCombatLockdown() then T.skip("pet bar is protected in combat") end
    end

    local function wait_frames(n)
        for _ = 1, n or 3 do T.yield() end
    end

    local function recover(text)
        local msg = MySlot:Import(text, { force = true })
        T.assert.not_nil(msg)
        MySlot:RecoverData(msg, { actionOpt = pet_opt() })
        wait_frames()
    end

    local function layout_str(keys)
        local parts = {}
        for i = 1, NUM_PET_ACTION_SLOTS do parts[i] = tostring(keys[i]) end
        return table.concat(parts, ", ")
    end

    local function assert_layout(want, msg)
        local got = pet_keys()
        for i = 1, NUM_PET_ACTION_SLOTS do
            if want[i] ~= got[i] then
                T.log("pet bar expected: " .. layout_str(want))
                T.log("pet bar got:      " .. layout_str(got))
                break
            end
        end
        for i = 1, NUM_PET_ACTION_SLOTS do
            T.assert.equal(want[i], got[i], (msg or "pet slot") .. " " .. i)
        end
    end

    local function find_slot(pred)
        local keys = pet_keys()
        for i = 1, NUM_PET_ACTION_SLOTS do
            if pred(keys[i], i) then return i end
        end
    end

    T.it("restores a shuffled pet bar without duplicating actions", in_game(function()
        require_pet()
        local original = pet_keys()
        local text = MySlot:Export(pet_opt())

        local a = find_slot(function(k) return k end)
        local b = a and find_slot(function(k, i) return k and i ~= a and k ~= original[a] end)
        if not b then T.skip("need two different pet actions on the bar") end

        PickupPetAction(a)
        PickupPetAction(b)
        PickupPetAction(a)
        ClearCursor()
        wait_frames()
        T.assert.equal(original[a], pet_keys()[b], "test setup: swap did not happen")

        recover(text)
        assert_layout(original)
    end))

    T.it("restores a removed pet spell", in_game(function()
        require_pet()
        local original = pet_keys()
        local text = MySlot:Export(pet_opt())

        local s = find_slot(function(k) return type(k) == "number" end)
        if not s then T.skip("no pet spell on the bar") end
        PickupPetAction(s)
        ClearCursor()
        wait_frames()
        T.assert.equal(false, pet_keys()[s], "test setup: spell was not removed")

        recover(text)
        assert_layout(original)
    end))

    T.it("restores a removed pet command from the pet spellbook", in_game(function()
        require_pet()
        local original = pet_keys()
        local text = MySlot:Export(pet_opt())

        local s = find_slot(function(k) return type(k) == "string" end)
        if not s then T.skip("no pet command on the bar") end
        PickupPetAction(s)
        ClearCursor()
        wait_frames()
        T.assert.equal(false, pet_keys()[s], "test setup: command was not removed")

        recover(text)
        assert_layout(original)
    end))

    T.it("leaves a slot alone when its exported spell is unknown to the pet", in_game(function()
        require_pet()
        local original = pet_keys()
        local s = find_slot(function(k) return k end)
        if not s then T.skip("no pet action on the bar") end

        local msg = MySlot:Import(MySlot:Export(pet_opt()), { force = true })
        T.assert.not_nil(msg)
        for _, p in ipairs(msg.petslot) do
            if p.id == s then
                p.strindex = nil
                p.type = "SPELL"
                p.index = 6603 -- Auto Attack: a player spell, never a pet spell
            end
        end
        MySlot:RecoverData(msg, { actionOpt = pet_opt() })
        wait_frames()
        assert_layout(original)
    end))
end)

T.describe("in-game: cooldown manager round-trip (via WoW API)", function()

    T.it("restores the cooldown manager layout to the datastore", in_game(function()
        if not MySlot:IsCooldownManagerSupported() then
            T.skip("no cooldown manager support")
        end
        local original = C_CooldownViewer.GetLayoutData()
        if not original or original == "" then T.skip("no cooldown layout configured") end

        -- Export with cooldown capture enabled; the message must carry the blob.
        local opt = full_opt()
        opt.ignoreCooldownManager = false
        local text = MySlot:Export(opt)
        local msg = MySlot:Import(text, { force = true })
        T.assert.not_nil(msg)
        T.assert.equal(original, msg.cooldownManager)

        -- Only the datastore is written; the live Cooldown Manager is left alone
        -- (touching it taints it until /reload, #133) and picks the blob up on reload.
        -- The import adds "Myslot" layouts instead of replacing the player's own.
        MySlot:SetCooldownManagerLayout("")
        MySlot:RecoverData(msg, { actionOpt = opt })
        local imported = C_CooldownViewer.GetLayoutData()
        MySlot:SetCooldownManagerLayout(original)
        MySlot:HidePopup("MYSLOT_RELOAD_COOLDOWN")

        T.assert.is_true(imported ~= nil and imported ~= "", "imported layout was not written")
    end))

    T.it("moves every cooldown to Not Displayed on clear", in_game(function()
        if not MySlot:IsCooldownManagerSupported() then
            T.skip("no cooldown manager support")
        end
        -- Clear only writes a layout when it has something to hide. Start from
        -- Blizzard's default layout and skip when it shows no learned cooldown
        -- (e.g. WoW Forever, which loads the Cooldown Manager but may have none).
        local category = Enum and Enum.CooldownViewerCategory
        local hideByDefault = Enum and Enum.CooldownSetSpellFlags
            and Enum.CooldownSetSpellFlags.HideByDefault or 0
        local function has_shown_cooldown()
            if not (category and C_CooldownViewer.GetCooldownViewerCategorySet
                and C_CooldownViewer.GetCooldownViewerCooldownInfo) then
                return false
            end
            for _, cat in ipairs({ category.Essential, category.Utility,
                category.TrackedBuff, category.TrackedBar }) do
                for _, id in ipairs(C_CooldownViewer.GetCooldownViewerCategorySet(cat, true) or {}) do
                    local info = C_CooldownViewer.GetCooldownViewerCooldownInfo(id)
                    if info and info.isKnown and bit.band(info.flags or 0, hideByDefault) == 0 then
                        return true
                    end
                end
            end
            return false
        end
        if not has_shown_cooldown() then
            T.skip("no learned cooldown shown by the default layout")
        end

        -- Host.snapshot() does not cover the Cooldown Manager, so put the real
        -- layout back before asserting.
        local before = C_CooldownViewer.GetLayoutData()
        MySlot:SetCooldownManagerLayout("")

        MySlot:Clear("COOLDOWNMANAGER")

        -- The cleared layout is only visible after a reload, so just check that a
        -- new blob was written to the datastore.
        local after = C_CooldownViewer.GetLayoutData()
        MySlot:SetCooldownManagerLayout(before or "")

        T.assert.not_nil(after)
        T.assert.is_true(after ~= "", "cleared layout was not written")
    end))
end)

T.describe("in-game: click cast binding round-trip (via WoW API)", function()

    T.it("restores the click cast binding profile after clearing it", in_game(function()
        if not (C_ClickBindings and C_ClickBindings.GetProfileInfo
            and C_ClickBindings.SetProfileByInfo) then
            T.skip("no click bindings API")
        end
        if InCombatLockdown() then T.skip("click bindings are protected in combat") end

        -- The in_game wrapper's snapshot/restore already captures the player's real
        -- click-binding profile (Export/RecoverData round-trip it), so it is put back
        -- afterwards regardless of what this test does.

        local Spell = (Enum and Enum.ClickBindingType and Enum.ClickBindingType.Spell) or 1
        local Interaction = (Enum and Enum.ClickBindingType and Enum.ClickBindingType.Interaction) or 3
        local Target = (Enum and Enum.ClickBindingInteraction and Enum.ClickBindingInteraction.Target) or 1
        local OpenMenu = (Enum and Enum.ClickBindingInteraction and Enum.ClickBindingInteraction.OpenContextMenu) or 2

        -- Find a real click-bindable spell from the player's action bars so we exercise
        -- the spellID path. Fall back to a second distinct interaction if none exists
        -- (distinct actions so neither binding gets collapsed by the profile).
        local second
        if C_ClickBindings.CanSpellBeClickBound then
            for i = 1, 180 do
                local t, id = GetActionInfo(i)
                if t == "spell" and id and C_ClickBindings.CanSpellBeClickBound(id) then
                    second = { type = Spell, actionID = id, button = "Button5", modifiers = 1 }
                    break
                end
            end
        end
        if not second then
            second = { type = Interaction, actionID = OpenMenu, button = "Button5", modifiers = 1 }
        end
        T.log("seed: Button4 interaction/Target +",
            "Button5 type=" .. tostring(second.type) .. " actionID=" .. tostring(second.actionID))

        C_ClickBindings.SetProfileByInfo({
            { type = Interaction, actionID = Target, button = "Button4", modifiers = 0 },
            second,
        })

        local opt = full_opt()
        opt.ignoreClickBindings = false
        local msg = MySlot:Import(MySlot:Export(opt), { force = true })
        T.assert.not_nil(msg)
        for i, c in ipairs(msg.clickBinding) do
            T.log(("exported[%d]: button=%s type=%s actionID=%s modifiers=%s")
                :format(i, tostring(c.button), tostring(c.type), tostring(c.actionID), tostring(c.modifiers)))
        end
        T.assert.equal(2, #msg.clickBinding)

        -- Wipe to an empty profile, then restore from the exported message.
        C_ClickBindings.SetProfileByInfo({})
        T.log("after wipe: profile has " .. #C_ClickBindings.GetProfileInfo() .. " binding(s)")
        T.assert.equal(0, #C_ClickBindings.GetProfileInfo())

        MySlot:RecoverData(msg, { actionOpt = opt })

        local now = C_ClickBindings.GetProfileInfo()
        for i, c in ipairs(now) do
            T.log(("restored[%d]: button=%s type=%s actionID=%s modifiers=%s")
                :format(i, tostring(c.button), tostring(c.type), tostring(c.actionID), tostring(c.modifiers)))
        end
        T.assert.equal(2, #now)
        local byButton = {}
        for _, c in ipairs(now) do byButton[c.button] = c end
        T.assert.not_nil(byButton["Button4"])
        T.assert.not_nil(byButton["Button5"])
        T.assert.equal(Interaction, byButton["Button4"].type)
        T.assert.equal(Target, byButton["Button4"].actionID)
        T.assert.equal(second.type, byButton["Button5"].type)
        T.assert.equal(second.actionID, byButton["Button5"].actionID)
        T.assert.equal(1, byButton["Button5"].modifiers)
    end))
end)
