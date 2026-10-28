package com.assistantcore.watch.audio

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.media.MediaCodec
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.SystemClock
import android.util.Log
import com.assistantcore.watch.protocol.FRAME_DURATION_MS
import com.assistantcore.watch.protocol.OutputFormat
import java.nio.ByteBuffer
import java.util.concurrent.LinkedBlockingQueue

private const val TAG = "ReplyPlayer"
private const val CODEC_TIMEOUT_US = 10_000L
private const val DRAIN_TIMEOUT_MS = 5_000L
private val END = ByteArray(0)

/** True if this watch has an Opus decoder for the reply stream. */
fun hasOpusDecoder(): Boolean = MediaCodecList(MediaCodecList.REGULAR_CODECS)
    .findDecoderForFormat(opusFormat(OutputFormat.OPUS.sampleRate)) != null

private fun opusFormat(sampleRate: Int): MediaFormat =
    MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, sampleRate, 1)

/** A started decoder for the server's mono Opus stream, which carries no header of its own. */
internal fun startOpusDecoder(sampleRate: Int): MediaCodec {
    val codec = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_AUDIO_OPUS)
    try {
        codec.configure(
            opusFormat(sampleRate).apply {
                setByteBuffer("csd-0", ByteBuffer.wrap(opusHead(channels = 1, inputSampleRate = sampleRate)))
                setByteBuffer("csd-1", ByteBuffer.wrap(opusCodecDelay()))
                setByteBuffer("csd-2", ByteBuffer.wrap(opusSeekPreroll()))
            },
            null,
            null,
            0,
        )
        codec.start()
    } catch (e: Exception) {
        codec.release()
        throw e
    }
    return codec
}

/**
 * Plays one reply, the frames of its `output_audio.started` … `stopped`
 * blocks, on its own thread. Build a new one for every reply.
 *
 * [onDone] runs on the player thread once the last sample has played or the
 * reply was cancelled; [onFailed] runs there if the audio can't be decoded or played.
 */
class ReplyPlayer(
    private val format: OutputFormat,
    private val sampleRate: Int,
    private val onDone: () -> Unit,
    private val onFailed: () -> Unit,
) {
    private val queue = LinkedBlockingQueue<ByteArray>()

    @Volatile
    private var cancelled = false
    private var track: AudioTrack? = null
    private var framesWritten = 0L

    init {
        Thread(::run, "reply").start()
    }

    fun play(frame: ByteArray) {
        if (frame.isNotEmpty()) queue.add(frame)
    }

    /** No more frames: play what's queued, then finish. */
    fun finish() {
        queue.add(END)
    }

    /** Stop now and drop what's queued. */
    fun cancel() {
        cancelled = true
        queue.clear()
        queue.add(END)
    }

    private fun run() {
        try {
            when (format) {
                OutputFormat.PCM -> playPcm()
                OutputFormat.OPUS -> playOpus()
            }
            if (!cancelled) drain()
        } catch (e: Exception) {
            // MediaCodec and AudioTrack report trouble as IllegalStateException,
            // MediaCodec.CodecException, IOException or IllegalArgumentException.
            Log.w(TAG, "Reply playback failed", e)
            if (!cancelled) onFailed()
        } finally {
            track?.run {
                if (cancelled) {
                    pause()
                    flush()
                }
                release()
            }
            onDone()
        }
    }

    private fun playPcm() {
        while (true) {
            val frame = queue.take()
            if (frame === END || cancelled) return
            write(frame, frame.size, sampleRate, 1)
        }
    }

    private fun playOpus() {
        val codec = startOpusDecoder(sampleRate)
        try {
            decode(codec)
        } finally {
            codec.release()
        }
    }

    private fun decode(codec: MediaCodec) {
        val info = MediaCodec.BufferInfo()
        var presentationUs = 0L
        var inputDone = false
        while (!cancelled) {
            if (!inputDone) {
                val packet = queue.take()
                if (cancelled) return
                val index = dequeueInput(codec) ?: return
                if (packet === END) {
                    codec.queueInputBuffer(index, 0, 0, presentationUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                    inputDone = true
                } else {
                    codec.getInputBuffer(index)!!.apply { clear(); put(packet) }
                    codec.queueInputBuffer(index, 0, packet.size, presentationUs, 0)
                    presentationUs += FRAME_DURATION_MS * 1000L
                }
            }
            // Take all the output that's ready; after end of stream, wait for the rest.
            while (!cancelled) {
                val index = codec.dequeueOutputBuffer(info, if (inputDone) CODEC_TIMEOUT_US else 0)
                when {
                    index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> openTrack(codec.outputFormat)
                    index >= 0 -> {
                        if (info.size > 0) {
                            if (track == null) openTrack(codec.outputFormat)
                            val pcm = ByteArray(info.size)
                            codec.getOutputBuffer(index)!!.apply { position(info.offset); get(pcm) }
                            write(pcm, pcm.size, null, null)
                        }
                        codec.releaseOutputBuffer(index, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
                    }
                    index == MediaCodec.INFO_TRY_AGAIN_LATER && !inputDone -> break
                }
            }
        }
    }

    private fun dequeueInput(codec: MediaCodec): Int? {
        while (!cancelled) {
            val index = codec.dequeueInputBuffer(CODEC_TIMEOUT_US)
            if (index >= 0) return index
        }
        return null
    }

    /** The decoder says what it outputs (Android's Opus decoder resamples to 48 kHz). */
    private fun openTrack(output: MediaFormat) {
        track?.release()
        track = null
        framesWritten = 0
        openTrack(output.getInteger(MediaFormat.KEY_SAMPLE_RATE), output.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
    }

    private fun write(pcm: ByteArray, size: Int, rate: Int?, channels: Int?) {
        val out = track ?: openTrack(rate!!, channels!!)
        var offset = 0
        while (offset < size && !cancelled) {
            val written = out.write(pcm, offset, size - offset, AudioTrack.WRITE_BLOCKING)
            check(written >= 0) { "AudioTrack.write failed: $written" }
            offset += written
        }
        framesWritten += offset / (2 * out.channelCount)
    }

    private fun openTrack(rate: Int, channels: Int): AudioTrack {
        val channelMask = if (channels == 1) AudioFormat.CHANNEL_OUT_MONO else AudioFormat.CHANNEL_OUT_STEREO
        val minBuffer = AudioTrack.getMinBufferSize(rate, channelMask, AudioFormat.ENCODING_PCM_16BIT)
        return AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ASSISTANT)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(rate)
                    .setChannelMask(channelMask)
                    .build(),
            )
            .setTransferMode(AudioTrack.MODE_STREAM)
            .setBufferSizeInBytes(maxOf(minBuffer, rate / 1000 * FRAME_DURATION_MS * 2 * channels * 4))
            .build()
            .also {
                it.play()
                track = it
            }
    }

    /** Let the last buffered samples play out before the track is released. */
    private fun drain() {
        val out = track ?: return
        // stop() plays what's buffered, but the head reads 0 from then on, so wait
        // for what was left when it was called.
        val left = (framesWritten - out.playbackHeadPosition).coerceAtLeast(0)
        out.stop()
        val until = SystemClock.elapsedRealtime() + minOf(left * 1000 / out.sampleRate, DRAIN_TIMEOUT_MS)
        while (!cancelled && SystemClock.elapsedRealtime() < until) {
            Thread.sleep(20)
        }
    }
}
