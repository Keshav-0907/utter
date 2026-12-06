import AppKit

/// Other push-to-talk dictation apps. When one of them is running it may be listening for the
/// same key as Utter, so a single press starts two dictations and the text is typed twice.
enum OtherDictationApps {
    struct App: Equatable {
        let bundleID: String
        let name: String
        let processID: pid_t
    }

    /// Bundle identifiers of dictation apps that use a hold-to-talk key, with a fallback name.
    static let known: [String: String] = [
        "com.electron.wispr-flow": "Wispr Flow",
        "com.seewillow.WillowMac": "Willow",
        "com.superduper.superwhisper": "Superwhisper",
        "com.electron.aqua-voice": "Aqua Voice",
        "com.prakashjoshipax.VoiceInk": "VoiceInk",
        "com.zeitalabs.jottleai": "Monologue",
    ]

    /// The first known dictation app that is running now, unless you asked not to be told about it.
    static func running(ignoring ignored: Set<String>) -> App? {
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated {
            guard let id = app.bundleIdentifier, let fallback = known[id], !ignored.contains(id) else { continue }
            return App(bundleID: id, name: app.localizedName ?? fallback, processID: app.processIdentifier)
        }
        return nil
    }

    /// The app's icon, from the running process or from where it is installed.
    static func icon(for app: App) -> NSImage? {
        if let running = NSRunningApplication(processIdentifier: app.processID), let icon = running.icon { return icon }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}
