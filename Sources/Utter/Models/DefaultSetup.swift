import SwiftUI

/// The models Utter picks for this Mac when the person has not chosen their own:
/// Parakeet for speech, the cleanup model sized to this Mac's memory, and the default
/// for how long models stay loaded.
@MainActor
enum DefaultSetup {
    static let speechID = "parakeet-v2"
    static let keepModelsLoaded: ModelKeepAlive = .tenMinutes

    static var cleanupModel: CleanupModel { CleanupManager.shared.recommended }
    static var speechName: String { EngineRegistry.engine(id: speechID).displayName }

    /// True when every model setting matches the default.
    static func isApplied(state: AppState, cleanup: CleanupManager) -> Bool {
        state.engineID == speechID
            && cleanup.choice == cleanupModel.id && cleanup.enabled
            && state.keepModelsLoaded == keepModelsLoaded
    }

    /// Switches every model setting to the default. The cleanup model is downloaded first if needed,
    /// and turned on once it is ready.
    static func apply(state: AppState, cleanup: CleanupManager) {
        if !state.isRecording { state.engineID = speechID }
        state.keepModelsLoaded = keepModelsLoaded
        let model = cleanupModel
        if cleanup.installs[model.id] == .installed {
            if cleanup.choice != model.id || !cleanup.enabled { cleanup.use(model.id) }
        } else {
            cleanup.download(model, thenUse: true)
        }
    }
}

/// The card at the top of the Models page: whether the default setup is in use, and a button to return to it.
struct DefaultSetupCard: View {
    @ObservedObject var state: AppState
    @ObservedObject var cleanup: CleanupManager

    private var applied: Bool { DefaultSetup.isApplied(state: state, cleanup: cleanup) }
    private var model: CleanupModel { DefaultSetup.cleanupModel }
    private var downloading: Bool {
        if case .downloading = cleanup.installs[model.id] { return true }
        return false
    }
    private var specs: String {
        "Mac (\(MacSpecs.current.chip), \(Int(MacSpecs.current.memoryGB.rounded())) GB)"
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: applied ? "checkmark.seal.fill" : "slider.horizontal.3")
                .font(.title2)
                .foregroundStyle(applied ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(applied ? "Using the default setup" : downloading ? "Switching to the default setup" : "Using your own setup")
                    .font(.body.weight(.medium))
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if !applied, !downloading {
                Button("Use Default Setup") { DefaultSetup.apply(state: state, cleanup: cleanup) }
                    .disabled(state.isRecording)
                    .help(state.isRecording ? "Finish the dictation first" : "Switch to \(DefaultSetup.speechName) and \(model.name)")
            }
        }
        .grouped(padding: 14)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let models = "\(DefaultSetup.speechName) for speech, \(model.name) for cleanup"
        if applied { return "\(models). Picked for this \(specs)." }
        if downloading { return "Downloading \(model.name). It turns on when the download finishes." }
        return "The default for this \(specs) is \(models), kept loaded for 10 minutes after use."
    }
}
