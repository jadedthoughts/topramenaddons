-- Top Ramen Gear: crafted upgrades (the Crafted tab) and what it needs to know about you
-- Every crafted item you could wear comes from CraftedGear.lua (WoWSims Forever's item database).
-- Gear keeps track of its own: your professions and skill (the skill list), and the recipes you've learned
-- (read whenever one of your profession windows is open). It doesn't need Top Ramen Crafting for any of it.
--   Bind on Pickup: only obtainable if you have that profession (you have to make it yourself).
--   Bind on Equip: anyone can make it for you or sell it, so it's always obtainable.
--   "Requires Engineering (250)" and the like: you need that profession and skill to wear it, whatever the bind.
local _, ns = ...

local GetInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local RequestItem = (C_Item and C_Item.RequestLoadItemDataByID) or function() end

---------------------------------------------------------------------------
-- a job: work something big out a bit per frame, keep the result until its key changes;
-- while items are still arriving from the server, it's redone every few seconds (up to a point)
---------------------------------------------------------------------------
local jobs = {}
local driver = CreateFrame("Frame")
-- 1.25.1: at most 2 ms of each frame (was 8, which you could feel), and while items are still arriving
-- it's worked out again at most every 6 seconds, only when more items have arrived since the last time
local BUDGET, RETRY = 2, 6
local function now() return GetTime and GetTime() or time() end
local function step()
  local busy = false
  for _, j in pairs(jobs) do
    -- 1.25.2: a job only runs while its tab is on screen; closing the window (or another tab) pauses it,
    -- and it carries on from where it was when the tab is shown again
    if j.co and not (j.page and not j.page:IsVisible()) then
      busy = true
      local t0 = debugprofilestop and debugprofilestop()
      repeat
        local ok, res = coroutine.resume(j.co)
        if not ok then
          j.co = nil; j.result = { error = tostring(res), list = {}, loading = 0 }; j.key = j.newKey; j.last = now()
          if j.onDone then pcall(j.onDone) end
        elseif coroutine.status(j.co) == "dead" then
          j.co = nil
          local old = j.result
          if j.key == j.newKey and old and (res.loading or 0) > 0 and (res.loading or 0) >= (old.loading or 0) * 0.95 then
            j.stuck = (j.stuck or 0) + 1
          else
            j.stuck = 0
          end
          j.result, j.key, j.last = res, j.newKey, now()
          if j.onDone then pcall(j.onDone) end
          -- items still arriving: look again in a few seconds (the next render starts a new run)
          if (res.loading or 0) > 0 and (j.stuck or 0) < 4 and C_Timer and j.onDone then
            local cb = j.onDone
            C_Timer.After(RETRY + 0.2, function() pcall(cb) end)
          end
        end
      until not j.co or not t0 or (debugprofilestop() - t0) > BUDGET
    end
  end
  if not busy then driver:SetScript("OnUpdate", nil) end
end
-- result (or nil while the first run is going), and whether it's still working
function ns.Job(name, key, fn, onDone, page)
  local j = jobs[name] or {}
  jobs[name] = j
  j.onDone, j.page = onDone, page
  if j.co then driver:SetScript("OnUpdate", step) end -- a paused job carries on
  local stale = j.key ~= key
  local retry = not stale and j.result and (j.result.loading or 0) > 0 and (j.stuck or 0) < 3 and now() - (j.last or 0) > RETRY
  if not j.co and (stale or retry or not j.result) then
    if stale then j.stuck = 0 end
    j.newKey = key
    j.co = coroutine.create(fn)
    driver:SetScript("OnUpdate", step)
  end
  return (j.key == key or j.co) and j.result or nil, j.co ~= nil
end
-- something that changes every score (gear, talents, settings): the jobs start over
local stamp = 0
local gains = {}
function ns.JobStamp() return stamp end
function ns.JobsChanged() stamp = stamp + 1; wipe(gains) end
-- ns.Gain, remembered until your gear, talents or settings change (an item still loading isn't remembered)
function ns.JobGain(it, mode, scen)
  if it.pending or it.provisional then return ns.Gain(it, mode, scen) end
  local k = mode .. (scen or 1) .. it.link
  local v = gains[k]
  if v == nil then v = ns.Gain(it, mode, scen) or false; gains[k] = v end
  return v or nil
end

---------------------------------------------------------------------------
-- your professions and the recipes you know
---------------------------------------------------------------------------
local PROF_HEADERS = { ["Professions"] = true, ["Secondary Skills"] = true }
if TRADE_SKILLS then PROF_HEADERS[TRADE_SKILLS] = true end
if SECONDARY_SKILLS then PROF_HEADERS[SECONDARY_SKILLS] = true end

-- { [profession name] = skill } for this character
function ns.MyProfessions()
  local out = {}
  if GetNumSkillLines and GetSkillLineInfo then
    local header
    for i = 1, (GetNumSkillLines() or 0) do
      local name, isHeader, _, rank = GetSkillLineInfo(i)
      if isHeader then header = name
      elseif name and header and PROF_HEADERS[header] then out[name] = rank or 0 end
    end
  end
  if not next(out) and GetProfessions and GetProfessionInfo then
    for _, idx in ipairs({ GetProfessions() }) do
      if idx then
        local name, _, rank = GetProfessionInfo(idx)
        if name then out[name] = rank or 0 end
      end
    end
  end
  return out
end

local function charKey()
  local n = UnitName and UnitName("player") or "?"
  local r = GetRealmName and GetRealmName() or ""
  return n .. "-" .. r
end
local function known()
  ns.db.known = ns.db.known or {}
  local k = charKey()
  ns.db.known[k] = ns.db.known[k] or { spells = {}, items = {} }
  return ns.db.known[k]
end

-- read the open profession window: every learned recipe and what it makes
local function readRecipes()
  if not ns.db then return end
  local kn, added = known(), 0
  local T = C_TradeSkillUI
  if T and T.GetAllRecipeIDs and T.GetRecipeInfo then
    if T.IsTradeSkillLinked and T.IsTradeSkillLinked() then return end -- someone else's
    if (T.IsTradeSkillGuild and T.IsTradeSkillGuild()) or (T.IsNPCCrafting and T.IsNPCCrafting()) then return end
    for _, id in ipairs(T.GetAllRecipeIDs() or {}) do
      local ok, info = pcall(T.GetRecipeInfo, id)
      if ok and info and info.learned and not kn.spells[id] then
        kn.spells[id] = true; added = added + 1
        local s = T.GetRecipeSchematic and select(2, pcall(T.GetRecipeSchematic, id, false))
        local out = type(s) == "table" and s.outputItemID
        if out then kn.items[out] = true end
      end
    end
  elseif GetNumTradeSkills and GetTradeSkillItemLink then
    if IsTradeSkillLinked and IsTradeSkillLinked() then return end
    for i = 1, (GetNumTradeSkills() or 0) do
      local link = GetTradeSkillItemLink(i)
      local id = link and tonumber(link:match("item:(%d+)"))
      if id and not kn.items[id] then kn.items[id] = true; added = added + 1 end
    end
  end
  if added > 0 then ns.JobsChanged(); if ns.RefreshWindow then ns.RefreshWindow() end end
end

local function isPlayerSpell(id)
  if not (id and id > 0 and IsPlayerSpell) then return false end
  local ok, yes = pcall(IsPlayerSpell, id)
  return ok and yes or false
end

-- what Gear can tell about a crafted item for you:
-- { prof, skill (yours, or nil), knows (recipe learned), canMake, obtainable, why }
function ns.CraftStatus(id, it, profs)
  local c = ns.CRAFTED and ns.CRAFTED[id]
  if not c then return nil end
  profs = profs or ns.MyProfessions()
  local prof, spell = c[1], c[2]
  local kn = ns.db and known() or { spells = {}, items = {} }
  local st = { prof = prof, skill = profs[prof] }
  st.knows = kn.spells[spell] or kn.items[id] or isPlayerSpell(spell) or false
  st.canMake = st.skill ~= nil and st.knows
  st.obtainable = true
  if it and it.bop and not st.skill then st.obtainable, st.why = false, "Bind on Pickup: needs " .. prof end
  if it and it.reqProf then
    local mine = profs[it.reqProf]
    if not mine or (it.reqSkill and mine < it.reqSkill) then
      st.obtainable, st.why = false, "needs " .. it.reqProf .. " (" .. (it.reqSkill or "?") .. ") to wear"
    end
  end
  return st
end

-- the note shown next to a crafted item
function ns.CraftNote(st, it)
  local HX = ns.UI.HEX
  local bind = it and (it.bop and "Bind on Pickup" or "Bind on Equip") or ""
  if st.canMake then return HX.green .. "You can craft this|r" .. HX.dim .. " · " .. bind .. "|r" end
  if st.skill and not st.knows then return bind .. HX.dim .. " · you have " .. st.prof .. ", recipe not learned|r" end
  if not st.obtainable then return HX.red .. (st.why or "") .. "|r" end
  return bind .. HX.dim .. " · a " .. st.prof:lower() .. " crafter can make it|r"
end

---------------------------------------------------------------------------
-- the crafted upgrades for you
---------------------------------------------------------------------------
-- opts: { lo, hi (required level range, nil = no limit), mine (only what I can get), make (only what I can make),
--         all (non-upgrades too) }
-- returns { list = { { it, id, st, g1, g3, later } }, loading, hidden }
function ns.CraftedUpgrades(mode, opts)
  local lvl = ns.Level() or 60
  local profs = ns.MyProfessions()
  local list, loading, hidden, asked, n = {}, 0, 0, 0, 0
  local co = coroutine.running()
  for id, c in pairs(ns.CRAFTED or {}) do
    n = n + 1
    if co and n % 40 == 0 then coroutine.yield() end
    local rl = c[3] or 0
    if (not opts.lo or rl >= opts.lo) and (not opts.hi or rl <= opts.hi) then
      local _, link = GetInfo(id)
      if not link then
        loading = loading + 1
        if asked < 60 then RequestItem(id); asked = asked + 1 end
      else
        local it = ns.ItemStats(link)
        if it then
          if it.pending or it.provisional then loading = loading + 1 end
          local st = ns.CraftStatus(id, it, profs)
          if (opts.mine and not st.obtainable) or (opts.make and not st.canMake) then
            hidden = hidden + 1
          else
            local g1 = ns.JobGain(it, mode, 1)
            if g1 and (g1 > 0.05 or opts.all) then
              list[#list + 1] = { it = it, id = id, st = st, g1 = g1, g3 = mode == "bear" and ns.db.showBear3 and ns.JobGain(it, mode, 3) or nil,
                later = (it.rl or 0) > lvl }
            end
          end
        end
      end
    end
  end
  table.sort(list, function(a, b) return a.g1 > b.g1 end)
  return { list = list, loading = loading, hidden = hidden }
end

---------------------------------------------------------------------------
-- the Crafted tab (look: see UI.lua)
---------------------------------------------------------------------------
local UI, C, HX
local page, specs, scroll, content, layout
local rowsUI, cards, heads = {}, {}, {}
local ROWH, HEAD_H = 56, 58
local SLOTNAME = { head = "Head", neck = "Neck", shoulder = "Shoulder", back = "Back", chest = "Chest", wrist = "Wrist",
  hands = "Hands", waist = "Waist", legs = "Legs", feet = "Feet", finger = "Ring", trinket = "Trinket",
  weapon2h = "Two-hand", weapon1h = "One-hand", offhand = "Off-hand", relic = "Relic",
  ranged = "Ranged", offweapon = "Off-hand weapon", shield = "Shield" }
ns.PROF_COLOR = {
  Leatherworking = { { 0.22, 0.15, 0.08 }, { 0.93, 0.74, 0.5 } }, Blacksmithing = { { 0.16, 0.17, 0.2 }, { 0.75, 0.8, 0.9 } },
  Tailoring = { { 0.2, 0.11, 0.22 }, { 0.9, 0.7, 0.95 } }, Engineering = { { 0.2, 0.18, 0.08 }, { 0.95, 0.85, 0.45 } },
  Enchanting = { { 0.1, 0.13, 0.25 }, { 0.65, 0.75, 1 } }, Alchemy = { { 0.1, 0.2, 0.12 }, { 0.6, 0.95, 0.65 } },
}
local session = {}
local function mineOnly() if session.mine == nil then session.mine = true end return session.mine end
local function makeOnly() return session.make and true or false end
local function within() if session.within == nil then session.within = ns.db.dgWithinDefault ~= false end return session.within end
local function levels() return ns.db.dgWithinLevels or 5 end

local function fmt(d)
  if not d or math.abs(d) < 0.05 then return HX.dim .. "±0|r" end
  return (d > 0 and HX.green or HX.red) .. string.format("%+.1f", d) .. "|r"
end
local function footer(t) local f = page and page:GetParent(); if f and f.footer then f.footer:SetText(t) end end

-- a coloured profession tag, like the Dungeons tab's BOSS / QUEST tags
function ns.ProfTag(tag, prof, short)
  local pc = ns.PROF_COLOR[prof] or { { 0.16, 0.16, 0.16 }, { 0.8, 0.8, 0.8 } }
  tag.text:SetText((short or prof):upper())
  tag:SetBackdropColor(pc[1][1], pc[1][2], pc[1][3], 1)
  tag.text:SetTextColor(pc[2][1], pc[2][2], pc[2][3])
  tag:SetWidth((tag.text:GetStringWidth() or 30) + 12)
end

local function newRow(i)
  local r = UI.Frame(content, C.row)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * ROWH)
  r:SetSize(600, ROWH - 4)
  r.item = ns.MakeCell(r, 8, 296, 36, true)
  r.tag = UI.Frame(r, C.row)
  r.tag:SetHeight(18)
  r.tag.text = UI.Text(r.tag, "GameFontHighlightSmall", nil, 9)
  r.tag.text:SetPoint("CENTER"); r.tag.text:SetJustifyH("CENTER")
  r.note = UI.Text(r, "GameFontHighlightSmall", C.text)
  r.note:SetWordWrap(false)
  r.bar = UI.Bar(r, 56)
  r.gain = UI.Text(r, "GameFontHighlight")
  r.lvl = UI.Text(r, "GameFontHighlight", C.muted)
  r:Hide()
  rowsUI[i] = r
  return r
end

local function relayout()
  local w = scroll and scroll:GetWidth()
  if not w or w < 100 then return end
  content:SetWidth(w)
  local itemW = math.floor(w * 0.38)
  local srcX, gainX, lvlX = itemW + 16, w - 230, w - 44
  for _, r in ipairs(rowsUI) do
    r:SetWidth(w)
    ns.PlaceCell(r.item, 8, itemW)
    r.tag:ClearAllPoints(); r.tag:SetPoint("LEFT", srcX, 7)
    r.note:ClearAllPoints(); r.note:SetPoint("TOPLEFT", r.tag, "BOTTOMLEFT", 0, -5); r.note:SetPoint("RIGHT", r, "LEFT", gainX - 10, 0)
    r.bar:ClearAllPoints(); r.bar:SetPoint("LEFT", gainX, 0)
    r.gain:ClearAllPoints(); r.gain:SetPoint("LEFT", r.bar, "RIGHT", 8, 0)
    r.lvl:ClearAllPoints(); r.lvl:SetPoint("LEFT", lvlX, 0)
  end
  local function at(h, x) h:ClearAllPoints(); h:SetPoint("TOPLEFT", 16 + x, -(HEAD_H + 140)) end
  at(heads.item, 8); at(heads.src, srcX); at(heads.gain, gainX); at(heads.lvl, lvlX)
  local cw = math.floor((page:GetWidth() - 32 - 250 - 2 * 10) / 3)
  for n, c in ipairs(cards) do
    c:ClearAllPoints(); c:SetPoint("TOPLEFT", 16 + (n - 1) * (cw + 10), -(HEAD_H + 72)); c:SetWidth(cw)
  end
end

function ns.RenderCrafted()
  if not page or not page:IsShown() then return end
  local mode = ns.CurrentMode()
  if specs then specs:Update(mode) end
  local f = page:GetParent()
  if f and f.who then f.who:SetText(UI.WhoAmI()) end
  local lvl = ns.Level() or 60
  local opts = { hi = within() and (lvl + levels()) or nil, mine = mineOnly(), make = makeOnly() }
  local key = table.concat({ "crafted", mode, tostring(opts.hi), tostring(opts.mine), tostring(opts.make), lvl, ns.JobStamp() }, "|")
  local res, working = ns.Job("crafted", key, function() return ns.CraftedUpgrades(mode, opts) end, ns.RenderCrafted, page)
  res = res or { list = {}, loading = 1, hidden = 0 }
  if res.error then footer(HX.red .. "Error: " .. res.error .. "|r"); return end
  local list = res.list
  for i = #rowsUI + 1, #list do newRow(i) end
  relayout()
  content:SetHeight(math.max(1, #list * ROWH))
  local maxG = 0.1
  for _, e in ipairs(list) do if e.g1 > maxG then maxG = e.g1 end end
  local profs, mine = {}, 0
  for i, r in ipairs(rowsUI) do
    local e = list[i]
    if e then
      r:Show()
      local top = (i == 1)
      ns.SetCell(r.item, { e.it }, { glow = top, star = top })
      local _, _, _, _, _, _, sub = GetInfo(e.it.link)
      r.item.sub:SetText((SLOTNAME[e.it.s] or "") .. (sub and sub ~= "" and (" · " .. sub) or ""))
      ns.RowStyle(r, top and "gold" or nil)
      ns.ProfTag(r.tag, e.st.prof)
      r.note:SetText(ns.CraftNote(e.st, e.it))
      local t = fmt(e.g1)
      if mode == "bear" and ns.db.showBear3 then t = t .. HX.dim .. " · 3t |r" .. fmt(e.g3) end
      r.gain:SetText(t)
      r.bar:SetValue(e.g1 > 0 and e.g1 / maxG or 0)
      r.lvl:SetText(e.later and (HX.red .. e.it.rl .. "|r") or (e.it.rl and e.it.rl > 0 and tostring(e.it.rl) or "–"))
      profs[e.st.prof] = true
      if e.st.canMake then mine = mine + 1 end
    else
      r:Hide()
    end
  end
  local pl = {}
  for p in pairs(profs) do pl[#pl + 1] = p end
  table.sort(pl)
  cards[1].value:SetText((#list > 0 and HX.green or HX.text) .. #list .. "|r")
  cards[2].value:SetText(#list > 0 and (HX.gold .. string.format("%+.1f", list[1].g1) .. "|r") or (HX.dim .. "–|r"))
  cards[3].value:SetText(mine > 0 and (HX.green .. mine .. "|r") or (HX.dim .. "0|r"))
  local msg
  if working and #list == 0 then msg = "Working out crafted upgrades…"
  elseif #list == 0 then msg = "No crafted item beats what you're wearing for " .. ns.ModeName(mode) .. "."
  else msg = "Crafted items from WoWSims Forever · " .. table.concat(pl, ", ") end
  if (res.hidden or 0) > 0 then msg = msg .. HX.dim .. "  ·  " .. res.hidden .. " hidden by the filters|r" end
  if (res.loading or 0) > 0 then msg = msg .. HX.dim .. "  ·  loading " .. res.loading .. " item(s)…|r" end
  local kn = ns.db.known and ns.db.known[charKey()]
  if not kn or not next(kn.spells or {}) and not next(kn.items or {}) then
    msg = msg .. HX.dim .. "  ·  open your profession windows once so Gear knows your recipes|r"
  end
  footer(msg)
end

local function filter(p, text, y, onClick, tip)
  local c = CreateFrame("CheckButton", nil, p, "UICheckButtonTemplate")
  c:SetSize(22, 22)
  c:SetPoint("TOPRIGHT", -226, y)
  local t = c.text or c.Text or c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  t:ClearAllPoints(); t:SetPoint("LEFT", c, "RIGHT", 2, 0); t:SetFontObject("GameFontHighlightSmall")
  t:SetText(text)
  c:SetScript("OnClick", onClick)
  if tip then
    c:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_LEFT"); GameTooltip:SetText(text, 1, 0.82, 0)
      GameTooltip:AddLine(tip, 1, 1, 1, true); GameTooltip:Show()
    end)
    c:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end
  return c, t
end

function ns.BuildCrafted(p, specSwitcher)
  UI = ns.UI; C, HX = UI.C, UI.HEX
  page, specs = p, specSwitcher
  for n, label in ipairs({ "CRAFTED UPGRADES", "BEST ONE", "YOU CAN CRAFT" }) do
    local c = UI.Frame(p, C.row, C.line)
    c:SetHeight(56)
    c.label = UI.Text(c, "GameFontHighlightSmall", C.muted, 10)
    c.label:SetPoint("TOPLEFT", 12, -9); c.label:SetText(label)
    c.value = UI.Text(c, "GameFontNormalLarge", C.text)
    c.value:SetPoint("BOTTOMLEFT", 12, 9); c.value:SetPoint("RIGHT", -8, 0); c.value:SetWordWrap(false)
    c.value:SetText("–")
    cards[n] = c
  end
  local mine = filter(p, "Only what I can get", -(HEAD_H + 70), function(self) session.mine = self:GetChecked() and true or false; ns.RenderCrafted() end,
    "Hides Bind on Pickup items for professions you don't have, and items that need a profession to wear (like Engineering goggles) that you don't have the skill for. Bind on Equip items always show: a crafter can make them for you.")
  local make = filter(p, "Only what I can craft myself", -(HEAD_H + 92), function(self) session.make = self:GetChecked() and true or false; ns.RenderCrafted() end,
    "Only items you have the profession for and whose recipe you've learned. Open each profession window once so Gear can read your recipes.")
  local win, wt = filter(p, "", -(HEAD_H + 114), function(self) session.within = self:GetChecked() and true or false; ns.RenderCrafted() end)
  p:SetScript("OnShow", function()
    mine:SetChecked(mineOnly()); make:SetChecked(makeOnly()); win:SetChecked(within())
    wt:SetText("Usable within " .. levels() .. " levels")
    ns.RenderCrafted()
  end)
  for _, k in ipairs({ { "item", "ITEM" }, { "src", "PROFESSION" }, { "gain", "GAIN" }, { "lvl", "LVL" } }) do
    local h = CreateFrame("Frame", nil, p)
    h:SetSize(90, 18)
    h.text = UI.Text(h, "GameFontHighlightSmall", C.muted, 10)
    h.text:SetPoint("LEFT"); h.text:SetText(k[2])
    heads[k[1]] = h
  end
  scroll, content = ns.MakeScroll(p, "TopRamenGearCraftedScroll", -(HEAD_H + 158))
  return function() relayout(); ns.RenderCrafted() end
end

---------------------------------------------------------------------------
-- events: read recipes when a profession window opens; scores change with gear and talents
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_DATA_SOURCE_CHANGED",
  "NEW_RECIPE_LEARNED", "SKILL_LINES_CHANGED", "PLAYER_EQUIPMENT_CHANGED", "CHARACTER_POINTS_CHANGED",
  "PLAYER_LEVEL_UP" }) do pcall(ev.RegisterEvent, ev, e) end
local pendingRead = false
ev:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_LOGIN" then
    if ns.db and ns.db.showCrafted == nil then ns.db.showCrafted = true end
    return
  end
  if event:find("^TRADE_SKILL") or event == "NEW_RECIPE_LEARNED" then
    if pendingRead then return end
    pendingRead = true
    C_Timer.After(1, function() pendingRead = false; pcall(readRecipes) end)
    return
  end
  ns.JobsChanged()
end)
do
  local orig = ns.ClearScores
  if orig then ns.ClearScores = function(...) ns.JobsChanged(); return orig(...) end end
end
