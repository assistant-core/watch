package com.assistantcore.watch.audio

import android.Manifest
import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.util.Log
import androidx.annotation.RequiresPermission
import com.assistantcore.watch.protocol.UPLINK_FRAME_BYTES
import com.assistantcore.watch.protocol.UPLINK_SAMPLE_RATE
import java.util.concurrent.atomic.AtomicBoolean

private const val TAG = "Recorder"

/** Streams the mic as 60 ms PCM16 frames at 16 kHz on its own thread. */
class Recorder {
    // One flag per start(), so a capture thread still blocked in read() after a
    // stop() never sees the next start() as its own.
    private var running: AtomicBoolean? = null

    /** Start capture; [onFrame] runs on the capture thread. False if the mic can't be opened. */
    @RequiresPermission(Manifest.permission.RECORD_AUDIO)
    fun start(onFrame: (ByteArray) -> Unit): Boolean {
        if (running != null) return true
        val record = open() ?: return false
        val flag = AtomicBoolean(true)
        running = flag
        Thread({ capture(record, flag, onFrame) }, "mic").start()
        return true
    }

    /** Stop capture. At most a frame already being handed over still reaches the callback. */
    fun stop() {
        running?.set(false)
        running = null
    }

    @SuppressLint("MissingPermission")
    private fun open(): AudioRecord? {
        val minBuffer = AudioRecord.getMinBufferSize(
            UPLINK_SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        if (minBuffer <= 0) return null
        val record = AudioRecord(
            // Tuned for speech recognition: no AGC or noise suppression that would
            // colour what the server's VAD and ASR hear.
            MediaRecorder.AudioSource.VOICE_RECOGNITION,
            UPLINK_SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
            maxOf(minBuffer, UPLINK_FRAME_BYTES * 4),
        )
        if (record.state != AudioRecord.STATE_INITIALIZED) {
            record.release()
            return null
        }
        return record
    }

    private fun capture(record: AudioRecord, running: AtomicBoolean, onFrame: (ByteArray) -> Unit) {
        try {
            record.startRecording()
            while (running.get()) {
                val frame = ByteArray(UPLINK_FRAME_BYTES)
                var filled = 0
                while (running.get() && filled < frame.size) {
                    val read = record.read(frame, filled, frame.size - filled)
                    if (read < 0) {
                        Log.w(TAG, "read failed: $read")
                        return
                    }
                    filled += read
                }
                // Checked again here: stop() may have come while read() blocked.
                if (running.get()) onFrame(frame)
            }
        } finally {
            record.stop()
            record.release()
        }
    }
}
