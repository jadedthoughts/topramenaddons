package main

import (
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// PROCS_CASES="log1.txt,log2.txt|notes.lua;..." runs the analysis on real files and prints the report.
func TestProcsFiles(t *testing.T) {
	cases := os.Getenv("PROCS_CASES")
	if cases == "" {
		t.Skip("set PROCS_CASES to run on real files")
	}
	for _, c := range strings.Split(cases, ";") {
		parts := strings.SplitN(c, "|", 2)
		sessions, err := readProcNotes(parts[1], "test")
		if err != nil {
			t.Fatal(err)
		}
		rep := analyseProcs(strings.Split(parts[0], ","), sessions).report(map[int]string{11809: "1.9 PPM (measured on Forever)"})
		b, _ := json.MarshalIndent(rep, "", " ")
		t.Logf("%s\n%s", c, b)
	}
}

func TestLuaSV(t *testing.T) {
	v, err := parseSavedVariables("X = {\n[\"a\"] = 1.5,\n[\"b\"] = {\n\"x\", -- [1]\n\"y\\\"z\", -- [2]\n},\n[3] = true,\n}\nY = nil\n")
	if err != nil {
		t.Fatal(err)
	}
	x := tbl(v["X"])
	if num(x["a"]) != 1.5 || len(list(x["b"])) != 2 || str(list(x["b"])[1]) != "y\"z" || x[float64(3)] != true {
		t.Fatalf("bad parse: %#v", x)
	}
}

// PROCS_RESULTS=dir: writes Results.lua for the first PROCS_CASES case into dir/TopRamenProcs/Results.
func TestProcsResultsFile(t *testing.T) {
	dir, cases := os.Getenv("PROCS_RESULTS"), os.Getenv("PROCS_CASES")
	if dir == "" || cases == "" {
		t.Skip()
	}
	parts := strings.SplitN(strings.Split(cases, ";")[0], "|", 2)
	sessions, _ := readProcNotes(parts[1], "test")
	rep := analyseProcs(strings.Split(parts[0], ","), sessions).report(map[int]string{11809: "1.9 PPM (measured on Forever)"})
	os.MkdirAll(dir+"/TopRamenProcs", 0o755)
	p, err := writeProcResults(dir, rep)
	if err != nil || p == "" {
		t.Fatal(p, err)
	}
	b, _ := os.ReadFile(p)
	t.Log(string(b))
}

// PROCS_TREE=dir: a whole _forever_ folder; /api/procs is called on it like the page does.
func TestProcsRoute(t *testing.T) {
	root := os.Getenv("PROCS_TREE")
	if root == "" {
		t.Skip()
	}
	a := &App{}
	a.cfg.AddOnsPath = root + "/Interface/AddOns"
	ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", port))
	if err != nil {
		t.Fatal(err)
	}
	srv := &http.Server{Handler: a.routes()}
	go srv.Serve(ln)
	defer srv.Close()
	res, err := http.Post(fmt.Sprintf("http://127.0.0.1:%d/api/procs", port), "application/json", strings.NewReader("{}"))
	if err != nil {
		t.Fatal(err)
	}
	var rep ProcReport
	raw, _ := io.ReadAll(res.Body)
	if err := json.Unmarshal(raw, &rep); err != nil {
		t.Fatalf("%d %s", res.StatusCode, raw)
	}
	b, _ := json.MarshalIndent(rep, "", " ")
	t.Logf("%s", b)
}

// PROCS_SERVE=1 with PROCS_TREE: serve the launcher page for a while (for screenshots).
func TestProcsServe(t *testing.T) {
	if os.Getenv("PROCS_SERVE") == "" {
		t.Skip()
	}
	a := &App{}
	a.cfg.AddOnsPath = os.Getenv("PROCS_TREE") + "/Interface/AddOns"
	ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", port))
	if err != nil {
		t.Fatal(err)
	}
	go (&http.Server{Handler: a.routes()}).Serve(ln)
	select {
	case <-time.After(90 * time.Second):
	}
}

// PROCS_FLOW=dir: a _forever_ copy; analyze (archives), analyze again from the zips, "Clear" the game's notes,
// analyze again, delete the other logs.
func TestProcsFlow(t *testing.T) {
	root := os.Getenv("PROCS_FLOW")
	if root == "" {
		t.Skip()
	}
	addons := root + "/Interface/AddOns"
	sum := func(label string, r ProcReport) {
		t.Logf("%s: ok=%v rec=%d fights=%d logs=%v", label, r.OK, len(r.Recordings), r.Fights, r.Logs)
		for _, it := range r.Items {
			t.Logf("   %s cur=%v hid=%v | %s", it.Name, it.Current, it.Hidden, it.Summary)
		}
		t.Logf("   files: %+v", r.Logs2)
	}
	r1 := AnalyzeProcs(addons, nil)
	sum("first", r1)
	r2 := AnalyzeProcs(addons, map[int]bool{11810: true})
	sum("from zips, Force of Will hidden", r2)
	notes, _ := filepath.Glob(root + "/WTF/Account/*/SavedVariables/TopRamenProcs.lua")
	os.WriteFile(notes[0], []byte("TopRamenProcsDB = {\n[\"ver\"] = 3,\n[\"sessions\"] = {\n},\n}\n"), 0o644)
	r3 := AnalyzeProcs(addons, nil)
	sum("after Clear in the game", r3)
	n, b, err := deleteOtherLogs(addons)
	t.Logf("deleted other: %d files %d bytes %v", n, b, err)
	if r1.Items[0].Procs != r2.Items[0].Procs || r1.Items[0].Procs != r3.Items[0].Procs {
		t.Fatal("counts changed")
	}
}
