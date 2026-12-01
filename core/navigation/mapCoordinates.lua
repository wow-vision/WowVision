-- Typed coordinates (F10's search field, /beacon, the custom points), in one place so every input of coordinates takes the same forms:
--   "45.2 63.1"            map percent of the zone the player is in (the numbers maps and guides give)
--   "world 1198.2 -1116"   world yards, the convention of UnitPosition
--   "/way 45.2 63.1"       a guide's waypoint command; a zone name or "#map" after "/way" and words after the numbers
--                          are left out (the numbers count for the player's current map)
-- The usual rule of number fields that take either decimal mark (2026-12-01):
--   1. Marks that cannot be a decimal split the two numbers: spaces, a semicolon, a slash, a comma with a space on
--      either side, and (map percent only) a dash between digits.
--   2. Inside a number both "." and "," are the decimal mark ("45,2" = "45.2").
--   3. Without such a mark ("45,2,63,1", "45.2,63.1", "45,63") every "," (map percent also "-") is tried as the split;
--      a "." never splits. Exactly one split leaving two valid numbers is taken, anything else is refused, never
--      guessed ("45,2,63" could be 45.2 and 63 or 45 and 2.63).
-- F10's coordinate row says the numbers as understood. parse is pure Lua (headless tests); toWorld asks the game.

local mapCoordinates = {}
WowVision.mapCoordinates = mapCoordinates

-- A number with an optional decimal point or comma (and a sign for world yards); nil otherwise.
local function number(text, signed)
    local pattern = signed and "^%-?%d+$" or "^%d+$"
    local decimal = signed and "^%-?%d+[%.,]%d+$" or "^%d+[%.,]%d+$"
    if text:match(pattern) == nil and text:match(decimal) == nil then
        return nil
    end
    return tonumber((text:gsub(",", ".")))
end

-- One run of text without spaces: the single split (rule 3) that leaves two numbers; nil when none or several.
local function splitRun(run, signed)
    local found
    for i = 2, #run - 1 do
        local c = run:sub(i, i)
        if c == "," or (c == "-" and not signed) then
            local a, b = number(run:sub(1, i - 1), signed), number(run:sub(i + 1), signed)
            if a ~= nil and b ~= nil then
                if found ~= nil then
                    return nil
                end
                found = { a, b }
            end
        end
    end
    if found == nil then
        return nil
    end
    return found[1], found[2]
end

-- Returns "map" | "world", a, b; nil when the text is not two numbers (or map percent outside 0 to 100).
function mapCoordinates.parse(text)
    if type(text) ~= "string" then
        return nil
    end
    text = text:match("^%s*(.-)%s*$")
    -- a guide's "/way [#map] [zone] x y [description]"
    local way = text:match("^/[Ww][Aa][Yy]%s+(.*)$")
    if way ~= nil then
        way = way:gsub("^#%d+%s+", "")
        local numbers = way:match("^[^%d%-]-%s*(%-?%d.*)$")
        if numbers == nil then
            return nil
        end
        -- words after the two numbers: the description
        text = numbers:gsub("%s+[^%s%d%-][^%d]*$", "")
    end
    local mode = "map"
    local rest = text:match("^[Ww][Oo][Rr][Ll][Dd]%s+(.*)$")
    if rest ~= nil then
        mode = "world"
        text = rest
    end
    local signed = mode == "world"
    -- rule 1: the marks that only split, as one space
    local spaced = text:gsub("%s*[;/]%s*", " "):gsub("%s+,%s*", " "):gsub(",%s+", " ")
    if not signed then
        spaced = spaced:gsub("(%d)%s*%-%s*(%d)", "%1 %2")
    end
    spaced = spaced:match("^%s*(.-)%s*$")
    local a, b
    local first, second = spaced:match("^(%S+)%s+(%S+)$")
    if first ~= nil then
        a, b = number(first, signed), number(second, signed)
    elseif spaced:find("%s") == nil then
        a, b = splitRun(spaced, signed)
    end
    if a == nil or b == nil then
        return nil
    end
    if mode == "map" and (a > 100 or b > 100) then
        return nil
    end
    return mode, a, b
end

-- Map percent of the zone map the player is on -> world x, y (UnitPosition's convention) and the map
-- GetWorldPosFromMapPos names (nil when it names none). Nil when the game gives no position.
function mapCoordinates.toWorld(xPercent, yPercent)
    local uiMap = C_Map.GetBestMapForUnit("player")
    if uiMap == nil then
        return nil
    end
    local map, worldPos = C_Map.GetWorldPosFromMapPos(uiMap, CreateVector2D(xPercent / 100, yPercent / 100))
    if worldPos == nil then
        return nil
    end
    local x, y = worldPos:GetXY()
    return x, y, map
end
