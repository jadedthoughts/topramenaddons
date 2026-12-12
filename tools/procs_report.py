#!/usr/bin/env python3
"""Work out how often gear really procs, from a WoW combat log and Top Ramen Procs' notes.

WoW Forever doesn't let addons read the combat log, so Top Ramen Procs only switches the game's
combat log file on and writes down what that file can't tell: which gear was worn when (effect text
and printed weapon speed), when each fight started and ended, and the player's spellbook.

    python3 tools/procs_report.py WoWCombatLog.txt TopRamenProcs.lua [--json out.json]

WoWCombatLog.txt is in World of Warcraft\\_forever_\\Logs, TopRamenProcs.lua in
WTF\\Account\\<account>\\SavedVariables. Reading the saved notes needs the lupa package
(pip install lupa). Several log files can be given; more than one TopRamenProcs.lua too
(friends' recordings).

For each item with an on-hit / when-struck effect it counts, only inside recorded fights and only
while the item was worn: time worn, the hits that could trigger it (that weapon's hits for a weapon,
all your melee hits for other gear, ranged hits for a ranged weapon, hits taken for "when struck"),
and the procs it caused. A proc spell is matched to an item by (1) its name in the item's name or
effect text, else (2) elimination: each time it fires only worn items with an effect stay possible,
else (3) the one candidate whose text names the same damage school. PPM is worked out the game's
way: chance per hit = PPM x the weapon's printed speed / 60.
"""
import argparse, csv, datetime, io, json, re, sys
from collections import defaultdict

DEDUPE = 0.15          # the same proc as damage + aura, or on 3 targets, counts once
PAD = 2.0              # seconds around a recorded fight that still count (clock rounding)
MIN_PROCS = 10
IGNORE = [r"^instant poison", r"^deadly poison", r"^wound poison", r"^mind-numbing poison", r"^crippling poison",
          r"^windfury attack", r"^windfury totem", r"^clearcasting", r"^enrage", r"^blood craze", r"^flurry",
          r"^holy strength", r"^fiery weapon", r"^lifestealing", r"^icy chill", r"^unholy curse",
          r"^well fed", r"^food", r"^drink", r"^first aid", r"^recently bandaged", r"^sword specialization",
          r"^seal of", r"^judgement", r"^vengeance", r"^redoubt", r"^reckoning", r"^improved", r"^furor",
          r"^leader of the pack", r"^blood frenzy", r"^pounce bleed", r"^greater armor", r"elixir", r"^feral charge", r"^primal fury", r"^nature's grace",
          r"potion", r"^restore mana", r"^healing", r"^mana", r"^rage$", r"^energy$", r"^melee$", r"^auto shot$"]
SCHOOL_WORD = {2: "holy", 4: "fire", 8: "nature", 16: "frost", 32: "shadow", 64: "arcane"}
FORMS = {"cat form": "cat", "bear form": "bear", "dire bear form": "bear"}
PAW_SPEED = {"cat": 1.0, "bear": 2.5}
# the unit block's power type (Forever: 2 GUIDs, hp, max hp, AP, SP, armor, absorb, 2 more, then power type):
# rage = Bear Form, energy = Cat Form, mana = no form (Druids)
POWER_FORM = {"1": "bear", "3": "cat", "0": None}
PROC_EVENTS = {"SPELL_DAMAGE": "dmg", "SPELL_MISSED": "dmg", "SPELL_AURA_APPLIED": "aura",
               "SPELL_AURA_REFRESH": "aura", "SPELL_EXTRA_ATTACKS": "extra", "SPELL_HEAL": "heal",
               "SPELL_ENERGIZE": "energize"}


# ---------------------------------------------------------------------------
# the addon's saved notes
# ---------------------------------------------------------------------------
def load_notes(path):
    from lupa import lua51
    L = lua51.LuaRuntime(unpack_returned_tuples=True)
    L.execute(open(path, encoding="utf-8", errors="replace").read())
    db = L.globals().TopRamenProcsDB

    def py(v):
        if lua51.lua_type(v) == "table":
            keys = list(v.keys())
            if keys and all(isinstance(k, int) for k in keys) and sorted(keys) == list(range(1, len(keys) + 1)):
                return [py(v[k]) for k in sorted(keys)]
            return {k: py(v[k]) for k in keys}
        return v
    return py(db) if db is not None else {}


# ---------------------------------------------------------------------------
# the combat log
# ---------------------------------------------------------------------------
TS = re.compile(r"^(\d{1,2})/(\d{1,2})(?:/(\d{4}))? (\d{1,2}):(\d{2}):(\d{2})\.(\d+)([+-]\d+)?\s\s(.*)$")


def parse_time(m, year_hint):
    mo, d, y, h, mi, s, frac, tz = m.group(1, 2, 3, 4, 5, 6, 7, 8)
    y = int(y) if y else year_hint
    dt = datetime.datetime(y, int(mo), int(d), int(h), int(mi), int(s)) + datetime.timedelta(seconds=float("0." + frac))
    if tz is not None:  # newer logs: local time with its UTC offset in hours
        return (dt - datetime.timedelta(hours=int(tz))).replace(tzinfo=datetime.timezone.utc).timestamp(), True
    return dt, False  # local time, offset unknown: fixed up with the recording's time zone


def read_log(path, year_hint):
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            m = TS.match(line.rstrip("\r\n"))
            if not m:
                continue
            t, absolute = parse_time(m, year_hint)
            try:
                fields = next(csv.reader(io.StringIO(m.group(9))))
            except (StopIteration, csv.Error):
                continue
            yield t, absolute, fields


GUIDISH = re.compile(r"^(Player|Creature|Pet|Vehicle|GameObject)-|^0000000000000000$")
ADV = 19  # the unit block (2 GUIDs + 17 values) Forever writes on damage, heal and cast lines, even with advanced logging off


def suffix_start(fields, prefix):
    """Where an event's own values start: after the base fields (+ spell fields), skipping the unit block if present."""
    if len(fields) > prefix + 2 and GUIDISH.match(fields[prefix] or "") and GUIDISH.match(fields[prefix + 1] or ""):
        return prefix + ADV
    return prefix


def damage_amount(fields):
    """Amount of a SPELL_DAMAGE / SPELL_HEAL / SPELL_PERIODIC_DAMAGE line."""
    try:
        return int(fields[suffix_start(fields, 12)])
    except (ValueError, IndexError):
        return 0


def is_offhand(fields):
    """SWING_DAMAGE: amount, base, overkill, school, resisted, blocked, absorbed, critical, glancing, crushing[, isOffHand].
    Forever's log (Dec 2026) has no isOffHand field, so off-hand swings can't be told apart there."""
    suf = fields[suffix_start(fields, 9):]
    return len(suf) >= 11 and (suf[10] or "").strip() in ("1", "true")


# ---------------------------------------------------------------------------
# counting
# ---------------------------------------------------------------------------
def slots(items):
    """Gear by slot number; a Lua table of slots 1, 2, 3... can come back as a list."""
    if isinstance(items, list):
        return {i + 1: v for i, v in enumerate(items) if v}
    return {int(k): v for k, v in (items or {}).items() if v}


def to_unix(t, absolute, tz):
    if absolute:
        return t
    return (t - datetime.timedelta(seconds=tz or 0)).replace(tzinfo=datetime.timezone.utc).timestamp()


def item_kind(slot, fx):
    fx = (fx or "").lower()
    if slot == 16:
        return "mh"
    if slot == 17:
        return "oh"
    if slot == 18:
        return "rg"
    if "when struck" in fx and "hit" not in fx.replace("when struck", ""):
        return "tk"
    return "any"


def assumed(r, enemy_speed=None):
    d = (r["fx"] or "").lower()
    m = re.search(r"proc chance: (\d+\.?\d*)%", d) or re.search(r"(\d+\.?\d*)% chance", d)
    if m and float(m.group(1)) > 0:
        return float(m.group(1)) / 100, "stated %s%%" % m.group(1)
    if r["w"] == "tk":  # when struck: the attacker's swing speed (Gear's rule uses 2.0)
        es = enemy_speed or 2.0
        return es / 60, "1 per minute at the attackers' swing speed %.2f" % es
    spd = r["spd"] / r["spdN"] if r["spdN"] else 2.6
    return spd / 60, "1 per minute at weapon speed %.2f" % spd


def analyse(logs, notes_list, year_hint):
    items = {}                      # itemID -> record
    spells = {}                     # spell name -> record
    sessions = []
    for notes in notes_list:
        for s in notes.get("sessions") or []:
            s["_spellbook"] = {re.sub(r"\s*\((cat|bear)\)$", "", k, flags=re.I) for k in (s.get("spells") or {})}
            s["_gear"] = sorted(s.get("gear") or [], key=lambda g: g.get("t", 0))
            s["_fights"] = sorted([(f[0], f[1]) for f in (s.get("fights") or []) if len(f) >= 2], key=lambda f: f[0])
            sessions.append(s)
    if not sessions:
        sys.exit("no recordings in the saved notes (press Start in /trp, fight, Stop, then /reload)")

    def rec(iid, it, slot):
        r = items.get(iid)
        if not r:
            r = items[iid] = {"id": iid, "n": it.get("n"), "fx": it.get("fx"), "w": item_kind(slot, it.get("fx")),
                              "s": 0.0, "mh": 0, "oh": 0, "sp": 0, "rg": 0, "tk": 0, "spd": 0.0, "spdN": 0,
                              "form": defaultdict(lambda: {"white": 0, "sp": 0, "procs": 0}),
                              "times": defaultdict(list)}
        return r

    def gear_at(s, t):
        g = None
        for x in s["_gear"]:
            if x.get("t", 0) <= t + PAD:
                g = x
            else:
                break
        g = g or (s["_gear"][0] if s["_gear"] else None)
        return slots((g or {}).get("items"))

    def worn_time(cover):
        """Time worn in combat, per recorded fight inside the logs' time span (gear changes inside a fight split it)."""
        for s in sessions:
            for t0, t1 in s["_fights"]:
                t0, t1 = max(t0, cover[0]), min(t1, cover[1])
                if t1 <= t0:
                    continue
                cuts = [t0] + [g["t"] for g in s["_gear"] if t0 < g["t"] < t1] + [t1]
                for a, b in zip(cuts, cuts[1:]):
                    for slot, it in gear_at(s, a).items():
                        if it.get("fx"):
                            rec(it["id"], it, slot)["s"] += b - a

    def session_at(t):
        for s in sessions:
            start, stop = s.get("start", 0), s.get("stop") or 1e18
            if start - PAD <= t <= stop + PAD:
                if not s["_fights"]:
                    return s
                for t0, t1 in s["_fights"]:
                    if t0 - PAD <= t <= t1 + PAD:
                        return s
                return None
        return None

    def mine(s, guid, name):
        if s.get("guid") and guid:
            return guid == s["guid"]
        pn = (s.get("player") or "").lower()
        return bool(pn) and (name or "").lower().split("-")[0] == pn

    last = {}
    swing_last, enemy_gaps = {}, []
    lines = matched = 0
    cover = [1e18, 0]
    for path in logs:
        form = None  # Cat / Bear Form, followed from your form auras in the log
        for t, absolute, f in read_log(path, year_hint):
            lines += 1
            if len(f) < 9:
                continue
            # the time zone comes from whichever recording is closest; all recordings share one PC normally
            ut = to_unix(t, absolute, sessions[0].get("tz"))
            cover[0], cover[1] = min(cover[0], ut), max(cover[1], ut)
            s = session_at(ut)
            if not s:
                continue
            ev = f[0]
            src_me, dst_me = mine(s, f[1], f[2]), mine(s, f[5], f[6])
            if not (src_me or dst_me):
                continue
            matched += 1
            # your form, from the power type on your own lines (most reliable), else from your form auras
            if src_me:
                p = 12 if ev.startswith(("SPELL_", "RANGE_")) else 9
                if suffix_start(f, p) != p and f[p] == f[1] and len(f) > p + 10 and f[p + 10] in POWER_FORM:
                    form = POWER_FORM[f[p + 10]]
            if src_me and dst_me and len(f) > 10 and f[10].lower() in FORMS:
                if f[0] in ("SPELL_AURA_APPLIED", "SPELL_AURA_REFRESH"):
                    form = FORMS[f[10].lower()]
                elif f[0] == "SPELL_AURA_REMOVED" and form == FORMS[f[10].lower()]:
                    form = None
            gear = gear_at(s, ut)
            worn = {it["id"]: (slot, it) for slot, it in gear.items()}
            mh = gear.get(16)
            mh_spd = mh.get("spd") if mh else None

            def hit(kind):
                for iid, (slot, it) in worn.items():
                    if not it.get("fx"):
                        continue
                    r = rec(iid, it, slot)
                    r["times"][kind].append(ut)
                    if kind == "mh" and slot not in (17, 18):
                        r["mh"] += 1
                    elif kind == "oh" and slot not in (16, 18):
                        r["oh"] += 1
                    elif kind == "sp" and slot not in (17, 18):
                        r["sp"] += 1
                    elif kind == "rg" and (slot == 18 or slot < 16):
                        r["rg"] += 1
                    elif kind == "tk":
                        r["tk"] += 1
                    if kind == "mh":
                        r["form"][form or "none"]["white"] += 1
                    elif kind == "sp":
                        r["form"][form or "none"]["sp"] += 1
                    if kind == "mh":
                        base = it.get("spd") if slot >= 16 else mh_spd
                        if base:
                            r["spd"] += base
                            r["spdN"] += 1

            if src_me and not dst_me and ev == "SWING_DAMAGE":
                hit("oh" if is_offhand(f) else "mh")
                continue
            if src_me and ev == "RANGE_DAMAGE":
                hit("rg")
                continue
            if dst_me and not src_me and ev in ("SWING_DAMAGE", "SWING_MISSED"):
                # how fast the enemies hitting you swing (for "when struck" rates)
                if f[1] in swing_last and 0.8 < ut - swing_last[f[1]] < 5:
                    enemy_gaps.append(ut - swing_last[f[1]])
                swing_last[f[1]] = ut
            if dst_me and not src_me and ev == "SWING_DAMAGE":
                hit("tk")
                continue
            if not src_me or not ev.startswith("SPELL_") or len(f) < 12:
                continue
            name = f[10]
            if ev == "SPELL_AURA_REMOVED" and dst_me and name in spells and spells[name].get("_on"):
                spells[name]["dur"].append(ut - spells[name]["_on"])
                spells[name]["_on"] = None
                continue
            try:
                school = int(f[11], 16) if f[11].startswith("0x") else int(f[11])
            except ValueError:
                school = 0
            yours = name in s["_spellbook"]
            if yours:
                if ev == "SPELL_DAMAGE" and school == 1 and not dst_me:
                    hit("sp")
                continue
            if ev == "SPELL_PERIODIC_DAMAGE":
                if name in spells:
                    spells[name]["tick"] += damage_amount(f)
                continue
            kind = PROC_EVENTS.get(ev)
            if not kind or any(re.search(p, name.lower()) for p in IGNORE):
                continue
            sp = spells.setdefault(name, {"n": name, "c": 0, "kinds": defaultdict(int), "dmg": 0, "tick": 0,
                                         "sc": 0, "cand": None, "ng": False, "first": 0,
                                         "byform": defaultdict(int), "times": [], "dur": [], "_on": None})
            if school > 1:
                sp["sc"] = school
            if ev in ("SPELL_DAMAGE", "SPELL_HEAL"):
                sp["dmg"] += damage_amount(f)
            if ev == "SPELL_AURA_APPLIED" and dst_me:
                sp["_on"] = ut
            if name in last and ut - last[name] < DEDUPE:
                continue
            last[name] = ut
            sp["times"].append(ut)
            sp["c"] += 1
            sp["kinds"][kind] += 1
            sp["byform"][form or "none"] += 1
            if sp["ng"]:
                continue
            fx_ids = {iid for iid, (_, it) in worn.items() if it.get("fx")}
            if sp["cand"] is None:
                sp["first"] = len(fx_ids)
            sp["cand"] = set(fx_ids) if sp["cand"] is None else sp["cand"] & fx_ids
            if not sp["cand"]:
                sp["ng"], sp["cand"] = True, None
    if cover[1] > 0:
        worn_time(cover)
    import statistics
    items_meta = {"enemySpeed": statistics.median(enemy_gaps) if len(enemy_gaps) >= 20 else None}
    return items, spells, lines, matched, items_meta


def owner(sp, items):
    ln = sp["n"].lower()
    for iid, r in items.items():
        if r["fx"] and ((r["n"] or "").lower() == ln or ln in r["fx"].lower()):
            return iid, "name"
    for iid, r in items.items():
        if r["fx"] and ln in (r["n"] or "").lower():
            return iid, "name"
    if sp["ng"] or not sp["cand"]:
        return None, None
    # elimination is only evidence once a gear swap narrowed the possible items
    if len(sp["cand"]) == 1 and sp["first"] > 1:
        return next(iter(sp["cand"])), "elimination (gear swaps)"
    word = SCHOOL_WORD.get(sp["sc"])
    if word and len(sp["cand"]) > 1:
        hits = [i for i in sp["cand"] if word + " damage" in (items[i]["fx"] or "").lower()]
        if len(hits) == 1:
            return hits[0], "damage school"
    return None, None


def hits_for(r):
    return {"mh": (r["mh"] + r["sp"], "hits with it"), "oh": (r["oh"], "off-hand hits"),
            "rg": (r["rg"], "ranged hits"), "tk": (r["tk"], "hits taken")}.get(r["w"], (r["mh"] + r["oh"] + r["sp"], "melee hits"))


RELEVANT = {"mh": ("mh", "sp"), "oh": ("oh",), "rg": ("rg",), "tk": ("tk",), "any": ("mh", "oh", "sp")}


def cooldown_stats(r, spell_list):
    """A hidden internal cooldown, spotted when procs are never closer than a few seconds apart."""
    times = sorted(t for sp in spell_list for t in sp["times"])
    if len(times) < 8:
        return None
    gaps = [b - a for a, b in zip(times, times[1:])]
    shortest = min(gaps)
    if shortest < 5:
        return None
    icd = int(shortest)  # just under the shortest gap seen
    import bisect
    ready = 0
    for kind in RELEVANT.get(r["w"], ("mh",)):
        for h in r["times"].get(kind, []):
            k = bisect.bisect_left(times, h - icd)
            if not (k < len(times) and times[k] < h - 0.05):
                ready += 1
    durs = [d for sp in spell_list for d in sp["dur"]]
    return {"cooldown": icd, "shortestGap": shortest, "readyHits": ready,
            "perReadyHit": len(times) / ready if ready else None,
            "buffSeconds": sum(durs) if durs else None}


def report(items, spells, lines, matched, meta=None):
    meta = meta or {}
    by_item = defaultdict(list)
    loose = []
    for sp in spells.values():
        iid, how = owner(sp, items)
        if iid:
            by_item[iid].append((sp, how))
        else:
            loose.append(sp)
    rows = []
    for iid, r in items.items():
        if r["s"] <= 0:
            continue
        procs = sum(sp["c"] for sp, _ in by_item[iid])
        h, word = hits_for(r)
        per_hit = procs / h if h else None
        spd = r["spd"] / r["spdN"] if r["spdN"] else None
        es = meta.get("enemySpeed")
        if r["w"] == "tk":
            ppm = per_hit * 60 / (es or 2.0) if per_hit is not None else None
        else:
            ppm = per_hit * 60 / spd if (per_hit is not None and spd) else None
        a, aw = assumed(r, es)
        cd = cooldown_stats(r, [sp for sp, _ in by_item[iid]])
        forms = {}
        for fm, c in (r["form"].items() if r["w"] != "tk" else []):
            fp = sum(sp["byform"].get(fm, 0) for sp, _ in by_item[iid])
            if not (c["white"] or c["sp"] or fp):
                continue
            row = {"whiteSwings": c["white"], "specials": c["sp"], "procs": fp}
            if c["white"]:
                row["perWhite"] = fp / c["white"]
                if fm in PAW_SPEED:
                    row["ppmAtPaw"] = fp / c["white"] * 60 / PAW_SPEED[fm]
                if spd:
                    row["ppmAtWeapon"] = fp / c["white"] * 60 / spd
            forms[fm] = row
        rows.append({"id": iid, "name": r["n"], "slot": r["w"], "forms": forms, "secs": round(r["s"]), "hits": h, "hitWord": word,
                     "procs": procs, "perMin": procs / r["s"] * 60, "perHit": per_hit, "ppm": ppm,
                     "weaponSpeed": spd, "gearAssumes": a, "gearAssumesHow": aw,
                     "vsAssumed": (per_hit / a) if (per_hit is not None and a) else None,
                     "early": procs < MIN_PROCS, "effect": r["fx"], "cooldown": cd,
                     "spells": [{"name": sp["n"], "procs": sp["c"], "matchedBy": how, "damage": sp["dmg"],
                                 "ticks": sp["tick"], "kinds": dict(sp["kinds"])} for sp, how in by_item[iid]]})
    rows.sort(key=lambda x: (-x["procs"], -x["secs"]))
    unmatched = [{"name": sp["n"], "procs": sp["c"], "notGear": sp["ng"],
                  "couldBe": sorted(items[i]["n"] or str(i) for i in (sp["cand"] or []))} for sp in
                 sorted(loose, key=lambda x: -x["c"])]
    return {"lines": lines, "yourLines": matched, "enemySwingSpeed": meta.get("enemySpeed"), "items": rows, "unmatched": unmatched}


def print_report(rep):
    print(f"Read {rep['lines']} log lines; {rep['yourLines']} were yours inside recorded fights.\n")
    if not rep["items"]:
        print("No item with an on-hit or when-struck effect was worn during the recorded fights.")
    for x in rep["items"]:
        pct = lambda v: "-" if v is None else f"{v * 100:.2f}%"
        print(f"{x['name']} (item {x['id']}, {x['slot']}): {x['procs']} procs in {x['secs'] // 60}m {x['secs'] % 60:02d}s worn, "
              f"{x['hits']} {x['hitWord']}" + ("  [early: fewer than 10 procs]" if x["early"] else ""))
        print(f"    {x['perMin']:.2f} per minute, {pct(x['perHit'])} per hit"
              + (f", {x['ppm']:.2f} PPM" if x["ppm"] is not None else "")
              + ((f" (attackers swing every {rep['enemySwingSpeed'] or 2.0:.2f} s)" if x["slot"] == "tk" else
                  (f" (weapon speed {x['weaponSpeed']:.2f})" if x["weaponSpeed"] else ""))))
        print(f"    Gear assumes {pct(x['gearAssumes'])} per hit ({x['gearAssumesHow']})"
              + (f", real is x{x['vsAssumed']:.2f}" if x["vsAssumed"] is not None else ""))
        for sp in x["spells"]:
            print(f"    from {sp['name']}: {sp['procs']} (matched by {sp['matchedBy']}; damage {sp['damage']}, ticks {sp['ticks']})")
        cd = x.get("cooldown")
        if cd:
            line = (f"    Hidden cooldown: procs were never closer than {cd['shortestGap']:.1f} s apart, so about {cd['cooldown']} s;"
                    f" {cd['readyHits']} hits while ready")
            if cd["perReadyHit"]:
                line += f" = {cd['perReadyHit'] * 100:.1f}% per hit while ready"
            print(line)
            if cd["buffSeconds"] and x["secs"]:
                print(f"    Buff up {cd['buffSeconds']:.0f} s = {cd['buffSeconds'] / x['secs']:.0%} of the time worn in combat")
        for fm, v in x.get("forms", {}).items():
            label = {"cat": "Cat Form", "bear": "Bear Form", "none": "no form"}.get(fm, fm)
            line = f"    {label}: {v['procs']} procs, {v['whiteSwings']} white swings, {v['specials']} special attacks"
            if "perWhite" in v:
                line += f"; {v['perWhite'] * 100:.2f}% per white swing"
                if "ppmAtPaw" in v:
                    line += f" = {v['ppmAtPaw']:.2f} PPM at the paw's {PAW_SPEED[fm]:.1f} speed"
                if "ppmAtWeapon" in v:
                    line += f" ({v['ppmAtWeapon']:.2f} at the weapon's)"
            print(line)
    if rep["unmatched"]:
        print("\nNot matched to an item:")
        for u in rep["unmatched"]:
            why = "not gear" if u["notGear"] else ("could be " + " or ".join(u["couldBe"]) + ", or a talent" if u["couldBe"] else "?")
            print(f"    {u['name']}: {u['procs']} ({why})")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("files", nargs="+", help="WoWCombatLog*.txt and TopRamenProcs.lua files")
    ap.add_argument("--json", help="also write the results here")
    ap.add_argument("--speed", action="append", default=[], metavar="ITEMID=SPEED",
                    help="printed weapon speed for an item the recording didn't capture (e.g. 11809=3.3)")
    ap.add_argument("--year", type=int, default=datetime.date.today().year, help="year for old-style log times without one")
    a = ap.parse_args()
    logs = [p for p in a.files if not p.lower().endswith(".lua")]
    notes = [load_notes(p) for p in a.files if p.lower().endswith(".lua")]
    if not logs or not notes:
        sys.exit("give at least one combat log (.txt) and one TopRamenProcs.lua")
    speeds = {int(k): float(v) for k, v in (x.split("=") for x in a.speed)}
    for nt in notes:
        for s in nt.get("sessions") or []:
            for g in s.get("gear") or []:
                for slot, it in slots(g.get("items")).items():
                    if slot >= 16 and not it.get("spd") and it.get("id") in speeds:
                        it["spd"] = speeds[it["id"]]
                g["items"] = slots(g.get("items"))
    items, spells, lines, matched, meta = analyse(logs, notes, a.year)
    rep = report(items, spells, lines, matched, meta)
    print_report(rep)
    if a.json:
        json.dump(rep, open(a.json, "w"), indent=1)


if __name__ == "__main__":
    main()
