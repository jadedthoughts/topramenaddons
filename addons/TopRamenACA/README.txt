Top Ramen Commerce
==================

An in-game planner for the Azeroth Commerce Authority (Durotar Supply and Logistics
for the Horde) in WoW Forever. It finds the cheapest Waylaid crates to fill for
Merchant's Favor, the cheapest crates to put your Forged Delivery Receipts on, and
shows how far you are from Honored. Read only: it never bids or buys.

INSTALL
Copy the folder "TopRamenACA" into World of Warcraft\_forever_\Interface\AddOns\
Auctionator is optional: it makes the shopping lists, and its prices fill any gaps.
Top Ramen Crafting's auction house prices are used too, if you have it.

GETTING STARTED
1. Type /traca (or /topramenaca), or pick Commerce from the Top Ramen minimap button.
2. At the auction house, click the AH Database box in the header.
   Click: full scan (every listing; the game allows one every 15 minutes, shared with
   Top Ramen Gear and Crafting). Right-click: quick scan, just the Waylaid crates and
   the materials they ask for.
3. Nothing is ticked to start. Tick rows yourself, or use the buttons at the bottom:
   Tick to goal (everything it takes to reach Honored: cheap writs first, then crates), Tick makes (only crates with a
   part that's cheaper to craft yourself) or Clear all. Then click Create Auctionator
   lists and buy from Auctionator's Shopping tab.

HOW IT WORKS
- Every Waylaid crate's tooltip lists what fills it. Only one line is needed, so the
  planner prices every line and picks the cheapest.
- Crates in your bags come first and use your own materials first (untick "Bag crates"
  to leave them out). Then the cheapest auction house price levels.
- Fill the crates, then turn the Sealed crates in to Marcy Baker at Three Corners,
  Redridge, for Merchant's Favor.
- At Friendly, the Uncertified Scribe sells Forged Delivery Receipts for 15 Favor.
  Put one on any Waylaid crate (what's in it doesn't matter): it becomes a Notarized
  Shipping Container. Hand that in for 50 rep (55 with the +10% Legacy bonus).
  Containers in your bags count as receipts already used.

TABS
- Favor crates: every crate, its cheapest fill, total cost, expected Favor and gold per
  Favor. "(make)" = cheaper to craft that part yourself (Craft when cheaper; uses the
  recipes Top Ramen Crafting recorded). "~" = estimated Favor, "*" = an estimated price.
- Receipt crates: the cheapest Waylaid crates of any kind, for your receipts.
- Writs: every Craftsman's Writ you could do today (in your bags or for sale), grouped
  by zone with the customer's name (coordinates in the tooltip). Cost = the writ + the
  item it asks for (bought or made, whichever is cheaper) - the coin pouch you get back.
  Green gold per rep = cheaper rep than the receipt route. Each writ can be done once a
  day: ones you've done show "done today" until the daily reset. The coin each tier pays
  is learned from your turn-ins (starting estimates: Journeyman 33s, Expert 70s,
  Artisan 75s). Writ list from conquestcapped.com's Forever writ guide.
- Shopping: everything ticked, with the totals.
- Insights: learned from your turn-ins: which crates pay the most Favor, the range,
  and what each Favor really cost. Learned Favor replaces the starting estimates
  (Apprentice 5 / 10 by quality, Journeyman 10 / 20, Expert 15 / 30, Artisan 20 / 40).
- Crates: what every crate asks for, as read from its tooltip.

COMMANDS
/traca                 open or close the window
/traca scan            full auction house scan
/traca quick           quick scan (crates and their materials)
/traca dump            print the tooltips of the crates in your bags
/traca define <crate> = 20 Peacebloom | 20 Silverleaf
                       enter a crate's options yourself if its tooltip can't be read
                       ("|" between options, "+" between items in one option)
/traca undefine <crate>
/traca opacity 30-100
/traca resethistory    forget the turn-in history
