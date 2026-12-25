package apps

import (
	"os"
	"path/filepath"
	"testing"
)

func TestLeftovers(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	for _, rel := range []string{
		"Library/Caches/com.example.zzgone",
		"Library/Application Support/Zzgone",
		".config/Zzgone",
		"Library/Application Support/Zzgonemore", // another app: must not appear
	} {
		p := filepath.Join(home, rel)
		if err := os.MkdirAll(p, 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(p, "f"), []byte("data"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	got := map[string]string{}
	for _, it := range Leftovers("Zzgone", "com.example.zzgone") {
		rel, _ := filepath.Rel(home, it.Path)
		got[rel] = it.Safety
	}
	want := map[string]string{
		"Library/Caches/com.example.zzgone":  "safe",
		"Library/Application Support/Zzgone": "safe",
		".config/Zzgone":                     "review",
	}
	if len(got) != len(want) {
		t.Fatalf("got %v", got)
	}
	for k, v := range want {
		if got[k] != v {
			t.Errorf("%s: got %q want %q", k, got[k], v)
		}
	}
	if n := len(Leftovers("Safari", "com.apple.Safari")); n != 0 {
		t.Errorf("apple app offered %d items", n)
	}
}
