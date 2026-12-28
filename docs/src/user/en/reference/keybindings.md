# Keybinding Reference

This page lists every WowVision keybinding with its default key. You can change any of them in the keybinding window: open the WowVision menu (Shift+F1), go to UI and choose Bindings. How the keybinding window works is explained in [Keybindings](../basics/keybindings.md).

"Unbound" means the binding exists but has no key until you give it one.

## Two kinds of keys

- Window keys only work while a WowVision window is open (bags, a merchant, the WowVision menu and so on). When no window is open, the same keys do whatever you bound them to in the game. Arrow keys, Tab, Enter, Backspace, Escape, Space, Home, End, Page Up, Page Down and the context menu key are window keys. On game windows Escape stays with the game, which closes its own windows; WowVision uses it on its own screens (see [Using the Interface](../basics/interface.md)).
- Global keys work at any time, with or without a window: buffers, navigation, targeting, the loot roll keys, Destroy Cursor Item and the keys that open WowVision windows.

In combat, WowVision hands the window keys back to the game (see [Combat](../world/combat.md)). The global keys keep working.

## Moving around in windows

| Action | Default key | Notes |
|---|---|---|
| Up | Up Arrow | Previous element in a list or column |
| Down | Down Arrow | Next element |
| Left | Left Arrow | Element to the left, or the previous value of a slider or choice |
| Right | Right Arrow | Element to the right, or the next value |
| Next | Tab | Next tab stop: the next section of the window, such as a list or a row of buttons |
| Previous | Shift+Tab | Previous tab stop |
| Jump to Beginning | Home | First element |
| Jump to End | End | Last element |
| Scroll Up | Page Up | Scroll a long list up a page |
| Scroll Down | Page Down | Scroll a long list down a page |
| Next Window | Ctrl+Tab | Switch to the next open window |
| Previous Window | Ctrl+Shift+Tab | Switch to the previous open window |
| Close | Escape | Goes back one level or closes WowVision's own screens and menus. On game windows the game's own Escape closes the window |

Each of these keys, and Enter, Backspace, Shift+F10 and Space, also has a key of its own for fights, named "In Combat:" and the key ("In Combat: Up"). Unbound, the fight uses the key above. See [Menus in combat](../world/combat.md#menus-in-combat).

## Acting on elements

| Action | Default key | Notes |
|---|---|---|
| Left Click | Enter | Activates the focused element. Works with modifiers: Shift+Enter is a shift click, Ctrl+Enter a ctrl click, and so on |
| Right Click | Backspace | Right click, also with modifiers (Ctrl+Backspace and so on) |
| Drag | \\ or Ctrl+D | Picks up the focused item, spell or action bar slot onto the cursor |
| Read Tooltip | Space | Reads the whole tooltip of the focused element |
| Context Menu | Shift+F10 | Opens the context menu of the focused element, where one exists |
| Destroy Cursor Item | Delete or Alt+Ctrl+\\ | Clears or destroys what is on the cursor (asks first for a real item). Does nothing when the cursor is empty |

## Tooltips

| Action | Default key |
|---|---|
| Previous Tooltip Line | Shift+Up |
| Next Tooltip Line | Shift+Down |
| Previous Tooltip Block | Ctrl+Shift+Up |
| Next Tooltip Block | Ctrl+Shift+Down |
| Read Tooltip Left | Shift+Left |
| Read Tooltip Right | Shift+Right |

See [Tooltips](../basics/tooltips.md).

## Opening WowVision windows

| Action | Default key | Page |
|---|---|---|
| WowVision Menu | Shift+F1 (or type `/wv`) | [The WowVision Menu and Settings](../basics/menu-and-settings.md) |
| Close All Windows | Shift+Escape | Closes every open WowVision window and every window of the game |
| Chat | Shift+F3 | [Chat](../windows/chat.md) |
| Action Bars | Shift+F4 | [Action Bars](../windows/action-bars.md) |
| Scanner | F9 | [Scanner](../world/scanner.md) |
| Navigation | F10 | [Navigation and Routes](../world/navigation.md) |

## Buffers

| Action | Default key |
|---|---|
| Previous Buffer Item | Alt+Up |
| Next Buffer Item | Alt+Down |
| Previous Buffer | Alt+Left |
| Next Buffer | Alt+Right |
| Previous Buffer Group | Alt+Ctrl+Left |
| Next Buffer Group | Alt+Ctrl+Right |
| Speak Player Auras | Alt+Ctrl+B |
| Player Auras | Alt+Shift+B |

The Invert Item Direction setting in the Buffers module swaps Alt+Up and Alt+Down. Speak Player Auras says every buff and debuff on you, and Player Auras opens a list of them. See [Buffers](../information/buffers.md#your-buffs-and-debuffs-at-a-glance).

## Chat

| Action | Default key | Notes |
|---|---|---|
| Previous Link in Message | Ctrl+Left | In the chat window: previous clickable part of a message |
| Next Link in Message | Ctrl+Right | Next clickable part |
| Shift Click | Shift+Enter | Shift click the selected part (puts a link into the chat box) |
| Stop Chat Voice | Alt+Shift+C | (Retail and WoW: Forever) Cuts the chat message of its own channel, which other stops leave playing. See [Speech and Sound](../basics/speech.md#chat-in-its-own-voice-beside-the-rest) |

See [Chat](../windows/chat.md).

## Bags

| Action | Default key | Notes |
|---|---|---|
| Select Junk | Unbound | On an item slot of the bags or the bank: marks the item as junk, or takes the mark off. The slot's context menu (Shift+F10) does the same without a key. Do not give it Shift+Enter or Shift+Backspace: on a bag slot those are the game's shift clicks (splitting a stack, linking an item into chat) |

| Select Favorite | Unbound | On an item slot of the bags or the bank: marks the item as a favorite, or takes the mark off. The slot's context menu (Shift+F10) does the same without a key. A favorite reads "[Favorite]" before its name and is never sold |

See [Junk](../windows/bags-and-bank.md#junk) and [Favorites](../windows/bags-and-bank.md#favorites).

## Navigation and routes

| Action | Default key | Notes |
|---|---|---|
| Turn to Waypoint | I | Faces the current waypoint of your route |
| Turn to Target | Ctrl+I | Faces your target, found by its nameplate. See [Navigation](../world/navigation.md#turn-to-target-and-focus-ctrli-ctrlu) |
| Turn to Focus | Ctrl+U | The same for your focus, for example an escort NPC you follow |
| Next Waypoint | Ctrl+W | Skip ahead to the next waypoint. You hear how many waypoints remain, for example "12 remaining" |
| Previous Waypoint | Ctrl+S | Go back to the previous waypoint, with the same count |
| Start the Route Again From Here | Ctrl+Shift+N | Plans the route to your last destination again, starting from where you stand. You hear "No route to start again" if you have not chosen a destination yet |
| Reverse Route | Ctrl+Shift+R | Turns the running route around: from its destination back to its start, going on at the waypoint the beacon leads to now |
| Cancel Navigation | Shift+F12 | Stops the active route or beacon |
| Cycle Arrival Distance | Alt+P | Changes how close you must come before a waypoint counts as reached |
| Announce Distance | Unbound | Speaks the distance to the waypoint. Alt Gr (or Ctrl+Alt) does the same out of the box |
| Route to Your Target | Unbound | Starts a route to your current target |
| Start Route to the Nearest Quest Objective | Unbound | Starts a route from where you stand to the nearest place one of your quests sends you to |
| Route to the Nearest Unvisited of the Same Name | Unbound | Routes to the place with the same name you have not visited yet that is the shortest walk away |
| Direct to the Nearest Unvisited of the Same Name | Unbound | The same as a straight beacon instead of a route |
| New Custom Waypoint | Alt+Ctrl+W | Saves a place of your own as a destination: your position or typed map coordinates, then a name. See [Custom waypoints and danger points](../world/navigation.md#custom-waypoints-and-danger-points) |
| New Danger Point | Alt+Ctrl+D | Saves a place routes should keep away from, your position or typed map coordinates. Safe Routes (WoW: Forever) lead around it |
| WowNav Route Status | Unbound | (WoW: Forever) Speaks the state of the WowNav route |
| New WowNav Route Around a Blocked Spot | Unbound | (WoW: Forever) Plans a new route that avoids the spot where you are stuck |
| Switch Between WowNav and Classic Routes | Alt+Shift+P | (WoW: Forever) Turns Routes from WowNav on or off and says which routes are in use |

Alt Gr is not a binding: it is read directly, stays silent while you type in an edit box, and can be turned off with the Announce Distance with Alt Gr setting in the Beacon and Routes module (Navigation). See [Navigation and Routes](../world/navigation.md) and [WowNav](../world/wownav.md).

## Minimap

| Action | Default key |
|---|---|
| Scan Minimap | Ctrl+Shift+F |

See [Minimap](../world/minimap.md).

## Targeting

| Action | Default key | Notes |
|---|---|---|
| Soft Target Enemy | Shift+I | Switches soft enemy targeting on or off and says "Soft Target Enemy Enabled" or "Disabled" (with "after combat" when pressed in combat) |
| Soft Target Friend | Shift+P | The same for soft friend targeting |
| Soft Target Interact | Shift+O | The same for soft interact targeting |
| Target of Target | Unbound | Makes your target's target your target, without starting an attack |
| Ping Target | Unbound | Pings your target, so you hear where it is, and says how far away it is. Without a target you hear "No target" |
| Open Target Menu | Alt+T | Opens the menu of your target, like a right click on its portrait |
| Target Focus 1 to Target Focus 5 | Unbound | Targets one of the five WowVision focus targets |

See [Targeting](../world/targeting.md).

## Damage meter

| Action | Default key | Notes |
|---|---|---|
| Open the Details damage meter | Shift+F6 | WoW: Forever, with Details |
| Say my line in the Details damage meter | Alt+Ctrl+K | |
| Next measure of the damage meter | Alt+Ctrl+M | |
| Next fight of the damage meter | Alt+Ctrl+C | |

See [Damage Meter](../windows/damage-meter.md).

## Loot rolls

| Action | Default key | Notes |
|---|---|---|
| Roll Tooltip | Alt+Ctrl+Y | Reads the whole tooltip of the item up for a roll: name, quality, item level, stats and requirements |
| Roll Need | Alt+Ctrl+U | |
| Roll Greed | Alt+Ctrl+I | |
| Roll Pass | Alt+Ctrl+O | |
| Roll Bonus | Alt+Ctrl+P | Only exists on game versions that have bonus rolls |
| Roll Gear Judge Verdict | Unbound | Only with the addon Sharpie's Gear Judge: whether the item up for a roll improves your gear, and by how much. Roll Tooltip (Alt+Ctrl+Y) says the same before the tooltip |
| All Rolls Gear Judge Verdicts | Unbound | Only with Sharpie's Gear Judge: the same for every open roll |

The roll keys act on the first roll window on screen. With none open you hear "No loot.".

See [Loot, Trade and Mail](../windows/loot-trade-mail.md).

## Forever Fishing

| Action | Default key | Notes |
|---|---|---|
| Open the fishing window screen | Shift+F7 | WoW: Forever, with Forever Fishing. The fishing window itself opens with /fish |

See [Forever Fishing](../windows/forever-fishing.md).

## Trade

| Action | Default key | Notes |
|---|---|---|
| Accept Trade | Alt+Ctrl+T | Accepts the open trade, also in combat. Without one you hear "No trade open"; after your own acceptance "Already accepted, waiting for" and the other player |

See [Loot, Trade and Mail](../windows/loot-trade-mail.md).

## Group invitations

| Action | Default key | Notes |
|---|---|---|
| Accept Group Invitation | Unbound | Accepts the group invitation that is shown, also in combat, the same as /wv accept. Without one you hear "No group invitation" |

See [Group Finder](../windows/group-finder.md).

## AtlasLoot

WowVision has no key for AtlasLoot. Its screen opens with AtlasLoot's own window: /al, /wv atlasloot, or AtlasLoot's own entry in the game's key bindings (under AddOns).

See [AtlasLoot](../windows/atlasloot.md).

## LFG Forever

| Action | Default key | Notes |
|---|---|---|
| Open or Close LFG Forever | Alt+Ctrl+G | Opens the window of the LFG Forever addon, or closes it, the same as /lfg and /wv lfg. Only exists on WoW: Forever with LFG Forever installed. LFG Forever's own two keys (Open and Search, in the game's key bindings) are left as they are |

See [Group Finder](../windows/group-finder.md).

## RestedXP

| Action | Default key | Notes |
|---|---|---|
| RestedXP Menu | Shift+F8 | WoW: Forever, with RestedXP |
| Say the RestedXP Step | Alt+F8 | |
| Say Where the RestedXP Arrow Points | Alt+Ctrl+F8 | |
| Sound Beacon Toward the RestedXP Arrow | Ctrl+Shift+F8 | |
| WowVision Route to the RestedXP Arrow | Alt+Shift+F8 | |
| Right-Click Menu of RestedXP (Guides), Stop Guiding to the RestedXP Arrow, Skip, Next and Previous RestedXP Step | Unbound | |

See [RestedXP](../windows/restedxp.md).

## Monitors

| Action | Default key | Notes |
|---|---|---|
| Toggle All Monitors | Unbound | Mute for monitors: if any monitor is on, turns all off ("Monitors off"); if all are off, turns all on ("Monitors on") |
| Speak Tracked Auras | Unbound | (Retail and WoW: Forever) Reads out every aura of your enabled Cooldown Manager Auras monitors, or says "No tracked auras" |
| Speak Tracked Cooldowns | Unbound | (Retail and WoW: Forever) Reads out every spell of your enabled Spell Cooldowns monitors, or says "No tracked cooldowns" |
| Speak Main Resource | Unbound | Says the resource the game shows for you now, such as "energy 80%" or "combo points 3" |
| Speak Group Health | Alt+H | (Retail and WoW: Forever) Says every group member once, in number order, with the pitch of their health. On a controller: right trigger + right stick press. Only works while the Group Health Monitor is enabled |
| Speak Pet Health | Alt+Shift+H | (Retail and WoW: Forever) Says your pet's health, for example "Pet 45 percent" |

See [Monitors](../information/monitors.md), [Group Health Monitor](../information/group-health.md) and [Pet Health](../information/pet-health.md).

## Controller

| Action | Default key | Notes |
|---|---|---|
| Close (Controller) | Unbound (no keyboard key) | Gives the controller's close button the game's own Escape on windows where Escape stays with the game |

On Retail and WoW: Forever every binding can also have controller buttons. The defaults are listed in [Controller](../controller.md).

## Keys inside specific windows

These are not extra bindings. They are the window keys from the first sections, doing a job that belongs to one window. Changing the binding changes the key everywhere.

| Where | Key | What it does |
|---|---|---|
| Chat window (Shift+F3), message list | Up, Down, Home, End | Move between messages |
| Chat window, message list | Left, Right | Switch to the previous or next chat tab |
| Chat window, message list | Ctrl+Left, Ctrl+Right | Move between the clickable parts of a message (channel, sender, links) |
| Chat window, message list | Enter, Backspace, Shift+Enter, Space | Left click, right click, shift click and read the tooltip of the selected part |
| Navigation window (F10), Destinations list | Up, Down, Home, End | Walk the long destination list; Enter starts the route |
| Navigation window, Search box | Enter, Tab, Escape | Enter and Tab apply the text, Escape closes the box without changing the search |
| Scanner (F9) | Right, Left, Enter | Open or step into a group, close it or step out, guide you to the entry |
| Scanner | Backspace | Opens the extra text of an entry, such as a quest's objective |
| Scanner | Tab | Jumps between the list and the Refresh button |
| Action bars (Shift+F4), bags and other slot windows | \\ or Ctrl+D, then Delete | Pick up a slot onto the cursor, then clear or destroy it |
| Friends, ignore, who and guild lists (Classic Era, TBC and Mists) | Page Up, Page Down | Scroll the list a page; Home and End do nothing there |
| Paged windows: spellbook, merchant, mailbox, books and letters, toy box, heirlooms, appearances | Page Up, Page Down | Turn to the previous or next page and land on its first entry |
| WowVision menu, context menus, dropdown menus | Letters | Jump to the next entry that starts with the letter. Can be switched off with the Letter Navigation in Menus setting |
| Edit boxes | Enter, Tab, Escape | Enter puts the cursor in a game box and accepts a WowVision box; Tab moves on; Escape cancels a WowVision box |

See [Chat](../windows/chat.md), [Navigation and Routes](../world/navigation.md), [Scanner](../world/scanner.md), [Action Bars](../windows/action-bars.md) and [Using the Interface](../basics/interface.md).

## When Sku is installed

Some WowVision bindings do the same job as keys of Sku, the older accessibility addon. While Sku is loaded, WowVision does not activate these bindings at all and leaves the keys to Sku:

- the six tooltip keys (Shift+Up, Shift+Down, Ctrl+Shift+Up, Ctrl+Shift+Down, Shift+Left, Shift+Right)
- Accept Trade (Alt+Ctrl+T)
- Open or Close LFG Forever (Alt+Ctrl+G)
- the soft targeting switches (Shift+I, Shift+P, Shift+O)
- Target Focus 1 to Target Focus 5 (and the `/focus1` to `/focus5` commands)

WowVision also leaves a list of windows and the commands `/pquit` and `/dquit` to Sku. The decision is made once at login, so switching Sku on or off needs a reload. Keys, windows and commands that are not listed stay with WowVision. More about running both addons together is in [Installation](../getting-started/sku.md).
