package apps

import (
	"os"
	"path/filepath"
	"strings"

	"github.com/Hasninemamud/CleanMac/internal/fsutil"
	"github.com/Hasninemamud/CleanMac/internal/jsonout"
	"github.com/Hasninemamud/CleanMac/internal/whitelist"
)

// Leftovers lists the data of an app that has just been removed. It returns nothing
// while another copy with the same bundle id (or, without one, name) is installed,
// so an update, rename or move is never treated as an uninstall.
//
// Only exact name and bundle-id paths are offered, not the fuzzy matches Scan uses.
// Items marked "safe" match the bundle id or are under ~/Library; "review" ones are
// dot folders that a command line tool of the same name may own.
// shortcut: helper ids such as <bid>.helper are missed; add them if users report it.
func Leftovers(name, bundleID string) []jsonout.Item {
	items := []jsonout.Item{}
	bid := strings.ToLower(bundleID)
	if strings.HasPrefix(bid, "com.apple.") || strings.ContainsAny(name, "/") || strings.HasPrefix(name, ".") {
		return items
	}
	for _, a := range listInstalled() {
		if (bid != "" && strings.EqualFold(a.BundleID, bid)) || (bid == "" && strings.EqualFold(a.Name, name)) {
			return items
		}
	}
	// A shared folder name ("Google", "Caches") must not be matched by name.
	if skipNames[normalizeToken(name)] {
		name = ""
	}
	home := fsutil.HomeDir()
	paths := leftoverPatterns(home, installedApp{Name: name, BundleID: bundleID})
	if isReverseDNS(bundleID) {
		gc := filepath.Join(home, "Library/Group Containers")
		ents, _ := os.ReadDir(gc)
		for _, e := range ents {
			if n := strings.ToLower(e.Name()); n == bid || strings.HasSuffix(n, "."+bid) {
				paths = append(paths, filepath.Join(gc, e.Name()))
			}
		}
	}
	seen := []os.FileInfo{} // the disk ignores case, so two spellings can be one folder
next:
	for _, p := range paths {
		info, err := os.Lstat(p)
		if err != nil || info.Mode()&os.ModeSymlink != 0 || whitelist.Excludes(p) {
			continue
		}
		for _, s := range seen {
			if os.SameFile(s, info) {
				continue next
			}
		}
		seen = append(seen, info)
		item := makeLeftoverItem(p, filepath.Base(p), rootLabel(p, home), info.IsDir(), sizeLeftover(p))
		rel, _ := filepath.Rel(home, p)
		owned := isReverseDNS(bundleID) && strings.Contains(strings.ToLower(filepath.Base(p)), bid)
		if item.Safety != "blocked" {
			if owned || strings.HasPrefix(rel, "Library/") {
				item.Safety = "safe"
			} else {
				item.Safety = "review"
			}
		}
		items = append(items, item)
	}
	return items
}
