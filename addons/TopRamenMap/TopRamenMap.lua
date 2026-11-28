-- Top Ramen Map: a big live minimap plus a whole-dungeon overview.
-- The real minimap is moved into the window while it's open and put back
-- exactly as it was (minus nothing: its round mask is never touched).

local ADDON, ns = ...
local UI = ns.UI
local GOLD = UI.HEX.gold

local defaults = {
  w = 560, h = 880,   -- stacked: minimap on top, overview below
  stack = true,
  point = { "CENTER", "CENTER", 0, 0 },
  autoOpen = true,    -- open automatically in dungeons/raids
  overview = true,    -- show the whole-dungeon overview beside the minimap
  zoom = 0,           -- 0 = most zoomed out
  locate = false,     -- "You are here" (borrows quest tracking while on)
  minimap = false,    -- show the real minimap, enlarged, beside the overview
}

local db
local attached = false
local autoOpened = false
local saved

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local frame = UI.Window("TopRamenMapFrame", 1) -- fully opaque: nothing behind shows through
frame:Hide()
frame:SetFrameStrata("HIGH")
frame:SetClampedToScreen(true)
frame:SetMovable(true)
frame:SetResizable(true)
if frame.SetResizeBounds then frame:SetResizeBounds(320, 360, 2000, 1400)
elseif frame.SetMinResize then frame:SetMinResize(320, 360) end
frame:EnableMouse(true)
frame:RegisterForDrag("LeftButton")
tinsert(UISpecialFrames, "TopRamenMapFrame") -- Escape closes it

local head = UI.Header(frame, "Map")
local title = head.sub

local function Tip(b, text)
  b:HookScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP"); GameTooltip:SetText(text); GameTooltip:Show()
  end)
  b:HookScript("OnLeave", GameTooltip_Hide)
end
local zoomIn = UI.Button(head, 24, 22, "+")
local zoomOut = UI.Button(head, 24, 22, "-")
local overBtn = UI.Button(head, 84, 22, "Overview")
zoomIn:SetPoint("RIGHT", head.close, "LEFT", -6, 0)
zoomOut:SetPoint("RIGHT", zoomIn, "LEFT", -4, 0)
overBtn:SetPoint("RIGHT", zoomOut, "LEFT", -10, 0)
local layoutBtn = UI.Button(head, 64, 22, "Stack")
local miniBtn = UI.Button(head, 70, 22, "Minimap")
local autoBtn = UI.Button(head, 50, 22, "Auto")
Tip(miniBtn, "Show the real minimap, enlarged, beside the overview (off: the addon leaves your minimap alone)")
Tip(zoomIn, "Zoom in"); Tip(zoomOut, "Zoom out"); Tip(overBtn, "Show or hide the whole-dungeon map")
Tip(layoutBtn, "Switch between the minimap above the overview and side by side")
Tip(autoBtn, "Open this window automatically when you enter a dungeon")
title:SetWordWrap(false)

-- Left: where the minimap sits. Right: the overview.
local well = UI.Frame(frame, UI.C.well, UI.C.line, 1)
local holder = CreateFrame("Frame", nil, well)
holder:SetPoint("TOPLEFT", 1, -1)
holder:SetPoint("BOTTOMRIGHT", -1, 1)
local overview = ns.Overview.Create(frame)

local grip = UI.Grip(frame)
grip:SetFrameLevel(frame:GetFrameLevel() + 30)

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function UpdateTitle()
  local zone, sub = GetRealZoneText() or "", GetSubZoneText() or ""
  local text = "Map  " .. UI.HEX.text .. zone .. "|r"
  if sub ~= "" and sub ~= zone then text = text .. "  ·  " .. UI.HEX.gold .. sub .. "|r" end
  title:SetText(text)
end

local function ClampZoom(z)
  local max = (Minimap:GetZoomLevels() or 1) - 1
  return math.max(0, math.min(max, z))
end

-- Nudging the zoom makes the game redraw the minimap.
local function RefreshMinimap()
  local z = Minimap:GetZoom()
  local other = ClampZoom((z > 0) and (z - 1) or (z + 1))
  if other ~= z then Minimap:SetZoom(other) end
  Minimap:SetZoom(z)
end

local function SetZoom(z)
  z = ClampZoom(z)
  db.zoom = z
  if attached then Minimap:SetZoom(z) end
end
zoomIn:SetScript("OnClick", function() SetZoom(Minimap:GetZoom() + 1) end)
zoomOut:SetScript("OnClick", function() SetZoom(Minimap:GetZoom() - 1) end)

---------------------------------------------------------------------------
-- Borrow / return the minimap
---------------------------------------------------------------------------
local hidden, hiddenSet, sweeper = {}, {}, nil

local function Protected(obj)
  return obj and obj.IsProtected and obj:IsProtected()
end

-- While fighting, the game won't let addons move, resize or hide protected
-- frames. If the minimap is one of them, wait for the fight to end.
local pending
local function Locked()
  return InCombatLockdown() and (Protected(Minimap) or Protected(MinimapCluster))
end

local function HideThing(obj)
  if obj and obj ~= Minimap and not Protected(obj) and obj:IsShown() then
    obj:Hide()
    if not hiddenSet[obj] then hiddenSet[obj] = true; hidden[#hidden + 1] = obj end
  end
end

-- The border, buttons and addon icons on the minimap. Some addon buttons
-- show themselves again, so this runs every half second while open.
local function HideExtras()
  for _, child in ipairs({ Minimap:GetChildren() }) do HideThing(child) end
end

local function Layout()
  if not attached then return end
  if Locked() then pending = pending or "layout"; return end
  local w, h = holder:GetSize()
  local s = math.floor(math.min(w, h))
  if s < 50 then return end
  Minimap:SetSize(s, s)
  C_Timer.After(0, RefreshMinimap)
end

local clusterHidden = false
local function Attach()
  if attached or not (db and db.minimap) then return end
  if Locked() then pending = "attach"; return end
  saved = {
    parent = Minimap:GetParent(),
    points = {},
    w = Minimap:GetWidth(), h = Minimap:GetHeight(),
    scale = Minimap:GetScale(),
    strata = Minimap:GetFrameStrata(),
    level = Minimap:GetFrameLevel(),
    zoom = Minimap:GetZoom(),
    wheel = Minimap:IsMouseWheelEnabled(),
  }
  for i = 1, Minimap:GetNumPoints() do saved.points[i] = { Minimap:GetPoint(i) } end

  wipe(hidden); wipe(hiddenSet)
  HideExtras()
  Minimap:SetParent(holder)
  Minimap:ClearAllPoints()
  Minimap:SetPoint("CENTER", holder, "CENTER")
  Minimap:SetScale(1)
  Minimap:SetFrameStrata(frame:GetFrameStrata())
  Minimap:SetFrameLevel(holder:GetFrameLevel() + 2)
  Minimap:EnableMouseWheel(true)

  -- The empty corner (zone text, clock, tracking...)
  clusterHidden = false
  if MinimapCluster and MinimapCluster:IsShown() and not Protected(MinimapCluster) then
    MinimapCluster:Hide(); clusterHidden = true
  end

  attached = true
  Minimap:SetZoom(ClampZoom(db.zoom))
  Layout()
  if sweeper then sweeper:Cancel() end
  sweeper = C_Timer.NewTicker(0.5, function() if attached and not InCombatLockdown() then HideExtras() end end)
end

local function Detach()
  if pending == "attach" then pending = nil end
  if not attached or not saved then return end
  if Locked() then pending = "detach"; return end
  attached = false
  if sweeper then sweeper:Cancel(); sweeper = nil end
  Minimap:SetParent(saved.parent)
  Minimap:ClearAllPoints()
  for _, p in ipairs(saved.points) do Minimap:SetPoint(unpack(p)) end
  Minimap:SetScale(saved.scale)
  Minimap:SetSize(saved.w, saved.h)
  Minimap:SetFrameStrata(saved.strata)
  Minimap:SetFrameLevel(saved.level)
  Minimap:EnableMouseWheel(saved.wheel)
  Minimap:SetZoom(ClampZoom(saved.zoom))
  for _, obj in ipairs(hidden) do
    if not Protected(obj) then obj:Show() end
  end
  wipe(hidden); wipe(hiddenSet)
  if clusterHidden and MinimapCluster then MinimapCluster:Show() end
  clusterHidden = false
  -- Make the game redraw it at its normal size.
  Minimap:Hide(); Minimap:Show()
  C_Timer.After(0, RefreshMinimap)
  C_Timer.After(0.25, RefreshMinimap)
end

Minimap:HookScript("OnMouseWheel", function(_, delta)
  if attached then SetZoom(Minimap:GetZoom() + (delta > 0 and 1 or -1)) end
end)

---------------------------------------------------------------------------
-- Layout of the two panes
---------------------------------------------------------------------------
local function LayoutPanes()
  local top = -(UI.HEAD_H + 2 + 6)
  local W = frame:GetWidth() - 16
  local H = frame:GetHeight() - (UI.HEAD_H + 2 + 6) - 10
  well:ClearAllPoints()
  overview:ClearAllPoints()
  if db and not db.minimap then
    -- overview only: the addon leaves your minimap alone
    well:Hide()
    overview:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, top)
    overview:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, 10)
    overview:Show()
    return
  end
  well:Show()
  if db and db.overview and db.stack then
    -- minimap on top (as tall as it is wide, at most ~45% of the height)
    local L = math.max(160, math.min(W, H * 0.45))
    well:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, top)
    well:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, top)
    well:SetHeight(L)
    overview:SetPoint("TOPLEFT", well, "BOTTOMLEFT", 0, -8)
    overview:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, 10)
    overview:Show()
    overBtn:LockHighlight()
  elseif db and db.overview then
    local L = math.max(200, math.min(H, W * 0.45))
    well:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, top)
    well:SetSize(L, H)
    overview:SetPoint("TOPLEFT", well, "TOPRIGHT", 8, 0)
    overview:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, 10)
    overview:Show()
    overBtn:LockHighlight()
  else
    well:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, top)
    well:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, 10)
    overview:Hide()
    overBtn:UnlockHighlight()
  end
  Layout()
end
frame:SetScript("OnSizeChanged", LayoutPanes)
overBtn:SetScript("OnClick", function()
  db.overview = not db.overview
  LayoutPanes()
end)

local ApplyPosition -- (defined below)
local function PaintToggles()
  if not db then return end
  layoutBtn:SetText(db.stack and "Stack" or "Side")
  if db.autoOpen then autoBtn:LockHighlight() else autoBtn:UnlockHighlight() end
  if db.minimap then miniBtn:LockHighlight() else miniBtn:UnlockHighlight() end
  -- zoom, layout and overview buttons only mean something with the minimap shown
  local chain
  if db.minimap then
    chain = { zoomIn, zoomOut, overBtn, layoutBtn, miniBtn, autoBtn }
  else
    chain = { miniBtn, autoBtn }
  end
  for _, b in ipairs({ zoomIn, zoomOut, overBtn, layoutBtn, miniBtn, autoBtn }) do b:Hide(); b:ClearAllPoints() end
  local prev
  for i, b in ipairs(chain) do
    if prev then b:SetPoint("RIGHT", prev, "LEFT", (b == overBtn) and -10 or -4, 0)
    else b:SetPoint("RIGHT", head.close, "LEFT", -6, 0) end
    b:Show()
    prev = b
  end
  -- keep the zone/area line from running under the buttons
  title:ClearAllPoints()
  title:SetPoint("TOPLEFT", head.title, "BOTTOMLEFT", 0, -3)
  title:SetPoint("RIGHT", prev, "LEFT", -8, 0)
end

local function SetLayout(stack)
  db.stack = stack
  -- keep the window's top-left corner where it is
  local left, top = frame:GetLeft(), frame:GetTop()
  if db.stack then db.w, db.h = 560, 880 else db.w, db.h = 1040, 600 end
  if left and top then
    db.point = { "TOPLEFT", "BOTTOMLEFT", left, top }
  end
  ApplyPosition(); LayoutPanes(); PaintToggles()
end

local function SetMinimap(on)
  db.minimap = on
  local left, top = frame:GetLeft(), frame:GetTop()
  if not on then db.w, db.h = 760, 580
  elseif db.stack then db.w, db.h = 560, 880
  else db.w, db.h = 1040, 600 end
  if left and top then db.point = { "TOPLEFT", "BOTTOMLEFT", left, top } end
  if on then
    if frame:IsShown() then Attach() end
  else
    Detach()
  end
  ApplyPosition(); LayoutPanes(); PaintToggles()
end
miniBtn:SetScript("OnClick", function() SetMinimap(not db.minimap) end)

local function SetAuto(on)
  db.autoOpen = on
  PaintToggles()
end

layoutBtn:SetScript("OnClick", function() SetLayout(not db.stack) end)
autoBtn:SetScript("OnClick", function() SetAuto(not db.autoOpen) end)

---------------------------------------------------------------------------
-- Boss kills
-- Forever hides unit IDs inside dungeons ("secret" values), and touching
-- them makes the game distrust the addon. So kills come from the game's
-- encounter-end message (boss name only), plus shift-click on a pin to
-- mark one by hand. A run is forgotten after 2 hours or with /trmap newrun.
---------------------------------------------------------------------------
local RUN_TIMEOUT = 2 * 60 * 60

local function Plain(v)
  if issecretvalue and issecretvalue(v) then return nil end
  return v
end

local function Run(dungeon)
  if dungeon and (not db.run or db.run.dungeon ~= dungeon or (time() - (db.run.last or 0)) > RUN_TIMEOUT) then
    db.run = { dungeon = dungeon, dead = {}, last = time() }
  end
  return db.run
end

function ns.IsDead(key)
  return db and db.run and db.run.dead[key] or false
end

function ns.SetDead(key, dead)
  local run = db.run
  if not run then return end
  run.dead[key] = dead or nil
  run.last = time()
  ns.Overview.Refresh()
end

-- Areas placed by Ctrl-click, per dungeon: [dungeon]["name@level"] = area
function ns.Learned(dungeon)
  return db and dungeon and db.learned and db.learned[dungeon] or {}
end
function ns.Learn(dungeon, area)
  db.learned = db.learned or {}
  db.learned[dungeon] = db.learned[dungeon] or {}
  db.learned[dungeon][area.name .. "@" .. area.floor] = area
end
function ns.AllLearned() return db and db.learned or {} end

-- How far the overview is turned for each dungeon (0..3 quarter turns clockwise)
function ns.Rotation(dungeon)
  return db and dungeon and db.rot and db.rot[dungeon] or 0
end
function ns.SetRotation(dungeon, r)
  if not (db and dungeon) then return end
  db.rot = db.rot or {}
  db.rot[dungeon] = (r ~= 0) and r or nil
end

-- Which dungeon you're in, by the overview's names. ForeverDungeonJournal
-- knows the game's instance IDs and tells the Scarlet Monastery wings, Dire
-- Maul and Stratholme apart, and its names are the ones our data uses. If it
-- can't say, fall back to the game's instance name.
local function CurrentDungeonName()
  local FDJ = _G.ForeverDungeonJournal_NS
  if FDJ and FDJ.CurrentDungeon then
    local ok, n = pcall(FDJ.CurrentDungeon)
    if ok and type(n) == "string" and not (issecretvalue and issecretvalue(n)) then return n end
  end
  local name = GetInstanceInfo()
  if issecretvalue and issecretvalue(name) then return nil end
  return name
end
ns.CurrentDungeonName = CurrentDungeonName

---------------------------------------------------------------------------
-- Window scripts
---------------------------------------------------------------------------
local function SavePosition()
  local p, _, rp, x, y = frame:GetPoint(1)
  db.point = { p, rp, x, y }
  db.w, db.h = frame:GetSize()
end

frame:SetScript("OnDragStart", frame.StartMoving)
frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); SavePosition() end)
grip:SetScript("OnMouseUp", function() frame:StopMovingOrSizing(); SavePosition(); LayoutPanes() end)
holder:SetScript("OnSizeChanged", Layout)
frame:SetScript("OnShow", function()
  UpdateTitle(); PaintToggles(); LayoutPanes(); Attach()
  local _, kind = GetInstanceInfo()
  local name = CurrentDungeonName()
  local inside = (kind == "party" or kind == "raid")
  if inside then Run(name) end
  ns.Overview.SetDungeon(inside and name or nil)
  ns.Overview.SetArea(GetSubZoneText())
  if ns.UpdateLocator then ns.UpdateLocator() end
end)
local areaTicker
frame:HookScript("OnShow", function()
  if areaTicker then areaTicker:Cancel() end
  areaTicker = C_Timer.NewTicker(1, function()
    -- the Scarlet wing (and the like) can only be told once you're inside
    local _, kind = GetInstanceInfo()
    if kind == "party" or kind == "raid" then
      local name = CurrentDungeonName()
      if name then Run(name); ns.Overview.SetDungeon(name) end
    end
    ns.Overview.SetArea(GetSubZoneText())
  end)
end)
frame:SetScript("OnHide", function()
  Detach(); autoOpened = false
  if areaTicker then areaTicker:Cancel(); areaTicker = nil end
  if ns.UpdateLocator then ns.UpdateLocator() end
end)

-- Layering: join the other Top Ramen windows (the one opened or clicked last
-- is on the "HIGH" layer above the game's bars and frames, the rest drop to
-- "MEDIUM"). The borrowed minimap has to follow the window's layer, or it
-- would be drawn under the window or poke through windows above it.
-- (Registered after the scripts above, so their hooks stay in place.)
local function SyncMinimapLayer()
  if not attached then return end
  Minimap:SetFrameStrata(frame:GetFrameStrata())
  Minimap:SetFrameLevel(holder:GetFrameLevel() + 2)
end
UI.RegisterWindow(frame)
hooksecurefunc(frame, "SetFrameStrata", SyncMinimapLayer)
hooksecurefunc(frame, "Raise", SyncMinimapLayer)
frame:HookScript("OnMouseDown", SyncMinimapLayer)

function ApplyPosition()
  frame:ClearAllPoints()
  local p = db.point
  frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
  frame:SetSize(db.w, db.h)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function InDungeon()
  local inInstance, kind = IsInInstance()
  return inInstance and (kind == "party" or kind == "raid")
end

---------------------------------------------------------------------------
-- You are here: run the locator while the window is open in a dungeon with
-- Locate on; calibration spots per dungeon and level in db.calib.
---------------------------------------------------------------------------
-- the addon's own spots (Data_Calib.lua) plus the player's Alt-clicks
function ns.Calib(dungeon, floor)
  local list = {}
  local built = dungeon and ns.CALIB and ns.CALIB[dungeon] and ns.CALIB[dungeon][floor]
  for _, p in ipairs(built or {}) do list[#list + 1] = p end
  local d = db and dungeon and db.calib and db.calib[dungeon]
  for _, p in ipairs((d and d[floor]) or {}) do
    -- a spot already built in (sent in and added) is only counted once
    local dup
    for _, q in ipairs(built or {}) do
      if math.abs(q.wx - p.wx) < 0.05 and math.abs(q.wy - p.wy) < 0.05 then dup = true; break end
    end
    if not dup then list[#list + 1] = p end
  end
  return list
end
function ns.AddCalib(dungeon, floor, pt)
  db.calib = db.calib or {}
  db.calib[dungeon] = db.calib[dungeon] or {}
  db.calib[dungeon][floor] = db.calib[dungeon][floor] or {}
  table.insert(db.calib[dungeon][floor], pt)
end

-- your You-are-here spots, written the way Data_Calib.lua holds them, in a box to copy
local calibBox
function ns.CalibText()
  local names = {}
  for dname in pairs(db.calib or {}) do names[#names + 1] = dname end
  table.sort(names)
  local out = {}
  for _, dname in ipairs(names) do
    local floors, lvls = db.calib[dname], {}
    for fl, pts in pairs(floors) do if #pts > 0 then lvls[#lvls + 1] = fl end end
    table.sort(lvls)
    if #lvls > 0 then
      out[#out + 1] = string.format('["%s"] = {', dname)
      for _, fl in ipairs(lvls) do
        out[#out + 1] = string.format("  [%d] = {", fl)
        for _, p in ipairs(floors[fl]) do
          out[#out + 1] = string.format("    { wx = %.2f, wy = %.2f, wz = %.2f, mx = %.4f, my = %.4f },", p.wx, p.wy, p.wz or 0, p.mx, p.my)
        end
        out[#out + 1] = "  },"
      end
      out[#out + 1] = "},"
    end
  end
  return #out > 0 and table.concat(out, "\n") or nil
end

-- which dungeon levels the arrow works on yet, and which still need spots
function ns.CalibStatus()
  local names = {}
  for dname in pairs(ns.DUNGEONS or {}) do names[#names + 1] = dname end
  table.sort(names, function(a, b) return a:gsub("^The ", "") < b:gsub("^The ", "") end)
  local here = CurrentDungeonName()
  local total, ready, done, todo = 0, 0, {}, {}
  for _, dname in ipairs(names) do
    local floors = ns.DUNGEONS[dname].floors or {}
    local okL, needL = {}, {}
    for i, f in ipairs(floors) do
      total = total + 1
      local label = (#floors > 1) and ((f.label and f.label ~= tostring(i)) and (i .. " " .. f.label) or ("level " .. i)) or nil
      if ns.Overview.Ready(dname, i) then
        ready = ready + 1
        okL[#okL + 1] = label
      else
        local n = #ns.Calib(dname, i)
        needL[#needL + 1] = (label or "") .. (n > 0 and string.format("%s(%d spot%s so far)", label and " " or "", n, n == 1 and "" or "s") or "")
      end
    end
    local mark = (here and (dname == here or dname == "The " .. here)) and "  <- you're here" or ""
    if #needL == 0 then
      done[#done + 1] = dname .. (#floors > 1 and (" (" .. table.concat(okL, ", ") .. ")") or "") .. mark
    else
      local parts = {}
      for _, l in ipairs(needL) do if l ~= "" then parts[#parts + 1] = l end end
      local extra = (#okL > 0) and ("; done: " .. table.concat(okL, ", ")) or ""
      todo[#todo + 1] = dname .. ((#parts > 0) and (": " .. table.concat(parts, ", ")) or "") .. extra .. mark
    end
  end
  local out = { string.format("-- Lined up: %d of %d levels", ready, total), "--", "-- Done:" }
  if #done == 0 then out[#out + 1] = "--   (none yet)" end
  for _, l in ipairs(done) do out[#out + 1] = "--   " .. l end
  out[#out + 1] = "--"
  out[#out + 1] = "-- Still to line up:"
  for _, l in ipairs(todo) do out[#out + 1] = "--   " .. l end
  return table.concat(out, "\n"), ready, total
end

function ns.ShowCalib()
  local status = ns.CalibStatus()
  local spots = ns.CalibText()
  local text = status .. "\n\n-- Your spots:\n" .. (spots or "-- (none yet: turn on Locate, stand still and Alt-click where you are)")
  if not calibBox then
    local f = CreateFrame("Frame", "TopRamenMapCalibFrame", UIParent, "BackdropTemplate")
    UI.Skin(f, UI.C.bg, UI.C.trim, 2, 0.98)
    f:SetSize(620, 480)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    local title = UI.Text(f, "GameFontNormalLarge", UI.C.gold)
    title:SetPoint("TOPLEFT", 14, -12)
    title:SetText("You-are-here: what's lined up")
    local hint = UI.Text(f, "GameFontHighlightSmall", UI.C.muted)
    hint:SetPoint("TOPLEFT", 14, -34)
    hint:SetPoint("TOPRIGHT", -14, -34)
    hint:SetJustifyH("LEFT")
    hint:SetText("Which dungeon levels the arrow works on, and which still need spots. Your own spots are at the bottom.")
    local well = UI.Frame(f, UI.C.well or UI.C.bg, UI.C.trim, 1, 1)
    well:SetPoint("TOPLEFT", 12, -54)
    well:SetPoint("BOTTOMRIGHT", -12, 46)
    local scroll = CreateFrame("ScrollFrame", nil, well, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 8, -8)
    scroll:SetPoint("BOTTOMRIGHT", -28, 8)
    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetFontObject(ChatFontNormal)
    edit:SetWidth(540)
    edit:SetAutoFocus(false)
    edit:SetScript("OnEscapePressed", function() f:Hide() end)
    -- read-only: typing puts the text back
    edit:SetScript("OnTextChanged", function(self, user)
      if user and f.text then self:SetText(f.text); self:HighlightText() end
    end)
    edit:SetScript("OnMouseUp", function(self) self:HighlightText() end)
    scroll:SetScrollChild(edit)
    f.edit = edit
    local close = UI.Button(f, 100, 24, CLOSE or "Close", function() f:Hide() end)
    close:SetPoint("BOTTOMRIGHT", -12, 12)
    local sel = UI.Button(f, 100, 24, "Select all", function() f.edit:SetFocus(); f.edit:HighlightText() end)
    sel:SetPoint("RIGHT", close, "LEFT", -8, 0)
    tinsert(UISpecialFrames, "TopRamenMapCalibFrame")
    calibBox = f
  end
  calibBox.text = text
  calibBox.edit:SetText(text)
  calibBox:Show()
  calibBox:Raise()
  calibBox.edit:SetFocus()
  calibBox.edit:HighlightText()
end

local locTicker, warnedOther, warnedBlocked
local function OtherLocatorRunning()
  local other = _G.DungeonNavLocator
  return other and other.IsRunning and other.IsRunning()
end

function ns.UpdateLocator()
  local L = ns.Locator
  if not (L and db) then return end
  local want = db.locate and frame:IsShown() and InDungeon()
  if want and OtherLocatorRunning() then
    want = false
    if not warnedOther then
      warnedOther = true
      print(GOLD .. "Top Ramen Map|r: Dungeon Maps Navigation is showing your position already; close its map to use Locate here.")
    end
  end
  if want and not L.IsRunning() then
    L.Start()
    if locTicker then locTicker:Cancel() end
    locTicker = C_Timer.NewTicker(0.1, function()
      if L.Blocked() and not warnedBlocked then
        warnedBlocked = true
        print(GOLD .. "Top Ramen Map|r: the game is hiding your distance here, so Locate can't work in this place.")
      end
      if not L.IsRunning() and locTicker then locTicker:Cancel(); locTicker = nil end
      ns.Overview.UpdateYou()
    end)
  elseif not want and L.IsRunning() then
    L.Stop()
    if locTicker then locTicker:Cancel(); locTicker = nil end
    ns.Overview.UpdateYou()
  end
  if ns.Overview.locBtn then
    if db.locate then ns.Overview.locBtn:LockHighlight() else ns.Overview.locBtn:UnlockHighlight() end
  end
end

function ns.ToggleLocate()
  db.locate = not db.locate
  warnedOther, warnedBlocked = false, false
  ns.UpdateLocator()
  if db.locate and not InDungeon() then
    print(GOLD .. "Top Ramen Map|r: Locate is on; it runs while this window is open inside a dungeon.")
  end
end

frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
frame:RegisterEvent("ZONE_CHANGED")
frame:RegisterEvent("ZONE_CHANGED_INDOORS")
frame:RegisterEvent("ENCOUNTER_END")
frame:RegisterEvent("PLAYER_REGEN_ENABLED")
frame:RegisterEvent("ADDON_ACTION_BLOCKED")
frame:RegisterEvent("ADDON_ACTION_FORBIDDEN")
frame:SetScript("OnEvent", function(_, event, arg1, ...)
  if event == "ADDON_LOADED" then
    if arg1 ~= ADDON then return end
    TopRamenMapDB = TopRamenMapDB or {}
    db = TopRamenMapDB
    for k, v in pairs(defaults) do if db[k] == nil then db[k] = v end end
    if not db.v4 then -- 0.4: stacked layout
      db.stack, db.w, db.h, db.v3, db.v4 = true, defaults.w, defaults.h, true, true
    end
    if not db.v5 then -- 0.11: minimap off by default, window sized for the overview alone
      db.minimap, db.w, db.h, db.v5 = false, 760, 580, true
    end
    db.square = nil
    ApplyPosition()
    return
  end
  if not db then return end

  if event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
    if arg1 == ADDON then
      local fn = ...   -- (addon, function) arrive as arg1, ...
      print(GOLD .. "Top Ramen Map|r was blocked from: " .. tostring(fn) .. (InCombatLockdown() and " (in combat)" or ""))
    end
    return
  end
  if event == "PLAYER_REGEN_ENABLED" then
    local todo = pending
    pending = nil
    if todo == "attach" then if frame:IsShown() then Attach() end
    elseif todo == "detach" then if not frame:IsShown() then Detach() end
    elseif todo == "layout" then Layout() end
    return
  end

  if event == "ENCOUNTER_END" then
    local name, _, _, success = ...
    name, success = Plain(name), Plain(success)
    if success == 1 and type(name) == "string" then
      local key = ns.Overview.KeyByName(name)
      if key then ns.SetDead(key, true) end
    end
  elseif event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
    if InDungeon() then
      if db.autoOpen and not frame:IsShown() then autoOpened = true; frame:Show() end
      local name = CurrentDungeonName()
      Run(name)
      ns.Overview.SetDungeon(name)
    else
      if autoOpened and frame:IsShown() then frame:Hide() end
      ns.Overview.SetDungeon(nil)
    end
    UpdateTitle()
    ns.Overview.SetArea(GetSubZoneText())
    ns.UpdateLocator()
  else
    UpdateTitle()
    ns.Overview.SetArea(GetSubZoneText())
  end
end)

---------------------------------------------------------------------------
-- Slash command
---------------------------------------------------------------------------
SLASH_TOPRAMENMAP1 = "/trmap"
SLASH_TOPRAMENMAP2 = "/topramenmap"
SlashCmdList.TOPRAMENMAP = function(msg)
  msg = (msg or ""):lower():match("^%s*(.-)%s*$")
  if msg == "auto" then
    SetAuto(not db.autoOpen)
    print(GOLD .. "Top Ramen Map|r auto-open in dungeons: " .. (db.autoOpen and "on" or "off"))
  elseif msg == "reset" then
    db.point = { "CENTER", "CENTER", 0, 0 }
    if not db.minimap then db.w, db.h = 760, 580 elseif db.stack then db.w, db.h = 560, 880 else db.w, db.h = 1040, 600 end
    ApplyPosition()
  elseif msg == "newrun" then
    db.run = nil
    ns.Overview.Refresh()
    print(GOLD .. "Top Ramen Map|r boss kills cleared.")
  elseif msg == "stack" or msg == "side" then
    SetLayout(msg == "stack")
    print(GOLD .. "Top Ramen Map|r layout: " .. (db.stack and "stacked (minimap on top)" or "side by side"))
  elseif msg == "calib" then
    ns.ShowCalib()
  elseif msg == "uncalib" then
    local name = CurrentDungeonName()
    if db.calib and name and db.calib[name] then db.calib[name] = nil end
    print(GOLD .. "Top Ramen Map|r: forgot your own You-are-here spots for " .. tostring(name) .. " (the addon's built-in ones stay).")
    ns.Overview.UpdateYou()
  elseif msg == "areas" then
    ns.Overview.DumpLearned()
  elseif msg == "forget" then
    local name = CurrentDungeonName()
    if db.learned then db.learned[name] = nil end
    print(GOLD .. "Top Ramen Map|r: forgot the areas you placed in " .. tostring(name) .. ". /reload to redraw.")
  elseif msg == "help" then
    print(GOLD .. "Top Ramen Map|r: /trmap (open/close), /trmap auto, /trmap reset, /trmap stack | side (layout), /trmap newrun, /trmap areas (list placed areas), /trmap forget (this dungeon's placed areas), /trmap calib (copy your You-are-here spots; also the Spots button), /trmap uncalib (this dungeon's spots)")
  else
    frame:SetShown(not frame:IsShown())
  end
end
