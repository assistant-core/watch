package com.assistantcore.watch.audio

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder

class OpusHeaderTest {

    @Test
    fun `OpusHead follows RFC 7845`() {
        val head = ByteBuffer.wrap(opusHead(channels = 1, inputSampleRate = 24000)).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(19, head.remaining())
        val magic = ByteArray(8).also { head.get(it) }
        assertArrayEquals("OpusHead".toByteArray(), magic)
        assertEquals(1, head.get().toInt()) // version
        assertEquals(1, head.get().toInt()) // channels
        assertEquals(OPUS_PRE_SKIP, head.getShort().toInt())
        assertEquals(24000, head.getInt())
        assertEquals(0, head.getShort().toInt()) // gain
        assertEquals(0, head.get().toInt()) // mapping family
    }

    @Test
    fun `codec delay and pre-roll are little-endian nanoseconds`() {
        assertEquals(6_500_000L, ByteBuffer.wrap(opusCodecDelay()).order(ByteOrder.LITTLE_ENDIAN).getLong())
        assertEquals(80_000_000L, ByteBuffer.wrap(opusSeekPreroll()).order(ByteOrder.LITTLE_ENDIAN).getLong())
    }
}
