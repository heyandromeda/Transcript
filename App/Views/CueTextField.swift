#if os(macOS)
import AppKit
import SwiftUI

/// The editable text of one cue.
///
/// AppKit is needed here: SwiftUI's TextField handles Return and Delete itself, so it can't split
/// at the insertion point or merge from the start of the text, and it doesn't take part in the
/// document's undo. This is the standard system text field with those keys given a meaning.
struct CueTextField: NSViewRepresentable {
    let cue: Cue
    let editor: Editor
    let size: Double

    func makeCoordinator() -> Coordinator { Coordinator(cue: cue.id, editor: editor) }

    func makeNSView(context: Context) -> Field {
        let field = Field(wrappingLabelWithString: "")
        field.isEditable = true
        field.isSelectable = true
        field.focusRingType = .none
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel(String(localized: "Cue Text"))
        field.delegate = context.coordinator
        field.didFocus = { [weak coordinator = context.coordinator] in coordinator?.began($0) }
        // A line created by a split isn't in the window yet when it's asked to take focus.
        field.didEnterWindow = { [weak coordinator = context.coordinator] in coordinator?.focusIfRequested($0) }
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.cue = cue.id
        if field.font?.pointSize != CGFloat(size) { field.font = .systemFont(ofSize: size) }
        if let text = field.currentEditor() {
            // Undo, merge and split change the text underneath an open edit.
            if text.string != cue.text {
                let caret = min(text.selectedRange.location, (cue.text as NSString).length)
                text.string = cue.text
                text.selectedRange = NSRange(location: caret, length: 0)
            }
        } else if field.stringValue != cue.text { field.stringValue = cue.text }

        if editor.focusRequest?.cue == cue.id { context.coordinator.focusIfRequested(field) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: Field, context: Context) -> CGSize? {
        let width = proposal.width.map { $0.isFinite ? $0 : 680 } ?? 680
        guard width > 0, let cell = field.cell else { return nil }
        return CGSize(width: width, height: ceil(cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height))
    }

    final class Field: NSTextField {
        var didFocus: ((NSTextField) -> Void)?
        var didEnterWindow: ((NSTextField) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { didEnterWindow?(self) }
        }
        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            if accepted { didFocus?(self) }
            return accepted
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var cue: Cue.ID
        let editor: Editor
        init(cue: Cue.ID, editor: Editor) { self.cue = cue; self.editor = editor }

        func focusIfRequested(_ field: NSTextField) {
            // Focus can't move while SwiftUI is still updating.
            Task { focus(field) }
        }

        private func focus(_ field: NSTextField) {
            guard let request = editor.focusRequest, request.cue == cue, let window = field.window else { return }
            editor.focusRequest = nil
            if field.currentEditor() == nil { window.makeFirstResponder(field) }
            field.currentEditor()?.selectedRange = NSRange(location: min(request.offset, (field.stringValue as NSString).length), length: 0)
            selectionChanged(field.currentEditor())
        }

        func began(_ field: NSTextField) {
            guard let text = field.currentEditor() as? NSTextView else { return }
            text.allowsUndo = false  // The document keeps the one undo history.
            text.drawsBackground = false
            // Taking focus normally selects everything, so one stray key would erase the cue.
            text.setSelectedRange(NSRange(location: (text.string as NSString).length, length: 0))
            editor.editing = cue
            NotificationCenter.default.removeObserver(self, name: NSTextView.didChangeSelectionNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(selectionDidChange), name: NSTextView.didChangeSelectionNotification, object: text)
            selectionChanged(text)
        }

        @objc private func selectionDidChange(_ note: Notification) { selectionChanged(note.object as? NSText) }

        private func selectionChanged(_ text: NSText?) {
            guard let text, editor.editing == cue, editor.caret != text.selectedRange else { return }
            editor.caret = text.selectedRange
        }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            editor.type(field.currentEditor()?.string ?? field.stringValue, in: cue)
        }

        func controlTextDidEndEditing(_ note: Notification) {
            NotificationCenter.default.removeObserver(self, name: NSTextView.didChangeSelectionNotification, object: nil)
            // Leaves any pending focus request alone: a merge closes this field on its way to another.
            if editor.editing == cue { editor.editing = nil; editor.caret = nil }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            let caret = textView.selectedRange()
            switch command {
            case #selector(NSResponder.insertNewline):
                editor.split()
                return true
            case #selector(NSResponder.deleteBackward):
                guard caret == NSRange(location: 0, length: 0), editor.canMergeWithPrevious else { return false }
                editor.mergeWithPrevious()
                return true
            case #selector(NSResponder.moveUp), #selector(NSResponder.moveLeft):
                guard caret == NSRange(location: 0, length: 0) else { return false }
                return editor.editNeighbor(-1)
            case #selector(NSResponder.moveDown), #selector(NSResponder.moveRight):
                guard caret == NSRange(location: (textView.string as NSString).length, length: 0) else { return false }
                return editor.editNeighbor(1)
            case #selector(NSResponder.cancelOperation):
                control.window?.makeFirstResponder(control.enclosingScrollView?.documentView)
                return true
            default: return false
            }
        }
    }
}
#endif
