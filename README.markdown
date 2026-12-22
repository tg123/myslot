# Myslot

## Introduction
Myslot is a [World of Warcraft](http://www.battle.net/wow) Addon for transferring settings between accounts.

Myslot can export your ActionBar Layout, Marcos and Key Bindings as a transfer-friendly text, 
which can be copy/paste into notepad, sent via email, etc.
Any character, even different class, can use Myslot to import those settings from the 'Exported text'

## 3.3.5a Support (Legacy)
This fork of MySlot is maintained to support **World of Warcraft 3.3.5a (WotLK)** and other legacy game versions. 

**Key fixes in this version:**
- **UI Fix**: Restored the Interface Options menu which was missing in older game clients.
- **Minimap Fix**: Resolved the "red square" icon bug and restored global compatibility for shared minimap libraries.
- **Slash commands**: `/myslot clear` (no argument) and `/myslot trim` no longer raise Lua errors on 3.3.5a.

### Recommended for 3.3.5a: `legacy-3.3.5a/MySlot`
The `legacy-3.3.5a/MySlot` folder holds a lightweight, single-file version written for the 3.3.5a client. It is the one tested in game on Warmane.

**Install:** copy `legacy-3.3.5a/MySlot` to `World of Warcraft/Interface/AddOns/MySlot` (the folder name must be `MySlot`, directly under `AddOns`). Restart the game client so the minimap icon texture loads. Use `/myslot` or the minimap icon to open it.

**Features:**
- Export and import action bars (slots 1-120, including stance and form bars), macros and key bindings.
- Three checkboxes (Action Bars, Macros, Key Bindings) choose what is exported and what is applied on import.
- Saved profiles with New, Save, Rename and Delete. The list shows the class and character of each profile.

**Fixes in this version:**
- Profiles work for every class. Defaults are applied after SavedVariables load, which repairs accounts whose saved data had no profile list (the profile UI used to break there).
- Pet abilities on the main bars (Hunter, Warlock, Death Knight ghoul) are exported and restored from the pet spell book.
- A profile saved without macros or action bars no longer clears those slots on import.
- Mounts are matched by spell ID, so the right mount is placed on another character. Equipment sets on the bars are kept.
- Pasted strings are decoded in an empty sandbox: they can only contain data, never run code.
- The minimap icon position is saved, and the icon is the Myslot keyboard logo.

**Good to know:**
- Profiles are stored per WoW account (`MySlotDB`). Characters on another account do not see them; copy the exported text instead.
- The checkboxes are account-wide and remembered. Saving with one unchecked leaves that category out of the profile, and the addon says so in chat.
- Importing overwrites macros with the copy stored in the profile, and recreates deleted ones, while Macros is checked.
- Importing a profile from another class prints a warning in chat. Spells your character does not know are skipped and counted; those slots keep their current action.
- Each talent spec has its own action bars: an import changes the bars of the active spec only.
- The Shaman totem bar is not saved.

## Usage


### Export

  1. Use command /myslot to toggle Myslot main UI
  1. Click the 'Export' button
  1. Save the `exported text` anywhere you want (e.g. nodepad as a txt)

### Import
  
  1. Use command /myslot to toggle Myslot main UI
  1. Paste `exported text` into textbox
  1. Click the 'Import' button
 
### Clean up tools
  

  1. Clear all action slot on your action bar
     
    /myslot clear action

  1. Clear all key bindings (blizzard default included)
     
    /myslot clear binding
 
### Import profile from command
  

You can use the command 'load' to import a profile by name
     
    /myslot load ProfileName

You can add this line in a macro and safe it in your profile and swap from one profile to another by using the macro.


## Get Myslot

 * Curse https://www.curseforge.com/wow/addons/myslot
 * Wowace http://www.wowace.com/addons/myslot

## Contrubuting

 Source on Github <https://github.com/tg123/myslot>

### Localization

Localization is welcomed, Please visit 
<http://www.wowace.com/addons/myslot/localization/>
and submit your localization


### Build your own Myslot

 * clone the source code into `Interface\Addons\Myslot`

```
$ git clone https://github.com/tg123/myslot.git Myslot
```
 
 * pull the localizations from wowace (optional)

```
./update_locale.sh
```
 
#### Changing Protobuf

Myslot use a modified version of [lua-pb](https://github.com/tg123/lua-pb) to serialize/deserialize the data. 
You may want to change the data structure sometimes if you want add some new things to export.

Please check [lua-pb](https://github.com/tg123/lua-pb) about how to generate protobuf stub files.


## Copyright and License
1. Copyright (C) 2009-2019 by Boshi Lian <farmer1992@gmail.com>
1. Use of this software for profit purposes are NOT allowed except by prior arrangement and written consent of the author.
1. This software is licensed under the [Apache License, Version 2.0](http://www.apache.org/licenses/LICENSE-2.0.html)
1. All rights of **Exported text** are owned by end-users.
