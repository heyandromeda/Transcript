import AppKit
import SwiftUI
import Testing
@testable import TranscriptApp

/// Drives the real cue list with real mouse and key events in a real window.
@Suite(.serialized) @MainActor struct InteractionTests {
    @MainActor final class Bench {
        let editor: Editor, window: NSWindow
        var undo: UndoManager { window.undoManager! }
        var texts: [String] { editor.transcript.cues.map(\.text) }

        init(_ texts: [String]) async throws {
            let document = TranscriptDocument()
            document.apply(Transcript(cues: texts.enumerated().map { i, t in
                let words = t.split(separator: " ").enumerated().map { j, w in Word(text: " " + w, start: Double(i * 10 + j), end: Double(i * 10 + j) + 0.8) }
                return Cue(start: Double(i * 10), end: words.last!.end, text: t, words: words)
            }), name: "Set Up", undo: nil)
            editor = Editor(document: document)
            window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 700, height: 500), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: Host(editor: editor))
            window.makeKeyAndOrderFront(nil)
            try await settle()
        }

        struct Host: View {
            let editor: Editor
            @Environment(\.undoManager) var undo
            var body: some View { CueList(editor: editor).onChange(of: undo, initial: true) { editor.undo = undo } }
        }

        func settle() async throws { try await Task.sleep(for: .milliseconds(250)) }

        func fields() -> [NSTextField] {
            func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
            return all(window.contentView!).compactMap { $0 as? NSTextField }.filter(\.isEditable)
                .sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
        }

        func click(_ row: Int, x: CGFloat) async throws {
            let field = fields()[row], p = field.convert(NSPoint(x: x, y: field.bounds.midY), to: nil)
            func event(_ t: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            NSApp.postEvent(event(.leftMouseUp), atStart: false)
            window.sendEvent(event(.leftMouseDown))
            try await settle()
        }

        func key(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) async throws {
            // Posted to the app's queue, not sent straight to the window, so the event loop treats each
            // key as its own undo step exactly as it does for a real keyboard.
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                NSApp.postEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!, atStart: false)
            }
            try await settle()
        }
        func returnKey() async throws { try await key("\r", 36) }
        func delete() async throws { try await key("\u{7F}", 51) }

        var fieldEditor: NSTextView? { window.firstResponder as? NSTextView }
        func caret(_ i: Int) async throws { fieldEditor?.setSelectedRange(NSRange(location: i, length: 0)); try await settle() }
        func close() { window.close() }
    }

    @Test func oneClickPlacesTheCursor() async throws {
        let b = try await Bench(["one two three", "four five"]); defer { b.close() }
        try await b.click(0, x: 30)
        #expect(b.fieldEditor != nil, "First click should start editing")
        #expect(b.editor.editing == b.editor.transcript.cues[0].id)
    }

    @Test func returnSplitsAndDeleteMergesBack() async throws {
        let b = try await Bench(["one two three", "four five"]); defer { b.close() }
        b.editor.beginEditing(b.editor.transcript.cues[0].id)
        try await b.settle()
        try #require(b.fieldEditor != nil)
        try await b.caret(8)
        try await b.returnKey()
        #expect(b.texts == ["one two", "three", "four five"])
        #expect(b.fieldEditor?.string == "three" && b.fieldEditor?.selectedRange() == NSRange(location: 0, length: 0))
        try await b.delete()
        #expect(b.texts == ["one two three", "four five"])
        #expect(b.fieldEditor?.string == "one two three" && b.fieldEditor?.selectedRange().location == 8)
    }

    @Test func takingFocusNeverSelectsTheWholeCue() async throws {
        let b = try await Bench(["one two", "three"]); defer { b.close() }
        b.window.makeFirstResponder(b.fields()[0])
        try await b.settle()
        #expect(b.fieldEditor?.selectedRange() == NSRange(location: 7, length: 0))
    }

    @Test func deleteInsideTextOnlyErasesACharacter() async throws {
        let b = try await Bench(["one", "two"]); defer { b.close() }
        b.editor.beginEditing(b.editor.transcript.cues[1].id)
        try await b.settle()
        try await b.caret(3)
        try await b.delete()
        #expect(b.texts == ["one", "tw"])
    }

    @Test func undoAcrossTypingSplitAndMerge() async throws {
        let b = try await Bench(["one two three", "four five"]); defer { b.close() }
        b.editor.beginEditing(b.editor.transcript.cues[0].id)
        try await b.settle()
        try await b.caret(3)
        for c in ["X", "Y"] { try await b.key(c.lowercased(), 7) }
        #expect(b.texts[0] == "onexy two three")
        try await b.caret(10)
        try await b.returnKey()
        #expect(b.texts == ["onexy two", "three", "four five"])
        // Under the test runner macOS keeps every key in one undo group, so this checks the ends of the
        // history. Separate steps are covered by EditorTests and were confirmed in the running app.
        while b.undo.canUndo { b.undo.undo(); try await b.settle() }
        #expect(b.texts == ["one two three", "four five"])
        while b.undo.canRedo { b.undo.redo(); try await b.settle() }
        #expect(b.texts == ["onexy two", "three", "four five"])
    }

    @Test func undoWhileStillTyping() async throws {
        let b = try await Bench(["one two"]); defer { b.close() }
        b.editor.beginEditing(b.editor.transcript.cues[0].id)
        try await b.settle()
        try await b.caret(7)
        try await b.key("z", 6)
        #expect(b.texts == ["one twoz"])
        b.undo.undo(); try await b.settle()
        #expect(b.texts == ["one two"])
        #expect(b.fieldEditor?.string == "one two")
    }

    @Test func highlightFollowsPlaybackWithoutDisturbingEdits() async throws {
        let b = try await Bench(["one", "two", "three"]); defer { b.close() }
        let ids = b.editor.transcript.cues.map(\.id)
        b.editor.follow(ids[1]); #expect(b.editor.selection == [ids[1]])
        b.editor.selection = [ids[0], ids[1]]
        b.editor.follow(ids[2]); #expect(b.editor.selection == [ids[0], ids[1]], "Keeps a multiple selection")
        b.editor.beginEditing(ids[0])
        try await b.settle()
        b.editor.follow(ids[2]); #expect(b.editor.selection == [ids[0]] && b.editor.editing == ids[0])
    }

    @Test func arrowsMoveBetweenCuesAndEscapeStops() async throws {
        let b = try await Bench(["one", "two"]); defer { b.close() }
        b.editor.beginEditing(b.editor.transcript.cues[0].id)
        try await b.settle()
        try await b.key("\u{F701}", 125, [.numericPad, .function])
        #expect(b.editor.editing == b.editor.transcript.cues[1].id && b.fieldEditor?.selectedRange().location == 0)
        try await b.key("\u{F700}", 126, [.numericPad, .function])
        #expect(b.editor.editing == b.editor.transcript.cues[0].id)
        try await b.key("\u{1B}", 53)
        #expect(b.editor.editing == nil && b.texts == ["one", "two"])
    }
}
