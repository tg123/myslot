local _, MySlot = ...
local T = MySlot.test
local Host = MySlot.host
local L = MySlot.L
local Proto = MySlot.luapb.load_proto_ast(MySlot.ast)

local function options(ignoreChat)
    local opt = {
        ignoreActionBars = {},
        ignoreMacros = { ACCOUNT = true, CHARACTOR = true },
        ignoreBinding = true,
        ignorePetActionBar = true,
        ignoreCooldownManager = true,
        ignoreClickBindings = true,
        ignoreChat = ignoreChat,
        allowEmpty = true,
    }
    for i = 1, 15 do opt.ignoreActionBars[i] = true end
    return opt
end

-- The client's saved chat settings, as the C functions expose them. `standard` maps
-- the standard channels to their IDs; any other channel is custom or a community.
local function fakeClient(standard)
    local client = { windows = {}, colors = {}, joined = {}, standard = standard or { General = 1, Trade = 2 },
        writes = 0 }
    local api = {}
    for id = 1, 10 do
        client.windows[id] = { name = "", size = 0, color = { 0, 0, 0 }, alpha = 0.25, shown = false,
            locked = true, docked = nil, uninteractable = false, messages = {}, channels = {} }
    end
    local function W(id) return client.windows[id] end
    local function setter(fn)
        return function(...)
            client.writes = client.writes + 1
            return fn(...)
        end
    end
    local function list(t)
        local out = {}
        for k in pairs(t) do out[#out + 1] = k end
        table.sort(out)
        return out
    end

    function api.GetChatWindowInfo(id)
        local w = W(id)
        return w.name, w.size, w.color[1], w.color[2], w.color[3], w.alpha, w.shown, w.locked, w.docked,
            w.uninteractable
    end
    function api.GetChatWindowMessages(id) return unpack(list(W(id).messages)) end
    function api.GetChatWindowChannels(id)
        local out = {}
        for _, name in ipairs(list(W(id).channels)) do
            out[#out + 1] = name
            out[#out + 1] = client.standard[name] or 0
        end
        return unpack(out)
    end
    function api.GetChatWindowSavedPosition(id) return unpack(W(id).position or {}) end
    function api.GetChatWindowSavedDimensions(id) return unpack(W(id).dimensions or {}) end
    api.SetChatWindowName = setter(function(id, v) W(id).name = v end)
    -- The client ignores 0, its own value for the default size.
    api.SetChatWindowSize = setter(function(id, v) if v > 0 then W(id).size = v end end)
    api.CHAT_FRAME_DEFAULT_FONT_SIZE = 18
    api.SetChatWindowColor = setter(function(id, r, g, b) W(id).color = { r, g, b } end)
    api.SetChatWindowAlpha = setter(function(id, v) W(id).alpha = v end)
    api.SetChatWindowShown = setter(function(id, v) W(id).shown = v end)
    api.SetChatWindowLocked = setter(function(id, v) W(id).locked = v end)
    api.SetChatWindowDocked = setter(function(id, v) W(id).docked = v end)
    api.SetChatWindowUninteractable = setter(function(id, v) W(id).uninteractable = v end)
    api.SetChatWindowSavedPosition = setter(function(id, ...) W(id).position = { ... } end)
    api.SetChatWindowSavedDimensions = setter(function(id, ...) W(id).dimensions = { ... } end)
    api.AddChatWindowMessages = setter(function(id, group) W(id).messages[group] = true end)
    api.RemoveChatWindowMessages = setter(function(id, group) W(id).messages[group] = nil end)
    api.AddChatWindowChannel = setter(function(id, name)
        W(id).channels[name] = true
        return client.standard[name] or 0
    end)
    api.RemoveChatWindowChannel = setter(function(id, name) W(id).channels[name] = nil end)
    api.ChangeChatColor = setter(function(chatType, r, g, b)
        local info = _G.ChatTypeInfo[chatType]
        info.r, info.g, info.b = r, g, b
    end)
    api.SetChatColorNameByClass = setter(function(chatType, v) _G.ChatTypeInfo[chatType].colorNameByClass = v end)
    function api.GetChannelList()
        local out = {}
        for number, name in ipairs(client.joined) do
            out[#out + 1] = number
            out[#out + 1] = name
            out[#out + 1] = false
        end
        return unpack(out)
    end
    api.C_ChatInfo = {
        InChatMessagingLockdown = function() return client.locked end,
        GetNumReservedChatWindows = function() return client.reserved or 3 end,
        GetChannelShortcutForChannelID = function(id)
            for name, zone in pairs(client.standard) do if zone == id then return name end end
            return ""
        end,
        GetChannelInfoFromIdentifier = function(name)
            local zone = client.standard[name]
            return { zoneChannelID = zone or 0, channelType = zone and 1 or 3 }
        end,
    }
    api.ChatTypeGroup = { SAY = {}, GUILD = {}, LOOT = {}, WHISPER = {} }
    api.ChatTypeInfo = {}
    for _, chatType in ipairs({ "SAY", "GUILD", "WHISPER", "REPLY", "CHANNEL", "CHANNEL1", "CHANNEL2", "CHANNEL3" }) do
        api.ChatTypeInfo[chatType] = { r = 1, g = 1, b = 1 }
    end
    -- Blizzard empties ChatTypeInfo into a proxy (ChatFrameUtil.ImportAllListsToHash).
    api.ChatTypeInfo = setmetatable({}, { __index = api.ChatTypeInfo })
    api.GENERAL, api.COMBAT_LOG = "General", "Combat Log"

    local function Seed(id, name, fields)
        local w = W(id)
        w.name = name
        for k, v in pairs(fields or {}) do w[k] = v end
        return w
    end
    client.Seed = Seed
    Seed(1, "General", { docked = 1, shown = true, messages = { SAY = true, GUILD = true } })
    Seed(2, "Combat Log", { docked = 2 })
    client.api = api
    return client
end

-- Runs fn with a way to switch the globals between fake clients.
local function ci(fn)
    return function()
        if Host.in_wow then T.skip("CI-only (stub-backed)") end
        Host.reset()
        local saved = {}
        local function use(client)
            for name, value in pairs(client.api) do
                if saved[name] == nil then saved[name] = { _G[name] } end
                _G[name] = value
            end
            return client
        end
        local ok, err = pcall(fn, use, _G.WowStub)
        -- Drop a reload prompt the case left pending.
        if ok then pcall(MySlot.AnnounceChatPending, MySlot, true) end
        for name, value in pairs(saved) do _G[name] = value[1] end
        if not ok then error(err, 0) end
    end
end

local function export()
    local text = MySlot:Export(options(false))
    T.assert.not_nil(text)
    return text
end

local function import(text)
    local msg = MySlot:Import(text, {})
    T.assert.not_nil(msg)
    MySlot:RecoverData(msg, { actionOpt = options(false) })
    return msg
end

local function printed(stub, text)
    for _, msg in ipairs(stub.printed) do
        if msg:find(text, 1, true) then return true end
    end
    return false
end

-- Tab names after a reload: Blizzard docks windows by slot, at their saved index or
-- last when that is out of range (FCFDock_AddChatFrame).
local function tabsAfterReload(client)
    local tabs = {}
    for _, w in ipairs(client.windows) do
        if w.docked then
            table.insert(tabs, w.docked <= #tabs + 1 and w.docked or #tabs + 1, w.name)
        end
    end
    return table.concat(tabs, ",")
end

local function near(expected, actual)
    T.assert.is_true(math.abs(expected - actual) < 0.0001, ("%s ~= %s"):format(expected, tostring(actual)))
end

T.describe("Chat windows", function()
    T.it("copies extra windows, their filters and colors to a fresh character", ci(function(use)
        local source = use(fakeClient())
        source.joined = { "Trade", "General" }
        source.Seed(4, "Loot", { docked = 3, size = 14, messages = { LOOT = true }, channels = { Trade = true } })
        source.Seed(5, "Guild", { shown = true, locked = false, uninteractable = true, color = { 1, 0, 0.2 }, alpha = 0.6,
            messages = { GUILD = true }, position = { "BOTTOMRIGHT", -0.125, 0.25 }, dimensions = { 400.4, 180 } })
        _G.ChatTypeInfo.GUILD.g = 0.2
        _G.ChatTypeInfo.GUILD.colorNameByClass = true
        _G.ChatTypeInfo.CHANNEL1.b = 0
        local text = export()

        local dest = use(fakeClient())
        dest.joined = { "General", "Trade" }
        import(text)

        local loot, guild = dest.windows[4], dest.windows[5]
        T.assert.equal("Loot", loot.name)
        T.assert.equal(14, loot.size)
        T.assert.equal(3, loot.docked)
        T.assert.is_false(loot.shown)
        T.assert.is_true(loot.messages.LOOT)
        T.assert.equal(nil, loot.messages.GUILD)
        T.assert.is_true(loot.channels.Trade)
        T.assert.equal("Guild", guild.name)
        T.assert.equal(nil, guild.docked)
        T.assert.is_true(guild.shown)
        T.assert.is_false(guild.locked)
        T.assert.is_true(guild.uninteractable)
        near(0.2, guild.color[3])
        near(0.6, guild.alpha)
        T.assert.equal("BOTTOMRIGHT", guild.position[1])
        near(-0.125, guild.position[2])
        near(0.25, guild.position[3])
        T.assert.equal(400, guild.dimensions[1])
        near(0.2, _G.ChatTypeInfo.GUILD.g)
        T.assert.is_true(_G.ChatTypeInfo.GUILD.colorNameByClass)
        -- Trade is channel 1 on the source and channel 2 here.
        near(0, _G.ChatTypeInfo.CHANNEL2.b)
        near(1, _G.ChatTypeInfo.CHANNEL1.b)
    end))

    T.it("never exports custom or community channels or the main window's position", ci(function(use)
        local source = use(fakeClient())
        source.joined = { "General", "SecretRaid" }
        source.windows[1].channels = { General = true, SecretRaid = true, ["Community:123:4"] = true }
        source.windows[1].position = { "TOPLEFT", 0.1, -0.1 }
        _G.ChatTypeInfo.CHANNEL2.r = 0
        local msg = MySlot:Import(export(), {})
        local main = msg.chat.window[1]
        T.assert.equal(1, #main.channel)
        T.assert.equal(1, main.channel[1])
        T.assert.equal(nil, main.point)
        T.assert.equal(nil, main.name)
        local bytes = msg:Serialize()
        T.assert.equal(nil, bytes:find("SecretRaid", 1, true))
        T.assert.equal(nil, bytes:find("Community", 1, true))
        for _, color in ipairs(msg.chat.color) do
            T.assert.is_true(color.channel == nil or color.channel == 1)
            T.assert.is_true(color.type ~= "CHANNEL2" and color.type ~= "REPLY")
        end
    end))

    T.it("merges by name, keeping other windows and the user's custom channels", ci(function(use, stub)
        local source = use(fakeClient())
        source.Seed(4, "Social", { docked = 3, messages = { GUILD = true }, channels = { General = true } })
        source.Seed(5, "New", { docked = 4 })
        source.joined = { "General", "Trade" }
        local text = export()

        local dest = use(fakeClient())
        dest.Seed(4, "Mine", { docked = 3, messages = { LOOT = true } })
        dest.Seed(5, "Social", { docked = 4, messages = { SAY = true },
            channels = { Trade = true, SecretRaid = true } })
        import(text)

        T.assert.equal("Mine", dest.windows[4].name)
        T.assert.is_true(dest.windows[4].messages.LOOT)
        T.assert.equal(3, dest.windows[4].docked)
        local social = dest.windows[5]
        T.assert.equal(4, social.docked)
        T.assert.is_true(social.messages.GUILD)
        T.assert.equal(nil, social.messages.SAY)
        T.assert.is_true(social.channels.General)
        T.assert.equal(nil, social.channels.Trade)
        T.assert.is_true(social.channels.SecretRaid)
        T.assert.equal("New", dest.windows[6].name)
        T.assert.equal(5, dest.windows[6].docked)
        T.assert.is_true(printed(stub, L["Chat windows: %d updated, %d added, %d skipped, %d failed."]
            :format(3, 1, 0, 0)))

        -- A second import updates the same windows instead of adding more.
        import(text)
        T.assert.is_false(dest.windows[7].shown)
        T.assert.equal(nil, dest.windows[7].docked)
    end))

    T.it("keeps the profile's tab order after a reload", ci(function(use)
        local source = use(fakeClient())
        source.windows[2].docked, source.windows[2].shown = nil, true
        source.Seed(4, "C", { docked = 4 })
        source.Seed(5, "B", { docked = 3 })
        source.Seed(6, "A", { docked = 2 })
        local text = export()
        local fresh = use(fakeClient())
        import(text)
        T.assert.equal("General,A,B,C", tabsAfterReload(fresh))
        local dest = use(fakeClient())
        dest.Seed(4, "Mine", { docked = 3 })
        dest.Seed(5, "B", { docked = 4 })
        import(text)
        T.assert.equal("General,Mine,B,A,C", tabsAfterReload(dest))
    end))

    T.it("restores the default names of the built-in windows in the client's language", ci(function(use)
        use(fakeClient())
        local backup = export()
        local dest = use(fakeClient())
        dest.windows[1].name, dest.windows[2].name = "Foo", "Bar"
        _G.GENERAL = "Allgemein"
        import(backup)
        T.assert.equal("Allgemein", dest.windows[1].name)
        T.assert.equal("Combat Log", dest.windows[2].name)
    end))

    T.it("undoes a changed font size and an added channel when restoring a backup", ci(function(use)
        local client = use(fakeClient())
        client.windows[1].channels = { General = true }
        local backup = export()
        client.windows[1].size = 24
        client.windows[1].channels.Trade = true
        import(backup)
        T.assert.equal(18, client.windows[1].size)
        T.assert.is_true(client.windows[1].channels.General)
        T.assert.equal(nil, client.windows[1].channels.Trade)
    end))

    T.it("leaves message types and channels the exporting client doesn't know alone", ci(function(use)
        use(fakeClient())
        local text = export()
        local dest = use(fakeClient({ General = 1, Trade = 2, Services = 42 }))
        _G.ChatTypeGroup.PING = {}
        dest.windows[1].messages = { PING = true, LOOT = true }
        dest.windows[1].channels = { Services = true }
        import(text)
        T.assert.is_true(dest.windows[1].messages.PING)
        T.assert.equal(nil, dest.windows[1].messages.LOOT)
        T.assert.is_true(dest.windows[1].channels.Services)
    end))

    T.it("shows standard channels under the client's own language and reports missing ones", ci(function(use, stub)
        local source = use(fakeClient({ General = 1, Services = 42 }))
        source.windows[1].channels = { General = true, Services = true }
        local text = export()
        local dest = use(fakeClient({ Allgemein = 1 }))
        import(text)
        T.assert.is_true(dest.windows[1].channels.Allgemein)
        T.assert.equal(nil, dest.windows[1].channels.General)
        T.assert.is_true(printed(stub,
            L["%d standard channels could not be added to chat windows on this character."]:format(1)))
    end))

    T.it("skips windows once every slot is taken and never uses a reserved one", ci(function(use, stub)
        local source = use(fakeClient())
        source.Seed(4, "A", { docked = 3 })
        source.Seed(5, "B", { docked = 4 })
        local text = export()
        local dest = use(fakeClient())
        for id = 4, 9 do dest.Seed(id, "Own" .. id, { docked = id }) end
        import(text)
        T.assert.equal("", dest.windows[3].name)
        T.assert.equal("Own9", dest.windows[9].name)
        T.assert.equal("A", dest.windows[10].name)
        T.assert.is_true(printed(stub, L["No free chat window for '%s'"]:format("B")))
    end))

    T.it("clears what a closed window left behind when reusing its slot", ci(function(use)
        local source = use(fakeClient())
        source.Seed(4, "A", { docked = 3, messages = { SAY = true } })
        local text = export()
        local dest = use(fakeClient())
        dest.Seed(4, "Old", { messages = { LOOT = true }, channels = { SecretRaid = true } })
        import(text)
        T.assert.equal("A", dest.windows[4].name)
        T.assert.is_true(dest.windows[4].messages.SAY)
        T.assert.equal(nil, next(dest.windows[4].channels))
        T.assert.equal(nil, dest.windows[4].messages.LOOT)
    end))

    T.it("drops markup and out-of-range values from untrusted profiles", ci(function(use)
        local dest = use(fakeClient())
        local chat = Proto.Chat()
        local w = Proto.ChatWindow()
        w.id, w.name = 9, "|TInterface\\Icon:999|t|cffff0000Evil|r|Hurl:x|hlink|h\n" .. ("\195\169"):rep(60)
        w.fontSize, w.color, w.alpha, w.width, w.height = 5000, 0xFFFFFFF, 900, 5, 5
        w.point, w.x, w.y = "MIDDLE", 1, 1
        w.message, w.channel = { 1, 99 }, { 77 }
        local c = Proto.ChatColor()
        c.type, c.color = "NOT_A_TYPE", 1
        chat.messageGroup, chat.window, chat.color = { "NOT_A_GROUP" }, { w }, { c }
        local msg = Proto.Charactor()
        msg.chat = chat
        MySlot:RecoverData(Proto.Charactor():Parse(msg:Serialize()), { actionOpt = options(false) })

        local new = dest.windows[4]
        T.assert.equal("Evillink" .. ("\195\169"):rep(28), new.name)
        T.assert.equal(0, new.size)
        T.assert.equal(0.25, new.alpha)
        T.assert.equal(0, new.color[1])
        T.assert.equal(nil, new.position)
        T.assert.equal(nil, new.dimensions)
        T.assert.equal(nil, next(new.messages))
        T.assert.equal(nil, next(new.channels))
    end))

    T.it("refuses while chat is restricted, hidden or the player is in combat", ci(function(use, stub)
        local text
        use(fakeClient())
        text = export()
        local dest = use(fakeClient())
        dest.locked = true
        T.assert.equal(nil, MySlot:Import(MySlot:Export(options(false)), { force = true }).chat)
        T.assert.is_true(printed(stub, "Could not read your chat windows"))
        import(text)
        T.assert.is_false(MySlot:ClearChat())
        dest.locked = false
        stub.in_combat = true
        T.assert.is_false(MySlot:ApplyChat(MySlot:Import(text, {}) or Proto.Chat()))
        stub.in_combat = false
        _G.issecretvalue = function(v) return v == "General" end
        local ok, err = pcall(function()
            T.assert.equal(nil, MySlot:GetChat())
            T.assert.is_false(MySlot:ApplyChat(Proto.Chat()))
        end)
        _G.issecretvalue = nil
        T.assert.is_true(ok, err)
        T.assert.equal(0, dest.writes)
    end))

    T.it("is opt-in and ignores profiles without chat", ci(function(use)
        local source = use(fakeClient())
        source.Seed(4, "A", { docked = 3 })
        local text = export()
        T.assert.equal(nil, MySlot:Export(options(nil)) and MySlot:Import(MySlot:Export(options(nil)), { force = true }).chat)
        local dest = use(fakeClient())
        for _, ignore in ipairs({ true, "unset" }) do
            local opt = options(ignore == true or nil)
            MySlot:RecoverData(MySlot:Import(text, {}), { actionOpt = opt })
        end
        T.assert.equal(0, dest.writes)
    end))

    T.it("clear closes extra windows and moves what they showed to the main window", ci(function(use)
        local client = use(fakeClient())
        client.Seed(3, "Voice", { docked = 5 })
        client.Seed(4, "Loot", { docked = 3, messages = { LOOT = true, SAY = true }, channels = { SecretRaid = true } })
        client.Seed(6, "Float", { shown = true, messages = { WHISPER = true } })
        MySlot:Clear("CHAT")
        for _, id in ipairs({ 4, 6 }) do
            T.assert.is_false(client.windows[id].shown)
            T.assert.equal(nil, client.windows[id].docked)
            T.assert.equal(nil, next(client.windows[id].messages))
            T.assert.equal(nil, next(client.windows[id].channels))
        end
        T.assert.equal(5, client.windows[3].docked)
        T.assert.equal(2, client.windows[2].docked)
        local main = client.windows[1]
        T.assert.is_true(main.messages.LOOT and main.messages.WHISPER and main.messages.SAY)
        T.assert.is_true(main.channels.SecretRaid)
    end))

    T.it("backs up, clears and replaces chat through the real import window", ci(function(use, stub)
        local source = use(fakeClient())
        source.Seed(4, "Theirs", { docked = 3 })
        local text = export()
        local dest = use(fakeClient())
        dest.Seed(4, "Mine", { docked = 3, size = 16, messages = { LOOT = true } })

        local ui = MySlot.guiHarness(MySlot)
        local popups = {}
        ui.addon.ShowPopup = function(_, name) popups[#popups + 1] = name end
        MySlot.ShowPopup = ui.addon.ShowPopup
        local ok, err = pcall(function()
            ui.harnessEdit:SetText(text)
            ui.importArrow.scripts.OnClick(ui.importArrow)
            local entries = {}
            for _, item in ipairs(ui.menu.children) do
                if item.text == L["Chat Windows"] then entries[#entries + 1] = item end
            end
            T.assert.equal(2, #entries)
            T.assert.is_true(entries[1].checked())
            T.assert.is_false(entries[2].checked() or false, "CLEAR must be off by default")
            entries[1]:Click()
            entries[2]:Click()
            ui.importButton.scripts.OnClick()
            ui.addon.Dialogs.MYSLOT_MSGBOX.OnAccept()
        end)
        MySlot.ShowPopup = nil
        T.assert.is_true(ok, err)
        T.assert.equal("Theirs", dest.windows[4].name)
        T.assert.equal(nil, dest.windows[5].docked)
        T.assert.equal("MYSLOT_RELOAD_CHAT", popups[#popups])

        MySlot:Clear("CHAT")
        import(ui.MyslotExports.backups[1].value)
        T.assert.equal("Mine", dest.windows[4].name)
        T.assert.equal(16, dest.windows[4].size)
        T.assert.is_true(dest.windows[4].messages.LOOT)
        T.assert.equal(nil, dest.windows[1].messages.LOOT)
        T.assert.equal(nil, dest.windows[5].docked)
    end))

    T.it("only lets unreadable chat stop an import that changes chat, even when forced", ci(function(use, stub)
        local function run(text, client)
            local ui = MySlot.guiHarness(MySlot)
            ui.harnessEdit:SetText(text)
            ui.importArrow.scripts.OnClick(ui.importArrow)
            ui.menu:Find(L["Chat Windows"]):Click()
            ui.menu:Find(L["Force Import"]):Click()
            client.locked = true
            ui.importButton.scripts.OnClick()
            ui.addon.Dialogs.MYSLOT_MSGBOX.OnAccept()
            return #ui.MyslotExports.backups
        end
        local client = use(fakeClient())
        local withChat = export()
        T.assert.equal(0, run(withChat, client))
        T.assert.is_true(printed(stub, L["Backup failed"]))
        stub.action_bars[1] = { type = "spell", index = 1 }
        local bars = options(true)
        bars.ignoreActionBars[1] = false
        client.locked = false
        T.assert.equal(1, run(MySlot:Export(bars), client))
        T.assert.equal(0, client.writes)
    end))

    T.it("reads and serializes the real chat setup without changing it", function()
        if not Host.in_wow then T.skip("in-game only") end
        if not MySlot:IsChatSupported() then T.skip("no chat window API") end
        if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() then
            T.skip("chat is restricted here")
        end
        local chat = MySlot:GetChat()
        T.assert.not_nil(chat)
        local out = Proto.Chat():Parse(chat:Serialize())
        T.assert.equal(#chat.window, #out.window)
        T.assert.equal(#chat.color, #out.color)
        T.assert.is_true(#chat.color > 10, "chat colors are missing")
        T.assert.equal(1, out.window[1].id)
        T.assert.is_true(#out.window[1].message > 0)
    end)
end)
