-- Top Ramen Commerce: learns from your turn-ins.
-- Watches your bags, Merchant's Favor and reputation: which Waylaid crate became which Sealed crate,
-- how much Favor it paid at Marcy Baker, what it cost you, and the rep each receipt crate gave.

local _, ns = ...

local MATCH_WINDOW = 15     -- seconds between a sealed crate leaving your bags and the Favor arriving
local pendingFavor, pendingSealedGone = {}, {}
local snap, lastFavor, lastReceiptUsed, lastWaylaidGone, lastContainerGone
ns.lastPlanCost = {}        -- [waylaid crate name] = what the plan says filling it costs (set by the planner)

local function snapshot()
  local s = { waylaid = {}, sealed = {}, receipts = 0, containers = 0 }
  for bag = 0, (NUM_BAG_SLOTS or 4) do
    for slot = 1, (ns.NumSlots and ns.NumSlots(bag) or 0) do
      local id, count, link, quality = ns.slotInfo(bag, slot)
      local name = link and ns.nameFromLink(link)
      if name then
        count = count or 1
        if name == ns.RECEIPT_NAME then
          s.receipts = s.receipts + count
        elseif name == ns.CONTAINER_NAME then
          s.containers = s.containers + count
        elseif ns.isSealed(name) then
          local key = name .. "|" .. (quality or 1)
          s.sealed[key] = (s.sealed[key] or 0) + count
        elseif ns.isWaylaid(name) then
          s.waylaid[name] = (s.waylaid[name] or 0) + count
        end
      end
    end
  end
  return s
end

local function matchFavor()
  local t = GetTime()
  local h = ns.db().history
  local origins = ns.char().origins
  local i = 1
  while i <= #pendingFavor do
    local pf = pendingFavor[i]
    local hit
    for j, sg in ipairs(pendingSealedGone) do
      if math.abs(sg.t - pf.t) <= MATCH_WINDOW then hit = j; break end
    end
    if hit then
      local sg = table.remove(pendingSealedGone, hit)
      local q = origins[sg.key]
      local origin = q and table.remove(q, 1)
      table.insert(h.turnins, { t = time(), sealed = sg.key, origin = origin and origin.from, cost = origin and origin.cost, mf = pf.amt })
      table.remove(pendingFavor, i)
      ns.refresh()
    elseif t - pf.t > MATCH_WINDOW then
      table.insert(h.otherFavor, { t = time(), mf = pf.amt })   -- writs, quests and so on
      table.remove(pendingFavor, i)
    else
      i = i + 1
    end
  end
  local j = 1
  while j <= #pendingSealedGone do
    if t - pendingSealedGone[j].t > MATCH_WINDOW * 2 then table.remove(pendingSealedGone, j) else j = j + 1 end
  end
end

local function addFavor(amt)
  if amt and amt > 0 then
    table.insert(pendingFavor, { t = GetTime(), amt = amt })
    matchFavor()
  end
end

local function checkFavor()
  local f = ns.favor()
  if not f then return end
  if lastFavor and f > lastFavor then addFavor(f - lastFavor) end
  lastFavor = f
end

local function bagsChanged()
  local new, old = snapshot(), snap
  snap = new
  if not old then return end
  local t = GetTime()
  local origins = ns.char().origins
  local wDec, sInc, sDec = {}, {}, {}
  for k, v in pairs(old.waylaid) do local d = v - (new.waylaid[k] or 0); if d > 0 then wDec[k] = d end end
  for k, v in pairs(new.sealed) do local d = v - (old.sealed[k] or 0); if d > 0 then sInc[k] = d end end
  for k, v in pairs(old.sealed) do local d = v - (new.sealed[k] or 0); if d > 0 then sDec[k] = d end end
  local receiptUsed = new.receipts < old.receipts

  -- a Waylaid crate turning into a Sealed crate is a fill
  for key, n in pairs(sInc) do
    for _ = 1, n do
      local from = next(wDec)
      local cost = from and ns.lastPlanCost[from] or nil
      table.insert(ns.db().history.fills, { t = time(), from = from, sealed = key, receipt = receiptUsed or nil, cost = cost })
      origins[key] = origins[key] or {}
      table.insert(origins[key], { from = from, cost = cost, receipt = receiptUsed or nil })
      if from then wDec[from] = wDec[from] - 1; if wDec[from] <= 0 then wDec[from] = nil end end
    end
  end
  if receiptUsed then lastReceiptUsed = t end
  -- a Notarized Shipping Container handed in is a receipt turn-in (its rep follows)
  if new.containers < old.containers then lastContainerGone = t end
  if new.containers > old.containers then
    table.insert(ns.db().history.fills, { t = time(), from = next(wDec), receipt = true, container = true })
    local from = next(wDec)
    if from then wDec[from] = wDec[from] - 1; if wDec[from] <= 0 then wDec[from] = nil end end
  end
  if next(wDec) then lastWaylaidGone = t end -- a crate gone with no sealed crate in its place: likely a receipt turn-in
  for key, n in pairs(sDec) do
    for _ = 1, n do table.insert(pendingSealedGone, { t = t, key = key }) end
  end
  matchFavor()
end

-- "Reputation with %s increased by %d." -> a Lua pattern
local function toPattern(fmt)
  if type(fmt) ~= "string" then return nil end
  local p = fmt:gsub("%%%d%$s", "%%s"):gsub("%%%d%$d", "%%d")
  p = p:gsub("%%s", "\001"):gsub("%%d", "\002")
  p = p:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
  p = p:gsub("\001", "(.+)"):gsub("\002", "(%%d+)")
  return "^" .. p
end
local REP_P = toPattern(FACTION_STANDING_INCREASED)

local function repMessage(msg)
  if type(msg) ~= "string" then return end
  local faction, amt
  if REP_P then faction, amt = msg:match(REP_P) end
  if not faction then faction, amt = msg:match("with (.-) increased by (%d+)") end
  if not faction then faction, amt = msg:match("^Your (.-) reputation has increased by (%d+)") end
  if not faction or not ns.FACTIONS[faction] then return end
  local t = GetTime()
  local viaReceipt = (lastContainerGone and t - lastContainerGone < 15)
    or (lastReceiptUsed and t - lastReceiptUsed < 120) or (lastWaylaidGone and t - lastWaylaidGone < 10)
  table.insert(ns.db().history.rep, { t = time(), amt = tonumber(amt), receipt = viaReceipt or nil })
  ns.refresh()
end

ns.on("PLAYER_LOGIN", function()
  snap = snapshot()
  lastFavor = ns.favor()
  C_Timer.NewTicker(5, matchFavor)
end)
ns.on("BAG_UPDATE_DELAYED", function() bagsChanged(); checkFavor(); if ns.BagsChanged then ns.BagsChanged() end end)
ns.on("CURRENCY_DISPLAY_UPDATE", function() checkFavor(); ns.refresh() end)
ns.on("QUEST_TURNED_IN", function() checkFavor(); C_Timer.After(1, function() bagsChanged(); checkFavor() end) end)
ns.on("CHAT_MSG_COMBAT_FACTION_CHANGE", repMessage)
ns.on("UPDATE_FACTION", function() ns.refresh() end)
-- only if the currency API can't read Merchant's Favor on this client
ns.on("CHAT_MSG_CURRENCY", function(msg)
  if not ns.favor() and type(msg) == "string" and msg:find(ns.CURRENCY_NAME, 1, true) then
    addFavor(tonumber(msg:match("x(%d+)")) or 1)
  end
end)

---------------------------------------------------------------------------
-- what the history says
---------------------------------------------------------------------------
function ns.Insights()
  local h = ns.db().history
  local groups, order = {}, {}
  local totalMF = 0
  for _, t in ipairs(h.turnins) do
    local key = t.origin or ("(unknown) " .. ((t.sealed or "?"):gsub("|.*", "")))
    local e = groups[key]
    if not e then e = { key = key, n = 0, mf = 0, cost = 0, nCost = 0, mfCost = 0 }; groups[key] = e; order[#order + 1] = key end
    e.n, e.mf = e.n + 1, e.mf + t.mf
    e.min = math.min(e.min or t.mf, t.mf)
    e.max = math.max(e.max or t.mf, t.mf)
    if t.cost then e.cost, e.nCost, e.mfCost = e.cost + t.cost, e.nCost + 1, e.mfCost + t.mf end
    totalMF = totalMF + t.mf
  end
  local list = {}
  for _, k in ipairs(order) do
    local e = groups[k]
    e.avg = e.mf / e.n
    e.cpm = e.mfCost > 0 and (e.cost / e.mfCost) or nil
    list[#list + 1] = e
  end
  table.sort(list, function(a, b)
    if a.cpm and b.cpm then return a.cpm < b.cpm end
    if a.cpm or b.cpm then return a.cpm ~= nil end
    return a.avg > b.avg
  end)
  local byQuality = {}
  for _, t in ipairs(h.turnins) do
    local q = tonumber((t.sealed or ""):match("|(%d+)$")) or 1
    local b = byQuality[q] or { n = 0, mf = 0 }
    b.n, b.mf = b.n + 1, b.mf + t.mf
    byQuality[q] = b
  end
  local repTotal, receiptRep, receiptN = 0, 0, 0
  for _, r in ipairs(h.rep) do
    repTotal = repTotal + (r.amt or 0)
    if r.receipt then receiptRep, receiptN = receiptRep + (r.amt or 0), receiptN + 1 end
  end
  local otherMF = 0
  for _, o in ipairs(h.otherFavor) do otherMF = otherMF + o.mf end
  return { groups = list, byQuality = byQuality, totalMF = totalMF, turnins = #h.turnins, fills = #h.fills,
    otherMF = otherMF, repTotal = repTotal, repN = #h.rep, receiptRep = receiptRep, receiptN = receiptN }
end

-- the average Favor a Waylaid crate paid (nil until one has been turned in)
function ns.LearnedFavor(name)
  local n, sum = 0, 0
  for _, t in ipairs(ns.db().history.turnins) do
    if t.origin == name then n, sum = n + 1, sum + t.mf end
  end
  if n > 0 then return sum / n, n end
end
