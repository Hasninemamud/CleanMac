package status

import (
	"encoding/json"
	"os/exec"
	"regexp"
	"sort"
	"strconv"
	"strings"
)

// SpeedResult is one networkQuality run (built into macOS 12+).
type SpeedResult struct {
	DownMbps       float64 `json:"downMbps"`
	UpMbps         float64 `json:"upMbps"`
	Responsiveness int     `json:"responsiveness"` // round-trips per minute (RPM)
	Interface      string  `json:"interface,omitempty"`
	Error          string  `json:"error,omitempty"`
}

// SpeedTest runs Apple's networkQuality for at most ~20s.
func SpeedTest() SpeedResult {
	out, err := exec.Command("networkQuality", "-c", "-M", "20").Output()
	if err != nil {
		return SpeedResult{Error: "networkQuality failed: " + err.Error()}
	}
	return parseSpeed(out)
}

func parseSpeed(b []byte) SpeedResult {
	var raw struct {
		DL    float64 `json:"dl_throughput"`
		UL    float64 `json:"ul_throughput"`
		RPM   any     `json:"responsiveness"`
		Iface string  `json:"interface_name"`
		Err   string  `json:"error_code"`
	}
	if err := json.Unmarshal(b, &raw); err != nil {
		return SpeedResult{Error: "unreadable networkQuality output"}
	}
	r := SpeedResult{DownMbps: raw.DL / 1e6, UpMbps: raw.UL / 1e6, Interface: raw.Iface, Error: raw.Err}
	switch v := raw.RPM.(type) {
	case float64:
		r.Responsiveness = int(v)
	case string:
		f, _ := strconv.ParseFloat(v, 64)
		r.Responsiveness = int(f)
	}
	return r
}

// AppTraffic is per-process network throughput over a ~1s window.
type AppTraffic struct {
	Name    string  `json:"name"`
	PID     int     `json:"pid"`
	DownKBs float64 `json:"downKBs"`
	UpKBs   float64 `json:"upKBs"`
}

// TrafficByApp samples nettop twice in delta mode; the second sample is bytes/sec.
func TrafficByApp() []AppTraffic {
	out, err := exec.Command("nettop", "-P", "-d", "-L", "2", "-s", "1", "-x", "-J", "bytes_in,bytes_out").Output()
	if err != nil {
		return []AppTraffic{}
	}
	rows := parseNettop(string(out))
	// nettop truncates names to 15 chars; take the full name from ps by pid.
	if ps, err := exec.Command("ps", "-axo", "pid=,comm=").Output(); err == nil {
		names := map[int]string{}
		for _, l := range strings.Split(string(ps), "\n") {
			f := strings.Fields(l)
			if len(f) < 2 {
				continue
			}
			if pid, err := strconv.Atoi(f[0]); err == nil {
				name, _ := processNamePath(strings.TrimSpace(strings.TrimPrefix(strings.TrimSpace(l), f[0])))
				names[pid] = name
			}
		}
		for i := range rows {
			if n := names[rows[i].PID]; n != "" {
				rows[i].Name = n
			}
		}
	}
	return rows
}

func parseNettop(s string) []AppTraffic {
	// Keep only the last sample block (each starts with the header line).
	if i := strings.LastIndex(s, ",bytes_in,bytes_out"); i >= 0 {
		s = s[i:]
	}
	rows := []AppTraffic{}
	for _, line := range strings.Split(s, "\n")[1:] {
		f := strings.Split(strings.TrimSpace(line), ",")
		if len(f) < 3 {
			continue
		}
		in, _ := strconv.ParseFloat(f[1], 64)
		outB, _ := strconv.ParseFloat(f[2], 64)
		if in == 0 && outB == 0 {
			continue
		}
		name, pid := f[0], 0
		if dot := strings.LastIndex(name, "."); dot > 0 {
			if p, err := strconv.Atoi(name[dot+1:]); err == nil {
				name, pid = name[:dot], p
			}
		}
		rows = append(rows, AppTraffic{Name: name, PID: pid, DownKBs: in / 1024, UpKBs: outB / 1024})
	}
	sort.Slice(rows, func(i, j int) bool {
		return rows[i].DownKBs+rows[i].UpKBs > rows[j].DownKBs+rows[j].UpKBs
	})
	return rows
}

// DeviceBattery is a connected accessory's charge level.
type DeviceBattery struct {
	Name    string `json:"name"`
	Percent int    `json:"percent"`
	Detail  string `json:"detail,omitempty"`
}

// DeviceBatteries reads Bluetooth accessories (system_profiler) and HID devices (ioreg).
// shortcut: paired iPhone/iPad levels need private frameworks, not covered; add if a public API appears.
func DeviceBatteries() []DeviceBattery {
	seen := map[string]bool{}
	var out []DeviceBattery
	if b, err := exec.Command("system_profiler", "SPBluetoothDataType", "-json").Output(); err == nil {
		for _, d := range parseBluetooth(b) {
			seen[d.Name] = true
			out = append(out, d)
		}
	}
	if b, err := exec.Command("ioreg", "-r", "-k", "BatteryPercent", "-l").Output(); err == nil {
		for _, d := range parseIORegBatteries(string(b)) {
			if !seen[d.Name] {
				seen[d.Name] = true
				out = append(out, d)
			}
		}
	}
	if out == nil {
		out = []DeviceBattery{}
	}
	return out
}

func parseBluetooth(b []byte) []DeviceBattery {
	var raw struct {
		SP []struct {
			Connected []map[string]map[string]any `json:"device_connected"`
		} `json:"SPBluetoothDataType"`
	}
	if json.Unmarshal(b, &raw) != nil {
		return nil
	}
	var out []DeviceBattery
	for _, sp := range raw.SP {
		for _, entry := range sp.Connected {
			for name, props := range entry {
				var parts []string
				best := -1
				for _, k := range []string{"device_batteryLevelMain", "device_batteryLevelLeft", "device_batteryLevelRight", "device_batteryLevelCase"} {
					v, ok := props[k].(string)
					if !ok {
						continue
					}
					n, err := strconv.Atoi(strings.TrimSuffix(v, "%"))
					if err != nil {
						continue
					}
					if best < 0 || n < best {
						best = n // report the weakest part as the headline
					}
					if k != "device_batteryLevelMain" {
						parts = append(parts, strings.TrimPrefix(k, "device_batteryLevel")+" "+v)
					}
				}
				if best >= 0 {
					out = append(out, DeviceBattery{Name: name, Percent: best, Detail: strings.Join(parts, " · ")})
				}
			}
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	return out
}

var (
	reProduct = regexp.MustCompile(`"Product" = "([^"]+)"`)
	rePercent = regexp.MustCompile(`"BatteryPercent" = (\d+)`)
)

func parseIORegBatteries(s string) []DeviceBattery {
	var out []DeviceBattery
	for _, chunk := range strings.Split(s, "+-o ") {
		p := reProduct.FindStringSubmatch(chunk)
		n := rePercent.FindStringSubmatch(chunk)
		if p == nil || n == nil {
			continue
		}
		pct, _ := strconv.Atoi(n[1])
		out = append(out, DeviceBattery{Name: p[1], Percent: pct})
	}
	return out
}

// knownProcesses explains common macOS daemons in plain language.
var knownProcesses = map[string]string{
	"kernel_task":                 "macOS kernel. Also throttles the CPU when the Mac is hot. Cannot be quit.",
	"WindowServer":                "Draws everything on screen. Quitting it logs you out.",
	"launchd":                     "Starts and supervises every other process. Cannot be quit.",
	"mds":                         "Spotlight indexing. Busy after big file changes; settles on its own.",
	"mds_stores":                  "Spotlight index storage. Busy after big file changes; settles on its own.",
	"mdworker_shared":             "Spotlight worker reading file contents for search.",
	"backupd":                     "Time Machine backup in progress.",
	"photoanalysisd":              "Photos face and scene analysis. Runs while the Mac is idle.",
	"photolibraryd":               "Photos library service.",
	"cloudd":                      "iCloud sync.",
	"bird":                        "iCloud Drive sync.",
	"fileproviderd":               "Syncs cloud folders (iCloud Drive, Dropbox, OneDrive).",
	"softwareupdated":             "Checks for and downloads macOS updates.",
	"coreaudiod":                  "System audio. Quitting it briefly cuts sound.",
	"bluetoothd":                  "Bluetooth connections.",
	"airportd":                    "Wi-Fi.",
	"mDNSResponder":               "DNS and Bonjour: resolves web addresses on your network.",
	"syspolicyd":                  "Gatekeeper: checks apps before they open.",
	"XprotectService":             "Built-in malware scanner.",
	"trustd":                      "Checks certificates for secure connections.",
	"Finder":                      "The Finder. Quitting relaunches it.",
	"Dock":                        "Dock, Mission Control and Launchpad. Quitting relaunches it.",
	"SystemUIServer":              "Menu bar items. Quitting relaunches it.",
	"corespotlightd":              "Spotlight indexing for app content.",
	"suggestd":                    "Siri suggestions, reads mail and messages locally.",
	"nsurlsessiond":               "Background downloads for apps and iCloud.",
	"distnoted":                   "Passes notifications between processes.",
	"logd":                        "System logging.",
	"powerd":                      "Power management and sleep.",
	"hidd":                        "Keyboard, mouse and trackpad input.",
	"sharingd":                    "AirDrop, Handoff and sharing.",
	"rapportd":                    "Talks to your other Apple devices nearby.",
	"symptomsd":                   "Network diagnostics.",
	"remindd":                     "Reminders sync.",
	"Spotlight":                   "Spotlight search window.",
	"Google Chrome Helper":        "A Chrome tab, extension or GPU process.",
	"node":                        "A Node.js program, often a dev server or an AI command-line tool.",
	"python3":                     "A Python script.",
	"Electron":                    "An Electron-based app.",
	"com.apple.WebKit.WebContent": "A Safari or app web page.",
}

// Explain returns a one-line plain-language description of a process.
func Explain(name, path string) string {
	if s, ok := knownProcesses[name]; ok {
		return s
	}
	for prefix, s := range knownProcesses {
		if strings.HasPrefix(name, prefix+" ") {
			return s
		}
	}
	switch {
	case strings.Contains(path, ".app"):
		app := path[:strings.Index(path, ".app")]
		if i := strings.LastIndex(app, "/"); i >= 0 {
			app = app[i+1:]
		}
		if strings.Contains(name, "Helper") {
			return "Helper process of " + app + "."
		}
		return "The " + app + " app."
	case strings.HasPrefix(path, "/System/") || strings.HasPrefix(path, "/usr/libexec/") || strings.HasPrefix(path, "/usr/sbin/"):
		return "macOS system process. Usually safe to leave running."
	case strings.HasPrefix(path, "/opt/homebrew/") || strings.HasPrefix(path, "/usr/local/"):
		return "Command-line tool installed with Homebrew or by you."
	}
	return ""
}
