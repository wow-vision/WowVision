-- The packed form of the bump data (tools/bumps/pack.lua writes it, core/navigation/bumpLogic.lua reads it): a zone
-- file keeps in plain Lua only what finding the zone needs (its frame, its chunks, the rooms' fingerprint); the rest
-- is one text, zlib-compressed and Base64-coded, which the game unpacks with its own C_EncodingUtil when the player
-- enters the zone. The names of a client's zones are one list (names.lua of the client folder), the zones hold
-- numbers into it.
--
-- The text, one field to a line ("<field>\t<value>"):
-- - objects: the objects grouped by room (0 outdoors), per group the room, the count, then per object x, y (each as
--   the step from the object before it in the group, the first from 0), half length, half width, angle, name;
--   sorted by x and y within the group, so the steps stay small. All in tenths of a yard and degrees, as before.
-- - objectNames, interiorNames, interiorWalls, structNames, roomAreas: per entry the number of its name in the
--   client's list (0: none).
-- - interiors, rooms, doors, structCells, waterStructs: numbers as in the plain form (tools/bumps/README.md).
-- - ofTemplate: the number of the "<wall> of <building>" template in the client's list.
-- The client's list (names.lua, the same packing): one name to a line, its English, German and French separated
-- by the character 31 (an empty one falls back to English).

local compact = {}

local SEP = "\31"
compact.SEP = SEP
compact.LOCALES = { "enUS", "deDE", "frFR" }
compact.NAME_FIELDS = { "objectNames", "interiorNames", "interiorWalls", "structNames", "roomAreas" }

local function numbers(text)
    local out = {}
    for v in (text or ""):gmatch("%S+") do
        out[#out + 1] = tonumber(v)
    end
    return out
end

-- A zone file of the plain form read into its table (the file calls WowVision.bumpLogic.addZone).
function compact.load(text)
    local zone
    local env = { WowVision = { bumpLogic = { addZone = function(z)
        zone = z
    end } } }
    local chunk = assert((loadstring or load)(text))
    if setfenv then
        setfenv(chunk, env)
    else
        chunk = assert(load(text, "zone", "t", env))
    end
    chunk()
    return zone
end

-- The client's name list: compact.newNames(), then names:index(lists, i) for each name.
function compact.newNames()
    local names = { list = {}, at = {} }
    -- the number of entry i of per-locale lists ({ enUS = {...}, deDE = {...} }), 0 for none
    function names:index(lists, i)
        local parts, any = {}, false
        for k, locale in ipairs(compact.LOCALES) do
            local v = lists and lists[locale] and lists[locale][i] or ""
            parts[k] = v
            any = any or v ~= ""
        end
        if not any then
            return 0
        end
        local key = table.concat(parts, SEP)
        local n = self.at[key]
        if n == nil then
            n = #self.list + 1
            self.list[n] = key
            self.at[key] = n
        end
        return n
    end
    function names:text()
        return table.concat(self.list, "\n")
    end
    return names
end

-- The highest entry number of per-locale lists (sparse ones too).
local function entries(lists)
    local max = 0
    for _, list in pairs(lists or {}) do
        for k in pairs(list) do
            if type(k) == "number" and k > max then
                max = k
            end
        end
    end
    return max
end

local function join(list)
    local out = {}
    for i, v in ipairs(list) do
        out[i] = v == math.floor(v) and string.format("%d", v) or string.format("%.14g", v)
    end
    return table.concat(out, " ")
end

-- The packed text of a zone table of the plain form; names: the client's list (compact.newNames()).
function compact.payload(zone, names)
    local lines = {}
    -- objects by room, then x, then y
    local v = numbers(zone.objects)
    local rows = {}
    for i = 1, #v - 6, 7 do
        rows[#rows + 1] = { v[i + 6], v[i], v[i + 1], v[i + 2], v[i + 3], v[i + 4], v[i + 5] }
    end
    table.sort(rows, function(a, b)
        for k = 1, 7 do
            if a[k] ~= b[k] then
                return a[k] < b[k]
            end
        end
        return false
    end)
    local out, k = {}, 1
    while k <= #rows do
        local room, j = rows[k][1], k
        while j <= #rows and rows[j][1] == room do
            j = j + 1
        end
        out[#out + 1] = room
        out[#out + 1] = j - k
        local px, py = 0, 0
        for r = k, j - 1 do
            local row = rows[r]
            out[#out + 1] = row[2] - px
            out[#out + 1] = row[3] - py
            for c = 4, 7 do
                out[#out + 1] = row[c]
            end
            px, py = row[2], row[3]
        end
        k = j
    end
    lines[#lines + 1] = "objects\t" .. join(out)
    for _, field in ipairs(compact.NAME_FIELDS) do
        local lists, idx = zone[field], {}
        for i = 1, entries(lists) do
            idx[i] = names:index(lists, i)
        end
        lines[#lines + 1] = field .. "\t" .. join(idx)
    end
    for _, field in ipairs({ "interiors", "rooms", "doors", "structCells" }) do
        lines[#lines + 1] = field .. "\t" .. (zone[field] or "")
    end
    lines[#lines + 1] = "waterStructs\t" .. join(zone.waterStructs or {})
    lines[#lines + 1] = "ofTemplate\t" .. names:index(zone.ofTemplate and {
        enUS = { zone.ofTemplate.enUS }, deDE = { zone.ofTemplate.deDE }, frFR = { zone.ofTemplate.frFR },
    }, 1)
    return table.concat(lines, "\n")
end

-- The packed zone file around its compressed text (`packed`, Base64): the plain form's header lines kept.
function compact.zoneFile(plainText, packed)
    local out = {}
    for line in plainText:gmatch("[^\n]+") do
        if line:match("^%-%- Generated") or line:match("^WowVision%.bumpLogic%.addZone") or line:match("^    key = ")
            or line:match("^    roomsId = ") or line:match("^    chunks = ") then
            out[#out + 1] = line
        end
    end
    out[#out + 1] = '    packed = "' .. packed .. '",'
    out[#out + 1] = "})"
    out[#out + 1] = ""
    return table.concat(out, "\n")
end

-- The client's names file around its compressed list.
function compact.namesFile(packed)
    return "-- Generated by tools/bumps/pack.lua: the names of this client's bump data (tools/bumps/compact.lua); do"
        .. " not edit.\nWowVision.bumpLogic.addNames(\"" .. packed .. "\")\n"
end

-- A packed file split into what lies around the compressed text and the compressed text itself.
function compact.split(fileText)
    local s, e, packed = fileText:find('packed = "([%w%+/=]*)"')
    if s == nil then
        s, e, packed = fileText:find('addNames%("([%w%+/=]*)"')
    end
    if s == nil then
        return fileText, nil
    end
    return fileText:sub(1, s) .. fileText:sub(e), packed
end

return compact
