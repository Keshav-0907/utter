import AudioCommon
import AVFoundation
import Qwen3ASR

/// Alibaba's Qwen3-ASR, run on-device with MLX through speech-swift. The built-in entry is
/// the 1.7B model, the most accurate open model on the Open ASR Leaderboard; any other
/// Qwen3-ASR MLX repository on Hugging Face can be added as a custom model.
/// Long dictations are transcribed in pieces while you speak (see `Session`).
final class Qwen3ASREngine: TranscriptionEngine {
    let id: String
    let displayName: String
    let summary: String
    var onProgress: (@Sendable (String) -> Void)?

    /// The Hugging Face repository the weights come from.
    let modelId: String
    /// Weights on disk, for the memory estimate while loaded.
    private let weightBytes: Int

    /// 5-bit: the most accurate of the published quantisations, and smaller than 8-bit.
    static let builtInModelId = "aufklarer/Qwen3-ASR-1.7B-MLX-5bit"

    /// The built-in 1.7B model.
    convenience init() {
        self.init(
            id: "qwen3-asr-1.7b", modelId: Self.builtInModelId, displayName: "Qwen3-ASR 1.7B (English)",
            summary: "Alibaba's open speech model, the most accurate on public benchmarks. Utter downloads it once, about 2.4 GB, then it works offline.",
            weightBytes: 1_700_000_000)
    }

    init(id: String, modelId: String, displayName: String, summary: String, weightBytes: Int) {
        self.id = id
        self.modelId = modelId
        self.displayName = displayName
        self.summary = summary
        self.weightBytes = weightBytes
    }

    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    private let holder = ModelHolder()
    /// Fixed, so the microphone can start while the model is still loading.
    var inputFormat: AVAudioFormat? { Self.format }

    func availability() async -> EngineAvailability {
        guard let directory = try? HuggingFaceDownloader.getCacheDirectory(for: modelId) else { return .needsDownload }
        let files = ["model.safetensors", "vocab.json", "merges.txt"]
        let present = files.allSatisfy { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
        return present ? .ready : .needsDownload
    }

    func prepare() async throws {
        guard holder.model == nil else { return }
        let report = onProgress
        let model = try await Qwen3ASRModel.fromPretrained(modelId: modelId) { fraction, stage in
            if fraction < 0.8 {
                report?("Downloading the model… \(Int(fraction / 0.8 * 100))%")
            } else {
                report?("Loading the model…")
            }
        }
        holder.model = model
        // The first pass compiles GPU kernels; do it now, not on the first dictation.
        _ = try await holder.transcribe([Float](repeating: 0, count: 16_000))
    }

    func unload() async {
        holder.model = nil
        await MLXGate.shared.releaseUnusedMemory()
    }
    var approximateMemoryBytes: Int { holder.model == nil ? 0 : weightBytes + 200_000_000 }

    var canDeleteFiles: Bool { true }

    func deleteFiles() async throws {
        await unload()
        let directory = try HuggingFaceDownloader.getCacheDirectory(for: modelId)
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func startSession(onPartial: @escaping @Sendable (String) -> Void) async throws -> TranscriptionSession {
        guard holder.model != nil else { throw EngineError("Qwen3-ASR is not loaded yet") }
        return Session(holder: holder, onPartial: onPartial)
    }

    /// Owns the model and runs one transcription at a time, off the main thread.
    final class ModelHolder: @unchecked Sendable {
        var model: Qwen3ASRModel?

        func transcribe(_ audio: [Float]) async throws -> String {
            guard let model else { throw EngineError("Qwen3-ASR is not loaded yet") }
            let seconds = Double(audio.count) / 16_000
            return try await MLXGate.shared.run(priority: .high) {
                // Plain greedy decoding. A repetition penalty or n-gram block pushes the model away
                // from words it has already written, but speech repeats words all the time ("the",
                // "on a daily basis" twice), so they turn correct words into wrong ones.
                var options = Qwen3DecodingOptions(language: "English")
                options.longInputThresholdSeconds = .infinity
                // Room for fast speech (about 4 words, 6 tokens a second); the default 448 cuts
                // off a long hands-free dictation mid-sentence.
                options.maxTokens = max(448, Int(seconds * 8) + 64)
                var text = try model.transcribeCheckingCancellation(audio: audio, sampleRate: 16_000, options: options)
                // Greedy decoding can, rarely, get stuck repeating a phrase. Only then decode again
                // with repeats blocked.
                if Self.isStuck(text, seconds: seconds) {
                    NSLog("Utter: Qwen3-ASR output repeated itself; decoding again with repeats blocked")
                    options.noRepeatNgramSize = 4
                    text = try model.transcribeCheckingCancellation(audio: audio, sampleRate: 16_000, options: options)
                }
                return text
            }
            .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        /// A phrase of up to eight words repeated four or more times in a row (a single word six
        /// times, since people do say "no no no"), or far more words than anyone can say in the time.
        static func isStuck(_ text: String, seconds: Double) -> Bool {
            let words = text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            if Double(words.count) > max(20, seconds * 7) { return true }
            for size in 1...8 {
                let needed = size == 1 ? 6 : 4
                guard words.count >= size * needed else { break }
                var repeats = 1
                var index = size
                while index + size <= words.count {
                    if words[index..<(index + size)] == words[(index - size)..<index] {
                        repeats += 1
                        if repeats >= needed { return true }
                        index += size
                    } else {
                        repeats = 1
                        index += 1
                    }
                }
            }
            return false
        }
    }

    /// Transcribes a long dictation in pieces while you are still speaking: whenever there is
    /// a pause after enough speech, the audio so far goes to the model in the background.
    /// On release only the last piece is left, so a 40-second dictation finishes about as fast
    /// as a 5-second one. Short dictations are transcribed in one pass, as before.
    private final class Session: TranscriptionSession, PieceReporting, @unchecked Sendable {
        let inputFormat = Qwen3ASREngine.format
        var onPiece: (@Sendable (String) -> Void)?
        private let holder: ModelHolder
        private let lock = NSLock()
        private var samples: [Float] = []
        private var segmenter = PauseSegmenter()
        /// Audio before this sample index has been handed to the model.
        private var committed = 0
        /// The pieces transcribed so far, in order.
        private var chain: Task<[String], Error>?

        private let onPartial: @Sendable (String) -> Void

        init(holder: ModelHolder, onPartial: @escaping @Sendable (String) -> Void) {
            self.holder = holder
            self.onPartial = onPartial
            samples.reserveCapacity(16_000 * 30)
        }

        func feed(_ buffer: AVAudioPCMBuffer) {
            guard let channel = buffer.floatChannelData?[0] else { return }
            let chunk = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
            lock.withLock {
                samples.append(contentsOf: chunk)
                segmenter.analyze(samples)
                if let cut = segmenter.cut(after: committed) {
                    let piece = Array(samples[committed..<cut])
                    committed = cut
                    enqueue(piece)
                }
            }
        }

        /// Runs after the pieces before it, one at a time. Called with the lock held.
        private func enqueue(_ audio: [Float]) {
            let previous = chain
            let holder = holder
            let report = onPiece
            let partial = onPartial
            chain = Task {
                var done = try await previous?.value ?? []
                try Task.checkCancellation()
                let text = try await holder.transcribe(audio)
                done.append(text)
                if !text.isEmpty {
                    report?(text)
                    partial(done.filter { !$0.isEmpty }.joined(separator: " "))
                }
                return done
            }
        }

        func finish() async throws -> String {
            let (rest, earlier, hasSpeech) = lock.withLock {
                (Array(samples[committed...]), chain, segmenter.containsSpeech(from: committed))
            }
            var pieces = try await earlier?.value ?? []
            // After earlier pieces, a silent tail adds nothing (and a model can invent words in silence).
            if pieces.isEmpty || hasSpeech {
                var audio = rest
                if audio.count < 16_000 { audio.append(contentsOf: [Float](repeating: 0, count: 16_000 - audio.count)) }
                pieces.append(try await holder.transcribe(audio))
            }
            if pieces.count > 1 { NSLog("Utter: Qwen3-ASR transcribed %d pieces", pieces.count) }
            return pieces.filter { !$0.isEmpty }.joined(separator: " ")
        }

        func cancel() async {
            let pending = lock.withLock { () -> Task<[String], Error>? in
                samples.removeAll()
                committed = 0
                defer { chain = nil }
                return chain
            }
            pending?.cancel()
        }
    }
}

/// Finds where a long recording can be split without cutting a word: the middle of a pause,
/// once enough speech has gone by. Levels are measured in 30 ms frames at 16 kHz.
struct PauseSegmenter {
    static let frameLength = 480
    /// Do not split before this much audio: short pieces lose context and cost a model call each.
    static let minimumPiece = 8.0
    /// Split even without a clear pause once a piece gets this long.
    static let maximumPiece = 25.0
    /// A pause this long (0.54 s) marks a split point. Shorter pauses are often a comma inside
    /// a sentence, and splitting there makes the model end the sentence early.
    static let pauseFrames = 18

    private(set) var levels: [Float] = []
    private var peak: Float = 0

    /// Measures any whole frames added since the last call.
    mutating func analyze(_ samples: [Float]) {
        var start = levels.count * Self.frameLength
        while start + Self.frameLength <= samples.count {
            var sum: Float = 0
            for index in start..<(start + Self.frameLength) { sum += samples[index] * samples[index] }
            let rms = (sum / Float(Self.frameLength)).squareRoot()
            levels.append(rms)
            peak = max(peak, rms)
            start += Self.frameLength
        }
    }

    /// Below this a frame counts as quiet: a tenth of the loudest speech so far, with a floor
    /// for the noise of a silent room.
    private var quiet: Float { max(0.004, peak * 0.1) }

    func containsSpeech(from sample: Int) -> Bool {
        let first = sample / Self.frameLength
        guard first < levels.count else { return false }
        return levels[first...].contains { $0 > quiet * 2 }
    }

    /// A sample index to split at, or nil to keep listening.
    func cut(after committed: Int) -> Int? {
        let first = committed / Self.frameLength
        let pending = levels.count - first
        let seconds = Double(pending * Self.frameLength) / 16_000
        guard seconds >= Self.minimumPiece, containsSpeech(from: committed) else { return nil }

        if levels.suffix(Self.pauseFrames).allSatisfy({ $0 < quiet }) {
            return (levels.count - Self.pauseFrames / 2) * Self.frameLength
        }
        guard seconds >= Self.maximumPiece else { return nil }
        // No pause for a long time: split at the quietest moment of the last three seconds.
        let window = 100
        let candidates = (levels.count - window)..<(levels.count - 5)
        guard let quietest = candidates.min(by: {
            levels[$0..<($0 + 5)].reduce(0, +) < levels[$1..<($1 + 5)].reduce(0, +)
        }) else { return nil }
        return (quietest + 2) * Self.frameLength
    }
}
