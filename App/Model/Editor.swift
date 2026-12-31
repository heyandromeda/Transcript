import Accessibility
import Foundation
import Observation
import SwiftUI

/// One window's state: the import and transcription job, selection, editing and search.
@MainActor @Observable
final class Editor {
    enum Phase: Equatable {
        case idle
        case preparing
        case needsModel(SpeechModel)
        case downloading(SpeechModel)
        case waiting
        case loading(SpeechModel)
        case transcribing(Double?)
        case noSpeech
        case failed(String)

        var isWorking: Bool {
            switch self {
            case .preparing, .downloading, .waiting, .loading, .transcribing: true
            case .idle, .needsModel, .noSpeech, .failed: false
            }
        }
    }

    let document: TranscriptDocument
    let playback = Playback()
    @ObservationIgnored var undo: UndoManager?

    private(set) var phase = Phase.idle { didSet { if !phase.isWorking { Platform.keepAwake(false) } } }
    private(set) var preview: [PreviewLine] = []
    private(set) var mediaIsMissing = false

    var selection: Set<Cue.ID> = []
    /// Insertion point or selected text, in UTF-16 units as AppKit reports it.
    var caret: NSRange?
    /// The cue being typed in.
    var editing: Cue.ID? {
        didSet {
            guard editing != oldValue else { return }
            burst = nil
            if let editing, selection != [editing] { selection = [editing] }
        }
    }
    struct FocusRequest: Equatable { var cue: Cue.ID, offset: Int }
    /// Asks a cue's text field to take focus.
    var focusRequest: FocusRequest?
    var search = "" { didSet { if search != oldValue { findIndex = nil } } }
    private(set) var findIndex: Int?
    var scrollTarget: Cue.ID?

    var isImporting = false
    var wantsSearchFocus = false
    var exportFormat: ExportFormat?

    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var mediaURL: URL?
    @ObservationIgnored private var burst: Date?

    init(document: TranscriptDocument) {
        self.document = document
        playback.cueLookup = { [weak document] in document?.transcript.cue(at: $0)?.id }
    }

    isolated deinit {
        job?.cancel()
        mediaURL?.stopAccessingSecurityScopedResource()
    }

    var transcript: Transcript { document.transcript }
    var canImport: Bool { document.media == nil || (transcript.cues.isEmpty && !phase.isWorking) }
    var canExport: Bool { !transcript.cues.isEmpty && !phase.isWorking }

    // MARK: Import and transcribe

    func importMedia(_ url: URL) {
        guard canImport else { return }
        // Shown before any work begins.
        document.setMedia(MediaInfo(name: url.lastPathComponent, duration: 0, hasVideo: false))
        mediaIsMissing = false
        open(url)
        transcribe()
    }

    func transcribe(with choice: SpeechModel? = nil) {
        guard !phase.isWorking, let media = document.media, let url = mediaURL else { return }
        endEditing()
        let model = choice ?? Preferences.model, language = Preferences.whisperLanguage
        phase = .preparing
        preview = []
        Platform.keepAwake(true)
        job = Task { [weak self] in
            do {
                try await self?.run(url, media: media, model: model, language: model == .whisper ? language : nil)
            } catch {
                guard let self else { return }
                preview = []
                if error is CancellationError || Task.isCancelled { phase = .idle; announce("Transcription canceled") } else {
                    phase = .failed(error.localizedDescription)
                    announce("Transcription failed")
                }
            }
        }
    }

    private func run(_ url: URL, media: MediaInfo, model: SpeechModel, language: String?) async throws {
        var media = media
        let (duration, hasVideo) = try await MediaReader.inspect(url)
        media.duration = duration
        media.hasVideo = hasVideo
        media.stored = MediaStore.storedPath(url)
        media.bookmark = MediaStore.bookmark(url)
        try Task.checkCancellation()
        document.setMedia(media)

        if !ModelLibrary.shared.isInstalled(model) {
            phase = .needsModel(model)
            return
        }

        let audio = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: audio) }
        media.peaks = try await MediaReader.extractAudio(from: url, to: audio, duration: duration) { _ in }
        document.setMedia(media)

        let words = try await TranscriptionQueue.shared.run(model, audio: audio, language: language) { [weak self] stage in
            Task { @MainActor in self?.show(stage, model) }
        } update: { [weak self] update in
            Task { @MainActor in self?.show(update) }
        }
        preview = []
        guard !words.isEmpty else { phase = .noSpeech; announce("No speech found"); return }
        let heard = Transcript(cues: CueBuilder.cues(from: words))
        document.apply(Preferences.autocorrects ? Autocorrect.apply(to: heard) : heard, model: model, name: "Transcribe", undo: undo)
        selection = []
        phase = .idle
        announce("Transcript ready")
    }

    private func show(_ stage: TranscriptionQueue.Stage, _ model: SpeechModel) {
        guard phase.isWorking else { return }
        switch stage {
        case .waiting: phase = .waiting
        case .loading: phase = .loading(model)
        case .running: phase = .transcribing(nil); announce("Transcribing")
        }
    }

    private func show(_ update: EngineUpdate) {
        guard case .transcribing(let current) = phase else { return }
        phase = .transcribing(max(update.fraction ?? 0, current ?? 0))
        if update.preview.count >= preview.count { preview = update.preview }
    }

    func downloadModelAndContinue(_ model: SpeechModel) {
        phase = .downloading(model)
        Platform.keepAwake(true)
        job = Task { [weak self] in
            do {
                try await ModelLibrary.shared.download(model)
                self?.phase = .idle
                self?.transcribe(with: model)
            } catch is CancellationError { self?.phase = .needsModel(model) } catch {
                self?.phase = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        if case .downloading(let model) = phase { ModelLibrary.shared.cancelDownload(model) }
        job?.cancel()
    }

    // MARK: Media

    private func open(_ url: URL) {
        mediaURL?.stopAccessingSecurityScopedResource()
        _ = url.startAccessingSecurityScopedResource()
        mediaURL = url
        playback.load(url)
    }

    /// Reconnects a saved transcript to its media.
    func restoreMedia() {
        guard mediaURL == nil, let media = document.media else { return }
        guard let url = MediaStore.resolve(media) else { mediaIsMissing = true; return }
        mediaURL = url
        playback.load(url)
        // A document made from a chosen file on iPhone arrives with media but nothing transcribed.
        if transcript.cues.isEmpty, media.duration == 0 { transcribe() }
    }

    func locateMedia(_ url: URL) {
        guard var media = document.media else { return }
        open(url)
        media.name = url.lastPathComponent
        media.stored = MediaStore.storedPath(url)
        media.bookmark = MediaStore.bookmark(url)
        document.setMedia(media)
        mediaIsMissing = false
    }

    // MARK: Editing

    /// Typing without a long pause is one undo step. It never changes a cue's times.
    func type(_ text: String, in id: Cue.ID) {
        guard let i = transcript.index(of: id), transcript.cues[i].text != text else { return }
        if let burst, burst.timeIntervalSinceNow > -2, undo?.canRedo != true { document.continueTyping(text, in: id) } else {
            var copy = transcript
            copy.cues[i].text = text
            document.apply(copy, name: "Typing", undo: undo)
        }
        burst = .now
    }

    func beginEditing(_ id: Cue.ID, at offset: Int = .max) { focusRequest = FocusRequest(cue: id, offset: offset) }
    func endEditing() { editing = nil; caret = nil; focusRequest = nil }

    /// Moves the insertion point into the next or previous cue. False at either end.
    func editNeighbor(_ step: Int) -> Bool {
        guard let id = editing, let i = transcript.index(of: id), transcript.cues.indices.contains(i + step) else { return false }
        beginEditing(transcript.cues[i + step].id, at: step < 0 ? .max : 0)
        scrollTarget = transcript.cues[i + step].id
        return true
    }

    private var caretIndex: String.Index? {
        guard let caret, let id = editing, let i = transcript.index(of: id) else { return nil }
        let text = transcript.cues[i].text
        return Range(NSRange(location: caret.location, length: 0), in: text)?.lowerBound
    }

    var canSplit: Bool {
        guard let id = editing, let at = caretIndex else { return false }
        return transcript.canSplit(id, at: at)
    }

    func split() {
        guard canSplit, let id = editing, let at = caretIndex, let new = change("Split Cue", { $0.split(id, at: at) }) else { return }
        beginEditing(new, at: 0)
    }

    var canMerge: Bool { transcript.canMerge(selection) }
    func mergeSelection() {
        let ids = selection
        if let id = change("Merge Cues", { $0.merge(ids) }) { endEditing(); selection = [id] }
    }

    private var active: Cue.ID? { editing ?? (selection.count == 1 ? selection.first : nil) }
    var canMergeWithPrevious: Bool { active.flatMap(transcript.index).map { $0 > 0 } ?? false }

    func mergeWithPrevious() {
        guard let id = active, let i = transcript.index(of: id), i > 0 else { return }
        let previous = transcript.cues[i - 1], current = transcript.cues[i].text, wasEditing = editing != nil
        guard let merged = change("Merge Cues", { $0.merge([previous.id, id]) }) else { return }
        selection = [merged]
        guard wasEditing, let j = transcript.index(of: merged) else { return }
        // Leave the insertion point at the seam.
        let seam = (transcript.cues[j].text as NSString).length - ((previous.text as NSString).length + (current as NSString).length)
        beginEditing(merged, at: (previous.text as NSString).length + max(seam, 0))
    }

    /// Tidies the open transcript once, as a single undo step, whatever the setting says.
    func autocorrect() {
        endEditing()
        document.apply(Autocorrect.apply(to: transcript), name: "Autocorrect", undo: undo)
    }

    var canRestore: Bool { transcript.cues.contains { (selection.contains($0.id) || $0.id == editing) && $0.isEdited } }
    func restoreRecognizedText() {
        let ids = selection.union(editing.map { [$0] } ?? [])
        endEditing()
        change("Restore Recognized Text") { t in
            for i in t.cues.indices where ids.contains(t.cues[i].id) && t.cues[i].isEdited { t.cues[i].text = t.cues[i].recognizedText }
        }
    }

    func deleteSelection() {
        let ids = selection
        guard !ids.isEmpty, editing == nil else { return }
        change("Delete Cues") { $0.cues.removeAll { ids.contains($0.id) } }
        selection = []
    }

    var selectedText: String {
        transcript.cues.filter { selection.contains($0.id) }.map(\.text).joined(separator: "\n")
    }

    @discardableResult
    private func change<T>(_ name: LocalizedStringResource, _ body: (inout Transcript) -> T) -> T {
        burst = nil
        var copy = transcript
        let result = body(&copy)
        document.apply(copy, name: name, undo: undo)
        return result
    }

    // MARK: Search

    var matches: [Cue.ID] {
        search.isEmpty ? [] : transcript.cues.filter { $0.text.localizedStandardContains(search) }.map(\.id)
    }

    func find(_ step: Int) {
        let found = matches
        guard !found.isEmpty else { return }
        findIndex = ((findIndex ?? (step > 0 ? -1 : 0)) + step + found.count) % found.count
        endEditing()
        selection = [found[findIndex!]]
        scrollTarget = found[findIndex!]
    }

    // MARK: Playback

    func seekToSelection() {
        guard selection.count == 1, let id = selection.first, let i = transcript.index(of: id), playback.currentCue != id else { return }
        playback.seek(to: transcript.cues[i].start)
    }

    /// Keeps the highlight on the line being spoken, unless the person is typing or has several cues selected.
    func follow(_ cue: Cue.ID?) {
        guard let cue, editing == nil, selection.count <= 1, selection != [cue] else { return }
        selection = [cue]
    }

    private func announce(_ message: LocalizedStringResource) {
        AccessibilityNotification.Announcement(String(localized: message)).post()
    }
}

/// App-wide choices, shared with Settings through UserDefaults.
enum Preferences {
    static let modelKey = "model", languageKey = "whisperLanguage", textSizeKey = "textSize", timesKey = "showsTimes", autocorrectKey = "autocorrect"

    static var autocorrects: Bool { UserDefaults.standard.bool(forKey: autocorrectKey) }

    static var model: SpeechModel {
        let saved = UserDefaults.standard.string(forKey: modelKey).flatMap(SpeechModel.init)
        return saved.flatMap { SpeechModel.available.contains($0) ? $0 : nil } ?? .standard
    }
    /// Nil means detect automatically.
    static var whisperLanguage: String? {
        UserDefaults.standard.string(forKey: languageKey).flatMap { $0.isEmpty ? nil : $0 }
    }
}
