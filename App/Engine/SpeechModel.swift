import Foundation

/// The downloadable models. Every download is locked to one exact published version.
enum SpeechModel: String, CaseIterable, Identifiable, Codable, Sendable {
    case ultra, bark, whisper

    enum WhisperSize: Sendable { case small, large }

    #if os(iOS)
    /// iOS closes an app that uses about half the phone's memory. On a 4 GB iPhone the limit is 2.1 GB,
    /// which Parakeet passes while loading. Whisper Small stays under 1 GB.
    static let hasLittleMemory = ProcessInfo.processInfo.physicalMemory < 5_500_000_000
    static let whisperSize = WhisperSize.small
    #else
    static let hasLittleMemory = false
    static let whisperSize = WhisperSize.large
    #endif

    /// The models this device can run.
    static let available: [SpeechModel] = hasLittleMemory ? [.whisper] : allCases
    static let standard = available[0]
    var id: Self { self }

    var name: String {
        switch self {
        case .ultra: "Parakeet Ultra"
        case .bark: "Bark"
        case .whisper: switch Self.whisperSize { case .small: "Whisper Small"; case .large: "Whisper Large v3 Turbo" }
        }
    }

    var summary: LocalizedStringResource {
        switch self {
        case .ultra: "English and 24 other European languages"
        case .bark: "English only, closest to word for word"
        case .whisper: "Around 100 languages. Slower, and may skip “um” and repeated words"
        }
    }

    var folderName: String {
        switch self {
        case .ultra: "parakeet-ultra"
        case .bark: "bark-3.0"
        case .whisper: switch Self.whisperSize { case .small: "whisper-small"; case .large: "whisper-large-v3-turbo" }
        }
    }

    /// Expected size in bytes, used until the server confirms the real figure.
    var approximateSize: Int64 {
        switch self {
        case .ultra: 632_000_000
        case .bark: 436_000_000
        case .whisper: switch Self.whisperSize { case .small: 220_000_000; case .large: 630_000_000 }
        }
    }

    struct Source: Sendable {
        var repository: String
        var revision: String
        /// Folder inside the repository, or empty for its root.
        var folder: String
        /// Top-level files or folders to fetch.
        var items: Set<String>
        /// SHA-256 of every file's path, size and checksum, so the server can't substitute anything.
        var fingerprint: String
    }

    var sources: [Source] {
        let parakeet: Set = ["Preprocessor.mlmodelc", "Encoder.mlmodelc", "Decoder.mlmodelc", "JointDecisionv3.mlmodelc", "parakeet_vocab.json"]
        switch self {
        case .ultra:
            return [Source(repository: "FluidInference/parakeet-ultra-coreml", revision: "95eaa59a39d4394f047a4dc5cce480388a60d1b6", folder: "", items: parakeet,
                       fingerprint: "473e8a8ddbc1e593f65661e42b686621239443a1d023076ad434b8bf9ae16fea")]
        case .bark:
            // Converted from Bark's CC BY 4.0 release (October 2026). Later upstream versions are
            // CC BY-NC, so don't move this revision without checking the license.
            return [Source(repository: "FluidInference/bark-3.0-coreml", revision: "73b0c0da665d29ea0332e9f0d32da8e26a4cdb38", folder: "bark-3.0", items: parakeet.union(["NOTICE"]),
                       fingerprint: "b648de98cd89063af619ae19988d35d9eb4c1d7407c565cde5ffdde553752499")]
        case .whisper where Self.whisperSize == .small:
            return [
                Source(repository: "argmaxinc/whisperkit-coreml", revision: "0f63a7800b00dd0226abd051b906c246e1907482", folder: "openai_whisper-small_216MB",
                       items: ["AudioEncoder.mlmodelc", "MelSpectrogram.mlmodelc", "TextDecoder.mlmodelc", "config.json", "generation_config.json"],
                       fingerprint: "48ae824ec260e4de0dda930d00fa907b86dc054a72ff0bf7096f42a5912e541e"),
                Source(repository: "openai/whisper-small", revision: "973afd24965f72e36ca33b3055d56a652f456b4d", folder: "", items: ["tokenizer.json", "tokenizer_config.json"],
                       fingerprint: "b214f792ca3ccd81de8ddcbb7a6521da9cf1dfbca60229acde0f34dee2d05aab"),
            ]
        case .whisper:
            return [
                Source(repository: "argmaxinc/whisperkit-coreml", revision: "0f63a7800b00dd0226abd051b906c246e1907482", folder: "openai_whisper-large-v3-v20240930_626MB",
                       items: ["AudioEncoder.mlmodelc", "MelSpectrogram.mlmodelc", "TextDecoder.mlmodelc", "config.json", "generation_config.json"],
                       fingerprint: "fe4f3f22427ea6db2fa0da675c76a7cf3bfad70fe9e9b11d91240a181b72677d"),
                Source(repository: "openai/whisper-large-v3", revision: "06f233fe06e710322aca913c1bc4249a0d71fce1", folder: "",
                       items: ["tokenizer.json", "tokenizer_config.json"],
                       fingerprint: "294b4607c25e43f7e227596a3ce4ec52c2c8dde39f4f0a2c46b2002ba33a6238"),
            ]
        }
    }
}
