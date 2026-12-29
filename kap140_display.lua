-- kap140_display.lua: the segment display. Takes the screen model the logic builds
-- (L.scr) and lights parts of kap140_layout.lua. No behaviour in here.
--   scr.all          every segment
--   scr.ul / uc      upper row: roll mode / pitch mode, 3 characters
--   scr.ll / lc      lower (armed) row, 3 characters
--   scr.digits       5 characters, scr.comma
--   scr.<flag>       the legends in FLAGS
-- Letter shapes: the figures of the Pilot's Guide.

local D = {}

-- parts: a..f usual seven, g = middle bar (g1 + g2 where the cell splits it), > = right half of the middle
-- bar only, h k = N diagonal, i l = centre bar, j m = the bow of the D
D.GLYPH = {
    ["0"] = "abcdef", ["1"] = "bc", ["2"] = "abged", ["3"] = "abgcd", ["4"] = "fgbc",
    ["5"] = "afgcd", ["6"] = "afgedc", ["7"] = "abc", ["8"] = "abcdefg", ["9"] = "abcdfg",
    ["-"] = "g", [" "] = "",
    A = "abcefg", D = "fejm", E = "adefg", F = "aefg", G = "acdef>", H = "bcefg", L = "def",
    N = "bcefhk", O = "abcdef", P = "abefg", R = "abefgk", S = "afgcd", T = "ail", V = "hkbc",
}
local CELLS = {
    ul = { "U1", "U2", "U3" }, uc = { "U4", "U5", "U6" },
    ll = { "L1", "L2", "L3" }, lc = { "L4", "L5", "L6" },
    digits = { "D1", "D2", "D3", "D4", "D5" },
}
local PARTS = { g = { "g", "g1", "g2" }, [">"] = { "g2" } }
local FLAGS = {
    comma = { "COMMA" }, arm_roll = { "ARM_ROLL" }, arm_pitch = { "ARM_PITCH" }, ap = { "AP", "AP_BOX" },
    pt = { "PT" }, trim_up = { "TRIM_UP" }, trim_dn = { "TRIM_DN" }, alert = { "ALERT" },
    fpm = { "FPM" }, ft = { "FT" }, hpa = { "HPA" }, inhg = { "IN", "HG" },
}

-- calls fn(element, stroke) for every lit part; fn(element, nil) = the whole element.
-- Returns the first character that cannot be shown in its cell, if any.
function D.each(scr, layout, fn)
    if scr.all then
        for name in pairs(layout.elements) do fn(name, nil) end
        return nil
    end
    local bad = nil
    for field, cells in pairs(CELLS) do
        local text = scr[field]
        if text then
            for i, cell in ipairs(cells) do
                local ch = text:sub(i, i)
                local g = D.GLYPH[ch == "" and " " or ch]
                if not g then bad = bad or (cell .. "=" .. ch) g = "" end
                for s in g:gmatch(".") do
                    local e, hit = layout.elements[cell], false
                    for _, part in ipairs(PARTS[s] or { s }) do
                        if e[part] then fn(cell, part) hit = true end
                    end
                    if not hit then bad = bad or (cell .. "=" .. ch) end
                end
            end
        end
    end
    for flag, els in pairs(FLAGS) do
        if scr[flag] then for _, e in ipairs(els) do fn(e, nil) end end
    end
    return bad
end

-- light spilling into the glass round a lit bar, redder than the bar, along the welded outline of each part
D.LOOK = {
    HALO_W = 0.16,                  -- mm. Narrower than the slits between the bars (0.195 at the narrowest), which must stay visible
    HALO_A = 0.75,                  -- its strength at the bar's edge, 0 = off
    HALO_TINT = { 1.0, 0.33, 0.02 },
    HALO_RINGS = { 0.35, 1 },       -- the rings, as parts of HALO_W; the strength falls with the square
}

-- the strips of one part, made at its first use: { halo strips }, { soft edges }. A strip = { { x, y, color }, ... }
local function strips(part, layout, rgb, make)
    local K, halo, soft = D.LOOK, {}, {}
    local h, w = layout.soft_mm * layout.px_mm / 2, K.HALO_W * layout.px_mm
    local function ring(e, r0, c0, r1, c1)          -- r: distance out of the outline, nil = the inner point
        local s, n = {}, #e / 6
        for i = 0, n do
            local o = (i % n) * 6
            for _, q in ipairs({ { r0, c0 }, { r1, c1 } }) do
                local r = q[1]
                if r then s[#s + 1] = { x = e[o + 3] + r * e[o + 5], y = e[o + 4] + r * e[o + 6], color = q[2] }
                else s[#s + 1] = { x = e[o + 1], y = e[o + 2], color = q[2] } end
            end
        end
        return s
    end
    local t = K.HALO_TINT
    for _, e in ipairs(part.edge) do
        soft[#soft + 1] = ring(e, nil, make(rgb[1], rgb[2], rgb[3], 1), h, make(rgb[1], rgb[2], rgb[3], 0))
        if K.HALO_A > 0 then
            local r0, a0 = nil, K.HALO_A
            for _, f in ipairs(K.HALO_RINGS) do
                local r1, a1 = w * f, K.HALO_A * (1 - f) ^ 2
                halo[#halo + 1] = ring(e, r0, make(t[1], t[2], t[3], a0), r1, make(t[1], t[2], t[3], a1))
                r0, a0 = r1, a1
            end
        end
    end
    return { halo = halo, soft = soft }
end

-- gl = { polygon = XPLMPolygon, strip = XPLMQuadstripc, color = XPLMMakeColor }; cache = a table the caller keeps
function D.draw(scr, layout, gl, rgb, cache)
    local lit = {}
    local bad = D.each(scr, layout, function(el, s)
        local e = layout.elements[el]
        if s then lit[#lit + 1] = e[s] else for _, part in pairs(e) do lit[#lit + 1] = part end end
    end)
    cache.on = cache.on or gl.color(rgb[1], rgb[2], rgb[3], 1)
    for i = 1, #lit do
        cache[lit[i]] = cache[lit[i]] or strips(lit[i], layout, rgb, gl.color)
        for _, s in ipairs(cache[lit[i]].halo) do gl.strip(s, #s) end
    end
    for i = 1, #lit do                               -- every bar over every halo
        for _, p in ipairs(lit[i]) do gl.polygon(cache.on, p, #p) end
        for _, s in ipairs(cache[lit[i]].soft) do gl.strip(s, #s) end
    end
    return bad
end

return D
