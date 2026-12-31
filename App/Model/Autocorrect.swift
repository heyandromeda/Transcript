import Foundation

/// Optional tidying, off by default. It changes only the visible text; `Cue.words` keeps what was heard,
/// so any line can be restored. There is no spell-checking, which would turn names into ordinary words.
/// Keep in step with Autocorrect.kt.
enum Autocorrect {
    private static let fillers: Set = ["um", "umm", "ummm", "uh", "uhh", "uhm", "er", "erm"]
    /// Words that are only ever doubled by accident. "That that", "her her" and "no no" can be meant.
    private static let stutters: Set = [
        "a", "an", "and", "at", "because", "but", "for", "from", "he", "i", "i'm", "if", "in", "it", "it's", "like", "my", "of", "on",
        "or", "our", "she", "the", "their", "there's", "they", "this", "to", "was", "we", "were", "with", "your",
    ]
    /// Common in English and rare elsewhere. "Um" is a real word in German and Portuguese, so fillers are only removed from English.
    private static let englishMarkers: Set = ["the", "and", "that", "this", "with", "you", "my", "she", "they", "are", "what", "have", "it", "it's", "i'm"]
    private static let names: Set = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january", "february", "april", "june", "july",
        "august", "september", "october", "november", "december", "english",
    ]
    private static let enders: Set<Character> = [".", "?", "!", "…"]

    static func apply(to transcript: Transcript) -> Transcript {
        let all = transcript.cues.flatMap { tokens($0.text) }.map(core).filter { !$0.isEmpty }
        let isEnglish = !all.isEmpty && Double(all.count { englishMarkers.contains($0) }) / Double(all.count) >= 0.1
        var result: [Cue] = [], startsSentence = true
        for cue in transcript.cues {
            var copy = cue
            copy.text = tidy(cue.text, isEnglish: isEnglish, startsSentence: startsSentence)
            if let last = cue.text.last(where: { $0.isLetter || $0.isNumber || enders.contains($0) || $0 == "," }) { startsSentence = enders.contains(last) }
            // A line that was nothing but "um" goes.
            if !copy.text.isEmpty || cue.text.isBlank { result.append(copy) }
        }
        return result.isEmpty ? transcript : Transcript(cues: result)
    }

    static func tidy(_ text: String, isEnglish: Bool, startsSentence: Bool) -> String {
        var words = tokens(text)
        if isEnglish { words = withoutStutters(withoutFillers(words)).map(capitalized) }
        if startsSentence, let first = words.first, first == first.lowercased() { words[0] = raisingFirstLetter(first) }
        return words.joined(separator: " ")
    }

    private static func tokens(_ text: String) -> [String] { text.split(whereSeparator: \.isWhitespace).map(String.init) }

    /// The bare word, without surrounding punctuation.
    private static func core(_ token: String) -> String {
        let bare = token.lowercased().replacingOccurrences(of: "’", with: "'")
        guard let a = bare.firstIndex(where: { $0.isLetter || $0.isNumber }), let b = bare.lastIndex(where: { $0.isLetter || $0.isNumber }) else { return "" }
        return String(bare[a...b])
    }

    private static func withoutFillers(_ words: [String]) -> [String] {
        var out: [String] = [], raiseNext = false
        for (i, word) in words.enumerated() {
            guard fillers.contains(core(word)) else {
                out.append(raiseNext ? raisingFirstLetter(word) : word)
                raiseNext = false
                continue
            }
            guard let previous = out.last, let end = previous.last else { raiseNext = true; continue }
            if enders.contains(end) { raiseNext = true; continue }
            if let mark = word.last, enders.contains(mark) {
                // "It was, um." keeps its full stop.
                out[out.count - 1] = (end == "," ? String(previous.dropLast()) : previous) + String(mark)
            } else if end == ",", stutters.contains(core(previous)) || (i + 1 < words.count && stutters.contains(core(words[i + 1]))) {
                // The comma was only there for the "um", unless this is a list.
                out[out.count - 1] = String(previous.dropLast())
            }
        }
        return out
    }

    /// "The the", "I, I" and "from the from the".
    private static func withoutStutters(_ words: [String]) -> [String] {
        var out = words
        for length in [3, 2, 1] {
            var i = 0
            while i + 2 * length <= out.count {
                let first = out[i..<i + length], second = out[i + length..<i + 2 * length]
                if first.map(core) == second.map(core), first.allSatisfy({ stutters.contains(core($0)) && !enders.contains($0.last ?? " ") }) {
                    let wasRaised = first.first?.first?.isUppercase == true
                    out.removeSubrange(i..<i + length)
                    if wasRaised { out[i] = raisingFirstLetter(out[i]) }
                } else { i += 1 }
            }
        }
        return out
    }

    private static func capitalized(_ word: String) -> String {
        let bare = core(word)
        return names.contains(bare) || ["i", "i'm", "i'll", "i've", "i'd"].contains(bare) ? raisingFirstLetter(word) : word
    }

    private static func raisingFirstLetter(_ word: String) -> String {
        guard let i = word.firstIndex(where: { $0.isLetter || $0.isNumber }) else { return word }
        return word[..<i] + word[i].uppercased() + word[word.index(after: i)...]
    }
}
