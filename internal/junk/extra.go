package junk

import (
	"encoding/json"
	"os/exec"
	"path/filepath"
	"strings"

	"github.com/Hasninemamud/CleanMac/internal/fsutil"
	"github.com/Hasninemamud/CleanMac/internal/jsonout"
	"github.com/Hasninemamud/CleanMac/internal/whitelist"
)

// Unchecked folders whose contents may not come back. The app moves them to the
// Trash (Safety.trashOnly in Safety.swift mirrors these paths).
var extraRules = []Rule{
	{Category: "communication", RelativePath: "Library/Containers/com.apple.mail/Data/Library/Mail Downloads", Safety: "review", Explanation: "Copies of attachments opened in Mail. Moved to Trash."},
	{Category: "systemData", RelativePath: "Library/Application Support/com.apple.wallpaper/aerials/videos", Safety: "review", Explanation: "Downloaded wallpaper videos. Moved to Trash."},
}

// extraItems scans what is not a cache: extraRules and dead simulator devices.
func extraItems() []jsonout.Item {
	items := unavailableSimulators()
	for _, r := range extraRules {
		target := filepath.Join(fsutil.HomeDir(), r.RelativePath)
		if fsutil.Exists(target) && !whitelist.Excludes(target) {
			items = append(items, enumerateTopLevel(target, r, nil)...)
		}
	}
	return items
}

// unavailableSimulators lists simulator devices whose runtime is no longer installed.
func unavailableSimulators() []jsonout.Item {
	root := filepath.Join(fsutil.HomeDir(), "Library/Developer/CoreSimulator/Devices")
	// Checked first so Macs without Xcode never get an install prompt from xcrun.
	if !fsutil.Exists(root) {
		return nil
	}
	out, err := exec.Command("xcrun", "simctl", "list", "devices", "unavailable", "--json").Output()
	if err != nil {
		return nil
	}
	var items []jsonout.Item
	for udid, name := range parseUnavailable(out) {
		for _, it := range wholeItem(filepath.Join(root, udid), Rule{
			Category: "developer", Safety: "review", Name: "Unavailable simulator: " + name,
			Explanation: "Its iOS runtime is no longer installed. Moved to Trash.",
		}) {
			items = append(items, it)
		}
	}
	return items
}

// parseUnavailable returns udid → name from `simctl list devices --json`.
func parseUnavailable(data []byte) map[string]string {
	var list struct {
		Devices map[string][]struct {
			UDID, Name  string
			IsAvailable bool
		}
	}
	if json.Unmarshal(data, &list) != nil {
		return nil
	}
	out := map[string]string{}
	for _, devices := range list.Devices {
		for _, d := range devices {
			// The udid becomes a path component: an empty or odd one must not reach the parent folder.
			if !d.IsAvailable && len(d.UDID) == 36 && !strings.ContainsAny(d.UDID, "/.") {
				out[d.UDID] = d.Name
			}
		}
	}
	return out
}
