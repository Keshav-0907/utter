import AVFoundation
import FluidAudio

/// NVIDIA Parakeet TDT 0.6B v2 (English), run on-device with CoreML through FluidAudio.
/// Unlike Apple's engine it is not streaming: audio is collected while you speak and
/// transcribed in one pass on release.
final class ParakeetEngine: TranscriptionEngine {
    let id = "parakeet-v2"
    let displayName = "Parakeet (English)"
    let summary = "NVIDIA's open speech model, run on this Mac. Utter downloads it once, about 450 MB, then it works offline."
    var onProgress: (@Sendable (String) -> Void)?

    /// Fixed, so the microphone can start while the model is still loading.
    var inputFormat: AVAudioFormat? { Self.format }

    private static let version = AsrModelVersion.v2
    private var manager: AsrManager?

    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    func availability() async -> EngineAvailability {
        let directory = AsrModels.defaultCacheDirectory(for: Self.version)
        return AsrModels.modelsExist(at: directory, version: Self.version) ? .ready : .needsDownload
    }

    func prepare() async throws {
        guard manager == nil else { return }
        let report = onProgress
        let models = try await AsrModels.downloadAndLoad(version: Self.version) { progress in
            switch progress.phase {
            case .listing:
                report?("Finding the model files…")
            case .downloading:
                report?("Downloading the model… \(Int(progress.fractionCompleted * 100))%")
            case .compiling:
                report?("Preparing the model for this Mac…")
            }
        }
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        // First inference is slow while CoreML specialises the model; do it now, not on the first dictation.
        var state = TdtDecoderState.make()
        _ = try? await manager.transcribe([Float](repeating: 0, count: 16_000), decoderState: &state)
        self.manager = manager
    }

    func unload() async { manager = nil }
    var approximateMemoryBytes: Int { manager == nil ? 0 : 700_000_000 }

    var canDeleteFiles: Bool { true }

    func deleteFiles() async throws {
        manager = nil
        let directory = AsrModels.defaultCacheDirectory(for: Self.version)
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func startSession(onPartial: @escaping @Sendable (String) -> Void) async throws -> TranscriptionSession {
        guard let manager else { throw EngineError("Parakeet is not loaded yet") }
        return Session(manager: manager, onPartial: Settings.showLiveText ? onPartial : nil)
    }

    /// Collects the audio and transcribes it in one pass on release. While you speak it also
    /// re-transcribes what it has so far about twice a second, for the live words in the
    /// indicator: Parakeet does 16 seconds of speech in about 0.15 s, so this is cheap.
    private final class Session: TranscriptionSession, @unchecked Sendable {
        let inputFormat = ParakeetEngine.format
        private let manager: AsrManager
        private let onPartial: (@Sendable (String) -> Void)?
        private let lock = NSLock()
        private var samples: [Float] = []
        private var previewing = false
        private var previewedCount = 0
        private var finished = false

        /// Live words stop after this much audio; past it the final pass is all that matters.
        private static let previewLimit = 16_000 * 120

        init(manager: AsrManager, onPartial: (@Sendable (String) -> Void)?) {
            self.manager = manager
            self.onPartial = onPartial
            samples.reserveCapacity(16_000 * 30)
        }

        func feed(_ buffer: AVAudioPCMBuffer) {
            guard let channel = buffer.floatChannelData?[0] else { return }
            let chunk = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
            let preview: [Float]? = lock.withLock {
                samples.append(contentsOf: chunk)
                guard onPartial != nil, !finished, !previewing, samples.count >= 16_000,
                      samples.count - previewedCount >= 8_000, samples.count <= Self.previewLimit else { return nil }
                previewing = true
                previewedCount = samples.count
                return samples
            }
            guard let preview, let onPartial else { return }
            let manager = manager
            Task { [weak self] in
                var state = TdtDecoderState.make()
                let text = try? await manager.transcribe(preview, decoderState: &state).text
                guard let self else { return }
                let live = self.lock.withLock { () -> Bool in
                    self.previewing = false
                    return !self.finished
                }
                if live, let text, !text.isEmpty { onPartial(text) }
            }
        }

        func finish() async throws -> String {
            var audio = lock.withLock { () -> [Float] in
                finished = true
                return samples
            }
            // The model needs at least a second of audio; pad short clips with silence.
            if audio.count < 16_000 { audio.append(contentsOf: [Float](repeating: 0, count: 16_000 - audio.count)) }
            var state = TdtDecoderState.make()
            return try await manager.transcribe(audio, decoderState: &state).text
        }

        func cancel() async {
            lock.withLock {
                finished = true
                samples.removeAll()
            }
        }
    }
}
