package com.assistantcore.watch.audio

import android.media.MediaCodec
import android.media.MediaFormat
import android.os.SystemClock
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.assistantcore.watch.protocol.OutputFormat
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.PI
import kotlin.math.sin
import kotlin.math.sqrt

private const val TIMEOUT_US = 10_000L

/** The reply audio paths, fed with audio made on the device itself, so no server is needed. */
@RunWith(AndroidJUnit4::class)
class ReplyPlayerTest {

    @Test
    fun opusFromTheServerFormatDecodesToSound() {
        assumeTrue(hasOpusDecoder())
        val rate = OutputFormat.OPUS.sampleRate
        val decoder = startOpusDecoder(rate)
        val pcm = ArrayList<Short>()
        var outputRate = 0
        try {
            val info = MediaCodec.BufferInfo()
            val packets = encodeOpus(sine(rate, seconds = 1.0), rate)
            var next = 0
            var done = false
            while (!done) {
                if (next <= packets.size) {
                    val index = decoder.dequeueInputBuffer(TIMEOUT_US)
                    if (index >= 0) {
                        if (next == packets.size) {
                            decoder.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        } else {
                            decoder.getInputBuffer(index)!!.put(packets[next])
                            decoder.queueInputBuffer(index, 0, packets[next].size, next * 20_000L, 0)
                        }
                        next++
                    }
                }
                val index = decoder.dequeueOutputBuffer(info, TIMEOUT_US)
                if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    outputRate = decoder.outputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                } else if (index >= 0) {
                    val samples = decoder.getOutputBuffer(index)!!.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                    while (samples.hasRemaining()) pcm.add(samples.get())
                    decoder.releaseOutputBuffer(index, false)
                    done = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                }
            }
        } finally {
            decoder.release()
        }

        assertTrue("output rate $outputRate", outputRate == rate || outputRate == 48_000)
        // About a second of audio, give or take the codec's delay and padding.
        assertTrue("decoded ${pcm.size} samples at $outputRate", pcm.size > outputRate * 0.8)
        val rms = sqrt(pcm.sumOf { it.toDouble() * it } / pcm.size)
        assertTrue("rms $rms", rms > 1000)
    }

    @Test
    fun opusReplyPlaysToTheEnd() {
        assumeTrue(hasOpusDecoder())
        val rate = OutputFormat.OPUS.sampleRate
        assertPlays(OutputFormat.OPUS, rate, encodeOpus(sine(rate, seconds = 0.5), rate))
    }

    @Test
    fun pcmReplyPlaysToTheEnd() {
        val rate = OutputFormat.PCM.sampleRate
        val bytes = sine(rate, seconds = 0.5)
        // 60 ms frames and a short one at the end, as the server sends them.
        assertPlays(OutputFormat.PCM, rate, bytes.toList().chunked(rate / 1000 * 60 * 2).map { it.toByteArray() })
    }

    private fun assertPlays(format: OutputFormat, rate: Int, frames: List<ByteArray>) {
        val done = CountDownLatch(1)
        var failed = false
        val started = SystemClock.elapsedRealtime()
        val player = ReplyPlayer(format, rate, onDone = { done.countDown() }, onFailed = { failed = true })
        frames.forEach(player::play)
        player.finish()
        assertTrue("reply did not finish", done.await(3, TimeUnit.SECONDS))
        assertFalse("reply failed", failed)
        // Done means heard to the end, not just handed to the mixer.
        val elapsed = SystemClock.elapsedRealtime() - started
        assertTrue("finished after $elapsed ms", elapsed >= 450)
    }

    private fun sine(rate: Int, seconds: Double): ByteArray {
        val samples = (rate * seconds).toInt()
        val buffer = ByteBuffer.allocate(samples * 2).order(ByteOrder.LITTLE_ENDIAN)
        for (i in 0 until samples) {
            buffer.putShort((sin(2 * PI * 440 * i / rate) * 8000).toInt().toShort())
        }
        return buffer.array()
    }

    /** Opus packets, one per output buffer, without the codec config the server never sends. */
    private fun encodeOpus(pcm: ByteArray, rate: Int): List<ByteArray> {
        val encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_OPUS)
        val packets = ArrayList<ByteArray>()
        try {
            encoder.configure(
                MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, rate, 1).apply {
                    setInteger(MediaFormat.KEY_BIT_RATE, 32_000)
                },
                null,
                null,
                MediaCodec.CONFIGURE_FLAG_ENCODE,
            )
            encoder.start()
            val info = MediaCodec.BufferInfo()
            var offset = 0
            var inputDone = false
            while (true) {
                if (!inputDone) {
                    val index = encoder.dequeueInputBuffer(TIMEOUT_US)
                    if (index >= 0) {
                        val input = encoder.getInputBuffer(index)!!
                        val size = minOf(input.capacity(), pcm.size - offset)
                        input.put(pcm, offset, size)
                        val flags = if (offset + size == pcm.size) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0
                        encoder.queueInputBuffer(index, 0, size, offset / 2 * 1_000_000L / rate, flags)
                        offset += size
                        inputDone = flags != 0
                    }
                }
                val index = encoder.dequeueOutputBuffer(info, TIMEOUT_US)
                if (index >= 0) {
                    if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0 && info.size > 0) {
                        val packet = ByteArray(info.size)
                        encoder.getOutputBuffer(index)!!.apply { position(info.offset); get(packet) }
                        packets.add(packet)
                    }
                    encoder.releaseOutputBuffer(index, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                }
            }
        } finally {
            encoder.release()
        }
        return packets
    }
}
