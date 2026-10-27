package com.assistantcore.watch.audio

import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Encoder lookahead of libopus at 48 kHz; the server's stream carries no header saying otherwise. */
const val OPUS_PRE_SKIP = 312

private const val SEEK_PREROLL_NS = 80_000_000L

/** The 19-byte RFC 7845 identification header MediaCodec takes as csd-0. */
fun opusHead(channels: Int, inputSampleRate: Int, preSkip: Int = OPUS_PRE_SKIP): ByteArray =
    ByteBuffer.allocate(19).order(ByteOrder.LITTLE_ENDIAN)
        .put("OpusHead".toByteArray(Charsets.US_ASCII))
        .put(1) // version
        .put(channels.toByte())
        .putShort(preSkip.toShort())
        .putInt(inputSampleRate)
        .putShort(0) // output gain
        .put(0) // channel mapping family
        .array()

/** csd-1: codec delay in nanoseconds (pre-skip is counted at 48 kHz). */
fun opusCodecDelay(preSkip: Int = OPUS_PRE_SKIP): ByteArray =
    nanos(preSkip * 1_000_000_000L / 48_000)

/** csd-2: seek pre-roll in nanoseconds. */
fun opusSeekPreroll(): ByteArray = nanos(SEEK_PREROLL_NS)

private fun nanos(value: Long): ByteArray =
    ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putLong(value).array()
