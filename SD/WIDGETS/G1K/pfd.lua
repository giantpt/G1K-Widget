-- G1K drawing: primary flight display (3 layouts) and messages page.
-- Speed: the colour is passed in the flags of each draw call (no lcd.setColor), and fixed frames and
-- labels come from images. The radio clears the widget picture on every refresh, so everything is
-- drawn every time.

local W, H = 480, 272
local PPD = 2.6                                   -- pixels per degree of pitch
local OPA = 7                                     -- tape opacity in the G1000 layout (0..15)

-- user settings (km/h and metres)
local SPD_MIN, SPD_CAUTION, SPD_MAX = 35, 90, 110 -- speed tape: red below MIN, yellow from CAUTION, red from MAX
local ALT_REL_WARN = 120                          -- altitude tape turns yellow above this height over home (m)

local sin, cos, rad, floor, abs, max, min = math.sin, math.cos, math.rad, math.floor, math.abs, math.max, math.min
local bor = bit32.bor
local fmt = string.format

local C = {}
local function initColors()
  C.bg     = lcd.RGB(0, 0, 0)
  C.panel  = lcd.RGB(7, 13, 20)
  C.sky    = lcd.RGB(0x15, 0x69, 0xF0)
  C.gnd    = lcd.RGB(0x8C, 0x5A, 0x17)
  C.white  = lcd.RGB(255, 255, 255)
  C.grey   = lcd.RGB(0xCF, 0xD8, 0xE3)
  C.dgrey  = lcd.RGB(0x80, 0x8A, 0x96)
  C.cyan   = lcd.RGB(0x38, 0xC8, 0xFF)
  C.blue   = lcd.RGB(0x1F, 0x8F, 0xD8)
  C.green  = lcd.RGB(0x1F, 0xE0, 0x70)
  C.yellow = lcd.RGB(0xFF, 0xD2, 0x1F)
  C.amber  = lcd.RGB(0xFF, 0x9A, 0x1F)
  C.red    = lcd.RGB(0xFF, 0x3B, 0x30)
  C.dim    = lcd.RGB(0x24, 0x34, 0x44)
  C.mag    = lcd.RGB(0xFF, 0x40, 0xFF)
end

-- ---------- drawing primitives (colour in the flags) ----------
local function fill(x, y, w, h, c) lcd.drawFilledRectangle(x, y, w, h, c) end
local function fillA(x, y, w, h, c, op) lcd.drawFilledRectangle(x, y, w, h, c, op) end
local function rect(x, y, w, h, c) lcd.drawRectangle(x, y, w, h, c) end
local function line(x1, y1, x2, y2, c)
  lcd.drawLine(floor(x1 + 0.5), floor(y1 + 0.5), floor(x2 + 0.5), floor(y2 + 0.5), SOLID, c)
end
local function text(x, y, s, flags, c) lcd.drawText(floor(x), floor(y), s, bor(flags, c)) end
local function textS(x, y, s, flags, c, shadow)
  if shadow then text(x + 1, y + 1, s, flags, C.bg) end
  text(x, y, s, flags, c)
end
local function tri(x1, y1, x2, y2, x3, y3, c)
  lcd.drawFilledTriangle(floor(x1 + 0.5), floor(y1 + 0.5), floor(x2 + 0.5), floor(y2 + 0.5),
                         floor(x3 + 0.5), floor(y3 + 0.5), c)
end
local function clampv(v, a) if v > a then return a elseif v < -a then return -a end return v end
local function wrap180(a) return ((a + 540) % 360) - 180 end

-- ---------- geometry ----------
local function inside(e, v, x, y)
  if e == 1 then return x >= v elseif e == 2 then return x <= v
  elseif e == 3 then return y >= v else return y <= v end
end
local function inter(e, v, px, py, qx, qy)
  if e <= 2 then local t = (v - px) / (qx - px); return v, py + t * (qy - py) end
  local t = (v - py) / (qy - py); return px + t * (qx - px), v
end
local function clipPoly(p, x0, y0, x1, y1)              -- Sutherland-Hodgman
  local lim = { x0, x1, y0, y1 }
  for e = 1, 4 do
    local n = #p
    if n == 0 then return p end
    local v, out = lim[e], {}
    local px, py = p[n - 1], p[n]
    local pin = inside(e, v, px, py)
    for i = 1, n, 2 do
      local qx, qy = p[i], p[i + 1]
      local qin = inside(e, v, qx, qy)
      if qin then
        if not pin then local ix, iy = inter(e, v, px, py, qx, qy); out[#out + 1] = ix; out[#out + 1] = iy end
        out[#out + 1] = qx; out[#out + 1] = qy
      elseif pin then
        local ix, iy = inter(e, v, px, py, qx, qy); out[#out + 1] = ix; out[#out + 1] = iy
      end
      px, py, pin = qx, qy, qin
    end
    p = out
  end
  return p
end
local function clipLine(x1, y1, x2, y2, x0, y0, xm, ym)  -- Liang-Barsky
  local dx, dy, t0, t1 = x2 - x1, y2 - y1, 0, 1
  local P = { -dx, dx, -dy, dy }
  local Q = { x1 - x0, xm - x1, y1 - y0, ym - y1 }
  for i = 1, 4 do
    if P[i] == 0 then
      if Q[i] < 0 then return nil end
    else
      local r = Q[i] / P[i]
      if P[i] < 0 then if r > t1 then return nil elseif r > t0 then t0 = r end
      else if r < t0 then return nil elseif r < t1 then t1 = r end end
    end
  end
  return x1 + t0 * dx, y1 + t0 * dy, x1 + t1 * dx, y1 + t1 * dy
end

-- ---------- layouts ----------
local LAYOUTS = {
  { full = false, adi = { 108, 48, 248, 176 }, cx = 232, cy = 144, lad = { 138, 56, 326, 200 },
    hdg = { 108, 26, 248, 20 }, spd = { 61, 26, 44, 198 }, alt = { 419, 62, 61, 138 }, vs = { 360, 62, 56, 162 },
    msg = { 110, 206, 244 }, bg = "box", ovl = "adi.png" },
  { full = true, adi = { 0, 25, 480, 200 }, cx = 240, cy = 125, lad = { 150, 52, 330, 200 },
    hdg = { 140, 27, 200, 20 }, spd = { 4, 50, 48, 150 }, alt = { 422, 50, 54, 150 }, vs = { 376, 50, 42, 150 },
    msg = { 120, 205, 240 }, bg = "alpha", ovl = "adi_fw.png" },
  { full = true, adi = { 0, 25, 480, 200 }, cx = 240, cy = 125, lad = { 150, 52, 330, 200 },
    hdg = { 140, 27, 200, 20 }, spd = { 4, 50, 48, 150 }, alt = { 422, 50, 54, 150 }, vs = { 376, 50, 42, 150 },
    msg = { 120, 205, 240 }, bg = "none", ovl = "adi_fw.png" },
}

local function tapeBg(g, x, y, w, h)
  if g.bg == "alpha" then fillA(x, y, w, h, C.bg, OPA); rect(x, y, w, h, C.blue) end
end

-- ---------- attitude indicator ----------
local LADDER = { -25, -20, -15, -10, -5, -2.5, 2.5, 5, 10, 15, 20, 25 }
local LLEN = { [2.5] = 10, [5] = 20, [10] = 44, [15] = 20, [20] = 44, [25] = 20 }
local FD_TRI = { { 0, -4, -34, 10, -30, 12 }, { 0, -4, -30, 12, 0, 3 }, { 0, -4, 34, 10, 30, 12 }, { 0, -4, 30, 12, 0, 3 } }

local function drawADI(g, d, img)
  local AX, AY, AW, AH = g.adi[1], g.adi[2], g.adi[3], g.adi[4]
  local CX, CY = g.cx, g.cy
  local r = rad(d.roll)
  local ux, uy = cos(r), -sin(r)          -- horizon direction
  local nx, ny = sin(r), cos(r)           -- normal towards the ground
  local off = d.pitch * PPD
  local hx, hy = CX + nx * off, CY + ny * off
  local L = 600
  fill(AX, AY, AW, AH, C.sky)
  local poly = clipPoly({ hx - ux * L, hy - uy * L, hx + ux * L, hy + uy * L,
                          hx + ux * L + nx * L, hy + uy * L + ny * L, hx - ux * L + nx * L, hy - uy * L + ny * L },
                        AX, AY, AX + AW - 1, AY + AH - 1)
  for i = 3, #poly - 3, 2 do
    tri(poly[1], poly[2], poly[i], poly[i + 1], poly[i + 2], poly[i + 3], C.gnd)
  end
  local a, b, c2, e = clipLine(hx - ux * L, hy - uy * L, hx + ux * L, hy + uy * L, AX, AY, AX + AW - 1, AY + AH - 1)
  if a then line(a, b, c2, e, C.white) end
  -- pitch ladder
  local x0, y0, x1, y1 = g.lad[1], g.lad[2], g.lad[3], g.lad[4]
  for i = 1, #LADDER do
    local p = LADDER[i]
    local mx, my = hx - nx * p * PPD, hy - ny * p * PPD
    local hl = LLEN[abs(p)] / 2
    if abs(p) % 10 == 0 then
      local e1, e2, e3, e4 = clipLine(mx - ux * hl, my - uy * hl, mx - ux * 11, my - uy * 11, x0, y0, x1, y1)
      if e1 then line(e1, e2, e3, e4, C.white) end
      e1, e2, e3, e4 = clipLine(mx + ux * 11, my + uy * 11, mx + ux * hl, my + uy * hl, x0, y0, x1, y1)
      if e1 then line(e1, e2, e3, e4, C.white) end
      if mx > x0 and mx < x1 and my > y0 and my < y1 then
        text(mx, my - 7, tostring(abs(p)), SMLSIZE + CENTER, C.white)
      end
    else
      local e1, e2, e3, e4 = clipLine(mx - ux * hl, my - uy * hl, mx + ux * hl, my + uy * hl, x0, y0, x1, y1)
      if e1 then line(e1, e2, e3, e4, C.white) end
    end
  end
  -- roll pointer, rotates with the horizon around the roll arc centre
  local dcx, dcy, dr = CX, CY + (g.full and 40 or 22), g.full and 112 or 120
  local st, ct = sin(-r), cos(-r)
  local function rp(dx, dy) return dcx + dx * ct - dy * st, dcy + dx * st + dy * ct end
  local p1x, p1y = rp(0, -dr + 12)
  local p2x, p2y = rp(-6, -dr + 21)
  local p3x, p3y = rp(6, -dr + 21)
  tri(p1x, p1y, p2x, p2y, p3x, p3y, C.white)
  -- flight director (magenta), only while navigating
  if d.fdOn then
    local fa = rad(clampv(d.fdRoll - d.roll, 30))
    local fs, fc = sin(fa), cos(fa)
    local fy = CY - clampv(d.fdPitch - d.pitch, 10) * PPD
    for i = 1, 4 do
      local t = FD_TRI[i]
      tri(CX + t[1] * fc - t[2] * fs, fy + t[1] * fs + t[2] * fc,
          CX + t[3] * fc - t[4] * fs, fy + t[3] * fs + t[4] * fc,
          CX + t[5] * fc - t[6] * fs, fy + t[5] * fs + t[6] * fc, C.mag)
    end
  end
  if img[g.ovl] then lcd.drawBitmap(img[g.ovl], AX, AY) end
end

-- ---------- tapes ----------
local function drawSpeed(g, d)
  local X, Y, Wd, Hd = g.spd[1], g.spd[2], g.spd[3], g.spd[4]
  local c, k = Y + floor(Hd / 2), 2
  local sh = g.bg == "none"
  local v0, toK = d.spdK, d.u.toKmh
  tapeBg(g, X, Y, Wd, Hd)
  local base = floor((v0 - 50) / 5) * 5
  for v = base, base + 100, 5 do
    local yy = c - (v - v0) * k
    if yy > Y + 4 and yy < Y + Hd - 4 and v >= 0 then
      local vk = v * toK
      local bc = (vk < SPD_MIN or vk >= SPD_MAX) and C.red or (vk >= SPD_CAUTION and C.yellow or C.green)
      fill(X + Wd - 7, floor(yy - 5), 4, 10, bc)
      line(X + Wd - 8 - ((v % 10 == 0) and 8 or 4), yy, X + Wd - 8, yy, C.grey)
      if v % 20 == 0 and abs(yy - c) > 16 then textS(X + Wd - 18, yy - 7, tostring(v), SMLSIZE + RIGHT, C.white, sh) end
    end
  end
  fill(X + 2, c - 12, Wd - 10, 24, C.bg); rect(X + 2, c - 12, Wd - 10, 24, C.white)
  text(X + 2 + (Wd - 10) / 2, c - 11, tostring(floor(v0 + 0.5)), MIDSIZE + CENTER, d.stale and C.dgrey or C.white)
end

local function drawAlt(g, d)
  local X, Y, Wd, Hd = g.alt[1], g.alt[2], g.alt[3], g.alt[4]
  local u = d.u
  local c, k, st, lab = Y + floor(Hd / 2), u.altK, u.altTick, u.altLab
  local sh = g.bg == "none"
  local a0, home = d.msl, d.msl - d.alt
  local warn = home + ALT_REL_WARN * u.alt
  tapeBg(g, X, Y, Wd, Hd)
  local half = Hd / 2 / k
  local base = floor((a0 - half) / st) * st
  for v = base, a0 + half, st do
    local yy = c - (v - a0) * k
    if yy > Y + 4 and yy < Y + Hd - 4 then
      fill(X + Wd - 7, floor(yy - st * k / 2 + 0.5), 4, max(1, floor(st * k)), v >= warn and C.yellow or C.green)
      line(X + 3, yy, X + 3 + ((v % (st * 2) == 0) and 8 or 4), yy, C.grey)
      if v % lab == 0 and abs(yy - c) > 15 then textS(X + 15, yy - 7, tostring(v), SMLSIZE, C.white, sh) end
    end
  end
  fill(X + 9, c - 12, Wd - 10, 24, C.bg); rect(X + 9, c - 12, Wd - 10, 24, C.white)
  text(X + 9 + (Wd - 10) / 2, c - 11, tostring(floor(a0 + 0.5)), MIDSIZE + CENTER, d.stale and C.dgrey or C.white)
end

local function drawVS(g, d)
  local X, Y, Wd, Hd = g.vs[1], g.vs[2], g.vs[3], g.vs[4]
  local c = Y + floor(Hd / 2)
  local k = floor((Hd / 2 - 6) / 3)
  local sh = g.bg == "none"
  local u = d.u
  local v = max(-3, min(3, d.vs * 3 / u.vsMax))
  local yv = c - v * k
  if g.full then
    tapeBg(g, X, Y, Wd, Hd)
    for i = -6, 6 do
      local yy = c - i * k / 2
      line(X + 3, yy, X + 3 + ((i % 2 == 0) and 6 or 3), yy, C.grey)
      if i % 2 == 0 and i ~= 0 then textS(X + 12, yy - 7, tostring(abs(floor(i / 2)) * u.vsLab), SMLSIZE, C.white, sh) end
    end
    if v >= 0 then fill(X + 4, floor(yv), 3, floor(c - yv) + 1, C.green) else fill(X + 4, c, 3, floor(yv - c) + 1, C.green) end
    local bx, bw = X + Wd - 32, 30
    tri(bx - 5, yv, bx, yv - 6, bx, yv + 6, C.white)
    fill(bx, floor(yv - 8), bw, 16, C.bg); rect(bx, floor(yv - 8), bw, 16, C.white)
    text(bx + bw / 2, yv - 7, d.vsTxt, SMLSIZE + CENTER, C.white)
  else
    -- Boxed layout: the scale is in the background image
    if v >= 0 then fill(X + Wd - 10, floor(yv), 4, floor(c - yv) + 1, C.green) else fill(X + Wd - 10, c, 4, floor(yv - c) + 1, C.green) end
    tri(X + Wd - 12, yv, X + Wd - 3, yv - 6, X + Wd - 3, yv + 6, C.white)
  end
end

local function drawHdg(g, d)
  local X, Y, Wd, Hd = g.hdg[1], g.hdg[2], g.hdg[3], g.hdg[4]
  local c, k = X + floor(Wd / 2), 3.4
  local sh = g.bg == "none"
  tapeBg(g, X, Y, Wd, Hd)
  local h0 = d.yaw
  local base = floor((h0 - 40) / 5) * 5
  for a = base, base + 80, 5 do
    local xx = c + (a - h0) * k
    if xx > X + 3 and xx < X + Wd - 3 then
      line(xx, Y + Hd - 1 - ((a % 15 == 0) and 5 or 3), xx, Y + Hd - 1, C.grey)
      if a % 15 == 0 and abs(xx - c) > 26 and xx > X + 14 and xx < X + Wd - 14 then
        textS(xx, Y + 1, fmt("%03d", a % 360), SMLSIZE + CENTER, C.white, sh)
      end
    end
  end
  if d.wpOn then                                    -- next waypoint (magenta diamond)
    local wx = max(X + 6, min(X + Wd - 6, c + wrap180(d.wpBrg - h0) * k))
    tri(wx, Y + Hd - 11, wx + 5, Y + Hd - 6, wx - 5, Y + Hd - 6, C.mag)
    tri(wx, Y + Hd - 1, wx + 5, Y + Hd - 6, wx - 5, Y + Hd - 6, C.mag)
  end
  if d.homeOn then                                  -- home (cyan triangle)
    local bx = max(X + 6, min(X + Wd - 6, c + wrap180(d.homeBrg - h0) * k))
    tri(bx, Y + Hd - 10, bx + 5, Y + Hd - 2, bx - 5, Y + Hd - 2, C.cyan)
  end
  fill(c - 20, Y + 1, 40, Hd - 2, C.bg); rect(c - 20, Y + 1, 40, Hd - 2, C.white)
  text(c, Y + 1, fmt("%03d", floor(h0 + 0.5) % 360), CENTER, C.white)
end

-- wind arrow: rotated triangle at (x, y); ang = direction it points, relative to the screen top
local function windArrow(x, y, ang, s, c)
  local a = rad(ang)
  local sa, ca = sin(a), cos(a)
  local function p(dx, dy) return x + dx * ca - dy * sa, y + dx * sa + dy * ca end
  local ax, ay = p(0, -s)
  local bx, by = p(-s * 0.6, s)
  local cx2, cy2 = p(s * 0.6, s)
  tri(ax, ay, bx, by, cx2, cy2, c)
end

-- ---------- bars ----------
local CHAR_W = 9                                    -- approx. width of a BOLD digit (px)
local function bottomBar(d)
  local B = d.bottom
  for i = 1, #B do
    local it = B[i]
    local x = it[1] + 5
    text(x, 248, it[2], BOLD, it[4] or C.white)
    if it[3] ~= "" then text(x + #it[2] * CHAR_W + 2, 254, it[3], TINSIZE, C.cyan) end
  end
end

local function topBar(d)
  fill(4, 4, 3, 15, d.modeCol)
  text(11, 3, d.modeName, BOLD, C.white)
  rect(115, 0, 90, 23, d.armed and C.green or C.amber)
  text(160, 3, d.armed and "ARMED" or "DISARMED", BOLD + CENTER, d.armed and C.green or C.amber)
  text(251, 3, d.gpsText, BOLD, d.gpsCol)
  local lq, tb = d.lq, d.txPct
  local bh = { 4, 7, 10, 14 }
  for i = 1, 4 do fill(330 + (i - 1) * 5, 18 - bh[i], 3, bh[i], (lq > (i - 1) * 25 + 5) and C.green or C.dim) end
  text(352, 4, fmt("%d%%", lq), SMLSIZE, lq < 50 and C.red or C.white)
  for i = 1, 4 do
    local c = C.dim
    if tb > (i - 1) * 25 then c = (tb < 30) and C.red or C.green end
    fill(396 + (i - 1) * 5, 7, 4, 10, c)
  end
  text(426, 4, fmt("%d%%", tb), SMLSIZE, (tb < 30) and C.red or C.white)
end

-- ---------- message line ----------
local SEV_COL
local function msgLine(g, d)
  local m = g.msg
  local s, c = d.alert, C.red
  if not s then
    local last = d.lastMsg
    if not last then return end
    s, c = last.text, SEV_COL[last.sev] or C.white
    if last.n > 1 then s = s .. " (" .. last.n .. ")" end
    if d.msgAge > 3000 then c = C.dgrey end          -- older than 30 s: grey
  end
  local maxc = floor(m[3] / 6.5)
  if #s > maxc then s = string.sub(s, 1, maxc - 2) .. ".." end
  fillA(m[1], m[2], m[3], 17, C.bg, 4)
  text(m[1] + 4, m[2] + 1, s, SMLSIZE, c)
end

-- ---------- side boxes (Boxed) and insets (G1000 / Clean) ----------
local function sideBoxes(d)
  text(5, 42, tostring(floor(d.spdK + 0.5)), DBLSIZE, C.white)
  text(5, 91, d.gsK and tostring(floor(d.gsK + 0.5)) or "--", DBLSIZE, C.white)
  if d.windOn then
    windArrow(29, 157, d.windArrow, 9, C.cyan)
    text(29, 172, fmt("%03d", d.windDir), MIDSIZE + CENTER, C.white)
    text(29, 198, fmt("%d %s", d.windK, d.u.spdL), SMLSIZE + CENTER, C.white)
  else
    text(29, 172, "--", MIDSIZE + CENTER, C.dgrey)
  end
  text(388, 40, d.vsTxt, BOLD + CENTER, C.white)
  text(449, 40, tostring(floor(d.msl + 0.5)) .. " " .. d.u.altL, BOLD + CENTER, C.white)
  text(476, 205, tostring(floor(d.alt + 0.5)), BOLD + RIGHT, C.white)
end

local function insets(g, d)
  local function ibox(x, y, w, h)
    fillA(x, y, w, h, C.bg, OPA)
    if g.bg == "alpha" then rect(x, y, w, h, C.blue) end
  end
  ibox(4, 203, 48, 20)
  text(8, 207, "GS", SMLSIZE, C.cyan); text(49, 205, d.gsK and tostring(floor(d.gsK + 0.5)) or "--", BOLD + RIGHT, C.white)
  ibox(56, 181, 62, 42)
  text(60, 183, "WIND", SMLSIZE, C.cyan)
  if d.windOn then
    windArrow(104, 192, d.windArrow, 7, C.cyan)
    text(60, 204, fmt("%03d", d.windDir), BOLD, C.white); text(115, 206, tostring(d.windK), SMLSIZE + RIGHT, C.white)
  else
    text(60, 204, "--", BOLD, C.dgrey)
  end
  ibox(376, 29, 42, 18); text(397, 31, "V/S", SMLSIZE + CENTER, C.cyan)
  ibox(422, 29, 54, 18); text(449, 31, "ALT MSL", SMLSIZE + CENTER, C.cyan)
  ibox(422, 203, 54, 20); text(425, 208, "REL", TINSIZE, C.cyan)
  text(473, 205, tostring(floor(d.alt + 0.5)), BOLD + RIGHT, C.white)
end

-- ---------- pages ----------
local P = {}

P.fill, P.fillA, P.rect, P.line, P.text, P.tri, P.windArrow = fill, fillA, rect, line, text, tri, windArrow
P.topBar = topBar

function P.init()
  initColors()
  SEV_COL = { [0] = C.red, C.red, C.red, C.red, C.yellow, C.cyan, C.white, C.dgrey }
  P.C, P.SEV_COL = C, SEV_COL
end

function P.pfd(layout, d, img)
  local g = LAYOUTS[layout] or LAYOUTS[1]
  if g.full then
    if img["top.png"] then lcd.drawBitmap(img["top.png"], 0, 0) end
    if img["bot.png"] then lcd.drawBitmap(img["bot.png"], 0, 225) end
  elseif img[d.u.bg1] then
    lcd.drawBitmap(img[d.u.bg1], 0, 0)
  end
  drawADI(g, d, img)
  drawHdg(g, d)
  drawSpeed(g, d)
  drawAlt(g, d)
  drawVS(g, d)
  if g.full then insets(g, d) else sideBoxes(d) end
  topBar(d)
  bottomBar(d)
  msgLine(g, d)
end

function P.small(zone, d)
  -- widget in a small zone: a compact summary
  fill(zone.x, zone.y, zone.w, zone.h, C.bg)
  text(zone.x + 4, zone.y + 2, d.modeName, BOLD, C.white)
  text(zone.x + 4, zone.y + 22, fmt("ALT %d %s  AS %d %s", floor(d.alt + 0.5), d.u.altL, floor(d.spdK + 0.5), d.u.spdL), SMLSIZE, C.white)
  if zone.h > 50 then text(zone.x + 4, zone.y + 40, "G1K: full screen for the PFD", SMLSIZE, C.dgrey) end
end

return P
