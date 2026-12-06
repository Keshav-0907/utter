import AppKit
import Combine
import SwiftUI

@MainActor
final class HUDModel: ObservableObject {
    enum Phase: Equatable {
        /// Nothing on screen ("Show Utter when idle" is off).
        case hidden
        /// Not dictating: a small quiet pill that says what to do when hovered.
        case idle
        case listening, processing
        case message(String)
    }

    /// How the indicator is drawn, decided each time it appears.
    enum Layout: Equatable {
        /// Wings grow out of both sides of the camera notch.
        case notch(width: CGFloat, height: CGFloat)
        /// A floating pill, hanging from the top or resting on the bottom of the screen.
        case top, bottom
    }

    /// What the idle pill tells you when you hover it.
    enum IdleStatus: Equatable {
        /// Hold the key (or click) to dictate.
        case ready
        /// The speech model was freed to save memory; the next dictation loads it again.
        case unloaded
        case loading
        /// Microphone or Accessibility permission is missing.
        case setupNeeded
        /// The speech model could not be loaded.
        case problem

        /// Clicking opens the window instead of dictating.
        var needsAttention: Bool { self == .setupNeeded || self == .problem }
    }

    static let barCount = 7

    @Published var phase: Phase = .hidden
    @Published var layout: Layout = .bottom
    @Published var levels = [CGFloat](repeating: 0, count: HUDModel.barCount)
    @Published var text = ""
    @Published var showText = false
    @Published var locked = false
    @Published var idleStatus: IdleStatus = .ready
    @Published var hotkeyTitle = HotkeyChoice.rightOption.title
    /// The pointer is over the idle pill, so it shows its hint.
    @Published var hovering = false

    /// The part of the indicator that takes the mouse, in the panel's top-left coordinates.
    /// Not published: it is written during layout.
    var hitFrame: CGRect = .zero
    /// VoiceOver's "press" on the indicator.
    var onActivate: (() -> Void)?

    /// The idle pill shrunk to its quiet resting size.
    var idleCollapsed: Bool { phase == .idle && !hovering }
}

/// The notch's outline: flat top, small outward curves where it meets the menu bar,
/// and rounded bottom corners. Drawn wider than the notch, it looks like the notch grew.
private struct NotchShape: Shape {
    var topRadius: CGFloat = 6
    var bottomRadius: CGFloat = 12

    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let t = topRadius
        let b = min(bottomRadius, (rect.height - t) / 2, (rect.width - 2 * t) / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + t, y: rect.minY + t), control: CGPoint(x: rect.minX + t, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + t, y: rect.maxY - b))
        path.addQuadCurve(to: CGPoint(x: rect.minX + t + b, y: rect.maxY), control: CGPoint(x: rect.minX + t, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - t - b, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - t, y: rect.maxY - b), control: CGPoint(x: rect.maxX - t, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - t, y: rect.minY + t))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - t, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// Sizes shared by every layout, so the notch and the pill read as the same indicator.
private enum Metrics {
    static let barWidth: CGFloat = 3
    static let barSpacing: CGFloat = 2.5
    static let barMin: CGFloat = 3
    static let barMax: CGFloat = 16
    static let pillHeight: CGFloat = 32
    /// The resting idle pill.
    static let idleWidth: CGFloat = 40
    static let idleHeight: CGFloat = 9
    /// The resting idle mark under the notch.
    static let notchMarkWidth: CGFloat = 36
    static let notchMarkHeight: CGFloat = 5
    /// Room around the pill for its shadow, inside the panel.
    static let shadowRoom: CGFloat = 12
    /// Quieter at the edges, so the bars read as one voice shape rather than a meter.
    static let envelope: [CGFloat] = [0.55, 0.78, 0.93, 1, 0.93, 0.78, 0.55]
}

private struct HUDView: View {
    @ObservedObject var model: HUDModel
    /// System Settings → Accessibility → Display → Reduce motion: no springs, no breathing.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch model.layout {
            case .notch(let width, let height):
                VStack(spacing: 0) {
                    ZStack(alignment: .top) {
                        island(notchWidth: width, notchHeight: height)
                        notchMark(notchWidth: width, notchHeight: height)
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.hitFrame = $0 }
                    Spacer(minLength: 0)
                }
            case .top:
                VStack(spacing: 0) {
                    if model.phase != .hidden { pill(edge: .top).transition(pillTransition(anchor: .top)) }
                    Spacer(minLength: 0)
                }
            case .bottom:
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    if model.phase != .hidden { pill(edge: .bottom).transition(pillTransition(anchor: .bottom)) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(duration: 0.32, bounce: 0.2), value: model.phase)
        .animation(reduceMotion ? .easeInOut(duration: 0.12) : .spring(duration: 0.3, bounce: 0.15), value: model.hovering)
        .animation(reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.1), value: model.text.isEmpty)
        .animation(reduceMotion ? nil : .spring(duration: 0.22), value: model.locked)
        .animation(.easeInOut(duration: 0.2), value: model.idleStatus)
    }

    private func pillTransition(anchor: UnitPoint) -> AnyTransition {
        .scale(scale: 0.8, anchor: anchor).combined(with: .opacity)
    }

    // MARK: Idle

    /// What the idle pill says when hovered.
    private var idleText: Text {
        switch model.idleStatus {
        case .ready, .unloaded:
            Text("Click or hold \(Text(model.hotkeyTitle).fontWeight(.semibold).foregroundStyle(.white)) to dictate")
        case .loading: Text("Loading speech model…")
        case .setupNeeded: Text("Finish setting up Utter")
        case .problem: Text("Speech model didn't load")
        }
    }

    private var idleLabel: String {
        switch model.idleStatus {
        case .ready, .unloaded: "Utter. Click or hold \(model.hotkeyTitle) to dictate."
        case .loading: "Utter. Loading speech model."
        case .setupNeeded: "Utter. Finish setting up Utter."
        case .problem: "Utter. The speech model didn't load."
        }
    }

    /// What VoiceOver reads for the indicator in any state.
    private var accessibilityText: String {
        switch model.phase {
        case .idle, .hidden: idleLabel
        case .listening: model.locked ? "Listening hands-free. Click to finish." : "Listening"
        case .processing: "Finishing"
        case .message(let message): message
        }
    }

    /// The small mark before the hint: a calm dot, an orange dot, or a spinner.
    @ViewBuilder
    private var idleGlyph: some View {
        switch model.idleStatus {
        case .ready, .unloaded:
            Circle().fill(Color.white.opacity(0.55)).frame(width: 6, height: 6).frame(width: 12, height: 12)
        case .loading:
            Spinner()
        case .setupNeeded, .problem:
            Circle().fill(Color.orange).frame(width: 7, height: 7).frame(width: 12, height: 12)
        }
    }

    /// Dimmer while the speech model is not ready, so the resting pill reads as "not yet".
    private var idleDimmed: Bool { model.idleStatus == .loading || model.idleStatus == .unloaded }

    // MARK: Notch

    private static let wingWidth: CGFloat = 46
    private static let ear: CGFloat = 6

    /// Text shown in a strip under the notch, if any.
    private var caption: Text? {
        switch model.phase {
        case .message(let message): Text(message)
        case .listening where model.showText && !model.text.isEmpty: Text(model.text)
        case .idle where model.hovering: idleText
        default: nil
        }
    }

    private func island(notchWidth: CGFloat, notchHeight: CGFloat) -> some View {
        let open = model.phase != .hidden && !model.idleCollapsed
        // Messages have nothing to show in the wings; keep just enough width for the text.
        let isMessage = if case .message = model.phase { true } else { false }
        let wing = open ? (isMessage ? 18 : Self.wingWidth) : 0
        let captionHeight: CGFloat = open && caption != nil ? 28 : 0
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                leftWing.frame(width: wing)
                Color.clear.frame(width: notchWidth)
                rightWing.frame(width: wing)
            }
            .frame(height: notchHeight)
            if let caption, open {
                caption
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(isMessage ? 1 : 0.92))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .padding(.horizontal, 14)
                    .frame(width: notchWidth + 2 * wing, height: captionHeight, alignment: .center)
                    .padding(.bottom, 2)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, Self.ear)
        .background(NotchShape(topRadius: Self.ear, bottomRadius: captionHeight > 0 ? 16 : 11).fill(Color.black))
        .opacity(open ? 1 : 0)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(model.phase == .idle || model.locked ? .isButton : [])
        .accessibilityAction { model.onActivate?() }
    }

    /// The resting idle state under the notch: a slim pill hugging its bottom edge.
    private func notchMark(notchWidth: CGFloat, notchHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(width: notchWidth, height: notchHeight + 3)
            Capsule(style: .continuous)
                .fill(Color.black.opacity(0.6))
                .overlay { Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5) }
                .overlay {
                    if model.idleStatus.needsAttention {
                        Circle().fill(Color.orange).frame(width: 3, height: 3)
                    }
                }
                .frame(width: Metrics.notchMarkWidth, height: Metrics.notchMarkHeight)
                .opacity(idleDimmed ? 0.55 : 1)
        }
        .opacity(model.idleCollapsed ? 1 : 0)
        .accessibilityHidden(!model.idleCollapsed)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(idleLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.onActivate?() }
    }

    private var leftWing: some View {
        Group {
            switch model.phase {
            case .listening:
                stateGlyph
            case .processing:
                Spinner()
            case .idle:
                idleGlyph
            default:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var rightWing: some View {
        Group {
            switch model.phase {
            case .listening: LevelBars(levels: model.levels)
            case .processing: ShimmerBars()
            case .idle where !model.idleStatus.needsAttention && model.idleStatus != .loading: IdleBars(dim: idleDimmed)
            default: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Red dot while holding the key; a lock once hands-free.
    @ViewBuilder
    private var stateGlyph: some View {
        if model.locked {
            Image(systemName: "lock.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 12, height: 12)
                .transition(.scale(scale: 0.5).combined(with: .opacity))
        } else {
            RecordingDot()
                .frame(width: 12, height: 12)
                .transition(.scale(scale: 0.5).combined(with: .opacity))
        }
    }

    // MARK: Pill

    /// The pill, resting against `edge` of its slot so it grows away from the screen edge.
    private func pill(edge: VerticalAlignment) -> some View {
        let collapsed = model.idleCollapsed
        return HStack(spacing: 10) {
            switch model.phase {
            case .idle:
                if collapsed {
                    if model.idleStatus.needsAttention {
                        Circle().fill(Color.orange).frame(width: 5, height: 5)
                    }
                } else {
                    if model.idleStatus == .ready || model.idleStatus == .unloaded {
                        IdleBars(dim: idleDimmed)
                    } else {
                        idleGlyph
                    }
                    idleText
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                        .fixedSize()
                        .transition(.opacity)
                }
            case .listening:
                stateGlyph
                LevelBars(levels: model.levels)
                if model.showText, !model.text.isEmpty {
                    Text(model.text)
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                        .truncationMode(.head)
                        .frame(maxWidth: 300, alignment: .trailing)
                        .fixedSize(horizontal: true, vertical: false)
                        .transition(.opacity)
                }
            case .processing:
                Spinner()
                ShimmerBars()
            case .message(let message):
                Text(message)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
            case .hidden:
                EmptyView()
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white)
        .padding(.horizontal, collapsed ? 0 : 14)
        .frame(width: collapsed ? Metrics.idleWidth : nil, height: collapsed ? Metrics.idleHeight : Metrics.pillHeight)
        .frame(minWidth: collapsed ? nil : 64)
        .background {
            Capsule(style: .continuous)
                .fill(collapsed ? Color.black.opacity(0.55) : Color(white: 0.09).opacity(0.92))
                .shadow(color: .black.opacity(collapsed ? 0.18 : 0.28), radius: collapsed ? 3 : 8, y: collapsed ? 1 : 3)
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(
                    collapsed
                        ? AnyShapeStyle(Color.white.opacity(0.4))
                        : AnyShapeStyle(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom)),
                    lineWidth: 0.5
                )
        }
        .clipShape(Capsule(style: .continuous))
        .opacity(collapsed && idleDimmed ? 0.55 : 1)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.hitFrame = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(model.phase == .idle || model.locked ? .isButton : [])
        .accessibilityAction { model.onActivate?() }
        .frame(height: Metrics.pillHeight, alignment: Alignment(horizontal: .center, vertical: edge))
        .padding(.vertical, Metrics.shadowRoom)
    }
}

/// The level bars at rest: the same footprint as `LevelBars`, so the idle pill turns into the
/// listening one without the bars jumping.
private struct IdleBars: View {
    var dim = false

    var body: some View {
        HStack(spacing: Metrics.barSpacing) {
            ForEach(0..<HUDModel.barCount, id: \.self) { index in
                Capsule()
                    .fill(Color.white.opacity(dim ? 0.3 : 0.55))
                    .frame(width: Metrics.barWidth, height: Metrics.barMin + Metrics.envelope[index] * 4)
            }
        }
        .frame(height: Metrics.barMax)
        .accessibilityHidden(true)
    }
}

/// Microphone level, newest sample on the right.
private struct LevelBars: View {
    let levels: [CGFloat]

    var body: some View {
        HStack(spacing: Metrics.barSpacing) {
            ForEach(0..<HUDModel.barCount, id: \.self) { index in
                let level = min(max(levels[index], 0), 1) * Metrics.envelope[index]
                Capsule()
                    .fill(Color.white)
                    .frame(width: Metrics.barWidth, height: Metrics.barMin + level * (Metrics.barMax - Metrics.barMin))
            }
        }
        .frame(height: Metrics.barMax)
        .animation(.smooth(duration: 0.12), value: levels)
        .accessibilityHidden(true)
    }
}

/// A red dot that breathes while the microphone is open.
private struct RecordingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let pulse = reduceMotion ? 1 : 0.5 + 0.5 * sin(t * 3.5)
            Circle()
                .fill(Color(red: 1, green: 0.27, blue: 0.23))
                .frame(width: 8, height: 8)
                .shadow(color: Color.red.opacity(0.35 + 0.35 * pulse), radius: 3)
                .opacity(0.75 + 0.25 * pulse)
        }
        .accessibilityLabel("Recording")
    }
}

/// A small arc that turns while the text is being finished.
private struct Spinner: View {
    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                Circle().stroke(Color.white.opacity(0.18), lineWidth: 1.75)
                Circle()
                    .trim(from: 0, to: 0.3)
                    .stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 1.75, lineCap: .round))
                    .rotationEffect(.degrees((t * 360).truncatingRemainder(dividingBy: 360)))
            }
            .frame(width: 10, height: 10)
        }
        .frame(width: 12, height: 12)
        .accessibilityLabel("Finishing")
    }
}

/// The level bars, replaced by a wave running across them while the text is being finished.
private struct ShimmerBars: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            // Frozen mid-wave when motion is reduced; the spinner beside it still shows progress.
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            HStack(spacing: Metrics.barSpacing) {
                ForEach(0..<HUDModel.barCount, id: \.self) { index in
                    let wave = 0.5 + 0.5 * sin(t * 6 - Double(index) * 0.75)
                    Capsule()
                        .fill(Color.white.opacity(0.35 + 0.55 * wave))
                        .frame(width: Metrics.barWidth, height: Metrics.barMin + 1 + wave * 7)
                }
            }
            .frame(height: Metrics.barMax)
        }
        .accessibilityHidden(true)
    }
}


/// A panel allowed to sit over the menu bar (normal windows are pushed below it). It never
/// becomes key or main, so clicking the indicator leaves the app you are typing in active.
private final class IndicatorPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Lies over the SwiftUI content and takes the panel's mouse events: pointer movement for the
/// hover hint, and a click. The panel only lets the mouse through while it is over the pill.
private final class ClickCatcher: NSView {
    var onMove: (() -> Void)?
    var onClick: (() -> Void)?
    private var pressed = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self
        ))
    }

    override func mouseMoved(with event: NSEvent) { onMove?() }
    override func mouseEntered(with event: NSEvent) { onMove?() }
    override func mouseExited(with event: NSEvent) { onMove?() }
    override func mouseDown(with event: NSEvent) { pressed = true }

    override func mouseUp(with event: NSEvent) {
        guard pressed else { return }
        pressed = false
        onClick?()
    }
}

/// The on-screen indicator: around the notch, or a pill at the top or bottom of the screen
/// (Settings → Indicator). While idle it rests as a small pill that explains itself on hover
/// and starts a hands-free dictation on click; level bars while listening, a wave while finishing.
/// Never takes focus, and takes the mouse only while the pointer is over the pill.
@MainActor
final class HUD {
    /// A click on the indicator while it is ready (or hands-free listening).
    var onClick: (() -> Void)?

    private let panel: NSPanel
    private let model = HUDModel()
    private let size = NSSize(width: 560, height: 90)
    private var generation = 0
    private var observers: Set<AnyCancellable> = []
    private var mouseMonitors: [Any] = []
    /// Re-checks the pointer while it is over the pill, in case an exit event is missed.
    private var hoverTimer: Timer?
    /// Where the panel was last put, to notice a changed setting or screen.
    private var placedPosition: IndicatorPosition?
    private var placedScreen: NSRect?

    init() {
        panel = IndicatorPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        // Above the menu bar, so the notch wings are not covered by it.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.acceptsMouseMovedEvents = true
        // Panels hide themselves when their app is not frontmost; this one must show over other apps.
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let container = NSView(frame: NSRect(origin: .zero, size: size))
        let host = NSHostingView(rootView: HUDView(model: model))
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        let catcher = ClickCatcher(frame: container.bounds)
        catcher.autoresizingMask = [.width, .height]
        catcher.onMove = { [weak self] in self?.trackMouse() }
        catcher.onClick = { [weak self] in self?.clicked() }
        container.addSubview(catcher)
        panel.contentView = container
        model.onActivate = { [weak self] in self?.clicked() }

        // Follow the settings, permissions and the speech model's state.
        AppState.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncIdle() }
            .store(in: &observers)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.model.phase == .idle else { return }
                self.place()
            }
            .store(in: &observers)
        syncIdle()
    }

    func listening() {
        model.text = ""
        model.levels = [CGFloat](repeating: 0, count: HUDModel.barCount)
        model.showText = Settings.showLiveText
        model.locked = false
        present(.listening)
    }

    func locked(_ value: Bool) {
        model.locked = value
    }

    func level(_ value: CGFloat) {
        guard model.phase == .listening else { return }
        model.levels.removeFirst()
        model.levels.append(value)
    }

    func partial(_ text: String) {
        model.text = text
    }

    func processing() {
        present(.processing)
    }

    func message(_ text: String, for duration: TimeInterval = 1.6) {
        present(.message(text))
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.generation == current else { return }
            self.hide()
        }
    }

    /// Back to rest: the idle pill, or nothing when "Show Utter when idle" is off.
    func hide() {
        generation += 1
        if AppState.shared.showIdleIndicator {
            model.phase = .idle
            trackMouse()
            return
        }
        let current = generation
        model.phase = .hidden
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.generation == current else { return }
            self.panel.orderOut(nil)
            self.panel.ignoresMouseEvents = true
        }
    }

    private func present(_ phase: HUDModel.Phase) {
        generation += 1
        if model.phase == .hidden {
            place()
            panel.orderFrontRegardless()
            // Let the closed state render first so the wings grow out of the notch.
            DispatchQueue.main.async { [weak self] in self?.model.phase = phase }
            return
        }
        // Resting on another screen than the one being used: move it there first.
        if model.phase == .idle, screenUnderPointer()?.frame != placedScreen { place() }
        panel.orderFrontRegardless()
        model.phase = phase
    }

    // MARK: Idle

    private func syncIdle() {
        let app = AppState.shared
        if model.hotkeyTitle != app.hotkey.title { model.hotkeyTitle = app.hotkey.title }
        let status: HUDModel.IdleStatus =
            if !app.permissionsOK { .setupNeeded }
            else if app.engineReady { .ready }
            else if app.engineUnloaded { .unloaded }
            else if app.engineStatus.hasPrefix("Could not") { .problem }
            else { .loading }
        if model.idleStatus != status { model.idleStatus = status }

        if app.showIdleIndicator {
            startMouseTracking()
            if model.phase == .hidden {
                generation += 1
                place()
                panel.orderFrontRegardless()
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.model.phase == .hidden else { return }
                    self.model.phase = .idle
                }
            } else if model.phase == .idle, app.indicatorPosition != placedPosition {
                place()
            }
        } else {
            stopMouseTracking()
            panel.ignoresMouseEvents = true
            model.hovering = false
            if model.phase == .idle { hide() }
        }
    }

    private func startMouseTracking() {
        guard mouseMonitors.isEmpty else { return }
        // Pointer movement over other apps; no permission is needed to watch the mouse.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.trackMouse() }
        }) {
            mouseMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved], handler: { [weak self] event in
            MainActor.assumeIsolated { self?.trackMouse() }
            return event
        }) {
            mouseMonitors.append(local)
        }
    }

    private func stopMouseTracking() {
        mouseMonitors.forEach(NSEvent.removeMonitor)
        mouseMonitors = []
        hoverTimer?.invalidate()
        hoverTimer = nil
    }

    /// The pill's area on screen, with a little slack so the small resting pill is easy to hit.
    private var hotRect: NSRect? {
        let frame = model.hitFrame
        guard panel.isVisible, frame.width > 0 else { return nil }
        let rect = NSRect(x: panel.frame.minX + frame.minX, y: panel.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
        let slack: CGFloat = model.idleCollapsed ? 8 : 4
        return rect.insetBy(dx: -slack, dy: -slack)
    }

    /// Lets the mouse through everywhere except over the pill, and shows the hint on hover.
    private func trackMouse() {
        let mouse = NSEvent.mouseLocation
        let clickable = model.phase == .idle || (model.phase == .listening && model.locked)
        let inside = clickable && (hotRect?.contains(mouse) ?? false)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        let hover = inside && model.phase == .idle
        if model.hovering != hover { model.hovering = hover }

        if inside, hoverTimer == nil {
            hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.trackMouse() }
            }
        } else if !inside {
            hoverTimer?.invalidate()
            hoverTimer = nil
        }

        // Resting: follow the pointer to another screen.
        if model.phase == .idle, !inside, let screen = screenUnderPointer(), screen.frame != placedScreen {
            place()
        }
    }

    private func clicked() {
        let app = AppState.shared
        if model.phase == .idle, model.idleStatus.needsAttention {
            model.hovering = false
            app.onShowWindow?(model.idleStatus == .setupNeeded ? .home : .models)
            return
        }
        onClick?()
    }

    // MARK: Placement

    private func screenUnderPointer() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
    }

    /// Picks the screen under the pointer and puts the panel where the setting says.
    private func place() {
        guard let screen = screenUnderPointer() else { return }
        var position = Settings.indicatorPosition
        placedPosition = position
        placedScreen = screen.frame

        if position == .notch, let notch = Self.notch(of: screen) {
            model.layout = .notch(width: notch.width, height: notch.height)
            panel.setFrameOrigin(NSPoint(x: notch.midX - size.width / 2, y: screen.frame.maxY - size.height))
            return
        }
        if position == .notch { position = .top }

        // The pill sits `Metrics.shadowRoom` inside the panel, leaving room for its shadow.
        let visible = screen.visibleFrame
        if position == .top {
            model.layout = .top
            panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.maxY - size.height + Metrics.shadowRoom - 8))
        } else {
            model.layout = .bottom
            panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.minY - Metrics.shadowRoom + 12))
        }
    }

    /// Where a notice attached to the indicator should point: the middle of the indicator's
    /// edge that faces into the screen, and whether the notice hangs below it (or sits above).
    /// Leaves room under the notch for the live-text strip, so the two never overlap.
    func noticeAnchor() -> (point: NSPoint, below: Bool) {
        let frame = panel.frame
        switch model.layout {
        case .notch(_, let height):
            return (NSPoint(x: frame.midX, y: frame.maxY - height - 30), true)
        case .top:
            return (NSPoint(x: frame.midX, y: frame.maxY - Metrics.shadowRoom - Metrics.pillHeight), true)
        case .bottom:
            return (NSPoint(x: frame.midX, y: frame.minY + Metrics.shadowRoom + Metrics.pillHeight), false)
        }
    }

    /// The camera notch of a screen, in screen coordinates, or nil when it has none.
    private static func notch(of screen: NSScreen) -> NSRect? {
        guard screen.safeAreaInsets.top > 0,
              let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea
        else { return nil }
        let height = screen.safeAreaInsets.top
        // Widths only: they mean the same whether the areas are reported in screen or global coordinates.
        let x = screen.frame.minX + left.width
        let width = screen.frame.width - left.width - right.width
        guard width > 0 else { return nil }
        return NSRect(x: x, y: screen.frame.maxY - height, width: width, height: height)
    }
}

extension HUD {
    /// Draws each indicator state to PNG files, for checking the design without a screen
    /// capture. A notch of a 13-inch MacBook Air is assumed; notch states are drawn under a
    /// stand-in menu bar and notch (light and dark), pill states over a light and a dark desktop.
    static func renderPreviews(to directory: URL) {
        struct Preview {
            let name: String
            let layout: HUDModel.Layout
            let phase: HUDModel.Phase
            var locked = false
            var text = ""
            var hovering = false
            var idle: HUDModel.IdleStatus = .ready
        }
        let notch = HUDModel.Layout.notch(width: 185, height: 32)
        var states: [Preview] = [
            Preview(name: "notch-listening", layout: notch, phase: .listening),
            Preview(name: "notch-locked", layout: notch, phase: .listening, locked: true),
            Preview(name: "notch-live-text", layout: notch, phase: .listening, text: "send it to Priya by Thursday"),
            Preview(name: "notch-processing", layout: notch, phase: .processing),
            Preview(name: "notch-message", layout: notch, phase: .message("Didn't catch that")),
            Preview(name: "top-listening", layout: .top, phase: .listening),
            Preview(name: "top-locked", layout: .top, phase: .listening, locked: true),
            Preview(name: "bottom-live-text", layout: .bottom, phase: .listening, text: "send it to Priya by Thursday"),
            Preview(name: "bottom-live-text-long", layout: .bottom, phase: .listening,
                    text: "and then update the name and the assignee based on what is already there in the sheet"),
            Preview(name: "bottom-processing", layout: .bottom, phase: .processing),
            Preview(name: "bottom-message", layout: .bottom, phase: .message("Didn't catch that")),
        ]
        for (prefix, layout) in [("notch", notch), ("top", .top), ("bottom", HUDModel.Layout.bottom)] {
            states += [
                Preview(name: "\(prefix)-idle", layout: layout, phase: .idle),
                Preview(name: "\(prefix)-idle-hover", layout: layout, phase: .idle, hovering: true),
                Preview(name: "\(prefix)-idle-setup-needed", layout: layout, phase: .idle, idle: .setupNeeded),
                Preview(name: "\(prefix)-idle-setup-needed-hover", layout: layout, phase: .idle, hovering: true, idle: .setupNeeded),
                Preview(name: "\(prefix)-idle-loading", layout: layout, phase: .idle, idle: .loading),
                Preview(name: "\(prefix)-idle-loading-hover", layout: layout, phase: .idle, hovering: true, idle: .loading),
            ]
        }
        for preview in states {
            let model = HUDModel()
            model.layout = preview.layout
            model.phase = preview.phase
            model.locked = preview.locked
            model.text = preview.text
            model.showText = !preview.text.isEmpty
            model.hovering = preview.hovering
            model.idleStatus = preview.idle
            model.levels = [0.2, 0.6, 0.9, 0.5, 0.7, 0.3, 0.8]
            // A light and a dark desktop (and menu bar, for the notch).
            let backdrops: [(String, Color, Color)] = [
                ("", Color(white: 0.92), Color(white: 0.84)),
                ("-dark", Color(white: 0.16), Color(white: 0.22)),
            ]
            for (suffix, desktop, menuBar) in backdrops {
                let view = ZStack(alignment: .top) {
                    desktop
                    if case .notch(let width, let height) = preview.layout {
                        // Stand-in menu bar and notch, which the real indicator grows out of.
                        menuBar.frame(height: height)
                        UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9)
                            .fill(Color.black)
                            .frame(width: width, height: height)
                    }
                    HUDView(model: model)
                }
                .frame(width: 440, height: 90)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                guard let image = renderer.cgImage else { continue }
                let rep = NSBitmapImageRep(cgImage: image)
                try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("\(preview.name)\(suffix).png"))
            }
        }
    }
}
