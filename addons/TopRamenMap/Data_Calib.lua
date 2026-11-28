-- "You are here" line-ups that ship with the addon: spots where a player
-- stood (wx, wy, wz: world position from the locator) and clicked their
-- place on the map (mx, my: 0..1 across the map picture), per dungeon and
-- level. Players' own Alt-click spots are added to these.
local _, ns = ...
ns.CALIB = {
  ["The Stockade"] = {
    [1] = {
      { wx = 84.58,  wy = 0.71,  wz = -25.61, mx = 0.4968, my = 0.5358 },
      { wx = 128.69, wy = 0.54,  wz = -25.61, mx = 0.4984, my = 0.3607 },
      { wx = 129.94, wy = 44.83, wz = -33.94, mx = 0.3770, my = 0.3512 },
      { wx = 144.59, wy = 90.87, wz = -33.94, mx = 0.2571, my = 0.2992 },
    },
  },
}
