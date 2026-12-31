package app.transcript.android

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import java.io.BufferedOutputStream
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

const val SAMPLE_RATE = 16000

class NoAudioException : Exception("This file has no sound to transcribe.")

/** Turns any supported recording into the 16 kHz mono audio the model expects, on disk so length doesn't cost memory. */
object AudioReader {
    fun extract(context: Context, uri: Uri, output: File, check: () -> Unit, progress: (Double) -> Unit) {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(context, uri, null)
            val track = (0 until extractor.trackCount).firstOrNull { extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true }
                ?: throw NoAudioException()
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            val duration = if (format.containsKey(MediaFormat.KEY_DURATION)) format.getLong(MediaFormat.KEY_DURATION) else 0L
            codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec.configure(format, null, null, 0)
            codec.start()
            BufferedOutputStream(output.outputStream(), 1 shl 16).use { decode(extractor, codec, duration, it, check, progress) }
        } finally {
            runCatching { codec?.stop() }
            codec?.release()
            extractor.release()
        }
    }

    private fun decode(extractor: MediaExtractor, codec: MediaCodec, duration: Long, out: BufferedOutputStream, check: () -> Unit, progress: (Double) -> Unit) {
        val info = MediaCodec.BufferInfo()
        var resampler: Resampler? = null
        var channels = 1
        var isFloat = false
        var inputDone = false
        var isFirst = true
        val write = { sample: Float ->
            val v = (sample * 32767f).toInt().coerceIn(-32768, 32767)
            out.write(v and 0xFF)
            out.write(v shr 8 and 0xFF)
        }
        while (true) {
            check()
            if (!inputDone) {
                val i = codec.dequeueInputBuffer(5_000)
                if (i >= 0) {
                    val size = extractor.readSampleData(codec.getInputBuffer(i)!!, 0)
                    if (size < 0) {
                        codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        inputDone = true
                    } else {
                        codec.queueInputBuffer(i, 0, size, extractor.sampleTime, 0)
                        extractor.advance()
                    }
                }
            }
            val o = codec.dequeueOutputBuffer(info, 5_000)
            if (o < 0) continue
            if (info.size > 0) {
                if (resampler == null) {
                    val f = codec.getOutputFormat(o)
                    channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    isFloat = f.containsKey(MediaFormat.KEY_PCM_ENCODING) && f.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
                    resampler = Resampler(f.getInteger(MediaFormat.KEY_SAMPLE_RATE), SAMPLE_RATE, write)
                }
                // Sound that starts after the picture keeps its place in time.
                if (isFirst && info.presentationTimeUs > 20_000) repeat((info.presentationTimeUs * SAMPLE_RATE / 1_000_000).toInt()) { write(0f) }
                isFirst = false
                val buffer = codec.getOutputBuffer(o)!!
                buffer.position(info.offset).limit(info.offset + info.size)
                resampler.add(mono(buffer.order(ByteOrder.nativeOrder()), channels, isFloat))
                if (duration > 0) progress(min(1.0, info.presentationTimeUs.toDouble() / duration))
            }
            codec.releaseOutputBuffer(o, false)
            if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
        }
        resampler?.finish()
    }

    private fun mono(buffer: ByteBuffer, channels: Int, isFloat: Boolean): FloatArray {
        if (isFloat) {
            val b = buffer.asFloatBuffer()
            return FloatArray(b.remaining() / channels) { var s = 0f; repeat(channels) { s += b.get() }; s / channels }
        }
        val b = buffer.asShortBuffer()
        return FloatArray(b.remaining() / channels) { var s = 0f; repeat(channels) { s += b.get() / 32768f }; s / channels }
    }
}

/** Changes the sample rate with a windowed-sinc filter, which avoids the false high tones of simple interpolation. */
class Resampler(from: Int, to: Int, private val write: (Float) -> Unit) {
    private val divisor = gcd(from, to)
    private val up = to / divisor
    private val down = from / divisor
    private val half = (16 * max(1.0, from.toDouble() / to)).toInt()
    private val filters: Array<FloatArray>
    private var pending = FloatArray(half)
    private var position = 0L // Next output sample's place, in 1/up input samples from the start of `pending` + half.

    init {
        val cutoff = min(1.0, to.toDouble() / from) * 0.94
        filters = Array(up) { phase ->
            val taps = DoubleArray(2 * half) { i ->
                val x = i - half + 1 - phase.toDouble() / up
                val sinc = if (abs(x) < 1e-9) 1.0 else sin(PI * x * cutoff) / (PI * x * cutoff)
                sinc * (0.5 + 0.5 * cos(PI * x / half)).let { if (abs(x) > half) 0.0 else it }
            }
            val sum = taps.sum()
            FloatArray(taps.size) { (taps[it] / sum).toFloat() }
        }
    }

    fun add(samples: FloatArray) {
        val data = pending + samples
        while (true) {
            val at = (position / up).toInt()
            // `at` counts from index `half`; the filter spans half-1 samples before it and half after.
            if (at + 2 * half >= data.size) break
            val filter = filters[(position % up).toInt()]
            var sum = 0f
            for (i in filter.indices) sum += data[at + 1 + i] * filter[i]
            write(sum)
            position += down
        }
        val used = min((position / up).toInt(), data.size)
        pending = data.copyOfRange(used, data.size)
        position -= used.toLong() * up
    }

    fun finish() = add(FloatArray(half + 1))

    private fun gcd(a: Int, b: Int): Int = if (b == 0) a else gcd(b, a % b)
}

/** Reads the extracted audio in pieces the model can handle, each cut at the quietest moment available. */
class AudioWindows(file: File) : AutoCloseable {
    class Window(val start: Double, val samples: FloatArray)

    private val input = RandomAccessFile(file, "r")
    val total = input.length() / 2
    var position = 0L
        private set

    fun next(): Window? {
        if (position >= total) return null
        val start = position
        val samples = read(start, min(MAX, total - start).toInt())
        val length = if (start + samples.size >= total) samples.size else quietest(samples)
        position += length
        return Window(start.toDouble() / SAMPLE_RATE, if (length == samples.size) samples else samples.copyOf(length))
    }

    private fun read(start: Long, count: Int): FloatArray {
        val bytes = ByteArray(count * 2)
        input.seek(start * 2)
        input.readFully(bytes)
        val shorts = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        return FloatArray(count) { shorts.get(it) / 32768f }
    }

    override fun close() = input.close()

    companion object {
        const val MAX = 28L * SAMPLE_RATE
        private const val MIN = 20 * SAMPLE_RATE

        /** The middle of the quietest fifth of a second in the last part of the window. */
        fun quietest(samples: FloatArray): Int {
            val span = SAMPLE_RATE / 5
            val step = SAMPLE_RATE / 50
            var best = samples.size
            var bestEnergy = Double.MAX_VALUE
            var at = MIN
            while (at + span <= samples.size) {
                var energy = 0.0
                for (i in at until at + span) energy += samples[i] * samples[i]
                if (energy < bestEnergy) { bestEnergy = energy; best = at + span / 2 }
                at += step
            }
            return best
        }
    }
}
