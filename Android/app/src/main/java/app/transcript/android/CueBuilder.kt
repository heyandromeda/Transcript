package app.transcript.android

import kotlin.math.abs
import kotlin.math.max

/** Groups timed words into cues, one sentence per cue. It only decides where to break; it never changes a word. */
object CueBuilder {
    /** A silence this long ends a cue even without punctuation. */
    private const val LONG_PAUSE = 2.0
    /** Beyond these, a run-on sentence is broken at its most natural point. */
    private const val MAX_DURATION = 20.0
    private const val MAX_WIDTH = 220
    private const val CLOSERS = "\"'”’)]」』"
    private val abbreviations = setOf("mr", "mrs", "ms", "dr", "prof", "st", "jr", "sr", "vs", "etc", "e.g", "i.e")

    fun cues(words: List<Word>): List<Cue> {
        val cues = ArrayList<Cue>()
        var group = ArrayList<Word>()

        fun flush() {
            if (group.isNotEmpty()) {
                val cue = Cue(group.first().start, max(group.last().end, group.first().start + 0.1), "", group.toList())
                if (cue.recognizedText.isNotEmpty()) cues.add(cue.copy(text = cue.recognizedText))
            }
            group = ArrayList()
        }

        for (word in words) {
            if (group.isNotEmpty()) {
                val last = group.last()
                if (word.start - last.end >= LONG_PAUSE || (canBreak(word) && endsSentence(last, word))) {
                    flush()
                } else if (canBreak(word) && (word.end - group.first().start > MAX_DURATION || width(group) + width(listOf(word)) > MAX_WIDTH)) {
                    // Break at the most natural point so far and carry the rest forward.
                    val at = bestBreak(group)
                    val rest = ArrayList(group.drop(at))
                    group = ArrayList(group.take(at))
                    flush()
                    group = rest
                }
            }
            group.add(word)
        }
        flush()
        // Engines can report slightly overlapping words; subtitles must not overlap.
        for (i in 0 until cues.size - 1) {
            if (cues[i].end > cues[i + 1].start) cues[i] = cues[i].copy(end = max(cues[i].start, cues[i + 1].start))
        }
        return cues
    }

    /** Never break inside a word written as several pieces without a space. */
    private fun canBreak(word: Word) = word.text.firstOrNull()?.let { it.isWhitespace() || it.isUnspacedScript } == true

    /** Prefers a comma, then the longest silence, in the later part of the group. */
    private fun bestBreak(group: List<Word>): Int {
        fun score(i: Int) = (if (group[i - 1].text.lastOrNull()?.let(::isClauseMark) == true) 0.5 else 0.0) + max(0.0, group[i].start - group[i - 1].end)
        val best = (max(1, group.size * 2 / 5) until group.size).filter { canBreak(group[it]) }.maxByOrNull(::score)
        return if (best == null || score(best) < 0.15) group.size else best
    }

    fun isClauseMark(c: Char) = c in ",;:，、；：،؛"

    private fun endsSentence(last: Word, next: Word): Boolean {
        val text = last.text.trim()
        val mark = text.lastOrNull { it !in CLOSERS } ?: return false
        if (mark in "?!。？！؟") return true
        if (mark !in ".…") return false
        // "Dr. Smith", "J. Smith" and "so... yeah" carry on.
        val bare = text.trim { it in ".…$CLOSERS" }.lowercase()
        if ((bare.length == 1 && bare != "i") || bare in abbreviations) return false
        return next.text.firstOrNull { it.isLetterOrDigit() }?.isLowerCase() != true
    }

    private fun width(words: List<Word>) = words.sumOf { w -> w.text.sumOf { (if (it.isUnspacedScript) 2 else 1).toInt() } }

    /** For subtitle files: the same words and times, with long cues divided so each fits on screen. */
    fun dividedForSubtitles(transcript: Transcript): Transcript {
        var result = transcript
        var i = 0
        while (i < result.cues.size) {
            val cue = result.cues[i]
            val limit = if (cue.text.any { it.isUnspacedScript }) 42 else 84
            val tooLong = cue.text.length > limit || (cue.end - cue.start > 7 && cue.text.length > 30)
            val divided = if (tooLong) middleBreak(cue.text)?.let { result.splitting(cue.id, it) } else null
            if (divided == null) i++ else result = divided.first
        }
        return result
    }

    /** The break nearest the middle, favouring commas. */
    private fun middleBreak(text: String): Int? {
        var best: Int? = null
        var bestCost = Double.MAX_VALUE
        for (i in 1 until text.length) {
            val previous = text[i - 1]
            if (!text[i].isWhitespace() && !(text[i].isUnspacedScript && previous.isUnspacedScript)) continue
            val distance = abs(i.toDouble() / text.length - 0.5)
            if (distance >= 0.4) continue
            val cost = distance - if (isClauseMark(previous) || previous in ".?!。？！") 0.2 else 0.0
            if (cost < bestCost) { bestCost = cost; best = i }
        }
        return best
    }
}
