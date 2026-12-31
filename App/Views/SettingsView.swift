import SwiftUI

struct SettingsView: View {
    @AppStorage(Preferences.modelKey) private var model = SpeechModel.standard
    @AppStorage(Preferences.languageKey) private var language = ""
    @AppStorage(Preferences.autocorrectKey) private var autocorrects = false
    private var library: ModelLibrary { .shared }
    @State private var removing: SpeechModel?
    #if os(iOS)
    @Environment(\.dismiss) private var dismiss
    @State private var mediaSize: Int64 = 0
    #endif
    @State private var removeError: String?

    var body: some View {
        Form {
            Section {
                Picker("Transcribe With", selection: $model) {
                    ForEach(SpeechModel.available) { Text($0.name).tag($0) }
                }
                if model == .whisper { LanguagePicker(language: $language) }
            }
            Section {
                Toggle("Autocorrect", isOn: $autocorrects)
            } footer: {
                Text("Tidies new transcripts: removes “um” and accidental repeats, and fixes missing capitals. You can restore any line to exactly what was heard.")
            }
            Section {
                ForEach(SpeechModel.allCases.filter { SpeechModel.available.contains($0) || library.isInstalled($0) }) { row($0) }
            } header: { Text("Models") } footer: {
                Text("Models are downloaded once and run on this \(Platform.deviceName). Your media is never uploaded.")
            }
            #if os(iOS)
            if mediaSize > 0 {
                Section {
                    LabeledContent("Copied from Photos", value: mediaSize.formatted(.byteCount(style: .file)))
                    Button("Remove Copies", role: .destructive) { MediaStore.removeAll(); mediaSize = 0 }
                } footer: { Text("Your transcripts and your Photos library aren’t affected, but these transcripts won’t play their video.") }
            }
            #endif
        }
        #if os(macOS)
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        #else
        .navigationTitle("Settings")
        .onAppear { mediaSize = MediaStore.totalSize }
        .toolbarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", role: .close) { dismiss() } } }
        #endif
        .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: .init(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { model in
            Button("Remove", role: .destructive) {
                Task { do { try await library.remove(model) } catch { removeError = error.localizedDescription } }
            }
        } message: { _ in Text("You can download it again later. Your transcripts aren’t affected.") }
        .alert("The model couldn’t be removed.", isPresented: .init(get: { removeError != nil }, set: { if !$0 { removeError = nil } })) {} message: { Text(removeError ?? "") }
    }

    private func row(_ model: SpeechModel) -> some View {
        LabeledContent {
            switch library.status[model] ?? .missing {
            case .missing: Button("Download") { Task { try? await library.download(model) } }.accessibilityLabel("Download \(model.name)")
            case .downloading(let fraction):
                ProgressView(value: fraction).frame(width: 90).accessibilityLabel("Downloading \(model.name)")
                Button("Cancel") { library.cancelDownload(model) }
            case .installed: Button("Remove…") { removing = model }.accessibilityLabel("Remove \(model.name)")
            }
        } label: {
            Text(model.name)
            if SpeechModel.available.contains(model) { Text(model.summary) } else { Text("Too large for this \(Platform.deviceName)") }
            Text(library.failure[model] ?? model.approximateSize.formatted(.byteCount(style: .file)))
        }
    }
}
