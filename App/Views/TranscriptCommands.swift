import SwiftUI

extension FocusedValues {
    @Entry var editor: Editor?
}

struct TranscriptCommands: Commands {
    @FocusedValue(\.editor) private var editor
    @AppStorage(Preferences.timesKey) private var showsTimes = true
    @AppStorage(Preferences.textSizeKey) private var textSize = 14.0

    var body: some Commands {
        CommandGroup(replacing: .importExport) {
            Button("Import Media…") { editor?.isImporting = true }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(editor?.canImport != true)
            Menu("Export") {
                ForEach(ExportFormat.allCases) { format in
                    let button = Button { editor?.exportFormat = format } label: { Text(format.name) }
                    if format == .plainText { button.keyboardShortcut("e") } else { button }
                }
            }
            .disabled(editor?.canExport != true)
        }
        CommandGroup(after: .textEditing) {
            Button("Find…") { editor?.wantsSearchFocus = true }.keyboardShortcut("f").disabled(editor?.canExport != true)
            Button("Find Next") { editor?.find(1) }.keyboardShortcut("g").disabled(editor?.matches.isEmpty != false)
            Button("Find Previous") { editor?.find(-1) }.keyboardShortcut("g", modifiers: [.command, .shift]).disabled(editor?.matches.isEmpty != false)
        }
        CommandGroup(before: .toolbar) {
            Toggle("Show Timestamps", isOn: $showsTimes).keyboardShortcut("t", modifiers: [.command, .shift])
            Divider()
            Button("Make Text Bigger") { textSize = min(textSize + 1, 32) }.keyboardShortcut("+")
            Button("Make Text Smaller") { textSize = max(textSize - 1, 10) }.keyboardShortcut("-")
            Button("Actual Size") { textSize = 14 }.keyboardShortcut("0")
            Divider()
        }
        CommandMenu("Cue") {
            Button("Split at Insertion Point") { editor?.split() }
                .keyboardShortcut(.return).disabled(editor?.canSplit != true)
            Button("Merge Selected") { editor?.mergeSelection() }
                .keyboardShortcut("j").disabled(editor?.canMerge != true)
            Button("Merge with Previous") { editor?.mergeWithPrevious() }
                .keyboardShortcut("j", modifiers: [.command, .shift]).disabled(editor?.canMergeWithPrevious != true)
            Divider()
            Button("Restore Recognized Text") { editor?.restoreRecognizedText() }.disabled(editor?.canRestore != true)
            Button("Autocorrect Transcript") { editor?.autocorrect() }.disabled(editor?.canExport != true)
            Divider()
            Menu("Transcribe Again With") {
                ForEach(SpeechModel.available) { model in Button(model.name) { editor?.transcribe(with: model) } }
            }
            .disabled(editor == nil || editor?.document.media == nil || editor?.mediaIsMissing == true || editor?.phase.isWorking == true)
        }
        CommandMenu("Playback") {
            Button(editor?.playback.isPlaying == true ? "Pause" : "Play") { editor?.playback.toggle() }
                .keyboardShortcut(.space, modifiers: [.command, .shift])
            Button("Back 5 Seconds") { editor?.playback.skip(-5) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button("Forward 5 Seconds") { editor?.playback.skip(5) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
        }
    }
}
