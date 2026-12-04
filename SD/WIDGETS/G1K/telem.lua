-- G1K telemetry decoder
-- ArduPilot FrSky passthrough telemetry carried in CRSF custom frames (ELRS link):
--   frame type 0x80 (or legacy 0x7F), sub type 0xF0 = one packet, 0xF2 = packet array, 0xF1 = status text.
-- Each passthrough packet is an app id (0x5001..0x500D) plus a 32-bit value.
-- Units after decoding: degrees, metres, m/s, volts, amps, mAh.

local ext = bit32.extract
local min, floor = math.min, math.floor

local M = {}

local MAX_MSGS = 30

function M.new()
  return {
    roll = 0, pitch = 0, yaw = 0,           -- attitude (deg)
    vs = 0, gs = 0, as = nil,                -- vertical speed, ground speed, airspeed (m/s); as = nil without airspeed
    alt = 0, msl = 0,                        -- altitude above home, GPS altitude above mean sea level (m)
    homeDist = 0, homeBrg = 0,               -- distance (m) and bearing (deg, from north) from the aircraft to home
    mode = 0, armed = false, flying = false, -- mode = ArduPlane mode number + 1 (0 = unknown)
    battFs = false, ekfFs = 0, fs = false, thr = 0, imuTemp = 0,
    sats = 0, fix = 0, hdop = 0,
    volt = 0, curr = 0, mah = 0, volt2 = 0, curr2 = 0, mah2 = 0, cap = 0, cap2 = 0,
    wpNum = 0, wpDist = 0, wpBrg = 0, hasWp = false,
    windDir = 0, windSpd = 0, hasWind = false,
    rng = 0,
    lastRx = 0, rxCount = 0,                 -- time of the last frame (10 ms ticks), frames received
    msgs = {}, msgSeq = 0,                   -- status messages, newest last; msgSeq counts every message
  }
end

local function addMsg(t, sev, text, now)
  local m = t.msgs
  -- ArduPilot repeats some messages: count repeats instead of filling the list
  local last = m[#m]
  if last and last.text == text then
    last.n, last.time = last.n + 1, now
  else
    m[#m + 1] = { text = text, sev = sev, time = now, n = 1 }
    if #m > MAX_MSGS then table.remove(m, 1) end
  end
  t.msgSeq = t.msgSeq + 1
end
M.addMsg = addMsg

-- decode one passthrough packet
local function process(t, id, v, now)
  if id == 0x5006 then                       -- attitude and rangefinder
    t.roll = (min(ext(v, 0, 11), 1800) - 900) * 0.2
    t.pitch = (min(ext(v, 11, 10), 900) - 450) * 0.2
    t.rng = ext(v, 22, 10) * 10 ^ ext(v, 21, 1) * 0.01
  elseif id == 0x5005 then                   -- vertical speed, horizontal speed, yaw
    local vs = ext(v, 1, 7) * 10 ^ ext(v, 0, 1) * 0.1
    if ext(v, 8, 1) == 1 then vs = -vs end
    t.vs = vs
    local hs = ext(v, 10, 7) * 10 ^ ext(v, 9, 1) * 0.1
    if ext(v, 28, 1) == 1 then t.as = hs else t.gs = hs end
    t.yaw = ext(v, 17, 11) * 0.2
  elseif id == 0x5001 then                   -- autopilot status
    t.mode = ext(v, 0, 5)
    t.flying = ext(v, 7, 1) == 1
    t.armed = ext(v, 8, 1) == 1
    t.battFs = ext(v, 9, 1) == 1
    t.ekfFs = ext(v, 10, 2)
    t.fs = ext(v, 12, 1) == 1
    local th = ext(v, 19, 6) * 100 / 63
    if ext(v, 25, 1) == 1 then th = -th end
    t.thr = th
    t.imuTemp = ext(v, 26, 6) + 19
  elseif id == 0x5002 then                   -- GPS status and altitude MSL
    t.sats = ext(v, 0, 4)
    t.fix = ext(v, 4, 2) + ext(v, 14, 2)
    t.hdop = ext(v, 7, 7) * 10 ^ ext(v, 6, 1) * 0.1
    local a = ext(v, 24, 7) * 10 ^ ext(v, 22, 2) * 0.1
    if ext(v, 31, 1) == 1 then a = -a end
    t.msl = a
  elseif id == 0x5003 or id == 0x5008 then   -- battery 1 / battery 2
    local volt, curr, mah = ext(v, 0, 9) * 0.1, ext(v, 10, 7) * 10 ^ ext(v, 9, 1) * 0.1, ext(v, 17, 15)
    if id == 0x5003 then t.volt, t.curr, t.mah = volt, curr, mah
    else t.volt2, t.curr2, t.mah2 = volt, curr, mah end
  elseif id == 0x5004 then                   -- home
    t.homeDist = ext(v, 2, 10) * 10 ^ ext(v, 0, 2)
    local a = ext(v, 14, 10) * 10 ^ ext(v, 12, 2) * 0.1
    if ext(v, 24, 1) == 1 then a = -a end
    t.alt = a
    t.homeBrg = ext(v, 25, 7) * 3
  elseif id == 0x5007 then                   -- parameters
    local pid, val = ext(v, 24, 8), ext(v, 0, 24)
    if pid == 4 then t.cap = val elseif pid == 5 then t.cap2 = val elseif pid == 1 then t.frame = val end
  elseif id == 0x500C then                   -- wind: direction it comes from (deg, north) and speed
    t.windDir = ext(v, 0, 7) * 3
    t.windSpd = ext(v, 8, 7) * 10 ^ ext(v, 7, 1) * 0.1
    t.hasWind = true
  elseif id == 0x500D then                   -- waypoint: index, distance (m), bearing (deg, north)
    t.wpNum = ext(v, 0, 11)
    t.wpDist = ext(v, 13, 10) * 10 ^ ext(v, 11, 2)
    t.wpBrg = ext(v, 23, 7) * 3
    t.hasWp = true
  end
end
M.process = process

local function u32(d, i)
  return d[i] + d[i + 1] * 256 + d[i + 2] * 65536 + d[i + 3] * 16777216
end

-- read every frame waiting in the widget telemetry queue (up to maxFrames)
function M.pump(t, now, maxFrames)
  for _ = 1, maxFrames do
    local cmd, d = crossfireTelemetryPop()
    if cmd == nil then return end
    if (cmd == 0x80 or cmd == 0x7F) and d ~= nil and #d >= 2 then
      local o = 1
      -- some firmware versions keep the destination/origin bytes in front of the sub type
      if d[1] ~= 0xF0 and d[1] ~= 0xF1 and d[1] ~= 0xF2 and #d > 3 then o = 3 end
      local st = d[o]
      if st == 0xF0 and #d >= o + 6 then
        process(t, d[o + 1] + d[o + 2] * 256, u32(d, o + 3), now)
      elseif st == 0xF2 then
        local n = min(d[o + 1] or 0, 9)
        for k = 0, n - 1 do
          local b = o + 2 + k * 6
          if d[b + 5] == nil then break end
          process(t, d[b] + d[b + 1] * 256, u32(d, b + 2), now)
        end
      elseif st == 0xF1 then
        local c = {}
        for i = o + 2, #d do
          if d[i] == 0 then break end
          c[#c + 1] = string.char(d[i])
        end
        if #c > 0 then addMsg(t, d[o + 1] or 6, table.concat(c), now) end
      end
      t.lastRx = now
      t.rxCount = t.rxCount + 1
    end
  end
end

-- simulated flight for the Demo option (no aircraft needed)
local DEMO_MSGS = {
  { 6, "Demo mode: simulated telemetry" }, { 4, "PreArm: Waiting for RC" }, { 6, "Mission: 3 WP" },
  { 6, "Reached waypoint #2 dist 18m" }, { 2, "Battery 1 is low 14.2V used 2810 mAh" }, { 6, "EKF3 IMU0 is using GPS" },
}
function M.demo(t, now)
  local s = now / 100
  local sin, cos = math.sin, math.cos
  t.roll = 35 * sin(s * 0.7)
  t.pitch = 10 * sin(s * 0.45)
  t.yaw = (s * 12) % 360
  t.as = (65 + 15 * sin(s * 0.3)) / 3.6
  t.gs = t.as + 2
  t.alt = 110 + 30 * sin(s * 0.2)
  t.msl = t.alt + 32
  t.vs = 6 * cos(s * 0.2)
  t.thr = 62 + 20 * sin(s * 0.5)
  t.mode = (floor(s / 20) % 2 == 0) and 11 or 6     -- AUTO / FBWA
  t.armed, t.flying = true, true
  t.sats, t.fix, t.hdop = 14, 3, 0.8
  t.volt, t.curr, t.cap = 15.4 - s * 0.001 % 2, 8.4 + 2 * sin(s * 0.4), 5000
  t.mah = floor(s * 2.5) % 5000
  t.homeDist, t.homeBrg = 800 + 300 * sin(s * 0.05), 200
  t.wpNum, t.wpDist, t.wpBrg, t.hasWp = 3, 420, 120, true
  t.windDir, t.windSpd, t.hasWind = 240, 3.4, true
  t.lastRx = now
  local k = floor(s / 8)
  if k ~= t.demoK then
    t.demoK = k
    local dm = DEMO_MSGS[k % #DEMO_MSGS + 1]
    addMsg(t, dm[1], dm[2], now)
  end
end

return M
