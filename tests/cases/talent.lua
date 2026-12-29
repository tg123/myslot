local _, MySlot = ...
local T = MySlot.test
local Host = MySlot.host
-- The fakes below swap enum tables in and out; Enum is a read-only global to
-- luacheck, so go through a local alias of the same table.
local Enum = _G.Enum

local RETAIL_TALENT = "CEUAAAAAAAAAAAAAAAAAAAAAAMzMzMzsZmZmZGmxsNzMzMzsZmZmZGGAAAAAAAAzMzMzMbGmxsNzMzMzsZmZmZGA"

-- Header block of a real export, without the base64 payload.
local function header(talentline)
    local s = "# Myslot (https://myslot.net <- share your profile here)\n"
        .. "# Wow Version: 11.1.7 (61559)\n"
        .. "# Addon Version: 1.2.3\n"
        .. "# Time: Sat Sep 20 01:26:22 2025\n"
        .. "# Player: Bob\n"
        .. "# Class: Druid\n"
        .. "# Specialization: Balance\n"
    if talentline then
        s = s .. talentline .. "\n"
    end
    return s
        .. "# Level: 80\n"
        .. "# \n"
        .. "# Feedback  farmer1992@gmail.com\n"
        .. "# --------------------\n"
        .. "KgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\n"
        .. "# --------------------\n"
        .. "# END OF MYSLOT"
end

T.describe("Talent string (issue #129)", function()

    T.it("reads the talent header of an export", function()
        local text = header("# " .. TALENTS .. ": " .. RETAIL_TALENT)
        T.assert.equal(RETAIL_TALENT, MySlot:ParseTalentString(text))
    end)

    T.it("ignores the classic per-tree point spread, nothing can import it", function()
        T.assert.equal(nil, MySlot:ParseTalentString(header("# " .. TALENTS .. ": 0/21/50")))
    end)

    T.it("returns nil when the profile carries no talents", function()
        T.assert.equal(nil, MySlot:ParseTalentString(header(nil)))
        T.assert.equal(nil, MySlot:ParseTalentString(""))
        T.assert.equal(nil, MySlot:ParseTalentString(nil))
    end)

    T.it("falls back to the loadout-like value of a foreign language export", function()
        -- Exported by a zhCN client, so the header label never matches ours.
        T.assert.equal(RETAIL_TALENT, MySlot:ParseTalentString(header("# \229\164\169\232\181\139: " .. RETAIL_TALENT)))
        T.assert.equal(nil, MySlot:ParseTalentString(header("# \229\164\169\232\181\139: 0/21/50")))
    end)

    T.it("never mistakes the payload or another header for a talent string", function()
        -- Payload lines are base64 and long enough to look like a loadout
        -- string, so parsing has to stop at the end of the header block.
        T.assert.equal(nil, MySlot:ParseTalentString(header(nil)))
        T.assert.equal(nil, MySlot:ParseTalentString("# Player: Bob\n# Level: 80\n"))
    end)

    T.it("only supports talent strings from Dragonflight retail onwards", function()
        if Host.in_wow then T.skip("CI-only (stub-backed)") end
        local saved = _G.WowStub.interface_version

        for iface, expected in pairs({
            [100000] = true,   -- Dragonflight, loadout strings introduced
            [110000] = true,   -- The War Within
            [120100] = true,   -- Midnight
            [11508]  = false,  -- Classic Era
            [16001]  = false,  -- WoW Forever, modern engine but vanilla content
            [20505]  = false,  -- TBC
            [30405]  = false,  -- Wrath
            [40402]  = false,  -- Cata
            [50504]  = false,  -- Mists
            [90207]  = false,  -- Shadowlands, before the talent rework
        }) do
            _G.WowStub.interface_version = iface
            T.assert.equal(expected, MySlot:IsTalentStringSupported(), "interface " .. iface)
        end

        _G.WowStub.interface_version = saved
    end)
end)

-- {{{ Apply talents
-- Fakes the retail talent APIs and Blizzard's loadout codec, captures the
-- event frame ApplyTalentString creates, and fires the events by hand.
local LOADOUT_ERRORS = {
    LOADOUT_ERROR_BAD_STRING = "bad string",
    LOADOUT_ERROR_IMPORT_FAILED = "import failed",
    LOADOUT_ERROR_SERIALIZATION_VERSION_MISMATCH = "version mismatch",
    LOADOUT_ERROR_TREE_CHANGED = "tree changed",
    LOADOUT_ERROR_WRONG_SPEC = "wrong spec",
}

local FAKED_GLOBALS = {
    "C_ClassTalents", "C_Traits", "C_Timer", "ExportUtil", "ClassTalentImportExportMixin",
    "CreateFromMixins", "CreateFrame", "GetSpecialization", "GetSpecializationInfo",
    "GetSpecializationInfoByID", "PlayerSpellsFrame", "PlayerSpellsFrame_LoadUI", "HideUIPanel",
    "ShowUIPanel", "PlayerSpellsUtil", "GetNumSpecializations", "C_SpecializationInfo",
}
for name in pairs(LOADOUT_ERRORS) do FAKED_GLOBALS[#FAKED_GLOBALS + 1] = name end

local fake
-- The event frame is created once and reused, so keep what it was given.
local eventFrame, eventHandler

local function fire(event, ...)
    eventHandler(eventFrame, event, ...)
end

local function install()
    local zeroHash = {}
    for i = 1, 16 do zeroHash[i] = 0 end

    fake = {
        -- The class's specs; the player is in the first.
        specs = { 102, 103 },
        header = { ok = true, version = 2, spec = 102, hash = zeroHash },
        -- Per string overrides of header and decoded node selections.
        headers = {},
        contents = {},
        exportString = RETAIL_TALENT,
        treeHash = zeroHash,
        -- 11 is the loadout a previous apply left behind.
        configs = { [11] = { name = "Myslot" }, [12] = { name = "Raid" } },
        entries = { { nodeID = 1, ranksGranted = 0, ranksPurchased = 1, selectionEntryID = 9 } },
        active = 5,
        canEdit = true,
        canCreate = true,
        populated = true,
        importOk = true,
        deleted = {},
        loads = {},
        -- The talent window. Myslot may only ask whether it is shown: whatever
        -- else addon code makes it do runs tainted (#157).
        windowShown = false,
        touched = {},
    }

    local saved = {}
    for _, name in ipairs(FAKED_GLOBALS) do saved[name] = _G[name] end
    saved.Enum_TraitConfigType = Enum.TraitConfigType

    for name, text in pairs(LOADOUT_ERRORS) do _G[name] = text end
    Enum.TraitConfigType = { Invalid = 0, Combat = 1, Profession = 2, Generic = 3 }

    local function touch(what)
        return function() fake.touched[#fake.touched + 1] = what end
    end

    -- No timers unless a test adds them: the timeout would fire right away.
    _G.C_Timer = nil
    _G.PlayerSpellsFrame_LoadUI = nil
    _G.ShowUIPanel = touch("ShowUIPanel")
    _G.HideUIPanel = touch("HideUIPanel")
    _G.PlayerSpellsFrame = {
        IsShown = function() return fake.windowShown end,
        TalentsFrame = setmetatable({}, {
            __index = function(_, key) return touch("TalentsFrame." .. key) end,
        }),
    }
    _G.PlayerSpellsUtil = setmetatable({}, {
        __index = function(_, key) return touch("PlayerSpellsUtil." .. key) end,
    })

    _G.GetSpecialization = function() return 1 end
    _G.GetNumSpecializations = function() return #fake.specs end
    _G.GetSpecializationInfo = function(index) return fake.specs[index] end
    _G.GetSpecializationInfoByID = function(id) return id, "Spec" .. id end

    _G.C_ClassTalents = {
        CanEditTalents = function() return fake.canEdit, fake.editError or "" end,
        GetActiveConfigID = function() return fake.active end,
        GetTraitTreeForSpec = function() return 700 end,
        GetConfigIDsBySpecID = function(specID)
            local ids = {}
            for id, info in pairs(fake.configs) do
                if (info.spec or 102) == specID then ids[#ids + 1] = id end
            end
            table.sort(ids)
            return ids
        end,
        DeleteConfig = function(id)
            fake.configs[id] = nil
            fake.deleted[#fake.deleted + 1] = id
            return true
        end,
        CanCreateNewConfig = function() return fake.canCreate end,
        ImportLoadout = function(configID, entries, name, importString)
            fake.imported = { configID = configID, entries = entries, name = name, importString = importString }
            return fake.importOk, fake.importError or ""
        end,
        IsConfigPopulated = function() return fake.populated end,
        LoadConfig = function(id, autoApply)
            fake.loads[#fake.loads + 1] = { id = id, autoApply = autoApply }
        end,
        UpdateLastSelectedSavedConfigID = function(specID, configID)
            fake.lastSelected = { specID, configID }
        end,
    }
    _G.C_Traits = {
        GetLoadoutSerializationVersion = function() return 2 end,
        GetTreeHash = function(treeID)
            fake.hashedTree = treeID
            return fake.treeHash
        end,
        GetConfigInfo = function(id) return fake.configs[id] end,
        GetTreeNodes = function() return fake.treeNodes or {} end,
        GetNodeInfo = function(_, nodeID) return { ID = nodeID, maxRanks = (fake.maxRanks or {})[nodeID] } end,
    }
    _G.ExportUtil = {
        MakeImportDataStream = function(s) return { s = s } end,
        MakeExportDataStream = function()
            return { GetExportString = function() return fake.exportString end }
        end,
    }
    _G.ClassTalentImportExportMixin = {
        ReadLoadoutHeader = function(_, stream)
            local h = fake.headers[stream.s] or fake.header
            return h.ok, h.version, h.spec, h.hash
        end,
        WriteLoadoutHeader = function(_, _, version, specID, treeHash)
            fake.writtenHeader = { version = version, spec = specID, hash = treeHash }
        end,
        WriteLoadoutContent = function(_, _, configID, treeID)
            fake.writtenContent = { configID = configID, treeID = treeID }
        end,
        IsHashEmpty = function(_, hash)
            for _, v in ipairs(hash) do
                if v ~= 0 then return false end
            end
            return true
        end,
        HashEquals = function(_, a, b)
            for i = 1, 16 do
                if a[i] ~= b[i] then return false end
            end
            return true
        end,
        ReadLoadoutContent = function(_, stream)
            if fake.readError then error(fake.readError) end
            return fake.contents[stream.s] or {}
        end,
        ConvertToImportLoadoutEntryInfo = function() return fake.entries end,
    }
    _G.CreateFromMixins = function(mixin)
        local t = {}
        for k, v in pairs(mixin) do t[k] = v end
        return t
    end
    _G.CreateFrame = function()
        local fr = { events = {} }
        function fr:SetScript(_, fn)
            eventFrame, eventHandler = self, fn
        end
        function fr:RegisterEvent(e) self.events[e] = true end
        function fr:UnregisterEvent(e) self.events[e] = nil end
        function fr:UnregisterAllEvents() self.events = {} end
        return fr
    end

    return function()
        for _, name in ipairs(FAKED_GLOBALS) do _G[name] = saved[name] end
        Enum.TraitConfigType = saved.Enum_TraitConfigType
        _G.WowStub.in_combat = false
    end
end

-- Runs fn with the fakes installed, restoring the globals even if it fails.
local function with_fakes(fn)
    if Host.in_wow then T.skip("CI-only (stub-backed)") end
    local restore = install()
    local ok, err = pcall(fn)
    restore()
    if not ok then error(err, 0) end
end

local function start(onDone)
    return MySlot:ApplyTalentString(RETAIL_TALENT, onDone)
end

T.describe("Talents in the profile", function()
    -- Everything but the talents left out, so nothing else needs stubs.
    local function options()
        local bars = {}
        for i = 1, 15 do bars[i] = true end
        return {
            ignoreActionBars = bars,
            ignoreMacros = { ACCOUNT = true, CHARACTOR = true },
            ignoreBinding = true,
            ignorePetActionBar = true,
            ignoreCooldownManager = true,
            ignoreClickBindings = true,
        }
    end

    local function with_talents(fn)
        with_fakes(function()
            Host.reset()
            _G.PlayerSpellsFrame_LoadUI = function() end
            -- The player's own talents, unlike those of the profile.
            fake.contents[RETAIL_TALENT] = { { isNodeSelected = true } }
            fn(assert(MySlot:Export(options())))
        end)
    end

    local function without_headers(text)
        return (text:gsub("#[^\n]*\n", ""))
    end

    local function recover(text, actionOpt, force)
        fake.exportString = "mine"
        fake.imported = nil
        _G.WowStub.printed = {}
        local msg = assert(MySlot:Import(text, { force = force }))
        MySlot:RecoverData(msg, { actionOpt = actionOpt, force = force })
        if fake.imported then
            fire("TRAIT_CONFIG_CREATED", { ID = 13, name = "Myslot", type = 1 })
        end
        return table.concat(_G.WowStub.printed, "\n")
    end

    T.it("are part of the payload, which wins over the header", function()
        with_talents(function(text)
            local payload = without_headers(text)
            T.assert.equal(nil, MySlot:ParseTalentString(payload))
            T.assert.same({ RETAIL_TALENT, UnitLevel("player") }, { MySlot:GetProfileTalent(payload) })
            T.assert.equal(RETAIL_TALENT, MySlot:Import(payload, {}).talent.loadout)

            local other = RETAIL_TALENT:reverse()
            T.assert.equal(RETAIL_TALENT, (MySlot:GetProfileTalent("# " .. TALENTS .. ": " .. other .. "\n" .. payload)))
            -- A damaged payload can't be trusted, so there is only the header.
            T.assert.equal(other, (MySlot:GetProfileTalent("# " .. TALENTS .. ": " .. other .. "\nAAAA" .. payload)))

            local opt = options()
            opt.ignoreTalent, opt.allowEmpty = true, true
            T.assert.equal(nil, MySlot:GetProfileTalent((MySlot:Export(opt))))
        end)
    end)

    T.it("leave the classic point spread out of the payload", function()
        with_talents(function()
            local original = MySlot.GetTalentString
            MySlot.GetTalentString = function() return "0/21/50" end
            local opt = options()
            opt.allowEmpty = true
            local text = MySlot:Export(opt)
            opt.allowEmpty = nil
            local nothing = MySlot:Export(opt)
            MySlot.GetTalentString = original

            T.assert.is_true(text:find("0/21/50", 1, true) ~= nil)
            T.assert.equal(nil, MySlot:Import(text, { force = true }).talent)
            T.assert.equal(nil, nothing)
        end)
    end)

    T.it("import as the Myslot loadout, also from the header of an older profile", function()
        with_talents(function(text)
            Host.set_action(1, "spell", 100)
            recover(text, options())
            T.assert.equal(RETAIL_TALENT, fake.imported.importString)
            T.assert.same({}, fake.touched)

            local opt = options()
            opt.ignoreActionBars, opt.ignoreTalent = {}, true
            local old = MySlot:Export(opt)
            T.assert.equal(nil, MySlot:Import(old, {}).talent)
            opt.ignoreTalent = nil
            recover("# " .. TALENTS .. ": " .. RETAIL_TALENT .. "\n" .. old, opt)
            T.assert.equal(RETAIL_TALENT, fake.imported.importString)
        end)
    end)

    T.it("are not imported when ignored, already in use or for another spec", function()
        with_talents(function(text)
            local opt = options()
            opt.ignoreTalent = true
            T.assert.is_true(recover(text, opt):find("Nothing to import", 1, true) ~= nil)
            T.assert.equal(nil, fake.imported)

            fake.header.spec = 103
            T.assert.is_true(recover(text, options()):find("These talents are for Spec103", 1, true) ~= nil)
            T.assert.equal(nil, fake.imported)

            fake.header.spec = 102
            fake.contents.mine = fake.contents[RETAIL_TALENT]
            T.assert.is_true(recover(text, options()):find("Talents match", 1, true) ~= nil)
            T.assert.equal(nil, fake.imported)
        end)
    end)

    T.it("leave the action bars alone when the profile has nothing else", function()
        with_talents(function(text)
            Host.set_action(1, "spell", 100)
            local savedPickup, savedClear, cleared = _G.PickupAction, _G.ClearCursor, 0
            _G.PickupAction = function() cleared = cleared + 1 end
            _G.ClearCursor = function() end
            local opt = options()
            opt.ignoreActionBars = {}
            local ok, err = pcall(function()
                recover(text, opt)
                T.assert.not_nil(fake.imported)
                T.assert.equal(0, cleared)

                -- Force Import still imports the empty bars.
                recover(text, opt, true)
                T.assert.equal(1, cleared)
            end)
            _G.PickupAction, _G.ClearCursor = savedPickup, savedClear
            if not ok then error(err, 0) end
        end)
    end)

    T.it("are all there is in an older profile with just the stock click bindings", function()
        with_talents(function()
            local target = { type = 3, actionID = 1, button = "LeftButton", modifiers = 0 }
            local menu = { type = 3, actionID = 2, button = "RightButton", modifiers = 0 }
            local shifted = { type = 3, actionID = 1, button = "LeftButton", modifiers = 1 }
            local opt = options()
            opt.ignoreClickBindings, opt.allowEmpty = nil, true

            local function import(bindings, older, force)
                _G.WowStub.click_bindings = bindings
                opt.ignoreTalent = older
                local text = MySlot:Export(opt)
                if older then
                    text = "# " .. TALENTS .. ": " .. RETAIL_TALENT .. "\n" .. text
                end
                local msg = MySlot:Import(text, { force = force })
                T.assert.equal(RETAIL_TALENT, msg.talent.loadout)
                return MySlot:IsTalentOnlyImport(msg, force), #(msg.clickBinding or {})
            end

            local saved = _G.WowStub.click_bindings
            local ok, err = pcall(function()
                T.assert.same({ true, 0 }, { import({ target, menu }, true) })
                T.assert.same({ false, 2 }, { import({ shifted, menu }, true) })
                T.assert.same({ false, 2 }, { import({ target, menu }, true, true) })
                -- The backup of empty action bars has to clear them again.
                T.assert.same({ false, 2 }, { import({ target, menu }, false) })

                opt.ignoreActionBars = {}
                Host.set_action(1, "spell", 100)
                T.assert.same({ false, 2 }, { import({ target, menu }, true) })
            end)
            _G.WowStub.click_bindings = saved
            if not ok then error(err, 0) end
        end)
    end)

    T.it("hold back the reload prompts until they are saved", function()
        with_talents(function()
            Host.set_action(1, "spell", 100)
            local opt = options()
            opt.ignoreActionBars = {}
            local text = MySlot:Export(opt)

            local names = { "AnnounceCooldownManagerPending", "AnnounceEditModePending", "AnnounceChatPending" }
            local original, calls = {}, {}
            for i, name in ipairs(names) do
                original[name], calls[i] = MySlot[name], 0
                MySlot[name] = function() calls[i] = calls[i] + 1 end
            end
            local function count() return { calls[1], calls[2], calls[3] } end

            local deleting, creating, saved, refused, inUse
            local ok, err = pcall(function()
                -- With timers, the old loadout's delete stays pending.
                _G.C_Timer = { After = function() end }
                recover(text, options())
                deleting = count()
                fire("TRAIT_CONFIG_DELETED", 11)
                creating = count()
                fire("TRAIT_CONFIG_CREATED", { ID = 13, name = "Myslot", type = 1 })
                saved = count()

                fake.windowShown = true
                recover(text, options())
                refused = count()

                fake.contents.mine = fake.contents[RETAIL_TALENT]
                recover(text, options())
                inUse = count()
            end)
            for _, name in ipairs(names) do MySlot[name] = original[name] end
            if not ok then error(err, 0) end

            T.assert.same({ 0, 0, 0 }, deleting)
            T.assert.same({ 0, 0, 0 }, creating)
            T.assert.same({ 1, 1, 1 }, saved)
            T.assert.same({ 2, 2, 2 }, refused)
            T.assert.same({ 3, 3, 3 }, inUse)
        end)
    end)

    T.it("are nothing to import where the game can't import them", function()
        with_talents(function(text)
            local savedInterface = _G.WowStub.interface_version
            _G.WowStub.interface_version = 16001
            local msg = MySlot:Import(text, {})
            _G.WowStub.interface_version = savedInterface
            T.assert.equal(nil, msg)
        end)
    end)
end)

T.describe("Viewing talents on WoW Forever", function()
    local BASE64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    -- A real export: version 2, spec 1485 (hunter).
    local FOREVER_TALENT = "C0cBuP3C69Ht8FRjfAEMCMmJ1AAGMAAAAAA"

    -- Reads like Blizzard's ImportDataStreamMixin: 6 bits a character, low first.
    local function stream(str)
        local pos = 0
        return {
            GetNumberOfBits = function() return #str * 6 end,
            ExtractValue = function(_, width)
                local value = 0
                for i = 0, width - 1 do
                    local at = math.floor(pos / 6) + 1
                    local char = BASE64:find(str:sub(at, at), 1, true) - 1
                    value = value + math.floor(char / 2 ^ (pos % 6)) % 2 * 2 ^ i
                    pos = pos + 1
                end
                return value
            end,
        }
    end

    local function on_forever(fn)
        with_fakes(function()
            local savedInterface = _G.WowStub.interface_version
            _G.WowStub.interface_version = 16001
            _G.PlayerSpellsFrame_LoadUI = function() error("loaded the talent UI") end
            _G.C_ClassTalents.InitializeViewLoadout = function() end
            _G.C_ClassTalents.GetTraitTreeForSpec = function(spec) return spec == 1485 and 900 or nil end
            _G.ExportUtil.MakeImportDataStream = stream
            local s = stream(FOREVER_TALENT)
            s:ExtractValue(24)
            fake.treeHash = {}
            for i = 1, 16 do fake.treeHash[i] = s:ExtractValue(8) end

            local ok, err = pcall(fn)
            _G.WowStub.interface_version = savedInterface
            if not ok then error(err, 0) end
        end)
    end

    local function profile(talent, level)
        return "# Player: Bob\n# Talents: " .. talent .. "\n# " .. level .. "\nAAAA\n"
    end

    T.it("links the profile's talents with its spec and level", function()
        on_forever(function()
            local link, outdated = MySlot:GetTalentLink(profile(FOREVER_TALENT, "\231\173\137\231\186\167: 16"))
            T.assert.is_true(link:find("|Htalentbuild:1485:16:" .. FOREVER_TALENT .. "|h[", 1, true) ~= nil, link)
            T.assert.equal(false, outdated)
            T.assert.same({}, fake.touched)

            link = MySlot:GetTalentLink("@name Hunter\n" .. profile(FOREVER_TALENT, "Level: 16"))
            T.assert.is_true(link:find("|Htalentbuild:1485:16:", 1, true) ~= nil, link)

            fake.treeHash[16] = (fake.treeHash[16] + 1) % 256
            link, outdated = MySlot:GetTalentLink(profile(FOREVER_TALENT, "Level: 16"))
            T.assert.not_nil(link)
            T.assert.equal(true, outdated)
        end)
    end)

    T.it("explains why talents can't be shown", function()
        on_forever(function()
            local function reason(text)
                local link, err = MySlot:GetTalentLink(text)
                T.assert.equal(nil, link)
                return err
            end
            T.assert.equal("No talent string in this profile", reason("# Level: 16\nAAAA\n"))
            T.assert.equal("bad string", reason(profile(FOREVER_TALENT:sub(1, 22), "Level: 16")))
            T.assert.equal("version mismatch", reason(profile("D" .. FOREVER_TALENT:sub(2), "Level: 16")))
            -- Spec 1486, which has no talent tree here.
            T.assert.equal("These talents are from another game version",
                reason(profile("C4" .. FOREVER_TALENT:sub(3), "Level: 16")))
        end)
    end)

    T.it("is only offered where the talent window can't import", function()
        on_forever(function()
            T.assert.equal(true, MySlot:IsTalentViewSupported())
            _G.WowStub.interface_version = 120100
            T.assert.equal(false, MySlot:IsTalentViewSupported())
            _G.WowStub.interface_version = 11508
            _G.PlayerSpellsFrame_LoadUI = nil
            T.assert.equal(false, MySlot:IsTalentViewSupported())
        end)
    end)
end)

T.describe("Reading talents (issue #157)", function()

    T.it("exports the active talents without touching the talent window", function()
        with_fakes(function()
            _G.PlayerSpellsFrame_LoadUI = function() end
            fake.configs[fake.active] = { name = "Default", treeIDs = { 800 } }

            T.assert.equal(RETAIL_TALENT, MySlot:GetTalentString())
            T.assert.same({ configID = 5, treeID = 800 }, fake.writtenContent)
            T.assert.equal(102, fake.writtenHeader.spec)
            T.assert.equal(2, fake.writtenHeader.version)
            T.assert.same({}, fake.touched)

            -- No talents yet.
            fake.active = nil
            T.assert.equal(nil, MySlot:GetTalentString())
        end)
    end)

    T.it("exports talents on WoW Forever, which has no global spec functions", function()
        with_fakes(function()
            local savedInterface = _G.WowStub.interface_version
            _G.WowStub.interface_version = 16001
            _G.PlayerSpellsFrame_LoadUI = function() end
            _G.GetSpecialization = nil
            _G.GetSpecializationInfo = nil
            _G.C_SpecializationInfo = {
                GetSpecialization = function() return 1 end,
                GetSpecializationInfo = function() return 1485 end,
                GetActiveSpecGroup = function() return 2 end,
                GetCombatConfigIDForSpecGroup = function(group) return 20 + group end,
            }

            local ok, err = pcall(function()
                T.assert.equal(RETAIL_TALENT, MySlot:GetTalentString())
                T.assert.equal(1485, fake.writtenHeader.spec)
                T.assert.equal(5, fake.writtenContent.configID)

                -- No active config: the one of the active dual spec.
                fake.active = nil
                T.assert.equal(RETAIL_TALENT, MySlot:GetTalentString())
                T.assert.equal(22, fake.writtenContent.configID)
            end)
            _G.WowStub.interface_version = savedInterface
            if not ok then error(err, 0) end
        end)
    end)

    T.it("puts the talents in the export header", function()
        with_fakes(function()
            _G.PlayerSpellsFrame_LoadUI = function() end
            local text = MySlot:Export({
                ignoreActionBars = {},
                ignoreMacros = {},
                ignoreBinding = false,
                ignorePetActionBar = true,
            })
            T.assert.equal(RETAIL_TALENT, MySlot:ParseTalentString(text))
        end)
    end)

    T.it("matches strings of the same build despite another tree hash", function()
        with_fakes(function()
            local changed = {}
            for i = 1, 16 do changed[i] = i end
            local nodes = {
                { isNodeSelected = true, isNodeGranted = false, isPartiallyRanked = false,
                  partialRanksPurchased = 0, isChoiceNode = true, choiceNodeSelection = 2 },
                { isNodeSelected = false, isNodeGranted = false, isPartiallyRanked = false,
                  partialRanksPurchased = 0, isChoiceNode = false, choiceNodeSelection = 1 },
            }
            local function copy(t)
                local c = {}
                for i, n in ipairs(t) do
                    c[i] = {}
                    for k, v in pairs(n) do c[i][k] = v end
                end
                return c
            end

            fake.headers.mine = { ok = true, version = 2, spec = 102, hash = fake.treeHash }
            fake.headers.site = { ok = true, version = 2, spec = 102, hash = changed }
            fake.contents.mine = copy(nodes)
            fake.contents.site = copy(nodes)
            T.assert.is_true(MySlot:IsSameTalentString("mine", "site"))
            T.assert.is_true(MySlot:IsSameTalentString("mine", "mine"))

            -- Another choice picked.
            fake.contents.site[1].choiceNodeSelection = 1
            T.assert.is_false(MySlot:IsSameTalentString("mine", "site"))

            -- Fields Blizzard's import ignores: an unselected node's, and the
            -- choice of a node that isn't a choice node.
            fake.contents.site = copy(nodes)
            fake.contents.site[2].isPartiallyRanked = true
            fake.contents.site[2].partialRanksPurchased = 1
            fake.contents.site[2].choiceNodeSelection = 3
            T.assert.is_true(MySlot:IsSameTalentString("mine", "site"))

            -- Fully ranked equals an explicit count of the node's max ranks.
            fake.treeNodes = { 41, 42 }
            fake.maxRanks = { [41] = 2 }
            fake.contents.site = copy(nodes)
            fake.contents.site[1].isPartiallyRanked = true
            fake.contents.site[1].partialRanksPurchased = 2
            T.assert.is_true(MySlot:IsSameTalentString("mine", "site"))
            T.assert.is_true(MySlot:IsSameTalentString("site", "mine"))

            -- But not fewer ranks, nor any count when the max is unknown.
            fake.contents.site[1].partialRanksPurchased = 1
            T.assert.is_false(MySlot:IsSameTalentString("mine", "site"))
            fake.contents.site[1].partialRanksPurchased = 2
            fake.maxRanks = {}
            T.assert.is_false(MySlot:IsSameTalentString("mine", "site"))

            -- Another spec, even with the same selections.
            fake.contents.site = copy(nodes)
            fake.headers.site.spec = 103
            T.assert.is_false(MySlot:IsSameTalentString("mine", "site"))

            -- Undecodable strings only match by text.
            fake.headers.site = { ok = false, version = 0, spec = 0, hash = changed }
            T.assert.is_false(MySlot:IsSameTalentString("mine", "site"))
            T.assert.is_false(MySlot:IsSameTalentString("mine", nil))
        end)
    end)
end)

T.describe("Apply talents (issue #129)", function()

    T.it("replaces the Myslot loadout without touching the talent window", function()
        with_fakes(function()
            local done
            T.assert.equal(true, (start(function(ok, err) done = { ok = ok, err = err } end)))

            -- Only the previous "Myslot" loadout is dropped.
            T.assert.same({ 11 }, fake.deleted)
            T.assert.not_nil(fake.configs[12])

            T.assert.equal(5, fake.imported.configID)
            T.assert.equal("Myslot", fake.imported.name)
            T.assert.equal(RETAIL_TALENT, fake.imported.importString)
            T.assert.same(fake.entries, fake.imported.entries)
            T.assert.equal(true, eventFrame.events.TRAIT_CONFIG_CREATED)

            -- Someone else's new loadout is not ours.
            fire("TRAIT_CONFIG_CREATED", { ID = 30, name = "Raid", type = Enum.TraitConfigType.Combat })
            T.assert.equal(nil, done)

            fire("TRAIT_CONFIG_CREATED", { ID = 21, name = "Myslot", type = Enum.TraitConfigType.Combat })
            T.assert.same({ ok = true }, done)
            T.assert.equal(nil, eventFrame.events.TRAIT_CONFIG_CREATED, "events released")

            -- Picking and applying it is left to the player in the talent
            -- window (#157): selecting it from here makes Blizzard's own
            -- selection handling skip loading it, and "Apply Changes" then
            -- saves the old talents into it.
            T.assert.equal(nil, fake.lastSelected)
            T.assert.same({}, fake.loads)
            T.assert.same({}, fake.touched)
        end)
    end)

    T.it("waits until a new loadout is populated", function()
        with_fakes(function()
            fake.populated = false
            local done
            start(function(ok) done = ok end)

            fire("TRAIT_CONFIG_CREATED", { ID = 21, name = "Myslot", type = Enum.TraitConfigType.Combat })
            fire("TRAIT_CONFIG_UPDATED", 99)
            T.assert.equal(nil, done)

            fire("TRAIT_CONFIG_UPDATED", 21)
            T.assert.equal(true, done)
        end)
    end)

    T.it("waits for the old loadout to go and times out without a loadout", function()
        with_fakes(function()
            local timers = {}
            _G.C_Timer = { After = function(delay, fn) timers[delay] = fn end }

            local done
            start(function(ok, err) done = { ok = ok, err = err } end)
            -- The old "Myslot" loadout goes first, and nothing is imported
            -- until it reports back.
            T.assert.same({ 11 }, fake.deleted)
            T.assert.equal(nil, fake.imported)
            fire("TRAIT_CONFIG_DELETED", 11)
            T.assert.not_nil(fake.imported)

            fire("TRAIT_CONFIG_CREATED", { ID = 21, name = "Myslot", type = Enum.TraitConfigType.Combat })
            T.assert.same({ ok = true }, done)

            -- The timeout of a finished apply is a no-op.
            timers[30]()
            T.assert.same({ ok = true }, done)

            -- One whose loadout never shows up is reported.
            timers = {}
            start(function(ok, err) done = { ok = ok, err = err } end)
            timers[30]()
            T.assert.same({ ok = false, err = "Timed out applying talents" }, done)
        end)
    end)

    T.it("refuses while the talent window is open, which would apply the loadout itself", function()
        with_fakes(function()
            fake.windowShown = true
            T.assert.same({ false, "Close the talent window first" }, { start() })
            T.assert.same({}, fake.deleted)

            -- Or opened while the old loadout was being deleted.
            _G.C_Timer = { After = function() end }
            fake.windowShown = false
            local done
            start(function(ok, err) done = { ok = ok, err = err } end)
            fake.windowShown = true
            fire("TRAIT_CONFIG_DELETED", 11)
            T.assert.same({ ok = false, err = "Close the talent window first" }, done)
            T.assert.equal(nil, fake.imported)
            T.assert.same({}, fake.touched)
        end)
    end)

    T.it("refuses loadouts for another spec, naming the spec", function()
        with_fakes(function()
            fake.header.spec = 105
            local ok, err = start()
            T.assert.equal(false, ok)
            T.assert.is_true(err:find("Spec105", 1, true) ~= nil, err)
            T.assert.same({}, fake.deleted)
            T.assert.equal(nil, fake.imported)
        end)
    end)

    T.it("refuses strings of another serialization format", function()
        with_fakes(function()
            fake.header.version = 1
            T.assert.same({ false, "version mismatch" }, { start() })

            fake.header.ok = false
            T.assert.same({ false, "bad string" }, { start() })
            T.assert.equal(nil, fake.imported)
        end)
    end)

    T.it("still loads a string saved from an older talent tree, without its string", function()
        with_fakes(function()
            local changed = {}
            for i = 1, 16 do changed[i] = i end
            fake.header.hash = changed

            local done
            T.assert.equal(true, (start(function(ok) done = ok end)))
            T.assert.equal("Myslot", fake.imported.name)
            T.assert.same(fake.entries, fake.imported.entries)
            T.assert.equal(nil, fake.imported.importString)

            fire("TRAIT_CONFIG_CREATED", { ID = 21, name = "Myslot", type = Enum.TraitConfigType.Combat })
            T.assert.equal(true, done)
            T.assert.same({}, fake.loads)
        end)
    end)

    T.it("refuses an older string that no longer decodes against the tree", function()
        with_fakes(function()
            local changed = {}
            for i = 1, 16 do changed[i] = i end
            fake.header.hash = changed
            fake.readError = "attempt to read past the end of the stream"
            T.assert.same({ false, "tree changed", "invalid" }, { MySlot:CheckTalentString(RETAIL_TALENT) })
        end)
    end)

    T.it("checks the hash against the tree of the active config, like the talent window", function()
        with_fakes(function()
            local changed = {}
            for i = 1, 16 do changed[i] = i end
            fake.header.hash = changed

            -- Falls back to the spec's tree without an active config tree.
            MySlot:CheckTalentString(RETAIL_TALENT)
            T.assert.equal(700, fake.hashedTree)

            fake.configs[fake.active] = { name = "Default", treeIDs = { 800 } }
            MySlot:CheckTalentString(RETAIL_TALENT)
            T.assert.equal(800, fake.hashedTree)
        end)
    end)

    T.it("pre-checks a string without touching any loadout", function()
        with_fakes(function()
            T.assert.same({ true }, { MySlot:CheckTalentString(RETAIL_TALENT) })

            local changed = {}
            for i = 1, 16 do changed[i] = i end
            fake.header.hash = changed
            T.assert.same({ true, "tree changed", "outdated" }, { MySlot:CheckTalentString(RETAIL_TALENT) })

            fake.header.hash = fake.treeHash
            fake.header.version = 1
            T.assert.same({ false, "version mismatch", "format" }, { MySlot:CheckTalentString(RETAIL_TALENT) })

            fake.header.version = 2
            fake.header.spec = 105
            local ok, err, reason = MySlot:CheckTalentString(RETAIL_TALENT)
            T.assert.equal(false, ok)
            T.assert.is_true(err:find("Spec105", 1, true) ~= nil, err)
            T.assert.equal("spec", reason)

            T.assert.same({}, fake.deleted)
            T.assert.equal(nil, fake.imported)
            T.assert.same({ false, "bad string", "invalid" }, { MySlot:CheckTalentString("") })
        end)
    end)

    T.it("refuses while talents can't change", function()
        with_fakes(function()
            _G.WowStub.in_combat = true
            T.assert.equal(false, (start()))
            _G.WowStub.in_combat = false

            fake.canEdit = false
            fake.editError = "in a mythic keystone"
            T.assert.same({ false, "in a mythic keystone" }, { start() })
            T.assert.equal(nil, fake.imported)
        end)
    end)

    T.it("frees itself when the import is refused", function()
        with_fakes(function()
            fake.importOk = false
            fake.importError = "too many loadouts"
            local done
            T.assert.equal(true, (start(function(ok, err) done = { ok = ok, err = err } end)))
            T.assert.same({ ok = false, err = "too many loadouts" }, done)

            -- Nothing is left pending, so the next attempt can go ahead.
            fake.importOk = true
            T.assert.equal(true, (start()))
            fire("TRAIT_CONFIG_CREATED", { ID = 21, name = "Myslot", type = Enum.TraitConfigType.Combat })
        end)
    end)

    T.it("reports when no loadout can be added", function()
        with_fakes(function()
            fake.canCreate = false
            local done
            start(function(ok, err) done = { ok = ok, err = err } end)
            T.assert.same({ ok = false, err = "Too many saved talent loadouts. Delete one first." }, done)
            T.assert.equal(nil, fake.imported)
        end)
    end)

    T.it("is not offered on classic", function()
        with_fakes(function()
            local saved = _G.WowStub.interface_version
            _G.WowStub.interface_version = 30405
            local ok = start()
            _G.WowStub.interface_version = saved
            T.assert.equal(false, ok)
            T.assert.equal(nil, fake.imported)
        end)
    end)
end)

T.describe("/myslot clear talents", function()

    -- Filled in by the (possibly later) completion callback.
    local result
    local function clear()
        result = nil
        return MySlot:DeleteTalentLoadouts(function(deleted, failed)
            result = { deleted = deleted, failed = failed }
        end)
    end

    T.it("deletes the Myslot loadouts of every spec and nothing else", function()
        with_fakes(function()
            fake.configs = {
                [fake.active] = { name = "Myslot", spec = 102 }, -- in use
                [11] = { name = "Myslot", spec = 102 },
                [12] = { name = "Raid", spec = 102 },
                [13] = { name = "Myslot", spec = 103 },
                [14] = { name = "Myslot", spec = 103 },
                [15] = { name = "Myslot", spec = 999 }, -- another class
            }
            local found = clear()
            T.assert.equal(3, found)
            T.assert.same({ deleted = 3, failed = 0 }, result)
            T.assert.same({ 11, 13, 14 }, fake.deleted)
            T.assert.not_nil(fake.configs[12])
            T.assert.not_nil(fake.configs[15])
            T.assert.not_nil(fake.configs[fake.active])

            found = clear()
            T.assert.equal(0, found)
            T.assert.same({ deleted = 0, failed = 0 }, result)
        end)
    end)

    T.it("deletes one at a time, counting TRAIT_CONFIG_DELETED, not the reply", function()
        with_fakes(function()
            local timers = {}
            _G.C_Timer = { After = function(delay, fn) table.insert(timers, { delay = delay, fn = fn }) end }
            fake.configs = {
                [11] = { name = "Myslot", spec = 102 },
                [13] = { name = "Myslot", spec = 103 },
                [14] = { name = "Myslot", spec = 103 },
            }
            -- The reply says no, but the loadout goes anyway.
            local delete = _G.C_ClassTalents.DeleteConfig
            _G.C_ClassTalents.DeleteConfig = function(id)
                delete(id)
                return false
            end

            clear()
            T.assert.same({ 11 }, fake.deleted, "one request at a time")

            fire("TRAIT_CONFIG_DELETED", 99) -- someone else's
            T.assert.same({ 11 }, fake.deleted)

            fire("TRAIT_CONFIG_DELETED", 11)
            T.assert.same({ 11, 13 }, fake.deleted)

            -- 13 never reports back: its timeout moves on to 14.
            timers[2].fn()
            T.assert.equal(2, timers[2].delay)
            T.assert.same({ 11, 13, 14 }, fake.deleted)

            -- A stale timeout (11's) changes nothing.
            timers[1].fn()
            T.assert.equal(nil, result)

            fire("TRAIT_CONFIG_DELETED", 14)
            T.assert.same({ deleted = 2, failed = 1 }, result)
            T.assert.equal(nil, eventFrame.events.TRAIT_CONFIG_DELETED, "events released")
        end)
    end)

    T.it("is what Clear TALENTLOADOUT (the options button) runs", function()
        with_fakes(function()
            local printed = _G.WowStub.printed
            local before = #printed
            MySlot:Clear("TALENTLOADOUT")
            T.assert.same({ 11 }, fake.deleted)
            T.assert.equal(before + 1, #printed)
            T.assert.is_true(printed[#printed]:find("Deleted 1 'Myslot' talent loadout(s)", 1, true) ~= nil,
                printed[#printed])
        end)
    end)

    T.it("reports the Myslot loadouts it could not delete", function()
        with_fakes(function()
            fake.configs = {
                [11] = { name = "Myslot", spec = 102 },
                [13] = { name = "Myslot", spec = 103 },
            }
            _G.C_ClassTalents.DeleteConfig = function(id) return id ~= 13 end
            clear()
            T.assert.same({ deleted = 1, failed = 1 }, result)

            local printed = _G.WowStub.printed
            MySlot:Clear("TALENTLOADOUT")
            T.assert.is_true(printed[#printed]:find("Could not delete 1 'Myslot' talent loadout(s)", 1, true) ~= nil,
                printed[#printed])
        end)
    end)

    T.it("refuses in combat, while applying or deleting, and on classic", function()
        with_fakes(function()
            _G.WowStub.in_combat = true
            T.assert.equal(false, (clear()))
            _G.WowStub.in_combat = false

            start()
            T.assert.same({ false, "Talents are already being applied" }, { MySlot:DeleteTalentLoadouts() })
            fire("TRAIT_CONFIG_CREATED", { ID = 21, name = "Myslot", type = Enum.TraitConfigType.Combat })

            -- A delete waiting on TRAIT_CONFIG_DELETED blocks both.
            _G.C_Timer = { After = function() end }
            fake.configs[13] = { name = "Myslot", spec = 103 }
            clear()
            T.assert.same({ false, "Talents are already being applied" }, { MySlot:DeleteTalentLoadouts() })
            T.assert.same({ false, "Talents are already being applied" }, { start() })
            fire("TRAIT_CONFIG_DELETED", 13)
            _G.C_Timer = nil

            local saved = _G.WowStub.interface_version
            _G.WowStub.interface_version = 30405
            local ok = clear()
            _G.WowStub.interface_version = saved
            T.assert.equal(false, ok)
            T.assert.same({ 11, 13 }, fake.deleted)
        end)
    end)
end)
-- }}}
