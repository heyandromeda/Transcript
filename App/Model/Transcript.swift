import Foundation

/// One recognized word. `text` keeps the engine's own leading space, so joining words
/// reproduces the recognized text exactly, including in languages without spaces.
struct Word: Codable, Hashable, Sendable {
    var text: String
    var start: Double
    var end: Double
}

struct Cue: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var start: Double
    var end: Double
    /// What the person sees and edits.
    var text: String
    /// What the engine heard. Never changed by typing.
    var words: [Word]
    /// True when a split had to guess this cue's start time.
    var startIsEstimated = false

    var recognizedText: String {
        words.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var isEdited: Bool { !words.isEmpty && text != recognizedText }
}

struct Transcript: Codable, Hashable, Sendable {
    var cues: [Cue] = []

    func index(of id: Cue.ID) -> Int? { cues.firstIndex { $0.id == id } }

    /// The last cue that has started by `time`.
    func cue(at time: Double) -> Cue? {
        var low = 0, high = cues.count
        while low < high {
            let mid = (low + high) / 2
            if cues[mid].start <= time { low = mid + 1 } else { high = mid }
        }
        return low > 0 ? cues[low - 1] : nil
    }

    // MARK: Merge

    /// Selected cues can merge only when there are at least two and nothing sits between them.
    func canMerge(_ ids: Set<Cue.ID>) -> Bool {
        let found = cues.indices.filter { ids.contains(cues[$0].id) }
        guard found.count > 1, let first = found.first, let last = found.last else { return false }
        return last - first == found.count - 1
    }

    /// Keeps the earliest start and the latest end. Returns the surviving cue's id.
    @discardableResult
    mutating func merge(_ ids: Set<Cue.ID>) -> Cue.ID? {
        guard canMerge(ids) else { return nil }
        let range = cues.indices.filter { ids.contains(cues[$0].id) }
        let parts = range.map { cues[$0] }
        var merged = parts[0]
        merged.end = parts.map(\.end).max() ?? merged.end
        merged.start = parts.map(\.start).min() ?? merged.start
        merged.text = parts.dropFirst().reduce(parts[0].text) { Self.join($0, $1.text) }
        merged.words = parts.flatMap(\.words)
        cues.replaceSubrange(range[0]...range[range.count - 1], with: [merged])
        return merged.id
    }

    static func join(_ a: String, _ b: String) -> String {
        guard let last = a.last, let first = b.first else { return a + b }
        let tight = last.isWhitespace || first.isWhitespace || (last.isUnspacedScript && first.isUnspacedScript)
        return tight ? a + b : a + " " + b
    }

    // MARK: Split

    func canSplit(_ id: Cue.ID, at offset: String.Index) -> Bool {
        guard let i = index(of: id), offset >= cues[i].text.startIndex, offset <= cues[i].text.endIndex else { return false }
        let text = cues[i].text
        return !text[..<offset].isBlank && !text[offset...].isBlank
    }

    /// Splits at a text position. Uses the neighbouring words' times when those words are still
    /// as recognized; otherwise estimates and marks the new cue. Returns the second cue's id.
    @discardableResult
    mutating func split(_ id: Cue.ID, at offset: String.Index) -> Cue.ID? {
        guard canSplit(id, at: offset), let i = index(of: id) else { return nil }
        let cue = cues[i]
        let point = SplitPoint(cue: cue, offset: offset)
        var left = cue, right = cue
        left.text = cue.text[..<offset].trimmingCharacters(in: .whitespacesAndNewlines)
        left.end = point.leftEnd
        left.words = Array(cue.words[..<point.wordIndex])
        right.id = UUID()
        right.text = cue.text[offset...].trimmingCharacters(in: .whitespacesAndNewlines)
        right.start = point.rightStart
        right.words = Array(cue.words[point.wordIndex...])
        right.startIsEstimated = point.isEstimated
        cues.replaceSubrange(i...i, with: [left, right])
        return right.id
    }
}

/// Works out where in time a text position falls.
private struct SplitPoint {
    var wordIndex: Int
    var leftEnd: Double
    var rightStart: Double
    var isEstimated: Bool

    init(cue: Cue, offset: String.Index) {
        // Character positions of recognized words that survive in the current text.
        // Matching is by character, which also works for scripts without spaces.
        let text = Array(cue.text), cut = cue.text.distance(from: cue.text.startIndex, to: offset)
        var source: [Character] = [], owner: [Int] = []
        for (w, word) in cue.words.enumerated() {
            for c in word.text { source.append(c); owner.append(w) }
        }
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in text.difference(from: source) {
            switch change {
            case .remove(let o, _, _): removed.insert(o)
            case .insert(let o, _, _): inserted.insert(o)
            }
        }
        let kept = source.indices.filter { !removed.contains($0) }
        let places = text.indices.filter { !inserted.contains($0) }
        var before: (word: Int, at: Int)?, after: (word: Int, at: Int)?
        for (s, t) in zip(kept, places) where !source[s].isWhitespace {
            if t < cut { before = (owner[s], t) } else if after == nil { after = (owner[s], t) }
        }
        // Exact only if nothing but spaces separates the cut from recognized characters on each side.
        func onlySpaces(_ range: Range<Int>) -> Bool { text[range].allSatisfy(\.isWhitespace) }
        let duration = max(cue.end - cue.start, 0)

        if let b = before, let a = after, b.word < a.word, onlySpaces(b.at + 1..<cut), onlySpaces(cut..<a.at) {
            wordIndex = a.word
            leftEnd = min(max(cue.words[b.word].end, cue.start), cue.end)
            rightStart = min(max(cue.words[a.word].start, leftEnd), cue.end)
            isEstimated = false
            return
        }
        // Estimate: share out the time between the nearest known words by text length.
        let fromTime = before.map { cue.words[$0.word].end } ?? cue.start
        let toTime = after.map { cue.words[$0.word].start } ?? cue.end
        let fromAt = before.map { $0.at + 1 } ?? 0, toAt = after?.at ?? text.count
        var time = cue.start + duration * Double(cut) / Double(max(text.count, 1))
        if toTime >= fromTime, toAt > fromAt {
            time = fromTime + (toTime - fromTime) * Double(cut - fromAt) / Double(toAt - fromAt)
        }
        time = min(max(time, cue.start), cue.end)
        leftEnd = time
        rightStart = time
        wordIndex = cue.words.firstIndex { ($0.start + $0.end) / 2 >= time } ?? cue.words.count
        isEstimated = true
    }
}

extension StringProtocol {
    var isBlank: Bool { allSatisfy(\.isWhitespace) }
}

extension Character {
    /// Han, kana, Thai, Lao, Khmer and similar scripts that don't put spaces between words.
    var isUnspacedScript: Bool {
        guard let v = unicodeScalars.first?.value else { return false }
        return (0x0E00...0x0EFF).contains(v) || (0x1780...0x17FF).contains(v) || (0x2E80...0x9FFF).contains(v)
            || (0xF900...0xFAFF).contains(v) || (0xFF00...0xFFEF).contains(v) || (0x20000...0x3FFFF).contains(v)
    }
}
