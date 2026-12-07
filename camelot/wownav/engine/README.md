# WowNav engine in WowVision

These seven files are Broesel33's WowNav engine, taken from the demo addon of his public data repository
(github.com/Broesel33/WoW_NavigationData, `DemoAddon/WowVisionNavigation/`). The commit they come from is named in
each file's first line. Broesel allowed WowVision to take whatever it needs from WowNav into WowVision; the data stays
in his repository (the submodule `mapdata/WoW_NavigationData`).

- `NavNetwork.lua`: decoder, continent graph, seams, attachment cells, A* search.
- `Guidance.lua`: arrival at a waypoint, gate line, angle bisector, height along a link, re-entry.
- `TargetCatalog.lua`: target contract (`Validate`), the continent's catalogues (`ActivateZones`) with the compact
  logical catalogue kept as it is (`ValidateCatalog`), and the list search over it (`Scan`, `Nearest`, `Materialize`).
- `TargetResolver.lua`: binding a target to the network (exact, approximate, ambiguous, levels).
- `DockNavigation.lua`: docks of the tram, ships and zeppelins: the waiting circle, the arrival text, the boarding
  orientation point, the noted counterpart dock (passive mode) and the turn key's target there.
- `TransitActivation.lua`: walk-in targets (portal, tram entrance): the proof, the prepoint, the capture circle.
- `FishingNavigation.lua`: fishing spots: the water point, the arrival text, the turn key's target and the direction
  tone.

What uses them: `../route.lua` (his route rules from `WowVisionNavigation.lua` and `ActionNavigation.lua`),
`../catalog.lua` (the destination list: his `Navigation.SearchTargets` and `WowVisionNavigationResolveListed`) and
`../module.lua` (with his zone loader's `PreloadNeighbours`), `../dock.lua` (what his core does around `DockNavigation`),
`../fishing.lua` (what his core does around `FishingNavigation`).

## Changes for WowVision

Keep this list current; everything else is his text, line for line (line endings LF).

- `NavNetwork.lua`, packed data: a zone file may be packed (`tools/wownav-pack.lua`): its text sits in
  `WVN7Src` / `WVN7LogicalSrc` / `WVN7DynSrc` and is compiled on first use (`Unpacked`, `IsPacked`,
  `ZoneAvailable`, `ZoneSource`, `LoadZone`, `N.LogicalTargets`, `N.DynTargets`, `N.DropTargets`). A raw table of a
  packed zone is freed after decoding. Unpacked files keep working.
- `NavNetwork.lua`, known misses: inside a job (`N.Job`), a plain search (no outpost avoidance) that ran out without its
  target keeps the set of waypoints it reached; `N.Route` answers "no route" at once for a later target none of whose
  options is in a set that holds all of the start's options (`reachCache`, `KnownUnreachable`; `Pass` returns that set
  on a miss). Same answers, measured on the real data: his floor check (`Prepare`, and our bands of cells) routes every
  candidate of a band, and since data 5b8b5f2 joins the zones, each miss searched the whole continent (Stormwind,
  a target over three floors: 990 misses of 376,767 waypoints each, 1.94 million test slices; with the sets 3,025).
  Since his cost comparison the check covers all starts and goals of a search and runs after the same-link check: a pair
  on one link is never answered from a set (on a one-way link the near end may be out of reach of the far end).
  `N.wholeMisses` and `N.knownMissAnswers` count both for the module's trail.
- `NavNetwork.lua`, closed water: `N.Route` drops a goal on a node that nothing can enter (`N.ClosedWater`: his flag
  `noExit`, no link in its zone in either direction, no seam, no action from it) and answers "no route" at once when
  no goal is left. His S10b keeps such nodes without links for the announcement; the field-mask choice of a cell may
  still offer one first (`ChooseAttachment`; `CellBindings` leaves noExit out of the others only), and each such goal
  searched the whole continent: a corpse run in the Wetlands marsh took 72 s in the game, 0.03 s offline with the
  check. In data 1f8530e: 1,265 such nodes, 911 of them a cell's attachment. `N.closedWaterGoals` counts them for
  the module's trail.
- `NavNetwork.lua`, memory: `N.UnloadZone`, `N.KeepZones` and the hook `N.onZoneUnloaded` drop decoded zones again
  (his core keeps every decoded zone for the session).
- `NavNetwork.lua`, decoding in steps: `N.LoadZoneInSteps(zoneId, budget, clock)` decodes a zone over several calls
  (a coroutine around `Unpacked` and `Decode`; `Chars`, `PrefixSum` and `Decode` take a `pause` function they call
  in their long loops) and answers true once the zone is attached. `N.loading` holds the unfinished zone;
  `N.UnloadZone` lets it go. The module's preloader uses it with 4 ms a frame: since data a9bf246 a big zone decodes
  in up to half a second (the Barrens: 693,671 links), which stopped the game at every zone border. The compile of
  the packed text cannot be split (about 75 ms for the Barrens). `N.LoadZone` still decodes in one piece.
- `NavNetwork.lua`, time slices: `N.Job(fn, ...)` runs any work that searches routes in a coroutine; the A* loop of
  `Pass` yields every 64 expansions once the frame's budget is used. `N.RouteJob` is `N.Job(N.Route, ...)`. No
  `pcall` may stand between a job and the search (Lua 5.1 cannot yield across it).
- `NavNetwork.lua`, repeated searches: inside a job (`N.Job`), `N.Route` answers a search it already answered with the
  same arguments (bindings by id, pools by members and approach lengths, foot-only, the penalty table) from a copy of
  the first answer (`routeCache`, `SearchKey`, `CopyAnswer`). Planning a route asked the same search twice: the
  resolver's `context.route` to the target's attachment, then `Route:planToNode` for the same pair (Orgrimmar to Thunder
  Bluff: 2 x 13 s in the tests' Lua). `N.repeatedSearches` counts them.
- `NavNetwork.lua`, speed of `Pass` (same costs, same order, same routes): `LinkFactor` once per flag and pass (a
  table instead of a call per link), the zone's arrays, the penalty row and the hostile table (`Blocked`) looked up
  once per expanded waypoint, the estimate of a waypoint read from its zone's arrays, and the way a waypoint was
  reached kept in two flat tables (`previous`, `via`) instead of a new table per improvement. A search made up to a few
  hundred thousand such tables, and the garbage collector walked all decoded zones (about 500 MB) again and again:
  Elwynn to Westfall 23 s before, 14 s after in the tests' Lua, 85 MB of garbage per search before, 37 MB after.
- `NavNetwork.lua`, the estimate with actions (`ActionBound`, used by `Pass`): his rule turns the straight-line estimate
  off while any decoded zone has an action, so every search in a capital with a portal, a tram or a lift expanded
  everything around its start. With the action ends of the whole data (`WVN7ActionEnds`, written by
  `tools/wownav-pack.lua` into `mapdata/WowNavPacked/actions.lua`: exact positions of both waypoints, cost, maps) the
  estimate is `hmin x min(straight line to the goal, straight line to the nearest shortcut start + E)`, E being the
  straight line from the nearest shortcut end on the goals' map to the goal; a shortcut is an action into another map
  or one cheaper than hmin times its straight line. It never overestimates and stays consistent, so the routes are the
  same (48 random pairs in capitals, across the tram and the Teldrassil portal, on foot and not: the same waypoints and
  costs); 2 to 3 times fewer waypoints searched there. Without `WVN7ActionEnds`, or with goals on two maps, his rule
  stays.
- `NavNetwork.lua`, routes on foot between maps: no seam joins two maps (0 of 3,042 in data a9bf246), so a foot-only
  route from one map to another is "no route" at once (`SharesMap`) instead of after a search of the whole continent.
- `NavNetwork.lua`, safe routes (his `/vn safety`, 72777e3): his danger tables, `Pass(..., danger)` and the safety
  passes of `N.Route` are taken as they are; in our `Pass` the danger is added in the loop over the links after the
  link cost (one test per link while the factor is 0, no table, no extra pass). `SearchKey` adds the factor and the
  `points` only while the factor is above 0, so a repeated search inside a job is answered as before when it is off.
  The module sets the factor from the setting Safe Routes (`N.SetSafety`), and `../route.lua` passes the player's and
  the target's position as `points` only while it is on.
- `NavNetwork.lua`, safe routes, less search work (2026-11-26/27): his weights `{30, 8, 2}` are `{30, 8}` (the 2 won
  none of eight measured routes). A safety pass gets the length limit (`Pass(..., danger)` with `danger.limit` =
  `SAFETY_RATIO` x the length of pass (a), the caller's own bound) and does not follow a link to a waypoint from which
  no route can fit: the length walked so far plus a lower bound of what is left (`LengthBound`: the straight line to
  the goal's waypoints, or over the action ends of `WVN7ActionEnds`, whose actions count 0 yd). `danger.cap` stops
  the pass above the cost the chosen route has in it (his pass without the limit never searched further). The passes
  stop once the chosen route has no danger left. Twelve routes in the Plaguelands and Alterac (safety 10, 30 and
  100): 1.5 to 11 times fewer waypoints searched than without the limit; 7 the same routes, 5 a route with less
  danger within the same limit (without the limit the pass's cheapest route was too long and counted for nothing).
  `N.SearchPass` is `Pass`, for the tests.
- `NavNetwork.lua`, safe routes, danger tables in steps (2026-11-26/27): `BuildDanger` builds the spawns and the
  grid, `DangerLinks` the links' danger yards from `danger.nextLink` on, resumable (256 links per clock check).
  `N.BuildDangerInSteps(zoneId, budget, clock)` builds a table in slices; the module's preloader builds the tables of
  the kept zones with it (the player's own zones first, 4 ms a frame, only with safe routes on and no search running,
  and no more once all are current). `DangerOf` finishes a half-done table: inside a job in slices that yield like the
  search, outside at once. `CurrentDanger` holds his rule when a table is kept or rebuilt.
- `NavNetwork.lua`, safe routes, a radius per spawn (2026-11-26/27): a spawn may bring `radius` (the danger source
  sets it; without one his `DANGER_RADIUS`). `danger.sr[i]` is the
  radius of spawn i, `danger.maxRadius` the largest; of two duplicates the larger radius stays. A spawn wider than
  `DANGER_RADIUS` lies in every grid cell within its radius minus `DANGER_RADIUS` and counts once per link (`cx0`,
  `cy0`), so the cells searched per link stay his. The start or target of a route leaves out the spawns within
  `DANGER_RADIUS` of it (or the spawn's own radius when smaller), and `EdgeDanger` then subtracts the whole yards the
  table counted for such a spawn. Without radii the tables are his.
- `TargetCatalog.lua`, safe routes, faction and level of a creature (trial 2026-11-26/27, Broesel decides): three
  hooks the module sets from Questie and the game (`../danger.lua`): `C.NpcFaction(entry)` -> "A" | "H" | "AH" | nil
  (friendly to neither) | false (cannot be said), `C.NpcLevel(entry)` -> its highest level | nil, `C.PlayerLevel()` ->
  the player's level | nil. `FactionDanger` judges a class by faction (with the player's faction from
  `N.PlayerFaction`): friendly to the other side only endangers whatever its kind (quest givers and guards are kind
  npc), a mob or creature friendly to neither endangers, friendly to the player's side or to both does not; a class it
  cannot judge keeps his kind rule. `HighLevelRadius` gives a creature at least `C.HIGH_LEVEL_GAP` (5) levels above the
  player the radius `C.HIGH_LEVEL_RADIUS` (45 yd) as its spawns' `radius`. `C:DangerSpawns` returns his token (the
  catalogue) while the result is his (the kinds mob and creature, no radius); otherwise `DangerToken`, one table per
  catalogue and fingerprint of the result (the dangerous class indices with their radii; it holds no reference to the
  catalogue). So a table is rebuilt exactly when the spawn list changes. The module sets the hooks once, when the
  network is indexed, and bumps `N.dangerGen` (deferred while a search runs), which only asks again, on game events
  and not by polling (user decision 2026-11-27): PLAYER_LEVEL_UP (its level is used while UnitLevel still gives the
  old one), PLAYER_ENTERING_WORLD (faction and level known; the first build) and the quest module's `events.ready`
  (Questie usable). Without the hooks everything is his.
- `NavNetwork.lua`, safe routes, the yards said (2026-12-01): his `safety_route_info` says the danger, the yards summed
  per spawn, so a stretch near three spawns counts three times (Chillwind Camp to the Scarlet Monastery: the 2665 yd
  shortest route was said as 3753 yd near monsters). `RouteNearYards` gives the yards within a spawn's radius with each
  stretch once (`ClipSpan` intervals merged per link; same links, radii, height band and left-out spawns as the
  danger), as `near` / `nearA` in the result of `N.Route`; the module says these. The search keeps his sum.
- `NavNetwork.lua`, fewest zone changes (WowVision's setting "As Few Zone Changes as Possible", default off,
  `N.SetFewestZoneChanges`): a hard rule above comfort, outposts and safety. In `Pass` every step from a waypoint of one
  zone to one of another (a seam, a seam point of another zone, an action) costs `N.ZONE_CHANGE_COST` (10^8) more, far
  more than any route on a continent costs; the estimate adds that cost times the fewest zone changes left
  (`ZoneChangeBound`: breadth first over the zones joined by a seam of the index or an action of `WVN7ActionEnds` and
  the decoded zones, in both directions, so it never overestimates; without `WVN7ActionEnds` a route that may take
  actions gets no estimate). The result's `cost` and `total` are without it, `zoneChanges` counts the changes (also
  while off). `N.Route`: pass (b) and the safety candidates never cross more zone borders than (a); when the way around
  an outpost crosses more than the way through, the route leads through (`outpost = "through"`). `SearchKey` adds "z"
  while on. A safety pass's `danger.cap` adds the cost of the chosen route's zone changes while on (the totals leave
  them out, the pass counts them). Silverpine, Hillsbrad border to Tirisfal border: off 2 changes (out into Hillsbrad
  and back), on 0.
- His walk-in portal as a link of the route (WowVisionNavigation.lua, 5a1290b) is in `../route.lua`, not here:
  `Route.triggerPoint` (his `WowVisionNavigationTriggerPoint`) and the leg's last waypoint in the trigger
  (`Route:begin`). His `PendingTriggerEntered` was already WowVision's `Route:walkInTransit`, and the exit zone of a
  teleport into a neighbouring zone is decoded by `Route:actionArrival`, so his `exitReady` change has no counterpart.
- `Guidance.lua`: `G.MinArrivalRadius` reads `G.arrivalMin` (WowVision's arrival distance, set by the module)
  instead of his saved variable `arrivalMin`; the wownav module writes the radius Alt-P picks there (0.1 to 20 yd,
  default 1; his default 0 = the data's radius alone).
- The seven files: a header line naming the source commit.

The same packing and reading are offered to Broesel's own pipeline (WowNav PR #1); if his repository ships packed
files, `tools/wownav-pack.lua` is no longer needed.

## Updating

1. Update the submodule `mapdata/WoW_NavigationData` and run `luajit tools/wownav-pack.lua`.
2. Compare his six files in `DemoAddon/WowVisionNavigation/` with the commit named in our headers
   (`git -C mapdata/WoW_NavigationData diff <old> <new> -- DemoAddon/WowVisionNavigation/<file>`); carry his changes
   over, keep the changes listed above, and update the header lines.
3. Check his `WowVisionNavigation.lua` and `ActionNavigation.lua` the same way for changes to the rules that
   `../route.lua` and `../catalog.lua` port, and his `ReadMe.txt` for format changes.
4. Run `luajit tools/headless-tests.lua`.
