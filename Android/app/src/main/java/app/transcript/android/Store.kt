package app.transcript.android

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

/** A transcript and the media it links to. The media itself is never copied. */
data class Document(
    val title: String,
    val uri: String,
    val hasVideo: Boolean = false,
    val duration: Double = 0.0,
    val transcript: Transcript = Transcript(),
    /** False until a transcription has finished, even one that found no speech. */
    val isTranscribed: Boolean = false,
    val created: Long = System.currentTimeMillis(),
    val id: String = UUID.randomUUID().toString(),
)

/** One JSON file per transcript, in the app's private storage. */
class Store(context: Context) {
    private val folder = File(context.filesDir, "transcripts").apply { mkdirs() }

    fun loadAll(): List<Document> = folder.listFiles { f -> f.extension == "json" }.orEmpty()
        .mapNotNull { runCatching { decode(it.readText()) }.getOrNull() }.sortedByDescending { it.created }

    /** Written to a second file first, so a crash can't leave half a transcript. */
    @Synchronized fun save(document: Document) {
        val draft = File(folder, "${document.id}.tmp")
        draft.writeText(encode(document))
        check(draft.renameTo(File(folder, "${document.id}.json"))) { "The transcript couldn’t be saved." }
    }

    @Synchronized fun delete(id: String) { File(folder, "$id.json").delete() }

    companion object {
        fun encode(d: Document): String = JSONObject()
            .put("version", 1).put("id", d.id).put("title", d.title).put("uri", d.uri).put("hasVideo", d.hasVideo)
            .put("duration", d.duration).put("created", d.created).put("isTranscribed", d.isTranscribed)
            .put("cues", JSONArray(d.transcript.cues.map { c ->
                JSONObject().put("id", c.id).put("start", c.start).put("end", c.end).put("text", c.text).put("startIsEstimated", c.startIsEstimated)
                    .put("words", JSONArray(c.words.map { JSONObject().put("text", it.text).put("start", it.start).put("end", it.end) }))
            })).toString()

        fun decode(text: String): Document {
            val o = JSONObject(text)
            val cues = o.getJSONArray("cues").objects().map { c ->
                Cue(c.getDouble("start"), c.getDouble("end"), c.getString("text"),
                    c.getJSONArray("words").objects().map { Word(it.getString("text"), it.getDouble("start"), it.getDouble("end")) },
                    c.getBoolean("startIsEstimated"), c.getString("id"))
            }
            return Document(o.getString("title"), o.getString("uri"), o.getBoolean("hasVideo"), o.getDouble("duration"), Transcript(cues),
                o.getBoolean("isTranscribed"), o.getLong("created"), o.getString("id"))
        }

        private fun JSONArray.objects() = (0 until length()).map(::getJSONObject)
    }
}
