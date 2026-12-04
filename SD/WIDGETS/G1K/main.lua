-- G1K - Garmin G1000 style flight display for ArduPlane on EdgeTX (colour radios, 480x272)
-- Telemetry: ArduPilot passthrough over CRSF/ELRS (ArduPilot RC_OPTIONS bit 8 enabled).
-- Pages: PFD, NAV (HSI + map), ENERGY, MESSAGES. ENTER, a tap or the scroll wheel change page (full screen).
--
-- Widget options:
--   Layout  1 Boxed, 2 G1000 (semi-transparent tapes), 3 Clean (tapes without background)
--   Units   1 metric (km/h, m, m/s, km), 2 aviation (kt, ft, ft/min, nm)
--   WindTo  wind arrow points where the wind goes (G1000); off = where it comes from
--   Sounds  voice alerts: G1K sound pack if installed, otherwise the Yaapu files
--   Demo    simulated flight, no aircraft needed

local VERSION = "1.1"
local DIR = "/WIDGETS/G1K/"
local SOUND_DIRS = { "/SOUNDS/g1k/en/", "/SOUNDS/yaapu0/en/" }   -- first one found is used
local STALE = 300                        -- telemetry considered lost after 3 s without frames (10 ms ticks)

-- flight director: same lateral guidance law as ArduPlane (L1). Match these to the aircraft parameters.
local NAV_PERIOD = 17                    -- NAVL1_PERIOD
local NAV_DAMPING = 0.75                 -- NAVL1_DAMPING
local ROLL_LIMIT = 45                    -- ROLL_LIMIT_DEG (LIM_ROLL_CD / 100)
local RTL_RADIUS = 80                    -- no FD inside this distance from home in RTL (the aircraft loiters)
local ALT_REL_WARN = 120                 -- voice warning above this height over home (m)

local floor, max, min, abs, sin, atan, rad, deg = math.floor, math.max, math.min, math.abs, math.sin, math.atan, math.rad, math.deg
local fmt = string.format

local UNITS = {
  { spd = 3.6, spdL = "km/h", toKmh = 1, alt = 1, altL = "m", altTick = 5, altLab = 20, altK = 3,
    vs = 1, vsMax = 3, vsLab = 1, dist = 0.001, distL = "km", short = 1, shortL = "m", bg1 = "bg1.png" },
  { spd = 1.94384, spdL = "kt", toKmh = 1.852, alt = 3.28084, altL = "ft", altTick = 10, altLab = 50, altK = 1,
    vs = 196.85, vsMax = 600, vsLab = 2, dist = 1 / 1852, distL = "nm", short = 3.28084, shortL = "ft", bg1 = "bg1a.png" },
}
-- distance text: short unit below 1000 (m or ft), long unit above (km or nm)
for _, u in ipairs(UNITS) do
  u.distStr = function(m)
    local s = m * u.short
    if s < 1000 then return fmt("%d %s", floor(s + 0.5), u.shortL) end
    local l = m * u.dist
    return (l < 10 and fmt("%.1f %s", l, u.distL)) or fmt("%d %s", floor(l + 0.5), u.distL)
  end
end

-- ArduPlane flight modes (index = mode number + 1, as sent in the telemetry)
local MODES = { "MANUAL", "CIRCLE", "STABILIZE", "TRAINING", "ACRO", "FBWA", "FBWB", "CRUISE", "AUTOTUNE", "MODE 9",
  "AUTO", "RTL", "LOITER", "TAKEOFF", "AVOID ADSB", "GUIDED", "INIT", "QSTABILIZE", "QHOVER", "QLOITER", "QLAND",
  "QRTL", "QAUTOTUNE", "QACRO", "THERMAL", "L2QLAND", "AUTOLAND" }
local MODE_SOUND = { "manual", "circle", "stabilize", "training", "acro", "fbwa", "fbwb", "cruise", "autotune", nil,
  "auto", "rtl", "loiter", "takeoff", "avoidadsb", "guided", nil, "qstabilize", "qhover", "qloiter", "qland",
  "qrtl", "qautotune", "qacro", "thermal", "loiter2qland", "autoland" }
local GPS_TEXT = { [0] = "NO GPS", "NO FIX", "2D FIX", "3D FIX", "DGPS", "RTK FLT", "RTK FIX" }
local PAGES = { "PFD", "NAV", "ENERGY", "MESSAGES" }

local T, P, Q   -- telemetry, PFD drawing, other pages

local function update(w, options)
  local li = (options and options.Layout) or 1
  if li < 1 or li > 3 then li = 1 end
  w.layout = li
  local ui = (options and options.Units) or 1
  w.u = UNITS[ui] or UNITS[1]
  w.windTo = (options and options.WindTo == 1) or false
  w.sounds = (options and options.Sounds == 1) or false
  w.demo = (options and options.Demo == 1) or false
end

local function fieldId(name)
  local f = getFieldInfo(name)
  return f and f.id or nil
end

local function findSoundDir()
  for _, dir in ipairs(SOUND_DIRS) do
    local f = io.open(dir .. "armed.wav", "r")
    if f then io.close(f); return dir end
  end
  return SOUND_DIRS[#SOUND_DIRS]
end

local function create(zone, options)
  T = T or loadScript(DIR .. "telem.lua")()
  P = P or loadScript(DIR .. "pfd.lua")()
  Q = Q or loadScript(DIR .. "pages.lua")()
  P.init(); Q.init(P)
  local w = { zone = zone, t = T.new(), d = { e = {} }, page = 1,
              frames = 0, fps = 0, t0 = getTime(), last = getTime(),
              flightTime = 0, travel = 0, prevMode = -1, prevArmed = nil, nextLink = 0, lq = 0, txPct = 0,
              trail = {}, trailMax = 0, nextTrail = 0, hist = { v = {}, c = {}, vlo = 0, vhi = 1, chi = 10 }, nextHist = 0,
              flags = {} }
  w.img = {}
  for _, n in ipairs({ "bg1.png", "bg1a.png", "top.png", "bot.png", "adi.png", "adi_fw.png" }) do w.img[n] = Bitmap.open(DIR .. n) end
  w.idLQ, w.idTx = fieldId("RQly"), fieldId("tx-voltage")
  local gs = getGeneralSettings()
  w.battMin, w.battMax = gs.battMin or 6.6, gs.battMax or 8.4
  w.soundDir = findSoundDir()
  update(w, options)
  T.addMsg(w.t, 6, "G1K " .. VERSION .. " ready", getTime())
  return w
end

local function play(w, name)
  if w.sounds and name then playFile(w.soundDir .. name .. ".wav") end
end

-- play a sound once when a condition becomes true (and optionally another when it ends)
local function edge(w, key, cond, onName, offName)
  local was = w.flags[key]
  if was ~= nil and cond ~= was then play(w, cond and onName or offName) end
  w.flags[key] = cond
end

local function push(list, v, n)
  list[#list + 1] = v
  if #list > n then table.remove(list, 1) end
end

-- telemetry, timers, history and sounds: runs in refresh and in background
local function tick(w)
  local now = getTime()
  local t = w.t
  if w.demo then T.demo(t, now) else T.pump(t, now, 40) end
  local dt = (now - w.last) / 100
  w.last = now
  -- home elevation above MSL: GPS MSL altitude is coarse (10 m steps above 100 m), so the display uses
  -- home MSL + altitude over home; home MSL is averaged on the ground and followed slowly in flight
  if (t.fix >= 3 and t.rxCount > 0) or w.demo then
    local est = t.msl - t.alt
    if not w.homeMsl then w.homeMsl = est
    else w.homeMsl = w.homeMsl + (est - w.homeMsl) * (t.armed and 0.002 or 0.05) end
  end
  if dt > 0 and dt < 2 and t.armed then
    w.flightTime = w.flightTime + dt
    w.travel = w.travel + t.gs * dt
  end
  -- map trail (every 3 s, last 60 points) and battery history (every 5 s, last 5 minutes)
  if now >= w.nextTrail and t.fix >= 3 and t.homeDist > 0 then
    w.nextTrail = now + 300
    local ab = rad(t.homeBrg + 180)
    push(w.trail, t.homeDist * sin(ab), 120); push(w.trail, t.homeDist * math.cos(ab), 120)
    w.trailMax = max(w.trailMax, t.homeDist)
  end
  if now >= w.nextHist and t.volt > 0 then
    w.nextHist = now + 500
    local h = w.hist
    push(h.v, t.volt, 60); push(h.c, t.curr, 60)
    local lo, hi, ch = 99, 0, 10
    for i = 1, #h.v do lo = min(lo, h.v[i]); hi = max(hi, h.v[i]); ch = max(ch, h.c[i]) end
    h.vlo, h.vhi, h.chi = floor(lo) - 1, floor(hi) + 1, floor(ch / 10 + 1) * 10
  end
  -- voice: arming, flight mode, alerts
  if w.prevArmed ~= nil and t.armed ~= w.prevArmed then play(w, t.armed and "armed" or "disarmed") end
  w.prevArmed = t.armed
  if t.mode ~= w.prevMode then
    if w.prevMode >= 0 and t.mode > 0 then play(w, MODE_SOUND[t.mode]) end
    w.prevMode = t.mode
  end
  if t.rxCount > 0 or w.demo then
    edge(w, "lost", (now - t.lastRx) > STALE, "telemlost", "telemok")
    edge(w, "gps", t.fix >= 3, "gpsfix", "gpsnofix")
    edge(w, "bfs", t.battFs, "battfs", nil)
    edge(w, "fs", t.fs, "failsafe", nil)
    edge(w, "ekf", t.ekfFs > 0, "ekf", nil)
    local hi = w.flags.altHi
    if t.alt > ALT_REL_WARN then hi = true elseif t.alt < ALT_REL_WARN - 10 then hi = false end
    edge(w, "alt", hi or false, "altwarn", nil)
    w.flags.altHi = hi
  end
  -- link quality and radio battery, twice per second
  if now >= w.nextLink then
    w.nextLink = now + 50
    if not w.idLQ then w.idLQ = fieldId("RQly") end   -- the sensor appears after telemetry discovery
    w.lq = (w.idLQ and getValue(w.idLQ)) or 0
    local v = (w.idTx and getValue(w.idTx)) or 0
    w.txPct = max(0, min(100, floor((v - w.battMin) / (w.battMax - w.battMin) * 100 + 0.5)))
  end
  return now
end

local function clock(s)
  s = floor(s)
  if s < 3600 then return fmt("%02d:%02d", floor(s / 60), s % 60) end
  return fmt("%d:%02d", floor(s / 3600), floor(s / 60) % 60)
end

-- display values derived from the telemetry
local function build(w, now)
  local t, d, u = w.t, w.d, w.u
  local C = P.C
  d.u = u
  d.roll, d.pitch, d.yaw = t.roll, t.pitch, t.yaw
  d.vs = t.vs * u.vs
  d.vsTxt = (u.vs == 1) and fmt("%+.1f", d.vs) or fmt("%+d", floor(d.vs / 10 + 0.5) * 10)
  d.alt = t.alt * u.alt
  d.msl = (w.homeMsl and (w.homeMsl + t.alt) or t.msl) * u.alt
  d.spdK = (t.as or t.gs) * u.spd
  d.gsK = t.gs * u.spd
  d.stale = (now - t.lastRx) > STALE
  d.armed = t.armed
  d.modeName = MODES[t.mode] or "----"
  d.modeCol = t.armed and C.green or C.dim
  local gt = GPS_TEXT[t.fix] or "GPS"
  d.gpsText = t.fix >= 2 and fmt("%s %d", gt, t.sats) or gt
  d.gpsCol = t.fix >= 3 and C.cyan or C.red
  d.lq, d.txPct = w.lq, w.txPct
  -- home and waypoint
  d.homeBrg, d.homeOn, d.homeDist = t.homeBrg, t.homeDist >= 10, t.homeDist
  d.homeTxt = u.distStr(t.homeDist)
  local nav = MODES[t.mode]
  d.wpBrg, d.wpNum, d.wpDistM = t.wpBrg, t.wpNum, t.wpDist
  d.wpOn = t.hasWp and t.wpNum > 0 and (nav == "AUTO")
  d.wpTxt = u.distStr(t.wpDist)
  d.ete = (t.gs > 2) and clock(t.wpDist / t.gs) or "--"
  d.trailMax = w.trailMax
  -- flight director: bank angle the L1 guidance law asks for to fly towards the target
  local target = nil
  if d.wpOn then target = t.wpBrg elseif nav == "RTL" and t.homeDist > RTL_RADIUS then target = t.homeBrg end
  d.fdOn = target ~= nil
  if target then
    local eta = rad(max(-90, min(90, ((target - t.yaw + 540) % 360) - 180)))
    local v = max(t.gs, 5)
    local acc = 4 * NAV_DAMPING * NAV_DAMPING * v * v / (NAV_DAMPING * NAV_PERIOD * v / math.pi) * sin(eta)
    d.fdRoll = max(-ROLL_LIMIT, min(ROLL_LIMIT, deg(atan(acc / 9.81))))
    d.fdPitch = t.pitch
  end
  -- wind: direction it comes from; the arrow shows from or to, relative to the heading
  d.windOn = t.hasWind and t.windSpd > 0.3
  d.windDir = floor(t.windDir + 0.5) % 360
  d.windK = floor(t.windSpd * u.spd + 0.5)
  d.windArrow = (t.windDir - t.yaw + (w.windTo and 180 or 0)) % 360
  -- message line: alerts first
  if d.stale then d.alert = (t.rxCount == 0) and "NO TELEMETRY - waiting for data" or "TELEMETRY LOST"
  elseif t.battFs then d.alert = "BATTERY FAILSAFE"
  elseif t.fs then d.alert = "FAILSAFE"
  elseif t.ekfFs > 0 then d.alert = "EKF FAILSAFE"
  else d.alert = nil end
  d.lastMsg = t.msgs[#t.msgs]
  d.msgAge = d.lastMsg and (now - d.lastMsg.time) or 0
  -- energy
  local distL = w.travel * u.dist
  local cap = t.cap
  local endur = (cap > 0 and t.curr > 0.5) and floor((cap - t.mah) * 60 / (t.curr * 1000)) or nil
  local eff = distL > 0.1 and tostring(floor(t.mah / distL + 0.5)) or "--"
  if not w.cells and t.volt > 3 then w.cells = math.ceil(t.volt / 4.3) end
  local e = d.e
  e.volt, e.curr, e.mah, e.cap, e.thr, e.battFs = t.volt, t.curr, t.mah, cap, t.thr, t.battFs
  e.volt2, e.curr2, e.mah2 = t.volt2, t.curr2, t.mah2
  e.cells = w.cells or 0
  e.endur = endur and fmt("%d min", max(0, endur)) or "--"
  e.eff = (eff ~= "--") and (eff .. " mAh/" .. u.distL) or "--"
  -- bottom bar: {x, value, unit, colour}
  local hs = t.homeDist * u.short
  d.bottom = {
    { 0, hs < 1000 and tostring(floor(hs)) or fmt("%.1f", t.homeDist * u.dist), hs < 1000 and u.shortL or u.distL },
    { 56, clock(w.flightTime), "" },
    { 110, fmt("%.1f", distL), u.distL },
    { 160, tostring(floor(t.thr + 0.5)), "%" },
    { 204, fmt("%.1f", t.volt), "V", t.battFs and C.red or C.green },
    { 258, endur and tostring(max(0, endur)) or "--", "min" },
    { 308, fmt("%.1f", t.curr), "A" },
    { 356, eff, "mAh/" .. u.distL },
    { 420, tostring(t.mah), "mAh" },
  }
  return d
end

local function background(w)
  tick(w)
end

local function refresh(w, event, touchState)
  local now = tick(w)
  if event ~= nil then
    if event == EVT_VIRTUAL_ENTER or event == EVT_VIRTUAL_NEXT or (touchState and event == EVT_TOUCH_TAP) then
      w.page = w.page % #PAGES + 1
    elseif event == EVT_VIRTUAL_PREV then
      w.page = (w.page + #PAGES - 2) % #PAGES + 1
    end
  end
  local d = build(w, now)
  local z = w.zone
  if (z.w or 480) < 480 or (z.h or 272) < 272 then
    P.small(z, d)
  elseif w.page == 2 then
    Q.nav(d, w.img, w.trail, 2, #PAGES)
  elseif w.page == 3 then
    Q.energy(d, w.img, w.hist, 3, #PAGES)
  elseif w.page == 4 then
    Q.messages(d, w.t.msgs, now, w.fps, 4, #PAGES)
  else
    P.pfd(w.layout, d, w.img)
  end
  w.frames = w.frames + 1
  if now - w.t0 >= 200 then
    w.fps = w.frames * 100 / (now - w.t0)
    w.frames, w.t0 = 0, now
  end
end

return { name = "G1K PFD",
         options = { { "Layout", VALUE, 1, 1, 3 }, { "Units", VALUE, 1, 1, 2 }, { "WindTo", BOOL, 0 },
                     { "Sounds", BOOL, 1 }, { "Demo", BOOL, 0 } },
         create = create, update = update, refresh = refresh, background = background }
