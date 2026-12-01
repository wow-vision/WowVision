-- Base64 and zlib (RFC 1950 and 1951) decoding in plain Lua 5.1, for the headless tests and the offline tools of
-- this folder: the packed bump data (tools/bumps/pack.lua) is zlib-compressed and Base64-coded, and the game unpacks
-- it with its own C_EncodingUtil (core/navigation/bumpLogic.lua). Only arithmetic, no bit library, so LuaJIT and
-- Lua 5.4 run it alike.
--
--   local inflate = dofile("tools/bumps/inflate.lua")
--   local text = inflate(base64Text)

local floor, byte, char, concat, unpackList = math.floor, string.byte, string.char, table.concat, unpack or table.unpack

local pow2 = {}
for i = 0, 32 do
    pow2[i] = 2 ^ i
end

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local b64 = {}
for i = 1, 64 do
    b64[byte(B64, i)] = i - 1
end

local function base64(text)
    text = text:gsub("[^%w%+/]", "")
    local out, n = {}, 0
    for i = 1, #text, 4 do
        local a, b, c, d = byte(text, i, i + 3)
        local v = b64[a] * 262144 + b64[b] * 4096 + (c and b64[c] or 0) * 64 + (d and b64[d] or 0)
        local x1, x2, x3 = floor(v / 65536), floor(v / 256) % 256, v % 256
        n = n + 1
        if d then
            out[n] = char(x1, x2, x3)
        elseif c then
            out[n] = char(x1, x2)
        else
            out[n] = char(x1)
        end
    end
    return concat(out)
end

local LBASE = { 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163,
    195, 227, 258 }
local LEXT = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 }
local DBASE = { 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073,
    4097, 6145, 8193, 12289, 16385, 24577 }
local DEXT = { 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 }
local ORDER = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 }

-- A canonical Huffman code from its code lengths (lengths[0 .. n - 1]) as a lookup table over the next `max` bits
-- as read (least significant first): sym[k], len[k].
local function build(lengths, n)
    local count, max = {}, 0
    for l = 0, 15 do
        count[l] = 0
    end
    for s = 0, n - 1 do
        local l = lengths[s] or 0
        count[l] = count[l] + 1
        if l > max then
            max = l
        end
    end
    count[0] = 0
    local nextCode, code = {}, 0
    for l = 1, 15 do
        code = (code + count[l - 1]) * 2
        nextCode[l] = code
    end
    local sym, len = {}, {}
    for s = 0, n - 1 do
        local l = lengths[s] or 0
        if l > 0 then
            local c = nextCode[l]
            nextCode[l] = c + 1
            local r = 0
            for _ = 1, l do
                r = r * 2 + c % 2
                c = floor(c / 2)
            end
            for k = r, pow2[max] - 1, pow2[l] do
                sym[k], len[k] = s, l
            end
        end
    end
    return { sym = sym, len = len, max = max }
end

local fixedLit, fixedDist
do
    local l = {}
    for s = 0, 143 do
        l[s] = 8
    end
    for s = 144, 255 do
        l[s] = 9
    end
    for s = 256, 279 do
        l[s] = 7
    end
    for s = 280, 287 do
        l[s] = 8
    end
    fixedLit = build(l, 288)
    local d = {}
    for s = 0, 29 do
        d[s] = 5
    end
    fixedDist = build(d, 30)
end

local function inflate(data)
    local pos, buf, cnt = 3, 0, 0
    local cmf, flg = byte(data, 1, 2)
    assert(cmf and cmf % 16 == 8 and (cmf * 256 + flg) % 31 == 0 and floor(flg / 32) % 2 == 0, "not zlib data")

    local function need(n)
        while cnt < n do
            buf = buf + (byte(data, pos) or 0) * pow2[cnt]
            pos = pos + 1
            cnt = cnt + 8
        end
    end
    local function bits(n)
        need(n)
        local v = buf % pow2[n]
        buf = (buf - v) / pow2[n]
        cnt = cnt - n
        return v
    end
    local function decode(h)
        need(h.max)
        local k = buf % pow2[h.max]
        local l = h.len[k]
        assert(l, "bad Huffman code")
        buf = (buf - buf % pow2[l]) / pow2[l]
        cnt = cnt - l
        return h.sym[k]
    end

    local out, n = {}, 0
    repeat
        local final, kind = bits(1), bits(2)
        if kind == 0 then
            bits(cnt % 8)
            local len = bits(16)
            bits(16)
            for _ = 1, len do
                n = n + 1
                out[n] = bits(8)
            end
        else
            local lit, dist = fixedLit, fixedDist
            if kind == 2 then
                local hlit, hdist, hclen = bits(5) + 257, bits(5) + 1, bits(4) + 4
                local cl = {}
                for i = 1, hclen do
                    cl[ORDER[i]] = bits(3)
                end
                local clh = build(cl, 19)
                local lengths, i = {}, 0
                while i < hlit + hdist do
                    local s = decode(clh)
                    if s < 16 then
                        lengths[i] = s
                        i = i + 1
                    else
                        local rep, v = 0, 0
                        if s == 16 then
                            assert(i > 0, "repeat with no length before")
                            rep, v = 3 + bits(2), lengths[i - 1]
                        elseif s == 17 then
                            rep = 3 + bits(3)
                        else
                            rep = 11 + bits(7)
                        end
                        for _ = 1, rep do
                            lengths[i] = v
                            i = i + 1
                        end
                    end
                end
                local dl = {}
                for s = 0, hdist - 1 do
                    dl[s] = lengths[hlit + s]
                end
                lit, dist = build(lengths, hlit), build(dl, hdist)
            elseif kind ~= 1 then
                error("bad block type")
            end
            while true do
                local s = decode(lit)
                if s < 256 then
                    n = n + 1
                    out[n] = s
                elseif s == 256 then
                    break
                else
                    s = s - 256
                    local len = LBASE[s] + bits(LEXT[s])
                    local d = decode(dist) + 1
                    local back = DBASE[d] + bits(DEXT[d])
                    for _ = 1, len do
                        n = n + 1
                        out[n] = out[n - back]
                    end
                end
            end
        end
    until final == 1

    local parts = {}
    for i = 1, n, 4096 do
        parts[#parts + 1] = char(unpackList(out, i, math.min(i + 4095, n)))
    end
    return concat(parts)
end

return function(text)
    return inflate(base64(text))
end
