-- Top Ramen Commerce: the plan.
-- Favor: every crate (in your bags, and for sale) costed at its cheapest fill option - one tooltip line is
-- enough - using your bag stock first, then the cheapest auction house price levels. Ranked by gold per Favor.
-- Receipts: the cheapest Waylaid crates of any kind, to put a Forged Delivery Receipt on for reputation.

local _, ns = ...

ns.picks = {}   -- your ticks this session: [row key] = true / false (nil = the plan's own choice)
local FAVOR_PER_CRATE = 40   -- cheapest listings of each crate type considered for Favor
local RECEIPT_MAX = 200      -- cheapest crates considered for receipts
local PER_LISTING = 40

---------------------------------------------------------------------------
-- market: bag stock, then the cheapest price levels, then a flat price (estimate)
---------------------------------------------------------------------------
local function newMarket(bagCounts)
  local owned = {}
  for k, v in pairs(bagCounts or {}) do owned[k] = v end
  return { owned = owned, books = {} }
end

local function book(m, id)
  local b = m.books[id]
  if b then return b end
  b = { levels = {}, i = 1, used = 0 }
  local v = ns.vendorPrice and ns.vendorPrice(id)
  if v then b.vendor, b.flat, b.src = v, v, "vendor"; m.books[id] = b; return b end
  local p = ns.Prices.lookup(id)
  if p then
    b.src, b.t = p.src, p.t
    local old = time() - (p.t or 0) > (ns.settings().maxAge or 2) * 86400
    if p.l and #p.l >= 2 then
      for k = 1, #p.l, 2 do b.levels[#b.levels + 1] = { each = p.l[k], qty = p.l[k + 1] } end
    end
    b.flat = p.p        -- past the known levels, assume more at the cheapest price (an estimate)
    b.old = old
  end
  m.books[id] = b
  return b
end

-- the cost of qty of an item. commit = use up the stock and levels.
-- returns cost (nil = no price anywhere), estimate?, fromBags
local function priceQty(m, id, qty, commit)
  if not id then return nil, false, 0 end
  local owned = m.owned[id] or 0
  local fromBags = math.min(owned, qty)
  local need = qty - fromBags
  local b = book(m, id)
  if b.vendor then
    if commit then m.owned[id] = owned - fromBags end
    return need * b.vendor, false, fromBags
  end
  local i, used, cost, est = b.i, b.used, 0, b.old or false
  while need > 0 and b.levels[i] do
    local L = b.levels[i]
    local take = math.min(need, L.qty - used)
    cost = cost + take * L.each
    need = need - take
    used = used + take
    if used >= L.qty then i, used = i + 1, 0 end
  end
  if need > 0 then
    if not b.flat then return nil, false, fromBags end -- no price anywhere
    local last = b.levels[#b.levels]
    cost = cost + need * (last and last.each or b.flat)
    est = true
  end
  if commit then m.owned[id] = owned - fromBags; b.i, b.used = i, used end
  return cost, est, fromBags
end

function ns.ExpectedFavor(name, quality)
  local learned, n = ns.LearnedFavor(name)
  if learned then return learned, "seen " .. n .. "x" end
  local _, ti = ns.tierOf(name)
  -- Wowhead: Sealed Apprentice crates pay 5 (common) or 10 (uncommon); Journeyman 10 / 20
  return ((quality or 1) >= 2 and 10 or 5) * (ti or 1), "estimate"
end

-- the cost of crafting need of an item from the recipes you know: the cheapest recipe.
-- returns cost, estimate?, { recipe, crafts, reagents = { {id, name, qty, fromBags, cost, vendor} } }
local function craftCost(m, id, need, commit, pickRecipe)
  local recipes = ns.RecipesFor(id)
  if not recipes or need <= 0 then return nil end
  local best
  for _, rec in ipairs(recipes) do
    if not pickRecipe or rec == pickRecipe then
      local crafts = math.ceil(need / rec.yield)
      local total, est, parts, ok = 0, false, {}, true
      for _, rg in ipairs(rec.reagents) do
        local rid, qty = tonumber(rg.id), (rg.n or 1) * crafts
        local cost, e, fromBags = priceQty(m, rid, qty, commit)
        if not cost then ok = false; break end
        total, est = total + cost, est or e
        parts[#parts + 1] = { id = rid, name = ns.itemName(rid) or (rg.name ~= "" and rg.name) or ("item " .. rid),
          qty = qty, fromBags = fromBags, cost = cost, est = e, vendor = ns.vendorPrice(rid) and true or nil }
      end
      if ok and (not best or total < best.cost) then best = { cost = total, est = est, recipe = rec, crafts = crafts, reagents = parts } end
    end
  end
  if not best then return nil end
  return best.cost, best.est, best
end

-- one part of an option (e.g. 8 Bolt of Mageweave): from your bags, then bought or crafted, whichever is cheaper
local function partCost(m, id, qty, commit, plan)
  local allowCraft = ns.settings().craft ~= false
  if commit and plan then
    if plan.craft then
      local owned = m.owned[id] or 0
      local fromBags = math.min(owned, qty)
      m.owned[id] = owned - fromBags
      local cost, est, c = craftCost(m, id, qty - fromBags, true, plan.craft.recipe)
      return cost, est, fromBags, c
    end
    local cost, est, fromBags = priceQty(m, id, qty, true)
    return cost, est, fromBags, nil
  end
  local buy, est, fromBags = priceQty(m, id, qty, false)
  if allowCraft and id then
    local need = qty - fromBags
    local craft, cest, c = craftCost(m, id, need, false)
    if craft and (not buy or craft < buy) then
      if buy then c.buyCost = buy end
      return craft, cest, fromBags, c
    end
    if buy and craft then return buy, est, fromBags, nil, craft end
  end
  return buy, est, fromBags, nil
end

local function bestOption(m, def, commit)
  if not def or not def.options or #def.options == 0 then return nil end
  local best
  for _, opt in ipairs(def.options) do
    local total, est, comps, ok = 0, false, {}, true
    for _, c in ipairs(opt) do
      local qty = math.max(0, c.qty - (c.have or 0))
      if qty > 0 then
        local id = ns.idForName(c.name)
        local cost, e, fromBags, craft, craftAlt = partCost(m, id, qty, false)
        if not cost then ok = false; break end
        total, est = total + cost, est or e
        comps[#comps + 1] = { id = id, name = c.name, qty = qty, fromBags = fromBags, cost = cost, est = e,
          craft = craft, craftAlt = craftAlt }
      end
    end
    if ok and (not best or total < best.cost) then best = { cost = total, est = est, comps = comps } end
  end
  if best and commit then
    local total = 0
    for _, c in ipairs(best.comps) do
      local cost, e, fromBags, craft = partCost(m, c.id, c.qty, true, c)
      c.cost, c.est, c.fromBags = cost or c.cost, e, fromBags
      if c.craft and craft then craft.buyCost = c.craft.buyCost; c.craft = craft end
      total = total + (c.cost or 0)
    end
    best.cost = total
  end
  return best
end

---------------------------------------------------------------------------
-- standing
---------------------------------------------------------------------------
function ns.Status(bag)
  local rep = ns.rep()
  local favor = ns.favor()
  local per = ns.repPerReceipt()
  local toHonored = rep and rep.toHonored or 0
  -- the one-time quests (You're Hired!, Special Deliveries) still to do count toward the goal
  local questRep, questFavor, quests = 0, 0, {}
  for _, q in ipairs(ns.ONE_TIME or {}) do
    if not (ns.OneTimeDone and ns.OneTimeDone(q.title)) then
      questRep, questFavor = questRep + q.rep, questFavor + q.favor
      quests[#quests + 1] = q
    end
  end
  local afterQuests = math.max(0, toHonored - questRep)
  local need = math.ceil(afterQuests / per)              -- receipt turn-ins still to do
  local owned = bag and bag.receipts or 0              -- receipts not used yet
  local containers = bag and bag.containers or 0       -- receipts already on a crate, ready to hand in
  local toBuy = math.max(0, need - owned - containers)
  local favorNeeded = toBuy * ns.RECEIPT_COST
  return { rep = rep, favor = favor, perReceipt = per, toHonored = toHonored, receiptsNeeded = need,
    questRep = questRep, questFavor = questFavor, quests = quests, afterQuests = afterQuests,
    receiptsOwned = owned, containers = containers, receiptsToBuy = toBuy, favorNeeded = favorNeeded,
    cratesNeeded = math.max(0, need - containers),   -- Waylaid crates still to buy for receipts
    -- the Favor the one-time quests pay counts toward what you still need
    favorShort = math.max(0, favorNeeded - (favor or 0) - questFavor),
    canBuyNow = math.floor((favor or 0) / ns.RECEIPT_COST) }
end

---------------------------------------------------------------------------
-- compute
---------------------------------------------------------------------------
local function picked(row, default)
  local p = ns.picks[row.key]
  if p == nil then return default end
  return p
end

function ns.Compute()
  if ns.BuildRecipeIndex then ns.BuildRecipeIndex() end
  local bag = ns.scanBags(true)
  local st = ns.settings()
  local tips = {}
  local function crateLines(id)
    if tips[id] == nil then
      tips[id] = ns.tooltipLines("id", id)
      if #tips[id] <= 1 then pcall(ns.RequestItem, id); ns.itemsPending = true end
    end
    return tips[id]
  end

  local cands, seen = {}, {}
  local function add(c)
    local base = c.source .. "|" .. c.name
    seen[base] = (seen[base] or 0) + 1
    c.key = base .. "|" .. seen[base]
    cands[#cands + 1] = c
  end
  if st.includeBags then
    for _, c in ipairs(bag.waylaid) do
      for _ = 1, (c.count or 1) do
        add({ id = c.id, name = c.name, source = "bag", price = 0, quality = c.quality, lines = c.lines, link = c.link })
      end
    end
  end
  -- crates for sale: one entry per crate (a stack of 5 = 5 entries), cheapest first. Only the cheapest few
  -- of each kind are planned for Favor, and the cheapest RECEIPT_MAX overall for receipts.
  local listings = ns.Prices.crates()
  local all = {}
  for _, l in ipairs(listings.list or {}) do
    local name = l.name or ns.itemName(l.id)
    if name then
      for _ = 1, math.min(l.qty or 1, PER_LISTING) do
        all[#all + 1] = { id = l.id, name = name, price = l.each, quality = l.quality }
      end
    else
      pcall(ns.RequestItem, l.id); ns.itemsPending = true
    end
  end
  table.sort(all, function(a, b) return a.price < b.price end)
  local ahCrates, perKind = {}, {}
  for i, c in ipairs(all) do
    if i <= RECEIPT_MAX then ahCrates[#ahCrates + 1] = c end
    perKind[c.name] = (perKind[c.name] or 0) + 1
    if perKind[c.name] <= FAVOR_PER_CRATE then
      add({ id = c.id, name = c.name, source = "ah", price = c.price, quality = c.quality or ns.itemQuality(c.id) })
    end
  end

  -- pass 1: each crate on its own, to rank them
  local probe = newMarket(bag.counts)
  local defs, probes = {}, {}
  for _, c in ipairs(cands) do
    if c.lines then
      c.def = ns.GetCrateDef(c.name, c.lines) -- a bag crate: its own tooltip (it may be partly filled)
    else
      if defs[c.name] == nil then defs[c.name] = ns.GetCrateDef(c.name, crateLines(c.id)) or false end
      c.def = defs[c.name] or nil
    end
    if c.def and c.id then c.def.id = c.def.id or c.id end
    c.mf, c.mfSource = ns.ExpectedFavor(c.name, c.quality)
    local key = c.lines and c.key or c.name
    if probes[key] == nil then probes[key] = bestOption(probe, c.def, false) or false end
    local b = probes[key]
    if b then c.rank = (c.price + b.cost) / c.mf end
  end
  table.sort(cands, function(a, b)
    if a.source ~= b.source then return a.source == "bag" end -- your own crates get your materials first
    if a.rank and b.rank then return a.rank < b.rank end
    return a.rank ~= nil
  end)

  -- pass 2: in that order, so two crates can't count the same bag stock or listings
  local m = newMarket(bag.counts)
  local favor, planCost = {}, {}
  for _, c in ipairs(cands) do
    c.best = bestOption(m, c.def, true)
    if c.best then
      c.total = c.price + c.best.cost
      c.cpm = c.total / c.mf
      if planCost[c.name] == nil then planCost[c.name] = c.total end
    end
    favor[#favor + 1] = c
  end
  for k, v in pairs(planCost) do ns.lastPlanCost[k] = v end
  -- receipt goal bigger than what's listed: say so rather than guess
  table.sort(favor, function(a, b)
    if a.cpm and b.cpm then return a.cpm < b.cpm end
    if a.cpm or b.cpm then return a.cpm ~= nil end
    return a.name < b.name
  end)

  local status = ns.Status(bag)
  -- nothing is ticked until you tick it (or use Tick to goal / Tick makes)
  for _, c in ipairs(favor) do c.selected = c.best ~= nil and picked(c, false) end

  -- receipt crates: the cheapest Waylaid crates of any kind
  local receipt = {}
  for _, c in ipairs(ahCrates) do
    receipt[#receipt + 1] = { id = c.id, name = c.name, price = c.price, quality = c.quality }
  end
  local canUse = math.min(status.cratesNeeded, status.receiptsOwned + status.canBuyNow)
  local cum = 0
  for i, r in ipairs(receipt) do
    r.key = "r|" .. i
    cum = cum + r.price
    r.cum = cum
    r.selected = picked(r, false)
  end

  -- what Honored costs from here: the Favor still needed at the middle gold-per-Favor of the crates for sale,
  -- plus one cheap crate for every receipt
  local cpms = {}
  for _, c in ipairs(favor) do if c.cpm and c.source == "ah" then cpms[#cpms + 1] = c.cpm end end
  table.sort(cpms)
  local median = cpms[math.max(1, math.ceil(#cpms / 2))]
  status.goldForFavor = median and status.favorShort * median or nil
  if #receipt > 0 and status.cratesNeeded > 0 then
    local n = math.min(#receipt, status.cratesNeeded)
    status.goldForCrates = receipt[n].cum / n * status.cratesNeeded
  elseif status.cratesNeeded == 0 then
    status.goldForCrates = 0
  end
  status.canUseNow = canUse
  -- what one rep costs the receipt way: 15 Favor at the typical gold per Favor, plus a cheap crate
  if median and #receipt > 0 then
    local n = math.min(#receipt, math.max(1, status.cratesNeeded))
    status.receiptGpr = (ns.RECEIPT_COST * median + receipt[n].cum / n) / status.perReceipt
  end
  local writs = ns.ComputeWrits and ns.ComputeWrits(bag, newMarket, partCost, status) or nil

  ns.plan = { favor = favor, receipt = receipt, writs = writs, status = status, bag = bag, t = time(), cratesAt = listings.t }
  return ns.plan
end

function ns.Recompute()
  ns.Compute()
  ns.refresh()
end

-- for events that can fire in bursts (looting, bag sorting): at most once a second
local recomputeQueued = false
function ns.RecomputeSoon()
  if recomputeQueued then return end
  recomputeQueued = true
  C_Timer.After(1, function() recomputeQueued = false; ns.Recompute() end)
end

-- the three tick buttons
function ns.ClearPicks()
  wipe(ns.picks)
  for _, c in ipairs(ns.plan and ns.plan.favor or {}) do c.selected = false end
  for _, r in ipairs(ns.plan and ns.plan.receipt or {}) do r.selected = false end
  for _, r in ipairs(ns.plan and ns.plan.writs and ns.plan.writs.rows or {}) do r.selected = false end
  ns.refresh()
end

-- only the crates where at least one part is cheaper to make yourself
function ns.PickMakes()
  local n = 0
  for _, c in ipairs(ns.plan and ns.plan.favor or {}) do
    local make = false
    for _, comp in ipairs(c.best and c.best.comps or {}) do if comp.craft then make = true end end
    c.selected = make
    ns.picks[c.key] = make
    if make then n = n + 1 end
  end
  if n == 0 then
    ns.say(ns.craftData and "nothing is cheaper to make yourself right now." or
      "no recipes to check: open your profession windows in Top Ramen Crafting once.")
  end
  ns.refresh()
end

-- what Honored takes: the cheapest crates (gold per Favor) until the Favor you still need is covered,
-- and a cheap crate for every receipt you still need
function ns.PickGoal()
  local p = ns.plan
  if not p then return end
  local st = p.status
  -- writs first: every one you can still do that's cheaper rep than the receipt route
  -- (and the 3 cheapest regardless, while Special Deliveries is still to do)
  local wantWrits, wantCrates = 0, 0
  for _, q in ipairs(st.quests or {}) do
    if q.kind == "writs" then wantWrits = q.n elseif q.kind == "crates" then wantCrates = q.n end
  end
  local writRep, writN = 0, 0
  if ns.PickWritsForGoal then writRep, writN = ns.PickWritsForGoal(wantWrits) end
  local left = math.max(0, st.afterQuests - writRep)
  local need = math.ceil(left / st.perReceipt)
  local crates = math.max(0, need - st.containers)
  local favorShort = math.max(0, math.max(0, need - st.receiptsOwned - st.containers) * ns.RECEIPT_COST - (st.favor or 0) - (st.questFavor or 0))
  local mf, crates_ = 0, 0
  for _, c in ipairs(p.favor) do
    -- You're Hired! wants 3 stocked crates even if no Favor is needed
    local on = c.best ~= nil and (mf < favorShort or crates_ < wantCrates)
    if on then crates_ = crates_ + 1 end
    c.selected = on
    ns.picks[c.key] = on
    if on then mf = mf + c.mf end
  end
  for i, r in ipairs(p.receipt) do
    r.selected = i <= crates
    ns.picks[r.key] = r.selected
  end
  if (st.questRep or 0) > 0 then
    ns.say(("counting %d rep from the one-time quests still to do (%s)."):format(st.questRep,
      table.concat((function() local t = {} for _, q in ipairs(st.quests) do t[#t + 1] = q.title end return t end)(), ", ")))
  end
  if writRep > 0 then
    ns.say(("ticked %d writs worth %d rep, so %d receipt turn-ins are left."):format(writN, math.floor(writRep + 0.5), need))
  end
  if wantWrits > 0 and writN < wantWrits then
    ns.say(("Special Deliveries needs %d writs, but only %d can be done right now. Scan again later for more."):format(wantWrits, writN))
  end
  if favorShort > 0 and mf < favorShort then
    ns.say(("ticked every crate that can be filled: about %d Favor of the %d you still need. Scan again later for more crates."):format(math.floor(mf + 0.5), favorShort))
  end
  if st.toHonored <= 0 then ns.say("you're already Honored.")
  elseif need == 0 then ns.say("no receipts needed: the quests and writs ticked cover the rest of the way to Honored.")
  elseif #p.receipt < crates then
    ns.say(("ticked all %d crates for sale; you need %d for Honored. Scan again later for more."):format(#p.receipt, crates))
  end
  ns.refresh()
end

function ns.TogglePick(row)
  row.selected = not row.selected
  ns.picks[row.key] = row.selected
  ns.refresh()
end

---------------------------------------------------------------------------
-- shopping lists
---------------------------------------------------------------------------
function ns.FavorShopping()
  local list, total, mats, order, crafts, craftOrder = {}, 0, {}, {}, {}, {}
  local crates = {}
  local function addMat(id, name, buy, cost, vendor)
    if buy <= 0 then return end
    if not mats[name] then mats[name] = { qty = 0, cost = 0, id = id, vendor = vendor }; order[#order + 1] = name end
    mats[name].qty = mats[name].qty + buy
    mats[name].cost = mats[name].cost + (cost or 0)
  end
  for _, c in ipairs(ns.plan and ns.plan.favor or {}) do
    if c.selected and c.best then
      total = total + c.total
      if c.source == "ah" then crates[c.name] = (crates[c.name] or 0) + 1 end
      for _, comp in ipairs(c.best.comps) do
        if comp.craft then
          local key = comp.craft.recipe.name
          if not crafts[key] then
            crafts[key] = { name = key, prof = comp.craft.recipe.prof, crafts = 0, makes = comp.name, id = comp.id }
            craftOrder[#craftOrder + 1] = key
          end
          crafts[key].crafts = crafts[key].crafts + comp.craft.crafts
          for _, rg in ipairs(comp.craft.reagents) do addMat(rg.id, rg.name, rg.qty - rg.fromBags, rg.cost, rg.vendor) end
        else
          addMat(comp.id, comp.name, comp.qty - comp.fromBags, comp.cost, ns.vendorPrice and ns.vendorPrice(comp.id) and true or nil)
        end
      end
    end
  end
  local names = {}
  for name in pairs(crates) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do list[#list + 1] = { name = name, qty = crates[name], kind = "crate" } end
  for _, name in ipairs(order) do
    local e = mats[name]
    list[#list + 1] = { name = name, qty = e.qty, cost = e.cost, id = e.id, kind = e.vendor and "vendor" or "mat" }
  end
  local craftList = {}
  for _, k in ipairs(craftOrder) do craftList[#craftList + 1] = crafts[k] end
  return list, total, craftList
end

function ns.ReceiptShopping()
  local crates, total, ids = {}, 0, {}
  for _, r in ipairs(ns.plan and ns.plan.receipt or {}) do
    if r.selected then
      crates[r.name] = (crates[r.name] or 0) + 1
      ids[r.name] = r.id
      total = total + r.price
    end
  end
  local list = {}
  for name, n in pairs(crates) do list[#list + 1] = { name = name, qty = n, id = ids[name], kind = "crate" } end
  table.sort(list, function(a, b) return a.name < b.name end)
  return list, total
end

function ns.SendLists()
  local favorAll = ns.FavorShopping()
  local favorList = {}
  for _, e in ipairs(favorAll) do if e.kind ~= "vendor" then favorList[#favorList + 1] = e end end
  local receiptList = ns.ReceiptShopping()
  local made = false
  if #favorList > 0 then made = ns.createShoppingList("Top Ramen: Favor crates", favorList) or made end
  if #receiptList > 0 then made = ns.createShoppingList("Top Ramen: Receipt crates", receiptList) or made end
  local writAll = ns.WritShopping and ns.WritShopping() or {}
  local writList = {}
  for _, e in ipairs(writAll) do if e.kind ~= "vendor" then writList[#writList + 1] = e end end
  if #writList > 0 then made = ns.createShoppingList("Top Ramen: Writs", writList) or made end
  if #favorList == 0 and #receiptList == 0 and #writList == 0 then ns.say("nothing is ticked to buy.") end
  return made
end
