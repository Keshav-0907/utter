import AppKit
import ApplicationServices
import AVFoundation
import ServiceManagement

struct HistoryEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    let text: String
    let date: Date
    let audioSeconds: Double
    let latencyMs: Int
    /// The text before AI cleanup, kept only when cleanup changed it.
    var original: String?
    /// The app the text was typed into, e.g. "Slack". Recorded from December 2026 on.
    var app: String? = nil

    var wordCount: Int { text.split(whereSeparator: \.isWhitespace).count }
}

/// Lifetime totals. Kept separately from history so they survive clearing or disabling it.
struct Stats: Codable, Equatable {
    var words = 0
    var seconds = 0.0
    var dictations = 0
    /// Words per calendar day, keyed "yyyy-MM-dd".
    var daily: [String: Int] = [:]
    /// Words by hour of the day, 0 (midnight) to 23.
    var hourly: [Int] = Array(repeating: 0, count: 24)
    /// Words per app they were typed into.
    var apps: [String: Int] = [:]
    /// Dictations AI cleanup changed.
    var cleaned = 0
    /// Total time from letting go of the key to the text being typed, for the average.
    var latencyMs = 0
    /// Set once hourly, cleaned and latency were filled in from saved history.
    var detailsSeeded = false

    init() {}

    // Totals saved by earlier versions lack the newer fields.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        words = try c.decode(Int.self, forKey: .words)
        seconds = try c.decode(Double.self, forKey: .seconds)
        dictations = try c.decode(Int.self, forKey: .dictations)
        daily = try c.decode([String: Int].self, forKey: .daily)
        hourly = try c.decodeIfPresent([Int].self, forKey: .hourly) ?? Array(repeating: 0, count: 24)
        apps = try c.decodeIfPresent([String: Int].self, forKey: .apps) ?? [:]
        cleaned = try c.decodeIfPresent(Int.self, forKey: .cleaned) ?? 0
        latencyMs = try c.decodeIfPresent(Int.self, forKey: .latencyMs) ?? 0
        detailsSeeded = try c.decodeIfPresent(Bool.self, forKey: .detailsSeeded) ?? false
    }

    mutating func record(_ entry: HistoryEntry) {
        record(words: entry.wordCount, seconds: entry.audioSeconds, on: entry.date)
        recordDetails(entry)
    }

    /// The parts beyond words and time: hour, app, cleanup and speed.
    mutating func recordDetails(_ entry: HistoryEntry) {
        let hour = Calendar.current.component(.hour, from: entry.date)
        if hourly.count != 24 { hourly = Array(repeating: 0, count: 24) }
        hourly[hour] += entry.wordCount
        if let app = entry.app { apps[app, default: 0] += entry.wordCount }
        if entry.original != nil { cleaned += 1 }
        latencyMs += entry.latencyMs
    }

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func key(_ date: Date) -> String { dayFormatter.string(from: date) }

    mutating func record(words count: Int, seconds duration: Double, on date: Date) {
        words += count
        seconds += duration
        dictations += 1
        daily[Self.key(date), default: 0] += count
    }

    /// Speaking pace across everything dictated so far.
    var wordsPerMinute: Int { seconds > 1 ? Int((Double(words) / (seconds / 60)).rounded()) : 0 }

    var today: Int { daily[Self.key(Date())] ?? 0 }

    /// Consecutive days with at least one dictation, counting back from today (or yesterday).
    var streak: Int {
        let calendar = Calendar.current
        var day = calendar.startOfDay(for: Date())
        if (daily[Self.key(day)] ?? 0) == 0 {
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
        var count = 0
        while (daily[Self.key(day)] ?? 0) > 0 {
            count += 1
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
        return count
    }

    var lastWeek: [(day: Date, words: Int)] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return (0..<7).reversed().map { offset in
            let day = calendar.date(byAdding: .day, value: -offset, to: today)!
            return (day, daily[Self.key(day)] ?? 0)
        }
    }
}

/// The two tabs of the Models page.
enum ModelsTab: String, CaseIterable, Identifiable {
    case speech, cleanup

    var id: String { rawValue }
    var title: String { self == .speech ? "Speech" : "Cleanup" }
}

/// Observable app state shared by the window, the menu and the dictation pipeline.
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var engineStatus = "Starting…"
    @Published var engineReady = false
    @Published var isRecording = false
    @Published var micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    @Published var axTrusted = AXIsProcessTrusted()
    @Published private(set) var history: [HistoryEntry] = []
    @Published private(set) var stats = Stats()
    @Published var isLocked = false
    /// The speech model was freed to save memory; the next dictation loads it again.
    @Published var engineUnloaded = false

    @Published var hotkey = Settings.hotkey { didSet { Settings.hotkey = hotkey; onHotkeyChange?(hotkey); refreshKeyClash() } }
    /// Another dictation app that is open now and may hold the same key; `keyClashCertain` when its
    /// own settings confirm it. Shown under the key in Settings.
    @Published private(set) var keyClash: OtherDictationApps.App?
    @Published private(set) var keyClashCertain = false

    func refreshKeyClash() {
        keyClash = OtherDictationApps.running(ignoring: [], choice: hotkey)
        keyClashCertain = keyClash.map { OtherDictationApps.sharesKey($0, with: hotkey) == true } ?? false
    }
    @Published var engineID = Settings.engineID { didSet { Settings.engineID = engineID; onEngineChange?(engineID) } }
    @Published var removeFillers = Settings.removeFillers { didSet { Settings.removeFillers = removeFillers } }
    /// Which microphone to record from; see `Settings.microphone`.
    @Published var microphone = Settings.microphone { didSet { Settings.microphone = microphone } }
    @Published var showLiveText = Settings.showLiveText { didSet { Settings.showLiveText = showLiveText } }
    @Published var indicatorPosition = Settings.indicatorPosition { didSet { Settings.indicatorPosition = indicatorPosition } }
    @Published var showIdleIndicator = Settings.showIdleIndicator { didSet { Settings.showIdleIndicator = showIdleIndicator } }
    @Published var saveHistory = Settings.saveHistory { didSet { Settings.saveHistory = saveHistory } }
    @Published var doubleTapLock = Settings.doubleTapLock { didSet { Settings.doubleTapLock = doubleTapLock } }
    /// Other dictation apps you asked not to be warned about (bundle identifiers).
    @Published var ignoredDictationApps = Settings.ignoredDictationApps { didSet { Settings.ignoredDictationApps = ignoredDictationApps } }
    @Published var appearance = Settings.appearance { didSet { Settings.appearance = appearance; appearance.apply() } }
    /// The tab shown on the Models page. Set it before opening the page to land on a tab.
    @Published var modelsTab = Settings.modelsTab { didSet { Settings.modelsTab = modelsTab } }
    /// Set to open the Models page's "Add from Hugging Face" sheet, pre-filled with this text
    /// (empty for a blank field). The Models page clears it once the sheet is open.
    @Published var addModelRequest: String?
    @Published var keepModelsLoaded = Settings.keepModelsLoaded {
        didSet { Settings.keepModelsLoaded = keepModelsLoaded; onKeepAliveChange?() }
    }
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            guard launchAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do {
                if launchAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Utter: launch at login failed: %@", String(describing: error))
                launchAtLogin = SMAppService.mainApp.status == .enabled
            }
        }
    }

    var onHotkeyChange: ((HotkeyChoice) -> Void)?
    var onEngineChange: ((String) -> Void)?
    var onTrusted: (() -> Void)?
    var onKeepAliveChange: (() -> Void)?
    /// Frees the models' memory now (set by the app controller, which owns the speech engine).
    var onFreeMemory: (() -> Void)?
    /// Loads the speech model again after it was unloaded.
    var onLoadEngine: (() -> Void)?
    /// Opens the main window at a page, e.g. from the on-screen indicator when setup is unfinished.
    var onShowWindow: ((Page) -> Void)?
    /// Opens the welcome tour (Settings, Help menu).
    var onShowTour: (() -> Void)?

    var permissionsOK: Bool { micStatus == .authorized && axTrusted }

    private var permissionTimer: Timer?

    private init() {
        loadHistory()
        loadStats()
    }

    // MARK: Stats

    private func loadStats() {
        if let data = UserDefaults.standard.data(forKey: "stats"),
           let saved = try? JSONDecoder().decode(Stats.self, from: data) {
            stats = saved
        } else {
            // First run with stats: seed from whatever history exists.
            for entry in history {
                stats.record(words: entry.wordCount, seconds: entry.audioSeconds, on: entry.date)
            }
        }
        // Totals from before the hour, cleanup and speed details: fill those in from history.
        if !stats.detailsSeeded {
            for entry in history { stats.recordDetails(entry) }
            stats.detailsSeeded = true
        }
        persistStats()
    }

    private func persistStats() {
        if let data = try? JSONEncoder().encode(stats) { UserDefaults.standard.set(data, forKey: "stats") }
    }

    func recordDictation(_ entry: HistoryEntry) {
        stats.record(entry)
        persistStats()
        addHistory(entry)
    }

    func resetStats() {
        stats = Stats()
        stats.detailsSeeded = true
        persistStats()
    }

    // MARK: Permissions

    func refreshPermissions() {
        micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        let trusted = AXIsProcessTrusted()
        if trusted, !axTrusted { onTrusted?() }
        axTrusted = trusted
        if trusted { Settings.accessibilityGranted = true }
    }

    /// Poll until everything is granted (there is no notification for Accessibility trust).
    func watchPermissions() {
        refreshPermissions()
        guard !permissionsOK, permissionTimer == nil else { return }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.refreshPermissions()
                if self.permissionsOK {
                    self.permissionTimer?.invalidate()
                    self.permissionTimer = nil
                }
            }
        }
    }

    func requestMicrophone() {
        if micStatus == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                Task { @MainActor in AppState.shared.refreshPermissions() }
            }
        } else {
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        }
    }

    func requestAccessibility() {
        // When a new build replaces the app, System Settings can keep showing the old "Utter"
        // entry, switched on, while macOS no longer trusts the app: turning it on does nothing
        // and the new copy never appears. Clearing Utter's own entry first means the request
        // below adds a fresh one, so switching it on works. Only Utter's entry is touched.
        if !AXIsProcessTrusted(), let id = Bundle.main.bundleIdentifier {
            let reset = Process()
            reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            reset.arguments = ["reset", "Accessibility", id]
            reset.standardOutput = FileHandle.nullDevice
            reset.standardError = FileHandle.nullDevice
            try? reset.run()
            reset.waitUntilExit()
        }
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        watchPermissions()
    }

    private func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }

    // MARK: History (stored locally only)

    private var historyURL: URL {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("Utter", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.json")
    }

    private func loadHistory() {
        guard let data = try? Data(contentsOf: historyURL),
              let entries = try? JSONDecoder().decode([HistoryEntry].self, from: data) else { return }
        history = entries
    }

    /// The most dictations kept. About 1 MB on disk; the History page shows them in batches.
    static let historyLimit = 5_000
    private let historyWriter = DispatchQueue(label: "Utter.history", qos: .utility)

    /// Writes the file on a background queue, so a dictation never waits on the disk.
    /// The queue is serial, so the last change is always the one that ends up on disk.
    private func persistHistory() {
        let snapshot = history
        let url = historyURL
        historyWriter.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func addHistory(_ entry: HistoryEntry) {
        guard saveHistory else { return }
        history.insert(entry, at: 0)
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
        persistHistory()
    }

    func deleteHistory(_ entry: HistoryEntry) {
        history.removeAll { $0.id == entry.id }
        persistHistory()
    }

    /// Puts back a deleted entry in date order (Edit → Undo).
    func restoreHistory(_ entry: HistoryEntry) {
        guard !history.contains(where: { $0.id == entry.id }) else { return }
        let index = history.firstIndex { $0.date < entry.date } ?? history.count
        history.insert(entry, at: index)
        persistHistory()
    }

    func clearHistory() {
        history = []
        persistHistory()
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
