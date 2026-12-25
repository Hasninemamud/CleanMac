import SwiftUI
import AppKit

struct SettingsView: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0
    @State private var kernelVersion = ""

    var body: some View {
        @Bindable var state = state
        VStack(spacing: 0) {
            HStack {
                Text("Settings").font(Theme.Typeface.title(16)).foregroundColor(Theme.ink)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(SoftButtonStyle())
            }
            .padding(16)
            Picker("", selection: $tab) {
                Text("General").tag(0)
                Text("Whitelist").tag(1)
                Text("Doctor").tag(2)
                Text("History").tag(3)
                Text("Tools").tag(4)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)

            Group {
                switch tab {
                case 1: whitelistPane
                case 2: doctorPane
                case 3: historyPane
                case 4: toolsPane
                default: generalPane
                }
            }
            .id(tab)
            .transition(.opacity.combined(with: .offset(y: 6)))
            .animation(Theme.Motion.snappy, value: tab)
            .padding(16)
            Spacer(minLength: 0)
        }
        .background(
            ZStack {
                Theme.Panel.bg
                RadialGradient(
                    colors: [Theme.accent.opacity(0.10), .clear],
                    center: UnitPoint(x: 0.9, y: 0.1),
                    startRadius: 8,
                    endRadius: 280
                )
            }
        )
        .preferredColorScheme(state.appearanceDark ? .dark : .light)
        .task { await state.loadSettingsData() }
    }

    private var generalPane: some View {
        @Bindable var state = state
        return VStack(alignment: .leading, spacing: 14) {
            Text("Cleaning")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(Theme.muted)
            Text("Junk and caches are permanently deleted (not moved to Trash). Uninstall and Analyze still use Trash.")
                .foregroundColor(Theme.muted)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)

            Toggle("Show AI Cleanup entry when AI data is found", isOn: $state.showAICleanup)
                .tint(Theme.accent)
                .onChange(of: state.showAICleanup) { _, _ in
                    Task { await state.detectAI() }
                }

            Divider().overlay(Theme.line)

            Toggle("Hide desktop icons (restarts Finder)", isOn: Binding(
                    get: { state.desktopIconsHidden },
                    set: { state.setDesktopIconsHidden($0) }
                ))
                Toggle("Keep display awake", isOn: Binding(
                get: { state.keepAwake },
                set: { _ in state.toggleKeepAwake() }
            ))
            .tint(Theme.accent)

            Text("Menu bar HUD shows health and top processes while the app runs.")
                .foregroundColor(Theme.muted)
                .font(.system(size: 12))

            Divider().overlay(Theme.line)

            Text("Privacy")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(Theme.muted)
            HStack(spacing: 8) {
                Circle()
                    .fill(Permissions.hasFullDiskAccess() ? Theme.ok : Theme.warn)
                    .frame(width: 8, height: 8)
                Text(Permissions.hasFullDiskAccess()
                    ? "Full Disk Access is on — scans won't keep asking to allow folders."
                    : "Full Disk Access is off — macOS may prompt on every scan.")
                    .foregroundColor(Theme.muted)
                    .font(.system(size: 12))
            }
            Button("Open Full Disk Access settings…") {
                Permissions.openFullDiskAccessSettings()
            }
            .buttonStyle(SoftButtonStyle())

            Divider().overlay(Theme.line)

            Text("About")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(Theme.muted)
            Text(versionAboutLine)
                .foregroundColor(Theme.muted)
                .font(.system(size: 12))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
            kernelVersion = await CLIExecutor.shared.kernelVersion() ?? "—"
        }
    }

    private var appBundleVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    private var versionAboutLine: String {
        let engine = kernelVersion.isEmpty ? "…" : kernelVersion
        if appBundleVersion == engine {
            return "CleanMac \(appBundleVersion)"
        }
        return "CleanMac \(appBundleVersion) (app bundle) · engine \(engine) — run make app to sync"
    }

    private var whitelistPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Excluded paths (not offered in scans)").foregroundColor(Theme.muted).font(.system(size: 12))
            ScrollView {
                ForEach(state.whitelist, id: \.self) { p in
                    HStack {
                        Text(p).lineLimit(1).foregroundColor(Theme.ink).font(.system(size: 12))
                        Spacer()
                        Button("Remove") { Task { await state.removeWhitelist(p) } }
                            .buttonStyle(SoftButtonStyle())
                    }
                }
            }
            Button("Add folder…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = true
                panel.allowsMultipleSelection = false
                if panel.runModal() == .OK, let url = panel.url {
                    Task { await state.addWhitelist(url.path) }
                }
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }

    private var doctorPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(state.doctorChecks) { c in
                HStack {
                    Circle().fill(c.status == "ok" ? Theme.ok : (c.status == "warn" ? Theme.warn : Theme.danger)).frame(width: 8, height: 8)
                    VStack(alignment: .leading) {
                        Text(c.title).foregroundColor(Theme.ink).font(.system(size: 13, weight: .semibold))
                        Text(c.detail).foregroundColor(Theme.muted).font(.system(size: 11))
                    }
                }
            }
            Button("Re-run Doctor") { Task { await state.loadSettingsData() } }
                .buttonStyle(SoftButtonStyle())
        }
    }

    private var historyPane: some View {
        ScrollView {
            ForEach(state.history) { e in
                HStack {
                    Text(e.action).foregroundColor(Theme.accent).font(.system(size: 12, weight: .bold))
                    Text(e.time).foregroundColor(Theme.muted).font(.system(size: 11))
                    Spacer()
                    if let d = e.detail, !d.isEmpty {
                        Text(d).foregroundColor(Theme.ink).font(.system(size: 11)).lineLimit(1)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var toolsPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button("Clean screen") { state.showCleanScreen = true; dismiss() }
                .buttonStyle(SoftButtonStyle())
            Button(state.keepAwake ? "Allow sleep" : "Keep display awake") {
                state.toggleKeepAwake()
            }
            .buttonStyle(SoftButtonStyle())
            Text("Privacy: \(PrivacyStatus.summary)")
                .foregroundColor(Theme.muted)
                .font(.system(size: 12))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
