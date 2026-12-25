package disk

import "testing"

func TestApplyGrowth(t *testing.T) {
	n := TreeNode{Path: "/r", Children: []TreeNode{{Path: "/r/a", ByteSize: 150}, {Path: "/r/b", ByteSize: 30}}}
	applyGrowth(&n, growthSnapshot{})
	if n.ComparedAt != 0 || n.Children[0].Grew != 0 {
		t.Fatal("no baseline must leave growth empty")
	}
	applyGrowth(&n, growthSnapshot{At: 100, Sizes: map[string]int64{"/r/a": 100}})
	if n.ComparedAt != 100 || n.Children[0].Grew != 50 || n.Children[1].Grew != 30 {
		t.Fatalf("%+v", n)
	}
}
