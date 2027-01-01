import AVKit
import SwiftUI

struct WorkspaceView: View {
    @Bindable var editor: Editor
    let locate: () -> Void

    var body: some View {
        GeometryReader { outer in
            let isBook = outer.fold.map { $0.height > $0.width } ?? false
            GeometryReader { proxy in
                let fold = proxy.fold
                let shape = editor.playback.videoShape ?? 16 / 9
                let stackedHeight = min((proxy.size.width - 32) / shape + 16, proxy.size.height * (shape > 1 ? 0.42 : 0.36))
                let isWide = isBook || (fold == nil && proxy.size.width >= 720)
                // One layout that changes direction, so resizing never resets the list or an edit in progress.
                let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    if isBook || showsVideo(isWide: isWide) {
                        VStack(spacing: 0) {
                            if showsVideo(isWide: isWide) {
                                // The view takes the video's own shape, so there are never black bars to fill.
                                VideoSurface(player: editor.playback.player)
                                    .aspectRatio(shape, contentMode: .fit)
                                    .clipShape(.rect(cornerRadius: 12))
                                    .opacity(editor.playback.videoShape == nil ? 0 : 1)
                                    .padding(.horizontal, 16).padding(.vertical, 8)
                                    .accessibilityLabel("Video")
                            }
                            // Beside the fold, playback stays on the page with the video it controls.
                            if isBook { playbackBar }
                        }
                        .frame(width: isWide ? fold?.minX ?? proxy.size.width * 0.42 : nil, height: isWide ? nil : fold?.minY ?? stackedHeight)
                        .frame(maxHeight: isWide ? .infinity : nil)
                        // Nothing is placed in the fold itself.
                        .padding(isWide ? .trailing : .bottom, fold.map { isWide ? $0.width : $0.height } ?? 0)
                    }
                    transcriptArea.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .safeAreaBar(edge: .bottom) { if !isBook { playbackBar } }
        }
    }

    private func showsVideo(isWide: Bool) -> Bool {
        editor.document.media?.hasVideo == true && editor.playback.isLoaded && (isWide || !hidesVideoWhileTyping)
    }

    @ViewBuilder private var playbackBar: some View {
        if editor.mediaIsMissing { missingMedia } else if editor.document.media?.peaks.isEmpty == false { TransportBar(editor: editor) }
    }

    /// The keyboard and a video leave a phone no room for the text being edited.
    private var hidesVideoWhileTyping: Bool {
        #if os(iOS)
        editor.editing != nil
        #else
        false
        #endif
    }

    @ViewBuilder private var transcriptArea: some View {
        if editor.phase == .idle, !editor.transcript.cues.isEmpty { CueList(editor: editor) } else { StatusView(editor: editor) }
    }

    private var missingMedia: some View {
        HStack {
            Label("“\(editor.document.media?.name ?? "")” can’t be found. You can still edit and export.", systemImage: "questionmark.folder")
                .lineLimit(2)
            Spacer()
            Button("Locate…", action: locate)
        }
        .padding()
    }
}

#if os(macOS)
/// AppKit is used here because SwiftUI's VideoPlayer always adds its own controls,
/// which would duplicate the transport bar.
struct VideoSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspectFill
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) { if view.player !== player { view.player = player } }
}
#else
/// A bare video layer, for the same reason as on the Mac: VideoPlayer would duplicate the transport bar.
struct VideoSurface: UIViewRepresentable {
    let player: AVPlayer

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.playerLayer.videoGravity = .resizeAspectFill
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: Surface, context: Context) { if view.playerLayer.player !== player { view.playerLayer.player = player } }
}
#endif

/// Everything between choosing a file and having a transcript.
struct StatusView: View {
    let editor: Editor
    private var library: ModelLibrary { .shared }

    var body: some View {
        if editor.preview.isEmpty {
            status.frame(maxWidth: 380).padding().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(editor.preview) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(Timecode.short(line.start)).font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
                            Text(line.text)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.tint.opacity(line == editor.preview.last ? 0.28 : 0), in: .rect(cornerRadius: 6))
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
            .safeAreaBar(edge: .top) { status.padding() }
        }
    }

    @ViewBuilder private var status: some View {
        VStack(spacing: 12) {
            if !isCompact { Text(editor.document.media?.name ?? "").font(.headline).lineLimit(2).truncationMode(.middle) }
            switch editor.phase {
            case .idle:
                Button("Transcribe") { editor.transcribe() }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
            case .preparing: working("Preparing…")
            case .waiting: working("Waiting for another transcription…")
            case .loading(let model):
                working("Loading \(model.name)…")
                Text("The first time can take a few minutes while your \(Platform.deviceName) prepares the model.").font(.callout).foregroundStyle(.secondary)
            case .transcribing(let fraction): working("Transcribing…", fraction)
            case .needsModel(let model):
                Text("\(model.name) needs to be downloaded once. After that, everything works offline.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Download (\(model.approximateSize.formatted(.byteCount(style: .file))))") { editor.downloadModelAndContinue(model) }
                    .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
            case .downloading(let model):
                if case .downloading(let fraction) = library.status[model] { working("Downloading \(model.name)…", fraction) } else { working("Downloading \(model.name)…") }
            case .noSpeech:
                Text("No speech found.").foregroundStyle(.secondary)
                retry
            case .failed(let message):
                Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center)
                retry
            }
        }
    }

    private var retry: some View {
        HStack {
            Button("Choose Another File…") { editor.isImporting = true }
            Button("Try Again") { editor.transcribe() }.keyboardShortcut(.defaultAction)
        }
    }

    /// The percentage appears only when the real progress is known.
    @ViewBuilder private func working(_ title: LocalizedStringKey, _ fraction: Double? = nil) -> some View {
        let label = VStack(alignment: isCompact ? .leading : .center, spacing: 2) {
            Text(title).multilineTextAlignment(isCompact ? .leading : .center)
            if let fraction { Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit().foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
        let cancel = Button("Cancel", role: .cancel) { editor.cancel() }.keyboardShortcut(.cancelAction)
        if isCompact {
            HStack(spacing: 14) { QuoteLoader(size: 34); label; Spacer(); cancel }
        } else {
            QuoteLoader().padding(.bottom, 4)
            label
            cancel
        }
    }

    /// Once words start to appear, the status makes room for them.
    private var isCompact: Bool { !editor.preview.isEmpty }
}
