import SwiftUI

struct CueList: View {
    @Bindable var editor: Editor
    @AppStorage(Preferences.timesKey) private var showsTimes = true
    @AppStorage(Preferences.textSizeKey) private var textSize = 14.0
    @FocusState private var searchIsFocused: Bool
    #if os(iOS)
    /// Follows the text size chosen in iOS Settings.
    @ScaledMetric(relativeTo: .body) private var bodySize = 17.0
    #endif

    var body: some View {
        ScrollViewReader { scroll in
            #if os(macOS)
            List(selection: $editor.selection) {
                ForEach(editor.transcript.cues) { cue in
                    CueRow(cue: cue, editor: editor, showsTimes: showsTimes, textSize: textSize)
                        .listRowSeparator(.hidden)
                        .listRowBackground(CurrentLine(cue: cue.id, playback: editor.playback))
                }
            }
            .listStyle(.inset)
            .contextMenu(forSelectionType: Cue.ID.self) { ids in
                Button("Merge Cues") { editor.selection = ids; editor.mergeSelection() }.disabled(!editor.transcript.canMerge(ids))
                Button("Restore Recognized Text") { editor.selection = ids; editor.restoreRecognizedText() }
                    .disabled(!editor.transcript.cues.contains { ids.contains($0.id) && $0.isEdited })
                Divider()
                Button("Delete", role: .destructive) { editor.selection = ids; editor.deleteSelection() }.disabled(ids.isEmpty)
            }
            .onKeyPress(.space) { editor.editing == nil ? { editor.playback.toggle(); return .handled }() : .ignored }
            .onKeyPress(.return) {
                guard editor.editing == nil, editor.selection.count == 1, let id = editor.selection.first else { return .ignored }
                editor.beginEditing(id)
                return .handled
            }
            .onDeleteCommand { editor.deleteSelection() }
            .copyable(editor.editing == nil && !editor.selection.isEmpty ? [editor.selectedText] : [])
            .modifier(ListReactions(editor: editor, scroll: scroll))
            #else
            List {
                ForEach(editor.transcript.cues) { cue in
                    CueRow(cue: cue, editor: editor, showsTimes: showsTimes, textSize: bodySize)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 16))
                        .listRowBackground(CurrentLine(cue: cue.id, playback: editor.playback))
                        .swipeActions(edge: .trailing) {
                            Button("Delete", systemImage: "trash", role: .destructive) { editor.endEditing(); editor.selection = [cue.id]; editor.deleteSelection() }
                            if cue.id != editor.transcript.cues.first?.id {
                                Button("Merge Up", systemImage: "arrow.up.to.line") { editor.endEditing(); editor.selection = [cue.id]; editor.mergeWithPrevious() }.tint(.indigo)
                            }
                        }
                        .swipeActions(edge: .leading) {
                            if cue.isEdited {
                                Button("Restore", systemImage: "arrow.uturn.backward") { editor.selection = [cue.id]; editor.restoreRecognizedText() }.tint(.orange)
                            }
                        }
                }
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
            .modifier(ListReactions(editor: editor, scroll: scroll))
            #endif
        }
        .searchable(text: $editor.search, prompt: "Find in Transcript")
        .searchFocused($searchIsFocused)
        .onSubmit(of: .search) { editor.find(1) }
        .onChange(of: editor.wantsSearchFocus) { _, wants in
            if wants { searchIsFocused = true; editor.wantsSearchFocus = false }
        }
        .overlay(alignment: .top) { matchCount }
        .accessibilityLabel("Transcript")
    }

    @ViewBuilder private var matchCount: some View {
        if !editor.search.isEmpty {
            let count = editor.matches.count
            HStack {
                Text(count == 0 ? "No matches" : editor.findIndex.map { "\($0 + 1) of \(count)" } ?? "\(count) matching cues").monospacedDigit()
                Button("Previous", systemImage: "chevron.up") { editor.find(-1) }.disabled(count == 0)
                Button("Next", systemImage: "chevron.down") { editor.find(1) }.disabled(count == 0)
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).font(.callout)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .glassEffect()
            .padding(8)
        }
    }
}

/// Keeps playback, scrolling and selection in step. Shared by both platforms' lists.
private struct ListReactions: ViewModifier {
    let editor: Editor
    let scroll: ScrollViewProxy
    func body(content: Content) -> some View {
        content
            .onChange(of: editor.selection) { editor.seekToSelection() }
            .onChange(of: editor.transcript.cues.map(\.id), initial: true) { editor.playback.refresh() }
            .onChange(of: editor.scrollTarget) { _, id in
                if let id { scroll.scrollTo(id, anchor: .center); editor.scrollTarget = nil }
            }
            .onChange(of: editor.playback.currentCue) { _, id in
                guard let id, editor.playback.isPlaying else { return }
                editor.follow(id)
                if editor.editing == nil { scroll.scrollTo(id) }
            }
    }
}

/// Marks the line being spoken in the accent color, even while the list isn't focused.
private struct CurrentLine: View {
    let cue: Cue.ID
    let playback: Playback
    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(.tint.opacity(playback.currentCue == cue ? 0.28 : 0))
            .padding(.horizontal, 10)
    }
}

struct CueRow: View {
    let cue: Cue
    let editor: Editor
    let showsTimes: Bool
    let textSize: Double

    private var isCurrent: Bool { editor.playback.currentCue == cue.id }
    private var isEditing: Bool { editor.editing == cue.id }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "play.fill")
                .font(.system(size: 7)).foregroundStyle(.tint)
                .opacity(isCurrent ? 1 : 0)
                .accessibilityHidden(true)
            if showsTimes {
                #if os(macOS)
                time
                #else
                Button { editor.playback.play(from: cue.start) } label: { time }.buttonStyle(.plain).accessibilityHint("Plays from here")
                #endif
            }
            text.frame(maxWidth: 680, alignment: .leading)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .contain)
        .accessibilityValue(isCurrent ? "Playing" : "")
    }

    private var time: some View {
        Text((cue.startIsEstimated ? "~" : "") + Timecode.short(cue.start))
            .font(.system(size: max(textSize - 2, 10))).monospacedDigit()
            .foregroundStyle(.secondary)
            .frame(width: textSize * Platform.timeColumn, alignment: .trailing)
            .help(cue.startIsEstimated ? "This start time is an estimate" : "")
            .accessibilityLabel(cue.startIsEstimated ? "About \(Timecode.spoken(cue.start))" : Timecode.spoken(cue.start))
    }

    @ViewBuilder private var text: some View {
        if !isEditing, !editor.search.isEmpty, cue.text.localizedStandardContains(editor.search) {
            Text(highlighted).font(.system(size: textSize))
        } else {
            CueTextField(cue: cue, editor: editor, size: textSize)
        }
    }

    private var highlighted: AttributedString {
        var result = AttributedString(cue.text), from = cue.text.startIndex
        while let range = cue.text.range(of: editor.search, options: [.caseInsensitive, .diacriticInsensitive], range: from..<cue.text.endIndex) {
            if let r = Range(range, in: result) {
                result[r].backgroundColor = .yellow.opacity(0.45)
                result[r].underlineStyle = .single
            }
            from = range.upperBound
        }
        return result
    }
}
