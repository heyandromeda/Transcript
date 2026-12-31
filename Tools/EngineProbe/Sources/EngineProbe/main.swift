// Measures how faithfully each engine keeps fillers and repeated words.
// Usage: EngineProbe <folder of .wav + .json reference pairs> [long.wav]
import AVFoundation
import FluidAudio
import Foundation
import Speech

struct Tally {
    var words = 0, edits = 0, fillers = 0, fillersKept = 0, repeats = 0, repeatsKept = 0, seconds = 0.0, compute = 0.0
}

let fillerWords: Set<String> = ["um", "uh", "er", "erm", "ah", "hmm", "mm"]

func tokens(_ text: String) -> [String] {
    text.lowercased().replacingOccurrences(of: "’", with: "'")
        .split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init)
}

/// Levenshtein alignment. Returns edit count and, for each reference word, the word it lined up with.
func align(_ ref: [String], _ hyp: [String]) -> (Int, [String?]) {
    var d = Array(repeating: Array(repeating: 0, count: hyp.count + 1), count: ref.count + 1)
    for i in 0...ref.count { d[i][0] = i }
    for j in 0...hyp.count { d[0][j] = j }
    if !ref.isEmpty && !hyp.isEmpty {
        for i in 1...ref.count {
            for j in 1...hyp.count {
                d[i][j] = min(d[i - 1][j - 1] + (ref[i - 1] == hyp[j - 1] ? 0 : 1), d[i - 1][j] + 1, d[i][j - 1] + 1)
            }
        }
    }
    var matched = [String?](repeating: nil, count: ref.count)
    var i = ref.count, j = hyp.count
    while i > 0 || j > 0 {
        if i > 0, j > 0, d[i][j] == d[i - 1][j - 1] + (ref[i - 1] == hyp[j - 1] ? 0 : 1) {
            matched[i - 1] = hyp[j - 1]; i -= 1; j -= 1
        } else if i > 0, d[i][j] == d[i - 1][j] + 1 { i -= 1 } else { j -= 1 }
    }
    return (d[ref.count][hyp.count], matched)
}

func score(_ ref: String, _ hyp: String, into t: inout Tally) {
    let r = tokens(ref), (edits, m) = align(r, tokens(hyp))
    t.words += r.count; t.edits += edits
    for i in r.indices {
        if fillerWords.contains(r[i]) {
            t.fillers += 1
            if let w = m[i], fillerWords.contains(w) { t.fillersKept += 1 }
        } else if i > 0, r[i] == r[i - 1] {
            t.repeats += 1
            if m[i] == r[i], m[i - 1] == r[i] { t.repeatsKept += 1 }
        }
    }
}

func apple(_ url: URL) async throws -> String {
    let module = SpeechTranscriber(locale: Locale(identifier: "en_US"), transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
    let analyzer = SpeechAnalyzer(modules: [module])
    let collect = Task { () -> String in
        var s = ""
        for try await r in module.results { s += String(r.text.characters) }
        return s
    }
    if let end = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: url)) {
        try await analyzer.finalizeAndFinish(through: end)
    } else { await analyzer.cancelAndFinishNow() }
    return try await collect.value
}

setvbuf(stdout, nil, _IOLBF, 0)
let folder = URL(filePath: CommandLine.arguments[1])
let clock = ContinuousClock()
var mark = clock.now
func load(_ version: AsrModelVersion, _ name: String) async throws -> AsrManager {
    let start = clock.now
    let manager = AsrManager(config: .default)
    try await manager.loadModels(try await AsrModels.downloadAndLoad(version: version))
    print("\(name) ready in", clock.now - start)
    return manager
}
func run(_ manager: AsrManager, _ url: URL) async throws -> ASRResult {
    var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
    return try await manager.transcribe(url, decoderState: &state)
}
let bark = try await load(.bark3, "Bark")
let ultra = try await load(.ultra, "Ultra")

let clips = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension == "wav" }.sorted { $0.path < $1.path }
var totals: [String: Tally] = [:]
for clip in clips {
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: clip.deletingPathExtension().appendingPathExtension("json"))) as! [String: Any]
    guard let ref = (json["text"] ?? json["transcript_a"]) as? String else { continue }
    let set = clip.lastPathComponent.hasPrefix("ami") ? "Meetings" : "Read-aloud"
    let file = try AVAudioFile(forReading: clip)
    let seconds = Double(file.length) / file.fileFormat.sampleRate
    print("\n\(clip.lastPathComponent)\n  REF   \(ref)")
    for (name, transcribe) in [("Bark", { try await run(bark, clip).text }), ("Ultra", { try await run(ultra, clip).text }), ("Apple", { try await apple(clip) })] as [(String, () async throws -> String)] {
        mark = clock.now
        do {
            let text = try await transcribe()
            let took = clock.now - mark
            print("  \(name.padding(toLength: 5, withPad: " ", startingAt: 0)) \(text)")
            var t = totals["\(set) \(name)"] ?? Tally()
            score(ref, text, into: &t)
            t.seconds += seconds; t.compute += Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18
            totals["\(set) \(name)"] = t
        } catch { print("  \(name) FAILED: \(error)") }
    }
}
print("\n=== TOTALS")
for (k, t) in totals.sorted(by: { $0.key < $1.key }) {
    print("\(k): fillers \(t.fillersKept)/\(t.fillers), repeats \(t.repeatsKept)/\(t.repeats), WER \(String(format: "%.1f", 100 * Double(t.edits) / Double(max(t.words, 1))))% of \(t.words) words, \(Int(t.seconds / t.compute))x real time")
}

if CommandLine.arguments.count > 2 {
    for (name, manager) in [("Bark", bark), ("Ultra", ultra)] {
        mark = clock.now
        let r = try await run(manager, URL(filePath: CommandLine.arguments[2]))
        print("\n=== LONG \(name): \(r.duration)s in \(clock.now - mark), \(r.tokenTimings?.count ?? 0) timed tokens\n\(r.text)")
    }
}
