import CoreML
import FluidAudio
import Foundation
import WhisperKit

struct EngineUpdate: Sendable {
    /// 0...1, measured in audio actually processed.
    var fraction: Double?
    /// Text finished so far, in order. Provisional until the job completes.
    var preview: [PreviewLine] = []
}

struct PreviewLine: Identifiable, Hashable, Sendable {
    var id: Double { start }
    var start: Double
    var text: String
}

protocol TranscriptionEngine: Sendable {
    /// `audio` is 16 kHz mono. Returned words are exactly what the model produced.
    func transcribe(_ audio: URL, language: String?, update: @escaping @Sendable (EngineUpdate) -> Void) async throws -> [Word]
}

/// Runs one job at a time and keeps the most recent model loaded, so two windows can't fight over it.
actor TranscriptionQueue {
    static let shared = TranscriptionQueue()

    enum Stage: Sendable { case waiting, loading, running }
    private var loaded: (model: SpeechModel, engine: any TranscriptionEngine)?
    private var isBusy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func run(_ model: SpeechModel, audio: URL, language: String?, stage: @escaping @Sendable (Stage) -> Void,
             update: @escaping @Sendable (EngineUpdate) -> Void) async throws -> [Word] {
        // Long jobs keep going with the window hidden or the Mac idle.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Transcribing")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        if isBusy { stage(.waiting) }
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        if loaded?.model != model {
            stage(.loading)
            loaded = nil
            loaded = (model, try await Self.load(model))
        }
        try Task.checkCancellation()
        stage(.running)
        let words = try await loaded!.engine.transcribe(audio, language: language, update: update)
        try Task.checkCancellation()
        return words
    }

    func unload(_ model: SpeechModel) async {
        await acquire()
        if loaded?.model == model { loaded = nil }
        release()
    }

    private func acquire() async {
        if !isBusy { isBusy = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty { isBusy = false } else { waiters.removeFirst().resume() }
    }

    private static func load(_ model: SpeechModel) async throws -> any TranscriptionEngine {
        let folder = ModelLibrary.folder(for: model)
        return switch model {
        case .ultra: try await ParakeetEngine(folder: folder, version: .ultra)
        case .bark: try await ParakeetEngine(folder: folder, version: .bark3)
        case .whisper: try await WhisperEngine(folder: folder)
        }
    }
}

/// Parakeet Ultra and Bark share an architecture, so one engine runs both.
struct ParakeetEngine: TranscriptionEngine {
    private let manager: AsrManager

    init(folder: URL, version: AsrModelVersion) async throws {
        ModelHub.offlineMode = true  // Only ModelDownloader may use the network.
        manager = AsrManager(config: .default)
        try await manager.loadModels(try await AsrModels.load(from: folder, version: version))
    }

    func transcribe(_ audio: URL, language: String?, update: @escaping @Sendable (EngineUpdate) -> Void) async throws -> [Word] {
        let windows = WindowLog(update: update)
        await manager.setWindowHandler { windows.add($0) }
        defer { Task { [manager] in await manager.setWindowHandler(nil) } }
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        do {
            let result = try await manager.transcribe(audio, decoderState: &state)
            return Self.words(from: result.tokenTimings ?? [])
        } catch ASRError.invalidAudioData {
            return []  // Shorter than the model's minimum: nothing to recognize.
        }
    }

    /// The model reports word pieces; a leading space marks the start of a word.
    static func words(from tokens: [TokenTiming]) -> [Word] {
        tokens.reduce(into: []) { words, token in
            let text = token.token.replacingOccurrences(of: "▁", with: " ")
            guard !text.isEmpty else { return }
            if words.isEmpty || text.hasPrefix(" ") {
                words.append(Word(text: text, start: token.startTime, end: token.endTime))
            } else {
                words[words.count - 1].text += text
                words[words.count - 1].end = max(token.endTime, words[words.count - 1].end)
            }
        }
    }

    /// Windows finish out of order, so the preview shows only the unbroken run from the beginning.
    private final class WindowLog: @unchecked Sendable {
        private let lock = NSLock()
        private var done: [Int: PreviewLine] = [:]
        private let update: @Sendable (EngineUpdate) -> Void
        init(update: @escaping @Sendable (EngineUpdate) -> Void) { self.update = update }

        func add(_ w: AsrManager.WindowProgress) {
            let snapshot = lock.withLock {
                done[w.index] = PreviewLine(start: w.startSeconds, text: w.text)
                var lines: [PreviewLine] = []
                while let line = done[lines.count] { lines.append(line) }
                return EngineUpdate(fraction: Double(done.count) / Double(max(w.windowCount, 1)), preview: lines.filter { !$0.text.isBlank })
            }
            update(snapshot)
        }
    }
}

final class WhisperEngine: TranscriptionEngine, @unchecked Sendable {
    // Only touched from TranscriptionQueue, which runs one job at a time.
    private let whisper: WhisperKit
    /// Left set only if the app closed in the middle of a transcription.
    static let unfinishedKey = "whisperUnfinished"

    init(folder: URL) async throws {
        whisper = try await WhisperKit(WhisperKitConfig(
            modelFolder: folder.path, tokenizerFolder: folder,
            // The Neural Engine can take many minutes to prepare these models, on Macs and older iPhones alike.
            computeOptions: ModelComputeOptions(melCompute: .cpuAndGPU, audioEncoderCompute: Self.encoderUnits, textDecoderCompute: .cpuAndGPU),
            verbose: false, logLevel: .error, prewarm: false, load: true, download: false))
    }

    /// On a Mac that's nearly out of memory, Core ML crashes the app from the GPU and gives no error to catch.
    /// So after a transcription that never finished, the next one uses the slower but steadier CPU.
    private static var encoderUnits: MLComputeUnits {
        #if os(macOS)
        UserDefaults.standard.bool(forKey: unfinishedKey) ? .cpuOnly : .cpuAndGPU
        #else
        .cpuAndGPU
        #endif
    }

    func transcribe(_ audio: URL, language: String?, update: @escaping @Sendable (EngineUpdate) -> Void) async throws -> [Word] {
        UserDefaults.standard.set(true, forKey: Self.unfinishedKey)
        defer { UserDefaults.standard.removeObject(forKey: Self.unfinishedKey) }
        let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: audio.path)
        guard samples.count >= 1600 else { return [] }
        let duration = Double(samples.count) / 16000
        let options = DecodingOptions(task: .transcribe, language: language, detectLanguage: language == nil, skipSpecialTokens: true, wordTimestamps: true)
        let log = SegmentLog(duration: duration, update: update)
        let cancelled = Flag()
        let results = try await withTaskCancellationHandler {
            try await whisper.transcribe(audioArray: samples, decodeOptions: options, callback: { _ in cancelled.isSet ? false : nil }, segmentCallback: { log.add($0) })
        } onCancel: { cancelled.set() }
        try Task.checkCancellation()
        return results.flatMap(\.segments).flatMap { segment -> [Word] in
            if let words = segment.words, !words.isEmpty {
                return words.map { Word(text: $0.word, start: Double($0.start), end: Double($0.end)) }
            }
            return segment.text.isBlank ? [] : [Word(text: segment.text, start: Double(segment.start), end: Double(segment.end))]
        }
    }

    private final class SegmentLog: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [PreviewLine] = []
        private let duration: Double
        private let update: @Sendable (EngineUpdate) -> Void
        init(duration: Double, update: @escaping @Sendable (EngineUpdate) -> Void) { self.duration = duration; self.update = update }

        func add(_ segments: [TranscriptionSegment]) {
            let snapshot = lock.withLock {
                for s in segments where !s.text.isBlank && !lines.contains(where: { $0.start == Double(s.start) }) {
                    lines.append(PreviewLine(start: Double(s.start), text: s.text.trimmingCharacters(in: .whitespaces)))
                }
                let end = segments.map(\.end).max().map(Double.init) ?? 0
                return EngineUpdate(fraction: min(end / duration, 1), preview: lines)
            }
            update(snapshot)
        }
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }
}
