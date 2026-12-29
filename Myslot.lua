local _, MySlot = ...

local L = MySlot.L

local crc32 = MySlot.crc32
local base64 = MySlot.base64

local pblua = MySlot.luapb
local _MySlot = pblua.load_proto_ast(MySlot.ast)


local MYSLOT_AUTHOR = "Boshi Lian <farmer1992@gmail.com>"

local MYSLOT_VER = 42

-- TWW Beta Compat code (fix and cleanup below later)
local PickupSpell = C_Spell and C_Spell.PickupSpell or _G.PickupSpell
local PickupItem = C_Item and C_Item.PickupItem or _G.PickupItem
local GetSpellInfo = C_Spell and C_Spell.GetSpellName or _G.GetSpellInfo
local GetSpellLink = C_Spell and C_Spell.GetSpellLink or _G.GetSpellLink
local PickupSpellBookItem = C_SpellBook and C_SpellBook.PickupSpellBookItem or _G.PickupSpellBookItem
local GetAddOnMetadata = (C_AddOns and C_AddOns.GetAddOnMetadata) and C_AddOns.GetAddOnMetadata or _G.GetAddOnMetadata
-- GetFlyoutInfo is retail-only (nil on Classic 2.5.x); fall back to a no-op so
-- importing a retail profile's flyout slot degrades to "ignore unlearned skill"
-- instead of throwing the generic "unknown error" inside RecoverData.
local GetFlyoutInfo = _G.GetFlyoutInfo or function() return nil end
-- TWW Beta Compat End
-- Polyfill for deprecated Blizzard Macro Globals in Midnight 12.1
local MacroConsts = _G.Constants and _G.Constants.MacroConsts
local MAX_ACCOUNT_MACROS = _G.MAX_ACCOUNT_MACROS
    or (MacroConsts and MacroConsts.MAX_ACCOUNT_MACROS) or 120
local MAX_CHARACTER_MACROS = _G.MAX_CHARACTER_MACROS
    or (MacroConsts and MacroConsts.MAX_CHARACTER_MACROS) or 30
-- Polyfill for deprecated Blizzard Macro Globals in Midnight 12.1 END
-- local MYSLOT_IS_DEBUG = true
local MYSLOT_LINE_SEP = IsWindowsClient() and "\r\n" or "\n"
local MYSLOT_MAX_ACTIONBAR = 180

-- {{{ SLOT TYPE
local MYSLOT_SPELL = _MySlot.Slot.SlotType.SPELL
local MYSLOT_COMPANION = _MySlot.Slot.SlotType.COMPANION
local MYSLOT_ITEM = _MySlot.Slot.SlotType.ITEM
local MYSLOT_MACRO = _MySlot.Slot.SlotType.MACRO
local MYSLOT_FLYOUT = _MySlot.Slot.SlotType.FLYOUT
local MYSLOT_EQUIPMENTSET = _MySlot.Slot.SlotType.EQUIPMENTSET
local MYSLOT_EMPTY = _MySlot.Slot.SlotType.EMPTY
local MYSLOT_SUMMONPET = _MySlot.Slot.SlotType.SUMMONPET
local MYSLOT_SUMMONMOUNT = _MySlot.Slot.SlotType.SUMMONMOUNT
local MYSLOT_OUTFIT = _MySlot.Slot.SlotType.OUTFIT
local MYSLOT_NOTFOUND = "notfound"

MySlot.SLOT_TYPE = {
    ["spell"] = MYSLOT_SPELL,
    ["companion"] = MYSLOT_COMPANION,
    ["macro"] = MYSLOT_MACRO,
    ["item"] = MYSLOT_ITEM,
    ["flyout"] = MYSLOT_FLYOUT,
    ["petaction"] = MYSLOT_EMPTY,
    ["futurespell"] = MYSLOT_EMPTY,
    ["equipmentset"] = MYSLOT_EQUIPMENTSET,
    ["summonpet"] = MYSLOT_SUMMONPET,
    ["summonmount"] = MYSLOT_SUMMONMOUNT,
    ["outfit"] = MYSLOT_OUTFIT,
    [MYSLOT_NOTFOUND] = MYSLOT_EMPTY,
}
-- }}}

local MYSLOT_BIND_CUSTOM_FLAG = 0xFFFF

-- WoW provides geterrorhandler(); plain Lua (CI / standalone harness) does not.
-- Resolve it once with a print-based fallback so RunAsync's error paths never
-- raise "attempt to call a nil value" and mask the original error.
local geterrorhandler = _G.geterrorhandler or function() return print end

-- Yield back to the WoW runtime when running inside a coroutine (e.g. the test
-- harness, or any future async import/export driver). This lets the per-script
-- watchdog ("script ran too long") reset between heavy phases. It is a no-op on
-- the main thread, so synchronous callers (the GUI import path) are unaffected.
local function MaybeYield(progress)
    -- coroutine.running() returns nil on the main thread in Lua 5.1, but
    -- (thread, true) on the main thread in LuaJIT. The second return value tells
    -- the two apart so this stays a true no-op when not actually in a coroutine.
    -- The optional `progress` (0..1) is forwarded to the async runner so callers
    -- like RecoverData can drive a progress bar; synchronous callers ignore it.
    local co, isMain = coroutine.running()
    if co and not isMain then
        coroutine.yield(progress)
    end
end

-- Run fn() inside a coroutine, pumping it one step per frame with C_Timer so
-- heavy work (e.g. importing a large profile) yields back to the WoW runtime and
-- never trips the "script ran too long" watchdog. Values yielded by fn (a 0..1
-- progress fraction, via MaybeYield) are forwarded to onProgress; onDone(ok) is
-- called when the coroutine finishes or errors. Falls back to a synchronous call
-- when no frame scheduler is available (CI / very old clients).
function MySlot:RunAsync(fn, onProgress, onDone)
    if not (C_Timer and C_Timer.After) then
        local ok, err = pcall(fn)
        if not ok then
            geterrorhandler()(err)
        end
        if onProgress then onProgress(1) end
        if onDone then onDone(ok) end
        return
    end

    local co = coroutine.create(fn)
    local function step()
        local ok, progress = coroutine.resume(co)
        if not ok then
            geterrorhandler()(progress)
            if onDone then onDone(false) end
            return
        end
        if coroutine.status(co) == "dead" then
            if onProgress then onProgress(1) end
            if onDone then onDone(true) end
            return
        end
        if onProgress and type(progress) == "number" then
            onProgress(progress)
        end
        C_Timer.After(0, step)
    end
    step()
end

-- {{{ MergeTable
-- return item count merge into target
local function MergeTable(target, source)
    if source then
        assert(type(target) == 'table' and type(source) == 'table')
        local n = 0
        for _, b in ipairs(source) do
            assert(b < 256)
            target[#target + 1] = b
            n = n + 1
            if n % 1024 == 0 then
                MaybeYield()
            end
        end
        return #source
    else
        return 0
    end
end
-- }}}

-- fix unpack stackoverflow
local function StringToTable(s)
    if type(s) ~= 'string' then
        return {}
    end
    local r = {}
    for i = 1, string.len(s) do
        r[#r + 1] = string.byte(s, i)
        if i % 1024 == 0 then
            MaybeYield()
        end
    end
    return r
end

local function TableToString(s)
    if type(s) ~= 'table' then
        return ''
    end
    local t = {}
    local n = 0
    for _, c in pairs(s) do
        t[#t + 1] = string.char(c)
        n = n + 1
        if n % 1024 == 0 then
            MaybeYield()
        end
    end
    return table.concat(t)
end

local function CreateSpellOverrideMap()
    local spellOverride = {}

    if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines then
        -- 11.0 only
        for skillLineIndex = 1, C_SpellBook.GetNumSpellBookSkillLines() do
            local skillLineInfo = C_SpellBook.GetSpellBookSkillLineInfo(skillLineIndex)
            for i = 1, skillLineInfo.numSpellBookItems do
                local spellIndex = skillLineInfo.itemIndexOffset + i
                local spellType, id, spellId = C_SpellBook.GetSpellBookItemType(spellIndex, Enum.SpellBookSpellBank.Player)
                if spellId then
                    local newid = C_Spell.GetOverrideSpell(spellId)
                    if newid ~= spellId then
                        spellOverride[newid] = spellId
                    end
                elseif spellType == Enum.SpellBookItemType.Flyout then
                    local _, _, numSlots, isKnown = GetFlyoutInfo(id);
                    if isKnown and (numSlots > 0) then
                        for k = 1, numSlots do
                            local spellID, overrideSpellID = GetFlyoutSlotInfo(id, k)
                            spellOverride[overrideSpellID] = spellID
                        end
                    end
                end
            end
        end

        -- WoW Forever (toc 16001) runs the 12.1 engine, so it reaches this
        -- branch, but with vanilla content: it defines no MAX_TALENT_TIERS /
        -- NUM_TALENT_COLUMNS, and the PvP talent API can't be assumed either.
        if GetNumSpecGroups and GetTalentInfo and MAX_TALENT_TIERS and NUM_TALENT_COLUMNS then
            local isInspect = false
            for specIndex = 1, GetNumSpecGroups(isInspect) do
                for tier = 1, MAX_TALENT_TIERS do
                    for column = 1, NUM_TALENT_COLUMNS do
                        local spellId = select(6, GetTalentInfo(tier, column, specIndex))
                        if spellId then
                            local newid = C_Spell.GetOverrideSpell(spellId)
                            if newid ~= spellId then
                                spellOverride[newid] = spellId
                            end
                        end
                    end
                end
            end
        end

        if C_SpecializationInfo and C_SpecializationInfo.GetPvpTalentSlotInfo and GetPvpTalentInfoByID then
            for pvpTalentSlot = 1, 3 do
                local slotInfo = C_SpecializationInfo.GetPvpTalentSlotInfo(pvpTalentSlot)
                if slotInfo ~= nil then
                    for i, pvpTalentID in ipairs(slotInfo.availableTalentIDs) do
                        local spellId = select(6, GetPvpTalentInfoByID(pvpTalentID))
                        if spellId then
                            local newid = C_Spell.GetOverrideSpell(spellId)
                            if newid ~= spellId then
                                spellOverride[newid] = spellId
                            end
                        end
                    end
                end
            end
        end
    end

    return spellOverride
end

function MySlot:Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|CFFFF0000<|r|CFFFFD100Myslot|r|CFFFF0000>|r" .. (msg or "nil"))
end

-- {{{ GetMacroInfo
function MySlot:GetMacroInfo(macroId)
    -- {macroId ,icon high 8, icon low 8 , namelen, ..., bodylen, ...}

    local name, iconTexture, body  = GetMacroInfo(macroId)

    if not name then
        return nil
    end

    iconTexture = gsub(strupper(iconTexture or "INV_Misc_QuestionMark"), "INTERFACE\\ICONS\\", "")

    local msg = _MySlot.Macro()
    msg.id = macroId
    msg.icon = iconTexture
    msg.name = name
    msg.body = body

    return msg
end

-- }}}

-- {{{ GetActionInfo
function MySlot:GetActionInfo(slotId)
    local slotType, index, subType = GetActionInfo(slotId)
    local strindexOverride = nil
    if MySlot.SLOT_TYPE[slotType] == MYSLOT_EQUIPMENTSET then
        -- i starts from 0 https://github.com/tg123/myslot/issues/10 weird blz
        for i = 0, C_EquipmentSet.GetNumEquipmentSets() do
            if C_EquipmentSet.GetEquipmentSetInfo(i) == index then
                index = i
                break
            end
        end
    elseif MySlot.SLOT_TYPE[slotType] == MYSLOT_OUTFIT then
        -- `index` is the account-wide outfitID. Also record the outfit name so
        -- Import can fall back to matching by name when the id doesn't exist
        -- (e.g. importing someone else's export). https://github.com/tg123/myslot/issues/110
        if C_TransmogOutfitInfo and C_TransmogOutfitInfo.GetOutfitInfo then
            ---@cast index number
            local outfitInfo = C_TransmogOutfitInfo.GetOutfitInfo(index)
            if outfitInfo then
                strindexOverride = outfitInfo.name
            end
        end
    elseif not MySlot.SLOT_TYPE[slotType] then
        if slotType then
            self:Print(L["[WARN] Skipped an unsupported slot type [ %s ]. Please contact %s"]:format(slotType, MYSLOT_AUTHOR))
        end
        return nil
    elseif slotType == "macro" and subType then
        PickupAction(slotId)
        _, index = GetCursorInfo()
        PlaceAction(slotId)
    elseif slotType == "spell" and subType == "assistedcombat" then
        index = C_AssistedCombat.GetActionSpell()
    elseif not index then
        return nil
    end

    local msg = _MySlot.Slot()
    msg.id = slotId
    msg.type = MySlot.SLOT_TYPE[slotType]
    if type(index) == 'string' then
        msg.strindex = index
        msg.index = 0
    else
        msg.index = index
    end
    if strindexOverride then
        msg.strindex = strindexOverride
    end
    return msg
end

-- }}}

function MySlot:GetPetActionInfo(slotId)
    local name, _, isToken, _, _, _, spellID = GetPetActionInfo(slotId)

    local msg = _MySlot.Slot()
    msg.id = slotId
    msg.type = MYSLOT_SPELL

    if isToken then
        msg.strindex = name
        msg.index = 0
    elseif spellID then
        msg.index = spellID
    elseif not name then
        msg.index = 0
        msg.type = MYSLOT_EMPTY
    else
        return nil
    end

    return msg
end

-- {{{ GetBindingInfo
-- {{{ Serialzie Key
local function KeyToByte(key, command)
    -- {mod , key , command high 8, command low 8}
    if not key then
        return nil
    end

    local mod = nil
    local _, _, _mod, _key = string.find(key, "(.+)-(.+)")
    if _mod and _key then
        mod, key = _mod, _key
    end

    mod = mod or "NONE"

    local modCode, modMask = MySlot:EncodeModKey(mod)
    if not modCode then
        MySlot:Print(L["[WARN] Skipped an unsupported key binding [ %s ]. Please contact %s"]:format(mod, MYSLOT_AUTHOR))
        return nil
    end

    local msg = _MySlot.Key()
    if MySlot.KEYS[key] then
        msg.key = MySlot.KEYS[key]
    else
        msg.key = MySlot.KEYS["KEYCODE"]
        msg.keycode = key
    end
    msg.mod = modCode
    msg.modmask = modMask

    return msg
end
-- }}}

-- "GAMEPAD" for controller buttons (PAD1, SHIFT-PADDUP, ...), "KEYBOARD" for
-- everything else, including mouse buttons.
function MySlot:GetBindingKind(key)
    local gamepad
    if IsBindingForGamePad then
        gamepad = IsBindingForGamePad(key)
    else
        gamepad = key:find("^PAD") or key:find("%-PAD")
    end
    return gamepad and "GAMEPAD" or "KEYBOARD"
end

-- opt.ignoreBinding skips every key; opt.ignoreBindings[KEYBOARD|GAMEPAD]
-- skips one kind.
function MySlot:IsBindingKeyIgnored(opt, key)
    if not opt then
        return false
    end
    if opt.ignoreBinding then
        return true
    end
    return opt.ignoreBindings ~= nil and opt.ignoreBindings[self:GetBindingKind(key)] == true
end

function MySlot:GetBindingInfo(index, opt)
    -- GetBinding returns every key bound to the command; gamepad users often
    -- have a PAD* button on top of two keyboard keys. Pass true so PAD* keys
    -- are returned even when gamepad support is disabled.
    local _command = GetBinding(index, true)
    local allKeys = { select(3, GetBinding(index, true)) }

    if not _command then
        return
    end

    local command = MySlot.BINDS[_command]

    local msg = _MySlot.Bind()

    if not command then
        msg.command = _command
        command = MYSLOT_BIND_CUSTOM_FLAG
    end

    msg.id = command

    local kept = {}
    for i = 1, table.maxn(allKeys) do
        local key = allKeys[i]
        if key and not self:IsBindingKeyIgnored(opt, key) then
            local k = KeyToByte(key)
            if k then
                kept[#kept + 1] = k
            end
        end
    end

    msg.key1 = kept[1]
    msg.key2 = kept[2]
    for i = 3, #kept do
        msg.keys = msg.keys or {}
        table.insert(msg.keys, kept[i])
    end

    if msg.key1 or msg.key2 or msg.keys then
        return msg
    else
        return nil
    end
end

-- }}}

-- Talent string of the current character: the retail loadout export string, or
-- the "x/y/z" talent tab point spread on classic. nil when the client has no
-- talents (yet).
function MySlot:GetTalentString()
    -- maybe classic
    if GetTalentTabInfo then

        -- wlk
        if tonumber(select(3, GetTalentTabInfo(1)), 10) then
            return select(3, GetTalentTabInfo(1)) ..  "/" .. select(3, GetTalentTabInfo(2)) .. "/" .. select(3, GetTalentTabInfo(3))
        end

        -- other
        if tonumber(select(5, GetTalentTabInfo(1)), 10) then
            return select(5, GetTalentTabInfo(1)) ..  "/" .. select(5, GetTalentTabInfo(2)) .. "/" .. select(5, GetTalentTabInfo(3))
        end
    end

    -- 11.0
    if PlayerSpellsFrame_LoadUI then
        return self:GetActiveTalentString()
    end

    return nil
end

-- Talent loadout strings, which the talent window can import, came with the
-- Dragonflight talent rework (10.0) and only exist on retail. Classic flavors
-- export "x/y/z" points per tree, which nothing can import. WoW Forever runs
-- the modern engine but reports its vanilla content interface (16001), so the
-- version, not the presence of the retail talent UI, is the reliable signal.
local TALENT_STRING_MIN_INTERFACE = 100000
function MySlot:IsTalentStringSupported()
    return (select(4, GetBuildInfo()) or 0) >= TALENT_STRING_MIN_INTERFACE
end

-- Shortest value we accept as a loadout string. Every other header value
-- Myslot writes (name, class, spec, level, versions) stays well below this
-- once values containing spaces or punctuation are ruled out.
local MYSLOT_TALENT_STRING_MIN_LEN = 20

local function IsLoadoutString(value)
    return #value >= MYSLOT_TALENT_STRING_MIN_LEN and value:match("^[%w%+/=]+$") ~= nil
end

-- Pulls the talent loadout string back out of an exported profile's
-- "# Talents: ..." header so it can be copied into the talent window or
-- compared against the player's own build. The header label is localized, so a
-- profile exported by a client running another language falls back to the
-- first header value that looks like a loadout string. Returns nil when the
-- profile carries none, including the "x/y/z" point spread of classic exports.
-- Only older profiles need this, see MySlot:GetProfileTalent.
function MySlot:ParseTalentString(text)
    if type(text) ~= "string" then
        return nil
    end

    local label = type(TALENTS) == "string" and TALENTS or "Talents"
    local guess

    for line in text:gmatch("[^\r\n]+") do
        local first = line:sub(1, 1)
        if first == "#" then
            local key, value = line:match("^#%s*(.-)%s*:%s*(.-)%s*$")
            if value and IsLoadoutString(value) then
                if key == label or key == "Talents" then
                    return value
                end

                guess = guess or value
            end
        elseif first ~= "@" and strtrim(line) ~= "" then
            -- headers all sit above the base64 payload, no need to scan further
            break
        end
    end

    return guess
end

-- {{{ View talents
-- WoW Forever's talent window has no loadout list, so there is nothing to
-- import a loadout string into. It can still show one, read-only, when the
-- player clicks a talent build link in chat. Only that click may open it:
-- anything addon code makes the talent window do runs tainted (#157).
function MySlot:IsTalentViewSupported()
    return not self:IsTalentStringSupported() and PlayerSpellsFrame_LoadUI ~= nil
        and C_ClassTalents ~= nil and C_ClassTalents.InitializeViewLoadout ~= nil
end

-- The character level in an exported profile's "# Level: ..." header, which is
-- the only one with just a number. Its label is localized.
local function ParseProfileLevel(text)
    for line in text:gmatch("[^\r\n]+") do
        local first = line:sub(1, 1)
        if first ~= "#" and first ~= "@" and strtrim(line) ~= "" then
            return nil
        end
        local level = line:match("^#[^:]*:%s*(%d+)%s*$")
        if level then
            return tonumber(level)
        end
    end
end

local LOADOUT_HEADER_BITS = 8 + 16 + 128

-- Chat link that shows an exported profile's talents in the talent window, and
-- whether they were saved from another version of the talent tree. Returns nil
-- and a localized error message when they can't be shown.
function MySlot:GetTalentLink(text)
    local str, level = self:GetProfileTalent(text)
    if not str or not self:IsTalentViewSupported() then
        return nil, L["No talent string in this profile"]
    end

    -- Header: version, spec and tree hash (Blizzard_ClassTalentImportExport.lua).
    local stream = ExportUtil.MakeImportDataStream(str)
    if stream:GetNumberOfBits() < LOADOUT_HEADER_BITS then
        return nil, LOADOUT_ERROR_BAD_STRING
    end
    if stream:ExtractValue(8) ~= C_Traits.GetLoadoutSerializationVersion() then
        return nil, LOADOUT_ERROR_SERIALIZATION_VERSION_MISMATCH
    end
    local specID = stream:ExtractValue(16)
    local treeID = C_ClassTalents.GetTraitTreeForSpec(specID)
    if not treeID then
        return nil, L["These talents are from another game version"]
    end

    -- Third-party sites may leave the hash empty.
    local differs, hasHash = false, false
    for _, value in ipairs(C_Traits.GetTreeHash(treeID)) do
        local saved = stream:ExtractValue(8)
        hasHash = hasHash or saved ~= 0
        differs = differs or saved ~= value
    end

    local link = ("|cff4e96f7|Htalentbuild:%d:%d:%s|h[%s]|h|r"):format(specID, level or UnitLevel("player"), str,
        L["View talents"])
    return link, hasHash and differs
end
-- }}}

-- {{{ Apply talent string (issue #129)
-- Talents are loaded the same way Blizzard's own "Import Loadout" dialog does
-- it: the string is decoded into loadout entries and saved as a new loadout
-- with C_ClassTalents.ImportLoadout. Once the server has created (and
-- populated) that loadout, the player picks it in the talent window's loadout
-- list and clicks "Apply Changes" to commit it.
--
-- Nothing here opens, closes or selects anything in the talent window
-- (PlayerSpellsFrame): whatever addon code makes it do runs tainted, and
-- tainted talent window state later taints the action bars, which then fail
-- in combat (#157). Selecting the loadout from here also raced Blizzard's own
-- SELECTED_LOADOUT_CHANGED handling, which selects it without loading it, so
-- "Apply Changes" saved the old talents into it instead.
--
-- Decoding and encoding reuse Blizzard's codec (ClassTalentImportExportMixin)
-- through a private copy for the same reason; its helpers only ever call each
-- other through self.

-- One stable name, so applying again replaces the previous loadout instead of
-- filling up the limited list of saved loadouts.
local MYSLOT_TALENT_LOADOUT_NAME = "Myslot"
-- Seconds to wait for the server to create the loadout.
local MYSLOT_TALENT_APPLY_TIMEOUT = 30

local talentCodec
local function GetTalentCodec()
    if not talentCodec then
        if PlayerSpellsFrame_LoadUI then
            PlayerSpellsFrame_LoadUI()
        end
        if ClassTalentImportExportMixin and CreateFromMixins then
            talentCodec = CreateFromMixins(ClassTalentImportExportMixin)
        end
    end
    return talentCodec
end

-- The global versions are deprecated and don't exist on WoW Forever.
local function CurrentSpecID()
    local api = C_SpecializationInfo
    local getSpec = api and api.GetSpecialization or GetSpecialization
    local getInfo = api and api.GetSpecializationInfo or GetSpecializationInfo
    local index = getSpec and getSpec()
    return index and getInfo and getInfo(index) or nil
end

-- The config of the active talents. Like its talent window, WoW Forever falls
-- back to the config of the active (dual) spec when there is no active one.
local function CurrentTalentConfigID()
    local configID = C_ClassTalents.GetActiveConfigID()
    local api = C_SpecializationInfo
    if not configID and not MySlot:IsTalentStringSupported()
        and api and api.GetCombatConfigIDForSpecGroup and api.GetActiveSpecGroup then
        configID = api.GetCombatConfigIDForSpecGroup(api.GetActiveSpecGroup())
    end
    return configID
end

local function IsTalentWindowShown()
    return PlayerSpellsFrame and PlayerSpellsFrame:IsShown() or false
end

-- The tree the talent window (and so every exported string) hashes for the
-- active config of the current spec.
local function ActiveTreeID(configID, specID)
    local configInfo = configID and C_Traits.GetConfigInfo(configID)
    return configInfo and configInfo.treeIDs and configInfo.treeIDs[1]
        or (configID and specID and C_ClassTalents.GetTraitTreeForSpec(specID))
end

-- The loadout string of the active talents, built like the talent window's
-- export ("Copy to Clipboard") does it. nil when there are no talents yet.
function MySlot:GetActiveTalentString()
    local codec = GetTalentCodec()
    if not (codec and ExportUtil and ExportUtil.MakeExportDataStream and C_Traits and C_ClassTalents) then
        return nil
    end

    local configID = CurrentTalentConfigID()
    local specID = CurrentSpecID()
    local treeID = ActiveTreeID(configID, specID)
    if not (configID and specID and treeID) then
        return nil
    end

    local ok, str = pcall(function()
        local stream = ExportUtil.MakeExportDataStream()
        codec:WriteLoadoutHeader(stream, C_Traits.GetLoadoutSerializationVersion(), specID, C_Traits.GetTreeHash(treeID))
        codec:WriteLoadoutContent(stream, configID, treeID)
        return stream:GetExportString()
    end)
    return ok and str or nil
end

-- Decodes a loadout string into its spec and per-node selections, or nil.
-- Also returns the tree it was read with and, for the current spec, the
-- active config (to look up node info).
local function ReadTalentSelections(str)
    local codec = GetTalentCodec()
    if not (codec and ExportUtil and C_Traits and C_ClassTalents) then
        return nil
    end

    local ok, specID, content, treeID, configID = pcall(function()
        local stream = ExportUtil.MakeImportDataStream(str)
        local headerValid, serializationVersion, specID = codec:ReadLoadoutHeader(stream)
        if not headerValid or serializationVersion ~= C_Traits.GetLoadoutSerializationVersion() then
            return nil
        end
        local treeID, configID
        if specID == CurrentSpecID() then
            configID = C_ClassTalents.GetActiveConfigID()
            treeID = ActiveTreeID(configID, specID)
        end
        treeID = treeID or C_ClassTalents.GetTraitTreeForSpec(specID)
        if not treeID then
            return nil
        end
        return specID, codec:ReadLoadoutContent(stream, treeID), treeID, configID
    end)
    if not ok or type(content) ~= "table" then
        return nil
    end
    return specID, content, treeID, configID
end

-- Max ranks of the index-th node of a tree, like ConvertToImportLoadoutEntryInfo
-- looks them up. nil when unknown.
local function TalentNodeMaxRanks(treeID, configID, index)
    if not (configID and C_Traits.GetTreeNodes and C_Traits.GetNodeInfo) then
        return nil
    end
    local ok, maxRanks = pcall(function()
        local nodeID = C_Traits.GetTreeNodes(treeID)[index]
        local info = nodeID and C_Traits.GetNodeInfo(configID, nodeID)
        return info and info.maxRanks
    end)
    if ok and type(maxRanks) == "number" and maxRanks > 0 then
        return maxRanks
    end
    return nil
end

-- The ranks a decoded node buys: a fully ranked node is written without a
-- count, so it only equals an explicit count when the node's max is known.
local function TalentNodeRanks(node, maxRanks)
    if node.isPartiallyRanked then
        return node.partialRanksPurchased
    end
    return maxRanks or "max"
end

-- Whether two decoded nodes select the same, as Blizzard's import reads them:
-- an unselected node selects nothing, a granted one buys no ranks, and only a
-- choice node picks an entry.
local function IsSameTalentNode(a, b, maxRanksOf)
    if not a.isNodeSelected or not b.isNodeSelected then
        return (not a.isNodeSelected) == (not b.isNodeSelected)
    end
    if (not a.isNodeGranted) ~= (not b.isNodeGranted) or (not a.isChoiceNode) ~= (not b.isChoiceNode) then
        return false
    end
    if a.isChoiceNode and a.choiceNodeSelection ~= b.choiceNodeSelection then
        return false
    end
    if a.isNodeGranted then
        return true
    end
    if a.isPartiallyRanked and b.isPartiallyRanked then
        return a.partialRanksPurchased == b.partialRanksPurchased
    end
    if not a.isPartiallyRanked and not b.isPartiallyRanked then
        return true
    end
    local maxRanks = maxRanksOf()
    return TalentNodeRanks(a, maxRanks) == TalentNodeRanks(b, maxRanks)
end

-- Whether two loadout strings select the same talents. The same build can be
-- written differently: a string saved before a talent tree hotfix, or made by
-- a talent calculator site, carries another (or an empty) tree hash. So
-- compare what they decode to, and fall back to the text when they don't.
function MySlot:IsSameTalentString(a, b)
    if a == b then
        return true
    end
    if type(a) ~= "string" or type(b) ~= "string" or not self:IsTalentStringSupported() then
        return false
    end

    local specA, nodesA, treeID, configID = ReadTalentSelections(a)
    local specB, nodesB = ReadTalentSelections(b)
    if not (nodesA and nodesB) or specA ~= specB or #nodesA ~= #nodesB then
        return false
    end

    for i, nodeA in ipairs(nodesA) do
        local maxRanksOf = function() return TalentNodeMaxRanks(treeID, configID, i) end
        if not IsSameTalentNode(nodeA, nodesB[i], maxRanksOf) then
            return false
        end
    end
    return true
end

-- In-flight apply: { specID, hasRanks, entries, importString, onDone,
-- configID? }
local pendingTalentApply
-- In-flight delete: { configIDs, index, current, deleted, failed, onDone }
local pendingTalentDelete

-- One frame for the events of both; each flow only registers what it waits on.
local talentEventFrame
local OnTalentEvent
local function GetTalentEventFrame()
    if not talentEventFrame then
        talentEventFrame = CreateFrame("Frame")
        talentEventFrame:SetScript("OnEvent", function(...)
            OnTalentEvent(...)
        end)
    end
    return talentEventFrame
end

local function FinishTalentApply(ok, err)
    local pending = pendingTalentApply
    pendingTalentApply = nil
    if talentEventFrame then
        talentEventFrame:UnregisterEvent("TRAIT_CONFIG_CREATED")
        talentEventFrame:UnregisterEvent("TRAIT_CONFIG_UPDATED")
    end
    if pending and pending.onDone then
        pending.onDone(ok, err)
    end
end

-- {{{ Deleting loadouts
-- Deleting in bulk from the game failed for every loadout by DeleteConfig's
-- reply, although addons that bulk-delete loadouts ignore that reply and go by
-- TRAIT_CONFIG_DELETED. So assume the request completes later, and don't pile
-- up requests (more deletes, or ImportLoadout) before it has: delete one
-- loadout at a time, count it by its TRAIT_CONFIG_DELETED, and count one that
-- doesn't report back within the timeout as not deleted.
local MYSLOT_TALENT_DELETE_TIMEOUT = 2

local function FinishTalentDelete()
    local job = pendingTalentDelete
    pendingTalentDelete = nil
    if talentEventFrame then
        talentEventFrame:UnregisterEvent("TRAIT_CONFIG_DELETED")
    end
    if job and job.onDone then
        job.onDone(job.deleted, job.failed)
    end
end

local function DeleteNextTalentLoadout(job)
    while pendingTalentDelete == job do
        job.index = job.index + 1
        local configID = job.configIDs[job.index]
        if not configID then
            FinishTalentDelete()
            return
        end
        job.current = configID

        local called, requested = pcall(C_ClassTalents.DeleteConfig, configID)
        if not called then
            job.failed = job.failed + 1
        elseif C_Timer and C_Timer.After then
            local step = job.index
            C_Timer.After(MYSLOT_TALENT_DELETE_TIMEOUT, function()
                if pendingTalentDelete == job and job.index == step then
                    job.failed = job.failed + 1
                    DeleteNextTalentLoadout(job)
                end
            end)
            -- Continued by TRAIT_CONFIG_DELETED or the timeout.
            return
        elseif requested then
            -- No timers to wait with: all there is to go by is the reply.
            job.deleted = job.deleted + 1
        else
            job.failed = job.failed + 1
        end
    end
end

local function OnTalentLoadoutDeleted(configID)
    local job = pendingTalentDelete
    if not job or configID ~= job.current then
        return
    end
    job.current = nil
    job.deleted = job.deleted + 1
    DeleteNextTalentLoadout(job)
end

-- The "Myslot" loadouts saved for the given specs.
local function FindMyslotTalentLoadouts(specIDs)
    local configIDs = {}
    local active = C_ClassTalents.GetActiveConfigID()
    for _, specID in ipairs(specIDs) do
        for _, configID in ipairs(C_ClassTalents.GetConfigIDsBySpecID(specID) or {}) do
            local info = C_Traits.GetConfigInfo(configID)
            if configID ~= active and info and info.name == MYSLOT_TALENT_LOADOUT_NAME then
                configIDs[#configIDs + 1] = configID
            end
        end
    end
    return configIDs
end

-- Deletes configIDs one at a time, then calls onDone(deleted, failed).
local function StartTalentDelete(configIDs, onDone)
    local job = {
        configIDs = configIDs,
        index = 0,
        deleted = 0,
        failed = 0,
        onDone = onDone,
    }
    pendingTalentDelete = job
    GetTalentEventFrame():RegisterEvent("TRAIT_CONFIG_DELETED")
    DeleteNextTalentLoadout(job)
end
-- }}}

-- The loadout exists (and is populated): it is in the talent window's loadout
-- list now, for the player to pick and apply.
local function OnTalentLoadoutReady(pending)
    if pendingTalentApply == pending then
        FinishTalentApply(true)
    end
end

OnTalentEvent = function(_, event, ...)
    if event == "TRAIT_CONFIG_DELETED" then
        OnTalentLoadoutDeleted(...)
        return
    end

    local pending = pendingTalentApply
    if not pending then
        return
    end

    if event == "TRAIT_CONFIG_CREATED" then
        local configInfo = ...
        if pending.configID or not configInfo or configInfo.name ~= MYSLOT_TALENT_LOADOUT_NAME then
            return
        end
        if Enum.TraitConfigType and configInfo.type ~= Enum.TraitConfigType.Combat then
            return
        end

        pending.configID = configInfo.ID
        -- A loadout with purchased ranks may still be empty right after being
        -- created; TRAIT_CONFIG_UPDATED follows once it is populated.
        if not pending.hasRanks or C_ClassTalents.IsConfigPopulated(pending.configID) then
            OnTalentLoadoutReady(pending)
        end
    elseif event == "TRAIT_CONFIG_UPDATED" then
        local configID = ...
        if pending.configID and configID == pending.configID then
            OnTalentLoadoutReady(pending)
        end
    end
end

-- Decodes and validates a loadout string for the current spec. Returns the
-- loadout entries, the spec ID and, when the string was saved from another
-- version of the talent tree, the warning "outdated" (see below). Returns nil,
-- nil, a localized error message and a reason when it can't be used: "format"
-- (saved by another loadout string format), "spec" (for another
-- specialization) or "invalid".
--
-- Blizzard's import refuses strings whose tree hash doesn't match the current
-- tree, which also refuses every string saved before a patch that merely tuned
-- talents. Nodes are stored in tree order, so such a string still decodes
-- fine unless nodes were added or removed; the result only ever gets loaded
-- into the talent window for the player to review before applying it, so we
-- accept it with a warning. (Talent calculator sites write an empty hash to
-- skip the same check.)
local function DecodeTalentString(str)
    local codec = GetTalentCodec()
    if not (codec and ExportUtil and C_Traits and C_ClassTalents) then
        return nil, nil, LOADOUT_ERROR_IMPORT_FAILED, "invalid"
    end

    local stream = ExportUtil.MakeImportDataStream(str)
    local headerValid, serializationVersion, specID, treeHash = codec:ReadLoadoutHeader(stream)
    if not headerValid then
        return nil, nil, LOADOUT_ERROR_BAD_STRING, "invalid"
    end
    if serializationVersion ~= C_Traits.GetLoadoutSerializationVersion() then
        return nil, nil, LOADOUT_ERROR_SERIALIZATION_VERSION_MISMATCH, "format"
    end

    if specID ~= CurrentSpecID() then
        local specName = GetSpecializationInfoByID and select(2, GetSpecializationInfoByID(specID))
        if specName then
            return nil, nil, L["These talents are for %s. Switch to that specialization first."]:format(specName), "spec"
        end
        return nil, nil, LOADOUT_ERROR_WRONG_SPEC, "spec"
    end

    local configID = C_ClassTalents.GetActiveConfigID()
    local treeID = ActiveTreeID(configID, specID)
    if not treeID then
        return nil, nil, LOADOUT_ERROR_IMPORT_FAILED, "invalid"
    end

    -- Third-party sites may leave the hash empty to skip this check.
    local outdated = not codec:IsHashEmpty(treeHash)
        and not codec:HashEquals(treeHash, C_Traits.GetTreeHash(treeID))

    -- A string for an older tree may run out of bits or point at entries that
    -- no longer exist.
    local ok, entries = pcall(function()
        local content = codec:ReadLoadoutContent(stream, treeID)
        return codec:ConvertToImportLoadoutEntryInfo(configID, treeID, content)
    end)
    if not ok or type(entries) ~= "table" then
        return nil, nil, outdated and LOADOUT_ERROR_TREE_CHANGED or LOADOUT_ERROR_BAD_STRING, "invalid"
    end

    return entries, specID, outdated and "outdated" or nil
end

-- Whether ApplyTalentString can load this loadout string right now, as far as
-- the string itself is concerned (spec, format, ...). Returns true, plus a
-- localized message and the reason "outdated" when it was saved from another
-- version of the talent tree and may load imperfectly; or false, a localized
-- message and the reason code of DecodeTalentString when it can't be loaded.
function MySlot:CheckTalentString(str)
    if not self:IsTalentStringSupported() or type(str) ~= "string" or str == "" then
        return false, LOADOUT_ERROR_BAD_STRING, "invalid"
    end

    local entries, _, warningOrErr, reason = DecodeTalentString(str)
    if not entries then
        return false, warningOrErr, reason
    end
    if warningOrErr == "outdated" then
        return true, LOADOUT_ERROR_TREE_CHANGED, "outdated"
    end
    return true
end

-- Deletes the "Myslot" talent loadouts that "Apply talents" created, in every
-- specialization of the player's class. Talents in use are kept, only the
-- saved loadouts go. Returns how many it found and calls onDone(deleted,
-- failed) when done; or returns false and a localized error message.
function MySlot:DeleteTalentLoadouts(onDone)
    if not self:IsTalentStringSupported() or not (C_ClassTalents and C_Traits) then
        return false, L["Talent loadouts are not supported by this game version"]
    end
    if InCombatLockdown() then
        return false, L["You can't change talents while in combat"]
    end
    if pendingTalentApply or pendingTalentDelete then
        return false, L["Talents are already being applied"]
    end

    local specIDs = {}
    for index = 1, (GetNumSpecializations and GetNumSpecializations()) or 0 do
        specIDs[#specIDs + 1] = GetSpecializationInfo(index)
    end

    local configIDs = FindMyslotTalentLoadouts(specIDs)
    StartTalentDelete(configIDs, onDone)
    return #configIDs
end

-- Creates the "Myslot" loadout of a pending apply, once the old ones are gone.
local function ImportPendingTalentLoadout(pending)
    if pendingTalentApply ~= pending then
        return
    end

    if C_ClassTalents.CanCreateNewConfig and not C_ClassTalents.CanCreateNewConfig() then
        FinishTalentApply(false, L["Too many saved talent loadouts. Delete one first."])
        return
    end

    -- While shown, the talent window loads and applies every new loadout it
    -- hears of (before it is populated, as it didn't start the import), and
    -- closing it from addon code would taint it, so the player closes it.
    if IsTalentWindowShown() then
        FinishTalentApply(false, L["Close the talent window first"])
        return
    end

    local frame = GetTalentEventFrame()
    frame:RegisterEvent("TRAIT_CONFIG_CREATED")
    frame:RegisterEvent("TRAIT_CONFIG_UPDATED")

    local ok, importError = C_ClassTalents.ImportLoadout(C_ClassTalents.GetActiveConfigID(), pending.entries,
        MYSLOT_TALENT_LOADOUT_NAME, pending.importString)
    if not ok then
        FinishTalentApply(false, importError ~= "" and importError or LOADOUT_ERROR_IMPORT_FAILED)
        return
    end

    if C_Timer and C_Timer.After then
        C_Timer.After(MYSLOT_TALENT_APPLY_TIMEOUT, function()
            if pendingTalentApply == pending then
                FinishTalentApply(false, L["Timed out applying talents"])
            end
        end)
    end
end

-- Saves the talents of a loadout string (retail only) as the "Myslot" loadout,
-- replacing the previous one, for the player to pick in the talent window and
-- commit with "Apply Changes". Returns true once started, with onDone(ok, err)
-- called when the loadout is ready or it failed (which may happen before this
-- returns); returns false and a localized error message when it cannot be
-- started.
function MySlot:ApplyTalentString(str, onDone)
    if not self:IsTalentStringSupported() or type(str) ~= "string" or str == "" then
        return false, LOADOUT_ERROR_BAD_STRING
    end

    if InCombatLockdown() then
        return false, L["You can't change talents while in combat"]
    end

    if pendingTalentApply or pendingTalentDelete then
        return false, L["Talents are already being applied"]
    end

    if IsTalentWindowShown() then
        return false, L["Close the talent window first"]
    end

    if C_ClassTalents and C_ClassTalents.CanEditTalents then
        local canEdit, changeError = C_ClassTalents.CanEditTalents()
        if not canEdit then
            return false, changeError
        end
    end

    local entries, specID, warningOrErr = DecodeTalentString(str)
    if not entries then
        return false, warningOrErr
    end

    local pending = {
        specID = specID,
        entries = entries,
        hasRanks = #entries > 0,
        -- Blizzard passes the import string along with the entries; leave it
        -- out for an outdated one, in case its tree hash gets checked.
        importString = warningOrErr ~= "outdated" and str or nil,
        onDone = onDone,
    }
    pendingTalentApply = pending

    StartTalentDelete(FindMyslotTalentLoadouts({ specID }), function(_, failed)
        if failed > 0 then
            self:Print(L["Could not delete %d 'Myslot' talent loadout(s)"]:format(failed))
        end
        ImportPendingTalentLoadout(pending)
    end)

    return true
end

-- ApplyTalentString that tells the player how it went. onDone() is always
-- called, possibly before this returns.
function MySlot:SaveTalentLoadout(str, onDone)
    local _, _, reason = self:CheckTalentString(str)

    local function Done(ok, err)
        if ok then
            self:Print(L["Talent loadout 'Myslot' is ready. Open the talent window, pick 'Myslot' in the loadout list and click 'Apply Changes'."])
            if reason == "outdated" then
                self:Print(ORANGE_FONT_COLOR:WrapTextInColorCode(L["These talents were saved from an older talent tree. Check them before applying."]))
            end
        else
            self:Print(L["Failed to apply talents"] .. (err and err ~= "" and (": " .. err) or ""))
        end
        if onDone then
            onDone()
        end
    end

    local started, err = self:ApplyTalentString(str, Done)
    if not started then
        Done(false, err)
    end
end

-- Imports a profile's talents as the "Myslot" loadout. Returns false when the
-- player already uses them; otherwise calls onDone as SaveTalentLoadout does.
function MySlot:ImportTalents(talent, onDone)
    local mine = self:GetTalentString()
    if mine and self:IsSameTalentString(talent.loadout, mine) then
        return false
    end
    self:SaveTalentLoadout(talent.loadout, onDone)
    return true
end
-- }}}

do
    -- Explicit gameplay/UI settings from Blizzard_SettingsDefinitions_Frame.
    -- Related presentation values are applied in the same order as Blizzard's UI.
    -- These are always exported, even at their default; every other CVar the
    -- client lists is exported only when changed from its default.
    local names = {
        "autoLootDefault", "deselectOnClick", "interactOnLeftClick", "autoClearAFK",
        "autointeract", "cameraSmoothTrackingStyle", "cameraWaterCollision", "cameraSmoothStyle",
        "autoSelfCast", "enableMouseoverCast", "empowerTapControls", "ActionButtonUseKeyHeldSpell",
        "showTargetOfTarget", "doNotFlashLowHealthWarning", "lossOfControl",
        "lockActionBars", "countdownForCooldowns",
        "spellActivationOverlayOpacity", "displaySpellActivationOverlays",
        "statusTextDisplay", "statusText", "showInGameNavigation",
        "chatBubbles", "chatBubblesParty", "chatBubblesRaid",
        "nameplateShowSelf", "nameplateShowAll", "nameplateShowEnemies",
        "nameplateShowEnemyMinions", "nameplateShowEnemyMinus", "nameplateShowFriendlyPlayers",
        "nameplateShowFriendlyPlayerMinions", "nameplateShowFriendlyNpcs",
        "nameplateShowFriendlyClassColor", "nameplateShowClassColor",
    }
    local allowed = {}
    for _, name in ipairs(names) do allowed[name:lower()] = name end

    local function Set(list)
        local set = {}
        for name in list:gmatch("%S+") do set[name] = true end
        return set
    end

    -- Everything below is matched against lower-case names.

    -- Never transferred: profiles are shared publicly and pasted from strangers,
    -- so keep out identity, progress, per-character state, client language,
    -- debugging, and anything that picks a device or renderer by name or index.
    local blocked = Set([[
        activecufprofile assistedcombathighlightrpe autofilledmulticastslots autoquestpopups
        checkaddonversion currentgamemode disableuseraddonsbydefault displayedraffriendinfo
        enableassettracking enableconnecttophotosharing
        enablequestcachelogging eventreminders eventschedulerlastupdate excludedcensorsources
        heardchoicesfx launchagent majorfactionrenownmap maxlevelspecsused notifiedofnewmail overridearchive questlogopen
        sortdiskreads streamstatusmessage talentframeshown talentpointsspent
        validateframexml combatloguniquefilename combatlogretentiontime
        allowsoftwarerenderer allowsoftwarerendererdx12 driverversioncheck
        gamepadsingleactiveid gxadapter gxapi gxmonitor gxnewresolution hotreloadmodels hwdetect textureerrorcolors
        voiceinputdevice voiceoutputdevice voiceselfdeafened voiceselfmuted
    ]])
    local blockedPatterns = {
        "^account", "^acknowledged", "^actioned", "^addon", "^character", "^closed",
        "^clubfinder", "^currencytokens", "^ej", "^endeavor", "^engine", "^hardtracked", "^hasclicked",
        "^hasdeclined", "^hasselected", "^highest", "^imagesharing", "^last", "^latest",
        "^lfd", "^lfglist", "^lfgselected", "^lfguild", "^num", "^performed", "^perksactivities",
        "^pvplocklist", "^pvpselected", "^seen", "^showtokenframe", "^smoothunitphasing", "^timemgralarm",
        "^tracked", "^unlocked", "^gxmt", "^gxcompat", "^videooptionsversion",
        "camerasaved", "collapsed", "debug", "driverindex", "drivername", "fraudwarning", "guid$",
        "infoshown", "alreadyshown$", "confirmationshown$", "exampleshown$", "locale$", "luaerror",
        "needsturnstrafe", "scripterror", "survey", "tutorial", "uid$", "version$",
    }

    -- The "Default" category is mostly engine internals; these are the settings in it.
    local defaultCategory = Set("enablewowmouse ttsusecharactersettings turnspeed")

    -- Tied to the machine although the client files them under other categories.
    local system = Set([[
        enablemousespeed exclusivewindowmode gamepadbackend gamepadenable
        giquality groundeffectanimation gxfullscreenresolution
        gxmaximize gxwindowedresolution mouseacceleration mousespeed pbrliquiddetail
        preloadplayermodels raidgiquality raidgroundeffectanimation raidpbrliquiddetail
        rawmouseenable usehighresolutionuitextures usehighrestextures voiceprovider
        wineplatformtts accessibilityscreennarrationvoice remotetexttospeechvoice
    ]])
    local systemPatterns = { "^graphics", "^raidgraphics", "^caa.*voice$" }

    local function Matches(name, patterns)
        for _, pattern in ipairs(patterns) do
            if name:find(pattern) then return true end
        end
        return false
    end

    -- "ui", "system" (graphics, sound, hardware) or nil when it must not transfer.
    local function Classify(name, category)
        name = name:lower()
        if allowed[name] then return "ui" end
        if blocked[name] or Matches(name, blockedPatterns) then return nil end
        if system[name] or Matches(name, systemPatterns) then return "system" end

        local c = Enum.ConsoleCategory
        if category == c.Graphics or category == c.Sound then return "system" end
        if category == c.Game or category == c.Combat then return "ui" end
        if category == c.Default and (defaultCategory[name] or name:find("^gamepad")) then
            return "ui"
        end
        return nil
    end

    -- Older clients (Wrath Classic) only have the C_Console version.
    local function CommandLister()
        return _G.ConsoleGetAllCommands or (C_Console and C_Console.GetAllCommands)
    end

    local function CanListCVars()
        return type(CommandLister()) == "function"
            and Enum ~= nil and Enum.ConsoleCategory ~= nil and Enum.ConsoleCommandType ~= nil
    end

    -- lower-case name -> { name =, kind = } for every CVar that may transfer on
    -- this client, plus the names in a stable order.
    local function ListCVars()
        local catalog, order = {}, {}
        for _, name in ipairs(names) do
            catalog[name:lower()] = { name = name, kind = "ui" }
            order[#order + 1] = name
        end
        if CanListCVars() then
            local extra = {}
            for _, info in ipairs(CommandLister()()) do
                local name = info.command
                if info.commandType == Enum.ConsoleCommandType.Cvar and type(name) == "string"
                    and not catalog[name:lower()] then
                    local kind = Classify(name, info.category)
                    if kind then
                        catalog[name:lower()] = { name = name, kind = kind }
                        extra[#extra + 1] = name
                    end
                end
            end
            -- Quality presets overwrite the individual graphics settings, so they go first.
            local function rank(name)
                if name:find("^graphicsquality$") or name:find("^raidgraphicsquality$") then return 1 end
                return Matches(name, { "^graphics", "^raidgraphics" }) and 2 or 3
            end
            table.sort(extra, function(a, b)
                a, b = a:lower(), b:lower()
                local ra, rb = rank(a), rank(b)
                if ra ~= rb then return ra < rb end
                return a < b
            end)
            for _, name in ipairs(extra) do order[#order + 1] = name end
        end
        return catalog, order
    end

    local MAX_CVAR_NOTICES = 10

    -- Prints the first few per-CVar notices; a profile from another game version
    -- can have hundreds.
    local function Notices(self)
        local count = 0
        return function(text)
            count = count + 1
            if count <= MAX_CVAR_NOTICES then self:Print(text) end
        end, function()
            if count > MAX_CVAR_NOTICES then
                self:Print(L["...and %d more CVar messages"]:format(count - MAX_CVAR_NOTICES))
            end
        end
    end

    local function APIs()
        local info = (C_CVar and C_CVar.GetCVarInfo) or _G.GetCVarInfo
        local set = (C_CVar and C_CVar.SetCVar) or _G.SetCVar
        return info, set
    end

    function MySlot:IsCVarSupported()
        local info, set = APIs()
        return type(info) == "function" and type(set) == "function"
    end

    function MySlot:IsSystemCVarSupported()
        return self:IsCVarSupported() and CanListCVars()
    end

    -- Which kinds of CVar the given IGNORE options include; nil when none.
    function MySlot:GetCVarKinds(opt)
        local kinds = {
            ui = opt.ignoreCVars == false or nil,
            system = opt.ignoreSystemCVars == false or nil,
        }
        return next(kinds) and kinds or nil
    end

    local function Pack(...)
        return select("#", ...), { ... }
    end

    local function Read(name)
        local info = APIs()
        if type(info) ~= "function" then return nil, L["CVar API unavailable"] end
        local count, r = Pack(pcall(info, name))
        local ok, value = r[1], r[2]
        if not ok then return nil, tostring(value), true end
        if type(value) ~= "string" then return nil, L["CVar not available on this client"] end
        -- r[1] is pcall's status, so info's return i is r[i + 1].
        local returned = count - 1
        local locked, secure, readOnly = r[6], r[7], r[8]
        -- Older clients omit readOnly; a read-only write is still caught by ApplyCVars'
        -- read-back verification. locked/secure stay mandatory since those writes are unsafe.
        if returned == 6 then readOnly = false end
        if returned < 6 or locked ~= false or secure ~= false or readOnly ~= false then
            return nil, L["CVar is protected or its permissions are unavailable"]
        end
        return value, nil, nil, r[3]
    end

    -- Writing one of these can make the client change other graphics CVars.
    local function IsPreset(name)
        name = name:lower()
        return name:find("^graphics") ~= nil or name:find("^raidgraphics") ~= nil
    end

    -- The overall presets, which set the individual graphics levels.
    local function IsMasterPreset(name)
        name = name:lower()
        return name == "graphicsquality" or name == "raidgraphicsquality"
    end

    -- Returns nil when the write took effect, else what went wrong.
    local function Write(name, value)
        local _, set = APIs()
        local ok, result = pcall(set, name, value)
        if not ok then return tostring(result) end
        local actual, reason = Read(name)
        if result == false or actual ~= value then
            return reason or L["CVar value was not accepted"]
        end
    end

    -- kinds: see GetCVarKinds, gameplay/UI only when omitted. also: CVar entries
    -- (an import about to happen) whose current values are included even when at
    -- their default, so that a backup can put them back. If those entries have a
    -- graphics preset, every system value is included: it may change any of them.
    -- Returns nil when such a backup can't read a value it has to include; an ordinary
    -- export goes on without it.
    function MySlot:GetCVars(kinds, also)
        if not self:IsCVarSupported() then
            self:Print(L["CVar API unavailable"])
            return nil
        end
        kinds = kinds or { ui = true }
        local required, hasPreset = {}, false
        for _, entry in ipairs(also or {}) do
            if type(entry.name) == "string" then
                required[entry.name:lower()] = true
                hasPreset = hasPreset or IsPreset(entry.name)
            end
        end

        local catalog, order = ListCVars()
        local entries = {}
        local unread = 0
        local notice, finishNotices = Notices(self)
        for i, name in ipairs(order) do
            local key = name:lower()
            local value, reason, failed, default
            local mustKeep = allowed[key] or required[key]
                or (hasPreset and catalog[key].kind == "system")
            if kinds[catalog[key].kind] then
                value, reason, failed, default = Read(name)
            end
            if failed and mustKeep and also then
                self:Print(L["Could not read CVar %s: %s"]:format(name, reason))
                return nil -- A backup must not silently lose values.
            elseif failed then
                -- One broken CVar must not make exporting impossible, only be known.
                unread = unread + 1
                notice(L["Could not read CVar %s: %s"]:format(name, reason))
            end
            if i % 100 == 0 then MaybeYield() end
            if value ~= nil and (mustKeep or value ~= default) then
                local entry = _MySlot.CVar()
                entry.name, entry.value = name, value
                entries[#entries + 1] = entry
            end
        end
        finishNotices()
        if unread > 0 then
            self:Print(L["%d CVars could not be read and are missing from this export."]:format(unread))
        end
        return entries
    end

    -- Entries of a kind that is not selected are left out without a message.
    -- Returns the applied, skipped and failed counts, then true if combat stopped it.
    function MySlot:ApplyCVars(entries, kinds)
        if InCombatLockdown() then return 0, 0, 0, true end
        kinds = kinds or { ui = true }
        local applied, skipped, failed = 0, 0, 0
        local pending = {}
        local hasMaster = false
        local changed = false
        local stopped = false
        local notice, finishNotices = Notices(self)
        local catalog, order = ListCVars()
        for _, entry in ipairs(entries or {}) do
            local name = type(entry) == "table" and entry.name
            local known = type(name) == "string" and catalog[name:lower()]
            local canonical = known and known.name
            local unselected = known and not kinds[known.kind]
            local reason
            if unselected then
                reason = nil
            elseif not canonical then
                reason = L["CVar can't be transferred or doesn't exist on this client"]
            elseif type(entry.value) ~= "string" or entry.value:find("\0", 1, true) then
                reason = L["Invalid CVar value"]
            elseif pending[canonical] ~= nil then
                reason = L["Duplicate CVar entry"]
            end
            if reason then
                skipped = skipped + 1
                notice(L["Skipped CVar %s: %s"]:format(tostring(name or "?"), reason))
            elseif not unselected then
                pending[canonical] = entry.value
                hasMaster = hasMaster or IsMasterPreset(canonical)
            end
        end

        local function Apply(name, value)
            local current, reason = Read(name)
            local _, set = APIs()
            if type(set) ~= "function" then reason = L["CVar API unavailable"] end
            if reason then
                skipped = skipped + 1
                notice(L["Skipped CVar %s: %s"]:format(name, reason))
                return
            end
            local problem = current ~= value and Write(name, value)
            if problem then
                failed = failed + 1
                notice(L["Could not apply CVar %s: %s"]:format(name, problem))
            else
                applied = applied + 1
                changed = changed or current ~= value
            end
        end

        local function PutBack(name, before)
            local current, reason = Read(name)
            if current == before then return end
            local problem = reason or Write(name, before)
            if problem then
                failed = failed + 1
                notice(L["Could not apply CVar %s: %s"]:format(name, problem))
            end
        end

        -- An overall preset changes CVars the profile may not have, so write it
        -- first and undo its side effects. The individual levels that are in the
        -- profile are applied after that and keep theirs: the CVars behind a level
        -- are what the level means. order has levels before the CVars behind them,
        -- so undoing a level doesn't disturb those. There is no yield in here, so
        -- combat can't start between a preset and undoing its side effects.
        if hasMaster then
            MaybeYield()
            stopped = InCombatLockdown()
            local original = {}
            for _, name in ipairs(stopped and {} or order) do
                if catalog[name:lower()].kind == "system" and not IsMasterPreset(name) then
                    original[name] = Read(name)
                end
            end
            for _, name in ipairs(stopped and {} or order) do
                if IsMasterPreset(name) and pending[name] ~= nil then Apply(name, pending[name]) end
            end
            for _, name in ipairs(order) do
                if original[name] ~= nil then PutBack(name, original[name]) end
            end
        end

        local processed = 0
        for _, name in ipairs(stopped and {} or order) do
            local value = pending[name]
            if value ~= nil and not IsMasterPreset(name) then
                processed = processed + 1
                if processed % 50 == 0 then MaybeYield() end
                stopped = InCombatLockdown()
                if stopped then break end
                Apply(name, value)
            end
        end
        finishNotices()
        self:Print(L["CVars: %d applied, %d skipped, %d failed."]:format(applied, skipped, failed))
        if changed then
            self:Print(L["Some CVars take effect after you /reload or restart the game."])
        end
        return applied, skipped, failed, stopped
    end
end

-- {{{ Chat windows
do
    -- Everything here goes through the client's saved chat settings, from which
    -- Blizzard rebuilds the windows on load. Blizzard's FCF_* functions and chat
    -- frames are never touched: that would taint the chat, hence the reload.
    local MAIN_WINDOW, COMBAT_LOG_WINDOW = 1, 2
    local MAX_WINDOWS = Constants and Constants.ChatFrameConstants
        and Constants.ChatFrameConstants.MaxChatWindows or 10
    local FLAG_LOCKED, FLAG_UNINTERACTABLE, FLAG_DEFAULT_NAME = 1, 2, 4
    local OFFSET_SCALE = 1000000
    local MAX_NAME_BYTES = 64
    local ZONE_CHANNEL = Enum and Enum.PermanentChatChannelType and Enum.PermanentChatChannelType.Zone or 1
    local POINTS = {
        TOPLEFT = true, TOP = true, TOPRIGHT = true, LEFT = true, CENTER = true, RIGHT = true,
        BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true,
    }
    local REQUIRED = {
        "GetChatWindowInfo", "GetChatWindowMessages", "GetChatWindowChannels",
        "GetChatWindowSavedPosition", "GetChatWindowSavedDimensions",
        "SetChatWindowName", "SetChatWindowSize", "SetChatWindowColor", "SetChatWindowAlpha",
        "SetChatWindowShown", "SetChatWindowLocked", "SetChatWindowDocked", "SetChatWindowUninteractable",
        "SetChatWindowSavedPosition", "SetChatWindowSavedDimensions",
        "AddChatWindowMessages", "RemoveChatWindowMessages",
        "AddChatWindowChannel", "RemoveChatWindowChannel",
    }

    local reloadPending = false

    function MySlot:IsChatSupported()
        for _, name in ipairs(REQUIRED) do
            if type(_G[name]) ~= "function" then return false end
        end
        return type(_G.ChatTypeGroup) == "table" and type(_G.ChatTypeInfo) == "table"
    end

    function MySlot:IsEmptyChat(chat)
        return chat == nil or (next(chat.window or {}) == nil and next(chat.color or {}) == nil)
    end

    -- Why chat settings can't be read or written right now; nil when they can.
    local function Blocker()
        if InCombatLockdown() then return L["you are in combat"] end
        if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() then
            return L["the game restricts chat here"]
        end
    end

    -- Passes its arguments through, failing on values the client hides from addons.
    local function Visible(...)
        if issecretvalue then
            for i = 1, select("#", ...) do
                if issecretvalue((select(i, ...))) then error(L["the game restricts chat here"], 0) end
            end
        end
        return ...
    end

    -- The built-in windows' own names, in the client's language.
    local function DefaultName(id)
        return id == MAIN_WINDOW and _G.GENERAL or id == COMBAT_LOG_WINDOW and _G.COMBAT_LOG or nil
    end

    local function IsInteger(v, min, max)
        return type(v) == "number" and v >= min and v <= max and v == math.floor(v)
    end

    local function Round(v) return math.floor(v + 0.5) end

    local function PackColor(r, g, b)
        return Round(r * 255) * 65536 + Round(g * 255) * 256 + Round(b * 255)
    end

    local function UnpackColor(color)
        return math.floor(color / 65536) / 255, math.floor(color / 256) % 256 / 255, color % 256 / 255
    end

    -- Window names are user text from a possibly shared profile: no textures,
    -- links or other markup, and a sane length.
    local function CleanName(name)
        name = (name or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:|]*:", ""):gsub("|r", "")
            :gsub("|H.-|h", ""):gsub("|h", ""):gsub("|T.-|t", ""):gsub("|A.-|a", ""):gsub("|K.-|k", "")
            :gsub("|n", " "):gsub("[|%c]", "")
        if #name > MAX_NAME_BYTES then
            local cut = MAX_NAME_BYTES
            -- Don't cut through a UTF-8 character.
            while cut > 0 and name:byte(cut + 1) >= 128 and name:byte(cut + 1) < 192 do cut = cut - 1 end
            name = name:sub(1, cut)
        end
        return strtrim(name)
    end

    -- Windows the client keeps for itself: main, combat log and, on clients that
    -- reserve a third one, voice transcription.
    local function ReservedWindows()
        return C_ChatInfo and C_ChatInfo.GetNumReservedChatWindows
            and C_ChatInfo.GetNumReservedChatWindows() or 3
    end

    local function ReadWindow(id)
        local name, size, r, g, b, alpha, shown, locked, docked, uninteractable = Visible(GetChatWindowInfo(id))
        if docked == 0 then docked = nil end
        local window = {
            id = id, name = name or "", size = size or 0,
            r = r or 0, g = g or 0, b = b or 0, alpha = alpha or 0,
            docked = docked and (tonumber(docked) or id) or nil,
            locked = locked and locked ~= 0 or false,
            uninteractable = uninteractable and uninteractable ~= 0 or false,
            active = id == MAIN_WINDOW or (docked or (shown and shown ~= 0)) and true or false,
            messages = {}, channels = {},
        }
        for _, group in ipairs({ Visible(GetChatWindowMessages(id)) }) do
            window.messages[group] = true
        end
        -- name, standard channel ID (0 for custom and community channels), ...
        local channels = { Visible(GetChatWindowChannels(id)) }
        for i = 1, #channels, 2 do
            local zone = tonumber(channels[i + 1]) or 0
            window.channels[#window.channels + 1] = { name = channels[i], zone = zone > 0 and zone or nil }
        end
        return window
    end

    local function ReadWindows()
        local windows = {}
        for id = 1, MAX_WINDOWS do windows[id] = ReadWindow(id) end
        return windows
    end

    local MAX_STANDARD_CHANNEL_ID = 100

    -- A standard channel's name in the client's language; nil when it doesn't exist here.
    local function StandardChannelName(zone)
        local get = C_ChatInfo and C_ChatInfo.GetChannelShortcutForChannelID
        if not get then return nil end
        local ok, name = pcall(get, zone)
        return ok and type(name) == "string" and name ~= "" and name or nil
    end

    -- standard channel ID -> its number for this character. Numbers differ between
    -- characters, and the client files channel colors under them.
    local function JoinedStandardChannels()
        local numbers = {}
        if not (GetChannelList and C_ChatInfo and C_ChatInfo.GetChannelInfoFromIdentifier) then return numbers end
        local list = { Visible(GetChannelList()) }
        for i = 1, #list, 3 do
            local info = C_ChatInfo.GetChannelInfoFromIdentifier(list[i + 1])
            if info and info.channelType == ZONE_CHANNEL and (info.zoneChannelID or 0) > 0 then
                numbers[info.zoneChannelID] = list[i]
            end
        end
        return numbers
    end

    -- Chat types whose color can be transferred by name. Numbered channels go by
    -- channel ID instead, and REPLY always follows WHISPER.
    local function ColorInfo(chatType)
        if type(chatType) ~= "string" or chatType == "REPLY" or chatType:find("^CHANNEL%d+$") then return nil end
        local info = _G.ChatTypeInfo[chatType]
        return type(info) == "table" and info.r and info or nil
    end

    local function ReadChat()
        local chat = _MySlot.Chat()
        chat.messageGroup, chat.window, chat.color, chat.channel = {}, {}, {}, {}

        for group in pairs(_G.ChatTypeGroup) do chat.messageGroup[#chat.messageGroup + 1] = group end
        table.sort(chat.messageGroup)

        local joined = JoinedStandardChannels()
        local known = {}
        for zone in pairs(joined) do known[zone] = true end
        for zone = 1, MAX_STANDARD_CHANNEL_ID do
            if StandardChannelName(zone) then known[zone] = true end
        end

        for id, window in ipairs(ReadWindows()) do
            if window.active and (id <= COMBAT_LOG_WINDOW or id > ReservedWindows()) then
                local w = _MySlot.ChatWindow()
                w.id = id
                -- Default names differ by language, so they go as a flag.
                local hasDefaultName = id <= COMBAT_LOG_WINDOW
                    and (window.name == "" or window.name == DefaultName(id))
                if not hasDefaultName then w.name = CleanName(window.name) end
                w.fontSize = Round(window.size)
                w.color = PackColor(window.r, window.g, window.b)
                w.alpha = Round(window.alpha * 255)
                w.docked = window.docked
                w.flags = (window.locked and FLAG_LOCKED or 0)
                    + (window.uninteractable and FLAG_UNINTERACTABLE or 0)
                    + (hasDefaultName and FLAG_DEFAULT_NAME or 0)

                -- Edit Mode places the main window; docked ones follow it.
                if id ~= MAIN_WINDOW and not window.docked then
                    local point, x, y = Visible(GetChatWindowSavedPosition(id))
                    if POINTS[point] and x and y and math.abs(x) <= 1 and math.abs(y) <= 1 then
                        w.point = point
                        w.x, w.y = Round((x + 1) * OFFSET_SCALE), Round((y + 1) * OFFSET_SCALE)
                    end
                    local width, height = Visible(GetChatWindowSavedDimensions(id))
                    if width and height and width > 0 and height > 0 then
                        w.width, w.height = Round(width), Round(height)
                    end
                end

                w.message, w.channel = {}, {}
                for i, group in ipairs(chat.messageGroup) do
                    if window.messages[group] then w.message[#w.message + 1] = i end
                end
                for _, channel in ipairs(window.channels) do
                    if channel.zone then
                        w.channel[#w.channel + 1] = channel.zone
                        known[channel.zone] = true
                    end
                end
                chat.window[#chat.window + 1] = w
            end
        end

        for zone in pairs(known) do chat.channel[#chat.channel + 1] = zone end
        table.sort(chat.channel)

        local function AddColor(field, value, info)
            Visible(info.r, info.g, info.b)
            local c = _MySlot.ChatColor()
            c[field] = value
            c.color = PackColor(info.r, info.g, info.b)
            c.byClass = info.colorNameByClass and 1 or 0
            chat.color[#chat.color + 1] = c
        end
        local types = {}
        -- Blizzard moves the entries of ChatTypeInfo to its __index table on load.
        local moved = (getmetatable(_G.ChatTypeInfo) or {}).__index
        for _, list in ipairs({ _G.ChatTypeInfo, type(moved) == "table" and moved or nil }) do
            for chatType in pairs(list) do
                if ColorInfo(chatType) then types[#types + 1] = chatType end
            end
        end
        table.sort(types)
        for _, chatType in ipairs(types) do AddColor("type", chatType, ColorInfo(chatType)) end
        for _, zone in ipairs(chat.channel) do
            local info = joined[zone] and _G.ChatTypeInfo["CHANNEL" .. joined[zone]]
            if info and info.r then AddColor("channel", zone, info) end
        end
        return chat
    end

    -- Returns nil, after saying why, when the chat setup can't be read.
    function MySlot:GetChat()
        local reason = Blocker()
        if not reason then
            local ok, result = pcall(ReadChat)
            if ok then return result end
            reason = tostring(result)
        end
        self:Print(L["Could not read your chat windows: %s"]:format(reason))
        return nil
    end

    -- Turns a window from a profile into checked values, dropping what is invalid.
    local function CheckWindow(chat, w)
        local out = { id = w.id, name = w.name and CleanName(w.name), messages = {}, channels = {} }
        if IsInteger(w.fontSize, 6, 64) or w.fontSize == 0 then out.size = w.fontSize end
        if IsInteger(w.color, 0, 0xFFFFFF) then out.color = w.color end
        if IsInteger(w.alpha, 0, 255) then out.alpha = w.alpha / 255 end
        if IsInteger(w.docked, 1, 100) then out.docked = w.docked end
        if IsInteger(w.flags, 0, 0xFFFF) then
            out.locked = w.flags % 2 == 1
            out.uninteractable = math.floor(w.flags / FLAG_UNINTERACTABLE) % 2 == 1
            if math.floor(w.flags / FLAG_DEFAULT_NAME) % 2 == 1 then out.name = DefaultName(w.id) end
        end
        if POINTS[w.point] and IsInteger(w.x, 0, 2 * OFFSET_SCALE) and IsInteger(w.y, 0, 2 * OFFSET_SCALE) then
            out.point, out.x, out.y = w.point, w.x / OFFSET_SCALE - 1, w.y / OFFSET_SCALE - 1
        end
        if IsInteger(w.width, 50, 10000) and IsInteger(w.height, 20, 10000) then
            out.width, out.height = w.width, w.height
        end
        for _, i in ipairs(w.message or {}) do
            local group = chat.messageGroup and chat.messageGroup[i]
            if group then out.messages[group] = true end
        end
        for _, zone in ipairs(w.channel or {}) do
            if IsInteger(zone, 1, 0xFFFF) then out.channels[zone] = true end
        end
        return out
    end

    -- Pairs profile windows with windows here: built-in ones by number, others by
    -- name, and new ones with the free slots. Returns the pairs and the names left over.
    local function MatchWindows(chat, current)
        local pairsOut, unmatched, leftover, used = {}, {}, {}, {}
        local firstOwn = ReservedWindows() + 1
        for _, w in ipairs(chat.window or {}) do
            local want = CheckWindow(chat, w)
            local target
            if want.id == MAIN_WINDOW or want.id == COMBAT_LOG_WINDOW then
                target = want.id
            else
                want.name = want.name or ""
                for id = firstOwn, MAX_WINDOWS do
                    if not used[id] and current[id].active and CleanName(current[id].name) == want.name then
                        target = id
                        break
                    end
                end
            end
            if not target then
                unmatched[#unmatched + 1] = want
            elseif not used[target] then
                used[target] = true
                pairsOut[#pairsOut + 1] = { id = target, want = want }
            end
        end
        -- On load Blizzard docks windows by slot, putting a tab last when its saved
        -- place is still further back. Slots in tab order keep the tabs in order.
        for i, want in ipairs(unmatched) do want.order = i end
        table.sort(unmatched, function(a, b)
            local da, db = a.docked or math.huge, b.docked or math.huge
            if da ~= db then return da < db end
            return a.order < b.order
        end)
        for _, want in ipairs(unmatched) do
            local target
            for id = firstOwn, MAX_WINDOWS do
                if not used[id] and not current[id].active then target = id; break end
            end
            if target then
                used[target] = true
                pairsOut[#pairsOut + 1] = { id = target, want = want, isNew = true }
            else
                leftover[#leftover + 1] = want.name
            end
        end
        return pairsOut, leftover
    end

    -- known: { messages =, channels = } sets the exporting client knows.
    -- Returns how many standard channels could not be shown.
    local function WriteWindow(id, want, have, isNew, known, dockIndex)
        if want.name and (isNew or want.name ~= CleanName(have.name)) then SetChatWindowName(id, want.name) end
        -- 0 means the default size, but the client ignores it when set.
        local size = want.size or (isNew and 0) or have.size
        if size ~= have.size then
            SetChatWindowSize(id, size > 0 and size or _G.CHAT_FRAME_DEFAULT_FONT_SIZE or 14)
        end
        if want.color or isNew then SetChatWindowColor(id, UnpackColor(want.color or 0)) end
        if want.alpha or isNew then SetChatWindowAlpha(id, want.alpha or 0.25) end
        if want.uninteractable ~= nil or isNew then
            SetChatWindowUninteractable(id, want.uninteractable or false)
        end

        -- The main window is always docked first, and Edit Mode locks and places it.
        if id ~= MAIN_WINDOW then
            if want.locked ~= nil or isNew then SetChatWindowLocked(id, want.locked or false) end
            if want.docked then
                -- A docked window is only "shown" while its tab is selected.
                if dockIndex then
                    SetChatWindowDocked(id, dockIndex)
                    SetChatWindowShown(id, false)
                end
            else
                SetChatWindowDocked(id, nil)
                SetChatWindowShown(id, true)
                if want.width then SetChatWindowSavedDimensions(id, want.width, want.height) end
                if want.point then SetChatWindowSavedPosition(id, want.point, want.x, want.y) end
            end
        end

        for group in pairs(have.messages) do
            if not want.messages[group] and (isNew or known.messages[group]) then
                RemoveChatWindowMessages(id, group)
            end
        end
        for group in pairs(want.messages) do
            if not have.messages[group] and rawget(_G.ChatTypeGroup, group) then AddChatWindowMessages(id, group) end
        end

        -- Custom and community channels in a window that already exists are the
        -- user's own; the profile has nothing to say about them.
        local shown = {}
        for _, channel in ipairs(have.channels) do
            if isNew or (channel.zone and known.channels[channel.zone] and not want.channels[channel.zone]) then
                RemoveChatWindowChannel(id, channel.name)
            elseif channel.zone then
                shown[channel.zone] = true
            end
        end
        local missing = 0
        for zone in pairs(want.channels) do
            if not shown[zone] then
                local name = StandardChannelName(zone)
                local added
                if name then
                    added = AddChatWindowChannel(id, name)
                    if added and added ~= zone then
                        RemoveChatWindowChannel(id, name)
                        added = nil
                    end
                end
                if not added then missing = missing + 1 end
            end
        end
        return missing
    end

    local function WriteColors(chat)
        if type(ChangeChatColor) ~= "function" then return end
        local joined = JoinedStandardChannels()
        for _, c in ipairs(chat.color or {}) do
            local chatType, info = c.type, ColorInfo(c.type)
            if not chatType and c.channel and joined[c.channel] then
                chatType = "CHANNEL" .. joined[c.channel]
                info = _G.ChatTypeInfo[chatType]
            end
            if info and info.r and IsInteger(c.color, 0, 0xFFFFFF) then
                if PackColor(info.r, info.g, info.b) ~= c.color then
                    ChangeChatColor(chatType, UnpackColor(c.color))
                end
                local byClass = c.byClass == 1
                if c.byClass and SetChatColorNameByClass and (info.colorNameByClass and true or false) ~= byClass then
                    SetChatColorNameByClass(chatType, byClass)
                end
            end
        end
    end

    local function Set(list)
        local set = {}
        for _, v in ipairs(list or {}) do set[v] = true end
        return set
    end

    -- Merges a profile's chat setup into the current one. Returns false, after
    -- saying why, when nothing was changed.
    function MySlot:ApplyChat(chat)
        local reason = Blocker()
        local current
        if not reason then
            local ok, result = pcall(ReadWindows)
            if ok then current = result else reason = tostring(result) end
        end
        if reason then
            self:Print(L["Chat windows were not imported: %s"]:format(reason))
            return false
        end

        local matches, leftover = MatchWindows(chat, current)
        local known = { messages = Set(chat.messageGroup), channels = Set(chat.channel) }

        -- Tabs already docked keep their place; others go behind them, in profile order.
        -- Tabs are numbered without gaps, which Blizzard would fill in another order.
        local byId, tabs = {}, {}
        for _, match in ipairs(matches) do byId[match.id] = match end
        for id, window in ipairs(current) do
            local match = byId[id]
            if id ~= MAIN_WINDOW then
                if match and match.want.docked and (match.isNew or not window.docked) then
                    tabs[#tabs + 1] = { id = id, group = 2, place = match.want.docked, match = match }
                elseif window.docked and (not match or match.want.docked) then
                    tabs[#tabs + 1] = { id = id, group = 1, place = window.docked }
                end
            end
        end
        table.sort(tabs, function(a, b)
            if a.group ~= b.group then return a.group < b.group end
            if a.place ~= b.place then return a.place < b.place end
            return a.id < b.id
        end)
        for i, tab in ipairs(tabs) do
            if tab.match then
                tab.match.dockIndex = i + 1
            elseif tab.place ~= i + 1 then
                SetChatWindowDocked(tab.id, i + 1)
            end
        end

        local updated, added, failed, missing = 0, 0, 0, 0
        reloadPending = reloadPending or #matches > 0
        for _, match in ipairs(matches) do
            local done, result = pcall(WriteWindow, match.id, match.want, current[match.id], match.isNew,
                known, match.dockIndex)
            if not done then
                failed = failed + 1
                self:Print(L["Could not set up chat window %d: %s"]:format(match.id, tostring(result)))
            else
                missing = missing + result
                if match.isNew then added = added + 1 else updated = updated + 1 end
            end
        end

        local colorsDone, problem = pcall(WriteColors, chat)
        if not colorsDone then
            self:Print(L["Could not apply all chat colors: %s"]:format(tostring(problem)))
        end

        for _, name in ipairs(leftover) do
            self:Print(L["No free chat window for '%s'"]:format(name))
        end
        if missing > 0 then
            self:Print(L["%d standard channels could not be added to chat windows on this character."]:format(missing))
        end
        self:Print(L["Chat windows: %d updated, %d added, %d skipped, %d failed."]:format(
            updated, added, #leftover, failed))
        return true
    end

    -- Closes every window the user created. As when closing one by hand, what it
    -- showed moves to the main window so no message disappears.
    function MySlot:ClearChat()
        local reason = Blocker()
        local closedCount
        if not reason then
            local ok, result = pcall(function()
                local windows = ReadWindows()
                local main = windows[MAIN_WINDOW]
                local mainChannels = {}
                for _, channel in ipairs(main.channels) do mainChannels[channel.name] = true end
                local closed = 0
                for id = ReservedWindows() + 1, MAX_WINDOWS do
                    local window = windows[id]
                    if window.active then
                        reloadPending = true
                        for group in pairs(window.messages) do
                            if not main.messages[group] then
                                AddChatWindowMessages(MAIN_WINDOW, group)
                                main.messages[group] = true
                            end
                            RemoveChatWindowMessages(id, group)
                        end
                        for _, channel in ipairs(window.channels) do
                            if not mainChannels[channel.name] then
                                AddChatWindowChannel(MAIN_WINDOW, channel.name)
                                mainChannels[channel.name] = true
                            end
                            RemoveChatWindowChannel(id, channel.name)
                        end
                        SetChatWindowDocked(id, nil)
                        SetChatWindowShown(id, false)
                        closed = closed + 1
                    end
                end
                return closed
            end)
            if ok then closedCount = result else reason = tostring(result) end
        end
        if reason then
            self:Print(L["Could not clear chat windows: %s"]:format(reason))
            return false
        end
        self:Print(L["Closed %d chat window(s)"]:format(closedCount))
        return true
    end

    -- Tells the user once that changed chat windows need a reload. quiet: another
    -- prompt already offers one.
    function MySlot:AnnounceChatPending(quiet)
        if not reloadPending then return end
        reloadPending = false
        self:Print(L["Chat window changes take effect after you /reload. Changing chat windows before then may undo them."])
        if not quiet and self.ShowPopup then
            self:ShowPopup("MYSLOT_RELOAD_CHAT")
        end
    end
end
-- }}}

local function IsEmptyTable(t)
    return (t == nil) or (next(t) == nil)
end

-- True when msg holds nothing an import could restore, except maybe talents.
local function IsEmptyExceptTalents(msg)
    return IsEmptyTable(msg.slot) and IsEmptyTable(msg.bind) and IsEmptyTable(msg.macro)
        and IsEmptyTable(msg.clickBinding)
        and IsEmptyTable(msg.cvar)
        and MySlot:IsEmptyChat(msg.chat)
        and IsEmptyTable(msg.petslot)
        and msg.editMode == nil
        and (msg.cooldownManager == nil or msg.cooldownManager == "")
end

-- True when msg holds nothing an import could restore.
local function IsEmptyProfile(msg)
    return msg.talent == nil and IsEmptyExceptTalents(msg)
end

-- A profile with just talents says nothing about the rest, so importing it must
-- not clear anything, unless forced.
function MySlot:IsTalentOnlyImport(msg, force)
    return not force and msg.talent ~= nil and IsEmptyExceptTalents(msg)
end

-- The game lists its two stock bindings (left click targets, right click opens the
-- menu) even for players who never set up click casting.
local function IsDefaultClickBindings(bindings)
    if #bindings ~= 2 then
        return false
    end
    local INTERACTION_TYPE = (Enum and Enum.ClickBindingType and Enum.ClickBindingType.Interaction) or 3
    local interactions = Enum and Enum.ClickBindingInteraction or { Target = 1, OpenContextMenu = 2 }
    local stock = { LeftButton = interactions.Target, RightButton = interactions.OpenContextMenu }
    for _, c in ipairs(bindings) do
        if c.type ~= INTERACTION_TYPE or c.modifiers ~= 0 or stock[c.button] ~= c.actionID then
            return false
        end
        stock[c.button] = nil
    end
    return true
end

-- opt.allowEmpty: return a text even when there is nothing worth exporting.
function MySlot:Export(opt)
    -- Exporting picks up and puts back macro slots (GetSlotInfo), which is
    -- protected while in combat.
    if InCombatLockdown() then
        self:Print(L["You can't export while in combat"])
        return nil
    end

    -- ver nop nop nop crc32 crc32 crc32 crc32

    local msg = _MySlot.Charactor()

    msg.ver = MYSLOT_VER
    if not opt.ignorePlayerName then
        msg.name = UnitName("player")
    end

    msg.macro = {}

    if not opt.ignoreMacros["ACCOUNT"] then
        for i = 1, MAX_ACCOUNT_MACROS  do
            local m = self:GetMacroInfo(i)
            if m then
                msg.macro[#msg.macro + 1] = m
            end
        end
    end

    if not opt.ignoreMacros["CHARACTOR"] then
        for i = MAX_ACCOUNT_MACROS + 1, MAX_ACCOUNT_MACROS + MAX_CHARACTER_MACROS do
            local m = self:GetMacroInfo(i)
            if m then
                msg.macro[#msg.macro + 1] = m
            end
        end
    end

    msg.slot = {}
    -- TODO move to GetActionInfo
    local spellOverride = CreateSpellOverrideMap()

    for i = 1, MYSLOT_MAX_ACTIONBAR do
        if not opt.ignoreActionBars[math.ceil(i / 12)] then
            local m = self:GetActionInfo(i)
            if m then
                if m.type == 'SPELL' then
                    if spellOverride[m.index] then
                        m.index = spellOverride[m.index]
                    end
                end
                msg.slot[#msg.slot + 1] = m
            end
        end

        -- Yield once per action bar (12 slots) so scanning all 180 slots can't
        -- trip the "script ran too long" watchdog. No-op outside a coroutine.
        if i % 12 == 0 then
            MaybeYield()
            -- Combat can start during the yield; later macro slots would
            -- reach the protected PickupAction/PlaceAction in GetActionInfo.
            if InCombatLockdown() then
                self:Print(L["You can't export while in combat"])
                return nil
            end
        end
    end

    msg.bind = {}
    if not opt.ignoreBinding then
        for i = 1, GetNumBindings() do
            local m = self:GetBindingInfo(i, opt)
            if m then
                msg.bind[#msg.bind + 1] = m
            end
            if i % 32 == 0 then
                MaybeYield()
            end
        end
    end

    msg.petslot = {}
    if not opt.ignorePetActionBar and IsPetActive() then
        for i = 1, NUM_PET_ACTION_SLOTS, 1 do
            local m = self:GetPetActionInfo(i)
            if m then
                msg.petslot[#msg.petslot + 1] = m
            end
        end
    end

    if not opt.ignoreCooldownManager and self:IsCooldownManagerSupported() then
        local layout = C_CooldownViewer.GetLayoutData()
        if layout and layout ~= "" then
            msg.cooldownManager = layout
        end
    end

    msg.clickBinding = {}
    if not opt.ignoreClickBindings and self:IsClickBindingSupported() then
        for _, info in ipairs(C_ClickBindings.GetProfileInfo()) do
            local c = _MySlot.ClickBinding()
            c.type = info.type
            c.actionID = info.actionID or 0
            c.button = info.button
            c.modifiers = info.modifiers or 0
            msg.clickBinding[#msg.clickBinding + 1] = c
        end
    end

    if opt.ignoreEditMode == false and self:IsEditModeSupported() then
        msg.editMode = self:GetEditModeLayout()
        if not msg.editMode and opt.backupEditMode then return nil end
    end

    local cvarKinds = self:GetCVarKinds(opt)
    if cvarKinds and self:IsCVarSupported() then
        msg.cvar = self:GetCVars(cvarKinds, opt.backupCVars)
        if not msg.cvar then return nil end
    end

    if opt.ignoreChat == false and self:IsChatSupported() then
        msg.chat = self:GetChat()
        if not msg.chat and opt.backupChat then return nil end
    end

    local talent = not opt.ignoreTalent and self:GetTalentString()
    -- Not the "x/y/z" point spread of classic, which nothing can import.
    if talent and IsLoadoutString(talent) then
        msg.talent = _MySlot.Talent()
        msg.talent.loadout = talent
        msg.talent.level = UnitLevel("player")
    end

    if not opt.allowEmpty then
        local clickBinding = msg.clickBinding
        if IsDefaultClickBindings(clickBinding) then
            msg.clickBinding = {}
        end
        if IsEmptyProfile(msg) then
            self:Print(L["Nothing to export: everything selected is empty or at its default"])
            return nil
        end
        -- With just talents, leave the stock click bindings out: importing them
        -- would clear the action bars too, see RecoverData.
        if not IsEmptyExceptTalents(msg) then
            msg.clickBinding = clickBinding
        end
    end

    local ct = msg:Serialize()
    local t = { MYSLOT_VER, 86, 04, 22, 0, 0, 0, 0 }
    MergeTable(t, StringToTable(ct))

    -- {{{ CRC32
    -- crc
    local crc = crc32.enc(t)
    t[5] = bit.rshift(crc, 24)
    t[6] = bit.band(bit.rshift(crc, 16), 255)
    t[7] = bit.band(bit.rshift(crc, 8), 255)
    t[8] = bit.band(crc, 255)
    -- }}}

    -- {{{ OUTPUT
    local s = ""
    s = "# --------------------" .. MYSLOT_LINE_SEP .. s
    s = "# " .. L["Feedback"] .. "  farmer1992@gmail.com" .. MYSLOT_LINE_SEP .. s
    s = "# " .. MYSLOT_LINE_SEP .. s
    s = "# " .. LEVEL .. ": " .. UnitLevel("player") .. MYSLOT_LINE_SEP .. s
    if talent then
        s = "# " .. TALENTS .. ": " .. talent .. MYSLOT_LINE_SEP .. s
    end
    -- The specialization gives the class away, so it goes with it.
    if not opt.ignoreClass then
        if GetSpecialization then
            s = "# " ..
            SPECIALIZATION ..
            ": " ..
            (GetSpecialization() and select(2, GetSpecializationInfo(GetSpecialization())) or NONE_CAPS) ..
            MYSLOT_LINE_SEP .. s
        end
        s = "# " .. CLASS .. ": " .. UnitClass("player") .. MYSLOT_LINE_SEP .. s
    end
    if not opt.ignorePlayerName then
        s = "# " .. PLAYER .. ": " .. UnitName("player") .. MYSLOT_LINE_SEP .. s
    end
    s = "# " .. L["Time"] .. ": " .. date() .. MYSLOT_LINE_SEP .. s

    if GetAddOnMetadata then
        s = "# Addon Version: " .. GetAddOnMetadata("Myslot", "Version") .. MYSLOT_LINE_SEP .. s
    end

    s = "# Wow Version: " .. GetBuildInfo() .. MYSLOT_LINE_SEP .. s
    s = "# Myslot (https://myslot.net " .. L["<- share your profile here"]  ..")" .. MYSLOT_LINE_SEP .. s

    local d = base64.enc(t)
    local LINE_LEN = 60
    for i = 1, d:len(), LINE_LEN do
        s = s .. d:sub(i, i + LINE_LEN - 1) .. MYSLOT_LINE_SEP
    end
    s = strtrim(s)
    s = s .. MYSLOT_LINE_SEP .. "# --------------------"
    s = s .. MYSLOT_LINE_SEP .. "# END OF MYSLOT"

    return s
    -- }}}
end

-- Strip comments, base64-decode and verify the CRC32 of an export string.
-- Returns the decoded byte table (CRC bytes zeroed) and whether the CRC
-- matched, or nil when the text is too short to be a Myslot export.
local function DecodeImportText(text)
    local s = text or ""
    s = string.gsub(s, "(@.[^\n]*\n*)", "")
    s = string.gsub(s, "(#.[^\n]*\n*)", "")
    s = string.gsub(s, "\n", "")
    s = string.gsub(s, "\r", "")
    s = base64.dec(s)

    if #s < 8 then
        return nil
    end

    local crc = s[5] * 2 ^ 24 + s[6] * 2 ^ 16 + s[7] * 2 ^ 8 + s[8]
    s[5], s[6], s[7], s[8] = 0, 0, 0, 0

    -- `% 2 ^ 32` rather than bit.band: some bit libraries (luabitop/LuaJIT)
    -- return signed results, WoW's returns unsigned; this matches both.
    return s, crc == crc32.enc(s) % 2 ^ 32
end

-- True when text is a well-formed Myslot export (decodes and passes CRC32).
-- Does not parse or apply anything, so it is safe to call on untrusted input.
function MySlot:IsValidExportText(text)
    local s, crcOk = DecodeImportText(text)
    return s ~= nil and crcOk
end

local function ParsePayload(s)
    local ct = {}
    for i = 9, #s do
        ct[#ct + 1] = s[i]
    end
    return _MySlot.Charactor():Parse(TableToString(ct))
end

-- The talents in a decoded profile (msg may be nil). Older profiles only have
-- them in the "# Talents: ..." header.
local function ProfileTalent(msg, text)
    local talent = msg and msg.talent
    if talent and talent.loadout and IsLoadoutString(talent.loadout) then
        return talent
    end
    local loadout = MySlot:ParseTalentString(text)
    if not loadout then
        return nil
    end
    talent = _MySlot.Talent()
    talent.loadout = loadout
    talent.level = ParseProfileLevel(text)
    return talent
end

-- Loadout string and character level of the talents in an exported profile, or
-- nil. Remembers the last text, the talent row asks for the same one repeatedly.
local lastTalentText, lastTalent
function MySlot:GetProfileTalent(text)
    if type(text) ~= "string" then
        return nil
    end
    if text ~= lastTalentText then
        local ok, msg = pcall(function()
            local s, crcOk = DecodeImportText(text)
            return s and crcOk and ParsePayload(s) or nil
        end)
        lastTalentText, lastTalent = text, ProfileTalent(ok and msg or nil, text)
    end
    if lastTalent then
        return lastTalent.loadout, lastTalent.level
    end
end

function MySlot:Import(text, opt)
    if InCombatLockdown() then
        MySlot:Print(L["You can't import while in combat"])
        return
    end

    local s, crcOk = DecodeImportText(text)

    if not s then
        MySlot:Print(L["Invalid import text [TEXT]"])
        return
    end

    local force = opt.force

    if not crcOk then
        MySlot:Print(L["Invalid import text [CRC32]"])
        if force then
            MySlot:Print(L["Ignoring the CRC32 mismatch and importing anyway"])
        else
            return
        end
    end

    local msg = ParsePayload(s)
    local older = msg.talent == nil
    msg.talent = ProfileTalent(msg, text)

    -- Older profiles with just talents still list the stock click bindings, which
    -- Export leaves out now. With the talents in the payload it is a backup of
    -- empty action bars, which has to clear them again.
    local clickBinding = msg.clickBinding
    if older and msg.talent and not force and clickBinding and IsDefaultClickBindings(clickBinding) then
        msg.clickBinding = nil
        if not IsEmptyExceptTalents(msg) then
            msg.clickBinding = clickBinding
        end
    end

    local empty = IsEmptyProfile(msg) or (IsEmptyExceptTalents(msg) and not self:IsTalentStringSupported())
    if empty and not force then
        MySlot:Print(L["Nothing to import"])
        return
    end

    return msg
end

local function UnifyCRLF(text)
    text = string.gsub(text, "\r", "")
    return strtrim(text)
end

-- Build a lookup of the character's current macros keyed by both "name_body"
-- and "body". Scanning all 138 macro slots is expensive, so callers that do
-- many lookups (RecoverData) should build this once and reuse it instead of
-- rebuilding per lookup. Pass `into` to refill an existing index in place, and
-- `noYield` to scan within the current frame.
function MySlot:BuildMacroIndex(into, noYield)
    local localMacro = into or {}
    for k in pairs(localMacro) do
        localMacro[k] = nil
    end
    for i = 1, MAX_ACCOUNT_MACROS + MAX_CHARACTER_MACROS do
        local name, _, body = GetMacroInfo(i)
        if name then
            body = UnifyCRLF(body)
            localMacro[name .. "_" .. body] = i
            localMacro[body] = i
        end
        if not noYield and i % 30 == 0 then
            MaybeYield()
        end
    end
    return localMacro
end

-- Look up a macro in the index, verifying the cached slot still holds it.
-- Returns the index, or nil when the macro is missing from the index or the
-- cached slot no longer holds it.
local function LookupMacro(localMacro, name, body)
    local idx = localMacro[name .. "_" .. body]
    local needName = idx ~= nil
    idx = idx or localMacro[body]
    if not idx then
        return nil
    end
    local curName, _, curBody = GetMacroInfo(idx)
    if curName and UnifyCRLF(curBody) == body and (not needName or curName == name) then
        return idx
    end
    return nil
end

-- Find macro by index/name/body. Pass a prebuilt localMacro index (see
-- BuildMacroIndex) to avoid rescanning every macro slot on each call.
--
-- WoW keeps macros sorted by name, so CreateMacro (ours or another addon's,
-- e.g. between async import frames) shifts existing macros to new indices.
-- Another addon may also create or delete macros, so a miss or a cached slot
-- that no longer holds the macro means the index may be stale: refill it in
-- place once, without yielding, so the result stays valid for the caller's
-- immediate PickupMacro. https://github.com/tg123/myslot/issues/142
function MySlot:FindMacro(macroInfo, localMacro)
    if not macroInfo then
        return
    end

    local fresh = not localMacro
    localMacro = localMacro or MySlot:BuildMacroIndex(nil, true)

    local name = macroInfo["name"]
    local body = macroInfo["body"]
    body = UnifyCRLF(body)

    local idx = LookupMacro(localMacro, name, body)
    if not idx and not fresh then
        MySlot:BuildMacroIndex(localMacro, true)
        idx = LookupMacro(localMacro, name, body)
    end

    -- Return index if found or nil
    return idx
end

-- {{{ FindOrCreateMacro
function MySlot:FindOrCreateMacro(macroInfo, localMacro)
    if not macroInfo then
        return
    end

    localMacro = localMacro or MySlot:BuildMacroIndex()

    local localIndex = MySlot:FindMacro(macroInfo, localMacro)
    if localIndex then
        return localIndex
    else
        local id = macroInfo["oldid"]
        local name = macroInfo["name"]
        local icon = macroInfo["icon"]
        local body = macroInfo["body"]
        body = UnifyCRLF(body)

        local numglobal, numperchar = GetNumMacros()
        local perchar = id > MAX_ACCOUNT_MACROS and 2 or 1

        --[[
            perchar    G = 01 P = 10
            testallow  allow 01 | allow 10 = 00 , 01 , 10 , 11
            perchar & testallow = 01 , 10 , 00
            perchar = testallow when not allow
        ]]
        local testallow = bit.bor(numglobal < MAX_ACCOUNT_MACROS and 1 or 0, numperchar < MAX_CHARACTER_MACROS and 2 or 0)
        perchar = bit.band(perchar, testallow)
        perchar = perchar == 0 and testallow or perchar

        if perchar ~= 0 then
            -- fix icon using #showtooltip

            if strsub(body, 0, 12) == '#showtooltip' then
                icon = 'INV_Misc_QuestionMark'
            end
            local newid = CreateMacro(name, icon, body, perchar >= 2)
            if newid then
                -- Keep the shared index in sync so later lookups in the same
                -- recovery pass find this macro instead of creating a duplicate.
                localMacro[name .. "_" .. body] = newid
                localMacro[body] = newid
                return newid
            end
        end

        self:Print(L["Skipped macro %s. Check that you have a free macro slot."]:format(name))
        return nil
    end
end
-- }}}


local function CreateFlyoutSpellbookMap()
    local flyouts = {}

    if SPELLS_PER_PAGE then
        for i = 1, GetNumSpellTabs() do
            local _, _, offset, numSpells, _, offSpecID = GetSpellTabInfo(i)
            offSpecID = (offSpecID ~= 0)
            if not offSpecID then
                offset = offset + 1
                local tabEnd = offset + numSpells
                for j = offset, tabEnd - 1 do
                    local spellType, spellId = GetSpellBookItemInfo(j, BOOKTYPE_SPELL)
                    if spellType == "FLYOUT" then
                        local slot = j + (SPELLS_PER_PAGE * (SPELLBOOK_PAGENUMBERS[i] - 1))
                        flyouts[spellId] = { slot, BOOKTYPE_SPELL }
                    end
                end
            end
        end
    end

    if BOOKTYPE_PROFESSION then
        if GetProfessions then
            for _, p in pairs({ GetProfessions() }) do
                local _, _, _, _, numSpells, spelloffset = GetProfessionInfo(p)
                for i = 1, numSpells do
                    local slot = i + spelloffset
                    local spellType, spellId = GetSpellBookItemInfo(slot, BOOKTYPE_PROFESSION)
                    if spellType == "FLYOUT" then
                        flyouts[spellId] = { slot, BOOKTYPE_PROFESSION }
                    end
                end
            end
        end
    end

    -- 11.0 only
    if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines then
        for skillLineIndex = 1, C_SpellBook.GetNumSpellBookSkillLines() do
            local skillLineInfo = C_SpellBook.GetSpellBookSkillLineInfo(skillLineIndex)
            for i = 1, skillLineInfo.numSpellBookItems do
                local spellIndex = skillLineInfo.itemIndexOffset + i
                local spellTypeEnum, spellId = C_SpellBook.GetSpellBookItemType(spellIndex, Enum.SpellBookSpellBank.Player);
                if spellId and spellTypeEnum == Enum.SpellBookItemType.Flyout then
                    flyouts[spellId] = { spellIndex, Enum.SpellBookSpellBank.Player }
                end
            end
        end
    end

    return flyouts
end

-- Blizzard_CooldownViewer keeps the live Cooldown Manager state (layout manager,
-- data provider, serializer cache, viewer frames) in plain Lua tables. Any value
-- MySlot writes into those tables is tainted, and that taint sticks until /reload:
-- every later secure read -- UNIT_AURA handling, Edit Mode, "Copy to Clipboard" --
-- then runs tainted and trips over the viewers' DisallowTaintedAccess aura map or a
-- protected call (see #130, #133). Blizzard only reads the datastore once, at login,
-- and offers no event to re-read it (unlike Edit Mode's EDIT_MODE_LAYOUTS_UPDATED).
--
-- So MySlot never touches that live state. It writes the persisted blob through
-- C_CooldownViewer.SetLayoutData, which Blizzard loads untainted on the next login or
-- /reload. Until then the blob is "pending": Blizzard's automatic saves (e.g. on a
-- spec change) would serialize its stale in-memory layouts over it, so those get
-- reverted. To apply the layout right away, the user can paste a single-layout
-- string into Blizzard's own Import Layout dialog (see GetCooldownLayoutImportString).
local cooldownPendingBlob     -- blob MySlot wrote that Blizzard has not loaded yet
local cooldownAnnouncePending = false
local cooldownWriting = false
local cooldownHookInstalled = false

local function IsCooldownSettingsShown()
    local settings = CooldownViewerSettings
    return settings and settings.IsShown and settings:IsShown() and true or false
end

-- Runs after every C_CooldownViewer.SetLayoutData call, including Blizzard's own.
local function OnCooldownLayoutDataSet(data)
    if cooldownWriting or not cooldownPendingBlob or data == cooldownPendingBlob then
        return
    end

    if IsCooldownSettingsShown() then
        -- The user saved something in the Cooldown Manager panel; that wins.
        cooldownPendingBlob = nil
        MySlot:Print(L["You saved changes in the Cooldown Manager, so the layout Myslot saved earlier will not be applied."])
        return
    end

    -- An automatic save of Blizzard's stale in-memory layouts; keep the import.
    cooldownWriting = true
    C_CooldownViewer.SetLayoutData(cooldownPendingBlob)
    cooldownWriting = false
end

local function WriteCooldownLayoutData(blob, quiet)
    if C_CooldownViewer.GetLayoutData() == blob then
        return false
    end

    if not cooldownHookInstalled and hooksecurefunc then
        hooksecurefunc(C_CooldownViewer, "SetLayoutData", OnCooldownLayoutDataSet)
        cooldownHookInstalled = true
    end

    cooldownWriting = true
    C_CooldownViewer.SetLayoutData(blob)
    cooldownWriting = false
    cooldownPendingBlob = blob
    if not quiet then
        cooldownAnnouncePending = true
    end
    return true
end

-- Saves `blob` as-is as the pending Cooldown Manager data (applied on next login or
-- /reload), replacing every layout, without announcing it or prompting for a reload
-- (used to restore a snapshot). Use this instead of C_CooldownViewer.SetLayoutData,
-- whose writes are reverted while an import is pending.
function MySlot:SetCooldownManagerLayout(blob)
    if not (C_CooldownViewer and C_CooldownViewer.GetLayoutData and C_CooldownViewer.SetLayoutData) then
        return false
    end

    WriteCooldownLayoutData(blob, true)
    cooldownAnnouncePending = false
    return true
end

-- Build a private copy of Blizzard's Cooldown Manager settings objects, loaded from
-- `blob`. Only tables MySlot owns are written, so nothing Blizzard reads later
-- becomes tainted. The data provider's Init is skipped (it registers game events),
-- and the layout manager's notifications are silenced: the stock versions broadcast
-- CooldownViewerSettings.OnPendingChanges / OnDataChanged, which would run
-- Blizzard's listeners (tainted) against the live state.
local function CreateCooldownLayoutSandbox(blob)
    if not (CreateFromMixins and CooldownViewerLayoutManagerMixin
        and CooldownViewerSettingsDataProviderMixin
        and CooldownViewerDataStoreSerializationMixin) then
        return nil
    end

    local store = { data = blob or "" }
    local persistence = {
        GetSerializedData = function() return store.data end,
        SetSerializedData = function(_, data) store.data = data end,
        ClearSerializedData = function() store.data = "" end,
    }

    local layoutManager = CreateFromMixins(CooldownViewerLayoutManagerMixin)
    local dataProvider = CreateFromMixins(CooldownViewerSettingsDataProviderMixin)
    local serializer = CreateFromMixins(CooldownViewerDataStoreSerializationMixin)

    layoutManager.NotifyListeners = function() end
    layoutManager.SetHasPendingChanges = function(self, hasPendingChanges, isVerboseChange)
        self.isVerboseChange = self.isVerboseChange or isVerboseChange
        self.hasPendingChanges = hasPendingChanges
    end

    layoutManager:Init(dataProvider, serializer)
    serializer:Init(layoutManager, persistence)
    dataProvider:SetLayoutManager(layoutManager)
    layoutManager:SetHasPendingChanges(false)

    -- SwitchToBestLayoutForSpec is a no-op until the display data exists.
    dataProvider:GetOrderedCooldownIDs()
    dataProvider:SwitchToBestLayoutForSpec()

    return layoutManager, dataProvider, store, serializer
end

local MYSLOT_COOLDOWN_LAYOUT_NAME = "Myslot"

-- Like the "Myslot" talent loadout, an imported profile does not replace the
-- player's own Cooldown Manager layouts. For each of the player's class specs the
-- profile has a layout for, that layout is added as "Myslot" (replacing an earlier
-- "Myslot" layout of that spec) and made the spec's active layout. A spec the
-- profile set to Blizzard's default layout is switched to the default. The current
-- spec goes first, since Blizzard allows only a few layouts per character.
-- Returns the merged blob plus the number of specs imported and skipped (full).
local function MergeCooldownLayouts(currentBlob, profileBlob)
    local source = CreateCooldownLayoutSandbox(profileBlob)
    local target, _, store, serializer = CreateCooldownLayoutSandbox(currentBlob)
    if not (source and target) then
        return nil
    end

    local _, _, classID = UnitClass("player")
    local currentTag = target:GetCurrentSpecTag()
    local function IsPlayerClass(specTag)
        return classID and math.floor(specTag / 10) == classID
    end

    -- The profile's layout per spec: the one last active there, else any of them.
    local chosen, useDefault = {}, {}
    for specTag, layoutID in source:EnumeratePreviouslyActiveLayoutIDs() do
        if source:IsDefaultLayoutID(layoutID) then
            useDefault[specTag] = true
        else
            chosen[specTag] = source:GetLayout(layoutID)
        end
    end
    for _, layout in source:EnumerateLayouts() do
        local specTag = CooldownManagerLayout_GetClassAndSpecTag(layout)
        if not useDefault[specTag] then
            chosen[specTag] = chosen[specTag] or layout
        end
    end

    local specTags = {}
    for specTag in pairs(chosen) do
        if IsPlayerClass(specTag) then
            specTags[#specTags + 1] = specTag
        end
    end
    table.sort(specTags, function(a, b)
        if (a == currentTag) ~= (b == currentTag) then
            return a == currentTag
        end
        return a < b
    end)

    local imported, skipped = 0, 0

    for specTag in pairs(useDefault) do
        if IsPlayerClass(specTag) then
            target:SetPreviouslyActiveLayoutForSpecToDefault(specTag)
            imported = imported + 1
        end
    end

    for _, specTag in ipairs(specTags) do
        local stale = {}
        for layoutID, layout in target:EnumerateLayouts() do
            if CooldownManagerLayout_GetClassAndSpecTag(layout) == specTag
                and CooldownManagerLayout_GetName(layout) == MYSLOT_COOLDOWN_LAYOUT_NAME then
                stale[#stale + 1] = layoutID
            end
        end
        for _, layoutID in ipairs(stale) do
            target:RemoveLayout(layoutID)
        end

        if target:AreLayoutsFullyMaxed() then
            skipped = skipped + 1
        else
            local copy = target:CopyLayout(chosen[specTag])
            CooldownManagerLayout_SetName(copy, MYSLOT_COOLDOWN_LAYOUT_NAME)
            local added = target:CheckAddFullLayout(copy, CooldownManagerLayout_GetID(copy))
            target:SetPreviouslyActiveLayout(added)
            imported = imported + 1
        end
    end

    serializer:WriteData()
    return store.data, imported, skipped
end

-- Imports a profile's Cooldown Manager data as "Myslot" layouts (see
-- MergeCooldownLayouts). Applied on the next login or /reload.
function MySlot:ImportCooldownManagerLayout(profileBlob)
    if not (C_CooldownViewer and C_CooldownViewer.GetLayoutData and C_CooldownViewer.SetLayoutData) then
        return false
    end

    local ok, merged, imported, skipped = pcall(MergeCooldownLayouts, C_CooldownViewer.GetLayoutData(), profileBlob)
    if not (ok and merged) then
        self:Print(L["Could not import the Cooldown Manager layout"])
        return false
    end

    if skipped > 0 then
        self:Print(L["Skipped %d Cooldown Manager layout(s): this character already has the maximum number of layouts."]:format(skipped))
    end
    if imported == 0 then
        if skipped == 0 then
            self:Print(L["The profile has no Cooldown Manager layout for your class"])
        end
        return false
    end

    WriteCooldownLayoutData(merged)
    return true
end

-- Simulate dragging every cooldown into the "Not Displayed" section of the
-- Cooldown Manager, mirroring CooldownViewerSettings drag-to-category behavior.
-- SetLayoutData("") only resets to the Blizzard default layout (which still shows
-- the default cooldowns), so to actually empty the bars we move each cooldown into
-- the hidden pseudo-categories (HiddenSpell / HiddenAura) on a private copy of the
-- settings objects and write the re-serialized layouts back to the datastore.
local function MoveAllCooldownsToNotDisplayed()
    if not (C_CooldownViewer and C_CooldownViewer.GetLayoutData and C_CooldownViewer.SetLayoutData) then
        return false
    end

    local category = Enum and Enum.CooldownViewerCategory
    if not category then
        return false
    end

    local hiddenSpell = category.HiddenSpell or -1
    local hiddenAura = category.HiddenAura or -2
    local hiddenByCategory = {
        [category.Essential] = hiddenSpell,
        [category.Utility] = hiddenSpell,
        [category.TrackedBuff] = hiddenAura,
        [category.TrackedBar] = hiddenAura,
    }

    local ok, layoutManager, dataProvider, store = pcall(CreateCooldownLayoutSandbox, C_CooldownViewer.GetLayoutData())
    if not (ok and layoutManager and dataProvider and store
        and dataProvider.SetCooldownToCategory and dataProvider.GetOrderedCooldownIDsForCategory) then
        return false
    end

    ok = pcall(function()
        for cooldownCategory, hiddenCategory in pairs(hiddenByCategory) do
            local cooldownIDs = dataProvider:GetOrderedCooldownIDsForCategory(cooldownCategory)
            if cooldownIDs then
                for _, cooldownID in ipairs(cooldownIDs) do
                    dataProvider:SetCooldownToCategory(cooldownID, hiddenCategory)
                end
            end
        end

        layoutManager:SaveLayouts()
    end)
    if not ok then
        return false
    end

    WriteCooldownLayoutData(store.data)
    return true
end

-- The current spec's layout from the pending blob, encoded the way Blizzard's
-- "Copy to Clipboard" does, so it can be pasted into the Cooldown Manager's own
-- Import Layout dialog. That import runs from the user's click on Blizzard's UI,
-- so it is untainted and applies immediately. Nil when nothing is pending or the
-- profile has no layout for the current spec.
function MySlot:GetCooldownLayoutImportString()
    if not cooldownPendingBlob then
        return nil
    end

    local ok, result = pcall(function()
        local layoutManager, _, _, serializer = CreateCooldownLayoutSandbox(cooldownPendingBlob)
        local layoutID = layoutManager and layoutManager:GetActiveLayoutID()
        if layoutID then
            return serializer:SerializeLayouts(layoutID)
        end
    end)
    return ok and result or nil
end

-- Tell the user once that the Cooldown Manager layout was saved and applies on the
-- next login or /reload: a chat line with a link to apply the current spec's layout
-- now, and a prompt offering to reload right away. Returns true when it did.
function MySlot:AnnounceCooldownManagerPending()
    if not cooldownAnnouncePending then
        return
    end
    cooldownAnnouncePending = false

    local msg = L["Cooldown Manager layout saved. It takes effect the next time you log in or /reload."]
    if self.FormatCooldownApplyLink and self:GetCooldownLayoutImportString() then
        msg = msg .. " " .. self.FormatCooldownApplyLink(L["Apply now"])
    end
    self:Print(msg)

    if self.ShowPopup then
        self:ShowPopup("MYSLOT_RELOAD_COOLDOWN")
    end
    return true
end

-- {{{ Edit Mode
-- Like the Cooldown Manager above, Blizzard's Edit Mode keeps its live state in plain
-- Lua tables, so MySlot never writes EditModeManagerFrame or anything it holds. The
-- active layout is exported as Blizzard's own layout string. An import builds a new
-- layout on private tables, saves it through C_EditMode as the character layout
-- "Myslot" and makes it active; Blizzard loads it untainted on the next /reload.
do
    local LAYOUT_NAME = "Myslot"
    local LAYOUTS_UPDATED = "EDIT_MODE_LAYOUTS_UPDATED"
    -- A string holding every element is a few KB; offsets beyond this are off any screen.
    local MAX_STRING_LENGTH = 50000
    local MAX_OFFSET = 10000
    local MAX_SETTING = 10000
    local POINTS = {
        TOPLEFT = true, TOP = true, TOPRIGHT = true,
        LEFT = true, CENTER = true, RIGHT = true,
        BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true,
    }
    -- What WoW Forever stacks on MainActionBar. EditModeUtil.GetBottomActionBars has no
    -- bars while a gamepad layout is active, whatever layout is imported.
    local STACKED_BARS = {
        "SecondaryStatusTrackingBarContainer", "MainStatusTrackingBarContainer",
        "MultiBarBottomRight", "MultiBarBottomLeft", "StanceBar", "PetActionBar",
        "PossessActionBar", "MainMenuBarVehicleLeaveButton", "MultiCastActionBarFrame",
    }

    local announcePending           -- message to show, or nil
    local staleInfo                 -- Blizzard's layouts table from before the import, or nil
    local importedLayout            -- string of the latest imported layout
    local writing = false
    local hookInstalled = false

    local function CopyDeep(value)
        if type(value) ~= "table" then
            return value
        end
        local copy = {}
        for k, v in pairs(value) do
            copy[k] = CopyDeep(v)
        end
        return copy
    end

    local function IsNumberWithin(value, low, high)
        -- NaN fails both comparisons.
        return type(value) == "number" and value >= low and value <= high
    end

    -- Element numbers differ between game versions, their names don't.
    local function SystemName(id)
        for name, value in pairs(Enum.EditModeSystem) do
            if value == id then
                return name
            end
        end
    end

    local function SystemKey(info)
        return info.system .. ":" .. (info.systemIndex or 0)
    end

    -- Retail expansions share one Edit Mode; each Classic expansion has its own, and
    -- WoW Forever (1.60) isn't Classic Era (1.15).
    local function GameFamily(interface)
        interface = interface or 0
        if interface >= 100000 then
            return "retail"
        elseif interface >= 16000 and interface < 20000 then
            return "forever"
        end
        return math.floor(interface / 10000)
    end

    local function GetPresets()
        return EditModePresetLayoutManager:GetCopyOfPresetLayouts()
    end

    -- Presets followed by the saved layouts: the list C_EditMode indexes refer to.
    local function GetAllLayouts()
        local list = GetPresets()
        local numPresets = #list
        local saved = C_EditMode.GetLayouts()
        for _, layout in ipairs(saved.layouts) do
            list[#list + 1] = layout
        end
        return list, numPresets, saved.activeLayout
    end

    local function FindMyslotLayout(layouts)
        for i, layout in ipairs(layouts) do
            if layout.layoutType == Enum.EditModeLayoutType.Character and layout.layoutName == LAYOUT_NAME then
                return i
            end
        end
    end

    function MySlot:IsEditModeSupported()
        return C_EditMode
            and C_EditMode.GetLayouts
            and C_EditMode.SaveLayouts
            and C_EditMode.SetActiveLayout
            and C_EditMode.OnLayoutAdded
            and C_EditMode.ConvertLayoutInfoToString
            and C_EditMode.ConvertStringToLayoutInfo
            and EditModeManagerFrame
            and EditModePresetLayoutManager
            and EditModePresetLayoutManager.GetCopyOfPresetLayouts
            and Enum and Enum.EditModeSystem and Enum.EditModeLayoutType
            and true
            or false
    end

    -- The active layout, or nil after telling the user it can't be read.
    function MySlot:GetEditModeLayout()
        local ok, entry = pcall(function()
            local list, _, active = GetAllLayouts()
            local layout = list[active]
            -- A preset is exported as an ordinary layout; the user's name for it isn't.
            layout.layoutName = LAYOUT_NAME
            layout.layoutType = Enum.EditModeLayoutType.Character

            local result = _MySlot.EditMode()
            result.layout = C_EditMode.ConvertLayoutInfoToString(layout)
            result.interface = select(4, GetBuildInfo())
            local systems, seen = {}, {}
            for _, info in ipairs(layout.systems) do
                local name = not seen[info.system] and SystemName(info.system)
                if name then
                    seen[info.system] = true
                    local system = _MySlot.EditModeSystem()
                    system.id = info.system
                    system.name = name
                    systems[#systems + 1] = system
                end
            end
            result.system = systems
            return result.layout ~= "" and result or nil
        end)
        if not (ok and entry) then
            self:Print(L["Could not read the Edit Mode layout"])
            return nil
        end
        return entry
    end

    -- Every element of this game at its default, on private tables. Returns the
    -- elements, a map of their keys, and the interface style they belong to.
    local function CreateDefaultSystems(interfaceStyle)
        local presets = GetPresets()
        local layouts = Enum.EditModePresetLayouts
        local styles = Enum.InputDeviceInterfaceType
        local function FindPreset(index)
            for _, preset in ipairs(presets) do
                if index and preset.layoutIndex == index then
                    return preset
                end
            end
        end

        -- As Blizzard reconciles layouts: against the gamepad preset for gamepad
        -- layouts and the modern one for all others.
        local base = styles and interfaceStyle == styles.Gamepad and FindPreset(layouts.Gamepad)
        if base then
            interfaceStyle = styles.Gamepad
        else
            base = FindPreset(layouts.Modern) or presets[1]
            interfaceStyle = styles and styles.Mkb or nil
        end

        local byKey = {}
        for _, info in ipairs(base.systems) do
            byKey[SystemKey(info)] = info
        end

        -- Default positions come from the game's default preset, which isn't the
        -- modern one on Classic (the only clients with this constant).
        ---@diagnostic disable-next-line: undefined-field
        local constants = _G.Constants and _G.Constants.EditModeLayoutConsts
        local default = C_EditMode.GetEditModeDefaultLayout and C_EditMode.GetEditModeDefaultLayout()
            or constants and constants.EditModeDefaultLayout
        default = base.layoutIndex ~= layouts.Gamepad and FindPreset(default)
        if default and default ~= base then
            for _, info in ipairs(default.systems) do
                local target = byKey[SystemKey(info)]
                if target then
                    target.anchorInfo = CopyDeep(info.anchorInfo)
                    target.anchorInfo2 = CopyDeep(info.anchorInfo2)
                    target.isInDefaultPosition = info.isInDefaultPosition
                    local values = {}
                    for _, setting in ipairs(info.settings) do
                        values[setting.setting] = setting.value
                    end
                    for _, setting in ipairs(target.settings) do
                        if values[setting.setting] ~= nil then
                            setting.value = values[setting.setting]
                        end
                    end
                end
            end
        end

        return base.systems, byKey, interfaceStyle
    end

    -- Frames a layout may anchor an element to: other elements for every element
    -- (frame name -> element key), and the frames this game's presets use for it. Also
    -- the frame Blizzard hangs an element off while that is in its default position.
    local function GetAnchorFrames()
        local elements, extra, holders = {}, {}, {}
        for _, frame in ipairs(EditModeManagerFrame.registeredSystemFrames or {}) do
            local name = frame.system and frame.GetName and frame:GetName()
            if name then
                elements[name] = SystemKey(frame)
                if frame.isPlayerFrameBottomManagedFrame then
                    holders[elements[name]] = "PlayerFrame"
                end
            end
        end
        ---@diagnostic disable-next-line: undefined-field
        if _G.ACTION_BARS_RELATIVE_TO_BASE_POSITIONING then
            for _, name in ipairs(STACKED_BARS) do
                if elements[name] then
                    holders[elements[name]] = "MainActionBar"
                end
            end
        end
        for _, preset in ipairs(GetPresets()) do
            for _, info in ipairs(preset.systems) do
                extra[info.system] = extra[info.system] or {}
                for _, anchor in pairs({ info.anchorInfo, info.anchorInfo2 }) do
                    if anchor.relativeTo then
                        extra[info.system][anchor.relativeTo] = true
                    end
                end
            end
        end
        return elements, extra, holders
    end

    -- Blizzard passes anchors straight to SetPoint, so a bad one would raise an error
    -- in its code at every login.
    local function IsValidAnchor(anchor, system, elements, extra)
        if type(anchor) ~= "table" then
            return false
        end
        local relativeTo = anchor.relativeTo
        return POINTS[anchor.point] and POINTS[anchor.relativePoint]
            and IsNumberWithin(anchor.offsetX, -MAX_OFFSET, MAX_OFFSET)
            and IsNumberWithin(anchor.offsetY, -MAX_OFFSET, MAX_OFFSET)
            and type(relativeTo) == "string"
            and (relativeTo == "UIParent" or elements[relativeTo] or extra[system] and extra[system][relativeTo])
            and type(_G[relativeTo]) == "table"
            and true or false
    end

    local function IsValidSetting(system, setting, value)
        if not IsNumberWithin(value, -MAX_SETTING, MAX_SETTING) then
            return false
        end
        local manager = EditModeSettingDisplayInfoManager
        local info = manager and manager.displayInfoMap and manager.displayInfoMap[system]
        info = info and info[setting]
        local kinds = Enum.EditModeSettingDisplayType
        if not (info and kinds) then
            return true
        end
        if info.type == kinds.Checkbox then
            return value == 0 or value == 1
        elseif info.type == kinds.Dropdown and info.options then
            for _, option in ipairs(info.options) do
                if option.value == value then
                    return true
                end
            end
            return false
        end
        -- Blizzard clamps sliders itself.
        return true
    end

    local function FindSetting(info, id)
        for _, setting in ipairs(info and info.settings or {}) do
            if setting.setting == id then
                return setting
            end
        end
    end

    -- Some sizes are saved as two settings that Blizzard adds up without clamping.
    local function ResetInvalidSizes(info, default)
        local manager = EditModeSettingDisplayInfoManager
        local display = manager and manager.displayInfoMap and manager.displayInfoMap[info.system]
        for _, size in pairs(display or {}) do
            if size.isCompositeNumberSetting then
                local ids = { size.compositeNumberHundredsSetting, size.compositeNumberTensAndOnesSetting }
                local hundreds, rest = FindSetting(info, ids[1]), FindSetting(info, ids[2])
                if hundreds and rest
                    and not IsNumberWithin(hundreds.value * 100 + rest.value, size.minValue, size.maxValue) then
                    hundreds.value = FindSetting(default, ids[1]).value
                    rest.value = FindSetting(default, ids[2]).value
                end
            end
        end
    end

    -- Blizzard hangs a locked cast bar off PlayerFrame, ignoring its saved anchors. Both
    -- elements have a setting for the lock, and Blizzard copies either to the other.
    local function GetCastBarLock(byKey, defaults)
        local system, player = Enum.EditModeSystem, Enum.EditModeUnitFrameSystemIndices
        local castBarSetting, unitFrameSetting = Enum.EditModeCastBarSetting, Enum.EditModeUnitFrameSetting
        if not (system.CastBar and system.UnitFrame and player and castBarSetting) then
            return nil
        end
        local lock = {
            castBar = SystemKey({ system = system.CastBar }),
            player = SystemKey({ system = system.UnitFrame, systemIndex = player.Player }),
        }
        local ids = {
            [lock.castBar] = castBarSetting.LockToPlayerFrame,
            [lock.player] = unitFrameSetting and unitFrameSetting.CastBarUnderneath,
        }
        function lock.IsOn()
            for key, id in pairs(ids) do
                local setting = FindSetting(byKey[key], id)
                if setting and setting.value ~= 0 then
                    return true
                end
            end
            return false
        end
        function lock.Reset()
            for key, id in pairs(ids) do
                local setting = FindSetting(byKey[key], id)
                if setting then
                    setting.value = FindSetting(defaults[key], id).value
                end
            end
        end
        return lock
    end

    -- The element a frame is or is inside of: presets also anchor to parts of elements,
    -- such as MicroMenu and Minimap.
    local function GetOwner(name, elements)
        local frame = _G[name]
        while not elements[name] and frame and frame.GetParent do
            frame = frame:GetParent()
            name = frame and frame:GetName()
        end
        return elements[name]
    end

    -- Keys of all elements that may decide where an element is.
    local function GetTargets(info, default, elements, holders, lock)
        local key, targets = SystemKey(info), {}
        local function Add(name)
            targets[#targets + 1] = name and GetOwner(name, elements)
        end
        local function AddAnchors(source)
            Add(source.anchorInfo.relativeTo)
            Add(source.anchorInfo2 and source.anchorInfo2.relativeTo)
        end
        AddAnchors(info)
        -- Blizzard ignores the saved anchors of some elements in their default position:
        -- it uses the game's default ones, or hangs the element off another.
        if info.isInDefaultPosition then
            AddAnchors(default)
            Add(holders[key])
        end
        -- Its saved anchors still count: they apply once the user unlocks it.
        if lock and key == lock.castBar and lock.IsOn() then
            targets[#targets + 1] = lock.player
        end
        return targets
    end

    -- An element placed, through others, by itself. Returns the keys in the loop.
    local function FindAnchorLoop(systems, getTargets)
        local byKey, state = {}, {}
        for _, info in ipairs(systems) do
            byKey[SystemKey(info)] = info
        end

        local path = {}
        local function Visit(key)
            if state[key] == "done" or not byKey[key] then
                return nil
            end
            path[#path + 1] = key
            if state[key] == "open" then
                local loop, i = {}, #path - 1
                repeat
                    loop[#loop + 1] = path[i]
                    i = i - 1
                until loop[#loop] == key
                return loop
            end
            state[key] = "open"
            for _, target in ipairs(getTargets(byKey[key])) do
                local loop = Visit(target)
                if loop then
                    return loop
                end
            end
            state[key] = "done"
            path[#path] = nil
        end

        for _, info in ipairs(systems) do
            local loop = Visit(SystemKey(info))
            if loop then
                return loop
            end
        end
    end

    -- The exported layout as a table, or nil when this client can't read it. Layout
    -- strings start with a format number. Games share formats (retail and WoW Forever
    -- both use 5, Classic uses 2), and a client doesn't read newer ones than its own.
    local function ReadLayout(entry)
        if type(entry.layout) ~= "string" or #entry.layout > MAX_STRING_LENGTH then
            return nil
        end
        local ok, source = pcall(C_EditMode.ConvertStringToLayoutInfo, entry.layout)
        if not ok or type(source) ~= "table" or type(source.systems) ~= "table" or #source.systems == 0 then
            return nil
        end
        return source
    end

    function MySlot:CanReadEditModeLayout(entry)
        return ReadLayout(entry) ~= nil
    end

    -- Turns an exported layout into one this client can use, starting from this
    -- game's defaults and taking over only what is known and valid here. Returns the
    -- layout and how many elements didn't fit, or nil when it can't be read.
    local function BuildLayout(entry)
        local source = ReadLayout(entry)
        if not source then
            return nil
        end

        local sameGame = GameFamily(entry.interface) == GameFamily((select(4, GetBuildInfo())))
        local names = {}
        for _, system in ipairs(entry.system or {}) do
            if system.id and system.name then
                names[system.id] = system.name
            end
        end

        local systems, byKey, interfaceStyle = CreateDefaultSystems(source.interfaceStyle)
        local elements, extra, holders = GetAnchorFrames()
        local defaults, seen, reset = {}, {}, {}
        local unknown = 0
        local function ResetPosition(key)
            local info = byKey[key]
            info.anchorInfo = CopyDeep(defaults[key].anchorInfo)
            info.anchorInfo2 = CopyDeep(defaults[key].anchorInfo2)
            info.isInDefaultPosition = true
        end
        for key, info in pairs(byKey) do
            defaults[key] = CopyDeep(info)
        end

        for _, info in ipairs(source.systems) do
            local name = names[info.system]
            local system
            if name then
                system = Enum.EditModeSystem[name]
            elseif sameGame then
                system = info.system
            end
            local key = system and SystemKey({ system = system, systemIndex = info.systemIndex })
            local target = key and byKey[key]
            if not target then
                unknown = unknown + 1
            elseif not seen[key] then
                seen[key] = true

                local values = {}
                for _, setting in ipairs(info.settings or {}) do
                    values[setting.setting] = setting.value
                end
                for _, setting in ipairs(target.settings) do
                    local value = values[setting.setting]
                    if value ~= nil and IsValidSetting(system, setting.setting, value) then
                        setting.value = value
                    end
                end
                ResetInvalidSizes(target, defaults[key])

                if info.isInDefaultPosition and not sameGame then
                    ResetPosition(key)
                elseif IsValidAnchor(info.anchorInfo, system, elements, extra)
                    and (info.anchorInfo2 == nil or IsValidAnchor(info.anchorInfo2, system, elements, extra)) then
                    target.anchorInfo = CopyDeep(info.anchorInfo)
                    target.anchorInfo2 = CopyDeep(info.anchorInfo2)
                    target.isInDefaultPosition = info.isInDefaultPosition and true or false
                else
                    ResetPosition(key)
                    reset[key] = true
                end
            end
        end

        if next(seen) == nil then
            return nil
        end

        -- Each round puts at least one more element at its default. Blizzard uses the
        -- default positions itself, so a loop of only those isn't real: ignore it.
        local placed, ignored = CopyDeep(seen), {}
        local lock = GetCastBarLock(byKey, defaults)
        local function TargetsOf(info)
            local key = SystemKey(info)
            return ignored[key] and {} or GetTargets(info, defaults[key], elements, holders, lock)
        end
        local loop = FindAnchorLoop(systems, TargetsOf)
        while loop do
            local changed = false
            local inLoop = {}
            for _, key in ipairs(loop) do
                inLoop[key] = true
                if placed[key] then
                    placed[key] = nil
                    -- One that was at its default already isn't worth reporting.
                    if not byKey[key].isInDefaultPosition then
                        reset[key] = true
                    end
                    ResetPosition(key)
                    changed = true
                end
            end
            if not changed then
                ignored[loop[1]] = true
            end
            -- A loop through the lock always has both; default positions don't undo it.
            if lock and inLoop[lock.castBar] and inLoop[lock.player] then
                lock.Reset()
            end
            loop = FindAnchorLoop(systems, TargetsOf)
        end

        for _ in pairs(reset) do
            unknown = unknown + 1
        end
        return {
            layoutName = LAYOUT_NAME,
            layoutType = Enum.EditModeLayoutType.Character,
            interfaceStyle = interfaceStyle,
            systems = systems,
        }, unknown
    end

    -- Runs after every C_EditMode.SaveLayouts call, including Blizzard's own. Its
    -- manager passes the layouts table it holds, and gets a new table whenever it rereads
    -- the layouts. So only a save of the table it held at the import can undo the
    -- import; a later one is the user editing, renaming or deleting "Myslot".
    local function OnLayoutsSaved(saveInfo)
        if writing or not staleInfo or saveInfo ~= staleInfo then
            return
        end
        -- The game now has exactly what the manager holds, so stop tracking.
        staleInfo = nil

        local layouts = saveInfo.layouts
        local index = FindMyslotLayout(layouts)
        if not index or C_EditMode.ConvertLayoutInfoToString(layouts[index]) ~= importedLayout then
            announcePending = nil
            MySlot:Print(L["Edit Mode saved its own changes before you reloaded, so the imported layout was lost. Import it again, then /reload."])
        end
    end

    -- Blizzard's manager must not handle the update inside our call: it would keep
    -- what it reads as tainted data until /reload.
    local function WithManagerPaused(fn)
        local manager = EditModeManagerFrame
        local wasRegistered = manager:IsEventRegistered(LAYOUTS_UPDATED)
        if wasRegistered then
            manager:UnregisterEvent(LAYOUTS_UPDATED)
        end
        writing = true
        local ok, err = pcall(fn)
        writing = false
        if wasRegistered then
            manager:RegisterEvent(LAYOUTS_UPDATED)
        end
        return ok, err
    end

    -- Imports an exported layout as the active character layout "Myslot", replacing
    -- an earlier one. Takes effect on the next /reload.
    function MySlot:ImportEditModeLayout(entry)
        if InCombatLockdown() then
            self:Print(L["The Edit Mode layout can't be imported in combat."])
            return false
        end
        -- Unsaved changes there would be saved over the import, or lost.
        if EditModeManagerFrame:IsShown() then
            self:Print(L["Close Edit Mode and import again to import the Edit Mode layout."])
            return false
        end

        local ok, layout, misfits = pcall(BuildLayout, entry)
        if not (ok and layout) then
            self:Print(L["The profile's Edit Mode layout can't be used in this game version."])
            return false
        end

        local list, _, active = GetAllLayouts()
        local index = FindMyslotLayout(list)
        if index then
            list[index] = layout
        else
            local limit = _G.Constants and _G.Constants.EditModeConsts
                and _G.Constants.EditModeConsts.EditModeMaxLayoutsPerType or 5
            local count = 0
            for _, other in ipairs(list) do
                if other.layoutType == Enum.EditModeLayoutType.Character then
                    count = count + 1
                end
            end
            if count >= limit then
                self:Print(L["Skipped the Edit Mode layout: this character already has the maximum number of layouts (%d). Delete one in Edit Mode, then import again."]:format(limit))
                return false
            end
        end

        if not hookInstalled and hooksecurefunc then
            hooksecurefunc(C_EditMode, "SaveLayouts", OnLayoutsSaved)
            hookInstalled = true
        end

        local err
        ok, err = WithManagerPaused(function()
            if index then
                C_EditMode.SaveLayouts({ layouts = list, activeLayout = active })
            else
                -- Character layouts come after the account ones, as in Blizzard's
                -- MakeNewLayout, which also leaves activeLayout to OnLayoutAdded.
                index = #list + 1
                list[index] = layout
                C_EditMode.SaveLayouts({ layouts = list, activeLayout = active })
                C_EditMode.OnLayoutAdded(index, true, true)
            end
            if C_EditMode.GetLayouts().activeLayout ~= index then
                C_EditMode.SetActiveLayout(index)
            end
        end)
        if not ok then
            self:Print(L["Could not save the Edit Mode layout: %s"]:format(tostring(err)))
            return false
        end

        if misfits > 0 then
            self:Print(L["%d Edit Mode element(s) of the profile don't fit this game version and were left at their default."]:format(misfits))
        end
        staleInfo = EditModeManagerFrame.layoutInfo
        -- Read back, as the game may normalize what it was given.
        local saved = C_EditMode.GetLayouts().layouts
        local savedIndex = FindMyslotLayout(saved)
        importedLayout = savedIndex and C_EditMode.ConvertLayoutInfoToString(saved[savedIndex])
        -- WoW Forever has an active layout per input style, and only accepts one made
        -- for the style in use. The game refuses silently, so look at the result.
        local styles = Enum.InputDeviceInterfaceType
        if C_EditMode.GetLayouts().activeLayout == index then
            announcePending = L["Edit Mode layout saved as 'Myslot' and made active. It takes effect after you /reload; changing Edit Mode before that may undo it."]
        elseif styles and layout.interfaceStyle == styles.Gamepad then
            announcePending = L["Edit Mode layout saved as 'Myslot', but it is for the gamepad interface, so it can't be active now. After you /reload, you can select it in Edit Mode when using a gamepad."]
        else
            announcePending = L["Edit Mode layout saved as 'Myslot', but it is for keyboard and mouse, so it can't be active now. After you /reload, you can select it in Edit Mode when using keyboard and mouse."]
        end
        return true
    end

    -- Tells the user once that the imported layout needs a reload. quiet: another
    -- reload prompt is already open. Returns true when there was something to tell.
    function MySlot:AnnounceEditModePending(quiet)
        if not announcePending then
            return
        end
        local msg = announcePending
        announcePending = nil
        self:Print(msg)
        if not quiet and self.ShowPopup then
            self:ShowPopup("MYSLOT_RELOAD_EDIT_MODE")
        end
        return true
    end
end
-- }}}

-- Cooldown Manager (Cooldown Viewer) is retail-only in practice. Its
-- Blizzard_CooldownViewer addon carries "## AllowLoadGameType: standard", so it
-- only loads on retail. The C_CooldownViewer C-namespace (incl. GetLayoutData,
-- SetLayoutData and even IsCooldownViewerAvailable) is ALSO present on Classic
-- clients where that addon never loads, so neither a namespace check nor
-- IsCooldownViewerAvailable() can tell the two apart. Detect the addon actually
-- being loaded (which also guarantees the Cooldown Manager settings mixins that
-- Clear uses).
local IsAddOnLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or _G.IsAddOnLoaded
function MySlot:IsCooldownManagerSupported()
    return IsAddOnLoaded
        and IsAddOnLoaded("Blizzard_CooldownViewer")
        and C_CooldownViewer
        and C_CooldownViewer.GetLayoutData
        and C_CooldownViewer.SetLayoutData
        and true
        or false
end

-- Click Cast Bindings (C_ClickBindings) are retail-only. Unlike C_CooldownViewer,
-- the namespace is genuinely ABSENT on Classic (Blizzard's own SecureTemplates
-- notes "If Classic has ClickBindings someday, remove this"), so a namespace
-- check is sufficient and correct here.
function MySlot:IsClickBindingSupported()
    return C_ClickBindings
        and C_ClickBindings.GetProfileInfo
        and C_ClickBindings.SetProfileByInfo
        and true
        or false
end

-- The pet action bar exists on every client, but only some classes can ever
-- control a pet (and thus have a pet action bar). The player's class is fixed
-- for the session, so this is a stable signal for hiding the pet option for
-- classes that can never have a pet (unlike HasPetUI, which tracks whether a
-- pet is currently out).
local PET_CAPABLE_CLASSES = {
    HUNTER = true,
    WARLOCK = true,
    DEATHKNIGHT = true,
}
-- Mages only gain a controllable pet (Water Elemental) with its own pet action
-- bar on WotLK and later; on Vanilla/TBC-era clients a mage never has a pet
-- action bar, so gate them on the client's interface version.
local MAGE_PET_MIN_INTERFACE = 30000
function MySlot:IsPetActionBarSupported()
    local _, class = UnitClass("player")
    if class == nil then
        return false
    end
    if PET_CAPABLE_CLASSES[class] then
        return true
    end
    if class == "MAGE" then
        return (select(4, GetBuildInfo()) or 0) >= MAGE_PET_MIN_INTERFACE
    end
    return false
end

-- Builds the display order for the saved-loadout list (issue #102). Pure helper
-- so it can be unit tested; the GUI feeds it the saved exports plus the user's
-- sort/filter prefs and renders the returned rows.
--
--   exports     array of { name, value, class? } loadout entries (storage order)
--   sort        "date" (newest first, default), "name" (A-Z), or
--               "class" (grouped by class token, then name)
--   filterClass when true, hide entries whose class differs from myClass; entries
--               with no stored class (legacy) are always shown
--   myClass     the english class token to filter against (e.g. "DRUID")
--
-- Returns an array of rows preserving the ORIGINAL exports index as identity:
--   { index = i }      a loadout entry (exports[i])
--   { header = token } a class group header (only in "class" sort); token is the
--                      class token, or false for the legacy/unknown group
function MySlot:OrderLoadouts(exports, sort, filterClass, myClass)
    sort = sort or "date"

    local order = {}
    for i = 1, #exports do
        local e = exports[i]
        if e and not (filterClass and e.class and e.class ~= myClass) then
            order[#order + 1] = i
        end
    end

    local function byName(a, b)
        local na, nb = (exports[a].name or ""):lower(), (exports[b].name or ""):lower()
        if na == nb then
            -- table.sort is not stable; break ties by storage index so the order
            -- stays deterministic across openings.
            return a < b
        end
        return na < nb
    end

    if sort == "name" then
        table.sort(order, byName)
    elseif sort == "class" then
        table.sort(order, function(a, b)
            local ca, cb = exports[a].class, exports[b].class
            if ca ~= cb then
                -- Unknown/legacy (no class) sorts last; otherwise alpha by token.
                if not ca then return false end
                if not cb then return true end
                return ca < cb
            end
            return byName(a, b)
        end)
    else
        -- "date": newest first. Entries are appended on create, so a higher
        -- storage index means more recent -- reverse the ascending order.
        for i = 1, math.floor(#order / 2) do
            order[i], order[#order - i + 1] = order[#order - i + 1], order[i]
        end
    end

    local rows = {}
    local lastClass, haveLast = nil, false
    for _, i in ipairs(order) do
        if sort == "class" then
            local c = exports[i].class or false
            if not haveLast or c ~= lastClass then
                lastClass, haveLast = c, true
                rows[#rows + 1] = { header = c }
            end
        end
        rows[#rows + 1] = { index = i }
    end
    return rows
end

-- Pet action bar restore (issue #71).
--
-- PickupPetAction lifts a slot onto an empty cursor and swaps when the cursor
-- holds an action; picking from the pet spellbook adds a copy without removing
-- any existing one. So each wanted action is moved from where it already sits
-- on the bar first (no duplicates), falling back to the pet spellbook (pet
-- commands included) only when it is not on the bar. Slots whose action the
-- current pet cannot provide are left untouched.
local function PetSlotKey(slotId)
    local name, _, isToken, _, _, _, spellID = GetPetActionInfo(slotId)
    if isToken and name then
        return "t:" .. name
    elseif spellID then
        return "s:" .. spellID
    end
end

local function PickupPetCommandFromSpellBook(token)
    local label = _G[token]
    -- Classic has HasPetSpells but not the item functions.
    if not label or not (C_SpellBook and C_SpellBook.HasPetSpells and C_SpellBook.GetSpellBookItemInfo
        and C_SpellBook.PickupSpellBookItem and Enum and Enum.SpellBookSpellBank) then
        return
    end
    local bank = Enum.SpellBookSpellBank.Pet
    for i = 1, C_SpellBook.HasPetSpells() or 0 do
        local info = C_SpellBook.GetSpellBookItemInfo(i, bank)
        if info and info.itemType == Enum.SpellBookItemType.PetAction and info.name == label then
            C_SpellBook.PickupSpellBookItem(i, bank)
            return
        end
    end
end

function MySlot:RestorePetActionBar(petslots)
    local want = {}
    for _, p in ipairs(petslots) do
        if p.id and p.id >= 1 and p.id <= NUM_PET_ACTION_SLOTS then
            if p.strindex and p.strindex ~= "" then
                want[p.id] = "t:" .. p.strindex
            elseif _MySlot.Slot.SlotType[p.type] == MYSLOT_EMPTY then
                want[p.id] = false
            elseif p.index and p.index ~= 0 then
                want[p.id] = "s:" .. p.index
            end
        end
    end

    local done = {}

    local function findOnBar(key, target)
        for i = 1, NUM_PET_ACTION_SLOTS, 1 do
            if i ~= target and not done[i] and PetSlotKey(i) == key then
                return i
            end
        end
    end

    local function findFreeSlot(target)
        for i = 1, NUM_PET_ACTION_SLOTS, 1 do
            if i ~= target and not done[i] and not GetPetActionInfo(i) then
                return i
            end
        end
    end

    for slot = 1, NUM_PET_ACTION_SLOTS, 1 do
        local key = want[slot]
        if key then
            if PetSlotKey(slot) ~= key then
                local src = findOnBar(key, slot)
                if src then
                    PickupPetAction(src)
                    if GetCursorInfo() then
                        PickupPetAction(slot)
                        if GetCursorInfo() then
                            PickupPetAction(src)
                        end
                    end
                else
                    -- A pet command displaced with nowhere to park it would be
                    -- destroyed by ClearCursor; leave the slot unchanged instead.
                    local cur = PetSlotKey(slot)
                    local stuck = cur and cur:sub(1, 2) == "t:" and not findFreeSlot(slot)
                    if not stuck then
                        if key:sub(1, 2) == "t:" then
                            PickupPetCommandFromSpellBook(key:sub(3))
                        else
                            PickupPetSpell(tonumber(key:sub(3)))
                        end
                        if GetCursorInfo() then
                            PickupPetAction(slot)
                            -- Park the displaced action rather than dropping it.
                            if GetCursorInfo() then
                                local free = findFreeSlot(slot)
                                if free then
                                    PickupPetAction(free)
                                end
                            end
                        end
                    end
                end
                ClearCursor()
            end
            done[slot] = PetSlotKey(slot) == key
        end
    end

    -- Clear slots exported as empty last, after everything wanted elsewhere has
    -- been moved out. Pet commands are kept: some clients cannot re-add them.
    for slot = 1, NUM_PET_ACTION_SLOTS, 1 do
        if want[slot] == false then
            local key = PetSlotKey(slot)
            if key and key:sub(1, 2) == "s:" then
                PickupPetAction(slot)
                ClearCursor()
            end
        end
    end
end

function MySlot:RecoverData(msg, opt)
    -- Placing actions from addon code while in combat gets the action buttons'
    -- secure updates blocked (#157). An async import spans many frames, and
    -- combat can only start between them: check on entry and after each yield.
    local function StoppedByCombat()
        if InCombatLockdown() then
            MySlot:Print(L["Import stopped: you entered combat. Import again once out of combat."])
            -- Windows closed by CLEAR before import still need the reload.
            MySlot:AnnounceChatPending()
            return true
        end
        return false
    end

    if StoppedByCombat() then
        return
    end

    local talent = not opt.actionOpt.ignoreTalent and self:IsTalentStringSupported() and msg.talent or nil

    -- The import of any other profile clears its unused action slots.
    if self:IsTalentOnlyImport(msg, opt.force) then
        if not talent then
            MySlot:Print(L["Nothing to import"])
        elseif not self:ImportTalents(talent) then
            MySlot:Print(L["Talents match"])
        end
        return
    end

    -- {{{ Cache Spells
    --cache spells
    local spellOverride = CreateSpellOverrideMap()
    local flyouts = CreateFlyoutSpellbookMap()
    -- }}}

    local mounts = {}
    if C_MountJournal then
        local numMounts = C_MountJournal.GetNumDisplayedMounts
            and C_MountJournal.GetNumDisplayedMounts() or C_MountJournal.GetNumMounts()
        for i = 1, numMounts do
            local _, _, _, _, _, _, _, _, _, _, isCollected, mountID =
                C_MountJournal.GetDisplayedMountInfo(i)
            if isCollected and mountID then mounts[mountID] = i end
        end
    end

    local slotBucket = {}

    -- Progress accounting for the async runner / progress bar. Total work is the
    -- number of macros + action slots to restore + the clear-unused sweep. Each
    -- yield below reports the running fraction; nil-safe when fields are empty.
    local numMacro = msg.macro and #msg.macro or 0
    local numSlot  = msg.slot and #msg.slot or 0
    local totalWork = numMacro + numSlot + MYSLOT_MAX_ACTIONBAR
    local function pct(done)
        if totalWork <= 0 then return nil end
        return done / totalWork
    end

    -- {{{ Macro
    local macro = {}

    -- Maps an exported macro id (source character slot index) to the macro it
    -- resolved to on this character. Click bindings of type Macro reference a
    -- macro by index, so they re-resolve through this map when applied: later
    -- macro creations may have shifted the index found here.
    local macroIdMap = {}

    -- Build the local macro index once and reuse it for every lookup below.
    -- Rebuilding it per FindMacro/FindOrCreateMacro call scans all 138 macro
    -- slots each time, which on large payloads trips WoW's "script ran too long"
    -- watchdog and can leave duplicate macros behind.
    local localMacro = MySlot:BuildMacroIndex()
    if StoppedByCombat() then
        return
    end

    for _, s in pairs(msg.slot or {}) do
        local slotId = s.id
        local slotType = _MySlot.Slot.SlotType[s.type]
        local index = s.index

        if slotType == MYSLOT_MACRO then
            if macro[index] then
                table.insert(macro[index], slotId)
            else
                macro[index] = {slotId}
            end
        end
    end

    local macroProcessed = 0
    for _, m in pairs(msg.macro or {}) do
        local macroId = m.id
        local icon = m.icon
        local name = m.name
        local body = m.body

        local info = {
            ["oldid"] = macroId,
            ["name"] = name,
            ["icon"] = icon,
            ["body"] = body,
        }

        local newid = nil

        if (not opt.actionOpt.ignoreMacros["ACCOUNT"] and macroId <= MAX_ACCOUNT_MACROS)
        or (not opt.actionOpt.ignoreMacros["CHARACTOR"] and macroId > MAX_ACCOUNT_MACROS)
        then
            newid = self:FindOrCreateMacro(info, localMacro)
        end

        if not newid then
            newid = self:FindMacro(info, localMacro)
        end

        if newid then
            macroIdMap[macroId] = info
            for _, slotId in pairs(macro[macroId] or {}) do
                if not opt.actionOpt.ignoreActionBars[math.ceil(slotId / 12)] then
                    PickupMacro(newid)
                    PlaceAction(slotId)
                end
            end
        else
            MySlot:Print(L["Skipped an unknown macro [id=%s]"]:format(macroId))
        end

        macroProcessed = macroProcessed + 1
        MaybeYield(pct(macroProcessed))
        if StoppedByCombat() then
            return
        end
    end
    -- }}} Macro


    local slotProcessed = 0
    for _, s in pairs(msg.slot or {}) do
        local slotId = s.id
        local slotType = _MySlot.Slot.SlotType[s.type]
        local index = s.index
        local strindex = s.strindex

        local curType, curIndex = GetActionInfo(slotId)
        curType = MySlot.SLOT_TYPE[curType or MYSLOT_NOTFOUND]
        slotBucket[slotId] = true

        if not pcall(function()

                if opt.actionOpt.ignoreActionBars[math.ceil(slotId / 12)] then
                    return
                end

                if curIndex ~= index or curType ~= slotType then
                    if slotType == MYSLOT_SPELL then
                        PickupSpell(index)

                        -- try if override
                        if not GetCursorInfo() then
                            if spellOverride[index] then
                                PickupSpell(spellOverride[index])
                            end
                        end

                        -- this fallback should not happen, only to workaround some old export
                        if not GetCursorInfo() then
                            local spellName = GetSpellInfo(index)
                            if spellName then
                                PickupSpell(spellName)
                            end
                        end

                        -- another fallback option - try to get base spell
                        if not GetCursorInfo() and FindBaseSpellByID then
                            local baseSpellId = FindBaseSpellByID(index)
                            if baseSpellId then
                                PickupSpell(baseSpellId)
                            end
                        end

                        if not GetCursorInfo() then
                            MySlot:Print(L["Skipped an unlearned spell [id=%s] %s"]:format(index, GetSpellLink(index) or ""))
                        end
                    elseif slotType == MYSLOT_FLYOUT then
                        local flyout = flyouts[index]
                        if flyout then
                            PickupSpellBookItem(flyout[1], flyout[2])
                        end

                        if not GetCursorInfo() then
                            -- GetFlyoutInfo can be absent (Classic) or throw on an
                            -- unknown id (TBC) for a flyout learned only on retail;
                            -- guard it so this stays a friendly skip, not a hard error.
                            local ok, fname = pcall(GetFlyoutInfo, index)
                            MySlot:Print(L["Skipped an unlearned spell [flyoutid=%s] %s"]:format(index, (ok and fname) or ""))
                        end

                    elseif slotType == MYSLOT_COMPANION then
                        PickupSpell(index)

                        if not GetCursorInfo() then
                            MySlot:Print(L["Skipped a companion you don't have [id=%s] %s"]:format(index, GetSpellLink(index) or ""))
                        end
                    elseif slotType == MYSLOT_ITEM then
                        PickupItem(index)

                        if not GetCursorInfo() then
                            MySlot:Print(L["Skipped a missing item [id=%s]"]:format(index)) -- TODO add item link
                        end
                    elseif slotType == MYSLOT_SUMMONPET and strindex and strindex ~= curIndex then
                        C_PetJournal.PickupPet(strindex)
                        if not GetCursorInfo() then
                            MySlot:Print(L["Skipped a pet you don't have [id=%s]"]:format(strindex))
                        end
                    elseif slotType == MYSLOT_SUMMONMOUNT then
                        if index == 0x0FFFFFFF then
                            C_MountJournal.Pickup(0)
                        else
                            local displayIndex = mounts[index]
                            if displayIndex then
                                C_MountJournal.Pickup(displayIndex)
                            end
                            if not GetCursorInfo() then
                                local _, mountSpellID = C_MountJournal.GetMountInfoByID(index)
                                if mountSpellID then
                                    PickupSpell(mountSpellID)
                                end
                            end
                            if not GetCursorInfo() then
                                C_MountJournal.Pickup(0)
                                MySlot:Print(L["Used a random mount in place of one you don't have"])
                            end
                        end
                    elseif slotType == MYSLOT_EMPTY then
                        PickupAction(slotId)
                    elseif slotType == MYSLOT_EQUIPMENTSET then
                        C_EquipmentSet.PickupEquipmentSet(index)
                    elseif slotType == MYSLOT_OUTFIT then
                        if C_TransmogOutfitInfo and C_TransmogOutfitInfo.PickupOutfit then
                            C_TransmogOutfitInfo.PickupOutfit(index)

                            -- id may not exist on this character/account; fall
                            -- back to matching the saved outfit by name.
                            if not GetCursorInfo() and strindex and strindex ~= ""
                                and C_TransmogOutfitInfo.GetOutfitInfoByName then
                                local outfitInfo = C_TransmogOutfitInfo.GetOutfitInfoByName(strindex)
                                if outfitInfo then
                                    C_TransmogOutfitInfo.PickupOutfit(outfitInfo.outfitID)
                                end
                            end

                            if not GetCursorInfo() then
                                MySlot:Print(L["Skipped an unknown outfit [id=%s, name=%s]"]:format(index, strindex or ""))
                            end
                        end
                    end

                    if GetCursorInfo() then
                        PlaceAction(slotId)
                    end
                    ClearCursor()
                end
            end) then
            MySlot:Print(L["[WARN] Skipped a slot because of an unknown error. DEBUG INFO = [S=%s T=%s I=%s]. Please send the import text and DEBUG INFO to %s"]:format(slotId, slotType, index, MYSLOT_AUTHOR))
        end

        slotProcessed = slotProcessed + 1
        if slotProcessed % 12 == 0 then
            MaybeYield(pct(numMacro + slotProcessed))
            if StoppedByCombat() then
                return
            end
        end
    end

    local clearProcessed = 0
    for i = 1, MYSLOT_MAX_ACTIONBAR do
        if not opt.actionOpt.ignoreActionBars[math.ceil(i / 12)] and not slotBucket[i] then
            if GetActionInfo(i) then
                PickupAction(i)
                ClearCursor()
            end
        end

        clearProcessed = clearProcessed + 1
        if clearProcessed % 12 == 0 then
            MaybeYield(pct(numMacro + numSlot + clearProcessed))
            if StoppedByCombat() then
                return
            end
        end
    end

    if not opt.actionOpt.ignoreBinding then

        local bindProcessed = 0
        for _, b in pairs(msg.bind or {}) do
            local command = b.command
            if b.id ~= MYSLOT_BIND_CUSTOM_FLAG then
                command = MySlot.R_BINDS[b.id]
            end

            local bindingContext = 1
            if C_KeyBindings and C_KeyBindings.GetBindingContextForAction then
                bindingContext = C_KeyBindings.GetBindingContextForAction(command)
            end

            local keys = { b.key1, b.key2 }
            for _, k in ipairs(b.keys or {}) do
                table.insert(keys, k)
            end

            -- key1/key2 may be nil, so iterate by index rather than ipairs
            for i = 1, table.maxn(keys) do
                local k = keys[i]
                local mod = k and MySlot:DecodeModKey(k.mod, k.modmask)
                local key = k and MySlot.R_KEYS[k.key]
                if key == "KEYCODE" then
                    key = k.keycode
                end
                if mod and key then
                    key = (mod ~= "NONE" and (mod .. "-") or "") .. key
                    if not self:IsBindingKeyIgnored(opt.actionOpt, key) then
                        SetBinding(key, command, bindingContext)
                    end
                end
            end

            bindProcessed = bindProcessed + 1
            if bindProcessed % 32 == 0 then
                MaybeYield()
                if StoppedByCombat() then
                    return
                end
            end
        end
        SaveBindings(GetCurrentBindingSet())
    end


    if not opt.actionOpt.ignorePetActionBar and IsPetActive() then
        self:RestorePetActionBar(msg.petslot or {})
    end


    if not opt.actionOpt.ignoreCooldownManager and msg.cooldownManager and msg.cooldownManager ~= ""
        and self:IsCooldownManagerSupported() then
        self:ImportCooldownManagerLayout(msg.cooldownManager)
    end


    if opt.actionOpt.ignoreEditMode == false and msg.editMode and self:IsEditModeSupported() then
        self:ImportEditModeLayout(msg.editMode)
    end


    if not opt.actionOpt.ignoreClickBindings and not IsEmptyTable(msg.clickBinding)
        and self:IsClickBindingSupported() then
        -- Enum.ClickBindingType.Macro; macros are referenced by index, which the
        -- macro restore above may have relocated, so re-resolve via macroIdMap.
        local MACRO_TYPE = (Enum and Enum.ClickBindingType and Enum.ClickBindingType.Macro) or 2
        local profile = {}
        for _, c in ipairs(msg.clickBinding) do
            local actionID = c.actionID
            local keep = true
            if c.type == MACRO_TYPE then
                local info = macroIdMap[c.actionID]
                actionID = info and self:FindMacro(info, localMacro)
                keep = actionID ~= nil
            end
            if keep then
                profile[#profile + 1] = {
                    type = c.type,
                    actionID = actionID,
                    button = c.button,
                    modifiers = c.modifiers or 0,
                }
            end
        end
        C_ClickBindings.SetProfileByInfo(profile)
    end


    if opt.actionOpt.ignoreChat == false and not self:IsEmptyChat(msg.chat) and self:IsChatSupported() then
        self:ApplyChat(msg.chat)
    end


    -- Offers the reloads once both the import and the talents are done, in either
    -- order: reloading while the "Myslot" loadout is being replaced would lose it.
    local unfinished = talent and 2 or 1
    local function OfferReloads()
        unfinished = unfinished - 1
        if unfinished > 0 then
            return
        end
        local prompted = MySlot:AnnounceCooldownManagerPending()
        prompted = MySlot:AnnounceEditModePending(prompted) or prompted
        MySlot:AnnounceChatPending(prompted)
    end

    if talent and not self:ImportTalents(talent, OfferReloads) then
        OfferReloads()
    end


    local cvarKinds = self:GetCVarKinds(opt.actionOpt)
    local stopped = false
    if cvarKinds and not IsEmptyTable(msg.cvar) then
        stopped = select(4, self:ApplyCVars(msg.cvar, cvarKinds))
    end

    if stopped then
        MySlot:Print(L["Import stopped: you entered combat. Import again once out of combat."])
    else
        MySlot:Print(L["All slots were restored"])
    end
    -- The layouts are already saved at this point, even when the CVars were stopped.
    OfferReloads()
end

function MySlot:Clear(what, opt)
    -- Same as importing: these are protected while in combat.
    if (what == "ACTION" or what == "MACRO" or what == "BINDING") and InCombatLockdown() then
        self:Print(L["You can't clear while in combat"])
        return
    end

    if what == "ACTION" then
        for i = 1, MYSLOT_MAX_ACTIONBAR do
            if opt[math.ceil(i / 12)] then
                PickupAction(i)
                ClearCursor()
            end
        end
    elseif what == "MACRO" then
        if opt["ACCOUNT"] then
            for i = MAX_ACCOUNT_MACROS, 1, -1   do
                DeleteMacro(i)
            end
        end

        if opt["CHARACTOR"] then
            for i = MAX_ACCOUNT_MACROS + MAX_CHARACTER_MACROS,  MAX_ACCOUNT_MACROS + 1, -1 do
                DeleteMacro(i)
            end
        end
    elseif what == "BINDING" then
        -- opt.KEYBOARD / opt.GAMEPAD select which kinds of key to remove.
        for i = 1, GetNumBindings() do
            local action = GetBinding(i, true)

            for _, key in pairs({ select(3, GetBinding(i, true)) }) do
                if key and opt and opt[self:GetBindingKind(key)] then
                    local bindingContext = 1

                    if C_KeyBindings and C_KeyBindings.GetBindingContextForAction then
                        bindingContext = C_KeyBindings.GetBindingContextForAction(action)
                    end
                    SetBinding(key, nil, bindingContext)
                end
            end
        end
        SaveBindings(GetCurrentBindingSet())
    elseif what == "COOLDOWNMANAGER" then
        if self:IsCooldownManagerSupported() and not MoveAllCooldownsToNotDisplayed() then
            self:Print(L["Could not clear the Cooldown Manager layout"])
        end
    elseif what == "CLICKBINDING" then
        -- Remove all click bindings by committing an empty profile.
        -- (ResetCurrentProfile reverts to the Blizzard default, which isn't "remove
        -- all"; SetProfileByInfo is the real save/commit API.)
        -- SetProfileByInfo is protected in combat, so skip while in combat lockdown.
        if self:IsClickBindingSupported() and not InCombatLockdown() then
            C_ClickBindings.SetProfileByInfo({})
        end
    elseif what == "CHAT" then
        if self:IsChatSupported() then
            self:ClearChat()
        end
    elseif what == "TALENTLOADOUT" then
        -- Only the "Myslot" loadouts "Apply talents" created, in every spec.
        local found, err = self:DeleteTalentLoadouts(function(deleted, failed)
            self:Print(L["Deleted %d 'Myslot' talent loadout(s)"]:format(deleted))
            if failed > 0 then
                self:Print(L["Could not delete %d 'Myslot' talent loadout(s)"]:format(failed))
            end
        end)
        if not found then
            self:Print(err)
        elseif found > 0 and pendingTalentDelete then
            -- Still waiting on the game, one loadout at a time.
            self:Print(L["Deleting %d 'Myslot' talent loadout(s)..."]:format(found))
        end
    end
end
