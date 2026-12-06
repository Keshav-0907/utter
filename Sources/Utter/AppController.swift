import AppKit
import Combine

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let state = AppState.shared
    private let mainWindow = MainWindow()
    private let onboarding = OnboardingWindow()
    private let repair = PermissionRepairWindow()
    private var statusItem: NSStatusItem!
    private var dictation: DictationController!
    private var hotkey: HotkeyMonitor!
    private var observers: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()

        // Debug: `Utter --snapshot out.png [page] [--dark]` renders the window to a file and exits.
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--snapshot"), index + 1 < arguments.count {
            let page = index + 2 < arguments.count ? arguments[index + 2] : nil
            let dark = arguments.contains("--dark")
            if arguments.contains("--check-updates") { Updater.shared.check() }
            mainWindow.show(page: page, appearance: NSAppearance(named: dark ? .darkAqua : .aqua))
            if let flag = arguments.firstIndex(of: "--height"), flag + 1 < arguments.count, let height = Double(arguments[flag + 1]) {
                mainWindow.resize(height: height)
            }
            if arguments.contains("--scroll-end") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [mainWindow] in mainWindow.scrollToEnd() }
            }
            if let flag = arguments.firstIndex(of: "--scroll"), flag + 1 < arguments.count, let fraction = Double(arguments[flag + 1]) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [mainWindow] in mainWindow.scroll(to: fraction) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + (arguments.contains("--check-updates") ? 4 : 1.5)) { [mainWindow] in
                mainWindow.snapshot(to: arguments[index + 1])
                exit(0)
            }
            return
        }


        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.autosaveName = "UtterStatusItem"
        statusItem.isVisible = true
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateStatusIcon(recording: false)

        dictation = DictationController(engine: EngineRegistry.engine(id: state.engineID))

        hotkey = HotkeyMonitor(choice: state.hotkey)
        hotkey.onDown = { [weak self] in self?.dictation.hotkeyDown() }
        hotkey.onUp = { [weak self] in self?.dictation.hotkeyUp() }
        hotkey.onCancel = { [weak self] in self?.dictation.cancel() }
        hotkey.onChord = { [weak self] in self?.dictation.interruptedByShortcut() }

        state.onHotkeyChange = { [weak self] in self?.hotkey.choice = $0 }
        state.onEngineChange = { [weak self] id in
            guard let self else { return }
            let previous = self.dictation.engine
            let next = EngineRegistry.engine(id: id)
            guard previous !== next else { return }
            self.dictation.engine = next
            // Free the model switched away from, unless a dictation is still using it.
            if self.dictation.state == .idle { self.dictation.unload(previous) }
            self.dictation.prepareEngine()
        }
        state.onTrusted = { [weak self] in self?.hotkey.start() }
        state.onKeepAliveChange = { [weak self] in
            CleanupManager.shared.keepAliveChanged()
            self?.scheduleSpeechUnload()
        }
        state.onFreeMemory = { [weak self] in
            CleanupManager.shared.unloadModel()
            self?.dictation.unloadEngineIfIdle()
            Task { await MLXGate.shared.releaseUnusedMemory() }
        }
        state.onShowWindow = { [weak self] page in self?.showMain(page: page.rawValue) }
        state.onShowTour = { [weak self] in self?.showTour() }
        state.onLoadEngine = { [weak self] in
            guard let self, !self.state.engineReady else { return }
            self.dictation.prepareEngine()
        }
        state.$isRecording
            .removeDuplicates()
            .sink { [weak self] recording in
                self?.updateStatusIcon(recording: recording)
                self?.scheduleSpeechUnload()
            }
            .store(in: &observers)
        state.$engineReady
            .removeDuplicates()
            .filter { $0 }
            .sink { [weak self] _ in self?.scheduleSpeechUnload(justLoaded: true) }
            .store(in: &observers)

        if state.axTrusted { hotkey.start() }
        // Someone who has dictated before is not new: skip the tour for them.
        if !Settings.onboardingDone, state.stats.dictations > 0 { Settings.onboardingDone = true }
        let firstRun = !Settings.onboardingDone
        // On a first run the tour asks for the microphone, with the reason beside it.
        if !firstRun, state.micStatus == .notDetermined { state.requestMicrophone() }
        state.watchPermissions()
        dictation.prepareEngine()
        CleanupManager.shared.prepare()
        watchOtherDictationApps()
        Updater.shared.start()

        // Opened by hand: show the window. Started at login with everything set up: stay in the menu bar.
        let launchedAtLogin = NSAppleEventManager.shared().currentAppleEvent?
            .paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if firstRun {
            onboarding.onClose = { [weak self] in self?.mainWindow.show() }
            onboarding.show()
        } else if !launchedAtLogin || !state.permissionsOK {
            mainWindow.show()
        }
        // Worked before, not now: an update arrived with a different signature. Explain and fix
        // it in one step, instead of leaving the person to find out when dictation does nothing.
        if !firstRun, !state.axTrusted, Settings.accessibilityGranted || state.stats.dictations > 0 {
            repair.show()
        }
    }

    /// Another dictation app on the same key (Wispr Flow on Fn, say) takes the key before Utter
    /// sees it, so Utter would never start and never get the chance to warn. Check when Utter
    /// starts and whenever a dictation app opens or quits, not only when a dictation begins.
    private func watchOtherDictationApps() {
        state.refreshKeyClash()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.dictation.checkForOtherDictationApps() }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.publisher(for: name)
                .compactMap { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier }
                .filter { OtherDictationApps.known[$0] != nil }
                // Give the app a moment to start before reading its settings.
                .delay(for: .seconds(2), scheduler: RunLoop.main)
                .sink { [weak self] _ in
                    self?.state.refreshKeyClash()
                    self?.dictation.checkForOtherDictationApps()
                }
                .store(in: &observers)
        }
    }

    @objc private func showTour() {
        onboarding.onClose = nil
        onboarding.show()
    }

    @objc private func checkForUpdates() {
        Updater.shared.check(userInitiated: true)
    }

    /// Opening the app again (Spotlight, Finder, Dock) brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMain()
        return false
    }

    /// Opens the main window, unless the first-run tour is still going: then the tour comes to
    /// the front instead, so nothing (a reopen from Finder after Open Anyway, a click on the
    /// indicator) covers it. The main window opens once the tour is finished or skipped.
    private func showMain(page: String? = nil) {
        if onboarding.isOpen, !Settings.onboardingDone {
            onboarding.show()
        } else {
            mainWindow.show(page: page)
        }
    }

    // MARK: Freeing the speech model ("Keep AI models loaded")

    private var speechUnloadGeneration = 0

    /// Frees the speech model after the chosen idle time. Re-armed whenever a dictation starts
    /// or ends and when the model finishes loading; a dictation in progress cancels it.
    private func scheduleSpeechUnload(justLoaded: Bool = false) {
        speechUnloadGeneration += 1
        let generation = speechUnloadGeneration
        guard !state.isRecording, let delay = Settings.keepModelsLoaded.speechIdleSeconds else { return }
        // "After each dictation" and the model has only just loaded (the key was pressed to load
        // it): give the person a minute to dictate. Otherwise wait a moment so the finished text
        // is inserted first.
        attemptSpeechUnload(after: delay == 0 && justLoaded ? 60 : max(delay, 2), generation: generation)
    }

    private func attemptSpeechUnload(after delay: TimeInterval, generation: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.speechUnloadGeneration == generation, !self.state.isRecording else { return }
            // Still transcribing or cleaning up the last dictation: try again shortly.
            if self.dictation.state != .idle {
                self.attemptSpeechUnload(after: 1, generation: generation)
                return
            }
            self.dictation.unloadEngineIfIdle()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func updateStatusIcon(recording: Bool) {
        guard let button = statusItem.button else { return }
        button.image = Self.statusGlyph
        button.contentTintColor = recording ? .systemRed : nil
        button.toolTip = "Utter — hold \(state.hotkey.title) to dictate"
    }

    /// Five voice bars, matching the app icon.
    private static let statusGlyph: NSImage = {
        let heights: [CGFloat] = [6, 11, 16, 9, 5]
        let width: CGFloat = 2, gap: CGFloat = 1.5
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let total = CGFloat(heights.count) * width + CGFloat(heights.count - 1) * gap
            var x = (rect.width - total) / 2
            NSColor.black.setFill()
            for height in heights {
                let bar = NSRect(x: x, y: (rect.height - height) / 2, width: width, height: height)
                NSBezierPath(roundedRect: bar, xRadius: width / 2, yRadius: width / 2).fill()
                x += width + gap
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Utter"
        return image
    }()

    // MARK: Menu bar menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        state.refreshPermissions()

        let headline = state.isLocked ? "Listening — tap \(state.hotkey.title) to finish" : state.permissionsOK ? "Hold \(state.hotkey.title) to dictate" : "Setup needed — open Utter"
        menu.addItem(disabled(headline))
        if !state.engineReady { menu.addItem(disabled(state.engineStatus)) }
        menu.addItem(.separator())

        menu.addItem(item("Open Utter", #selector(showWindow)))
        let copy = item("Copy Last Dictation", #selector(copyLast))
        copy.isEnabled = !state.history.isEmpty
        menu.addItem(copy)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Utter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    @objc private func showWindow() { showMain() }

    /// View menu and Settings…: open the window at a page.
    @objc private func showPage(_ sender: NSMenuItem) {
        showMain(page: sender.representedObject as? String)
    }

    @objc private func openHelp() {
        if let url = URL(string: "https://github.com/Keshav-0907/utter#readme") { NSWorkspace.shared.open(url) }
    }

    @objc private func copyLast() {
        if let last = state.history.first { state.copy(last.text) }
    }

    // MARK: Main menu (needed for Cmd-V/C/X/A/W/Q inside our own window)

    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Utter", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let updates = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        updates.target = self
        appMenu.addItem(updates)
        appMenu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(showPage(_:)), keyEquivalent: ",")
        settings.target = self
        settings.representedObject = Page.settings.rawValue
        appMenu.addItem(settings)
        appMenu.addItem(.separator())
        let services = NSMenu(title: "Services")
        let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        servicesItem.submenu = services
        appMenu.addItem(servicesItem)
        NSApp.servicesMenu = services
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Utter", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Utter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        main.addItem(appItem)

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem()
        editItem.submenu = edit
        main.addItem(editItem)

        // View: every page of the window (⌘1, ⌘2, …) and the sidebar.
        let view = NSMenu(title: "View")
        for (index, page) in Page.allCases.enumerated() {
            let item = NSMenuItem(title: page.rawValue, action: #selector(showPage(_:)), keyEquivalent: "\(index + 1)")
            item.target = self
            item.representedObject = page.rawValue
            view.addItem(item)
        }
        view.addItem(.separator())
        let sidebar = NSMenuItem(title: "Toggle Sidebar", action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "s")
        sidebar.keyEquivalentModifierMask = [.command, .control]
        view.addItem(sidebar)
        let viewItem = NSMenuItem()
        viewItem.submenu = view
        main.addItem(viewItem)

        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        let windowItem = NSMenuItem()
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu

        let help = NSMenu(title: "Help")
        let helpItem = NSMenuItem(title: "Utter Help", action: #selector(openHelp), keyEquivalent: "?")
        helpItem.target = self
        help.addItem(helpItem)
        let tour = NSMenuItem(title: "Welcome Tour…", action: #selector(showTour), keyEquivalent: "")
        tour.target = self
        help.addItem(tour)
        let helpMenuItem = NSMenuItem()
        helpMenuItem.submenu = help
        main.addItem(helpMenuItem)
        NSApp.helpMenu = help

        return main
    }
}
