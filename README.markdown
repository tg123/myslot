# MySlot for WoW 3.3.5a

Export and import your action bars, macros and key bindings on World of Warcraft 3.3.5a (Wrath of the Lich King), and keep them as named profiles. Tested on Warmane.

Based on [Myslot](https://github.com/tg123/myslot) by tg123.

## Install

1. Download this repository: **Code → Download ZIP**.
2. Unzip it. You get a folder named like `myslot-master`.
3. **Rename that folder to `MySlot`**. The name must match `MySlot.toc`, or the game will not load it.
4. Move it to `World of Warcraft/Interface/AddOns/`, so the result is `Interface/AddOns/MySlot/MySlot.toc`.
5. Restart the game (not just `/reload`), so the minimap icon loads.

## Use

Open the panel with `/myslot` or the minimap icon.

- **Export** writes the current setup as text in the box. Copy it to keep it or share it.
- **Import** applies the text in the box, after a confirmation.
- **Action Bars / Macros / Key Bindings** checkboxes choose what is exported and what is applied on import.
- **Profiles:** pick one in the dropdown to load it into the box, then press Import. **New** saves the current setup under a new name, **Save** overwrites the selected profile, plus **Rename** and **Delete**. The list shows the class and character of each profile.

## What is saved

- Action bars, slots 1-120, including stance and form bars: spells, items, macros, mounts and pets, equipment sets, and pet abilities placed on the main bars.
- Account and character macros, with their icon and text.
- All key bindings.

## Good to know

- **Profiles belong to a WoW account.** Every character on that account sees them; characters on another account do not. To move a setup between accounts, copy the exported text.
- **The checkboxes are remembered for the whole account.** If you save with one unchecked, that part is left out of the profile, and the addon says so in chat.
- **Macros:** importing overwrites a macro with the copy stored in the profile, and recreates it if you deleted it. Uncheck Macros, or save the profile again, to avoid that.
- **Another class:** a chat warning appears. Spells your character does not know are skipped and counted, and those slots keep what they had.
- **Dual spec:** each spec has its own bars. An import changes the bars of the active spec only.
- Importing is blocked in combat.
- Not saved: the Shaman totem bar.

## Commands

```
/myslot                  open or close the panel
/run MySlot_Clearall()   empty all 120 action slots
```

## License

See [LICENSE](LICENSE).
