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
7. In the Top Ramen launcher, click Analyze procs on the Top Ramen Procs row. It reads
   Logs\WoWCombatLog-*.txt and the addon's notes and saves the results in this addon's
   Results folder. Type /reload in the game and the window shows the proc rates.
   (tools/procs_report.py in the Top Ramen repository does the same from a command line.)

The addon notes your gear (each item's effect text and weapon speed), when each fight
starts and ends, and your spellbook, so your own abilities are never mistaken for procs.

The window also lists the gear you're wearing that can proc, and your recordings.
The - button shrinks it to a small bar with just Combat log and Start/Stop; + expands it again.
It can't be opened, closed or moved during a fight (because of the Combat log button);
it does so when the fight ends.
Clear forgets the recordings (it doesn't touch the combat log file).

The combat log file keeps growing while it's on. Delete or rename
Logs\WoWCombatLog.txt now and then once its fights have been read.

It never changes, moves or uses anything, and never sends anything to anyone.
