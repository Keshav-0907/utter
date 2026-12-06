import AppKit

enum Settings {
    private static let defaults = UserDefaults.standard

    static var engineID: String {
        get { defaults.string(forKey: "engineID") ?? "parakeet-v2" }
        set { defaults.set(newValue, forKey: "engineID") }
    }

    static var hotkey: HotkeyChoice {
        get { HotkeyChoice(rawValue: defaults.string(forKey: "hotkey") ?? "") ?? .rightOption }
        set { defaults.set(newValue.rawValue, forKey: "hotkey") }
    }

    static var removeFillers: Bool {
        get { defaults.object(forKey: "removeFillers") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "removeFillers") }
    }

    /// Show the running transcript inside the on-screen pill while speaking.
    static var showLiveText: Bool {
        get { defaults.object(forKey: "showLiveText") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "showLiveText") }
    }

    /// Where the recording indicator appears.
    static var indicatorPosition: IndicatorPosition {
        get { IndicatorPosition(rawValue: defaults.string(forKey: "indicatorPosition") ?? "") ?? .notch }
        set { defaults.set(newValue.rawValue, forKey: "indicatorPosition") }
    }

    /// Keep a small pill on screen while not dictating; hover it for a hint, click it to dictate.
    static var showIdleIndicator: Bool {
        get { defaults.object(forKey: "showIdleIndicator") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "showIdleIndicator") }
    }

    static var saveHistory: Bool {
        get { defaults.object(forKey: "saveHistory") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "saveHistory") }
    }

    /// Bundle identifiers of other dictation apps you asked not to be warned about.
    static var ignoredDictationApps: Set<String> {
        get { Set(defaults.stringArray(forKey: "ignoredDictationApps") ?? []) }
        set { defaults.set(newValue.sorted(), forKey: "ignoredDictationApps") }
    }

    /// Double-tap the hotkey to keep listening without holding it.
    static var doubleTapLock: Bool {
        get { defaults.object(forKey: "doubleTapLock") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "doubleTapLock") }
    }

    static var cleanupEnabled: Bool {
        get { defaults.bool(forKey: "cleanupEnabled") }
        set { defaults.set(newValue, forKey: "cleanupEnabled") }
    }

    /// "apple", a downloadable model id, or "" when none is chosen.
    static var cleanupChoice: String {
        get { defaults.string(forKey: "cleanupChoice") ?? "" }
        set { defaults.set(newValue, forKey: "cleanupChoice") }
    }

    /// "auto" (the Mac's own microphone when the default is Bluetooth headphones), "system"
    /// (always the macOS default), or a microphone's UID. See `Microphones.preferred`.
    static var microphone: String {
        get { defaults.string(forKey: "microphone") ?? "auto" }
        set { defaults.set(newValue, forKey: "microphone") }
    }

    /// Set once Accessibility was granted, so losing it later (after an update) can be explained.
    static var accessibilityGranted: Bool {
        get { defaults.bool(forKey: "accessibilityGranted") }
        set { defaults.set(newValue, forKey: "accessibilityGranted") }
    }

    /// Set once the welcome tour was finished or skipped; it is not shown again on its own.
    static var onboardingDone: Bool {
        get { defaults.bool(forKey: "onboardingDone") }
        set { defaults.set(newValue, forKey: "onboardingDone") }
    }

    /// The tab last open on the Models page.
    static var modelsTab: ModelsTab {
        get { ModelsTab(rawValue: defaults.string(forKey: "modelsTab") ?? "") ?? .speech }
        set { defaults.set(newValue.rawValue, forKey: "modelsTab") }
    }

    /// Light, dark, or whatever macOS is set to.
    static var appearance: AppAppearance {
        get { AppAppearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system }
        set { defaults.set(newValue.rawValue, forKey: "appearance") }
    }

    /// How long the AI models stay in memory after they were last used.
    static var keepModelsLoaded: ModelKeepAlive {
        get { ModelKeepAlive(rawValue: defaults.string(forKey: "keepModelsLoaded") ?? "") ?? .tenMinutes }
        set { defaults.set(newValue.rawValue, forKey: "keepModelsLoaded") }
    }
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "Match System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// nil follows macOS.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    @MainActor func apply() { NSApp?.appearance = nsAppearance }
}

enum ModelKeepAlive: String, CaseIterable, Identifiable {
    case always, tenMinutes, twoMinutes, eachDictation
    var id: String { rawValue }
    var title: String {
        switch self {
        case .always: "Always"
        case .tenMinutes: "For 10 minutes after use"
        case .twoMinutes: "For 2 minutes after use"
        case .eachDictation: "Unload after each dictation"
        }
    }

    /// Seconds of no use before the cleanup model is freed; nil keeps it, 0 frees it right after each dictation.
    var cleanupIdleSeconds: TimeInterval? {
        switch self {
        case .always: nil
        case .tenMinutes: 600
        case .twoMinutes: 120
        case .eachDictation: 0
        }
    }

    /// Seconds of no use before the speech model is freed; nil keeps it loaded.
    /// Only the short settings free it, because reloading it delays the next dictation.
    var speechIdleSeconds: TimeInterval? {
        switch self {
        case .always, .tenMinutes: nil
        case .twoMinutes: 120
        case .eachDictation: 0
        }
    }
}

enum IndicatorPosition: String, CaseIterable, Identifiable {
    case notch, top, bottom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .notch: "Around the notch"
        case .top: "Top of the screen"
        case .bottom: "Bottom of the screen"
        }
    }
}
