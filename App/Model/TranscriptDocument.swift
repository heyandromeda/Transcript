import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let transcript = UTType(exportedAs: "app.transcript.document", conformingTo: .json)
}

/// Everything saved to disk.
struct TranscriptFile: Codable, Sendable {
    var version = 1
    var media: MediaInfo?
    var model: SpeechModel?
    var transcript = Transcript()
}

@MainActor @Observable
final class TranscriptDocument: Document {
    nonisolated static let readableContentTypes: [UTType] = [.transcript]

    private(set) var content = TranscriptFile()
    @ObservationIgnored let configuration: URLDocumentConfiguration?

    /// Set by the iPhone app, which keeps its own list of files.
    @ObservationIgnored var fileURL: URL?

    init(configuration: URLDocumentConfiguration? = nil) { self.configuration = configuration }

    init(content: TranscriptFile, fileURL: URL) {
        self.content = content
        self.fileURL = fileURL
        configuration = nil
    }

    var media: MediaInfo? { content.media }
    var transcript: Transcript { content.transcript }
    var title: String {
        if let url = fileURL ?? configuration?.fileURL { return url.deletingPathExtension().lastPathComponent }
        return media.map { ($0.name as NSString).deletingPathExtension } ?? String(localized: "Transcript")
    }

    // MARK: Changes

    func setMedia(_ media: MediaInfo?) { content.media = media }

    /// Every transcript change goes through here, so undo, redo and autosave always agree.
    func apply(_ transcript: Transcript, model: SpeechModel? = nil, name: LocalizedStringResource, undo: UndoManager?) {
        let old = content.transcript, oldModel = content.model
        guard transcript != old else { return }
        content.transcript = transcript
        if let model { content.model = model }
        undo?.registerUndo(withTarget: self) { document in
            MainActor.assumeIsolated { document.apply(old, model: oldModel, name: name, undo: undo) }
        }
        undo?.setActionName(String(localized: name))
    }

    /// Continues a burst of typing whose undo step is already registered: undoing it restores the
    /// text from before the burst, and redoing restores whatever had been typed by then.
    func continueTyping(_ text: String, in id: Cue.ID) {
        guard let i = transcript.index(of: id), content.transcript.cues[i].text != text else { return }
        content.transcript.cues[i].text = text
    }

    // MARK: Reading and writing

    nonisolated func reader(configuration: sending ReadConfiguration) -> sending FileWrapperDocumentReader<TranscriptFile> {
        FileWrapperDocumentReader(configuration) { wrapper in
            guard let data = wrapper.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
            return try JSONDecoder().decode(TranscriptFile.self, from: data)
        }
    }

    func apply(snapshot: sending TranscriptFile, previous: sending TranscriptFile?) async throws { content = snapshot }

    nonisolated func writer(configuration: sending WriteConfiguration) -> sending FileWrapperDocumentWriter<TranscriptFile> {
        FileWrapperDocumentWriter(configuration) { snapshot, _ in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return FileWrapper(regularFileWithContents: try encoder.encode(snapshot))
        }
    }

    func snapshot(contentType: UTType) async throws -> sending TranscriptFile { content }
}

/// A rendered export, handed to the system save dialog.
final class ExportDocument: WritableDocument {
    static let writableContentTypes = ExportFormat.allCases.map(\.contentType)
    let text: String
    init(_ text: String) { self.text = text }

    func writer(configuration: sending WriteConfiguration) -> sending FileWrapperDocumentWriter<String> {
        FileWrapperDocumentWriter(configuration) { text, _ in FileWrapper(regularFileWithContents: Data(text.utf8)) }
    }

    @MainActor func snapshot(contentType: UTType) async throws -> sending String { text }
}
