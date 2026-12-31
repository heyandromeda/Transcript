package app.transcript.android

import java.util.Locale
import kotlin.math.max
import kotlin.math.roundToLong

enum class ExportFormat(val label: String, val extension: String, val mime: String) {
    PlainText("Plain Text", "txt", "text/plain"),
    Markdown("Markdown", "md", "text/markdown"),
    Srt("Subtitles (SRT)", "srt", "application/x-subrip"),
    Vtt("Web Subtitles (VTT)", "vtt", "text/vtt");

    fun render(transcript: Transcript, title: String): String {
        val source = if (this == Srt || this == Vtt) CueBuilder.dividedForSubtitles(transcript) else transcript
        val cues = source.cues.filter { it.text.isNotBlank() }
        return when (this) {
            PlainText -> paragraphs(cues).joinToString("\n\n", postfix = "\n", transform = ::flow)
            Markdown -> (listOf("# " + escapeMarkdown(title)) + paragraphs(cues).map { "**${Timecode.short(it[0].start)}** ${escapeMarkdown(flow(it))}" })
                .joinToString("\n\n", postfix = "\n")
            Srt -> cues.mapIndexed { i, c -> "${i + 1}\n${Timecode.subtitle(c.start, ',')} --> ${Timecode.subtitle(c.end, ',')}\n${lines(c.text)}\n" }.joinToString("\n")
            Vtt -> (listOf("WEBVTT\n") + cues.map { c ->
                val text = lines(c.text).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
                "${Timecode.subtitle(c.start, '.')} --> ${Timecode.subtitle(c.end, '.')}\n$text\n"
            }).joinToString("\n")
        }
    }

    /** A pause of two seconds or more starts a new paragraph. */
    private fun paragraphs(cues: List<Cue>): List<List<Cue>> {
        val result = ArrayList<MutableList<Cue>>()
        for (cue in cues) {
            val last = result.lastOrNull()?.last()
            if (last != null && cue.start - last.end < 2) result.last().add(cue) else result.add(mutableListOf(cue))
        }
        return result
    }

    private fun flow(cues: List<Cue>) = cues.map { it.text }.reduce(Transcript::join)

    /** A blank line would end a subtitle early. */
    private fun lines(text: String) = text.lines().filter { it.isNotBlank() }.joinToString("\n")

    private fun escapeMarkdown(text: String) = buildString { for (c in text) { if (c in "\\`*_[]<>#") append('\\'); append(c) } }
}

object Timecode {
    /** 0:04, 12:30, 1:02:03 */
    fun short(seconds: Double): String {
        val t = max(seconds, 0.0).toLong()
        return if (t >= 3600) String.format(Locale.ROOT, "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) else String.format(Locale.ROOT, "%d:%02d", t / 60, t % 60)
    }

    fun subtitle(seconds: Double, separator: Char): String {
        val ms = (max(seconds, 0.0) * 1000).roundToLong()
        return String.format(Locale.ROOT, "%02d:%02d:%02d%c%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, separator, ms % 1000)
    }
}
