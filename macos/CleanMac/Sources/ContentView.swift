import SwiftUI
import AppKit
import IOKit.pwr_mgt

struct ContentView: View {
    @Environment(AppState.self) private var state
    @Namespace private var navNS

    var body: some View {
        @Bindable var state = state
        VStack(spacing: 0) {
            // Review screens take the whole window.
            if !reviewing { tabBar } else { Color.clear.frame(height: 8) }
            content
            // Lists without their own delete bar.
            if !state.selected.isEmpty, needsSelectionDock {
                selectionDock
            }
        }
        .frame(minWidth: 920, idealWidth: 1020, maxWidth: 1280,
               minHeight: 600, idealHeight: 680, maxHeight: 900)
        .background {
            ZStack {
                backdrop
                if state.appearanceDark { Starfield() }
            }
            .ignoresSafeArea()
        }
        .overlay(alignment: .topTrailing) { if !reviewing { windowChrome } }
        .preferredColorScheme(state.appearanceDark ? .dark : .light)
        .id(state.appearanceTick)
        .animation(Theme.Motion.section, value: state.section)
        .animation(.easeInOut(duration: 0.28), value: state.appearanceTick)
        .onChange(of: state.section) { _, section in
            // Remounted pages also .task; Status always recalculates live metrics.
            if section == .status {
                Task { await state.scan(quiet: true) }
            }
        }
        .alert(state.deletesPermanently ? "Delete permanently?" : "Move to Trash?", isPresented: $state.confirmTrash) {
            Button("Cancel", role: .cancel) {}
            Button(state.deletesPermanently ? "Delete" : "Move to Trash", role: .destructive) {
                Task { await state.trashSelected() }
            }
        } message: {
            Text("\(state.selected.count) items · \(ByteFormat.string(state.selectedBytes))")
        }
        .alert("Error", isPresented: Binding(
            get: { state.errorMessage != nil },
            set: { if !$0 { state.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {
                state.errorMessage = nil
                if state.statusLine == "Error" { state.statusLine = "Ready" }
            }
        } message: {
            Text(state.errorMessage ?? "")
        }
        .sheet(isPresented: $state.showSettings) {
            SettingsView()
                .environment(state)
                .frame(width: 560, height: 480)
        }
        .sheet(isPresented: $state.showCleanScreen) {
            CleanScreenView { state.showCleanScreen = false }
                .frame(minWidth: 800, minHeight: 600)
        }
        .alert("Allow access once", isPresented: $state.showFullDiskAccessGuide) {
            Button("Open System Settings") {
                Permissions.openFullDiskAccessSettings()
            }
            Button("Scan without it") {
                Permissions.suppressFullDiskAccessReminder()
                Task { await state.runCleanScanFromHero() }
            }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("To scan all caches without macOS asking every time, add CleanMac in System Settings → Privacy & Security → Full Disk Access, then turn it on, reopen CleanMac and scan. You only need to do this once.")
        }
        .onAppear {
            Theme.useDark = state.appearanceDark
            NSApp.appearance = NSAppearance(named: state.appearanceDark ? .darkAqua : .aqua)
        }
    }

    private var reviewing: Bool {
        state.section == .clean && (state.cleanPhase == .review || state.showAIReview)
    }

    /// One deep tint per screen.
    private var backdrop: LinearGradient {
        let pair: (Color, Color)
        switch state.section {
        case .clean: pair = (Color(red: 0.14, green: 0.17, blue: 0.27), Color(red: 0.11, green: 0.12, blue: 0.18))
        case .software: pair = (Color(red: 0.22, green: 0.12, blue: 0.12), Color(red: 0.14, green: 0.09, blue: 0.10))
        case .optimize: pair = (Color(red: 0.16, green: 0.14, blue: 0.27), Color(red: 0.11, green: 0.10, blue: 0.17))
        case .analyze: pair = (Color(red: 0.26, green: 0.16, blue: 0.08), Color(red: 0.16, green: 0.11, blue: 0.09))
        case .status: pair = (Color(red: 0.24, green: 0.19, blue: 0.08), Color(red: 0.15, green: 0.12, blue: 0.08))
        }
        return LinearGradient(colors: state.appearanceDark ? [pair.0, pair.1] : [Theme.bg, Theme.bg],
                              startPoint: .top, endPoint: .bottom)
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            BrandLogo(size: 22)
                .padding(.horizontal, 6)
            ForEach(AppState.NavSection.allCases) { s in
                let selected = state.section == s
                Button {
                    if state.section != s { state.stop() }
                    withAnimation(Theme.Motion.snappy) {
                        state.section = s
                        state.selected.removeAll()
                    }
                } label: {
                    Text(s.navLabel)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(selected ? Theme.bg : Theme.muted)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 7)
                        .background {
                            if selected {
                                Capsule().fill(Theme.ink)
                                    .matchedGeometryEffect(id: "tabSel", in: navNS)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Theme.navTrack.opacity(0.7))
        .clipShape(Capsule())
        .frame(maxWidth: .infinity)
        .padding(.top, 14)
        .padding(.bottom, 2)
    }

    /// Settings + theme toggle, top-right.
    private var windowChrome: some View {
        HStack(spacing: 10) {
            if state.busy, !hideStatusOnHero, state.section != .clean {
                ProgressView().controlSize(.mini).tint(Theme.Feature.accent(for: state.section))
            }
            if !hideStatusOnHero, state.section != .clean {
                Text(state.statusLine)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Theme.muted)
                    .lineLimit(1)
                    .frame(maxWidth: 90, alignment: .trailing)
            }
            Button {
                state.showSettings = true
                Task { await state.loadSettingsData() }
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.muted.opacity(0.85))
            }
            .buttonStyle(.plain)
            .help("Settings")
            Button {
                withAnimation(.easeInOut(duration: 0.28)) {
                    state.appearanceDark.toggle()
                }
            } label: {
                Image(systemName: state.appearanceDark ? "sun.max" : "moon")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.muted.opacity(0.85))
            }
            .buttonStyle(.plain)
            .help(state.appearanceDark ? "Light theme" : "Dark theme")
        }
        .padding(.trailing, 18)
        .padding(.top, 14)
    }

    private var hideStatusOnHero: Bool {
        state.section == .clean && state.cleanPhase == .hero && !state.busy
    }

    private var cleanHeroLayout: Bool {
        state.section == .clean && state.cleanPhase == .hero
    }

    @ViewBuilder
    private var content: some View {
        Group {
            switch state.section {
            case .clean: CleanView()
            case .software: SoftwareView()
            case .analyze: AnalyzeView()
            case .optimize: OptimizeView()
            case .status: StatusView()
            }
        }
        .id(state.section)
        .transition(.asymmetric(
            insertion: .opacity.combined(with: .move(edge: .trailing)).combined(with: .scale(scale: 0.985)),
            removal: .opacity.combined(with: .move(edge: .leading)).combined(with: .scale(scale: 0.99))
        ))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: cleanHeroLayout ? .center : .topLeading)
        .padding(.horizontal, cleanHeroLayout ? 0 : 24)
        .padding(.top, cleanHeroLayout ? 0 : 14)
        .padding(.bottom, cleanHeroLayout ? 0 : 14)
        .animation(Theme.Motion.section, value: state.section)
    }

    private var needsSelectionDock: Bool {
        switch state.section {
        case .analyze: return true
        case .software: return [.caches, .leftovers, .orphans].contains(state.softwareSegment)
        default: return false
        }
    }

    private var selectionDock: some View {
        HStack(spacing: 10) {
            Text("\(state.selected.count) selected · \(ByteFormat.string(state.selectedBytes))")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Theme.ink)
            Spacer()
            Button("Whitelist") {
                Task {
                    for p in state.selected { await state.addWhitelist(p) }
                    state.selected.removeAll()
                    state.statusLine = "Added to whitelist"
                }
            }
            .buttonStyle(SoftButtonStyle())
            Button("Clear") { state.selected.removeAll() }
                .buttonStyle(SoftButtonStyle())
            Button(state.deletesPermanently ? "Delete" : "Move to Trash") { state.confirmTrash = true }
                .buttonStyle(DangerButtonStyle())
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Theme.Feature.panelFill(for: state.section))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Theme.Feature.accent(for: state.section).opacity(0.28))
                .frame(height: 1)
        }
    }
}

struct CleanScreenView: View {
    var onClose: () -> Void
    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 16) {
                Text("Clean screen")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(Theme.muted)
                Text("Press Esc or click Close")
                    .foregroundColor(Theme.muted.opacity(0.7))
                Button("Close", action: onClose)
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
        .onExitCommand(perform: onClose)
    }
}
