package purge

import (
	"os"
	"os/exec"
	"path/filepath"
	"testing"

	"github.com/Hasninemamud/CleanMac/internal/jsonout"
)

func TestTrackedFoldersAreNotOffered(t *testing.T) {
	root := t.TempDir()
	repo := filepath.Join(root, "app")
	for _, f := range []string{"build/icon.png", "build/out.o", "dist/bundle.js"} {
		p := filepath.Join(repo, f)
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte("data"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	for _, args := range [][]string{{"init", "-q"}, {"add", "build/icon.png"}} {
		if out, err := exec.Command("git", append([]string{"-C", repo}, args...)...).CombinedOutput(); err != nil {
			t.Fatalf("git %v: %s", args, out)
		}
	}
	var items []jsonout.Item
	walkForArtifacts(root, &items, 2, 40, 0)
	if len(items) != 1 || items[0].Name != "dist" {
		t.Fatalf("want only the untracked dist folder, got %+v", items)
	}
}
