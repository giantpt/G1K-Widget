-- G1K extra pages: NAV (HSI + map), ENERGY, MESSAGES
local W, H = 480, 272
local sin, cos, rad, floor, abs, max, min, sqrt = math.sin, math.cos, math.rad, math.floor, math.abs, math.max, math.min, math.sqrt
local fmt = string.format

local Q = {}
local P, C                                    -- drawing helpers and colours from pfd.lua

function Q.init(pfd)
  P, C = pfd, pfd.C
end

local function frame(x, y, w, h)
  P.fill(x, y, w, h, C.panel); P.rect(x, y, w, h, C.blue)
end

local function header(img, d)
  if img["top.png"] then lcd.drawBitmap(img["top.png"], 0, 0) end
  P.topBar(d)
end

local function pageTag(name, n, total)
  P.text(472, 255, fmt("%s  %d/%d", name, n, total), SMLSIZE + RIGHT, C.dgrey)
end

-- ---------- NAV: HSI on the left, north-up map on the right ----------
local HX, HY, HR = 124, 132, 86
local CARD = { [0] = "N", [3] = "3", [6] = "6", [9] = "E", [12] = "12", [15] = "15", [18] = "S", [21] = "21",
               [24] = "24", [27] = "W", [30] = "30", [33] = "33" }

local function pointer(rel, r1, r2, c, diamond)
  local a = rad(rel)
  local sa, ca = sin(a), -cos(a)
  P.line(HX + sa * r1, HY + ca * r1, HX + sa * r2, HY + ca * r2, c)
  local tx, ty = HX + sa * (r2 + 1), HY + ca * (r2 + 1)
  if diamond then
    P.tri(tx + ca * 6, ty - sa * 6, tx - ca * 6, ty + sa * 6, tx + sa * 8, ty + ca * 8, c)
    P.tri(tx + ca * 6, ty - sa * 6, tx - ca * 6, ty + sa * 6, tx - sa * 8, ty - ca * 8, c)
  else
    P.tri(tx + sa * 10, ty + ca * 10, tx + ca * 6, ty - sa * 6, tx - ca * 6, ty + sa * 6, c)
  end
end

local function hsi(d)
  local h0 = d.yaw
  frame(4, 27, 240, 198)
  -- compass card, rotates with the heading
  for a = 0, 350, 10 do
    local r = rad(a - h0)
    local sa, ca = sin(r), -cos(r)
    local L = (a % 30 == 0) and 10 or 5
    P.line(HX + sa * HR, HY + ca * HR, HX + sa * (HR - L), HY + ca * (HR - L), C.white)
    if a % 30 == 0 then
      local lr = HR - 20
      P.text(HX + sa * lr, HY + ca * lr - 7, CARD[a / 10], SMLSIZE + CENTER, (a % 90 == 0) and C.cyan or C.white)
    end
  end
  -- pointers: next waypoint (magenta), home (cyan)
  if d.wpOn then pointer(d.wpBrg - h0, 30, HR - 26, C.mag, true) end
  if d.homeOn then pointer(d.homeBrg - h0, 30, HR - 26, C.cyan, false) end
  -- aircraft symbol and lubber line
  P.tri(HX, HY - 12, HX - 9, HY + 9, HX + 9, HY + 9, C.yellow)
  P.tri(HX, HY - HR - 1, HX - 6, HY - HR - 11, HX + 6, HY - HR - 11, C.white)
  P.fill(HX - 22, 29, 44, 18, C.bg); P.rect(HX - 22, 29, 44, 18, C.white)
  P.text(HX, 30, fmt("%03d", floor(h0 + 0.5) % 360), BOLD + CENTER, C.white)
  -- wind (top left corner of the HSI)
  if d.windOn then
    P.text(10, 178, "WIND", SMLSIZE, C.cyan)
    P.windArrow(56, 186, d.windArrow, 7, C.cyan)
    P.text(10, 192, fmt("%03d", d.windDir), SMLSIZE, C.white)
    P.text(10, 206, fmt("%d %s", d.windK, d.u.spdL), SMLSIZE, C.white)
  end
  -- ground speed (top right corner)
  P.text(238, 50, "GS", SMLSIZE + RIGHT, C.cyan)
  P.text(238, 64, tostring(floor(d.gsK + 0.5)), BOLD + RIGHT, C.white)
end

local MX, MY, MW, MH = 250, 27, 226, 198
local SCALES = { 100, 200, 500, 1000, 2000, 5000, 10000, 20000, 50000 }

local function map(d, trail)
  frame(MX, MY, MW, MH)
  local cx, cy = MX + floor(MW / 2), MY + floor(MH / 2)
  -- aircraft position from home: opposite of the bearing to home
  local ab = rad(d.homeBrg + 180)
  local ax, ay = d.homeDist * sin(ab), d.homeDist * cos(ab)     -- metres east, north
  local ext = max(d.homeDist, d.trailMax or 0, d.wpOn and (d.homeDist + d.wpDistM) or 0)
  local scale = SCALES[#SCALES]
  for i = 1, #SCALES do if SCALES[i] * 0.9 >= ext then scale = SCALES[i]; break end end
  local k = (MH / 2 - 10) / scale                                   -- pixels per metre
  -- north mark
  P.tri(MX + 9, MY + 5, MX + 5, MY + 12, MX + 13, MY + 12, C.cyan)
  P.text(MX + 9, MY + 12, "N", SMLSIZE + CENTER, C.cyan)
  -- breadcrumb trail
  for i = 1, #trail, 2 do
    local px, py = cx + trail[i] * k, cy - trail[i + 1] * k
    if px > MX + 1 and px < MX + MW - 3 and py > MY + 1 and py < MY + MH - 3 then P.fill(floor(px), floor(py), 2, 2, C.dgrey) end
  end
  -- home
  P.fill(cx - 4, cy - 4, 9, 9, C.cyan)
  P.text(cx + 7, cy - 6, "H", SMLSIZE, C.cyan)
  -- next waypoint
  local px, py = cx + ax * k, cy - ay * k
  if d.wpOn then
    local wb = rad(d.wpBrg)
    local wx, wy = px + d.wpDistM * sin(wb) * k, py - d.wpDistM * cos(wb) * k
    if wx > MX + 6 and wx < MX + MW - 6 and wy > MY + 6 and wy < MY + MH - 6 then
      P.line(px, py, wx, wy, C.mag)
      P.tri(wx, wy - 6, wx + 5, wy, wx - 5, wy, C.mag); P.tri(wx, wy + 6, wx + 5, wy, wx - 5, wy, C.mag)
    end
  end
  -- aircraft (yellow arrow along the heading)
  px, py = max(MX + 8, min(MX + MW - 8, px)), max(MY + 8, min(MY + MH - 8, py))
  local h = rad(d.yaw)
  local sh, ch = sin(h), -cos(h)
  P.tri(px + sh * 9, py + ch * 9, px - sh * 6 + ch * 6, py - ch * 6 - sh * 6, px - sh * 6 - ch * 6, py - ch * 6 + sh * 6, C.yellow)
  -- scale: distance from the centre (home) to the top edge
  P.text(MX + MW - 6, MY + MH - 18, "scale " .. d.u.distStr(scale), SMLSIZE + RIGHT, C.dgrey)
end

function Q.nav(d, img, trail, n, total)
  P.fill(0, 0, W, H, C.bg)
  header(img, d)
  hsi(d)
  map(d, trail)
  -- data strip
  frame(0, 227, W, 45)
  local u = d.u
  local items = {
    { 6, "HOME", d.homeTxt, C.cyan }, { 96, "BRG", fmt("%03d", floor(d.homeBrg + 0.5) % 360), C.cyan },
    { 150, "WP", d.wpOn and tostring(d.wpNum) or "--", C.mag }, { 196, "DIST", d.wpOn and d.wpTxt or "--", C.mag },
    { 290, "ETE", d.wpOn and d.ete or "--", C.mag }, { 350, "ALT", fmt("%d %s", floor(d.alt + 0.5), u.altL), C.white },
  }
  for i = 1, #items do
    local it = items[i]
    P.text(it[1], 231, it[2], SMLSIZE, it[4])
    P.text(it[1], 248, it[3], BOLD, C.white)
  end
  pageTag("NAV", n, total)
end

-- ---------- ENERGY ----------
local function graph(x, y, w, h, data, lo, hi, c, title, unit)
  frame(x, y, w, h)
  P.text(x + 6, y + 3, title, SMLSIZE, C.cyan)
  P.text(x + w - 6, y + 3, fmt("%g-%g %s", lo, hi, unit), SMLSIZE + RIGHT, C.dgrey)
  local n = #data
  if n < 2 then return end
  local gx, gy, gw, gh = x + 4, y + 20, w - 8, h - 24
  local dx = gw / 59
  local px, py
  for i = 1, n do
    local v = (data[i] - lo) / (hi - lo)
    local xx, yy = gx + (i - 1) * dx, gy + gh - max(0, min(1, v)) * gh
    if px then P.line(px, py, xx, yy, c) end
    px, py = xx, yy
  end
end

local function bar(x, y, w, h, frac, c)
  P.rect(x, y, w, h, C.grey)
  local f = max(0, min(1, frac))
  if f > 0 then P.fill(x + 2, y + 2, floor((w - 4) * f), h - 4, c) end
end

function Q.energy(d, img, hist, n, total)
  P.fill(0, 0, W, H, C.bg)
  header(img, d)
  local e = d.e
  frame(4, 27, 220, 223)
  -- battery voltage
  P.text(12, 30, "BATTERY", SMLSIZE, C.cyan)
  P.text(12, 44, fmt("%.1f", e.volt), DBLSIZE, e.battFs and C.red or C.green)
  P.text(100, 58, "V", MIDSIZE, C.cyan)
  if e.cells > 0 then P.text(216, 34, fmt("%dS  %.2f V/cell", e.cells, e.volt / e.cells), SMLSIZE + RIGHT, C.white) end
  -- current and power
  P.text(130, 50, fmt("%.1f A", e.curr), BOLD, C.white)
  P.text(130, 68, fmt("%d W", floor(e.volt * e.curr + 0.5)), BOLD, C.white)
  -- capacity
  P.text(12, 96, "USED", SMLSIZE, C.cyan)
  P.text(12, 110, e.cap > 0 and fmt("%d / %d mAh", e.mah, e.cap) or fmt("%d mAh", e.mah), BOLD, C.white)
  if e.cap > 0 then
    local rem = 1 - e.mah / e.cap
    bar(12, 132, 204, 16, rem, rem < 0.25 and C.red or (rem < 0.4 and C.yellow or C.green))
    P.text(216, 96, fmt("%d%%", floor(rem * 100 + 0.5)), BOLD + RIGHT, C.white)
  end
  -- endurance, efficiency, throttle
  P.text(12, 156, "ENDUR", SMLSIZE, C.cyan); P.text(12, 170, e.endur, BOLD, C.white)
  P.text(100, 156, "EFF", SMLSIZE, C.cyan); P.text(100, 170, e.eff, BOLD, C.white)
  P.text(12, 192, "THR", SMLSIZE, C.cyan); P.text(216, 190, fmt("%d%%", floor(e.thr + 0.5)), BOLD + RIGHT, C.white)
  bar(50, 194, 120, 14, e.thr / 100, C.blue)
  if e.volt2 > 0 then P.text(12, 220, fmt("BATT 2  %.1f V  %.1f A  %d mAh", e.volt2, e.curr2, e.mah2), SMLSIZE, C.white) end
  -- history graphs, last 5 minutes
  local vlo, vhi = hist.vlo, hist.vhi
  graph(230, 27, 246, 110, hist.v, vlo, vhi, C.green, "VOLTAGE", "V")
  graph(230, 140, 246, 110, hist.c, 0, hist.chi, C.yellow, "CURRENT", "A")
  pageTag("ENERGY", n, total)
end

-- ---------- MESSAGES ----------
function Q.messages(d, msgs, now, fps, n, total)
  P.fill(0, 0, W, H, C.bg)
  P.fill(0, 0, W, 23, C.panel); P.rect(0, 0, W, 23, C.blue)
  P.text(8, 3, "MESSAGES", BOLD, C.white)
  P.text(472, 4, fmt("%d  |  %.1f FPS", #msgs, fps), SMLSIZE + RIGHT, C.dgrey)
  local cnt, rows, y = #msgs, 14, 28
  for i = max(1, cnt - rows + 1), cnt do
    local m = msgs[i]
    local age = floor((now - m.time) / 100)
    local ts = age < 60 and fmt("%ds", age) or (age < 3600 and fmt("%dm", floor(age / 60)) or fmt("%dh", floor(age / 3600)))
    P.text(6, y, ts, SMLSIZE, C.dgrey)
    local s = m.text
    if m.n > 1 then s = s .. " (" .. m.n .. ")" end
    P.text(44, y, s, SMLSIZE, P.SEV_COL[m.sev] or C.white)
    y = y + 16
  end
  if cnt == 0 then P.text(240, 120, "No messages yet", MIDSIZE + CENTER, C.dgrey) end
  pageTag("MESSAGES", n, total)
end

return Q
