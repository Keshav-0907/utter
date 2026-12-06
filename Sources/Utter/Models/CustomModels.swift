import Foundation

/// A model the person added from Hugging Face, after `ModelInspector` checked it.
struct CustomModel: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case speech, cleanup }

    /// Stable id used in settings and as the folder name: "hf-<owner>--<name>".
    let id: String
    let kind: Kind
    /// "owner/name" on Hugging Face.
    let repo: String
    /// Shown on the card, e.g. "Llama 3.2 3B Instruct 4bit".
    let name: String
    /// Size of the weight files, which is also roughly the download size.
    let weightBytes: Int64
    /// Estimated memory while loaded.
    let memoryBytes: Int64
    /// The estimate shown when it was added: 1 (slowest) to 5, and in words.
    var speedRating: Int? = nil
    var speedText: String? = nil

    static func id(for repo: String) -> String {
        "hf-" + repo.replacingOccurrences(of: "/", with: "--")
    }

    /// "mlx-community/Llama-3.2-3B-Instruct-4bit" -> "Llama 3.2 3B Instruct 4bit"
    static func displayName(for repo: String) -> String {
        let name = repo.split(separator: "/").last.map(String.init) ?? repo
        return name.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
    }
}

/// The added models, kept in user defaults.
enum CustomModels {
    private static let defaults = UserDefaults.standard

    static var speech: [CustomModel] {
        get { load("customSpeechModels") }
        set { save(newValue, "customSpeechModels") }
    }

    static var cleanup: [CustomModel] {
        get { load("customCleanupModels") }
        set { save(newValue, "customCleanupModels") }
    }

    private static func load(_ key: String) -> [CustomModel] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([CustomModel].self, from: data)) ?? []
    }

    private static func save(_ models: [CustomModel], _ key: String) {
        if let data = try? JSONEncoder().encode(models) { defaults.set(data, forKey: key) }
    }
}

extension CleanupModel {
    /// Built-in models, then any added from Hugging Face.
    static var all: [CleanupModel] { catalog + CustomModels.cleanup.map(CleanupModel.init(custom:)) }

    init(custom: CustomModel) {
        self.init(
            id: custom.id, name: custom.name, repo: custom.repo,
            sizeGB: Double(custom.weightBytes) / 1_000_000_000,
            memoryGB: Double(custom.memoryBytes) / 1_000_000_000,
            summary: "Added from Hugging Face (\(custom.repo)).")
    }

    var isCustom: Bool { id.hasPrefix("hf-") }

    /// Adds a checked Hugging Face cleanup model. Download it with `CleanupManager.download`.
    static func add(_ model: CustomModel) -> CleanupModel {
        if !CustomModels.cleanup.contains(where: { $0.id == model.id }) { CustomModels.cleanup.append(model) }
        return CleanupModel(custom: model)
    }

    /// Forgets an added model. Delete its files first (`CleanupManager.remove`).
    static func forget(_ model: CleanupModel) {
        CustomModels.cleanup.removeAll { $0.id == model.id }
    }
}
