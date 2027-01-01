import AVFoundation
import FluidAudio
import Foundation
import SwiftUI
import Testing
@testable import TranscriptApp

private final class Anchor {}
private let speech = Bundle(for: Anchor.self).url(forResource: "speech", withExtension: "wav")!

@MainActor private func editor(_ texts: [String]) -> (Editor, UndoManager) {
    let document = TranscriptDocument(), undo = UndoManager()
    undo.groupsByEvent = false
    let cues = texts.enumerated().map { i, t in
        let words = t.split(separator: " ").enumerated().map { j, w in Word(text: " " + w, start: Double(i * 10 + j), end: Double(i * 10 + j) + 0.8) }
        return Cue(start: Double(i * 10), end: words.last!.end, text: t, words: words)
    }
    document.apply(Transcript(cues: cues), name: "Set Up", undo: nil)
    let editor = Editor(document: document)
    editor.undo = undo
    return (editor, undo)
}
@MainActor private func step(_ undo: UndoManager, _ body: () -> Void) { undo.beginUndoGrouping(); body(); undo.endUndoGrouping() }

@MainActor struct EditorTests {
    @Test func splitMergeUndoRedo() {
        let (e, undo) = editor(["one two three", "four"])
        let original = e.transcript, text = original.cues[0].text
        e.editing = original.cues[0].id
        e.caret = (text as NSString).range(of: "three")
        #expect(e.canSplit)
        step(undo) { e.split() }
        #expect(e.transcript.cues.map(\.text) == ["one two", "three", "four"])
        #expect(e.focusRequest == .init(cue: e.transcript.cues[1].id, offset: 0))
        e.editing = e.transcript.cues[1].id
        let split = e.transcript
        step(undo) { e.mergeWithPrevious() }
        #expect(e.transcript == original)
        undo.undo(); #expect(e.transcript == split)
        undo.undo(); #expect(e.transcript == original)
        undo.redo(); #expect(e.transcript == split)
        undo.redo(); #expect(e.transcript == original)
    }

    @Test func typingIsOneUndoStepAndKeepsTimes() {
        let (e, undo) = editor(["one two"])
        let cue = e.transcript.cues[0]
        e.editing = cue.id
        step(undo) { for t in ["one twx", "one tw", "one TWO"] { e.type(t, in: cue.id) } }
        e.endEditing()
        #expect(e.transcript.cues[0].text == "one TWO" && e.transcript.cues[0].start == cue.start && e.transcript.cues[0].end == cue.end)
        #expect(e.transcript.cues[0].recognizedText == "one two")
        undo.undo(); #expect(e.transcript.cues[0].text == "one two")
        undo.redo(); #expect(e.transcript.cues[0].text == "one TWO")
        e.selection = [cue.id]
        #expect(e.canRestore)
        step(undo) { e.restoreRecognizedText() }
        #expect(e.transcript.cues[0].text == "one two" && !e.canRestore)
    }

    @Test func findWrapsWithoutChangingText() {
        let (e, _) = editor(["Cat", "dog", "cats"])
        let before = e.transcript
        e.search = "cat"
        e.find(1); #expect(e.selection == [before.cues[0].id])
        e.find(1); #expect(e.selection == [before.cues[2].id])
        e.find(1); #expect(e.selection == [before.cues[0].id])
        e.find(-1); #expect(e.selection == [before.cues[2].id])
        #expect(e.transcript == before)
    }

    @Test func importShowsNameAndProgressImmediately() {
        let e = Editor(document: TranscriptDocument())
        e.importMedia(speech)
        // No awaiting: this is what the very next frame draws.
        #expect(e.document.media?.name == "speech.wav" && e.phase == .preparing)
        e.cancel()
    }

    @Test func badFileFailsWithARecoverableMessage() async throws {
        let bad = FileManager.default.temporaryDirectory.appending(path: "bad.mp4")
        try Data("not a video".utf8).write(to: bad)
        let e = Editor(document: TranscriptDocument())
        e.importMedia(bad)
        try await wait { !e.phase.isWorking }
        #expect(e.phase == .failed(MediaError.unreadable.localizedDescription))
        #expect(e.document.media?.name == "bad.mp4" && e.canImport)
    }

    @Test func savedFileRoundTrips() throws {
        let (e, _) = editor(["um, um 你好"])
        let data = try JSONEncoder().encode(e.document.content)
        #expect(try JSONDecoder().decode(TranscriptFile.self, from: data).transcript == e.transcript)
    }
}

@MainActor private func wait(_ seconds: Double = 60, until done: () -> Bool) async throws {
    let end = Date.now + seconds
    while !done() { try #require(Date.now < end, "Timed out"); try await Task.sleep(for: .milliseconds(20)) }
}

struct MediaTests {
    @Test func onlyMadeUpNamesAreReplaced() {
        for name in ["export_1798748098526", "18", "1000012345", "3DE0D781-19CB-4FB1-A122-493584443D7D", "export"] { #expect(MediaStore.isGenerated(name)) }
        for name in ["IMG_0412", "Grandma’s bread", "Export plan 2027", "Video 3", "2027-01-01 Interview"] { #expect(!MediaStore.isGenerated(name)) }
    }

    @Test func untrustedPathsStayInsideTheirFolder() {
        let folder = URL(filePath: "/a/b")
        #expect(folder.appending(safePath: "c/d.mp4")?.path == "/a/b/c/d.mp4")
        for bad in ["", "../x", "c/../../x", "/etc/hosts", "c//d", "./c"] { #expect(folder.appending(safePath: bad) == nil) }
    }

    @Test func extractsAudioAndWaveform() async throws {
        let info = try await MediaReader.inspect(speech)
        #expect(abs(info.duration - 17.38) < 0.05 && !info.hasVideo)
        let out = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
        let peaks = try await MediaReader.extractAudio(from: speech, to: out, duration: info.duration) { _ in }
        let file = try AVAudioFile(forReading: out)
        #expect(file.fileFormat.sampleRate == 16000 && file.fileFormat.channelCount == 1)
        #expect(abs(Double(file.length) / 16000 - info.duration) < 0.05)
        #expect((1000...1201).contains(peaks.count) && peaks.max() == 1)
    }
}

@Test func tokensBecomeWords() {
    let tokens = [(" Ye", 0.0), ("ah", 0.2), (".", 0.4), (" W", 0.9), ("ell", 1.0)].map {
        TokenTiming(token: $0.0, tokenId: 0, startTime: $0.1, endTime: $0.1 + 0.1, confidence: 1)
    }
    #expect(ParakeetEngine.words(from: tokens).map(\.text) == [" Yeah.", " Well"])
}

/// Runs the real models. Skipped for any model that isn't downloaded into the app.
@Suite(.serialized) @MainActor struct EndToEndTests {
    @Test(arguments: SpeechModel.allCases.filter { FileManager.default.fileExists(atPath: ModelLibrary.folder(for: $0).path) })
    func transcribesForReal(_ model: SpeechModel) async throws {
        UserDefaults.standard.set(model.rawValue, forKey: Preferences.modelKey)
        defer { UserDefaults.standard.removeObject(forKey: Preferences.modelKey) }
        let e = Editor(document: TranscriptDocument())
        let start = Date.now
        e.importMedia(speech)
        try await wait(400) { !e.phase.isWorking }
        try #require(e.phase == .idle, "\(e.phase)")
        print("E2E \(model.name): \(String(format: "%.1f", Date.now.timeIntervalSince(start)))s")
        for c in e.transcript.cues { print("E2E   \(Timecode.short(c.start))-\(Timecode.short(c.end))  \(c.text)") }
        #expect(e.transcript.cues.count >= 2)
        #expect(e.transcript.cues.allSatisfy { $0.end >= $0.start && $0.end < 18 })
        let text = e.transcript.cues.map(\.text).joined(separator: " ").lowercased()
        #expect(text.contains("bricks") && text.contains("food"))
    }

    /// What happens after a crash: the slower route must work, and the next run must go back to normal.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: ModelLibrary.folder(for: .whisper).path)))
    func whisperRecoversAfterAnUnfinishedRun() async throws {
        UserDefaults.standard.set(true, forKey: WhisperEngine.unfinishedKey)
        defer { UserDefaults.standard.removeObject(forKey: WhisperEngine.unfinishedKey) }
        let engine = try await WhisperEngine(folder: ModelLibrary.folder(for: .whisper))
        let words = try await engine.transcribe(speech, language: "en") { _ in }
        #expect(words.map(\.text).joined().lowercased().contains("bricks"))
        #expect(!UserDefaults.standard.bool(forKey: WhisperEngine.unfinishedKey))
    }
}
