-- Top Ramen Explorer: collect guildmates' confirmed spots (the same way Top Ramen Crafting collects
-- recipes). The Guild Master clicks Collect guild spots; every online guildmate running this
-- version answers by itself, over the guild's hidden addon channel, with the spots they've
-- discovered - unless they untick "Share my spots with the guild".
--   Q              the Guild Master asks for everyone's spots
--   A|n            "I'm sending n spots"  (A|- = sharing is turned off)
--   H|id|n         my spots are coming in n pieces
--   D|id|i|piece   piece i
-- The spots travel as "TRE1;<sent at>;Zone~Area~x~y;Zone~Area~x~y;..."
-- db.guildSpots[Name] = { at = <time>, spots = { [zone] = { [area] = { x, y } } } }
local _, ns = ...

local PREFIX = "TRExplore"
local PIECE = 230 -- addon messages are at most 255 bytes
local COLLECT_SECONDS = 90 -- how long guildmates get to answer
if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX) end

local function say(msg) ns.Print(msg) end
local function db() return ns.db end

local function shortName(sender)
  if Ambiguate then return Ambiguate(sender or "", "short") end
  return (sender or ""):gsub("%-.*$", "")
end
local function clean(s)
  s = tostring(s or "")
  s = s:gsub("[|~;\r\n\t]", " ")
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end
local function myName() return clean(shortName(UnitName and UnitName("player") or "?")) end

---------------------------------------------------------------------------
-- sending, one piece at a time (the game throttles addon messages)
---------------------------------------------------------------------------
local outbox, sending, nextId = {}, false, 0
local function sendNext()
  local m = table.remove(outbox, 1)
  if not m then sending = false; return end
  local ok, res = pcall(C_ChatInfo.SendAddonMessage, PREFIX, m.text, "GUILD")
  -- newer clients answer with a result code (0 = sent); older ones with nothing or true
  local failed = not ok or res == false or (type(res) == "number" and res ~= 0)
  if failed then
    m.tries = (m.tries or 0) + 1
    if m.tries <= 8 then table.insert(outbox, 1, m) end
    C_Timer.After(1.5, sendNext) -- throttled: wait and try again
  else
    C_Timer.After(0.25, sendNext)
  end
end
local function queue(text)
  outbox[#outbox + 1] = { text = text }
  if not sending and C_Timer and C_ChatInfo and C_ChatInfo.SendAddonMessage then
    sending = true
    C_Timer.After(0.1, sendNext)
  end
end

---------------------------------------------------------------------------
-- my spots as one string, and back
---------------------------------------------------------------------------
local function packSpots(found)
  local parts, n = { "TRE1", tostring(time and time() or 0) }, 0
  for zone, areas in pairs(found or {}) do
    for area, p in pairs(areas) do
      if type(p) == "table" and p[1] and p[2] then
        parts[#parts + 1] = ("%s~%s~%.1f~%.1f"):format(clean(zone), clean(area), p[1], p[2])
        n = n + 1
      end
    end
  end
  return table.concat(parts, ";"), n
end

local function unpackSpots(text)
  local f = {}
  for part in (text or ""):gmatch("[^;]+") do f[#f + 1] = part end
  if f[1] ~= "TRE1" then return nil end
  local spots, n = {}, 0
  for i = 3, #f do
    local zone, area, x, y = f[i]:match("^(.-)~(.-)~([%d%.]+)~([%d%.]+)$")
    x, y = tonumber(x), tonumber(y)
    if zone and zone ~= "" and area ~= "" and x and y then
      spots[zone] = spots[zone] or {}
      spots[zone][area] = { x, y }
      n = n + 1
    end
  end
  return spots, n, tonumber(f[2]) or 0
end

local function countSpots(spots)
  local n = 0
  for _, areas in pairs(spots or {}) do for _ in pairs(areas) do n = n + 1 end end
  return n
end

---------------------------------------------------------------------------
-- who may collect: only the Guild Master (guild rank 0). Every guildmate's addon checks the
-- asker's rank in its own guild roster, so it can't be faked.
---------------------------------------------------------------------------
local function rankOf(who)
  if not (GetNumGuildMembers and GetGuildRosterInfo) then return nil end
  for i = 1, (GetNumGuildMembers() or 0) do
    local ok, name, _, rankIndex = pcall(GetGuildRosterInfo, i)
    if ok and name and clean(shortName(name)):lower() == who:lower() then return rankIndex end
  end
  return nil
end
local function mayCollect(who) return rankOf(who) == 0 end
function ns.CanCollect()
  if not (IsInGuild and IsInGuild()) then return false end
  if IsGuildLeader and IsGuildLeader() then return true end
  return mayCollect(myName())
end
local function loadRoster()
  if C_GuildInfo and C_GuildInfo.GuildRoster then pcall(C_GuildInfo.GuildRoster)
  elseif GuildRoster then pcall(GuildRoster) end
end

function ns.SharingGuild() return not (db() and db().shareGuild == false) end
function ns.SetSharingGuild(on)
  if db() then db().shareGuild = on and true or false end
end

---------------------------------------------------------------------------
-- answering the Guild Master
---------------------------------------------------------------------------
local lastAnswer = 0
local function answer()
  if time() - lastAnswer < 20 then return end
  lastAnswer = time()
  if not ns.SharingGuild() then queue("A|-"); return end -- so a silent guildmate isn't a mystery
  local text, n = packSpots(db().found)
  queue("A|" .. n)
  if n == 0 then return end
  nextId = nextId + 1
  local id = (time() % 100000) * 10 + nextId % 10
  local pieces = math.ceil(#text / PIECE)
  queue("H|" .. id .. "|" .. pieces)
  for i = 1, pieces do queue("D|" .. id .. "|" .. i .. "|" .. text:sub((i - 1) * PIECE + 1, i * PIECE)) end
end

---------------------------------------------------------------------------
-- collecting (Guild Master only)
---------------------------------------------------------------------------
local incoming = {} -- sender|id -> { n, pieces, got }
local collect = { at = nil, people = {}, spots = 0, answering = {} }
local function collecting() return collect.at and time() - collect.at < COLLECT_SECONDS + 30 end

local function store(who, spots, n, at)
  local g = db().guildSpots
  g[who] = { at = at or time(), spots = spots, count = n }
end

local function onAddonMessage(prefix, text, channel, sender)
  if prefix ~= PREFIX or channel ~= "GUILD" or not db() then return end
  local who = clean(shortName(sender))
  if who == myName() then return end
  local kind = text:sub(1, 1)
  if kind == "Q" then
    if mayCollect(who) then
      answer()
    elseif rankOf(who) == nil and C_Timer then
      -- my guild roster hasn't loaded yet: load it and check again
      loadRoster()
      for _, wait in ipairs({ 2, 5, 10 }) do C_Timer.After(wait, function() if mayCollect(who) then answer() end end) end
    end
  elseif kind == "A" then
    if not collecting() then return end
    if text == "A|-" then
      say(who .. " has the addon but \"Share my spots with the guild\" is turned off.")
      return
    end
    local n = tonumber(text:match("^A|(%d+)$"))
    if n then
      collect.answering[who] = n
      say(n > 0 and (who .. " is sending " .. n .. " spot" .. (n == 1 and "" or "s") .. "...")
        or (who .. " hasn't discovered any spots yet."))
    end
  elseif kind == "H" then
    if not collecting() then return end -- answers are for whoever collects; everyone else ignores them
    local id, n = text:match("^H|(%d+)|(%d+)$")
    if id then incoming[who .. "|" .. id] = { n = tonumber(n), pieces = {}, got = 0 } end
  elseif kind == "D" then
    local id, i, piece = text:match("^D|(%d+)|(%d+)|(.*)$")
    local t = id and incoming[who .. "|" .. id]
    if not t then return end
    i = tonumber(i)
    if not t.pieces[i] then t.pieces[i] = piece; t.got = t.got + 1 end
    if t.got == t.n then
      incoming[who .. "|" .. id] = nil
      local spots, n, at = unpackSpots(table.concat(t.pieces))
      if spots then
        store(who, spots, n, at)
        collect.people[who] = true
        collect.spots = collect.spots + n
        say(("received %d spot%s from %s."):format(n, n == 1 and "" or "s", who))
        if ns.OnGuildData then ns.OnGuildData() end
      end
    end
  end
end

local ev = CreateFrame("Frame")
pcall(ev.RegisterEvent, ev, "CHAT_MSG_ADDON")
ev:SetScript("OnEvent", function(_, _, prefix, text, channel, sender)
  pcall(onAddonMessage, prefix, text, channel, sender)
end)

-- ask every online guildmate running this version for their spots
function ns.CollectGuildSpots()
  if not (IsInGuild and IsInGuild()) then say("you're not in a guild."); return end
  if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) then say("this game version can't send addon messages."); return end
  if not ns.CanCollect() then say("only the Guild Master can collect guild spots. Use Export to send yours."); return end
  -- mine go in the collection too
  local text = packSpots(db().found)
  local mine, n, at = unpackSpots(text)
  store(myName(), mine, n, at)
  collect = { at = time(), people = {}, spots = 0, answering = {} }
  incoming = {}
  queue("Q")
  say("asked the guild for their spots. Guildmates with Top Ramen Explorer 1.4.0 or later answer over the next minute and a half.")
  local started = collect.at
  C_Timer.After(COLLECT_SECONDS, function()
    if collect.at ~= started then return end
    local people = 0
    for _ in pairs(collect.people) do people = people + 1 end
    local stalled = {}
    for key, t in pairs(incoming) do
      stalled[#stalled + 1] = ("%s (%d of %d pieces)"):format(key:match("^(.*)|"), t.got, t.n)
    end
    if people > 0 then
      say(("done: received %d spot%s from %d guildmate%s. Export > Guild spots shows them all to copy."):format(
        collect.spots, collect.spots == 1 and "" or "s", people, people == 1 and "" or "s"))
    else
      say("done: nobody answered. Guildmates need Top Ramen Explorer 1.4.0 or later, need to be online, and need \"Share my spots with the guild\" ticked.")
    end
    if #stalled > 0 then say("didn't finish arriving: " .. table.concat(stalled, ", ") .. ". Try Collect guild spots again.") end
    collect.at = nil
    if ns.OnGuildData then ns.OnGuildData() end
  end)
  if ns.OnGuildData then ns.OnGuildData() end
end

-- while collecting: how far through (0-1), seconds left, spots received
function ns.CollectProgress()
  if not collect.at then return nil end
  local left = COLLECT_SECONDS - (time() - collect.at)
  if left <= 0 then return nil end
  return 1 - left / COLLECT_SECONDS, left, collect.spots
end

-- everything collected, grouped by player, ready to copy. Lines are the same as Export's, so
-- Import still reads them; the "## Name" lines just say whose spots follow.
function ns.GuildExportText()
  local g = db().guildSpots or {}
  local names = {}
  for who in pairs(g) do names[#names + 1] = who end
  table.sort(names)
  local lines, total = { "TopRamenExplorer guild spots v1" }, 0
  for _, who in ipairs(names) do
    local spots = g[who].spots or {}
    local n = countSpots(spots)
    if n > 0 then
      lines[#lines + 1] = ("## %s (%d spot%s, %s)"):format(who, n, n == 1 and "" or "s",
        date and date("%Y-%m-%d", g[who].at or 0) or "")
      local zones = {}
      for z in pairs(spots) do zones[#zones + 1] = z end
      table.sort(zones)
      for _, z in ipairs(zones) do
        local areas = {}
        for a in pairs(spots[z]) do areas[#areas + 1] = a end
        table.sort(areas)
        for _, a in ipairs(areas) do
          local p = spots[z][a]
          lines[#lines + 1] = ("%s / %s / %.1f, %.1f"):format(z, a, p[1], p[2])
        end
      end
      total = total + n
    end
  end
  return table.concat(lines, "\n"), total, #names
end

function ns.ClearGuildSpots()
  wipe(db().guildSpots)
  if ns.OnGuildData then ns.OnGuildData() end
end
