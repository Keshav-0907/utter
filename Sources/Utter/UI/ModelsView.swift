import AppKit
import SwiftUI

private func size(_ gb: Double) -> String {
    gb < 1 ? "\(Int((gb * 1000).rounded())) MB" : String(format: "%.1f GB", gb)
}

/// The same words for deleting any model, speech or cleanup. Built-in models delete their
/// download; models added from Hugging Face are removed from the list as well.
struct DeleteWording {
    let name: String
    /// e.g. "450 MB", from the card.
    let size: String
    let custom: Bool
    let downloaded: Bool

    var title: String { custom ? "Remove \(name)?" : "Delete the download of \(name)?" }
    var button: String { custom ? "Remove" : "Delete Download" }
    var menuItem: String { custom ? "Remove from Utter…" : "Delete Download…" }
    var accessibilityLabel: String { custom ? "Remove \(name)" : "Delete the download of \(name)" }
    var help: String { custom ? "Delete \(name)'s download and remove it from the list" : "Delete \(name)'s download from this Mac" }
    static let inUseHelp = "Switch to another model first"

    var message: String {
        if custom {
            return downloaded
                ? "This frees \(size) of disk space and removes it from the list. You can add it again from Hugging Face."
                : "It has not been downloaded, so this only removes it from the list. You can add it again from Hugging Face."
        }
        return "This frees \(size) of disk space. You can download it again later."
    }
}

/// The trash button at the end of a card's status line.
struct DeleteModelButton: View {
    let wording: DeleteWording
    let inUse: Bool
    let action: () -> Void

    var body: some View {
        Button(wording.button, systemImage: "trash", action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .disabled(inUse)
            .help(inUse ? DeleteWording.inUseHelp : wording.help)
            .accessibilityLabel(wording.accessibilityLabel)
            .accessibilityHint(inUse ? DeleteWording.inUseHelp : "")
    }
}

// MARK: - Speech

/// One speech model: what it is, what it costs, and a button to switch to it.
private struct EngineCard: View {
    @ObservedObject var state: AppState
    let engine: TranscriptionEngine
    let availability: EngineAvailability?
    /// Called after the model's files were deleted or the model was removed.
    let onChange: () -> Void
    @State private var confirmDelete = false
    @State private var deleting = false
    @State private var deleteError: String?

    private var active: Bool { state.engineID == engine.id }
    private var facts: ModelFacts { .of(engine.id) }
    private var custom: Bool { EngineRegistry.isCustom(engine) }
    /// Built-in models offer deleting their download; added models can always be removed.
    private var deletable: Bool { engine.canDeleteFiles && (availability == .ready || custom) }
    private var wording: DeleteWording {
        DeleteWording(name: engine.displayName, size: facts.download, custom: custom, downloaded: availability == .ready)
    }

    private var unavailableReason: String? {
        if case .unavailable(let reason) = availability { return reason }
        return nil
    }

    var body: some View {
        ModelCard(title: engine.displayName, facts: facts, inUse: active, badges: custom ? ["Hugging Face"] : []) {
            if !active {
                Button("Use") { state.engineID = engine.id }
                    .disabled(unavailableReason != nil || state.isRecording || deleting)
                    .help(state.isRecording ? "Finish the dictation first" : "Switch to \(engine.displayName)")
            }
        } status: {
            status
            Spacer(minLength: 8)
            if active, state.engineUnloaded {
                Button("Load Now") { state.onLoadEngine?() }.controlSize(.small)
            }
            if deletable, !deleting {
                DeleteModelButton(wording: wording, inUse: active) { confirmDelete = true }
            }
        }
        .contextMenu {
            if !active, unavailableReason == nil {
                Button("Use \(engine.displayName)") { state.engineID = engine.id }.disabled(state.isRecording)
            }
            if deletable {
                Button(wording.menuItem, role: .destructive) { confirmDelete = true }
                    .disabled(active || deleting)
            }
        }
        .confirmationDialog(wording.title, isPresented: $confirmDelete) {
            Button(wording.button, role: .destructive, action: delete)
        } message: {
            Text(wording.message)
        }
        .alert("Could not delete \(engine.displayName)", isPresented: Binding(
            get: { deleteError != nil }, set: { if !$0 { deleteError = nil } }
        )) {
            Button("OK") { deleteError = nil }
        } message: {
            Text(deleteError ?? "")
        }
    }

    private func delete() {
        guard state.engineID != engine.id else { return }
        deleting = true
        Task {
            do {
                if custom { try await EngineRegistry.remove(engine) } else { try await engine.deleteFiles() }
            } catch {
                deleteError = error.localizedDescription
            }
            deleting = false
            onChange()
        }
    }

    @ViewBuilder
    private var status: some View {
        if active {
            if state.engineUnloaded {
                StatusLabel(tone: .off, text: "Unloaded to save memory. Loads again when you press \(state.hotkey.title).")
                    .foregroundStyle(.secondary)
            } else {
                StatusLabel(tone: state.engineTone, text: state.engineReady ? "Loaded and ready" : state.engineStatus)
                    .foregroundStyle(state.engineTone == .problem ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
        } else if deleting {
            StatusLabel(tone: .busy, text: custom ? "Removing…" : "Deleting…").foregroundStyle(.secondary)
        } else if let reason = unavailableReason {
            StatusLabel(tone: .problem, text: "Not available: \(reason)").foregroundStyle(.secondary)
        } else {
            Group {
                switch availability {
                case .ready:
                    StatusLabel(tone: .off, text: engine.id == "apple-speech" ? "Installed in macOS" : "Downloaded")
                case .needsDownload:
                    StatusLabel(tone: .off, text: engine.id == "apple-speech"
                        ? "macOS downloads its speech files the first time you use it"
                        : "Downloads \(facts.download) the first time you use it")
                default:
                    StatusLabel(tone: .busy, text: "Checking…")
                }
            }
            .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Cleanup

/// One cleanup model, or Apple Intelligence when `model` is nil. Same card as the speech models.
private struct CleanupCard: View {
    @ObservedObject var cleanup: CleanupManager
    /// nil for Apple Intelligence.
    let model: CleanupModel?
    @State private var confirmRemove = false

    private var custom: Bool { model?.isCustom ?? false }
    /// Built-in models offer deleting their download; added models can be removed unless downloading.
    private var deletable: Bool {
        guard model != nil else { return false }
        if case .downloading = install { return false }
        return install == .installed || custom
    }
    private var wording: DeleteWording {
        DeleteWording(name: name, size: ModelFacts.of(id).download, custom: custom, downloaded: install == .installed)
    }

    private var id: String { model?.id ?? CleanupManager.appleChoice }
    private var name: String { model?.name ?? "Apple Intelligence" }
    private var chosen: Bool { cleanup.choice == id }
    private var inUse: Bool { chosen && cleanup.isActive }
    private var install: CleanupManager.InstallState {
        guard let model else { return cleanup.appleStatus == .available ? .installed : .notInstalled }
        return cleanup.installs[model.id] ?? .notInstalled
    }

    var body: some View {
        ModelCard(
            title: name, facts: .of(id), inUse: inUse, recommended: model != nil && model == cleanup.recommended,
            badges: custom ? ["Hugging Face"] : []
        ) {
            action
        } status: {
            status
            if deletable {
                Spacer(minLength: 8)
                DeleteModelButton(wording: wording, inUse: inUse) { confirmRemove = true }
            }
        }
        .contextMenu {
            if let model, install == .installed, !inUse {
                Button("Use \(model.name)") { cleanup.use(model.id) }
            }
            if deletable {
                Button(wording.menuItem, role: .destructive) { confirmRemove = true }.disabled(inUse)
            }
        }
        .confirmationDialog(wording.title, isPresented: $confirmRemove) {
            if let model {
                Button(wording.button, role: .destructive) {
                    if custom { cleanup.forget(model) } else { cleanup.remove(model) }
                }
            }
        } message: {
            Text(wording.message)
        }
    }

    @ViewBuilder
    private var action: some View {
        if let model {
            switch install {
            case .notInstalled:
                Button("Download") { cleanup.download(model, thenUse: true) }
                    .help("Download \(size(model.sizeGB)), then use it for cleanup")
            case .failed:
                Button("Try Again") { cleanup.download(model, thenUse: true) }
            case .downloading:
                Button("Cancel") { cleanup.cancelDownload(model) }
            case .installed:
                if !inUse { Button("Use") { cleanup.use(model.id) } }
            }
        } else if case .unavailable = cleanup.appleStatus {
            Button("Open Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            }
        } else if !inUse {
            Button("Use") { cleanup.use(CleanupManager.appleChoice) }
        }
    }

    @ViewBuilder
    private var status: some View {
        if inUse {
            inUseStatus
        } else if chosen, cleanup.isUsable(id) {
            StatusLabel(tone: .off, text: "Chosen. Turn on AI cleanup above to use it.").foregroundStyle(.secondary)
        } else if model == nil {
            switch cleanup.appleStatus {
            case .available:
                StatusLabel(tone: .off, text: "Built into macOS").foregroundStyle(.secondary)
            case .unavailable(let reason):
                StatusLabel(tone: .warning, text: reason).foregroundStyle(.secondary)
            }
        } else {
            switch install {
            case .notInstalled:
                StatusLabel(tone: .off, text: "Not downloaded").foregroundStyle(.secondary)
            case .downloading(let progress):
                HStack(spacing: 10) {
                    ProgressView(value: progress.fraction)
                        .controlSize(.small)
                        .frame(maxWidth: 180)
                    Text("Downloading \(bytes(progress.received)) of \(bytes(progress.total))")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            case .failed(let message):
                StatusLabel(tone: .problem, text: "Download failed: \(message)").foregroundStyle(.secondary)
            case .installed:
                StatusLabel(tone: .off, text: "Downloaded").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var inUseStatus: some View {
        if let error = cleanup.lastError {
            StatusLabel(tone: .problem, text: "Could not load: \(error)").foregroundStyle(.red)
        } else if cleanup.isLoadingModel {
            StatusLabel(tone: .busy, text: "Loading…").foregroundStyle(.secondary)
        } else if model == nil {
            StatusLabel(tone: .ok, text: "Ready").foregroundStyle(.secondary)
        } else if cleanup.modelLoaded {
            StatusLabel(tone: .ok, text: "Loaded and ready").foregroundStyle(.secondary)
        } else {
            StatusLabel(tone: .off, text: "Not loaded. Loads while you speak.").foregroundStyle(.secondary)
        }
    }

    private func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}

/// Runs the chosen cleanup model on a sentence you type, to see what it does.
private struct CleanupTryIt: View {
    @ObservedObject var cleanup: CleanupManager
    @State private var sample = "so um send the report to rahul no actually send it to priya by three thirty tomorrow"
    @State private var result: CleanupManager.TestResult?
    @State private var running = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Try cleanup") {
                if cleanup.isUsable(cleanup.choice) { Text("With \(cleanup.choiceName)") }
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    TextField("Something you might say", text: $sample, axis: .vertical)
                        .lineLimit(1...3)
                        .textFieldStyle(.roundedBorder)
                    Button(running ? "Cleaning…" : "Clean Up") {
                        running = true
                        result = nil
                        Task {
                            result = await cleanup.run(sample)
                            running = false
                        }
                    }
                    .disabled(running || sample.isEmpty || !cleanup.isUsable(cleanup.choice))
                }
                outcome
            }
            .grouped(padding: 14)
        }
    }

    @ViewBuilder
    private var outcome: some View {
        if let result {
            VStack(alignment: .leading, spacing: 3) {
                Text(result.accepted ? result.output : "Left unchanged")
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Text(result.accepted
                    ? String(format: "Took %.1f seconds.", result.seconds)
                    : "The model's answer strayed too far from what was said, so Utter kept the original.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } else if running {
            StatusLabel(tone: .busy, text: "Cleaning up…").font(.callout).foregroundStyle(.secondary)
        } else {
            Text(cleanup.isUsable(cleanup.choice) ? "The result appears here." : "Choose a cleanup model above first.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Memory advice

/// Shown when the chosen models together are heavy for this Mac's memory.
/// The full advice lives on the Models page; `compact` is the one-line pointer to it.
struct MemoryAdvice: View {
    @ObservedObject var state: AppState
    @ObservedObject var cleanup: CleanupManager
    var compact = false
    var open: ((Page) -> Void)?

    private var heavyCleanup: CleanupModel? {
        guard cleanup.isActive else { return nil }
        return CleanupModel.all.first { $0.id == cleanup.choice && $0.memoryGB >= 3 }
    }

    var body: some View {
        if MacSpecs.current.memoryGB <= 16.5, state.engineID == "qwen3-asr-1.7b", let model = heavyCleanup {
            HStack(alignment: compact ? .center : .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.body)
                    .accessibilityHidden(true)
                if compact {
                    Text("The chosen models are heavy for this Mac's memory.")
                    Spacer(minLength: 8)
                    if let open {
                        Button("Review Models") { open(.models) }.buttonStyle(.link)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("These two models are heavy for this Mac").font(.body.weight(.medium))
                        Text("Qwen3-ASR and \(model.name) together take about \(String(format: "%.1f", 1.9 + model.memoryGB)) GB of this Mac's \(Int(MacSpecs.current.memoryGB.rounded())) GB. If other apps feel slow, use Parakeet for speech, or \(cleanup.appleSupported ? "Qwen3 1.7B or Apple Intelligence" : "Qwen3 1.7B") for cleanup.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .grouped(padding: 14)
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Page

/// The "Add from Hugging Face…" button at the end of each tab's list.
private struct AddModelRow: View {
    let hint: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button("Add from Hugging Face…", systemImage: "plus", action: action)
            Text(hint)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }
}

struct ModelsView: View {
    @ObservedObject var state: AppState
    @ObservedObject var cleanup: CleanupManager
    @State private var availability: [String: EngineAvailability] = [:]
    /// Bumped when a speech model is added, removed or its files deleted, to re-read the list.
    @State private var speechRevision = 0
    @State private var showAdd = false
    @State private var addText = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Picker("Models", selection: $state.modelsTab) {
                    ForEach(ModelsTab.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Kind of model")
                DefaultSetupCard(state: state, cleanup: cleanup)
                MemoryAdvice(state: state, cleanup: cleanup)
                switch state.modelsTab {
                case .speech: speechTab
                case .cleanup: cleanupTab
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 20)
            .padding(.bottom, 28)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Models")
        .onAppear { cleanup.refreshApple() }
        .task(id: "\(state.engineID) \(state.engineReady) \(speechRevision)") {
            var fresh: [String: EngineAvailability] = [:]
            for engine in EngineRegistry.all {
                fresh[engine.id] = await engine.availability()
                availability[engine.id] = fresh[engine.id]
            }
            availability = fresh
        }
        .sheet(isPresented: $showAdd) {
            AddModelSheet(state: state, cleanup: cleanup, tab: state.modelsTab, initialText: addText) { tab in
                state.modelsTab = tab
                speechRevision += 1
            }
        }
        .onChange(of: state.addModelRequest, initial: true) { _, request in
            guard let request else { return }
            addText = request
            showAdd = true
            state.addModelRequest = nil
        }
    }

    private var speechTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Speech model")
            intro("Turns your voice into text, on this Mac.")
            ForEach(EngineRegistry.all, id: \.id) { engine in
                EngineCard(state: state, engine: engine, availability: availability[engine.id]) {
                    speechRevision += 1
                }
            }
            AddModelRow(hint: "Qwen3-ASR speech models in MLX format.") { openAdd() }
        }
    }

    private var cleanupTab: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "AI cleanup") {
                    Toggle("AI cleanup", isOn: $cleanup.enabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                        .disabled(!cleanup.isUsable(cleanup.choice))
                        .help(cleanup.isUsable(cleanup.choice) ? "Clean up dictation with \(cleanup.choiceName)" : "Choose a model below first")
                }
                intro(cleanupIntro)
                if cleanup.appleSupported {
                    CleanupCard(cleanup: cleanup, model: nil)
                }
                ForEach(CleanupModel.all) { model in
                    CleanupCard(cleanup: cleanup, model: model)
                }
                AddModelRow(hint: "Instruction-tuned text models in MLX format.") { openAdd() }
            }
            CleanupTryIt(cleanup: cleanup)
        }
    }

    private func openAdd() {
        addText = ""
        showAdd = true
    }

    private var cleanupIntro: String {
        let what = "Tidies punctuation, false starts and changes of mind. Models download once from Hugging Face, then work offline."
        return cleanup.isUsable(cleanup.choice) ? what : "\(what) Choose one to turn it on."
    }

    private func intro(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .padding(.bottom, 2)
    }
}
