-- Top Ramen Commerce: Craftsman's Writs known in WoW Forever (conquestcapped.com's Forever writ guide, Nov 2026).
-- Each row: item asked for, quantity, tier (J / E / A), profession and skill, customer, zone, coordinates.
-- The writ item itself is "Craftsman's Writ: <item>". Customers marked "?" aren't confirmed yet:
-- the quest shows them on your map once you accept it.

local _, ns = ...

-- December 8, 2026 hotfix: more rep and gold, Expert needs level 20 and Artisan level 35,
-- and every writ is a one-time quest (they were daily). Gold is "up to" an amount, so the starting
-- estimate is half of that until your own turn-ins show what it really pays.
ns.WRIT_CHANGED = 1796688000 -- Dec 8, 2026: coin seen before this was the old payout
ns.WRIT_TIER = {
  J = { name = "Journeyman", rep = 175, max = 10000, coin = 5000, level = 0 },   -- up to 1g
  E = { name = "Expert", rep = 225, max = 25000, coin = 12500, level = 20 },     -- up to 2g 50s
  A = { name = "Artisan", rep = 300, max = 60000, coin = 30000, level = 35 },    -- up to 6g
}

-- one-time quests from Dokimi or Marcy Baker (Dec 8, 2026)
ns.ONE_TIME = {
  { title = "You're Hired!", rep = 3000, favor = 25, kind = "crates", n = 3,
    text = "Turn in 3 more stocked (Sealed) Waylaid Crates. Needs a Shipping Label. Gives a Sealed Journeyman Writ too." },
  { title = "Special Deliveries", rep = 4000, favor = 30, kind = "writs", n = 3,
    text = "Fulfill 3 Craftsman's Writs (ones done since Dec 8 count). Needs You're Hired! first. Gives your choice of a Sealed writ too." },
}

local W = {
  -- Journeyman
  { "Elixir of Lesser Agility", 1, "J", "Alchemy", 165, "Ziz Fizziks", "Stonetalon Mountains" },
  { "Rough Bronze Leggings", 1, "J", "Blacksmithing", 120, "Ziz Fizziks", "Stonetalon Mountains" },
  { "Shadow Goggles", 1, "J", "Engineering", 145, "Ziz Fizziks", "Stonetalon Mountains" },
  { "Heavy Quiver", 1, "J", "Leatherworking", 145, "Ziz Fizziks", "Stonetalon Mountains" },
  { "Red Woolen Boots", 1, "J", "Tailoring", 80, "Ziz Fizziks", "Stonetalon Mountains" },
  { "Draught of Water Breathing", 1, "J", "Alchemy", 120, "Kixxle", "Wetlands" },
  { "Green Iron Boots", 1, "J", "Blacksmithing", 150, "Kixxle", "Wetlands" },
  { "Crafted Solid Shot", 200, "J", "Engineering", 125, "Kixxle", "Wetlands" },
  { "Red Whelp Gloves", 1, "J", "Leatherworking", 120, "Kixxle", "Wetlands" },
  { "Spider Silk Slippers", 1, "J", "Tailoring", 135, "Kixxle", "Wetlands" },
  { "Shadow Protection Potion", 1, "J", "Alchemy", 160, "Kzixx", "Duskwood", "81.8, 19.8" },
  { "Minor Recombobulator", 1, "J", "Engineering", 165, "Kzixx", "Duskwood", "81.8, 19.8" },
  { "Dark Leather Tunic", 1, "J", "Leatherworking", 100, "Kzixx", "Duskwood", "81.8, 19.8" },
  { "Small Silk Pack", 1, "J", "Tailoring", 145, "Kzixx", "Duskwood", "81.8, 19.8" },
  { "Silver Skeleton Key", 1, "J", "Blacksmithing", 75, "Battered Trunk (in a crypt)", "Duskwood" },
  { "Elixir of Defense", 1, "J", "Alchemy", 215, "Rizzle Brassbolts", "Thousand Needles" },
  { "Big Bronze Knife", 1, "J", "Blacksmithing", 110, "\"Plucky\" Johnson", "Thousand Needles", "79.6, 75.6" },
  { "Big Bronze Bomb", 1, "J", "Engineering", 140, "Razzeric", "Thousand Needles" },
  { "Barbaric Gloves", 1, "J", "Leatherworking", 150, "Goblin Pit Boss", "Thousand Needles" },
  { "Greater Adept's Robe", 1, "J", "Tailoring", 115, "Magus Tirth", "Thousand Needles" },
  { "Elixir of Wisdom", 1, "J", "Alchemy", 120, "Muggol Breezebeard", "Arathi Highlands", "48.8, 55.8" },
  { "Golden Rod", 1, "J", "Blacksmithing", 130, "Muggol Breezebeard", "Arathi Highlands", "48.8, 55.8" },
  { "Explosive Sheep", 1, "J", "Engineering", 175, "Alyce", "Arathi Highlands", "34.0, 23.2" },
  { "Fine Leather Pants", 1, "J", "Leatherworking", 105, "Alyce", "Arathi Highlands", "34.0, 23.2" },
  { "Blue Overalls", 1, "J", "Tailoring", 100, "Alyce", "Arathi Highlands", "34.0, 23.2" },
  { "Lesser Mana Potion", 1, "J", "Alchemy", 145, "Ash'alari", "Ashenvale", "60.2, 72.6" },
  { "Iridescent Hammer", 1, "J", "Blacksmithing", 145, "Cowardly Peon", "Ashenvale", "78.4, 68.8" },
  { "Azure Silk Hood", 1, "J", "Tailoring", 130, "Cowardly Peon", "Ashenvale", "78.4, 68.8" },
  { "Moonsight Rifle", 1, "J", "Engineering", 170, "Grembly", "Ashenvale" },
  { "Herbalist's Gloves", 1, "J", "Leatherworking", 135, "Murache", "Ashenvale" },
  { "Lesser Troll's Blood Elixir", 1, "J", "Alchemy", 150, "Short John Mithril", "Stranglethorn Vale", "29.6, 47.4" },
  { "Green Iron Gauntlets", 1, "J", "Blacksmithing", 155, "\"Sea Wolf\" MacKinley", "Stranglethorn Vale" },
  { "Gnomish Universal Remote", 1, "J", "Engineering", 150, "Scooty", "Stranglethorn Vale", "27.6, 77.4" },
  { "Dark Leather Shoulders", 1, "J", "Leatherworking", 140, "Narkk", "Stranglethorn Vale" },
  { "Colorful Kilt", 1, "J", "Tailoring", 95, "Hekshi", "Stranglethorn Vale" },
  { "Pearl-Handled Dagger", 1, "J", "Blacksmithing", 115, "Alan Sneeks", "Alterac Mountains", "30.6, 61.0" },
  { "Ornate Spyglass", 1, "J", "Engineering", 160, "Alan Sneeks", "Alterac Mountains", "30.6, 61.0" },
  { "Lesser Wizard's Robe", 1, "J", "Tailoring", 130, "Alan Sneeks", "Alterac Mountains", "30.6, 61.0" },
  { "Heavy Leather Ball", 1, "J", "Leatherworking", 125, "Sos'mol", "Alterac Mountains", "38.4, 61.2" },
  { "Phoenix Pants", 1, "J", "Tailoring", 125, "Bath'rah the Windwatcher", "Alterac Mountains" },
  { "Free Action Potion", 1, "J", "Alchemy", 175, "Webbed Mudsnout Gnoll", "Hillsbrad Foothills", "62.2, 69.2" },
  { "Heavy Bronze Mace", 1, "J", "Blacksmithing", 135, "Gorgrash", "Hillsbrad Foothills", "80.0, 48.2" },
  { "Practice Lock", 1, "J", "Engineering", 115, "Gorgrash", "Hillsbrad Foothills", "80.0, 48.2" },
  { "Pilferer's Gloves", 1, "J", "Leatherworking", 140, "Kris Legace", "Hillsbrad Foothills" },
  -- Expert
  { "Lesser Invisibility Potion", 1, "E", "Alchemy", 185, "Centaur Pariah", "Desolace" },
  { "Inlaid Mithril Cylinder", 1, "E", "Blacksmithing", 200, "Bibbly F'utzbuckle", "Desolace" },
  { "Advanced Target Dummy", 1, "E", "Engineering", 185, "Bibbly F'utzbuckle", "Desolace" },
  { "Guardian Cloak", 1, "E", "Leatherworking", 180, "Azore Aldamort", "Desolace" },
  { "Shadoweave Gloves", 1, "E", "Tailoring", 205, "Willow", "Desolace" },
  { "Lesser Stoneshield Potion", 1, "E", "Alchemy", 230, "Mudcrush Durtfeet", "Dustwallow Marsh" },
  { "Steel Weapon Chain", 1, "E", "Blacksmithing", 190, "Ugbert", "Dustwallow Marsh" },
  { "Craftsman's Monocle", 1, "E", "Engineering", 205, "The Ravenous", "Dustwallow Marsh" },
  { "Dusky Bracers", 1, "E", "Leatherworking", 180, "The Ravenous", "Dustwallow Marsh" },
  { "Crimson Silk Robe", 1, "E", "Tailoring", 185, "Tabetha", "Dustwallow Marsh" },
  { "Nature Protection Potion", 1, "E", "Alchemy", 210, "Greta Mosshoof", "Felwood" },
  { "Ornate Mithril Shoulders", 1, "E", "Blacksmithing", 220, "Taronn Redfeather", "Felwood" },
  { "Goblin Land Mine", 1, "E", "Engineering", 215, "Jessir Moonbow", "Felwood" },
  { "Wild Leather Helmet", 1, "E", "Leatherworking", 220, "Ivy Leafrunner", "Felwood" },
  { "Shadoweave Robe", 1, "E", "Tailoring", 195, "Eridan Bluewind", "Felwood" },
  { "Great Rage Potion", 1, "E", "Alchemy", 195, "Dendrite Starblaze", "Moonglade" },
  { "Moonsteel Broadsword", 1, "E", "Blacksmithing", 180, "Meliri", "Moonglade" },
  { "Unstable Trigger", 1, "E", "Engineering", 200, "Narianna", "Moonglade" },
  { "Quickdraw Quiver", 1, "E", "Leatherworking", 220, "Narianna", "Moonglade" },
  { "Star Belt", 1, "E", "Tailoring", 185, "Mylentha Riverbend", "Moonglade" },
  { "Mana Potion", 1, "E", "Alchemy", 180, "Spek", "Riverglades" },
  { "Golden Scale Coif", 1, "E", "Blacksmithing", 190, "Spek", "Riverglades" },
  { "Flash Bomb", 1, "E", "Engineering", 185, "Spek", "Riverglades" },
  { "Swift Boots", 1, "E", "Leatherworking", 195, "Spek", "Riverglades" },
  { "Black Mageweave Vest", 1, "E", "Tailoring", 185, "Spek", "Riverglades" },
  { "Fire Protection Potion", 1, "E", "Alchemy", 210, "Durganon", "Searing Gorge" },
  { "Solid Sharpening Stone", 1, "E", "Blacksmithing", 175, "Master Smith Burninate", "Searing Gorge" },
  { "Fire Goggles", 1, "E", "Engineering", 225, "Durganon", "Searing Gorge" },
  { "Nightscape Shoulders", 1, "E", "Leatherworking", 205, "Evonice Sootsmoker", "Searing Gorge" },
  { "Red Mageweave Pants", 1, "E", "Tailoring", 195, "Lookout Captain Lolo Longstriker", "Searing Gorge" },
  { "Goblin Rocket Fuel", 1, "E", "Alchemy", 225, "Alchemist Pestlezugg", "Tanaris" },
  { "Truesilver Rod", 1, "E", "Blacksmithing", 180, "Spigot Operator Luglunket", "Tanaris" },
  { "Gyromatic Micro-Adjuster", 1, "E", "Engineering", 175, "Jhordy Lapforge", "Tanaris" },
  { "Big Voodoo Robe", 1, "E", "Leatherworking", 210, "Yeh'kinya", "Tanaris" },
  { "White Bandit Mask", 1, "E", "Tailoring", 185, "Vizzklick", "Tanaris" },
  { "Frost Protection Potion", 1, "E", "Alchemy", 205, "Lotwil Veriatus", "Badlands" },
  { "Steel Plate Helm", 1, "E", "Blacksmithing", 210, "Furious Shadowforge Digger", "Badlands" },
  { "Comfortable Leather Hat", 1, "E", "Leatherworking", 195, "Garek", "Badlands" },
  { "Mageweave Bag", 1, "E", "Tailoring", 205, "Rigglefuzz", "Badlands" },
  { "Shadow Oil", 1, "E", "Alchemy", 190, "Mukomonji", "Swamp of Sorrows" },
  { "Mithril Frag Bomb", 1, "E", "Engineering", 215, "Bullets Bigblast", "Swamp of Sorrows" },
  { "Big Voodoo Mask", 1, "E", "Leatherworking", 215, "Mukomonji", "Swamp of Sorrows" },
  { "Orange Martial Shirt", 1, "E", "Tailoring", 190, "Bullets Bigblast", "Swamp of Sorrows" },
  { "Elixir of Agility", 1, "E", "Alchemy", 205, "Juo", "The Hinterlands" },
  { "Mechanical Repair Kit", 1, "E", "Engineering", 200, "Rhapsody Shindigger", "The Hinterlands" },
  { "Turtle Scale Breastplate", 1, "E", "Leatherworking", 205, "Juo", "The Hinterlands" },
  { "Cindercloth Robe", 1, "E", "Tailoring", 205, "Atal'ai Exile", "The Hinterlands" },
  { "Wildvine Potion", 1, "E", "Alchemy", 225, "Spark Nilminer", "Un'Goro Crater" },
  { "Heavy Mithril Axe", 1, "E", "Blacksmithing", 210, "Torwa Pathfinder", "Un'Goro Crater" },
  { "Thick Leather Ammo Pouch", 1, "E", "Leatherworking", 220, "Nergal", "Un'Goro Crater" },
  { "Earthen Silk Belt", 1, "E", "Tailoring", 180, "Petra Grossen", "Un'Goro Crater" },
  { "Catseye Draught", 1, "E", "Alchemy", 220, "Scout Raroul", "Feralas" },
  { "Blue Glittering Axe", 1, "E", "Blacksmithing", 220, "Scout Raroul", "Feralas" },
  { "Catseye Ultra Goggles", 1, "E", "Engineering", 240, "Scout Raroul", "Feralas" },
  { "Mechanical Dragonling", 1, "E", "Engineering", nil, "?", "Badlands" },
  { "Wild Leather Shoulders", 1, "E", "Leatherworking", nil, "?", "Feralas" },
  { "Enchanted Mageweave Pouch", 1, "E", "Enchanting", nil, "?", "Felwood" },
  { "Wicked Mithril Blade", 1, "E", "Blacksmithing", nil, "?", "?" },
  { "Golden Scale Gauntlets", 1, "E", "Blacksmithing", nil, "?", "?" },
  { "Dark Iron Bomb", 1, "E", "Engineering", nil, "?", "?" },
  -- Artisan
  { "Dreamless Sleep Potion", 1, "A", "Alchemy", 245, "Kum'isha the Collector", "Blasted Lands" },
  { "Radiant Belt", 1, "A", "Blacksmithing", 255, "Kum'isha the Collector", "Blasted Lands" },
  { "Runecloth Bag", 1, "A", "Tailoring", 230, "Kum'isha the Collector", "Blasted Lands" },
  { "Draught of Detect Demon", 1, "A", "Alchemy", 265, "Hastings", "Deadwind Pass" },
  { "Runic Leather Headband", 1, "A", "Leatherworking", 285, "Hastings", "Deadwind Pass" },
  { "Tuxedo Jacket", 1, "A", "Tailoring", 155, "Hastings", "Deadwind Pass" },
  { "Gift of Arthas", 1, "A", "Alchemy", 255, "Adon", "Eastern Plaguelands" },
  { "Wicked Leather Bracers", 1, "A", "Leatherworking", 260, "Quartermaster Miranda Breechlock", "Eastern Plaguelands" },
  { "Truesilver Transformer", 1, "A", "Engineering", 270, "Khur Hornstriker", "Silithus" },
  { "Shadoweave Mask", 1, "A", "Tailoring", 215, "Hermit Ortell", "Silithus" },
  { "Potion of Demonslaying", 1, "A", "Alchemy", 265, "Archmage Xylem", "Azshara" },
  { "Runecloth Boots", 1, "A", "Tailoring", 250, "Gorzeeki Wildeyes", "Burning Steppes" },
  { "Runic Leather Bracers", 1, "A", "Leatherworking", 270, "Fallen Adventurer", "Western Plaguelands" },
  { "Mithril Spurs", 1, "A", "Blacksmithing", nil, "?", "Deadwind Pass" },
  { "Soul Pouch", 1, "A", "Tailoring", nil, "?", "Winterspring" },
}

ns.WRITS, ns.WRIT_BY_NAME = {}, {}
for _, r in ipairs(W) do
  local w = { item = r[1], qty = r[2], tier = r[3], prof = r[4], skill = r[5], npc = r[6], zone = r[7], coords = r[8] }
  w.writ = "Craftsman's Writ: " .. w.item
  ns.WRITS[#ns.WRITS + 1] = w
  ns.WRIT_BY_NAME[w.writ] = w
end
