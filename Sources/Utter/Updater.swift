import AppKit
import CryptoKit

/// Keeps Utter up to date from its GitHub releases: checks every six hours, and on request
/// downloads the new disk image, checks it, swaps the app in place and restarts.
@MainActor
final class Updater: NSObject, ObservableObject {
    static let shared = Updater()

    struct Release: Equatable {
        let version: String
        let diskImage: URL
        let size: Int64
        /// "sha256:…" when GitHub provides it.
        let digest: String?
        let notes: URL
    }

    enum Phase: Equatable {
        case idle
        case checking
        case upToDate
        case available(Release)
        case downloading(Release, Double)
        case installing(Release)
        case failed(Release?, String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var lastChecked: Date?

    static let repository = "Keshav-0907/utter"
    static let interval: TimeInterval = 6 * 60 * 60
    let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    private var timer: Timer?
    private var download: Task<Void, Never>?

    /// The release to offer in the sidebar, if any.
    var offered: Release? {
        switch phase {
        case .available(let release), .downloading(let release, _), .installing(let release): release
        case .failed(let release, _): release
        default: nil
        }
    }

    /// Checks shortly after launch, then every six hours and after the Mac wakes.
    func start() {
        // Left over from the update that started this copy (or an unfinished one).
        try? FileManager.default.removeItem(at: Self.workDirectory)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.check() }
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, Date().timeIntervalSince(self.lastChecked ?? .distantPast) > Self.interval else { return }
                self.check()
            }
        }
    }

    // MARK: Checking

    /// Asks GitHub for the latest release. `userInitiated` reports the answer in an alert.
    func check(userInitiated: Bool = false) {
        switch phase {
        case .checking, .downloading, .installing: return
        default: break
        }
        phase = .checking
        Task {
            do {
                let latest = try await Self.latestRelease()
                lastChecked = Date()
                if Self.isNewer(latest.version, than: currentVersion) {
                    phase = .available(latest)
                    if userInitiated { offer(latest) }
                } else {
                    phase = .upToDate
                    if userInitiated { tell("Utter is up to date", "Version \(currentVersion) is the newest version.") }
                }
            } catch {
                NSLog("Utter: update check failed: %@", error.localizedDescription)
                phase = .idle
                if userInitiated { tell("Could not check for updates", error.localizedDescription) }
            }
        }
    }

    private static func latestRelease() async throws -> Release {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Utter", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("GitHub did not answer. Try again later.") }

        struct Payload: Decodable {
            struct Asset: Decodable {
                let name: String
                let browser_download_url: URL
                let size: Int64
                let digest: String?
            }
            let tag_name: String
            let html_url: URL
            let assets: [Asset]
        }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard let image = payload.assets.first(where: { $0.name == "Utter.dmg" }) else {
            throw UpdateError("The latest release has no Utter.dmg.")
        }
        return Release(
            version: version(fromTag: payload.tag_name), diskImage: image.browser_download_url,
            size: image.size, digest: image.digest, notes: payload.html_url)
    }

    /// "v0.1.7" -> "0.1.7"; older tags such as "v0.1.0-build.3" -> "0.1.0".
    static func version(fromTag tag: String) -> String {
        let trimmed = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return String(trimmed.prefix { $0.isNumber || $0 == "." })
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0, y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return false
    }

    // MARK: Installing

    /// Downloads, checks and installs `release`, then restarts Utter.
    func install() {
        guard let release = offered, download == nil else { return }
        guard !AppState.shared.isRecording else { return }
        phase = .downloading(release, 0)
        download = Task {
            defer { download = nil }
            do {
                let image = try await fetch(release)
                phase = .installing(release)
                let app = try await Self.unpack(image, expecting: release.version)
                try relaunch(into: app, image: image)
            } catch is CancellationError {
                phase = .available(release)
            } catch {
                NSLog("Utter: update failed: %@", error.localizedDescription)
                phase = .failed(release, error.localizedDescription)
            }
        }
    }

    func cancel() {
        download?.cancel()
    }

    private static var workDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Utter/Update", isDirectory: true)
    }

    private func fetch(_ release: Release) async throws -> URL {
        let directory = Self.workDirectory
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent("Utter-\(release.version).dmg")

        let progress = Progress()
        let observation = progress.observe(\.fractionCompleted) { [weak self] progress, _ in
            let fraction = progress.fractionCompleted
            Task { @MainActor in
                guard let self, case .downloading = self.phase else { return }
                self.phase = .downloading(release, fraction)
            }
        }
        defer { observation.invalidate() }
        let delegate = UpdateDownloadProgress(progress: progress)
        let (file, response) = try await URLSession.shared.download(from: release.diskImage, delegate: delegate)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("The download failed. Try again later.") }
        try FileManager.default.moveItem(at: file, to: destination)

        if let digest = release.digest, digest.hasPrefix("sha256:") {
            let expected = String(digest.dropFirst("sha256:".count)).lowercased()
            let data = try Data(contentsOf: destination, options: .mappedIfSafe)
            let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard actual == expected else { throw UpdateError("The download was damaged. Try again.") }
        }
        return destination
    }

    /// Copies Utter.app out of the disk image and checks it is a signed Utter of the expected version.
    private static func unpack(_ image: URL, expecting version: String) async throws -> URL {
        let directory = workDirectory
        let mount = directory.appendingPathComponent("mount", isDirectory: true)
        let staged = directory.appendingPathComponent("Utter.app", isDirectory: true)
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        try await run("/usr/bin/hdiutil", ["attach", image.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path])
        defer { Process.launchedProcess(launchPath: "/usr/bin/hdiutil", arguments: ["detach", mount.path, "-force"]) }
        try await run("/usr/bin/ditto", [mount.appendingPathComponent("Utter.app").path, staged.path])

        guard let bundle = Bundle(url: staged),
              bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
              bundle.infoDictionary?["CFBundleShortVersionString"] as? String == version
        else { throw UpdateError("The downloaded app is not the expected version of Utter.") }
        do {
            try await run("/usr/bin/codesign", ["--verify", "--deep", "--strict", staged.path])
        } catch {
            throw UpdateError("The downloaded app's signature did not check out.")
        }
        return staged
    }

    /// Hands over to a small script that waits for Utter to quit, swaps the new app into
    /// place and opens it. Without write access to the app's folder, opens the disk image
    /// so the person can drag the new version over instead.
    private func relaunch(into app: URL, image: URL) throws {
        let target = Bundle.main.bundleURL
        let folder = target.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: folder.path), FileManager.default.isWritableFile(atPath: target.path) else {
            NSWorkspace.shared.open(image)
            throw UpdateError("Utter cannot replace itself in \(folder.path). The installer is open: drag Utter to Applications.")
        }
        let backup = Self.workDirectory.appendingPathComponent("Previous.app")
        let script = """
        while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
        rm -rf "$4"
        if mv "$3" "$4" && mv "$2" "$3"; then
            xattr -dr com.apple.quarantine "$3" 2>/dev/null
            rm -rf "$4"
        elif [ -d "$4" ] && [ ! -d "$3" ]; then
            mv "$4" "$3"
        fi
        open "$3"
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "utter-update", String(ProcessInfo.processInfo.processIdentifier), app.path, target.path, backup.path]
        try process.run()
        NSLog("Utter: installing the update and restarting")
        if let app = NSApp { app.terminate(nil) } else { exit(0) }
    }

    private static func run(_ tool: String, _ arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { finished in
                if finished.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: UpdateError("\(URL(fileURLWithPath: tool).lastPathComponent) failed (\(finished.terminationStatus))."))
                }
            }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
    }

    // MARK: Alerts, for Check for Updates… in the menu

    private func offer(_ release: Release) {
        let alert = NSAlert()
        alert.messageText = "Utter \(release.version) is available"
        alert.informativeText = "You have version \(currentVersion). Utter downloads the update and restarts; it takes a moment."
        alert.addButton(withTitle: "Update Now")
        alert.addButton(withTitle: "Later")
        alert.addButton(withTitle: "Release Notes")
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn: install()
        case .alertThirdButtonReturn: NSWorkspace.shared.open(release.notes)
        default: break
        }
    }

    private func tell(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
    }
}

struct UpdateError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Feeds a download's byte counts into a `Progress`.
private final class UpdateDownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let progress: Progress
    init(progress: Progress) { self.progress = progress }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        progress.totalUnitCount = totalBytesExpectedToWrite
        progress.completedUnitCount = totalBytesWritten
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
