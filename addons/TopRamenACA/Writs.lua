-- Top Ramen Commerce: Craftsman's Writs.
-- A writ is an item ("Craftsman's Writ: Shadow Goggles") that starts a daily quest: bring that crafted item
-- to a customer somewhere in the world for 75 / 125 / 200 rep (Journeyman / Expert / Artisan) and a coin pouch.
-- Since the Dec 8, 2026 hotfix each writ is a one-time quest (175 / 225 / 300 rep). This works out the true cost of each one you can still do:
--   the writ (free if it's in your bags) + the item (bags, then bought or made, whichever is cheaper) - the coin back
-- and learns the coin each tier really pays, which writs you've done, and the two one-time quests.

local _, ns = ...

local WRIT_PATTERN = "^Craftsman's Writ[:%-%s]+(.+)$"

---------------------------------------------------------------------------
-- learning: writs done, the one-time quests, and the coin each tier pays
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

-- the average coin a tier has paid you since the Dec 8 change (older payouts were the old amounts)
function ns.WritCoin(tier)
  local n, sum = 0, 0
  for _, e in ipairs(coinLog()) do
    if e.tier == tier and (e.t or 0) >= ns.WRIT_CHANGED then n, sum = n + 1, sum + e.c end
  end
  if n > 0 then return sum / n, n end
  return ns.WRIT_TIER[tier].coin, 0
end

local function questDone(q)
  if not q then return false end
  local f = (C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted) or IsQuestFlaggedCompleted
  if not f then return false end
  local ok, done = pcall(f, q)
  return ok and done and true or false
end

-- one-time since Dec 8: done for good. The game's own record is checked when we know the quest's ID;
-- entries from before the change were daily turn-ins and don't count.
function ns.WritDone(item)
  local e = writDone()[item]
  if type(e) ~= "table" then return false end
  if e.q and questDone(e.q) then return true end
  return (e.t or 0) >= ns.WRIT_CHANGED
end
ns.WritDoneToday = ns.WritDone -- older name

local function questsDone() local c = ns.char(); c.quests = c.quests or {}; return c.quests end
function ns.OneTimeDone(title)
  return questsDone()[title] ~= nil -- recorded when you turned it in
end

-- your level is below what the writ's tier needs
function ns.WritLocked(tier)
  local need = ns.WRIT_TIER[tier].level or 0
  return need > 0 and (UnitLevel and UnitLevel("player") or 60) < need, need
end

ns.on("QUEST_COMPLETE", function()
  local title = GetTitleText and GetTitleText() or ""
  for _, q in ipairs(ns.ONE_TIME) do
    if title == q.title then pending = { oneTime = title, t = GetTime() }; return end
  end
  local item = title:match(WRIT_PATTERN)
  local w = item and ns.WRIT_BY_NAME["Craftsman's Writ: " .. item]
  if not item then pending = nil; return end
  pending = { item = item, tier = w and w.tier, money = GetRewardMoney and GetRewardMoney() or 0, t = GetTime(), before = bagCounts() }
end)

ns.on("QUEST_TURNED_IN", function(questID, _, money)
  if not pending or GetTime() - pending.t > 120 then return end
  local p = pending
  pending = nil
  if p.oneTime then
    questsDone()[p.oneTime] = { t = time(), q = questID }
    ns.RecomputeSoon()
    return
  end
  writDone()[p.item] = { t = time(), q = questID }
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
        coin = coin, rep = ns.WRIT_TIER[w.tier].rep * mult, done = ns.WritDone(w.item) }
      r.locked, r.needLevel = ns.WritLocked(w.tier)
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
    r.selected = r.itemCost ~= nil and not r.done and not r.locked and (p == true)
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
      if r.gpr and not r.done and not r.locked and (not z.best or r.gpr < z.best) then z.best = r.gpr end
    end
  end
  table.sort(order, function(a, b)
    if (a.best ~= nil) ~= (b.best ~= nil) then return a.best ~= nil end
    if a.best and b.best and a.best ~= b.best then return a.best < b.best end
    return a.name < b.name
  end)
  return { rows = rows, zones = order }
end

-- writs worth doing for the goal: every one you can still do with cheaper rep than the receipt route,
-- and at least `minimum` of the cheapest (Special Deliveries wants 3) even if they cost more
function ns.PickWritsForGoal(minimum)
  local p = ns.plan
  if not (p and p.writs) then return 0, 0 end
  local limit = p.status.receiptGpr
  local usable = {}
  for _, r in ipairs(p.writs.rows) do
    r.selected = false
    ns.picks[r.key] = false
    if r.gpr ~= nil and not r.done and not r.locked then usable[#usable + 1] = r end
  end
  table.sort(usable, function(a, b) return a.gpr < b.gpr end)
  local rep, n = 0, 0
  for i, r in ipairs(usable) do
    if i <= (minimum or 0) or not limit or r.gpr <= limit then
      r.selected = true
      ns.picks[r.key] = true
      rep, n = rep + r.rep, n + 1
    end
  end
  return rep, n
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
