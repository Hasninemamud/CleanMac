package optimize

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestCatalogIDsUnique(t *testing.T) {
	seen := map[string]bool{}
	for _, a := range Catalog() {
		if a.ID == "" || a.Title == "" {
			t.Fatalf("incomplete action: %+v", a)
		}
		if seen[a.ID] {
			t.Fatalf("duplicate id %s", a.ID)
		}
		seen[a.ID] = true
	}
	for _, need := range []string{"ql", "fontcache", "sqlite", "notifications", "savedstate", "periodic"} {
		if !seen[need] {
			t.Fatalf("missing %s", need)
		}
	}
}

func TestDryRunSkipsWork(t *testing.T) {
	res := Run([]string{"ql", "dns", "periodic"}, true)
	if len(res.Actions) != 3 {
		t.Fatalf("got %d actions", len(res.Actions))
	}
	for _, a := range res.Actions {
		if a.Status != "ok" {
			t.Fatalf("%s status %s", a.ID, a.Status)
		}
	}
}

func TestRepairsTouchOnlyBrokenFiles(t *testing.T) {
	root := t.TempDir()
	agents, off, trash := filepath.Join(root, "a"), filepath.Join(root, "off"), filepath.Join(root, "trash")
	prefs := filepath.Join(root, "p")
	for _, d := range []string{agents, trash, prefs} {
		_ = os.Mkdir(d, 0o755)
	}
	write := func(path, body string) { _ = os.WriteFile(path, []byte(body), 0o644) }
	plist := func(prog string) string {
		return `<?xml version="1.0"?><plist version="1.0"><dict><key>ProgramArguments</key><array><string>` + prog + `</string></array></dict></plist>`
	}
	write(filepath.Join(agents, "gone.plist"), plist("/nope/bin/x"))
	write(filepath.Join(agents, "live.plist"), plist("/bin/ls"))
	write(filepath.Join(agents, "bare.plist"), plist("node"))
	write(filepath.Join(agents, "drive.plist"), plist("/Volumes/Unplugged/x"))
	if got, err := disableBrokenAgents(agents, off); err != nil || got != "disabled: gone" {
		t.Fatal(got, err)
	}
	write(filepath.Join(prefs, "com.x.bad.plist"), "<plist><dict>")
	write(filepath.Join(prefs, "com.x.good.plist"), plist("x"))
	write(filepath.Join(prefs, "com.apple.bad.plist"), "<plist><dict>")
	if got, err := trashBrokenPlists(prefs, trash); err != nil || got != "moved to Trash: com.x.bad.plist" {
		t.Fatal(got, err)
	}
	_ = os.Symlink("/nope", filepath.Join(prefs, "cmd"))
	if got := brokenLinks(prefs); !strings.HasPrefix(got, "1 broken") {
		t.Fatal(got)
	}
}
