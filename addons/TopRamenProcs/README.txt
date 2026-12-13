TOP RAMEN PROCS
A supplemental Top Ramen tool for WoW Forever: it helps measure how often the gear you
wear really procs, so Top Ramen Gear's scores can use real proc rates instead of a guess.

WoW Forever (like the Midnight client) doesn't let addons read the combat log, so this
addon doesn't count anything in the game. Instead:

The window shows these steps and ticks them off as you go (the minimized bar shows
the next one):
1. Click Combat log so it says on (chat says "Combat being logged").
2. Click Start recording.
3. Fight with the gear you want to measure. Swapping a piece of gear between fights
   helps tell apart two items whose procs look alike.
4. Click Stop when you're done.
5. Click Combat log again so it says off.
6. Type /reload (that saves the addon's notes).
7. In the Top Ramen launcher, open the Proc Records tab. It reads Logs\WoWCombatLog-*.txt
   (and the zipped ones in Logs\Archive) and the addon's notes, and saves the results in this
   addon's Results folder. Type /reload in the game and the window shows the proc rates.
   (tools/procs_report.py in the Top Ramen repository does the same from a command line.)

Sharing with your guild
- Share with guild (bottom of the window, or /trp share on) lets your guild master collect your
  measured proc counts: for each item, hits, procs and time worn. Nothing else is sent, only your
  guild's guild master is answered, and nothing is sent inside instances or during combat.
- Guild masters: Collect from guild (or /trp collect) asks everyone online who shares. Then /reload
  and open Proc Records in the Top Ramen launcher: its Guild section pools everyone's numbers.

The addon notes your gear (each item's effect text and weapon speed), when each fight
starts and ends, and your spellbook, so your own abilities are never mistaken for procs.

The window also lists the gear you're wearing that can proc, and your recordings.
The - button shrinks it to a small bar with just Combat log and Start/Stop; + expands it again.
It can't be opened, closed or moved during a fight (because of the Combat log button);
it does so when the fight ends.
Clear forgets the recordings here; the launcher keeps every recording it has already read,
so their numbers aren't lost.

The combat log file keeps growing while it's on. Once its recordings are finished, the launcher
zips it into Logs\Archive (about a fifteenth of the size) and keeps reading it from there.

It never changes, moves or uses anything, and never sends anything to anyone.
