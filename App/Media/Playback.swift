import AVFoundation
import Observation

@MainActor @Observable
final class Playback {
    @ObservationIgnored let player = AVPlayer()
    private(set) var isLoaded = false
    private(set) var isPlaying = false
    private(set) var time = 0.0
    /// Width divided by height, once the video has reported it.
    private(set) var videoShape: Double?
    /// Changes only when playback crosses into another cue, so rows don't redraw on every tick.
    private(set) var currentCue: Cue.ID?

    @ObservationIgnored var cueLookup: (Double) -> Cue.ID? = { _ in nil }
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var statusObserver: NSKeyValueObservation?
    @ObservationIgnored private var sizeObserver: NSKeyValueObservation?

    init() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        statusObserver = player.observe(\.timeControlStatus) { [weak self] player, _ in
            let playing = player.timeControlStatus != .paused
            Task { @MainActor in self?.isPlaying = playing }
        }
    }

    isolated deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        player.pause()
    }

    func load(_ url: URL) {
        #if os(iOS)
        // Play even when the ring switch is on silent.
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        #endif
        let item = AVPlayerItem(url: url)
        videoShape = nil
        sizeObserver = item.observe(\.presentationSize, options: [.initial, .new]) { [weak self] item, _ in
            let size = item.presentationSize
            guard size.width > 0, size.height > 0 else { return }
            Task { @MainActor in if self?.player.currentItem === item { self?.videoShape = size.width / size.height } }
        }
        player.replaceCurrentItem(with: item)
        isLoaded = true
        tick(0)
    }

    func toggle() {
        guard isLoaded else { return }
        if isPlaying { player.pause(); return }
        if let end = player.currentItem?.duration.seconds, end.isFinite, time >= end - 0.05 { seek(to: 0) }
        player.play()
    }

    func play(from seconds: Double) {
        seek(to: seconds)
        if !isPlaying { player.play() }
    }

    func seek(to seconds: Double) {
        guard isLoaded else { return }
        let target = max(seconds, 0)
        tick(target)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func skip(_ seconds: Double) { seek(to: time + seconds) }

    /// Call after cues change, so the current line is right even while paused.
    func refresh() { tick(time) }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite else { return }
        if time != seconds { time = seconds }
        let cue = cueLookup(seconds)
        if cue != currentCue { currentCue = cue }
    }
}
