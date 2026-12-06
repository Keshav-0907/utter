import AppKit
import SwiftUI

/// Shown at launch when Accessibility worked before and no longer does, which happens when an
/// update arrives with a different signature. One button clears the stale entry, asks again and
/// opens the right page of System Settings; the window closes itself once Utter is allowed.
struct PermissionRepairView: View {
    @ObservedObject var state: AppState
    let close: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: state.axTrusted ? "checkmark.circle.fill" : "accessibility")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background((state.axTrusted ? Color.green : Color.accentColor).gradient,
                            in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(state.axTrusted ? "Utter is ready" : "Allow Utter again")
                    .font(.title2.weight(.semibold))
                Text(state.axTrusted
                    ? "Hold \(state.hotkey.title) in any app to dictate."
                    : "After an update, macOS sometimes switches Utter off in Accessibility. Utter needs it to notice your dictation key and type for you.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !state.axTrusted {
                VStack(alignment: .leading, spacing: 8) {
                    step(1, "Click Fix It. System Settings opens at Accessibility.")
                    step(2, "Switch Utter on. Use Touch ID or your password if asked.")
                    step(3, "Come back here. This window closes by itself.")
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            HStack {
                if !state.axTrusted {
                    Button("Later", action: close).keyboardShortcut(.cancelAction)
                }
                Spacer()
                Button(state.axTrusted ? "Done" : "Fix It") {
                    state.axTrusted ? close() : state.requestAccessibility()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 420)
        .animation(.smooth, value: state.axTrusted)
        .onChange(of: state.axTrusted) { _, trusted in
            if trusted { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: close) }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.accentColor))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

@MainActor
final class PermissionRepairWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 360),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "Allow Utter again"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: PermissionRepairView(state: .shared) { [weak self] in
            self?.window?.close()
        })
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}
