package app.transcript.android

import java.util.UUID
import kotlin.math.max

/** One recognized word. [text] keeps its leading space, so joining words reproduces the recognized text exactly. */
data class Word(val text: String, val start: Double, val end: Double)

data class Cue(
    val start: Double,
    val end: Double,
    /** What the person sees and edits. */
    val text: String,
    /** What the engine heard. Never changed by typing. */
    val words: List<Word>,
    /** True when a split had to guess this cue's start time. */
    val startIsEstimated: Boolean = false,
    val id: String = UUID.randomUUID().toString(),
) {
    val recognizedText: String get() = words.joinToString("") { it.text }.trim()
    val isEdited: Boolean get() = words.isNotEmpty() && text != recognizedText
}

/** Han, kana, Thai and similar scripts that don't put spaces between words. */
val Char.isUnspacedScript: Boolean
    get() = code in 0x0E00..0x0EFF || code in 0x1780..0x17FF || code in 0x2E80..0x9FFF || code in 0xF900..0xFAFF || code in 0xFF00..0xFFEF

data class Transcript(val cues: List<Cue> = emptyList()) {
    fun indexOf(id: String): Int = cues.indexOfFirst { it.id == id }

    /** The last cue that has started by [time]. */
    fun cueAt(time: Double): Cue? = cues.lastOrNull { it.start <= time }

    fun replacing(id: String, change: (Cue) -> Cue) = Transcript(cues.map { if (it.id == id) change(it) else it })

    fun removing(id: String) = Transcript(cues.filter { it.id != id })

    /** Joins a cue to the one above it. Keeps the earliest start and the latest end. */
    fun mergingUp(id: String): Transcript? {
        val i = indexOf(id)
        if (i < 1) return null
        val a = cues[i - 1]
        val b = cues[i]
        val merged = a.copy(start = minOf(a.start, b.start), end = max(a.end, b.end), text = join(a.text, b.text), words = a.words + b.words)
        return Transcript(cues.take(i - 1) + merged + cues.drop(i + 1))
    }

    fun canSplit(id: String, offset: Int): Boolean {
        val text = cues.getOrNull(indexOf(id))?.text ?: return false
        return offset in 0..text.length && text.take(offset).isNotBlank() && text.drop(offset).isNotBlank()
    }

    /** Splits at a text position. Returns the new transcript and the second cue's id. */
    fun splitting(id: String, offset: Int): Pair<Transcript, String>? {
        if (!canSplit(id, offset)) return null
        val i = indexOf(id)
        val cue = cues[i]
        val point = SplitPoint.find(cue, offset)
        val left = cue.copy(text = cue.text.take(offset).trim(), end = point.leftEnd, words = cue.words.take(point.wordIndex))
        val right = cue.copy(
            id = UUID.randomUUID().toString(), text = cue.text.drop(offset).trim(), start = point.rightStart,
            words = cue.words.drop(point.wordIndex), startIsEstimated = point.isEstimated,
        )
        return Transcript(cues.take(i) + left + right + cues.drop(i + 1)) to right.id
    }

    companion object {
        fun join(a: String, b: String): String {
            if (a.isEmpty() || b.isEmpty()) return a + b
            val tight = a.last().isWhitespace() || b.first().isWhitespace() || (a.last().isUnspacedScript && b.first().isUnspacedScript)
            return if (tight) a + b else "$a $b"
        }
    }
}

/** Works out where in time a text position falls. */
private class SplitPoint(val wordIndex: Int, val leftEnd: Double, val rightStart: Double, val isEstimated: Boolean) {
    companion object {
        fun find(cue: Cue, cut: Int): SplitPoint {
            val text = cue.text
            val source = StringBuilder()
            val owner = ArrayList<Int>()
            cue.words.forEachIndexed { w, word -> word.text.forEach { source.append(it); owner.add(w) } }

            // The nearest recognized characters that survive on each side of the cut.
            var before: Pair<Int, Int>? = null
            var after: Pair<Int, Int>? = null
            for ((s, t) in commonCharacters(source.toString(), text)) {
                if (source[s].isWhitespace()) continue
                if (t < cut) before = owner[s] to t else if (after == null) after = owner[s] to t
            }
            // Exact only if nothing but spaces separates the cut from recognized characters on each side.
            if (before != null && after != null && before.first < after.first &&
                text.substring(before.second + 1, cut).isBlank() && text.substring(cut, after.second).isBlank()
            ) {
                val leftEnd = cue.words[before.first].end.coerceIn(cue.start, cue.end)
                return SplitPoint(after.first, leftEnd, cue.words[after.first].start.coerceIn(leftEnd, cue.end), false)
            }
            // Estimate: share out the time between the nearest known words by text length.
            val fromTime = before?.let { cue.words[it.first].end } ?: cue.start
            val toTime = after?.let { cue.words[it.first].start } ?: cue.end
            val fromAt = before?.let { it.second + 1 } ?: 0
            val toAt = after?.second ?: text.length
            var time = cue.start + max(cue.end - cue.start, 0.0) * cut / max(text.length, 1)
            if (toTime >= fromTime && toAt > fromAt) time = fromTime + (toTime - fromTime) * (cut - fromAt) / (toAt - fromAt)
            time = time.coerceIn(cue.start, max(cue.start, cue.end))
            val index = cue.words.indexOfFirst { (it.start + it.end) / 2 >= time }.let { if (it < 0) cue.words.size else it }
            return SplitPoint(index, time, time, true)
        }

        /** Index pairs of the longest run of characters both texts share, in order. */
        private fun commonCharacters(a: String, b: String): List<Pair<Int, Int>> {
            val pairs = ArrayList<Pair<Int, Int>>()
            var head = 0
            while (head < a.length && head < b.length && a[head] == b[head]) pairs.add(head to head++)
            var tail = 0
            while (tail < a.length - head && tail < b.length - head && a[a.length - 1 - tail] == b[b.length - 1 - tail]) tail++
            val n = a.length - head - tail
            val m = b.length - head - tail
            if (n > 0 && m > 0 && n.toLong() * m < 4_000_000) {
                val best = Array(n + 1) { IntArray(m + 1) }
                for (i in n - 1 downTo 0) for (j in m - 1 downTo 0) {
                    best[i][j] = if (a[head + i] == b[head + j]) best[i + 1][j + 1] + 1 else max(best[i + 1][j], best[i][j + 1])
                }
                var i = 0
                var j = 0
                while (i < n && j < m) {
                    if (a[head + i] == b[head + j]) pairs.add(head + i++ to head + j++)
                    else if (best[i + 1][j] >= best[i][j + 1]) i++ else j++
                }
            }
            for (k in tail downTo 1) pairs.add(a.length - k to b.length - k)
            return pairs
        }
    }
}
