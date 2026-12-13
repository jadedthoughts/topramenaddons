-- Top Ramen Procs: the proc recorder (/trp opens the window)
-- WoW Forever (like Midnight) doesn't let addons read the combat log, so this addon never listens to it.
-- Instead it switches on the game's own combat log file (the same as typing /combatlog), and writes down
-- what that file can't tell: which gear you wore and when (with each item's effect text and printed weapon
-- speed), when each fight started and ended, and your spellbook (so your own abilities aren't taken for
-- procs). tools/procs_report.py in the Top Ramen repository then reads Logs\WoWCombatLog.txt together with
-- this addon's saved data (WTF\Account\<account>\SavedVariables\TopRamenProcs.lua) and works out how often
-- each item really procs. Saved account-wide in TopRamenProcsDB.
local _, ns = ...

local GOLD, GREY, GREEN, RED = "|cffe0b04a", "|cff9d9d9d", "|cff4ade80", "|cffff6060"
local MAX_FIGHTS, MAX_SESSIONS = 3000, 60

local function say(msg) print(GOLD .. "Top Ramen Procs:|r " .. msg) end
ns.say = say

---------------------------------------------------------------------------
-- saved data
--   rec = true while recording; ver = 3
--   sessions = { { start, stop, player = name, guid, class, level, realm, tz = seconds east of UTC,
--                  logWasOn = the combat log was already on when we started,
--                  fights = { { t0, t1 }, ... },          -- time() at combat start / end
--                  gear = { { t = time(), items = { [slot] = { id, n, fx, spd } } }, ... },
--                  spells = { name = true, ... } } }      -- your spellbook at the start
---------------------------------------------------------------------------
local D
local function db()
  if D then return D end
  if not ns.ready then return nil end
  TopRamenProcsDB = TopRamenProcsDB or {}
  D = TopRamenProcsDB
  if (D.ver or 1) < 3 then
    -- 0.1 / 0.2 counted from the combat log, which Forever doesn't allow: their numbers can't be trusted
    for k in pairs(D) do D[k] = nil end
    D.ver = 3
  end
  D.sessions = D.sessions or {}
  return D
end
local function current() local d = db(); return d and d.rec and d.sessions[#d.sessions] or nil end
ns.Current = current
function ns.Sessions() local d = db(); return d and d.sessions or {} end
function ns.Recording() return current() ~= nil end

---------------------------------------------------------------------------
-- the game's combat log file
---------------------------------------------------------------------------
-- whether the combat log is on: from the game's own chat message when /combatlog runs, else from the clicks on
-- the Combat log button. Never from LoggingCombat(): Forever answers it unreliably (0.4.1's window asked it every
-- second and its on/off label kept flipping), and an addon can't switch the log with it anyway.
local logState, lastMsg = nil, 0
local function logOn() return logState end
local function plain(s) return (s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("%%s", "") end
local ON_TEXT = plain(COMBATLOGENABLED or "Combat being logged")
local OFF_TEXT = plain(COMBATLOGDISABLED or "Combat logging disabled")
function ns.NoteSystemMessage(msg)
  msg = plain(msg)
  if msg:find("Combat being logged", 1, true) or (ON_TEXT ~= "" and msg:find(ON_TEXT:sub(1, 18), 1, true)) then logState = true; lastMsg = GetTime()
  elseif msg:find("logging disabled", 1, true) or (OFF_TEXT ~= "" and msg:find(OFF_TEXT:sub(1, 18), 1, true)) then logState = false; lastMsg = GetTime() end
end
-- the Combat log button was clicked: if the game's message didn't come through (it can be hidden in instances),
-- assume the click switched it
function ns.ClickedLog()
  local clicked, guess = GetTime(), not logState
  C_Timer.After(0.6, function()
    if lastMsg < clicked then logState = guess end
    if ns.Refresh then ns.Refresh() end
  end)
end
ns.LogOn = logOn

---------------------------------------------------------------------------
-- your gear: item, effect text, printed weapon speed
---------------------------------------------------------------------------
local SLOTS = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18 }
local scan
local function tooltipLines(slot)
  local out = {}
  if C_TooltipInfo and C_TooltipInfo.GetInventoryItem then
    local ok, d = pcall(C_TooltipInfo.GetInventoryItem, "player", slot)
    if ok and d and d.lines then
      for _, l in ipairs(d.lines) do
        -- right-hand text too: a weapon's "Speed 3.30" sits on the right of its damage line
        for _, t in ipairs({ l.leftText, l.rightText }) do
          if type(t) == "string" and not (issecretvalue and issecretvalue(t)) then out[#out + 1] = t end
        end
      end
    end
  end
  if #out == 0 then
    if not scan then scan = CreateFrame("GameTooltip", "TopRamenProcsScanTip", nil, "GameTooltipTemplate") end
    scan:SetOwner(UIParent, "ANCHOR_NONE")
    scan:ClearLines()
    pcall(scan.SetInventoryItem, scan, "player", slot)
    for i = 1, scan:NumLines() do
      for _, side in ipairs({ "Left", "Right" }) do
        local fs = _G["TopRamenProcsScanTipText" .. side .. i]
        local t = fs and fs:IsShown() ~= false and fs:GetText()
        if type(t) == "string" and not (issecretvalue and issecretvalue(t)) then out[#out + 1] = t end
      end
    end
    scan:Hide()
  end
  return out
end
-- effect lines that can proc ("Chance on hit: ...", "Equip: 2% chance on melee hit ...", "... when struck ..."),
-- the weapon's printed speed, and whether the text was still loading
local function readItem(slot)
  local lines = tooltipLines(slot)
  local fx, spd, pending = {}, nil, #lines < 2
  for _, line in ipairs(lines) do
    local l = line:lower()
    if l:find("retrieving") then pending = true end
    spd = spd or tonumber(l:match("^speed (%d+%.?%d*)$") or l:match("%s+speed (%d+%.?%d*)$"))
    if not l:match("^%(%d%) set:") then
      local body = l:match("^chance on hit: (.*)$")
      if body then fx[#fx + 1] = body
      else
        body = l:match("^equip: (.*)$")
        if body and not body:find("^improves") and (body:find("chance on") or body:find("on hit") or body:find("when struck")) then
          fx[#fx + 1] = body
        end
      end
    end
  end
  return (#fx > 0) and table.concat(fx, " / ") or nil, spd, pending
end

local function snapshotGear()
  local items, pending = {}, false
  for _, slot in ipairs(SLOTS) do
    local link = GetInventoryItemLink and GetInventoryItemLink("player", slot)
    local id = link and tonumber(link:match("item:(%d+)"))
    if id then
      local fx, spd, p = readItem(slot)
      if p then pending = true end
      local name = (C_Item and C_Item.GetItemInfo and C_Item.GetItemInfo(link)) or link:match("%[(.-)%]")
      items[slot] = { id = id, n = name, fx = fx, spd = (slot >= 16) and spd or nil }
    end
  end
  return items, pending
end
-- what's worn now, for the window (read again only when your gear changes)
local wornCache
function ns.WornNow()
  if not wornCache then
    local items, pending = snapshotGear()
    if pending then return items end -- text still loading: don't keep it
    wornCache = items
  end
  return wornCache
end

local function sameGear(a, b)
  for _, slot in ipairs(SLOTS) do
    local x, y = a and a[slot], b and b[slot]
    if (x and x.id) ~= (y and y.id) or (x and x.fx) ~= (y and y.fx) or (x and x.spd) ~= (y and y.spd) then return false end
  end
  return true
end

local gearRetry = false
local function noteGear()
  local s = current()
  if not s then return end
  local items, pending = snapshotGear()
  local last = s.gear[#s.gear]
  if not (last and sameGear(last.items, items)) then
    s.gear[#s.gear + 1] = { t = time(), items = items }
  end
  -- an item's text can still be loading: look again shortly
  if pending and not gearRetry and C_Timer then
    gearRetry = true
    C_Timer.After(3, function() gearRetry = false; noteGear() end)
  end
end

---------------------------------------------------------------------------
-- your spellbook (your own abilities are never procs)
---------------------------------------------------------------------------
local function spellbook()
  local out = {}
  local function add(n) if type(n) == "string" and n ~= "" then out[n] = true end end
  if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines and C_SpellBook.GetSpellBookItemInfo then
    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
    for i = 1, (C_SpellBook.GetNumSpellBookSkillLines() or 0) do
      local line = C_SpellBook.GetSpellBookSkillLineInfo(i)
      if line then
        for j = line.itemIndexOffset + 1, line.itemIndexOffset + line.numSpellBookItems do
          local ok, info = pcall(C_SpellBook.GetSpellBookItemInfo, j, bank)
          if ok and info then add(info.name) end
        end
      end
    end
  elseif GetNumSpellTabs and GetSpellBookItemName then
    for i = 1, GetNumSpellTabs() do
      local _, _, offset, num = GetSpellTabInfo(i)
      for j = offset + 1, offset + num do add((GetSpellBookItemName(j, BOOKTYPE_SPELL or "spell"))) end
    end
  end
  return out
end

---------------------------------------------------------------------------
-- recording
---------------------------------------------------------------------------
local fightStart
local function tzOffset()
  local now = time()
  local u = date("!*t", now)
  u.isdst = false
  local l = date("*t", now)
  return time(l) - time(u) -- seconds east of UTC (the combat log's timestamps are local time)
end

function ns.Start()
  local d = db()
  if not d or d.rec then return end
  local wasOn = logOn()
  local _, class = UnitClass("player")
  local s = {
    start = time(), player = UnitName and UnitName("player"), guid = UnitGUID and UnitGUID("player"),
    realm = GetRealmName and GetRealmName(), class = class, level = UnitLevel and UnitLevel("player"),
    tz = tzOffset(), logWasOn = wasOn, fights = {}, gear = {}, spells = spellbook(),
  }
  if type(s.guid) ~= "string" or (issecretvalue and issecretvalue(s.guid)) then s.guid = nil end
  d.sessions[#d.sessions + 1] = s
  while #d.sessions > MAX_SESSIONS do table.remove(d.sessions, 1) end
  d.rec = true
  d.after = nil
  noteGear()
  if UnitAffectingCombat and UnitAffectingCombat("player") then fightStart = time() end
  say(GREEN .. "recording.|r Your gear and fights are being noted.")
  if logOn() ~= true then
    say("Now turn the combat log on: the " .. GOLD .. "Combat log|r button in /trp (or type /combatlog). The procs are counted from that file.")
  end
end

local function endFight()
  local s = current()
  if s and fightStart then
    s.fights[#s.fights + 1] = { fightStart, time() }
    while #s.fights > MAX_FIGHTS do table.remove(s.fights, 1) end
  end
  fightStart = nil
end

function ns.Stop()
  local s = current()
  if not s then return end
  endFight()
  s.stop = time()
  db().rec = false
  db().after = "stopped" -- for the steps: turn the log off, /reload, analyze
  say("stopped. " .. #s.fights .. " fights recorded." .. (logOn() ~= false and (" Turn the combat log off with the " .. GOLD .. "Combat log|r button (or /combatlog),") or "")
    .. " then /reload (or log out) so the game saves the notes, and open Proc Records in the Top Ramen launcher.")
end

function ns.Clear()
  local d = db()
  if d.rec then ns.Stop() end
  wipe(d.sessions)
  d.after = nil
end

-- the step you're on (the window's numbered steps):
-- 1 Combat log on, 2 Start, 3 fight, 4 Stop, 5 Combat log off, 6 /reload, 7 analyze in the launcher,
-- 8 all done (the launcher's results are newer than the last recording)
function ns.Results()
  local r = TopRamenProcsResults
  return type(r) == "table" and type(r.items) == "table" and r or nil
end

function ns.NextStep()
  local d = db()
  if not d then return 1 end
  local s = current()
  if s then
    local n = ns.Totals(s)
    return n == 0 and 3 or 4
  end
  if d.after == "reloaded" then
    local r, last = ns.Results(), 0
    for _, x in ipairs(d.sessions or {}) do last = math.max(last, x.stop or x.start or 0) end
    return (r and (r.at or 0) > last) and 8 or 7
  end
  if d.after == "stopped" then return logOn() == false and 6 or 5 end
  return logOn() == true and 2 or 1
end

-- totals for the window
function ns.Totals(s)
  local secs, n = 0, 0
  for _, f in ipairs(s.fights) do
    if f[2] and f[2] >= f[1] then secs = secs + (f[2] - f[1]); n = n + 1 end
  end
  if s == current() and fightStart then secs = secs + (time() - fightStart) end
  return n, secs
end

function ns.fmtTime(s)
  s = math.floor(s or 0)
  if s >= 3600 then return string.format("%dh %02dm", s / 3600, (s % 3600) / 60) end
  if s >= 60 then return string.format("%dm %02ds", s / 60, s % 60) end
  return s .. "s"
end

---------------------------------------------------------------------------
-- commands
---------------------------------------------------------------------------
function ns.Command(arg)
  arg = (arg or ""):lower()
  if not db() then return end
  if arg == "" then
    if ns.ToggleWindow then ns.ToggleWindow() end
  elseif arg == "start" or arg == "on" then
    if ns.Recording() then say("already recording.") else ns.Start() end
  elseif arg == "stop" or arg == "off" then
    if ns.Recording() then ns.Stop() else say("not recording.") end
  elseif arg == "status" then
    local s = current()
    say((s and (GREEN .. "recording|r") or "not recording") .. "; combat log " .. (logOn() and (GREEN .. "on|r") or "off") .. ".")
    if s then local n, secs = ns.Totals(s); say(n .. " fights, " .. ns.fmtTime(secs) .. " in combat so far.") end
  elseif arg == "help" or arg == "?" then
    say("/trp opens the window. /trp start and /trp stop record (they switch the game's combat log on and off).")
    say("After stopping, /reload or log out so the notes are saved, then open Proc Records in the Top Ramen launcher. /trp status shows where you are.")
    say("/trp share on (or off) lets your guild master collect your measured proc counts. Guild masters: /trp collect.")
  elseif arg == "share on" or arg == "share" then
    ns.SetSharing(true)
  elseif arg == "share off" then
    ns.SetSharing(false)
  elseif arg == "collect" then
    ns.Collect()
  else
    say("unknown command. /trp help lists them.")
  end
  if ns.Refresh then ns.Refresh() end
end

SLASH_TOPRAMENPROCS1 = "/trp"
SLASH_TOPRAMENPROCS2 = "/trprocs"
SLASH_TOPRAMENPROCS3 = "/topramenprocs"
SlashCmdList.TOPRAMENPROCS = function(msg) ns.Command((msg or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

---------------------------------------------------------------------------
-- events: only ones Forever allows (no combat log)
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_LOGOUT")
ev:RegisterEvent("PLAYER_REGEN_DISABLED")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
ev:RegisterEvent("CHAT_MSG_SYSTEM")
ev:SetScript("OnEvent", function(_, event, msg)
  if event == "CHAT_MSG_SYSTEM" then
    if type(msg) == "string" and not (issecretvalue and issecretvalue(msg)) then ns.NoteSystemMessage(msg) end
    if ns.Refresh then ns.Refresh() end
    return
  end
  if event == "PLAYER_LOGIN" then
    ns.ready = true
    -- stopped before this /reload or login: the notes are saved now
    if TopRamenProcsDB and TopRamenProcsDB.after == "stopped" then TopRamenProcsDB.after = "reloaded" end
    -- /combatlog prints its "Combat being logged" / "Combat logging disabled" line straight into the chat window
    -- (not as a chat event), so watch what the chat windows show (a post-hook: it changes nothing)
    local hooked = {}
    local function watch(cf)
      if cf and cf.AddMessage and not hooked[cf] then
        hooked[cf] = true
        hooksecurefunc(cf, "AddMessage", function(_, text)
          if type(text) == "string" and not (issecretvalue and issecretvalue(text)) and text:find("ombat") then
            local before = logState
            ns.NoteSystemMessage(text)
            if logState ~= before and ns.Refresh then ns.Refresh() end
          end
        end)
      end
    end
    watch(DEFAULT_CHAT_FRAME)
    for i = 1, (NUM_CHAT_WINDOWS or 10) do watch(_G["ChatFrame" .. i]) end
    local d = db()
    if d.rec and current() then
      noteGear()
      say("still recording (/trp stop when you're done). After a logout, turn the combat log on again with the Combat log button.")
    end
    if UnitAffectingCombat and UnitAffectingCombat("player") then fightStart = time() end
  elseif event == "PLAYER_LOGOUT" then
    endFight()
  elseif event == "PLAYER_REGEN_DISABLED" then
    fightStart = time()
  elseif event == "PLAYER_REGEN_ENABLED" then
    endFight()
    noteGear() -- catch anything changed during the fight whose text was loading
  elseif event == "PLAYER_EQUIPMENT_CHANGED" then
    wornCache = nil
    noteGear()
  end
  if ns.Refresh then ns.Refresh() end
end)
