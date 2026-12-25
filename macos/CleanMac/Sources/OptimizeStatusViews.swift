import SwiftUI

/// Task groups on the Optimize screen, keyed by the ids in optimize.go.
private enum OptimizeGroup: String, CaseIterable, Identifiable {
    case speed = "Refresh", repair = "Repairs", history = "History and saved states", admin = "Needs admin"

    var id: String { rawValue }

    init(_ action: OptimizeAction) {
        if action.needsSudo { self = .admin; return }
        switch action.id {
        case "brokenplists", "brokenagents", "brokenlinks", "loginitems": self = .repair
        case "notifications", "quarantinedb", "savedstate": self = .history
        default: self = .speed
        }
    }

    var note: String {
        switch self {
        case .speed: return "Rebuild caches and restart parts of macOS that act up."
        case .repair: return "Find and fix leftovers of removed or damaged software."
        case .history: return "Erases records you cannot get back. Off unless you tick them."
        case .admin: return "Not run by CleanMac. Use Terminal if you need them."
        }
    }
}

struct OptimizeView: View {
    @Environment(AppState.self) private var state
    // Ticks are stored as exceptions, so new tasks follow their group's default.
    @State private var flipped = Set<String>()
    @State private var results: [OptimizeAction] = []
    @State private var showResults = false

    private func isOn(_ a: OptimizeAction) -> Bool {
        let group = OptimizeGroup(a)
        if group == .admin { return false }
        // Spotlight reindexing takes a long time, so it is opt-in too.
        let onByDefault = group != .history && a.id != "spotlight"
        return onByDefault != flipped.contains(a.id)
    }

    private var chosen: [String] { state.optimizeActions.filter(isOn).map(\.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Tune up your Mac")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(Theme.ink)
                Text("Tick what you want to run.")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Theme.muted)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(OptimizeGroup.allCases) { group in
                        let actions = state.optimizeActions.filter { OptimizeGroup($0) == group }
                        if !actions.isEmpty { card(group, actions) }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }

            HStack {
                if state.busy {
                    ProgressView().controlSize(.small)
                    Text("Working…").font(.system(size: 13)).foregroundColor(Theme.muted)
                } else if let error = state.errorMessage, !error.isEmpty {
                    Text(error).font(.system(size: 11)).foregroundColor(Theme.danger).lineLimit(2)
                }
                Spacer()
                Button(chosen.count == 1 ? "Run 1 task" : "Run \(chosen.count) tasks") {
                    Task { await run() }
                }
                .buttonStyle(PrimaryButtonStyle())
                // An empty id list would make the engine run everything.
                .disabled(chosen.isEmpty || state.busy)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .pageEnter()
        .task {
            if !state.busy {
                await state.scan(quiet: !state.optimizeActions.isEmpty, force: true)
            }
        }
        .sheet(isPresented: $showResults) {
            OptimizeResultsSheet(actions: results)
        }
    }

    private func card(_ group: OptimizeGroup, _ actions: [OptimizeAction]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(group.rawValue).font(.system(size: 14, weight: .bold)).foregroundColor(Theme.ink)
                Text(group.note).font(.system(size: 11, weight: .medium)).foregroundColor(Theme.muted)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            ForEach(actions) { a in
                Divider().background(Theme.line)
                Toggle(isOn: Binding(
                    get: { isOn(a) },
                    set: { _ in flipped.formSymmetricDifference([a.id]) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.title).font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.ink)
                        Text(a.explanation).font(.system(size: 11)).foregroundColor(Theme.muted)
                    }
                    .padding(.leading, 6)
                }
                .toggleStyle(.checkbox)
                .disabled(group == .admin || state.busy)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
            }
        }
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line, lineWidth: 1))
    }

    private func run() async {
        let ids = chosen
        guard !ids.isEmpty else { return }
        state.errorMessage = nil
        await state.runOptimize(ids: ids, dryRun: false)
        guard state.errorMessage == nil else { return }
        // The run returns only what ran: keep it for the sheet and reload the full list.
        results = state.optimizeActions.filter { ids.contains($0.id) }
        showResults = true
        await state.scan(force: true)
    }
}

struct OptimizeResultsSheet: View {
    let actions: [OptimizeAction]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Optimize results").font(.system(size: 16, weight: .bold)).foregroundColor(Theme.ink)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(SoftButtonStyle())
            }
            .padding(16)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(actions) { a in
                        HStack(alignment: .top, spacing: 10) {
                            Circle()
                                .fill(a.status == "ok" ? Theme.ok : (a.status == "skipped" ? Theme.warn : Theme.danger))
                                .frame(width: 8, height: 8)
                                .padding(.top, 5)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.title).font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.ink)
                                Text("\(a.status)\(a.detail.map { " — \($0)" } ?? "")")
                                    .font(.system(size: 11))
                                    .foregroundColor(Theme.muted)
                            }
                            Spacer()
                            if a.needsSudo {
                                Text("sudo").font(.system(size: 10, weight: .bold)).foregroundColor(Theme.warn)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .frame(width: 480, height: 420)
        .background(Theme.Panel.bg)
    }
}

// MARK: - Status (Overview dashboard)

/// Status accents: green health, amber heat.
enum Dash {
    static let blue = Color(red: 0.45, green: 0.72, blue: 0.78)
    static let purple = Color(red: 0.72, green: 0.62, blue: 0.42)
    static let pink = Color(red: 0.96, green: 0.55, blue: 0.28)
    static let amber = Color(red: 0.96, green: 0.62, blue: 0.22)
    static let teal = Color(red: 0.55, green: 0.78, blue: 0.55)
    static let green = Color(red: 0.72, green: 0.83, blue: 0.36)
}

struct StatusView: View {
    @Environment(AppState.self) private var state
    @State private var historyCPU: [Double] = []
    @State private var historyGPU: [Double] = []
    @State private var historyMem: [Double] = []
    @State private var historyDisk: [Double] = []
    @State private var historyNet: [Double] = []
    @State private var historyBatt: [Double] = []
    @State private var selectedPID: Int?
    @State private var live = true
    @State private var procSort: ProcSort = .cpu
    @State private var procSortAsc = false
    @State private var showNetwork = false
    @State private var devices: [DeviceBattery] = []

    private enum ProcSort: String { case name, mem, cpu, pid }

    private let cols = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)
    /// Fixed trailing widths so header + rows share one grid.
    private enum ProcCol {
        static let mem: CGFloat = 70
        static let cpu: CGFloat = 88
        static let pwr: CGFloat = 40
        static let pid: CGFloat = 56
        static let action: CGFloat = 24
    }

    var body: some View {
        Group {
            if let m = state.metrics {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        LazyVGrid(columns: cols, spacing: 12) {
                            healthCard(m)
                            statusMiniCard(
                                title: "CPU", tint: Dash.green, badge: "\(m.numCPU) cores",
                                primary: pct(m.cpuPercent ?? 0),
                                footer: "Load \(loadText(m)) · \(m.numCPU) cores",
                                history: historyCPU, chart: .bars
                            )
                            statusMiniCard(
                                title: "GPU", tint: Dash.amber, badge: shortChip(m),
                                primary: pct(m.gpuPercent ?? 0),
                                footer: "\(m.numCPU) GPU cores",
                                history: historyGPU, chart: .line
                            )
                            statusMiniCard(
                                title: "Memory", tint: Dash.amber,
                                badge: "Pressure \(Int(((m.memPressure ?? memRatio(m)) * 100).rounded()))%",
                                primary: pct(memRatio(m) * 100),
                                footer: "\(ByteFormat.string(Int64(m.memUsed))) · \(ByteFormat.string(Int64(m.swapUsed ?? 0))) swap",
                                history: historyMem, chart: .bar
                            )
                            batteryCard(m)
                            statusMiniCard(
                                title: "Disk", tint: Dash.blue,
                                badge: ByteFormat.disk(m.diskTotal),
                                primary: ByteFormat.disk(m.diskFree),
                                footer: diskIOFooter(m),
                                history: historyDisk, chart: .bar
                            )
                            statusMiniCard(
                                title: "Network", tint: Dash.teal, badge: "Wi-Fi",
                                primary: rate((m.netDownKBs ?? 0) + (m.netUpKBs ?? 0)),
                                footer: "↑ \(rate(m.netUpKBs ?? 0)) · ↓ \(rate(m.netDownKBs ?? 0))",
                                history: historyNet, chart: .line
                            )
                            .contentShape(Rectangle())
                            .onTapGesture { showNetwork = true }
                            .help("Click for per-app traffic and a speed test")
                            statusMiniCard(
                                title: "Thermal", tint: Dash.green,
                                badge: thermalBadge(m),
                                primary: m.thermal ?? "Normal",
                                secondary: "",
                                footer: thermalFooter(m),
                                history: [min((m.cpuPercent ?? 0) / 100, 1)], chart: .bar
                            )
                        }

                        if !devices.isEmpty { devicesPanel }

                        processTable(m)
                    }
                    .padding(.bottom, 8)
                }
            } else {
                EmptyState(title: "Status", systemImage: "gauge.with.dots.needle.33percent", message: "Refresh for a live snapshot.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pageEnter()
        .animation(Theme.Motion.meter, value: state.metrics?.timestamp)
        .onAppear { Task { await refresh() } }
        .sheet(isPresented: $showNetwork) { NetworkSheet() }
        .task {
            // system_profiler is slow; accessory batteries change slowly.
            while !Task.isCancelled && state.section == .status {
                if let r = try? await CLIExecutor.shared.runBackground(["net", "devices", "--json"], as: DeviceBatteryResponse.self) {
                    devices = r.items
                }
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
        .task(id: live) {
            guard live else { return }
            while !Task.isCancelled && live && state.section == .status {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                await refresh()
            }
        }
        .onChange(of: state.section) { _, section in
            if section == .status { Task { await refresh() } }
        }
        .onChange(of: state.metrics?.timestamp) { _, _ in
            withAnimation(Theme.Motion.meter) { pushHistory() }
        }
    }

    // MARK: Cards

    private func healthCard(_ m: StatusSnapshot) -> some View {
        let score = m.healthScore ?? 100
        let label = m.healthLabel ?? "Excellent"
        let tint = score >= 80 ? Dash.green : Dash.amber
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 10, weight: .bold))
                Text("Health")
                    .font(.system(size: 11, weight: .bold))
            }
            .foregroundColor(tint)

            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(score)")
                        .font(Theme.Typeface.hero(32))
                        .foregroundColor(Theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(label)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(tint)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                    Text(score >= 80 ? "All checks passed" : "Needs attention")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Theme.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                GlobeView(style: .ember, size: 60)
            }
            .frame(maxHeight: .infinity, alignment: .center)

            Text(healthMeta(m))
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(Theme.muted)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 158, maxHeight: 158, alignment: .topLeading)
        .clipped()
        .glassPanel(for: .status, radius: Theme.Radius.md)
    }

    private func batteryCard(_ m: StatusSnapshot) -> some View {
        let pctVal = Double(m.batteryPct ?? 0) / 100
        let desktop = m.batteryState == "Desktop"
            || ((m.batteryPct ?? 0) == 0 && (m.batteryState == "Unknown" || m.batteryState == nil))
        let ring = desktop ? 1.0 : pctVal
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "battery.100.bolt")
                        .font(.system(size: 10, weight: .bold))
                    Text("Battery")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundColor(Dash.green)
                Spacer()
                Text(desktop ? "AC" : (m.batteryState ?? "—"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Theme.muted)
                    .lineLimit(1)
            }

            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    if desktop {
                        Text("AC Power")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundColor(Theme.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text("Desktop · no battery")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Theme.muted)
                            .lineLimit(1)
                    } else {
                        Text("\(m.batteryPct ?? 0)%")
                            .font(Theme.Typeface.hero(28))
                            .foregroundColor(Theme.ink)
                            .lineLimit(1)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text(battDetail(m))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Theme.muted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                ZStack {
                    Circle().stroke(Theme.Feature.surface2(for: .status), lineWidth: 6).frame(width: 52, height: 52)
                    Circle()
                        .trim(from: 0, to: ring)
                        .stroke(Dash.green, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 52, height: 52)
                        .animation(Theme.Motion.meter, value: ring)
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(Theme.ink)
                }
            }
            .frame(maxHeight: .infinity, alignment: .center)

            Text(topDrainLine(m))
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(Theme.muted)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 158, maxHeight: 158, alignment: .topLeading)
        .clipped()
        .glassPanel(for: .status, radius: Theme.Radius.md)
    }

    private enum MiniChart { case bars, line, bar }

    private func statusMiniCard(
        title: String,
        tint: Color,
        badge: String,
        primary: String,
        secondary: String? = nil,
        footer: String,
        history: [Double],
        chart: MiniChart
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(tint)
                Spacer(minLength: 4)
                Text(badge)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Theme.muted)
                    .lineLimit(1)
            }

            if let secondary {
                VStack(alignment: .leading, spacing: 2) {
                    Text(primary)
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundColor(Theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .contentTransition(.numericText())
                    Text(secondary)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundColor(tint)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                }
                .frame(minHeight: 44, alignment: .topLeading)
            } else {
                Text(primary)
                    .font(Theme.Typeface.hero(26))
                    .foregroundColor(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
                    .frame(minHeight: 44, alignment: .topLeading)
            }

            Group {
                switch chart {
                case .bars:
                    BarChart(values: history, color: tint)
                case .line:
                    Sparkline(values: history, color: tint, lineWidth: 1.8)
                case .bar:
                    GeometryReader { geo in
                        let p = min(max(history.last ?? 0, 0), 1)
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.Feature.surface2(for: .status))
                            Capsule()
                                .fill(LinearGradient(colors: [tint.opacity(0.7), tint], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(6, geo.size.width * p))
                                .animation(Theme.Motion.meter, value: p)
                        }
                    }
                }
            }
            .frame(height: chart == .bar ? 8 : 32)
            .clipped()

            Text(footer)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(Theme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .truncationMode(.middle)
                .contentTransition(.opacity)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 158, maxHeight: 158, alignment: .topLeading)
        .clipped()
        .glassPanel(for: .status, radius: Theme.Radius.md)
        .listAppear(index: title.hashValue & 7)
    }

    private func processTable(_ m: StatusSnapshot) -> some View {
        let procs = sortedProcs(m.processes ?? [])
        let maxCPU = max(procs.map(\.cpu).max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 0) {
            processRow(
                name: "NAME (\(procs.count))",
                mem: "MEM",
                cpu: "% CPU",
                pwr: "PWR",
                pid: "PID",
                isHeader: true,
                onHeader: { col in toggleSort(col) }
            )
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.line).frame(height: 1)
            }

            ForEach(Array(procs.enumerated()), id: \.element.id) { idx, p in
                processRow(
                    name: p.name,
                    mem: String(format: "%.0f MB", p.memMB),
                    cpu: String(format: "%.0f", p.cpu),
                    pwr: String(format: "%.0f", min(p.cpu * 0.8, 99)),
                    pid: "\(p.pid)",
                    isHeader: false,
                    cpuBar: min(p.cpu / maxCPU, 1),
                    hot: p.cpu > 40,
                    selected: selectedPID == p.pid,
                    pinned: state.pinnedProcessNames.contains(p.name),
                    onQuit: { state.quitProcess(pid: p.pid) },
                    onForceQuit: { state.forceQuitProcess(pid: p.pid) },
                    onPin: { state.togglePinProcess(name: p.name) },
                    onCopy: { state.copyProcessPath(p.path) },
                    explanation: processExplanation(p)
                )
                .padding(.vertical, 8)
                .background(selectedPID == p.pid
                            ? Theme.Feature.status.opacity(0.16)
                            : (idx % 2 == 0 ? Color.clear : Theme.Feature.surface2(for: .status).opacity(0.45)))
                .contentShape(Rectangle())
                .onTapGesture { selectedPID = p.pid }
                .help(processExplanation(p))
                .contextMenu {
                    Button(state.pinnedProcessNames.contains(p.name) ? "Unpin" : "Pin") {
                        state.togglePinProcess(name: p.name)
                    }
                    Button("Copy executable path") { state.copyProcessPath(p.path) }
                    Divider()
                    Button("Quit", role: .destructive) { state.quitProcess(pid: p.pid) }
                    Button("Force Quit", role: .destructive) { state.forceQuitProcess(pid: p.pid) }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .glassPanel(for: .status, radius: Theme.Radius.md)
        .overlay(alignment: .bottomLeading) {
            if let sel = procs.first(where: { $0.pid == selectedPID }), let e = sel.explain, !e.isEmpty {
                Label("\(sel.name): \(e)", systemImage: "info.circle")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Theme.ink)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Theme.Feature.surface2(for: .status))
                    .clipShape(Capsule())
                    .padding(10)
            }
        }
    }

    private var devicesPanel: some View {
        HStack(spacing: 18) {
            Label("DEVICES", systemImage: "airpods")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(Dash.green)
            ForEach(devices) { d in
                HStack(spacing: 6) {
                    Text(d.name).font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.ink)
                    Text("\(d.percent)%")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(d.percent <= 20 ? Dash.amber : Theme.muted)
                        .monospacedDigit()
                }
                .help(d.detail ?? d.name)
            }
            Spacer()
        }
        .padding(14)
        .glassPanel(for: .status, radius: Theme.Radius.md)
    }

    private func sortedProcs(_ raw: [ProcessRow]) -> [ProcessRow] {
        var list = raw
        list.sort { a, b in
            let ap = state.pinnedProcessNames.contains(a.name)
            let bp = state.pinnedProcessNames.contains(b.name)
            if ap != bp { return ap && !bp }
            let cmp: Bool
            switch procSort {
            case .name: cmp = a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            case .mem: cmp = a.memMB < b.memMB
            case .cpu: cmp = a.cpu < b.cpu
            case .pid: cmp = a.pid < b.pid
            }
            return procSortAsc ? cmp : !cmp
        }
        return Array(list.prefix(16))
    }

    private func toggleSort(_ col: ProcSort) {
        if procSort == col {
            procSortAsc.toggle()
        } else {
            procSort = col
            procSortAsc = col == .name
        }
    }

    private func processExplanation(_ p: ProcessRow) -> String {
        var parts = ["\(p.name) · PID \(p.pid)"]
        if let e = p.explain, !e.isEmpty { parts.append(e) }
        parts.append(String(format: "%.1f%% CPU · %.0f MB", p.cpu, p.memMB))
        if let path = p.path, !path.isEmpty { parts.append(path) }
        if state.pinnedProcessNames.contains(p.name) { parts.append("Pinned") }
        return parts.joined(separator: "\n")
    }

    private func processRow(
        name: String,
        mem: String,
        cpu: String,
        pwr: String,
        pid: String,
        isHeader: Bool,
        cpuBar: Double = 0,
        hot: Bool = false,
        selected: Bool = false,
        pinned: Bool = false,
        onQuit: (() -> Void)? = nil,
        onForceQuit: (() -> Void)? = nil,
        onPin: (() -> Void)? = nil,
        onCopy: (() -> Void)? = nil,
        explanation: String = "",
        onHeader: ((ProcSort) -> Void)? = nil
    ) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(selected ? Dash.amber : Color.clear)
                    .frame(width: 3, height: 16)
                if isHeader {
                    Color.clear.frame(width: 14, height: 14)
                } else {
                    Image(systemName: pinned ? "pin.fill" : "app.fill")
                        .font(.system(size: 10))
                        .foregroundColor(pinned ? Dash.amber : Theme.muted)
                        .frame(width: 14, height: 14)
                }
                Group {
                    if isHeader {
                        Button(name) { onHeader?(.name) }
                            .buttonStyle(.plain)
                    } else {
                        Text(name)
                    }
                }
                .font(isHeader ? .system(size: 10, weight: .bold) : .system(size: 12, weight: .semibold))
                .foregroundColor(isHeader ? Theme.muted : Theme.ink)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Group {
                if isHeader {
                    Button(mem) { onHeader?(.mem) }.buttonStyle(.plain)
                } else {
                    Text(mem)
                }
            }
            .font(.system(size: isHeader ? 10 : 11, weight: isHeader ? .bold : .medium, design: .rounded))
            .foregroundColor(Theme.muted)
            .monospacedDigit()
            .lineLimit(1)
            .frame(width: ProcCol.mem, alignment: .trailing)

            Group {
                if isHeader {
                    Button(cpu) { onHeader?(.cpu) }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                } else {
                    HStack(spacing: 6) {
                        Text(cpu)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundColor(Theme.muted)
                            .monospacedDigit()
                            .frame(width: 28, alignment: .trailing)
                        Capsule()
                            .fill(Theme.Feature.surface2(for: .status))
                            .frame(width: 44, height: 5)
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(hot ? Dash.amber : Theme.muted.opacity(0.45))
                                    .frame(width: max(2, 44 * cpuBar), height: 5)
                                    .animation(Theme.Motion.meter, value: cpuBar)
                            }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .frame(width: ProcCol.cpu, alignment: .trailing)

            Text(pwr)
                .font(.system(size: isHeader ? 10 : 11, weight: isHeader ? .bold : .medium, design: .rounded))
                .foregroundColor(hot ? Dash.amber : Theme.muted)
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: ProcCol.pwr, alignment: .trailing)

            Group {
                if isHeader {
                    Button(pid) { onHeader?(.pid) }.buttonStyle(.plain)
                } else {
                    Text(pid)
                }
            }
            .font(.system(size: isHeader ? 10 : 11, weight: isHeader ? .bold : .medium, design: .rounded))
            .foregroundColor(Theme.muted)
            .monospacedDigit()
            .lineLimit(1)
            .frame(width: ProcCol.pid, alignment: .trailing)

            Group {
                if isHeader {
                    Color.clear.frame(width: ProcCol.action, height: 18)
                } else {
                    Menu {
                        Button(pinned ? "Unpin" : "Pin") { onPin?() }
                        Button("Copy path") { onCopy?() }
                        Divider()
                        Button("Quit", role: .destructive) { onQuit?() }
                        Button("Force Quit", role: .destructive) { onForceQuit?() }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(Theme.muted)
                            .frame(width: ProcCol.action, height: 18)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: ProcCol.action, height: 18)
                    .clipped()
                }
            }
            .frame(width: ProcCol.action, alignment: .center)
            .padding(.leading, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Helpers

    private func refresh() async {
        // Always re-run status JSON (CPU top / GPU ioreg / AM mem / ImportantUsage disk).
        await state.scan(quiet: true)
        withAnimation(Theme.Motion.meter) { pushHistory() }
    }

    private func pushHistory() {
        guard let m = state.metrics else { return }
        func grow(_ hist: inout [Double], _ v: Double) {
            let clamped = min(max(v, 0), 1)
            if hist.isEmpty { hist = Array(repeating: clamped, count: 8) }
            hist.append(clamped)
            trim(&hist)
        }
        grow(&historyCPU, (m.cpuPercent ?? 0) / 100)
        grow(&historyGPU, (m.gpuPercent ?? 0) / 100)
        grow(&historyMem, memRatio(m))
        grow(&historyDisk, diskRatio(m))
        grow(&historyNet, ((m.netDownKBs ?? 0) + (m.netUpKBs ?? 0)) / 800)
        grow(&historyBatt, Double(m.batteryPct ?? 0) / 100)
    }

    private func trim(_ a: inout [Double]) {
        if a.count > 28 { a.removeFirst(a.count - 28) }
    }

    private func effectiveMem(_ m: StatusSnapshot) -> UInt64 {
        m.memTotal > 0 ? m.memTotal : ProcessInfo.processInfo.physicalMemory
    }

    private func memRatio(_ m: StatusSnapshot) -> Double {
        let t = Double(effectiveMem(m))
        guard t > 0 else { return 0 }
        return min(Double(m.memUsed) / t, 1)
    }

    private func diskRatio(_ m: StatusSnapshot) -> Double {
        guard m.diskTotal > 0 else { return 0 }
        return min(Double(m.diskUsed) / Double(m.diskTotal), 1)
    }

    private func diskIOFooter(_ m: StatusSnapshot) -> String {
        let usedPct = Int((diskRatio(m) * 100).rounded())
        return "\(ByteFormat.disk(m.diskUsed)) used · \(usedPct)%"
    }

    private func thermalBadge(_ m: StatusSnapshot) -> String {
        if let rpm = m.fanRpm, rpm > 0 { return "\(rpm) RPM" }
        return m.thermal ?? "Normal"
    }

    private func thermalFooter(_ m: StatusSnapshot) -> String {
        if let rpm = m.fanRpm, rpm > 0 {
            return "\(shortChip(m)) · \(m.thermal ?? "Normal") · fan \(rpm) RPM"
        }
        return "\(shortChip(m)) · \(m.thermal ?? "Normal")"
    }

    private func pct(_ v: Double) -> String { "\(Int(v.rounded()))%" }
    private func rate(_ kbs: Double) -> String {
        if kbs >= 1024 { return String(format: "%.1f MB/s", kbs / 1024) }
        if kbs >= 1 { return String(format: "%.0f KB/s", kbs) }
        return "0 KB/s"
    }
    private func loadText(_ m: StatusSnapshot) -> String {
        guard let a = m.loadAvg, a.count >= 1 else { return "—" }
        return String(format: "%.1f", a[0])
    }
    private func shortChip(_ m: StatusSnapshot) -> String {
        let c = m.chip ?? ""
        if c.localizedCaseInsensitiveContains("M4") { return "M4" }
        if c.localizedCaseInsensitiveContains("M3") { return "M3" }
        if c.localizedCaseInsensitiveContains("M2") { return "M2" }
        if c.localizedCaseInsensitiveContains("M1") { return "M1" }
        return c.split(separator: " ").first.map(String.init) ?? "Mac"
    }
    private func healthMeta(_ m: StatusSnapshot) -> String {
        let gb = Int(Double(effectiveMem(m)) / 1_073_741_824)
        var parts = [shortChip(m)]
        if gb > 0 { parts.append("\(gb) GB") }
        parts.append(uptimeLine(m))
        return parts.joined(separator: " · ")
    }
    private func topDrainLine(_ m: StatusSnapshot) -> String {
        guard let top = (m.processes ?? []).first else { return "No process data" }
        return "Top drain \(top.name) · \(String(format: "%.1f", top.cpu))"
    }
    private func uptimeLine(_ m: StatusSnapshot) -> String {
        guard let sec = m.uptimeSec, sec > 0 else { return "up —" }
        let days = sec / 86_400
        let hours = (sec % 86_400) / 3600
        if days > 0 { return "up \(days)d \(hours)h" }
        let mins = (sec % 3600) / 60
        if hours > 0 { return "up \(hours)h \(mins)m" }
        return "up \(mins)m"
    }
    private func battDetail(_ m: StatusSnapshot) -> String {
        var parts: [String] = []
        if let c = m.batteryCycles, c > 0 { parts.append("\(c) cyc") }
        if let w = m.batteryWatts, w > 0 { parts.append(String(format: "%.0fW", w)) }
        if let s = m.batteryState, !s.isEmpty { parts.append(s) }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }
}

// MARK: - Charts

struct BarChart: View {
    let values: [Double]
    let color: Color

    private var samples: [Double] {
        let raw = values.map { min(max($0, 0), 1) }
        if raw.isEmpty { return Array(repeating: 0.05, count: 8) }
        // Cap count so bars stay readable in narrow cards.
        return Array(raw.suffix(16))
    }

    var body: some View {
        GeometryReader { geo in
            let vals = samples
            let n = vals.count
            let gap: CGFloat = 1.5
            let w = max(3, (geo.size.width - gap * CGFloat(n - 1)) / CGFloat(n))
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(Array(vals.enumerated()), id: \.offset) { _, v in
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(color.opacity(0.35 + 0.55 * v))
                        .frame(width: w, height: max(2, geo.size.height * CGFloat(v)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
            .clipped()
        }
        .accessibilityHidden(true)
    }
}

struct DonutChart: View {
    let slices: [(Double, Color)]
    let center: String

    var body: some View {
        ZStack {
            ForEach(Array(sliceAngles().enumerated()), id: \.offset) { _, item in
                Circle()
                    .trim(from: item.start, to: item.end)
                    .stroke(item.color, style: StrokeStyle(lineWidth: 14, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
            Text(center)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundColor(Theme.ink)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.7)
        }
    }

    private func sliceAngles() -> [(start: CGFloat, end: CGFloat, color: Color)] {
        let total = max(slices.reduce(0) { $0 + $1.0 }, 0.001)
        var start: CGFloat = 0
        var out: [(CGFloat, CGFloat, Color)] = []
        for s in slices {
            let frac = CGFloat(s.0 / total)
            out.append((start, start + frac, s.1))
            start += frac
        }
        return out.map { (start: $0.0, end: $0.1, color: $0.2) }
    }
}

struct CapsuleBar: View {
    let progress: Double
    let color: Color
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.line)
                Capsule()
                    .fill(color)
                    .frame(width: max(4, geo.size.width * min(max(progress, 0), 1)))
            }
        }
    }
}

struct DualDiskBar: View {
    let used: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.line)
                Capsule()
                    .fill(Dash.blue)
                    .frame(width: max(4, geo.size.width * min(max(used, 0), 1)))
            }
        }
    }
}

struct SegmentBar: View {
    let progress: Double
    let color: Color
    private let segments = 24
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<segments, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Double(i) / Double(segments) < progress ? color : Theme.line)
            }
        }
    }
}

/// Per-app network traffic (nettop) and an Apple networkQuality speed test.
struct NetworkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var apps: [AppTraffic] = []
    @State private var speed: SpeedResult?
    @State private var testing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Network").font(.system(size: 20, weight: .bold)).foregroundColor(Theme.ink)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }

            HStack(spacing: 16) {
                speedStat("Download", speed.map { String(format: "%.0f Mbps", $0.downMbps) })
                speedStat("Upload", speed.map { String(format: "%.0f Mbps", $0.upMbps) })
                speedStat("Responsiveness", speed.map { "\($0.responsiveness) RPM" })
                Spacer()
                Button(testing ? "Testing…" : "Run speed test") {
                    Task {
                        testing = true
                        speed = try? await CLIExecutor.shared.runBackground(["net", "speedtest", "--json"], as: SpeedResult.self)
                        testing = false
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(testing)
            }
            if let err = speed?.error, !err.isEmpty {
                Text(err).font(.system(size: 11)).foregroundColor(Dash.amber)
            }

            Text("TRAFFIC BY APP").font(.system(size: 11, weight: .bold)).foregroundColor(Theme.muted)
            ScrollView {
                LazyVStack(spacing: 6) {
                    if apps.isEmpty {
                        Text("No network activity right now").foregroundColor(Theme.muted).padding(.top, 20)
                    }
                    ForEach(apps) { a in
                        HStack {
                            Text(a.name).font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.ink).lineLimit(1)
                            Spacer()
                            Text("↓ \(Self.rate(a.downKBs))   ↑ \(Self.rate(a.upKBs))")
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundColor(Theme.muted)
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 460, height: 440)
        .task {
            while !Task.isCancelled {
                if let r = try? await CLIExecutor.shared.runBackground(["net", "apps", "--json"], as: AppTrafficResponse.self) {
                    apps = r.items
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func speedStat(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased()).font(.system(size: 10, weight: .bold)).foregroundColor(Theme.muted)
            Text(value ?? "—").font(.system(size: 16, weight: .bold, design: .rounded)).foregroundColor(Theme.ink)
        }
    }

    static func rate(_ kbs: Double) -> String {
        kbs >= 1024 ? String(format: "%.1f MB/s", kbs / 1024) : String(format: "%.0f KB/s", kbs)
    }
}
