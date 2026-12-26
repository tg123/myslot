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

-- Every L["phrase"] in the code.
local function used_phrases()
    local phrases = {}
    for _, path in ipairs(SOURCES) do
        local file = assert(io.open(path, "r"))
        for literal in file:read("*a"):gmatch('L%[(".-")%]') do
            phrases[assert(loadstring("return " .. literal))()] = true
        end
        file:close()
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
