#if os(iOS)
import SwiftUI
import UIKit

/// The iPhone counterpart of the Mac cue field: a standard text view where Return splits the line
/// and Delete at the start joins it to the one above.
struct CueTextField: UIViewRepresentable {
    let cue: Cue
    let editor: Editor
    let size: Double

    func makeCoordinator() -> Coordinator { Coordinator(cue: cue.id, editor: editor) }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.isScrollEnabled = false
        field.backgroundColor = .clear
        field.textContainerInset = .zero
        field.textContainer.lineFragmentPadding = 0
        field.accessibilityLabel = String(localized: "Cue Text")
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        field.deleteAtStart = { [weak coordinator = context.coordinator] in coordinator?.mergeUp() ?? false }
        field.didEnterWindow = { [weak coordinator = context.coordinator] in coordinator?.focusIfRequested($0) }
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        context.coordinator.cue = cue.id
        if field.font?.pointSize != CGFloat(size) { field.font = .systemFont(ofSize: size) }
        // Leave text alone while a keyboard is composing a character.
        if field.text != cue.text, field.markedTextRange == nil {
            let caret = min(field.selectedRange.location, (cue.text as NSString).length)
            field.text = cue.text
            field.selectedRange = NSRange(location: caret, length: 0)
        }
        if editor.focusRequest?.cue == cue.id { context.coordinator.focusIfRequested(field) }
        // Editing can also end from outside, for example when a swipe action runs.
        if field.isFirstResponder, editor.editing != cue.id {
            Task { if editor.editing != cue.id { field.resignFirstResponder() } }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView field: Field, context: Context) -> CGSize? {
        let width = proposal.width.map { $0.isFinite ? $0 : 680 } ?? 680
        guard width > 0 else { return nil }
        return CGSize(width: width, height: ceil(field.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height))
    }

    final class Field: UITextView {
        var deleteAtStart: (() -> Bool)?
        var didEnterWindow: ((Field) -> Void)?

        override func deleteBackward() {
            if selectedRange == NSRange(location: 0, length: 0), deleteAtStart?() == true { return }
            super.deleteBackward()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { didEnterWindow?(self) }
        }

        // The document keeps the one undo history. Without this, typing would be recorded twice.
        override var undoManager: UndoManager? { nil }
    }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var cue: Cue.ID
        let editor: Editor
        init(cue: Cue.ID, editor: Editor) { self.cue = cue; self.editor = editor }

        func focusIfRequested(_ field: Field) {
            Task {
                guard let request = editor.focusRequest, request.cue == cue, field.window != nil else { return }
                editor.focusRequest = nil
                field.becomeFirstResponder()
                field.selectedRange = NSRange(location: min(request.offset, (field.text as NSString).length), length: 0)
            }
        }

        func mergeUp() -> Bool {
            guard editor.canMergeWithPrevious else { return false }
            editor.mergeWithPrevious()
            return true
        }

        func textViewDidBeginEditing(_ view: UITextView) {
            editor.editing = cue
            editor.caret = view.selectedRange
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            if editor.editing == cue, editor.caret != view.selectedRange { editor.caret = view.selectedRange }
        }

        func textViewDidChange(_ view: UITextView) { editor.type(view.text, in: cue) }

        func textViewDidEndEditing(_ view: UITextView) {
            if editor.editing == cue { editor.editing = nil; editor.caret = nil }
        }

        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard text == "\n" else { return true }
            editor.caret = view.selectedRange
            editor.split()
            return false
        }
    }
}
#endif
