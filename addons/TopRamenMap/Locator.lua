-- "You are here" inside dungeons.
-- The game hides your position in instances, but still tells you how far you
-- are from the point you're tracking. This tracks a handful of far-apart
-- flight masters one after another (Data_FlightMasters.lua, Blizzard's own
-- TaxiNodes table), reads the distance to each, and works out the one spot
-- that is that far from all of them, plus your ground speed.
-- While it runs, your own tracked quest or pin is paused; it comes back on Stop.
local ADDON, ns = ...
local L = {}
ns.Locator = L

local PIN_TAXI = (Enum and Enum.SuperTrackingMapPinType and Enum.SuperTrackingMapPinType.TaxiNode) or 2
local USE = 8            -- flight masters to cycle through
local MAX_AGE = 2.5      -- a reading older than this (seconds) isn't used
local MAX_WAIT = 1.2     -- give up on a flight master after this long

local settle = 0.3
local running = false
local driver = CreateFrame("Frame")
driver:Hide()
local fix -- last answer: { x, y, z, vx, vy, t, err, n }
local blocked -- the game hid the distance here

local anchors = {}       -- { id, x, y, z, d, t, misses }
local cur, switchedAt, lastValue = 1, 0, nil
local readings = 0
local savedQuest, savedPinType, savedPinID

local function Plain(v)
  if issecretvalue and issecretvalue(v) then return nil, true end
  return v
end

---------------------------------------------------------------------------
-- Pick far-apart flight masters: start with the highest and lowest, then
-- keep adding the one farthest from all picked so far (spread in all three
-- directions makes the answer steadier).
---------------------------------------------------------------------------
local function Pick()
  local all = {}
  for id, a in pairs(ns.ANCHORS) do all[#all + 1] = { id = id, x = a[2], y = a[3], z = a[4] } end
  table.sort(all, function(p, q) return p.z > q.z end)
  local picked = { all[1], all[#all] }
  local function D(p, q) return math.sqrt((p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 + ((p.z - q.z) * 4) ^ 2) end
  while #picked < USE and #picked < #all do
    local best, bd
    for _, c in ipairs(all) do
      if not c.used then
        local m = math.huge
        for _, p in ipairs(picked) do m = math.min(m, D(c, p)) end
        for _, p in ipairs(picked) do if p == c then m = -1 end end
        if m > 0 and (not bd or m > bd) then best, bd = c, m end
      end
    end
    if not best then break end
    best.used = true
    picked[#picked + 1] = best
  end
  for _, p in ipairs(picked) do p.misses = 0 end
  return picked
end

---------------------------------------------------------------------------
-- Solve for the spot (x, y, z) from distances to known points.
-- Subtracting one distance equation from the others leaves straight-line
-- equations; least squares over all of them.
---------------------------------------------------------------------------
local function Solve(now)
  local use = {}
  for _, a in ipairs(anchors) do
    if a.d and now - a.t <= MAX_AGE then use[#use + 1] = a end
  end
  if #use < 4 then return nil, #use end
  table.sort(use, function(p, q) return p.t > q.t end)
  local r = use[1]
  local rr = r.x * r.x + r.y * r.y + r.z * r.z
  local M = { 0, 0, 0, 0, 0, 0, 0, 0, 0 }
  local B = { 0, 0, 0 }
  for i = 2, #use do
    local a = use[i]
    local row = { 2 * (a.x - r.x), 2 * (a.y - r.y), 2 * (a.z - r.z) }
    local rhs = (a.x * a.x + a.y * a.y + a.z * a.z) - rr - a.d * a.d + r.d * r.d
    for j = 1, 3 do
      B[j] = B[j] + row[j] * rhs
      for k = 1, 3 do M[(j - 1) * 3 + k] = M[(j - 1) * 3 + k] + row[j] * row[k] end
    end
  end
  local a11, a12, a13, a21, a22, a23, a31, a32, a33 = unpack(M)
  local det = a11 * (a22 * a33 - a23 * a32) - a12 * (a21 * a33 - a23 * a31) + a13 * (a21 * a32 - a22 * a31)
  if det == 0 or det ~= det then return nil, #use end
  local function D3(c1, c2, c3)
    return c1[1] * (c2[2] * c3[3] - c2[3] * c3[2]) - c2[1] * (c1[2] * c3[3] - c1[3] * c3[2]) + c3[1] * (c1[2] * c2[3] - c1[3] * c2[2])
  end
  local col1, col2, col3 = { a11, a21, a31 }, { a12, a22, a32 }, { a13, a23, a33 }
  local x = D3(B, col2, col3) / det
  local y = D3(col1, B, col3) / det
  local z = D3(col1, col2, B) / det
  -- how well the distances agree with that spot (yards)
  local err = 0
  for _, a in ipairs(use) do
    local dd = math.sqrt((x - a.x) ^ 2 + (y - a.y) ^ 2 + (z - a.z) ^ 2) - a.d
    err = err + dd * dd
  end
  if #use < 6 then return x, y, z, #use, math.sqrt(err / #use), 0, 0 end

  -- Moving: the readings were taken at different moments, so also solve for
  -- your ground speed (vx, vy): where you were at each reading is
  -- p + v * (t - now). A few Gauss-Newton steps from the still answer.
  local now0 = r.t
  local P = { x, y, z, 0, 0 }
  for _ = 1, 8 do
    local JTJ = {}
    for j = 1, 25 do JTJ[j] = 0 end
    local JTr = { 0, 0, 0, 0, 0 }
    for _, a in ipairs(use) do
      local dt = a.t - now0
      local px, py, pz = P[1] + P[4] * dt, P[2] + P[5] * dt, P[3]
      local ex, ey, ez = px - a.x, py - a.y, pz - a.z
      local len = math.sqrt(ex * ex + ey * ey + ez * ez)
      if len > 0 then
        local res = len - a.d
        local J = { ex / len, ey / len, ez / len, ex / len * dt, ey / len * dt }
        for j = 1, 5 do
          JTr[j] = JTr[j] + J[j] * res
          for k = 1, 5 do JTJ[(j - 1) * 5 + k] = JTJ[(j - 1) * 5 + k] + J[j] * J[k] end
        end
      end
    end
    for j = 1, 5 do JTJ[(j - 1) * 5 + j] = JTJ[(j - 1) * 5 + j] + 1e-6 end
    -- solve JTJ * step = -JTr (Gaussian elimination)
    local m = {}
    for j = 1, 5 do
      m[j] = {}
      for k = 1, 5 do m[j][k] = JTJ[(j - 1) * 5 + k] end
      m[j][6] = -JTr[j]
    end
    local ok = true
    for c = 1, 5 do
      local piv = c
      for rr2 = c + 1, 5 do if math.abs(m[rr2][c]) > math.abs(m[piv][c]) then piv = rr2 end end
      if math.abs(m[piv][c]) < 1e-12 then ok = false break end
      m[c], m[piv] = m[piv], m[c]
      for rr2 = c + 1, 5 do
        local f = m[rr2][c] / m[c][c]
        for k = c, 6 do m[rr2][k] = m[rr2][k] - f * m[c][k] end
      end
    end
    if not ok then break end
    local step = {}
    for c = 5, 1, -1 do
      local sum = m[c][6]
      for k = c + 1, 5 do sum = sum - m[c][k] * step[k] end
      step[c] = sum / m[c][c]
    end
    for j = 1, 5 do P[j] = P[j] + step[j] end
    if math.abs(step[1]) + math.abs(step[2]) + math.abs(step[3]) < 0.01 then break end
  end
  local speed = math.sqrt(P[4] * P[4] + P[5] * P[5])
  if speed > 45 or P[1] ~= P[1] then
    return x, y, z, #use, math.sqrt(err / #use), 0, 0 -- implausible: keep the still answer
  end
  err = 0
  for _, a in ipairs(use) do
    local dt = a.t - now0
    local dd = math.sqrt((P[1] + P[4] * dt - a.x) ^ 2 + (P[2] + P[5] * dt - a.y) ^ 2 + (P[3] - a.z) ^ 2) - a.d
    err = err + dd * dd
  end
  return P[1], P[2], P[3], #use, math.sqrt(err / #use), P[4], P[5]
end

---------------------------------------------------------------------------
-- Tracking
---------------------------------------------------------------------------
local function Track(a)
  return pcall(C_SuperTrack.SetSuperTrackedMapPin, PIN_TAXI, a.id)
end

local function Accepted(a)
  if not C_SuperTrack.GetSuperTrackedMapPin then return true end
  local _, id = C_SuperTrack.GetSuperTrackedMapPin()
  return id == a.id
end

local function NextAnchor(now)
  for _ = 1, #anchors do
    cur = cur % #anchors + 1
    if (anchors[cur].misses or 0) < 3 then break end
  end
  Track(anchors[cur])
  switchedAt = now
end

driver:SetScript("OnUpdate", function()
  if not running then return end
  local now = GetTime()
  local a = anchors[cur]
  local waited = now - switchedAt
  if waited < settle then return end
  if not Accepted(a) then
    if waited > MAX_WAIT then
      a.misses = (a.misses or 0) + 1
      NextAnchor(now)
    end
    return
  end
  local d, secret = Plain(C_Navigation.GetDistance())
  if secret then
    blocked = true
    L.Stop()
    return
  end
  -- right after a switch the game may still report the previous target's
  -- distance; wait until it changes (up to MAX_WAIT)
  if type(d) ~= "number" or d <= 0 or (lastValue and math.abs(d - lastValue) < 0.05 and waited < MAX_WAIT) then
    if waited > MAX_WAIT then
      a.misses = (a.misses or 0) + 1
      NextAnchor(now)
    end
    return
  end
  a.d, a.t, a.misses = d, now, 0
  lastValue = d
  readings = readings + 1
  NextAnchor(now)
  local x, y, z, n, err, vx, vy = Solve(now)
  if x then fix = { x = x, y = y, z = z, vx = vx or 0, vy = vy or 0, t = now, err = err, n = n } end
end)

---------------------------------------------------------------------------
-- Public
---------------------------------------------------------------------------
function L.Available()
  return C_SuperTrack ~= nil and C_SuperTrack.SetSuperTrackedMapPin ~= nil
    and C_Navigation ~= nil and C_Navigation.GetDistance ~= nil and ns.ANCHORS ~= nil
end

function L.IsRunning() return running end
function L.Blocked() return blocked end

-- Your position now: x, y, z (world yards), vx, vy (yards/second), err
-- (how well the readings agree, yards). Extrapolated a little from the last
-- answer; nil when there's no fresh answer.
function L.Get()
  if not (running and fix) then return end
  local now = GetTime()
  local age = now - fix.t
  if age > 2 then return end
  local ahead = math.min(age, 0.5)
  return fix.x + fix.vx * ahead, fix.y + fix.vy * ahead, fix.z, fix.vx, fix.vy, fix.err
end

function L.Start()
  if running or not L.Available() then return running end
  blocked = false
  savedQuest = C_SuperTrack.GetSuperTrackedQuestID and C_SuperTrack.GetSuperTrackedQuestID()
  savedPinType, savedPinID = nil, nil
  if C_SuperTrack.GetSuperTrackedMapPin then savedPinType, savedPinID = C_SuperTrack.GetSuperTrackedMapPin() end
  anchors = Pick()
  cur, lastValue, readings, fix = 1, nil, 0, nil
  running = true
  Track(anchors[cur])
  switchedAt = GetTime()
  driver:Show()
  return true
end

function L.Stop()
  if not running then return end
  running = false
  fix = nil
  driver:Hide()
  if C_SuperTrack.ClearAllSuperTracked then pcall(C_SuperTrack.ClearAllSuperTracked) end
  if savedPinID and savedPinType then
    pcall(C_SuperTrack.SetSuperTrackedMapPin, savedPinType, savedPinID)
  elseif savedQuest and savedQuest ~= 0 and C_SuperTrack.SetSuperTrackedQuestID then
    pcall(C_SuperTrack.SetSuperTrackedQuestID, savedQuest)
  end
end
