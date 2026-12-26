std = "lua51"

unused_args = false
trailing_whitespace = false
max_line_length = false

-- Undefined globals are wowlua-ls's job, it knows the WoW API. It checks the
-- packaged addon (.github/workflows/bigwig.yml), so not tests.
-- Writes stay checked here: wowlua-ls doesn't report overwriting Blizzard's
-- globals, which causes taint.
ignore = { "113" }

exclude_files = {
    "libs/**",
    "protobuf/**",
    "ci/**",
}

globals = {
    "MyslotAccountSettings",
    "MyslotExports",
    "MyslotSettings",
    "SLASH_MYSLOT1",
    "SLASH_MYSLOTTEST1",
    "SlashCmdList",
}

-- gui.lua hands the gamepad back button (SmartNavigation) a close handler.
read_globals = {
    DropDownList1 = {
        other_fields = true,
        fields = { SmartNavigationCloseHandler = { read_only = false } },
    },
}

files = {
    ["locales.lua"] = {
        ignore = { "542" }, -- empty localization stubs
    },
}
