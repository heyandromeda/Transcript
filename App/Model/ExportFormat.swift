import Foundation
import UniformTypeIdentifiers

enum ExportFormat: String, CaseIterable, Identifiable, Sendable {
    case plainText, markdown, srt, vtt

    var id: Self { self }

    var name: LocalizedStringResource {
        switch self {
        case .plainText: "Plain Text"
        case .markdown: "Markdown"
        case .srt: "SubRip Subtitles (SRT)"
        case .vtt: "Web Subtitles (VTT)"
        }
    }

    var fileExtension: String {
        switch self {
        case .plainText: "txt"
        case .markdown: "md"
        case .srt: "srt"
        case .vtt: "vtt"
        }
    }

    var contentType: UTType {
        self == .plainText ? .plainText : UTType(filenameExtension: fileExtension, conformingTo: .text) ?? .plainText
    }

    func render(_ transcript: Transcript, title: String) -> String {
        let source = self == .srt || self == .vtt ? transcript.dividedForSubtitles() : transcript
        let cues = source.cues.filter { !$0.text.isBlank }
        switch self {
        case .plainText:
            return Self.paragraphs(cues).map(Self.flow).joined(separator: "\n\n") + "\n"
        case .markdown:
            let body = Self.paragraphs(cues).map { "**\(Timecode.short($0[0].start))** \(Self.escapeMarkdown(Self.flow($0)))" }
            return (["# " + Self.escapeMarkdown(title)] + body).joined(separator: "\n\n") + "\n"
        case .srt:
            return cues.enumerated().map { i, c in
                "\(i + 1)\n\(Timecode.subtitle(c.start, ",")) --> \(Timecode.subtitle(c.end, ","))\n\(Self.lines(c.text))\n"
            }.joined(separator: "\n")
        case .vtt:
            let body = cues.map { c in
                let text = Self.lines(c.text).replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
                return "\(Timecode.subtitle(c.start, ".")) --> \(Timecode.subtitle(c.end, "."))\n\(text)\n"
            }
            return (["WEBVTT\n"] + body).joined(separator: "\n")
        }
    }

    /// A pause of two seconds or more starts a new paragraph.
    private static func paragraphs(_ cues: [Cue]) -> [[Cue]] {
        cues.reduce(into: []) { result, cue in
            if let last = result.last?.last, cue.start - last.end < 2 { result[result.count - 1].append(cue) } else { result.append([cue]) }
        }
    }

    private static func flow(_ cues: [Cue]) -> String {
        cues.dropFirst().reduce(cues[0].text) { Transcript.join($0, $1.text) }
    }

    /// A blank line would end a subtitle early.
    private static func lines(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).filter { !$0.isBlank }.joined(separator: "\n")
    }

    private static func escapeMarkdown(_ text: String) -> String {
        text.reduce(into: "") { out, c in
            if "\\`*_[]<>#".contains(c) { out.append("\\") }
            out.append(c)
        }
    }
}

enum Timecode {
    /// 0:04, 12:30, 1:02:03
    static func short(_ seconds: Double) -> String {
        let t = Int(max(seconds, 0)), (h, m, s) = (t / 3600, t / 60 % 60, t % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// 00:00:04,120 for SRT and 00:00:04.120 for VTT
    static func subtitle(_ seconds: Double, _ separator: String) -> String {
        let ms = Int((max(seconds, 0) * 1000).rounded())
        return String(format: "%02d:%02d:%02d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60) + separator + String(format: "%03d", ms % 1000)
    }

    /// "1 minute, 4 seconds" for VoiceOver.
    static func spoken(_ seconds: Double) -> String {
        Duration.seconds(Int(max(seconds, 0))).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }
}
