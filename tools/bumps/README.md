# Bump data tools

The bump module (`core/navigation/bumps.lua`, logic in `core/navigation/bumpLogic.lua`) says what the player bumps
into: the object in the way, outdoors the wall of the building or structure ahead, indoors "wall". It reads the
bump data in `mapdata/bumps/<client>/`, one plain Lua file per zone. These tools write that data and measure how
well the module does with it. Everything runs offline with LuaJIT (Lua 5.1, the game's rules), from the repo root,
and prints plain text.

## Asking from another module

`WowVision.bumpLogic` answers other modules too (a route that should go around objects, for one). The zone of the
asked position is read in when needed.

- `bumpLogic.objectsNear(map, x, y, radius, which)`: the objects within `radius` yards, nearest first.
- `bumpLogic.objectOnLine(map, x1, y1, x2, y2, clearance, which)`: the first object a straight path passes within
  `clearance` yards of, with `along` (yards from the start) and `distance` (0: the path crosses it); nil for none,
  or where the path leaves the start's zone (ask in pieces).

`map` and the positions are what `UnitPosition("player")` gives. `which`: nil every object, 0 the outdoor ones, a
room id that room's. An object comes as a table: `x`, `y`, `halfLength`, `halfWidth`, `angle` (radians, the long
axis), `name` (in the game's language), `room` (0 outdoors), `distance`. Footprints are boxes around the part of
the model's collision mesh at body height (a tree's holds its trunk, not its crown): enough to tell that something
stands in the way, not exact collision.

## Where the data comes from

The chain, from the game's files to the addon:

1. **Export** (not in this repository): the wv-surroundings tools read each client's own map files offline (terrain,
   buildings with their rooms and doorways, objects; the AreaTable and WMOAreaTable database tables) and write
   the surroundings data, the public WowVision_Surroundings repository
   (https://github.com/JeanStiletto/WowVision_Surroundings), one folder per client (`era/`, `tbc/`, `forever/`),
   zone files in format 4 (a Lua header with the zone's frame, then JSON text). The export tools change with
   every round of the surroundings work and are published with the surroundings module. Object names come
   from the model file names (the community listfile) with a word list per language.
   The zones without a surroundings export come from a **bump-only export** of the same tools
   (`tools/bumpzone.py`): every open-world zone of the client, only its objects, buildings, rooms and doorways (no
   structures: outdoors the module then says a plain "wall"), the same format 4, with each zone's chunk mask. It is
   kept in the same public repository, in each client's `bumps/` folder (`zones/`, `masks/`); the game does not
   load that folder, only this pack step reads it.
2. **Pack** (`pack.lua`, here): keeps of each zone only what naming a bump needs, compresses it and writes it as
   Lua into `mapdata/bumps/<client>/`, with the client's name list (`names.lua`) and a `data.xml` per client that
   `vanilla/`, `tbc/` and `camelot/modules.xml` include. Mists and Retail have no data yet: the module loads there
   and says nothing.
3. **Game**: a zone's packed text is registered at login; only while the player is in the zone it is unpacked by
   the game's own `C_EncodingUtil` (Base64, then zlib) and read into tables (`bumpLogic.unpack`). The module logs
   how long that took per zone in `WowVisionDump.bumpsUnpack`.

Only static things that are on screen for everyone are in the data: the objects, buildings and structures of the
world, and the names of places the game shows.

## What a zone file holds

In plain Lua only what finding the zone needs: its frame (`key`, `label`, `map`, `top`, `left`, `cell`, `rows`,
`cols`), `chunks` and `roomsId` (below). Everything else is one text in `packed`, zlib-compressed (level 9) and
Base64-coded; `compact.lua` describes it field by field. Unpacked, its lists are numbers separated by spaces:

- `objects`: grouped by room (0 outdoors): per group the room, the count, then per object x, y (tenths of a yard,
  each the step from the object before it in the group; sorted by x and y, so the steps stay small), half length,
  half width (tenths), angle of the long axis (degrees), name number.
- `objectNames`, `interiorNames`, `interiorWalls`, `structNames`, `roomAreas`, `ofTemplate`: numbers into the
  client's name list (`names.lua`, packed the same way: one name to a line, its English, German and French; an
  empty one falls back to English; 0: no name).
- `interiors`: per building its frame, ox, oy, scale, m00, m01, m10, m11 (world x = ox - scale * (m00 vx + m01 vy),
  world y = oy - scale * (m10 vx + m11 vy)).
- `rooms`: per room its building, its hall map (the UI map of a hall the game calls outdoors, 0 none), the count of
  box values and the floor boxes (x0 y0 x1 y1 in the building's frame), the count of outline values (0 or 4) and
  the outline box.
- `doors`: per doorway room a, room b (0 outside), building, x, y, the plane's normal nx ny, side, half width.
- `structCells`, `waterStructs`: the floor cells of structures (gates, city walls, bridges) as runs along a grid
  row (row, column, count, structure); water edges are no wall.
- `chunks`: the map chunks (33.3 yd squares of the game's terrain) that are the zone's, as runs "row column count"
  with row = floor(x / 33.33) + 1 and column = floor(y / 33.33) + 1 of a point in it. The frames of neighbouring zones
  overlap; `bumpLogic.findZone` takes the zone whose chunks hold the spot. A zone without `chunks` holds its whole
  frame.
- `roomsId`: a fingerprint of the rooms and doorways. A room kept over a reload, or handed over by another module
  (`bumps:setRoomSource`), counts only while it is the same.

## pack.lua: write the data

The pack compresses with `deflate.py` (Python's zlib: LuaJIT has none; the launcher is `py` on Windows, `python3`
elsewhere, or `WV_PYTHON`), and checks every result by unpacking it again with `inflate.lua`, a plain Lua decoder
that the headless tests and these tools use in place of the game's.

```
luajit tools/bumps/pack.lua <WowVision_Surroundings folder> [--extra <bump-only export folder>]
luajit tools/bumps/pack.lua <WowVision_Surroundings folder> [--extra <bump-only export folder>] --check
```

The first writes every client folder it finds; the second only reports stale or orphaned files and exits with 1
when there are any (a data commit that changes no room or object leaves the files as they are; a file counts as up
to date when it unpacks to the same text, whatever zlib build packed it). The zones of the
bump-only export (`<client>/bumps/` of the surroundings data) are packed too; a zone the surroundings data has is
taken from there. `--extra` names a fresh bump-only export instead (its `<client>/` folders), to try it before it is
committed to the data repository. From either source:

- `masks/<zone>.txt`: the zone's chunk mask (`chunks` above).
- `obstacles/<zone>.txt` (bump-only export only): building obstacles for a zone whose surroundings file has none
  yet, per obstacle "x y halfLength halfWidth angle room" (tenths of a yard, degrees). Each is kept only where its
  centre lies on a floor box of its room (1 yd margin), which guards against rooms numbered otherwise.

Building obstacles are free-standing solid pieces of a building's own model inside a room (the counters of
Stormwind's bank, a pillar standing in a hall): at walking height (0.4 to 2 yd over the floor) solid, with that
floor on at least 90 % of the half-yard cells round them, at least 1 yd on the short side and at most 15 yd on the
long side (shorter is a sliver of a wall's detail, longer a room's own wall with floor on both sides). The model
names no parts, so they are called "obstacle".

## stacked.lua: the worst case on stacked floors

```
luajit tools/bumps/stacked.lua <client> [locale]
```

The game gives no height, so where floors lie on top of each other the module follows the room the player walked
into through a doorway. With the room unknown (after a hearthstone into a building), the objects of every room on
that spot count. This tool pushes toward every indoor object from 1 yd away on eight sides with the room unknown
and counts how often an object of another floor is named. It is the bound, not the usual case.

## replay.lua: logged walks through the room tracker

```
luajit tools/bumps/replay.lua <client> <walk log> [locale]
```

How often the tracker knows the room on real walks, how often it is unsure on stacked floors, and whether its
hall state agrees with the log's. The walk log format is in the tool's header (a trail of points every 2 yd with
the game's indoors flag, UI map and subzone). The locale is the game's language of the walk: the subzone names are
compared in it.

## cost.lua: memory and time

```
luajit -joff tools/bumps/cost.lua <client>
```

Per zone the index's memory once unpacked, the unpack time and a lookup's time.

## Checking a walk in the game

The module keeps the last 200 bumps it named in the saved variable `WowVisionDump.bumps` (written at a reload or a
logout): date and time, zone, x and y, the room it held (nil: unknown), whether it counted the player inside, the
rooms whose objects counted, and the text said. A bump that named the wrong thing can be looked up there: its
position against the zone's rooms and objects in `mapdata/bumps/<client>/`.

## Results on 2026-11-07 (TBC Anniversary data)

- stacked.lua: another floor's object would be named in 0 to 7.3% of all pushes (Elwynn 3.7%, Dun Morogh 0.9%,
  the Undercity 4.6%, Teldrassil 7.3%), only with the room unknown.
- replay.lua over 26,927 logged trail points (11,106 inside, a German client): room known 98.8%, unknown on stacked
  floors 1.2%; hall state agreeing at 6,131 points, 125 only the log's, 31 only the tracker's.
- cost.lua (JIT off): index 0.2 to 2.4 MB per zone, unpack 2 to 16 ms, a lookup some microseconds.

## Known limits

- No floor heights: the tracker knows rooms, not floors. A module with floor heights can hand its room over
  (`bumps:setRoomSource`).
- A ramp's or stairs' side is not named (it needs the surroundings' place grid); a module that has it can give the
  wall text (the same hook).
- Object names are only as good as the model names: a few are generic ("object").
- Server-spawned game objects (mailboxes, chairs, chests, ore veins) are not in the map files and not in the data.
  Measured on Forever 2026-11-24: a mailbox holds the player, the inns' chairs do not (walked through at full run)
  although their models carry a collision mesh.
- An object of the neighbouring zone within reach of the border is not looked at (each object belongs to the zone
  its origin lies in).
