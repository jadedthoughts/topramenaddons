-- Top Ramen Commerce: the window (/traca).

local _, ns = ...
local UI = ns.UI
local C = UI.C
local HX = UI.HEX

local WIDTH, HEIGHT = 900, 600
local MIN_W, MIN_H, MAX_W, MAX_H = 890, 460, 1600, 1100
local ROW_H = 22
local TOP_LIST = 200
local MAX_CELLS = 5
local MAX_ROWS = 150   -- rows drawn per list
local BOX_W = 150
local READY = "|TInterface\\RaidFrame\\ReadyCheck-Ready:14|t"
local WAITING = "|TInterface\\RaidFrame\\ReadyCheck-Waiting:14|t"
local NOT_READY = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:14|t"
local GOOD, WARN, BAD = "|cff6fcf7a", "|cffe6b84f", "|cffe0705a"

local frame
local W = {}
local tab = "favor"   -- favor | receipt | writs | shop | insights | crates
local rows = {}

local COLS = {        -- laid out from the right edge
  favor = {
    { w = 92, title = "Gold / Favor" },
    { w = 56, title = "Favor" },
    { w = 100, title = "Total" },
    { w = 96, title = "Crate" },
    { w = 260, title = "Cheapest fill", justify = "LEFT" },
  },
  receipt = { { w = 120, title = "Running total" }, { w = 104, title = "Price" }, { w = 44, title = "#" } },
  writs = {
    { w = 88, title = "Gold / rep" },
    { w = 92, title = "Net cost" },
    { w = 46, title = "Rep" },
    { w = 92, title = "Writ" },
    { w = 120, title = "Item" },
  },
  shop = { { w = 110, title = "Cost" }, { w = 60, title = "Qty" }, { w = 80, title = "Kind", justify = "CENTER" } },
  insights = { { w = 100, title = "Gold / Favor" }, { w = 70, title = "Range" }, { w = 80, title = "Avg Favor" }, { w = 70, title = "Turn-ins" } },
  crates = { { w = 110, title = "Cheapest seen" }, { w = 380, title = "Options (one line fills it)", justify = "LEFT" } },
}
local LEFT_TITLE = { favor = "Crate", receipt = "Cheapest Waylaid crates (any kind)", writs = "Writ, by zone  (customer)", shop = "Item", insights = "Waylaid crate", crates = "Crate" }

local function label(parent, text, font)
  local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
  fs:SetText(text or "")
  fs:SetJustifyH("LEFT")
  return fs
end

local function tip(widget, title, text, anchor)
  widget:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, anchor or "ANCHOR_BOTTOM")
    GameTooltip:AddLine(title)
    if text then GameTooltip:AddLine(type(text) == "function" and text() or text, 1, 1, 1, true) end
    GameTooltip:Show()
  end)
  widget:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function layoutCells(owner, cells, left, cols, leftPad)
  local x = 6
  for i = 1, MAX_CELLS do
    local cell, col = cells[i], cols[i]
    cell:ClearAllPoints()
    if col then
      cell:SetPoint("RIGHT", owner, "RIGHT", -x, 0)
      cell:SetWidth(col.w - 6)
      cell:SetJustifyH(col.justify or "RIGHT")
      cell:Show()
      x = x + col.w
    else
      cell:Hide()
    end
  end
  left:ClearAllPoints()
  left:SetPoint("LEFT", owner, "LEFT", leftPad or 6, 0)
  left:SetPoint("RIGHT", owner, "RIGHT", -x - 4, 0)
end

-- the search box: every word typed must appear (in any order, any case)
local function shown(...)
  local q = W.query
  if not q or q == "" then return true end
  local hay = {}
  for i = 1, select("#", ...) do
    local v = select(i, ...)
    if v then hay[#hay + 1] = tostring(v) end
  end
  local text = table.concat(hay, " "):lower()
  for word in q:gmatch("%S+") do
    if not text:find(word, 1, true) then return false end
  end
  return true
end

local function num(n) return BreakUpLargeNumbers and BreakUpLargeNumbers(n) or tostring(n) end

---------------------------------------------------------------------------
-- rows
---------------------------------------------------------------------------
local function rowTooltip(row)
  local d = row.data
  if not d or not d.tooltip then return end
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  d.tooltip(GameTooltip)
  GameTooltip:Show()
end

local function getRow(i)
  if rows[i] then return rows[i] end
  local r = CreateFrame("Button", nil, W.content)
  r:SetHeight(ROW_H)
  r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  r.stripe = r:CreateTexture(nil, "BACKGROUND")
  r.stripe:SetAllPoints()
  r.stripe:SetColorTexture(C.row[1], C.row[2], C.row[3], 1)
  local hl = r:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints(); hl:SetColorTexture(1, 0.82, 0, 0.08)
  r.check = CreateFrame("CheckButton", nil, r, "UICheckButtonTemplate")
  r.check:SetSize(22, 22)
  r.check:SetPoint("LEFT", 2, 0)
  r.check:SetScript("OnClick", function(self) local d = r.data; if d and d.row then ns.TogglePick(d.row) end end)
  r.check:Hide()
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(18, 18)
  r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  r.left = label(r, "")
  r.left:SetWordWrap(false)
  r.cells = {}
  for c = 1, MAX_CELLS do r.cells[c] = label(r, ""); r.cells[c]:SetWordWrap(false) end
  r:SetScript("OnEnter", rowTooltip)
  r:SetScript("OnLeave", function() GameTooltip:Hide() end)
  r:SetScript("OnClick", function(self)
    local d = self.data
    if not d then return end
    if d.link and IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then ChatEdit_InsertLink(d.link); return end
    if d.row then ns.TogglePick(d.row) elseif d.onClick then d.onClick() end
  end)
  rows[i] = r
  return r
end

local function drawRows(list)
  if #list > MAX_ROWS then
    local more = #list - MAX_ROWS + 1
    local cut = {}
    for i = 1, MAX_ROWS - 1 do cut[i] = list[i] end
    cut[MAX_ROWS] = { wide = true, left = HX.dim .. "... and " .. more .. " more (the most expensive)|r" }
    list = cut
  end
  local cols = COLS[tab]
  local width = W.content:GetWidth()
  for i, d in ipairs(list) do
    local r = getRow(i)
    r.data = d
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", W.content, "TOPLEFT", 0, -(i - 1) * ROW_H)
    r:SetWidth(width)
    r.stripe:SetShown(i % 2 == 0)
    local hasCheck = d.row ~= nil
    r.check:SetShown(hasCheck)
    if hasCheck then r.check:SetChecked(d.row.selected and true or false) end
    local pad = hasCheck and 24 or 0
    r.icon:ClearAllPoints(); r.icon:SetPoint("LEFT", 4 + pad, 0)
    r.icon:SetShown(d.icon ~= nil)
    if d.icon then r.icon:SetTexture(d.icon) end
    local leftPad = (d.icon and 28 or 8) + pad + (d.indent or 0)
    layoutCells(r, r.cells, r.left, d.wide and {} or cols, leftPad)
    r.left:SetText(d.left or "")
    for c = 1, MAX_CELLS do r.cells[c]:SetText(d.cells and d.cells[c] or "") end
    r:Show()
  end
  for i = #list + 1, #rows do rows[i]:Hide(); rows[i].data = nil end
  W.content:SetHeight(math.max(1, #list * ROW_H))
end

---------------------------------------------------------------------------
-- tab contents
---------------------------------------------------------------------------
-- "20 Heavy Leather" / "8 Bolt of Mageweave (make)"
local function fillText(comps)
  local parts = {}
  for _, comp in ipairs(comps) do
    parts[#parts + 1] = comp.qty .. " " .. comp.name .. (comp.craft and (HX.green .. " (make)|r") or "")
  end
  return table.concat(parts, " + ")
end

local function crateTooltip(c)
  return function(t)
    if c.link then t:SetHyperlink(c.link) elseif c.id then t:SetHyperlink("item:" .. c.id) else t:AddLine(c.name) end
    t:AddLine(" ")
    t:AddLine("|cffffd100Top Ramen Commerce|r")
    t:AddDoubleLine(c.source == "bag" and "In your bags" or "Buyout", c.source == "bag" and "" or ns.money(c.price), 1, 1, 1, 1, 1, 1)
    t:AddDoubleLine("Expected Favor", string.format("%d (%s)", c.mf, c.mfSource), 1, 1, 1, 1, 1, 1)
    if c.best then
      t:AddLine("Cheapest fill:", 0.88, 0.69, 0.29)
      for _, comp in ipairs(c.best.comps) do
        local buy = comp.qty - comp.fromBags
        t:AddDoubleLine(comp.qty .. " " .. comp.name .. (comp.fromBags > 0 and (HX.dim .. "  (" .. comp.fromBags .. " from bags)|r") or ""),
          buy > 0 and (ns.money(comp.cost) .. (comp.est and HX.dim .. " est.|r" or "")) or HX.green .. "have it|r", 1, 1, 1, 1, 1, 1)
        if comp.craft then
          local cr = comp.craft
          t:AddLine(string.format("   make it: %d x %s (%s)%s", cr.crafts, cr.recipe.name, cr.recipe.prof,
            cr.buyCost and ("  - buying costs " .. ns.money(cr.buyCost)) or "  - not for sale"), 0.29, 0.87, 0.5, true)
          for _, rg in ipairs(cr.reagents) do
            t:AddDoubleLine("      " .. rg.qty .. " " .. rg.name .. (rg.fromBags > 0 and (HX.dim .. " (" .. rg.fromBags .. " from bags)|r") or "")
              .. (rg.vendor and (HX.dim .. " vendor|r") or ""), ns.money(rg.cost), 0.8, 0.8, 0.8, 0.8, 0.8, 0.8)
          end
        elseif comp.craftAlt then
          t:AddLine("   you could make it for " .. ns.money(comp.craftAlt) .. ", but buying is cheaper", 0.72, 0.68, 0.61, true)
        end
      end
    end
    if c.def and c.def.options and #c.def.options > 1 then
      t:AddLine("Every option:", 0.88, 0.69, 0.29)
      for _, o in ipairs(c.def.options) do t:AddLine("  " .. ns.DescribeOption(o), 0.8, 0.8, 0.8) end
    end
    t:AddLine("Click to tick or untick it for the shopping list.", 0.72, 0.68, 0.61, true)
  end
end

local function fillFavor()
  local list = {}
  local p = ns.plan
  local mf, gold = 0, 0
  for _, c in ipairs(p and p.favor or {}) do
    if c.selected and c.best then mf, gold = mf + c.mf, gold + c.total end
  end
  for _, c in ipairs(p and p.favor or {}) do
    if shown(c.name, c.source == "bag" and "bags" or nil) then
    local fill, total, cpm
    if c.best then
      fill = #c.best.comps == 0 and (HX.green .. "full - turn it in|r") or fillText(c.best.comps)
      total = ns.money(c.total) .. (c.best.est and (HX.dim .. "*|r") or "")
      cpm = ns.money(c.cpm)
    elseif c.def and c.def.options and #c.def.options > 0 then
      fill, total, cpm = HX.red .. "no prices for its materials yet|r", HX.dim .. "-|r", HX.dim .. "-|r"
    else
      fill, total, cpm = HX.red .. "couldn't read what it needs - see Crates|r", HX.dim .. "-|r", HX.dim .. "-|r"
    end
    local where = c.source == "bag" and (HX.green .. "  bags|r") or ""
    list[#list + 1] = {
      row = c.best and c or nil, icon = ns.itemIcon(c.id), link = c.link,
      left = ns.qualityHex(c.quality) .. c.name .. "|r" .. where,
      cells = { cpm, (math.floor(c.mf + 0.5)) .. (c.mfSource == "estimate" and (HX.dim .. "~|r") or ""), total,
        c.source == "bag" and (HX.dim .. "yours|r") or ns.money(c.price), fill },
      tooltip = crateTooltip(c),
    }
    end
  end
  local short = p and p.status and p.status.favorShort or 0
  W.foot = string.format("Ticked: %s of %s Favor needed, for %s   %s~ estimated · * est. price|r%s",
    num(math.floor(mf + 0.5)), num(short), ns.money(gold), HX.dim,
    (ns.settings().craft ~= false and not ns.craftData) and (HX.dim .. " · open your professions in Top Ramen Crafting to make materials|r") or "")
  return list
end

local function fillReceipt()
  local list = {}
  local n, gold = 0, 0
  for _, r in ipairs(ns.plan and ns.plan.receipt or {}) do
    if r.selected then n, gold = n + 1, gold + r.price end
  end
  for i, r in ipairs(ns.plan and ns.plan.receipt or {}) do
    if shown(r.name) then
    list[#list + 1] = {
      row = r, icon = ns.itemIcon(r.id),
      left = ns.qualityHex(r.quality) .. r.name .. "|r",
      cells = { ns.money(r.cum), ns.money(r.price), tostring(i) },
      tooltip = function(t)
        t:SetHyperlink("item:" .. r.id)
        t:AddLine(" ")
        t:AddLine("|cffffd100Top Ramen Commerce|r")
        t:AddLine("Buy it, put a Forged Delivery Receipt on it, and turn it in for reputation. What's in it doesn't matter.", 1, 1, 1, true)
        t:AddLine("Click to tick or untick it for the shopping list.", 0.72, 0.68, 0.61, true)
      end,
    }
    end
  end
  local st = ns.plan and ns.plan.status
  W.foot = string.format("Ticked: %d crates for %s   %s%s rep each with a receipt · %d crates still needed|r",
    n, ns.money(gold), HX.dim, st and tostring(st.perReceipt) or "50", st and st.cratesNeeded or 0)
  return list
end


local TIER_COLOR = { J = "|cff4ade80", E = "|cff60a5fa", A = "|cffc084fc" }

local function writTooltip(r)
  return function(t)
    local w = r.w
    if r.writId then t:SetHyperlink("item:" .. r.writId) else t:AddLine(w.writ) end
    t:AddLine(" ")
    t:AddLine("|cffffd100Top Ramen Commerce|r")
    t:AddDoubleLine("Customer", w.npc, 1, 1, 1, 1, 1, 1)
    t:AddDoubleLine("Where", w.zone .. (w.coords and ("  " .. w.coords) or ""), 1, 1, 1, 1, 1, 1)
    if w.skill then t:AddDoubleLine("Made with", w.prof .. " " .. w.skill, 1, 1, 1, 0.8, 0.8, 0.8) end
    t:AddLine(" ")
    t:AddDoubleLine("Writ", r.owned > 0 and (HX.green .. "in your bags|r") or ns.money(r.price), 1, 1, 1, 1, 1, 1)
    if r.itemCost then
      t:AddDoubleLine(w.qty .. " " .. w.item .. ((r.fromBags or 0) > 0 and (HX.dim .. " (" .. r.fromBags .. " from bags)|r") or ""),
        ns.money(r.itemCost) .. (r.est and (HX.dim .. " est.|r") or ""), 1, 1, 1, 1, 1, 1)
      if r.craft then
        t:AddLine(string.format("   make it: %d x %s (%s)%s", r.craft.crafts, r.craft.recipe.name, r.craft.recipe.prof,
          r.craft.buyCost and ("  - buying costs " .. ns.money(r.craft.buyCost)) or "  - not for sale"), 0.29, 0.87, 0.5, true)
        for _, rg in ipairs(r.craft.reagents) do
          t:AddDoubleLine("      " .. rg.qty .. " " .. rg.name .. (rg.vendor and (HX.dim .. " vendor|r") or ""), ns.money(rg.cost), 0.8, 0.8, 0.8, 0.8, 0.8, 0.8)
        end
      elseif r.craftAlt then
        t:AddLine("   you could make it for " .. ns.money(r.craftAlt) .. ", but buying is cheaper", 0.72, 0.68, 0.61, true)
      end
    else
      t:AddDoubleLine(w.qty .. " " .. w.item, HX.red .. "no price yet|r", 1, 1, 1, 1, 1, 1)
    end
    local _, seen = ns.WritCoin(w.tier)
    t:AddDoubleLine("Coin back", "-" .. ns.money(r.coin) .. HX.dim .. (seen > 0 and (" (avg of " .. seen .. ")") or " (estimate)") .. "|r", 1, 1, 1, 1, 1, 1)
    if r.net then
      t:AddDoubleLine("Net", ns.money(r.net), 1, 0.82, 0, 1, 1, 1)
      t:AddDoubleLine("Rep", tostring(math.floor(r.rep + 0.5)), 1, 0.82, 0, 1, 1, 1)
      local rg = ns.plan and ns.plan.status.receiptGpr
      if rg then
        t:AddLine(string.format("%s per rep; the receipt route is about %s per rep.", ns.money(r.gpr), ns.money(rg)),
          r.gpr <= rg and 0.29 or 0.97, r.gpr <= rg and 0.87 or 0.44, r.gpr <= rg and 0.5 or 0.44, true)
      end
    end
    if r.done then t:AddLine("Done: since the Dec 8 hotfix each writ is a one-time quest. A spare copy of this writ can't be used, so sell it.", 0.97, 0.44, 0.44, true)
    elseif r.locked then t:AddLine("Needs level " .. r.needLevel .. " (" .. ns.WRIT_TIER[w.tier].name .. " writs since Dec 8).", 0.97, 0.44, 0.44, true)
    else t:AddLine("Click to tick or untick it for the shopping list.", 0.72, 0.68, 0.61, true) end
  end
end

local function fillWrits()
  local list = {}
  local p = ns.plan
  local n, rep, gold = 0, 0, 0
  local rg = p and p.status.receiptGpr
  for _, r in ipairs(p and p.writs and p.writs.rows or {}) do
    if r.selected then n, rep, gold = n + 1, rep + r.rep, gold + (r.net or 0) end
  end
  if (W.query or "") == "" then
    list[#list + 1] = { left = HX.gold .. "One-time quests|r" .. HX.dim .. "  (Dokimi or Marcy Baker)|r" }
    for _, q in ipairs(ns.ONE_TIME or {}) do
      local done = ns.OneTimeDone(q.title)
      list[#list + 1] = {
        indent = 4,
        left = (done and (HX.dim .. q.title .. "|r") or q.title) .. HX.dim .. "  " .. (q.kind == "writs" and "3 writs" or "3 stocked crates") .. "|r",
        cells = { done and (HX.green .. "done|r") or (HX.gold .. "to do|r"), q.favor .. " Favor", num(q.rep), "", "" },
        tooltip = function(t)
          t:AddLine(q.title)
          t:AddLine(q.text, 1, 1, 1, true)
          t:AddDoubleLine("Reward", num(q.rep) .. " rep, " .. q.favor .. " Merchant's Favor", 1, 1, 1, 1, 1, 1)
          t:AddLine(done and "Marked done. Click to mark it not done." or
            "Counted toward your goal until it's done. Turning it in marks it done; if you already did it, click to mark it done.", 0.72, 0.68, 0.61, true)
        end,
        onClick = function()
          local c = ns.char()
          c.quests = c.quests or {}
          if done then c.quests[q.title] = nil else c.quests[q.title] = { t = time(), manual = true } end
          ns.Recompute()
        end,
      }
    end
    list[#list + 1] = { left = " " }
  end
  for _, z in ipairs(p and p.writs and p.writs.zones or {}) do
    local header = false
    for _, r in ipairs(z.rows) do
      local w = r.w
      if shown(w.item, w.writ, w.npc, z.name, w.prof, ns.WRIT_TIER[w.tier].name, r.done and "done" or nil, r.craft and "make" or nil) then
      if not header then
        header = true
        list[#list + 1] = { left = HX.gold .. z.name .. "|r", cells = { z.best and (HX.muted .. "from " .. ns.money(z.best) .. "|r") or "" } }
      end
      local name = (TIER_COLOR[w.tier] or "") .. w.tier .. "|r  " .. (r.done and (HX.dim .. w.item .. "|r") or w.item)
        .. (w.qty > 1 and (" x" .. w.qty) or "") .. HX.dim .. "  " .. w.npc .. "|r"
      local good = r.gpr and rg and r.gpr <= rg
      list[#list + 1] = {
        row = (r.itemCost and not r.done and not r.locked) and r or nil, icon = r.itemId and ns.itemIcon(r.itemId) or nil, indent = 4,
        left = name,
        cells = {
          r.done and (HX.dim .. "done|r") or r.locked and (HX.red .. "level " .. r.needLevel .. "|r") or (r.gpr and ((good and HX.green or "") .. ns.money(r.gpr) .. (good and "|r" or "")) or (HX.dim .. "-|r")),
          r.net and ns.money(r.net) or (HX.dim .. "-|r"),
          tostring(math.floor(r.rep + 0.5)),
          r.owned > 0 and (HX.green .. "have it|r") or ns.money(r.price),
          r.itemCost and (ns.money(r.itemCost) .. (r.craft and (HX.green .. " make|r") or "") .. (r.est and (HX.dim .. "*|r") or "")) or (HX.red .. "no price|r"),
        },
        tooltip = writTooltip(r),
      }
      end
    end
  end
  if not (p and p.writs and #p.writs.rows > 0) and (W.query or "") == "" then
    list[#list + 1] = { wide = true, left = HX.muted .. "No writs in your bags or for sale yet. Scan the auction house (a full scan finds every writ).|r" }
  end
  W.foot = string.format("Ticked: %d writs, %d rep for %s   %s%sgreen = cheaper than receipts (%s per rep)|r",
    n, math.floor(rep + 0.5), ns.money(gold), HX.dim, "", rg and ns.money(rg) or "?")
  return list
end

local function fillShop()
  local list = {}
  local favorList, favorGold, craftList = ns.FavorShopping()
  local receiptList, receiptGold = ns.ReceiptShopping()
  local function section(title, items, gold)
    list[#list + 1] = { left = HX.gold .. title .. "|r", cells = { ns.money(gold) } }
    if #items == 0 then list[#list + 1] = { left = HX.dim .. "nothing ticked|r", indent = 12 } end
    for _, e in ipairs(items) do
      if shown(e.name, e.kind) then
      list[#list + 1] = {
        icon = e.id and ns.itemIcon(e.id) or nil, indent = 4,
        left = e.name,
        cells = { e.cost and ns.money(e.cost) or (HX.dim .. "-|r"), tostring(e.qty),
          e.kind == "crate" and "crate" or e.kind == "writ" and "writ" or e.kind == "vendor" and (HX.green .. "vendor|r")
            or e.kind == "item" and "item" or "material" },
        tooltip = e.id and function(t) t:SetHyperlink("item:" .. e.id) end or nil,
      }
      end
    end
  end
  section("Favor crates  (Auctionator list \"Top Ramen: Favor crates\")", favorList, favorGold)
  if #craftList > 0 then
    list[#list + 1] = { left = " " }
    list[#list + 1] = { left = HX.gold .. "Craft yourself|r" .. HX.dim .. "  (cheaper than buying them)|r" }
    for _, cr in ipairs(craftList) do
      list[#list + 1] = { icon = ns.itemIcon(cr.id), indent = 4, left = cr.name .. HX.dim .. "  " .. cr.prof .. "|r",
        cells = { "", tostring(cr.crafts), "craft" } }
    end
  end
  list[#list + 1] = { left = " " }
  section("Receipt crates  (Auctionator list \"Top Ramen: Receipt crates\")", receiptList, receiptGold)
  local writList, writGold, writCrafts = ns.WritShopping()
  list[#list + 1] = { left = " " }
  section("Writs  (Auctionator list \"Top Ramen: Writs\")", writList, writGold)
  for _, cr in ipairs(writCrafts) do
    list[#list + 1] = { icon = ns.itemIcon(cr.id), indent = 4, left = HX.green .. "make|r " .. cr.name .. HX.dim .. "  " .. cr.prof .. "|r",
      cells = { "", tostring(cr.crafts), "craft" } }
  end
  W.foot = HX.dim .. "Vendor items stay off the Auctionator list. Turn crates in to Marcy Baker, Three Corners.|r"
  return list
end

local function fillInsights()
  local ins = ns.Insights()
  local list = {}
  list[#list + 1] = { wide = true, left = string.format("%sTracked:|r %d fills, %d Favor turn-ins worth %s Favor   %s·  other Favor (writs and quests): %s|r",
    HX.gold, ins.fills, ins.turnins, num(ins.totalMF), HX.dim, num(ins.otherMF)) }
  list[#list + 1] = { wide = true, left = string.format("%sRep:|r %s gained   %s·  from receipt crates: %s over %d turn-ins%s|r",
    HX.gold, num(ins.repTotal), HX.dim, num(ins.receiptRep), ins.receiptN,
    ins.receiptN > 0 and string.format(" (%.1f each)", ins.receiptRep / ins.receiptN) or "") }
  list[#list + 1] = { left = " " }
  for i, g in ipairs(ins.groups) do
    if shown(g.key) then
    list[#list + 1] = {
      left = (i == 1 and g.cpm and (UI.STAR or (HX.gold .. "best|r")) .. " " or "") .. g.key,
      cells = { g.cpm and ns.money(g.cpm) or (HX.dim .. "-|r"), string.format("%d-%d", g.min or 0, g.max or 0),
        string.format("%.1f", g.avg), tostring(g.n) },
      tooltip = function(t)
        t:AddLine(g.key)
        t:AddDoubleLine("Turned in", tostring(g.n), 1, 1, 1, 1, 1, 1)
        t:AddDoubleLine("Favor each", string.format("%.1f (from %d to %d)", g.avg, g.min or 0, g.max or 0), 1, 1, 1, 1, 1, 1)
        if g.cpm then t:AddDoubleLine("Gold per Favor", ns.money(g.cpm), 1, 1, 1, 1, 1, 1) end
        t:AddLine("Gold per Favor uses what the plan said filling the crate would cost when you filled it.", 0.72, 0.68, 0.61, true)
      end,
    }
    end
  end
  local q = { "Common", "Uncommon", "Rare", "Epic" }
  local any = false
  for i = 1, 4 do
    local b = ins.byQuality[i]
    if b then
      if not any then list[#list + 1] = { left = " " }; list[#list + 1] = { left = HX.gold .. "By Sealed crate quality|r" }; any = true end
      list[#list + 1] = { left = "   " .. ns.qualityHex(i) .. q[i] .. "|r", cells = { "", "", string.format("%.1f", b.mf / b.n), tostring(b.n) } }
    end
  end
  list[#list + 1] = { left = " " }
  list[#list + 1] = { left = HX.gold .. "Writ coin back, by tier|r" }
  for _, tier in ipairs({ "J", "E", "A" }) do
    local c, seen = ns.WritCoin(tier)
    list[#list + 1] = { left = "   " .. ns.WRIT_TIER[tier].name, cells = { ns.money(c), "", seen > 0 and "learned" or "estimate", tostring(seen) } }
  end
  local doneN = 0
  for _, w in ipairs(ns.WRITS) do if ns.WritDone(w.item) then doneN = doneN + 1 end end
  list[#list + 1] = { wide = true, left = HX.dim .. "Writs done: " .. doneN .. " of " .. #ns.WRITS .. " (one-time quests since the Dec 8 hotfix; coin is learned from turn-ins since then)|r" }
  if ins.turnins == 0 then
    list[#list + 1] = { wide = true, left = HX.muted .. "Turn in a few Sealed crates and this tab learns which crates pay the most Favor, and what each Favor costs you.|r" }
  end
  W.foot = "Learned Favor replaces the starting estimates on the Favor crates tab."
  return list
end

local function fillCrates()
  local list = {}
  local defs = ns.db().crateDefs
  local names = {}
  for name in pairs(defs) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    local d = defs[name]
    local optText = {}
    for _, o in ipairs(d.options or {}) do optText[#optText + 1] = ns.DescribeOption(o) end
    if shown(name, table.concat(optText, " ")) then
    local s = ns.db().sightings[name]
    local opts = d.options or {}
    local first = opts[1] and ns.DescribeOption(opts[1]) or (HX.red .. "couldn't read it|r")
    list[#list + 1] = {
      icon = d.id and ns.itemIcon(d.id) or nil,
      left = HX.text .. name .. "|r" .. (d.manual and (HX.green .. "  yours|r") or ""),
      cells = { s and s.min and ns.money(s.min) or (HX.dim .. "-|r"), first },
      tooltip = function(t)
        t:AddLine(name)
        if d.manual then t:AddLine("You entered these with /traca define.", 0.29, 0.87, 0.5, true) end
        t:AddLine("Tooltip:", 0.88, 0.69, 0.29)
        for _, l in ipairs(d.raw or {}) do t:AddLine("  " .. l, 0.8, 0.8, 0.8, true) end
        if #opts == 0 then
          t:AddLine(" ")
          t:AddLine("Enter it yourself: /traca define " .. name .. " = 20 Item | 10 Other Item", 1, 0.82, 0, true)
        end
      end,
    }
    for i = 2, #opts do list[#list + 1] = { left = "", cells = { "", ns.DescribeOption(opts[i]) } } end
    end
  end
  if #list == 0 and (W.query or "") == "" then list[1] = { wide = true, left = HX.muted .. "No crates seen yet. Pick one up, or scan the auction house.|r" } end
  W.foot = "Read from each crate's tooltip. Wrong? /traca dump prints your crates' tooltips; /traca define fixes one."
  return list
end

---------------------------------------------------------------------------
-- refresh
---------------------------------------------------------------------------
local function setBox(box, value, sub) box.value:SetText(value or ""); box.sub:SetText(sub or "") end

local function updateBoxes()
  local st = ns.plan and ns.plan.status or ns.Status(ns.scanBags(false))
  local rep = st.rep
  if rep then
    setBox(W.boxRep, string.format("%s %s / %s", rep.label, num(rep.cur), num(rep.max)),
      st.toHonored <= 0 and (HX.green .. "Honored!|r")
        or (st.questRep or 0) > 0 and (num(st.toHonored) .. " to Honored · " .. num(st.questRep) .. " from quests")
        or (num(st.toHonored) .. " rep to Honored"))
    W.repBar:SetValue(rep.max > 0 and rep.cur / rep.max or 0)
  else
    setBox(W.boxRep, HX.dim .. "not found|r", "open your Reputation panel once")
    W.repBar:SetValue(0)
  end
  setBox(W.boxFavor, st.favor and num(st.favor) or (HX.dim .. "?|r"),
    string.format("need %s · %s", num(st.favorNeeded), st.favorShort > 0 and (num(st.favorShort) .. " to go") or (HX.green .. "enough|r")))
  setBox(W.boxReceipt, string.format("%d / %d", st.receiptsOwned + (st.containers or 0), st.receiptsNeeded),
    (st.containers or 0) > 0 and string.format("%d ready to hand in · buy %d now", st.containers, st.canBuyNow)
      or string.format("%d rep each · buy %d now", st.perReceipt, st.canBuyNow))
  local total = (st.goldForFavor or st.goldForCrates) and ((st.goldForFavor or 0) + (st.goldForCrates or 0)) or nil
  setBox(W.boxGold, ns.money(total), string.format("Favor %s + crates %s", ns.money(st.goldForFavor), ns.money(st.goldForCrates)))
end

local function updateScanBox()
  local P = ns.Prices
  local box = W.scan
  local t = P.lastScanAt()
  local mark, color, when = NOT_READY, BAD, "never scanned"
  if t then
    local clock = date("%I:%M %p", t):gsub("^0", "")
    when = (date("%x", t) == date("%x")) and clock or (date("%b %d ", t):gsub(" 0", " ") .. clock)
    local f = P.freshness()
    if f == "ok" then mark, color = READY, GOOD elseif f == "aging" then mark, color = WAITING, WARN end
  end
  if P.isScanning() then when, mark, color = "scanning...", WAITING, WARN end
  box.text:SetText("AH Database\n" .. color .. when .. "|r  " .. mark)
end

function ns.Refresh()
  if not frame or not frame:IsShown() then return end
  updateBoxes()
  updateScanBox()
  W.status:SetText(HX.muted .. ns.Prices.statusText() .. "|r")
  for name, b in pairs(W.tabs) do if name == tab then b:LockHighlight() else b:UnlockHighlight() end end
  local cols = COLS[tab]
  layoutCells(W.header, W.headerCells, W.headerLeft, cols, (tab == "favor" or tab == "receipt" or tab == "writs") and 52 or 28)
  for i = 1, MAX_CELLS do W.headerCells[i]:SetText(cols[i] and (HX.muted .. cols[i].title .. "|r") or "") end
  W.headerLeft:SetText(HX.muted .. LEFT_TITLE[tab] .. "|r")
  local list = (tab == "favor" and fillFavor()) or (tab == "receipt" and fillReceipt()) or (tab == "writs" and fillWrits()) or (tab == "shop" and fillShop())
    or (tab == "insights" and fillInsights()) or fillCrates()
  drawRows(list)
  W.footer:SetText(W.foot or "")
  local tickTab = tab == "favor" or tab == "receipt" or tab == "writs" or tab == "shop"
  for _, b in ipairs({ W.lists, W.goal, W.clear }) do b:SetShown(tickTab) end
  W.makes:SetShown(tab == "favor" or tab == "shop")
  local empty
  if #list == 0 and (W.query or "") ~= "" then
    empty = "Nothing here matches \"" .. W.query .. "\"."
  elseif #list == 0 then
    if tab == "favor" then
      empty = "No crates yet. Pick up a Waylaid crate, or open the auction house and click the AH Database box."
    elseif tab == "receipt" then
      empty = "No Waylaid crates for sale in the last scan. Open the auction house and click the AH Database box."
    end
  end
  W.empty:SetText(empty and (HX.muted .. empty .. "|r") or "")
  W.empty:SetShown(empty ~= nil)
end

function ns.BagsChanged()
  if frame and frame:IsShown() then ns.RecomputeSoon() end
end

---------------------------------------------------------------------------
-- opacity (the same as the other Top Ramen windows)
---------------------------------------------------------------------------
function ns.ApplyOpacity()
  if not frame then return end
  local a = ns.settings().opacity or 0.92
  frame:SetBackdropColor(C.bg[1], C.bg[2], C.bg[3], a)
end

function ns.SetOpacity(pct)
  pct = tonumber(pct)
  if not pct then
    ns.say("background opacity is " .. math.floor((ns.settings().opacity or 0.92) * 100 + 0.5) .. "%. Change it with /traca opacity 30-100.")
    return
  end
  ns.settings().opacity = math.max(0.3, math.min(1, pct / 100))
  ns.ApplyOpacity()
  ns.say("background opacity set to " .. math.floor(ns.settings().opacity * 100 + 0.5) .. "%.")
end

---------------------------------------------------------------------------
-- building the window
---------------------------------------------------------------------------
local function statBox(title, help)
  local b = UI.Frame(frame, C.row, C.line, 1)
  b:SetHeight(64)
  b.title = UI.Text(b, "GameFontHighlightSmall", C.muted)
  b.title:SetPoint("TOPLEFT", 10, -8)
  b.title:SetText(title)
  b.value = UI.Text(b, "GameFontNormalLarge", C.text)
  b.value:SetPoint("TOPLEFT", b.title, "BOTTOMLEFT", 0, -5)
  b.sub = UI.Text(b, "GameFontHighlightSmall", C.muted)
  b.sub:SetPoint("BOTTOMLEFT", 10, 8)
  b.sub:SetPoint("RIGHT", b, "RIGHT", -6, 0)
  b.sub:SetWordWrap(false)
  b:EnableMouse(true)
  tip(b, title, help)
  return b
end

local function placeBoxes()
  local boxes = { W.boxRep, W.boxFavor, W.boxReceipt, W.boxGold }
  local gap = 8
  local w = (frame:GetWidth() - 24 - gap * (#boxes - 1)) / #boxes
  for i, b in ipairs(boxes) do
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", frame, "TOPLEFT", 12 + (i - 1) * (w + gap), -94)
    b:SetWidth(w)
  end
  if W.repBar then W.repBar:SetWidth(w - 2) end
end

local function savePos(f, store)
  local point, _, rel, x, y = f:GetPoint()
  store.point, store.rel, store.x, store.y = point, rel, x, y
end

local function buildScanBox(head)
  local box = CreateFrame("Button", nil, head, "BackdropTemplate")
  box:SetSize(BOX_W, 42)
  UI.Skin(box, C.row, C.line)
  box:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  box.iconBorder = UI.Frame(box, C.track, C.trim, 1)
  box.iconBorder:SetSize(34, 34)
  box.iconBorder:SetPoint("LEFT", 4, 0)
  box.icon = box.iconBorder:CreateTexture(nil, "ARTWORK")
  box.icon:SetPoint("TOPLEFT", 1, -1); box.icon:SetPoint("BOTTOMRIGHT", -1, 1)
  box.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  box.icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
  box.text = UI.Text(box, "GameFontHighlightSmall")
  box.text:SetPoint("LEFT", box.iconBorder, "RIGHT", 6, 0)
  box.text:SetWidth(BOX_W - 48)
  box:SetScript("OnClick", function(_, button)
    if button == "RightButton" or IsShiftKeyDown() then ns.Prices.quickScan() else ns.Prices.fullScan() end
  end)
  box:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(C.gold[1], C.gold[2], C.gold[3], 1)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("AH Database")
    GameTooltip:AddLine("Green check: scanned in the last 15 minutes. Yellow ?: up to a day old. Red X: older than a day, or never scanned.", 1, 1, 1, true)
    GameTooltip:AddLine("Click: full scan, every listing at once (the game allows one every 15 minutes, shared with Top Ramen Gear and Crafting). On cooldown, it runs a quick scan instead.", 1, 1, 1, true)
    GameTooltip:AddLine("Right-click: quick scan, only the Waylaid crates and the materials they ask for.", 1, 1, 1, true)
    GameTooltip:AddLine("Read only: nothing is bought.", 0.72, 0.68, 0.61, true)
    if not ns.Prices.isAHOpen() then GameTooltip:AddLine("Open the auction house to use this.", 1, 0.5, 0.4, true) end
    GameTooltip:Show()
  end)
  box:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(C.line[1], C.line[2], C.line[3], 1); GameTooltip:Hide() end)
  box.bar = box:CreateTexture(nil, "OVERLAY", nil, 1)
  box.bar:SetPoint("TOPLEFT", 1, -1); box.bar:SetPoint("BOTTOMLEFT", 1, 1)
  box.bar:SetColorTexture(0.29, 0.87, 0.5, 0.55)
  box.pct = box:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  box.pct:SetPoint("CENTER")
  box.pct:SetTextColor(1, 1, 1)
  if box.pct.GetFont then local f, size = box.pct:GetFont(); if f then box.pct:SetFont(f, size or 16, "OUTLINE") end end
  box.bar:Hide(); box.pct:Hide()
  box:SetScript("OnUpdate", function(self, elapsed)
    self.tick = (self.tick or 0) + (elapsed or 0)
    if self.tick < 0.1 then return end
    self.tick = 0
    local v = ns.Prices.progress()
    if v then
      self.bar:SetWidth(math.max(1, (self:GetWidth() - 2) * v)); self.bar:Show()
      self.pct:SetText(math.floor(v * 100) .. "%"); self.pct:Show()
      self.text:SetAlpha(0.35)
      self.wasBusy = true
    elseif self.wasBusy then
      self.wasBusy = nil
      self.bar:Hide(); self.pct:Hide(); self.text:SetAlpha(1)
    end
  end)
  return box
end

local function build()
  local saved = ns.db().window
  frame = UI.Window("TopRamenACAFrame")
  frame:Hide()
  frame:SetSize(math.max(MIN_W, math.min(MAX_W, saved.w or WIDTH)), math.max(MIN_H, math.min(MAX_H, saved.h or HEIGHT)))
  frame:SetResizable(true)
  if frame.SetResizeBounds then frame:SetResizeBounds(MIN_W, MIN_H, MAX_W, MAX_H)
  else
    if frame.SetMinResize then frame:SetMinResize(MIN_W, MIN_H) end
    if frame.SetMaxResize then frame:SetMaxResize(MAX_W, MAX_H) end
  end
  frame:SetFrameStrata("HIGH")
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); savePos(self, ns.db().window) end)
  if saved.point then frame:SetPoint(saved.point, UIParent, saved.rel or saved.point, saved.x or 0, saved.y or 0)
  else frame:SetPoint("CENTER") end
  ns.ApplyOpacity()
  tinsert(UISpecialFrames, "TopRamenACAFrame")

  UI.Grip(frame, function()
    local win = ns.db().window
    win.w, win.h = frame:GetWidth(), frame:GetHeight()
    savePos(frame, win)
  end)

  local head = UI.Header(frame, "Azeroth Commerce Authority")
  W.head = head
  W.scan = buildScanBox(head)
  W.scan:SetPoint("RIGHT", head.close, "LEFT", -8, 0)

  W.status = label(frame, "", "GameFontHighlightSmall")
  W.status:SetPoint("TOPLEFT", 16, -(UI.HEAD_H + 12))
  W.status:SetWordWrap(false)

  W.boxRep = statBox("Standing", "Your reputation with the Azeroth Commerce Authority (Durotar Supply and Logistics for the Horde), and how much is left to Honored.")
  W.repBar = UI.Bar(W.boxRep, 100, 3)
  W.repBar:SetPoint("BOTTOMLEFT", 1, 1)
  W.boxFavor = statBox("Merchant's Favor", "What you have, what all the receipts you still need cost (15 each), and how much more to earn. Sealed crates pay Favor at Marcy Baker.")
  W.boxReceipt = statBox("Receipts", "Forged Delivery Receipts in your bags, plus Notarized Shipping Containers (a crate with a receipt already on it), out of the receipt turn-ins left to Honored. Each is 50 rep (55 with the Legacy bonus). Buy receipts from the Uncertified Scribe at your faction's camp.")
  W.boxGold = statBox("Gold to Honored", "A rough total from here: the Favor you still need, at the typical gold per Favor of the crates for sale, plus a cheap crate for every receipt. Gets better as the addon learns.")
  placeBoxes()

  W.tabs = {}
  local prev
  for _, t in ipairs({
    { "favor", "Favor crates", 120, "Crates to fill for Merchant's Favor, cheapest gold per Favor first. Your bag crates are planned first, with your own materials." },
    { "receipt", "Receipt crates", 120, "The cheapest Waylaid crates of any kind, to put a Forged Delivery Receipt on for reputation." },
    { "writs", "Writs", 84, "Craftsman's Writs you could do today (in your bags or for sale), by zone: the writ, plus the item it asks for (bought or made), minus the coin you get back. Green: cheaper rep than the receipt route. Since the Dec 8 hotfix each writ is a one-time quest worth 175 / 225 / 300 rep. The one-time quests You're Hired! and Special Deliveries are at the top." },
    { "shop", "Shopping", 100, "Everything you've ticked, ready to send to Auctionator." },
    { "insights", "Insights", 100, "What your turn-ins have taught it: which crates pay the most Favor, and what each Favor really costs." },
    { "crates", "Crates", 90, "What every crate asks for, read from its tooltip." },
  }) do
    local key = t[1]
    local b = UI.Button(frame, t[3], 26, t[2], function() tab = key; ns.Refresh() end)
    if prev then b:SetPoint("LEFT", prev, "RIGHT", 6, 0) else b:SetPoint("TOPLEFT", 12, -168) end
    tip(b, t[2], t[4])
    W.tabs[key] = b
    prev = b
  end

  local function check(text, title, help, get, set)
    local c = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
    c:SetSize(24, 24)
    c.text = label(c, text)
    c.text:SetPoint("RIGHT", c, "LEFT", -2, 0)
    c.text:SetJustifyH("RIGHT")
    c:SetChecked(get())
    c:SetScript("OnClick", function(self) set(self:GetChecked() and true or false); ns.Recompute() end)
    tip(c, title, help)
    return c
  end
  W.legacy = check("+10% rep (Legacy)", "Legacy reputation bonus", "Tick if you have the +10% reputation Legacy bonus: receipts give 55 rep instead of 50, so you need fewer.",
    function() return (ns.settings().legacyBonus or 0) > 0 end, function(v) ns.settings().legacyBonus = v and 10 or 0 end)
  W.legacy:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -(UI.HEAD_H + 6))
  W.bags = check("Bag crates", "Crates in your bags", "Plan the Waylaid crates you're carrying first, using the materials you already have.",
    function() return ns.settings().includeBags end, function(v) ns.settings().includeBags = v end)
  W.bags:SetPoint("RIGHT", W.legacy.text, "LEFT", -14, 0)
  W.craft = check("Craft when cheaper", "Craft materials yourself",
    "For options like Bolt of Mageweave or Steel Bar: if you know the recipe, price its reagents (your bags, then a vendor, then the auction house) and make it when that beats buying it. Uses the recipes Top Ramen Crafting has recorded for this character: open your profession windows there once.",
    function() return ns.settings().craft ~= false end, function(v) ns.settings().craft = v end)
  W.craft:SetPoint("RIGHT", W.bags.text, "LEFT", -14, 0)
  W.status:SetPoint("RIGHT", W.craft.text, "LEFT", -16, 0)

  -- search: filters every list by name (crate, item, zone, customer...)
  local search = CreateFrame("EditBox", "TopRamenACASearch", frame, "InputBoxTemplate")
  search:SetSize(190, 20)
  search:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -36, -171)
  search:SetAutoFocus(false)
  search:SetMaxLetters(60)
  search.hint = label(search, HX.dim .. "Search (e.g. Artisan)|r")
  search.hint:SetPoint("LEFT", 2, 0)
  search:SetScript("OnTextChanged", function(self)
    local t = ns.trim(self:GetText() or ""):lower()
    search.hint:SetShown(t == "" and not self:HasFocus())
    W.clearSearch:SetShown(t ~= "")
    if t ~= W.query then
      W.query = t
      W.scroll:SetVerticalScroll(0)
      ns.Refresh()
    end
  end)
  search:SetScript("OnEditFocusGained", function() search.hint:Hide() end)
  search:SetScript("OnEditFocusLost", function(self) search.hint:SetShown((self:GetText() or "") == "") end)
  search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  tip(search, "Search", "Shows only the rows with every word you type: \"Artisan\" shows the Artisan crates, \"fabrics\" the fabric crates, \"Felwood\" or a customer's name the writs there. Ticks and totals still count everything you've ticked.")
  W.search = search
  W.clearSearch = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  W.clearSearch:SetSize(22, 22)
  W.clearSearch:SetPoint("LEFT", search, "RIGHT", 2, 0)
  W.clearSearch:SetScript("OnClick", function() search:SetText(""); search:ClearFocus() end)
  W.clearSearch:Hide()
  tip(W.clearSearch, "Clear the search")

  local well = UI.Panel(frame, C.well)
  well:SetPoint("TOPLEFT", 12, -TOP_LIST); well:SetPoint("BOTTOMRIGHT", -12, 44)
  W.header = CreateFrame("Frame", nil, frame)
  W.header:SetHeight(ROW_H)
  W.header:SetPoint("TOPLEFT", 20, -(TOP_LIST + 2))
  W.header:SetPoint("RIGHT", frame, "RIGHT", -40, 0)
  W.headerLeft = label(W.header, "")
  W.headerCells = {}
  for i = 1, MAX_CELLS do W.headerCells[i] = label(W.header, "") end
  local hl = frame:CreateTexture(nil, "ARTWORK")
  hl:SetColorTexture(1, 0.82, 0, 0.25); hl:SetHeight(1)
  hl:SetPoint("TOPLEFT", well, "TOPLEFT", 6, -24); hl:SetPoint("TOPRIGHT", well, "TOPRIGHT", -6, -24)

  local scroll = CreateFrame("ScrollFrame", "TopRamenACAScroll", frame, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 20, -(TOP_LIST + 28))
  scroll:SetPoint("BOTTOMRIGHT", -40, 50)
  W.scroll = scroll
  W.content = CreateFrame("Frame", nil, scroll)
  W.content:SetSize(frame:GetWidth() - 60, 1)
  scroll:SetScrollChild(W.content)

  W.empty = label(frame, "", "GameFontHighlight")
  W.empty:SetPoint("TOP", well, "TOP", 0, -60)
  W.empty:SetJustifyH("CENTER")

  W.lists = UI.Button(frame, 180, 24, "Create Auctionator lists", function() ns.SendLists() end)
  W.lists:SetPoint("BOTTOMLEFT", 12, 12)
  tip(W.lists, "Create Auctionator lists", "Makes \"Top Ramen: Favor crates\", \"Top Ramen: Receipt crates\" and \"Top Ramen: Writs\" from what you ticked (vendor items are left off). At the auction house, open Auctionator's Shopping tab and search the list.")
  W.goal = UI.Button(frame, 100, 24, "Tick to goal", function() ns.PickGoal() end)
  W.goal:SetPoint("LEFT", W.lists, "RIGHT", 6, 0)
  tip(W.goal, "Tick to goal", "Ticks what it takes to reach Honored, cheapest rep first: every writ you can do today that's cheaper rep than the receipt route, then for the rest, the cheapest crates for the Merchant's Favor you still need and a crate for every receipt. Replaces your ticks.")
  W.makes = UI.Button(frame, 96, 24, "Tick makes", function() ns.PickMakes() end)
  W.makes:SetPoint("LEFT", W.goal, "RIGHT", 6, 0)
  tip(W.makes, "Tick makes", "Ticks only the crates where a part is cheaper to make yourself (marked \"make\"), and unticks the rest on Favor crates.")
  W.clear = UI.Button(frame, 84, 24, "Clear all", function() ns.ClearPicks() end)
  W.clear:SetPoint("LEFT", W.makes, "RIGHT", 6, 0)
  tip(W.clear, "Clear all", "Unticks everything on Favor crates, Receipt crates and Writs.")
  W.footer = label(frame, "")
  W.footer:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -28, 19)
  W.footer:SetPoint("LEFT", W.clear, "RIGHT", 12, 0)
  W.footer:SetJustifyH("RIGHT")
  W.footer:SetWordWrap(false)

  frame:SetScript("OnSizeChanged", function()
    placeBoxes()
    W.content:SetWidth(math.max(100, (W.scroll:GetWidth() or (frame:GetWidth() - 60))))
    ns.Refresh()
  end)
  frame:SetScript("OnShow", function()
    W.content:SetWidth(math.max(100, (W.scroll:GetWidth() or (frame:GetWidth() - 60))))
    ns.Recompute()
  end)
end

function ns.ShowTab(name)
  if not frame then build() end
  tab = name
  if frame:IsShown() then ns.Refresh() else frame:Show() end
end

function ns.ToggleWindow()
  if not frame then build() end
  if frame:IsShown() then frame:Hide() else frame:Show() end
end
