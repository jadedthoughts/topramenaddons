-- Top Ramen Procs: the window (/trp)
-- It holds a secure button that runs /combatlog (an addon can't switch the combat log itself in Forever, but a
-- secure button can run the command for you when you click it). A window with a secure button can't be opened,
-- closed or moved during combat, so those wait for the fight to end.
local _, ns = ...
local UI = ns.UI
local C = UI.C
local HX = UI.HEX

local W, H = 720, 560

-- the steps for a good proc session, shown at the top of the window
local STEPS = {
  { "Click |cffe0b04aCombat log|r so it says on (chat says \"Combat being logged\").", "click Combat log" },
  { "Click |cffe0b04aStart recording|r.", "click Start" },
  { "Fight with the gear you want to measure. Swapping a piece between fights helps tell similar procs apart.", "fight" },
  { "Click |cffe0b04aStop|r when you're done.", "click Stop when done" },
  { "Click |cffe0b04aCombat log|r again so it says off.", "click Combat log (off)" },
  { "Type |cffe0b04a/reload|r (that saves the notes).", "type /reload" },
  { "In the Top Ramen launcher, open the |cffe0b04aProc Records|r tab, then |cffe0b04a/reload|r here to see the results.", "open Proc Records in the launcher" },
}
local DONE = "|TInterface\\RaidFrame\\ReadyCheck-Ready:14:14|t "
local ROW_H = 20
local frame
local Wd = {}
local rows = {}

local function tip(widget, title, text)
  widget:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine(title)
    GameTooltip:AddLine(type(text) == "function" and text() or text, 1, 1, 1, true)
    GameTooltip:Show()
  end)
  widget:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function row(i)
  local r = rows[i]
  if r then return r end
  r = CreateFrame("Frame", nil, Wd.child)
  r:SetHeight(ROW_H)
  r.bg = r:CreateTexture(nil, "BACKGROUND")
  r.bg:SetAllPoints()
  r.bg:SetColorTexture(C.row[1], C.row[2], C.row[3], i % 2 == 0 and 0.6 or 0)
  r.left = UI.Text(r, "GameFontHighlightSmall", C.text)
  r.left:SetPoint("LEFT", 10, 0)
  r.left:SetWordWrap(false)
  r.right = UI.Text(r, "GameFontHighlightSmall", C.muted)
  r.right:SetPoint("RIGHT", -10, 0)
  r.right:SetJustifyH("RIGHT")
  r.left:SetPoint("RIGHT", r.right, "LEFT", -10, 0)
  rows[i] = r
  return r
end

local MINI_W, MINI_H = 470, 40
local function mini() return TopRamenProcsDB and TopRamenProcsDB.mini end

function ns.Refresh()
  if not frame or not frame:IsShown() then return end
  local s = ns.Current()
  local rec = s ~= nil
  local log = ns.LogOn()
  Wd.toggle:SetText(rec and "Stop" or (mini() and "Start" or "Start recording"))
  if Wd.share then
    Wd.share:SetText("Share with guild: " .. (ns.Sharing() and (HX.green .. "On|r") or "Off"))
    Wd.collect:SetShown(ns.IsGuildMaster())
    Wd.collect:SetEnabled(not ns.Collecting())
  end
  local step = ns.NextStep()
  if mini() then
    if rec then
      local n, secs = ns.Totals(s)
      Wd.miniText:SetText(HX.green .. "Recording|r " .. n .. (n == 1 and " fight" or " fights") .. HX.dim .. " " .. ns.fmtTime(secs) .. "|r")
    else
      Wd.miniText:SetText(STEPS[step] and (HX.muted .. "Next:|r " .. STEPS[step][2]) or (HX.green .. "Results ready|r" .. HX.dim .. " (+ to see them)|r"))
    end
    Wd.logBtn.label:SetText(log == nil and "Combat log" or log and "Combat log: on" or "Combat log: off")
    if log then Wd.logBtn:LockHighlight() else Wd.logBtn:UnlockHighlight() end
    return
  end
  if rec then
    local n, secs = ns.Totals(s)
    Wd.status:SetText(HX.green .. "Recording.|r " .. n .. (n == 1 and " fight, " or " fights, ") .. ns.fmtTime(secs) .. " in combat since " .. date("%H:%M", s.start) .. ".")
  else
    Wd.status:SetText(HX.muted .. "Not recording.|r Press Start, then fight with the gear you want to measure.")
  end
  for i, fs in ipairs(Wd.steps) do
    local text = i .. ". " .. STEPS[i][1]
    if i < step then
      fs:SetText(DONE .. HX.muted .. text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") .. "|r")
    elseif i == step then
      fs:SetText(HX.gold .. "> |r" .. HX.text .. text .. "|r")
    else
      fs:SetText("   " .. HX.dim .. text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") .. "|r")
    end
  end
  if Wd.logBtn then
    Wd.logBtn.label:SetText(log == nil and "Combat log" or log and "Combat log: on" or "Combat log: off")
    if log then Wd.logBtn:LockHighlight() else Wd.logBtn:UnlockHighlight() end
  end

  -- what's worn now that can proc
  local n = 0
  local function add(left, right, color)
    n = n + 1
    local r = row(n)
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", 0, -(n - 1) * ROW_H)
    r:SetPoint("TOPRIGHT", 0, -(n - 1) * ROW_H)
    r.left:SetText(left or ""); r.right:SetText(right or "")
    local c = color or C.text
    r.left:SetTextColor(c[1], c[2], c[3])
    r:Show()
  end
  -- the launcher's results (Proc Records), newest first in the list
  local res = ns.Results()
  if res then
    add("Proc rates measured " .. date("%d %b %H:%M", res.at or 0) .. HX.dim .. "  (" .. (res.fights or 0) ..
      " fights, " .. ns.fmtTime(res.combatSecs or 0) .. " in combat)|r", nil, C.gold)
    if res.note then add(HX.dim .. "   " .. res.note .. "|r") end
    -- what you wore in your newest recording; the rest are on the launcher's Proc Records tab
    local others = {}
    for _, it in ipairs(res.items) do
      local name = it.name or ("item " .. tostring(it.id))
      if it.current or res.items[1].current == nil then
        add("   " .. name .. "  " .. (it.early and HX.dim or HX.text) .. (it.text or "") .. "|r",
          it.sim and (HX.dim .. "WoWSims " .. it.sim .. "|r") or nil)
      else
        others[#others + 1] = name
      end
    end
    if #others > 0 then
      add(HX.dim .. "   Also measured: " .. table.concat(others, ", ") .. " (see Proc Records in the launcher)|r")
    end
    if #res.items == 0 and not res.note then add(HX.dim .. "   No proc items in the analyzed fights.|r") end
    add(" ")
  end
  -- the guild master: what's been collected
  if ns.IsGuildMaster and ns.IsGuildMaster() then
    local g, names, newest = ns.GuildData(), {}, 0
    for name, e in pairs(g or {}) do
      if not e.empty then names[#names + 1] = name end
      newest = math.max(newest, e.at or 0)
    end
    table.sort(names)
    add("Guild proc data" .. HX.dim .. (ns.Collecting() and "  (listening for answers...)" or "") .. "|r", nil, C.gold)
    if #names == 0 then
      add(HX.dim .. "   None collected yet. Members turn on Share with guild; then click Collect from guild.|r")
    else
      add("   " .. #names .. (#names == 1 and " member: " or " members: ") .. table.concat(names, ", "),
        HX.dim .. "last " .. date("%d %b %H:%M", newest) .. "|r")
      add(HX.dim .. "   /reload, then open Proc Records in the Top Ramen launcher to see them pooled.|r")
    end
    add(" ")
  end
  add("Your gear with an effect that can proc", nil, C.gold)
  local items = ns.WornNow()
  local any = false
  for _, slot in ipairs({ 16, 17, 18, 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 }) do
    local it = items[slot]
    if it and it.fx then
      any = true
      add("   " .. (it.n or ("item " .. it.id)) .. HX.dim .. "  " .. it.fx .. "|r", it.spd and string.format("speed %.2f", it.spd) or nil)
    end
  end
  if not any then add(HX.dim .. "   None right now. Put on an item with \"Chance on hit\" (or a when-struck effect) to measure it.|r") end
  add(" ")
  add("Recordings", nil, C.gold)
  local list = ns.Sessions()
  if #list == 0 then add(HX.dim .. "   None yet.|r") end
  for i = #list, math.max(1, #list - 14), -1 do
    local x = list[i]
    local f, secs = ns.Totals(x)
    local fx = 0
    for _, g in ipairs(x.gear) do for _, it in pairs(g.items) do if it.fx then fx = fx + 1 end end end
    local when = date("%d %b %H:%M", x.start) .. (x.stop and (" to " .. date("%H:%M", x.stop)) or (HX.green .. " (recording)|r"))
    add("   " .. when .. HX.dim .. "  " .. (x.player or "?") .. ", " .. #x.gear .. (#x.gear == 1 and " gear set" or " gear sets") .. "|r",
      f .. (f == 1 and " fight, " or " fights, ") .. ns.fmtTime(secs))
  end
  for i = n + 1, #rows do rows[i]:Hide() end
  Wd.child:SetHeight(math.max(1, n * ROW_H))
  Wd.child:SetWidth(Wd.scroll:GetWidth())
end

local function build()
  frame = UI.Window("TopRamenProcsWindow")
  frame:SetSize(W, H)
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("HIGH")
  frame:SetMovable(true); frame:SetResizable(true); frame:EnableMouse(true)
  if frame.SetResizeBounds then frame:SetResizeBounds(560, 480, 1400, 1000)
  elseif frame.SetMinResize then frame:SetMinResize(560, 340) end
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", function(self) if not InCombatLockdown() then self:StartMoving() end end)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  frame:SetClampedToScreen(true)
  -- (not in UISpecialFrames: Escape would try to close it during combat, which the secure button doesn't allow)

  local head = UI.Header(frame, "Procs")
  head.close:SetScript("OnClick", function() ns.HideWindow() end)
  Wd.clear = UI.Button(head, 70, 24, "Clear")
  Wd.clear:SetPoint("RIGHT", head.close, "LEFT", -10, 0)
  Wd.clear:SetScript("OnClick", function(self)
    if self.armed then
      self.armed = false; self:SetText("Clear")
      ns.Clear(); ns.say("recordings cleared."); ns.Refresh()
    else
      self.armed = true; self:SetText("Sure?")
      C_Timer.After(3, function() if self.armed then self.armed = false; self:SetText("Clear") end end)
    end
  end)
  tip(Wd.clear, "Clear", "Forget all recordings (the combat log file itself isn't touched). Click twice.")
  Wd.toggle = UI.Button(frame, 130, 24, "Start recording", function()
    if ns.Recording() then ns.Stop() else ns.Start() end
    ns.Refresh()
  end)
  Wd.toggle:SetFrameLevel(head:GetFrameLevel() + 5)
  tip(Wd.toggle, "Recording", "Start notes your gear and fights; Stop ends the recording. Turn the combat log on with the Combat log button too: the procs are counted from that file.")

  -- the Combat log button: a secure button that runs /combatlog, in the Top Ramen look
  local lb = CreateFrame("Button", "TopRamenProcsLogButton", frame, "SecureActionButtonTemplate,BackdropTemplate")
  lb:SetSize(130, 24)
  lb:SetFrameLevel(head:GetFrameLevel() + 5)
  -- one click = one /combatlog: listen to the press OR the release, whichever the game's "cast on key down"
  -- setting uses (registering both made Forever run it twice, switching the log on and straight off again)
  local function registerClicks()
    local down = C_CVar and C_CVar.GetCVarBool and C_CVar.GetCVarBool("ActionButtonUseKeyDown")
    if down == nil and GetCVarBool then down = GetCVarBool("ActionButtonUseKeyDown") end
    lb:RegisterForClicks(down and "AnyDown" or "AnyUp")
  end
  registerClicks()
  lb:RegisterEvent("CVAR_UPDATE")
  lb:SetScript("OnEvent", function() if not InCombatLockdown() then registerClicks() end end)
  lb:SetAttribute("type", "macro")
  lb:SetAttribute("macrotext", "/combatlog")
  UI.Skin(lb, C.button, C.trim, 1)
  lb.label = UI.Text(lb, "GameFontHighlight", C.text)
  lb.label:SetPoint("CENTER")
  local function paint(self)
    local on = self.selected
    self:SetBackdropBorderColor((on or self.hover) and C.gold[1] or C.trim[1], (on or self.hover) and C.gold[2] or C.trim[2], (on or self.hover) and C.gold[3] or C.trim[3], 1)
    local c = on and C.green or C.text
    self.label:SetTextColor(c[1], c[2], c[3])
  end
  lb.LockHighlight = function(self) self.selected = true; paint(self) end
  lb.UnlockHighlight = function(self) self.selected = false; paint(self) end
  lb:HookScript("OnEnter", function(self)
    self.hover = true; paint(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Combat log")
    GameTooltip:AddLine("Turns the game's combat log file on or off (the same as typing /combatlog). Turn it on when you press Start and off after Stop: the procs are counted from it.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  lb:HookScript("OnLeave", function(self) self.hover = false; paint(self); GameTooltip:Hide() end)
  lb:SetScript("PostClick", function() ns.ClickedLog() end)
  Wd.logBtn = lb

  -- minimize to the bar
  Wd.minBtn = UI.Button(head, 26, 24, "-", function() ns.SetMini(true) end)
  Wd.minBtn:SetPoint("RIGHT", Wd.clear, "LEFT", -6, 0)
  tip(Wd.minBtn, "Minimize", "Shrink to a small bar with just Combat log and Start/Stop.")
  Wd.head = head

  -- everything below the header lives in one frame, hidden in the bar
  local body = CreateFrame("Frame", nil, frame)
  body:SetAllPoints()
  Wd.body = body
  local frameParent = frame
  frame = body -- (the widgets below are made on the body)

  Wd.status = UI.Text(frame, "GameFontHighlight", C.text)
  Wd.status:SetPoint("TOPLEFT", 14, -(UI.HEAD_H + 12))
  local howTitle = UI.Text(frame, "GameFontNormal", C.gold)
  howTitle:SetPoint("TOPLEFT", Wd.status, "BOTTOMLEFT", 0, -10)
  howTitle:SetText("How to record a proc session")
  Wd.steps = {}
  local prev = howTitle
  for i = 1, #STEPS do
    local fs = UI.Text(frame, "GameFontHighlight", C.text)
    fs:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, i == 1 and -6 or -4)
    fs:SetPoint("RIGHT", frame, "RIGHT", -14, 0)
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(true) -- a long step wraps onto a second line in a narrow window
    Wd.steps[i] = fs
    prev = fs
  end
  local why = UI.Text(frame, "GameFontHighlightSmall", C.muted)
  why:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -8)
  why:SetPoint("RIGHT", frame, "RIGHT", -14, 0)
  why:SetJustifyH("LEFT")
  why:SetText("WoW Forever doesn't let addons read the combat log, so the procs are counted outside the game from the combat log file and these notes. After a game restart the combat log is off again.")

  -- the list starts under the text above it, however many lines the steps wrap onto
  local well = UI.Panel(frame, C.well)
  well:SetPoint("TOP", why, "BOTTOM", 0, -10)
  well:SetPoint("LEFT", frame, "LEFT", 10, 0)
  well:SetPoint("BOTTOMRIGHT", -10, 34)
  Wd.scroll = CreateFrame("ScrollFrame", "TopRamenProcsScroll", frame, "UIPanelScrollFrameTemplate")
  Wd.scroll:SetPoint("TOPLEFT", well, "TOPLEFT", 2, -4)
  Wd.scroll:SetPoint("BOTTOMRIGHT", -32, 36)
  Wd.child = CreateFrame("Frame", nil, Wd.scroll)
  Wd.child:SetSize(1, 1)
  Wd.scroll:SetScrollChild(Wd.child)

  local foot = UI.Text(frame, "GameFontHighlightSmall", C.muted)
  foot:SetPoint("BOTTOMLEFT", 14, 12)
  foot:SetText("/trp help for commands")

  -- guild: every member can opt in to sharing; the guild master collects
  Wd.share = UI.Button(frame, 170, 22, "Share with guild: Off", function()
    ns.SetSharing(not ns.Sharing()); ns.Refresh()
  end)
  Wd.share:SetPoint("BOTTOMRIGHT", -30, 7)
  tip(Wd.share, "Share with guild", "Lets your guild master collect your measured proc counts (for each item: hits, procs and time worn; nothing else) to help Top Ramen Gear's scoring. Only answers your guild's guild master, and never from inside an instance or during combat.")
  Wd.collect = UI.Button(frame, 140, 22, "Collect from guild", function() ns.Collect() end)
  Wd.collect:SetPoint("RIGHT", Wd.share, "LEFT", -8, 0)
  tip(Wd.collect, "Collect from guild", "Guild master only: asks every online member who shares for their proc counts. Works outside instances and out of combat. Then /reload and open Proc Records in the Top Ramen launcher.")

  frame = frameParent
  Wd.grip = UI.Grip(frame, function() if not InCombatLockdown() then ns.Refresh() end end)
  frame:SetScript("OnSizeChanged", function() ns.Refresh() end)

  -- the bar: bowl icon, status, Combat log, Start/Stop, expand, close
  local bar = CreateFrame("Frame", nil, frame)
  bar:SetAllPoints()
  Wd.bar = bar
  local icon = bar:CreateTexture(nil, "ARTWORK")
  icon:SetTexture(UI.MEDIA .. "trIcon")
  icon:SetSize(26, 26)
  icon:SetPoint("LEFT", 8, 0)
  local name = UI.Text(bar, "GameFontNormal", C.gold)
  name:SetPoint("LEFT", icon, "RIGHT", 6, 0)
  name:SetText("Procs")
  Wd.miniText = UI.Text(bar, "GameFontHighlightSmall", C.muted)
  Wd.miniText:SetPoint("LEFT", name, "RIGHT", 8, 0)
  local close = CreateFrame("Button", nil, bar, "UIPanelCloseButton")
  close:SetPoint("RIGHT", -4, 0)
  close:SetScript("OnClick", function() ns.HideWindow() end)
  Wd.expand = UI.Button(bar, 26, 24, "+", function() ns.SetMini(false) end)
  Wd.expand:SetPoint("RIGHT", close, "LEFT", -2, 0)
  tip(Wd.expand, "Expand", "Back to the full window.")
  Wd.miniText:SetPoint("RIGHT", Wd.expand, "LEFT", -236, 0)
  Wd.miniText:SetWordWrap(false)
  frame:SetScript("OnShow", function() ns.Refresh() end)
  local acc = 0
  frame:SetScript("OnUpdate", function(_, dt)
    acc = acc + dt
    if acc > 1 then acc = 0; ns.Refresh() end
  end)
  ns.Layout()
  frame:Hide()
end

-- lay the window out full or as the bar (out of combat only: it moves the secure button and resizes the window)
function ns.Layout()
  if not frame or InCombatLockdown() then return end
  local d = TopRamenProcsDB or {}
  local lb, tg = Wd.logBtn, Wd.toggle
  -- keep the top-left corner where it is
  local left, top = frame:GetLeft(), frame:GetTop()
  if d.mini then
    if not Wd.wasMini then d.fullW, d.fullH = frame:GetWidth(), frame:GetHeight() end
    Wd.head:Hide(); Wd.body:Hide(); Wd.grip:Hide(); Wd.bar:Show()
    if frame.SetResizeBounds then frame:SetResizeBounds(MINI_W, MINI_H, MINI_W, MINI_H) end
    frame:SetSize(MINI_W, MINI_H)
    lb:SetSize(116, 24); tg:SetSize(70, 24)
    tg:ClearAllPoints(); tg:SetPoint("RIGHT", Wd.expand, "LEFT", -6, 0)
    lb:ClearAllPoints(); lb:SetPoint("RIGHT", tg, "LEFT", -6, 0)
  else
    Wd.bar:Hide(); Wd.head:Show(); Wd.body:Show(); Wd.grip:Show()
    if frame.SetResizeBounds then frame:SetResizeBounds(560, 480, 1400, 1000) end
    frame:SetSize(math.max(tonumber(d.fullW) or W, 560), math.max(tonumber(d.fullH) or H, 480))
    lb:SetSize(130, 24); tg:SetSize(130, 24)
    tg:ClearAllPoints(); tg:SetPoint("RIGHT", Wd.minBtn, "LEFT", -6, 0)
    lb:ClearAllPoints(); lb:SetPoint("RIGHT", tg, "LEFT", -6, 0)
  end
  Wd.wasMini = d.mini
  if left and top then
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
  end
  ns.Refresh()
end

-- open / close, held back until after combat (the secure button makes the window's showing and hiding protected)
local pending
local function apply(show)
  if InCombatLockdown() then
    pending = show
    ns.say("the window " .. (show and "opens" or "closes") .. " when this fight ends.")
    return
  end
  if not frame then build() end
  if show then frame:Show() else frame:Hide() end
end
function ns.ToggleWindow() apply(not (frame and frame:IsShown())) end
function ns.HideWindow() apply(false) end
local pendingMini
function ns.SetMini(on)
  if not TopRamenProcsDB then return end
  if InCombatLockdown() then
    pendingMini = on
    ns.say("the window " .. (on and "shrinks to the bar" or "expands") .. " when this fight ends.")
    return
  end
  TopRamenProcsDB.mini = on and true or nil
  ns.Layout()
end

-- build it at login, out of combat (a secure button can't be made during a fight)
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:SetScript("OnEvent", function(_, event)
  if InCombatLockdown() then return end
  if not frame then build() end
  if event == "PLAYER_REGEN_ENABLED" and pendingMini ~= nil then
    local on = pendingMini; pendingMini = nil
    ns.SetMini(on)
  end
  if event == "PLAYER_REGEN_ENABLED" and pending ~= nil then
    local show = pending; pending = nil
    if show then frame:Show() else frame:Hide() end
  end
end)
