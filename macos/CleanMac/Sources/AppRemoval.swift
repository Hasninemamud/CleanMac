import AppKit
import SwiftUI

/// Notices an app leaving /Applications (CleanMac, Finder or anything else)
/// and offers to move its hidden data to the Trash.
/// shortcut: direct children only, and only while CleanMac runs (or at its next start).
@MainActor
final class AppRemovalWatcher: NSObject, NSWindowDelegate {
    static let shared = AppRemovalWatcher()

    struct Removed { let name: String; let bundleID: String; var items: [ScanItem] }
    private struct Response: Codable { let items: [ScanItem] }

    private let key = "installedAppsSnapshot"
    private var sources: [DispatchSourceFileSystemObject] = []
    private var pending: Task<Void, Never>?
    private var queue: [Removed] = []
    private var window: NSWindow?

    private var folders: [String] { ["/Applications", NSHomeDirectory() + "/Applications"] }

    /// Path to bundle id for every app in the watched folders.
    private func installed() -> [String: String] {
        var out: [String: String] = [:]
        for folder in folders {
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            where file.hasSuffix(".app") {
                let path = folder + "/" + file
                let info = NSDictionary(contentsOfFile: path + "/Contents/Info.plist")
                out[path] = info?["CFBundleIdentifier"] as? String ?? ""
            }
        }
        return out
    }

    func start() {
        guard sources.isEmpty else { return }
        for folder in folders {
            let fd = open(folder, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.check() } }
            source.setCancelHandler { close(fd) }
            source.resume()
            sources.append(source)
        }
        check() // apps removed while CleanMac was closed
    }

    private func check() {
        pending?.cancel()
        pending = Task {
            // An update removes and re-adds the app; wait for that to finish.
            try? await Task.sleep(for: .seconds(4))
            if Task.isCancelled { return }
            let before = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
            let now = installed()
            UserDefaults.standard.set(now, forKey: key)
            for (path, bundleID) in before where now[path] == nil {
                let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
                var args = ["apps", "leftovers", "--name", name, "--json"]
                if !bundleID.isEmpty { args += ["--bundle-id", bundleID] }
                guard let found = try? await CLIExecutor.shared.run(args, as: Response.self) else { continue }
                let items = found.items.filter {
                    $0.safety != "blocked" && Safety.canTrash(path: $0.path, safety: $0.safety)
                }
                if !items.isEmpty { queue.append(Removed(name: name, bundleID: bundleID, items: items)) }
            }
            showNext()
        }
    }

    private func showNext() {
        guard window == nil, !queue.isEmpty else { return }
        let view = LeftoverPrompt(app: queue.removeFirst()) { [weak self] in self?.window?.close() }
        let panel = NSWindow(contentViewController: NSHostingController(rootView: view))
        panel.styleMask = [.titled, .closable]
        panel.title = "Leftover data"
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.delegate = self
        panel.center()
        window = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        Task { showNext() }
    }
}

private struct LeftoverPrompt: View {
    let app: AppRemovalWatcher.Removed
    let close: () -> Void
    @State private var ticked: Set<String>
    @State private var failed: [String] = []

    init(app: AppRemovalWatcher.Removed, close: @escaping () -> Void) {
        self.app = app
        self.close = close
        _ticked = State(initialValue: Set(app.items.filter { $0.safety == "safe" }.map(\.path)))
    }

    private var tickedBytes: Int64 {
        app.items.filter { ticked.contains($0.path) }.reduce(0) { $0 + $1.byteSize }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(app.name) left data behind")
                .font(.system(size: 20, weight: .semibold, design: .serif))
            Text("These hidden files stayed after the app was removed. Unticked ones may belong to another tool.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(app.items) { item in
                        Toggle(isOn: Binding(
                            get: { ticked.contains(item.path) },
                            set: { if $0 { ticked.insert(item.path) } else { ticked.remove(item.path) } }
                        )) {
                            HStack {
                                Text((item.path as NSString).abbreviatingWithTildeInPath)
                                    .font(.system(size: 11))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(item.path)
                                Spacer()
                                Text(ByteFormat.string(item.byteSize))
                                    .font(.system(size: 11, weight: .semibold))
                                    .monospacedDigit()
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                }
            }
            .frame(height: min(CGFloat(app.items.count) * 26, 240))

            if !failed.isEmpty {
                Text("Could not move: \(failed.joined(separator: ", ")). Full Disk Access may be needed.")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Keep data", action: close).keyboardShortcut(.cancelAction)
                Button("Move \(ByteFormat.string(tickedBytes)) to Trash", action: remove)
                    .buttonStyle(.borderedProminent)
                    .disabled(ticked.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func remove() {
        failed = []
        for path in ticked {
            do {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
                ticked.remove(path)
            } catch {
                failed.append((path as NSString).lastPathComponent)
            }
        }
        if failed.isEmpty { close() }
    }
}
