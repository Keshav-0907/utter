import AppKit
import Charts
import SwiftUI

// Design rules for this window (from Apple's Liquid Glass guidance):
// glass is for the navigation layer only (the system sidebar and toolbar provide it);
// content sits on solid system surfaces, uses the user's accent colour, and no decoration.
// Every page uses the same section header, the same grouped surface and the same status
// language (a dot or a small spinner, then a few words), so they read as one app.

extension View {
    /// The quiet grouped surface System Settings uses for related content.
    func grouped(padding: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// A section title that matches the headers of the grouped forms on the other pages.
struct SectionHeader<Accessory: View>: View {
    let title: String
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.headline)
            Spacer(minLength: 8)
            accessory.font(.callout).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
    }
}

extension SectionHeader where Accessory == EmptyView {
    init(_ title: String) {
        self.init(title: title) { EmptyView() }
    }
}

func plural(_ count: Int, _ word: String) -> String {
    "\(count.formatted()) \(word)\(count == 1 ? "" : "s")"
}

// MARK: - Status

/// A coloured dot (or a small spinner while something loads) followed by a short label.
struct StatusLabel: View {
    enum Tone { case ok, busy, warning, off, problem }

    let tone: Tone
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if tone == .busy {
                    ProgressView().controlSize(.mini)
                } else {
                    Circle().fill(color).frame(width: 7, height: 7)
                }
            }
            .frame(width: 12, height: 12)
            Text(text).lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch tone {
        case .ok: .green
        case .busy, .warning: .orange
        case .off: Color(nsColor: .tertiaryLabelColor)
        case .problem: .red
        }
    }
}

@MainActor
extension AppState {
    var engineName: String { EngineRegistry.engine(id: engineID).displayName }

    var engineTone: StatusLabel.Tone {
        if engineReady { return .ok }
        if engineUnloaded { return .off }
        return engineStatus.hasPrefix("Could not") ? .problem : .busy
    }
}

@MainActor
extension CleanupManager {
    var tone: StatusLabel.Tone {
        if !isUsable(choice) || !enabled { return .off }
        if lastError != nil { return .problem }
        return isLoadingModel ? .busy : .ok
    }

    var shortStatus: String {
        if !isUsable(choice) { return "Not set up" }
        if !enabled { return "Off" }
        if lastError != nil { return "Could not load" }
        return isLoadingModel ? "Loading…" : "On"
    }
}

// MARK: - Home

/// A key that visibly presses down while you dictate.
private struct Keycap: View {
    let choice: HotkeyChoice
    let pressed: Bool

    private var name: String {
        switch choice {
        case .rightOption: "option"
        case .rightCommand: "command"
        case .fn: "globe"
        }
    }

    var body: some View {
        VStack(spacing: 3) {
            if choice == .fn {
                Image(systemName: "globe").font(.system(size: 20, weight: .regular))
            } else {
                Text(choice.symbol).font(.system(size: 22, weight: .regular))
            }
            Text(choice == .fn ? "fn" : name).font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(pressed ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .frame(width: 64, height: 60)
        .background {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(pressed ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color(nsColor: .controlBackgroundColor)))
                .shadow(color: .black.opacity(pressed ? 0.05 : 0.16), radius: pressed ? 0.5 : 1.5, y: pressed ? 0.5 : 1.5)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: pressed ? 0 : 1)
        }
        .offset(y: pressed ? 2 : 0)
        .animation(.easeOut(duration: 0.1), value: pressed)
        .accessibilityLabel(choice.title)
    }
}

struct StatTile: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 24, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .grouped(padding: 14)
        .accessibilityElement(children: .combine)
    }
}

/// One of the two "what is set up" cards on Home. Clicking it opens the page that changes it.
struct StatusCard: View {
    let title: String
    let value: String
    let tone: StatusLabel.Tone
    let status: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline).foregroundStyle(.secondary)
                    Text(value).font(.body.weight(.medium)).lineLimit(1)
                    StatusLabel(tone: tone, text: status)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .grouped(padding: 14)
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.04 : 0))
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A copy button that briefly turns into a checkmark.
private struct CopyButton: View {
    let copy: () -> Void
    @State private var copied = false

    var body: some View {
        Button {
            copy()
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 16, height: 16)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(copied ? AnyShapeStyle(Color.green) : AnyShapeStyle(.secondary))
        .help("Copy")
        .accessibilityLabel(copied ? "Copied" : "Copy")
    }
}

private struct HomeView: View {
    @ObservedObject var state: AppState
    @ObservedObject var cleanup: CleanupManager
    let open: (Page) -> Void
    @State private var scratch = ""
    @State private var confirmReset = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if !state.permissionsOK { setup }
                hero
                status
                InsightsSection(state: state, confirmReset: $confirmReset)
                if state.history.count < 3 { tryIt } else { recent }
            }
            .padding(.horizontal, 28)
            .padding(.top, 20)
            .padding(.bottom, 28)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Home")
        .confirmationDialog("Reset all statistics?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { state.resetStats() }
        } message: {
            Text("Word counts, pace and streak start again from zero. History is kept.")
        }
    }

    private var hero: some View {
        HStack(spacing: 18) {
            Keycap(choice: state.hotkey, pressed: state.isRecording)
            VStack(alignment: .leading, spacing: 4) {
                Text(state.isRecording
                    ? (state.isLocked ? "Listening hands-free" : "Listening…")
                    : "Hold \(state.hotkey.title) to dictate")
                    .font(.title2.weight(.semibold))
                Text(heroDetail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 4)
    }

    private var heroDetail: String {
        if state.isRecording {
            return state.isLocked ? "Tap \(state.hotkey.title) to insert, or press Esc to cancel." : "Release to insert, or press Esc to cancel."
        }
        return state.doubleTapLock
            ? "Release to insert the text at your cursor. Double-tap to keep listening without holding."
            : "Release to insert the text at your cursor."
    }

    private var status: some View {
        HStack(spacing: 12) {
            StatusCard(
                title: "Speech model",
                value: state.engineName,
                tone: state.engineTone,
                status: state.engineReady ? "Ready" : state.engineStatus,
                action: {
                    state.modelsTab = .speech
                    open(.models)
                }
            )
            StatusCard(
                title: "AI cleanup",
                value: cleanup.isUsable(cleanup.choice) ? cleanup.choiceName : "No model chosen",
                tone: cleanup.tone,
                status: cleanup.shortStatus,
                action: {
                    state.modelsTab = .cleanup
                    open(.models)
                }
            )
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Recent") {
                Button("Show All") { open(.history) }.buttonStyle(.link)
            }
            VStack(spacing: 0) {
                let items = Array(state.history.prefix(3))
                ForEach(items) { entry in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(entry.text).lineLimit(2)
                        Spacer(minLength: 8)
                        Text(entry.date.formatted(Calendar.current.isDateInToday(entry.date)
                            ? .dateTime.hour().minute()
                            : .dateTime.month(.abbreviated).day()))
                            .font(.callout)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .fixedSize()
                        CopyButton { state.copy(entry.text) }
                    }
                    .padding(.vertical, 11)
                    .padding(.horizontal, 16)
                    if entry.id != items.last?.id { Divider().padding(.leading, 16) }
                }
            }
            .grouped(padding: 0)
        }
    }

    private var tryIt: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Try it")
            ZStack(alignment: .topLeading) {
                TextEditor(text: $scratch)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                if scratch.isEmpty {
                    Text("Click here, hold \(state.hotkey.title), and say something.")
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 72)
            .padding(10)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(nsColor: .separatorColor)))
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Finish setting up") {
                Text(state.micStatus == .authorized || state.axTrusted ? "1 of 2 done" : "2 steps")
            }
            VStack(spacing: 12) {
                permissionRow(
                    granted: state.micStatus == .authorized,
                    icon: "mic.fill",
                    title: "Microphone",
                    detail: "Lets Utter hear you while you dictate.",
                    action: state.micStatus == .notDetermined ? "Allow" : "Open Settings",
                    perform: state.requestMicrophone
                )
                Divider().padding(.leading, 40)
                permissionRow(
                    granted: state.axTrusted,
                    icon: "accessibility",
                    title: "Accessibility",
                    detail: "Lets Utter detect the key and type into other apps.",
                    action: "Open Settings",
                    perform: state.requestAccessibility
                )
            }
            .grouped(padding: 14)
        }
    }

    private func permissionRow(granted: Bool, icon: String, title: String, detail: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(granted ? Color.green : Color.accentColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.callout)
            } else {
                Button(action, action: perform).buttonStyle(.borderedProminent)
            }
        }
    }
}

// MARK: - History

private struct HistoryRow: View {
    let entry: HistoryEntry
    let copy: (String) -> Void
    let delete: () -> Void
    @State private var hovering = false
    @State private var showOriginal = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Text(entry.date.formatted(date: .omitted, time: .shortened))
                    Text("·")
                    Text(plural(entry.wordCount, "word"))
                    if entry.original != nil {
                        Text("·")
                        Button {
                            showOriginal.toggle()
                        } label: {
                            Label("Cleaned up", systemImage: "wand.and.sparkles")
                        }
                        .buttonStyle(.borderless)
                        .help("Show what you said before cleanup")
                        .popover(isPresented: $showOriginal, arrowEdge: .bottom) { original }
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Button(action: delete) {
                    Image(systemName: "trash").frame(width: 16, height: 16)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Delete")
                .accessibilityLabel("Delete dictation")
                .opacity(hovering ? 1 : 0)
                CopyButton { copy(entry.text) }
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Copy") { copy(entry.text) }
            if let original = entry.original {
                Button("Copy Original") { copy(original) }
            }
            Divider()
            Button("Delete", role: .destructive, action: delete)
        }
    }

    private var original: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Before cleanup").font(.headline)
            Text(entry.original ?? "").textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Copy Original") { copy(entry.original ?? "") }
            }
        }
        .padding(14)
        .frame(width: 320, alignment: .leading)
    }
}

private struct HistoryView: View {
    @ObservedObject var state: AppState
    @State private var confirmClear = false
    @State private var query = ""
    /// How many entries are on screen. The page starts with one batch and adds the next as you
    /// scroll to the end, so a long history never builds thousands of rows at once.
    @State private var shown = HistoryView.batch
    @Environment(\.undoManager) private var undoManager

    static let batch = 50

    /// Deleting is instant, so it can be taken back with Edit → Undo (⌘Z).
    private func delete(_ entry: HistoryEntry) {
        state.deleteHistory(entry)
        undoManager?.registerUndo(withTarget: state) { state in
            state.restoreHistory(entry)
        }
        undoManager?.setActionName("Delete Dictation")
    }

    private var entries: [HistoryEntry] {
        query.isEmpty ? state.history : state.history.filter { $0.text.localizedCaseInsensitiveContains(query) }
    }

    /// The shown entries grouped by calendar day, newest first.
    private func days(_ shownEntries: ArraySlice<HistoryEntry>) -> [(day: Date, entries: [HistoryEntry])] {
        let calendar = Calendar.current
        var result: [(day: Date, entries: [HistoryEntry])] = []
        for entry in shownEntries {
            let day = calendar.startOfDay(for: entry.date)
            if result.last?.day == day {
                result[result.count - 1].entries.append(entry)
            } else {
                result.append((day, [entry]))
            }
        }
        return result
    }

    private func title(for day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        if calendar.isDate(day, equalTo: Date(), toGranularity: .year) {
            return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
        }
        return day.formatted(.dateTime.day().month(.wide).year())
    }

    var body: some View {
        Group {
            if state.history.isEmpty {
                ContentUnavailableView(
                    state.saveHistory ? "No dictations yet" : "History is off",
                    systemImage: "clock",
                    description: Text(state.saveHistory
                        ? "Hold \(state.hotkey.title) and speak. What you dictate is kept here, on this Mac only."
                        : "Turn on “Keep dictation history” in Settings to save what you dictate.")
                )
            } else if entries.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                let matching = entries
                let visible = matching.prefix(shown)
                List {
                    ForEach(days(visible), id: \.day) { group in
                        Section {
                            ForEach(group.entries) { entry in
                                HistoryRow(entry: entry, copy: { state.copy($0) }, delete: { delete(entry) })
                            }
                        } header: {
                            HStack(alignment: .firstTextBaseline) {
                                Text(title(for: group.day))
                                Spacer()
                                Text(plural(group.entries.count, "dictation"))
                                    .fontWeight(.regular)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    // Reaching this row loads the next batch.
                    if matching.count > visible.count {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Loading older dictations…").foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .onAppear { shown += Self.batch }
                    } else if matching.count > Self.batch {
                        Text(query.isEmpty
                            ? "That's everything: \(plural(matching.count, "dictation"))."
                            : "\(plural(matching.count, "result")) in all.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("History")
        .navigationSubtitle(state.history.isEmpty ? "" : plural(state.history.count, "dictation"))
        .searchable(text: $query, prompt: "Search dictations")
        // New search, new list: start again from the first batch.
        .onChange(of: query) { shown = Self.batch }
        .toolbar {
            ToolbarItem {
                Button("Clear History…", systemImage: "trash") { confirmClear = true }
                    .disabled(state.history.isEmpty)
                    .help("Delete all saved dictations")
            }
        }
        .confirmationDialog("Delete all saved dictations?", isPresented: $confirmClear) {
            Button("Delete All", role: .destructive) { state.clearHistory() }
        } message: {
            Text("Your statistics are kept.")
        }
    }
}

// MARK: - Badge

/// A small capsule label, e.g. "In use" or "Recommended for this Mac".
struct Badge: View {
    let text: String
    var systemImage: String?
    var tint: Color = .accentColor

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage).font(.caption2.weight(.bold)) }
            Text(text)
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(tint.opacity(0.14), in: Capsule())
        .foregroundStyle(tint)
        .fixedSize()
    }
}

// MARK: - Settings

private struct SettingsView: View {
    @ObservedObject var state: AppState

    var body: some View {
        Form {
            Section {
                Picker("Hold to dictate", selection: $state.hotkey) {
                    ForEach(HotkeyChoice.allCases) { Text($0.title).tag($0) }
                }
                if let other = state.keyClash {
                    Label {
                        Text(state.keyClashCertain
                            ? "\(other.name) is open and also uses \(state.hotkey.title). It takes the key first, so Utter does not hear it. Choose another key here, or change it in \(other.name)."
                            : "\(other.name) is open. If it also uses \(state.hotkey.title), the two apps clash. Choose another key if Utter does not respond.")
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
                MicrophonePicker(state: state)
                Toggle(isOn: $state.doubleTapLock) {
                    Text("Double-tap for hands-free")
                    Text("Keeps listening until you tap the key again.")
                }
                Toggle(isOn: $state.removeFillers) {
                    Text("Remove filler words")
                    Text("Leaves out “um” and “uh”.")
                }
                if !state.ignoredDictationApps.isEmpty {
                    LabeledContent {
                        Button("Remind Me Again") { state.ignoredDictationApps = [] }
                    } label: {
                        Text("Other dictation apps")
                        Text("Not warning when \(ignoredNames) is open.")
                    }
                }
            } header: {
                Text("Dictation")
            }
            Section {
                Picker("Position", selection: $state.indicatorPosition) {
                    ForEach(IndicatorPosition.allCases) { Text($0.title).tag($0) }
                }
                Toggle(isOn: $state.showIdleIndicator) {
                    Text("Show Utter when idle")
                    Text("A small pill stays on screen. Hover it for a hint; click it to dictate hands-free.")
                }
                Toggle(isOn: $state.showLiveText) {
                    Text("Show words as you speak")
                    Text("Adds the live transcript to the indicator.")
                }
            } header: {
                Text("Indicator")
            } footer: {
                if state.indicatorPosition == .notch {
                    Text("On a screen without a notch, the indicator sits at the top centre instead.")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Section("General") {
                Picker("Appearance", selection: $state.appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent {
                    Button("Check for Updates") { Updater.shared.check(userInitiated: true) }
                } label: {
                    Text("Version \(Updater.shared.currentVersion)")
                    Text("Checks GitHub for a new version every 6 hours.")
                }
                LabeledContent {
                    Button("Show Tour") { state.onShowTour?() }
                } label: {
                    Text("Welcome tour")
                    Text("Walks through permissions, your dictation key, models and a first try.")
                }
                Toggle("Open at login", isOn: $state.launchAtLogin)
                Toggle(isOn: $state.saveHistory) {
                    Text("Keep dictation history")
                    Text("Saved on this Mac only.")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .onAppear { state.refreshKeyClash() }
    }

    /// "Wispr Flow and Willow": the apps the conflict notice was turned off for.
    private var ignoredNames: String {
        let names = state.ignoredDictationApps.map { OtherDictationApps.known[$0] ?? $0 }.sorted()
        return names.formatted(.list(type: .and))
    }
}

/// Which microphone to record from. Automatic passes over Bluetooth headphones for the Mac's
/// own microphone, because their microphone is slow to start and sounds worse.
private struct MicrophonePicker: View {
    @ObservedObject var state: AppState
    @State private var devices: [Microphones.Device] = []
    @State private var systemDefault: Microphones.Device?

    var body: some View {
        Picker(selection: $state.microphone) {
            Text("Automatic").tag("auto")
            Text(systemDefault.map { "System default (\($0.name))" } ?? "System default").tag("system")
            if !devices.isEmpty { Divider() }
            ForEach(devices) { Text($0.name).tag($0.uid) }
            // A chosen microphone that is not connected now stays selectable, so the setting is kept.
            if !["auto", "system"].contains(state.microphone), !devices.contains(where: { $0.uid == state.microphone }) {
                Text("Not connected").tag(state.microphone)
            }
        } label: {
            Text("Microphone")
            Text(detail)
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private var detail: String {
        let using = Microphones.preferred(for: state.microphone) ?? systemDefault
        let name = using?.name ?? "the default microphone"
        if state.microphone == "auto", systemDefault?.isBluetooth == true, using?.isBuiltIn == true {
            return "Using \(name): Bluetooth headphones are slow to start their microphone and sound worse."
        }
        return "Using \(name)."
    }

    private func refresh() {
        devices = Microphones.all()
        systemDefault = Microphones.systemDefault()
    }
}

/// Shown at the foot of the sidebar when a newer Utter is out: the version, and one button that
/// downloads it, installs it and restarts. Hidden when Utter is up to date.
private struct UpdateCard: View {
    @ObservedObject var updater: Updater
    @ObservedObject var state: AppState

    var body: some View {
        if let release = updater.offered {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.callout.weight(.semibold))
                        Text("Version \(release.version)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                action(release)
            }
            .padding(10)
            .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor.opacity(0.18)))
            .contextMenu {
                Button("Release Notes") { NSWorkspace.shared.open(release.notes) }
            }
            .accessibilityElement(children: .contain)
            .transition(.opacity)
        }
    }

    private var title: String {
        switch updater.phase {
        case .downloading: "Downloading update"
        case .installing: "Installing…"
        case .failed: "Update failed"
        default: "Update available"
        }
    }

    @ViewBuilder
    private func action(_ release: Updater.Release) -> some View {
        switch updater.phase {
        case .downloading(_, let fraction):
            HStack(spacing: 8) {
                // A fast connection can finish before the first progress report: show activity, not 0%.
                Group {
                    if fraction > 0 { ProgressView(value: fraction) } else { ProgressView(value: nil as Double?) }
                }
                .progressViewStyle(.linear)
                .controlSize(.small)
                Button("Cancel", systemImage: "xmark.circle.fill") { updater.cancel() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Stop the download")
            }
        case .installing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Utter will restart").font(.caption).foregroundStyle(.secondary)
            }
        case .failed(_, let message):
            VStack(alignment: .leading, spacing: 6) {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { updater.install() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        default:
            Button { updater.install() } label: {
                Text("Update and Restart").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(state.isRecording)
            .help(state.isRecording ? "Finish the dictation first" : "Download Utter \(release.version), install it and restart")
        }
    }
}

// MARK: - Root

extension Notification.Name {
    /// Posted with a `Page` to switch the open window to it (View menu, Settings…).
    static let utterShowPage = Notification.Name("UtterShowPage")
}

enum Page: String, CaseIterable, Identifiable {
    case home = "Home", history = "History", models = "Models", system = "System", settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .home: return "house"
        case .history: return "clock"
        case .models: return "waveform"
        case .system: return "memorychip"
        case .settings: return "gearshape"
        }
    }
}

private struct RootView: View {
    @ObservedObject var state: AppState
    @State var page: Page? = .home

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $page) { item in
                Label(item.rawValue, systemImage: item.icon).tag(item)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
            .safeAreaInset(edge: .bottom, spacing: 0) { sidebarStatus }
        } detail: {
            switch page ?? .home {
            case .home: HomeView(state: state, cleanup: CleanupManager.shared, open: { page = $0 })
            case .history: HistoryView(state: state)
            case .models: ModelsView(state: state, cleanup: CleanupManager.shared)
            case .system: SystemView(state: state, cleanup: CleanupManager.shared, open: { page = $0 })
            case .settings: SettingsView(state: state)
            }
        }
        .frame(minWidth: 760, minHeight: 520)
        .onReceive(NotificationCenter.default.publisher(for: .utterShowPage)) { note in
            if let target = note.object as? Page { page = target }
        }
    }

    /// Always-visible answer to "will dictation work right now?".
    private var sidebarStatus: some View {
        let tone: StatusLabel.Tone
        let text: String
        if !state.permissionsOK {
            (tone, text) = (.warning, "Setup needed")
        } else if state.isRecording {
            (tone, text) = (.problem, state.isLocked ? "Listening hands-free" : "Listening")
        } else if state.engineUnloaded {
            (tone, text) = (.off, "Model unloaded")
        } else {
            (tone, text) = (state.engineTone, state.engineReady ? "Ready" : "Loading model…")
        }
        return VStack(alignment: .leading, spacing: 10) {
            UpdateCard(updater: Updater.shared, state: state)
            VStack(alignment: .leading, spacing: 2) {
            StatusLabel(tone: tone, text: text)
                .font(.callout.weight(.medium))
            Text("Hold \(state.hotkey.title) to dictate")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.leading, 18)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// The main window. Follows the system light/dark appearance and accent colour.
@MainActor
final class MainWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private static let frameName = "UtterMainWindow"

    func show(page: String? = nil, appearance: NSAppearance? = nil) {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 820, height: 640),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = "Utter"
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.appearance = appearance
            let start = page.flatMap(Self.route) ?? .home
            window.contentViewController = NSHostingController(rootView: RootView(state: AppState.shared, page: start))
            window.setContentSize(NSSize(width: 820, height: 640))
            // Reopen where it was left, at the size it was left.
            if !window.setFrameUsingName(Self.frameName) { window.center() }
            window.setFrameAutosaveName(Self.frameName)
            self.window = window
        } else if let page, let target = Self.route(page) {
            NotificationCenter.default.post(name: .utterShowPage, object: target)
        }
        AppState.shared.watchPermissions()
        // Show in the Dock and Cmd-Tab only while the window is open.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        SnapshotHold.wait()
    }

    /// A page name, optionally followed by a Models tab and the Add sheet:
    /// "models", "models/cleanup", "models/speech/add", "models/cleanup/add:owner/name".
    /// The last form opens the sheet and checks that model (used by `--snapshot`).
    private static func route(_ spec: String) -> Page? {
        let parts = spec.split(separator: "/", maxSplits: 2).map(String.init)
        guard let first = parts.first,
              let page = Page.allCases.first(where: { $0.rawValue.lowercased() == first.lowercased() })
        else { return nil }
        if page == .models, parts.count > 1 {
            if let tab = ModelsTab(rawValue: parts[1].lowercased()) { AppState.shared.modelsTab = tab }
            if parts.count > 2, parts[2].hasPrefix("add") {
                let text = String(parts[2].dropFirst(3).drop { $0 == ":" })
                AppState.shared.addModelRequest = text
                SnapshotHold.expected = !text.isEmpty
            }
        }
        return page
    }

    /// Debug aid for `--snapshot`: a taller window shows a whole page.
    func resize(height: CGFloat) {
        window?.setContentSize(NSSize(width: 820, height: height))
    }

    /// Debug aid for `--snapshot --scroll-end`: scroll the page to its end.
    func scrollToEnd() { scroll(to: 1) }

    /// Debug aid for `--snapshot --scroll 0.5`: scroll the page part of the way down (0 top, 1 end).
    func scroll(to fraction: CGFloat) {
        func scrollViews(in view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
        }
        guard let content = window?.contentView else { return }
        for scroll in scrollViews(in: content) {
            guard let document = scroll.documentView else { continue }
            let end = max(0, document.frame.height - scroll.contentView.bounds.height)
            let y = document.isFlipped ? end * fraction : end * (1 - fraction)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    /// Debug aid: capture this app's own window as composited on screen and write a PNG.
    /// An open sheet is written next to it as "<name>-sheet.png".
    func snapshot(to path: String) {
        guard let window else { return }
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        func write(_ window: NSWindow, to path: String) {
            // optionIncludingWindow = 8; boundsIgnoreFraming | bestResolution = 1 | 8
            guard let image = capture(.null, 8, UInt32(window.windowNumber), 9)?.takeRetainedValue() else { return }
            let rep = NSBitmapImageRep(cgImage: image)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        write(window, to: path)
        if let sheet = window.attachedSheet {
            let base = path.hasSuffix(".png") ? String(path.dropLast(4)) : path
            write(sheet, to: base + "-sheet.png")
        }
    }
}

/// Debug aid for `--snapshot`: lets the Add sheet's model check finish before the capture.
/// `show(page:)` runs from applicationDidFinishLaunching, outside any main-queue block, so
/// waiting there still lets main-actor work (the check) run; the capture is scheduled after it.
@MainActor
enum SnapshotHold {
    /// A check will start once the page appears.
    static var expected = false
    /// A check is running.
    static var busy = false { didSet { if busy { started = true } } }
    private static var started = false

    static func wait() {
        guard expected, CommandLine.arguments.contains("--snapshot"), !CommandLine.arguments.contains("--no-wait") else { return }
        expected = false
        let deadline = Date().addingTimeInterval(20)
        while (!started || busy), Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }
}
