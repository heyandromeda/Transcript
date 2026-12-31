import SwiftUI

/// Playback and the cue map: one bar that shows where speech is, where cues break, and where you are.
struct TransportBar: View {
    let editor: Editor
    private var playback: Playback { editor.playback }

    var body: some View {
        HStack(spacing: 14) {
            Button(playback.isPlaying ? "Pause" : "Play", systemImage: playback.isPlaying ? "pause.fill" : "play.fill") { playback.toggle() }
                .labelStyle(.iconOnly).buttonStyle(.borderless).font(.title2)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 24)
                .help(playback.isPlaying ? "Pause" : "Play")
            CueMap(editor: editor).frame(height: 36)
            Text("\(Timecode.short(playback.time)) / \(Timecode.short(editor.document.media?.duration ?? 0))")
                .font(.callout).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                .accessibilityLabel("\(Timecode.spoken(playback.time)) of \(Timecode.spoken(editor.document.media?.duration ?? 0))")
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 16).padding(.bottom, 12)
        .disabled(!playback.isLoaded)
    }
}

struct CueMap: View {
    let editor: Editor
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let media = editor.document.media, duration = max(media?.duration ?? 0, 0.01)
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Waveform(peaks: media?.peaks ?? [], cues: editor.transcript.cues.map { $0.start / duration }, strong: contrast == .increased)
                    .equatable()
                Selection(editor: editor, duration: duration)
                Capsule().fill(.tint).frame(width: 2)
                    .offset(x: min(editor.playback.time / duration, 1) * proxy.size.width - 1)
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { editor.playback.seek(to: min(max($0.location.x / proxy.size.width, 0), 1) * duration) })
        }
        .accessibilityElement()
        .accessibilityLabel("Playback Position")
        .accessibilityValue(Timecode.spoken(editor.playback.time))
        .accessibilityAdjustableAction { editor.playback.skip($0 == .increment ? 5 : -5) }
    }

    private struct Selection: View {
        let editor: Editor
        let duration: Double
        var body: some View {
            Canvas { context, size in
                for cue in editor.transcript.cues where editor.selection.contains(cue.id) {
                    let rect = CGRect(x: cue.start / duration * size.width, y: 0, width: max((cue.end - cue.start) / duration * size.width, 2), height: size.height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .style(.tint.opacity(0.22)))
                }
            }
        }
    }

    /// Redrawn only when the audio or cue breaks change, not while playing.
    private struct Waveform: View, Equatable {
        let peaks: [Float]
        let cues: [Double]
        let strong: Bool

        var body: some View {
            Canvas { context, size in
                let step = 3.0, count = Int(size.width / step)
                guard count > 0, !peaks.isEmpty else { return }
                var bars = Path()
                for i in 0..<count {
                    let from = i * peaks.count / count, to = max(from + 1, (i + 1) * peaks.count / count)
                    let height = max(2, CGFloat(peaks[from..<min(to, peaks.count)].max() ?? 0) * (size.height - 8))
                    bars.addRoundedRect(in: CGRect(x: Double(i) * step, y: (size.height - 8 - height) / 2, width: 2, height: height), cornerSize: CGSize(width: 1, height: 1))
                }
                context.fill(bars, with: .style(strong ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)))
                // Skip cue marks when they'd merge into a solid line.
                guard Double(cues.count) * 4 < size.width else { return }
                var marks = Path()
                for x in cues { marks.addRect(CGRect(x: x * size.width, y: size.height - 4, width: 1, height: 4)) }
                context.fill(marks, with: .style(.primary))
            }
        }
    }
}
