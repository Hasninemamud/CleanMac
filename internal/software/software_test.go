package software

import (
	"os"
	"path/filepath"
	"testing"
)

func TestSystemStartupIsViewOnly(t *testing.T) {
	dir := t.TempDir()
	_ = os.WriteFile(filepath.Join(dir, "com.x.job.plist"), nil, 0o644)
	_ = os.WriteFile(filepath.Join(dir, "note.txt"), nil, 0o644)
	got := systemStartup(dir, "launch-daemon", "d")
	if len(got) != 1 || got[0].Name != "com.x.job" || !got[0].ViewOnly {
		t.Fatal(got)
	}
}

func TestSetStartupRefusesOtherFolders(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	f := filepath.Join(t.TempDir(), "a.plist")
	_ = os.WriteFile(f, nil, 0o644)
	if SetStartupEnabled(f, true) == nil {
		t.Fatal("must refuse")
	}
	if _, err := os.Stat(f); err != nil {
		t.Fatal("file must stay")
	}
}
