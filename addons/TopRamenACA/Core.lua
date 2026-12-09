-- Top Ramen Commerce: the Azeroth Commerce Authority (Durotar Supply and Logistics for the Horde).
-- Finds the cheapest Waylaid Crates to fill for Merchant's Favor, and the cheapest crates to put
-- a Forged Delivery Receipt on for reputation, then hands the shopping to Auctionator.
-- Read only at the auction house: it never bids or buys.

local ADDON, ns = ...

ns.VERSION = "0.7.0"

-- game data (Wowhead's Forever guide, Nov 2026)
ns.CURRENCY_ID     = 3402                     -- Merchant's Favor
ns.CURRENCY_NAME   = "Merchant's Favor"
ns.RECEIPT_NAME    = "Forged Delivery Receipt"
ns.CONTAINER_NAME  = "Notarized Shipping Container" -- a Waylaid crate with a receipt on it, ready for rep
ns.RECEIPT_COST    = 15                       -- Merchant's Favor each (Uncertified Scribe, needs Friendly)
ns.REP_PER_RECEIPT = 50                       -- rep per receipt crate, before the Legacy bonus
ns.FACTIONS = { ["Azeroth Commerce Authority"] = true, ["Durotar Supply and Logistics"] = true }
ns.TIER = { Apprentice = 1, Journeyman = 2, Expert = 3, Artisan = 4 }
ns.HONORED, ns.FRIENDLY, ns.FRIENDLY_SPAN = 6, 5, 6000

---------------------------------------------------------------------------
-- saved data
---------------------------------------------------------------------------
local db
local function ensureDB()
  TopRamenACADB = TopRamenACADB or {}
  db = TopRamenACADB
  db.settings = db.settings or {}
  db.window = db.window or {}
  db.chars = db.chars or {}
  db.ah = db.ah or {}             -- [realm-faction] = { items, names, crates, fullScanAt, quickScanAt }
  db.crateDefs = db.crateDefs or {} -- [crate name] = { options, raw, manual, t, id }
  db.sightings = db.sightings or {} -- [crate name] = { n, sum, min, last }
  db.itemIds = db.itemIds or {}   -- [item name] = itemID
  db.history = db.history or {}
  local h = db.history
  h.fills, h.turnins, h.rep, h.otherFavor = h.fills or {}, h.turnins or {}, h.rep or {}, h.otherFavor or {}
  local s = db.settings
  if s.includeBags == nil then s.includeBags = true end
  if s.legacyBonus == nil then s.legacyBonus = 0 end
  if s.craft == nil then s.craft = true end -- craft materials yourself when cheaper
  if s.opacity == nil then s.opacity = 0.92 end
  if s.maxAge == nil then s.maxAge = 2 end -- days before a price counts as old
end
function ns.db() if not db then ensureDB() end return db end
function ns.settings() return ns.db().settings end

local function charKey() return (UnitName("player") or "?") .. "-" .. ((GetRealmName and GetRealmName()) or "?") end
function ns.char()
  local d = ns.db()
  local k = charKey()
  d.chars[k] = d.chars[k] or {}
  d.chars[k].origins = d.chars[k].origins or {}
  return d.chars[k]
end

function ns.say(msg) print("|cffffd100Top Ramen Commerce:|r " .. tostring(msg)) end
-- redraws are bunched: many events in one moment redraw the window once
local refreshQueued = false
function ns.refresh()
  if refreshQueued or not ns.Refresh then return end
  refreshQueued = true
  C_Timer.After(0.1, function() refreshQueued = false; ns.Refresh() end)
end

---------------------------------------------------------------------------
-- text helpers
---------------------------------------------------------------------------
function ns.trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
function ns.clean(t)
  if type(t) ~= "string" then return "" end
  t = t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|H.-|h", ""):gsub("|h", "")
  return ns.trim(t)
end
function ns.coins(c)
  c = math.floor(math.abs(c or 0) + 0.5)
  if c == 0 then return "0|cffc27c3ac|r" end
  local g, s, cc = math.floor(c / 10000), math.floor((c % 10000) / 100), c % 100
  local out = {}
  if g > 0 then out[#out + 1] = "|cffffd100" .. g .. "g|r" end
  if (s > 0 or g > 0) and g < 100 then out[#out + 1] = "|cffc7c7cf" .. s .. "s|r" end
  if g == 0 then out[#out + 1] = "|cffc27c3a" .. cc .. "c|r" end
  return table.concat(out, " ")
end
function ns.money(c) if c == nil then return "|cff8f877a?|r" end return ns.coins(c) end
function ns.ago(t)
  if not t then return "never" end
  local s = time() - t
  if s < 90 then return "just now" end
  if s < 3600 then return math.floor(s / 60) .. " min ago" end
  if s < 129600 then return math.floor(s / 3600 + 0.5) .. " hours ago" end
  return math.floor(s / 86400 + 0.5) .. " days ago"
end
function ns.tierOf(name)
  for t, i in pairs(ns.TIER) do if name and name:find(t) then return t, i end end
end
function ns.isWaylaid(name) return name ~= nil and name:find("Waylaid", 1, true) ~= nil end
function ns.isSealed(name) return name ~= nil and name:find("^Sealed") ~= nil and name:find("Crate", 1, true) ~= nil end

---------------------------------------------------------------------------
-- items (Forever only has the C_Item versions; old globals elsewhere)
---------------------------------------------------------------------------
local GetInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local RequestItem = (C_Item and C_Item.RequestLoadItemDataByID) or function() end
local GetIcon = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
ns.GetInfo, ns.RequestItem = GetInfo, RequestItem

function ns.learnId(name, id) if name and id then ns.db().itemIds[name] = id end end
function ns.idFromLink(link) local id = link and link:match("item:(%d+)"); return id and tonumber(id) end
function ns.nameFromLink(link) return link and link:match("%[(.-)%]") end

-- an item's ID from its name: what we've seen in bags and scans, then the game's cache
function ns.idForName(name)
  if not name then return nil end
  local id = ns.db().itemIds[name]
  if id then return id end
  local _, link = GetInfo(name)
  id = ns.idFromLink(link)
  if id then ns.learnId(name, id) end
  return id
end

function ns.itemName(id)
  if not id then return nil end
  local n = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
  if not n then n = GetInfo(id) end
  if not n then pcall(RequestItem, id) end
  return n
end
function ns.itemQuality(id)
  local q = C_Item and C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(id)
  if q then return q end
  local _, _, q2 = GetInfo(id)
  return q2
end
function ns.itemIcon(id) return id and GetIcon and GetIcon(id) or "Interface\\Icons\\INV_Misc_QuestionMark" end
function ns.qualityHex(q)
  local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
  return (c and c.hex) or "|cffffffff"
end

---------------------------------------------------------------------------
-- tooltips (the same reader as Top Ramen Gear: C_TooltipInfo, or a hidden tooltip)
---------------------------------------------------------------------------
local scanTip
function ns.tooltipLines(kind, a, b)
  local out = {}
  local function add(t) t = ns.clean(t); if t ~= "" then out[#out + 1] = t end end
  if C_TooltipInfo then
    local ok, data = pcall(function()
      if kind == "bag" then return C_TooltipInfo.GetBagItem(a, b) end
      if kind == "id" and C_TooltipInfo.GetItemByID then return C_TooltipInfo.GetItemByID(a) end
      return C_TooltipInfo.GetHyperlink(kind == "id" and ("item:" .. a) or a)
    end)
    if ok and data and data.lines then
      for _, line in ipairs(data.lines) do add(line.leftText) end
      if #out > 0 then return out end
    end
  end
  if not scanTip then scanTip = CreateFrame("GameTooltip", "TopRamenACAScanTip", nil, "GameTooltipTemplate") end
  scanTip:SetOwner(WorldFrame, "ANCHOR_NONE")
  scanTip:ClearLines()
  pcall(function()
    if kind == "bag" then scanTip:SetBagItem(a, b)
    elseif kind == "id" then scanTip:SetHyperlink("item:" .. a)
    else scanTip:SetHyperlink(a) end
  end)
  for i = 1, scanTip:NumLines() do
    local l = _G["TopRamenACAScanTipTextLeft" .. i]
    if l then add(l:GetText()) end
  end
  scanTip:Hide()
  return out
end

---------------------------------------------------------------------------
-- bags
---------------------------------------------------------------------------
local NumSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
local function slotInfo(bag, slot)
  if C_Container and C_Container.GetContainerItemInfo then
    local i = C_Container.GetContainerItemInfo(bag, slot)
    if not i then return nil end
    return i.itemID, i.stackCount, i.hyperlink, i.quality
  elseif GetContainerItemInfo then
    local _, count, _, quality, _, _, link, _, _, id = GetContainerItemInfo(bag, slot)
    if not link then return nil end
    return id or ns.idFromLink(link), count, link, quality
  end
end
ns.NumSlots, ns.slotInfo = NumSlots, slotInfo

-- everything the planner needs from your bags. withTips = read the Waylaid crates' tooltips.
function ns.scanBags(withTips)
  local r = { waylaid = {}, sealed = {}, receipts = 0, containers = 0, counts = {} }
  for bag = 0, (NUM_BAG_SLOTS or 4) do
    for slot = 1, (NumSlots and NumSlots(bag) or 0) do
      local id, count, link, quality = slotInfo(bag, slot)
      local name = link and ns.nameFromLink(link)
      if id and name then
        count = count or 1
        ns.learnId(name, id)
        r.counts[id] = (r.counts[id] or 0) + count
        if name == ns.RECEIPT_NAME then
          r.receipts = r.receipts + count
        elseif name == ns.CONTAINER_NAME then
          r.containers = r.containers + count
        elseif ns.isSealed(name) then
          r.sealed[#r.sealed + 1] = { id = id, name = name, quality = quality, count = count }
        elseif ns.isWaylaid(name) then
          local e = { id = id, name = name, link = link, quality = quality, count = count, bag = bag, slot = slot }
          if withTips then e.lines = ns.tooltipLines("bag", bag, slot) end
          r.waylaid[#r.waylaid + 1] = e
        end
      end
    end
  end
  return r
end

---------------------------------------------------------------------------
-- Merchant's Favor
---------------------------------------------------------------------------
function ns.favor()
  if C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo then
    local ok, info = pcall(C_CurrencyInfo.GetCurrencyInfo, ns.CURRENCY_ID)
    if ok and type(info) == "table" and info.name and info.name ~= "" then return info.quantity or 0 end
  end
  if GetCurrencyInfo then
    local ok, name, amount = pcall(GetCurrencyInfo, ns.CURRENCY_ID)
    if ok and name and name ~= "" then return amount or 0 end
  end
  return nil
end

---------------------------------------------------------------------------
-- reputation: found by name once, then read by its ID
---------------------------------------------------------------------------
local function byID(id)
  if GetFactionInfoByID then
    local ok, name, _, standing, barMin, barMax, barValue = pcall(GetFactionInfoByID, id)
    if ok and name then return name, standing, barMin, barMax, barValue end
  end
  if C_Reputation and C_Reputation.GetFactionDataByID then
    local ok, d = pcall(C_Reputation.GetFactionDataByID, id)
    if ok and type(d) == "table" and d.name then
      return d.name, d.reaction, d.currentReactionThreshold, d.nextReactionThreshold, d.currentStanding
    end
  end
end

local function searchList()
  local n = (C_Reputation and C_Reputation.GetNumFactions and C_Reputation.GetNumFactions()) or (GetNumFactions and GetNumFactions()) or 0
  for i = 1, n do
    local name, id
    if C_Reputation and C_Reputation.GetFactionDataByIndex then
      local d = C_Reputation.GetFactionDataByIndex(i)
      if d then name, id = d.name, d.factionID end
    elseif GetFactionInfo then
      local r = { GetFactionInfo(i) }
      name, id = r[1], r[14]
    end
    if name and ns.FACTIONS[name] then return id, name end
  end
end

function ns.rep()
  local c = ns.char()
  local id = c.factionID
  if not id then
    id = searchList()
    if id then c.factionID = id end
  end
  if not id then return c.lastRep end
  local name, standing, lo, hi, val = byID(id)
  if not name or not standing then return c.lastRep end
  local r = { name = name, standing = standing, cur = (val or 0) - (lo or 0), max = (hi or 0) - (lo or 0),
    label = _G["FACTION_STANDING_LABEL" .. standing] or tostring(standing) }
  if standing >= ns.HONORED then r.toHonored = 0
  elseif standing == ns.FRIENDLY then r.toHonored = (hi or 0) - (val or 0)
  else r.toHonored = (hi or 0) - (val or 0) + ns.FRIENDLY_SPAN end
  c.lastRep = r
  return r
end

function ns.repPerReceipt() return ns.REP_PER_RECEIPT * (1 + (ns.settings().legacyBonus or 0) / 100) end

---------------------------------------------------------------------------
-- Auctionator shopping lists (the same call as Top Ramen Crafting)
---------------------------------------------------------------------------
local function auctionator() return Auctionator and Auctionator.API and Auctionator.API.v1 end
ns.auctionator = auctionator

function ns.createShoppingList(listName, entries)
  local api = auctionator()
  if not (api and api.CreateShoppingList and api.ConvertToSearchString) then
    ns.say("Auctionator isn't loaded, so the shopping list can't be created.")
    return false
  end
  local terms = {}
  for _, e in ipairs(entries) do
    local ok, s = pcall(api.ConvertToSearchString, ADDON, { searchString = e.name, isExact = true, quantity = e.qty })
    if ok and s then terms[#terms + 1] = s end
  end
  if #terms == 0 then ns.say("there's nothing to buy for " .. listName .. "."); return false end
  local ok, err = pcall(api.CreateShoppingList, ADDON, listName, terms)
  if ok then
    ns.say("created Auctionator shopping list \"" .. listName .. "\" with " .. #terms ..
      " items. At the auction house, open Auctionator's Shopping tab and search the list.")
  else
    ns.say("couldn't create the shopping list: " .. tostring(err))
  end
  return ok
end

---------------------------------------------------------------------------
-- events
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ns.events = ev
local handlers = {}
function ns.on(event, fn)
  if not handlers[event] then handlers[event] = {}; pcall(ev.RegisterEvent, ev, event) end
  table.insert(handlers[event], fn)
end
ev:SetScript("OnEvent", function(_, event, ...)
  for _, fn in ipairs(handlers[event] or {}) do
    local ok, err = pcall(fn, ...)
    if not ok then ns.say(event .. " error: " .. tostring(err)) end
  end
end)
ns.on("ADDON_LOADED", function(name) if name == ADDON then ensureDB() end end)
ns.on("GET_ITEM_INFO_RECEIVED", function()
  if ns.itemsPending then
    ns.itemsPending = nil
    C_Timer.After(0.5, function() if ns.Recompute then ns.Recompute() end end)
  end
end)

---------------------------------------------------------------------------
-- slash commands: /traca (or /topramenaca)
---------------------------------------------------------------------------
SLASH_TOPRAMENACA1 = "/traca"
SLASH_TOPRAMENACA2 = "/topramenaca"
SlashCmdList.TOPRAMENACA = function(msg)
  msg = ns.trim(msg or "")
  local cmd, rest = msg:match("^(%S*)%s*(.-)$")
  cmd = (cmd or ""):lower()
  if cmd == "" then
    if ns.ToggleWindow then ns.ToggleWindow() end
  elseif cmd == "scan" then
    if ns.FullScan then ns.FullScan() end
  elseif cmd == "quick" then
    if ns.QuickScan then ns.QuickScan() end
  elseif cmd == "dump" then
    ns.DumpCrates()
  elseif cmd == "define" then
    ns.DefineCrate(rest)
  elseif cmd == "undefine" then
    if ns.db().crateDefs[rest] then ns.db().crateDefs[rest] = nil; ns.say("removed your definition for " .. rest .. ".") end
    ns.refresh()
  elseif cmd == "opacity" then
    if ns.SetOpacity then ns.SetOpacity(rest) end
  elseif cmd == "resethistory" then
    local h = ns.db().history
    wipe(h.fills); wipe(h.turnins); wipe(h.rep); wipe(h.otherFavor)
    wipe(ns.char().origins)
    ns.say("turn-in history cleared.")
    ns.refresh()
  else
    ns.say("/traca opens the window. /traca scan (full AH scan), /traca quick (search just the crates and their materials), " ..
      "/traca dump (print your crates' tooltips), /traca define <crate> = 20 Peacebloom | 20 Silverleaf, " ..
      "/traca undefine <crate>, /traca opacity 30-100, /traca resethistory.")
  end
end
