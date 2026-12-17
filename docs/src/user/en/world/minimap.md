# Minimap Scanner

A sighted player sees quest givers, vendors, herbs and ore as dots on the minimap, and can hover a dot to read its name. WowVision cannot look at the minimap picture. The Minimap Scanner asks the game, point by point, whether the minimap shows a dot there, and switches your tracking types on one group at a time to learn what kind each dot is. It lists the dots it finds in the [Scanner](scanner.md) so you can walk to them, and it announces new dots as you walk.

(WoW: Forever and Retail.) Since WoW: Forever 1.60.1.70938 (November 2026; Retail 12.1.7 the same) the game keeps the names of minimap dots secret from addons. WowVision cannot read a dot's name any more, so it works by presence: it learns where a dot is and which tracking type shows it. The game's own name is still spoken for you (the game's speech accepts the secret name), but WowVision cannot sort, compare or list by it. The scanner has been tested on WoW: Forever; on Retail it should work the same, but it has not been tried there.

The Classic clients lack the minimap functions the scanner needs: on Classic Era, The Burning Crusade and Mists of Pandaria the scan key answers "Minimap scanner not available on this client", and the walking announcements never start.

## What it finds

The minimap only shows what your character can currently see on it. The scanner reads exactly that, so what it finds depends on your tracking.

- Townsfolk, by tracking type. The scanner switches your minimap tracking types on and off in groups and notes which dots answer. That sorts the dots into these kinds: Auctioneers, Bankers, Battlemasters, Flight Masters, Vendors (food, ammunition, reagent and poison vendors), Innkeepers, Mailboxes, Class Trainers, Trainers (profession trainers), Repair, Stable Masters, and Other NPCs (barbers, transmogrifiers, item upgrade NPCs). You only get a kind if your character has that tracking type. Most of them every character has.
- Unsorted. Some dots show whatever tracking is on: quest givers, and others such as the ley lines a Skyborne character always sees. No tracking type sorts them, so they are listed as Unsorted. Their spoken game name tells you what each one is.
- Low level quest givers. With the game's "low level quests" tracking on, the givers it adds are sorted as quest givers, marked low level.
- Gathering nodes. While a gathering ability such as Find Herbs, Find Minerals or Find Treasure is on, every dot that shows with all other tracking off is one of its nodes, listed under that ability. The scan never switches these abilities itself, because switching them casts a spell. With another tracking ability on, for example Track Beasts, its dots are listed under that ability the same way.

Town and landmark arrows and quest areas are not scanned: their names are secret too, and a quest area covers a large part of the minimap and would hide the dots in it.

The scanner sees dots out to the minimap's range: about 233 yards outdoors and 150 yards in the minimap's small indoor scale. A dot at the very edge of the minimap only says its direction, not its distance (the minimap pins far dots to its edge), so the scan counts it as far and does not list it until you are closer. Which dots show also depends on whether you are indoors: from the street the minimap does not show NPCs inside buildings, and from inside a building it shows other buildings' NPCs but not the street's mailboxes. The scanner keeps an entry it found the other way and does not count it as gone.

What it cannot do: two dots that touch on the minimap can come out as one place, and a dot hidden under another dot, or on another floor, may not be found. The places are good to a few yards, enough to walk to with the [navigation](navigation.md) beacon.

## Scanning: Ctrl+Shift+F

Press Ctrl+Shift+F (Scan Minimap) to scan once. The binding can be changed in the keybinding window; see [Keybindings](../basics/keybindings.md). You can also type `/wv mscan`.

You will hear the result after a scan of a few seconds up to about half a minute, depending on how much there is around you and how much is new; a long scan says "Scanning minimap" every 10 seconds so you know it is still going. For example:

- "Scan done, 4 new: 1 Mailboxes, 1 Innkeepers, 2 Unsorted"
- "Nothing new nearby"

The result counts only entries that are new since the last scan. If entries on your list are no longer there (a herb someone picked), the result adds how many are gone, for example "Scan done, 1 new: 1 Find Herbs, 2 gone". Dots at the edge of the minimap are added as far, for example "far: 2 Mailboxes". If you scanned indoors it ends with "indoors, this building only".

### Before you scan

A scan temporarily takes over the minimap and the mouse cursor, so a few things must be true. Otherwise the scan refuses or stops:

- Stand still. "Stand still to scan" if you are moving.
- Not in combat. "Not in combat".
- No mouselook. "Stop mouselook to scan" if you are steering with the mouse.
- Close every window. The mouse cursor must rest over the game world, not over a window. By default the scan moves the cursor to the middle of the screen itself (see Centre Mouse Cursor Before Scanning), so any window open at the screen centre blocks it. The message names the window in the way: "Scan canceled, window: " followed by the window's name. Close the window with Escape and scan again.
- Be somewhere with a position. "No position here" appears in places the game cannot locate you, for example some instances.
- Nothing on the cursor. While a spell waits to be placed on the ground, something is held on the cursor or a mouse button is down, the scan does not start: "Scan canceled, targeting" or "Scan canceled, mouse".

Once a scan runs, do not move, turn, use the mouse or enter combat until it ends. Any of these stops it with "Scan canceled, moved", "Scan canceled, turned", "Scan canceled, mouse", "Scan canceled, mouselook" or "Scan canceled, combat". ("Turned" can only happen if the game's Rotate Minimap option is on.) Nothing half-measured is kept, so just scan again. If you press the key during a running scan you hear "Scan already running".

While it runs, the scan briefly switches your tracking types on and off and moves and shrinks the minimap, then puts everything back. Meanwhile the minimap takes no clicks (a click would ping the spot for your group) and its tooltip stays hidden. Quest-area announcements are silenced until it is done. If a tracking type did not come back, WowVision tells you: "Tracking not restored" followed by its name. Switch it on again in the [Scanner](scanner.md) under Tracking.

If something goes wrong inside the scan, you hear "Minimap scan failed".

### Where the results go

Scan results are not spoken one by one. They go into the [Scanner](scanner.md) (F9) and stay there until you log out or `/reload`. Each entry is named by its kind and has a position to within a few yards. Unsorted dots and gathering nodes are spoken in the list by their game name instead, for example the quest giver's own name. Which category an entry lands in:

| Kind | Where you find it in the Scanner |
|------|----------------------------------|
| Low level quest givers | Quests, Nearby; and NPCs, Quest Givers |
| Auctioneers, Bankers, Battlemasters, Flight Masters, Vendors, Innkeepers, Mailboxes, Class Trainers, Trainers, Repair, Stable Masters, Other NPCs | NPCs, under the kind's name |
| Gathering nodes and other tracking abilities | Gathering, under the ability |
| Unsorted | Unsorted |

Every entry found this way is marked seen in the list, and indoors if it was found from inside a building. If your quest database (see [Quests](quests.md)) has an NPC or mailbox of the same kind within 15 yards, the database entry is shown, marked seen, and the scanner's entry is left out.

Kinds that do not move (mailboxes and town NPCs) stay on the list for the session, even when the minimap stops showing them: from some spots it hides a mailbox only 30 to 50 yards away (another level of a town, a roof). Quest givers, gathering nodes and Unsorted dots are dropped by the first scan nearby that does not find them, or by three walking checks in a row that miss them (in a city's small scale the walking check drops nothing).

### Quest givers

Most quest givers show whatever tracking is on, so they are listed as Unsorted, and you hear their game name. Only the givers the "low level quests" tracking adds can be sorted as quest givers; they are listed as seen quest givers, marked low level. Whether a giver offers a quest or takes one in cannot be told without its name.

### Real names on arrival

An entry the scanner found carries only its kind, such as "Banker". When you arrive at it by following a beacon from the Scanner, WowVision looks at the NPC you stand at and says its real name followed by the kind, for example "Olivia Burnside, Banker". The real name is remembered for the session, and Enter on the same entry later speaks it again on arrival.

This only works for NPCs the game lets WowVision read, which are your target, your soft target and NPCs with a nameplate. The game hides friendly NPC nameplates by default. If the scanner needs them it tells you once: "Turn on friendly NPC nameplates to learn NPC names". Switch on the game's friendly NPC nameplate option if you want real names.

### Gathering nodes

Herbs, ore and treasure show as dots only while the matching tracking ability is on: Find Herbs, Find Minerals or Find Treasure. Switch it on yourself, either from the game's minimap tracking button or in the [Scanner](scanner.md) under Tracking, Minimap Tracking. The scan never switches these abilities for you, because switching them casts a spell.

While such an ability is on, every dot that shows with all other tracking off is taken as one of its nodes, and the Scanner lists them in the Gathering category under the ability's name (for example "Find Herbs"). Which herb or ore it is you hear from its game name in the walking announcement; the list cannot tell them apart. Quest givers stand among the nodes then, since they show whatever tracking is on.

## Walking announcements

While you walk, run or fly, WowVision checks the minimap every couple of seconds with the tracking types you have switched on yourself, and announces dots that are new to the scanner's lists. This is how you hear a herb, a mailbox or a quest giver appear while you travel. It is switched on by default.

Each announcement is the dot's game name, then its kind where the name does not say it already. Mailboxes, gathering nodes and Unsorted dots are spoken by their name alone. Examples:

- "Peacebloom" (a herb while Find Herbs is on)
- "Olivia Burnside, Banker"
- "Marshal McBride" (a quest giver, Unsorted)

Each dot is spoken once a session: the scanner's lists keep it, so walking out of range and back stays quiet. A dot at the very edge of the minimap is not spoken until it shows inside, since only its direction is known there.

The check goes on while you stand still, so a dot that comes into range while you wait at a crossing or a vendor is announced too. After a minute standing without anything new, gone or moved it pauses until you move again.

A dot found while you move is placed roughly, sometimes 10 or 15 yards off. While you stand, or when you scan, the scanner looks at such dots once more and puts them in their exact place. This is silent.

If you are being led to a dot (a beacon from the Scanner) and that dot disappears from the minimap while you are still on the way, you hear its name and "gone", for example "Peacebloom, gone": most likely someone else gathered it. The beacon keeps going; you decide whether to turn back.

The announcements never change your tracking for longer than the check itself, and they put everything back. They are skipped while you stand still, are in combat, are steering with the mouse, a scan is running, or a window sits under the mouse cursor. The first time it runs in a session, the mouse cursor is moved to the screen centre as well (see Centre Mouse Cursor Before Scanning).

Announcements use a game voice of their own, voice 0 unless you pick another, and not your screen reader's voice. Screen readers cut their own speech off at every key press, which would clip announcements while you walk. Change the voice in the alert settings below.

## Settings

Open the WowVision menu, then Minimap Scanner. See [Menu and Settings](../basics/menu-and-settings.md) for how settings work.

| Setting | Default | What it does |
|---------|---------|--------------|
| Announce Tracked Dots While Walking | On | Speaks new dots while you move. Turn it off to scan only on request. |
| Centre Mouse Cursor Before Scanning | On | Before a scan, and before the first walking check of a session, the game's mouse cursor is moved to the screen centre for a tenth of a second, so the minimap can be read under it. Turn it off only if you always keep the cursor at the centre yourself. If the cursor is not over the game world, scanning fails with "window". |
| New Minimap Dot Alert | see below | The alert that speaks the walking announcements. |

### New Minimap Dot Alert

This is a standard WowVision alert; see [Alerts](../basics/alerts.md) for how alert settings work. Open it from the Minimap Scanner settings.

| Setting | Default | What it does |
|---------|---------|--------------|
| Enabled | On | Switches all walking announcements on or off. |
| TTS Alert, Enabled | On | Speaks the name with a text to speech voice. |
| TTS Alert, Voice | Game voice 0 | Which game voice speaks. It does not follow your Speech Voice setting. The first voice has the number 0. |
| Sound Alert, Enabled | Off | Plays a sound for each new dot. |
| Sound Alert, Sound | none | The sound to play. Pick one before enabling the output, or nothing plays. |

The same text is spoken either way. The scan result messages ("Scan done ...") are not part of this alert. They are spoken like any other WowVision message, with your normal speech voice.

## Example: find the herbs around you

1. Open the Scanner with F9, move to the Tracking category, open Minimap Tracking and switch on Find Herbs with Enter. Close the Scanner with Escape. (A herbalist can also use the game's tracking button.)
2. Stand still and press Ctrl+Shift+F. After a while you hear for example "Scan done, 3 new: 3 Find Herbs".
3. Press F9 and open the Gathering category, then Find Herbs. Each node is listed with its distance and direction, for example "Find Herbs, seen, 85 yards, ahead left".
4. Press Enter on one. The [navigation window](navigation.md) opens, aimed at the node.
5. Walk. Any further herb coming into range is announced by its name: "Silverleaf". If someone picks the herb you are heading for, you hear "Peacebloom, gone".
6. After you pick the herb, scan again. The result says "Nothing new nearby, 1 gone" or similar, and the node disappears from the list.

## Example: a town in a new area

1. Arrive at a town and stand still. Press Ctrl+Shift+F.
2. After a while you hear something like "Scan done, 9 new: 1 Innkeepers, 1 Flight Masters, 1 Mailboxes, 6 Unsorted".
3. Press F9, open NPCs and pick the kind you need, or open Unsorted for the dots that show whatever tracking is on (mostly quest givers). Press Enter on one to go there; on arrival you hear the NPC's real name.

## Diagnostic commands

You only need these for bug reports.

| Command | What it does |
|---------|--------------|
| `/wv mscan` | Same as Ctrl+Shift+F. |
| `/wv mscan list` | Opens a copyable window listing every seen entry with category, distance and map position. |
| `/wv mscan clear` | Forgets every seen entry and the walking memory. You hear "Seen entries cleared". |
| `/wv mscan log` | Shows how the last scan went and the log of the walking announcements. The log is also saved in the saved variables file after `/reload`. |
| `/wv mscan walk` | Shows what the walking check currently remembers. |
| `/wv mscan raw` | Takes one unprocessed reading of the minimap for debugging, for the day the game changes the way dots are named. After /reload the result is in the file `WTF\Account\<account>\SavedVariables\WowVision.lua` (WowVisionDump, minimapRaw), which you can send instead of copying the window. |
| `/wv mscan probe` | Measures the nearest placed dot of a kind you track at least 8 yards away: how wide it answers at several minimap sizes, with only its kind switched on and with every kind on. The result opens in a window and is saved as WowVisionDump, minimapProbe. Every question of the scan and the walking check is also saved, as WowVisionDump, minimapTrace, so a scanner problem can be looked into afterwards. |
| `/wv mscan sku` | Measures the scanner's ways of reading the minimap on the spot where you stand (takes about half a minute; stand still): the view radius, one read of the shrunk minimap, and the scan's and the walking check's searches, each compared with a slow full-size one. The result opens in a window and is saved as WowVisionDump, minimapSku. |

## Related pages

- [Scanner](scanner.md), where the results are listed.
- [Navigation](navigation.md), for walking to an entry.
- [Quests](quests.md), for how seen quest givers join the quest lists.
- [Alerts](../basics/alerts.md) and [Speech](../basics/speech.md), for voices.
