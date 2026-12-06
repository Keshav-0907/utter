import SwiftUI

/// Binary units, as Activity Monitor and "About This Mac" count memory (16 GB, not 17.2).
private func bytes(_ value: UInt64) -> String {
    let gb = Double(value) / 1_073_741_824
    if gb >= 1 { return String(format: "%.1f GB", gb) }
    return "\(Int((Double(value) / 1_048_576).rounded())) MB"
}

private func bytes(_ value: Int) -> String { bytes(UInt64(max(0, value))) }

/// A label, a large value and a line of detail. The System page's version of `StatTile`.
private struct InfoTile: View {
    let label: String
    let value: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .grouped(padding: 14)
        .accessibilityElement(children: .combine)
    }
}

/// One row of "what Utter's memory is": a name, what it is, the amount and a bar.
private struct UsageRow: View {
    let title: String
    let detail: String
    let amount: UInt64?
    let fraction: Double
    var tint: Color = .accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                Text(detail).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 8)
                Text(amount.map(bytes) ?? "–").monospacedDigit().foregroundStyle(amount == nil ? .secondary : .primary)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(tint).frame(width: max(0, min(1, fraction)) * proxy.size.width)
                }
            }
            .frame(height: 5)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Used memory as one bar: Utter, everything else, and what is free.
private struct MemoryBar: View {
    let utter: UInt64
    let used: UInt64
    let total: UInt64

    var body: some View {
        let total = Double(max(total, 1))
        let utterShare = Double(utter) / total
        let otherShare = Double(used > utter ? used - utter : 0) / total
        GeometryReader { proxy in
            HStack(spacing: 2) {
                Rectangle().fill(Color.accentColor).frame(width: proxy.size.width * utterShare)
                Rectangle().fill(Color.secondary.opacity(0.45)).frame(width: proxy.size.width * otherShare)
                Rectangle().fill(.quaternary)
            }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

private struct LegendItem: View {
    let color: Color
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(title).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
        .font(.callout)
    }
}

struct SystemView: View {
    @ObservedObject var state: AppState
    @ObservedObject var cleanup: CleanupManager
    let open: (Page) -> Void
    @StateObject private var monitor = SystemMonitor()
    @State private var freed = false

    private let specs = MacSpecs.current

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                thisMac
                utterNow
                systemMemory
                controls
            }
            .padding(.horizontal, 28)
            .padding(.top, 20)
            .padding(.bottom, 28)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("System")
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
    }

    // MARK: Sections

    private var thisMac: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "This Mac") { Text(specs.macOS) }
            HStack(spacing: 12) {
                InfoTile(label: "Chip", value: specs.chip.replacingOccurrences(of: "Apple ", with: ""), detail: specs.chip.hasPrefix("Apple") ? "Apple silicon" : nil)
                InfoTile(label: "CPU", value: "\(specs.totalCores) cores", detail: specs.coreDescription)
                if let gpu = specs.gpuCores {
                    InfoTile(label: "GPU", value: "\(gpu) cores", detail: "Runs the MLX models")
                }
                InfoTile(label: "Memory", value: "\(Int(specs.memoryGB.rounded())) GB", detail: "Shared by CPU and GPU")
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var speechEngine: TranscriptionEngine { EngineRegistry.engine(id: state.engineID) }

    private var utterNow: some View {
        let sample = monitor.sample
        let footprint = sample?.appFootprint ?? 0
        let speech = UInt64(speechEngine.approximateMemoryBytes)
        let cleanupBytes = UInt64(cleanup.loadedMemoryGB * 1_073_741_824)
        let rest = footprint > speech + cleanupBytes ? footprint - speech - cleanupBytes : 0
        let scale = Double(max(footprint, speech + cleanupBytes, 1))
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Utter right now") { Text("Updates every 2 seconds") }
            HStack(spacing: 12) {
                InfoTile(label: "Memory", value: sample.map { bytes($0.appFootprint) } ?? "–", detail: "As Activity Monitor counts it")
                InfoTile(label: "CPU", value: sample.map { String(format: "%.1f%%", $0.appCPUPercent) } ?? "–", detail: "Of one core. Near zero while idle.")
                InfoTile(label: "GPU memory", value: sample.map { bytes($0.mlxActive) } ?? "–",
                         detail: sample.map { "MLX models, plus \(bytes($0.mlxCache)) kept for reuse" })
            }
            .fixedSize(horizontal: false, vertical: true)
            .animation(.snappy, value: sample)

            VStack(alignment: .leading, spacing: 14) {
                UsageRow(
                    title: "Speech model",
                    detail: speech > 0 ? speechEngine.displayName : speechStateText,
                    amount: speech > 0 ? speech : nil,
                    fraction: Double(speech) / scale
                )
                UsageRow(
                    title: "Cleanup model",
                    detail: cleanupDetail,
                    amount: cleanupBytes > 0 ? cleanupBytes : nil,
                    fraction: Double(cleanupBytes) / scale
                )
                UsageRow(
                    title: "Everything else",
                    detail: "The app, audio and buffers",
                    amount: sample == nil ? nil : rest,
                    fraction: Double(rest) / scale,
                    tint: .secondary
                )
                Text("Model sizes are estimates; the total above is measured.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .grouped()
        }
    }

    private var speechStateText: String {
        if speechEngine.id == "apple-speech" { return "Apple Speech runs inside macOS" }
        if state.engineUnloaded { return "Unloaded" }
        return state.engineReady ? "Not loaded" : "Loading…"
    }

    private var cleanupDetail: String {
        if !cleanup.isActive { return "Off" }
        if cleanup.choice == CleanupManager.appleChoice { return "Apple Intelligence runs inside macOS" }
        if cleanup.loadedMemoryGB > 0 { return cleanup.choiceName }
        return "\(cleanup.choiceName), not loaded"
    }

    private var systemMemory: some View {
        let sample = monitor.sample
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Memory on this Mac") {
                if let sample {
                    StatusLabel(tone: pressureTone(sample.pressure), text: "Pressure: \(sample.pressure.title)")
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(sample.map { "\(bytes($0.systemUsed)) used" } ?? "–")
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                    Text(sample.map { "of \(bytes($0.systemTotal))" } ?? "")
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let sample, sample.swapUsed > 0 {
                        Text("Swap \(bytes(sample.swapUsed))")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .help("Memory macOS has moved to disk. A lot of it means the Mac is short of memory.")
                    }
                }
                MemoryBar(utter: sample?.appFootprint ?? 0, used: sample?.systemUsed ?? 0, total: sample?.systemTotal ?? 1)
                HStack(spacing: 18) {
                    LegendItem(color: .accentColor, title: "Utter", value: sample.map { bytes($0.appFootprint) } ?? "–")
                    LegendItem(color: .secondary.opacity(0.45), title: "Other apps and macOS",
                               value: sample.map { bytes($0.systemUsed > $0.appFootprint ? $0.systemUsed - $0.appFootprint : 0) } ?? "–")
                    LegendItem(color: Color(nsColor: .quaternaryLabelColor), title: "Available",
                               value: sample.map { bytes($0.systemTotal > $0.systemUsed ? $0.systemTotal - $0.systemUsed : 0) } ?? "–")
                }
            }
            .grouped()
            .animation(.snappy, value: sample)
        }
    }

    private func pressureTone(_ pressure: SystemMonitor.Pressure) -> StatusLabel.Tone {
        switch pressure {
        case .normal: .ok
        case .warning: .warning
        case .critical: .problem
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Memory use")
            MemoryAdvice(state: state, cleanup: cleanup, compact: true, open: open)
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Keep AI models loaded")
                        Text(keepAliveDetail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 16)
                    Picker("Keep AI models loaded", selection: $state.keepModelsLoaded) {
                        ForEach(ModelKeepAlive.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Divider()
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Free memory now")
                        Text(freed
                            ? "Done. The models load again on your next dictation."
                            : "Unloads the cleanup model and, unless you are dictating, the speech model.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 16)
                    Button("Free Memory") {
                        state.onFreeMemory?()
                        freed = true
                        // Show the drop straight away rather than at the next tick.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { monitor.refresh() }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { freed = false }
                    }
                    .disabled(state.isRecording)
                }
            }
            .grouped()
            Text("macOS does not let an app set a hard limit on its own memory. Almost all of Utter's memory is its AI models, so choosing when they are unloaded, and choosing smaller models, is how you keep it down.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    private var keepAliveDetail: String {
        // Apple Speech is part of macOS: there is nothing of Utter's to unload, and it is always ready.
        let speechStays = speechEngine.id == "apple-speech"
        switch state.keepModelsLoaded {
        case .always:
            return "Fastest. The models stay in memory until you quit Utter."
        case .tenMinutes:
            return "The cleanup model is freed after 10 minutes without a dictation and loads again while you speak. The speech model stays loaded."
        case .twoMinutes:
            return speechStays
                ? "The cleanup model is freed after 2 minutes without a dictation and loads again while you speak."
                : "Both models are freed after 2 minutes without a dictation. After that, the first press of the key loads the speech model; press again to dictate."
        case .eachDictation:
            return speechStays
                ? "Least memory. The cleanup model is freed after every dictation and loads again while you speak, which can slow cleanup a little."
                : "Least memory, but slower: both models are freed after every dictation, so each dictation starts with a press that only loads the speech model."
        }
    }
}
