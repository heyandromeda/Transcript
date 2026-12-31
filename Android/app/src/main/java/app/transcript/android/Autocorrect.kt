package app.transcript.android

/**
 * Optional tidying, off by default. It changes only the visible text; [Cue.words] keeps what was heard,
 * so any line can be restored. There is no spell-checking, which would turn names into ordinary words.
 * Keep in step with Autocorrect.swift.
 */
object Autocorrect {
    private val fillers = setOf("um", "umm", "ummm", "uh", "uhh", "uhm", "er", "erm")
    /** Words that are only ever doubled by accident. "That that", "her her" and "no no" can be meant. */
    private val stutters = setOf(
        "a", "an", "and", "at", "because", "but", "for", "from", "he", "i", "i'm", "if", "in", "it", "it's", "like", "my", "of", "on",
        "or", "our", "she", "the", "their", "there's", "they", "this", "to", "was", "we", "were", "with", "your",
    )
    /** Common in English and rare elsewhere. "Um" is a real word in German and Portuguese, so fillers are only removed from English. */
    private val englishMarkers = setOf("the", "and", "that", "this", "with", "you", "my", "she", "they", "are", "what", "have", "it", "it's", "i'm")
    private val names = setOf(
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january", "february", "april", "june", "july",
        "august", "september", "october", "november", "december", "english", "i", "i'm", "i'll", "i've", "i'd",
    )
    private const val ENDERS = ".?!…"

    fun apply(transcript: Transcript): Transcript {
        val all = transcript.cues.flatMap { tokens(it.text) }.map(::core).filter { it.isNotEmpty() }
        val isEnglish = all.isNotEmpty() && all.count { it in englishMarkers }.toDouble() / all.size >= 0.1
        val result = ArrayList<Cue>()
        var startsSentence = true
        for (cue in transcript.cues) {
            val text = tidy(cue.text, isEnglish, startsSentence)
            cue.text.lastOrNull { it.isLetterOrDigit() || it in ENDERS || it == ',' }?.let { startsSentence = it in ENDERS }
            // A line that was nothing but "um" goes.
            if (text.isNotEmpty() || cue.text.isBlank()) result.add(cue.copy(text = text))
        }
        return if (result.isEmpty()) transcript else Transcript(result)
    }

    fun tidy(text: String, isEnglish: Boolean, startsSentence: Boolean): String {
        var words = tokens(text)
        if (isEnglish) words = withoutStutters(withoutFillers(words)).map { if (core(it) in names) raise(it) else it }
        if (startsSentence && words.isNotEmpty() && words[0] == words[0].lowercase()) words = listOf(raise(words[0])) + words.drop(1)
        return words.joinToString(" ")
    }

    private fun tokens(text: String) = text.split(Regex("\\s+")).filter { it.isNotEmpty() }

    /** The bare word, without surrounding punctuation. */
    private fun core(token: String) = token.lowercase().replace('’', '\'').trim { !it.isLetterOrDigit() }

    private fun withoutFillers(words: List<String>): List<String> {
        val out = ArrayList<String>()
        var raiseNext = false
        words.forEachIndexed { i, word ->
            if (core(word) !in fillers) {
                out.add(if (raiseNext) raise(word) else word)
                raiseNext = false
                return@forEachIndexed
            }
            val previous = out.lastOrNull()
            if (previous == null || previous.last() in ENDERS) { raiseNext = true; return@forEachIndexed }
            if (word.last() in ENDERS) {
                // "It was, um." keeps its full stop.
                out[out.size - 1] = previous.removeSuffix(",") + word.last()
            } else if (previous.endsWith(",") && (core(previous) in stutters || (i + 1 < words.size && core(words[i + 1]) in stutters))) {
                // The comma was only there for the "um", unless this is a list.
                out[out.size - 1] = previous.dropLast(1)
            }
        }
        return out
    }

    /** "The the", "I, I" and "from the from the". */
    private fun withoutStutters(words: List<String>): List<String> {
        var out = words
        for (length in 3 downTo 1) {
            var i = 0
            while (i + 2 * length <= out.size) {
                val first = out.subList(i, i + length)
                val second = out.subList(i + length, i + 2 * length)
                if (first.map(::core) == second.map(::core) && first.all { core(it) in stutters && it.last() !in ENDERS }) {
                    val kept = if (first[0][0].isUpperCase()) listOf(raise(second[0])) + second.drop(1) else second
                    out = out.take(i) + kept + out.drop(i + 2 * length)
                } else i++
            }
        }
        return out
    }

    private fun raise(word: String): String {
        val i = word.indexOfFirst { it.isLetterOrDigit() }
        return if (i < 0) word else word.substring(0, i) + word[i].uppercase() + word.substring(i + 1)
    }
}
