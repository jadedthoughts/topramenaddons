-- Parser: turns Waylaid Crate tooltip lines into fill options.
-- Model: every tooltip line that names an amount + item is ONE option.
-- Filling any single option seals the crate. A line with " or " holds
-- several options; a line with " and " / "+" needs all of its items.

local _, ns = ...
local Trim = function(s) return ns.trim(s) end

local IGNORE = {
  "^Unique", "^Soulbound", "^Binds ", "^Requires Level", "^Requires [%a' ]+ %(%d+%)$",
  "^Item Level", "^Sell Price", '^"', "^Quest Item", "^Duration", "^<", "^Classes:",
  "^Cooldown", "^Equip:", "^Made by", "^This Item Begins", "^Account", "^Conjured",
  "^%d+ Slot", "^Durability", "^Races:",
}

local REJECT_NAME = { "Favor", "[Rr]eputation", "Cooldown", "[Cc]harges", "Slot", "Durability",
  "^[Ll]evel", "^min", "^sec", "^hour", "^day", "Experience", "^XP" }

local function ignoredLine(line)
  for _, p in ipairs(IGNORE) do
    if line:find(p) then return true end
  end
  return false
end

local function cleanName(n)
  n = Trim(n)
  n = n:gsub("[%.;!]+$", "")
  n = n:gsub("^of%s+", ""):gsub("^the%s+", "")
  return Trim(n)
end

local function validName(n)
  if not n or #n < 3 or not n:find("%a") then return false end
  for _, p in ipairs(REJECT_NAME) do
    if n:find(p) then return false end
  end
  return true
end

-- One "20 Linen Cloth" style chunk -> { name, qty, have }
function ns.ParseComponent(s)
  s = Trim(s)
  local name, have, qty

  -- "Linen Cloth: 12/40" or "Linen Cloth 12/40"
  name, have, qty = s:match("^(.-):?%s*(%d+)%s*/%s*(%d+)$")
  -- "12/40 Linen Cloth"
  if not name then
    have, qty, name = s:match("(%d+)%s*/%s*(%d+)%s+(%a[^%d]*)$")
  end
  -- "Requires 40 Linen Cloth" / "40x Linen Cloth" / "40 x Linen Cloth"
  if not name then
    qty, name = s:match("(%d+)%s*[xX]?%s+(%a[^%d]*)$")
  end
  -- "Linen Cloth x40" / "Linen Cloth: 40"
  if not name then
    name, qty = s:match("^(%a[^%d]-)%s*[xX:]%s*(%d+)$")
  end
  -- "Linen Cloth (40)"
  if not name then
    name, qty = s:match("^(%a[^%d]-)%s*%((%d+)%)$")
  end

  if not name then return nil end
  name = cleanName(name)
  qty = tonumber(qty)
  have = tonumber(have) or 0
  if not validName(name) or not qty or qty < 1 or qty > 1000 then return nil end
  return { name = name, qty = qty, have = have }
end

local function splitPlain(s, sep)
  local out, start = {}, 1
  local lower = s:lower()
  while true do
    local a, b = lower:find(sep, start, true)
    if not a then out[#out + 1] = s:sub(start); break end
    out[#out + 1] = s:sub(start, a - 1)
    start = b + 1
  end
  return out
end

local function parseOption(chunk)
  local comps = {}
  local parts = { chunk }
  if chunk:find("%+") then
    parts = splitPlain(chunk, "+")
  elseif chunk:lower():find(" and ", 1, true) then
    parts = splitPlain(chunk, " and ")
  end
  for _, p in ipairs(parts) do
    local c = ns.ParseComponent(p)
    if not c then return nil end
    comps[#comps + 1] = c
  end
  return #comps > 0 and comps or nil
end

-- Returns options = { { comp, comp }, { comp }, ... }
function ns.ParseCrateLines(lines)
  local options = {}
  -- Forever puts the whole list in one tooltip line ("Use: Fill the crate with any bundle from the
  -- following list:" then "- 40 Mageweave Cloth" ... on new lines inside it): split those apart first
  local split = {}
  for i, raw in ipairs(lines or {}) do
    if i == 1 then split[1] = raw
    else
      for part in tostring(raw):gmatch("[^\r\n]+") do split[#split + 1] = part end
    end
  end
  lines = split
  for i, raw in ipairs(lines) do
    local line = Trim(raw)
    if i > 1 and line ~= "" and line:find("%d") and not ignoredLine(line) then
      line = line:gsub("^Use:%s*", ""):gsub("^[%-%*]%s*", "")
      local chunks
      if line:lower():find(" or ", 1, true) then
        chunks = splitPlain(line, " or ")
        -- "20 Peacebloom, 20 Silverleaf or 20 Earthroot": commas are alternatives too
        local expanded = {}
        for _, c in ipairs(chunks) do
          for _, c2 in ipairs(splitPlain(c, ",")) do expanded[#expanded + 1] = c2 end
        end
        chunks = expanded
      else
        chunks = { line }
      end
      for _, c in ipairs(chunks) do
        local opt = parseOption(c)
        if opt then options[#options + 1] = opt end
      end
    end
  end
  return options
end

-- Look up (and cache) a crate's options. Live tooltip lines win for progress,
-- but a manual /traca define always takes priority.
function ns.GetCrateDef(name, lines)
  local defs = ns.db().crateDefs
  local d = defs[name]
  if d and d.manual then return d end
  -- a tooltip with just the name means the item hasn't loaded yet: keep what we had
  if lines and #lines > 1 then
    local opts = ns.ParseCrateLines(lines)
    local def = { options = opts, raw = lines, t = time() }
    -- Cache a clean copy (strip "have" progress so AH crates don't inherit it)
    if #opts > 0 or not d then
      local cache = { options = {}, raw = lines, t = def.t }
      for _, o in ipairs(opts) do
        local co = {}
        for _, c in ipairs(o) do co[#co + 1] = { name = c.name, qty = c.qty, have = 0 } end
        cache.options[#cache.options + 1] = co
      end
      if d and d.id then cache.id = d.id end
      defs[name] = cache
    end
    return def
  end
  return d
end

-- /traca define Waylaid Crate: Apprentice Herbs = 20 Peacebloom | 20 Silverleaf + 5 Earthroot
function ns.DefineCrate(text)
  local name, spec = (text or ""):match("^(.-)%s*=%s*(.+)$")
  if not name or name == "" then
    ns.say("usage: /traca define <crate name> = 20 Peacebloom | 20 Silverleaf")
    return
  end
  local options = {}
  for _, optText in ipairs(splitPlain(spec, "|")) do
    local opt = {}
    for _, compText in ipairs(splitPlain(optText, "+")) do
      local c = ns.ParseComponent(compText)
      if c then opt[#opt + 1] = c end
    end
    if #opt > 0 then options[#options + 1] = opt end
  end
  if #options == 0 then
    ns.say("couldn't read any options from: " .. spec)
    return
  end
  ns.db().crateDefs[Trim(name)] = { options = options, manual = true, t = time(), raw = { spec } }
  ns.say(string.format("saved %d option(s) for %s.", #options, Trim(name)))
  ns.refresh()
end

function ns.DescribeOption(opt)
  local parts = {}
  for _, c in ipairs(opt) do
    local need = c.qty - (c.have or 0)
    parts[#parts + 1] = need .. " " .. c.name
  end
  return table.concat(parts, " + ")
end

function ns.DumpCrates()
  local bag = ns.scanBags(true)
  if #bag.waylaid == 0 then
    ns.say("no Waylaid crates in your bags.")
    return
  end
  for _, c in ipairs(bag.waylaid) do
    ns.say("|cffffff00" .. c.name .. "|r")
    for i, l in ipairs(c.lines or {}) do print("   " .. i .. ": " .. l) end
    local opts = ns.ParseCrateLines(c.lines)
    if #opts == 0 then
      print("   |cffff5555No options understood.|r Use /traca define to enter them.")
    else
      for i, o in ipairs(opts) do print("   |cff55ff55option " .. i .. ":|r " .. ns.DescribeOption(o)) end
    end
  end
end
