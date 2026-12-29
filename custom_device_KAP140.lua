--[[ XLua 2.0 ]]
-- Bendix/King KAP 140 autopilot computer (dual axis, altitude preselect) for X-Plane 12.
-- Copyright (c) 2026 Laminar Research.
--
-- It works X-Plane's own KAP 140 autopilot: type 7, chosen in Plane Maker. With any other type the unit
-- shows its altitude and baro, keys and knobs move, and nothing is sent to the autopilot.
--
-- Files (same folder):
--   custom_device_KAP140.lua  this file: commands, datarefs, cockpit device, flight loop
--                             (xLua runs the file named after its folder)
--   kap140_config.ini         settings
--   kap140_logic.lua          how the unit works (no X-Plane calls)
--   kap140_display.lua        which segments are lit, soft edges and halo
--   kap140_layout.lua         where every segment is (generated, do not edit)
--   kap140_motion.lua         how keys and knobs ease from one position to the next
--   3D/                       KAP140_screen.obj shows the device laminar_kap140
--
-- Names of commands and datarefs, prefix laminar/kap140/
--   key_<key>  (hold = held)          key_anim_<key>            0 up .. 1 down
--   knob_<knob>_cw / _ccw             knob_<knob>_angle         0 .. 360 deg
--   keys: ap hdg nav apr rev alt up dn arm baro      knobs: outer inner
--   key_light, annun_p, annun_r       0 .. 1, lettering and the P and R lamps
--   tone_disc, tone_alert             1 while that tone should sound (this script plays none)

require("XPLMDefs")
require("XPLMDataAccess")
require("XPLMDisplay")
require("XPLMPanelGraphics")
require("XPLMPlanes")
require("XPLMProcessing")
require("XPLMUtilities")

local SCRIPT_NAME = "custom_device_KAP140"
local PREFIX = "laminar/kap140/"

local function log(msg) print("[KAP140] " .. tostring(msg)) end

-----------------------------------------------------------------------------
-- Modules and config
-----------------------------------------------------------------------------

local function normalize(p) return ((p or ""):gsub("\\", "/")) end

local function discover_script_dir()
    local info = debug and debug.getinfo and debug.getinfo(1, "S")
    local src = info and info.source or ""
    if string.sub(src, 1, 1) == "@" then
        local d = normalize(string.sub(src, 2)):match("^(.*)/[^/]*$")
        if d and d ~= "" then return d end
    end
    local model = XPLMGetNthAircraftModel(0)
    local acf = type(model) == "table" and normalize(model.outPath or model[2]) or ""
    local dir = acf:match("^(.*)/[^/]*$") or "."
    for _, plugin in ipairs({ "xlua", "xlua2" }) do
        local d = dir .. "/plugins/" .. plugin .. "/scripts/" .. SCRIPT_NAME
        local f = io.open(d .. "/" .. SCRIPT_NAME .. ".lua", "r")
        if f then f:close() return d end
    end
    return dir .. "/plugins/xlua/scripts/" .. SCRIPT_NAME
end
local script_dir = discover_script_dir()

local function load_module(name)
    local path = script_dir .. "/" .. name .. ".lua"
    if loadfile then
        local chunk, err = loadfile(path)
        if chunk then
            if setfenv and getfenv then setfenv(chunk, getfenv(1)) end
            return chunk()
        end
        log("loadfile failed: " .. tostring(err))
    end
    if package and package.path and not string.find(package.path, script_dir, 1, true) then
        package.path = script_dir .. "/?.lua;" .. package.path
    end
    return require(name)
end

local Logic = load_module("kap140_logic")
local Display = load_module("kap140_display")
local Layout = load_module("kap140_layout")
local Motion = load_module("kap140_motion")

local config = {}
for k, v in pairs(Logic.DEFAULTS) do config[k] = v end

local function read_ini(path)
    local f = io.open(path, "r")
    if not f then log("config not found, using defaults: " .. path) return end
    for line in f:lines() do
        local key, value = line:gsub("[;#].*$", ""):match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if key then
            key = key:lower()
            local n = tonumber(value)
            if config[key] == nil then log("config: unknown key '" .. key .. "' ignored")
            elseif n and n == n and Logic.in_range(key, n) then config[key] = n
            else log("config: bad value for " .. key .. ": " .. value .. ", using " .. config[key]) end
        end
    end
    f:close()
end

-----------------------------------------------------------------------------
-- X-Plane access for the logic. A name that is missing is looked up again.
-----------------------------------------------------------------------------

local found, cmdh, missing = {}, {}, {}
local function find(name)
    local h = found[name]
    if h == nil then
        h = XPLMFindDataRef(name)
        if h then found[name] = h end
    end
    return h
end
local api = { log = log }
local function get(fn, name)
    local h = find(name)
    if not h then return 0 end
    local ok, v = pcall(fn, h)
    return ok and v and v == v and v or 0
end
function api.geti(n) return get(XPLMGetDatai, n) end
function api.getf(n) return get(XPLMGetDataf, n) end
local fa = {}
function api.getfa(n, i)
    local h = find(n)
    if not h then return nil end
    fa[1] = nil
    local ok, count = pcall(XPLMGetDatavf, h, fa, i, 1)
    local v = fa[1]
    if not ok or not count or count <= 0 or v == nil or v ~= v then return nil end
    return v
end
function api.setf(n, v) local h = find(n) if h then pcall(XPLMSetDataf, h, v) end end
function api.seti(n, v) local h = find(n) if h then pcall(XPLMSetDatai, h, v) end end
function api.has(n) return find(n) ~= nil end
function api.fire(name)
    local c = cmdh[name] or XPLMFindCommand(name)
    cmdh[name] = c
    if c then XPLMCommandOnce(c)
    elseif not missing[name] then missing[name] = true log("command not found: " .. name) end
end

local L = Logic.new(api, config, Motion)

-----------------------------------------------------------------------------
-- Commands, datarefs, cockpit device: made once in XPluginStart, removed in
-- XPluginStop (xLua's callback budget is shared; Disable / Enable adds nothing)
-----------------------------------------------------------------------------

local enabled, created = false, false
local handlers = {}        -- { command, function, before, refcon }
local my_drs, native = {}, {}
local device, loop = nil, nil

local CONTROLS = {}
for _, k in ipairs(Logic.KEYS) do CONTROLS[#CONTROLS + 1] = { cmd = "key_" .. k, key = k } end
for _, k in ipairs(Logic.KNOBS) do
    CONTROLS[#CONTROLS + 1] = { cmd = "knob_" .. k .. "_cw", knob = k, dir = 1 }
    CONTROLS[#CONTROLS + 1] = { cmd = "knob_" .. k .. "_ccw", knob = k, dir = -1 }
end

local BEGIN, END = XPLMCommandPhase.xplm_CommandBegin, XPLMCommandPhase.xplm_CommandEnd
local function control_cb(cmd, phase, ref)
    local c = CONTROLS[ref]
    if c and enabled then
        local ok, err = pcall(function()
            if c.key then
                if phase == BEGIN then L.key(c.key, true) elseif phase == END then L.key(c.key, false) end
            elseif phase == BEGIN then
                L.knob(c.knob, c.dir)
            end
        end)
        if not ok then log("error in " .. c.cmd .. ": " .. tostring(err)) end
    end
    return 1
end

local LISTEN = {}
for name, kind in pairs(Logic.LISTEN) do LISTEN[#LISTEN + 1] = { name, kind } end
local function listen_cb(cmd, phase, ref)
    if phase == BEGIN and enabled and LISTEN[ref] then
        local ok, err = pcall(L.on_command, LISTEN[ref][2])
        if not ok then log("listener error: " .. tostring(err)) end
    end
    return 1               -- X-Plane still runs the command
end

local function handle(cmd, fn, ref)
    XPLMRegisterCommandHandler(cmd, fn, true, ref)
    handlers[#handlers + 1] = { cmd, fn, true, ref }
end

-- xLua's own storage when it offers it (no callback), else a read-only accessor
local function out_float(name, getter)
    if XLuaCreateDataRef ~= nil and XLuaSetNumber ~= nil then
        local ok, h = pcall(XLuaCreateDataRef, PREFIX .. name, "number", "no", nil)
        if ok and h ~= nil then
            native[#native + 1] = { h = h, get = getter }
            return
        end
    end
    local h = XPLMRegisterDataAccessor(PREFIX .. name, XPLMDataTypeID.xplmType_Float, false,
        nil, nil, function() return getter() end, nil,
        nil, nil, nil, nil, nil, nil, nil, nil, nil, nil)
    if h then my_drs[#my_drs + 1] = h end
end
local function push_native()
    for _, e in ipairs(native) do XLuaSetNumber(e.h, e.get()) end
end

local function create_outputs()
    for _, k in ipairs(Logic.KEYS) do out_float("key_anim_" .. k, function() return L.anim[k] or 0 end) end
    for _, k in ipairs(Logic.KNOBS) do out_float("knob_" .. k .. "_angle", function() return L.angle[k] end) end
    for _, k in ipairs({ "key_light", "annun_p", "annun_r", "tone_disc", "tone_alert" }) do
        out_float(k, function() return L[k] end)
    end
end

local draw_error = false
local gl, strips = nil, {}          -- strips: the soft edges and halos, made once per segment
local BACK = { { x = 0, y = 0 }, { x = 0, y = Layout.h }, { x = Layout.w, y = Layout.h }, { x = Layout.w, y = 0 } }
local function draw_cb()
    local ok, err = pcall(function()
        XPLMPolygon(XPLMMakeColor(0, 0, 0, 1), BACK, 4)      -- black adds no light: the unlit picture shows
        if not enabled then return end
        local t0 = config.log_keys ~= 0 and os and os.clock and os.clock()
        gl = gl or { polygon = XPLMPolygon, strip = XPLMQuadstripc, color = XPLMMakeColor }
        Display.draw(L.scr, Layout, gl, { config.color_r / 255, config.color_g / 255, config.color_b / 255 }, strips)
        if t0 then
            local l = {}
            for k, v in pairs(L.scr) do if v then l[#l + 1] = v == true and k or k .. "=" .. v end end
            table.sort(l)
            log(string.format("screen (%.2f ms): %s", (os.clock() - t0) * 1000, table.concat(l, " ")))
        end
    end)
    if not ok and not draw_error then draw_error = true log("draw error: " .. tostring(err)) end
end

-- The screen is drawn again only when it shows something else ; until then X-Plane keeps
-- the last picture. The brightness callback above it still runs every frame and needs no new picture.
local REDRAW_S = 10                 -- an unchanged screen is drawn again this often, should X-Plane ever lose the picture
local shown = nil                   -- the L.scr of the last picture; nil = draw in any case
local shown_s, shown_popup = 0, false
local function same(a, b)           -- false and nil both mean dark
    for k, v in pairs(a) do if (v or nil) ~= (b[k] or nil) then return false end end
    for k, v in pairs(b) do if v and not a[k] then return false end end
    return true
end
local function popup_size()         -- false while the popup is closed (we never open it)
    if not XPLMIsAvionicsPopupVisible or not XPLMGetAvionicsGeometry then return false end
    local v = XPLMIsAvionicsPopupVisible(device)
    if not v or v == 0 then return false end
    local popped = XPLMIsAvionicsPoppedOut and XPLMIsAvionicsPoppedOut(device)
    local get = popped and popped ~= 0 and XPLMGetAvionicsGeometryOS or XPLMGetAvionicsGeometry
    local g = get(device)
    if type(g) ~= "table" then return true end
    local function n(x) return tonumber(tostring(x)) or 0 end
    return (n(g.outRight) - n(g.outLeft)) .. "x" .. (n(g.outTop) - n(g.outBottom))
end
local function refresh(dt)
    if not device then return end
    shown_s = shown_s + math.max(0, dt or 0)
    local ok, popup = pcall(popup_size)
    if not ok then popup = false end
    if shown and shown_s < REDRAW_S and popup == shown_popup and same(L.scr, shown) then return end
    XPLMAvionicsNeedsDrawing(device)
    shown, shown_s, shown_popup = L.scr, 0, popup
end

local function brightness_cb(rheo, ambient) return enabled and L.brightness(ambient) or 0 end

local function create_device()
    device = XPLMCreateAvionicsEx({
        screenWidth = Layout.w, screenHeight = Layout.h, bezelWidth = Layout.w, bezelHeight = Layout.h,
        screenOffsetX = 0, screenOffsetY = 0, drawOnDemand = true,
        drawCallback = draw_cb, brightnessCallback = brightness_cb,
        deviceID = "laminar_kap140", deviceName = "KAP 140", refcon = "cockpit",
        contentType = XPLMWindowContentType.xplm_WindowContentTypePanelGraphics, windowWithChrome = 0,
    })
    if not device then error("XPLMCreateAvionicsEx failed") end
    shown = nil                                              -- a new screen is empty
    pcall(XPLMSetAvionicsPopupVisible, device, false)
end

local loop_errors = 0
local function loop_cb(elapsed)
    if not enabled then return 0 end
    local ok, err = pcall(function() L.update(elapsed) push_native() end)
    local drawn_ok, why = pcall(refresh, elapsed)            -- on its own: an error above must not freeze the screen
    if ok and not drawn_ok then ok, err = false, why end
    if not ok then
        loop_errors = loop_errors + 1
        if loop_errors <= 5 then log("flight loop error: " .. tostring(err)) end
    end
    return -1
end

-----------------------------------------------------------------------------
-- Lifecycle
-----------------------------------------------------------------------------

local function disable_parts()
    if loop then pcall(XPLMScheduleFlightLoop, loop, 0, true) end
    if enabled then L.shutdown() pcall(push_native) end
    enabled, shown = false, nil
    if device then pcall(XPLMAvionicsNeedsDrawing, device) end    -- one more picture: black
end

local function destroy_all()
    disable_parts()
    if loop then pcall(XPLMDestroyFlightLoop, loop) loop = nil end
    if device then pcall(XPLMDestroyAvionics, device) device = nil end
    for _, e in ipairs(handlers) do pcall(XPLMUnregisterCommandHandler, e[1], e[2], e[3], e[4]) end
    for _, h in ipairs(my_drs) do pcall(XPLMUnregisterDataAccessor, h) end
    handlers, my_drs, native, created = {}, {}, {}, false
end

function XPluginStart()
    if created then return true end
    read_ini(script_dir .. "/kap140_config.ini")
    local ok, err = pcall(function()
        for i, c in ipairs(CONTROLS) do
            handle(XPLMCreateCommand(PREFIX .. c.cmd, "KAP 140: " .. c.cmd), control_cb, i)
        end
        for i, e in ipairs(LISTEN) do
            local c = XPLMFindCommand(e[1])
            if c then handle(c, listen_cb, i) else log("command not found, not listened to: " .. e[1]) end
        end
        create_outputs()
        create_device()
        created = true
    end)
    if not ok then
        log("ERROR XPluginStart: " .. tostring(err))
        destroy_all()
        return false
    end
    return true
end

function XPluginEnable()
    if enabled then return true end
    local ok, err = pcall(function()
        enabled, shown = true, nil
        L.setup()
        if not loop then
            loop = XPLMCreateFlightLoop({
                phase = XPLMFlightLoopPhaseType.xplm_FlightLoop_Phase_AfterFlightModel,
                callbackFunc = loop_cb, refcon = nil,
            })
        end
        XPLMScheduleFlightLoop(loop, -1, true)
    end)
    if not ok then
        log("ERROR XPluginEnable: " .. tostring(err))
        disable_parts()
        return false
    end
    log(string.format("enabled: %d callbacks", #handlers + #my_drs + 3))
    return true
end

function XPluginDisable() disable_parts() end
function XPluginStop() destroy_all() end
