import Foundation
import Testing
@testable import TranscriptApp

private func words(_ s: String, start: Double = 0, step: Double = 0.5) -> [Word] {
    s.split(separator: " ").enumerated().map { i, w in
        Word(text: " " + w, start: start + Double(i) * step, end: start + Double(i) * step + step * 0.8)
    }
}
private func cue(_ s: String, start: Double = 0) -> Cue {
    let w = words(s, start: start)
    return Cue(start: w[0].start, end: w.last!.end, text: s, words: w)
}
private func at(_ text: String, before part: String) -> String.Index { text.range(of: part)!.lowerBound }

struct EditingTests {
    @Test func splitUsesExactWordTimes() {
        var t = Transcript(cues: [cue("um so I, I went to the, the store")])
        let id = t.split(t.cues[0].id, at: at(t.cues[0].text, before: "went"))
        #expect(t.cues.map(\.text) == ["um so I, I", "went to the, the store"])
        #expect(t.cues[0].end == 1.9 && t.cues[1].start == 2.0)
        #expect(!t.cues[1].startIsEstimated && t.cues[1].id == id)
        #expect(t.cues.map(\.recognizedText) == t.cues.map(\.text))
    }

    @Test func editingElsewhereKeepsSplitExact() {
        var t = Transcript(cues: [cue("I bought twenty purple giraffes")])
        t.cues[0].text = "I bought 20 purple giraffes"
        t.split(t.cues[0].id, at: at(t.cues[0].text, before: "giraffes"))
        #expect(t.cues[1].start == 2.0 && !t.cues[1].startIsEstimated)
        #expect(t.cues[0].recognizedText == "I bought twenty purple")
    }

    @Test func splittingRewrittenTextIsMarkedAsEstimate() {
        var t = Transcript(cues: [cue("aaa bbb ccc")])
        t.cues[0].text = "XX YY"
        t.split(t.cues[0].id, at: at(t.cues[0].text, before: "YY"))
        #expect(t.cues[1].startIsEstimated)
        #expect(t.cues[1].start > t.cues[0].start && t.cues[1].start < t.cues[1].end)
        #expect(t.cues.flatMap(\.words).count == 3)
    }

    @Test func splitAtEdgesIsRefused() {
        let t = Transcript(cues: [cue("one two")])
        let c = t.cues[0]
        #expect(!t.canSplit(c.id, at: c.text.startIndex) && !t.canSplit(c.id, at: c.text.endIndex))
    }

    @Test func mergeKeepsOuterTimesAndWords() {
        var t = Transcript(cues: [cue("one two"), cue("three", start: 3), cue("four", start: 9)])
        let ids = t.cues.map(\.id)
        #expect(!t.canMerge([ids[0], ids[2]]) && !t.canMerge([ids[0]]))
        #expect(t.merge([ids[0], ids[1]]) == ids[0])
        #expect(t.cues.count == 2 && t.cues[0].text == "one two three")
        #expect(t.cues[0].start == 0 && t.cues[0].end == 3.4 && t.cues[0].words.count == 3)
    }

    @Test func splitThenMergeRoundTrips() {
        let original = Transcript(cues: [cue("um so I, I went")])
        var t = original
        t.split(t.cues[0].id, at: at(t.cues[0].text, before: "went"))
        t.merge(Set(t.cues.map(\.id)))
        #expect(t == original)
    }

    @Test func chineseJoinsWithoutSpaces() {
        #expect(Transcript.join("你好", "世界") == "你好世界")
        #expect(Transcript.join("hello", "world") == "hello world")
    }

    @Test func findsCueByTime() {
        let t = Transcript(cues: [cue("a", start: 1), cue("b", start: 5)])
        #expect(t.cue(at: 0) == nil && t.cue(at: 4.9)?.text == "a" && t.cue(at: 5)?.text == "b")
    }
}

struct CueBuilderTests {
    private func lines(_ s: String, step: Double = 0.5) -> [String] { CueBuilder.cues(from: words(s, step: step)).map(\.text) }

    @Test func sentencesStayWhole() {
        #expect(lines("So what it is for us to make Markov models, you know, it's like, Jesus Christ. Other than that, he got scared to death. Yeah. If you shut that door, he goes into hiding.") == [
            "So what it is for us to make Markov models, you know, it's like, Jesus Christ.",
            "Other than that, he got scared to death.", "Yeah.", "If you shut that door, he goes into hiding.",
        ])
    }

    @Test func periodsInsideSentencesDontBreak() {
        #expect(lines("I saw Dr. Smith and J. Jones at the n. l. s. s. d. lab, so... yeah. It was 3.5 miles.") == ["I saw Dr. Smith and J. Jones at the n. l. s. s. d. lab, so... yeah.", "It was 3.5 miles."])
    }

    @Test func neverChangesOrDropsWords() {
        let w = words("Um so I, I went to the, the store. And uh I bought twenty five purple giraffes, no wait. " + String(repeating: "blah ", count: 200))
        let cues = CueBuilder.cues(from: w)
        #expect(cues.flatMap(\.words) == w)
        #expect(cues.allSatisfy { $0.end - $0.start <= CueBuilder.maxDuration && $0.text.count <= CueBuilder.maxWidth })
        for (a, b) in zip(cues, cues.dropFirst()) { #expect(a.end <= b.start) }
    }

    @Test func onlyLongSilenceBreaksMidSentence() {
        #expect(CueBuilder.cues(from: words("a b") + words("c d", start: 2)).map(\.text) == ["a b c d"])
        #expect(CueBuilder.cues(from: words("a b") + words("c d", start: 10)).map(\.text) == ["a b", "c d"])
        #expect(CueBuilder.cues(from: []).isEmpty)
    }

    @Test func subtitlesDivideLongSentencesWithoutLosingWords() {
        let t = Transcript(cues: CueBuilder.cues(from: words("If you had uh no financial requirements, if you could buy any car in the entire world, no matter what it costs, what would you buy?", step: 0.3)))
        #expect(t.cues.count == 1)
        let s = t.dividedForSubtitles()
        #expect(s.cues.count > 1 && s.cues.allSatisfy { $0.text.count <= 84 && $0.end - $0.start <= 7 && !$0.startIsEstimated })
        #expect(s.cues.map(\.text).joined(separator: " ") == t.cues[0].text)
        #expect(s.cues.flatMap(\.words) == t.cues[0].words)
    }
}

struct ExportTests {
    let t = Transcript(cues: [
        Cue(start: 0, end: 1.5, text: "Um, a <b> & c", words: []),
        Cue(start: 1.6, end: 3, text: "two\n\nlines", words: []),
        Cue(start: 3661.25, end: 3662, text: "later *on*", words: []),
        Cue(start: 3663, end: 3664, text: "  ", words: []),
    ])

    @Test func srt() {
        #expect(ExportFormat.srt.render(t, title: "x") == "1\n00:00:00,000 --> 00:00:01,500\nUm, a <b> & c\n\n2\n00:00:01,600 --> 00:00:03,000\ntwo\nlines\n\n3\n01:01:01,250 --> 01:01:02,000\nlater *on*\n")
    }
    @Test func vtt() {
        #expect(ExportFormat.vtt.render(t, title: "x").hasPrefix("WEBVTT\n\n00:00:00.000 --> 00:00:01.500\nUm, a &lt;b&gt; &amp; c\n\n"))
    }
    @Test func textAndMarkdown() {
        #expect(ExportFormat.plainText.render(t, title: "x") == "Um, a <b> & c two\n\nlines\n\nlater *on*\n")
        #expect(ExportFormat.markdown.render(t, title: "My_File").hasPrefix("# My\\_File\n\n**0:00** Um, a \\<b\\> & c"))
        #expect(ExportFormat.markdown.render(t, title: "x").contains("**1:01:01** later \\*on\\*"))
    }
    @Test func emptyTranscriptExports() {
        for f in ExportFormat.allCases { _ = f.render(Transcript(), title: "x") }
    }
    @Test func typesUseTheRightExtension() {
        for f in ExportFormat.allCases { #expect(f.contentType.preferredFilenameExtension == f.fileExtension) }
    }
}

struct AutocorrectTests {
    private func tidy(_ s: String) -> String { Autocorrect.tidy(s, isEnglish: true, startsSentence: true) }

    @Test(arguments: [
        ("It should feel like, um, like your earlobe.", "It should feel like your earlobe."),
        ("Um, so we left.", "So we left."), ("It was, uh.", "It was."), ("Yes. Um, okay then.", "Yes. Okay then."),
        ("Flour, uh, water.", "Flour, water."), ("I, I think the the dog came from the from the park.", "I think the dog came from the park."),
        ("the kitchen smells like sunday.", "The kitchen smells like Sunday."), ("The THE end", "THE end"),
        // Meant, so left alone.
        ("No, no, I told you you could have that that day.", "No, no, I told you you could have that that day."),
        ("I had had enough. I did.", "I had had enough. I did."), ("It was very, very good.", "It was very, very good."),
        ("Uh-huh, maybe.", "Uh-huh, maybe."), ("iPhone sales in may.", "iPhone sales in may."), ("Um.", ""),
    ]) func english(_ input: String, _ expected: String) { #expect(tidy(input) == expected) }

    @Test func otherLanguagesKeepTheirWords() {
        let german = Transcript(cues: [cue("Wir treffen uns um acht."), cue("Ich denke, die die kommen, sind nett.", start: 9)])
        #expect(Autocorrect.apply(to: german) == german)
    }

    @Test func theOriginalIsKeptAndEmptyLinesGo() {
        let t = Transcript(cues: [cue("Um."), cue("That is, um, the the plan.", start: 5), cue("and it works.", start: 9)])
        let r = Autocorrect.apply(to: t)
        #expect(r.cues.map(\.text) == ["That is the plan.", "And it works."])
        #expect(r.cues[0].recognizedText == "That is, um, the the plan." && r.cues[0].isEdited)
        #expect(r.cues[0].start == 5 && Autocorrect.apply(to: r) == r)
    }

    @Test func isOffUntilTurnedOn() {
        #expect(UserDefaults(suiteName: UUID().uuidString)!.bool(forKey: Preferences.autocorrectKey) == false)
    }
}
