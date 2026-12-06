import AppKit
import SwiftUI

/// A small bubble that drops out of the recording indicator when another dictation app is
/// running: it names the app and offers the other keys, so you can move Utter off the key the
/// two apps would otherwise share. Shown at most once per run of the other app.
@MainActor
final class ConflictNoticeModel: ObservableObject {
    enum Phase: Equatable {
        case hidden
        /// Another dictation app is open; choose a different key or dismiss.
        case asking(OtherDictationApps.App)
        /// The key was changed from the notice.
        case changed(HotkeyChoice)
    }

    @Published var phase: Phase = .hidden
    @Published var current: HotkeyChoice = .rightOption
    /// The other app's settings show it uses the same key, so it takes the key before Utter.
    @Published var certain = false
    /// The notice hangs below the indicator (notch, top) rather than sitting above it (bottom).
    @Published var below = true
    var icon: NSImage?

    var onChoose: ((HotkeyChoice) -> Void)?
    var onNotNow: (() -> Void)?
    var onNeverForApp: (() -> Void)?

    /// The keys to offer: every key but the current one. Fn goes last, because it is the key
    /// other dictation apps most often use.
    var alternatives: [HotkeyChoice] {
        let others = HotkeyChoice.allCases.filter { $0 != current }
        return others.filter { $0 != .fn } + others.filter { $0 == .fn }
    }
}

/// A rounded bubble with a small pointer on its top or bottom edge, aimed at the indicator.
private struct BubbleShape: Shape {
    var pointerOnTop: Bool
    var radius: CGFloat = 14
    var pointerWidth: CGFloat = 16
    var pointerHeight: CGFloat = 7

    func path(in rect: CGRect) -> Path {
        let body = pointerOnTop
            ? CGRect(x: rect.minX, y: rect.minY + pointerHeight, width: rect.width, height: rect.height - pointerHeight)
            : CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - pointerHeight)
        var path = Path(roundedRect: body, cornerRadius: radius, style: .continuous)
        let mid = rect.midX, half = pointerWidth / 2
        var pointer = Path()
        let base = pointerOnTop ? body.minY + 0.5 : body.maxY - 0.5
        let tip = pointerOnTop ? rect.minY : rect.maxY
        let round: CGFloat = pointerOnTop ? 1.5 : -1.5
        pointer.move(to: CGPoint(x: mid - half, y: base))
        pointer.addLine(to: CGPoint(x: mid - 1.5, y: tip + round))
        pointer.addQuadCurve(to: CGPoint(x: mid + 1.5, y: tip + round), control: CGPoint(x: mid, y: tip))
        pointer.addLine(to: CGPoint(x: mid + half, y: base))
        pointer.closeSubpath()
        path.addPath(pointer)
        return path
    }
}

/// A key you can click to make it the dictation key, drawn like a keycap.
private struct KeyPill: View {
    let choice: HotkeyChoice
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Group {
                    if choice == .fn {
                        Image(systemName: "globe").font(.system(size: 11, weight: .medium))
                    } else {
                        Text(choice.symbol).font(.system(size: 13, weight: .medium))
                    }
                }
                .frame(width: 22, height: 20)
                .background {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.white.opacity(0.14))
                        .shadow(color: .black.opacity(0.4), radius: 0, y: 1)
                }
                Text(choice.title)
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize()
            }
            .foregroundStyle(.white)
            .padding(.leading, 5)
            .padding(.trailing, 10)
            .frame(height: 30)
            .background {
                Capsule(style: .continuous).fill(Color.white.opacity(hovering ? 0.16 : 0.09))
            }
            .overlay {
                Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityLabel("Use \(choice.title) to dictate")
    }
}

private struct ConflictNoticeView: View {
    @ObservedObject var model: ConflictNoticeModel
    static let width: CGFloat = 340
    /// Room around the bubble for its shadow, inside the panel.
    static let shadowRoom: CGFloat = 14

    var body: some View {
        content
            .frame(width: Self.width)
            .padding(.top, model.below ? 7 : 0)
            .padding(.bottom, model.below ? 0 : 7)
            .background {
                BubbleShape(pointerOnTop: model.below)
                    .fill(Color(white: 0.09).opacity(0.96))
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
            }
            .overlay {
                BubbleShape(pointerOnTop: model.below)
                    .stroke(LinearGradient(colors: [.white.opacity(0.2), .white.opacity(0.07)], startPoint: .top, endPoint: .bottom), lineWidth: 0.5)
            }
            .padding(Self.shadowRoom)
            .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .asking(let app):
            asking(app)
        case .changed(let choice):
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.green)
                Text("Utter now listens for \(Text(choice.title).fontWeight(.semibold)). Hold it to dictate.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(14)
            .accessibilityElement(children: .combine)
        case .hidden:
            EmptyView()
        }
    }

    private func asking(_ app: OtherDictationApps.App) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 11) {
                appIcon
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.certain ? "\(app.name) also uses \(model.current.title)" : "\(app.name) is also open")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(model.certain
                        ? "It takes the key before Utter can, so Utter does not hear you. Choose another key for Utter."
                        : "If it listens for \(model.current.title) too, both apps will type what you say. Choose another key for Utter.")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.68))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button { model.onNotNow?() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Color.white.opacity(0.1)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }

            HStack(spacing: 6) {
                ForEach(model.alternatives) { choice in
                    KeyPill(choice: choice) { model.onChoose?(choice) }
                }
            }

            HStack {
                Button("Don't remind me about \(app.name)") { model.onNeverForApp?() }
                Spacer()
                Button("Keep \(model.current.title)") { model.onNotNow?() }
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white.opacity(0.55))
        }
        .padding(14)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(app.name) is also open")
    }

    @ViewBuilder
    private var appIcon: some View {
        if let icon = model.icon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.12))
                .overlay { Image(systemName: "waveform").foregroundStyle(.white.opacity(0.7)) }
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
        }
    }
}

/// Takes the first click even though the panel never becomes key, so the buttons work
/// without first activating Utter (which would pull focus from the app you are typing in).
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class NoticePanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Shows the notice next to the indicator and acts on the answer.
@MainActor
final class ConflictNotice {
    private let panel: NSPanel
    private let model = ConflictNoticeModel()
    private let host: NSView
    private var generation = 0
    /// The process of each app the notice was dismissed for, so it returns only after that
    /// app is opened again (or Utter is).
    private var dismissed: [String: pid_t] = [:]
    private var showing: OtherDictationApps.App?

    init() {
        panel = NoticePanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 160),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        // Above the indicator, which itself sits above the menu bar.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let host = FirstClickHostingView(rootView: ConflictNoticeView(model: model))
        panel.contentView = host
        self.host = host

        model.onChoose = { [weak self] choice in self?.choose(choice) }
        model.onNotNow = { [weak self] in self?.dismiss() }
        model.onNeverForApp = { [weak self] in self?.neverForApp() }
    }

    /// Called as a dictation starts. Shows the notice if another dictation app is running and
    /// it was not already dismissed for that run of it. `anchor` is where the indicator is.
    /// `always` shows it even if it was dismissed for this run of the other app: used when you
    /// press the key and the other app takes it, so the press is never silently lost.
    func check(anchor: (point: NSPoint, below: Bool), always: Bool = false) {
        let key = AppState.shared.hotkey
        guard showing == nil,
              let other = OtherDictationApps.running(ignoring: AppState.shared.ignoredDictationApps, choice: key)
        else { return }
        if !always, dismissed[other.bundleID] == other.processID { return }
        NSLog("Utter: %@ is running and may share the dictation key", other.name)
        show(.asking(other), app: other, anchor: anchor)
    }

    private func show(_ phase: ConflictNoticeModel.Phase, app: OtherDictationApps.App, anchor: (point: NSPoint, below: Bool)) {
        generation += 1
        showing = app
        model.current = AppState.shared.hotkey
        model.certain = OtherDictationApps.sharesKey(app, with: model.current) == true
        model.icon = OtherDictationApps.icon(for: app)
        model.below = anchor.below
        model.phase = phase
        layout(anchor: anchor)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            panel.animator().alphaValue = 1
        }
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: "\(app.name) is also open. Choose another key for Utter.",
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
        hide(after: 20)
    }

    /// Just under the notch, or under the menu bar's middle on a screen without one, wherever the
    /// indicator is: the notice about another dictation app always appears in the same place.
    static func notchAnchor() -> (point: NSPoint, below: Bool) {
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
        let frame = screen.frame
        let top = screen.safeAreaInsets.top > 0 ? screen.safeAreaInsets.top : frame.maxY - screen.visibleFrame.maxY
        return (NSPoint(x: frame.midX, y: frame.maxY - top), true)
    }

    /// Sizes the panel to the bubble and centres its pointer on the indicator.
    private func layout(anchor: (point: NSPoint, below: Bool)) {
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let inset = ConflictNoticeView.shadowRoom
        var origin = NSPoint(x: anchor.point.x - size.width / 2, y: 0)
        // The pointer's tip touches the indicator's edge, 4 points away.
        origin.y = anchor.below ? anchor.point.y - 4 - size.height + inset : anchor.point.y + 4 - inset
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    private func choose(_ choice: HotkeyChoice) {
        NSLog("Utter: dictation key changed to %@ from the notice about another dictation app", choice.title)
        AppState.shared.hotkey = choice
        let anchorTop = model.below ? panel.frame.maxY : panel.frame.minY
        model.phase = .changed(choice)
        // Keep the pointer where it was while the bubble shrinks.
        let size = host.fittingSize
        let origin = NSPoint(x: panel.frame.midX - size.width / 2, y: model.below ? anchorTop - size.height : anchorTop)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        if let app = showing { dismissed[app.bundleID] = app.processID }
        hide(after: 2.2)
    }

    private func dismiss() {
        if let app = showing { dismissed[app.bundleID] = app.processID }
        hide(after: 0)
    }

    private func neverForApp() {
        if let app = showing { AppState.shared.ignoredDictationApps.insert(app.bundleID) }
        hide(after: 0)
    }

    private func hide(after delay: TimeInterval) {
        generation += 1
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.generation == current else { return }
            // Timed out without an answer: treat it as "not now".
            if case .asking = self.model.phase, let app = self.showing { self.dismissed[app.bundleID] = app.processID }
            self.showing = nil
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.18
                self.panel.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated {
                    guard self.generation == current else { return }
                    self.panel.orderOut(nil)
                    self.model.phase = .hidden
                }
            })
        }
    }
}

extension ConflictNotice {
    /// Draws the notice to PNG files, for checking the design without another dictation app.
    static func renderPreviews(to directory: URL) {
        let app = OtherDictationApps.App(bundleID: "com.electron.wispr-flow", name: "Wispr Flow", processID: 0)
        let icon = OtherDictationApps.icon(for: app)
        let cases: [(String, ConflictNoticeModel.Phase, Bool, HotkeyChoice)] = [
            ("notice-asking-below", .asking(app), true, .rightOption),
            ("notice-asking-above", .asking(app), false, .rightOption),
            ("notice-asking-fn", .asking(app), true, .fn),
            ("notice-changed", .changed(.rightCommand), true, .rightCommand),
        ]
        for (name, phase, below, current) in cases {
            let model = ConflictNoticeModel()
            model.phase = phase
            model.below = below
            model.current = current
            model.icon = icon
            for (suffix, backdrop) in [("", Color(white: 0.92)), ("-dark", Color(white: 0.16))] {
                let view = ConflictNoticeView(model: model).background(backdrop)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                guard let image = renderer.cgImage else { continue }
                let rep = NSBitmapImageRep(cgImage: image)
                try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("\(name)\(suffix).png"))
            }
        }
    }
}
