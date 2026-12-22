--[[
	MySlot (3.3.5a) - based on the confirmed-working "Myslot3.3.5a" core
	(GetActionInfo / GetBinding / SetBinding / loadstring+HumBase64, no
	protobuf, no C_KeyBindings branching - this server only understands the
	plain classic API).

	Added on top of that proven core:
	  - Minimap icon (LibDataBroker + LibDBIcon) to open/close the panel.
	  - Three checkboxes (Action Bars / Macros / Key Bindings) that control
	    which categories get included when exporting AND which categories
	    get applied when importing.
--]]

-- SavedVariables are loaded by the client AFTER this file runs and right
-- before ADDON_LOADED, replacing whatever table this file created. Defaults
-- therefore have to be (re)applied in MySlot_InitDB(), called on
-- ADDON_LOADED - otherwise an older saved table without "profiles" (seen on
-- real accounts) leaves MySlotDB.profiles == nil and the profile UI breaks.
MySlotDB = MySlotDB or {}

function MySlot_InitDB()
	if type(MySlotDB) ~= "table" then
		MySlotDB = {}
	end
	if type(MySlotDB.opt) ~= "table" then
		MySlotDB.opt = {}
	end
	for _, k in ipairs({ "action", "macro", "binding" }) do
		if MySlotDB.opt[k] == nil then
			MySlotDB.opt[k] = true
		end
	end
	if type(MySlotDB.minimap) ~= "table" then
		MySlotDB.minimap = { hide = false }
	end
	if type(MySlotDB.profiles) ~= "table" then
		MySlotDB.profiles = {}
	end
	return MySlotDB
end
MySlot_InitDB()

-- Use the client's real macro-slot constants instead of hardcoding 36/18 -
-- these are the standard Blizzard globals (defined in FrameXML's macro
-- frame code), but some modified 3.3.5a clients/servers have been seen to
-- expose partial/altered core tables (see the C_KeyBindings issue), so
-- reading them live here is safer than assuming stock values.
local MYSLOT_MAX_ACCOUNT_MACROS = MAX_ACCOUNT_MACROS or 36
local MYSLOT_MAX_CHARACTER_MACROS = MAX_CHARACTER_MACROS or 18
local MYSLOT_MAX_MACROS = MYSLOT_MAX_ACCOUNT_MACROS + MYSLOT_MAX_CHARACTER_MACROS

local MySlot_Profile = {}
local MySlot_SelectedProfile = nil
local MacroIcon = {}

for i = 1, GetNumMacroIcons() do
	MacroIcon[(GetMacroIconInfo(i))] = i
end

local map_String = {
	["spell"] = "S",
	["macro"] = "M",
	["item"] = "I",
	["companion"] = "C",
	["equipmentset"] = "E",
}

-- bookType is GetActionInfo's 3rd return ("spell" or "pet"). Pet abilities
-- dragged onto the main bars (Hunter, Warlock, DK ghoul) live in the PET
-- spell book; reading them from the player book returned the wrong spell or
-- nil, and nil crashed the whole export ("attempt to concatenate").
local function getSpellString(arg1, bookType)
	if not arg1 or arg1 == 0 then
		return nil
	end
	local a, b = GetSpellName(arg1, bookType or BOOKTYPE_SPELL)
	if not a then
		return nil
	end
	if b and b ~= "" then
		return a .. "(" .. b .. ")"
	else
		return a
	end
end

local companionitem = [[{["b"]=%q,["c"]=%d,["d"]=%d}]]
local function getCompanionString(arg0, arg1)
	-- arg1 is this character's companion index; another character's list is
	-- ordered differently, so also store the spellID ("d") and match on it.
	local spellID = 0
	if GetCompanionInfo then
		local _, _, sid = GetCompanionInfo(arg0, arg1)
		spellID = tonumber(sid) or 0
	end
	return string.format(companionitem, tostring(arg0), arg1, spellID)
end

local function myPickupCompanion(arg1)
	if type(arg1) ~= "table" then
		return
	end
	local ctype, index, spellID = arg1["b"], arg1["c"], arg1["d"]
	if spellID and spellID ~= 0 and GetNumCompanions and GetCompanionInfo then
		for i = 1, (GetNumCompanions(ctype) or 0) do
			local _, _, sid = GetCompanionInfo(ctype, i)
			if sid == spellID then
				PickupCompanion(ctype, i)
				return
			end
		end
		return -- this character doesn't own it
	end
	PickupCompanion(ctype, index)
end

-- Pet spells are stored by name and looked up in the current pet's book.
local function myPickupPetSpell(spellString)
	if type(spellString) ~= "string" or not HasPetSpells then
		return
	end
	local num = HasPetSpells()
	for i = 1, (num or 0) do
		local name, rank = GetSpellName(i, BOOKTYPE_PET)
		if name and (name == spellString or (rank and rank ~= "" and (name .. "(" .. rank .. ")") == spellString)) then
			PickupSpell(i, BOOKTYPE_PET)
			return
		end
	end
end

local macroitem = [[{["b"]=%s,["c"]=%d,["d"]=%s,["e"]=%s,}]]

local function getMacroString(arg1)
	local name, iconTexture, body, perchar, l = GetMacroInfo(arg1)
	if name and body then
		local iconx = MacroIcon[iconTexture] or 1
		if string.find(body, "#show") == 1 then
			iconx = 1
		end
		-- IMPORTANT: use %q (Lua's own string-escaping) instead of manually
		-- wrapping the body in [[ ]]. A macro body containing the literal
		-- sequence "]]" anywhere (fairly common - conditionals, comments,
		-- multi-line macros) breaks a hand-rolled [[ ]] long-string: it
		-- either fails to reload at all ("String contains errors!") or
		-- silently truncates the body, leaving a macro slot that references
		-- broken/incomplete macro data - which shows up in-game as a
		-- placed-but-missing macro (question mark icon). %q escapes any
		-- content safely, with no such edge case.
		return string.format(macroitem, string.format("%q", name), iconx, string.format("%q", body), tonumber(arg1) > MYSLOT_MAX_ACCOUNT_MACROS and "1" or "nil")
	end
	return nil
end

local function findMacro(arg1)
	-- Match by NAME (a macro's real identity), not by body text. Matching
	-- by body used to mean any edit to a macro's contents between an
	-- export and the next import made it unrecognizable, so re-importing
	-- created a duplicate instead of updating the existing macro - which
	-- eventually exhausts the 36/18 macro slots ("not enough macro
	-- space!") even though the macro already existed.
	-- Also restrict the match to the same bank (account-wide vs
	-- per-character) the export recorded, so a same-named macro in the
	-- wrong bank isn't edited by mistake.
	local wantPerChar = arg1["e"] and true or false
	for i = 1, MYSLOT_MAX_MACROS do
		local name = GetMacroInfo(i)
		if name and name == arg1["b"] and (i > MYSLOT_MAX_ACCOUNT_MACROS) == wantPerChar then
			local idx = EditMacro(i, arg1["b"], arg1["c"], (arg1["d"]), arg1["e"])
			if type(idx) == "number" and idx > 0 then
				return idx
			end
			-- EditMacro re-sorts by name; find it again instead of
			-- returning nil (nil used to create a duplicate macro).
			for j = 1, MYSLOT_MAX_MACROS do
				if GetMacroInfo(j) == arg1["b"] and (j > MYSLOT_MAX_ACCOUNT_MACROS) == wantPerChar then
					return j
				end
			end
			return i
		end
	end
	return nil
end

local function myCreateMacro(arg1)
	local g, l = GetNumMacros()
	if ((arg1["e"] and l == MYSLOT_MAX_CHARACTER_MACROS) or (arg1["e"] == nil and g == MYSLOT_MAX_ACCOUNT_MACROS)) then
		MySlot_Print("Macro [" .. arg1["b"] .. " ] couldn't be imported - not enough macro space!")
		return nil
	end
	return CreateMacro(arg1["b"], arg1["c"], (arg1["d"]), arg1["e"], 1)
end

local function myGetMacroId(arg1)
	if type(arg1) == "table" then
		return findMacro(arg1) or myCreateMacro(arg1)
	end
	return arg1
end

local function myGetActionInfo(i)
	local arg0, arg1, arg2, arg3 = GetActionInfo(i)

	if map_String[arg0 or "x"] then
		if (arg0 == "spell") then
			local spell = getSpellString(arg1, arg2)
			if not spell then
				return nil
			end
			if arg2 == BOOKTYPE_PET then
				return "\"P\"", string.format("%q", spell)
			end
			return "\"S\"", string.format("%q", spell)
		end

		if (arg0 == "equipmentset") then
			if not arg1 or arg1 == "" then
				return nil
			end
			return "\"E\"", string.format("%q", tostring(arg1))
		end

		if (arg0 == "macro") then
			local macroData = getMacroString(arg1)
			if not macroData then
				-- GetMacroInfo failed for this macro (rare, but silently
				-- exporting broken data is worse than skipping the slot).
				return nil
			end
			return "\"M\"", macroData
		end

		if (arg0 == "companion") then
			return "\"C\"", getCompanionString(arg2, arg1)
		end

		return "\"I\"", string.format("%q", tostring(arg1))
	end

	return nil
end

local function isChange(i)
	local arg0, arg1 = myGetActionInfo(i)

	if MySlot_Profile[i] == nil then
		return arg0 ~= nil
	end

	if MySlot_Profile[i]["a"] ~= arg0 then
		return 1
	end

	if MySlot_Profile[i]["b"] ~= arg1 then
		return 1
	end

	return nil
end

local keyitem = [[[%s]=%s,]]

local function myGetKeyBinding()
	local t = {}
	for i = 1, GetNumBindings() do
		local command, key1, key2 = GetBinding(i)
		if command then
			if key1 then
				t[#t + 1] = string.format(keyitem, string.format("%q", key1), string.format("%q", command))
			end
			if key2 then
				t[#t + 1] = string.format(keyitem, string.format("%q", key2), string.format("%q", command))
			end
		end
	end

	return table.concat(t)
end

-- {{{ Category filters (this is the feature the user asked us to add)
-- "action"  = spell/item/companion slots (ability positions on the bars)
-- "macro"   = macro slots
-- "binding" = key bindings (index 999 in the profile table)
local function categoryOf(slotType)
	if slotType == "M" then
		return "macro"
	elseif slotType then
		return "action"
	end
	return nil
end

-- Which categories a profile actually contains. New exports record it in
-- [998]; for older exports it is inferred from the entries. Without this, a
-- profile exported with "Macros" unchecked would WIPE every macro from the
-- bars on import (missing slot == "empty slot").
local function includedCategories(profile)
	if type(profile[998]) == "table" then
		return profile[998]
	end
	local inc = { binding = type(profile[999]) == "table" }
	for i = 1, 120 do
		local e = profile[i]
		if type(e) == "table" and e.a then
			inc[categoryOf(e.a)] = true
		end
	end
	return inc
end

local function currentCategory(i)
	local t = GetActionInfo(i)
	if t == "macro" then
		return "macro"
	elseif t then
		return "action"
	end
	return nil
end

-- "@ Class:Mage" / "@ Name:Fujian" header lines of an export string
function MySlot_ParseHeader(s)
	if type(s) ~= "string" then
		return nil, nil
	end
	return s:match("@ Class:([^\r\n]*)"), s:match("@ Name:([^\r\n]*)")
end
-- }}}

StaticPopupDialogs["MYSLOT_MSGBOX"] = {
	text = "Import template?",
	button1 = "Yes",
	button2 = "No",
	timeout = 0,
	whileDead = 1,
	hideOnEscape = 1,
	multiple = 1,
	OnAccept = function()
		if InCombatLockdown() then
			MySlot_Print("Leave combat first!")
			return
		end

		local changed = {}
		local included = includedCategories(MySlot_Profile)
		local missing = 0

		for i = 1, 120 do
			if isChange(i) then
				tinsert(changed, i)
			end
		end

		ClearCursor()
		for _, iv in pairs(changed) do
			local entry = MySlot_Profile[iv]
			if type(entry) ~= "table" then
				entry = nil
			end
			local cat = entry and categoryOf(entry.a) or currentCategory(iv)

			if cat and MySlotDB.opt[cat] and included[cat] then
				if entry == nil then
					-- slot is empty in the profile: clear it
					PickupAction(iv)
					ClearCursor()
				else
					if entry.a == "S" then
						PickupSpell(entry.b)
					elseif entry.a == "P" then
						myPickupPetSpell(entry.b)
					elseif entry.a == "I" then
						PickupItem(entry.b)
					elseif entry.a == "M" then
						local id = myGetMacroId(entry.b)
						if id then
							PickupMacro(id)
						end
					elseif entry.a == "C" then
						myPickupCompanion(entry.b)
					elseif entry.a == "E" then
						if PickupEquipmentSetByName then
							PickupEquipmentSetByName(entry.b)
						end
					end

					if GetCursorInfo() then
						PlaceAction(iv)
					else
						-- spell/item/mount unknown to this character (e.g. a
						-- profile from another class): leave the slot alone
						missing = missing + 1
					end
					ClearCursor()
				end
			end
		end

		if MySlotDB.opt.binding and MySlot_Profile[999] then
			for k, v in pairs(MySlot_Profile[999]) do
				SetBinding(k, v)
			end
			SaveBindings(GetCurrentBindingSet and GetCurrentBindingSet() or 2)
		end

		if missing > 0 then
			MySlot_Print("Template applied. " .. missing .. " slot(s) skipped: spell/item/mount/set not available on this character.")
		else
			MySlot_Print("Template applied.")
		end
	end,
}

local slotitem = [[[%d]={["a"]=%s,["b"]=%s,},]]

function MySlot_Export()
	local s = ""
	local t = {}

	for i = 1, 120 do
		local arg0, arg1 = myGetActionInfo(i)
		if arg0 then
			-- arg0 is a quoted string like "\"S\"" - strip quotes to check category
			local plain = arg0:gsub('"', '')
			if MySlotDB.opt[categoryOf(plain)] then
				t[#t + 1] = string.format(slotitem, i, arg0, arg1)
			end
		end
	end

	if MySlotDB.opt.binding then
		t[#t + 1] = "[999]={" .. myGetKeyBinding() .. "},"
	end

	-- record which categories this export contains (see includedCategories)
	t[#t + 1] = string.format("[998]={action=%s,macro=%s,binding=%s},",
		tostring(MySlotDB.opt.action and true or false),
		tostring(MySlotDB.opt.macro and true or false),
		tostring(MySlotDB.opt.binding and true or false))

	s = "@ --------------------\n" .. s
	s = "@ Author: yongii\n" .. s
	s = "@ \n" .. s
	s = "@ Level:" .. UnitLevel("player") .. "\n" .. s
	s = "@ Class:" .. UnitClass("player") .. "\n" .. s
	s = "@ Name:" .. UnitName("player") .. "\n" .. s
	if GetTalentTabInfo then
		s = "@ Spec:" .. (select(3, GetTalentTabInfo(1)) or 0) .. "/" .. (select(3, GetTalentTabInfo(2)) or 0) .. "/" .. (select(3, GetTalentTabInfo(3)) or 0) .. "\n" .. s
	end
	s = "@ Myslot Exportdate: " .. date() .. "\n" .. s

	s = s .. HumBase64.enc(table.concat(t))

	MYSLOT_ReportFrame_EditBox:SetText(s)
	MYSLOT_ReportFrame_EditBox:HighlightText()
end

-- Decode an export string into a profile table. The payload is run as
-- Lua, so it is executed in an EMPTY environment (no access to any game
-- function) and under pcall: a pasted string can only produce data.
function MySlot_Decode(text)
	local s = text or ""
	s = string.gsub(s, "\r", "")
	s = string.gsub(s, "(@[^\n]*\n)", "")
	s = string.gsub(s, "%s", "")
	if s == "" then
		return nil, "empty"
	end

	local ok, decoded = pcall(HumBase64.dec, s)
	if not ok or type(decoded) ~= "string" or decoded == "" then
		return nil, "bad encoding"
	end

	local f = loadstring("return {" .. decoded .. "}")
	if not f then
		return nil, "bad data"
	end
	setfenv(f, {})
	local ok2, profile = pcall(f)
	if not ok2 or type(profile) ~= "table" then
		return nil, "bad data"
	end
	return profile
end

function MySlot_Import()
	if InCombatLockdown() then
		MySlot_Print("Leave combat first!")
		return
	end

	local profile, err = MySlot_Decode(MYSLOT_ReportFrame_EditBox:GetText())
	if not profile then
		MySlot_Print("String contains errors! (" .. tostring(err) .. ")")
		return
	end

	MySlot_Profile = profile
	local inc = includedCategories(profile)
	if not inc.action and not inc.macro then
		MySlot_Print("|cffff8000Note:|r this profile contains no action bar slots (it was saved with Action Bars/Macros unchecked).")
	end
	local pClass = MySlot_ParseHeader(MYSLOT_ReportFrame_EditBox:GetText())
	local myClass = UnitClass("player")
	if pClass and myClass and pClass ~= myClass then
		MySlot_Print("Warning: this profile was exported from a " .. pClass .. ", you are a " .. myClass .. ". Spells you don't know will be skipped.")
	end
	StaticPopup_Show("MYSLOT_MSGBOX")
end

function MySlot_Print(msg)
	DEFAULT_CHAT_FRAME:AddMessage("|CFFFF0000<|r|CFFFFD100MySlot|r|CFFFF0000>|r" .. (msg or ""))
end

function MySlot_Clearall()
	for i = 1, 120 do
		PickupAction(i)
		ClearCursor()
	end
end

-- {{{ Saved profiles (account-wide - persist across every character)
-- MySlotDB.profiles is part of the account-wide "MySlotDB" SavedVariables
-- table, so profiles saved on one character show up on every character on
-- this account, exactly as asked.
-- The three checkboxes are account-wide and remembered. A profile saved
-- while one is unchecked silently lacks that category (seen on real data:
-- "Brujo" and "Tank dps" contain 0 action bar slots), so say so.
function MySlot_WarnExcluded(profileName)
	local off = {}
	if not MySlotDB.opt.action then off[#off + 1] = "Action Bars" end
	if not MySlotDB.opt.macro then off[#off + 1] = "Macros" end
	if not MySlotDB.opt.binding then off[#off + 1] = "Key Bindings" end
	if #off > 0 then
		MySlot_Print("|cffff8000Note:|r '" .. profileName .. "' was saved WITHOUT: " .. table.concat(off, ", ") .. " (unchecked boxes).")
	end
end

StaticPopupDialogs["MYSLOT_PROFILE_SAVE"] = {
	text = "Save current export as profile named:",
	button1 = "Save",
	button2 = "Cancel",
	hasEditBox = true,
	timeout = 0,
	whileDead = 1,
	hideOnEscape = 1,
	OnShow = function(self)
		self.editBox:SetText(MySlot_SelectedProfile or "")
		self.editBox:HighlightText()
		self.editBox:SetFocus()
	end,
	OnAccept = function(self)
		local name = self.editBox:GetText()
		if name and name ~= "" then
			-- Export fresh (respecting the current Action Bars/Macros/Key
			-- Bindings checkboxes) so the saved profile matches what's
			-- currently on the bars, not stale text from earlier.
			MySlot_Export()
			MySlotDB.profiles[name] = MYSLOT_ReportFrame_EditBox:GetText()
			MySlot_SelectedProfile = name
			MySlot_RefreshProfileDropdown()
			MySlot_Print("Profile '" .. name .. "' saved.")
			MySlot_WarnExcluded(name)
		end
	end,
	EditBoxOnEnterPressed = function(self)
		self:GetParent().button1:Click()
	end,
}

StaticPopupDialogs["MYSLOT_PROFILE_RENAME"] = {
	text = "Rename profile '%s' to:",
	button1 = "Rename",
	button2 = "Cancel",
	hasEditBox = true,
	timeout = 0,
	whileDead = 1,
	hideOnEscape = 1,
	OnShow = function(self)
		self.editBox:SetText(MySlot_SelectedProfile or "")
		self.editBox:HighlightText()
		self.editBox:SetFocus()
	end,
	OnAccept = function(self)
		local newName = self.editBox:GetText()
		local oldName = MySlot_SelectedProfile
		if newName and newName ~= "" and oldName and MySlotDB.profiles[oldName] then
			MySlotDB.profiles[newName] = MySlotDB.profiles[oldName]
			MySlotDB.profiles[oldName] = nil
			MySlot_SelectedProfile = newName
			MySlot_RefreshProfileDropdown()
			MySlot_Print("Profile renamed to '" .. newName .. "'.")
		end
	end,
	EditBoxOnEnterPressed = function(self)
		self:GetParent().button1:Click()
	end,
}

StaticPopupDialogs["MYSLOT_PROFILE_DELETE"] = {
	text = "Delete profile '%s'? This cannot be undone.",
	button1 = "Delete",
	button2 = "Cancel",
	timeout = 0,
	whileDead = 1,
	hideOnEscape = 1,
	OnAccept = function()
		if MySlot_SelectedProfile and MySlotDB.profiles[MySlot_SelectedProfile] then
			MySlot_Print("Profile '" .. MySlot_SelectedProfile .. "' deleted.")
			MySlotDB.profiles[MySlot_SelectedProfile] = nil
			MySlot_SelectedProfile = nil
			MySlot_RefreshProfileDropdown()
		end
	end,
}

function MySlot_RefreshProfileDropdown()
	if MySlotProfileDropDown and UIDropDownMenu_SetText then
		UIDropDownMenu_SetText(MySlotProfileDropDown, MySlot_SelectedProfile or "Select profile")
	end
end

-- NOTE: on 3.3.5a UIDropDownMenu calls this as initFunction(level, menuList),
-- not (self, level); UIDropDownMenu_AddButton(info, nil) defaults to level 1.
local function ProfileDropDown_Initialize(self, level)
	MySlot_InitDB()
	local names = {}
	for name in pairs(MySlotDB.profiles) do
		names[#names + 1] = name
	end
	table.sort(names)

	for _, name in ipairs(names) do
		local info = UIDropDownMenu_CreateInfo()
		local pClass, pName = MySlot_ParseHeader(MySlotDB.profiles[name])
		info.text = name
		if pClass or pName then
			info.text = name .. " |cff999999(" .. (pClass or "?") .. " - " .. (pName or "?") .. ")|r"
		end
		info.value = name
		info.checked = (MySlot_SelectedProfile == name)
		info.func = function()
			MySlot_SelectedProfile = name
			MYSLOT_ReportFrame_EditBox:SetText(MySlotDB.profiles[name] or "")
			MySlot_RefreshProfileDropdown()
			CloseDropDownMenus()
		end
		UIDropDownMenu_AddButton(info, level)
	end

	if #names == 0 then
		local info = UIDropDownMenu_CreateInfo()
		info.text = "(no saved profiles)"
		info.disabled = true
		info.notCheckable = true
		UIDropDownMenu_AddButton(info, level)
	end
end

local function BuildProfileUI(parent)
	local dd = CreateFrame("Frame", "MySlotProfileDropDown", parent, "UIDropDownMenuTemplate")
	dd:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", -8, 75)
	UIDropDownMenu_SetWidth(dd, 130)
	UIDropDownMenu_Initialize(dd, ProfileDropDown_Initialize)
	MySlot_RefreshProfileDropdown()

	local function smallButton(label, xOffset, onClick)
		local b = CreateFrame("Button", nil, parent, "GameMenuButtonTemplate")
		b:SetWidth(65)
		b:SetHeight(22)
		b:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", xOffset, 78)
		b:SetText(label)
		b:SetScript("OnClick", onClick)
		return b
	end

	-- "New" always prompts for a name and adds a fresh profile.
	smallButton("New", 165, function()
		MySlot_SelectedProfile = nil
		StaticPopup_Show("MYSLOT_PROFILE_SAVE")
	end)

	-- "Save" overwrites the currently selected profile in place, without
	-- asking for a name again - falls back to the "New" prompt if nothing
	-- is selected yet.
	smallButton("Save", 235, function()
		if MySlot_SelectedProfile and MySlotDB.profiles[MySlot_SelectedProfile] then
			MySlot_Export()
			MySlotDB.profiles[MySlot_SelectedProfile] = MYSLOT_ReportFrame_EditBox:GetText()
			MySlot_Print("Profile '" .. MySlot_SelectedProfile .. "' saved.")
			MySlot_WarnExcluded(MySlot_SelectedProfile)
		else
			StaticPopup_Show("MYSLOT_PROFILE_SAVE")
		end
	end)

	smallButton("Rename", 305, function()
		if MySlot_SelectedProfile then
			StaticPopup_Show("MYSLOT_PROFILE_RENAME", MySlot_SelectedProfile)
		else
			MySlot_Print("Select a profile first.")
		end
	end)

	smallButton("Delete", 375, function()
		if MySlot_SelectedProfile then
			StaticPopup_Show("MYSLOT_PROFILE_DELETE", MySlot_SelectedProfile)
		else
			MySlot_Print("Select a profile first.")
		end
	end)
end
-- }}}

-- {{{ Category checkboxes (Action Bars / Macros / Key Bindings)
-- Built with CreateFrame (not XML) so we can wire behavior up directly and
-- keep the proven XML frame from the working addon untouched.
local function CreateCategoryCheckbox(parent, label, key, xOffset)
	local cb = CreateFrame("CheckButton", "MYSLOT_Opt_" .. key, parent, "UICheckButtonTemplate")
	cb:SetWidth(24)
	cb:SetHeight(24)
	cb:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", xOffset, 45)
	cb:SetChecked(MySlotDB.opt[key])
	cb:SetScript("OnClick", function(self)
		MySlotDB.opt[key] = self:GetChecked() and true or false
	end)

	local text = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	text:SetPoint("LEFT", cb, "RIGHT", 2, 1)
	text:SetText(label)

	return cb
end

local checkboxesBuilt = false
local function BuildCheckboxesOnce()
	if checkboxesBuilt then
		return
	end
	if not MYSLOT_ReportFrame then
		return
	end

	-- IMPORTANT: don't mark this "done" until it actually succeeds. WoW
	-- suppresses Lua errors from the chat frame by default (scriptErrors
	-- CVar is off), so if anything below throws, it used to fail silently
	-- AND permanently - checkboxesBuilt was set to true up front, so the
	-- panel would be stuck half-built (e.g. checkboxes present but the
	-- profile New/Save/Rename/Delete buttons missing) for the rest of the
	-- session, with zero feedback. Wrapping in pcall + printing the error
	-- makes failures visible, and not pre-flagging lets it retry on the
	-- next ADDON_LOADED/PLAYER_LOGIN firing instead of getting stuck.
	local ok, err = pcall(function()
		MySlot_InitDB()
		-- each piece only once, so a retry never stacks duplicate widgets
		if not _G["MYSLOT_Opt_action"] then
			CreateCategoryCheckbox(MYSLOT_ReportFrame, "Action Bars", "action", 20)
		end
		if not _G["MYSLOT_Opt_macro"] then
			CreateCategoryCheckbox(MYSLOT_ReportFrame, "Macros", "macro", 200)
		end
		if not _G["MYSLOT_Opt_binding"] then
			CreateCategoryCheckbox(MYSLOT_ReportFrame, "Key Bindings", "binding", 350)
		end

		if not _G["MySlotProfileDropDown"] then
			BuildProfileUI(MYSLOT_ReportFrame)
		end

		-- {{{ UI niceties ported from the richer (retail) Myslot gui.lua
		-- Only the parts that are pure UI and have no 3.3.5a equivalent problem:
		-- draggable panel, close with Escape. (Left out: Settings.OpenToCategory,
		-- the modern Menu/MenuUtil dropdown system, Cooldown Manager, C_UI.Reload -
		-- none of those exist on this client.)
		MYSLOT_ReportFrame:RegisterForDrag("LeftButton")
		MYSLOT_ReportFrame:SetScript("OnDragStart", MYSLOT_ReportFrame.StartMoving)
		MYSLOT_ReportFrame:SetScript("OnDragStop", MYSLOT_ReportFrame.StopMovingOrSizing)

		UISpecialFrames = UISpecialFrames or {}
		local listed = false
		for _, n in ipairs(UISpecialFrames) do
			if n == "MYSLOT_ReportFrame" then
				listed = true
			end
		end
		if not listed then
			tinsert(UISpecialFrames, "MYSLOT_ReportFrame")
		end
		-- }}}
	end)

	if ok then
		checkboxesBuilt = true
	else
		MySlot_Print("UI build failed, will retry: " .. tostring(err))
	end
end
-- }}}

-- {{{ Minimap icon (LibDataBroker + LibDBIcon)
local ldb = LibStub and LibStub:GetLibrary("LibDataBroker-1.1", true)
local ldbicon = LibStub and LibStub:GetLibrary("LibDBIcon-1.0", true)
local dataobj

if ldb then
	dataobj = ldb:NewDataObject("MySlot", {
		type = "launcher",
		text = "MySlot",
		icon = "Interface\\AddOns\\MySlot\\Myslot",
		OnClick = function(self, button)
			if MYSLOT_ReportFrame:IsShown() then
				MYSLOT_ReportFrame:Hide()
			else
				MYSLOT_ReportFrame:Show()
			end
		end,
		OnTooltipShow = function(tooltip)
			tooltip:AddLine("MySlot")
			tooltip:AddLine("|cffeda55fClick|r to open/close the panel")
		end,
	})

end

-- Must run after SavedVariables are loaded (ADDON_LOADED): registering at
-- file load handed LibDBIcon a throwaway table, so the icon position/hide
-- state was never persisted.
local iconRegistered = false
local function RegisterMinimapIcon()
	if iconRegistered or not (ldbicon and dataobj) then
		return
	end
	iconRegistered = true
	ldbicon:Register("MySlot", dataobj, MySlotDB.minimap)
end
-- }}}

local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function(self, event, addon)
	if event == "ADDON_LOADED" and string.lower(addon or "") ~= "myslot" then
		return
	end
	MySlot_InitDB()
	RegisterMinimapIcon()
	BuildCheckboxesOnce()
end)

SlashCmdList["MYSLOT"] = function()
	MYSLOT_ReportFrame:Show()
end
SLASH_MYSLOT1 = "/myslot"
SLASH_MYSLOT2 = "/Myslot"
