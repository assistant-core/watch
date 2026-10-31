package com.assistantcore.watch.net

import com.assistantcore.watch.protocol.VoiceSessionGrant
import com.assistantcore.watch.protocol.WireJson
import com.assistantcore.watch.protocol.sessionStart
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.ReceiveChannel
import kotlinx.serialization.encodeToString
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString

sealed interface SocketEvent {
    data object Open : SocketEvent
    data class Text(val text: String) : SocketEvent
    class Binary(val bytes: ByteArray) : SocketEvent

    /** The socket is gone. [httpStatus] is set when the upgrade itself was refused. */
    data class Closed(val code: Int?, val httpStatus: Int?) : SocketEvent
}

/**
 * One `/v1/voice` WebSocket, started with the grant's single-use token.
 * Events arrive on [events] in order; the last one is [SocketEvent.Closed].
 */
class VoiceSocket(http: OkHttpClient, private val grant: VoiceSessionGrant) {
    private val channel = Channel<SocketEvent>(Channel.UNLIMITED)
    val events: ReceiveChannel<SocketEvent> = channel

    private val socket: WebSocket

    init {
        // The token goes in session.start, never in the URL or headers.
        socket = http.newWebSocket(Request.Builder().url(grant.websocketUrl).build(), Listener())
    }

    fun send(text: String) = socket.send(text)

    fun send(bytes: ByteArray) = socket.send(bytes.toByteString())

    fun close() {
        socket.close(1000, null)
    }

    private inner class Listener : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) {
            webSocket.send(WireJson.encodeToString(sessionStart(grant.token)))
            channel.trySend(SocketEvent.Open)
        }

        override fun onMessage(webSocket: WebSocket, text: String) {
            channel.trySend(SocketEvent.Text(text))
        }

        override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
            channel.trySend(SocketEvent.Binary(bytes.toByteArray()))
        }

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            webSocket.close(code, null)
        }

        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
            channel.trySend(SocketEvent.Closed(code, null))
            channel.close()
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            channel.trySend(SocketEvent.Closed(null, response?.code))
            channel.close()
        }
    }
}
