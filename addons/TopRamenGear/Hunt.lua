-- Top Ramen Gear: the Hunt List tab
-- Where your next upgrades can come from: the 5 biggest upgrades for each slot, from every dungeon's loot
-- (DungeonJournal), your last auction house scan, and crafted items, within the level range you set.
-- Works anywhere (it reads the saved AH scan, so it doesn't need the auction house open).
local _, ns = ...

local GetInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local RequestItem = (C_Item and C_Item.RequestLoadItemDataByID) or function() end

local PER_SLOT = 5
local ROWH, HEADH, HEAD_H = 44, 26, 58
local ORDER = { "head", "neck", "shoulder", "back", "chest", "wrist", "hands", "waist", "legs", "feet",
  "finger", "trinket", "weapon2h", "weapon1h", "offweapon", "shield", "offhand", "ranged", "relic" }
local SLOTNAME = { head = "Head", neck = "Neck", shoulder = "Shoulder", back = "Back", chest = "Chest", wrist = "Wrist",
  hands = "Hands", waist = "Waist", legs = "Legs", feet = "Feet", finger = "Rings", trinket = "Trinkets",
  weapon2h = "Two-hand weapons", weapon1h = "One-hand weapons", offhand = "Off-hand", relic = "Relic",
  ranged = "Ranged", offweapon = "Off-hand weapons", shield = "Shields" }
local TAGCOL = {
  DUNGEON = { { 0.23, 0.11, 0.11 }, { 0.99, 0.65, 0.65 } }, QUEST = { { 0.11, 0.16, 0.23 }, { 0.58, 0.77, 0.99 } },
  AH = { { 0.22, 0.19, 0.07 }, { 1, 0.85, 0.35 } },
  UPGRADE = { { 0.09, 0.2, 0.12 }, { 0.55, 0.95, 0.6 } },
}

local UI, C, HX
local page, specs, scroll, content
local rows, heads = {}, {}

local function money(c)
  c = math.floor(c or 0)
  if GetCoinTextureString then return GetCoinTextureString(c) end
  return string.format("%dg %ds %dc", c / 10000, (c / 100) % 100, c % 100)
end
local function ago(t)
  local s = time() - (t or 0)
  if s < 3600 then return math.max(1, math.floor(s / 60 + 0.5)) .. " min ago" end
  if s < 48 * 3600 then return math.floor(s / 3600 + 0.5) .. " h ago" end
  return math.floor(s / 86400 + 0.5) .. " days ago"
end
local function fmt(d)
  if not d or math.abs(d) < 0.05 then return HX.dim .. "±0|r" end
  return (d > 0 and HX.green or HX.red) .. string.format("%+.1f", d) .. "|r"
end

-- the level range: "Only items within levels X and Y" (its own, separate from the AH tab's).
-- Starts at your level - 5 and your level + 5; an empty box = no limit on that side.
local function within() return ns.db.huntWithin ~= false end
local function range()
  if not ns.db.huntRangeSet then
    local lvl = ns.Level() or 60
    ns.db.huntMin, ns.db.huntMax, ns.db.huntRangeSet = math.max(1, lvl - 5), math.min(60, lvl + 5), true
  end
  local lo, hi = tonumber(ns.db.huntMin), tonumber(ns.db.huntMax)
  if lo and hi and lo > hi then lo, hi = hi, lo end
  if not within() then return nil, nil end
  return lo, hi
end
local function useSrc(k)
  if k == "crafted" and ns.db.showCrafted == false then return false end
  local s = ns.db.huntSources or {}
  return s[k] ~= false
end

---------------------------------------------------------------------------
-- the scan: builds the list once (a few seconds), saves it per spec, and keeps it until you scan again
--   first half of the bar: asking the server for every candidate item and waiting for them
--   second half: scoring them (a little each frame, so the game stays smooth)
---------------------------------------------------------------------------
local BUDGET = 3      -- ms of each frame while scoring
local LIST_VERSION = 14 -- lists made by an older Gear are marked out of date (2: unique rings/trinkets fixed; 13: Tier 0.5 trade-ins; 14: set bonus tags)
local LOAD_MAX = 60   -- seconds to wait for items at most
local STALL = 6       -- keep waiting while items still arrive; give up after this long with none (1.26.12: was 12)
local scan = nil      -- { mode, phase = "load"/"score", done, total, co, ... } while scanning

local function charKey() return (UnitName and UnitName("player") or "?") .. "-" .. (GetRealmName and GetRealmName() or "") end
local function lists()
  ns.db.huntLists = ns.db.huntLists or {}
  local k = charKey()
  ns.db.huntLists[k] = ns.db.huntLists[k] or {}
  return ns.db.huntLists[k]
end
local function saved(mode) return lists()[mode] end
-- 1.26.11: items that arrive after the scan are still being added for up to this long; the list says so meanwhile
local FINISH_WAIT = 25 -- 1.26.12: was 90
local function finishing(res)
  return res and not scan and res.late and #res.late > 0 and res.t and time() - res.t < FINISH_WAIT
end
-- once a list has stopped waiting: count, for each item that never came, one more scan it didn't arrive in
local function noteNoShows(res)
  if not res or res.noShowsCounted or scan or finishing(res) or not res.late or #res.late == 0 then return end
  res.noShowsCounted = true
  ns.db.huntNoShow = ns.db.huntNoShow or {}
  for _, m in ipairs(res.late) do ns.db.huntNoShow[m.id] = (ns.db.huntNoShow[m.id] or 0) + 1 end
end
-- /trg missing: the items the last scan of this spec waited for and never got
function ns.HuntMissing()
  local function say(m) print("|cffe0b04aTop Ramen:|r " .. m) end
  local res = saved(ns.CurrentMode())
  if not res or not res.late or #res.late == 0 then say("Nothing missing from the " .. ns.ModeName(ns.CurrentMode()) .. " Hunt List.") return end
  say(#res.late .. " item(s) the " .. ns.ModeName(ns.CurrentMode()) .. " Hunt List didn't get:")
  for _, m in ipairs(res.late) do
    local name, link = GetInfo(m.id)
    local from = m.src.kind == "CRAFTED" and (m.src.prof or "crafted") or ((m.src.dungeon or "?") .. " · " .. (m.src.who or ""))
    local n = (ns.db.huntNoShow or {})[m.id] or 0
    say("  " .. m.id .. " " .. (link or name or "(the game never sent it)") .. " from " .. from ..
      (n > 0 and (", missed " .. n .. " scan(s)" .. (n >= 2 and ": added when it arrives, no more warnings" or "")) or ""))
  end
end
function ns.HuntProgress()
  if not scan then
    -- finishing: the bar stays up at 90-99% until the late items are in
    local res = page and page:IsVisible() and saved(ns.CurrentMode())
    if finishing(res) then
      local start = math.max(res.lateStart or #res.late, #res.late, 1)
      return 0.9 + 0.09 * (start - #res.late) / start
    end
    return nil
  end
  -- one bar that never goes back: loading 0-45%, scoring 45-90%, finishing (late items) 90-100%
  if scan.phase == "load" then return 0.45 * scan.done / math.max(1, scan.total) end
  return 0.45 + 0.45 * scan.done / math.max(1, scan.total)
end

-- every item the list could include: { id, src } (dungeon loot and crafted items in the level range)
local function candidates(lo, hi)
  local out, seen = {}, {}
  -- 1.26.12: items the game doesn't have at all (some entries in the loot and crafting data aren't in Forever)
  -- would never arrive, and the scan would wait for them: skip them
  local exists = C_Item and C_Item.DoesItemExistByID
  local function addC(id, src)
    local key = src.code or (id .. src.kind)
    if seen[key] then return end
    seen[key] = true
    if exists then local ok, yes = pcall(exists, id); if ok and yes == false then return end end
    out[#out + 1] = { id = id, src = src }
  end
  -- 1.26.4: crafted items first: a few hundred, so they're asked for and loaded before the thousands of dungeon items
  if useSrc("crafted") and ns.CRAFTED then
    for id, c in pairs(ns.CRAFTED) do
      local rl = c[3] or 0
      if (rl == 0 or not lo or rl >= lo) and (not hi or rl <= hi) then addC(id, { kind = "CRAFTED", prof = c[1] }) end
    end
  end
  -- 1.26.9: the saved AH scan's items get loaded too (only loaded, not scored here: the AH part scores them),
  -- or right after a restart the AH part skips everything the game hasn't sent yet
  if useSrc("ah") and ns.AHData then
    local d = ns.AHData()
    -- 1.28.2: one per saved listing code, so its full link is kept for the AH part (see ns.AHKeepLink)
    for code in pairs(d.items or {}) do
      local id = tonumber(code:match("item:(%d+)"))
      if id then addC(id, { kind = "AHLOAD", code = code }) end
    end
  end
  if useSrc("dungeons") and ns.DungeonList and ns.DungeonItems then
    for _, d in ipairs(ns.DungeonList()) do
      for _, x in ipairs(ns.DungeonItems(d.name) or {}) do
        local q = (x.src or ""):match("^Quest: (.*)$")
        addC(x.id, { kind = q and "QUEST" or "DUNGEON", dungeon = d.name, who = q or (x.src == "Trash drop" and "trash" or x.src) })
      end
    end
  end
  -- 1.31.0: Tier 0.5 pieces, bought with the Tier 0 piece of the same slot (part of the Dungeons source: the
  -- Tier 0 piece drops in dungeons)
  if useSrc("dungeons") and ns.UPGRADES then
    for id, u in pairs(ns.UPGRADES) do addC(id, { kind = "UPGRADE", from = u[1], fromName = u[2] }) end
  end
  return out
end

-- a saved entry: just what the list needs, so it survives a /reload
local function keep(it) return { link = it.link, name = it.name, id = it.id, rl = it.rl, s = it.s, q = it.q } end

local function scoreAll(mode, lo, hi, cands)
  local lvl = ns.Level() or 60
  -- 1.26.14: an item with no level requirement (level 0, shown as "-") is wearable at any level: never below the range
  local function inRange(rl) return (rl == 0 or not lo or rl >= lo) and (not hi or rl <= hi) end
  local profs = ns.MyProfessions and ns.MyProfessions() or {}
  local byName = {}
  local function add(it, g1, src)
    local e = byName[it.name]
    if not e then
      e = { it = keep(it), g1 = g1, srcs = {}, later = (it.rl or 0) > lvl, setTag = ns.SetTag and ns.SetTag(it, mode) or nil }
      if mode == "bear" and ns.db.showBear3 then e.g3 = ns.JobGain(it, mode, 3) end
      byName[it.name] = e
    end
    e.srcs[#e.srcs + 1] = src
  end
  local t0 = debugprofilestop and debugprofilestop() or 0
  local function breathe()
    if debugprofilestop and debugprofilestop() - t0 > BUDGET then coroutine.yield(); t0 = debugprofilestop() end
  end
  -- 1.26.6: what happened to each crafted item, saved with the list for /trg why
  local trace = {}
  scan.trace = trace
  for i, c in ipairs(cands) do
    scan.done = i
    breathe()
    -- 1.28.2: use the link and reading from the load phase. Asking the game again here failed for most items: by
    -- the time thousands had loaded, the first ones (the crafted items) had dropped out of its item cache, and
    -- every Grovekeeper piece was skipped as "not loaded".
    local link
    if c.src.kind ~= "AHLOAD" then link = c.link or select(2, GetInfo(c.id)) end -- AH items are scored by the AH part below
    -- (1.28.2 bug: AH items carry a reading from the load phase too; scoring them here broke the scan, so it never
    -- saved. They're scored only by the AH part.)
    local it = c.src.kind ~= "AHLOAD" and (c.it or (link and ns.ItemStats(link))) or nil
    if it and (it.pending or it.provisional) and ns.ItemStatsFresh then it = ns.ItemStatsFresh(link) end
    local crafted = c.src.kind == "CRAFTED"
    if crafted then
      trace[c.id] = not link and "not loaded" or not it and "not usable by your class"
        or not inRange(it.rl or 0) and ("level " .. tostring(it.rl) .. " out of range") or nil
      if it and (it.pending or it.provisional) then trace[c.id] = (trace[c.id] or "") .. " (reading not final)" end
    end
    if it and inRange(it.rl or 0) then
      if crafted then
        local st = ns.CraftStatus(c.id, it, profs)
        if st and st.obtainable then
          local g1 = ns.JobGain(it, mode, 1)
          trace[c.id] = (trace[c.id] and (trace[c.id] .. ", ") or "") .. "gain " .. (g1 and string.format("%+.1f", g1) or "none")
          if g1 and g1 > 0.05 then
            add(it, g1, { kind = "CRAFTED", prof = st.prof, text = ns.CraftNote(st, it), order = st.canMake and 1 or 4 })
          end
        else
          trace[c.id] = "not obtainable" .. (st and st.why and (": " .. st.why) or "")
        end
      else
        local g1 = ns.JobGain(it, mode, 1)
        if g1 and g1 > 0.05 then
          if c.src.kind == "UPGRADE" then
            -- where to trade it in, and whether you already have the Tier 0 piece (bags, bank or worn)
            local have = GetItemCount and (GetItemCount(c.src.from, true) or 0) > 0
            local who = (UnitFactionGroup and UnitFactionGroup("player") == "Horde") and "Mokvar, Orgrimmar" or "Deliana, Ironforge"
            add(it, g1, { kind = "UPGRADE", text = "Trade in " .. c.src.fromName .. HX.dim .. " · " .. who ..
              (have and " · you have it" or "") .. "|r", order = have and 1 or 3 })
          else
            add(it, g1, { kind = c.src.kind, text = c.src.dungeon .. HX.dim .. " · " .. (c.src.who or "") .. "|r", order = 3 })
          end
        end
      end
    end
  end
  -- the last auction house scan (saved, so this works away from the auction house too)
  local ahT
  if useSrc("ah") and ns.AHUpgrades and ns.AHData then
    local d = ns.AHData()
    if d.items and next(d.items) then
      ahT = d.t
      -- 1.26.10: read the AH again (for up to ~12 s) while listings are still loading or only half-read:
      -- a listing the game hasn't sent yet is skipped, and a proc weapon's first reading can come before its
      -- stats (Taran Icebreaker scored without them and dropped out)
      local groups, l
      for try = 1, 7 do
        groups, l = ns.AHUpgrades(mode, inRange, ns.JobGain, true, 400)
        if (l or 0) == 0 or try == 7 then break end
        local w = GetTime()
        while GetTime() - w < 2 do coroutine.yield() end
      end
      scan.ahLoading = l or 0
      for _, g in ipairs(groups or {}) do
        for _, x in ipairs(g.list or {}) do
          add(x.it, x.g, { kind = "AH", text = money(x.p) .. HX.dim .. ((x.n or 1) > 1 and (" · " .. x.n .. " listed") or "") .. "|r", order = 2 })
        end
      end
    end
  end
  -- the 5 biggest per slot
  local bySlot = {}
  for _, e in pairs(byName) do
    table.sort(e.srcs, function(a, b) return (a.order or 9) < (b.order or 9) end)
    bySlot[e.it.s] = bySlot[e.it.s] or {}
    table.insert(bySlot[e.it.s], e)
  end
  local groups = {}
  for _, s in ipairs(ORDER) do
    local list = bySlot[s]
    if list then
      table.sort(list, function(a, b) return a.g1 > b.g1 end)
      while #list > PER_SLOT do table.remove(list) end
      list[1].star = true
      groups[#groups + 1] = { slot = s, list = list }
    end
  end
  return groups, ahT
end

local driver = CreateFrame("Frame")
local function finish(mode, groups, ahT, lo, hi, missing, missingIds, trace, late, ahLoading)
  lists()[mode] = { v = LIST_VERSION, missing = missing or 0, missingIds = missingIds, trace = trace, late = late, lateStart = late and #late or 0, ahLoading = ahLoading, t = time(), groups = groups, ahT = ahT, lo = lo, hi = hi, level = ns.Level(),
    srcs = (useSrc("dungeons") and "d" or "") .. (useSrc("ah") and "a" or "") .. (useSrc("crafted") and "c" or "") }
  scan = nil
  driver:SetScript("OnUpdate", nil)
  if ns.RenderHunt then ns.RenderHunt() end
end

-- start a scan for the spec shown (does nothing if one is running)
function ns.HuntScan()
  if scan then return end
  ns.huntError = nil
  local mode = ns.CurrentMode()
  local lo, hi = range()
  ns.MarkGearDirty()
  local cands = candidates(lo, hi)
  scan = { mode = mode, phase = "load", done = 0, total = #cands, started = GetTime(), lastDone = 0, lastMove = GetTime() }
  driver:SetScript("OnUpdate", function(self, el)
    -- paused while the Hunt List isn't on screen (window closed or another tab); carries on when it's back
    if page and not page:IsVisible() then return end
    self.tick = (self.tick or 0) + (el or 0)
    if scan.phase == "load" then
      if self.tick < 0.2 then return end
      self.tick = 0
      -- ask for the next batch of missing items, and read a batch of arrived items' tooltips
      -- (a limited number each time, so it never stalls a frame)
      local loaded, read, n, r = 0, 0, 0, 0
      for i, c in ipairs(cands) do
        if not c.link then
          local _, link = GetInfo(c.src.code or c.id)
          c.link = link
          if link and c.src.code and ns.AHKeepLink then ns.AHKeepLink(c.src.code, link) end
          if not link and n < 60 and (c.askedAt or 0) < GetTime() - 3 then
            RequestItem(c.id)
            -- 1.26.8: asked before and still not here: ask for its whole tooltip too, which makes the game fetch it
            if c.askedAt and ns.tooltipLines then pcall(ns.tooltipLines, "link", "item:" .. c.id) end
            c.askedAt = GetTime(); n = n + 1
          end
        end
        if c.link then
          loaded = loaded + 1
          -- 1.26.5: an item counts as read only once Gear's reading of it is final: the first read of a weapon or
          -- effect item can come before the game has sent its stats (a weapon with no damage looks like a downgrade)
          if not c.read and r < 80 then
            local it = ns.ItemStats(c.link)
            if not it or not (it.pending or it.provisional) then c.read = true; c.it = it end
            r = r + 1
          end
          if c.read then read = read + 1 end
        end
      end
      scan.done = (loaded + read) / 2
      if scan.done > scan.lastDone then scan.lastDone, scan.lastMove = scan.done, GetTime() end
      -- everything's here and read, or nothing more has arrived for 5 seconds, or it's taken too long: score it
      scan.missingIds, scan.late, scan.missing = {}, {}, 0
      for _, c in ipairs(cands) do
        if not c.read and c.src.kind ~= "AHLOAD" then scan.missing = scan.missing + 1 end
        if not c.read and c.src.kind ~= "AHLOAD" and #scan.late < 200 then
          scan.late[#scan.late + 1] = { id = c.id, src = c.src }
          if #scan.missingIds < 50 then scan.missingIds[#scan.missingIds + 1] = c.id end
        end
      end
      if read >= #cands or GetTime() - scan.lastMove > STALL or GetTime() - scan.started > LOAD_MAX then
        scan.phase, scan.done, scan.total = "score", 0, #cands
        scan.co = coroutine.create(function() return scoreAll(mode, lo, hi, cands) end)
      end
      if ns.RenderHuntBox then ns.RenderHuntBox() end
      return
    end
    -- scoring
    local ok, groups, ahT = coroutine.resume(scan.co)
    if not ok then
      print("|cffe0b04aTop Ramen:|r Hunt List scan error: " .. tostring(groups))
      ns.huntError = tostring(groups)
      scan = nil; self:SetScript("OnUpdate", nil); return
    end
    if coroutine.status(scan.co) == "dead" then finish(mode, groups, ahT, lo, hi, scan.missing, scan.missingIds, scan.trace, scan.late, scan.ahLoading) end
    if ns.RenderHuntBox then ns.RenderHuntBox() end
  end)
  if ns.RenderHunt then ns.RenderHunt() end
end

-- 1.26.8: items that hadn't loaded when the list was made: once the game has sent them, score just those and
-- add them to the saved list (the rest of the list stays as it is). Returns true if anything is still waiting.
local function addLate(res, mode)
  if not res.late or #res.late == 0 then return false end
  local lvl = ns.Level() or 60
  local profs = ns.MyProfessions and ns.MyProfessions() or {}
  local function inRange(rl) return (rl == 0 or not res.lo or rl >= res.lo) and (not res.hi or rl <= res.hi) end
  local still, changed = {}, false
  for _, m in ipairs(res.late) do
    local _, link = GetInfo(m.id)
    local it = link and ns.ItemStats(link)
    if not link or (it and (it.pending or it.provisional)) then
      still[#still + 1] = m
      if not link then RequestItem(m.id); if ns.tooltipLines then pcall(ns.tooltipLines, "link", "item:" .. m.id) end end
    else
      changed = true
      local src, g1
      if it and inRange(it.rl or 0) then
        if m.src.kind == "CRAFTED" then
          local st = ns.CraftStatus(m.id, it, profs)
          if st and st.obtainable then
            g1 = ns.JobGain(it, mode, 1)
            src = { kind = "CRAFTED", prof = st.prof, text = ns.CraftNote(st, it), order = st.canMake and 1 or 4 }
          end
          if res.trace then res.trace[m.id] = "arrived late, gain " .. (g1 and string.format("%+.1f", g1) or "none") end
        else
          g1 = ns.JobGain(it, mode, 1)
          src = { kind = m.src.kind, text = (m.src.dungeon or "") .. HX.dim .. " · " .. (m.src.who or "") .. "|r", order = 3 }
        end
      end
      if src and g1 and g1 > 0.05 then
        -- into its slot's list (made if the slot had nothing), keeping the 5 biggest
        local grp
        for _, g in ipairs(res.groups) do if g.slot == it.s then grp = g end end
        if not grp then
          grp = { slot = it.s, list = {} }
          table.insert(res.groups, grp)
          local pos = {}
          for i, s in ipairs(ORDER) do pos[s] = i end
          table.sort(res.groups, function(a, b) return (pos[a.slot] or 99) < (pos[b.slot] or 99) end)
        end
        local e
        for _, x in ipairs(grp.list) do if x.it.name == it.name then e = x end end
        if e then e.srcs[#e.srcs + 1] = src
        else
          e = { it = keep(it), g1 = g1, srcs = { src }, later = (it.rl or 0) > lvl }
          if mode == "bear" and ns.db.showBear3 then e.g3 = ns.JobGain(it, mode, 3) end
          table.insert(grp.list, e)
        end
        table.sort(e.srcs, function(a, b) return (a.order or 9) < (b.order or 9) end)
        table.sort(grp.list, function(a, b) return a.g1 > b.g1 end)
        while #grp.list > PER_SLOT do table.remove(grp.list) end
        for i, x in ipairs(grp.list) do x.star = (i == 1) or nil end
      end
    end
  end
  for _, m in ipairs(res.late) do
    local arrived = true
    for _, x in ipairs(still) do if x == m then arrived = false end end
    if arrived and ns.db.huntNoShow then ns.db.huntNoShow[m.id] = nil end
  end
  res.late = still
  res.missing = #still
  local ids = {}
  for i, m in ipairs(still) do if i <= 50 then ids[#ids + 1] = m.id end end
  res.missingIds = ids
  return #still > 0, changed
end

-- the Refresh button
function ns.HuntRefresh()
  if scan or not page then return end
  ns.RenderHunt() -- works out whether the list is out of date (and scans once by itself if there's none)
  if scan then return end
  local res = saved(ns.CurrentMode())
  if not res or page.stale then ns.HuntScan(); return end
  if res.late and #res.late > 0 then addLate(res, ns.CurrentMode()); ns.RenderHunt() end
  page.status:SetText("|cff4ade80Up to date|r" .. HX.dim .. " · scanned " .. ago(res.t) ..
    ((res.late and #res.late > 0) and (" · " .. #res.late .. " slow item(s) will be added when they arrive") or "") .. "|r")
  if C_Timer then C_Timer.After(4, function() if page:IsVisible() and not scan then ns.RenderHunt() end end) end
end

-- /trg why <item link or name>: every step the Hunt List scan takes with one item, to find why it's in or out
function ns.HuntWhy(arg)
  local function say(m) print("|cffe0b04aTop Ramen:|r " .. m) end
  arg = (arg or ""):lower()
  local id = tonumber(arg:match("item:(%d+)") or arg:match("^(%d+)$"))
  if not id and arg ~= "" then
    for cid in pairs(ns.CRAFTED or {}) do
      local n = GetInfo(cid)
      if n and n:lower() == arg then id = cid; break end
    end
  end
  if not id then say("/trg why <shift-click an item, or a crafted item's exact name>"); return end
  local mode = ns.CurrentMode()
  local lo, hi = range()
  say("Why for item " .. id .. ", spec " .. ns.ModeName(mode) .. ", Hunt List range " .. tostring(lo) .. "-" .. tostring(hi) ..
    ", sources: dungeons " .. tostring(useSrc("dungeons")) .. ", AH " .. tostring(useSrc("ah")) .. ", crafted " .. tostring(useSrc("crafted")))
  local c = ns.CRAFTED and ns.CRAFTED[id]
  say("1. crafted list: " .. (c and (c[1] .. ", required level " .. tostring(c[3]) .. ((not lo or c[3] >= lo) and (not hi or c[3] <= hi) and " (in range)" or " (OUT of range)")) or "no"))
  local inDungeon
  if ns.DungeonList and ns.DungeonItems then
    for _, d in ipairs(ns.DungeonList()) do
      for _, x in ipairs(ns.DungeonItems(d.name) or {}) do if x.id == id then inDungeon = d.name .. " · " .. tostring(x.src) end end
    end
  end
  say("2. dungeon loot: " .. (inDungeon or "no") ..
    (((ns.db.huntNoShow or {})[id] or 0) > 0 and (" · didn't arrive in " .. ns.db.huntNoShow[id] .. " scan(s)") or ""))
  local name, link = GetInfo(id)
  if not link then RequestItem(id); say("3. item details: NOT loaded from the server yet (asked again; try in a moment)"); return end
  say("3. item details: loaded, " .. link)
  ns.ClearCache()
  local it = ns.ItemStats(link)
  if not it then say("4. Gear can't use it for your class (or no slot)"); return end
  say("4. slot " .. tostring(it.s) .. ", level " .. tostring(it.rl) .. ", " .. (it.bop and "Bind on Pickup" or "Bind on Equip") ..
    (it.unique and ", unique" or "") .. (it.reqProf and (", needs " .. it.reqProf .. " " .. tostring(it.reqSkill)) or "") ..
    (it.pending and ", text STILL LOADING" or "") .. (it.provisional and ", first read" or ""))
  if c then
    local st = ns.CraftStatus(id, it)
    say("5. crafted status: obtainable " .. tostring(st.obtainable) .. (st.why and (" (" .. st.why .. ")") or "") .. ", you can craft it " .. tostring(st.canMake))
  end
  local g, why = ns.Gain(it, mode, 1)
  local jg = ns.JobGain(it, mode, 1)
  say("6. gain " .. (g and string.format("%+.1f", g) or ("none: " .. tostring(why))) .. " (remembered: " .. (jg and string.format("%+.1f", jg) or "none") .. ")")
  local res = saved(mode)
  local found, slotList
  for _, grp in ipairs(res and res.groups or {}) do
    if grp.slot == it.s then slotList = grp.list end
    for _, e in ipairs(grp.list) do if e.it.id == id or e.it.name == name then found = e end end
  end
  local fifth = slotList and slotList[#slotList]
  local leftOut = false
  for _, m in ipairs(res and res.missingIds or {}) do if m == id then leftOut = true end end
  if leftOut then say("   this item was one of the ones that didn't load during the scan") end
  -- the AH side: is it in your saved scan, and is that listing loaded?
  local ah = ns.AHData and ns.AHData() or {}
  local codes, cheapest = 0, nil
  for code, e in pairs(ah.items or {}) do
    if tonumber(code:match("item:(%d+)")) == id then
      codes = codes + 1
      if not cheapest or e.p < cheapest.p then cheapest = { p = e.p, code = code } end
    end
  end
  if codes > 0 then
    local _, alink = GetInfo(cheapest.code)
    local ait = alink and ns.ItemStats(alink)
    local ag = ait and ns.Gain(ait, mode, 1)
    say("AH: in your saved scan (" .. codes .. " listing type(s), cheapest " .. money(cheapest.p) .. "); that listing " ..
      (alink and ("is loaded, gain " .. (ag and string.format("%+.1f", ag) or "none") .. ((ait and (ait.pending or ait.provisional)) and " (reading not final)" or "")) or "is NOT loaded yet") ..
      (res and res.ahLoading and (", " .. res.ahLoading .. " AH listing(s) were still loading at the scan") or ""))
  else
    say("AH: not in your saved AH scan")
  end
  if c then
    local tr = res and res.trace
    say("7. during that scan: " .. (not tr and "(scanned by an older Gear: scan again)" or tr[id] or "NOT a candidate (never looked at)"))
  end
  local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  say("   Gear version " .. tostring(get and get("TopRamenGear", "Version")) .. ", list made by list version " .. tostring(res and res.v))
  say("8. saved Hunt List: " .. (found and ("IN it, " .. string.format("%+.1f", found.g1)) or "not in it") ..
    (slotList and (" (" .. #slotList .. " items in that slot, lowest " .. string.format("%+.1f", fifth.g1) .. ")") or " (nothing saved for that slot)") ..
    (res and (", scanned " .. ago(res.t) .. ", " .. tostring(res.missing or 0) .. " item(s) didn't load") or ""))
end

-- your gear changed: the saved lists compare against what you wore when they were made
local gearEv = CreateFrame("Frame")
gearEv:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
gearEv:SetScript("OnEvent", function() if ns.db then ns.db.huntGearAt = time() end end)

---------------------------------------------------------------------------
-- the page (look: see UI.lua)
---------------------------------------------------------------------------
local function heading(i)
  local h = heads[i]
  if h then return h end
  h = CreateFrame("Frame", nil, content)
  h:SetHeight(HEADH)
  h.text = UI.Text(h, "GameFontNormal", C.gold)
  h.text:SetPoint("BOTTOMLEFT", 4, 4)
  h.line = h:CreateTexture(nil, "ARTWORK")
  h.line:SetColorTexture(C.line[1], C.line[2], C.line[3], 1); h.line:SetHeight(1)
  h.line:SetPoint("BOTTOMLEFT", 0, 0); h.line:SetPoint("BOTTOMRIGHT", 0, 0)
  heads[i] = h
  return h
end

local function row(i)
  local r = rows[i]
  if r then return r end
  r = UI.Frame(content, C.row)
  r:SetHeight(ROWH - 4)
  r.item = ns.MakeCell(r, 8, 280, 30, true)
  r.tag = UI.Frame(r, C.row)
  r.tag:SetHeight(18)
  r.tag.text = UI.Text(r.tag, "GameFontHighlightSmall", nil, 9)
  r.tag.text:SetPoint("CENTER"); r.tag.text:SetJustifyH("CENTER")
  r.src = UI.Text(r, "GameFontHighlightSmall", C.text)
  r.src:SetWordWrap(false)
  r.also = UI.Text(r, "GameFontHighlightSmall", C.muted)
  r.also:SetWordWrap(false)
  r.bar = UI.Bar(r, 56)
  r.gain = UI.Text(r, "GameFontHighlight")
  rows[i] = r
  return r
end

local function layoutRow(r, w)
  r:SetWidth(w)
  local itemW = math.floor(w * 0.36)
  local gainX = w - 150
  ns.PlaceCell(r.item, 8, itemW)
  r.tag:ClearAllPoints(); r.tag:SetPoint("LEFT", itemW + 16, 7)
  r.src:ClearAllPoints(); r.src:SetPoint("LEFT", r.tag, "RIGHT", 8, 0); r.src:SetPoint("RIGHT", r, "LEFT", gainX - 12, 7)
  r.also:ClearAllPoints(); r.also:SetPoint("TOPLEFT", r.tag, "BOTTOMLEFT", 0, -4); r.also:SetPoint("RIGHT", r, "LEFT", gainX - 12, 0)
  r.bar:ClearAllPoints(); r.bar:SetPoint("LEFT", gainX, 0)
  r.gain:ClearAllPoints(); r.gain:SetPoint("LEFT", r.bar, "RIGHT", 8, 0)
end

local function tagFor(r, s)
  if s.kind == "CRAFTED" then ns.ProfTag(r.tag, s.prof); return end
  local tc = TAGCOL[s.kind] or TAGCOL.DUNGEON
  r.tag.text:SetText(s.kind)
  r.tag:SetBackdropColor(tc[1][1], tc[1][2], tc[1][3], 1)
  r.tag.text:SetTextColor(tc[2][1], tc[2][2], tc[2][3])
  r.tag:SetWidth((r.tag.text:GetStringWidth() or 30) + 12)
end
local SHORT = { DUNGEON = "dungeon", QUEST = "quest", AH = "auction house", CRAFTED = "crafted", UPGRADE = "trade-in" }

function ns.RenderHunt()
  if not page or not page:IsShown() then return end
  local mode = ns.CurrentMode()
  if specs then specs:Update(mode) end
  local f = page:GetParent()
  if f and f.who then f.who:SetText(UI.WhoAmI()) end
  -- the boxes and checks show the saved values (don't overwrite what you're typing)
  if not page.minBox:HasFocus() then page.minBox:SetText(ns.db.huntMin and tostring(ns.db.huntMin) or "") end
  if not page.maxBox:HasFocus() then page.maxBox:SetText(ns.db.huntMax and tostring(ns.db.huntMax) or "") end
  page.within:SetChecked(within())
  for k, c in pairs(page.srcChecks) do c:SetChecked(useSrc(k)); c:SetShown(k ~= "crafted" or ns.db.showCrafted ~= false) end
  local res = saved(mode)
  -- a spec without a list yet: scan once by itself; after that the list stays until you scan again
  if not res and not scan then ns.HuntScan(); return end
  local working = scan ~= nil
  res = res or { groups = {} }
  noteNoShows(res)
  -- 1.26.15: a late item is added whenever it turns up (some, like quest rewards, can take minutes);
  -- the "finishing" bar and the regular re-checks are only for the first FINISH_WAIT seconds
  if not working and res.late and #res.late > 0 then
    local waiting = addLate(res, mode)
    if waiting and finishing(res) and C_Timer and not page.lateTimer then
      page.lateTimer = true
      C_Timer.After(4, function() page.lateTimer = nil; if page:IsVisible() then ns.RenderHunt() end end)
    end
  end
  ns.RenderHuntBox()

  local w = scroll:GetWidth()
  if not w or w < 100 then w = 600 end
  content:SetWidth(w)
  local y, nh, nr = 0, 0, 0
  local total = 0
  for _, g in ipairs(res.groups) do
    nh = nh + 1
    local h = heading(nh)
    h:ClearAllPoints(); h:SetPoint("TOPLEFT", 0, -y); h:SetWidth(w)
    h.text:SetText(SLOTNAME[g.slot] or g.slot)
    h:Show()
    y = y + HEADH + 4
    local maxG = g.list[1].g1
    for _, e in ipairs(g.list) do
      nr = nr + 1; total = total + 1
      local r = row(nr)
      layoutRow(r, w)
      r:ClearAllPoints(); r:SetPoint("TOPLEFT", 0, -y)
      ns.SetCell(r.item, { e.it }, { glow = e.star, star = e.star })
      local lvl = ns.Level() or 60
      r.item.sub:SetText((e.later and HX.red or HX.dim) .. "Level " .. (e.it.rl or 0) .. "|r")
      local s1 = e.srcs[1]
      tagFor(r, s1)
      r.src:SetText(s1.text or "")
      local also = {}
      for i = 2, #e.srcs do
        local k = SHORT[e.srcs[i].kind] or e.srcs[i].kind
        local dup = false
        for _, a in ipairs(also) do if a == k then dup = true end end
        if not dup and k ~= SHORT[s1.kind] then also[#also + 1] = k end
      end
      local alsoText = #also > 0 and ("also: " .. table.concat(also, ", ")) or ""
      -- 1.33.0: say when the number includes completing or breaking a set bonus
      if e.setTag then alsoText = e.setTag .. (alsoText ~= "" and (HX.dim .. " · |r" .. alsoText) or "") end
      r.also:SetText(alsoText)
      local t = fmt(e.g1)
      if mode == "bear" and ns.db.showBear3 and e.g3 then t = t .. HX.dim .. " · 3t |r" .. fmt(e.g3) end
      r.gain:SetText(t)
      r.bar:SetValue(maxG > 0 and e.g1 / maxG or 0)
      ns.RowStyle(r, e.star and "gold" or nil)
      r:Show()
      y = y + ROWH
    end
    y = y + 6
  end
  for i = nh + 1, #heads do heads[i]:Hide() end
  for i = nr + 1, #rows do rows[i]:Hide() end
  content:SetHeight(math.max(1, y))
  if total == 0 then
    page.empty:SetText(working and "Scanning dungeons, the auction house and crafting for your upgrades…" or
      ("Nothing within this level range beats what you're wearing for " .. ns.ModeName(mode) .. ".\nTry a wider level range, then scan again."))
    page.empty:Show()
  else
    page.empty:Hide()
  end
  -- out of date? say so (it never rescans by itself: you choose when). 1.28.4: changed filters say what the list
  -- was made with, so it's plain why the list doesn't match the boxes and checks
  local why, filt = {}, {}
  local SRCNAME = { d = "Dungeons", a = "AH", c = "Crafted" }
  local function srcList(str)
    local t = {}
    for ch in (str or ""):gmatch(".") do t[#t + 1] = SRCNAME[ch] end
    return #t > 0 and table.concat(t, ", ") or "none"
  end
  local function rangeText(lo, hi)
    if not lo and not hi then return "any level" end
    return (lo or "any") .. " to " .. (hi or "any")
  end
  if res.t then
    local lo, hi = range()
    local srcs = (useSrc("dungeons") and "d" or "") .. (useSrc("ah") and "a" or "") .. (useSrc("crafted") and "c" or "")
    if res.lo ~= lo or res.hi ~= hi then filt[#filt + 1] = "level range (this list is for " .. rangeText(res.lo, res.hi) .. ")" end
    if res.srcs ~= srcs then filt[#filt + 1] = "sources (this list used " .. srcList(res.srcs) .. ")" end
    if (ns.db.huntGearAt or 0) > res.t then why[#why + 1] = "your gear changed" end
    local d = ns.AHData and ns.AHData() or {}
    if useSrc("ah") and d.t and d.t ~= res.ahT then why[#why + 1] = "there's a newer AH scan" end
    if res.level and res.level ~= ns.Level() then why[#why + 1] = "you levelled up" end
    if (res.v or 1) < LIST_VERSION then why[#why + 1] = "Gear was updated" end
    -- items that have missed 2+ scans are just slow (they're added when they arrive): no nagging about those
    local nag = 0
    for _, m in ipairs(res.late or {}) do if ((ns.db.huntNoShow or {})[m.id] or 0) < 2 then nag = nag + 1 end end
    if nag > 0 and not finishing(res) then why[#why + 1] = nag .. " item(s) didn't load in time" end
    if (res.ahLoading or 0) > 0 then why[#why + 1] = res.ahLoading .. " AH listing(s) didn't load in time" end
  end
  page.stale = (#why + #filt) > 0
  -- the banner: what to do, when there's something to do; otherwise what this list is
  local b, msg, kind = page.banner, nil, nil
  if working then
    msg, kind = "Scanning dungeon loot, your AH scan and crafted items for " .. ns.ModeName(mode) .. "…", "info"
  elseif ns.huntError then
    msg, kind = "The last scan stopped with an error, so this list wasn't updated. Scan again; if it keeps happening, tell us: " .. ns.huntError, "error"
  elseif #filt > 0 then
    msg, kind = "You changed the " .. table.concat(filt, " and the ") .. ". Use Scan again above to update the list.", "warn"
    if #why > 0 then msg = msg .. " Also: " .. table.concat(why, ", ") .. "." end
  elseif #why > 0 then
    msg, kind = "Out of date: " .. table.concat(why, ", ") .. ". Use Scan again above to update the list.", "warn"
  elseif finishing(res) then
    msg, kind = "Still loading " .. #res.late .. " item(s): the list may still change for a few seconds.", "info"
  end
  if msg then
    b.text:SetText(msg)
    local col = kind == "error" and { 0.45, 0.12, 0.1 } or kind == "warn" and { 0.4, 0.3, 0.05 } or { 0.15, 0.15, 0.15 }
    b:SetBackdropColor(col[1], col[2], col[3], 0.75)
    b:SetBackdropBorderColor(kind == "info" and C.line[1] or C.gold[1], kind == "info" and C.line[2] or C.gold[2], kind == "info" and C.line[3] or C.gold[3], 1)
    b.text:SetTextColor(1, kind == "info" and 1 or 0.9, kind == "info" and 1 or 0.7)

  else
    local slots = #res.groups
    local summary = ns.ModeName(mode) .. "  ·  " .. rangeText(res.lo, res.hi) .. "  ·  " .. srcList(res.srcs) .. "  ·  " ..
      total .. " upgrade" .. (total == 1 and "" or "s") .. " in " .. slots .. " slot" .. (slots == 1 and "" or "s")
    if useSrc("ah") and not res.ahT then summary = summary .. "  ·  no AH scan saved: scan at an auction house on the AH tab" end
    b.text:SetText(summary)
    b:SetBackdropColor(0, 0, 0, 0); b:SetBackdropBorderColor(0, 0, 0, 0)
    b.text:SetTextColor(C.muted[1], C.muted[2], C.muted[3])

  end
  local parts = { "Top " .. PER_SLOT .. " per slot from dungeons, the auction house and crafting" }
  if res.t then parts[#parts + 1] = "scanned " .. ago(res.t) end
  if useSrc("ah") then
    parts[#parts + 1] = res.ahT and ("using the AH scan from " .. ago(res.ahT)) or (HX.dim .. "no AH scan yet: scan on the AH tab|r")
  end
  f.footer:SetText(table.concat(parts, "  ·  "))
  ns.RenderHuntBox()
end

-- the Hunt List box (the same look as the AH Database box): when it was built, and the scan's progress
local READY = "|TInterface\\RaidFrame\\ReadyCheck-Ready:14|t"
local WAITING = "|TInterface\\RaidFrame\\ReadyCheck-Waiting:14|t"
local NOT_READY = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:14|t"
function ns.RenderHuntBox()
  local box = page and page.scan
  if not box then return end
  local res = saved(ns.CurrentMode())
  -- 1.28.4: the button says what clicking it does, and the state: Scan / Scan again / Scanning / Up to date
  local label, when, hot
  if scan then label, when = "Scanning", "working..."
  elseif finishing(res) then label, when = "Finishing", #res.late .. " item(s) left"
  elseif not res or not res.t then label, when, hot = "Scan", "no list yet", true
  elseif page.stale or ns.huntError then label, when, hot = "Scan again", "list is out of date", true
  else label, when = "Up to date " .. READY, "scanned " .. ago(res.t) .. " · click to rescan" end
  box.text:SetText((hot and "|cffffd100" or "|cffffffff") .. label .. "|r\n" .. HX.dim .. when .. "|r")
  box.hot = hot
  if not box.hover then
    local c = hot and C.gold or C.line
    box:SetBackdropBorderColor(c[1], c[2], c[3], 1)
  end
end

function ns.BuildHunt(p, specSwitcher)
  UI = ns.UI; C, HX = UI.C, UI.HEX
  page, specs = p, specSwitcher
  -- the Hunt List box: click to scan; a green bar with the percentage while it works
  local BOX_W = 178
  local box = CreateFrame("Button", nil, p, "BackdropTemplate")
  box:SetSize(BOX_W, 42)
  UI.Skin(box, C.row, C.line)
  box.iconBorder = UI.Frame(box, C.track, C.trim, 1)
  box.iconBorder:SetSize(34, 34); box.iconBorder:SetPoint("LEFT", 4, 0)
  box.icon = box.iconBorder:CreateTexture(nil, "ARTWORK")
  box.icon:SetPoint("TOPLEFT", 1, -1); box.icon:SetPoint("BOTTOMRIGHT", -1, 1)
  box.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  box.icon:SetTexture("Interface\\Icons\\INV_Misc_Spyglass_03")
  box.text = UI.Text(box, "GameFontHighlightSmall")
  box.text:SetPoint("LEFT", box.iconBorder, "RIGHT", 6, 0)
  box.text:SetWidth(BOX_W - 48); box.text:SetJustifyH("LEFT")
  box:SetScript("OnClick", function() ns.HuntScan() end)
  box:SetScript("OnEnter", function(self)
    self.hover = true
    self:SetBackdropBorderColor(C.gold[1], C.gold[2], C.gold[3], 1)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Scan for upgrades")
    GameTooltip:AddLine("Looks through every dungeon's loot, your last auction house scan and crafted items for the spec shown, within the levels and sources you picked. The list then stays as it is until you scan again: change the levels or sources and it tells you a new scan is needed.", 1, 1, 1, true)
    GameTooltip:AddLine("Each spec keeps its own list.", 0.7, 0.7, 0.7, true)
    GameTooltip:Show()
  end)
  box:SetScript("OnLeave", function(self)
    self.hover = nil
    local c = self.hot and C.gold or C.line
    self:SetBackdropBorderColor(c[1], c[2], c[3], 1); GameTooltip:Hide()
  end)
  box.bar = box:CreateTexture(nil, "OVERLAY", nil, 1)
  box.bar:SetPoint("TOPLEFT", 1, -1); box.bar:SetPoint("BOTTOMLEFT", 1, 1)
  box.bar:SetColorTexture(0.29, 0.87, 0.5, 0.55)
  box.pct = box:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  box.pct:SetPoint("CENTER", 0, 0); box.pct:SetTextColor(1, 1, 1)
  if box.pct.GetFont then local fnt, size = box.pct:GetFont(); if fnt then box.pct:SetFont(fnt, size or 16, "OUTLINE") end end
  box.bar:Hide(); box.pct:Hide()
  box:SetScript("OnUpdate", function(self, elapsed)
    self.tick = (self.tick or 0) + (elapsed or 0)
    if self.tick < 0.1 then return end
    self.tick = 0
    local v = ns.HuntProgress()
    if v then
      self.bar:SetWidth(math.max(1, ((self:GetWidth() or BOX_W) - 2) * v)); self.bar:Show()
      self.pct:SetText(math.floor(v * 100) .. "%"); self.pct:Show()
      self.text:SetAlpha(0.35)
      self.wasBusy = true
    elseif self.wasBusy then
      self.wasBusy = nil
      self.bar:Hide(); self.pct:Hide(); self.text:SetAlpha(1)
      ns.RenderHunt()
    end
  end)
  p.scan = box
  -- 1.28.5: the scan button sits at the right edge (Refresh is gone: this button does it, and slow items are added
  -- to the list by themselves)
  box:SetPoint("TOPRIGHT", p, "TOPRIGHT", -18, -(HEAD_H + 15))
  -- "Only items within levels X and Y"
  p.within = CreateFrame("CheckButton", nil, p, "UICheckButtonTemplate")
  p.within:SetSize(22, 22)
  p.within:SetPoint("TOPLEFT", 12, -(HEAD_H + 72))
  local t = p.within.text or p.within.Text or p.within:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  t:ClearAllPoints(); t:SetPoint("LEFT", p.within, "RIGHT", 2, 0); t:SetFontObject("GameFontHighlightSmall")
  t:SetText("Only items within levels")
  p.within:SetScript("OnClick", function(self) ns.db.huntWithin = self:GetChecked() and true or false; ns.RenderHunt() end)
  local function levelBox(key)
    local e = CreateFrame("EditBox", nil, p, "InputBoxTemplate")
    e:SetSize(30, 20); e:SetAutoFocus(false); e:SetNumeric(true); e:SetMaxLetters(2); e:SetJustifyH("CENTER")
    e:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    e:SetScript("OnEditFocusLost", function(self)
      ns.db[key] = tonumber(self:GetText() or ""); ns.db.huntRangeSet = true; ns.RenderHunt()
    end)
    e:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
      GameTooltip:AddLine("Required level range", 1, 0.82, 0)
      GameTooltip:AddLine("Only items whose required level is between the two numbers, from every source. Leave a box empty for no limit on that side.", 1, 1, 1, true)
      GameTooltip:Show()
    end)
    e:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return e
  end
  p.minBox = levelBox("huntMin"); p.minBox:SetPoint("LEFT", t, "RIGHT", 10, 0)
  local andText = UI.Text(p, "GameFontHighlightSmall"); andText:SetPoint("LEFT", p.minBox, "RIGHT", 6, 0); andText:SetText("and")
  p.maxBox = levelBox("huntMax"); p.maxBox:SetPoint("LEFT", andText, "RIGHT", 10, 0)
  -- which sources to include
  local fromText = UI.Text(p, "GameFontHighlightSmall", C.muted); fromText:SetPoint("LEFT", p.maxBox, "RIGHT", 22, 0); fromText:SetText("From:")
  p.srcChecks = {}
  local prev = fromText
  for _, s in ipairs({ { "dungeons", "Dungeons" }, { "ah", "AH" }, { "crafted", "Crafted" } }) do
    local c = CreateFrame("CheckButton", nil, p, "UICheckButtonTemplate")
    c:SetSize(22, 22)
    c:SetPoint("LEFT", prev, "RIGHT", prev == fromText and 4 or 4, 0)
    local ct = c.text or c.Text or c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    ct:ClearAllPoints(); ct:SetPoint("LEFT", c, "RIGHT", 1, 0); ct:SetFontObject("GameFontHighlightSmall")
    ct:SetText(s[2])
    c:SetScript("OnClick", function(self)
      ns.db.huntSources = ns.db.huntSources or {}
      ns.db.huntSources[s[1]] = self:GetChecked() and true or false
      ns.RenderHunt()
    end)
    p.srcChecks[s[1]] = c
    prev = ct
  end
  -- the banner: what to do next (scan again, and why), or a summary of what the list below is
  local bn = CreateFrame("Frame", nil, p, "BackdropTemplate")
  UI.Skin(bn, C.row, C.line, 1)
  bn:SetPoint("TOPLEFT", 16, -(HEAD_H + 100)); bn:SetPoint("RIGHT", p, "RIGHT", -18, 0); bn:SetHeight(26)
  bn.text = UI.Text(bn, "GameFontHighlightSmall")
  bn.text:SetPoint("LEFT", 10, 0); bn.text:SetPoint("RIGHT", bn, "RIGHT", -10, 0)
  bn.text:SetJustifyH("LEFT"); bn.text:SetWordWrap(false)
  p.banner = bn
  p.status = bn.text -- (older code paths)
  scroll, content = ns.MakeScroll(p, "TopRamenGearHuntScroll", -(HEAD_H + 132))
  p.empty = UI.Text(p, "GameFontHighlight", C.muted)
  p.empty:SetPoint("TOP", scroll, "TOP", 0, -40)
  p.empty:SetWidth(520)
  p:SetScript("OnShow", function() ns.RenderHunt() end)
  return function() ns.RenderHunt() end
end
