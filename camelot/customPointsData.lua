-- Custom points the addon ships for WoW: Forever (core/navigation/customPoints.lua). Each is handed to the player's
-- account list once, by its id; his own points, names and deletions are never touched. Positions in world yards on
-- UnitPosition's map. Add new points with a new id; never reuse or change an id once shipped.

local shipped = WowVision.customPoints.shipped

-- The five danger points on the way from Chillwind Camp to the Scarlet Monastery, Western Plaguelands, are named in
-- English and numbered in this file's order (user decision 2026-11-27); a player who already has them keeps the name
-- he has, since mergeShipped fills in only a point without a name.

-- A level 58 vulture ("Pestschwingengeier" in the German client, in neither the route data nor Questie) attacked a
-- level 34 player twice on that way (trial walks 2026-11-26, the fight starts the walk trace recorded).
shipped[#shipped + 1] = { id = "wv:forever:wpl-vulture-1", kind = "danger", x = 1198.2, y = -1116.0, map = 0,
    name = "Monster on the shortcut to the monastery 1" }
shipped[#shipped + 1] = { id = "wv:forever:wpl-vulture-2", kind = "danger", x = 1183.6, y = -1137.0, map = 0,
    name = "Monster on the shortcut to the monastery 2" }

-- The next walk (2026-11-27 00:00), same way: a vulture attacked again further south-west (the fight start), then a
-- second fight with an unknown creature and the death spot; no monster of any zone's data within 80 yd of the three.
shipped[#shipped + 1] = { id = "wv:forever:wpl-vulture-3", kind = "danger", x = 1087.2, y = -1140.8, map = 0,
    name = "Monster on the shortcut to the monastery 3" }
shipped[#shipped + 1] = { id = "wv:forever:wpl-unknown-1", kind = "danger", x = 1247.3, y = -1023.9, map = 0,
    name = "Monster on the shortcut to the monastery 4" }
shipped[#shipped + 1] = { id = "wv:forever:wpl-unknown-2", kind = "danger", x = 1289.7, y = -990.7, map = 0,
    name = "Monster on the shortcut to the monastery 5" }

-- Blocked passages: links of WowNav's network the player cannot get through in the game. The walk of 2026-11-27
-- 00:16 got stuck 17 times on a rock between Chillwind Camp and the Scarlet Monastery (12.6 yd up over 22.7 yd onto a
-- rock top, then down again; the first trial walk of 2026-11-26 got stuck there too). Every route puts a penalty on
-- them while their waypoints still lie at these positions (other route data: left out). Names: short English
-- descriptions for the Custom Points list (a player who had a passage without a name gets it filled in once).
shipped[#shipped + 1] = { id = "wv:forever:wpl-rock-1", kind = "blocked", map = 0, name = "Chillwind rock link 1",
    a = 14220006522, ax = 1164.8, ay = -1201.3, b = 14220006538, bx = 1177.1, by = -1182.2, x = 1171.0, y = -1191.8 }
shipped[#shipped + 1] = { id = "wv:forever:wpl-rock-2", kind = "blocked", map = 0, name = "Chillwind rock link 2",
    a = 14220006538, ax = 1177.1, ay = -1182.2, b = 14220006580, bx = 1206.2, by = -1182.5, x = 1191.7, y = -1182.4 }
-- The next walk (00:30) went over the same rock top on parallel links (14220006547-6551-6582): the rock top carries a
-- dense mesh of links, so the whole top is a blocked spot (links touching a waypoint within 12 yd and 8 yd of 81.5 yd
-- height; the foot of the rock lies at about 69 yd and is not hit).
shipped[#shipped + 1] = { id = "wv:forever:wpl-rock-top", kind = "blocked", map = 0, x = 1185.5, y = -1182.0, z = 81.5,
    radius = 12, name = "Chillwind rock top" }
-- The walk of 00:43: a slope past the water north-east of the rock where the player kept falling and sliding for
-- about 20 s (links 14220012999 - 13030 - 13033 - 13078, 11 yd down over 11 yd), and the bank the next route tried to
-- leave the water by (links 14220013138 - 13090 - 13105, blocked from the water and from the bank).
shipped[#shipped + 1] = { id = "wv:forever:wpl-slope-1", kind = "blocked", map = 0, x = 1446.0, y = -995.0, z = 78.0,
    radius = 10, name = "Chillwind slope" }
shipped[#shipped + 1] = { id = "wv:forever:wpl-bank-1", kind = "blocked", map = 0, x = 1450.0, y = -975.0, z = 57.0,
    radius = 8, name = "Chillwind bank" }
-- The walk of 2026-12-01 12:22 (outpost avoidance off, safety 30): past the rock on its west side the route turned
-- at waypoint 14220006450 (1156.1, -1233.4) onto the 76 yd link to 14220006591. A rock rises 4.2 yd within 0.7 yd of
-- that link's start (waypoint 14220006509), and the ground falls 12 yd within 15 yd to the east into the pond. The
-- player, facing the waypoint, slid along the rock into the pond (1179, -1212) and could not get out; the walk of
-- 2026-11-26 fell in at the same place. The spot holds 6450 and the three waypoints beside it (6451, 6452, 6453).
-- Offline the route from Chillwind Camp then goes west of the pond (6474 - 6480 - 6590 - 6591), 19 yd shorter, with
-- the same danger.
-- The walk of 2026-12-01 12:42 slid down the same slope again on parallel waypoints just outside both spots above:
-- 14220013025 (10.6 yd from the slope's centre), 13077 (6 yd, but 10.6 yd below its height, outside the band) and
-- 13096 (11 yd from the bank's centre); the player ended in the water at 1449-1456, -969 and died there. One spot
-- over the whole slope, without a height (no cave or bridge there): radius 16 around 1452, -992 holds all four
-- waypoints of that descent (13025 at 15 yd, 13077 at 2 yd, 13096 at 14 yd; 13105 lies 23 yd off and keeps its
-- other links). Offline from the pond the route then leaves the slope out (comfort 60).
shipped[#shipped + 1] = { id = "wv:forever:wpl-slope-2", kind = "blocked", map = 0, x = 1452.0, y = -992.0,
    radius = 16, name = "Chillwind slope, whole descent" }
shipped[#shipped + 1] = { id = "wv:forever:wpl-pond-edge", kind = "blocked", map = 0, x = 1156.1, y = -1233.4,
    z = 65.5, radius = 3, name = "Chillwind pond edge" }
