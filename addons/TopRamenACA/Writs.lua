-- Top Ramen Commerce: Craftsman's Writs.
-- A writ is an item ("Craftsman's Writ: Shadow Goggles") that starts a daily quest: bring that crafted item
-- to a customer somewhere in the world for 75 / 125 / 200 rep (Journeyman / Expert / Artisan) and a coin pouch.
-- Each named writ can be done once a day. This works out the true cost of each one you could do today:
--   the writ (free if it's in your bags) + the item (bags, then bought or made, whichever is cheaper) - the coin back
-- and learns the coin each tier really pays, and which writs you've already done today.

local _, ns = ...

local WRIT_PATTERN = "^Craftsman's Writ[:%-%s]+(.+)$"

---------------------------------------------------------------------------
-- learning: done today, and the coin each tier pays
---------------------------------------------------------------------------
local pending          -- the writ whose reward window is open
local pouch            -- { tier, before = bag counts, t } after a turn-in, to spot a coin pouch
local pouchOpen        -- { tier, t } when that pouch leaves your bags
local lastMoney

local function writDone() local c = ns.char(); c.writsDone = c.writsDone or {}; return c.writsDone end
local function coinLog() local h = ns.db().history; h.writCoin = h.writCoin or {}; return h.writCoin end

local function bagCounts()
  local t = {}
  for bag = 0, (NUM_BAG_SLOTS or 4) do
    for slot = 1, (ns.NumSlots and ns.NumSlots(bag) or 0) do
      local id, count = ns.slotInfo(bag, slot)
      if id then t[id] = (t[id] or 0) + (count or 1) end
    end
  end
  return t
end

local function addCoin(tier, c, how)
  if not tier or not c or c <= 0 then return end
  table.insert(coinLog(), { t = time(), tier = tier, c = c, how = how })
  ns.refresh()
end

function ns.WritCoin(tier)
  local n, sum = 0, 0
  for _, e in ipairs(coinLog()) do if e.tier == tier then n, sum = n + 1, sum + e.c end end
  if n > 0 then return sum / n, n end
  return ns.WRIT_TIER[tier].coin, 0
end

function ns.WritDoneToday(item)
  local u = writDone()[item]
  return u ~= nil and u > time()
end

ns.on("QUEST_COMPLETE", function()
  local title = GetTitleText and GetTitleText() or ""
  local item = title:match(WRIT_PATTERN)
  local w = item and ns.WRIT_BY_NAME["Craftsman's Writ: " .. item]
  if not item then pending = nil; return end
  pending = { item = item, tier = w and w.tier, money = GetRewardMoney and GetRewardMoney() or 0, t = GetTime(), before = bagCounts() }
end)

ns.on("QUEST_TURNED_IN", function(_, _, money)
  if not pending or GetTime() - pending.t > 120 then return end
  local p = pending
  pending = nil
  local reset = (GetQuestResetTime and GetQuestResetTime()) or 0
  writDone()[p.item] = time() + (reset > 0 and reset or 86400)
  local coin = (money and money > 0 and money) or (p.money > 0 and p.money) or nil
  if coin then addCoin(p.tier, coin, "reward")
  else pouch = { tier = p.tier, before = p.before, t = GetTime() } end -- paid with a pouch: watch for it
  ns.RecomputeSoon()
end)

ns.on("BAG_UPDATE_DELAYED", function()
  if not pouch then return end
  local now = bagCounts()
  if not pouch.ids then
    -- the first bag change after the turn-in: whatever is new is the pouch
    pouch.ids = {}
    for id, n in pairs(now) do if n > (pouch.before[id] or 0) then pouch.ids[id] = n end end
    if not next(pouch.ids) and GetTime() - pouch.t > 30 then pouch = nil end
    return
  end
  for id, n in pairs(pouch.ids) do
    if (now[id] or 0) < n then pouchOpen = { tier = pouch.tier, t = GetTime() }; pouch = nil; return end
  end
end)

ns.on("PLAYER_MONEY", function()
  local m = GetMoney and GetMoney() or 0
  if lastMoney and m > lastMoney and pouchOpen and GetTime() - pouchOpen.t < 5 then
    addCoin(pouchOpen.tier, m - lastMoney, "pouch")
    pouchOpen = nil
  end
  lastMoney = m
end)
ns.on("PLAYER_LOGIN", function() lastMoney = GetMoney and GetMoney() or 0 end)

---------------------------------------------------------------------------
-- the plan
---------------------------------------------------------------------------
-- market, partCost: the planner's (bag stock, then the cheapest of buying or making)
function ns.ComputeWrits(bag, newMarket, partCost, status)
  local mult = 1 + (ns.settings().legacyBonus or 0) / 100
  local m = newMarket(bag.counts)
  local rows = {}
  for _, w in ipairs(ns.WRITS) do
    local wid = ns.idForName(w.writ)
    local owned = wid and (bag.counts[wid] or 0) or 0
    local price
    if owned == 0 and wid then local p = ns.Prices.lookup(wid); price = p and p.p end
    if owned > 0 or price then
      local iid = ns.idForName(w.item) or (ns.recipeOutByName and ns.recipeOutByName[w.item])
      local coin = ns.WritCoin(w.tier)
      local r = { w = w, key = "w|" .. w.item, writId = wid, itemId = iid, owned = owned, price = price or 0,
        coin = coin, rep = ns.WRIT_TIER[w.tier].rep * mult, done = ns.WritDoneToday(w.item) }
      local cost, est, fromBags, craft, alt = partCost(m, iid, w.qty, false)
      if cost then
        r.itemCost, r.est, r.craft, r.craftAlt = cost, est, craft, alt
        r.net = r.price + cost - coin
        r.gpr = r.net / r.rep
      end
      rows[#rows + 1] = r
    end
  end
  -- cheapest first claims your bag stock (so two writs can't both count the same item)
  table.sort(rows, function(a, b)
    if (a.gpr ~= nil) ~= (b.gpr ~= nil) then return a.gpr ~= nil end
    return (a.gpr or 0) < (b.gpr or 0)
  end)
  for _, r in ipairs(rows) do
    if r.itemCost then
      local cost, est, fromBags, craft = partCost(m, r.itemId, r.w.qty, true, { craft = r.craft })
      r.itemCost, r.est, r.fromBags = cost or r.itemCost, est, fromBags or 0
      if r.craft and craft then craft.buyCost = r.craft.buyCost; r.craft = craft end
      r.net = r.price + r.itemCost - r.coin
      r.gpr = r.net / r.rep
    end
    local p = ns.picks[r.key]
    r.selected = r.itemCost ~= nil and not r.done and (p == true)
  end
  -- by zone: the zone with the cheapest rep first
  local zones, order = {}, {}
  for _, r in ipairs(rows) do
    local z = r.w.zone ~= "?" and r.w.zone or "Customer not confirmed"
    if not zones[z] then zones[z] = { name = z, rows = {} }; order[#order + 1] = zones[z] end
    table.insert(zones[z].rows, r)
  end
  for _, z in ipairs(order) do
    for _, r in ipairs(z.rows) do
      if r.gpr and not r.done and (not z.best or r.gpr < z.best) then z.best = r.gpr end
    end
  end
  table.sort(order, function(a, b)
    if (a.best ~= nil) ~= (b.best ~= nil) then return a.best ~= nil end
    if a.best and b.best and a.best ~= b.best then return a.best < b.best end
    return a.name < b.name
  end)
  return { rows = rows, zones = order }
end

-- writs worth doing for the goal: every one (not done today) with cheaper rep than the receipt route
function ns.PickWritsForGoal()
  local p = ns.plan
  if not (p and p.writs) then return 0 end
  local limit = p.status.receiptGpr
  local rep = 0
  for _, r in ipairs(p.writs.rows) do
    local on = r.gpr ~= nil and not r.done and (not limit or r.gpr <= limit)
    r.selected = on
    ns.picks[r.key] = on
    if on then rep = rep + r.rep end
  end
  return rep
end

function ns.WritShopping()
  local list, total, crafts, craftOrder, mats, order = {}, 0, {}, {}, {}, {}
  local function addMat(id, name, buy, cost, vendor)
    if buy <= 0 then return end
    if not mats[name] then mats[name] = { qty = 0, cost = 0, id = id, vendor = vendor }; order[#order + 1] = name end
    mats[name].qty, mats[name].cost = mats[name].qty + buy, mats[name].cost + (cost or 0)
  end
  for _, r in ipairs(ns.plan and ns.plan.writs and ns.plan.writs.rows or {}) do
    if r.selected then
      total = total + r.price + (r.itemCost or 0)
      if r.owned == 0 then list[#list + 1] = { name = r.w.writ, qty = 1, cost = r.price, id = r.writId, kind = "writ" } end
      if r.craft then
        local key = r.craft.recipe.name
        if not crafts[key] then crafts[key] = { name = key, prof = r.craft.recipe.prof, crafts = 0, id = r.itemId }; craftOrder[#craftOrder + 1] = key end
        crafts[key].crafts = crafts[key].crafts + r.craft.crafts
        for _, rg in ipairs(r.craft.reagents) do addMat(rg.id, rg.name, rg.qty - rg.fromBags, rg.cost, rg.vendor) end
      else
        addMat(r.itemId, r.w.item, r.w.qty - (r.fromBags or 0), r.itemCost, nil)
      end
    end
  end
  for _, name in ipairs(order) do
    local e = mats[name]
    list[#list + 1] = { name = name, qty = e.qty, cost = e.cost, id = e.id, kind = e.vendor and "vendor" or "item" }
  end
  local craftList = {}
  for _, k in ipairs(craftOrder) do craftList[#craftList + 1] = crafts[k] end
  return list, total, craftList
end
