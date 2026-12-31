#if os(iOS)
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The photo library, with Files one tap away. Used everywhere the iPhone app asks for media.
struct MediaPicker: View {
    let choose: (URL) -> Void
    @State private var photo: PhotosPickerItem?
    @State private var showsFiles = false
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PhotosPicker("Videos", selection: $photo, matching: .videos)
                .photosPickerStyle(.inline)
                .photosPickerDisabledCapabilities(.selectionActions)
                .ignoresSafeArea(edges: .bottom)
                .disabled(photo != nil)
                .overlay {
                    if photo != nil { ProgressView("Getting Video…").padding(24).glassEffect(in: .rect(cornerRadius: 20)) }
                }
                .navigationTitle("Choose a Video")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                    ToolbarItem(placement: .primaryAction) { Button("Files", systemImage: "folder") { showsFiles = true }.disabled(photo != nil) }
                }
        }
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.audiovisualContent]) { result in
            if case .success(let url) = result { choose(url); dismiss() }
        }
        .task(id: photo) {
            guard let photo else { return }
            let movie = try? await photo.loadTransferable(type: PickedMovie.self)
            if Task.isCancelled {
                if let movie { try? FileManager.default.removeItem(at: movie.url.deletingLastPathComponent()) }
            } else if let movie {
                choose(await MediaStore.givingReadableName(movie.url))
                dismiss()
            } else {
                failed = true
                self.photo = nil
            }
        }
        .alert("The video couldn’t be opened.", isPresented: $failed) {} message: {
            Text("If it’s stored in iCloud, check your connection and try again.")
        }
    }
}

private struct PickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { PickedMovie(url: try MediaStore.adopt($0.file)) }
    }
}

/// Everything the Mac keeps in its menu bar that matters on a phone.
struct PhoneMenu: View {
    let editor: Editor
    @Binding var showsSettings: Bool
    @AppStorage(Preferences.timesKey) private var showsTimes = true
    @State private var isRenaming = false
    @State private var newName = ""

    var body: some View {
        Menu("More", systemImage: "ellipsis") {
            if editor.canExport {
                Menu("Share Transcript", systemImage: "square.and.arrow.up") {
                    ForEach(ExportFormat.allCases) { format in
                        ShareLink(item: SharedTranscript(document: editor.document.content, title: editor.document.title, format: format),
                                  preview: SharePreview("\(editor.document.title).\(format.fileExtension)")) { Text(format.name) }
                    }
                }
                ControlGroup {
                    Button("Undo", systemImage: "arrow.uturn.backward") { editor.undo?.undo() }.disabled(editor.undo?.canUndo != true)
                    Button("Redo", systemImage: "arrow.uturn.forward") { editor.undo?.redo() }.disabled(editor.undo?.canRedo != true)
                }
                Button("Autocorrect Transcript", systemImage: "text.badge.checkmark") { editor.autocorrect() }
                Toggle("Show Timestamps", systemImage: "clock", isOn: $showsTimes)
            }
            if editor.document.media != nil, !editor.mediaIsMissing, !editor.phase.isWorking {
                Menu("Transcribe Again With", systemImage: "arrow.clockwise") {
                    ForEach(SpeechModel.available) { model in Button(model.name) { editor.transcribe(with: model) } }
                }
            }
            Button("Rename", systemImage: "pencil") { newName = editor.document.title; isRenaming = true }
            Button("Settings", systemImage: "gear") { showsSettings = true }
        }
        // Attached here because an alert further out, around the whole transcript, never appeared.
        .alert("Rename Transcript", isPresented: $isRenaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { if let session = PhoneLibrary.shared.current { PhoneLibrary.shared.rename(session, to: newName) } }
        }
    }
}

/// Rendered only when a share actually happens.
struct SharedTranscript: Transferable {
    let document: TranscriptFile, title: String, format: ExportFormat

    private func write() throws -> SentTransferredFile {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: title.replacingOccurrences(of: "/", with: "-")).appendingPathExtension(format.fileExtension)
        try Data(format.render(document.transcript, title: title).utf8).write(to: file)
        return SentTransferredFile(file)
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: ExportFormat.plainText.contentType) { try $0.write() }.exportingCondition { $0.format == .plainText }
        FileRepresentation(exportedContentType: ExportFormat.markdown.contentType) { try $0.write() }.exportingCondition { $0.format == .markdown }
        FileRepresentation(exportedContentType: ExportFormat.srt.contentType) { try $0.write() }.exportingCondition { $0.format == .srt }
        FileRepresentation(exportedContentType: ExportFormat.vtt.contentType) { try $0.write() }.exportingCondition { $0.format == .vtt }
    }
}
#endif
