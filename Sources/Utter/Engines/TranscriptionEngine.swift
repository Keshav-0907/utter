import AVFoundation

enum EngineAvailability: Equatable {
    case ready
    case needsDownload
    case unavailable(String)
}

/// A speech-to-text backend. Add a new model by implementing this protocol
/// and registering it in `EngineRegistry.all`.
protocol TranscriptionEngine: AnyObject {
    var id: String { get }
    var displayName: String { get }
    /// One or two plain sentences shown under the model picker.
    var summary: String { get }
    /// Receives plain-language status while `prepare()` downloads or loads the model.
    var onProgress: (@Sendable (String) -> Void)? { get set }

    /// The audio format sessions expect, known once `prepare()` has finished. Lets the
    /// microphone start before the session exists, so the first word is not lost.
    var inputFormat: AVAudioFormat? { get }

    func availability() async -> EngineAvailability

    /// Download assets if needed and warm the model so the first dictation is fast.
    func prepare() async throws

    /// Begin one dictation. `onPartial` receives the running transcript (any thread).
    func startSession(onPartial: @escaping @Sendable (String) -> Void) async throws -> TranscriptionSession

    /// Frees the model's memory. The next `prepare()` loads it again.
    func unload() async

    /// Rough memory the loaded model takes, in bytes, for the System page.
    var approximateMemoryBytes: Int { get }

    /// Whether the model's downloaded files belong to Utter and can be deleted.
    var canDeleteFiles: Bool { get }

    /// Unloads the model and deletes its downloaded files. The next `prepare()` downloads them again.
    func deleteFiles() async throws
}

/// One push-to-talk utterance. Streaming engines transcribe as audio arrives;
/// batch engines can simply collect buffers and transcribe in `finish()`.
protocol TranscriptionSession: AnyObject {
    /// Audio must be delivered in this format.
    var inputFormat: AVAudioFormat { get }

    /// Called from the audio thread.
    func feed(_ buffer: AVAudioPCMBuffer)

    /// End of audio; returns the final transcript.
    func finish() async throws -> String

    func cancel() async
}

/// A session that finishes parts of the transcript while audio is still arriving.
/// `onPiece` receives each finished part (any thread), so later steps can start early.
protocol PieceReporting: AnyObject {
    var onPiece: (@Sendable (String) -> Void)? { get set }
}

/// Holds microphone audio that arrives before the transcription session is ready,
/// then passes everything through in order.
final class AudioRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [AVAudioPCMBuffer] = []
    private var session: TranscriptionSession?

    func feed(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            if let session { session.feed(buffer) } else { pending.append(buffer) }
        }
    }

    func attach(_ session: TranscriptionSession) {
        lock.withLock {
            for buffer in pending { session.feed(buffer) }
            pending.removeAll()
            self.session = session
        }
    }
}

/// Every speech engine: the built-in ones, then speech models added from Hugging Face.
/// Engines are created once and kept, because the app compares them by identity.
/// Changed only from the main thread (the Models page).
enum EngineRegistry {
    /// Apple Speech needs macOS 26; on macOS 15 the list starts with Parakeet.
    private static let builtIn: [TranscriptionEngine] = {
        var engines: [TranscriptionEngine] = []
        if #available(macOS 26, *) { engines.append(AppleSpeechEngine()) }
        return engines + [ParakeetEngine(), Qwen3ASREngine()]
    }()
    private static var custom: [TranscriptionEngine] = CustomModels.speech.map(makeEngine)

    static var all: [TranscriptionEngine] { builtIn + custom }

    static func engine(id: String) -> TranscriptionEngine {
        all.first { $0.id == id } ?? all[0]
    }

    static func isCustom(_ engine: TranscriptionEngine) -> Bool {
        custom.contains { $0 === engine }
    }

    /// Adds a checked Hugging Face speech model (see `ModelInspector`).
    @discardableResult
    static func add(_ model: CustomModel) -> TranscriptionEngine {
        if let existing = all.first(where: { $0.id == model.id }) { return existing }
        CustomModels.speech.append(model)
        let engine = makeEngine(model)
        custom.append(engine)
        return engine
    }

    /// Deletes a custom speech model's files and removes it from the list.
    static func remove(_ engine: TranscriptionEngine) async throws {
        guard isCustom(engine) else { return }
        try await engine.deleteFiles()
        custom.removeAll { $0 === engine }
        CustomModels.speech.removeAll { $0.id == engine.id }
    }

    private static func makeEngine(_ model: CustomModel) -> TranscriptionEngine {
        Qwen3ASREngine(
            id: model.id, modelId: model.repo, displayName: model.name,
            summary: "Added from Hugging Face (\(model.repo)).", weightBytes: Int(model.weightBytes))
    }
}

struct EngineError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
