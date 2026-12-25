package ai

import (
	"bufio"
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"time"

	"github.com/Hasninemamud/CleanMac/internal/fsutil"
	"github.com/Hasninemamud/CleanMac/internal/jsonout"
	"github.com/Hasninemamud/CleanMac/internal/safety"
	"github.com/Hasninemamud/CleanMac/internal/whitelist"
)

// staleDays: a session, worktree or CLI untouched this long counts as unused.
const staleDays = 60

// newestMtime is the latest modification time of any file under dir.
// Folder times are ignored: tools rewrite them (e.g. Codex compressing old logs).
func newestMtime(dir string) time.Time {
	var newest time.Time
	_ = filepath.WalkDir(dir, func(_ string, d os.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return nil
		}
		if fi, err := d.Info(); err == nil && fi.ModTime().After(newest) {
			newest = fi.ModTime()
		}
		return nil
	})
	return newest
}

func ageDays(t time.Time, now time.Time) float64 {
	return now.Sub(t).Hours() / 24
}

// staleItem builds a review item for path when it is older than staleDays.
func staleItem(path, name, band, explain string, now time.Time) (jsonout.Item, bool) {
	if whitelist.Excludes(path) || safety.Classify(path, "review", safety.Opts{}) == "blocked" {
		return jsonout.Item{}, false
	}
	t := newestMtime(path)
	if t.IsZero() {
		return jsonout.Item{}, false
	}
	age := ageDays(t, now)
	if age < staleDays {
		return jsonout.Item{}, false
	}
	size := fsutil.PathSize(path)
	if size <= 0 {
		return jsonout.Item{}, false
	}
	return jsonout.Item{
		Path: path, Name: name, ByteSize: size, Safety: "review", Category: band,
		Explanation: fmt.Sprintf("%s · last used %d days ago", explain, int(age)),
		AgeDays:     age, IsDirectory: true, ModifiedAt: float64(t.Unix()),
	}, true
}

// sessionItems lists stale Claude Code projects, Codex session months and agent worktrees one by one.
func sessionItems(home string, now time.Time) []jsonout.Item {
	var out []jsonout.Item
	add := func(path, name, explain string) {
		if it, ok := staleItem(path, name, BandSessions, explain, now); ok {
			out = append(out, it)
		}
	}
	// Claude Code: one folder of transcripts per project.
	if ents, err := os.ReadDir(filepath.Join(home, ".claude/projects")); err == nil {
		for _, e := range ents {
			if !e.IsDir() {
				continue
			}
			dir := filepath.Join(home, ".claude/projects", e.Name())
			// A folder with saved memory is never offered whole.
			if !hasMemory(dir) {
				if it, ok := orphanItem(dir); ok {
					out = append(out, it) // listed once, whatever its age
					continue
				}
				if it, ok := staleItem(dir, "Claude Code sessions: "+projectLabel(e.Name()), BandSessions, "Claude Code project transcripts", now); ok {
					out = append(out, it)
					continue
				}
			}
			out = append(out, duplicateItems(dir, now)...)
		}
	}
	// Codex: sessions/YYYY/MM folders.
	years, _ := filepath.Glob(filepath.Join(home, ".codex/sessions/[0-9][0-9][0-9][0-9]/[0-9][0-9]"))
	for _, m := range years {
		rel := strings.TrimPrefix(m, filepath.Join(home, ".codex/sessions")+"/")
		add(m, "Codex sessions "+rel, "Codex conversation logs")
	}
	// Worktrees agents created: <root>/<repo>/<worktree>.
	for _, root := range []string{".cursor/worktrees", ".codex/worktrees"} {
		wts, _ := filepath.Glob(filepath.Join(home, root, "*", "*"))
		for _, wt := range wts {
			if fi, err := os.Stat(wt); err == nil && fi.IsDir() && worktreeDisposable(wt) {
				add(wt, "Worktree "+filepath.Base(filepath.Dir(wt))+"/"+filepath.Base(wt), "Agent worktree")
			}
		}
	}
	return out
}

// orphanItem builds a review item for a chat folder whose project folder no longer exists.
func orphanItem(dir string) (jsonout.Item, bool) {
	project := missingProject(dir)
	if project == "" || whitelist.Excludes(dir) || safety.Classify(dir, "review", safety.Opts{}) == "blocked" {
		return jsonout.Item{}, false
	}
	return jsonout.Item{
		Path: dir, Name: "Orphaned chats: " + filepath.Base(project), ByteSize: fsutil.PathSize(dir),
		Safety: "review", Category: BandSessions, Explanation: "Project folder is gone: " + project, IsDirectory: true,
	}, true
}

func hasMemory(dir string) bool {
	ents, err := os.ReadDir(filepath.Join(dir, "memory"))
	if os.IsNotExist(err) {
		return false
	}
	return err != nil || len(ents) > 0 // unreadable counts as present
}

var notAlnum = regexp.MustCompile(`[^A-Za-z0-9]`)

// missingProject returns the project path of a chat folder when that path is certainly gone, else "".
// Claude Code names the folder after the path, so only a recorded cwd that matches the name counts.
func missingProject(dir string) string {
	files, _ := filepath.Glob(filepath.Join(dir, "*.jsonl"))
	gone := ""
	for _, f := range files {
		cwd := projectCwd(f, filepath.Base(dir))
		if cwd == "" {
			continue
		}
		// An external drive may only be unplugged.
		if _, err := os.Stat(cwd); !os.IsNotExist(err) || strings.HasPrefix(cwd, "/Volumes/") {
			return ""
		}
		gone = cwd
	}
	return gone
}

// projectCwd is the first cwd recorded in the transcript whose encoded form is name.
func projectCwd(file, name string) string {
	f, err := os.Open(file)
	if err != nil {
		return ""
	}
	defer f.Close()
	r := bufio.NewReader(f) // transcript lines can be megabytes
	for {
		line, err := r.ReadBytes('\n')
		var rec struct{ Cwd string }
		if json.Unmarshal(line, &rec) == nil && rec.Cwd != "" && notAlnum.ReplaceAllString(rec.Cwd, "-") == name {
			return rec.Cwd
		}
		if err != nil {
			return ""
		}
	}
}

// duplicateItems lists chats whose every message is also in another chat of the same folder.
// The fullest copy is never listed. Chats touched in the last day may still be running.
func duplicateItems(dir string, now time.Time) []jsonout.Item {
	files, _ := filepath.Glob(filepath.Join(dir, "*.jsonl"))
	if len(files) < 2 {
		return nil
	}
	ids := make([]map[string]bool, len(files))
	info := make([]os.FileInfo, len(files))
	for i, f := range files {
		ids[i] = messageIDs(f)
		info[i], _ = os.Lstat(f)
	}
	var out []jsonout.Item
	for i, f := range files {
		// A side folder (same name, no extension) holds subagent data: leave those chats alone.
		if len(ids[i]) == 0 || info[i] == nil || !info[i].Mode().IsRegular() || ageDays(info[i].ModTime(), now) < 1 ||
			fsutil.Exists(strings.TrimSuffix(f, ".jsonl")) ||
			whitelist.Excludes(f) || safety.Classify(f, "review", safety.Opts{}) == "blocked" {
			continue
		}
		for j := range files {
			// Of two identical chats only the earlier name is listed.
			if i == j || !subset(ids[i], ids[j]) || (len(ids[i]) == len(ids[j]) && i > j) {
				continue
			}
			out = append(out, jsonout.Item{
				Path: f, Name: "Duplicate chat: " + projectLabel(filepath.Base(dir)), ByteSize: info[i].Size(),
				Safety: "review", Category: BandSessions,
				Explanation: "Every message is also in chat " + strings.TrimSuffix(filepath.Base(files[j]), ".jsonl"),
				ModifiedAt:  float64(info[i].ModTime().Unix()),
			})
			break
		}
	}
	return out
}

func subset(a, b map[string]bool) bool {
	if len(a) > len(b) {
		return false
	}
	for id := range a {
		if !b[id] {
			return false
		}
	}
	return true
}

// messageIDs returns the user and assistant message ids of a transcript,
// or nil when any line cannot be read: a partial set would look like a duplicate.
func messageIDs(file string) map[string]bool {
	f, err := os.Open(file)
	if err != nil {
		return nil
	}
	defer f.Close()
	ids := map[string]bool{}
	r := bufio.NewReader(f)
	for {
		line, err := r.ReadBytes('\n')
		if len(bytes.TrimSpace(line)) > 0 {
			var rec struct{ Type, UUID string }
			if json.Unmarshal(line, &rec) != nil {
				return nil
			}
			if rec.UUID != "" && (rec.Type == "user" || rec.Type == "assistant") {
				ids[rec.UUID] = true
			}
		}
		if err == io.EOF {
			return ids
		}
		if err != nil {
			return nil
		}
	}
}

// worktreeDisposable is true only when git confirms that trashing wt loses no work:
// a linked worktree, not locked, nothing uncommitted or untracked, HEAD reachable from a ref.
// Anything unverifiable is kept.
func worktreeDisposable(wt string) bool {
	if fi, err := os.Lstat(filepath.Join(wt, ".git")); err != nil || fi.IsDir() {
		return false // not a linked worktree; its branches may live only here
	}
	git := func(args ...string) (string, bool) {
		// fsmonitor off: a repo config must not run programs during a scan.
		out, err := exec.Command("git", append([]string{"-C", wt, "-c", "core.fsmonitor=false"}, args...)...).Output()
		return strings.TrimSpace(string(out)), err == nil
	}
	gitDir, ok := git("rev-parse", "--absolute-git-dir")
	if !ok || fsutil.Exists(filepath.Join(gitDir, "locked")) {
		return false
	}
	if dirty, ok := git("status", "--porcelain", "--untracked-files=normal"); !ok || dirty != "" {
		return false
	}
	refs, ok := git("for-each-ref", "--count=1", "--contains", "HEAD")
	return ok && refs != ""
}

// oldVersionItems lists Claude Code builds older than the one in use.
// Newer ones are left alone: an update may be waiting to take over.
func oldVersionItems(home string) []jsonout.Item {
	dir, err := filepath.EvalSymlinks(filepath.Join(home, ".local/share/claude/versions"))
	if err != nil {
		return nil
	}
	current, err := filepath.EvalSymlinks(filepath.Join(home, ".local/bin/claude"))
	if err != nil || filepath.Dir(current) != dir {
		return nil // version in use unknown: offer nothing
	}
	cur, err := os.Stat(current)
	if err != nil {
		return nil
	}
	ents, err := os.ReadDir(dir)
	if err != nil {
		return nil
	}
	var out []jsonout.Item
	for _, e := range ents {
		p := filepath.Join(dir, e.Name())
		fi, err := e.Info()
		if err != nil || !fi.Mode().IsRegular() || strings.HasPrefix(e.Name(), ".") || !fi.ModTime().Before(cur.ModTime()) ||
			whitelist.Excludes(p) || safety.Classify(p, "safe", safety.Opts{}) == "blocked" {
			continue
		}
		out = append(out, jsonout.Item{
			Path: p, Name: "Claude Code " + e.Name() + " (old version)", ByteSize: fi.Size(),
			Safety: "safe", Category: BandCaches,
			Explanation: "Earlier build, " + filepath.Base(current) + " is in use",
			ModifiedAt:  float64(fi.ModTime().Unix()),
		})
	}
	return out
}

// projectLabel turns "-Users-me-code-app" into "code/app".
func projectLabel(dir string) string {
	parts := strings.Split(strings.Trim(dir, "-"), "-")
	if len(parts) > 2 {
		parts = parts[len(parts)-2:]
	}
	return strings.Join(parts, "/")
}

// cliTool is an AI command-line tool CleanMac knows how to remove.
type cliTool struct {
	ID, Label, Bin string
	Data           []string // relative to home; removed with the tool
	NPM            string   // npm package name, when installed with npm
	Brew           string   // Homebrew formula name, when installed with brew
}

func cliTools() []cliTool {
	return []cliTool{
		{ID: "claude", Label: "Claude Code", Bin: "claude", Data: []string{".claude"}, NPM: "@anthropic-ai/claude-code", Brew: "claude-code"},
		{ID: "codex", Label: "Codex CLI", Bin: "codex", Data: []string{".codex"}, NPM: "@openai/codex", Brew: "codex"},
		// ~/.gemini is shared with Antigravity, so it is never removed with the CLI.
		{ID: "gemini", Label: "Gemini CLI", Bin: "gemini", NPM: "@google/gemini-cli", Brew: "gemini-cli"},
		{ID: "qwen", Label: "Qwen Code", Bin: "qwen", Data: []string{".qwen"}, NPM: "@qwen-code/qwen-code"},
		{ID: "opencode", Label: "OpenCode", Bin: "opencode", Data: []string{".local/share/opencode", ".config/opencode"}, NPM: "opencode-ai", Brew: "opencode"},
		{ID: "aider", Label: "Aider", Bin: "aider", Brew: "aider"},
	}
}

func binDirs(home string) []string {
	return []string{"/opt/homebrew/bin", "/usr/local/bin", filepath.Join(home, ".local/bin"), filepath.Join(home, ".npm-global/bin")}
}

// locate returns the resolved binary path and how it was installed: npm, brew or manual.
func locate(home string, t cliTool) (path, source string) {
	for _, d := range binDirs(home) {
		p := filepath.Join(d, t.Bin)
		if _, err := os.Lstat(p); err != nil {
			continue
		}
		real, err := filepath.EvalSymlinks(p)
		if err != nil {
			real = p
		}
		switch {
		case strings.Contains(real, "/node_modules/") && t.NPM != "":
			return real, "npm"
		case (strings.Contains(real, "/Cellar/") || strings.Contains(real, "/Caskroom/")) && t.Brew != "":
			return real, "brew"
		}
		return real, "manual"
	}
	return "", ""
}

// idleCLIItems lists AI CLIs whose data has not changed in staleDays.
// Item.Path is the data folder to trash; Item.Source carries the tool id for `ai uninstall`.
func idleCLIItems(home string, now time.Time) []jsonout.Item {
	var out []jsonout.Item
	for _, t := range cliTools() {
		bin, source := locate(home, t)
		if bin == "" || len(t.Data) == 0 {
			continue
		}
		data := filepath.Join(home, t.Data[0])
		it, ok := staleItem(data, t.Label+" (command-line tool)", BandIdle, "Removes the tool, its sessions and settings", now)
		if !ok {
			continue
		}
		it.Kind = "cli"
		it.Source = t.ID
		if source == "manual" {
			it.Explanation += " · installed manually, only its data is removed"
		}
		out = append(out, it)
	}
	return out
}

// Uninstall removes the CLI package for a known tool id. Data folders are trashed by the app.
func Uninstall(id string) (string, error) {
	home := fsutil.HomeDir()
	for _, t := range cliTools() {
		if t.ID != id {
			continue
		}
		_, source := locate(home, t)
		var cmd *exec.Cmd
		switch source {
		case "npm":
			cmd = exec.Command(firstExisting("/opt/homebrew/bin/npm", "/usr/local/bin/npm"), "uninstall", "-g", t.NPM)
		case "brew":
			cmd = exec.Command(firstExisting("/opt/homebrew/bin/brew", "/usr/local/bin/brew"), "uninstall", t.Brew)
		case "":
			return "not installed", nil
		default:
			return "installed manually; remove the binary yourself", nil
		}
		// Apps launched from Finder have a bare PATH; npm needs node beside it.
		cmd.Env = append(os.Environ(), "PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin")
		out, err := cmd.CombinedOutput()
		if err != nil {
			return "", fmt.Errorf("%s: %v: %s", strings.Join(cmd.Args, " "), err, strings.TrimSpace(string(out)))
		}
		return strings.Join(cmd.Args, " "), nil
	}
	return "", fmt.Errorf("unknown tool %q", id)
}

func firstExisting(paths ...string) string {
	for _, p := range paths {
		if fsutil.Exists(p) {
			return p
		}
	}
	return paths[0]
}
