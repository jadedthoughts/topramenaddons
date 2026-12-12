-- Top Ramen Gear: relics (idols, librams, totems), 1.32.0. Their effects change one ability, so Gear can't read them
-- from the tooltip; each one's worth is written here as the stats it equals for a spec. Damage and threat relics
-- were simmed with WoWSims Forever (12 Dec 2026, its presets for each spec, 10,000 runs each, priced against
-- +60 attack power or +30 spell power on the same setup). Healer relics are worked out from their tooltips
-- (mana saved, crit on one spell, Swiftmend more often): estimates. Tank relics are split into threat (as spell
-- power or attack power) and survival (as Stamina), so the Tank focus slider applies to them.
local _, ns = ...
ns.RELICS = {
  -- Druid
  [23198]  = { bear = { ap = 33 } },                              -- Idol of Brutality: about +20 threat per second
  [279251] = { bear = { ap = 11 } },                              -- Idol of the Ursine Twins
  [272428] = { bear = { ap = 9 } },                               -- Enraged Idol
  [220606] = { cat = { ap = 61 } },                               -- Idol of the Dream: Rip
  [272427] = { cat = { ap = 31 } },                               -- Howling Idol: needs Shifting Power
  [22397]  = { cat = { ap = 24 } },                               -- Idol of Ferocity
  [272430] = { balance = { sp = 13 } },                           -- Swarming Idol
  [23197]  = { balance = { sp = 5 } },                            -- Idol of the Moon
  [279250] = { resto = { heal = 12 } },                           -- Idol of Swiftness: Swiftmend 3 sec sooner
  [272429] = { resto = { heal = 8 } },                            -- Idol of Synthesis: ~2 sec sooner (1 per HoT)
  [22398]  = { resto = { heal = 4 } },                            -- Idol of Rejuvenation: Regrowth +5% on Rejuvenation targets
  -- Paladin
  [23203]  = { ret = { ap = 48 }, pprot = { sp = 35, sta = 1 } }, -- Libram of Fervor: Seal of the Crusader
  [272435] = { ret = { ap = 21 }, pprot = { sp = 8 } },           -- Libram of Law: Judgement +4%
  [272434] = { pprot = { sp = 6, sta = 1 } },                     -- Sentinel's Libram
  [279247] = { pprot = { sta = 3 } },                             -- Steadfast Libram: block value while Holy Shield is up
  [272436] = { pholy = { mp5 = 8 } },                             -- Libram of Economy: Holy Light 5% cheaper
  [279248] = { pholy = { scrit = 13 } },                          -- Libram of Infusion: Holy Shock +6% crit
  -- Shaman
  [23199]  = { ele = { sp = 29 }, enh = { ap = 21 } },            -- Totem of the Storm
  [272432] = { enh = { ap = 40 } },                               -- Totem of the Maelstrom
  [22395]  = { enh = { ap = 20 }, ele = { sp = 3 } },             -- Totem of Rage: Shocks +2%
  [272433] = { enh = { ap = 14 }, ele = { sp = 2 } },             -- Burning Totem: Flame Shock +3 sec
  [228176] = { ele = { sp = 7 }, enh = { ap = 3 } },              -- Totem of Thunder: Lightning Bolt +1% crit
  [249398] = { sresto = { mp5 = 9 } },                            -- Polished Driftwood Icon: 8% of regen while casting
  [272431] = { sresto = { mp5 = 7 } },                            -- Tidal Totem: Healing Wave 5% cheaper
  [279249] = { sresto = { scrit = 17 } },                         -- Totem of Urgency: Lesser Healing Wave +4% crit
}
