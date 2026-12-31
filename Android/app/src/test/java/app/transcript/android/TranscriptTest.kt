package app.transcript.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin

class TranscriptTest {
    private fun words(text: String, start: Double = 0.0) = text.split(" ").mapIndexed { i, w -> Word(" $w", start + i * 0.5, start + i * 0.5 + 0.4) }

    @Test fun oneSentencePerCue() {
        val cues = CueBuilder.cues(words("Jesus Christ is here. Dr. Smith said so... yeah he did. Really? Yes."))
        assertEquals(listOf("Jesus Christ is here.", "Dr. Smith said so... yeah he did.", "Really?", "Yes."), cues.map { it.text })
    }

    @Test fun buildingNeverLosesAWord() {
        val all = words((1..200).joinToString(" ") { "um$it" })
        assertEquals(all, CueBuilder.cues(all).flatMap { it.words })
    }

    @Test fun splitUsesWordTimes() {
        val t = Transcript(CueBuilder.cues(words("one two three four")))
        val (s, second) = t.splitting(t.cues[0].id, 7)!!
        assertEquals(listOf("one two", "three four"), s.cues.map { it.text })
        assertEquals(0.9, s.cues[0].end, 1e-9)
        assertEquals(1.0, s.cues[1].start, 1e-9)
        assertFalse(s.cues[1].startIsEstimated)
        assertEquals(second, s.cues[1].id)
        assertEquals("one two three four", s.mergingUp(second)!!.cues.single().text)
    }

    @Test fun splitInsideNewTextIsEstimated() {
        val t = Transcript(CueBuilder.cues(words("one two")))
        val edited = t.replacing(t.cues[0].id) { it.copy(text = "one brand new two") }
        assertTrue(edited.splitting(t.cues[0].id, 9)!!.first.cues[1].startIsEstimated)
        assertNull(t.splitting(t.cues[0].id, 0))
    }

    @Test fun exports() {
        val t = Transcript(listOf(Cue(0.0, 1.5, "Hi <b> & *you*", emptyList()), Cue(5.0, 6.0, "Bye", emptyList())))
        assertEquals("1\n00:00:00,000 --> 00:00:01,500\nHi <b> & *you*\n\n2\n00:00:05,000 --> 00:00:06,000\nBye\n", ExportFormat.Srt.render(t, "T"))
        assertTrue(ExportFormat.Vtt.render(t, "T").startsWith("WEBVTT\n\n00:00:00.000 --> 00:00:01.500\nHi &lt;b&gt; &amp; *you*"))
        assertEquals("# T\n\n**0:00** Hi \\<b\\> & \\*you\\*\n\n**0:05** Bye\n", ExportFormat.Markdown.render(t, "T"))
        assertEquals("Hi <b> & *you*\n\nBye\n", ExportFormat.PlainText.render(t, "T"))
    }

    @Test fun wordPiecesJoinIntoWords() {
        val w = Recognizer.words(arrayOf("Hel", "lo", " wor", "ld", "."), floatArrayOf(0f, .1f, .5f, .6f, .7f), floatArrayOf(.1f, .1f, .1f, .1f, .1f), 10.0, 20.0)
        assertEquals(listOf(" Hello", " world."), w.map { it.text })
        assertEquals(10.5, w[1].start, 1e-6)
    }

    /** A tone keeps its length, pitch and loudness; one too high for the new rate disappears instead of folding down. */
    @Test fun resampling() {
        for (rate in listOf(48000, 44100, 22050, 16000, 8000)) {
            val out = ArrayList<Float>()
            val r = Resampler(rate, SAMPLE_RATE) { out.add(it) }
            FloatArray(rate) { sin(2 * PI * 440 * it / rate).toFloat() }.asList().chunked(1000).forEach { r.add(it.toFloatArray()) }
            r.finish()
            assertTrue("$rate gave ${out.size}", abs(out.size - 16000) <= 20)
            for (i in 2000 until 14000) assertEquals("$rate at $i", sin(2 * PI * 440 * i / 16000), out[i].toDouble(), 0.02)
        }
        val high = ArrayList<Float>()
        Resampler(48000, SAMPLE_RATE) { high.add(it) }.add(FloatArray(48000) { sin(2 * PI * 11000 * it / 48000).toFloat() })
        assertTrue(high.drop(500).maxOf { abs(it) } < 0.02)
    }

    @Test fun windowsAreCutInSilence() {
        val s = FloatArray(28 * SAMPLE_RATE) { if (it in 24 * SAMPLE_RATE until 24 * SAMPLE_RATE + 8000) 0f else 0.3f }
        assertTrue(AudioWindows.quietest(s) in 24 * SAMPLE_RATE until 24 * SAMPLE_RATE + 8000)
    }

    @Test fun autocorrect() {
        fun check(input: String, expected: String) = assertEquals(expected, Autocorrect.tidy(input, isEnglish = true, startsSentence = true))
        check("It should feel like, um, like your earlobe.", "It should feel like your earlobe.")
        check("Um, so we left.", "So we left.")
        check("It was, uh.", "It was.")
        check("Yes. Um, okay then.", "Yes. Okay then.")
        check("Flour, uh, water.", "Flour, water.")
        check("I, I think the the dog came from the from the park.", "I think the dog came from the park.")
        check("the kitchen smells like sunday.", "The kitchen smells like Sunday.")
        check("No, no, I told you you could have that that day.", "No, no, I told you you could have that that day.")
        check("Uh-huh, maybe.", "Uh-huh, maybe.")
        check("iPhone sales in may.", "iPhone sales in may.")
        check("Um.", "")
        val german = Transcript(CueBuilder.cues(words("Wir treffen uns um acht.")))
        assertEquals(german, Autocorrect.apply(german))
        val heard = Transcript(CueBuilder.cues(words("Um. That is, um, the the plan.")))
        val tidied = Autocorrect.apply(heard)
        assertEquals(listOf("That is the plan."), tidied.cues.map { it.text })
        assertEquals("That is, um, the the plan.", tidied.cues[0].recognizedText)
    }

    @Test fun onlyMadeUpNamesAreReplaced() {
        for (name in listOf("export_1798748098526", "18", "1000012345", "3DE0D781-19CB-4FB1-A122-493584443D7D", "export")) assertTrue(name, isGenerated(name))
        for (name in listOf("IMG_0412", "Grandma’s bread", "Export plan 2027", "Video 3", "VID_20270101_120000")) assertFalse(name, isGenerated(name))
    }
}
