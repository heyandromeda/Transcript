import AVFoundation
import Foundation

enum MediaError: LocalizedError {
    case unreadable, noAudio, protected

    var errorDescription: String? {
        switch self {
        case .unreadable: String(localized: "This file can’t be opened. It may be damaged or in a format this device doesn’t support.")
        case .noAudio: String(localized: "This file doesn’t have any audio to transcribe.")
        case .protected: String(localized: "This file is copy-protected, so its audio can’t be read.")
        }
    }
}

struct MediaInfo: Codable, Hashable, Sendable {
    var name: String
    var duration: Double
    var hasVideo: Bool
    var bookmark: Data?
    /// Location inside the app's own media folder, for videos copied from Photos.
    var stored: String?
    /// Loudness from 0 to 1 at even intervals, for drawing the waveform.
    var peaks: [Float] = []
}

/// Prepares audio for the models: 16 kHz, one channel. All work happens off the main actor.
enum MediaReader {
    @concurrent static func inspect(_ url: URL) async throws -> (duration: Double, hasVideo: Bool) {
        let asset = AVURLAsset(url: url)
        do {
            let (duration, tracks, protected) = try await asset.load(.duration, .tracks, .hasProtectedContent)
            if protected { throw MediaError.protected }
            guard tracks.contains(where: { $0.mediaType == .audio }) else { throw MediaError.noAudio }
            return (max(duration.seconds, 0), tracks.contains { $0.mediaType == .video })
        } catch let error as MediaError { throw error } catch is CancellationError { throw CancellationError() } catch { throw MediaError.unreadable }
    }

    /// Writes the audio to a temporary file and measures its waveform in the same pass.
    @concurrent static func extractAudio(from url: URL, to output: URL, duration: Double, progress: @Sendable (Double) -> Void) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ]
        let reader = try AVAssetReader(asset: asset)
        let source = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: settings)
        guard reader.canAdd(source) else { throw MediaError.unreadable }
        let provider = reader.outputProvider(for: source)

        let file = try AVAudioFile(forWriting: output, settings: settings, commonFormat: .pcmFormatInt16, interleaved: true)
        defer { file.close() }
        do { try reader.start() } catch { throw MediaError.unreadable }
        defer { reader.cancelReading() }

        var peaks = PeakMeter(expectedSamples: Int(duration * 16000))
        var written: AVAudioFramePosition = 0
        while let sample = try await provider.next() {
            try Task.checkCancellation()
            let frames = sample.sampleCount
            guard frames > 0 else { continue }
            // Keep times aligned with the video if the audio starts late.
            let lead = AVAudioFrameCount(max(0, min(sample.presentationTimeStamp.seconds, duration)) * 16000)
            if written == 0, lead > 160, let silence = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: lead) {
                silence.frameLength = lead
                silence.int16ChannelData?[0].update(repeating: 0, count: Int(lead))
                try file.write(from: silence)
                written += AVAudioFramePosition(lead)
                peaks.add(UnsafeBufferPointer(start: silence.int16ChannelData?[0], count: Int(lead)))
            }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames)), let data = buffer.int16ChannelData?[0] else { throw MediaError.unreadable }
            buffer.frameLength = AVAudioFrameCount(frames)
            let copied = sample.withUnsafeSampleBuffer { raw in
                CMSampleBufferGetDataBuffer(raw).map { CMBlockBufferCopyDataBytes($0, atOffset: 0, dataLength: frames * 2, destination: data) == noErr } ?? false
            }
            guard copied else { throw MediaError.unreadable }
            try file.write(from: buffer)
            written += AVAudioFramePosition(frames)
            peaks.add(UnsafeBufferPointer(start: data, count: frames))
            if duration > 0 { progress(min(Double(written) / 16000 / duration, 1)) }
        }
        if reader.status == .failed { throw MediaError.unreadable }
        guard written > 0 else { throw MediaError.noAudio }
        return peaks.finish()
    }
}

struct PeakMeter {
    static let count = 1200
    private let bucket: Int
    private var values: [Float] = [], current: Int32 = 0, filled = 0

    init(expectedSamples: Int) { bucket = max(1, (expectedSamples + Self.count - 1) / Self.count) }

    mutating func add(_ samples: UnsafeBufferPointer<Int16>) {
        for s in samples {
            current = max(current, abs(Int32(s)))
            filled += 1
            if filled == bucket { close() }
        }
    }

    private mutating func close() {
        values.append(Float(current) / 32768)
        current = 0
        filled = 0
    }

    /// Quiet recordings are scaled up so their shape is still visible.
    mutating func finish() -> [Float] {
        if filled > 0 { close() }
        let top = values.max() ?? 0
        return top > 0.001 ? values.map { ($0 / top * 1000).rounded() / 1000 } : values.map { _ in 0 }
    }
}
