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
import com.assistantcore.watch.protocol.ClientEvent
import com.assistantcore.watch.protocol.INPUT_AUDIO_START
import com.assistantcore.watch.protocol.OutputFormat
import com.assistantcore.watch.protocol.RESPONSE_CANCEL
import com.assistantcore.watch.protocol.ServerEvent
import com.assistantcore.watch.protocol.VoiceSessionResult
import com.assistantcore.watch.protocol.WireJson
import com.assistantcore.watch.protocol.parseServerEvent
import com.assistantcore.watch.protocol.voiceSessionRequest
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

// The session grant and the socket's session.start.
private const val CONNECT_LIMIT_MS = 15_000L

// Hang up an unused session well before the server's two-minute idle timeout.
private const val LINGER_MS = 30_000L

/**
 * Tap to talk, one turn at a time, over a `/v1/voice` session in `server_vad` turn
 * detection. A tap opens the session if needed and streams the mic until the
 * server hears the end of speech; the reply plays, then the watch is idle again.
 */
class VoiceViewModel(private val container: AppContainer) : ViewModel() {
    private val _state = MutableStateFlow(VoiceUiState())
    val state: StateFlow<VoiceUiState> = _state.asStateFlow()

    private val recorder = Recorder()
    private val opusDecoder by lazy { hasOpusDecoder() }

    private var socket: VoiceSocket? = null
    private var socketJob: Job? = null
    private var output: OutputFormat? = null
    private var opusFailed = false

    // session.created arrived and input is open: a turn only streams the mic.
    private var ready = false

    // Listen as soon as the session is ready.
    private var listenOnReady = false

    // The response this turn plays; events of any other are dropped.
    private var response: String? = null

    // The user cancelled a turn before its response.created arrived.
    private var cancelNextResponse = false
    private var responseDone = false
    private var player: ReplyPlayer? = null
    private var inReply = false
    private var watchdog: Job? = null
    private var linger: Job? = null

    private val phase get() = _state.value.phase

    fun onTap() {
        if (phase == Phase.Idle) startTurn() else abortTurn()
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
        response = null
        responseDone = false
        container.audio.requestFocus(onLost = ::onFocusLost)
        listenOnReady = true
        when {
            ready -> beginListening()
            socket == null -> connect()
        }
    }

    private fun beginListening() {
        listenOnReady = false
        val s = socket ?: return
        if (ContextCompat.checkSelfPermission(container.context, Manifest.permission.RECORD_AUDIO) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            endTurn(R.string.error_mic_permission)
            return
        }
        if (!recorder.start { s.send(it) }) {
            endTurn(R.string.error_mic_unavailable)
            return
        }
        _state.update { it.copy(phase = Phase.Listening) }
        startWatchdog(LISTEN_LIMIT_MS) { abortTurn(R.string.error_not_heard) }
    }

    private fun thinking() {
        _state.update { it.copy(phase = Phase.Thinking) }
        startWatchdog(REPLY_LIMIT_MS) { abortTurn(R.string.error_no_reply) }
    }

    private fun abortTurn(@StringRes notice: Int? = null) {
        if (phase == Phase.Connecting || phase == Phase.Listening) {
            // `server_vad` takes no commit: speech cut off here would start the next turn.
            closeSocket()
        } else {
            if (response == null) cancelNextResponse = true
            response = null
            send(RESPONSE_CANCEL)
        }
        endTurn(notice)
    }

    private fun endTurn(@StringRes notice: Int? = null) {
        listenOnReady = false
        recorder.stop()
        watchdog?.cancel()
        response = null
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

    // ── Session ────────────────────────────────────────────────

    private fun connect() {
        val format = if (opusDecoder && !opusFailed) OutputFormat.OPUS else OutputFormat.PCM
        startWatchdog(CONNECT_LIMIT_MS) { abortTurn(R.string.error_no_connection) }
        socketJob = viewModelScope.launch {
            val credential = container.credentials.credential.first() ?: return@launch
            when (val result = container.api.voiceSession(credential, voiceSessionRequest(format))) {
                is VoiceSessionResult.Granted -> {
                    val s = VoiceSocket(container.http, result.grant)
                    socket = s
                    output = format
                    listen(s)
                }
                VoiceSessionResult.Unpaired -> forget()
                VoiceSessionResult.ServerTooOld -> endTurn(R.string.error_server_too_old)
                is VoiceSessionResult.Refused -> endTurn(noticeFor(result.code))
                VoiceSessionResult.Failed -> endTurn(R.string.error_no_connection)
            }
        }
    }

    private suspend fun listen(s: VoiceSocket) {
        for (event in s.events) {
            when (event) {
                // The socket sends session.start itself.
                SocketEvent.Open -> Unit
                is SocketEvent.Text -> parseServerEvent(event.text)?.let(::onEvent)
                is SocketEvent.Binary -> if (inReply) player?.play(event.bytes)
                is SocketEvent.Closed -> onClosed(event.code)
            }
        }
    }

    private fun send(event: ClientEvent) {
        socket?.send(WireJson.encodeToString(event))
    }

    private fun closeSocket() {
        linger?.cancel()
        socketJob?.cancel()
        socketJob = null
        socket?.close()
        resetSession()
    }

    private fun resetSession() {
        socket = null
        output = null
        ready = false
        cancelNextResponse = false
    }

    private fun onClosed(code: Int?) {
        socketJob = null
        resetSession()
        when {
            phase == Phase.Idle -> Unit
            // The assistant ended the conversation: the reply plays out.
            code == 1000 && responseDone -> Unit
            else -> endTurn(_state.value.notice ?: R.string.error_connection_lost)
        }
    }

    private fun onEvent(event: ServerEvent) {
        val type = event.type
        if (type.startsWith("output_audio.") || (type.startsWith("response.") && type != "response.created")) {
            if (event.responseId == null || event.responseId != response) return
        }
        when (type) {
            "session.created" -> {
                send(INPUT_AUDIO_START)
                ready = true
                if (listenOnReady) beginListening()
            }
            "input_audio.speech_stopped" -> {
                // Stop the uplink now: a watch speaker sits millimetres from its
                // mic, and the server would hear the reply as the user barging in.
                recorder.stop()
                if (phase == Phase.Listening) thinking()
            }
            "transcript.completed" -> _state.update { it.copy(heard = event.transcript.orEmpty()) }
            "response.created" -> when {
                cancelNextResponse -> {
                    // The cancel may have come before the server had a response to cancel.
                    cancelNextResponse = false
                    send(RESPONSE_CANCEL)
                }
                phase == Phase.Listening || phase == Phase.Thinking -> response = event.responseId
            }
            "output_audio.started" -> onAudioStarted()
            "output_audio.sentence_start" -> event.text?.takeIf { it.isNotBlank() }?.let { text ->
                _state.update { it.copy(reply = if (it.reply.isEmpty()) text else "${it.reply} $text") }
            }
            "output_audio.stopped" -> inReply = false
            "response.completed" -> onCompleted(event)
            "error" -> onError(event.error?.code)
        }
    }

    private fun onAudioStarted() {
        recorder.stop()
        watchdog?.cancel()
        inReply = true
        // Music after the speech is a second block of the same reply, on the same player.
        if (phase != Phase.Speaking) {
            player = startPlayer()
            _state.update { it.copy(phase = Phase.Speaking, reply = "") }
        }
    }

    private fun onCompleted(event: ServerEvent) {
        response = null
        responseDone = true
        inReply = false
        if (phase == Phase.Idle) return
        event.text?.takeIf { it.isNotBlank() && _state.value.reply.isEmpty() }?.let { text ->
            _state.update { it.copy(reply = text) }
        }
        // The turn ends once the reply has played out; with nothing to play, now.
        player?.finish() ?: endTurn()
    }

    /** A player for this reply, or null when the watch has nowhere to play it (text only). */
    private fun startPlayer(): ReplyPlayer? {
        val format = output ?: return null
        if (!container.audio.canPlay()) return null
        lateinit var p: ReplyPlayer
        p = ReplyPlayer(
            format,
            format.sampleRate,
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
            "INVALID_SESSION_TOKEN" -> {
                closeSocket()
                endTurn(R.string.error_session_expired)
            }
            // On ASSISTANT_ACCESS_DENIED the next grant tells: a 401 there means pair again.
            "ASSISTANT_ACCESS_DENIED", "VOICE_DISABLED", "ASSISTANT_INACTIVE" -> {
                closeSocket()
                endTurn(noticeFor(code))
            }
            // A new session starts a new conversation.
            "CONTEXT_TOO_LARGE" -> {
                closeSocket()
                endTurn(noticeFor(code))
            }
            // The session ended quietly; the next tap opens another.
            "IDLE_TIMEOUT" -> Unit
            else -> if (phase != Phase.Idle) endTurn(noticeFor(code))
        }
    }
}

/** What to tell the user about an error code from the server. */
@StringRes
private fun noticeFor(code: String?): Int = when (code) {
    "ASSISTANT_ACCESS_DENIED" -> R.string.error_no_access
    "VOICE_DISABLED" -> R.string.error_voice_disabled
    "ASSISTANT_INACTIVE", "UPSTREAM_UNAVAILABLE" -> R.string.error_voice_unavailable
    "INSUFFICIENT_CREDITS" -> R.string.error_out_of_credits
    "NO_SPEECH" -> R.string.error_not_heard
    "CONTEXT_TOO_LARGE" -> R.string.error_conversation_too_long
    else -> R.string.error_unknown
}
