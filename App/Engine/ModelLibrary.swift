import Foundation
import Observation

/// Which models are on this Mac, and any downloads in progress. Shared by every window and Settings.
@MainActor @Observable
final class ModelLibrary {
    static let shared = ModelLibrary()

    enum Status: Equatable { case missing, downloading(Double), installed }

    private(set) var status: [SpeechModel: Status] = [:]
    private(set) var failure: [SpeechModel: String] = [:]
    @ObservationIgnored private var tasks: [SpeechModel: Task<Void, any Error>] = [:]

    nonisolated static let root = URL.applicationSupportDirectory.appending(path: "Models")
    nonisolated static func folder(for model: SpeechModel) -> URL { root.appending(path: model.folderName) }

    init() {
        // Clears unfinished downloads of models this version no longer offers.
        let current = Set(SpeechModel.allCases.map { ".downloading-\($0.folderName)" })
        for name in (try? FileManager.default.contentsOfDirectory(atPath: Self.root.path)) ?? [] where name.hasPrefix(".downloading-") && !current.contains(name) {
            try? FileManager.default.removeItem(at: Self.root.appending(path: name))
        }
        for model in SpeechModel.allCases {
            // The folder only gets its final name once every file has been verified.
            status[model] = FileManager.default.fileExists(atPath: Self.folder(for: model).path) ? .installed : .missing
        }
    }

    func isInstalled(_ model: SpeechModel) -> Bool { status[model] == .installed }

    /// Starts a download, or joins the one already running.
    func download(_ model: SpeechModel) async throws {
        if isInstalled(model) { return }
        if tasks[model] == nil {
            failure[model] = nil
            status[model] = .downloading(0)
            tasks[model] = Task {
                do {
                    try await ModelDownloader.download(model, to: Self.folder(for: model)) { fraction in
                        Task { @MainActor in self.report(fraction, for: model) }
                    }
                    tasks[model] = nil
                    status[model] = .installed
                } catch {
                    tasks[model] = nil
                    status[model] = .missing
                    if !(error is CancellationError) { failure[model] = error.localizedDescription }
                    throw error
                }
            }
        }
        try await tasks[model]?.value
    }

    private func report(_ fraction: Double, for model: SpeechModel) {
        // Callbacks can land out of order; progress never moves backwards.
        if case .downloading(let current) = status[model], fraction > current { status[model] = .downloading(fraction) }
    }

    func cancelDownload(_ model: SpeechModel) { tasks[model]?.cancel() }

    func remove(_ model: SpeechModel) async throws {
        await TranscriptionQueue.shared.unload(model)
        try FileManager.default.removeItem(at: Self.folder(for: model))
        status[model] = .missing
    }
}
