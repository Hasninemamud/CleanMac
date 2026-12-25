package junk

import "testing"

func TestAppCacheName(t *testing.T) {
	cases := map[string]string{
		"Library/Containers/com.x.App/Data/Library/Caches":              "com.x.App cache",
		"Library/Application Support/Notion/Code Cache":                 "Notion code cache",
		"Library/Application Support/Slack/Service Worker/CacheStorage": "Slack service worker cachestorage",
		".cache/uv": ".cache/uv",
	}
	for in, want := range cases {
		if got := appCacheName(in); got != want {
			t.Errorf("appCacheName(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestAppCacheRulesSkipExisting(t *testing.T) {
	seen := map[string]bool{}
	for _, r := range Rules() {
		if seen[r.RelativePath] {
			t.Fatalf("duplicate rule %s", r.RelativePath)
		}
		seen[r.RelativePath] = true
	}
}
