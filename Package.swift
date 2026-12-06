// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Utter",
    platforms: [.macOS(.v26)],
    dependencies: [
        // 3.31.4 runs Gemma 4, and is the exact version speech-swift pins, so the two share one MLX.
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", exact: "3.31.4"),
        // Tokenizers for the cleanup models (mlx-swift-lm 3 leaves tokenizer loading to the app).
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.1.6"),
        // Qwen3-ASR speech recognition (MLX).
        .package(url: "https://github.com/soniqo/speech-swift", exact: "0.0.30"),
        // Parakeet speech recognition (CoreML). No traits: speech recognition only.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.18.3", traits: []),
    ],
    targets: [
        .executableTarget(
            name: "Utter",
            dependencies: [
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "Tokenizers", package: "swift-transformers"),
                .product(name: "Qwen3ASR", package: "speech-swift"),
            ],
            path: "Sources/Utter",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
