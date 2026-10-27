package com.assistantcore.watch.net

import com.assistantcore.watch.protocol.DeviceCredential
import com.assistantcore.watch.protocol.SessionToken
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.ReceiveChannel
import okhttp3.HttpUrl.Companion.toHttpUrl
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

/** One voice WebSocket. Events arrive on [events] in order; the last one is [SocketEvent.Closed]. */
class VoiceSocket(http: OkHttpClient, token: SessionToken, credential: DeviceCredential) {
    private val channel = Channel<SocketEvent>(Channel.UNLIMITED)
    val events: ReceiveChannel<SocketEvent> = channel

    private val socket: WebSocket

    init {
        // OkHttp's HttpUrl takes http(s) only; it maps them back to ws(s) when it connects.
        val url = token.websocketUrl.replaceFirst(Regex("^ws"), "http").toHttpUrl().newBuilder()
            .addQueryParameter("device-id", credential.deviceId)
            .addQueryParameter("assistant-id", token.assistantId)
            .build()
        val request = Request.Builder()
            .url(url)
            .header("Authorization", "Bearer ${token.token}")
            .build()
        socket = http.newWebSocket(request, Listener())
    }

    fun send(text: String) = socket.send(text)

    fun send(bytes: ByteArray) = socket.send(bytes.toByteString())

    fun close() {
        socket.close(1000, null)
    }

    private inner class Listener : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) {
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
