import SwiftUI

/// Plain facts about every model Utter offers, speech and cleanup alike, so the Models page
/// can show them all the same way. Measured on an M4 MacBook Air with 16 GB.
struct ModelFacts {
    let download: String
    let memory: String
    /// 1 to 5.
    let speed: Int
    let speedText: String
    let accuracy: Int
    let accuracyText: String
    /// One line: what the model is good for.
    let note: String
    /// Where the speed and accuracy come from, shown on hover.
    var speedHelp: String?
    var accuracyHelp: String?

    private static let table: [String: ModelFacts] = [
        // Speech
        "apple-speech": ModelFacts(
            download: "Built in", memory: "None", speed: 4, speedText: "Fast", accuracy: 3, accuracyText: "Good",
            note: "Words appear as you speak. Runs inside macOS, so it adds no memory to Utter."),
        "parakeet-v2": ModelFacts(
            download: "450 MB", memory: "About 0.7 GB", speed: 5, speedText: "Very fast", accuracy: 4, accuracyText: "Very good",
            note: "English only. Finishes 16 seconds of speech in about 0.15 s on an M4."),
        "qwen3-asr-1.7b": ModelFacts(
            download: "2.4 GB", memory: "About 1.9 GB", speed: 2, speedText: "Slowest", accuracy: 5, accuracyText: "Best",
            note: "English. Transcribes while you speak, so even a long dictation finishes in about a second."),

        // Cleanup
        "apple": ModelFacts( // CleanupManager.appleChoice
            download: "Built in", memory: "None", speed: 4, speedText: "Fast", accuracy: 3, accuracyText: "Good",
            note: "Apple's on-device model. Runs inside macOS, so it adds no memory to Utter.",
            speedHelp: "Not measured on this Mac; an estimate.",
            accuracyHelp: "Not measured on Utter's test cases; an estimate."),
        "qwen3-0.6b": ModelFacts(
            download: "350 MB", memory: "About 0.8 GB", speed: 5, speedText: "Fastest", accuracy: 2, accuracyText: "Basic",
            note: "Smallest and fastest. Light fixes only."),
        "qwen3-1.7b": ModelFacts(
            download: "1.0 GB", memory: "About 1.6 GB", speed: 4, speedText: "Fast", accuracy: 3, accuracyText: "Good",
            note: "About 0.7 s a sentence. Handles corrections and numbers.",
            speedHelp: "About 0.7 s for each sentence that needs cleanup, on an M4 with 16 GB.",
            accuracyHelp: "Got 22 of Utter's 28 test cases right."),
        "qwen3-4b": ModelFacts(
            download: "2.3 GB", memory: "About 3.2 GB", speed: 2, speedText: "Slow", accuracy: 4, accuracyText: "Very good",
            note: "About 2.3 s a sentence. A little more accurate than 1.7B.",
            speedHelp: "About 2.3 s for each sentence that needs cleanup, on an M4 with 16 GB.",
            accuracyHelp: "Got 26 of Utter's 28 test cases right."),
        "gemma4-e4b": ModelFacts(
            download: "5.2 GB", memory: "About 5.5 GB", speed: 1, speedText: "Slowest", accuracy: 5, accuracyText: "Best",
            note: "The most accurate, and best at self-corrections. Needs 32 GB to run comfortably."),
    ]

    /// Facts for a speech engine id, a cleanup model id, or `CleanupManager.appleChoice`.
    /// Models added from Hugging Face ("hf-…") get theirs from the saved check.
    static func of(_ id: String) -> ModelFacts {
        if id.hasPrefix("hf-"), let custom = (CustomModels.speech + CustomModels.cleanup).first(where: { $0.id == id }) {
            return ModelFacts(custom: custom)
        }
        return table[id] ?? table["apple-speech"]!
    }
}

extension ModelFacts {
    /// A model added from Hugging Face: sizes and speed come from the check made when it was
    /// added; its accuracy has not been measured.
    init(custom: CustomModel) {
        self.init(
            bytes: custom.weightBytes, memoryBytes: custom.memoryBytes, speed: custom.speedRating,
            speedHelp: custom.speedText, note: custom.repo)
    }

    /// The result of checking a Hugging Face model, before it is added.
    init(inspection: ModelInspection) {
        self.init(
            bytes: inspection.downloadBytes, memoryBytes: inspection.memoryBytes, speed: inspection.speedRating,
            speedHelp: inspection.speedText, note: inspection.repo)
    }

    private init(bytes: Int64, memoryBytes: Int64, speed: Int?, speedHelp: String?, note: String) {
        self.init(
            download: ModelInspector.gb(bytes), memory: "About \(ModelInspector.gb(memoryBytes))",
            speed: speed ?? 0, speedText: Self.speedWord(speed), accuracy: 0, accuracyText: "Not tested",
            note: note,
            speedHelp: speedHelp.map { "\($0). An estimate from this Mac's memory bandwidth." },
            accuracyHelp: "Not measured on Utter's test cases.")
    }

    /// One or two words for a 1-to-5 speed estimate.
    static func speedWord(_ rating: Int?) -> String {
        switch rating {
        case 5: "Very fast"
        case 4: "Fast"
        case 3: "Moderate"
        case 2: "Slow"
        case 1: "Very slow"
        default: "Unknown"
        }
    }
}

/// Five short bars, filled up to `value`.
struct Meter: View {
    let value: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { index in
                Capsule()
                    .fill(index <= value ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary))
                    .frame(width: 9, height: 4)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A small caption over a value, one of the four columns of a model card.
private struct Fact<Content: View>: View {
    let label: String
    var help: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            content.font(.callout.weight(.medium))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help(help ?? "")
        .accessibilityElement(children: .combine)
        .accessibilityHint(help ?? "")
    }
}

/// One model, speech or cleanup: its name, what it is for, what it costs, how fast and how
/// accurate it is, where it stands, and the one thing you can do with it.
struct ModelCard<Action: View, Status: View>: View {
    let title: String
    let facts: ModelFacts
    var inUse = false
    var recommended = false
    /// Quiet labels after the title, e.g. "Hugging Face".
    var badges: [String] = []
    /// The trailing button in the title row (Use, Download, Cancel…), if any.
    @ViewBuilder var action: Action
    /// The footer line: a `StatusLabel`, optionally followed by small controls.
    @ViewBuilder var status: Status

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if inUse { Badge(text: "In use", systemImage: "checkmark", tint: .green) }
                if recommended { Badge(text: "Recommended for this Mac") }
                ForEach(badges, id: \.self) { Badge(text: $0, tint: .secondary) }
                Spacer(minLength: 8)
                action
            }
            Text(facts.note)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .top, spacing: 16) {
                Fact(label: "Download") { Text(facts.download) }
                Fact(label: "Memory while loaded") { Text(facts.memory) }
                Fact(label: "Speed", help: facts.speedHelp) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(facts.speedText)
                        Meter(value: facts.speed)
                    }
                }
                Fact(label: "Accuracy", help: facts.accuracyHelp) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(facts.accuracyText)
                        Meter(value: facts.accuracy)
                    }
                }
            }

            Divider()
            HStack(spacing: 8) {
                status
            }
            .font(.callout)
            .frame(minHeight: 22)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(inUse ? Color.accentColor : .clear, lineWidth: 2)
        }
        .accessibilityElement(children: .contain)
    }
}
