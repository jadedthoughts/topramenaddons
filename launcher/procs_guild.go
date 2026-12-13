package main

// Top Ramen Procs: the guild master's pooled numbers.
//
// The guild master's addon keeps what members sent (TopRamenProcsDB.guild in its SavedVariables: per member
// the per-item counts their own launcher worked out). This pools them with the guild master's own analysis:
// counts are added, never rates, so everyone weighs by how much they fought.
//   - weapons: procs / exposure (procs expected at 1 PPM: Cat/Bear white swings at the paw's speed, other
//     classes' hits at the weapon's speed)
//   - other gear: procs / melee hits
//   - "when struck" with a hidden cooldown: procs / hits taken while it was ready; without: procs / hits taken
// Nothing here changes Top Ramen Gear: "Export for Gear" only gives lines for its ProcRates.lua to paste in.

import (
	"fmt"
	"math"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

type guildCounts struct {
	ID              int
	Name, Kind      string
	Secs            float64
	Hits, Procs, XP int
	X               float64
	ICD, RH         int
	CW, CP, BW, BP  int
}

type GuildPerson struct {
	Name    string  `json:"name"`
	Class   string  `json:"class"`
	Self    bool    `json:"self"`
	Procs   int     `json:"procs"`
	Hits    int     `json:"hits"`
	Secs    float64 `json:"secs"`
	Summary string  `json:"summary"`
}
type GuildItem struct {
	ID      int           `json:"id"`
	Name    string        `json:"name"`
	Kind    string        `json:"kind"`
	People  []GuildPerson `json:"people"`
	Procs   int           `json:"procs"`
	Hits    int           `json:"hits"`
	Secs    float64       `json:"secs"`
	Summary string        `json:"summary"`
	Early   bool          `json:"early"`
	Export  string        `json:"export"`
	Sim     string        `json:"sim,omitempty"`
}
type GuildMember struct {
	Name  string `json:"name"`
	Class string `json:"class"`
	At    int64  `json:"at"`
	Items int    `json:"items"`
	Empty bool   `json:"empty"` // shares, but had nothing measured yet
	Self  bool   `json:"self"`
}
type GuildReport struct {
	Members []GuildMember `json:"members"`
	Items   []GuildItem   `json:"items"`
	Export  string        `json:"export"`
}

type guildEntry struct {
	member GuildMember
	items  []guildCounts
}

func parseSavedVariablesFile(p string) (map[string]any, error) {
	b, err := os.ReadFile(p)
	if err != nil {
		return nil, err
	}
	return parseSavedVariables(string(b))
}

// readGuildEntries: what the guild master's addon collected, newest entry per member across accounts.
func readGuildEntries(addons string) map[string]guildEntry {
	out := map[string]guildEntry{}
	notes, _ := filepath.Glob(filepath.Join(foreverDir(addons), "WTF", "Account", "*", "SavedVariables", "TopRamenProcs.lua"))
	for _, p := range notes {
		vars, err := parseSavedVariablesFile(p)
		if err != nil {
			continue
		}
		g := tbl(get(tbl(vars["TopRamenProcsDB"]), "guild"))
		for k, v := range g {
			name, ok := k.(string)
			e := tbl(v)
			if !ok || e == nil {
				continue
			}
			m := GuildMember{Name: name, Class: str(get(e, "class")), At: int64(num(get(e, "at"))), Empty: get(e, "empty") == true}
			if old, ok := out[name]; ok && old.member.At >= m.At {
				continue
			}
			var items []guildCounts
			for _, iv := range list(get(e, "items")) {
				it := tbl(iv)
				c := guildCounts{ID: int(num(get(it, "id"))), Name: str(get(it, "name")), Kind: str(get(it, "kind")),
					Secs: num(get(it, "secs")), Hits: int(num(get(it, "hits"))), Procs: int(num(get(it, "procs"))),
					X: num(get(it, "x")), XP: int(num(get(it, "xp"))), ICD: int(num(get(it, "icd"))), RH: int(num(get(it, "rh"))),
					CW: int(num(get(it, "cw"))), CP: int(num(get(it, "cp"))), BW: int(num(get(it, "bw"))), BP: int(num(get(it, "bp")))}
				if c.ID > 0 {
					items = append(items, c)
				}
			}
			m.Items = len(items)
			if len(items) > 0 {
				m.Empty = false
			}
			out[name] = guildEntry{member: m, items: items}
		}
	}
	return out
}

// ownCounts turns the guild master's own analysis into the same counts a member sends.
func ownCounts(items []ProcItem) []guildCounts {
	var out []guildCounts
	for _, it := range items {
		c := guildCounts{ID: it.ID, Name: it.Name, Kind: it.Kind, Secs: it.Secs, Hits: it.Hits, Procs: it.Procs,
			X: it.Exposure, XP: it.ExpProcs}
		if it.Cooldown != nil {
			c.ICD, c.RH = it.Cooldown.Seconds, it.Cooldown.ReadyHits
		}
		for _, f := range it.Forms {
			switch f.Form {
			case "cat":
				c.CW, c.CP = f.White, f.Procs
			case "bear":
				c.BW, c.BP = f.White, f.Procs
			}
		}
		out = append(out, c)
	}
	return out
}

// rate: the pooled number for one item, as a sentence and as a ProcRates line.
func guildRate(c guildCounts, people int) (summary, export string) {
	src := fmt.Sprintf(`src = "Top Ramen Procs guild: %d %s, %d procs"`, people, plural(people, "player", "players"), c.Procs)
	name := strings.ReplaceAll(c.Name, "\n", " ")
	switch {
	case c.Procs == 0:
		return "no procs yet", ""
	case (c.Kind == "mh" || c.Kind == "oh" || c.Kind == "rg") && c.X > 0:
		ppm := float64(c.XP) / c.X
		sd := 1.96 * math.Sqrt(float64(c.XP)) / c.X
		return fmt.Sprintf("%.2f procs per minute (about %.1f-%.1f)", ppm, math.Max(0, ppm-sd), ppm+sd),
			fmt.Sprintf("[%d] = { ppm = %.2f, %s }, -- %s", c.ID, ppm, src, name)
	case c.Kind == "tk" && c.RH > 0 && c.ICD > 0:
		ch := float64(c.Procs) / float64(c.RH)
		return fmt.Sprintf("%.1f%% per hit taken while ready, %d s hidden cooldown", ch*100, c.ICD),
			fmt.Sprintf("[%d] = { chance = %.3f, icd = %d, %s }, -- %s", c.ID, ch, c.ICD, src, name)
	case c.Hits > 0:
		ch := float64(c.Procs) / float64(c.Hits)
		per := "melee hit"
		if c.Kind == "tk" {
			per = "hit taken"
		}
		return fmt.Sprintf("%.1f%% per %s", ch*100, per),
			fmt.Sprintf("[%d] = { chance = %.3f, %s }, -- %s", c.ID, ch, src, name)
	}
	return fmt.Sprintf("%d procs", c.Procs), ""
}

func plural(n int, one, many string) string {
	if n == 1 {
		return one
	}
	return many
}

// guildReport pools the members' counts with the guild master's own; nil when nobody has shared yet.
func guildReport(addons, self, selfClass string, own []ProcItem, sim map[int]string) *GuildReport {
	entries := readGuildEntries(addons)
	if len(entries) == 0 {
		return nil
	}
	if self == "" {
		self = "You"
	}
	entries[self] = guildEntry{member: GuildMember{Name: self, Class: selfClass, Self: true, Items: len(own)}, items: ownCounts(own)}
	rep := &GuildReport{Members: []GuildMember{}, Items: []GuildItem{}}
	type acc struct {
		total  guildCounts
		people []GuildPerson
		icdMin int
		rhICD  int // procs from people whose cooldown was seen (pairs with RH)
	}
	pool := map[int]*acc{}
	names := make([]string, 0, len(entries))
	for n := range entries {
		names = append(names, n)
	}
	sort.Strings(names)
	for _, n := range names {
		e := entries[n]
		rep.Members = append(rep.Members, e.member)
		for _, c := range e.items {
			a := pool[c.ID]
			if a == nil {
				a = &acc{total: guildCounts{ID: c.ID, Name: c.Name, Kind: c.Kind}}
				pool[c.ID] = a
			}
			t := &a.total
			if t.Name == "" {
				t.Name = c.Name
			}
			t.Secs += c.Secs
			t.Hits += c.Hits
			t.Procs += c.Procs
			t.X += c.X
			t.XP += c.XP
			t.CW, t.CP, t.BW, t.BP = t.CW+c.CW, t.CP+c.CP, t.BW+c.BW, t.BP+c.BP
			if c.ICD > 0 && c.RH > 0 {
				t.RH += c.RH
				a.rhICD += c.Procs
				if a.icdMin == 0 || c.ICD < a.icdMin {
					a.icdMin = c.ICD
				}
			}
			s, _ := guildRate(c, 1)
			a.people = append(a.people, GuildPerson{Name: n, Class: e.member.Class, Self: e.member.Self, Procs: c.Procs, Hits: c.Hits, Secs: c.Secs, Summary: s})
		}
	}
	var lines []string
	for _, a := range pool {
		t := a.total
		if a.icdMin > 0 && t.Kind == "tk" {
			t.ICD = a.icdMin
			// only the people whose cooldown was seen count towards "per hit while ready"
			t.Procs = a.rhICD
		}
		withData := 0
		for _, p := range a.people {
			if p.Procs > 0 || p.Hits > 0 {
				withData++
			}
		}
		sort.Slice(a.people, func(i, j int) bool { return a.people[i].Procs > a.people[j].Procs })
		s, ex := guildRate(t, withData)
		it := GuildItem{ID: t.ID, Name: t.Name, Kind: t.Kind, People: a.people, Procs: a.total.Procs, Hits: t.Hits, Secs: t.Secs,
			Summary: s, Early: a.total.Procs < procMinOK, Sim: sim[t.ID]}
		if ex != "" {
			if it.Early {
				ex = "-- " + ex + " (early: under " + fmt.Sprint(procMinOK) + " procs)"
			}
			it.Export = ex
			lines = append(lines, ex)
		}
		rep.Items = append(rep.Items, it)
	}
	sort.Slice(rep.Items, func(i, j int) bool { return rep.Items[i].Procs > rep.Items[j].Procs })
	sort.Strings(lines)
	if len(lines) > 0 {
		rep.Export = "-- Top Ramen Procs, pooled from your guild: paste into Top Ramen Gear's ProcRates.lua (ns.PROC_RATES)\n" +
			strings.Join(lines, "\n") + "\n"
	}
	return rep
}
