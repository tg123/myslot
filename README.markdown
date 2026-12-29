# Myslot

**Copy your whole UI setup to any character — action bars, macros and keybinds — with one text string.**

[![CurseForge](https://img.shields.io/badge/CurseForge-Myslot-F16436?logo=curseforge&logoColor=white)](https://www.curseforge.com/wow/addons/myslot)
[![Wago](https://img.shields.io/badge/Wago-Myslot-7B3FE4)](https://addons.wago.io/addons/myslot)
[![Test](https://github.com/tg123/myslot/actions/workflows/test.yml/badge.svg)](https://github.com/tg123/myslot/actions/workflows/test.yml)

Setting up a new alt, moving to a new account, or rebuilding after a UI reset?
Myslot exports your setup as a short, copy‑paste friendly text.
Paste it on any character — even a different class — and click **Import**.

Browse and share profiles at **<https://myslot.net>**.

## Features

- **Action bars** — every bar, including the main action bar pages, stance bars and the Skyriding bar
- **Macros** — both account‑wide and character‑specific
- **Key bindings** — every key bound to an action, including gamepad buttons
- **CVars** *(opt-in on import)* — transfer your game settings such as auto-loot, casting, camera, nameplates, raid frames and combat text; graphics, sound and hardware settings have their own option
- **Chat windows** *(opt-in on import)* — chat tabs and windows with their size, look, message types and channels, plus chat colors
- **Edit Mode layout** *(opt-in on import)* — your active layout is imported as a character layout named "Myslot" (your own layouts are kept) and made active once you reload
- **Click Cast Bindings** *(Retail)*
- **Cooldown Manager layouts** *(Retail)* — imported as a "Myslot" layout for each of your specs (your own layouts are kept) and made active once you reload, which Myslot offers to do right away; or click **Apply now** in chat to load your current spec's layout without reloading through Blizzard's Import Layout dialog
- **Talents** *(Retail, WoW Forever)* — imported as the talent loadout "Myslot" (your own loadouts are kept), ready to apply in the talent window; on WoW Forever, view the profile's talents in the talent window
- **Cross‑class & cross‑account** — spells, items, mounts and pets you don't have are skipped with a clear message; unowned mounts can fall back to a random mount
- **Saved profiles** — keep up to 100 exports in game, sort by name / date / class and filter to your class
- **Automatic backup** — your current setup is saved before every import, so you can always roll back
- **Share profiles via clickable chat links** — link a saved profile in guild, party, raid or whisper chat; other Myslot users click it to get a copy
- **Choose what to import or clear** — pick exactly which bars, macros and bindings to apply; key bindings can be limited to keyboard or gamepad keys
- **Default ignore options** — set what is ignored by default during import and export in the Myslot options panel; shared by all your characters, or per character with **Character-specific defaults**
- **Fast & safe** — asynchronous import with a progress bar, blocked during combat, CRC‑checked text
- **Minimap button** and `/myslot` slash command

### Supported game versions

Retail (The War Within / Midnight), Classic Era & Anniversary, Burning Crusade, Wrath, Cataclysm, Mists of Pandaria, Titan and WoW Forever.
Options that a game version doesn't support are hidden automatically.

## Usage

### Export

1. Type `/myslot` (or click the minimap button) to open Myslot
1. Click **Export**
1. Copy the text and save it anywhere — a text file, Discord, email, or [myslot.net](https://myslot.net)

Everything is exported by default. To leave something out, such as your graphics settings or character name, open the
arrow menu beside **Export** and check it under **IGNORE**, or check it in the default IGNORE menu for export in the
Myslot options panel to leave it out every time. CVars, chat windows or an Edit Mode layout that can't be read are left
out with a message. If everything selected is empty or at its default, there is nothing to share and no text is made.
After each export, a chat message lists the ignored categories.

### Import

1. Type `/myslot` to open Myslot
1. Paste the exported text into the text box (or pick a saved profile)
1. Choose what to import, then click **Import**

Importing a profile exported with talents other than the ones you are using asks for confirmation first —
a profile's action bars rarely fit another build.

### Talents *(Retail, WoW Forever)*

Importing a profile for your current specialization also saves its talents as the talent loadout `Myslot`, replacing the
previous one, unless you already use them. Open the talent window, pick `Myslot` in the loadout list and click
**Apply Changes** to switch to it. To leave the talents out, open the arrow menu beside **Import** and check **Talents**
under **IGNORE**. Importing a profile that only has talents changes nothing else, not even your action bars.

You can also look at the talents without importing the profile:

- The profile's talent loadout string is shown in the **Talents** box under the text box —
  click it to select the string and copy it with Ctrl+C, e.g. for the talent window's **Import**.
- When the profile's talents differ from yours, click **Apply talents** to save just them as the `Myslot` loadout.
- Close the talent window before you import or click **Apply talents**.
- Talents are compared by what they select, so a string of the same build made elsewhere
  (e.g. a talent calculator site) still shows **Talents match**.
- A profile saved before a talent tree change (a patch or hotfix) shows **Talents out of date**;
  it can still be loaded, but check it carefully since talents may have moved.
- The profile must be for your current specialization, and talents can't be changed in combat.

Myslot never opens or drives the talent window itself: Blizzard's UI treats anything an addon makes it
do as untrusted, which later breaks the action bars in combat.

Import, export and clearing action bars, macros or key bindings are also refused in combat,
and an import stops if you enter combat while it is running.

On WoW Forever the talent window can't import talents. Click **View talents** beside the **Talents** box, then the
link it prints in chat, to see the profile's talents in the talent window. Your own talents don't change.

Talent loadout strings only exist since Dragonflight, so none of this is shown on Classic versions.

### CVars

CVars are exported by default but ignored on import. To import them, open the arrow menu beside **Import** and uncheck
under **IGNORE**:

- **CVars** — gameplay and interface settings
- **CVars (graphics, sound, hardware)** — settings that suit one computer, such as quality, resolution,
  volume and mouse speed; best imported only from your own profiles

To import them every time, uncheck them in the default IGNORE menu for import in the Myslot options panel.
For a CVar-only profile, ignore the other categories when exporting and importing.
The automatic pre-import backup includes your current CVars when CVar import is selected;
to restore them, load the backup and uncheck the same CVar options in the import menu again.
A failed CVar backup stops import even when **Force Import** is enabled.
`/myslot load <ProfileName>` does not apply CVars.

Myslot asks the game for all its CVars and exports the ones you changed from their default.
A few common gameplay settings (auto-loot, nameplates, status text and similar) are exported even at
their default, so they replace a different value on the destination; any other setting that is at its
default when exported is left as it is on import. If the overall graphics quality in the profile makes the
game change settings that are not in it, Myslot puts those back; an individual level such as shadow quality
still sets everything behind it. The backup before importing graphics levels has all your graphics, sound and
hardware settings. CVars that can't be read are reported and left out of the export. The backup before importing CVars
fails instead when one of the common settings above, or one the import may change, can't be read.
If combat starts while CVars are being applied, the import stops; import again after combat to finish.

Never included: account and character identity, network and login, tracked quests and other
per-character state, tutorial progress, client language, debugging, and which graphics, sound,
monitor or gamepad device you use. Modified-click casting keys are not CVars and are not transferred by this
category; [chat windows](#chat-windows) and the [Edit Mode layout](#edit-mode-layout) have their own.

Unavailable, locked, secure, or read-only CVars are skipped. Settings are also skipped when the
client does not report whether a CVar is locked or secure; if the read-only flag is not reported, a
write to a read-only CVar is reported as failed. The category is hidden when the required APIs
are absent. Skipped and failed settings are counted, with the first few named in chat, and other
supported settings continue to apply. Some settings take effect only after a `/reload` or game restart. Some preferences are account-wide and can affect other characters on that account.
Myslot uses Blizzard's CVar setter rather than resetting settings or running console commands.

### Chat windows

Chat windows are exported by default but ignored on import. To import them, open the arrow menu beside **Import** and
uncheck **Chat Windows** under **IGNORE**. The changes take effect after a `/reload`, which Myslot offers after the
import; changing chat windows before reloading may undo them.

Included: each window's name, font size, background, tab order, lock and click-through state, the message types and
standard channels (General, Trade, ...) it shows, the position and size of undocked windows, and chat colors
with class-colored names.

Importing merges with your windows:

- the main window and the combat log are updated; other windows are updated when the names match exactly
- windows you don't have are added while there are free slots (the game allows 10 windows)
- your other windows are kept
- chat colors apply to all windows

To replace your windows instead, also check **Chat Windows** under **CLEAR before import**
(turn on **Allow CLEAR before import** in the Myslot options panel first).
`/myslot clear chat` does the same cleanup on its own. It closes every window except the main window, the combat log
and the voice window, and moves what they showed to the main window. Chat colors are not reset.

Your chat setup is part of the automatic pre-import backup when the import changes it. To go back to it, load the
backup, uncheck **Chat Windows** under **IGNORE** and check it under **CLEAR before import**.
A failed chat backup stops the import even when **Force Import** is enabled.

Never included: custom channels and community channels, not even their names. Your own stay in the windows they are in.
The main window's position and size belong to Edit Mode and are transferred with the
[Edit Mode layout](#edit-mode-layout) instead.
Chat windows can't be imported in combat or where the game restricts chat, such as during encounters. An export made
there leaves them out.
`/myslot load <ProfileName>` does not apply chat windows.

### Edit Mode layout

The Edit Mode layout is exported by default but ignored on import. To import it, open the arrow menu beside **Import**
and uncheck **Edit Mode Layout** under **IGNORE**, or uncheck it in the default IGNORE menu for import in the Myslot
options panel to import it every time. `/myslot load <ProfileName>` does not apply it.

- Only the layout you are using is exported, without its name. Save your changes in Edit Mode first. A built-in
  layout such as Modern is exported as an ordinary layout.
- It is imported as the character layout `Myslot`, replacing the previous one, and made active. Your other layouts
  are kept. If the character already has the maximum of 5 layouts, it is skipped with a message.
- It takes effect after a `/reload`, which Myslot offers after the import. Don't change Edit Mode before reloading:
  that may undo the import.
- It can't be imported in combat or while Edit Mode is open.
- WoW Forever only uses a layout with the interface it was made for, gamepad or keyboard and mouse. A layout for the
  other one is saved but not made active.
- A layout can be imported into any game that can read its format. Retail and WoW Forever share one, and the Classic
  versions share an older one that can't read theirs. A layout your game can't read is skipped with a message and the
  rest of the profile is still imported.
- Layouts from another game version are imported as far as they fit. Elements your version doesn't have are left out,
  and elements with an unusable position go to their default position.

The automatic pre-import backup includes your current layout when Edit Mode import is selected. Restoring it brings that
layout back as `Myslot`; you can also just pick your own layout in Edit Mode again. If the import would change the
layout, a failed Edit Mode backup stops it even when **Force Import** is enabled. The option is hidden on game
versions without Edit Mode.

### Share in chat

1. Select a saved profile and click the chat bubble next to the profile list (save any changes first — only saved profiles can be shared)
1. Send the `[Myslot: Name - Profile]` tag in guild, party, raid, whisper, etc.
1. Other Myslot users click the link to receive the profile in their import box — they still have to click **Import**

Links are only served for the current session and cannot be fetched during encounters, Mythic+ or other chat-restricted content.

### Slash commands

| Command | Description |
|---------|-------------|
| `/myslot` | Toggle the Myslot window |
| `/myslot load <ProfileName>` | Import a saved profile by name — put it in a macro to swap setups with one click |
| `/myslot clear action` | Clear every action bar slot |
| `/myslot clear macro` | Delete all macros |
| `/myslot clear binding` | Clear all key bindings (Blizzard defaults included) |
| `/myslot clear chat` | Close all extra chat windows and move what they showed to the main window |
| `/myslot clear talents` | Delete the `Myslot` talent loadouts made by **Apply talents**, in every specialization *(Retail; your talents in use are kept)* |
| `/myslot trim [N]` | Keep only the newest `N` saved profiles (default 100) and reload the UI |

## Get Myslot

- CurseForge — <https://www.curseforge.com/wow/addons/myslot>
- Wago — <https://addons.wago.io/addons/myslot>

## Contributing

Source code lives on GitHub: <https://github.com/tg123/myslot>. Bug reports and pull requests are welcome.

### Localization

Translations are welcome! They live in [locales.lua](locales.lua), one block per language: edit yours and open a pull request. The addon description is translated in the `## Notes-xxXX` lines of [Myslot.toc](Myslot.toc).

- Keep every `%s` and `%d` of the English phrase, in the same order.
- A phrase without a translation is shown in English. `lua5.1 ci/run.lua locales` lists them.

### Build your own Myslot

- Clone the source code into `Interface\AddOns\Myslot`

```
$ git clone https://github.com/tg123/myslot.git Myslot
```

- Run the tests (Lua 5.1 + luabitop)

```
$ lua5.1 ci/run.lua
```

- Run the linters: [luacheck](https://github.com/lunarmodules/luacheck) and [wowlua-ls](https://github.com/TradeSkillMaster/wowlua-ls), which is also an editor extension with WoW API completion and type checks

```
$ luacheck .
$ wowlua_ls check .
```

  CI runs wowlua-ls on the packaged ZIP. Warnings fail pull requests, but don't block a release. A WoW global that wowlua-ls doesn't know yet goes into `globals.read` in `.wowluarc.json`.

- Run the tests in game — a git checkout loads the test suite (it is stripped from CurseForge/Wago packages), then type:

```
/myslottest            -- run all tests
/myslottest <filter>   -- run only tests whose name matches <filter>
```

  The results are shown in a pop-up you can copy with Ctrl+A / Ctrl+C. Tests cannot run in combat.

#### Changing Protobuf

Myslot use a modified version of [lua-pb](https://github.com/tg123/lua-pb) to serialize/deserialize the data. 
You may want to change the data structure sometimes if you want add some new things to export.

Please check [lua-pb](https://github.com/tg123/lua-pb) about how to generate protobuf stub files.

## Copyright and License
1. Copyright (C) 2009-2026 by Boshi Lian <farmer1992@gmail.com>
1. Use of this software for profit purposes are NOT allowed except by prior arrangement and written consent of the author.
1. This software is licensed under the [Apache License, Version 2.0](http://www.apache.org/licenses/LICENSE-2.0.html)
1. All rights of **Exported text** are owned by end-users.
