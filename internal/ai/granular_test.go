package ai

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestProjectLabel(t *testing.T) {
	if got := projectLabel("-Users-me-code-app"); got != "code/app" {
		t.Fatal(got)
	}
}

func TestStaleItemUsesFileTimesNotFolderTimes(t *testing.T) {
	dir := t.TempDir()
	f := filepath.Join(dir, "s.jsonl")
	if err := os.WriteFile(f, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	old := time.Now().Add(-100 * 24 * time.Hour)
	_ = os.Chtimes(f, old, old) // folder itself stays "now"
	if _, ok := staleItem(dir, "n", BandSessions, "e", time.Now()); !ok {
		t.Fatal("old file in fresh folder should be stale")
	}
	_ = os.Chtimes(f, time.Now(), time.Now())
	if _, ok := staleItem(dir, "n", BandSessions, "e", time.Now()); ok {
		t.Fatal("recent file must not be stale")
	}
}

func TestNoWholeAgentHomeProbes(t *testing.T) {
	for _, p := range probeList() {
		if p.Rel == ".claude" || p.Rel == ".codex" || strings.HasSuffix(p.Rel, "/worktrees") {
			t.Fatalf("%s would trash logins and settings", p.Rel)
		}
	}
}

func TestWorktreeDisposable(t *testing.T) {
	root := t.TempDir()
	repo, wt := filepath.Join(root, "repo"), filepath.Join(root, "wt")
	git := func(dir string, args ...string) {
		t.Helper()
		args = append([]string{"-C", dir, "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"}, args...)
		if out, err := exec.Command("git", args...).CombinedOutput(); err != nil {
			t.Fatalf("%v: %s", err, out)
		}
	}
	git(root, "init", "-q", "repo")
	git(repo, "commit", "-q", "--allow-empty", "-m", "a")
	git(repo, "worktree", "add", "-q", "-b", "feature", wt)
	check := func(want bool, why string) {
		t.Helper()
		if worktreeDisposable(wt) != want {
			t.Fatalf("%s: want %v", why, want)
		}
	}
	check(true, "clean branch worktree")
	if worktreeDisposable(repo) || worktreeDisposable(root) {
		t.Fatal("main clone and non-git folders must be kept")
	}
	f := filepath.Join(wt, "new.txt")
	_ = os.WriteFile(f, []byte("x"), 0o644)
	check(false, "untracked file")
	_ = os.Remove(f)
	git(repo, "worktree", "lock", wt)
	check(false, "locked")
	git(repo, "worktree", "unlock", wt)
	git(wt, "checkout", "-q", "--detach")
	git(wt, "commit", "-q", "--allow-empty", "-m", "only here")
	check(false, "detached commit on no ref")
}

func TestOldVersionItems(t *testing.T) {
	home := t.TempDir()
	dir := filepath.Join(home, ".local/share/claude/versions")
	_ = os.MkdirAll(dir, 0o755)
	_ = os.MkdirAll(filepath.Join(home, ".local/bin"), 0o755)
	for name, days := range map[string]int{"1.0": 3, "2.0": 2, "3.0": 1, ".DS_Store": 3} {
		p := filepath.Join(dir, name)
		_ = os.WriteFile(p, []byte("x"), 0o755)
		m := time.Now().Add(-time.Duration(days) * 24 * time.Hour)
		_ = os.Chtimes(p, m, m)
	}
	if got := oldVersionItems(home); len(got) != 0 {
		t.Fatal("unknown current version must offer nothing", got)
	}
	_ = os.Symlink(filepath.Join(dir, "2.0"), filepath.Join(home, ".local/bin/claude"))
	got := oldVersionItems(home)
	if len(got) != 1 || filepath.Base(got[0].Path) != "1.0" {
		t.Fatal("only builds older than current", got)
	}
}

func TestMissingProject(t *testing.T) {
	root := t.TempDir()
	chat := func(cwd string) string {
		dir := filepath.Join(root, "projects", notAlnum.ReplaceAllString(cwd, "-"))
		_ = os.MkdirAll(dir, 0o755)
		body := "not json\n{\"cwd\":\"/somewhere/else\"}\n{\"cwd\":\"" + cwd + "\"}"
		_ = os.WriteFile(filepath.Join(dir, "s.jsonl"), []byte(body), 0o644)
		return dir
	}
	gone := filepath.Join(root, "deleted_app")
	if got := missingProject(chat(gone)); got != gone {
		t.Fatal("deleted project must be found:", got)
	}
	mem := filepath.Join(chat(gone), "memory")
	_ = os.MkdirAll(mem, 0o755)
	if hasMemory(filepath.Dir(mem)) {
		t.Fatal("empty memory folder is nothing to protect")
	}
	_ = os.WriteFile(filepath.Join(mem, "MEMORY.md"), []byte("x"), 0o644)
	if !hasMemory(filepath.Dir(mem)) {
		t.Fatal("saved memory must be protected")
	}
	if missingProject(chat(root)) != "" {
		t.Fatal("existing project must be kept")
	}
	if missingProject(chat("/Volumes/Unplugged/app")) != "" {
		t.Fatal("external drive must be kept")
	}
	empty := filepath.Join(root, "projects", "-no-chats")
	_ = os.MkdirAll(empty, 0o755)
	if missingProject(empty) != "" {
		t.Fatal("no chats, nothing to judge")
	}
}

func TestDuplicateItems(t *testing.T) {
	dir := t.TempDir()
	write := func(name string, ids ...string) {
		body := ""
		for _, id := range ids {
			body += `{"type":"user","uuid":"` + id + `"}` + "\n"
		}
		_ = os.WriteFile(filepath.Join(dir, name+".jsonl"), []byte(body), 0o644)
	}
	write("full", "1", "2", "3")
	write("part", "1", "2")
	write("twin-a", "7")
	write("twin-b", "7")
	write("overlap", "1", "9")
	_ = os.WriteFile(filepath.Join(dir, "broken.jsonl"), []byte(`{"type":"user","uuid":"1"}`+"\nhalf{"), 0o644)
	if got := duplicateItems(dir, time.Now()); len(got) != 0 {
		t.Fatal("fresh chats may be running", got)
	}
	got := duplicateItems(dir, time.Now().Add(48*time.Hour))
	var names []string
	for _, it := range got {
		names = append(names, filepath.Base(it.Path))
	}
	if strings.Join(names, ",") != "part.jsonl,twin-a.jsonl" {
		t.Fatal(names)
	}
}
