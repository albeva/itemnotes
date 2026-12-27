# Changelog

## 1.1.1 - 2026-12-27

### Fixed

- **Add Map Pin** in the editor attaches the world map pin instead of failing with a Lua error.

## 1.1.0 - 2026-12-27

### Added

- Notes can be shared. **Share** gives a short text of digits and letters to send to another player; **Import** in the Item Notes window takes it in.
- Items that have a note are marked with a small note icon in the bags, the bank and other item buttons of the default UI.
- Notes can have a style: one of six text colours, three text sizes, and an outline that puts a border and a background around the note. It shows in the tooltip and the Item Notes window, and is shared with the note.

## 1.0.0 - 2026-11-12

### Added

- Notes can reference crafting recipes. Shift-click a recipe while the editor is open.
- Notes can reference spells. Shift-click a spell in the spellbook, or drag it onto the editor.
- Notes can reference NPCs. Shift-click an NPC in the world, or its unit frame, while the editor is open.
- Notes can reference macros. Drag a macro from the macro window onto the editor. The reference follows a renamed macro and is removed with a deleted one.
- The keybind has a default key: Ctrl-Shift-N.
- While the editor is open, the keybind attaches what the mouse is over, like a shift-click. Use it for a spell or a macro on an action bar, which a click would set off.

### Changed

- New saved-data format. Existing notes are converted automatically.
- References show in the order they were attached.
- References in the editor have only a remove button.
- Sorting by name ignores case.

### Fixed

- Loading, searching and bag changes stay fast with many notes.
- New notes record the character's surname as well as the first name.

## 1.0.0-alpha3 - 2026-11-11

### Added

- Notes can reference other notes. Shift-click a note in the Item Notes window while the editor is open; the link shows on both notes.
- A new note starts with the item's quests attached, taken from the bags, the quest log and Questie when it is loaded.
- Locate button finds the item in the bags, and item icons show how many the bags hold.

### Changed

- Quests, items and notes are all attached by shift-click. The Add Quest button is gone.
- The editor no longer has Wowhead, Link in Chat and Locate buttons. They stay in the Item Notes window.
- The References section is hidden for a note that has no references.
- A quest's Open button is disabled when the quest is not in the quest log.

### Fixed

- The Item Notes window can no longer be resized past the screen, and resizing no longer jumps.
- A map location uses the Blizzard map pin when TomTom is missing or does not take the waypoint.

## 1.0.0-alpha2

- Renamed to ItemNotesForever. Existing installs must rename the AddOns folder and `SavedVariables/ItemNotesAddon.lua` to keep their notes.

## 1.0.0-alpha1

- First alpha.
