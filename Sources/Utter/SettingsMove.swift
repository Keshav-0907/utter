import Foundation

/// Releases up to 0.1.6 kept their settings under an earlier bundle identifier. On the first
/// launch under the current one, copy them across (stats, history settings, chosen models,
/// the dictation key) and remove the old copy, so nothing is lost and nothing is left behind.
/// Can be deleted once no one is updating from 0.1.6 or earlier.
enum SettingsMove {
    private static let previousDomain = "com.keshavmalik.murmur" as CFString

    static func runOnce() {
        guard let current = Bundle.main.bundleIdentifier, current != previousDomain as String else { return }
        let user = kCFPreferencesCurrentUser, host = kCFPreferencesAnyHost
        guard let keys = CFPreferencesCopyKeyList(previousDomain, user, host) as? [String], !keys.isEmpty,
              let values = CFPreferencesCopyMultiple(keys as CFArray, previousDomain, user, host) as? [String: Any]
        else { return }
        let defaults = UserDefaults.standard
        // Settings already made under the current identifier win.
        for (key, value) in values where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
        CFPreferencesSetMultiple(nil, keys as CFArray, previousDomain, user, host)
        CFPreferencesSynchronize(previousDomain, user, host)
        // The preferences daemon writes the now empty file out a moment later; delete it after that.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            let home = FileManager.default.homeDirectoryForCurrentUser
            for leftover in ["Library/Preferences/\(previousDomain).plist", "Library/Caches/\(previousDomain)"] {
                try? FileManager.default.removeItem(at: home.appendingPathComponent(leftover))
            }
        }
        NSLog("Utter: moved %d settings from the previous bundle identifier", values.count)
    }
}
