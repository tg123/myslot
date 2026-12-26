local _, MySlot = ...
local T = MySlot.test
local Host = MySlot.host

local LOCALES = { "deDE", "esES", "esMX", "frFR", "itIT", "koKR", "ptBR", "ruRU", "zhCN", "zhTW" }
local SOURCES = { "Myslot.lua", "gui.lua", "keys.lua", "options.lua", "share.lua" }

local function ci(fn)
    return function()
        if Host.in_wow then T.skip("CI-only (reads the source files)") end
        Host.reset()
        fn()
    end
end

local function translations(locale)
    _G.WowStub.locale = locale
    local addon = {}
    local ok, err = pcall(assert(loadfile("locales.lua")), "Myslot", addon)
    _G.WowStub.locale = "enUS"
    assert(ok, err)
    return addon.L
end

-- Comments and strings, so that neither is mistaken for the other.
local TOKENS = {
    "^%-%-%[(=*)%[.-%]%1%]", -- block comment
    "^%-%-[^\n]*",           -- line comment
    "^%[(=*)%[.-%]%1%]",     -- long string
    "^([\"']).-%1",          -- quoted string
}

-- Every L["phrase"] in the code, except in comments.
local function used_phrases()
    local phrases = {}
    for _, path in ipairs(SOURCES) do
        local file = assert(io.open(path, "r"))
        local source = file:read("*a")
        file:close()
        -- Hide escaped quotes, which don't end a string. The length stays the same.
        local masked = source:gsub("\\[\\\"']", "..")
        local first = masked:find("[-%[\"']")
        while first do
            local last = first
            for _, token in ipairs(TOKENS) do
                local _, stop = masked:find(token, first)
                if stop then last = stop break end
            end
            if source:sub(first - 2, first) == 'L["' and source:sub(last, last + 1) == '"]' then
                phrases[assert(loadstring("return " .. source:sub(first, last)))()] = true
            end
            first = masked:find("[-%[\"']", last + 1)
        end
    end
    return phrases
end

local function placeholders(text)
    local found = {}
    for spec in text:gsub("%%%%", ""):gmatch("%%[%d%.]*%a") do found[#found + 1] = spec end
    return table.concat(found, " ")
end

T.describe("locales", function()
    for _, locale in ipairs(LOCALES) do
        T.it(locale .. " matches the phrases in the code", ci(function()
            local L, used = translations(locale), used_phrases()
            local problems, untranslated = {}, {}
            for phrase, text in pairs(L) do
                if not used[phrase] then
                    problems[#problems + 1] = "not used in the code: " .. phrase
                elseif placeholders(phrase) ~= placeholders(text) then
                    problems[#problems + 1] = "different placeholders: " .. phrase
                end
            end
            for phrase in pairs(used) do
                if rawget(L, phrase) == nil then untranslated[#untranslated + 1] = phrase end
            end
            T.assert.not_nil(next(L), "no translations for " .. locale)
            table.sort(untranslated)
            for _, phrase in ipairs(untranslated) do T.log("untranslated: " .. phrase) end
            table.sort(problems)
            T.assert.equal("", table.concat(problems, "\n"))
        end))
    end
end)
