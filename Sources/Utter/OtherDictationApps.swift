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
    /// Apps whose settings show a different key from Utter's are skipped when `choice` is given.
    static func running(ignoring ignored: Set<String>, choice: HotkeyChoice? = nil) -> App? {
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated {
            guard let id = app.bundleIdentifier, let fallback = known[id], !ignored.contains(id) else { continue }
            let found = App(bundleID: id, name: app.localizedName ?? fallback, processID: app.processIdentifier)
            if let choice, sharesKey(found, with: choice) == false { continue }
            return found
        }
        return nil
    }

    /// Whether `app` holds dictation on the same key as Utter: true or false when the app's own
    /// settings say, nil when they cannot be read. Wispr Flow keeps its keys in a JSON file.
    static func sharesKey(_ app: App, with choice: HotkeyChoice) -> Bool? {
        switch app.bundleID {
        case "com.electron.wispr-flow":
            guard let keys = wisprPushToTalkKeys() else { return nil }
            return keys.contains(Int(choice.keyCode))
        default:
            return nil
        }
    }

    /// Wispr Flow's push-to-talk shortcuts, as macOS key codes ("63" is Fn). Only single-key
    /// shortcuts count: a combination like Fn+Space does not start on Fn alone.
    private static func wisprPushToTalkKeys() -> [Int]? {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Wispr Flow/config.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let prefs = root["prefs"] as? [String: Any],
              let user = prefs["user"] as? [String: Any],
              let shortcuts = user["shortcuts"] as? [String: String]
        else { return nil }
        return shortcuts.compactMap { key, action in action == "ptt" ? Int(key) : nil }
    }

    /// The app's icon, from the running process or from where it is installed.
    static func icon(for app: App) -> NSImage? {
        if let running = NSRunningApplication(processIdentifier: app.processID), let icon = running.icon { return icon }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}
