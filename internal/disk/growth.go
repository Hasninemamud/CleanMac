package disk

import (
	"encoding/json"
	"os"
	"path/filepath"
	"time"

	"github.com/Hasninemamud/CleanMac/internal/fsutil"
)

// growthSnapshot is the last treemap seen for one folder.
type growthSnapshot struct {
	At    int64            `json:"at"`
	Sizes map[string]int64 `json:"sizes"`
}

func growthPath() string {
	return filepath.Join(fsutil.HomeDir(), "Library/Application Support/CleanMac/treemap-history.json")
}

// TrackGrowth fills Grew on each child from the previous scan of the same folder,
// then records this scan. A baseline is only replaced once it is a day old, so
// repeated scans still compare against an earlier state rather than a minute ago.
func TrackGrowth(node *TreeNode) {
	path := growthPath()
	hist := map[string]growthSnapshot{}
	if b, err := os.ReadFile(path); err == nil {
		_ = json.Unmarshal(b, &hist)
	}
	now := time.Now().Unix()
	applyGrowth(node, hist[node.Path])
	if prev, ok := hist[node.Path]; ok && now-prev.At < 86400 {
		return
	}
	cur := growthSnapshot{At: now, Sizes: map[string]int64{}}
	for _, c := range node.Children {
		cur.Sizes[c.Path] = c.ByteSize
	}
	hist[node.Path] = cur
	if b, err := json.Marshal(hist); err == nil {
		_ = os.MkdirAll(filepath.Dir(path), 0o755)
		_ = os.WriteFile(path, b, 0o644)
	}
}

func applyGrowth(node *TreeNode, prev growthSnapshot) {
	if prev.At == 0 {
		return
	}
	node.ComparedAt = prev.At
	for i := range node.Children {
		c := &node.Children[i]
		if old, ok := prev.Sizes[c.Path]; ok {
			c.Grew = c.ByteSize - old
		} else {
			c.Grew = c.ByteSize // new since the baseline
		}
	}
}
