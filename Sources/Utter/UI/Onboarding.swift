import AppKit
import SwiftUI

/// The first-run walkthrough: what Utter does, the two permissions it needs, the dictation key,
/// the models, and a practice dictation. Every step can be skipped; Help → Welcome Tour opens
/// it again. Follows Apple's guidance: short, optional, and permissions asked for in context.
enum OnboardingStep: Int, CaseIterable {
    case welcome, microphone, accessibility, key, models, practice, done
}

struct OnboardingView: View {
    @ObservedObject var state: AppState
    @ObservedObject var cleanup: CleanupManager
    let finish: () -> Void
    @State private var step: OnboardingStep
    @State private var forward = true

    init(state: AppState, cleanup: CleanupManager, start: OnboardingStep = .welcome, finish: @escaping () -> Void) {
        self.state = state
        self.cleanup = cleanup
        self.finish = finish
        _step = State(initialValue: start)
    }

    /// Debug aid for `--tour-render <folder>`: saves every step as a PNG.
    static func renderSteps(to directory: URL, dark: Bool) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for step in OnboardingStep.allCases {
            let view = OnboardingView(state: .shared, cleanup: .shared, start: step) {}
                .environment(\.colorScheme, dark ? .dark : .light)
            let host = NSHostingView(rootView: view)
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.frame = NSRect(x: 0, y: 0, width: 640, height: 520)
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            let name = "\(step.rawValue)-\(step)\(dark ? "-dark" : "").png"
            try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent(name))
        }
        // The window shown when Accessibility was lost after an update.
        let repair = NSHostingView(rootView: PermissionRepairView(state: .shared) {}
            .environment(\.colorScheme, dark ? .dark : .light).background(.background))
        repair.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        repair.frame = NSRect(origin: .zero, size: repair.fittingSize)
        repair.layoutSubtreeIfNeeded()
        if let rep = repair.bitmapImageRepForCachingDisplay(in: repair.bounds) {
            repair.cacheDisplay(in: repair.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("repair\(dark ? "-dark" : "").png"))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                page
                    .id(step)
                    .transition(.asymmetric(
                        insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            Divider()
            footer
        }
        .frame(width: 640, height: 520)
        .background(.background)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(OnboardingStep.allCases, id: \.self) { item in
                    Capsule()
                        .fill(item == step ? Color.accentColor : Color.primary.opacity(item.rawValue < step.rawValue ? 0.35 : 0.12))
                        .frame(width: item == step ? 18 : 6, height: 6)
                }
            }
            .animation(.snappy, value: step)
            .accessibilityElement()
            .accessibilityLabel("Step \(step.rawValue + 1) of \(OnboardingStep.allCases.count)")
            Spacer()
            if step != .done {
                Button("Skip Tour", action: finish)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
                    .help("Close the tour. Help → Welcome Tour opens it again.")
                    .padding(.trailing, 6)
            }
            if step != .welcome {
                Button("Back") { go(-1) }
                    .controlSize(.large)
            }
            Button(continueTitle) { step == .done ? finish() : go(1) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }

    private var continueTitle: String {
        switch step {
        case .welcome: "Get Started"
        case .done: "Start Using Utter"
        case .microphone where state.micStatus != .authorized: "Not Now"
        case .accessibility where !state.axTrusted: "Not Now"
        default: "Continue"
        }
    }

    private func go(_ delta: Int) {
        guard let next = OnboardingStep(rawValue: step.rawValue + delta) else { return }
        forward = delta > 0
        withAnimation(.smooth(duration: 0.35)) { step = next }
    }

    // MARK: Pages

    @ViewBuilder
    private var page: some View {
        switch step {
        case .welcome: welcome
        case .microphone: microphone
        case .accessibility: accessibility
        case .key: keyChoice
        case .models: models
        case .practice: OnboardingPractice(state: state)
        case .done: done
        }
    }

    private var welcome: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text("Welcome to Utter").font(.largeTitle.weight(.semibold))
                Text("Hold a key, speak, and Utter types what you meant, in any app.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            VStack(alignment: .leading, spacing: 12) {
                feature("lock.shield", "Private", "Your voice is turned into text on this Mac. Nothing is uploaded.")
                feature("wand.and.stars", "Says what you meant", "Drops the “um”s and keeps the version you settled on when you change your mind.")
                feature("bolt", "Fast", "Text appears at your cursor moments after you let go.")
            }
            .padding(.top, 6)
            Text("Setting up takes about a minute.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(36)
    }

    private func feature(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: 440, alignment: .leading)
    }

    private var microphone: some View {
        let granted = state.micStatus == .authorized
        return StepLayout(
            icon: "mic.fill", title: "Let Utter hear you",
            text: "Utter listens only while you hold your dictation key, and turns your voice into text on this Mac. The recording is never saved or sent anywhere."
        ) {
            PermissionStatus(
                granted: granted, grantedText: "Microphone allowed",
                actionTitle: state.micStatus == .notDetermined ? "Allow Microphone" : "Open System Settings",
                action: state.requestMicrophone)
            if !granted, state.micStatus != .notDetermined {
                Text("Turn on Utter under Privacy & Security → Microphone, then come back here.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
    }

    private var accessibility: some View {
        StepLayout(
            icon: "accessibility", title: "Let Utter type for you",
            text: "To notice your dictation key in any app and type the text where your cursor is, macOS asks you to switch Utter on under Privacy & Security → Accessibility."
        ) {
            PermissionStatus(
                granted: state.axTrusted, grantedText: "Accessibility allowed",
                actionTitle: "Open System Settings", action: state.requestAccessibility)
            if !state.axTrusted {
                Text("Find Utter in the list and turn it on. This page updates by itself.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                // System Settings sometimes leaves a newly installed app out of the list.
                VStack(spacing: 8) {
                    Text("Not in the list? Click + under it and choose Utter, or drag Utter in from Finder.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Show Utter in Finder", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                    .controlSize(.small)
                }
                .padding(.top, 4)
            }
        }
    }

    private var keyChoice: some View {
        StepLayout(
            icon: "keyboard", title: "Choose your dictation key",
            text: "Hold it while you speak and let go to type. Double-tap it to keep listening without holding."
        ) {
            HStack(spacing: 12) {
                ForEach(HotkeyChoice.allCases) { choice in
                    KeyOption(choice: choice, selected: state.hotkey == choice) { state.hotkey = choice }
                }
            }
            if let other = state.keyClash {
                Label("\(other.name) is open\(state.keyClashCertain ? " and also uses \(state.hotkey.title)" : ""). Pick a different key so the two don't clash.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }
        }
        .onAppear { state.refreshKeyClash() }
    }

    private var models: some View {
        let model = DefaultSetup.cleanupModel
        let specs = MacSpecs.current
        let applied = DefaultSetup.isApplied(state: state, cleanup: cleanup)
        return StepLayout(
            icon: "cpu", title: "Set up the AI models",
            text: "Utter runs two small AI models on this Mac: one turns speech into text, one tidies it up. They download once, then work offline."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Recommended for your Mac").font(.body.weight(.semibold))
                        Text("\(specs.chip), \(Int(specs.memoryGB.rounded())) GB memory")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if applied {
                        Label("In use", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Download and Use") { DefaultSetup.apply(state: state, cleanup: cleanup) }
                            .buttonStyle(.borderedProminent)
                            .disabled(state.isRecording)
                    }
                }
                Divider()
                modelRow("waveform", "Speech", DefaultSetup.speechName, speechStatus)
                modelRow("wand.and.stars", "Cleanup", model.name, cleanupStatus(model))
            }
            .padding(16)
            .frame(maxWidth: 460)
            .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text("You can change models any time on the Models page.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func modelRow(_ icon: String, _ kind: String, _ name: String, _ status: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 20).accessibilityHidden(true)
            Text(kind).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
            Text(name).fontWeight(.medium)
            Spacer()
            Text(status).font(.callout).foregroundStyle(.secondary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private var speechStatus: String {
        guard state.engineID == DefaultSetup.speechID else { return "450 MB" }
        return state.engineReady ? "Ready" : state.engineStatus
    }

    private func cleanupStatus(_ model: CleanupModel) -> String {
        switch cleanup.installs[model.id] {
        case .downloading(let progress): "Downloading \(Int(progress.fraction * 100))%"
        case .installed: cleanup.choice == model.id && cleanup.enabled ? "Ready" : "Downloaded"
        case .failed: "Download failed"
        default: String(format: "%.1f GB", model.sizeGB)
        }
    }

    private var done: some View {
        StepLayout(
            icon: "checkmark.seal.fill", title: "You're all set",
            text: "Hold \(state.hotkey.title) in any app, speak, and let go."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                tip("capsule.portrait", "A small pill sits near the notch while Utter waits. Click it to dictate hands-free.")
                tip("menubar.rectangle", "Utter lives in the menu bar. Close this window and it keeps working.")
                tip("clock", "Everything you dictate is in History, so you can copy it again.")
                tip("questionmark.circle", "Help → Welcome Tour shows this again.")
            }
            .frame(maxWidth: 460)
        }
    }

    private func tip(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(Color.accentColor).frame(width: 24).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The common layout of a step: an icon, a title, a short explanation, then the step's controls.
private struct StepLayout<Content: View>: View {
    let icon: String
    let title: String
    let text: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text(title).font(.title.weight(.semibold))
                Text(text)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 470)
            }
            VStack(spacing: 12) { content }
                .padding(.top, 4)
        }
        .padding(36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Granted (a green check) or a button that asks.
private struct PermissionStatus: View {
    let granted: Bool
    let grantedText: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        if granted {
            Label(grantedText, systemImage: "checkmark.circle.fill")
                .font(.title3.weight(.medium))
                .foregroundStyle(.green)
                .transition(.scale.combined(with: .opacity))
        } else {
            Button(actionTitle, action: action)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
    }
}

/// One dictation key, drawn as a keycap you can pick.
private struct KeyOption: View {
    let choice: HotkeyChoice
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Group {
                    if choice == .fn { Image(systemName: "globe") } else { Text(choice.symbol) }
                }
                .font(.system(size: 26, weight: .medium))
                .frame(width: 58, height: 52)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.background))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(nsColor: .separatorColor)))
                .shadow(color: .black.opacity(0.12), radius: 0, y: 2)
                Text(choice.title).font(.callout.weight(.medium))
            }
            .padding(14)
            .frame(width: 140)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(hovering ? 0.05 : 0.03)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 2))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(choice.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A box to dictate into, with a sentence to try. Turns green once text arrives.
private struct OnboardingPractice: View {
    @ObservedObject var state: AppState
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        StepLayout(
            icon: "text.cursor", title: "Try it",
            text: "Click in the box, hold \(state.hotkey.title), and say something. Try changing your mind halfway:"
        ) {
            Text("“Send the report to Rahul, no actually send it to Priya.”")
                .font(.title3.weight(.medium))
                .multilineTextAlignment(.center)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                if text.isEmpty {
                    Text(state.isRecording ? "Listening…" : "Your words appear here")
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .padding(10)
            .frame(maxWidth: 460, minHeight: 70, maxHeight: 90)
            .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(text.isEmpty ? Color.clear : Color.green.opacity(0.6), lineWidth: 1.5))
            if !text.isEmpty {
                Label("That's it. It works in every app.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else if !state.permissionsOK {
                Text("Dictation needs the microphone and Accessibility permissions from the earlier steps.")
                    .font(.callout).foregroundStyle(.orange).multilineTextAlignment(.center)
            }
        }
        .onAppear { focused = true }
    }
}

/// The window the walkthrough runs in.
@MainActor
final class OnboardingWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    var onClose: (() -> Void)?
    var isOpen: Bool { window != nil }

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 520),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "Welcome to Utter"
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: OnboardingView(
            state: AppState.shared, cleanup: CleanupManager.shared) { [weak self] in self?.close() })
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        Settings.onboardingDone = true
        window = nil
        onClose?()
    }
}
