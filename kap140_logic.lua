-- kap140_logic.lua: behaviour of the KAP 140 (dual axis + altitude preselect, SW MOD 03/01
-- and later). No XPLM calls: everything goes through `api`, so the logic can run on its own.
--   api.geti(n) / api.getf(n)   0 when the dataref does not exist
--   api.getfa(n, i)             one element of a float array, nil when missing
--   api.setf(n, v), api.seti(n, v), api.has(n), api.fire(command), api.log(msg)
-- Sources: PG = Pilot's Guide, POH = Cessna 172S supplement, with page numbers. DG = directional
-- gyro, no HSI.
-- X-Plane flies the aircraft: its built-in KAP 140 (autopilot type 7, Plane Maker only).
-- The notes on X-Plane describe version 12.5 with type 7. The main sim names are right below.
-- What X-Plane does: servos_on gives ROL + VS but keeps the old VS target; altitude_hold AND
-- vertical_speed both toggle ALT / VS, VS takes the present rate, ALT the present altitude; writing the
-- altitude arms it at once; NAV / approach / back_course pressed again cancel; approach and back_course
-- leave HDG following the bug. With a DG, NAV from HDG holds the heading the bug had at that moment.

local Logic = {}

local AP = "sim/cockpit2/autopilot/"
local SA = "sim/autopilot/"
local CMD = {
    engage = SA .. "servos_on",
    off = SA .. "servos_fdir_off",            -- servos_off_any keeps the modes on type 2; the KAP clears them
    hdg = SA .. "heading",                    -- again = ROL. An armed NAV / APR / REV stays armed
    nav = SA .. "NAV", apr = SA .. "approach", rev = SA .. "back_course",
    alt = SA .. "altitude_hold", vs = SA .. "vertical_speed",
    arm = SA .. "altitude_arm",               -- toggles
    hold_up = SA .. "vertical_speed_up",      -- moves the held altitude by alt_hold_step_ft in ALT
    hold_dn = SA .. "vertical_speed_down",
}
local HOLD_STEP = "sim/aircraft/autopilot/alt_hold_step_ft"
local BARO = AP .. "barometer_setting_in_hg_alt_preselector"
local FAIL = "sim/operation/failures/"
local BUG = AP .. "heading_dial_deg_mag_pilot"
local CRS_SRC = "sim/aircraft/autopilot/ap_crs_src"    -- 2 = the heading bug is the course (DG), 1 = the HSI's course pointer
local NAVR = { source = "sim/cockpit2/radios/actuators/HSI_source_select_pilot", obs = "sim/cockpit2/radios/actuators/hsi_obs_deg_mag_pilot",
    signal = "sim/cockpit2/radios/indicators/hsi_display_horizontal_pilot", dots = "sim/cockpit2/radios/indicators/hsi_hdef_dots_pilot" }
local HPA = 33.8639

-- sim commands the script listens to and reports through L.on_command(kind)
-- lat / vert: choose a mode. step: UP / DN within a mode
Logic.LISTEN = {
    [SA .. "heading"] = "lat", [SA .. "NAV"] = "lat", [SA .. "approach"] = "lat", [SA .. "back_course"] = "lat",
    [SA .. "wing_leveler"] = "lat", [SA .. "gpss"] = "lat",
    [SA .. "altitude_hold"] = "vert", [SA .. "vertical_speed"] = "vert",
    [SA .. "vertical_speed_pre_sel"] = "vert", [SA .. "level_change"] = "vert", [SA .. "pitch_sync"] = "vert",
    [SA .. "vertical_speed_up"] = "step", [SA .. "vertical_speed_down"] = "step",
    [SA .. "altitude_arm"] = "arm",
    ["sim/flight_controls/pitch_trim_up"] = "trim", ["sim/flight_controls/pitch_trim_down"] = "trim",
    ["sim/flight_controls/pitch_trim_up_elec"] = "trim", ["sim/flight_controls/pitch_trim_down_elec"] = "trim",
}
Logic.KEYS = { "ap", "hdg", "nav", "apr", "rev", "alt", "up", "dn", "arm", "baro" }
Logic.KNOBS = { "outer", "inner" }

-- every tunable number; kap140_config.ini may override each of them
Logic.DEFAULTS = {
    -- from the manuals
    engage_hold_s = 0.25, disc_flash_s = 5, disc_tone_s = 2, hdg_prompt_s = 5,
    vs_show_s = 3, baro_show_s = 3, baro_unit_hold_s = 2,
    vs_step_fpm = 100, vs_rate_fpm_s = 300, vs_max_fpm = 1500, vs_min_fpm = -2000,
    alt_nudge_ft = 20, alt_slew_fpm = 500, alert_cross_s = 2, trim_flash_after_s = 10,
    -- the manuals give no value
    pft_steps = 6, pft_step_s = 1.0, pft_all_s = 3.0, blink_hz = 1.5, key_repeat_delay_s = 0.5,
    alt_outer_ft = 1000, alt_inner_ft = 100, alt_max_ft = 35000,
    baro_outer_in = 0.10, baro_inner_in = 0.01, baro_outer_hpa = 10, baro_inner_hpa = 1, baro_in_hpa = 0,
    alert_tone_s = 1.5, knob_deg = 15,
    dg_intercept = 1,          -- 1 = with a DG, NAV / APR / REV from HDG turn to a 45 degree intercept (PG 15)
    dg_rev_course = 1,         -- 1 = with a DG, REV takes its course from the OBS: X-Plane flies it the wrong way on the bug
    disc_dark = 0,             -- 1 = nothing but the two APs for 5 s after a disconnect (figures PG 101, 103);
                               -- 0 = altitude, ALERT and baro stay (PG 85, 86: always shown, alerter full time)
    alert_reached_ft = 20,     -- this close counts as "the selected altitude is reached" (PG 85 gives no number)
    -- choices
    hdg_prompt_hsi = 0,        -- PG: the HDG flash is a DG procedure; POH S15-19: always. 1 = always
    trim_disconnect = 1,       -- a pitch trim command disconnects (POH S15-10)
    lighting_dimmer = 0, key_light_gain = 1.0,
    display_gain = 1.0, display_min = 0.002, color_r = 251.25, color_g = 125.5, color_b = 18.8,
    allow_other_ap = 0, log_keys = 0,
}
-- what a config value may be: { least, most, whole number }. Outside: the default is kept.
-- 0.01 and not 0 where a value divides or counts
local SECS, SWITCH, STEP = { 0, 60 }, { 0, 1, true }, { 0, 10000 }
Logic.RANGE = {
    engage_hold_s = SECS, disc_flash_s = SECS, disc_tone_s = SECS, hdg_prompt_s = SECS, vs_show_s = SECS, baro_show_s = SECS,
    baro_unit_hold_s = SECS, alert_cross_s = SECS, trim_flash_after_s = SECS, pft_all_s = SECS, alert_tone_s = SECS,
    pft_steps = { 0, 60, true }, pft_step_s = { 0.01, 60 }, blink_hz = { 0.01, 20 }, key_repeat_delay_s = { 0.01, 60 },
    vs_step_fpm = { 1, 1000 }, vs_rate_fpm_s = { 1, 10000 }, vs_max_fpm = { 0, 9900 }, vs_min_fpm = { -9900, 0 },
    alt_nudge_ft = STEP, alt_slew_fpm = STEP, alt_outer_ft = STEP, alt_inner_ft = STEP, alt_max_ft = { 100, 99900 },
    baro_outer_in = { 0, 1 }, baro_inner_in = { 0, 1 }, baro_outer_hpa = { 0, 50 }, baro_inner_hpa = { 0, 50 },
    baro_in_hpa = SWITCH, hdg_prompt_hsi = SWITCH, trim_disconnect = SWITCH, disc_dark = SWITCH, dg_intercept = SWITCH, dg_rev_course = SWITCH, allow_other_ap = SWITCH, log_keys = SWITCH,
    knob_deg = { -180, 180 }, alert_reached_ft = { 0, 180 }, lighting_dimmer = { 0, 31, true }, key_light_gain = { 0, 100 },
    display_gain = { 0, 100 }, display_min = { 0, 1 }, color_r = { 0, 255 }, color_g = { 0, 255 }, color_b = { 0, 255 },
}
function Logic.in_range(key, v)
    local r = Logic.RANGE[key]
    return v >= r[1] and v <= r[2] and not (r[3] and v % 1 ~= 0)
end

local NAVS = { "NAV", "APR", "REV" }
local NAV_CMD = { NAV = CMD.nav, APR = CMD.apr, REV = CMD.rev }
local HYST_FT = 20             -- keeps the alerter from chattering on a boundary
local JUMP_FT = 500            -- more than this in one frame: the aircraft was moved, it did not pass
local MAX_DT = 0.1             -- a longer frame counts as this much: nothing times out or repeats inside a hitch

function Logic.new(api, cfg, Motion)
    local L = { act = {}, anim = {}, angle = { outer = 0, inner = 0 }, powered = false, key_light = 0,
        annun_p = 0, annun_r = 0, tone_disc = 0, tone_alert = 0, owner = false, scr = {} }

    local t = 0                          -- own clock, seconds of flight loop time
    local keys, knobs, held = {}, {}, {} -- held[key] = clock at press
    local pft = nil                      -- clock the self test began; nil = done
    local temp = nil                     -- right column: { kind = "vs" | "baro", till = clock }
    local baro_unset = false             -- flashing until set or accepted
    local unit_done = false              -- this BARO hold already changed the unit
    local baro_hpa = cfg.baro_in_hpa ~= 0
    local own_alt, own_baro = 5000, 29.92 -- used only when X-Plane's autopilot is not ours
    local prev = {}                      -- last frame: engaged, nav, hdg, gs, vs
    local disc_till, disc_tone_till, alert_tone_till = 0, 0, 0
    local prompt_till = 0                -- HDG reminder after NAV / APR / REV
    local lost_lat, lost_gs = nil, false -- mode name flashing after a mode loss
    local last_cmd = { lat = -9, vert = -9 }
    local alt_taps = -9
    local slew = nil                     -- UP / DN held in ALT: +1 / -1
    local slew_vs = false                -- X-Plane has left ALT for this slew
    local hold_mode = nil                -- pitch mode when UP / DN went down: a hold never carries into another mode
    local to_alt_till = 0                -- a slew just ended: ALT, though X-Plane may show it a few frames late
    local pft_tone = false
    local repeat_at = nil                -- next VS step of a held UP / DN
    local arm_wait = 0                   -- X-Plane may not show the last altitude_arm before this
    local arm_want = nil                 -- the knob was turned: arm at this clock, unless armed by then
    local arm_seen, arm_in_alt = false, false -- while waiting: armed was seen; ALT was already on at the knob click
    local own_cmd = false                -- the command now running is ours
    local off_wait = 0
    local icpt = nil                     -- DG: turn to the intercept heading: { due = clock, bug = the course, done }
    local src_ours = false               -- ap_crs_src is 1 because of us (DG, REV)
    local trim_since = nil
    local alert = { zone = nil, sel = nil, d = 0, reached = false, flash_till = 0 }
    local warned = false

    local function st(n) return api.geti(AP .. n) end
    local function fire(c)
        if not L.owner then return end
        if cfg.log_keys ~= 0 then api.log("fire " .. c) end
        own_cmd = true
        api.fire(c)
        own_cmd = false
    end
    local function round(v, s) return math.floor(v / s + 0.5) * s end
    local function clamp(v, a, b) return v < a and a or (v > b and b or v) end

    ---------------------------------------------------------------- what X-Plane's autopilot is doing
    local s = {}
    local function read_state()
        -- CWS counts only when it interrupts an engaged autopilot
        s.engaged = L.owner and (st("servos_on") ~= 0 or (st("autopilot_on_or_cws") ~= 0 and prev.engaged == true))
        s.cws = s.engaged and st("servos_on") == 0
        local nav, apr, rev = st("nav_status"), st("approach_status"), st("backcourse_status")
        -- X-Plane may show nav_status next to approach / back course; the KAP has one name for each
        s.nav, s.nav_st = nil, 0
        if apr > 0 then s.nav, s.nav_st = "APR", math.max(apr, nav)
        elseif rev > 0 then s.nav, s.nav_st = "REV", math.max(rev, nav)
        elseif nav > 0 then s.nav, s.nav_st = "NAV", nav end
        s.hdg = st("heading_status") == 2
        s.hold = st("heading_hold_status") == 2        -- DG: armed from HDG, X-Plane holds a heading of its own
        s.gs = st("glideslope_status")
        s.alt = st("altitude_hold_status") == 2
        s.armed = st("altitude_hold_armed") ~= 0 or st("altitude_hold_status") == 1
        if s.alt or s.gs == 2 then to_alt_till = 0 end
        s.pitch = s.gs == 2 and "GS" or ((s.alt or slew or t < to_alt_till) and "ALT" or "VS")
        s.dg = src_ours or api.geti(CRS_SRC) == 2      -- heading bug is the course: no HSI
        local fail = function(n) return api.geti(FAIL .. n) == 6 end
        s.r = fail("rel_servo_ailn") or fail("rel_ss_tsi")
        s.p = fail("rel_servo_elev")
    end

    local function get_alt() return L.owner and api.getf(AP .. "altitude_dial_ft") or own_alt end
    local function get_baro() return L.owner and api.getf(BARO) or own_baro end
    local function set_baro(v) if L.owner then api.setf(BARO, v) else own_baro = v end end
    -- the altitude for the alerter. X-Plane works it out with its own preselector baro: with another autopilot type,
    -- where that one is left alone, the difference to the unit's own setting is added (standard atmosphere)
    local function press_ft(inhg) return 145442.16 * (math.max(inhg, 1) / 29.92126) ^ 0.190263 end
    local function get_now_ft()
        local ft = api.getf(AP .. "altitude_readout_preselector")
        if not L.owner and api.has(BARO) then ft = ft + press_ft(own_baro) - press_ft(api.getf(BARO)) end
        return ft
    end
    local function get_vs() return round(api.getf(AP .. "vvi_dial_fpm"), cfg.vs_step_fpm) end
    local function set_vs(v)
        if L.owner then api.setf(AP .. "vvi_dial_fpm", clamp(v, cfg.vs_min_fpm, cfg.vs_max_fpm)) end
    end
    -- the rate the aircraft has now, in whole steps
    local function present_vs() return round(api.getf("sim/flightmodel/position/vh_ind_fpm"), cfg.vs_step_fpm) end
    local function ready() return L.powered and not pft end
    local function live() return ready() and s.engaged end
    local function show(kind, secs) temp = { kind = kind, till = t + secs } end
    local function showing(kind) return temp ~= nil and temp.kind == kind and t < temp.till end

    ---------------------------------------------------------------- keys. Begin of the press
    -- AP: disconnects at once; engages after the hold time (update)
    L.act.ap = function()
        if live() then
            fire(CMD.off)
            held.ap = nil                 -- the same press must not engage again
        end
    end
    L.act.hdg = function()
        if not live() then return end
        if lost_lat == "HDG" then lost_lat = nil return end       -- the key only stops the flash
        lost_lat, icpt = nil, nil
        fire(CMD.hdg)
    end

    -- REV works only with a localizer frequency tuned
    local function loc_tuned()
        local src = api.geti(NAVR.source)
        if src > 1 then return false end
        local f = api.geti("sim/cockpit2/radios/actuators/nav" .. (src + 1) .. "_frequency_hz")   -- 11030 = 110.30
        return f >= 10800 and f < 11200 and math.floor(f / 10) % 2 == 1
    end
    for _, name in ipairs(NAVS) do
        local cmd = NAV_CMD[name]
        L.act[name:lower()] = function()
            if not live() then return end
            if lost_lat == name then lost_lat = nil return end
            if name == "REV" and s.nav ~= "REV" and not loc_tuned() then return end
            lost_lat, icpt = nil, nil
            if s.nav == name then                      -- again: cancelled, back to ROL (the manuals do not say)
                prompt_till = 0
                fire(cmd)
                if s.hold then fire(CMD.hdg) fire(CMD.hdg) end     -- else X-Plane goes on holding that heading
                return
            end
            prompt_till = (s.dg or cfg.hdg_prompt_hsi ~= 0) and t + cfg.hdg_prompt_s or 0
            if s.dg and (s.hdg or s.hold) and cfg.dg_intercept ~= 0 then
                icpt = { due = t + cfg.hdg_prompt_s, bug = api.getf(BUG), since = t, name = name }
            end
            if name == "NAV" and s.nav then fire(NAV_CMD[s.nav])   -- NAV on top of these would only cancel them
            elseif name ~= "NAV" and not s.nav and s.hdg and s.dg then
                fire(CMD.nav)                          -- so the heading stays while the pilot turns the bug to the course
            end
            fire(cmd)
        end
    end

    -- DG, armed from HDG: X-Plane keeps the old heading. The real unit turns to 45 degrees off the course (PG 15), so
    -- when the HDG prompt is over the intercept heading is put in the bug, NAV armed anew (that is when X-Plane takes
    -- the heading) and the bug put back, all in one frame. X-Plane then flies the heading and captures by itself.
    local function off(a, b) return (a - b + 180) % 360 - 180 end
    local function latch(heading)
        local bug, cmd = api.getf(BUG), NAV_CMD[s.nav]
        if src_ours then api.seti(CRS_SRC, 2) src_ours = false end      -- with 1 X-Plane would follow the bug instead
        local ok, err = pcall(function()
            api.setf(BUG, heading)
            if math.abs(off(api.getf(BUG), heading)) > 0.6 then error("the heading bug cannot be written", 0) end
            if not s.hdg then fire(CMD.hdg) end
            fire(cmd)                                  -- off
            fire(CMD.nav)                              -- NAV armed: the heading is taken
            if cmd ~= CMD.nav then fire(cmd) end
        end)
        own_cmd = false
        api.setf(BUG, bug)                             -- whatever happened
        if not ok then api.log("WARNING: no 45 degree intercept: " .. tostring(err)) end
        return ok
    end
    local function intercept()
        if not icpt then return end
        if icpt.check then                             -- the frame after: still armed (or already captured)?
            icpt.check = nil
            if not s.nav then api.log("WARNING: X-Plane dropped the armed mode on the 45 degree intercept") lost_lat, icpt = icpt.name, nil return end
        end
        if not live() or s.cws then icpt = nil return end
        if t - icpt.since < 0.3 then return end        -- X-Plane may show the key a few frames late
        if s.nav_st ~= 1 or not (s.hold or s.hdg) then icpt = nil return end
        local bug = api.getf(BUG)
        if math.abs(off(bug, icpt.bug)) > 0.5 then     -- the pilot turns it: wait until it rests
            icpt.bug, icpt.done, icpt.due = bug, false, math.max(icpt.due, t + 1)
        end
        if icpt.done or t < icpt.due then return end
        local dots = api.getf(NAVR.dots)
        if api.geti(NAVR.source) > 1 or api.geti(NAVR.signal) == 0 or math.abs(dots) < 0.3 then
            icpt = nil                                 -- GPS, no signal, or no side to come from
            return
        end
        -- needle left: fly left of the course. REV flies the other way along the localizer
        local turn = dots < 0 and -45 or 45
        local heading = s.nav == "REV" and bug + 180 - turn or bug + turn
        if latch(heading % 360) then icpt.done, icpt.check = true, true else icpt = nil end
    end
    -- DG and REV: X-Plane corrects to the wrong side when the bug is on the front course, as the manual wants it. With
    -- the course from the OBS it is right. Only while REV is on and the OBS agrees with the bug; always put back
    local obs_told = false
    local function rev_course()
        local want = cfg.dg_rev_course ~= 0 and live() and s.dg and s.nav == "REV" and (s.nav_st == 2 or not icpt or icpt.done)
        if want and not src_ours and math.abs(off(api.getf(NAVR.obs), api.getf(BUG))) > 20 then
            want = false
            if not obs_told then obs_told = true api.log("REV with a DG: set the OBS to the front course too, as the heading bug") end
        end
        if want and not src_ours then api.seti(CRS_SRC, 1) src_ours = true
        elseif src_ours and not want then api.seti(CRS_SRC, 2) src_ours = false end
    end

    L.act.alt = function()
        if not live() then return end
        if lost_gs then                   -- two quick presses stop the GS flash
            if t - alt_taps <= 1 then lost_gs = false end
            alt_taps = t
        end
        local was_slew, was_alt = slew, s.pitch == "ALT"
        slew, hold_mode, to_alt_till = nil, nil, 0       -- UP / DN still held: this key wins
        if was_alt and temp and temp.kind == "baro" then temp = nil end    -- the new VS is shown instead (edges)
        -- during a slew X-Plane is in VS already, and vertical_speed would toggle it to ALT
        if was_slew then return end
        fire(was_alt and CMD.vs or CMD.alt)
    end

    local function up_dn(key, dir)
        L.act[key] = function()
            repeat_at, hold_mode = t + cfg.key_repeat_delay_s, s.pitch
            if not live() then return end
            if s.pitch == "VS" then       -- the first press only shows the value (PG 86)
                if showing("vs") then set_vs(get_vs() + dir * cfg.vs_step_fpm) end
                show("vs", cfg.vs_show_s)
            elseif s.pitch == "ALT" then
                fire(dir > 0 and CMD.hold_up or CMD.hold_dn)
            end
        end
    end
    up_dn("up", 1)
    up_dn("dn", -1)

    L.act.arm = function()
        if not live() then return end
        arm_want, arm_wait = nil, t + 0.3
        fire(CMD.arm)
    end
    L.act.baro = function()
        if not ready() then return end
        baro_unset, unit_done = false, false
        show("baro", cfg.baro_show_s)
    end

    ---------------------------------------------------------------- knobs
    local function turn(which, dir)
        if not ready() then return end
        if baro_unset or showing("baro") then
            if baro_hpa then
                local h = round(get_baro() * HPA, 1) + dir * cfg["baro_" .. which .. "_hpa"]
                set_baro(clamp(h, 930, 1066) / HPA)
            else
                set_baro(clamp(round(get_baro(), 0.01) + dir * cfg["baro_" .. which .. "_in"], 27.5, 31.5))
            end
            baro_unset = false
            show("baro", cfg.baro_show_s)
            return
        end
        temp = nil                        -- turning the altitude knob brings the altitude back
        local step = cfg["alt_" .. which .. "_ft"]
        local v = clamp(round(get_alt(), math.max(1, math.min(100, cfg.alt_inner_ft))) + dir * step, 0, cfg.alt_max_ft)
        if L.owner then api.setf(AP .. "altitude_dial_ft", v) else own_alt = v end
        -- PG 85: arms by itself. X-Plane may do that when the altitude is written, and altitude_arm toggles:
        -- look first, send it only if still needed (knob_arm)
        if live() and s.gs ~= 2 and not arm_want then
            arm_want, arm_seen, arm_in_alt = math.max(t + 0.2, arm_wait), false, s.alt
        end
    end
    local function knob_arm()
        if not arm_want then return end
        if s.armed and t >= arm_wait then arm_seen = true end      -- before arm_wait it may be an old state
        if not live() or s.gs == 2 then arm_want = nil
        elseif t >= arm_want then
            arm_want = nil
            local captured = arm_seen and s.alt and not arm_in_alt -- it armed and already holds the new altitude
            if not s.armed and not captured then arm_wait = t + 0.3 fire(CMD.arm) end
        end
    end

    ---------------------------------------------------------------- input from the script: key / knob commands
    function L.key(name, down)
        if down then
            if held[name] then return end
            keys[name]:hit()              -- the key moves even with no power
            held[name] = t
            L.act[name]()
        else
            held[name] = nil
        end
        L.down[name] = down or nil
    end
    L.down = {}
    function L.knob(which, dir)
        knobs[which]:turn(dir * cfg.knob_deg)
        turn(which, dir)
    end
    -- a sim command began (ours come through here as well)
    function L.on_command(kind)
        if kind == "trim" then
            if cfg.trim_disconnect ~= 0 and L.powered and s.engaged and not s.cws then fire(CMD.off) end
        elseif kind == "arm" then arm_want = nil
        elseif kind == "step" then last_cmd.vert = t
        else
            last_cmd[kind] = t
            if kind == "lat" then                      -- somebody chose a mode, on the panel or not
                lost_lat = nil
                if not own_cmd then icpt = nil end
            elseif not own_cmd then slew, hold_mode, to_alt_till = nil, nil, 0 end
        end
    end

    ---------------------------------------------------------------- pieces of update()
    local function held_keys()
        if held.ap and not s.engaged and ready() and not (s.p or s.r) and t - held.ap >= cfg.engage_hold_s then
            held.ap = nil
            fire(CMD.engage)
        end
        if held.baro and ready() then
            if temp and temp.kind == "baro" then temp.till = t + cfg.baro_show_s end
            if not unit_done and t - held.baro >= cfg.baro_unit_hold_s then
                unit_done, baro_hpa = true, not baro_hpa
            end
        end
        local dir = held.up and 1 or (held.dn and -1 or nil)
        if held.up and held.dn then dir = nil end
        if slew and not s.alt then slew_vs = true end
        if slew and slew_vs and (s.alt or s.gs == 2) then
            slew, hold_mode = nil, nil                 -- X-Plane captured the preselect or the glideslope: leave it
        elseif slew and (dir ~= slew or not live() or s.cws) then
            slew, hold_mode = nil, nil
            if live() then to_alt_till = t + 0.5 fire(CMD.alt) end    -- released, or CWS: hold the altitude we have now
        elseif not live() or not (slew or s.pitch == hold_mode) then
            hold_mode = nil                            -- the mode went away: only a new press counts
        elseif not dir then                            -- both keys, or none: wait anew, never catch up
            repeat_at = t + cfg.key_repeat_delay_s
        elseif repeat_at and t >= repeat_at then
            if s.pitch == "VS" then
                -- one step per vs_step / rate seconds, several when a frame is longer than that
                while t >= repeat_at do
                    repeat_at = repeat_at + math.max(0.02, cfg.vs_step_fpm / cfg.vs_rate_fpm_s)
                    set_vs(get_vs() + dir * cfg.vs_step_fpm)
                end
                show("vs", cfg.vs_show_s)
            elseif s.alt and not slew then             -- really in ALT: vertical_speed toggles
                slew, slew_vs = dir, false
                fire(CMD.vs)
            end
        end
        if slew then set_vs(slew * cfg.alt_slew_fpm) end   -- each frame: X-Plane takes the present VS on entry
        -- CWS let go in ALT: hold the altitude we have now. X-Plane would fly back: out of ALT and in again
        if prev.cws and not s.cws and s.engaged and s.alt then
            if s.armed then arm_want, arm_seen, arm_in_alt = t + 0.2, false, true end      -- that disarms
            to_alt_till = t + 0.5
            fire(CMD.alt) fire(CMD.alt)
        end
    end

    -- the engaged edges and lost modes
    local function edges()
        local on = s.engaged
        if on and (pft or s.p or s.r) and t >= off_wait then   -- locked out, whoever engaged it
            off_wait = t + 1
            fire(CMD.off)
        end
        if prev.engaged ~= nil then
            if on and not prev.engaged then
                disc_till, disc_tone_till = 0, 0
                lost_lat, lost_gs = nil, false
                if s.pitch == "VS" then set_vs(present_vs()) end    -- X-Plane would fly the target of the last time
                show("vs", cfg.vs_show_s)
            elseif prev.engaged and not on then
                disc_till, disc_tone_till = t + cfg.disc_flash_s, t + cfg.disc_tone_s
                lost_lat, lost_gs, prompt_till, temp, slew, to_alt_till, icpt = nil, false, 0, nil, nil, 0, nil
                if t >= off_wait and st("flight_director_mode") > 0 then   -- a disconnect clears every mode
                    off_wait = t + 1
                    fire(CMD.off)
                end
            elseif on then
                -- gone without a command: the signal was lost. X-Plane is back in ROL / VS by now
                local quiet = t - last_cmd.lat > 0.5 and not (s.cws or prev.cws)
                if s.nav or (s.hdg and lost_lat == "HDG") then lost_lat = nil end
                if quiet and prev.nav and not s.nav then lost_lat = prev.nav
                elseif quiet and prev.hdg and not s.hdg and not s.nav then lost_lat = "HDG" end
                if s.gs > 0 or s.nav ~= "APR" then lost_gs = false
                elseif prev.gs == 2 and s.gs == 0 and t - last_cmd.vert > 0.5 then lost_gs = true end
                if s.pitch == "VS" and prev.pitch ~= "VS" then
                    set_vs(get_vs())                   -- whole hundreds
                    -- PG 86: the value shows after VS engagement. Not over a baro the knob is setting
                    if prev.pitch == "ALT" and not s.cws and not showing("baro") then show("vs", cfg.vs_show_s) end
                end
            end
        end
        prev.engaged, prev.nav, prev.hdg, prev.gs, prev.pitch, prev.cws = on, s.nav, s.hdg, s.gs, s.pitch, s.cws
        if on and not warned and not s.cws and s.pitch == "VS" and not slew and st("vvi_status") ~= 2
            and t - last_cmd.vert > 1 and disc_till == 0 and not showing("vs") then
            warned = true
            api.log("WARNING: engaged, but X-Plane is in none of VS / ALT / GS; the display shows VS")
        end
    end

    -- altitude alerter, independent of the autopilot. Zones: far > 1000, near, in <= 200, left
    -- (left = more than 200 off again AFTER the altitude was reached, PG 85; not reached = back to near)
    local function alerter()
        local sel = get_alt()
        local d = get_now_ft() - sel
        local a, al = math.abs(d), alert
        local at = a <= cfg.alert_reached_ft
        if al.sel ~= sel or al.zone == nil then              -- new altitude: start over, no flash, no sound
            al.sel, al.reached, al.flash_till = sel, at, 0
            al.zone = a > 1000 and "far" or (a > 200 and "near" or "in")
        else
            at = at or (al.d * d < 0 and math.abs(d - al.d) < JUMP_FT)   -- passed between two frames
            if al.zone == "far" or al.zone == "near" then
                if a <= 200 or at then al.zone = "in"
                elseif al.zone == "far" and a <= 1000 then al.zone = "near" alert_tone_till = t + cfg.alert_tone_s
                elseif a > 1000 + HYST_FT then al.zone = "far" end
            end
            if al.zone == "in" then
                if at and not al.reached then al.reached, al.flash_till = true, t + cfg.alert_cross_s end
                if al.reached and a > 200 then al.zone, al.flash_till = "left", 0 alert_tone_till = t + cfg.alert_tone_s
                elseif a > 200 + HYST_FT then al.zone = "near" end
            elseif al.zone == "left" then
                if a <= 200 - HYST_FT then al.zone = "in"
                elseif a > 1000 then al.zone, al.reached = "far", false end
            end
        end
        al.d = d
    end

    -- pitch trim
    local function trim_arrow()
        local m = s.engaged and st("pitch_mistrim") or 0
        if m == 0 then trim_since = nil return 0 end
        trim_since = trim_since or t
        return t - trim_since >= cfg.trim_flash_after_s and m or 0
    end

    ---------------------------------------------------------------- the screen
    -- right aligned, comma at the thousands; a minus always in the first cell: "- 200" as on a real unit,
    -- four digits are shown "-1,500"
    local function digits(v)
        return v < 0 and "-" .. string.format("%4d", -v) or string.format("%5d", v), math.abs(v) >= 1000
    end
    local function build()
        local c = {}
        if not L.powered then return c end
        if pft then
            local n = math.floor((t - pft) / cfg.pft_step_s)
            if n >= cfg.pft_steps then c.all = true else c.uc, c.digits = "PFT", tostring(n % 10) end
            return c
        end
        local blink = math.floor(t * cfg.blink_hz * 2) % 2 == 0
        if not s.engaged and t < disc_till then              -- both APs flash, the modes are gone. PG 101
            if blink then c.ul, c.ap = "AP", true end
            if cfg.disc_dark ~= 0 then return c end          -- the figures and the text of the PG disagree
        end
        if s.engaged then
            c.ap = true
            local base = (s.hdg or s.hold) and "HDG" or "ROL"
            if s.nav and t < prompt_till then
                c.ul = blink and "HDG" or nil
            elseif lost_lat then
                c.ul = blink and lost_lat or nil
            elseif s.nav_st == 2 then
                c.ul = s.nav
            elseif not (s.nav and s.hold) then         -- DG, armed from HDG: HDG goes out. PG 15, 96
                c.ul = base
            end
            if s.nav_st == 1 then c.ll, c.arm_roll = s.nav, true
            elseif s.nav == "APR" and s.gs == 1 then c.ll, c.arm_roll = " GS", true end
            if lost_gs then c.uc = blink and " GS" or nil
            else c.uc = s.pitch == "ALT" and "ALT" or " " .. s.pitch end
            if s.armed and s.pitch ~= "GS" then c.lc, c.arm_pitch = "ALT", true end
        end
        -- right column
        local vs = s.engaged and s.pitch == "VS" and (showing("vs") or (s.cws and not showing("baro")))
        if vs then
            c.digits, c.comma = digits(get_vs())
            c.fpm = true
        elseif showing("baro") or baro_unset then
            if showing("baro") or blink then
                if baro_hpa then
                    c.digits = digits(round(get_baro() * HPA, 1))        -- no comma: 1029 on a real unit
                    c.hpa = true
                else
                    c.digits, c.comma, c.inhg = string.format("%04d", round(get_baro() * 100, 1)), true, true
                end
            end
        else
            c.digits, c.comma = digits(round(get_alt(), 1))
            c.ft = true
        end
        local z = alert.zone
        c.alert = z == "near" or (z == "left" and blink) or (z == "in" and t < alert.flash_till and blink)
        -- trim
        if st("autopilot_trim_fail") ~= 0 then
            c.pt = true
        elseif s.trim ~= 0 and blink then
            c.pt = true
            if s.trim > 0 then c.trim_up = true else c.trim_dn = true end
        end
        return c
    end

    ---------------------------------------------------------------- life cycle
    local function read_power()
        L.powered = not api.has(AP .. "autopilot_has_power") or st("autopilot_has_power") ~= 0
    end
    local function reset_session()
        held, temp, slew, repeat_at = {}, nil, nil, nil
        lost_lat, lost_gs, prompt_till, disc_till, disc_tone_till, alert_tone_till = nil, false, 0, 0, 0, 0
        prev, trim_since, arm_wait, off_wait, arm_want, to_alt_till = {}, nil, 0, 0, nil, 0
        hold_mode, slew_vs, pft_tone, icpt = nil, false, false, nil
        alert.zone = nil
    end
    local orig_step
    -- the unit was already on when the script loaded (engines running): no self test, baro is taken as set
    function L.setup()
        L.owner = api.geti("sim/aircraft/autopilot/preconfigured_ap_type") == 7 or cfg.allow_other_ap ~= 0
        if not L.owner then
            api.log("WARNING: autopilot type is not 7 (KAP 140 with altitude preselect): display only, "
                .. "nothing is sent to the autopilot")
        elseif api.has(HOLD_STEP) then
            orig_step = api.getf(HOLD_STEP)
            api.setf(HOLD_STEP, cfg.alt_nudge_ft)
        end
        reset_session()
        pft, baro_unset = nil, false
        read_power()
        for _, k in ipairs(Logic.KEYS) do keys[k], L.anim[k] = Motion.press(), 0 end
        for _, k in ipairs(Logic.KNOBS) do knobs[k] = Motion.knob(L.angle[k]) end
        L.down = {}
        read_state()
        s.trim = 0
        L.scr = build()
    end
    function L.shutdown()
        if slew and L.powered and s.engaged then fire(CMD.alt) end    -- not left climbing with nobody holding the key
        if orig_step then api.setf(HOLD_STEP, orig_step) orig_step = nil end
        if src_ours then api.seti(CRS_SRC, 2) src_ours = false end
        reset_session()
        L.down = {}
        for _, k in ipairs(Logic.KEYS) do L.anim[k] = 0 end
        L.powered, L.key_light, L.annun_p, L.annun_r, L.tone_disc, L.tone_alert, L.scr = false, 0, 0, 0, 0, 0, {}
    end

    function L.update(dt)
        dt = math.min(MAX_DT, math.max(0, dt or 0))
        t = t + dt
        local was = L.powered
        read_power()
        if L.powered and not was then reset_session() pft, baro_unset = t, true
        elseif not L.powered and was then reset_session() pft, baro_unset = nil, false end
        read_state()
        s.trim = 0
        if L.powered then
            held_keys()
            knob_arm()
            intercept()
            edges()
            if pft then
                local all_at = pft + cfg.pft_steps * cfg.pft_step_s
                if t >= all_at and not pft_tone then pft_tone, disc_tone_till = true, all_at + cfg.disc_tone_s end
                if t >= all_at + cfg.pft_all_s then pft, disc_till = nil, 0 end
            end
            if not pft then
                alerter()
                s.trim = trim_arrow()
            end
        end
        rev_course()                                   -- also without power: puts the course source back
        L.scr = build()
        local on = ready()
        L.annun_p = on and s.p and 1 or 0
        L.annun_r = on and s.r and 1 or 0
        L.tone_disc = L.powered and t < disc_tone_till and 1 or 0
        L.tone_alert = on and t < alert_tone_till and 1 or 0
        -- the knob with electrical failures. The one without _manual is dimmed
        -- again by the light outside, which leaves the lettering almost black at night
        local dim = api.getfa("sim/cockpit2/electrical/instrument_brightness_ratio_manual", cfg.lighting_dimmer) or 1
        L.key_light = L.powered and clamp(dim * cfg.key_light_gain, 0, 1) or 0
        for _, k in ipairs(Logic.KEYS) do L.anim[k] = keys[k]:update(dt, L.down[k] == true) end
        for _, k in ipairs(Logic.KNOBS) do L.angle[k] = knobs[k]:update(dt) end
    end

    -- screen brightness for X-Plane: the photocell. ambient = X-Plane's own "readable now" level.
    -- The result x the full brightness declared in the screen OBJ
    function L.brightness(ambient)
        if not L.powered then return 0 end
        return clamp(math.max(type(ambient) == "number" and ambient or 1, cfg.display_min) * cfg.display_gain, 0, 1)
    end
    return L
end

return Logic
