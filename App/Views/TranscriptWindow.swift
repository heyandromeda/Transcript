import SwiftUI
import UniformTypeIdentifiers

struct TranscriptWindow: View {
    let document: TranscriptDocument
    @State private var editor: Editor
    @State private var isLocating = false
    @State private var exportError: String?
    #if os(iOS)
    @State private var showsSettings = false
    #endif
    @Environment(\.undoManager) private var undoManager

    init(document: TranscriptDocument, editor: Editor? = nil) {
        self.document = document
        _editor = State(wrappedValue: editor ?? Editor(document: document))
    }

    var body: some View {
        content
            #if os(macOS)
            .frame(minWidth: 460, minHeight: 360)
            .background { DocumentName(name: document.media.map { ($0.name as NSString).deletingPathExtension }) }
            #else
            .toolbarTitleDisplayMode(.inline)
            .sheet(isPresented: $showsSettings) { NavigationStack { SettingsView() } }
            #endif
            .toolbar { toolbar }
            .focusedSceneValue(\.editor, editor)
            #if os(macOS)
            .fileImporter(isPresented: $editor.isImporting, allowedContentTypes: [.audiovisualContent]) { result in
                if case .success(let url) = result { editor.importMedia(url) }
            }
            .fileDialogMessage("Choose a video or audio file to transcribe.")
            .fileDialogConfirmationLabel("Import")
            #else
            .sheet(isPresented: $editor.isImporting) { MediaPicker { editor.importMedia($0) } }
            #endif
            .dropDestination(for: URL.self, isEnabled: editor.canImport) { urls, _ in
                if let url = urls.first { editor.importMedia(url) }
            }
            .background { exporter }
            .background { locator }
            .alert("The transcript couldn’t be exported.", isPresented: .init(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {} message: { Text(exportError ?? "") }
            #if os(macOS)
            .onChange(of: undoManager, initial: true) { editor.undo = undoManager }
            #endif
            .onChange(of: document.media, initial: true) { editor.restoreMedia() }
    }

    @ViewBuilder private var content: some View {
        if document.media == nil {
            ImportView(editor: editor)
        } else {
            WorkspaceView(editor: editor, locate: { isLocating = true })
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        #if os(macOS)
        if document.media != nil {
            ToolbarItem(placement: .primaryAction) { exportMenu }
        }
        #else
        ToolbarItem(placement: .primaryAction) {
            PhoneMenu(editor: editor, showsSettings: $showsSettings)
        }
        #endif
    }

    private var exportMenu: some View {
            Menu("Export", systemImage: "square.and.arrow.up") {
                ForEach(ExportFormat.allCases) { format in
                    Button { editor.exportFormat = format } label: { Text(format.name) }
                }
            }
            .menuIndicator(.hidden)
            .help("Export the transcript")
            .disabled(!editor.canExport)
    }

    // Separate backgrounds: SwiftUI honours one file dialog per view.
    private var exporter: some View {
        let format = editor.exportFormat
        return Color.clear.fileExporter(
            isPresented: .init(get: { editor.exportFormat != nil }, set: { if !$0 { editor.exportFormat = nil } }),
            document: format.map { ExportDocument($0.render(document.transcript, title: document.title)) },
            contentType: format?.contentType,
            defaultFilename: document.title
        ) { result in
            if case .failure(let error) = result { exportError = error.localizedDescription }
        }
    }

    private var locator: some View {
        Color.clear.fileImporter(isPresented: $isLocating, allowedContentTypes: [.audiovisualContent]) { result in
            if case .success(let url) = result { editor.locateMedia(url) }
        }
    }
}

#if os(macOS)
/// Names a new, unsaved transcript after its media file, in the title bar and the save dialog.
/// SwiftUI has no way to set an unsaved document's name, so this asks its NSDocument.
private struct DocumentName: NSViewRepresentable {
    let name: String?

    final class Finder: NSView {
        var name: String? { didSet { apply() } }
        override func viewDidMoveToWindow() { apply() }
        func apply() {
            // The document is attached to its window just after the content appears.
            Task { [weak self] in
                guard let name = self?.name, let window = self?.window,
                      let document = NSDocumentController.shared.document(for: window), document.fileURL == nil || document.isDraft,
                      document.displayName != name else { return }
                document.displayName = name
                window.windowController?.synchronizeWindowTitleWithDocumentName()
            }
        }
    }

    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) { if view.name != name { view.name = name } }
}
#endif

struct ImportView: View {
    let editor: Editor
    @AppStorage(Preferences.modelKey) private var model = SpeechModel.standard

    var body: some View {
        ContentUnavailableView {
            #if os(macOS)
            Label("Drop a Video or Audio File", systemImage: "waveform")
            #else
            Label("Choose a Video or Audio File", systemImage: "waveform")
            #endif
        } actions: {
            VStack(spacing: 28) {
                Button("Import Media…") { editor.isImporting = true }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                ModelPicker(model: $model)
            }
        }
    }
}

/// Choosing a model here also changes the default in Settings.
struct ModelPicker: View {
    @Binding var model: SpeechModel
    @AppStorage(Preferences.languageKey) private var language = ""

    var body: some View {
        VStack(spacing: 8) {
            Picker("Model", selection: $model) {
                ForEach(SpeechModel.available) { Text($0.name).tag($0) }
            }
            .fixedSize()
            Text(model.summary).font(.callout).foregroundStyle(.secondary)
            if model == .whisper { LanguagePicker(language: $language).fixedSize() }
        }
    }
}

struct LanguagePicker: View {
    @Binding var language: String
    static let codes = ["ar", "bg", "bn", "ca", "cs", "da", "de", "el", "en", "es", "et", "fa", "fi", "fr", "he", "hi", "hr", "hu", "id", "it", "ja", "ko", "lt", "lv", "ms", "nl", "no", "pl", "pt", "ro", "ru", "sk", "sl", "sr", "sv", "sw", "ta", "te", "th", "tl", "tr", "uk", "ur", "vi", "zh"]

    var body: some View {
        Picker("Spoken Language", selection: $language) {
            Text("Detect Automatically").tag("")
            Divider()
            ForEach(Self.codes.map { ($0, Locale.current.localizedString(forLanguageCode: $0) ?? $0) }.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }, id: \.0) {
                Text($0.1).tag($0.0)
            }
        }
    }
}
