package junk

import "testing"

func TestParseUnavailable(t *testing.T) {
	got := parseUnavailable([]byte(`{"devices":{"r":[
		{"udid":"11111111-2222-3333-4444-555555555555","name":"Old","isAvailable":false},
		{"udid":"66666666-2222-3333-4444-555555555555","name":"Live","isAvailable":true},
		{"udid":"","name":"Empty","isAvailable":false},
		{"udid":"../../../../../../../../../../../../","name":"Bad","isAvailable":false}]}}`))
	if len(got) != 1 || got["11111111-2222-3333-4444-555555555555"] != "Old" {
		t.Fatal(got)
	}
}

func TestExtraRulesNeverPreselected(t *testing.T) {
	for _, r := range extraRules {
		if r.Safety != "review" {
			t.Fatal(r.RelativePath)
		}
	}
}
