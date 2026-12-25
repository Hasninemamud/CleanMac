import SwiftUI

struct CleanView: View {
    @Environment(AppState.self) private var state
    @State private var expanded = Set<String>()
    @State private var openSections = Set<Int>()
    @State private var quitCandidates: [NSRunningApplication] = []
    @State private var confirmQuit = false
    @State private var heroReady = false

    var body: some View {
        @Bindable var state = state
        ZStack {
            switch state.cleanPhase {
            case .hero:
                hero
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.96)).combined(with: .offset(y: 12)),
                        removal: .opacity.combined(with: .offset(y: -16))
                    ))
            case .review:
                review(selected: $state.selected)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .move(edge: .bottom)),
                        removal: .opacity.combined(with: .offset(y: 20))
                    ))
            }
            if state.showAIReview {
                AICleanupView()
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.45, dampingFraction: 0.86), value: state.cleanPhase)
        .onAppear { heroReady = true }
    }

    // MARK: - Hero (scan ring, title, subtitle, Scan Mac)

    private var shares: [(section: CleanSection, bytes: Int64, share: Double)] {
        let total = max(Double(state.cleanTotalBytes), 1)
        return CleanSection.allCases.compactMap { section in
            let bytes = state.cleanCategories.filter { CleanSection(category: $0.name) == section }
                .reduce(Int64(0)) { $0 + $1.byteSize }
            return bytes > 0 ? (section, bytes, Double(bytes) / total) : nil
        }
    }

    /// Names the moons, and opens the review on the one clicked.
    private var legend: some View {
        HStack(spacing: 8) {
            ForEach(shares, id: \.section) { item in
                Button {
                    openSections = [item.section.id]
                    heroPrimaryAction(hasResults: true)
                } label: {
                    HStack(spacing: 7) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(item.section.color)
                            .frame(width: 4, height: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.section.title).foregroundColor(Theme.muted)
                            Text(ByteFormat.disk(item.bytes)).foregroundColor(Theme.ink).monospacedDigit()
                        }
                        .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Theme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Review \(item.section.title)")
            }
        }
    }

    private var hero: some View {
        let hasResults = !state.cleanItems.isEmpty && !state.busy
        return VStack(spacing: 0) {
            Spacer(minLength: 24)
            GlobeView(style: .tide, size: hasResults ? 280 : 250, fast: state.busy,
                      moons: hasResults ? shares.map { Moon(color: $0.section.color, share: $0.share) } : [])
                .padding(.bottom, hasResults ? 4 : 24)

            Group {
                if hasResults {
                    Text(ByteFormat.disk(state.cleanTotalBytes))
                        .font(.system(size: 56, weight: .semibold, design: .serif))
                        .foregroundColor(Theme.ink)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("is circling your Mac. Pick what goes.")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(Theme.muted)
                    legend
                        .padding(.top, 16)
                } else {
                    Text("Small clutter adds up.\nSweep it out, and breathe.")
                        .font(.system(size: 15, weight: .medium, design: .serif))
                        .lineSpacing(6)
                        .foregroundColor(Theme.muted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 440)
                        .padding(.top, 10)
                }
            }
            .opacity(heroReady ? 1 : 0)
            .offset(y: heroReady ? 0 : 8)

            Spacer(minLength: 18)

            Group {
                if hasResults {
                    Button { heroPrimaryAction(hasResults: true) } label: {
                        Text(heroButtonTitle(hasResults: true))
                            .frame(minWidth: 280, minHeight: 20)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(HeroButtonStyle())
                } else {
                    Button { heroPrimaryAction(hasResults: false) } label: {
                        Text(heroButtonTitle(hasResults: false))
                            .frame(minWidth: 280, minHeight: 20)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(HeroButtonStyle())
                }
            }
            .disabled(state.busy)
            .padding(.top, 4)

            if state.busy {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(state.statusLine)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Theme.muted)
                    Button("Stop") { state.stop() }
                        .font(.system(size: 12, weight: .semibold))
                        .buttonStyle(.plain)
                        .foregroundColor(Theme.ink.opacity(0.85))
                }
                .padding(.top, 12)
            }

            if let err = state.errorMessage, !err.isEmpty {
                Text(err)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Theme.danger)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
                    .padding(.top, 10)
            }

            Spacer(minLength: 48)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func heroButtonTitle(hasResults: Bool) -> String {
        if state.busy { return "Scanning…" }
        return hasResults ? "Review results" : "Scan Mac"
    }

    private func heroPrimaryAction(hasResults: Bool) {
        if state.busy { return }
        if !hasResults {
            Task { @MainActor in await state.runCleanScanFromHero() }
            return
        }
        if state.selected.isEmpty { state.selectRecommendedClean() }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) {
            state.cleanPhase = .review
        }
    }

    // MARK: - Review (category list)

    private func review(selected: Binding<Set<String>>) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Spacer()
                Button {
                    Task { await state.scan(force: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Theme.muted)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .disabled(state.busy)
                .help("Scan again")
                .accessibilityLabel("Scan again")
                Button {
                    state.backToCleanHero()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundColor(Theme.muted)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("Close")
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)

            VStack(alignment: .leading, spacing: 4) {
                Text("Review and clean")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(Theme.ink)
                Text("\(ByteFormat.disk(state.selectedBytes)) selected of \(ByteFormat.disk(state.cleanTotalBytes))")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Theme.muted)
                    .monospacedDigit()
                let holders = state.cacheHolders
                if !holders.isEmpty {
                    HStack(spacing: 6) {
                        Text("\(names(holders)) holding cache")
                            .foregroundColor(Theme.muted)
                        Button("Quit") {
                            quitCandidates = holders
                            confirmQuit = true
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(Theme.reviewTint)
                        .disabled(state.busy)
                    }
                    .font(.system(size: 12, weight: .semibold))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .alert("Quit \(names(quitCandidates))?", isPresented: $confirmQuit) {
                Button("Quit and rescan") { Task { await state.quitAndRescan(quitCandidates) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Save your work first. Terminal windows and downloads in these apps will stop.")
            }

            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(CleanSection.allCases) { section in
                        let categories = state.cleanCategories.filter { CleanSection(category: $0.name) == section }
                        if !categories.isEmpty {
                            sectionCard(section, categories: categories, selected: selected)
                        }
                    }
                    if state.showAICleanup {
                        aiEntryCard
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }

            reviewFooter
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
        .padding(.horizontal, 8)
    }

    private func sectionCard(_ section: CleanSection, categories: [CleanCategory], selected: Binding<Set<String>>) -> some View {
        let paths = categories.flatMap { $0.selectable.map(\.path) }
        let picked = paths.filter { selected.wrappedValue.contains($0) }.count
        let total = categories.reduce(Int64(0)) { $0 + $1.byteSize }
        let chosen = categories.flatMap(\.items)
            .filter { selected.wrappedValue.contains($0.path) }
            .reduce(Int64(0)) { $0 + $1.byteSize }
        let isOpen = openSections.contains(section.id)
        let mark = picked == 0 ? "square" : (picked == paths.count ? "checkmark.square.fill" : "minus.square.fill")

        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button {
                    if picked == paths.count {
                        selected.wrappedValue.subtract(paths)
                    } else {
                        selected.wrappedValue.formUnion(paths)
                    }
                } label: {
                    Image(systemName: mark)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(picked == 0 ? Theme.muted : Theme.reviewTint)
                }
                .buttonStyle(.plain)
                .disabled(paths.isEmpty)
                .accessibilityLabel("Select \(section.title)")
                .accessibilityValue("\(picked) of \(paths.count) selected")

                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.88)) {
                        if isOpen { openSections.remove(section.id) } else { openSections.insert(section.id) }
                    }
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(section.title)
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(Theme.ink)
                            Text(section.note)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(Theme.muted)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        Text(picked == paths.count ? ByteFormat.disk(total) : "\(ByteFormat.disk(chosen)) / \(ByteFormat.disk(total))")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundColor(Theme.reviewTint)
                            .monospacedDigit()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(Theme.muted)
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            if isOpen {
                ForEach(categories) { cat in
                    Divider().background(Theme.line)
                    CleanCategoryRow(
                        category: cat,
                        selected: selected,
                        dark: Theme.useDark,
                        expanded: Binding(
                            get: { expanded.contains(cat.name) },
                            set: { on in
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.88)) {
                                    if on { expanded.insert(cat.name) } else { expanded.remove(cat.name) }
                                }
                            }
                        )
                    )
                }
            }
        }
        .background(Theme.surface)
        .overlay(alignment: .bottomLeading) {
            GeometryReader { geo in
                Rectangle()
                    .fill(section.color)
                    .frame(width: geo.size.width * CGFloat(total) / CGFloat(max(state.cleanTotalBytes, 1)), height: 3)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.line, lineWidth: 1)
        )
    }

    private var aiEntryCard: some View {
        Button {
            withAnimation { state.openAIReview() }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "sparkles")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Theme.accent)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 3) {
                    Text("AI Cleanup & Care")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Theme.ink)
                    Text("Old chats, worktrees, old versions and unused tools. Reviewed separately.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Theme.muted)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(Theme.muted)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Theme.line, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(state.busy)
    }

    private func names(_ apps: [NSRunningApplication]) -> String {
        ListFormatter.localizedString(byJoining: apps.compactMap(\.localizedName))
    }

    private var reviewFooter: some View {
        HStack(spacing: 12) {
            Text("\(state.selected.count) selected")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.ink)
                .monospacedDigit()

            Group {
                Button("All") { state.selectAllClean() }
                Button("None") { state.selected.removeAll() }
                Button("Recommended") { state.selectRecommendedClean() }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(Theme.muted)
            .buttonStyle(.plain)

            Spacer()

            Button {
                state.confirmTrash = true
            } label: {
                Text(state.selected.isEmpty ? "Delete permanently" : "Delete \(ByteFormat.disk(state.selectedBytes)) permanently")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(Theme.bg)
                    .monospacedDigit()
                    .padding(.horizontal, 28)
                    .padding(.vertical, 13)
                    .background(Theme.ink.opacity(state.selected.isEmpty ? 0.35 : 1))
                    .clipShape(Capsule())
            }
            .buttonStyle(PressableCapsuleStyle())
            .disabled(state.selected.isEmpty || state.busy)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}

/// AI Cleanup & Care (on-demand scan).
struct AICleanupView: View {
    @Environment(AppState.self) private var state

    private var bands: [(String, String, [ScanItem])] {
        let order = [("caches", "Caches & old versions"), ("sessions", "Sessions & worktrees"), ("idle", "Idle tools")]
        return order.compactMap { key, title in
            let items = state.aiItems.filter { ($0.category ?? "") == key }
            return items.isEmpty ? nil : (key, title, items)
        }
    }

    var body: some View {
        @Bindable var state = state
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("AI Cleanup & Care")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(Theme.Panel.ink)
                    Text("Caches checked by default · sessions & idle tools stay unchecked")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Theme.Panel.muted)
                }
                Spacer()
                Button {
                    withAnimation { state.closeAIReview() }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(Theme.Panel.muted)
                        .frame(width: 34, height: 34)
                        .background(Theme.Panel.surface)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 14)

            if state.aiItems.isEmpty && state.busy {
                ProgressView("Scanning AI data…")
                    .foregroundColor(Theme.Panel.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if state.aiItems.isEmpty {
                VStack(spacing: 12) {
                    Text("No AI data scanned yet")
                        .foregroundColor(Theme.Panel.muted)
                    Button("Scan AI data") { Task { await state.scanAI() } }
                        .buttonStyle(PrimaryButtonStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(bands, id: \.0) { key, title, items in
                            Text(title)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(Theme.Panel.ink)
                            ForEach(items) { item in
                                HStack(spacing: 10) {
                                    Button {
                                        if state.selected.contains(item.path) {
                                            state.selected.remove(item.path)
                                        } else {
                                            state.selected.insert(item.path)
                                        }
                                    } label: {
                                        Image(systemName: state.selected.contains(item.path) ? "checkmark.circle.fill" : "circle")
                                            .foregroundColor(state.selected.contains(item.path) ? Theme.Panel.link : Theme.Panel.muted)
                                    }
                                    .buttonStyle(.plain)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name).font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.Panel.ink)
                                        Text(item.explanation ?? item.path).font(.system(size: 10)).foregroundColor(Theme.Panel.muted).lineLimit(1)
                                            .help(item.path)
                                    }
                                    Spacer()
                                    Text(ByteFormat.disk(item.byteSize))
                                        .font(.system(size: 12, weight: .medium, design: .rounded))
                                        .foregroundColor(Theme.Panel.muted)
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                }
                HStack {
                    Button("Scan again") { Task { await state.scanAI() } }
                        .buttonStyle(SoftButtonStyle())
                        .disabled(state.busy)
                    Spacer()
                    Button {
                        state.confirmTrash = true
                    } label: {
                        Text("Clean selected · \(ByteFormat.disk(state.selectedBytes))")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(Theme.Panel.ctaInk)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11)
                            .background(state.selected.isEmpty ? Theme.Panel.surface2 : Theme.Panel.cta)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(PressableCapsuleStyle())
                    .disabled(state.selected.isEmpty || state.busy)
                }
                .padding(.top, 10)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Panel.bg)
    }
}

struct PressableCapsuleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct CleanCategoryRow: View {
    let category: CleanCategory
    @Binding var selected: Set<String>
    var dark = false
    @Binding var expanded: Bool

    private var ink: Color { Theme.ink }
    private var muted: Color { Theme.muted }
    private var check: Color { Theme.ink.opacity(0.85) }
    private var recommended: Bool {
        category.items.contains { $0.safety == "safe" }
    }

    private var selectablePaths: [String] { category.selectable.map(\.path) }
    private var selectedCount: Int { selectablePaths.filter { selected.contains($0) }.count }
    private var selectedBytes: Int64 {
        category.items.filter { selected.contains($0.path) }.reduce(0) { $0 + $1.byteSize }
    }

    private var triState: Bool? {
        if selectedCount == 0 { return false }
        if selectedCount == selectablePaths.count { return true }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    toggleCategory()
                } label: {
                    Image(systemName: circleCheckboxSymbol)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundColor(triState == false ? muted.opacity(0.55) : check)
                }
                .buttonStyle(.plain)
                .disabled(selectablePaths.isEmpty)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(category.name)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(ink)
                        if recommended {
                            Text("Recommended")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(Theme.ok)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .overlay(Capsule().stroke(Theme.ok.opacity(0.55), lineWidth: 1))
                        }
                    }
                    Text(category.blurb)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(muted)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Text(ByteFormat.disk(category.byteSize))
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundColor(ink)
                    .monospacedDigit()

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(muted)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
            }

            if expanded {
                Divider().background(Theme.line)
                ForEach(category.items) { item in
                    ItemRow(item: item, selected: $selected, dark: dark)
                    Divider().background(Theme.line)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(Color.clear)
        .animation(.spring(response: 0.35, dampingFraction: 0.88), value: expanded)
        .animation(.easeOut(duration: 0.2), value: selectedCount)
    }

    private var circleCheckboxSymbol: String {
        switch triState {
        case .some(true): return "checkmark.circle.fill"
        case .some(false): return "circle"
        case .none: return "circle.lefthalf.filled"
        }
    }

    private func toggleCategory() {
        if triState == true {
            for p in selectablePaths { selected.remove(p) }
        } else {
            for p in selectablePaths { selected.insert(p) }
        }
    }
}

struct SoftwareView: View {
    @Environment(AppState.self) private var state
    @State private var showSearch = false
    @State private var pulseAccent = false

    var body: some View {
        @Bindable var state = state
        VStack(alignment: .leading, spacing: 0) {
            appsChrome(selected: $state.selected, query: $state.appsQuery)

            Group {
                switch state.softwareSegment {
                case .uninstall:
                    uninstallList(selected: $state.selected)
                case .updates:
                    updatesList
                case .startup:
                    startupList
                case .caches, .leftovers, .orphans:
                    ItemTable(items: state.currentItems, selected: $state.selected)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.spring(response: 0.35, dampingFraction: 0.88), value: state.softwareSegment)

            if state.softwareSegment == .uninstall {
                uninstallFooter(selected: $state.selected)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pageEnter()
        .task {
            withAnimation(Theme.Motion.atmosphere) { pulseAccent = true }
            if !state.busy {
                await state.scan(quiet: !state.apps.isEmpty, force: true)
            }
        }
    }

    private func appsChrome(selected: Binding<Set<String>>, query: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
            HStack(spacing: 10) {
                HStack(spacing: 2) {
                ForEach(AppState.appsPrimarySegments) { s in
                    SegmentPill(
                        title: s.rawValue,
                        selected: state.softwareSegment == s
                    ) {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.88)) {
                                state.softwareSegment = s
                                state.selected.removeAll()
                            }
                            Task { await state.scan() }
                        }
                    }
                    Button {
                        Task { await state.scan(force: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Theme.Feature.apps)
                            .frame(width: 28, height: 28)
                            .rotationEffect(.degrees(state.busy ? 360 : 0))
                            .animation(
                                state.busy
                                    ? .linear(duration: 0.8).repeatForever(autoreverses: false)
                                    : .default,
                                value: state.busy
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(state.busy)
                    .help("Refresh")
                }
                .padding(3)
                .background(Theme.navTrack)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
                .shadow(color: Theme.Feature.apps.opacity(pulseAccent ? 0.12 : 0.03), radius: 8, y: 2)
                }

                Spacer()

                if state.softwareSegment == .uninstall || state.softwareSegment == .updates {
                    HStack(spacing: 10) {
                        ForEach(AppState.AppsSort.allCases) { sort in
                            Button {
                                state.appsSortReversed = state.appsSort == sort && !state.appsSortReversed
                                state.appsSort = sort
                            } label: {
                                HStack(spacing: 3) {
                                    Text(sort.rawValue)
                                    if state.appsSort == sort {
                                        Image(systemName: state.appsSortReversed ? "arrow.down" : "arrow.up")
                                            .font(.system(size: 9, weight: .bold))
                                    }
                                }
                                .font(.system(size: 12, weight: state.appsSort == sort ? .bold : .medium))
                                .foregroundColor(state.appsSort == sort ? Theme.ink : Theme.muted)
                            }
                            .buttonStyle(.plain)
                        }
                        Button {
                            withAnimation { showSearch.toggle() }
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(showSearch || !state.appsQuery.isEmpty ? Theme.ink : Theme.muted)
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut("f")
                        .help("Search (⌘F)")
                    }
                } else if state.softwareSegment == .startup {
                    HStack(spacing: 8) {
                        Text("Filter")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Theme.muted)
                        Button {
                            withAnimation { showSearch.toggle() }
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(showSearch || !state.appsQuery.isEmpty ? Theme.ink : Theme.muted)
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut("f")
                        .help("Search (⌘F)")
                    }
                }
            }

            if showSearch, state.softwareSegment == .uninstall || state.softwareSegment == .startup || state.softwareSegment == .updates {
                TextField(state.softwareSegment == .startup ? "Filter startup items" : "Search apps", text: query)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Theme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Theme.line, lineWidth: 1)
                    )
            }

            if state.softwareSegment == .uninstall {
                let total = state.apps.reduce(Int64(0)) { $0 + ($1.appBytes ?? $1.byteSize) }
                Text("Installed Apps  \(state.sortedApps.count) apps · \(ByteFormat.string(total))")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Theme.Feature.apps.opacity(0.85))
            }
        }
        .padding(.bottom, 10)
    }

    private func uninstallList(selected: Binding<Set<String>>) -> some View {
        Group {
            if state.sortedApps.isEmpty {
                EmptyState(
                    title: state.busy ? "Scanning apps…" : "No apps found",
                    systemImage: "square.grid.2x2",
                    message: "Scan /Applications to list installed apps and leftovers."
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(state.sortedApps.enumerated()), id: \.element.id) { idx, app in
                            AppsUninstallRow(app: app, selected: selected, alsoRemoveData: state.alsoRemoveData)
                                .transition(.opacity.combined(with: .offset(y: 8)))
                                .animation(
                                    .spring(response: 0.4, dampingFraction: 0.88).delay(Double(idx) * 0.025),
                                    value: state.sortedApps.count
                                )
                        }
                    }
                }
            }
        }
    }

    private func uninstallFooter(selected: Binding<Set<String>>) -> some View {
        let picked = state.apps.filter { selected.wrappedValue.contains($0.path) }
        let title: String = {
            if picked.isEmpty { return "No apps selected" }
            if picked.count == 1 { return picked[0].name }
            return "\(picked[0].name) +\(picked.count - 1)"
        }()

        return HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(title) · \(picked.count) app\(picked.count == 1 ? "" : "s") · \(ByteFormat.string(state.uninstallSelectedBytes))")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.ink)
                HStack(spacing: 12) {
                    Button {
                        state.alsoRemoveData.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: state.alsoRemoveData ? "checkmark.square.fill" : "square")
                            Text("Also remove data")
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.Feature.apps)
                    }
                    .buttonStyle(.plain)

                    Button("Clear selection") {
                        selected.wrappedValue.removeAll()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.muted)
                    .disabled(picked.isEmpty)
                }
            }

            Spacer()

            Button {
                state.confirmTrash = true
            } label: {
                Text(picked.isEmpty ? "Remove" : "Remove \(picked.count)")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(Theme.Panel.ctaInk)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 12)
                    .background(picked.isEmpty ? Theme.surface2 : Theme.Panel.cta)
                    .clipShape(Capsule())
                    .shadow(color: Color.white.opacity(picked.isEmpty ? 0 : 0.18), radius: 16, y: 4)
            }
            .buttonStyle(.plain)
            .disabled(picked.isEmpty || state.busy)
        }
        .padding(.top, 14)
        .padding(.bottom, 4)
    }

    private var updatesList: some View {
        let q = state.appsQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let inApp = state.updatesInApp.filter { q.isEmpty || $0.name.lowercased().contains(q) }
        let outside = state.updatesOutside.filter { q.isEmpty || $0.name.lowercased().contains(q) }
        let current = state.upToDateApps.filter { q.isEmpty || $0.name.lowercased().contains(q) }

        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if !inApp.isEmpty {
                    HStack {
                        appsSectionHeader("Update in CleanMac", count: inApp.count)
                        Spacer()
                        // Updates exactly the rows shown, so ignored and filtered-out ones stay put.
                        Button("Update All") { state.updateAll(inApp) }
                            .buttonStyle(SoftButtonStyle())
                    }
                    ForEach(inApp) { u in
                        AppsUpdateRow(item: u)
                    }
                }
                if !outside.isEmpty {
                    appsSectionHeader("Finish Outside CleanMac", count: outside.count)
                    ForEach(outside) { u in
                        AppsUpdateRow(item: u)
                    }
                }
                if !current.isEmpty {
                    appsSectionHeader("Up to Date Apps", count: current.count)
                    ForEach(current) { app in
                        AppsUpToDateRow(app: app)
                    }
                }
                if inApp.isEmpty, outside.isEmpty, current.isEmpty {
                    EmptyState(
                        title: state.busy ? "Checking…" : "No updates",
                        systemImage: "arrow.triangle.2.circlepath",
                        message: "Homebrew outdated apps and up-to-date installs appear here."
                    )
                }
            }
        }
        .task {
            if state.apps.isEmpty { await state.scanAppsQuiet() }
        }
    }

    private var startupList: some View {
        let q = state.appsQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let items = state.startupItems.filter {
            q.isEmpty || $0.name.lowercased().contains(q) || $0.detail?.lowercased().contains(q) == true
        }
        let login = items.filter { $0.kind == "login-item" }
        let background = items.filter { $0.kind == "background-item" }
        let services = items.filter { $0.kind == "launch-agent" || $0.kind == "launch-daemon" }

        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if !login.isEmpty {
                    appsSectionHeader("Login items", count: login.count)
                    ForEach(login) { s in
                        AppsStartupRow(item: s)
                    }
                }
                if !background.isEmpty {
                    appsSectionHeader("Allow in the background", count: background.count)
                    ForEach(background) { s in
                        AppsStartupRow(item: s)
                    }
                }
                if !services.isEmpty {
                    appsSectionHeader("Background services", count: services.count)
                    ForEach(services) { s in
                        AppsStartupRow(item: s)
                    }
                }
                if login.isEmpty, background.isEmpty, services.isEmpty {
                    EmptyState(
                        title: state.busy ? "Scanning…" : "No startup items",
                        systemImage: "power",
                        message: "Login items and LaunchAgents appear here."
                    )
                }
            }
        }
    }

    private func appsSectionHeader(_ title: String, count: Int) -> some View {
        Text("\(title)  \(count)")
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(Theme.muted)
            .padding(.top, 4)
    }
}

struct AppsUpdateRow: View {
    @Environment(AppState.self) private var state
    let item: UpdateItem

    private var sourceLabel: String {
        switch item.source {
        case "mas": return "App Store"
        case "homebrew-cask", "homebrew-formula": return "Homebrew"
        default: return "Website"
        }
    }

    private var versionLine: String? {
        if let c = item.current, let l = item.latest, !c.isEmpty, !l.isEmpty {
            return "\(c) -> \(l)"
        }
        return item.latest ?? item.detail
    }

    private var actionTitle: String {
        if item.source == "mas" || (item.group ?? "") == "outside" { return "Download" }
        return "Update"
    }

    private var iconPath: String? {
        state.apps.first { $0.name.localizedCaseInsensitiveCompare(item.name) == .orderedSame }?.path
            ?? state.apps.first { $0.name.lowercased().contains(item.name.lowercased()) }?.path
    }

    var body: some View {
        HStack(spacing: 12) {
            appIcon
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Theme.ink)
                    Text(sourceLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(Theme.muted)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Theme.surface2)
                        .clipShape(Capsule())
                }
                if let versionLine {
                    Text(versionLine)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundColor(Theme.danger)
                }
            }
            Spacer()
            Button("Ignore Updates") { state.ignoreUpdate(item) }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Theme.muted)
            Button(actionTitle) { state.openUpdate(item) }
                .buttonStyle(SoftButtonStyle())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.surface.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private var appIcon: some View {
        if let path = iconPath {
            Image(nsImage: AppMeta.icon(path))
                .resizable()
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.surface2)
                .frame(width: 36, height: 36)
                .overlay {
                    Image(systemName: "arrow.down.circle")
                        .foregroundColor(Theme.muted)
                }
        }
    }
}

struct AppsUpToDateRow: View {
    let app: ScanItem

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: AppMeta.icon(app.path))
                .resizable()
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Theme.ink)
                Text("\(AppMeta.version(app.path) ?? "—") · \(ByteFormat.string(app.appBytes ?? app.byteSize)) · \(AppMeta.relative(AppMeta.lastUsed(app.path)).replacingOccurrences(of: "active ", with: "opened "))")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Theme.muted)
                    .lineLimit(1)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

struct AppsStartupRow: View {
    @Environment(AppState.self) private var state
    let item: StartupItem

    private var canToggle: Bool { !item.path.hasPrefix("login:") }

    var body: some View {
        HStack(spacing: 12) {
            startupIcon
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Theme.ink)
                    .lineLimit(1)
                Text(item.detail ?? item.kind)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Theme.muted)
                    .lineLimit(1)
            }
            Spacer()
            if item.viewOnly == true {
                Text("View only")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Theme.muted)
            } else {
            Toggle("", isOn: Binding(
                get: { item.enabled },
                set: { on in
                    guard canToggle else { return }
                    Task { await state.setStartup(path: item.path, enabled: on) }
                }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
            .disabled(!canToggle)
            .opacity(canToggle ? 1 : 0.45)
            .help(canToggle ? "Enable or disable" : "Manage in System Settings → Login Items")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var startupIcon: some View {
        let appPath = state.apps.first {
            item.name.localizedCaseInsensitiveContains($0.name) || $0.name.localizedCaseInsensitiveContains(item.name)
        }?.path
        if let appPath {
            Image(nsImage: AppMeta.icon(appPath))
                .resizable()
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.surface2)
                .frame(width: 36, height: 36)
                .overlay {
                    Image(systemName: item.kind == "login-item" ? "person.crop.circle" : "gearshape.fill")
                        .foregroundColor(Theme.muted)
                }
        }
    }
}

struct AppsUninstallRow: View {
    let app: ScanItem
    @Binding var selected: Set<String>
    var alsoRemoveData: Bool

    private var isOn: Binding<Bool> {
        Binding(
            get: { selected.contains(app.path) },
            set: { on in
                if on { selected.insert(app.path) } else { selected.remove(app.path) }
            }
        )
    }

    private var appBytes: Int64 { app.appBytes ?? app.byteSize }

    private var running: Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.path == app.path }
    }

    private var metaLine: String {
        var parts = [AppMeta.version(app.path) ?? "—", ByteFormat.string(appBytes)]
        if let data = app.leftoverBytes, data > 0 {
            parts.append("\(alsoRemoveData ? "+" : "")\(ByteFormat.string(data)) data")
        }
        return parts.joined(separator: "   ")
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: AppMeta.icon(app.path))
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 3) {
                Text(app.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.ink)
                HStack(spacing: 4) {
                    Text(metaLine + "  ").foregroundColor(Theme.muted)
                    if running {
                        Text("active now").foregroundColor(Theme.ok)
                    } else {
                        Text(AppMeta.relative(AppMeta.lastUsed(app.path))).foregroundColor(Theme.muted)
                    }
                }
                .font(.system(size: 11, weight: .medium))
            }
            .lineLimit(1)

            Spacer(minLength: 8)

            CheckMark(isOn: isOn, disabled: false, accent: Theme.Feature.apps)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(selected.contains(app.path) ? Theme.Feature.apps.opacity(0.16) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { isOn.wrappedValue.toggle() }
    }
}

struct AppsView: View {
    var body: some View { SoftwareView() }
}

struct AnalyzeView: View {
    @Environment(AppState.self) private var state
    @State private var spin = false
    @State private var started = false

    private var children: [TreeNode] {
        (state.treemap?.children ?? []).sorted { $0.byteSize > $1.byteSize }
    }

    private var folderBytes: Int64 {
        state.treemap?.byteSize ?? children.reduce(0) { $0 + $1.byteSize }
    }

    var body: some View {
        if !started && state.treemap == nil && state.overview == nil {
            landing
        } else {
            explorer
        }
    }

    private var landing: some View {
        VStack(spacing: 24) {
            GlobeView(style: .dune, size: 230)
            Text("Every folder has a weight.\nFind the heavy ones.")
                .font(.system(size: 15, weight: .medium, design: .serif))
                .multilineTextAlignment(.center)
                .lineSpacing(6)
                .foregroundColor(Theme.ink.opacity(0.75))
            Button {
                started = true
                state.analyzeSegment = .map
                Task { await state.scan() }
            } label: {
                Text("Map your disk").frame(minWidth: 200)
            }
            .buttonStyle(HeroButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pageEnter()
    }

    private var explorer: some View {
        @Bindable var state = state
        return         VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 2) {
                ForEach(AppState.AnalyzeSegment.allCases) { s in
                    SegmentPill(
                        title: s.rawValue,
                        selected: state.analyzeSegment == s,
                        accent: Theme.Feature.analyze
                    ) {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.88)) {
                            state.analyzeSegment = s
                            state.selected.removeAll()
                        }
                        Task { await state.scan() }
                    }
                }
                Spacer(minLength: 8)
                Button {
                    Task { await state.scan(force: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.Feature.analyze)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .disabled(state.busy)
                .help("Refresh")
            }
            .padding(3)
            .background(Theme.navTrack)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Theme.line, lineWidth: 1))

            Group {
                switch state.analyzeSegment {
                case .overview:
                    OverviewPane(overview: state.overview)
                case .map:
                    HStack(spacing: 14) {
                        analyzeSidebar
                        analyzeMain
                    }
                case .large:
                    VStack(spacing: 8) {
                        HStack(spacing: 12) {
                            Picker("Type", selection: $state.largeKind) {
                                ForEach(FileKind.allCases) { Text($0.rawValue).tag($0) }
                            }
                            .fixedSize()
                            Toggle("Not changed in over a year", isOn: $state.largeOldOnly)
                            Spacer()
                            Text("\(state.filteredLarge.count) files · \(ByteFormat.disk(state.filteredLarge.reduce(0) { $0 + $1.byteSize }))")
                                .foregroundColor(Theme.muted)
                                .monospacedDigit()
                        }
                        .font(.system(size: 12, weight: .medium))
                        ItemTable(items: state.filteredLarge, selected: $state.selected)
                        Text("Docker, Ollama and Xcode simulator data is best removed with those tools: docker system df, ollama list, Xcode → Settings → Components.")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                case .dupes:
                    DupesPane(groups: state.dupes, selected: $state.selected)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.spring(response: 0.35, dampingFraction: 0.88), value: state.analyzeSegment)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pageEnter()
        .task {
            withAnimation(.linear(duration: 18).repeatForever(autoreverses: false)) { spin = true }
        }
    }

    private var analyzeSidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Spacer()
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Theme.Feature.analyze.opacity(state.busy ? 0.45 : 0.28),
                                    Theme.Feature.surface2(for: .analyze),
                                ],
                                center: .center,
                                startRadius: 8,
                                endRadius: 48
                            )
                        )
                        .frame(width: 88, height: 88)
                        .scaleEffect(state.busy ? 1.06 : 1)
                        .animation(
                            state.busy
                                ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true)
                                : .spring(response: 0.4, dampingFraction: 0.85),
                            value: state.busy
                        )
                    Image(systemName: Theme.Feature.icon(for: .analyze))
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundColor(Theme.Feature.analyze)
                        .rotationEffect(.degrees(state.busy && spin ? 12 : 0))
                }
                Spacer()
            }
            .padding(.top, 8)

            Text("\(children.count) items, \(ByteFormat.disk(folderBytes))")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.ink)
                .frame(maxWidth: .infinity)

            Text("Current Folder")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(Theme.muted)
                .padding(.top, 4)

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(children) { child in
                        Button {
                            state.analyzeSelectedPath = child.path
                            if child.isDirectory == true {
                                state.treemapPath = child.path
                                Task { await state.scan(force: true) }
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: child.isDirectory == true ? "folder.fill" : "doc.fill")
                                    .font(.system(size: 13))
                                    .foregroundColor(Theme.Feature.analyze)
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(child.name)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(Theme.ink)
                                        .lineLimit(1)
                                    HStack(spacing: 4) {
                                        Text(ByteFormat.disk(child.byteSize))
                                            .foregroundColor(Theme.muted)
                                        if let g = GrowthLabel.text(child) {
                                            Text(g).foregroundColor(Dash.amber)
                                        }
                                    }
                                    .font(.system(size: 11, weight: .medium, design: .rounded))
                                    .help(GrowthLabel.since(state.treemap?.comparedAt))
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(Theme.muted.opacity(0.7))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(state.analyzeSelectedPath == child.path
                                          ? Theme.Feature.analyze.opacity(0.22) : Color.clear)
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Open") { state.reveal(child.path) }
                            if child.isDirectory == true {
                                Button("Open in Analyze") {
                                    state.treemapPath = child.path
                                    Task { await state.scan(force: true) }
                                }
                            }
                            Button("Move to Trash", role: .destructive) {
                                state.selected = [child.path]
                                state.confirmTrash = true
                            }
                        }
                    }
                }
            }

            Text("Right-click: Open / Trash")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(Theme.muted)
                .padding(.bottom, 4)
        }
        .padding(14)
        .frame(width: 240)
        .background(Theme.Feature.surface(for: .analyze))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.Feature.analyze.opacity(0.22), lineWidth: 1)
        )
    }

    private var analyzeMain: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                breadcrumbBar
                Spacer(minLength: 8)
                diskMeter
                Button {
                    Task { await state.scan(force: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.muted)
                        .frame(width: 30, height: 30)
                        .background(Theme.Feature.surface2(for: .analyze))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(state.busy)
                .help("Refresh")
            }

            if state.treemap == nil {
                EmptyState(
                    title: state.busy ? "Scanning disk…" : "Disk map",
                    systemImage: "square.grid.3x3",
                    message: "Scan to map folder sizes."
                )
            } else if children.isEmpty {
                EmptyState(title: "Empty folder", systemImage: "folder", message: "No measurable items here.")
            } else {
                TreemapCanvas(nodes: children, selectedPath: state.analyzeSelectedPath) { node in
                    state.analyzeSelectedPath = node.path
                    if node.isDirectory == true {
                        state.treemapPath = node.path
                        Task { await state.scan(force: true) }
                    } else {
                        state.reveal(node.path)
                    }
                } onContextReveal: { node in
                    state.reveal(node.path)
                } onContextTrash: { node in
                    state.selected = [node.path]
                    state.confirmTrash = true
                }
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                .animation(.spring(response: 0.4, dampingFraction: 0.86), value: state.treemapPath)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Feature.surface(for: .analyze))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.Feature.analyze.opacity(0.22), lineWidth: 1)
        )
    }

    private var breadcrumbBar: some View {
        let crumbs = Self.breadcrumbs(for: state.treemapPath)
        return HStack(spacing: 6) {
            ForEach(Array(crumbs.enumerated()), id: \.offset) { idx, crumb in
                if idx > 0 {
                    Text(">")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Theme.muted.opacity(0.6))
                }
                Button(crumb.name) {
                    state.treemapPath = crumb.path
                    Task { await state.scan(force: true) }
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: idx == crumbs.count - 1 ? .bold : .medium))
                .foregroundColor(idx == crumbs.count - 1 ? Theme.ink : Theme.muted)
            }
        }
        .lineLimit(1)
    }

    private var diskMeter: some View {
        let used = state.overview?.usedBytes ?? 0
        let total = max(state.overview?.totalBytes ?? 1, 1)
        let folder = folderBytes
        return HStack(spacing: 8) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.Feature.surface2(for: .analyze))
                    Capsule()
                        .fill(Theme.Feature.analyze.opacity(0.85))
                        .frame(width: max(4, geo.size.width * CGFloat(used) / CGFloat(total)))
                }
            }
            .frame(width: 72, height: 6)
            Text("Files \(ByteFormat.disk(folder)) · Used \(ByteFormat.disk(used)) / \(ByteFormat.disk(total))")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(Theme.muted)
                .lineLimit(1)
        }
    }

    private static func breadcrumbs(for path: String) -> [(name: String, path: String)] {
        let home = NSHomeDirectory()
        var crumbs: [(String, String)] = []
        if path == "/" {
            return [("Whole Disk", "/")]
        }
        if path.hasPrefix(home) {
            crumbs.append(("Home", home))
            let rest = String(path.dropFirst(home.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !rest.isEmpty {
                var cur = home
                for part in rest.split(separator: "/") {
                    cur = (cur as NSString).appendingPathComponent(String(part))
                    crumbs.append((String(part), cur))
                }
            }
            return crumbs
        }
        crumbs.append(("Whole Disk", "/"))
        var cur = ""
        for part in path.split(separator: "/") {
            cur += "/" + part
            crumbs.append((String(part), cur))
        }
        return crumbs
    }
}

struct TreemapCanvas: View {
    let nodes: [TreeNode]
    var selectedPath: String?
    var onOpen: (TreeNode) -> Void
    var onContextReveal: (TreeNode) -> Void
    var onContextTrash: (TreeNode) -> Void

    private let palette: [Color] = [
        Color(red: 0.83, green: 0.72, blue: 0.55),
        Color(red: 0.72, green: 0.58, blue: 0.42),
        Color(red: 0.78, green: 0.45, blue: 0.32),
        Color(red: 0.86, green: 0.70, blue: 0.38),
        Color(red: 0.55, green: 0.50, blue: 0.44),
    ]

    var body: some View {
        GeometryReader { geo in
            let total = max(nodes.reduce(Int64(0)) { $0 + $1.byteSize }, 1)
            let primary = nodes.first
            let rest = Array(nodes.dropFirst().prefix(4))
            let otherCount = max(0, nodes.count - 1 - rest.count)
            let otherBytes = nodes.dropFirst().dropFirst(rest.count).reduce(Int64(0)) { $0 + $1.byteSize }
            let rightW = geo.size.width * 0.38
            let leftW = geo.size.width - rightW - 8

            HStack(alignment: .top, spacing: 8) {
                if let primary {
                    tile(primary, color: palette[0], selected: selectedPath == primary.path)
                        .frame(width: leftW, height: geo.size.height)
                }
                VStack(spacing: 8) {
                    ForEach(Array(rest.enumerated()), id: \.element.id) { idx, node in
                        tile(node, color: palette[(idx + 1) % palette.count], selected: selectedPath == node.path)
                            .frame(maxHeight: .infinity)
                    }
                    if otherCount > 0 {
                        otherTile(count: otherCount, bytes: otherBytes, color: palette[4])
                            .frame(maxHeight: .infinity)
                    }
                }
                .frame(width: rightW, height: geo.size.height)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .opacity(total > 0 ? 1 : 0.5)
        }
    }

    private func tile(_ node: TreeNode, color: Color, selected: Bool) -> some View {
        Button {
            onOpen(node)
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(color.opacity(selected ? 1 : 0.92))
                VStack(spacing: 8) {
                    Image(systemName: node.isDirectory == true ? "folder.fill" : "doc.fill")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundColor(Theme.ink.opacity(0.75))
                    Text(node.name)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Theme.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    Text(ByteFormat.disk(node.byteSize))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundColor(Theme.ink.opacity(0.7))
                    if let g = GrowthLabel.text(node) {
                        Text(g)
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundColor(Theme.ink.opacity(0.85))
                    }
                }
                .padding(12)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Open") { onContextReveal(node) }
            Button("Move to Trash", role: .destructive) { onContextTrash(node) }
        }
    }

    private func otherTile(count: Int, bytes: Int64, color: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(color.opacity(0.85))
            VStack(spacing: 8) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 20))
                    .foregroundColor(Theme.ink.opacity(0.7))
                Text("\(count) items")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(Theme.ink)
                Text(ByteFormat.disk(bytes))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundColor(Theme.ink.opacity(0.7))
            }
        }
    }
}

struct OverviewPane: View {
    let overview: OverviewResponse?

    var body: some View {
        if let o = overview {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        metricCard("Used", ByteFormat.disk(o.usedBytes))
                        metricCard("Free", ByteFormat.disk(o.freeBytes))
                        metricCard("Total", ByteFormat.disk(o.totalBytes))
                    }
                    VStack(spacing: 0) {
                        ForEach(["apps", "documents", "caches", "other"], id: \.self) { key in
                            HStack {
                                Text(key.capitalized)
                                    .foregroundColor(Theme.ink)
                                Spacer()
                                Text(ByteFormat.string(o.categoryBytes[key] ?? 0))
                                    .foregroundColor(Theme.muted)
                                    .monospacedDigit()
                            }
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            if key != "other" {
                                Divider().background(Theme.line)
                            }
                        }
                    }
                    .background(Theme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Theme.line, lineWidth: 1)
                    )

                    Text("Top folders")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundColor(Theme.muted)
                    VStack(spacing: 0) {
                        ForEach(o.topFolders) { f in
                            HStack {
                                Text(f.name).foregroundColor(Theme.ink)
                                Spacer()
                                Text(ByteFormat.string(f.byteSize))
                                    .foregroundColor(Theme.muted)
                                    .monospacedDigit()
                            }
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            Divider().background(Theme.line)
                        }
                    }
                    .background(Theme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        } else {
            EmptyState(
                title: "Disk map",
                systemImage: "internaldrive",
                message: "Scan to see volume usage and top folders."
            )
        }
    }

    private func metricCard(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundColor(Theme.muted)
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundColor(Theme.ink)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.line, lineWidth: 1)
        )
    }
}

struct DupesPane: View {
    let groups: [DupeGroup]
    @Binding var selected: Set<String>

    var body: some View {
        if groups.isEmpty {
            EmptyState(title: "No duplicates", systemImage: "doc.on.doc", message: "Scan to find duplicate files.")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(groups) { g in
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(ByteFormat.string(g.byteSize)) · reclaim \(ByteFormat.string(g.reclaimableBytes))")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundColor(Theme.muted)
                            ForEach(g.files) { f in
                                ItemRow(item: f, selected: $selected)
                            }
                        }
                        .padding(12)
                        .background(Theme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Theme.line, lineWidth: 1)
                        )
                    }
                }
            }
        }
    }
}

struct ItemTable: View {
    let items: [ScanItem]
    @Binding var selected: Set<String>

    var body: some View {
        if items.isEmpty {
            EmptyState(title: "Nothing yet", systemImage: "tray", message: "Run a scan to populate this list.")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        ItemRow(item: item, selected: $selected)
                        Divider().background(Theme.line)
                    }
                }
                .background(Theme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.line, lineWidth: 1)
                )
            }
        }
    }
}

struct ItemRow: View {
    let item: ScanItem
    @Binding var selected: Set<String>
    var dark = false
    @Environment(AppState.self) private var state

    private var ink: Color { dark ? Theme.Panel.ink : Theme.ink }
    private var muted: Color { dark ? Theme.Panel.muted : Theme.muted }

    private var isOn: Binding<Bool> {
        Binding(
            get: { selected.contains(item.path) },
            set: { on in
                if on { selected.insert(item.path) } else { selected.remove(item.path) }
            }
        )
    }

    private var blocked: Bool {
        item.safety == "blocked" || Safety.isBlocked(item.path)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            CheckMark(isOn: isOn, disabled: blocked, accent: dark ? Theme.Panel.link : Theme.Feature.apps)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(ink)
                    .lineLimit(1)
                Text(item.explanation ?? item.path)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)

            SafetyBadge(safety: item.safety)
            if item.isCacheLeftover {
                Text("CACHE")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(dark ? Theme.Panel.ctaInk : Theme.ink)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(dark ? Theme.Panel.link : Theme.accent)
                    .clipShape(Capsule())
            }

            Text(ByteFormat.string(item.byteSize))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundColor(ink)
                .monospacedDigit()
                .frame(width: 68, alignment: .trailing)
                .fixedSize()

            Button("Reveal") { state.reveal(item.path) }
                .buttonStyle(SoftButtonStyle())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .background(selected.contains(item.path)
            ? (dark ? Theme.Panel.link.opacity(0.18) : Theme.accentSoft)
            : Color.clear)
    }
}

struct EmptyState: View {
    let title: String
    let systemImage: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 36, weight: .light))
                .foregroundColor(Theme.accent)
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(Theme.ink)
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Theme.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
        .background(Theme.surface.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.line, lineWidth: 1)
        )
    }
}

/// "+1.2 GB" for children that grew at least 1 MB since the baseline scan.
enum GrowthLabel {
    static func text(_ node: TreeNode) -> String? {
        guard let g = node.grew, g >= 1_000_000 else { return nil }
        return "+" + ByteFormat.disk(g)
    }

    static func since(_ at: Int64?) -> String {
        guard let at else { return "Growth appears after a second scan of this folder." }
        let d = Date(timeIntervalSince1970: TimeInterval(at))
        return "Growth compared with the scan from " + d.formatted(date: .abbreviated, time: .shortened)
    }
}
