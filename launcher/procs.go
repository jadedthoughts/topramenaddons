package main

// Top Ramen Procs analysis: how often worn gear really procs.
//
// WoW Forever doesn't let addons read the combat log, so the Top Ramen Procs addon only records: when each
// fight started and ended, which gear was worn when (with each item's proc text and printed weapon speed),
// and the spellbook. This reads those notes (WTF\Account\*\SavedVariables\TopRamenProcs.lua) together with
// the game's combat log files (Logs\WoWCombatLog-*.txt) and counts, for each item with an on-hit or
// when-struck effect, the hits that could trigger it and the procs it caused. The same rules as
// tools/procs_report.py in the repository:
//   - only your lines inside recorded fights count, for the gear worn at that moment
//   - a proc = SPELL_DAMAGE/MISSED, AURA_APPLIED/REFRESH, EXTRA_ATTACKS, HEAL or ENERGIZE from you for a
//     spell that isn't in your spellbook or on the ignore list; the same spell within 0.15 s counts once
//   - a proc spell belongs to the item whose name or effect text names it; else, once gear swaps have left
//     one possible item, that item; else the one whose text names the same damage school
//   - Druid forms (from the power type on your lines): weapon procs roll on white swings only, priced on the
//     paw's speed (Cat 1.0, Bear 2.5); other weapons: white swings and specials, at the printed speed
//   - "when struck" items: hits taken, priced on the attackers' measured swing speed; hidden internal
//     cooldowns are spotted from the shortest gap between procs

import (
	"bufio"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	procDedupe = 0.15 // the same proc as damage + aura, or on 3 targets, counts once
	procPad    = 2.0  // seconds around a recorded fight that still count (clock rounding)
	procMinOK  = 10   // fewer procs than this: an early number
	unitBlock  = 19   // the unit block Forever writes on damage/heal/cast lines (2 GUIDs + 17 values)
)

var procIgnore = regexp.MustCompile(`^(instant poison|deadly poison|wound poison|mind-numbing poison|crippling poison|` +
	`windfury attack|windfury totem|clearcasting|enrage|blood craze|flurry|holy strength|fiery weapon|lifestealing|` +
	`icy chill|unholy curse|well fed|food|drink|first aid|recently bandaged|sword specialization|seal of|judgement|` +
	`vengeance|redoubt|reckoning|improved|furor|leader of the pack|blood frenzy|pounce bleed|greater armor|` +
	`feral charge|primal fury|nature's grace|restore mana|healing|mana|rage$|energy$|melee$|auto shot$)|potion|elixir`)

var procEvents = map[string]string{"SPELL_DAMAGE": "dmg", "SPELL_MISSED": "dmg", "SPELL_AURA_APPLIED": "aura",
	"SPELL_AURA_REFRESH": "aura", "SPELL_EXTRA_ATTACKS": "extra", "SPELL_HEAL": "heal", "SPELL_ENERGIZE": "energize"}
var schoolWord = map[int]string{2: "holy", 4: "fire", 8: "nature", 16: "frost", 32: "shadow", 64: "arcane"}
var formAuras = map[string]string{"cat form": "cat", "bear form": "bear", "dire bear form": "bear"}
var powerForm = map[string]string{"1": "bear", "3": "cat", "0": ""}
var pawSpeed = map[string]float64{"cat": 1.0, "bear": 2.5}
var logTS = regexp.MustCompile(`^(\d{1,2})/(\d{1,2})(?:/(\d{4}))? (\d{1,2}):(\d{2}):(\d{2})\.(\d+)([+-]\d+)?\s\s(.*)$`)
var formSuffix = regexp.MustCompile(`(?i)\s*\((cat|bear)\)$`)
var guidish = regexp.MustCompile(`^(Player|Creature|Pet|Vehicle|GameObject)-|^0000000000000000$`)

// ---------------------------------------------------------------------------
// what the addon recorded
// ---------------------------------------------------------------------------

type pGearItem struct {
	ID    int
	Name  string
	FX    string
	Speed float64
}
type pGearSet struct {
	T     float64
	Items map[int]pGearItem // slot -> item
}
type pSession struct {
	Start, Stop  float64
	Player, GUID string
	Class        string
	TZ           float64 // seconds east of UTC
	Fights       [][2]float64
	Gear         []pGearSet
	Spellbook    map[string]bool
	Account      string
}

func readProcNotes(path, account string) ([]pSession, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	vars, err := parseSavedVariables(string(b))
	if err != nil {
		return nil, fmt.Errorf("%s: %v", path, err)
	}
	db := tbl(vars["TopRamenProcsDB"])
	var out []pSession
	for _, sv := range list(get(db, "sessions")) {
		s := tbl(sv)
		ps := pSession{Start: num(get(s, "start")), Stop: num(get(s, "stop")), Player: str(get(s, "player")),
			GUID: str(get(s, "guid")), Class: str(get(s, "class")), TZ: num(get(s, "tz")), Account: account,
			Spellbook: map[string]bool{}}
		for k := range tbl(get(s, "spells")) {
			if name, ok := k.(string); ok {
				name = strings.TrimSpace(formSuffix.ReplaceAllString(name, ""))
				ps.Spellbook[name] = true
			}
		}
		for _, fv := range list(get(s, "fights")) {
			f := list(fv)
			if len(f) >= 2 {
				ps.Fights = append(ps.Fights, [2]float64{num(f[0]), num(f[1])})
			}
		}
		sort.Slice(ps.Fights, func(i, j int) bool { return ps.Fights[i][0] < ps.Fights[j][0] })
		for _, gv := range list(get(s, "gear")) {
			g := tbl(gv)
			set := pGearSet{T: num(get(g, "t")), Items: map[int]pGearItem{}}
			for k, iv := range tbl(get(g, "items")) {
				slot := int(num(k))
				it := tbl(iv)
				if slot == 0 || it == nil {
					continue
				}
				set.Items[slot] = pGearItem{ID: int(num(get(it, "id"))), Name: str(get(it, "n")), FX: str(get(it, "fx")), Speed: num(get(it, "spd"))}
			}
			ps.Gear = append(ps.Gear, set)
		}
		sort.Slice(ps.Gear, func(i, j int) bool { return ps.Gear[i].T < ps.Gear[j].T })
		if ps.Start > 0 {
			out = append(out, ps)
		}
	}
	return out, nil
}

func (s *pSession) gearAt(t float64) map[int]pGearItem {
	var g *pGearSet
	for i := range s.Gear {
		if s.Gear[i].T <= t+procPad {
			g = &s.Gear[i]
		} else {
			break
		}
	}
	if g == nil && len(s.Gear) > 0 {
		g = &s.Gear[0]
	}
	if g == nil {
		return nil
	}
	return g.Items
}

// ---------------------------------------------------------------------------
// counting
// ---------------------------------------------------------------------------

type pFormCount struct{ White, Specials, Procs int }
type pItem struct {
	ID         int
	Name, FX   string
	Kind       string // mh, oh, rg, tk (hits taken), any (other gear)
	Secs       float64
	MH, OH, SP int
	RG, TK     int
	SpdSum     float64
	SpdN       int
	Form       map[string]*pFormCount
	Times      map[string][]float64
}
type pSpell struct {
	Name    string
	Count   int
	School  int
	Cand    map[int]bool
	First   int
	NotGear bool
	Damage  int
	Ticks   int
	ByForm  map[string]int
	Times   []float64
	Durs    []float64
	on      float64
	last    float64
	hasLast bool
}

func itemKind(slot int, fx string) string {
	fx = strings.ToLower(fx)
	switch slot {
	case 16:
		return "mh"
	case 17:
		return "oh"
	case 18:
		return "rg"
	}
	if strings.Contains(fx, "when struck") && !strings.Contains(strings.Replace(fx, "when struck", "", 1), "hit") {
		return "tk"
	}
	return "any"
}

// splitLog splits a combat log line's fields (commas, with "quoted" names that may hold commas).
func splitLog(s string) []string {
	var out []string
	var b strings.Builder
	q := false
	for i := 0; i < len(s); i++ {
		c := s[i]
		switch {
		case c == '"':
			q = !q
		case c == ',' && !q:
			out = append(out, b.String())
			b.Reset()
		default:
			b.WriteByte(c)
		}
	}
	return append(out, b.String())
}

func suffixStart(f []string, prefix int) int {
	if len(f) > prefix+2 && guidish.MatchString(f[prefix]) && guidish.MatchString(f[prefix+1]) {
		return prefix + unitBlock
	}
	return prefix
}

func amountAt(f []string) int {
	i := suffixStart(f, 12)
	if i < len(f) {
		n, _ := strconv.Atoi(f[i])
		return n
	}
	return 0
}

type procAnalysis struct {
	items     map[int]*pItem
	spells    map[string]*pSpell
	lines     int
	yours     int
	enemyGaps []float64
	coverFrom float64
	coverTo   float64
	logsRead  []string
	seen      map[int]int // session index -> your lines inside its fights
}

func parseLogTime(m []string, sessTZ float64) float64 {
	y := time.Now().Year()
	if m[3] != "" {
		y, _ = strconv.Atoi(m[3])
	}
	mo, _ := strconv.Atoi(m[1])
	d, _ := strconv.Atoi(m[2])
	h, _ := strconv.Atoi(m[4])
	mi, _ := strconv.Atoi(m[5])
	sec, _ := strconv.Atoi(m[6])
	frac, _ := strconv.ParseFloat("0."+m[7], 64)
	t := float64(time.Date(y, time.Month(mo), d, h, mi, sec, 0, time.UTC).Unix()) + frac
	if m[8] != "" { // newer logs: local time with its UTC offset in hours
		off, _ := strconv.Atoi(m[8])
		return t - float64(off)*3600
	}
	return t - sessTZ
}

func analyseProcs(logs []string, sessions []pSession) *procAnalysis {
	A := &procAnalysis{items: map[int]*pItem{}, spells: map[string]*pSpell{}, coverFrom: math.Inf(1), seen: map[int]int{}}
	rec := func(it pGearItem, slot int) *pItem {
		r := A.items[it.ID]
		if r == nil {
			r = &pItem{ID: it.ID, Name: it.Name, FX: it.FX, Kind: itemKind(slot, it.FX),
				Form: map[string]*pFormCount{}, Times: map[string][]float64{}}
			A.items[it.ID] = r
		}
		return r
	}
	sessionIdx := -1
	sessionAt := func(t float64) *pSession {
		for i := range sessions {
			sessionIdx = i
			s := &sessions[i]
			stop := s.Stop
			if stop == 0 {
				stop = math.Inf(1)
			}
			if s.Start-procPad <= t && t <= stop+procPad {
				if len(s.Fights) == 0 {
					return s
				}
				for _, f := range s.Fights {
					if f[0]-procPad <= t && t <= f[1]+procPad {
						return s
					}
				}
				return nil
			}
		}
		return nil
	}
	guids := map[string]bool{}
	for _, s := range sessions {
		if s.GUID != "" {
			guids[s.GUID] = true
		}
	}
	tz := 0.0
	if len(sessions) > 0 {
		tz = sessions[0].TZ
	}
	swingLast := map[string]float64{}
	for _, path := range logs {
		fh, err := openLog(path)
		if err != nil {
			continue
		}
		A.logsRead = append(A.logsRead, strings.TrimSuffix(filepath.Base(path), ".zip"))
		form := ""
		sc := bufio.NewScanner(fh)
		sc.Buffer(make([]byte, 1024*1024), 16*1024*1024)
		for sc.Scan() {
			line := sc.Text()
			A.lines++
			// quick skip: lines that don't mention any recorded character
			if len(guids) > 0 {
				hit := false
				for g := range guids {
					if strings.Contains(line, g) {
						hit = true
						break
					}
				}
				if !hit {
					continue
				}
			}
			m := logTS.FindStringSubmatch(strings.TrimRight(line, "\r"))
			if m == nil {
				continue
			}
			f := splitLog(m[9])
			if len(f) < 9 {
				continue
			}
			ut := parseLogTime(m, tz)
			A.coverFrom = math.Min(A.coverFrom, ut)
			A.coverTo = math.Max(A.coverTo, ut)
			s := sessionAt(ut)
			if s == nil {
				continue
			}
			mine := func(guid, name string) bool {
				if s.GUID != "" && guid != "" {
					return guid == s.GUID
				}
				return s.Player != "" && strings.EqualFold(strings.SplitN(name, "-", 2)[0], s.Player)
			}
			ev := f[0]
			srcMe, dstMe := mine(f[1], f[2]), mine(f[5], f[6])
			if !srcMe && !dstMe {
				continue
			}
			A.yours++
			A.seen[sessionIdx]++
			// your form: the power type on your own lines (rage = Bear, energy = Cat), else form auras
			if srcMe {
				p := 9
				if strings.HasPrefix(ev, "SPELL_") || strings.HasPrefix(ev, "RANGE_") {
					p = 12
				}
				if suffixStart(f, p) != p && f[p] == f[1] && len(f) > p+10 {
					if fm, ok := powerForm[f[p+10]]; ok {
						form = fm
					}
				}
			}
			if srcMe && dstMe && len(f) > 10 {
				if fm, ok := formAuras[strings.ToLower(f[10])]; ok {
					if ev == "SPELL_AURA_APPLIED" || ev == "SPELL_AURA_REFRESH" {
						form = fm
					} else if ev == "SPELL_AURA_REMOVED" && form == fm {
						form = ""
					}
				}
			}
			gear := s.gearAt(ut)
			mhSpd := 0.0
			if mh, ok := gear[16]; ok {
				mhSpd = mh.Speed
			}
			hit := func(kind string) {
				for slot, it := range gear {
					if it.FX == "" {
						continue
					}
					r := rec(it, slot)
					r.Times[kind] = append(r.Times[kind], ut)
					switch {
					case kind == "mh" && slot != 17 && slot != 18:
						r.MH++
					case kind == "oh" && slot != 16 && slot != 18:
						r.OH++
					case kind == "sp" && slot != 17 && slot != 18:
						r.SP++
					case kind == "rg" && (slot == 18 || slot < 16):
						r.RG++
					case kind == "tk":
						r.TK++
					}
					fk := form
					if fk == "" {
						fk = "none"
					}
					fc := r.Form[fk]
					if fc == nil {
						fc = &pFormCount{}
						r.Form[fk] = fc
					}
					if kind == "mh" {
						fc.White++
						base := mhSpd
						if slot >= 16 {
							base = it.Speed
						}
						if base > 0 {
							r.SpdSum += base
							r.SpdN++
						}
					} else if kind == "sp" {
						fc.Specials++
					}
				}
			}
			if dstMe && !srcMe && (ev == "SWING_DAMAGE" || ev == "SWING_MISSED") {
				if last, ok := swingLast[f[1]]; ok && ut-last > 0.8 && ut-last < 5 {
					A.enemyGaps = append(A.enemyGaps, ut-last)
				}
				swingLast[f[1]] = ut
			}
			switch {
			case srcMe && !dstMe && ev == "SWING_DAMAGE":
				hit("mh") // Forever's log has no off-hand flag on swings
				continue
			case srcMe && ev == "RANGE_DAMAGE":
				hit("rg")
				continue
			case dstMe && !srcMe && ev == "SWING_DAMAGE":
				hit("tk")
				continue
			}
			if !srcMe || !strings.HasPrefix(ev, "SPELL_") || len(f) < 12 {
				continue
			}
			name := f[10]
			if ev == "SPELL_AURA_REMOVED" && dstMe {
				if sp := A.spells[name]; sp != nil && sp.on > 0 {
					sp.Durs = append(sp.Durs, ut-sp.on)
					sp.on = 0
				}
				continue
			}
			school := 0
			if strings.HasPrefix(f[11], "0x") {
				v, _ := strconv.ParseInt(f[11][2:], 16, 32)
				school = int(v)
			} else {
				school, _ = strconv.Atoi(f[11])
			}
			if s.Spellbook[name] {
				if ev == "SPELL_DAMAGE" && school == 1 && !dstMe {
					hit("sp")
				}
				continue
			}
			if ev == "SPELL_PERIODIC_DAMAGE" {
				if sp := A.spells[name]; sp != nil {
					sp.Ticks += amountAt(f)
				}
				continue
			}
			kind, ok := procEvents[ev]
			if !ok || procIgnore.MatchString(strings.ToLower(name)) {
				continue
			}
			_ = kind
			sp := A.spells[name]
			if sp == nil {
				sp = &pSpell{Name: name, ByForm: map[string]int{}}
				A.spells[name] = sp
			}
			if school > 1 {
				sp.School = school
			}
			if ev == "SPELL_DAMAGE" || ev == "SPELL_HEAL" {
				sp.Damage += amountAt(f)
			}
			if ev == "SPELL_AURA_APPLIED" && dstMe {
				sp.on = ut
			}
			if sp.hasLast && ut-sp.last < procDedupe {
				continue
			}
			sp.last, sp.hasLast = ut, true
			sp.Times = append(sp.Times, ut)
			sp.Count++
			fk := form
			if fk == "" {
				fk = "none"
			}
			sp.ByForm[fk]++
			if sp.NotGear {
				continue
			}
			fx := map[int]bool{}
			for _, it := range gear {
				if it.FX != "" {
					fx[it.ID] = true
				}
			}
			if sp.Cand == nil {
				sp.First = len(fx)
				sp.Cand = fx
			} else {
				for id := range sp.Cand {
					if !fx[id] {
						delete(sp.Cand, id)
					}
				}
			}
			if len(sp.Cand) == 0 {
				sp.NotGear, sp.Cand = true, nil
			}
		}
		fh.Close()
	}
	// time worn in combat: recorded fights inside the logs' time span, split at gear changes
	if A.coverTo > 0 {
		for _, s := range sessions {
			for _, fr := range s.Fights {
				t0, t1 := math.Max(fr[0], A.coverFrom), math.Min(fr[1], A.coverTo)
				if t1 <= t0 {
					continue
				}
				cuts := []float64{t0}
				for _, g := range s.Gear {
					if g.T > t0 && g.T < t1 {
						cuts = append(cuts, g.T)
					}
				}
				cuts = append(cuts, t1)
				for i := 0; i+1 < len(cuts); i++ {
					for slot, it := range s.gearAt(cuts[i]) {
						if it.FX != "" {
							rec(it, slot).Secs += cuts[i+1] - cuts[i]
						}
					}
				}
			}
		}
	}
	return A
}

// ---------------------------------------------------------------------------
// the report
// ---------------------------------------------------------------------------

type ProcForm struct {
	Form      string  `json:"form"` // cat, bear, none
	White     int     `json:"white"`
	Specials  int     `json:"specials"`
	Procs     int     `json:"procs"`
	PerWhite  float64 `json:"perWhite"`
	PPMPaw    float64 `json:"ppmPaw,omitempty"`
	PPMWeapon float64 `json:"ppmWeapon,omitempty"`
}
type ProcCooldown struct {
	Seconds     int     `json:"seconds"`
	ShortestGap float64 `json:"shortestGap"`
	ReadyHits   int     `json:"readyHits"`
	PerReadyHit float64 `json:"perReadyHit"`
	BuffUptime  float64 `json:"buffUptime,omitempty"` // share of time worn
}
type ProcItem struct {
	ID          int           `json:"id"`
	Name        string        `json:"name"`
	Effect      string        `json:"effect"`
	Kind        string        `json:"kind"`
	Secs        float64       `json:"secs"`
	Hits        int           `json:"hits"`
	HitWord     string        `json:"hitWord"`
	Procs       int           `json:"procs"`
	PerMin      float64       `json:"perMin"`
	PerHit      float64       `json:"perHit"`
	PPM         float64       `json:"ppm"`
	PPMBasis    string        `json:"ppmBasis"`
	WeaponSpeed float64       `json:"weaponSpeed,omitempty"`
	Forms       []ProcForm    `json:"forms,omitempty"`
	Cooldown    *ProcCooldown `json:"cooldown,omitempty"`
	Spells      []string      `json:"spells"`
	Early       bool          `json:"early"`
	Low         float64       `json:"low,omitempty"` // rough 95% range of the PPM
	High        float64       `json:"high,omitempty"`
	Sim         string        `json:"sim,omitempty"` // WoWSims' measured rate, if Gear's table has one
	Summary     string        `json:"summary"`
	Exposure    float64       `json:"exposure,omitempty"` // procs expected at 1 PPM (for pooling PPMs)
	ExpProcs    int           `json:"expProcs,omitempty"` // procs counted within that exposure
	Current     bool          `json:"current"`            // worn in your newest recording
	Hidden      bool          `json:"hidden"`             // you hid it in the launcher
}
type ProcUnmatched struct {
	Name    string   `json:"name"`
	Procs   int      `json:"procs"`
	NotGear bool     `json:"notGear"`
	CouldBe []string `json:"couldBe"`
}
type ProcRecording struct {
	Start      float64  `json:"start"`
	Stop       float64  `json:"stop"`
	Player     string   `json:"player"`
	Account    string   `json:"account"`
	Fights     int      `json:"fights"`
	CombatSecs float64  `json:"combatSecs"`
	Logged     bool     `json:"logged"` // the combat log covers it
	Gear       []string `json:"gear"`   // proc items worn
	New        bool     `json:"new"`    // not analyzed before this run
}
type ProcReport struct {
	OK          bool            `json:"ok"`
	Error       string          `json:"error,omitempty"`
	Sessions    int             `json:"sessions"`
	Fights      int             `json:"fights"`
	CombatSecs  float64         `json:"combatSecs"`
	Logs        []string        `json:"logs"`
	Missing     string          `json:"missing,omitempty"` // why nothing could be counted
	EnemySwing  float64         `json:"enemySwing,omitempty"`
	Items       []ProcItem      `json:"items"`
	Unmatched   []ProcUnmatched `json:"unmatched"`
	ResultsFile string          `json:"resultsFile,omitempty"`
	Recordings  []ProcRecording `json:"recordings"`
	Logs2       ProcLogFiles    `json:"logFiles"`
	Guild       *GuildReport    `json:"guild,omitempty"` // the guild master's pooled numbers
}

func (A *procAnalysis) owner(sp *pSpell) (int, string) {
	ln := strings.ToLower(sp.Name)
	ids := make([]int, 0, len(A.items))
	for id := range A.items {
		ids = append(ids, id)
	}
	sort.Ints(ids)
	for _, id := range ids {
		r := A.items[id]
		if r.FX != "" && (strings.ToLower(r.Name) == ln || strings.Contains(strings.ToLower(r.FX), ln)) {
			return id, "name"
		}
	}
	for _, id := range ids {
		r := A.items[id]
		if r.FX != "" && strings.Contains(strings.ToLower(r.Name), ln) {
			return id, "name"
		}
	}
	if sp.NotGear || len(sp.Cand) == 0 {
		return 0, ""
	}
	if len(sp.Cand) == 1 && sp.First > 1 {
		for id := range sp.Cand {
			return id, "gear swaps"
		}
	}
	if w := schoolWord[sp.School]; w != "" && len(sp.Cand) > 1 {
		pick, n := 0, 0
		for id := range sp.Cand {
			if r := A.items[id]; r != nil && strings.Contains(strings.ToLower(r.FX), w+" damage") {
				pick, n = id, n+1
			}
		}
		if n == 1 {
			return pick, "damage school"
		}
	}
	return 0, ""
}

func median(xs []float64) float64 {
	if len(xs) == 0 {
		return 0
	}
	c := append([]float64(nil), xs...)
	sort.Float64s(c)
	if len(c)%2 == 1 {
		return c[len(c)/2]
	}
	return (c[len(c)/2-1] + c[len(c)/2]) / 2
}

func fmtDur(s float64) string {
	n := int(s + 0.5)
	if n >= 3600 {
		return fmt.Sprintf("%dh %02dm", n/3600, n%3600/60)
	}
	return fmt.Sprintf("%dm %02ds", n/60, n%60)
}

func (A *procAnalysis) report(simRates map[int]string) ProcReport {
	rep := ProcReport{OK: true, Logs: A.logsRead, Items: []ProcItem{}, Unmatched: []ProcUnmatched{}, Recordings: []ProcRecording{}}
	enemy := 2.0
	if len(A.enemyGaps) >= 20 {
		enemy = median(A.enemyGaps)
		rep.EnemySwing = enemy
	}
	byItem := map[int][]*pSpell{}
	var loose []*pSpell
	names := make([]string, 0, len(A.spells))
	for n := range A.spells {
		names = append(names, n)
	}
	sort.Strings(names)
	for _, n := range names {
		sp := A.spells[n]
		if id, _ := A.owner(sp); id != 0 {
			byItem[id] = append(byItem[id], sp)
		} else {
			loose = append(loose, sp)
		}
	}
	for id, r := range A.items {
		if r.Secs <= 0 {
			continue
		}
		var procs int
		var spellNames []string
		var times []float64
		var durs []float64
		for _, sp := range byItem[id] {
			procs += sp.Count
			spellNames = append(spellNames, sp.Name)
			times = append(times, sp.Times...)
			durs = append(durs, sp.Durs...)
		}
		sort.Float64s(times)
		hits, word := 0, ""
		relevant := []string{"mh", "oh", "sp"}
		switch r.Kind {
		case "mh":
			hits, word, relevant = r.MH+r.SP, "hits with it", []string{"mh", "sp"}
		case "oh":
			hits, word, relevant = r.OH, "off-hand hits", []string{"oh"}
		case "rg":
			hits, word, relevant = r.RG, "ranged hits", []string{"rg"}
		case "tk":
			hits, word, relevant = r.TK, "hits taken", []string{"tk"}
		default:
			hits, word = r.MH+r.OH+r.SP, "melee hits"
		}
		it := ProcItem{ID: id, Name: r.Name, Effect: r.FX, Kind: r.Kind, Secs: r.Secs, Hits: hits, HitWord: word,
			Procs: procs, PerMin: float64(procs) / r.Secs * 60, Spells: spellNames, Early: procs < procMinOK,
			Sim: simRates[id]}
		if hits > 0 {
			it.PerHit = float64(procs) / float64(hits)
		}
		if r.SpdN > 0 {
			it.WeaponSpeed = r.SpdSum / float64(r.SpdN)
		}
		sd := math.Sqrt(float64(procs)) * 1.96
		// per form (weapons): white swings only, at the paw's speed
		if r.Kind != "tk" {
			fnames := make([]string, 0, len(r.Form))
			for fm := range r.Form {
				fnames = append(fnames, fm)
			}
			sort.Strings(fnames)
			for _, fm := range fnames {
				c := r.Form[fm]
				fp := 0
				for _, sp := range byItem[id] {
					fp += sp.ByForm[fm]
				}
				if c.White == 0 && c.Specials == 0 && fp == 0 {
					continue
				}
				pf := ProcForm{Form: fm, White: c.White, Specials: c.Specials, Procs: fp}
				if c.White > 0 {
					pf.PerWhite = float64(fp) / float64(c.White)
					if ps, ok := pawSpeed[fm]; ok {
						pf.PPMPaw = pf.PerWhite * 60 / ps
					}
					if it.WeaponSpeed > 0 {
						pf.PPMWeapon = pf.PerWhite * 60 / it.WeaponSpeed
					}
				}
				it.Forms = append(it.Forms, pf)
			}
		}
		// one PPM for the item: Druid forms pooled at the paw's speed when there's form data, else the
		// printed weapon speed (all hits), else the attackers' swing for "when struck"
		var expectedPerPPM float64 // procs expected at 1 PPM
		formHits := 0
		for _, pf := range it.Forms {
			if ps, ok := pawSpeed[pf.Form]; ok && r.Kind == "mh" {
				expectedPerPPM += float64(pf.White) * ps / 60
				formHits += pf.White
			}
		}
		formProcs := 0
		for _, pf := range it.Forms {
			if _, ok := pawSpeed[pf.Form]; ok && r.Kind == "mh" {
				formProcs += pf.Procs
			}
		}
		switch {
		case r.Kind == "tk":
			if it.PerHit > 0 {
				it.PPM = it.PerHit * 60 / enemy
			}
			it.PPMBasis = fmt.Sprintf("per hit taken, attackers swinging every %.1f s", enemy)
		case expectedPerPPM > 0 && formHits*2 >= r.MH:
			it.PPM = float64(formProcs) / expectedPerPPM
			it.Exposure, it.ExpProcs = expectedPerPPM, formProcs
			it.Low, it.High = (float64(formProcs)-math.Sqrt(float64(formProcs))*1.96)/expectedPerPPM, (float64(formProcs)+math.Sqrt(float64(formProcs))*1.96)/expectedPerPPM
			it.PPMBasis = "Cat/Bear Form white swings at the paw's speed"
		case r.Kind == "any":
			it.PPMBasis = "chance per melee hit"
		case it.WeaponSpeed > 0 && it.PerHit > 0:
			it.PPM = it.PerHit * 60 / it.WeaponSpeed
			it.Exposure, it.ExpProcs = float64(hits)*it.WeaponSpeed/60, procs
			if hits > 0 {
				it.Low, it.High = (float64(procs)-sd)/float64(hits)*60/it.WeaponSpeed, (float64(procs)+sd)/float64(hits)*60/it.WeaponSpeed
			}
			it.PPMBasis = fmt.Sprintf("all hits at the weapon's speed %.2f", it.WeaponSpeed)
		}
		if it.Low < 0 {
			it.Low = 0
		}
		// hidden internal cooldown: procs never closer than a few seconds
		if len(times) >= 8 {
			shortest := math.Inf(1)
			for i := 1; i < len(times); i++ {
				shortest = math.Min(shortest, times[i]-times[i-1])
			}
			if shortest >= 5 {
				icd := math.Floor(shortest)
				ready := 0
				for _, k := range relevant {
					for _, h := range r.Times[k] {
						j := sort.SearchFloat64s(times, h-icd)
						if !(j < len(times) && times[j] < h-0.05) {
							ready++
						}
					}
				}
				cd := &ProcCooldown{Seconds: int(icd), ShortestGap: shortest, ReadyHits: ready}
				if ready > 0 {
					cd.PerReadyHit = float64(procs) / float64(ready)
				}
				if len(durs) > 0 {
					tot := 0.0
					for _, d := range durs {
						tot += d
					}
					cd.BuffUptime = tot / r.Secs
				}
				it.Cooldown = cd
			}
		}
		it.Summary = procSummary(it)
		rep.Items = append(rep.Items, it)
	}
	sort.Slice(rep.Items, func(i, j int) bool {
		if rep.Items[i].Procs != rep.Items[j].Procs {
			return rep.Items[i].Procs > rep.Items[j].Procs
		}
		return rep.Items[i].Secs > rep.Items[j].Secs
	})
	sort.Slice(loose, func(i, j int) bool { return loose[i].Count > loose[j].Count })
	for _, sp := range loose {
		u := ProcUnmatched{Name: sp.Name, Procs: sp.Count, NotGear: sp.NotGear}
		for id := range sp.Cand {
			if r := A.items[id]; r != nil {
				u.CouldBe = append(u.CouldBe, r.Name)
			}
		}
		sort.Strings(u.CouldBe)
		rep.Unmatched = append(rep.Unmatched, u)
	}
	return rep
}

// procSummary is the one-line result shown in the launcher and in the game.
func procSummary(it ProcItem) string {
	if it.Procs == 0 {
		return fmt.Sprintf("no procs yet in %s worn", fmtDur(it.Secs))
	}
	var b strings.Builder
	per := "hit"
	if it.Kind == "tk" {
		per = "hit taken"
	}
	if it.Cooldown != nil && it.Cooldown.PerReadyHit > 0 {
		fmt.Fprintf(&b, "%.1f%% per %s while ready, %d s hidden cooldown", it.Cooldown.PerReadyHit*100, per, it.Cooldown.Seconds)
	} else if it.PPM > 0 {
		fmt.Fprintf(&b, "%.2f procs per minute", it.PPM)
		if it.High > 0 {
			fmt.Fprintf(&b, " (about %.1f-%.1f)", it.Low, it.High)
		}
	} else {
		fmt.Fprintf(&b, "%.1f%% per %s", it.PerHit*100, per)
	}
	fmt.Fprintf(&b, " from %d procs", it.Procs)
	if it.Cooldown != nil && it.Cooldown.BuffUptime > 0 {
		fmt.Fprintf(&b, "; buff up %.0f%% of the time", it.Cooldown.BuffUptime*100)
	}
	if it.Early {
		b.WriteString(", early")
	}
	return b.String()
}

// ---------------------------------------------------------------------------
// finding the files
// ---------------------------------------------------------------------------

// foreverDir: ...\_forever_ from ...\_forever_\Interface\AddOns
func foreverDir(addons string) string {
	return filepath.Dir(filepath.Dir(addons))
}

var logName = regexp.MustCompile(`^WoWCombatLog(?:-(\d{2})(\d{2})(\d{2})_(\d{2})(\d{2})(\d{2}))?\.txt$`)

// procLogs: the combat logs (in Logs and zipped in Logs\Archive) whose time could overlap a recording.
func procLogs(dir string, sessions []pSession) []string {
	var out []string
	for _, l := range listLogs(dir) {
		if len(l.overlaps(sessions)) > 0 {
			out = append(out, l.Path)
		}
	}
	sort.Strings(out)
	return out
}

var simLine = regexp.MustCompile(`\[(\d+)\]\s*=\s*\{\s*(ppm|chance)\s*=\s*([0-9.]+)([^}]*?)src\s*=\s*"([^"]*)"`)
var simICD = regexp.MustCompile(`icd\s*=\s*([0-9.]+)`)

// gearSimRates reads Top Ramen Gear's table of WoWSims' measured rates, if Gear is installed.
func gearSimRates(addons string) map[int]string {
	out := map[int]string{}
	b, err := os.ReadFile(filepath.Join(addons, "TopRamenGear", "ProcRates.lua"))
	if err != nil {
		return out
	}
	for _, m := range simLine.FindAllStringSubmatch(string(b), -1) {
		id, _ := strconv.Atoi(m[1])
		v, _ := strconv.ParseFloat(m[3], 64)
		if m[2] == "chance" {
			out[id] = fmt.Sprintf("%.0f%% chance", v*100)
		} else {
			out[id] = fmt.Sprintf("%g PPM", v)
		}
		if c := simICD.FindStringSubmatch(m[4]); c != nil {
			out[id] += ", " + c[1] + " s cooldown"
		}
		if strings.HasPrefix(m[5], "EV-") {
			out[id] += " (measured on Forever)"
		} else {
			out[id] += " (" + m[5] + ")"
		}
	}
	return out
}

// AnalyzeProcs does the whole job for the AddOns folder the launcher uses.
func AnalyzeProcs(addons string, hidden map[int]bool) ProcReport {
	forever := foreverDir(addons)
	accounts, _ := filepath.Glob(filepath.Join(forever, "WTF", "Account", "*", "SavedVariables", "TopRamenProcs.lua"))
	var sessions []pSession
	for _, p := range accounts {
		acct := filepath.Base(filepath.Dir(filepath.Dir(p)))
		s, err := readProcNotes(p, acct)
		if err != nil {
			return ProcReport{Error: "Couldn't read the Top Ramen Procs notes: " + err.Error()}
		}
		sessions = append(sessions, s...)
	}
	// recordings the launcher already counted are kept, so Clear in the game loses nothing
	sessions = keepRecordings(addons, sessions)
	if len(sessions) == 0 {
		return ProcReport{OK: true, Items: []ProcItem{}, Unmatched: []ProcUnmatched{}, Recordings: []ProcRecording{},
			Guild: guildReport(addons, "", "", nil, gearSimRates(addons)), Missing: "No recordings yet. In the game: /trp, click Combat log, Start recording, fight, Stop, Combat log again, then /reload."}
	}
	sort.Slice(sessions, func(i, j int) bool { return sessions[i].Start < sessions[j].Start })
	logs := procLogs(filepath.Join(forever, "Logs"), sessions)
	A := analyseProcs(logs, sessions)
	rep := A.report(gearSimRates(addons))
	prev := lastAnalyzed(addons)
	for i, s := range sessions {
		r := ProcRecording{Start: s.Start, Stop: s.Stop, Player: s.Player, Account: s.Account, Fights: len(s.Fights),
			Logged: A.seen[i] > 0, Gear: []string{}, New: s.Stop > float64(prev)}
		have := map[string]bool{}
		for _, g := range s.Gear {
			for _, it := range g.Items {
				if it.FX != "" && it.Name != "" && !have[it.Name] {
					have[it.Name] = true
					r.Gear = append(r.Gear, it.Name)
				}
			}
		}
		sort.Strings(r.Gear)
		for _, f := range s.Fights {
			r.CombatSecs += f[1] - f[0]
		}
		rep.Recordings = append(rep.Recordings, r)
		rep.Sessions++
		rep.Fights += len(s.Fights)
		for _, f := range s.Fights {
			rep.CombatSecs += f[1] - f[0]
		}
	}
	if len(logs) == 0 {
		rep.Missing = "No combat log covers your recordings. Click Combat log in /trp before fighting (chat says \"Combat being logged\")."
	} else if len(rep.Items) == 0 {
		rep.Missing = "The combat logs don't cover any recorded fight with proc gear yet."
	}
	// what you wore last: the last gear set of the newest recording
	now := map[int]bool{}
	if last := sessions[len(sessions)-1]; len(last.Gear) > 0 {
		for _, it := range last.Gear[len(last.Gear)-1].Items {
			if it.FX != "" {
				now[it.ID] = true
			}
		}
	}
	for i := range rep.Items {
		rep.Items[i].Current = now[rep.Items[i].ID]
		rep.Items[i].Hidden = hidden[rep.Items[i].ID]
	}
	rep.Logs2 = archiveLogs(filepath.Join(forever, "Logs"), sessions)
	rep.Guild = guildReport(addons, sessions[len(sessions)-1].Player, sessions[len(sessions)-1].Class, rep.Items, gearSimRates(addons))
	return rep
}

// ---------------------------------------------------------------------------
// results for the game: AddOns\TopRamenProcs\Results\Results.lua, read at the next /reload
// ---------------------------------------------------------------------------

func luaQ(s string) string {
	s = strings.NewReplacer(`\`, `\\`, `"`, `\"`, "\n", `\n`, "\r", "").Replace(s)
	return `"` + s + `"`
}

func writeProcResults(addons string, rep ProcReport) (string, error) {
	dir := filepath.Join(addons, "TopRamenProcs")
	if st, err := os.Stat(dir); err != nil || !st.IsDir() {
		return "", nil // Procs isn't installed: nothing to show it in
	}
	var b strings.Builder
	b.WriteString("-- Written by the Top Ramen launcher (Analyze procs). Replaced each time you analyze.\n")
	b.WriteString("TopRamenProcsResults = {\n")
	fmt.Fprintf(&b, "  at = %d,\n", time.Now().Unix())
	fmt.Fprintf(&b, "  sessions = %d, fights = %d, combatSecs = %d,\n", rep.Sessions, rep.Fights, int(rep.CombatSecs))
	if rep.Missing != "" {
		fmt.Fprintf(&b, "  note = %s,\n", luaQ(rep.Missing))
	}
	b.WriteString("  items = {\n")
	for _, it := range rep.Items {
		if it.Hidden {
			continue
		}
		fmt.Fprintf(&b, "    { id = %d, name = %s, procs = %d, secs = %d, early = %t, ppm = %.3f, perHit = %.4f,\n      text = %s",
			it.ID, luaQ(it.Name), it.Procs, int(it.Secs), it.Early, it.PPM, it.PerHit, luaQ(it.Summary))
		if it.Sim != "" {
			fmt.Fprintf(&b, ", sim = %s", luaQ(it.Sim))
		}
		fmt.Fprintf(&b, ", current = %t", it.Current)
		if it.Cooldown != nil {
			fmt.Fprintf(&b, ", icd = %d, perReadyHit = %.4f", it.Cooldown.Seconds, it.Cooldown.PerReadyHit)
		}
		b.WriteString(" },\n")
	}
	b.WriteString("  },\n")
	// raw counts the addon can share with the guild master (all items, hidden ones too)
	fmt.Fprintf(&b, "  enemy = %.2f,\n  share = {\n", rep.EnemySwing)
	for _, it := range rep.Items {
		fmt.Fprintf(&b, "    { id = %d, name = %s, kind = %s, secs = %d, hits = %d, procs = %d, x = %.2f, xp = %d", it.ID,
			luaQ(it.Name), luaQ(it.Kind), int(it.Secs), it.Hits, it.Procs, it.Exposure, it.ExpProcs)
		if it.Cooldown != nil {
			fmt.Fprintf(&b, ", icd = %d, rh = %d", it.Cooldown.Seconds, it.Cooldown.ReadyHits)
		}
		for _, f := range it.Forms {
			if f.Form == "cat" || f.Form == "bear" {
				fmt.Fprintf(&b, ", %cw = %d, %cp = %d", f.Form[0], f.White, f.Form[0], f.Procs)
			}
		}
		b.WriteString(" },\n")
	}
	b.WriteString("  },\n}\n")
	rd := filepath.Join(dir, "Results")
	if err := os.MkdirAll(rd, 0o755); err != nil {
		return "", err
	}
	p := filepath.Join(rd, "Results.lua")
	tmp := p + ".tmp"
	if err := os.WriteFile(tmp, []byte(b.String()), 0o644); err != nil {
		return "", err
	}
	return p, os.Rename(tmp, p)
}

// ---------------------------------------------------------------------------
// the tab's "New" badge: recordings saved since the last analysis (cheap; cached by file times)
// ---------------------------------------------------------------------------

type ProcStatus struct {
	Sessions     int   `json:"sessions"`
	New          int   `json:"new"`          // finished recordings newer than the last analysis
	LastAnalyzed int64 `json:"lastAnalyzed"` // 0 = never
}

var procAt = regexp.MustCompile(`(?m)^\s*at\s*=\s*(\d+)`)

func lastAnalyzed(addons string) int64 {
	b, err := os.ReadFile(filepath.Join(addons, "TopRamenProcs", "Results", "Results.lua"))
	if err != nil {
		return 0
	}
	if m := procAt.FindSubmatch(b); m != nil {
		n, _ := strconv.ParseInt(string(m[1]), 10, 64)
		return n
	}
	return 0
}

var procStatusCache struct {
	sync.Mutex
	key string
	val ProcStatus
}

// procStatus is nil when Top Ramen Procs isn't installed.
func procStatus(addons string) *ProcStatus {
	if installedVersion(filepath.Join(addons, "TopRamenProcs")) == "" {
		return nil
	}
	notes, _ := filepath.Glob(filepath.Join(foreverDir(addons), "WTF", "Account", "*", "SavedVariables", "TopRamenProcs.lua"))
	key := addons
	for _, p := range append(notes, filepath.Join(addons, "TopRamenProcs", "Results", "Results.lua")) {
		if st, err := os.Stat(p); err == nil {
			key += fmt.Sprintf("|%s:%d:%d", p, st.ModTime().UnixNano(), st.Size())
		}
	}
	c := &procStatusCache
	c.Lock()
	defer c.Unlock()
	if c.key == key {
		v := c.val
		return &v
	}
	st := ProcStatus{LastAnalyzed: lastAnalyzed(addons)}
	for _, p := range notes {
		ss, err := readProcNotes(p, "")
		if err != nil {
			continue
		}
		for _, s := range ss {
			st.Sessions++
			if s.Stop > 0 && len(s.Fights) > 0 && s.Stop > float64(st.LastAnalyzed) {
				st.New++
			}
		}
	}
	c.key, c.val = key, st
	return &st
}
