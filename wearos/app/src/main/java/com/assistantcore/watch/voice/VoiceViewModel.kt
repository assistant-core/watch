package com.assistantcore.watch.voice

import android.Manifest
import android.content.pm.PackageManager
import androidx.annotation.StringRes
import androidx.core.content.ContextCompat
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.assistantcore.watch.AppContainer
import com.assistantcore.watch.R
import com.assistantcore.watch.audio.Recorder
import com.assistantcore.watch.audio.ReplyPlayer
import com.assistantcore.watch.audio.hasOpusDecoder
import com.assistantcore.watch.net.SocketEvent
import com.assistantcore.watch.net.VoiceSocket
import com.assistantcore.watch.protocol.OutputFormat
import com.assistantcore.watch.protocol.ServerMessage
import com.assistantcore.watch.protocol.SessionTokenResult
import com.assistantcore.watch.protocol.WireJson
import com.assistantcore.watch.protocol.abort
import com.assistantcore.watch.protocol.hello
import com.assistantcore.watch.protocol.listenStart
import com.assistantcore.watch.protocol.listenStop
import com.assistantcore.watch.protocol.parseServerMessage
import com.assistantcore.watch.protocol.replyFormat
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.encodeToString

/** Where the current turn is. */
enum class Phase { Idle, Connecting, Listening, Thinking, Speaking }

data class VoiceUiState(
    val phase: Phase = Phase.Idle,
    val heard: String = "",
    val reply: String = "",
    @StringRes val notice: Int? = null,
)

// The user said nothing, or the server's VAD missed the end of speech.
private const val LISTEN_LIMIT_MS = 15_000L

// No reply at all; tool calls can take a while.
private const val REPLY_LIMIT_MS = 60_000L

// Close an unused socket well before the server's 120 s idle goodbye,
// which would otherwise speak on the user's wrist.
private const val LINGER_MS = 30_000L

/**
 * Tap to talk, one turn at a time. A tap opens the socket if needed and
 * streams the mic in `auto` mode until the server hears the end of speech;
 * the reply plays, then the watch is idle again.
 */
class VoiceViewModel(private val container: AppContainer) : ViewModel() {
    private val _state = MutableStateFlow(VoiceUiState())
    val state: StateFlow<VoiceUiState> = _state.asStateFlow()

    private val recorder = Recorder()
    private val opusDecoder by lazy { hasOpusDecoder() }

    private var socket: VoiceSocket? = null
    private var socketJob: Job? = null
    private var sessionId: String? = null
    private var reply: Pair<OutputFormat, Int>? = null
    private var opusFailed = false

    // Listen as soon as the server's hello arrives.
    private var listenOnHello = false

    // The user ended this turn: drop whatever the server still sends for it.
    private var aborted = false
    private var player: ReplyPlayer? = null
    private var inReply = false
    private var watchdog: Job? = null
    private var linger: Job? = null

    private val phase get() = _state.value.phase

    fun onTap() {
        when (phase) {
            Phase.Idle -> startTurn()
            Phase.Connecting -> {
                closeSocket()
                endTurn()
            }
            Phase.Listening -> stopListening()
            Phase.Thinking, Phase.Speaking -> abortTurn()
        }
    }

    fun onMicDenied() {
        _state.update { it.copy(notice = R.string.error_mic_permission) }
    }

    /** The app left the screen: end the turn and hang up. */
    fun onStop() {
        if (phase != Phase.Idle) abortTurn()
        closeSocket()
    }

    fun forget() {
        endTurn()
        closeSocket()
        viewModelScope.launch { container.credentials.clear() }
    }

    override fun onCleared() {
        endTurn()
        closeSocket()
    }

    // ── Turn ───────────────────────────────────────────────────

    private fun startTurn() {
        linger?.cancel()
        _state.value = VoiceUiState(phase = Phase.Connecting)
        aborted = false
        container.audio.requestFocus(onLost = ::onFocusLost)
        listenOnHello = true
        when {
            reply != null -> beginListening()
            socket == null -> connect()
        }
    }

    private fun beginListening() {
        listenOnHello = false
        val s = socket ?: return
        if (ContextCompat.checkSelfPermission(container.context, Manifest.permission.RECORD_AUDIO) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            endTurn(R.string.error_mic_permission)
            return
        }
        // listen start first: the server clears its audio buffer on it.
        s.send(WireJson.encodeToString(listenStart(sessionId)))
        if (!recorder.start { s.send(it) }) {
            abortTurn(R.string.error_mic_unavailable)
            return
        }
        _state.update { it.copy(phase = Phase.Listening) }
        startWatchdog(LISTEN_LIMIT_MS) { stopListening() }
    }

    /** The user is done talking (or the listen limit hit): send what we have. */
    private fun stopListening() {
        recorder.stop()
        socket?.send(WireJson.encodeToString(listenStop(sessionId)))
        thinking()
    }

    private fun thinking() {
        _state.update { it.copy(phase = Phase.Thinking) }
        startWatchdog(REPLY_LIMIT_MS) { abortTurn(R.string.error_no_reply) }
    }

    private fun abortTurn(@StringRes notice: Int? = null) {
        aborted = true
        socket?.send(WireJson.encodeToString(abort(sessionId)))
        endTurn(notice)
    }

    private fun endTurn(@StringRes notice: Int? = null) {
        listenOnHello = false
        recorder.stop()
        watchdog?.cancel()
        inReply = false
        player?.cancel()
        player = null
        container.audio.abandonFocus()
        _state.update { it.copy(phase = Phase.Idle, notice = notice ?: it.notice) }
        if (socket != null) {
            linger?.cancel()
            linger = viewModelScope.launch {
                delay(LINGER_MS)
                closeSocket()
            }
        }
    }

    private fun onFocusLost() {
        if (phase != Phase.Idle) abortTurn()
    }

    private fun startWatchdog(limitMs: Long, onTimeout: () -> Unit) {
        watchdog?.cancel()
        watchdog = viewModelScope.launch {
            delay(limitMs)
            onTimeout()
        }
    }

    // ── Socket ─────────────────────────────────────────────────

    private fun connect() {
        val output = if (opusDecoder && !opusFailed) OutputFormat.OPUS else OutputFormat.PCM
        socketJob = viewModelScope.launch {
            val credential = container.credentials.credential.first() ?: return@launch
            when (val result = container.api.sessionToken(credential)) {
                is SessionTokenResult.Issued -> {
                    val s = VoiceSocket(container.http, result.token, credential)
                    socket = s
                    listen(s, output)
                }
                SessionTokenResult.Unpaired -> forget()
                SessionTokenResult.Forbidden -> endTurn(R.string.error_no_access)
                SessionTokenResult.Failed -> endTurn(R.string.error_no_connection)
            }
        }
    }

    private suspend fun listen(s: VoiceSocket, output: OutputFormat) {
        for (event in s.events) {
            when (event) {
                SocketEvent.Open -> s.send(WireJson.encodeToString(hello(output)))
                is SocketEvent.Text -> parseServerMessage(event.text)?.let(::onMessage)
                is SocketEvent.Binary -> if (inReply) player?.play(event.bytes)
                is SocketEvent.Closed -> onClosed()
            }
        }
    }

    private fun closeSocket() {
        linger?.cancel()
        socketJob?.cancel()
        socketJob = null
        socket?.close()
        socket = null
        sessionId = null
        reply = null
    }

    private fun onClosed() {
        socket = null
        socketJob = null
        sessionId = null
        reply = null
        if (phase != Phase.Idle) endTurn(_state.value.notice ?: R.string.error_connection_lost)
    }

    private fun onMessage(message: ServerMessage) {
        if (aborted && message.type in setOf("stt", "tts", "llm")) return
        when (message.type) {
            "hello" -> {
                val format = replyFormat(message)
                if (format == null) {
                    closeSocket()
                    endTurn(R.string.error_server_too_old)
                    return
                }
                reply = format
                sessionId = message.sessionId
                if (listenOnHello) beginListening()
            }
            "stt" -> {
                // Stop the uplink now: a watch speaker sits millimetres from its
                // mic, and the server would hear the reply as the user barging in.
                recorder.stop()
                _state.update { it.copy(heard = message.text.orEmpty()) }
                if (phase == Phase.Listening) thinking()
            }
            "tts" -> onTts(message)
            "llm" -> if (message.emotion == null && !message.text.isNullOrBlank()) {
                _state.update { it.copy(reply = message.text) }
                // A reply with nothing to speak ends the turn here.
                if (phase == Phase.Thinking) endTurn()
            }
            "error" -> onError(message.code)
        }
    }

    private fun onTts(message: ServerMessage) {
        when (message.state) {
            "start" -> {
                if (phase != Phase.Listening && phase != Phase.Thinking) return
                recorder.stop()
                watchdog?.cancel()
                inReply = true
                player?.cancel()
                player = startPlayer()
                _state.update { it.copy(phase = Phase.Speaking, reply = "") }
            }
            "sentence_start" -> message.text?.takeIf { it.isNotBlank() }?.let { text ->
                _state.update { it.copy(reply = if (it.reply.isEmpty()) text else "${it.reply} $text") }
            }
            "stop" -> {
                inReply = false
                val p = player
                if (p != null) p.finish() else if (phase == Phase.Speaking) endTurn()
            }
        }
    }

    /** A player for this reply, or null when the watch has nowhere to play it (text only). */
    private fun startPlayer(): ReplyPlayer? {
        val (format, rate) = reply ?: return null
        if (!container.audio.canPlay()) return null
        lateinit var p: ReplyPlayer
        p = ReplyPlayer(
            format,
            rate,
            onDone = {
                viewModelScope.launch {
                    if (player === p) {
                        player = null
                        if (phase == Phase.Speaking) endTurn()
                    }
                }
            },
            onFailed = {
                viewModelScope.launch {
                    if (player !== p) return@launch
                    // The session can't change format, so the next one asks for PCM.
                    if (format == OutputFormat.OPUS) opusFailed = true
                    abortTurn(R.string.error_playback)
                    closeSocket()
                }
            },
        )
        return p
    }

    private fun onError(code: String?) {
        when (code) {
            "device_not_bound" -> forget()
            "unauthorized" -> {
                // A fresh token comes with the next connect.
                closeSocket()
                endTurn(R.string.error_session_expired)
            }
            "voice_disabled" -> endTurn(R.string.error_voice_disabled)
            "voice_config_unavailable" -> endTurn(R.string.error_voice_unavailable)
            "insufficient_credits" -> endTurn(R.string.error_out_of_credits)
            "empty_transcription", "voice_asr_failed" -> endTurn(R.string.error_not_heard)
            else -> if (phase != Phase.Idle) endTurn(R.string.error_unknown)
        }
    }
}
