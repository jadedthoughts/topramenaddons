-- The whole-dungeon overview: map art (with level tabs), boss pins, the area
-- you're in lit up, and (where a walking net exists) a dotted route to the
-- boss you click. The game hides your exact spot inside dungeons, so "where
-- you are" is the named area the game reports above the minimap.
local ADDON, ns = ...
local UI = ns.UI
local C, HEX = UI.C, UI.HEX
local MEDIA = "Interface\\AddOns\\" .. ADDON .. "\\Media\\"
local FDJ_PORTRAITS = "Interface\\AddOns\\ForeverDungeonJournal\\Media\\Portraits\\"
local SKULL = "Interface\\TargetingFrame\\UI-TargetingFrame-Skull"

local O = {}
ns.Overview = O

local pane, art, empty, status, status2
local view -- clips the picture when zoomed in; art is its scroll child
local zoom, baseW, baseH = 1, 0, 0
local ZOOM_MAX, ZOOM_STEP = 4, 1.25
local tabs = {}
local glows, pins, dots, marks = {}, {}, {}, {}
local data, dungeonName, areas
local viewFloor = 1
local target, route, routeAreas
local rawSub, current, lastArea -- current = the area entry you're in

local function Plain(v)
  if issecretvalue and issecretvalue(v) then return nil end
  return v
end

local function HasJournal()
  if C_AddOns and C_AddOns.IsAddOnLoaded then return C_AddOns.IsAddOnLoaded("ForeverDungeonJournal") end
  return IsAddOnLoaded and IsAddOnLoaded("ForeverDungeonJournal")
end

local function Dead(boss) return ns.IsDead and ns.IsDead(boss.name) end

-- The level the game says you're on (nil if it won't say).
local function GameFloor()
  if not (data and C_Map and C_Map.GetBestMapForUnit) then return end
  local ok, id = pcall(C_Map.GetBestMapForUnit, "player")
  id = ok and Plain(id) or nil
  if not id then return end
  for i, f in ipairs(data.floors) do if f.mapID == id then return i end end
end

---------------------------------------------------------------------------
-- Areas: the map's own plus any you placed with Ctrl-click
---------------------------------------------------------------------------
-- Names compare loosely: case, "The", spaces and punctuation don't matter
-- (the map's printed label and the game's area name can differ a little).
local function Bare(s) return (s:lower():gsub("^the%s+", ""):gsub("[%s%p]", "")) end

local function BuildAreas()
  areas = {}
  local learned = ns.Learned and ns.Learned(dungeonName) or {}
  -- an area you placed by hand replaces the map's own one of that name
  local placed = {}
  for _, a in pairs(learned) do placed[Bare(a.name) .. "@" .. a.floor] = true end
  for _, a in ipairs(data.areas or {}) do
    if not placed[Bare(a.name) .. "@" .. a.floor] then areas[#areas + 1] = a end
  end
  for _, a in pairs(learned) do areas[#areas + 1] = a end
end

-- The entry for an area name: the one on the game's level, else the one on
-- the level shown, else the first.
local function FindArea(name)
  if not name then return end
  local list, want = {}, Bare(name)
  for _, a in ipairs(areas) do if a.name == name or Bare(a.name) == want then list[#list + 1] = a end end
  if #list <= 1 then return list[1] end
  local gf = GameFloor()
  for _, a in ipairs(list) do if a.floor == gf then return a end end
  for _, a in ipairs(list) do if a.floor == viewFloor then return a end end
  return list[1]
end

---------------------------------------------------------------------------
-- Routes (only where the dungeon has a walking net)
---------------------------------------------------------------------------
local function Dist(a, b)
  local A, B = data.nodes[a], data.nodes[b]
  local dx, dy = (A[1] - B[1]) * (1002 / 668), A[2] - B[2]
  return math.sqrt(dx * dx + dy * dy)
end

local function Neighbours()
  if data._nb then return data._nb end
  local nb = {}
  for _, e in ipairs(data.edges) do
    nb[e[1]] = nb[e[1]] or {}; nb[e[2]] = nb[e[2]] or {}
    table.insert(nb[e[1]], e[2]); table.insert(nb[e[2]], e[1])
  end
  data._nb = nb
  return nb
end

local function FindRoute(goal)
  local starts = {}
  if lastArea then
    for id, n in pairs(data.nodes) do if n[3] == lastArea then starts[#starts + 1] = id end end
  end
  if #starts == 0 then starts = { data.entrance } end
  local dist, prev, done = {}, {}, {}
  for _, s in ipairs(starts) do dist[s] = 0 end
  local nb = Neighbours()
  while true do
    local best, bd
    for id, d in pairs(dist) do
      if not done[id] and (not bd or d < bd) then best, bd = id, d end
    end
    if not best or best == goal then break end
    done[best] = true
    for _, n in ipairs(nb[best] or {}) do
      local nd = bd + Dist(best, n)
      if not dist[n] or nd < dist[n] then dist[n], prev[n] = nd, best end
    end
  end
  if not dist[goal] then return nil end
  local path, at = {}, goal
  while at do table.insert(path, 1, at); at = prev[at] end
  return path
end

local function AreasOf(path)
  local list, seen = {}, {}
  for _, id in ipairs(path) do
    local a = data.nodes[id][3]
    if a and not seen[a] then seen[a] = true; list[#list + 1] = a end
  end
  return list
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
-- Turning: the map can be shown turned in 90-degree steps (rot 0..3,
-- clockwise) to match how the dungeon sits on the minimap. Data stays in
-- the map's own coordinates; only drawing and clicks are turned.
local rot = 0

-- map spot (x, y) -> spot on the turned picture (u, v), all 0..1
local function Turn(x, y)
  if rot == 1 then return 1 - y, x
  elseif rot == 2 then return 1 - x, 1 - y
  elseif rot == 3 then return y, 1 - x end
  return x, y
end
local function Unturn(u, v)
  if rot == 1 then return v, 1 - u
  elseif rot == 2 then return 1 - u, 1 - v
  elseif rot == 3 then return 1 - v, u end
  return u, v
end

-- a map spot as an offset from the picture's top-left corner
local function ToArt(x, y)
  local u, v = Turn(x, y)
  return u * art:GetWidth(), -v * art:GetHeight()
end

-- how many pixels the map's own width covers (it runs up/down when turned)
local function MapWidthPx()
  return (rot % 2 == 1) and art:GetHeight() or art:GetWidth()
end

-- Lay texture t over the map rectangle x0..x1, y0..y1 (map coordinates),
-- showing the part s0..s1, t0..t1 of its image, turned along with the map.
local function PlaceRect(t, x0, y0, x1, y1, s0, t0, s1, t1)
  local w, h = art:GetSize()
  local ax, ay = Turn(x0, y0)
  local bx, by = Turn(x1, y1)
  local u0, u1 = math.min(ax, bx), math.max(ax, bx)
  local v0, v1 = math.min(ay, by), math.max(ay, by)
  t:ClearAllPoints()
  t:SetPoint("TOPLEFT", art, "TOPLEFT", u0 * w, -v0 * h)
  t:SetSize(math.max(1, (u1 - u0) * w), math.max(1, (v1 - v0) * h))
  local function tc(u, v)
    local x, y = Unturn(u, v)
    return s0 + (x - x0) / (x1 - x0) * (s1 - s0), t0 + (y - y0) / (y1 - y0) * (t1 - t0)
  end
  local ulx, uly = tc(u0, v0)
  local llx, lly = tc(u0, v1)
  local urx, ury = tc(u1, v0)
  local lrx, lry = tc(u1, v1)
  t:SetTexCoord(ulx, uly, llx, lly, urx, ury, lrx, lry)
end

local function DrawDots()
  for _, d in ipairs(dots) do d:Hide() end
  if not route or #route < 2 or viewFloor ~= 1 then return end
  local n, step = 0, 9
  for i = 1, #route - 1 do
    local ax, ay = ToArt(data.nodes[route[i]][1], data.nodes[route[i]][2])
    local bx, by = ToArt(data.nodes[route[i + 1]][1], data.nodes[route[i + 1]][2])
    local len = math.sqrt((bx - ax) ^ 2 + (by - ay) ^ 2)
    local count = math.max(1, math.floor(len / step))
    for k = 0, count - 1 do
      n = n + 1
      local d = dots[n]
      if not d then
        d = art:CreateTexture(nil, "OVERLAY", nil, 1)
        d:SetTexture(MEDIA .. "dot")
        d:SetSize(6, 6)
        dots[n] = d
      end
      local t = k / count
      d:ClearAllPoints()
      d:SetPoint("CENTER", art, "TOPLEFT", ax + (bx - ax) * t, ay + (by - ay) * t)
      d:SetVertexColor(C.gold[1], C.gold[2], C.gold[3], 0.95)
      d:Show()
    end
  end
end

local function PaintGlows()
  local onRoute = {}
  for _, a in ipairs(routeAreas or {}) do onRoute[a] = true end
  for a, g in pairs(glows) do
    if a.floor ~= viewFloor then
      g:Hide()
    elseif a == current then
      g:SetVertexColor(1, 0.82, 0.2, 0.75); g:Show()
    elseif onRoute[a.name] then
      g:SetVertexColor(1, 0.82, 0.2, 0.22); g:Show()
    else
      g:Hide()
    end
  end
end

local function PaintPins()
  for _, p in ipairs(pins) do
    p:SetShown(p.boss.floor == viewFloor)
    local dead = Dead(p.boss)
    p.icon:SetDesaturated(dead)
    p.icon:SetAlpha(dead and 0.45 or 1)
    p.x:SetShown(dead)
    if p.boss == target then
      p.ring:SetVertexColor(C.gold[1], C.gold[2], C.gold[3], 1); p:SetSize(34, 34)
    else
      p.ring:SetVertexColor(C.trim[1] * 1.6, C.trim[2] * 1.6, C.trim[3] * 1.6, 1); p:SetSize(26, 26)
    end
  end
end

local function PaintMarks()
  for _, m in ipairs(marks) do m:SetShown(m.data.floor == viewFloor) end
end

local function PaintTabs()
  local n = data and #data.floors or 0
  local prev
  for i, t in ipairs(tabs) do
    if i <= n and n > 1 then
      local hasTarget = target and target.floor == i
      local here = current and current.floor == i
      t:SetText((data.floors[i].label or tostring(i)) .. (here and " •" or "") .. (hasTarget and " ★" or ""))
      t:SetWidth(math.max(44, (t.label:GetStringWidth() or 24) + 20))
      t:ClearAllPoints()
      if prev then t:SetPoint("LEFT", prev, "RIGHT", 4, 0)
      else t:SetPoint("TOPLEFT", pane, "TOPLEFT", 6, -6) end
      prev = t
      if i == viewFloor then t:LockHighlight() else t:UnlockHighlight() end
      t:Show()
    else
      t:Hide()
    end
  end
end

local function BossArea(boss)
  -- the named area nearest the boss on its level
  local best, bd
  for _, a in ipairs(areas) do
    if a.floor == boss.floor then
      local d = math.sqrt(((a.x - boss.x) * 1.5) ^ 2 + (a.y - boss.y) ^ 2)
      if d <= a.r * 1.6 and (not bd or d < bd) then best, bd = a, d end
    end
  end
  return best
end

local function PaintStatus()
  if not data then return end
  local left = 0
  local counted = {} -- a boss with several possible spawn spots counts once
  for _, b in ipairs(data.bosses) do
    if not b.rare and not b.quest and not counted[b.name] then
      counted[b.name] = true
      if not Dead(b) then left = left + 1 end
    end
  end
  local multi = #data.floors > 1
  local where
  if current then
    where = HEX.gold .. current.name .. "|r" .. (multi and (HEX.muted .. " (level " .. current.floor .. ")|r") or "")
  elseif lastArea then
    where = HEX.muted .. "last seen in|r " .. HEX.gold .. lastArea .. "|r"
  else
    where = HEX.muted .. "an unmarked part|r"
  end
  local unknown = rawSub and not current

  if not target then
    status:SetText("You're in " .. where .. HEX.muted .. "   ·   bosses left: |r" .. HEX.text .. left .. "|r")
    if unknown then
      status2:SetText(HEX.muted .. "Ctrl-click the map where you're standing to mark |r" .. HEX.gold .. rawSub .. "|r")
    else
      status2:SetText(HEX.muted .. "Click a boss to select it. Shift-click marks it dead. Ctrl-click the map to place the area you're in.|r")
    end
    return
  end
  if Dead(target) then
    status:SetText(HEX.text .. target.name .. "|r " .. HEX.muted .. "is dead.|r")
    status2:SetText(HEX.muted .. "Click another boss.|r")
    return
  end

  if not data.nodes then
    local ba = BossArea(target)
    local spot = (ba and ba.name) or "this map"
    if multi then spot = spot .. " (level " .. target.floor .. ")" end
    status:SetText(HEX.gold .. target.name .. "|r" .. HEX.muted .. ":  |r" .. HEX.text .. spot .. "|r")
    if current and ba and current == ba then
      status2:SetText(HEX.green .. "You're in the boss's area.|r")
    elseif current and multi and current.floor ~= target.floor then
      status2:SetText(HEX.muted .. "You're on level " .. current.floor .. "; the boss is on level " .. target.floor .. ".|r")
    else
      status2:SetText(HEX.muted .. "You're in |r" .. where)
    end
    return
  end

  local chain = table.concat(routeAreas or {}, HEX.muted .. "  >  |r" .. HEX.text)
  if chain == "" then chain = "the next room" end
  status:SetText(HEX.muted .. "To|r " .. HEX.gold .. target.name .. "|r" .. HEX.muted .. ":  |r" .. HEX.text .. chain .. "|r")
  local idx
  for i, a in ipairs(routeAreas or {}) do if current and a == current.name then idx = i end end
  if current and not idx then
    status2:SetText(HEX.red .. "Off the route.|r " .. HEX.muted .. "Head back toward |r" .. HEX.gold
      .. (routeAreas[1] or "the entrance") .. "|r" .. HEX.muted .. ", or click the boss again to re-plan.|r")
  elseif idx and idx < #routeAreas then
    status2:SetText(HEX.green .. "On the route.|r " .. HEX.muted .. "Next: |r" .. HEX.gold .. routeAreas[idx + 1] .. "|r")
  elseif idx then
    status2:SetText(HEX.green .. "You're in the boss's area.|r")
  else
    status2:SetText(HEX.muted .. "Follow the dots. Areas light up as you enter them.|r")
  end
end

function O.Refresh()
  if not pane or not data then return end
  PaintGlows(); PaintPins(); PaintMarks(); PaintTabs(); PaintStatus()
end

function O.KeyByName(name)
  if not data then return end
  for _, b in ipairs(data.bosses) do
    if b.name == name or name:find(b.name, 1, true) or b.name:find(name, 1, true) then return b.name end
  end
end

-- A floor is either one image (art, texRight, texBottom) or the game's own
-- world-map tiles (tiles = "Interface\\WorldMap\\X\\X1_", 12 tiles of 256px
-- in 4 columns x 3 rows; the map shows the top-left 1002x668 of them), plus
-- optional patches laid on top (x0, y0, x1, y1 on the map, tex, alpha).
local tileTex, patchTex = {}, {}
local TILE_W, TILE_H = 256 / 1002, 256 / 668

local function PlaceArt()
  local f = data and data.floors[viewFloor]
  if not f then return end
  if f.tiles then
    for i = 1, 12 do
      local col, row = (i - 1) % 4, math.floor((i - 1) / 4)
      -- the last column and row run past the map's edge: trim them
      local cu = (col == 3) and ((1002 - 768) / 256) or 1
      local cv = (row == 2) and ((668 - 512) / 256) or 1
      local x0, y0 = col * TILE_W, row * TILE_H
      PlaceRect(tileTex[i], x0, y0, x0 + TILE_W * cu, y0 + TILE_H * cv, 0, 0, cu, cv)
    end
  else
    PlaceRect(art.tex, 0, 0, 1, 1, 0, 0, f.texRight or 1, f.texBottom or 1)
  end
  for i, p in ipairs(f.patches or {}) do
    local t = patchTex[i]
    if t then PlaceRect(t, p.x0, p.y0, p.x1, p.y1, 0, 0, 1, 1) end
  end
end

local function ShowFloor(i)
  if not data or not data.floors[i] then return end
  if i ~= viewFloor and zoom ~= 1 then O.SetZoom(1) end
  viewFloor = i
  local f = data.floors[i]
  for _, t in ipairs(tileTex) do t:Hide() end
  for _, t in ipairs(patchTex) do t:Hide() end
  if f.tiles then
    art.tex:Hide()
    for n = 1, 12 do
      local t = tileTex[n]
      if not t then
        t = art:CreateTexture(nil, "BACKGROUND", nil, 1)
        tileTex[n] = t
      end
      t:SetTexture(f.tiles .. n)
      t:Show()
    end
  else
    art.tex:SetTexture(f.art)
    art.tex:Show()
  end
  for n, p in ipairs(f.patches or {}) do
    local t = patchTex[n]
    if not t then
      t = art:CreateTexture(nil, "BACKGROUND", nil, 3)
      patchTex[n] = t
    end
    t:SetTexture(p.tex)
    t:SetAlpha(p.alpha or 1)
    t:Show()
  end
  PlaceArt()
  DrawDots()
  O.Refresh()
end

O.ShowFloor = function(i) ShowFloor(i) end

function O.Plan(boss)
  target = boss
  if boss and data.nodes and boss.node then
    route = FindRoute(boss.node)
    routeAreas = route and AreasOf(route) or nil
  else
    route, routeAreas = nil, nil
  end
  if boss and boss.floor ~= viewFloor then ShowFloor(boss.floor) else DrawDots(); O.Refresh() end
end

---------------------------------------------------------------------------
-- Build for a dungeon
---------------------------------------------------------------------------
local function PlaceAll()
  if not data then return end
  PlaceArt()
  if O.UpdateYou then O.UpdateYou() end
  local mw = MapWidthPx()
  for a, g in pairs(glows) do
    local size = a.r * 2 * mw
    g:ClearAllPoints(); g:SetSize(size, size)
    g:SetPoint("CENTER", art, "TOPLEFT", ToArt(a.x, a.y))
  end
  for _, p in ipairs(pins) do
    p:ClearAllPoints()
    p:SetPoint("CENTER", art, "TOPLEFT", ToArt(p.boss.x, p.boss.y))
  end
  for _, m in ipairs(marks) do
    m:ClearAllPoints()
    m:SetPoint("CENTER", art, "TOPLEFT", ToArt(m.data.x, m.data.y))
  end
  DrawDots()
end

local markPool = {}
local function MakeMark(md)
  local m = table.remove(markPool)
  if not m then
    m = CreateFrame("Button", nil, art)
    m:SetSize(18, 18)
    m:SetFrameLevel(art:GetFrameLevel() + 4)
    m.dot = m:CreateTexture(nil, "ARTWORK")
    m.dot:SetTexture(MEDIA .. "dot")
    m.dot:SetPoint("CENTER"); m.dot:SetSize(10, 10)
    m.ring = m:CreateTexture(nil, "OVERLAY")
    m.ring:SetTexture(MEDIA .. "ring")
    m.ring:SetAllPoints()
    m:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(self.data.label, 1, 1, 1)
      if self.data.to and data.floors[self.data.to] then
        GameTooltip:AddLine("Click: show " .. (data.floors[self.data.to].label or ("level " .. self.data.to)),
          C.muted[1], C.muted[2], C.muted[3])
      end
      GameTooltip:Show()
    end)
    m:SetScript("OnLeave", GameTooltip_Hide)
    m:SetScript("OnClick", function(self) if self.data.to then O.ShowFloor(self.data.to) end end)
  end
  m.data = md
  local c = md.color or C.gold
  m.dot:SetVertexColor(c[1], c[2], c[3], 1)
  m.ring:SetVertexColor(c[1], c[2], c[3], 1)
  return m
end

local glowPool = {}
local function MakeGlows()
  for _, g in pairs(glows) do g:Hide(); glowPool[#glowPool + 1] = g end
  wipe(glows)
  for _, a in ipairs(areas) do
    local g = table.remove(glowPool)
    if not g then
      g = art:CreateTexture(nil, "ARTWORK", nil, 2)
      g:SetTexture(MEDIA .. "glow")
      g:SetBlendMode("ADD")
    end
    g:Hide()
    glows[a] = g
  end
end

local pinPool = {}
local function MakePin()
  local p = table.remove(pinPool)
  if p then return p end
  p = CreateFrame("Button", nil, art)
  p:SetFrameLevel(art:GetFrameLevel() + 5)
  p:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  p.icon = p:CreateTexture(nil, "ARTWORK")
  p.icon:SetPoint("TOPLEFT", 3, -3); p.icon:SetPoint("BOTTOMRIGHT", -3, 3)
  if p.icon.SetMask then pcall(p.icon.SetMask, p.icon, "Interface\\CharacterFrame\\TempPortraitAlphaMask") end
  p.ring = p:CreateTexture(nil, "OVERLAY")
  p.ring:SetAllPoints()
  p.ring:SetTexture(MEDIA .. "ring")
  p.x = p:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  p.x:SetPoint("CENTER", 0, 0)
  p.x:SetText(HEX.red .. "X|r")
  p:SetScript("OnClick", function(self, btn)
    if IsShiftKeyDown() then
      ns.SetDead(self.boss.name, not Dead(self.boss))
    elseif btn == "RightButton" or target == self.boss and not data.nodes then
      O.Plan(nil)
    else
      O.Plan(self.boss)
    end
  end)
  p:SetScript("OnEnter", function(self)
    local b = self.boss
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(b.name, C.gold[1], C.gold[2], C.gold[3])
    if b.rare then GameTooltip:AddLine("Rare, may not be up" .. (b.note and ("; " .. b.note) or ""), C.muted[1], C.muted[2], C.muted[3]) end
    if b.alt then GameTooltip:AddLine("One of several spots it can appear", C.muted[1], C.muted[2], C.muted[3]) end
    if b.quest then GameTooltip:AddLine("Quest target" .. (b.note and (": " .. b.note) or ""), C.muted[1], C.muted[2], C.muted[3]) end
    local ba = BossArea(b)
    if ba then GameTooltip:AddLine(ba.name, C.text[1], C.text[2], C.text[3]) end
    if Dead(b) then GameTooltip:AddLine("Dead", C.red[1], C.red[2], C.red[3]) end
    GameTooltip:AddLine(data.nodes and "Click: route here   Right-click: clear" or "Click: select   Right-click: clear",
      C.muted[1], C.muted[2], C.muted[3])
    GameTooltip:AddLine("Shift-click: mark dead / alive", C.muted[1], C.muted[2], C.muted[3])
    GameTooltip:Show()
  end)
  p:SetScript("OnLeave", GameTooltip_Hide)
  return p
end

local function Clear()
  for _, p in ipairs(pins) do p:Hide(); pinPool[#pinPool + 1] = p end
  wipe(pins)
  for _, m in ipairs(marks) do m:Hide(); markPool[#markPool + 1] = m end
  wipe(marks)
  for _, d in ipairs(dots) do d:Hide() end
  target, route, routeAreas = nil, nil, nil
  current, lastArea = nil, nil
end

function O.SetDungeon(name)
  if not pane then return end
  if name == dungeonName then return end
  dungeonName = name
  zoom = 1
  Clear()
  -- the game may name a dungeon with or without "The"
  data = name and (ns.DUNGEONS[name] or ns.DUNGEONS["The " .. name]
    or ns.DUNGEONS[(name:gsub("^The ", ""))])
  -- the map images live in ForeverDungeonJournal's folder
  if data and not HasJournal() then
    data = nil -- nothing to draw; the rest of the overview treats this as "no dungeon"
    art:Hide(); empty:Show()
    status:SetText(""); status2:SetText("")
    for _, t in ipairs(tabs) do t:Hide() end
    O.rotBtn:Hide()
    O.locBtn:Hide()
    O.spotBtn:Hide()
    empty:SetText(HEX.muted .. "The dungeon overview needs the " .. HEX.text .. "Forever Dungeon Journal|r"
      .. HEX.muted .. " addon.\nInstall it and enable it, then /reload.|r")
    return
  end
  art:SetShown(data ~= nil)
  empty:SetShown(data == nil)
  O.rotBtn:SetShown(data ~= nil)
  O.locBtn:SetShown(data ~= nil)
  O.spotBtn:SetShown(data ~= nil)
  if you then you:Hide() end
  status:SetText(""); status2:SetText("")
  for _, t in ipairs(tabs) do t:Hide() end
  if not data then
    for _, g in pairs(glows) do g:Hide() end
    empty:SetText(HEX.muted .. (name and ("No overview for " .. HEX.text .. name .. "|r" .. HEX.muted .. " yet.|r")
      or "The overview appears inside a dungeon.") .. "|r")
    return
  end
  BuildAreas()
  MakeGlows()
  local journal = HasJournal()
  for i, b in ipairs(data.bosses) do
    local p = MakePin()
    p.boss = b
    p.icon:SetTexture((journal and b.portraitTex) or ((journal and b.portrait) and (FDJ_PORTRAITS .. b.portrait)) or SKULL)
    pins[i] = p
  end
  for i, md in ipairs(data.markers or {}) do marks[i] = MakeMark(md) end
  O.lastKey = nil
  rot = (ns.Rotation and ns.Rotation(name)) or 0
  viewFloor = GameFloor() or 1
  ShowFloor(viewFloor)
  O.Layout()
  O.SetArea(GetSubZoneText())
end

-- The area the game reports. Unnamed tunnels keep the last named area.
function O.SetArea(sub)
  if not data then return end
  sub = Plain(sub)
  local zone = Plain(GetRealZoneText())
  if sub == "" or sub == zone then sub = nil end
  rawSub = sub
  local a = FindArea(sub)
  local gf = GameFloor()
  -- Only follow you to another level when where you are changed, so a
  -- level you picked by hand stays up.
  local key = (a and (a.name .. "@" .. a.floor) or "-") .. "/" .. tostring(gf)
  local moved = key ~= O.lastKey
  O.lastKey = key
  local changed = a ~= current
  current = a
  if a then lastArea = a.name end
  if moved then
    local want = (a and a.floor) or gf
    if want and want ~= viewFloor then ShowFloor(want) return end
  end
  if moved or changed then O.Refresh() end
end

-- Ctrl-click: put the area you're standing in where you clicked.
local function PlaceHere(x, y)
  if not rawSub then
    print(UI.HEX.gold .. "Top Ramen Map|r: the game doesn't name this spot, so there's nothing to place.")
    return
  end
  ns.Learn(dungeonName, { name = rawSub, floor = viewFloor, x = x, y = y, r = 0.07 })
  BuildAreas(); MakeGlows(); PlaceAll()
  O.SetArea(GetSubZoneText())
  print(UI.HEX.gold .. "Top Ramen Map|r: placed " .. rawSub .. string.format(" at %.3f, %.3f", x, y)
    .. (#data.floors > 1 and (" on level " .. viewFloor) or "") .. ".")
end

---------------------------------------------------------------------------
-- You are here
-- ns.Locator works out your world position. Each map picture is lined up
-- with the world once per level from spots you Alt-click while standing on
-- them (two or more, a good distance apart): saved in ns.Calib.
---------------------------------------------------------------------------
local you, youArrow
local lastAngle = 0
local MIN_SPREAD = 15 -- yards between calibration spots

-- world (x north, y west) -> map position, fitted from the clicked spots as
-- a turn + scale + shift (and a mirror, if three or more spots say so).
local function Fit(points)
  if not points or #points < 2 then return end
  local function fitWith(mirror)
    local n = #points
    local we, ws, me, ms = 0, 0, 0, 0
    local W, M = {}, {}
    for i, p in ipairs(points) do
      local e, sth = -p.wy, -p.wx
      if mirror then sth = -sth end
      W[i] = { e, sth }; M[i] = { p.mx * 1.5, p.my }
      we, ws, me, ms = we + e, ws + sth, me + M[i][1], ms + M[i][2]
    end
    we, ws, me, ms = we / n, ws / n, me / n, ms / n
    local nr, ni, den = 0, 0, 0
    for i = 1, n do
      local p, q = M[i][1] - me, M[i][2] - ms
      local r, t = W[i][1] - we, W[i][2] - ws
      nr = nr + p * r + q * t
      ni = ni + q * r - p * t
      den = den + r * r + t * t
    end
    if den < MIN_SPREAD * MIN_SPREAD / 2 then return end
    local ar, ai = nr / den, ni / den
    local br, bi = me - (ar * we - ai * ws), ms - (ar * ws + ai * we)
    local function apply(wx, wy)
      local e, sth = -wy, -wx
      if mirror then sth = -sth end
      local mr, mi = ar * e - ai * sth + br, ar * sth + ai * e + bi
      return mr / 1.5, mi
    end
    local err = 0
    for _, p in ipairs(points) do
      local x, y = apply(p.wx, p.wy)
      err = err + ((x - p.mx) * 1.5) ^ 2 + (y - p.my) ^ 2
    end
    return apply, err
  end
  local f, e = fitWith(false)
  if #points >= 3 then
    local g, e2 = fitWith(true)
    if g and (not f or e2 < e * 0.5) then return g end
  end
  return f
end

local fitCache = {}
-- is this dungeon level lined up (enough spots, far enough apart)?
function O.Ready(dungeon, floor)
  return Fit(ns.Calib and ns.Calib(dungeon, floor)) ~= nil
end

local function FloorFit(floor)
  local pts = ns.Calib and ns.Calib(dungeonName, floor)
  local key = dungeonName .. "#" .. floor .. "#" .. (pts and #pts or 0)
  if fitCache.key ~= key then fitCache.key, fitCache.fn = key, Fit(pts) end
  return fitCache.fn, pts and #pts or 0
end

-- Alt-click: "I'm standing here" for the level shown.
local function Calibrate(mx, my)
  local L = ns.Locator
  local x, y, z, err
  if L then
    local _
    x, y, z, _, _, err = L.Get()
  end
  if not x then
    print(UI.HEX.gold .. "Top Ramen Map|r: turn on " .. UI.HEX.text .. "Locate|r and wait a moment for your position first.")
    return
  end
  if err and err > 5 then
    print(UI.HEX.gold .. "Top Ramen Map|r: your position is still settling; stand still a second and try again.")
    return
  end
  local pts = ns.Calib(dungeonName, viewFloor)
  for _, p in ipairs(pts) do
    if math.sqrt((p.wx - x) ^ 2 + (p.wy - y) ^ 2) < MIN_SPREAD then
      print(UI.HEX.gold .. "Top Ramen Map|r: that's too close to a spot you already marked; move at least "
        .. MIN_SPREAD .. " yards away first.")
      return
    end
  end
  ns.AddCalib(dungeonName, viewFloor, { wx = x, wy = y, wz = z, mx = mx, my = my })
  local n = #ns.Calib(dungeonName, viewFloor)
  print(UI.HEX.gold .. "Top Ramen Map|r: marked spot " .. n .. (n < 2 and " of 2. Now walk somewhere well away (the far end of a room or corridor) and Alt-click again."
    or ". This level is lined up; more spots make it more exact."))
  O.UpdateYou()
end

-- Called a few times a second while locating.
function O.UpdateYou()
  if not (you and data) then return end
  local L = ns.Locator
  if not (L and L.IsRunning()) then you:Hide(); return end
  local fn, n = FloorFit(viewFloor)
  local x, y, z, vx, vy = L.Get()
  if not fn then
    you:Hide()
    status2:SetText(HEX.gold .. "You are here:|r " .. HEX.muted .. (x and ("stand somewhere you can find on the map and Alt-click your spot ("
      .. n .. " of 2 for this level).") or "working out your position...") .. "|r")
    return
  end
  if not x then you:Hide(); return end
  local mx, my = fn(x, y)
  if mx < -0.05 or mx > 1.05 or my < -0.05 or my > 1.05 then you:Hide(); return end
  you:ClearAllPoints()
  you:SetPoint("CENTER", art, "TOPLEFT", ToArt(mx, my))
  if (vx * vx + vy * vy) > 0.5 then
    local ax, ay = ToArt(mx, my)
    local bx, by = ToArt(fn(x + vx, y + vy))
    local dx, dy = bx - ax, -(by - ay) -- screen right, screen down
    if dx * dx + dy * dy > 0.01 then lastAngle = math.atan2(-dx, -dy) end
  end
  youArrow:SetRotation(lastAngle)
  you:Show()
end

---------------------------------------------------------------------------
-- Pane
---------------------------------------------------------------------------
function O.Create(parent)
  pane = UI.Frame(parent, C.well, C.line, 1)

  view = CreateFrame("ScrollFrame", nil, pane)
  art = CreateFrame("Frame", nil, view)
  art:SetSize(1, 1)
  view:SetScrollChild(art)
  art.tex = art:CreateTexture(nil, "BACKGROUND")
  art.tex:SetAllPoints()
  art:EnableMouse(true)
  -- scroll wheel zooms in and out around the cursor; drag to look around
  art:EnableMouseWheel(true)
  art:SetScript("OnMouseWheel", function(_, delta)
    if not data then return end
    local cx, cy = GetCursorPosition()
    local s = view:GetEffectiveScale()
    cx, cy = cx / s - view:GetLeft(), view:GetTop() - cy / s
    O.SetZoom(zoom * ((delta > 0) and ZOOM_STEP or (1 / ZOOM_STEP)), cx, cy)
  end)
  art:RegisterForDrag("LeftButton")
  art:SetScript("OnDragStart", function(self)
    if zoom <= 1 then return end
    local cx, cy = GetCursorPosition()
    self.drag = { cx, cy, view:GetHorizontalScroll(), view:GetVerticalScroll() }
    self:SetScript("OnUpdate", function()
      local d = self.drag
      if not d then return end
      local x, y = GetCursorPosition()
      local s = view:GetEffectiveScale()
      O.ScrollTo(d[3] - (x - d[1]) / s, d[4] + (y - d[2]) / s)
    end)
  end)
  art:SetScript("OnDragStop", function(self)
    self.drag = nil
    self:SetScript("OnUpdate", nil)
  end)
  art:SetScript("OnMouseUp", function(self)
    if not data or not (IsControlKeyDown() or IsAltKeyDown()) then return end
    local cx, cy = GetCursorPosition()
    local s = self:GetEffectiveScale()
    cx, cy = cx / s, cy / s
    local u = (cx - self:GetLeft()) / self:GetWidth()
    local v = (self:GetTop() - cy) / self:GetHeight()
    if u >= 0 and u <= 1 and v >= 0 and v <= 1 then
      if IsAltKeyDown() then Calibrate(Unturn(u, v)) else PlaceHere(Unturn(u, v)) end
    end
  end)

  for i = 1, 4 do
    local t = UI.Button(pane, 44, 20, tostring(i))
    t:SetPoint("TOPLEFT", pane, "TOPLEFT", 6 + (i - 1) * 48, -6)
    t:SetFrameLevel(pane:GetFrameLevel() + 20)
    t:SetScript("OnClick", function() ShowFloor(i) end)
    t:HookScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_TOP"); GameTooltip:SetText("Level " .. i)
      GameTooltip:AddLine("• you're here   ★ selected boss", C.muted[1], C.muted[2], C.muted[3])
      GameTooltip:Show()
    end)
    t:HookScript("OnLeave", GameTooltip_Hide)
    t:Hide()
    tabs[i] = t
  end

  you = CreateFrame("Frame", nil, art)
  you:SetSize(26, 26)
  you:SetFrameLevel(art:GetFrameLevel() + 12)
  youArrow = you:CreateTexture(nil, "OVERLAY")
  youArrow:SetAllPoints()
  youArrow:SetTexture(MEDIA .. "arrow")
  youArrow:SetVertexColor(1, 0.85, 0.2)
  you:Hide()

  O.locBtn = UI.Button(pane, 64, 20, "Locate")
  local lb = O.locBtn
  lb:SetPoint("TOPRIGHT", pane, "TOPRIGHT", -74, -6)
  lb:SetFrameLevel(pane:GetFrameLevel() + 20)
  lb:SetScript("OnClick", function() if ns.ToggleLocate then ns.ToggleLocate() end end)
  lb:HookScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("You are here")
    GameTooltip:AddLine("Works out where you are from your distance to far-away flight masters.", C.muted[1], C.muted[2], C.muted[3], true)
    GameTooltip:AddLine("While it's on, your quest tracking arrow is paused.", C.muted[1], C.muted[2], C.muted[3], true)
    GameTooltip:AddLine("Each level is lined up once: stand somewhere, Alt-click your spot, then again somewhere far away.", C.muted[1], C.muted[2], C.muted[3], true)
    GameTooltip:Show()
  end)
  lb:HookScript("OnLeave", GameTooltip_Hide)
  lb:Hide()

  O.spotBtn = UI.Button(pane, 64, 20, "Spots")
  local sb = O.spotBtn
  sb:SetPoint("TOPRIGHT", pane, "TOPRIGHT", -142, -6)
  sb:SetFrameLevel(pane:GetFrameLevel() + 20)
  sb:SetScript("OnClick", function() if ns.ShowCalib then ns.ShowCalib() end end)
  sb:HookScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("You-are-here spots")
    GameTooltip:AddLine("Which dungeon levels the arrow already works on, which still need spots, and the spots you've Alt-clicked.", C.muted[1], C.muted[2], C.muted[3], true)
    GameTooltip:AddLine("Same as /trmap calib.", C.muted[1], C.muted[2], C.muted[3])
    GameTooltip:Show()
  end)
  sb:HookScript("OnLeave", GameTooltip_Hide)
  sb:Hide()

  O.rotBtn = UI.Button(pane, 64, 20, "Rotate")
  local rb = O.rotBtn
  rb:SetPoint("TOPRIGHT", pane, "TOPRIGHT", -6, -6)
  rb:SetFrameLevel(pane:GetFrameLevel() + 20)
  rb:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  rb:SetScript("OnClick", function(_, button)
    if not data then return end
    rot = (rot + ((button == "RightButton") and 3 or 1)) % 4
    if ns.SetRotation then ns.SetRotation(dungeonName, rot) end
    O.Layout()
  end)
  rb:HookScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Turn the map")
    GameTooltip:AddLine("Click: 90° clockwise   Right-click: 90° back", C.muted[1], C.muted[2], C.muted[3])
    GameTooltip:AddLine("Remembered for each dungeon.", C.muted[1], C.muted[2], C.muted[3])
    GameTooltip:AddLine("Scroll on the map to zoom in and out; drag to look around.", C.muted[1], C.muted[2], C.muted[3])
    GameTooltip:Show()
  end)
  rb:HookScript("OnLeave", GameTooltip_Hide)
  rb:Hide()

  empty = UI.Text(pane, "GameFontHighlight", C.muted)
  empty:SetPoint("CENTER")
  empty:SetJustifyH("CENTER")

  status = UI.Text(pane, "GameFontHighlight", C.text)
  status:SetPoint("BOTTOMLEFT", 10, 26)
  status:SetPoint("BOTTOMRIGHT", -10, 26)
  status:SetWordWrap(false)
  status2 = UI.Text(pane, "GameFontHighlightSmall", C.muted)
  status2:SetPoint("BOTTOMLEFT", 10, 9)
  status2:SetPoint("BOTTOMRIGHT", -24, 9)
  status2:SetWordWrap(false)

  pane:SetScript("OnSizeChanged", function() O.Layout() end)
  O.SetDungeon(nil)
  return pane
end

function O.Layout()
  if not pane or not data then return end
  local aspect = (rot % 2 == 1) and (668 / 1002) or (1002 / 668)
  local top = 30 -- room for the level tabs and the Rotate button
  local w, h = pane:GetWidth() - 12, pane:GetHeight() - top - 6 - 46
  if w < 20 or h < 20 then return end
  local aw = math.min(w, h * aspect)
  local ah = aw / aspect
  view:ClearAllPoints()
  view:SetSize(aw, ah)
  view:SetPoint("TOP", pane, "TOP", 0, -top - (h - ah) / 2)
  -- keep the same middle of the picture in view when the window is resized
  local fx, fy = 0.5, 0.5
  if baseW > 0 and art:GetWidth() > 0 then
    fx = (view:GetHorizontalScroll() + baseW / 2) / art:GetWidth()
    fy = (view:GetVerticalScroll() + baseH / 2) / art:GetHeight()
  end
  baseW, baseH = aw, ah
  art:SetSize(aw * zoom, ah * zoom)
  O.ScrollTo(fx * aw * zoom - aw / 2, fy * ah * zoom - ah / 2)
  PlaceAll()
end

function O.ScrollTo(x, y)
  if not view then return end
  x = math.max(0, math.min(x, baseW * zoom - baseW))
  y = math.max(0, math.min(y, baseH * zoom - baseH))
  view:SetHorizontalScroll(x)
  view:SetVerticalScroll(y)
end

-- z: 1 (whole map) .. ZOOM_MAX; cx, cy: the point in the view to keep still
function O.SetZoom(z, cx, cy)
  if not data or baseW <= 0 then return end
  z = math.max(1, math.min(ZOOM_MAX, z))
  if math.abs(z - 1) < 0.01 then z = 1 end
  if z == zoom then return end
  cx, cy = cx or baseW / 2, cy or baseH / 2
  local px = (view:GetHorizontalScroll() + cx) / (baseW * zoom)
  local py = (view:GetVerticalScroll() + cy) / (baseH * zoom)
  zoom = z
  art:SetSize(baseW * zoom, baseH * zoom)
  O.ScrollTo(px * baseW * zoom - cx, py * baseH * zoom - cy)
  PlaceAll()
end

-- Areas you've placed, as data lines to send to the addon's author.
function O.DumpLearned()
  local any
  for dname, list in pairs(ns.AllLearned and ns.AllLearned() or {}) do
    for _, a in pairs(list) do
      any = true
      print(string.format('%s: { name = "%s", floor = %d, x = %.3f, y = %.3f, r = %.3f }', dname, a.name, a.floor, a.x, a.y, a.r))
    end
  end
  if not any then print(UI.HEX.gold .. "Top Ramen Map|r: you haven't placed any areas yet.") end
end
