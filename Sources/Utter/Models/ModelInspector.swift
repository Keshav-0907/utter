import Foundation
import MLXLLM

/// What a Hugging Face model would be like on this Mac, worked out before downloading it:
/// whether Utter can run it, how much memory it needs, whether that fits next to the other
/// model and the apps already open, and roughly how fast it would be on this chip.
struct ModelInspection: Equatable {
    enum Verdict: Equatable {
        /// Fits comfortably.
        case runsWell
        /// Fits, but leaves little room for other apps.
        case tight
        /// Needs more memory than this Mac can spare.
        case tooBig
        /// Utter cannot run this model; the text says why.
        case unsupported(String)
    }

    let repo: String
    let name: String
    /// nil when unsupported.
    let kind: CustomModel.Kind?
    /// e.g. "qwen3", "llama", "qwen3_asr".
    let modelType: String?
    /// Quantisation, e.g. 4 for a 4-bit model; nil for full precision or unknown.
    let bits: Int?
    let downloadBytes: Int64
    let memoryBytes: Int64
    let verdict: Verdict
    /// 1 (slowest) to 5 (fastest), from this chip's memory bandwidth; nil when unsupported.
    let speedRating: Int?
    /// e.g. "About 0.9 s a sentence" or "About 2 s per 10 s of speech".
    let speedText: String?
    /// Plain sentences explaining the verdict, using this Mac's numbers.
    let notes: [String]

    var canAdd: Bool {
        switch verdict {
        case .runsWell, .tight: return kind != nil
        case .tooBig, .unsupported: return false
        }
    }

    /// The entry saved when the person adds it.
    var customModel: CustomModel? {
        guard let kind else { return nil }
        return CustomModel(
            id: CustomModel.id(for: repo), kind: kind, repo: repo, name: name,
            weightBytes: downloadBytes, memoryBytes: memoryBytes, speedRating: speedRating, speedText: speedText)
    }
}

enum ModelInspector {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Accepts "owner/name" or a huggingface.co link.
    static func repo(from input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://huggingface.co/", "http://huggingface.co/", "huggingface.co/", "hf.co/", "https://hf.co/"]
        where text.lowercased().hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
        }
        let parts = text.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        let repo = parts[0] + "/" + parts[1]
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./"))
        guard repo.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return repo
    }

    /// Looks the model up on Hugging Face and judges it against this Mac.
    /// `otherModelBytes` is the memory of the model that stays loaded alongside it
    /// (the speech model when checking a cleanup model, and the other way round).
    @MainActor
    static func inspect(_ input: String, otherModelBytes: Int64) async throws -> ModelInspection {
        guard let repo = repo(from: input) else {
            throw Failure(message: "Paste a model id like “mlx-community/Qwen3-1.7B-4bit”, or its huggingface.co link.")
        }
        let info = try await fetchInfo(repo)
        let config = try? await fetchJSON("https://huggingface.co/\(repo)/resolve/main/config.json")
        let tokenizerConfig = try? await fetchJSON("https://huggingface.co/\(repo)/resolve/main/tokenizer_config.json")

        let files = info.siblings
        let weights = files.filter { $0.rfilename.hasSuffix(".safetensors") }
        let weightBytes = weights.reduce(Int64(0)) { $0 + ($1.size ?? 0) }
        let modelType = (config?["model_type"] as? String) ?? info.config?.model_type
        let quantization = (config?["quantization"] ?? config?["quantization_config"]) as? [String: Any]
        let bits = quantization?["bits"] as? Int
        let name = CustomModel.displayName(for: repo)

        func unsupported(_ reason: String) -> ModelInspection {
            ModelInspection(
                repo: repo, name: name, kind: nil, modelType: modelType, bits: bits, downloadBytes: weightBytes,
                memoryBytes: 0, verdict: .unsupported(reason), speedRating: nil, speedText: nil, notes: [])
        }

        // First: is it a model for either of Utter's two jobs at all?
        let purpose = describe(pipelineTag: info.pipeline_tag)
        if let purpose, !purpose.usable {
            return unsupported("This is \(purpose.what). Utter needs a speech-to-text model or a text (chat) model for cleanup.")
        }
        if info.gated != nil, info.gated != .no {
            return unsupported("This model asks you to accept its licence on Hugging Face before downloading, and Utter cannot sign in to Hugging Face.")
        }
        guard !weights.isEmpty else {
            if files.contains(where: { $0.rfilename.lowercased().hasSuffix(".gguf") }) {
                return unsupported("This is packaged for llama.cpp and Ollama (GGUF files). Utter runs MLX models; search Hugging Face for an MLX version, e.g. from mlx-community.")
            }
            if files.contains(where: { $0.rfilename.lowercased().hasSuffix(".mlmodelc") || $0.rfilename.contains(".mlmodelc/") }) {
                return unsupported("This is a Core ML package for another app. Utter runs MLX models in safetensors format.")
            }
            return unsupported("It has no safetensors weights, the format Utter's engine reads. Look for an MLX version, e.g. from mlx-community.")
        }
        guard let modelType else {
            return unsupported("Its config.json does not say what kind of model it is, so Utter cannot load it.")
        }

        // Then: can Utter's engines run this family?
        let kind: CustomModel.Kind
        if modelType == "qwen3_asr" {
            kind = .speech
        } else if info.pipeline_tag == "automatic-speech-recognition" || purpose?.speech == true {
            return unsupported("This is a speech-to-text model of the “\(modelType)” family. Utter can add Qwen3-ASR speech models from Hugging Face; Parakeet and Apple Speech are built in.")
        } else if await LLMTypeRegistry.shared.contains(modelType) {
            let hasTemplate = (tokenizerConfig?["chat_template"] != nil)
                || files.contains { $0.rfilename == "chat_template.jinja" || $0.rfilename == "chat_template.json" }
            // Some families ship a chat template even with their base models, so the name counts too.
            let lowered = repo.lowercased()
            let looksBase = lowered.hasSuffix("-base") || lowered.contains("-base-") || lowered.contains("_base")
            guard hasTemplate, !looksBase || lowered.contains("instruct") else {
                return unsupported("This is a base text model, not one trained to follow instructions. Cleanup needs an instruction-tuned version (names ending in “Instruct” or “-it”, or without “Base”).")
            }
            kind = .cleanup
        } else {
            return unsupported("This is a model of the “\(modelType)” family, which Utter's engine cannot run yet.")
        }

        // Memory: the weights, plus working memory for the audio or the prompt.
        let overhead: Int64 = kind == .speech ? 200_000_000 : 350_000_000
        let memory = Int64(Double(weightBytes) * 1.1) + overhead

        let mac = MacSpecs.current
        let total = Int64(mac.memoryBytes)
        let usedNow = Int64(SystemMonitor.systemMemory().used)
        let freeNow = max(0, total - usedNow)
        // macOS and everyday apps keep about 6 GB busy on any Mac.
        let budget = total - 6_000_000_000 - otherModelBytes

        // Calibrated on a 16 GB M4: a 3.2 GB cleanup model next to a 1.9 GB speech model, with a
        // browser open, pushed the Mac into swap and made cleanup three times slower. So "runs
        // well" means about a third of the spare memory, and three quarters is the most it can take.
        let verdict: ModelInspection.Verdict
        if memory <= budget / 3 {
            verdict = .runsWell
        } else if memory <= budget * 3 / 4 {
            verdict = .tight
        } else {
            verdict = .tooBig
        }

        var notes: [String] = []
        let other = otherModelBytes > 0
            ? " plus \(gb(otherModelBytes)) for your \(kind == .speech ? "cleanup" : "speech") model"
            : ""
        notes.append("Needs about \(gb(memory)) while loaded. This Mac has \(gb(total)); about 6 GB goes to macOS and your apps\(other).")
        switch verdict {
        case .runsWell: notes.append("That leaves plenty of room.")
        case .tight: notes.append("It fits, but with many apps open your Mac may start swapping and everything slows down.")
        case .tooBig: notes.append("That is more than this Mac can spare. Look for a smaller or more compressed (4-bit) version.")
        case .unsupported: break
        }
        if verdict != .tooBig, memory > freeNow {
            notes.append("Right now only \(gb(freeNow)) is free, so loading it would push other apps into swap until you close some.")
        }

        // Speed: generating text or decoding speech is limited by how fast the chip can read the
        // weights, so time scales with weight size over memory bandwidth. Calibrated on an M4
        // (120 GB/s): Qwen3 1.7B 4-bit cleans a sentence in about 0.65 s, Qwen3-ASR 1.7B 5-bit
        // takes about 4 s per 10 s of speech in one pass.
        let bandwidth = memoryBandwidthGBps(chip: mac.chip)
        let weightsGB = Double(weightBytes) / 1_000_000_000
        let speedRating: Int
        let speedText: String
        if kind == .cleanup {
            let tokensPerSecond = bandwidth * 0.2 / max(weightsGB, 0.1)
            let seconds = 0.15 + 14 / tokensPerSecond
            speedRating = seconds < 0.5 ? 5 : seconds < 1 ? 4 : seconds < 2 ? 3 : seconds < 4 ? 2 : 1
            speedText = "About \(format(seconds)) s a sentence on this \(shortChip(mac.chip))"
        } else {
            let seconds = 4.0 * (weightsGB / 1.7) * (120 / bandwidth)
            speedRating = seconds < 0.5 ? 5 : seconds < 1.5 ? 4 : seconds < 3 ? 3 : seconds < 6 ? 2 : 1
            speedText = "About \(format(seconds)) s per 10 s of speech on this \(shortChip(mac.chip)); long dictations are mostly done while you speak"
        }
        if bits == nil {
            notes.append("It is not compressed (no 4- or 8-bit quantisation), so it is large and slow for its size. A 4-bit MLX version would be about a quarter of the size.")
        }

        let freeDisk = (try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage) ?? nil
        if let freeDisk, freeDisk < weightBytes + 1_000_000_000 {
            notes.append("The download is \(gb(weightBytes)) but only \(gb(freeDisk)) of disk space is free.")
        }

        return ModelInspection(
            repo: repo, name: name, kind: kind, modelType: modelType, bits: bits, downloadBytes: weightBytes,
            memoryBytes: memory, verdict: verdict, speedRating: speedRating, speedText: speedText, notes: notes)
    }

    /// What a Hugging Face task tag means, in words, and whether Utter can use that kind of model.
    private static func describe(pipelineTag: String?) -> (what: String, usable: Bool, speech: Bool)? {
        guard let tag = pipelineTag else { return nil }
        switch tag {
        case "text-generation", "text2text-generation", "conversational":
            return ("a text model", true, false)
        case "automatic-speech-recognition":
            return ("a speech-to-text model", true, true)
        case "image-text-to-text", "visual-question-answering", "any-to-any":
            // Many of these also chat in text; let the model family decide.
            return ("a model that reads images and text", true, false)
        case "text-to-image", "image-to-image", "unconditional-image-generation":
            return ("an image generation model", false, false)
        case "text-to-video", "image-to-video", "video-to-video":
            return ("a video generation model", false, false)
        case "text-to-speech", "text-to-audio":
            return ("a voice generator (it turns text into speech, the opposite of dictation)", false, false)
        case "audio-to-audio":
            return ("an audio processing model (e.g. noise removal or voice conversion)", false, false)
        case "audio-classification", "voice-activity-detection":
            return ("a sound classifier (it labels audio rather than transcribing it)", false, false)
        case "image-classification", "object-detection", "image-segmentation", "zero-shot-image-classification",
             "depth-estimation", "mask-generation", "image-feature-extraction", "keypoint-detection":
            return ("an image recognition model", false, false)
        case "image-to-text":
            return ("an image captioning model", false, false)
        case "feature-extraction", "sentence-similarity":
            return ("an embedding model (it turns text into numbers for search, it does not write text)", false, false)
        case "text-classification", "token-classification", "zero-shot-classification":
            return ("a text classifier (it labels text rather than rewriting it)", false, false)
        case "fill-mask":
            return ("a fill-in-the-blank model (like BERT), not one that writes sentences", false, false)
        case "translation":
            return ("a translation model", false, false)
        case "summarization", "question-answering", "table-question-answering":
            return ("a \(tag.replacingOccurrences(of: "-", with: " ")) model", false, false)
        case "reinforcement-learning", "robotics", "tabular-classification", "tabular-regression", "time-series-forecasting":
            return ("a \(tag.replacingOccurrences(of: "-", with: " ")) model", false, false)
        default:
            return nil
        }
    }

    // MARK: Hugging Face

    private struct Info: Decodable {
        struct File: Decodable {
            let rfilename: String
            let size: Int64?
        }
        struct Config: Decodable { let model_type: String? }
        enum Gated: Decodable, Equatable {
            case no, yes
            init(from decoder: Decoder) throws {
                let value = try decoder.singleValueContainer()
                if let flag = try? value.decode(Bool.self) { self = flag ? .yes : .no } else { self = .yes }
            }
        }
        let siblings: [File]
        let config: Config?
        let pipeline_tag: String?
        let gated: Gated?
    }

    private static func fetchInfo(_ repo: String) async throws -> Info {
        let url = URL(string: "https://huggingface.co/api/models/\(repo)?blobs=true")!
        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(from: url)
        } catch {
            throw Failure(message: "Could not reach Hugging Face. Check your internet connection.")
        }
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 401, 404: throw Failure(message: "There is no public model called “\(repo)” on Hugging Face.")
        default: throw Failure(message: "Hugging Face did not answer properly. Try again in a moment.")
        }
        return try JSONDecoder().decode(Info.self, from: data)
    }

    private static func fetchJSON(_ address: String) async throws -> [String: Any]? {
        guard let url = URL(string: address) else { return nil }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    // MARK: This Mac

    /// Unified-memory bandwidth by chip, from Apple's published figures. Unknown chips get
    /// the base-chip figure of their generation, or the M1's if nothing matches.
    static func memoryBandwidthGBps(chip: String) -> Double {
        let name = chip.lowercased()
        let table: [(String, Double)] = [
            ("m4 max", 410), ("m4 pro", 273), ("m4", 120),
            ("m3 ultra", 800), ("m3 max", 300), ("m3 pro", 150), ("m3", 100),
            ("m2 ultra", 800), ("m2 max", 400), ("m2 pro", 200), ("m2", 100),
            ("m1 ultra", 800), ("m1 max", 400), ("m1 pro", 200), ("m1", 68),
            ("m5 max", 550), ("m5 pro", 300), ("m5", 150),
        ]
        return table.first { name.contains($0.0) }?.1 ?? 68
    }

    private static func shortChip(_ chip: String) -> String {
        chip.replacingOccurrences(of: "Apple ", with: "")
    }

    static func gb(_ bytes: Int64) -> String {
        // Decimal units, like the sizes on the model cards and in Finder.
        let value = Double(bytes) / 1_000_000_000
        return value < 1 ? "\(Int((value * 1000).rounded())) MB" : String(format: "%.1f GB", value)
    }

    private static func format(_ seconds: Double) -> String {
        seconds < 10 ? String(format: "%.1f", seconds) : String(Int(seconds.rounded()))
    }
}
