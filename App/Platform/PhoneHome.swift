#if os(iOS)
import SwiftUI

/// One open transcript. It saves itself, and outlives its screen while a transcription is running.
@MainActor final class PhoneSession: Identifiable, Hashable {
    let document: TranscriptDocument
    let editor: Editor
    private(set) var url: URL
    private var saver: Task<Void, Never>?
    private var hasUnsavedChanges = false

    init(url: URL) throws {
        self.url = url
        document = TranscriptDocument(content: try JSONDecoder().decode(TranscriptFile.self, from: Data(contentsOf: url)), fileURL: url)
        editor = Editor(document: document)
        editor.undo = UndoManager()
        let changes = Observations { [document] in document.content }
        saver = Task { [weak self] in
            var isFirst = true
            for await _ in changes {
                if isFirst { isFirst = false; continue }
                self?.hasUnsavedChanges = true
                // Typing changes the text many times a second; one save covers them all.
                try? await Task.sleep(for: .milliseconds(400))
                self?.save()
            }
        }
    }

    deinit { saver?.cancel() }

    func save() {
        guard hasUnsavedChanges else { return }
        do {
            try PhoneLibrary.write(document.content, to: url)
            hasUnsavedChanges = false
        } catch { PhoneLibrary.shared.problem = error.localizedDescription }
    }

    func moved(to url: URL) {
        self.url = url
        document.fileURL = url
    }

    /// Stops everything without saving, for a transcript being deleted.
    func discard() {
        saver?.cancel()
        hasUnsavedChanges = false
        editor.cancel()
    }

    nonisolated static func == (a: PhoneSession, b: PhoneSession) -> Bool { a === b }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

/// The transcripts in the app's folder, which also appears in the Files app.
@MainActor @Observable final class PhoneLibrary {
    static let shared = PhoneLibrary()
    static let folder = URL.documentsDirectory

    struct Item: Identifiable, Hashable {
        var url: URL, date: Date
        var id: URL { url }
        var name: String { url.deletingPathExtension().lastPathComponent }
    }

    private(set) var items: [Item] = []
    var current: PhoneSession?
    var problem: String?
    @ObservationIgnored private var sessions: [PhoneSession] = []

    func refresh() {
        // A finished background transcription no longer needs its session.
        sessions.removeAll { session in
            guard session != current, !session.editor.phase.isWorking else { return false }
            session.save()
            return true
        }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Self.folder.path)) ?? []
        items = names.filter { $0.hasSuffix(".transcript") && !$0.hasPrefix(".") }.map { name in
            let url = Self.folder.appending(path: name)
            let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            return Item(url: url, date: date ?? .distantPast)
        }.sorted { $0.date > $1.date }
    }

    /// Makes a transcript named after the chosen media and opens it, which starts the transcription.
    func create(from media: URL) {
        attempt {
            let scoped = media.startAccessingSecurityScopedResource()
            defer { if scoped { media.stopAccessingSecurityScopedResource() } }
            var info = MediaInfo(name: media.lastPathComponent, duration: 0, hasVideo: false)
            info.stored = MediaStore.storedPath(media)
            info.bookmark = info.stored == nil ? MediaStore.bookmark(media) : nil
            let url = Self.unusedURL(media.deletingPathExtension().lastPathComponent)
            try Self.write(TranscriptFile(media: info), to: url)
            try open(url)
        }
    }

    func show(_ item: Item) { attempt { try open(item.url) } }

    /// A transcript opened from Files, Mail or AirDrop. Anything from outside is copied in.
    func receive(_ url: URL) {
        attempt {
            let own = Self.folder.appending(path: url.lastPathComponent)
            if own.resolvingSymlinksInPath() == url.resolvingSymlinksInPath() { return try open(own) }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let copy = Self.unusedURL(url.deletingPathExtension().lastPathComponent)
            try Self.write(try JSONDecoder().decode(TranscriptFile.self, from: Data(contentsOf: url)), to: copy)
            try open(copy)
        }
    }

    func close(_ session: PhoneSession) {
        session.editor.playback.player.pause()
        session.save()
        refresh()
    }

    func saveAll() { sessions.forEach { $0.save() } }

    func delete(_ item: Item) {
        attempt {
            sessions.filter { $0.url == item.url }.forEach { $0.discard() }
            sessions.removeAll { $0.url == item.url }
            let stored = (try? JSONDecoder().decode(TranscriptFile.self, from: Data(contentsOf: item.url)))?.media?.stored
            try FileManager.default.removeItem(at: item.url)
            // Its copied video goes too. The original stays in Photos.
            if let stored, let copy = MediaStore.folder.appending(safePath: stored) { try? FileManager.default.removeItem(at: copy) }
        }
        refresh()
    }

    func rename(_ session: PhoneSession, to name: String) {
        session.save()
        rename(Item(url: session.url, date: .now), to: name)
    }

    func rename(_ item: Item, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != item.name else { return }
        attempt {
            let url = Self.unusedURL(name)
            try FileManager.default.moveItem(at: item.url, to: url)
            sessions.filter { $0.url == item.url }.forEach { $0.moved(to: url) }
        }
        refresh()
    }

    private func open(_ url: URL) throws {
        let session = try sessions.first { $0.url == url } ?? PhoneSession(url: url)
        if !sessions.contains(session) { sessions.append(session) }
        current = session
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = error.localizedDescription }
    }

    static func write(_ file: TranscriptFile, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(file).write(to: url, options: .atomic)
    }

    private static func unusedURL(_ name: String) -> URL {
        // A slash would mean a folder, and a leading dot would hide the file.
        var base = name.replacingOccurrences(of: "/", with: "-")
        if base.hasPrefix(".") || base.isEmpty { base = "Transcript" + base }
        var url = folder.appending(path: base + ".transcript"), n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = folder.appending(path: "\(base) \(n).transcript"); n += 1 }
        return url
    }
}

/// The first screen on iPhone. It replaces the system's document screen, which in iOS 27 creates an
/// untitled document without ever calling the closure that should show a picker first.
struct PhoneHome: View {
    @Bindable private var library = PhoneLibrary.shared
    @State private var isChoosing = false
    @State private var chosen: URL?
    @State private var showsSettings = false
    @State private var deleting: PhoneLibrary.Item?
    @State private var renaming: PhoneLibrary.Item?
    @State private var newName = ""
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            List(library.items) { row($0) }
                .overlay {
                    if library.items.isEmpty {
                        ContentUnavailableView("No Transcripts", systemImage: "waveform", description: Text("Choose a video to turn its speech into text."))
                    }
                }
                .navigationTitle("Transcript")
                .toolbar { ToolbarItem(placement: .primaryAction) { Button("Settings", systemImage: "gear") { showsSettings = true } } }
                .safeAreaBar(edge: .bottom) {
                    Button { isChoosing = true } label: { Label("Choose a Video", systemImage: "plus").frame(maxWidth: .infinity) }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                        .frame(maxWidth: 420)
                        .padding(.horizontal, 24).padding(.vertical, 8)
                }
                .navigationDestination(item: $library.current) { session in
                    TranscriptWindow(document: session.document, editor: session.editor)
                        .navigationTitle(session.document.title)
                        .toolbar { ToolbarItem(placement: .primaryAction) { RenameTranscriptButton(name: session.document.title) { library.rename(session, to: $0) } } }
                        .onDisappear { library.close(session) }
                        .id(session.id)
                }
        }
        // Opened once the sheet is gone, so the new screen isn't pushed underneath it.
        .sheet(isPresented: $isChoosing, onDismiss: { if let chosen { library.create(from: chosen) }; chosen = nil }) { MediaPicker { chosen = $0 } }
        .sheet(isPresented: $showsSettings) { NavigationStack { SettingsView() } }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { item in
            Button("Delete", role: .destructive) { library.delete(item) }
        } message: { _ in Text("This can’t be undone. Your original video isn’t affected.") }
        .alert("Rename Transcript", isPresented: .init(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { item in
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { library.rename(item, to: newName) }
        }
        .alert("Something went wrong.", isPresented: .init(get: { library.problem != nil }, set: { if !$0 { library.problem = nil } })) {} message: { Text(library.problem ?? "") }
        .onOpenURL { library.receive($0) }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { library.refresh() } else { library.saveAll() }
        }
    }

    private func row(_ item: PhoneLibrary.Item) -> some View {
        HStack {
            Button { library.show(item) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).lineLimit(2)
                    Text(item.date, format: .dateTime.day().month().hour().minute()).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .tint(.primary)
            RenameTranscriptButton(name: item.name) { library.rename(item, to: $0) }
                .accessibilityLabel("Rename \(item.name)")
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
        }
        // Without this, tapping anywhere in the row would press both buttons.
        .buttonStyle(.borderless)
        .swipeActions {
            Button("Delete", systemImage: "trash") { deleting = item }.tint(.red)
            Button("Rename", systemImage: "pencil") { newName = item.name; renaming = item }
        }
        .contextMenu {
            Button("Rename", systemImage: "pencil") { newName = item.name; renaming = item }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = item }
        }
    }
}

/// Presents its own alert. One attached further out, around a whole transcript, never appeared.
private struct RenameTranscriptButton: View {
    let name: String
    let rename: (String) -> Void
    @State private var isRenaming = false
    @State private var newName = ""

    var body: some View {
        Button("Rename", systemImage: "pencil") { newName = name; isRenaming = true }
            .alert("Rename Transcript", isPresented: $isRenaming) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Rename") { rename(newName) }
            }
    }
}
#endif
