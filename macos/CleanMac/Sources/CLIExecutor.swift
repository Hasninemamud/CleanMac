import Foundation
import Darwin
import AppKit
import SwiftUI

struct ScanItem: Identifiable, Codable, Hashable {
    var id: String { path }
    let path: String
    let name: String
    let byteSize: Int64
    let safety: String
    var category: String?
    var explanation: String?
    var modifiedAt: Double?
    var isDirectory: Bool?
    var source: String?
    var project: String?
    var orphan: Bool?
    var leftovers: [ScanItem]?
    var leftoverBytes: Int64?
    var appBytes: Int64?
    var bundleId: String?
    var kind: String?
    var root: String?

    var isCacheLeftover: Bool {
        if let category, category.localizedCaseInsensitiveContains("cache") { return true }
        if let root, root.localizedCaseInsensitiveContains("Caches") { return true }
        return path.localizedCaseInsensitiveContains("/Library/Caches/")
            || path.localizedCaseInsensitiveContains("/Caches/")
    }
}

struct CleanCategory: Identifiable {
    var id: String { name }
    let name: String
    let items: [ScanItem]

    var byteSize: Int64 { items.reduce(0) { $0 + $1.byteSize } }
    var selectable: [ScanItem] {
        items.filter { $0.safety != "blocked" && !Safety.isBlocked($0.path) }
    }
    var blurb: String {
        items.first?.explanation
            ?? "Review items before permanently deleting."
    }
}

/// Review-list sections, in display order. Keys are the category labels from junk.go.
enum CleanSection: Int, CaseIterable, Identifiable {
    case apps, developer, ai, system, trash

    var id: Int { rawValue }

    init(category: String) {
        switch category {
        case "Developer": self = .developer
        case "AI tools": self = .ai
        case "System caches", "System Data", "Temporary": self = .system
        case "Trash": self = .trash
        default: self = .apps
        }
    }

    var color: Color {
        switch self {
        case .apps: return Color(red: 0.98, green: 0.52, blue: 0.24)
        case .developer: return Color(red: 0.45, green: 0.70, blue: 0.98)
        case .ai: return Color(red: 0.76, green: 0.55, blue: 0.96)
        case .system: return Color(red: 0.36, green: 0.80, blue: 0.62)
        case .trash: return Color(red: 0.96, green: 0.76, blue: 0.30)
        }
    }

    var title: String {
        switch self {
        case .apps: return "Apps & Logs"
        case .developer: return "Developer"
        case .ai: return "AI Tools"
        case .system: return "System"
        case .trash: return "Trash"
        }
    }

    var note: String {
        switch self {
        case .apps: return "App and browser caches and logs. Apps rebuild caches as needed."
        case .developer: return "Build and package caches. The next build may take longer."
        case .ai: return "Caches of AI apps. Chats are reviewed in AI Cleanup."
        case .system: return "System and temporary files. Look before removing."
        case .trash: return "Files you already threw away. Emptying cannot be undone."
        }
    }
}

/// Type filter for the large-file list, by extension.
enum FileKind: String, CaseIterable, Identifiable {
    case all = "All types", video = "Video", image = "Images", audio = "Audio"
    case archive = "Archives", disk = "Disk images", other = "Other"

    var id: String { rawValue }

    private static let extensions: [FileKind: Set<String>] = [
        .video: ["mp4", "mov", "mkv", "avi", "m4v", "webm"],
        .image: ["jpg", "jpeg", "png", "heic", "tiff", "gif", "psd", "raw", "dng"],
        .audio: ["mp3", "wav", "aiff", "flac", "m4a"],
        .archive: ["zip", "tar", "gz", "tgz", "7z", "rar", "xz", "bz2"],
        .disk: ["dmg", "iso", "pkg", "img", "vmdk", "qcow2"],
    ]

    init(name: String) {
        let ext = (name as NSString).pathExtension.lowercased()
        self = Self.extensions.first { $0.value.contains(ext) }?.key ?? .other
    }
}

struct ItemsResponse: Codable {
    let items: [ScanItem]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([ScanItem].self, forKey: .items) ?? []
    }

    private enum CodingKeys: String, CodingKey { case items }
}

struct CleanScanResponse: Codable {
    let junk: [ScanItem]
    let installers: [ScanItem]
    let purge: [ScanItem]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        junk = try c.decodeIfPresent([ScanItem].self, forKey: .junk) ?? []
        installers = try c.decodeIfPresent([ScanItem].self, forKey: .installers) ?? []
        purge = try c.decodeIfPresent([ScanItem].self, forKey: .purge) ?? []
    }

    private enum CodingKeys: String, CodingKey { case junk, installers, purge }
}

struct AppsResponse: Codable {
    let apps: [ScanItem]
    let orphans: [ScanItem]
}

struct OverviewResponse: Codable {
    let totalBytes: Int64
    let freeBytes: Int64
    let usedBytes: Int64
    var categoryBytes: [String: Int64]
    var topFolders: [TopFolder]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        totalBytes = try c.decode(Int64.self, forKey: .totalBytes)
        freeBytes = try c.decode(Int64.self, forKey: .freeBytes)
        usedBytes = try c.decode(Int64.self, forKey: .usedBytes)
        categoryBytes = try c.decodeIfPresent([String: Int64].self, forKey: .categoryBytes) ?? [:]
        topFolders = try c.decodeIfPresent([TopFolder].self, forKey: .topFolders) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case totalBytes, freeBytes, usedBytes, categoryBytes, topFolders
    }
}

struct TopFolder: Identifiable, Codable {
    var id: String { path }
    let path: String
    let name: String
    let byteSize: Int64
    let isDirectory: Bool
}

struct DupesResponse: Codable {
    let groups: [DupeGroup]
}

struct DupeGroup: Identifiable, Codable {
    var id: String { "\(byteSize)-\(files.first?.path ?? "")" }
    let byteSize: Int64
    let reclaimableBytes: Int64
    let files: [ScanItem]
}

struct AIDetectResponse: Codable {
    let hasData: Bool
    var roots: [String]?
}

struct AIScanResponse: Codable {
    let items: [ScanItem]
    var defaultChecked: [String]?
}

struct OptimizeResponse: Codable {
    let actions: [OptimizeAction]
    let dryRun: Bool
}

struct OptimizeAction: Identifiable, Codable {
    let id: String
    let title: String
    let explanation: String
    let needsSudo: Bool
    let dryRunOk: Bool
    let status: String
    var detail: String?
}

struct TreeNode: Identifiable, Codable, Hashable {
    var id: String { path }
    let path: String
    let name: String
    let byteSize: Int64
    var isDirectory: Bool?
    var children: [TreeNode]?
    /// Bytes added since the baseline scan of the parent folder.
    var grew: Int64?
    var comparedAt: Int64?
}

struct SpeedResult: Codable {
    let downMbps: Double
    let upMbps: Double
    let responsiveness: Int
    var interface: String?
    var error: String?
}

struct AppTraffic: Identifiable, Codable, Hashable {
    var id: Int { pid }
    let name: String
    let pid: Int
    let downKBs: Double
    let upKBs: Double
}

struct AppTrafficResponse: Codable { let items: [AppTraffic] }

struct DeviceBattery: Identifiable, Codable, Hashable {
    var id: String { name }
    let name: String
    let percent: Int
    var detail: String?
}

struct DeviceBatteryResponse: Codable { let items: [DeviceBattery] }

struct AIUninstallResponse: Codable {
    let id: String
    let result: String
}

struct UpdateItem: Identifiable, Codable, Hashable {
    var id: String
    let name: String
    let source: String
    var current: String?
    var latest: String?
    var detail: String?
    /// in-app | outside | current (optional; Swift may synthesize)
    var group: String?
}

struct UpdatesResponse: Codable {
    let items: [UpdateItem]
}

struct StartupItem: Identifiable, Codable, Hashable {
    var id: String
    let name: String
    let path: String
    let kind: String
    let enabled: Bool
    var detail: String?
    var viewOnly: Bool?
}

struct StartupResponse: Codable {
    let items: [StartupItem]
}

struct WhitelistResponse: Codable {
    let paths: [String]
}

struct DoctorCheck: Identifiable, Codable, Hashable {
    var id: String
    let title: String
    let status: String
    let detail: String
}

struct DoctorResponse: Codable {
    let checks: [DoctorCheck]
}

struct HistoryEntry: Identifiable, Codable, Hashable {
    var id: String { "\(time)-\(action)-\(paths?.first ?? "")" }
    let time: String
    let action: String
    var paths: [String]?
    var detail: String?
    var bytes: Int64?
}

struct HistoryResponse: Codable {
    let entries: [HistoryEntry]
}

struct ProcessRow: Identifiable, Codable, Hashable {
    var id: Int { pid }
    let pid: Int
    let name: String
    var path: String?
    let cpu: Double
    let memMB: Double
    let memPct: Double
    var explain: String?
}

struct StatusSnapshot: Codable {
    let timestamp: Int64
    let hostname: String
    let numCPU: Int
    let memTotal: UInt64
    let memUsed: UInt64
    let memFree: UInt64
    let diskTotal: Int64
    let diskFree: Int64
    let diskUsed: Int64
    var loadAvg: [Double]?
    var uptimeSec: Int64?
    var model: String?
    var chip: String?
    var osVersion: String?
    var cpuPercent: Double?
    var memPressure: Double?
    var swapUsed: UInt64?
    var memApp: UInt64?
    var memWired: UInt64?
    var memCompressed: UInt64?
    var memCached: UInt64?
    var batteryPct: Int?
    var batteryState: String?
    var batteryWatts: Double?
    var batteryCycles: Int?
    var batteryHealth: Int?
    var netDownKBs: Double?
    var netUpKBs: Double?
    var netIface: String?
    var gpuPercent: Double?
    var gpuCores: Int?
    var thermal: String?
    var fanRpm: Int?
    var healthScore: Int?
    var healthLabel: String?
    var processes: [ProcessRow]?
}

enum CLIError: LocalizedError {
    case binaryMissing(String)
    case failed(String)
    case decode(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .binaryMissing(let p): return "cleanmac binary not found at \(p)"
        case .failed(let m): return m
        case .decode(let m): return "JSON decode: \(m)"
        case .cancelled: return "Stopped"
        }
    }
}

final class CLIExecutor: @unchecked Sendable {
    static let shared = CLIExecutor()

    private let lock = NSLock()
    private var currentProcess: Process?

    func binaryPath() -> String {
        let candidates: [String] = {
            var list: [String] = []
            if let res = Bundle.main.resourceURL?.appendingPathComponent("cleanmac").path {
                list.append(res)
            }
            if let exec = Bundle.main.executableURL {
                list.append(exec.deletingLastPathComponent().appendingPathComponent("../Resources/cleanmac").path)
            }
            let repoRoot = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            list.append(repoRoot.appendingPathComponent("bin/cleanmac").path)
            list += [
                FileManager.default.currentDirectoryPath + "/bin/cleanmac",
                NSHomeDirectory() + "/bin/cleanmac",
                "/usr/local/bin/cleanmac",
                "/opt/homebrew/bin/cleanmac",
            ]
            return list
        }()
        for c in candidates {
            let path = (c as NSString).standardizingPath
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return (candidates.first ?? "/usr/local/bin/cleanmac") as String
    }

    func ensureBinary() throws -> String {
        let path = binaryPath()
        guard FileManager.default.isExecutableFile(atPath: path) else {
            throw CLIError.binaryMissing(path)
        }
        return path
    }

    func kernelVersion() async -> String? {
        guard let bin = try? ensureBinary() else { return nil }
        guard let data = try? await runRaw([bin, "version"], track: false) else { return nil }
        let s = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (s?.isEmpty == false) ? s : nil
    }

    func cancel() {
        lock.lock()
        let proc = currentProcess
        lock.unlock()
        proc?.terminate()
    }

    func run<T: Decodable>(_ args: [String], as type: T.Type) async throws -> T {
        try await runDecoded(args, as: type, track: true)
    }

    /// Status/menu-bar polls — does not touch `currentProcess`, so Stop/scan cancel stay independent.
    func runBackground<T: Decodable>(_ args: [String], as type: T.Type) async throws -> T {
        try await runDecoded(args, as: type, track: false)
    }

    private func runDecoded<T: Decodable>(_ args: [String], as type: T.Type, track: Bool) async throws -> T {
        let bin = binaryPath()
        guard FileManager.default.isExecutableFile(atPath: bin) else {
            throw CLIError.binaryMissing(bin)
        }
        let data = try await runRaw([bin] + args, track: track)
        let payload = Self.resultJSON(from: data)
        do {
            return try JSONDecoder().decode(T.self, from: payload)
        } catch {
            let preview = String(data: payload.prefix(180), encoding: .utf8) ?? ""
            throw CLIError.decode("\(error.localizedDescription)\(preview.isEmpty ? "" : " · \(preview)")")
        }
    }

    /// CLI may emit NDJSON progress lines before the final result object.
    private static func resultJSON(from data: Data) -> Data {
        if data.isEmpty { return Data("{}".utf8) }
        if (try? JSONSerialization.jsonObject(with: data)) != nil {
            return data
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        for line in lines.reversed() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{"), let lineData = trimmed.data(using: .utf8) else { continue }
            if let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
               (obj["type"] as? String) == "progress" {
                continue
            }
            if (try? JSONSerialization.jsonObject(with: lineData)) != nil {
                return lineData
            }
        }
        return data
    }

    private func runRaw(_ argv: [String], track: Bool = true) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: argv[0])
                proc.arguments = Array(argv.dropFirst())
                // Same environment as the app — avoids repeated TCC prompts for a mismatched cwd.
                proc.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
                proc.environment = ProcessInfo.processInfo.environment
                let out = Pipe()
                let err = Pipe()
                proc.standardOutput = out
                proc.standardError = err

                if track {
                    self.lock.lock()
                    self.currentProcess = proc
                    self.lock.unlock()
                }

                do {
                    try proc.run()
                    proc.waitUntilExit()

                    if track {
                        self.lock.lock()
                        if self.currentProcess === proc { self.currentProcess = nil }
                        self.lock.unlock()
                    }

                    if proc.terminationReason == .uncaughtSignal || proc.terminationStatus == 15 || proc.terminationStatus == SIGTERM {
                        cont.resume(throwing: CLIError.cancelled)
                        return
                    }
                    let data = out.fileHandleForReading.readDataToEndOfFile()
                    if proc.terminationStatus != 0 {
                        let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
                            ?? "exit \(proc.terminationStatus)"
                        let trimmed = msg.trimmingCharacters(in: .whitespacesAndNewlines)
                        cont.resume(throwing: CLIError.failed(trimmed.isEmpty ? "exit \(proc.terminationStatus)" : trimmed))
                        return
                    }
                    cont.resume(returning: data)
                } catch {
                    if track {
                        self.lock.lock()
                        if self.currentProcess === proc { self.currentProcess = nil }
                        self.lock.unlock()
                    }
                    cont.resume(throwing: error)
                }
            }
        }
    }
}

enum ByteFormat {
    /// Binary (1024) — memory, file sizes.
    static func string(_ n: Int64) -> String { format(n, base: 1024) }

    /// Decimal (1000) — disk capacity to match macOS System Settings.
    static func disk(_ n: Int64) -> String { format(n, base: 1000) }

    private static func format(_ n: Int64, base: Double) -> String {
        if Double(n) < base { return "\(n) B" }
        let units = ["KB", "MB", "GB", "TB"]
        var v = Double(n) / base
        var i = 0
        while v >= base && i < units.count - 1 {
            v /= base
            i += 1
        }
        if v >= 10 || i == 0 {
            return String(format: "%.0f %@", v, units[i])
        }
        return String(format: "%.1f %@", v, units[i])
    }
}

enum AppMeta {
    static func version(_ path: String) -> String? {
        Bundle(url: URL(fileURLWithPath: path))?
            .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    static func lastUsed(_ path: String) -> Date? {
        let url = URL(fileURLWithPath: path)
        return (try? url.resourceValues(forKeys: [.contentAccessDateKey])).flatMap(\.contentAccessDate)
            ?? (try? url.resourceValues(forKeys: [.contentModificationDateKey])).flatMap(\.contentModificationDate)
    }

    static func installed(_ path: String) -> Date? {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.creationDateKey])).flatMap(\.creationDate)
    }

    static func relative(_ date: Date?) -> String {
        guard let date else { return "unknown" }
        let days = Calendar.current.dateComponents([.day], from: date, to: Date()).day ?? 0
        if days <= 0 { return "active today" }
        if days == 1 { return "active 1 day ago" }
        if days < 30 { return "active \(days) days ago" }
        let months = max(1, days / 30)
        if months < 12 { return "active \(months) mo ago" }
        return "active \(months / 12) yr ago"
    }

    static func icon(_ path: String) -> NSImage {
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = NSSize(width: 40, height: 40)
        return img
    }
}
