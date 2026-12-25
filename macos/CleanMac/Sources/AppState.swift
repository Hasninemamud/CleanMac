import Foundation
import AppKit
import Darwin
import IOKit.pwr_mgt

@Observable
@MainActor
final class AppState {
    var section: NavSection = .clean
    var cleanSegment: CleanSegment = .junk
    var cleanPhase: CleanPhase = .hero
    var analyzeSegment: AnalyzeSegment = .map
    var analyzeSelectedPath: String?
    var softwareSegment: SoftwareSegment = .uninstall
    var appsSort: AppsSort = .lastUsed
    var appsSortReversed = false
    // Changing a filter drops the selection, so a hidden file can never be trashed.
    var largeKind: FileKind = .all { didSet { selected.removeAll() } }
    var largeOldOnly = false { didSet { selected.removeAll() } }

    var filteredLarge: [ScanItem] {
        let yearAgo = (Date().timeIntervalSince1970 - 365 * 86_400) * 1000
        return large.filter {
            (largeKind == .all || FileKind(name: $0.name) == largeKind)
                && (!largeOldOnly || ($0.modifiedAt ?? .infinity) < yearAgo)
        }
    }
    var appsQuery = ""
    var alsoRemoveData = false // data is offered in the leftover pop-up instead
    var ignoredUpdateIDs: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "ignoredUpdateIDs") ?? [])
    var showAICleanup: Bool = UserDefaults.standard.object(forKey: "showAICleanup") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showAICleanup, forKey: "showAICleanup") }
    }
    /// Cream (false) / chocolate (true) — drives Theme.useDark + system appearance.
    var appearanceDark: Bool = UserDefaults.standard.object(forKey: "appearanceDark") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(appearanceDark, forKey: "appearanceDark")
            Theme.useDark = appearanceDark
            NSApp.appearance = NSAppearance(named: appearanceDark ? .darkAqua : .aqua)
            appearanceTick &+= 1
        }
    }
    var appearanceTick: Int = 0
    var aiHasData = false
    var aiItems: [ScanItem] = []
    var showAIReview = false
    var pinnedProcessNames: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "pinnedProcessNames") ?? [])
    var statusLine = "Ready"
    var busy = false
    var errorMessage: String?
    var selected = Set<String>()
    var confirmTrash = false
    var showSettings = false
    var keepAwake = false
    var showCleanScreen = false
    var showFullDiskAccessGuide = false
    private var assertID: IOPMAssertionID = 0

    var junk: [ScanItem] = []
    var installers: [ScanItem] = []
    var purgeItems: [ScanItem] = []
    var apps: [ScanItem] = []
    var orphans: [ScanItem] = []
    var overview: OverviewResponse?
    var large: [ScanItem] = []
    var dupes: [DupeGroup] = []
    var treemap: TreeNode?
    var treemapPath: String = NSHomeDirectory()
    var optimizeActions: [OptimizeAction] = []
    var metrics: StatusSnapshot?
    var updates: [UpdateItem] = []
    var startupItems: [StartupItem] = []
    var whitelist: [String] = []
    var doctorChecks: [DoctorCheck] = []
    var history: [HistoryEntry] = []

    /// Sidebar order: Clean → Apps → Optimize → Analyze → Status.
    enum NavSection: String, CaseIterable, Identifiable {
        case clean = "Clean"
        case software = "Software"
        case optimize = "Optimize"
        case analyze = "Analyze"
        case status = "Status"
        var id: String { rawValue }

        var navLabel: String {
            switch self {
            case .software: return "Apps"
            default: return rawValue
            }
        }
    }

    enum CleanPhase: String {
        case hero
        case review
    }

    enum CleanSegment: String, CaseIterable, Identifiable {
        case junk = "Junk"
        case installers = "Installers"
        case purge = "Purge"
        var id: String { rawValue }
    }

    /// All Clean-tab scan results (junk + installers + purge).
    var cleanItems: [ScanItem] {
        junk + installers + purgeItems
    }

    var cleanTotalBytes: Int64 {
        cleanItems.reduce(0) { $0 + $1.byteSize }
    }

    var cleanCategories: [CleanCategory] {
        var order: [String] = []
        var buckets: [String: [ScanItem]] = [:]
        for item in cleanItems {
            let trimmed = item.category?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let key = trimmed.isEmpty ? Self.fallbackCategory(for: item) : trimmed
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(item)
        }
        return order.compactMap { name -> CleanCategory? in
            guard let items = buckets[name] else { return nil }
            return CleanCategory(name: name, items: items.sorted { $0.byteSize > $1.byteSize })
        }
        .sorted { a, b in
            let at = a.name.localizedCaseInsensitiveCompare("Trash") == .orderedSame
            let bt = b.name.localizedCaseInsensitiveCompare("Trash") == .orderedSame
            if at != bt { return !at }
            return a.byteSize > b.byteSize
        }
    }

    private static func fallbackCategory(for item: ScanItem) -> String {
        if item.path.localizedCaseInsensitiveContains("Caches") { return "App Caches" }
        if item.path.localizedCaseInsensitiveContains("/Logs") { return "Logs" }
        if item.path.hasSuffix(".dmg") || item.path.hasSuffix(".pkg") { return "Installers" }
        if item.path.localizedCaseInsensitiveContains(".Trash") { return "Trash" }
        return "Other"
    }

    enum AnalyzeSegment: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case map = "Map"
        case large = "Large"
        case dupes = "Dupes"
        var id: String { rawValue }
    }

    enum SoftwareSegment: String, CaseIterable, Identifiable {
        case uninstall = "Uninstall"
        case updates = "Updates"
        case startup = "Startup"
        case caches = "Caches"
        case leftovers = "Leftovers"
        case orphans = "Orphans"
        var id: String { rawValue }
    }

    /// Primary Software tabs: Updates, Startup, Uninstall, then hygiene.
    static let appsPrimarySegments: [SoftwareSegment] = [
        .uninstall, .updates, .startup, .caches, .leftovers, .orphans,
    ]

    enum AppsSort: String, CaseIterable, Identifiable {
        case name = "Name"
        case appSize = "App size"
        case lastUsed = "Last Used"
        case installed = "Installed"
        var id: String { rawValue }
    }

    var appLeftoverItems: [ScanItem] {
        apps.flatMap { $0.leftovers ?? [] }
    }

    var appCacheItems: [ScanItem] {
        let linked = appLeftoverItems.filter(\.isCacheLeftover)
        let orphanCaches = orphans.filter(\.isCacheLeftover)
        return (linked + orphanCaches).sorted { $0.byteSize > $1.byteSize }
    }

    var currentItems: [ScanItem] {
        switch section {
        case .clean:
            return cleanItems
        case .software:
            switch softwareSegment {
            case .caches: return appCacheItems
            case .leftovers: return appLeftoverItems.sorted { $0.byteSize > $1.byteSize }
            case .orphans: return orphans
            case .uninstall: return apps.sorted { ($0.leftoverBytes ?? 0) > ($1.leftoverBytes ?? 0) }
            case .updates, .startup: return []
            }
        case .analyze:
            switch analyzeSegment {
            case .overview, .map: return []
            case .large: return filteredLarge
            case .dupes: return dupes.flatMap(\.files)
            }
        default:
            return []
        }
    }

    var selectedBytes: Int64 {
        if showAIReview {
            return aiItems.filter { selected.contains($0.path) }.reduce(0) { $0 + $1.byteSize }
        }
        if section == .software && softwareSegment == .uninstall {
            return uninstallSelectedBytes
        }
        return currentItems.filter { selected.contains($0.path) }.reduce(0) { $0 + $1.byteSize }
    }

    var uninstallSelectedBytes: Int64 {
        apps.filter { selected.contains($0.path) }.reduce(0) { sum, app in
            let appPart = app.appBytes ?? app.byteSize
            let dataPart = alsoRemoveData ? (app.leftoverBytes ?? 0) : 0
            return sum + appPart + dataPart
        }
    }

    var sortedApps: [ScanItem] {
        let q = appsQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var list = apps
        if !q.isEmpty {
            list = list.filter {
                $0.name.lowercased().contains(q) || $0.path.lowercased().contains(q)
            }
        }
        let sorted: [ScanItem] = {
        switch appsSort {
        case .name:
            return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .appSize:
            return list.sorted { ($0.appBytes ?? $0.byteSize) > ($1.appBytes ?? $1.byteSize) }
        case .lastUsed:
            return list.sorted {
                (AppMeta.lastUsed($0.path) ?? .distantPast) > (AppMeta.lastUsed($1.path) ?? .distantPast)
            }
        case .installed:
            return list.sorted {
                (AppMeta.installed($0.path) ?? .distantPast) > (AppMeta.installed($1.path) ?? .distantPast)
            }
        }
        }()
        return appsSortReversed ? sorted.reversed() : sorted
    }

    /// Prevents stacking scans; bumped on cancel so stale work cannot clear a newer scan's busy flag.
    private var scanning = false
    private var scanToken = 0
    private var lastCleanScanAt: Date?
    private let cleanScanCacheTTL: TimeInterval = 90

    /// Clean hero — Scan Mac / Review results.
    func runCleanScanFromHero() async {
        section = .clean
        cleanPhase = .hero
        if Permissions.shouldRemindForFullDiskAccess {
            showFullDiskAccessGuide = true
            return // scanning now would raise a macOS prompt for every protected folder
        }
        do {
            _ = try CLIExecutor.shared.ensureBinary()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            statusLine = "Error"
            return
        }
        await scan(force: true)
    }

    func backToCleanHero() {
        cleanPhase = .hero
    }

    func scan(quiet: Bool = false, force: Bool = false) async {
        if scanning {
            CLIExecutor.shared.cancel()
            scanToken &+= 1
            try? await Task.sleep(nanoseconds: 120_000_000)
            scanning = false
            if !quiet { busy = false }
        }
        scanToken &+= 1
        let token = scanToken
        scanning = true
        if !quiet {
            busy = true
            errorMessage = nil
            statusLine = "Scanning…"
        }
        defer {
            if token == scanToken {
                scanning = false
                if !quiet { busy = false }
            }
        }
        do {
            switch section {
            case .clean:
                if !force,
                   let at = lastCleanScanAt,
                   Date().timeIntervalSince(at) < cleanScanCacheTTL,
                   !cleanItems.isEmpty {
                    if !quiet { statusLine = "Ready" }
                    break
                }
                if !quiet { statusLine = "Scanning…" }
                let r = try await CLIExecutor.shared.run(["clean", "--json"], as: CleanScanResponse.self)
                guard token == scanToken else { return }
                junk = r.junk
                installers = r.installers
                purgeItems = r.purge
                lastCleanScanAt = Date()
                refreshAICleanupHint(token: token)
            case .software:
                switch softwareSegment {
                case .caches, .leftovers, .orphans, .uninstall:
                    if force || apps.isEmpty {
                        // Fast path: show real .app sizes immediately, then fill leftovers.
                        let quick = try await CLIExecutor.shared.run(["apps", "--quick", "--json"], as: AppsResponse.self)
                        guard token == scanToken else { return }
                        apps = quick.apps
                        orphans = quick.orphans
                        if !quiet {
                            busy = false
                            statusLine = "Sizing data…"
                        }
                        let full = try await CLIExecutor.shared.run(["apps", "--json"], as: AppsResponse.self)
                        guard token == scanToken else { return }
                        apps = full.apps
                        orphans = full.orphans
                    }
                case .updates:
                    if force || updates.isEmpty {
                        updates = try await CLIExecutor.shared.run(["software", "updates", "--json"], as: UpdatesResponse.self).items
                    }
                case .startup:
                    if force || startupItems.isEmpty {
                        startupItems = try await CLIExecutor.shared.run(["software", "startup", "--json"], as: StartupResponse.self).items
                    }
                }
            case .analyze:
                // Only load what the current segment needs — never dual-du the whole home.
                switch analyzeSegment {
                case .overview:
                    overview = try await CLIExecutor.shared.run(["analyze", "overview", "--json"], as: OverviewResponse.self)
                case .map:
                    // Volume meter is diskutil-only (fast). Then one-level treemap with timed du.
                    overview = try await CLIExecutor.shared.run(["analyze", "volume", "--json"], as: OverviewResponse.self)
                    guard token == scanToken else { return }
                    treemap = try await CLIExecutor.shared.run(
                        ["analyze", "treemap", "--path", treemapPath, "--json"],
                        as: TreeNode.self
                    )
                    analyzeSelectedPath = treemap?.children?.first?.path
                case .large:
                    large = try await CLIExecutor.shared.run(["analyze", "large", "--json"], as: ItemsResponse.self).items
                case .dupes:
                    let r = try await CLIExecutor.shared.run(["analyze", "dupes", "--json"], as: DupesResponse.self)
                    dupes = r.groups
                    selected = Set(r.groups.flatMap { Array($0.files.dropFirst()).map(\.path) })
                }
                guard token == scanToken else { return }
            case .optimize:
                if force || optimizeActions.isEmpty {
                    optimizeActions = try await CLIExecutor.shared.run(["optimize", "--dry-run", "--json"], as: OptimizeResponse.self).actions
                }
            case .status:
                metrics = try await CLIExecutor.shared.run(["status", "--json"], as: StatusSnapshot.self)
            }
            guard token == scanToken else { return }
            if !quiet {
                statusLine = "Done"
                if section != .analyze || analyzeSegment != .dupes {
                    selected.removeAll()
                }
            }
        } catch {
            guard token == scanToken else { return }
            if let cli = error as? CLIError, case .cancelled = cli {
                if !quiet { statusLine = "Stopped" }
            } else if !quiet {
                errorMessage = error.localizedDescription
                statusLine = "Error"
            }
        }
    }

    /// Menu-bar / HUD poll — never flips `section` or cancels an in-flight scan.
    func fetchStatusMetrics() async {
        if let m = try? await CLIExecutor.shared.runBackground(["status", "--json"], as: StatusSnapshot.self) {
            metrics = m
        }
    }

    func stop() {
        guard busy || scanning else { return }
        scanToken &+= 1
        CLIExecutor.shared.cancel()
        scanning = false
        busy = false
        statusLine = "Stopped"
    }

    func runOptimize(ids: [String], dryRun: Bool) async {
        busy = true
        defer { busy = false }
        do {
            var args = ["optimize", "--json"]
            if dryRun { args.insert("--dry-run", at: 1) }
            if !ids.isEmpty { args.append(contentsOf: ["--id", ids.joined(separator: ",")]) }
            let r = try await CLIExecutor.shared.run(args, as: OptimizeResponse.self)
            optimizeActions = r.actions
            statusLine = dryRun ? "Preview ready" : "Optimize finished"
        } catch {
            if let cli = error as? CLIError, case .cancelled = cli {
                statusLine = "Stopped"
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// True when the next confirm will permanently remove (junk/cache), not Trash.
    var deletesPermanently: Bool {
        let uninstall = section == .software && softwareSegment == .uninstall
        return Safety.usesPermanentDelete(isUninstall: uninstall, isAnalyze: section == .analyze && !showAIReview)
    }

    func trashSelected() async {
        let allowApps = section == .software && softwareSegment == .uninstall
        var raw = Array(selected)
        if allowApps && alsoRemoveData {
            for app in apps where selected.contains(app.path) {
                for leftover in app.leftovers ?? [] {
                    raw.append(leftover.path)
                }
            }
        }
        // Only paths already labeled safe/review and not blocked — never broaden whitelist.
        let paths = raw.filter {
            Safety.canTrash(path: $0, safety: "review", allowApps: allowApps)
                || Safety.canTrash(path: $0, safety: "safe", allowApps: allowApps)
        }
        .filter { !Safety.isBlocked($0, allowApps: allowApps) }
        let collapsed = collapseNested(Array(Set(paths)))
        // AI sessions and tool data go to the Trash (restorable); only AI caches are deleted outright.
        let aiTrashOnly: Set<String> = showAIReview
            ? Set(aiItems.filter { ($0.category ?? "") != "caches" }.map(\.path)) : []
        if showAIReview {
            for item in aiItems where item.kind == "cli" && selected.contains(item.path) {
                guard let id = item.source else { continue }
                do {
                    _ = try await CLIExecutor.shared.run(["ai", "uninstall", id, "--json"], as: AIUninstallResponse.self)
                } catch {
                    errorMessage = "Could not uninstall \(item.name): \(error.localizedDescription)"
                }
            }
        }
        let permanent = Safety.usesPermanentDelete(
            isUninstall: allowApps,
            isAnalyze: section == .analyze && !showAIReview
        )
        var ok = 0
        var fail = 0
        var bytes: Int64 = 0
        for p in collapsed {
            do {
                let size = (try? FileManager.default.attributesOfItem(atPath: p)[.size] as? Int64) ?? 0
                if permanent && !aiTrashOnly.contains(p) && !Safety.trashOnly(p) {
                    // Junk/cache only: permanent remove. Uninstall stays on Trash below.
                    try FileManager.default.removeItem(atPath: p)
                } else {
                    var resulting: NSURL?
                    try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: &resulting)
                }
                ok += 1
                bytes += size
                selected.remove(p)
            } catch {
                fail += 1
            }
        }
        let verb = permanent ? "Deleted" : "Trashed"
        statusLine = "\(verb) \(ok)" + (fail > 0 ? ", \(fail) failed" : "")
        confirmTrash = false
        appendOpLog(action: permanent ? "delete" : "trash", paths: collapsed, bytes: bytes)
        lastCleanScanAt = nil
        if showAIReview {
            await scanAI()
        } else {
            await scan(force: true)
        }
    }

    /// AI cleanup hint — off the critical path so Clean scan feels instant.
    private func refreshAICleanupHint(token: Int) {
        guard showAICleanup else {
            aiHasData = false
            return
        }
        Task { @MainActor in
            let det = try? await CLIExecutor.shared.runBackground(["ai", "detect", "--json"], as: AIDetectResponse.self)
            guard token == scanToken else { return }
            aiHasData = det?.hasData ?? false
        }
    }

    // Clean and AI review share `selected`: it is emptied on the way in and out,
    // so Clean ticks can never be deleted from the AI screen or the reverse.
    func openAIReview() {
        selected = []
        aiItems = []
        showAIReview = true
        Task { await scanAI() }
    }

    func closeAIReview() {
        showAIReview = false
        selected = []
        selectRecommendedClean()
    }

    /// Running apps whose caches the scan held back.
    var cacheHolders: [NSRunningApplication] {
        let held = Set(cleanItems.filter { $0.explanation?.contains("app running") == true }
            .map { $0.name.lowercased() })
        return NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy == .regular
                && app.bundleIdentifier != Bundle.main.bundleIdentifier
                && app.bundleIdentifier != "com.apple.finder"
                && (held.contains(app.bundleIdentifier?.lowercased() ?? "")
                    || held.contains(app.localizedName?.lowercased() ?? ""))
        }
    }

    /// Asks the apps to quit (they may still prompt to save), then rescans.
    func quitAndRescan(_ apps: [NSRunningApplication]) async {
        apps.forEach { $0.terminate() }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        await scan(force: true)
    }

    var desktopIconsHidden = UserDefaults(suiteName: "com.apple.finder")?.object(forKey: "CreateDesktop") as? Bool == false

    func setDesktopIconsHidden(_ hidden: Bool) {
        let finder = "com.apple.finder" as CFString
        CFPreferencesSetAppValue("CreateDesktop" as CFString, hidden ? kCFBooleanFalse : kCFBooleanTrue, finder)
        CFPreferencesAppSynchronize(finder)
        // Finder reads the value on launch; macOS restarts it.
        NSRunningApplication.runningApplications(withBundleIdentifier: finder as String).forEach { $0.forceTerminate() }
        desktopIconsHidden = hidden
    }

    func scanAI() async {
        busy = true
        defer { busy = false }
        do {
            let r = try await CLIExecutor.shared.run(["ai", "scan", "--json"], as: AIScanResponse.self)
            aiItems = r.items
            selected = Set(r.defaultChecked ?? [])
            statusLine = "AI scan done"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func detectAI() async {
        guard showAICleanup else {
            aiHasData = false
            return
        }
        let det = try? await CLIExecutor.shared.run(["ai", "detect", "--json"], as: AIDetectResponse.self)
        aiHasData = det?.hasData ?? false
    }

    private func appendOpLog(action: String, paths: [String], bytes: Int64) {
        let dir = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs/CleanMac")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = (dir as NSString).appendingPathComponent("operations.log")
        let formatter = ISO8601DateFormatter()
        let payload: [String: Any] = [
            "time": formatter.string(from: Date()),
            "action": action,
            "paths": paths,
            "bytes": bytes,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              var line = String(data: data, encoding: .utf8) else { return }
        line += "\n"
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(line.data(using: .utf8)!)
            try? handle.close()
        } else {
            try? line.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func selectSafe() {
        selected = Set(currentItems.filter { $0.safety == "safe" }.map(\.path))
    }

    func selectAllClean() {
        selected = Set(cleanItems.filter { $0.safety != "blocked" && !Safety.isBlocked($0.path) }.map(\.path))
    }

    func selectRecommendedClean() {
        selectSafe()
        if selected.isEmpty {
            // Prefer review+safe caches/logs over installers when nothing marked safe.
            selected = Set(cleanItems.filter {
                $0.safety != "blocked" && !Safety.isBlocked($0.path)
                    && ($0.safety == "safe" || $0.isCacheLeftover
                        || ($0.category?.localizedCaseInsensitiveContains("cache") == true)
                        || ($0.category?.localizedCaseInsensitiveContains("log") == true))
            }.map(\.path))
        }
    }

    func loadSettingsData() async {
        do {
            whitelist = try await CLIExecutor.shared.run(["whitelist", "list", "--json"], as: WhitelistResponse.self).paths
            doctorChecks = try await CLIExecutor.shared.run(["doctor", "--json"], as: DoctorResponse.self).checks
            history = try await CLIExecutor.shared.run(["history", "--json"], as: HistoryResponse.self).entries
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func addWhitelist(_ path: String) async {
        _ = try? await CLIExecutor.shared.run(["whitelist", "add", path, "--json"], as: WhitelistResponse.self)
        await loadSettingsData()
    }

    func removeWhitelist(_ path: String) async {
        _ = try? await CLIExecutor.shared.run(["whitelist", "remove", path, "--json"], as: WhitelistResponse.self)
        await loadSettingsData()
    }

    func setStartup(path: String, enabled: Bool) async {
        var args = ["software", "startup", "--json"]
        if enabled { args.insert(contentsOf: ["--enable", path], at: 2) }
        else { args.insert(contentsOf: ["--disable", path], at: 2) }
        do {
            startupItems = try await CLIExecutor.shared.run(args, as: StartupResponse.self).items
            statusLine = enabled ? "Startup enabled" : "Startup disabled"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func scanAppsQuiet() async {
        do {
            let r = try await CLIExecutor.shared.run(["apps", "--json"], as: AppsResponse.self)
            apps = r.apps
            orphans = r.orphans
        } catch {
            // keep existing list
        }
    }

    func ignoreUpdate(_ item: UpdateItem) {
        ignoredUpdateIDs.insert(item.id)
        UserDefaults.standard.set(Array(ignoredUpdateIDs), forKey: "ignoredUpdateIDs")
        statusLine = "Ignored \(item.name)"
    }

    func openUpdate(_ item: UpdateItem) {
        if item.source == "mas" {
            NSWorkspace.shared.open(URL(string: "macappstore://showUpdatesPage")!)
            return
        }
        if item.source.contains("homebrew") {
            updateAll([item])
            return
        }
        if let detail = item.detail, let url = URL(string: detail), url.scheme?.hasPrefix("http") == true {
            NSWorkspace.shared.open(url)
        }
    }

    /// Runs `brew upgrade` in Terminal for these items, so the user sees progress and prompts.
    func updateAll(_ items: [UpdateItem]) {
        // Names reach a shell: allow only Homebrew's own characters.
        func names(_ source: String) -> [String] {
            items.filter { $0.source == source }.map(\.name)
                .filter { $0.range(of: "^[A-Za-z0-9][A-Za-z0-9@._+/-]*$", options: .regularExpression) != nil }
        }
        var commands: [String] = []
        let formulae = names("homebrew-formula"), casks = names("homebrew-cask")
        if !formulae.isEmpty { commands.append("brew upgrade --formula " + formulae.joined(separator: " ")) }
        if !casks.isEmpty { commands.append("brew upgrade --cask " + casks.joined(separator: " ")) }
        guard !commands.isEmpty else { return }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", """
            tell application "Terminal"
              activate
              do script "\(commands.joined(separator: "; "))"
            end tell
            """]
        do {
            try proc.run()
            statusLine = "Updating in Terminal…"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    var visibleUpdates: [UpdateItem] {
        updates.filter { !ignoredUpdateIDs.contains($0.id) }
    }

    var updatesInApp: [UpdateItem] {
        visibleUpdates.filter { ($0.group ?? "in-app") == "in-app" && $0.source != "mas" }
    }

    var updatesOutside: [UpdateItem] {
        visibleUpdates.filter { ($0.group ?? "") == "outside" || $0.source == "mas" }
    }

    /// Installed apps that are not in the outdated brew/mas list.
    var upToDateApps: [ScanItem] {
        let outdated = Set(visibleUpdates.map { $0.name.lowercased() })
        return sortedApps.filter { !outdated.contains($0.name.lowercased()) }
    }

    func quitProcess(pid: Int) {
        kill(pid_t(pid), SIGTERM)
        statusLine = "Sent quit to PID \(pid)"
    }

    func forceQuitProcess(pid: Int) {
        kill(pid_t(pid), SIGKILL)
        statusLine = "Force quit PID \(pid)"
    }

    func togglePinProcess(name: String) {
        if pinnedProcessNames.contains(name) {
            pinnedProcessNames.remove(name)
        } else {
            pinnedProcessNames.insert(name)
        }
        UserDefaults.standard.set(Array(pinnedProcessNames), forKey: "pinnedProcessNames")
    }

    func copyProcessPath(_ path: String?) {
        guard let path, !path.isEmpty else {
            statusLine = "No executable path"
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
        statusLine = "Copied path"
    }

    func toggleKeepAwake() {
        if keepAwake {
            IOPMAssertionRelease(assertID)
            keepAwake = false
            statusLine = "Allow sleep"
            return
        }
        var id: IOPMAssertionID = 0
        let name = "CleanMac Keep Screen On" as CFString
        let ok = IOPMAssertionCreateWithName(
            kIOPMAssertionTypeNoDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            name,
            &id
        )
        if ok == kIOReturnSuccess {
            assertID = id
            keepAwake = true
            statusLine = "Keeping display awake"
        } else {
            errorMessage = "Could not create power assertion"
        }
    }

    private func collapseNested(_ paths: [String]) -> [String] {
        let sorted = paths.map(Safety.standardize).sorted { $0.count < $1.count }
        var kept: [String] = []
        for p in sorted {
            let covered = kept.contains { parent in
                p == parent || p.hasPrefix(parent.hasSuffix("/") ? parent : parent + "/")
            }
            if !covered { kept.append(p) }
        }
        return kept
    }
}
