package status

import "testing"

func TestParseSpeed(t *testing.T) {
	r := parseSpeed([]byte(`{"dl_throughput":250000000,"ul_throughput":40000000,"responsiveness":1234.5,"interface_name":"en0"}`))
	if r.DownMbps != 250 || r.UpMbps != 40 || r.Responsiveness != 1234 || r.Interface != "en0" {
		t.Fatalf("%+v", r)
	}
	if parseSpeed([]byte("nope")).Error == "" {
		t.Fatal("want error on bad JSON")
	}
}

func TestParseNettopKeepsLastSample(t *testing.T) {
	s := ",bytes_in,bytes_out,\napp.1,999999,999999,\n,bytes_in,bytes_out,\napp.1,2048,1024,\nidle.2,0,0,\nbig.3,10240,0,\n"
	rows := parseNettop(s)
	if len(rows) != 2 || rows[0].Name != "big" || rows[0].PID != 3 || rows[1].DownKBs != 2 || rows[1].UpKBs != 1 {
		t.Fatalf("%+v", rows)
	}
}

func TestParseBluetooth(t *testing.T) {
	b := []byte(`{"SPBluetoothDataType":[{"device_connected":[
		{"AirPods Pro":{"device_batteryLevelLeft":"80%","device_batteryLevelRight":"60%","device_batteryLevelCase":"90%"}},
		{"Magic Mouse":{"device_batteryLevelMain":"45%"}},
		{"Speaker":{}}]}]}`)
	got := parseBluetooth(b)
	if len(got) != 2 || got[0].Name != "AirPods Pro" || got[0].Percent != 60 || got[1].Percent != 45 {
		t.Fatalf("%+v", got)
	}
}

func TestParseIORegBatteries(t *testing.T) {
	s := `+-o AppleDeviceManagementHIDEventService
    "Product" = "Magic Keyboard"
    "BatteryPercent" = 72
+-o Other
    "Product" = "No battery"`
	got := parseIORegBatteries(s)
	if len(got) != 1 || got[0].Name != "Magic Keyboard" || got[0].Percent != 72 {
		t.Fatalf("%+v", got)
	}
}

func TestExplain(t *testing.T) {
	cases := map[[2]string]string{
		{"kernel_task", ""}:                                  "macOS kernel",
		{"Slack Helper", "/Applications/Slack.app"}:          "Helper process of Slack.",
		{"Slack", "/Applications/Slack.app"}:                 "The Slack app.",
		{"foo", "/usr/libexec/foo"}:                          "macOS system process",
		{"Google Chrome Helper (Renderer)", "/x/Chrome.app"}: "A Chrome tab",
	}
	for in, want := range cases {
		if got := Explain(in[0], in[1]); len(got) < len(want) || got[:len(want)] != want {
			t.Errorf("Explain%v = %q, want prefix %q", in, got, want)
		}
	}
}
