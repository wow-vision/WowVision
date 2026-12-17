# Supporting Other Addons

WowVision follows the game's own UI: a game window opens the way the game opens it, and WowVision reads it while it is open. Support for another addon follows the same rule. This page says where the screen of an addon goes, when a key is allowed, and how the pieces are wired.

## The three rules

1. A screen for an addon's window opens and closes with that window. The player opens the window the addon's own way: its chat command, or its entry in the game's key bindings. WowVision adds no key for it.
2. A display of an addon that is always on screen may have WowVision keys, because there is no opening to follow. Each key is checked against the game's defaults and against WowVision's own keys.
3. What an addon adds to a game window is read as part of that window, not behind a key of its own.

Before writing code, decide which of the three the feature is. Most addons have more than one kind of surface, and each surface follows its own rule.

## Rule 1: a window of the addon

Register a `FrameWindow` on the addon's frame. WowVision polls the frame: the screen opens when the frame shows and closes when it hides, and closing the screen hides the frame.

```lua
module:registerWindow({
    type = "FrameWindow",
    name = "atlasLoot",
    frameName = "AtlasLoot_GUI-Frame",
    graphScreen = Screen.config(),
})
```

- No binding. The player types the addon's command or uses the addon's entry in the game's key bindings.
- No setting such as "open with the addon's window": that is what the window does.
- A chat command of WowVision that toggles the addon's window is fine (`/wv atlas`), as long as it runs the addon's own toggle.
- If the frame has no global name, use a `CustomWindow` with an `isOpen` function instead.

Example: `camelot/atlasLoot/module.lua`.

## Rule 2: a display that is always on screen

A meter, a guide step, an arrow or a small tracker that stays up while the player plays has no moment at which it opens. It may have keys: one to open a WowVision screen with what the display shows, and a few to say one thing at once.

- The screen is a WowVision window of its own (a `ManualWindow`, registered or temporary). Mark the binding that opens it with `opensWindow = true`, so that in combat it takes the menu keys with it (`core/graph/combatKeys.lua`).
- Keep the keys few. Anything that is a choice or a setting belongs in the screen, not on a key. Extra actions can be registered with `inputs = {}`, so a player who wants them can bind them.
- Put the keys of one addon on one function key with modifiers, so they are easy to remember and to move.

Examples: `camelot/detailsMeter/module.lua`, `camelot/restedXP/module.lua`, `camelot/foreverFishing/module.lua`.

### Choosing a key

Check each key in three places before using it:

1. The game's defaults. Look in the game's key bindings screen, and in the Blizzard interface code for `Bindings.xml`. Ctrl with F1 to F10 are the stance and shapeshift buttons; Ctrl with a number are the pet bar; Shift with a number are the action bar pages.
2. WowVision's own keys: `docs/src/user/en/reference/keybindings.md`, and a search of the code for the input string (for example `ALT-CTRL-D`).
3. The keys already given to other addons, listed below.

Do not use Shift+F2 or Shift+F3; they are kept free. Shift with Enter or Backspace is not available: the game uses Shift clicks to split stacks. Never take a key the game handles (Escape and the like) without asking first.

Keys in use for addon displays:

| Addon | Keys |
|---|---|
| Details damage meter | Shift+F6 the screen, Alt+Ctrl+K say my line, Alt+Ctrl+M next measure, Alt+Ctrl+C next fight |
| Forever Fishing | Shift+F7 the screen (its settings window has none) |
| RestedXP | Shift+F8 the screen, Alt+F8 the step, Alt+Ctrl+F8 the arrow, Ctrl+Shift+F8 beacon, Alt+Shift+F8 route |

Add a row here when a new display gets keys.

## Rule 3: an addition to a game window

When the addon adds a verdict, a price or a hint to something the game shows, WowVision says it where it reads that thing. The window module offers a place to hook in; the addon's module fills it.

- Sharpie's Gear Judge adds a verdict to a loot roll. `core/windows/loot.lua` keeps a list, `module.rollNotes`, of functions that take the item link and return a text or nil. `core/windows/gearJudge.lua` adds one. The verdict is said before the tooltip of the roll, with no key of its own.
- Life on Azeroth Market adds auction prices. `camelot/auctionHints/module.lua` adds its hint to the bag slots through the containers module.

If the window module has no such place yet, add one there (a list of note functions is enough) rather than reaching into the window from the addon's module.

## Wiring

- Version: an addon that exists on one client goes in that client's directory (`camelot/` for WoW: Forever). No runtime version checks.
- Optional dependency: add the addon's folder name to `OptionalDeps` in the TOC, and start the module file with a check of `WowVision.loadedAddons`, returning when the addon is not there. Without the addon there is no module, no setting and no key.
- One table for everything asked of the game and of the other addon (`ns.Game` in the examples). Each function guards its own call with `pcall` and returns nil when a piece is missing. The tests replace this table.
- The other addon's code is not ours and changes without notice. Read its public API where it has one; check the type of everything it hands over; never let an error of it break a key or a frame.
- Proxy the addon's real buttons rather than calling its internals, where a click is what the player would do.
- Emit controls that do not apply as disabled (an `enabled` announcement saying Disabled); do not hide them.
- No work on every tick that builds tables or walks the addon's data. Remember a result and refresh it on an event or after a short time.
- Values from the game may be secret in combat. Check `WowVision.secrets.isSecret(value)` before any comparison, arithmetic or string operation.

## Speech

- What is read because the player asked for it (a key, a command, a screen) goes through `WowVision:speak`.
- What the addon support says by itself (a new step, a window that opened, a warning) and its confirmations and refusals go through `WowVision:notify`, so the chat echo can show them.
- Anything that says something by itself needs a setting to turn it off.
- Anything that acts by itself on the player's inventory or money defaults to off.

## Tests, manual, changelog

- Add a suite for the module and load it from `tools/headless-tests.lua` against a stand-in module (see the blocks for `camelot/atlasLoot` and `camelot/detailsMeter`). Test the keys: which inputs, and that none is on a key that is kept free.
- Run `luajit tools/headless-tests.lua`; it has to pass. Lua 5.4 is worth a second run.
- User manual: a page under `docs/src/user/en/windows/` (and `de/`), a row in `reference/keybindings.md` for each key, a row in `reference/commands.md` for a command, and a row in `reference/versions.md`. No bold or italic in the user manual.
- Changelog: one line in `changes-latest.md` under the client's section.
- Strings go in the `locale` submodule, in a pull request of their own that is merged first.
