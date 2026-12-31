package app.transcript.android

import android.content.Context
import com.k2fsa.sherpa.onnx.OfflineModelConfig
import com.k2fsa.sherpa.onnx.OfflineRecognizer
import com.k2fsa.sherpa.onnx.OfflineRecognizerConfig
import com.k2fsa.sherpa.onnx.OfflineTransducerModelConfig
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/** Parakeet Ultra, locked to one published version. Only this object uses the network. */
object Model {
    const val NAME = "Parakeet Ultra"
    private const val BASE = "https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-ultra-int8/resolve/4b0343cafa24552cee726dedd0c36d7aaf97d87d/"

    private class Part(val name: String, val size: Long, val sha256: String)

    private val parts = listOf(
        Part("encoder.int8.onnx", 653_312_951, "11c856ea0e80397aeff33bdb14ff80e7adf67d331da1797626a9c57b16aa1250"),
        Part("decoder.int8.onnx", 11_845_274, "1fab98fe6c12aded87d2da66272cc9e148d0a0044ce3850a12fe56302ec4a922"),
        Part("joiner.int8.onnx", 6_355_277, "8a71aaccfdba3d451775507a889afd2257d2e754463fd81095a8c8f290f924c2"),
        Part("tokens.txt", 93_939, "d58544679ea4bc6ac563d1f545eb7d474bd6cfa467f0a6e2c1dc1c7d37e3c35d"),
    )
    val size = parts.sumOf { it.size }

    /** Kept out of backups, because it can always be downloaded again. */
    fun folder(context: Context) = File(context.noBackupFilesDir, "parakeet-ultra")

    /** Files only get their final names once verified. */
    fun isInstalled(context: Context) = parts.all { File(folder(context), it.name).length() == it.size }

    fun remove(context: Context) { folder(context).deleteRecursively() }

    fun download(context: Context, check: () -> Unit, progress: (Double) -> Unit) {
        val folder = folder(context).apply { mkdirs() }
        val missing = parts.filter { File(folder, it.name).length() != it.size }
        if (folder.usableSpace < missing.sumOf { it.size } + 200_000_000) throw IOException("There isn’t enough free space. The model needs about 670 MB.")
        var done = size - missing.sumOf { it.size }
        for (part in missing) {
            val draft = File(folder, part.name + ".part")
            fetch(part, draft, check) { progress((done + it).toDouble() / size) }
            if (sha256(draft, check) != part.sha256) {
                draft.delete()
                throw IOException("The download was damaged. Try again.")
            }
            if (!draft.renameTo(File(folder, part.name))) throw IOException("The model couldn’t be saved.")
            done += part.size
        }
    }

    /** Survives dropped connections by carrying on from the last byte received. */
    private fun fetch(part: Part, draft: File, check: () -> Unit, received: (Long) -> Unit) {
        var failures = 0
        while (draft.length() < part.size) {
            check()
            val before = draft.length()
            try {
                val connection = URL(BASE + part.name).openConnection() as HttpURLConnection
                connection.connectTimeout = 30_000
                connection.readTimeout = 30_000
                if (before > 0) connection.setRequestProperty("Range", "bytes=$before-")
                try {
                    val code = connection.responseCode
                    if (code != 200 && code != 206) throw IOException("The model server didn’t respond as expected. Try again in a few minutes.")
                    java.io.FileOutputStream(draft, code == 206).use { out ->
                        connection.inputStream.use { input ->
                            val buffer = ByteArray(1 shl 16)
                            var total = if (code == 206) before else 0L
                            while (true) {
                                check()
                                val n = input.read(buffer)
                                if (n < 0) break
                                out.write(buffer, 0, n)
                                total += n
                                if (total > part.size) throw IOException("The download was damaged. Try again.")
                                received(total)
                            }
                        }
                    }
                } finally { connection.disconnect() }
            } catch (e: IOException) {
                if (draft.length() > part.size) draft.delete()
                // Only failures that made no progress count towards giving up.
                failures = if (draft.length() > before) 1 else failures + 1
                if (failures > 5) throw e
                repeat(failures * 10) { check(); Thread.sleep(200) }
            }
        }
    }

    private fun sha256(file: File, check: () -> Unit): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(1 shl 20)
            while (true) { check(); val n = input.read(buffer); if (n < 0) break; digest.update(buffer, 0, n) }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }
}

/** Holds the loaded model. Used from one thread at a time. */
class Recognizer(context: Context) {
    private val recognizer: OfflineRecognizer

    init {
        val folder = Model.folder(context).path
        recognizer = OfflineRecognizer(
            config = OfflineRecognizerConfig(
                modelConfig = OfflineModelConfig(
                    transducer = OfflineTransducerModelConfig("$folder/encoder.int8.onnx", "$folder/decoder.int8.onnx", "$folder/joiner.int8.onnx"),
                    tokens = "$folder/tokens.txt",
                    modelType = "nemo_transducer",
                    numThreads = Runtime.getRuntime().availableProcessors().coerceIn(2, 4),
                ),
            ),
        )
    }

    /** Returns exactly what the model produced, with times measured from the start of the recording. */
    fun words(window: AudioWindows.Window): List<Word> {
        val stream = recognizer.createStream()
        try {
            stream.acceptWaveform(window.samples, SAMPLE_RATE)
            recognizer.decode(stream)
            val result = recognizer.getResult(stream)
            return words(result.tokens, result.timestamps, result.durations, window.start, window.start + window.samples.size.toDouble() / SAMPLE_RATE)
        } finally { stream.release() }
    }

    fun release() = recognizer.release()

    companion object {
        /** The model reports word pieces; a leading space marks the start of a word. */
        fun words(tokens: Array<String>, starts: FloatArray, durations: FloatArray, offset: Double, limit: Double): List<Word> {
            val words = ArrayList<Word>()
            for (i in tokens.indices) {
                var text = tokens[i].replace('▁', ' ')
                if (text.isEmpty()) continue
                // Each window starts a new word, so joining windows never glues two words together.
                if (words.isEmpty() && !text[0].isWhitespace()) text = " $text"
                val start = offset + (starts.getOrNull(i) ?: 0f)
                val end = minOf(limit, start + (durations.getOrNull(i)?.takeIf { it > 0 } ?: 0.08f)).coerceAtLeast(start)
                if (words.isEmpty() || text[0].isWhitespace()) words.add(Word(text, start, end))
                else words[words.size - 1] = words.last().let { it.copy(text = it.text + text, end = maxOf(it.end, end)) }
            }
            return words
        }
    }
}
