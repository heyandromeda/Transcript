import Foundation

/// Groups timed words into cues, one sentence per cue. It only decides where to break; it never changes a word.
enum CueBuilder {
    /// A silence this long ends a cue even without punctuation. Shorter pauses are just someone thinking.
    static let longPause = 2.0
    /// Beyond these, a run-on sentence is broken at its most natural point.
    static let maxDuration = 20.0
    static let maxWidth = 220

    static func cues(from words: [Word]) -> [Cue] {
        var cues: [Cue] = [], group: [Word] = []

        func flush() {
            defer { group = [] }
            guard let first = group.first, let last = group.last else { return }
            var cue = Cue(start: first.start, end: max(last.end, first.start + 0.1), text: "", words: group)
            cue.text = cue.recognizedText
            if !cue.text.isEmpty { cues.append(cue) }
        }

        for word in words {
            if let first = group.first, let last = group.last {
                if word.start - last.end >= longPause || (canBreak(before: word) && endsSentence(last, before: word)) {
                    flush()
                } else if canBreak(before: word), word.end - first.start > maxDuration || width(group) + width([word]) > maxWidth {
                    // Break at the most natural point so far and carry the rest forward.
                    let at = bestBreak(in: group), rest = Array(group[at...])
                    group = Array(group[..<at])
                    flush()
                    group = rest
                }
            }
            group.append(word)
        }
        flush()
        // Engines can report slightly overlapping words; subtitles must not overlap.
        for i in cues.indices.dropLast() where cues[i].end > cues[i + 1].start {
            cues[i].end = max(cues[i].start, cues[i + 1].start)
        }
        return cues
    }

    /// Never break inside a word written as several pieces without a space.
    private static func canBreak(before word: Word) -> Bool {
        word.text.first?.isWhitespace == true || word.text.first?.isUnspacedScript == true
    }

    /// Prefers a comma, then the longest silence, in the later part of the group.
    private static func bestBreak(in group: [Word]) -> Int {
        let earliest = max(1, group.count * 2 / 5)
        let options = (earliest..<max(group.count, earliest)).filter { canBreak(before: group[$0]) }
        func score(_ i: Int) -> Double {
            (group[i - 1].text.last.map(isClauseMark) == true ? 0.5 : 0) + max(0, group[i].start - group[i - 1].end)
        }
        guard let best = options.max(by: { score($0) < score($1) }), score(best) >= 0.15 else { return group.count }
        return best
    }

    static func isClauseMark(_ c: Character) -> Bool { ",;:，、；：،؛".contains(c) }

    private static let abbreviations: Set = ["mr", "mrs", "ms", "dr", "prof", "st", "jr", "sr", "vs", "etc", "no", "e.g", "i.e"]

    private static func endsSentence(_ last: Word, before next: Word) -> Bool {
        let closers = "\"'”’)]」』"
        let text = last.text.trimmingCharacters(in: .whitespaces)
        guard let mark = text.last(where: { !closers.contains($0) }) else { return false }
        if "?!。？！؟".contains(mark) { return true }
        guard ".…".contains(mark) else { return false }
        // "Dr. Smith", "J. Smith" and "so... yeah" carry on.
        let bare = text.trimmingCharacters(in: CharacterSet(charactersIn: ".…" + closers)).lowercased()
        if bare.count == 1 && bare != "i" || abbreviations.contains(bare) && bare != "no" { return false }
        return next.text.first(where: { $0.isLetter || $0.isNumber })?.isLowercase != true
    }

    private static func width(_ words: [Word]) -> Int {
        words.reduce(0) { $0 + $1.text.reduce(0) { $0 + ($1.isUnspacedScript ? 2 : 1) } }
    }
}

extension Transcript {
    /// For subtitle files: the same words and times, with long cues divided so each fits on screen.
    func dividedForSubtitles(maxWidth: Int = 84, maxDuration: Double = 7) -> Transcript {
        var result = self
        var i = 0
        while i < result.cues.count {
            let cue = result.cues[i], limit = cue.text.contains(where: \.isUnspacedScript) ? maxWidth / 2 : maxWidth
            guard cue.text.count > limit || (cue.end - cue.start > maxDuration && cue.text.count > 30),
                  let at = Self.middleBreak(cue.text), result.split(cue.id, at: at) != nil else { i += 1; continue }
        }
        return result
    }

    /// The break nearest the middle, favouring commas.
    private static func middleBreak(_ text: String) -> String.Index? {
        let count = text.count
        var best: (index: String.Index, cost: Double)?
        var previous: Character = " "
        for (offset, index) in text.indices.enumerated() {
            let c = text[index]
            defer { previous = c }
            guard offset > 0, c.isWhitespace || (c.isUnspacedScript && previous.isUnspacedScript) else { continue }
            let distance = abs(Double(offset) / Double(count) - 0.5)
            guard distance < 0.4 else { continue }
            let cost = distance - (CueBuilder.isClauseMark(previous) || ".?!。？！".contains(previous) ? 0.2 : 0)
            if cost < best?.cost ?? .infinity { best = (index, cost) }
        }
        return best?.index
    }
}
