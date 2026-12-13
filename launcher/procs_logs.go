package main

// Top Ramen Procs: keeping what's been counted.
//   - Recordings: every finished recording the launcher has read is kept in
//     AddOns\TopRamenProcs\Results\Recordings.json, so Clear in the game (or a lost SavedVariables file)
//     doesn't lose them. (The Results folder is kept across addon updates: ## X-TR-Keep: Results.)
//   - Combat logs: once every recording in a log has finished and the game hasn't written to it for a while,
//     the log is zipped into Logs\Archive (about a fifteenth of the size) and the plain file removed.
//     The analysis reads the zipped logs too, so nothing is lost.
//   - Logs with none of your recorded fights are only listed; deleting them is your click (they may be
//     wanted for something else, such as uploading a raid).

import (
	"archive/zip"
	"encoding/json"
	"fmt"
	"io"
	"math"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
)

const logIdle = 30 * time.Minute // a log not written for this long is finished with

type logFile struct {
	Path       string
	Start, End float64 // from its name (when it was started) and when it was last written
	Zipped     bool
	Bytes      int64
}

func (l logFile) overlaps(sessions []pSession) []int {
	var out []int
	for i, s := range sessions {
		stop := s.Stop
		if stop == 0 {
			stop = math.Inf(1)
		}
		if l.Start-60 <= stop && l.End+60 >= s.Start {
			out = append(out, i)
		}
	}
	return out
}

func logStart(m []string) float64 {
	if m[1] == "" {
		return 0
	}
	n := func(s string) int { v, _ := strconv.Atoi(s); return v }
	return float64(time.Date(2000+n(m[3]), time.Month(n(m[1])), n(m[2]), n(m[4]), n(m[5]), n(m[6]), 0, time.Local).Unix())
}

// listLogs: the combat logs in Logs and the zipped ones in Logs\Archive.
func listLogs(dir string) []logFile {
	var out []logFile
	ents, _ := os.ReadDir(dir)
	for _, e := range ents {
		m := logName.FindStringSubmatch(e.Name())
		info, err := e.Info()
		if m == nil || err != nil || e.IsDir() {
			continue
		}
		out = append(out, logFile{Path: filepath.Join(dir, e.Name()), Start: logStart(m),
			End: float64(info.ModTime().Unix()), Bytes: info.Size()})
	}
	arch := filepath.Join(dir, "Archive")
	ents, _ = os.ReadDir(arch)
	for _, e := range ents {
		m := logName.FindStringSubmatch(strings.TrimSuffix(e.Name(), ".zip"))
		info, err := e.Info()
		if m == nil || err != nil || !strings.HasSuffix(e.Name(), ".zip") {
			continue
		}
		// the zip keeps the log's own last-written time
		end := float64(info.ModTime().Unix())
		if z, err := zip.OpenReader(filepath.Join(arch, e.Name())); err == nil {
			if len(z.File) > 0 {
				end = float64(z.File[0].Modified.Unix())
			}
			z.Close()
		}
		out = append(out, logFile{Path: filepath.Join(arch, e.Name()), Start: logStart(m), End: end, Zipped: true, Bytes: info.Size()})
	}
	return out
}

type zipRC struct {
	io.ReadCloser
	z *zip.ReadCloser
}

func (r zipRC) Close() error { r.ReadCloser.Close(); return r.z.Close() }

// openLog opens a plain or zipped combat log.
func openLog(path string) (io.ReadCloser, error) {
	if !strings.HasSuffix(path, ".zip") {
		return os.Open(path)
	}
	z, err := zip.OpenReader(path)
	if err != nil {
		return nil, err
	}
	if len(z.File) == 0 {
		z.Close()
		return nil, fmt.Errorf("empty zip")
	}
	rc, err := z.File[0].Open()
	if err != nil {
		z.Close()
		return nil, err
	}
	return zipRC{rc, z}, nil
}

// ---------------------------------------------------------------------------
// kept recordings
// ---------------------------------------------------------------------------

func recordingsPath(addons string) string {
	return filepath.Join(addons, "TopRamenProcs", "Results", "Recordings.json")
}

func readKept(addons string) []pSession {
	var kept []pSession
	if b, err := os.ReadFile(recordingsPath(addons)); err == nil {
		json.Unmarshal(b, &kept)
	}
	return kept
}

func sessionKey(s pSession) string { return fmt.Sprintf("%s|%s|%.0f", s.Account, s.GUID, s.Start) }

// keepRecordings merges the game's notes with the kept recordings (the game's copy wins), saves the finished
// ones, and returns all of them, oldest first.
func keepRecordings(addons string, notes []pSession) []pSession {
	byKey := map[string]pSession{}
	for _, s := range readKept(addons) {
		byKey[sessionKey(s)] = s
	}
	for _, s := range notes {
		byKey[sessionKey(s)] = s
	}
	var all, done []pSession
	for _, s := range byKey {
		all = append(all, s)
		if s.Stop > 0 {
			done = append(done, s)
		}
	}
	sort.Slice(all, func(i, j int) bool { return all[i].Start < all[j].Start })
	sort.Slice(done, func(i, j int) bool { return done[i].Start < done[j].Start })
	if dir := filepath.Join(addons, "TopRamenProcs"); isDir(dir) && len(done) > 0 {
		if b, err := json.Marshal(done); err == nil {
			p := recordingsPath(addons)
			if os.MkdirAll(filepath.Dir(p), 0o755) == nil && os.WriteFile(p+".tmp", b, 0o644) == nil {
				os.Rename(p+".tmp", p)
			}
		}
	}
	return all
}

func isDir(p string) bool { st, err := os.Stat(p); return err == nil && st.IsDir() }

// ---------------------------------------------------------------------------
// archiving
// ---------------------------------------------------------------------------

type ProcLogFiles struct {
	Archived      []string `json:"archived"`     // zipped by this analysis
	ArchiveFiles  int      `json:"archiveFiles"` // in Logs\Archive now
	ArchiveBytes  int64    `json:"archiveBytes"`
	Waiting       int      `json:"waiting"` // with recordings but still in use (or just finished)
	Other         int      `json:"other"`   // finished logs with none of your recorded fights
	OtherBytes    int64    `json:"otherBytes"`
	ArchiveErrors []string `json:"archiveErrors,omitempty"`
}

// zipLog writes Logs\Archive\<name>.zip, checks it reads back whole, then removes the plain log.
func zipLog(l logFile) error {
	arch := filepath.Join(filepath.Dir(l.Path), "Archive")
	if err := os.MkdirAll(arch, 0o755); err != nil {
		return err
	}
	name := filepath.Base(l.Path)
	dst := filepath.Join(arch, name+".zip")
	src, err := os.Open(l.Path)
	if err != nil {
		return err
	}
	defer src.Close()
	tmp := dst + ".tmp"
	out, err := os.Create(tmp)
	if err != nil {
		return err
	}
	zw := zip.NewWriter(out)
	w, err := zw.CreateHeader(&zip.FileHeader{Name: name, Method: zip.Deflate, Modified: time.Unix(int64(l.End), 0)})
	if err == nil {
		_, err = io.Copy(w, src)
	}
	if err == nil {
		err = zw.Close()
	}
	if cerr := out.Close(); err == nil {
		err = cerr
	}
	if err == nil {
		err = os.Rename(tmp, dst)
	}
	if err != nil {
		os.Remove(tmp)
		return err
	}
	// read it back: same length, and the zip's own checksum passes
	rc, err := openLog(dst)
	if err == nil {
		var n int64
		n, err = io.Copy(io.Discard, rc)
		rc.Close()
		if err == nil && n != l.Bytes {
			err = fmt.Errorf("zipped copy has %d bytes, the log %d", n, l.Bytes)
		}
	}
	if err != nil {
		os.Remove(dst)
		return err
	}
	src.Close()
	if err := os.Remove(l.Path); err != nil { // the game still has it open: keep the plain log, drop the copy
		os.Remove(dst)
		return err
	}
	return nil
}

// archiveLogs zips the finished logs that hold recordings and counts the rest.
func archiveLogs(dir string, sessions []pSession) ProcLogFiles {
	r := ProcLogFiles{Archived: []string{}}
	idle := float64(time.Now().Add(-logIdle).Unix())
	for _, l := range listLogs(dir) {
		if l.Zipped {
			continue
		}
		in := l.overlaps(sessions)
		finished := l.End < idle
		for _, i := range in {
			if sessions[i].Stop == 0 {
				finished = false
			}
		}
		switch {
		case len(in) == 0 && finished:
			r.Other++
			r.OtherBytes += l.Bytes
		case len(in) == 0:
		case !finished:
			r.Waiting++
		default:
			if err := zipLog(l); err != nil {
				r.Waiting++
				r.ArchiveErrors = append(r.ArchiveErrors, filepath.Base(l.Path)+": "+err.Error())
			} else {
				r.Archived = append(r.Archived, filepath.Base(l.Path))
			}
		}
	}
	for _, l := range listLogs(dir) {
		if l.Zipped {
			r.ArchiveFiles++
			r.ArchiveBytes += l.Bytes
		}
	}
	return r
}

// deleteOtherLogs removes the finished logs with none of your recorded fights (your click).
func deleteOtherLogs(addons string) (int, int64, error) {
	forever := foreverDir(addons)
	var sessions []pSession
	notes, _ := filepath.Glob(filepath.Join(forever, "WTF", "Account", "*", "SavedVariables", "TopRamenProcs.lua"))
	for _, p := range notes {
		ss, err := readProcNotes(p, filepath.Base(filepath.Dir(filepath.Dir(p))))
		if err != nil {
			return 0, 0, fmt.Errorf("couldn't read the Top Ramen Procs notes, so nothing was deleted (%v)", err)
		}
		sessions = append(sessions, ss...)
	}
	sessions = append(sessions, readKept(addons)...)
	idle := float64(time.Now().Add(-logIdle).Unix())
	n, bytes := 0, int64(0)
	for _, l := range listLogs(filepath.Join(forever, "Logs")) {
		if l.Zipped || l.End >= idle || len(l.overlaps(sessions)) > 0 {
			continue
		}
		if err := os.Remove(l.Path); err == nil {
			n++
			bytes += l.Bytes
		}
	}
	return n, bytes, nil
}
