import AppKit
import SwiftUI

extension ModelsTab {
    var kind: CustomModel.Kind { self == .speech ? .speech : .cleanup }
    init(_ kind: CustomModel.Kind) { self = kind == .speech ? .speech : .cleanup }
}

/// Memory, in bytes, of the model that stays loaded next to a new model of `kind`: the speech
/// model when adding a cleanup model, the cleanup model (if cleanup is on) when adding a speech model.
@MainActor
func companionModelBytes(for kind: CustomModel.Kind, state: AppState, cleanup: CleanupManager) -> Int64 {
    switch kind {
    case .cleanup:
        let engine = EngineRegistry.engine(id: state.engineID)
        if engine.approximateMemoryBytes > 0 { return Int64(engine.approximateMemoryBytes) }
        // Not loaded right now: what it takes once it is (the figures on the speech cards).
        let builtIn: [String: Int64] = ["parakeet-v2": 700_000_000, "qwen3-asr-1.7b": 1_900_000_000]
        return builtIn[engine.id] ?? CustomModels.speech.first { $0.id == engine.id }?.memoryBytes ?? 0
    case .speech:
        guard cleanup.isActive, cleanup.choice != CleanupManager.appleChoice,
              let model = CleanupModel.all.first(where: { $0.id == cleanup.choice })
        else { return 0 }
        return Int64(model.memoryGB * 1_000_000_000)
    }
}

/// Looks up a model on Hugging Face, says what it is and how it would run on this Mac, and
/// adds it to the Speech or Cleanup list if Utter can run it.
struct AddModelSheet: View {
    @ObservedObject var state: AppState
    @ObservedObject var cleanup: CleanupManager
    /// The tab the sheet was opened from.
    let tab: ModelsTab
    /// Called after a model is added, with the tab it was added to.
    let onAdded: (ModelsTab) -> Void

    private enum Phase: Equatable {
        case idle
        case checking
        case failed(String)
        case checked(ModelInspection, freeBytes: Int64)
    }

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var phase: Phase = .idle
    @State private var check: Task<Void, Never>?
    @FocusState private var fieldFocused: Bool

    init(state: AppState, cleanup: CleanupManager, tab: ModelsTab, initialText: String = "", onAdded: @escaping (ModelsTab) -> Void) {
        self.state = state
        self.cleanup = cleanup
        self.tab = tab
        self.onAdded = onAdded
        _text = State(initialValue: initialText)
    }

    private var inspection: ModelInspection? {
        if case .checked(let result, _) = phase { return result }
        return nil
    }

    /// Already in the Speech or Cleanup list, built in or added before.
    private var alreadyAdded: Bool {
        guard let inspection, let custom = inspection.customModel else { return false }
        let repo = inspection.repo.lowercased()
        return EngineRegistry.all.contains { $0.id == custom.id }
            || CleanupModel.all.contains { $0.id == custom.id || $0.repo.lowercased() == repo }
            || Qwen3ASREngine.builtInModelId.lowercased() == repo
    }

    private var canAdd: Bool { (inspection?.canAdd ?? false) && !alreadyAdded }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Add a Model from Hugging Face")
                        .font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Paste a model's id or link. Utter checks what kind of model it is and how it would run on this Mac before anything downloads.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("Model id or link", text: $text, prompt: Text(verbatim: "mlx-community/Qwen3-4B-Instruct-2507-4bit"))
                            .textFieldStyle(.roundedBorder)
                            .labelsHidden()
                            .focused($fieldFocused)
                            .accessibilityLabel("Model id or link")
                        Button("Check", action: runCheck)
                            .keyboardShortcut(canAdd ? nil : .defaultAction)
                            .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || phase == .checking)
                    }
                    HStack(spacing: 4) {
                        Text(tab == .speech ? "Speech: Qwen3-ASR models in MLX format." : "Cleanup: instruction-tuned text models in MLX format.")
                            .foregroundStyle(.secondary)
                        Link("Browse on Hugging Face", destination: browseURL)
                    }
                    .font(.callout)
                }
                result
            }
            .padding(20)

            Divider()
            footer.padding(20)
        }
        .frame(width: 600)
        .onAppear {
            if text.isEmpty { fieldFocused = true } else { runCheck() }
        }
        .onChange(of: text) {
            check?.cancel()
            SnapshotHold.busy = false
            if phase != .idle { phase = .idle }
        }
        .onDisappear { check?.cancel() }
    }

    private var browseURL: URL {
        tab == .speech
            ? URL(string: "https://huggingface.co/models?library=mlx&search=qwen3-asr")!
            : URL(string: "https://huggingface.co/models?library=mlx&pipeline_tag=text-generation&sort=trending")!
    }

    // MARK: Result

    @ViewBuilder
    private var result: some View {
        switch phase {
        case .idle:
            Text("The model's download size, the memory it needs, how fast it would be and whether it fits next to your other model appear here.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .grouped(padding: 14)
        case .checking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Checking on Hugging Face…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 60)
            .grouped(padding: 14)
            .accessibilityElement(children: .combine)
        case .failed(let message):
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text(message).fixedSize(horizontal: false, vertical: true)
            }
            .grouped(padding: 14)
            .accessibilityElement(children: .combine)
        case .checked(let inspection, let freeBytes):
            if case .unsupported(let reason) = inspection.verdict {
                UnsupportedModelCard(inspection: inspection, reason: reason)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ModelCard(
                        title: inspection.name, facts: ModelFacts(inspection: inspection),
                        badges: [inspection.kind == .speech ? "Speech" : "Cleanup", "Hugging Face"]
                    ) {
                        EmptyView()
                    } status: {
                        verdictLabel(inspection.verdict)
                    }
                    details(inspection, freeBytes: freeBytes)
                }
            }
        }
    }

    private func verdictLabel(_ verdict: ModelInspection.Verdict) -> some View {
        let (tone, text): (StatusLabel.Tone, String) = switch verdict {
        case .runsWell: (.ok, "Runs well on this Mac")
        case .tight: (.warning, "Runs, but leaves little room")
        case .tooBig: (.problem, "Too big for this Mac")
        case .unsupported: (.problem, "Not supported")
        }
        return StatusLabel(tone: tone, text: text).font(.callout.weight(.medium))
    }

    @ViewBuilder
    private func details(_ inspection: ModelInspection, freeBytes: Int64) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if alreadyAdded {
                InfoLine(systemImage: "checkmark.circle", text: "This model is already in your list.")
            } else if let kind = inspection.kind, kind != tab.kind {
                InfoLine(
                    systemImage: "info.circle",
                    text: "This is a \(kind == .speech ? "speech-to-text" : "text") model, so it will be added under \(ModelsTab(kind).title).")
            }
            VStack(alignment: .leading, spacing: 5) {
                if let speed = inspection.speedText { Bullet(text: "Speed: \(speed).") }
                ForEach(inspection.notes, id: \.self) { Bullet(text: $0) }
            }
            let mac = MacSpecs.current
            HStack(spacing: 6) {
                Image(systemName: "laptopcomputer").accessibilityHidden(true)
                Text("Judged against this Mac: \(mac.chip), \(Int(mac.memoryGB.rounded())) GB memory, \(ModelInspector.gb(freeBytes)) free now")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, 4)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            footerNote
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(inspection?.kind == .speech ? "Add" : "Add and Download") {
                if let inspection { add(inspection) }
            }
            .keyboardShortcut(canAdd ? .defaultAction : nil)
            .disabled(!canAdd)
            .help(addHelp)
        }
    }

    @ViewBuilder
    private var footerNote: some View {
        if let inspection, canAdd {
            if inspection.verdict == .tight {
                Label("It may slow your Mac when many apps are open.", systemImage: "exclamationmark.triangle")
            } else if inspection.kind == .speech {
                Text("Downloads \(ModelInspector.gb(inspection.downloadBytes)) when you choose Use.")
            } else {
                Text("Downloads \(ModelInspector.gb(inspection.downloadBytes)) now. Choose Use when it is done.")
            }
        }
    }

    private var addHelp: String {
        guard let inspection else { return "Check a model first" }
        if alreadyAdded { return "Already in your list" }
        switch inspection.verdict {
        case .tooBig: return "Too big for this Mac's memory"
        case .unsupported: return "Utter cannot run this model"
        default: return inspection.kind == .speech ? "Add it to the speech models" : "Add it to the cleanup models and download it"
        }
    }

    // MARK: Actions

    private func runCheck() {
        check?.cancel()
        let input = text
        phase = .checking
        SnapshotHold.busy = true
        check = Task {
            do {
                var result = try await ModelInspector.inspect(
                    input, otherModelBytes: companionModelBytes(for: tab.kind, state: state, cleanup: cleanup))
                // Judged as the other kind: check again against the right companion model.
                if let kind = result.kind, kind != tab.kind, !Task.isCancelled {
                    result = try await ModelInspector.inspect(
                        input, otherModelBytes: companionModelBytes(for: kind, state: state, cleanup: cleanup))
                }
                guard !Task.isCancelled else { return }
                let memory = SystemMonitor.systemMemory()
                phase = .checked(result, freeBytes: Int64(memory.total) - Int64(memory.used))
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed((error as? ModelInspector.Failure)?.message
                    ?? "Hugging Face sent an answer Utter could not read. Check the model id and try again.")
            }
            SnapshotHold.busy = false
        }
    }

    private func add(_ inspection: ModelInspection) {
        guard canAdd, let custom = inspection.customModel else { return }
        switch custom.kind {
        case .speech: EngineRegistry.add(custom)
        case .cleanup: cleanup.add(custom)
        }
        onAdded(ModelsTab(custom.kind))
        dismiss()
    }
}

/// A model Utter cannot run: what it is and why, in place of the facts.
private struct UnsupportedModelCard: View {
    let inspection: ModelInspection
    let reason: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(inspection.name)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Badge(text: "Not supported", systemImage: "xmark", tint: .red)
                Spacer(minLength: 0)
            }
            Text(inspection.repo).foregroundStyle(.secondary)
            Divider()
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "nosign")
                    .font(.title2)
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Utter can't use this model").font(.body.weight(.semibold))
                    Text(reason).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

private struct Bullet: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: "•").foregroundStyle(.secondary).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }
}

private struct InfoLine: View {
    let systemImage: String
    let text: String

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(Color.accentColor)
        }
        .font(.callout.weight(.medium))
    }
}
