-- Top Ramen Commerce: auction house prices.
--   Full scan:  every listing at once (the game allows it every 15 minutes, shared with Top Ramen Gear and Crafting:
--               a full scan either of them makes is read here too)
--   Quick scan: finds the Waylaid crates for sale, then searches each crate and each material they ask for (no cooldown)
-- Prices also come from Top Ramen Crafting's scans and Auctionator, whichever is freshest.
-- Read only: scanning never bids or buys.

local ADDON, ns = ...

local Prices = {}
ns.Prices = Prices

local FULL_SCAN_COOLDOWN = 15 * 60
local CHUNK = 1500         -- listings read per frame during a full scan
local QUICK_TIMEOUT = 4    -- seconds to wait for one search
local BROWSE_TIMEOUT = 8
local KEEP_UNITS, KEEP_LEVELS = 1000, 20
local FULL_WAIT_GUESS = 45

local scan = nil
local ahOpen = false
local events = CreateFrame("Frame")
local shared = _G.TopRamenAH or {}
_G.TopRamenAH = shared

local function after(sec, fn) if C_Timer then C_Timer.After(sec, fn) else fn() end end
local function refresh() ns.refresh() end
local function now() return GetTime and GetTime() or time() end

local function realmKey()
  local _, faction = UnitFactionGroup("player")
  return ((GetRealmName and GetRealmName()) or "?") .. "-" .. (faction or "")
end
local function realm()
  local d = ns.db().ah
  local k = realmKey()
  d[k] = d[k] or {}
  local r = d[k]
  r.items = r.items or {}
  r.crates = r.crates or { list = {} }
  return r
end
Prices.realm = realm

-- levels { {each, qty}, ... } -> flat, cheapest first: { each1, qty1, each2, qty2, ... } (as Top Ramen Crafting keeps them)
local function compactLevels(levels)
  if not levels then return nil end
  table.sort(levels, function(a, b) return a[1] < b[1] end)
  local flat, units = {}, 0
  for _, lv in ipairs(levels) do
    if #flat >= KEEP_LEVELS * 2 or units >= KEEP_UNITS then break end
    local n = #flat
    if n > 0 and flat[n - 1] == lv[1] then flat[n] = flat[n] + lv[2]
    else flat[n + 1] = lv[1]; flat[n + 2] = lv[2] end
    units = units + lv[2]
  end
  return flat
end

local function record(id, price, qty, t, levels)
  if not id or not price or price <= 0 then return end
  realm().items[id] = { p = math.floor(price + 0.5), q = qty, t = t or time(), l = compactLevels(levels) }
end

---------------------------------------------------------------------------
-- lookups
---------------------------------------------------------------------------
local function fromCrafting(id)
  local d = TopRamenCraftDB
  if type(d) ~= "table" or type(d.ah) ~= "table" then return nil end
  local r = d.ah[realmKey()]
  local e = r and r.items and r.items[id]
  if type(e) == "table" and e.p and e.p > 0 then return { p = e.p, t = e.t or 0, l = e.l, src = "Top Ramen Crafting" } end
end

local function fromAuctionator(id)
  local api = ns.auctionator()
  if not api or not api.GetAuctionPriceByItemID then return nil end
  local ok, p = pcall(api.GetAuctionPriceByItemID, ADDON, id)
  if not ok or type(p) ~= "number" or p <= 0 then return nil end
  local age = 1
  if api.GetAuctionAgeByItemID then
    local ok2, a = pcall(api.GetAuctionAgeByItemID, ADDON, id)
    if ok2 and type(a) == "number" then age = a end
  end
  -- Auctionator only knows the day: count it as the middle of that day
  return { p = p, t = time() - age * 86400 - 43200, src = "Auctionator" }
end

-- the freshest price we know for an item: { p = copper each, t = when, l = flat levels or nil, src }
function Prices.lookup(id)
  if not id then return nil end
  local best
  local e = realm().items[id]
  if e and e.p then best = { p = e.p, t = e.t or 0, l = e.l, src = "Top Ramen Commerce" } end
  for _, cand in ipairs({ fromCrafting(id), fromAuctionator(id) }) do
    if cand and (not best or cand.t > best.t + 60) then best = cand end
  end
  return best
end

-- Waylaid crates for sale, from the last full or quick scan: { t, list = { {id, name, each, qty, quality}, ... } }
function Prices.crates() return realm().crates end

function Prices.isAHOpen() return ahOpen or (AuctionHouseFrame and AuctionHouseFrame:IsShown()) or false end
function Prices.isScanning() return scan ~= nil end

function Prices.progress()
  if not scan then return nil end
  if scan.kind == "quick" then
    if scan.browsing then return 0.05 end
    return 0.1 + 0.9 * (scan.done or 0) / math.max(1, scan.total or 1)
  end
  if not scan.total then return math.min(0.49, 0.5 * (now() - (scan.clock or now())) / FULL_WAIT_GUESS) end
  return 0.5 + 0.5 * (scan.done or 0) / math.max(1, scan.total)
end

function Prices.lastScanAt()
  local r = realm()
  local t = math.max(r.fullScanAt or 0, r.quickScanAt or 0)
  return t > 0 and t or nil
end

-- "ok" (15 min or less), "aging" (up to a day), "old"
function Prices.freshness()
  local t = Prices.lastScanAt()
  if not t then return "old" end
  local age = time() - t
  if age <= 15 * 60 then return "ok" end
  if age <= 24 * 3600 then return "aging" end
  return "old"
end

function Prices.fullScanWait()
  local last = math.max(realm().lastFullAttempt or 0, shared.tried or 0)
  if last == 0 then return 0 end
  return math.max(0, FULL_SCAN_COOLDOWN - (time() - last))
end

function Prices.statusText()
  if scan then
    if scan.kind == "full" then
      if scan.total then return ("Full scan: reading listings %d of %d..."):format(scan.done or 0, scan.total) end
      return "Full scan: waiting for the auction house to send every listing (up to a minute)..."
    end
    if scan.browsing then return "Quick scan: finding Waylaid crates for sale..." end
    return ("Quick scan: %d of %d searches..."):format(scan.done or 0, scan.total or 0)
  end
  local r = realm()
  local parts = {}
  if r.fullScanAt then parts[#parts + 1] = "full scan " .. ns.ago(r.fullScanAt) end
  if r.quickScanAt then parts[#parts + 1] = "quick scan " .. ns.ago(r.quickScanAt) end
  if #parts == 0 then return "No scan yet: open the auction house and click the AH Database box." end
  local line = "Prices: " .. table.concat(parts, ", ")
  local wait = Prices.fullScanWait()
  if wait > 0 then line = line .. "; next full scan in " .. math.ceil(wait / 60) .. " min" end
  return line
end

---------------------------------------------------------------------------
-- full scan
---------------------------------------------------------------------------
local function finishScan(msg)
  scan = nil
  if not ahOpen then events:UnregisterEvent("REPLICATE_ITEM_LIST_UPDATE") end
  for _, e in ipairs({ "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED",
                       "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" }) do
    pcall(events.UnregisterEvent, events, e)
  end
  if msg then ns.say(msg) end
  if ns.Recompute then ns.Recompute() else refresh() end
end

local function readReplicate()
  local A = C_AuctionHouse
  local total = A.GetNumReplicateItems() or 0
  scan.total, scan.done = total, 0
  local best, qty, byPrice, crates, names = {}, {}, {}, {}, {}
  local i = 0 -- listings are numbered from 0
  local function step()
    if not scan then return end
    local stop = math.min(total, i + CHUNK)
    while i < stop do
      local name, _, count, quality, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = A.GetReplicateItemInfo(i)
      if itemID and (buyout or 0) > 0 and (count or 0) > 0 then
        local each = buyout / count
        if not best[itemID] or each < best[itemID] then best[itemID] = each end
        qty[itemID] = (qty[itemID] or 0) + count
        local m = byPrice[itemID]
        if not m then m = {}; byPrice[itemID] = m end
        local ec = math.floor(each + 0.5)
        m[ec] = (m[ec] or 0) + count
        if name and name ~= "" then
          names[name] = itemID
          if ns.isWaylaid(name) then
            crates[#crates + 1] = { id = itemID, name = name, each = ec, qty = count, quality = quality }
          end
        end
      end
      i = i + 1
    end
    scan.done = i
    if i < total then refresh(); after(0, step); return end
    local t, items = time(), 0
    for id, p in pairs(best) do
      local levels = {}
      for price, n in pairs(byPrice[id] or {}) do levels[#levels + 1] = { price, n } end
      record(id, p, qty[id], t, levels)
      items = items + 1
    end
    for name, id in pairs(names) do ns.learnId(name, id) end
    local r = realm()
    r.fullScanAt = t
    r.crates = { t = t, list = crates }
    finishScan(((scan and scan.passive) and "prices updated from another Top Ramen full scan: %d listings, %d items, %d Waylaid crates."
      or "full scan done: %d listings, %d items, %d Waylaid crates for sale."):format(total, items, #crates))
  end
  step()
end

function Prices.fullScan()
  local A = C_AuctionHouse
  if not (A and A.ReplicateItems) then ns.say("this version of the game has no full auction house scan."); return end
  if not Prices.isAHOpen() then ns.say("open the auction house first, then click the AH Database box."); return end
  if scan then ns.say("a scan is already running."); return end
  local wait = Prices.fullScanWait()
  if wait > 0 then
    -- Top Ramen Gear or Crafting scanned since our last full scan: its results are still here to read
    if (shared.tried or 0) > (realm().fullScanAt or 0) and (A.GetNumReplicateItems() or 0) > 0 then
      scan = { kind = "full", passive = true }
      ns.say("using the full scan another Top Ramen addon made " .. ns.ago(shared.tried) .. ".")
      readReplicate()
      return
    end
    ns.say("the game only allows a full scan every 15 minutes. Next one in " .. math.ceil(wait / 60) ..
      " min. Running a quick scan of just the crates and their materials instead.")
    Prices.quickScan()
    return
  end
  scan = { kind = "full", clock = now() }
  local mine = scan
  realm().lastFullAttempt = time()
  shared.tried = time()
  events:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE")
  ns.say("full scan started. It can take up to a minute; keep the auction house open.")
  local ok, err = pcall(A.ReplicateItems)
  if not ok then finishScan("full scan failed: " .. tostring(err)); return end
  refresh()
  after(90, function()
    if scan and scan == mine and not scan.total then
      realm().lastFullAttempt = nil
      finishScan("the auction house didn't send the full scan. It may still be on its 15-minute cooldown; try a quick scan.")
    end
  end)
end
ns.FullScan = Prices.fullScan

---------------------------------------------------------------------------
-- quick scan: browse for crates, then one search per crate and per material
---------------------------------------------------------------------------
local quickNext

local function quickResult(id, levels)
  if not scan or scan.kind ~= "quick" or scan.current ~= id then return end
  local job = scan.list[scan.done + 1]
  scan.current = nil
  scan.done = scan.done + 1
  if levels then scan.answered[id] = true end -- the auction house replied (even if nothing is listed)
  if levels and #levels > 0 then
    local bestEach, qty = nil, 0
    for _, lv in ipairs(levels) do
      qty = qty + lv[2]
      if not bestEach or lv[1] < bestEach then bestEach = lv[1] end
    end
    record(id, bestEach, qty, nil, levels)
    scan.found = scan.found + 1
    if job and job.crate then
      local name = ns.itemName(id) or job.name
      for _, lv in ipairs(levels) do
        scan.crates[#scan.crates + 1] = { id = id, name = name, each = lv[1], qty = lv[2], quality = ns.itemQuality(id) }
      end
    end
  end
  refresh()
  after(0.1, quickNext)
end

local function finishQuick()
  local r = realm()
  r.quickScanAt = time()
  -- crates the auction house answered for replace their old listings; the rest (timed out) keep theirs
  local searched = {}
  for _, job in ipairs(scan.list) do if job.crate and scan.answered[job.id] then searched[job.id] = true end end
  local list = {}
  for _, c in ipairs(r.crates.list or {}) do if not searched[c.id] then list[#list + 1] = c end end
  for _, c in ipairs(scan.crates) do list[#list + 1] = c end
  r.crates = { t = time(), list = list }
  finishScan(("quick scan done: %d of %d searches found listings."):format(scan.found, scan.total))
end

quickNext = function()
  if not scan or scan.kind ~= "quick" then return end
  if not Prices.isAHOpen() then finishScan("quick scan stopped: the auction house closed."); return end
  local A = C_AuctionHouse
  if scan.done >= scan.total then finishQuick(); return end
  if A.IsThrottledMessageSystemReady and not A.IsThrottledMessageSystemReady() then after(0.3, quickNext); return end
  local job = scan.list[scan.done + 1]
  local id = job.id
  scan.current = id
  local mine = scan
  after(QUICK_TIMEOUT, function() if scan and scan == mine and scan.current == id then quickResult(id, nil) end end)
  local ok = pcall(A.SendSearchQuery, A.MakeItemKey(id), {}, true)
  if not ok then quickResult(id, nil) end
end

-- the material item IDs every crate we know asks for (bag crates and crates on the AH)
local function materialIDs(crateNames)
  local ids, missing = {}, {}
  for name in pairs(crateNames) do
    local def = ns.GetCrateDef(name)
    for _, opt in ipairs(def and def.options or {}) do
      for _, c in ipairs(opt) do
        local id = ns.idForName(c.name)
        if id then
          ids[id] = true
          if ns.CraftReagentIDs then for _, rid in ipairs(ns.CraftReagentIDs(id)) do ids[rid] = true end end
        else missing[c.name] = true end
      end
    end
  end
  return ids, missing
end

local function startSearches(crateIDs)
  local names = {}
  for id in pairs(crateIDs) do
    local n = ns.itemName(id)
    if n then names[n] = true; ns.GetCrateDef(n, ns.tooltipLines("id", id)); ns.learnId(n, id) end
  end
  if ns.BuildRecipeIndex then ns.BuildRecipeIndex() end
  local bag = ns.scanBags(true)
  for _, c in ipairs(bag.waylaid) do names[c.name] = true; ns.GetCrateDef(c.name, c.lines) end
  local mats, missing = materialIDs(names)
  -- items the writs you could do ask for (writs in your bags, and the cheapest 40 for sale)
  local writs = {}
  for _, w in ipairs(ns.WRITS or {}) do
    local wid = ns.idForName(w.writ)
    local mine = wid and (bag.counts[wid] or 0) > 0
    local p = wid and Prices.lookup(wid)
    if mine or p then writs[#writs + 1] = { w = w, price = mine and 0 or p.p } end
  end
  table.sort(writs, function(a, b) return a.price < b.price end)
  for i = 1, math.min(40, #writs) do
    local w = writs[i].w
    local iid = ns.idForName(w.item) or (ns.recipeOutByName and ns.recipeOutByName[w.item])
    if iid then
      mats[iid] = true
      if ns.CraftReagentIDs then for _, rid in ipairs(ns.CraftReagentIDs(iid)) do mats[rid] = true end end
    end
  end
  local list = {}
  for id in pairs(crateIDs) do list[#list + 1] = { id = id, crate = true, name = ns.itemName(id) } end
  for id in pairs(mats) do if not crateIDs[id] then list[#list + 1] = { id = id } end end
  scan.list, scan.total, scan.done, scan.found, scan.browsing = list, #list, 0, 0, nil
  local miss = {}
  for n in pairs(missing) do miss[#miss + 1] = n end
  if #miss > 0 then
    ns.say("couldn't search for " .. table.concat(miss, ", ") .. " yet (the game hasn't told us its item ID). A full scan finds them.")
  end
  if scan.total == 0 then finishQuick(); return end
  events:RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED")
  events:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")
  refresh()
  quickNext()
end

local function browse(text)
  local A = C_AuctionHouse
  pcall(events.RegisterEvent, events, "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
  pcall(events.RegisterEvent, events, "AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
  local mine = scan
  local ok = pcall(A.SendBrowseQuery, { searchString = text, sorts = {}, filters = {} })
  if not ok then return false end
  local stage = scan.stage
  after(BROWSE_TIMEOUT, function() if scan == mine and scan.browsing and scan.stage == stage and Prices.finishBrowse then Prices.finishBrowse() end end)
  return true
end

local function finishBrowse()
  if not scan or not scan.browsing then return end
  local A = C_AuctionHouse
  local ok, results = pcall(A.GetBrowseResults)
  results = ok and results or {}
  if scan.stage == "crates" then
    scan.crateIDs = {}
    for _, r in ipairs(results) do
      local id = r.itemKey and r.itemKey.itemID
      local name = id and ns.itemName(id)
      if id and (not name or ns.isWaylaid(name)) then scan.crateIDs[id] = true end
    end
    for _, c in ipairs(realm().crates.list or {}) do scan.crateIDs[c.id] = true end
    -- next: the writs for sale (the browse gives each one's lowest price)
    scan.stage = "writs"
    if A.SendBrowseQuery and browse("Craftsman's Writ") then return end
  elseif scan.stage == "writs" then
    for _, r in ipairs(results) do
      local id = r.itemKey and r.itemKey.itemID
      if id and (r.minPrice or 0) > 0 then
        record(id, r.minPrice, r.totalQuantity)
        local name = ns.itemName(id)
        if name then ns.learnId(name, id) end
      end
    end
  end
  pcall(events.UnregisterEvent, events, "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
  pcall(events.UnregisterEvent, events, "AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
  startSearches(scan.crateIDs or {})
end
Prices.finishBrowse = finishBrowse

function Prices.quickScan()
  local A = C_AuctionHouse
  if not (A and A.SendSearchQuery and A.MakeItemKey) then ns.say("this version of the game has no auction house search."); return end
  if not Prices.isAHOpen() then ns.say("open the auction house first, then run a scan."); return end
  if scan then ns.say("a scan is already running."); return end
  scan = { kind = "quick", browsing = true, stage = "crates", crates = {}, list = {}, answered = {}, total = 0, done = 0, found = 0 }
  ns.say("quick scan: finding Waylaid crates and writs, then pricing the crates and their materials...")
  if not (A.SendBrowseQuery and browse("Waylaid")) then finishBrowse() end
  refresh()
end
ns.QuickScan = Prices.quickScan

---------------------------------------------------------------------------
-- events
---------------------------------------------------------------------------
for _, e in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED" }) do pcall(events.RegisterEvent, events, e) end
events:SetScript("OnEvent", function(_, event, arg1)
  local A = C_AuctionHouse
  if event == "AUCTION_HOUSE_SHOW" then
    ahOpen = true
    pcall(events.RegisterEvent, events, "REPLICATE_ITEM_LIST_UPDATE")
    shared.tried = math.max(shared.tried or 0, realm().lastFullAttempt or 0)
    refresh()
  elseif event == "AUCTION_HOUSE_CLOSED" then
    ahOpen = false
    if scan then finishScan(scan.kind == "full" and "full scan stopped: the auction house closed." or "quick scan stopped: the auction house closed.")
    else events:UnregisterEvent("REPLICATE_ITEM_LIST_UPDATE"); refresh() end
  elseif event == "REPLICATE_ITEM_LIST_UPDATE" then
    if scan and scan.kind == "full" and not scan.total then
      if not scan.pending then
        scan.pending = true
        after(2, function() if scan and scan.kind == "full" and not scan.total then readReplicate() end end)
      end
    elseif not scan and (shared.tried or 0) > (realm().fullScanAt or 0) and time() - (shared.tried or 0) < 600 then
      -- Top Ramen Gear or Crafting asked for a full scan: read it too once it has all arrived
      scan = { kind = "full", passive = true }
      after(2, function() if scan and scan.passive and not scan.total then readReplicate() end end)
    end
  elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
    if scan and scan.browsing then
      if A.HasFullBrowseResults and not A.HasFullBrowseResults() and A.RequestMoreBrowseResults then
        pcall(A.RequestMoreBrowseResults)
      else
        after(0.3, finishBrowse)
      end
    end
  elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
    local id = arg1
    if scan and scan.kind == "quick" and scan.current == id then
      local levels = {}
      for i = 1, (A.GetNumCommoditySearchResults(id) or 0) do
        local r = A.GetCommoditySearchResultInfo(id, i)
        if r and (r.unitPrice or 0) > 0 then levels[#levels + 1] = { r.unitPrice, r.quantity or 1 } end
      end
      quickResult(id, levels)
    end
  elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
    local key = arg1
    local id = type(key) == "table" and key.itemID
    if scan and scan.kind == "quick" and id and scan.current == id then
      local levels = {}
      for i = 1, (A.GetNumItemSearchResults(key) or 0) do
        local r = A.GetItemSearchResultInfo(key, i)
        if r and (r.buyoutAmount or 0) > 0 then
          levels[#levels + 1] = { math.floor(r.buyoutAmount / math.max(1, r.quantity or 1) + 0.5), r.quantity or 1 }
        end
      end
      quickResult(id, levels)
    end
  end
end)
