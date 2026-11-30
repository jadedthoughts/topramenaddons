-- Top Ramen Commerce: make it yourself when that's cheaper.
-- Reads the recipes Top Ramen Crafting recorded for this character (only professions you've opened
-- there), so a crate option like 8 Bolt of Mageweave can be costed as the cloth to make it.
-- Reagents come from your bags first, then a vendor if one sells it, then the auction house.

local _, ns = ...

-- reagents vendors sell (copper each), the same list as Top Ramen Crafting's
ns.VENDOR = {
  [2320] = 10, [2321] = 100, [4291] = 500, [8343] = 2000, [14341] = 5000,   -- threads
  [2880] = 100, [3466] = 2000,                                              -- flux
  [4289] = 50, [2678] = 2, [2692] = 40, [3713] = 160,                       -- salt, spices
  [3371] = 4, [3372] = 40, [6217] = 124, [3857] = 500,                      -- vials, copper rod, coal
  [4399] = 200, [4400] = 2000, [6529] = 50, [6532] = 250, [6530] = 100,
  [2605] = 100, [6260] = 50, [2604] = 50, [2324] = 25, [2928] = 20, [2325] = 1000,
  [4341] = 500, [4342] = 2500, [4340] = 350,
}

-- what a vendor charges for it: Top Ramen Crafting records this whenever you open a merchant
function ns.vendorPrice(id)
  local d = TopRamenCraftDB
  local v = type(d) == "table" and type(d.vendor) == "table" and d.vendor[id]
  return v or ns.VENDOR[id]
end

local function professions()
  local d = TopRamenCraftDB
  if type(d) ~= "table" or type(d.chars) ~= "table" then return nil end
  local c = d.chars[(UnitName("player") or "?") .. "-" .. ((GetRealmName and GetRealmName()) or "?")]
  return c and c.professions
end

-- item ID -> { {prof, name, yield, reagents = { {id, n, name} } }, ... }, rebuilt every plan
function ns.BuildRecipeIndex()
  local idx, n, byName = {}, 0, {}
  local profs = professions()
  for prof, p in pairs(profs or {}) do
    for name, r in pairs(p.recipes or {}) do
      local out = tonumber(r.out) or 0
      if out > 0 and type(r.reagents) == "table" and #r.reagents > 0 then
        local ok = true
        for _, rg in ipairs(r.reagents) do if (tonumber(rg.id) or 0) == 0 then ok = false end end
        if ok then
          idx[out] = idx[out] or {}
          byName[name] = out
          table.insert(idx[out], { prof = prof, name = name, diff = r.diff,
            yield = math.max(1, ((r.min or 1) + (r.max or r.min or 1)) / 2), reagents = r.reagents })
          n = n + 1
        end
      end
    end
  end
  ns.recipeIndex = idx
  ns.recipeOutByName = byName -- recipe name (usually the item's name) -> the item it makes
  ns.craftData = profs ~= nil and n > 0
  return idx
end

function ns.RecipesFor(id) return id and ns.recipeIndex and ns.recipeIndex[id] end

-- every reagent the recipes for this item use (for the quick scan)
function ns.CraftReagentIDs(id)
  local out = {}
  for _, rec in ipairs(ns.RecipesFor(id) or {}) do
    for _, rg in ipairs(rec.reagents) do
      if not ns.vendorPrice(rg.id) then out[#out + 1] = rg.id end
    end
  end
  return out
end
