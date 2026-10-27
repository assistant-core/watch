package com.assistantcore.watch.protocol

import kotlinx.serialization.SerialName
import kotlinx.serialization.SerializationException
import kotlinx.serialization.Serializable

/** The watch contract version this app speaks (protocol/CONTRACT.md). */
const val CONTRACT_VERSION = 1

// ── Pairing (RFC 8628) ──────────────────────────────────────────

@Serializable
data class PairInitRequest(
    val board: String?,
    val alias: String?,
    @SerialName("app_version") val appVersion: String?,
    @SerialName("os_version") val osVersion: String?,
)

@Serializable
data class PairInitResponse(
    @SerialName("device_code") val deviceCode: String,
    @SerialName("user_code") val userCode: String,
    @SerialName("expires_in") val expiresIn: Int,
    val interval: Int,
)

@Serializable
data class PairTokenRequest(@SerialName("device_code") val deviceCode: String)

/** What /device/pair/token hands out once; the watch keeps it in its secure store. */
@Serializable
data class DeviceCredential(
    @SerialName("device_id") val deviceId: String,
    @SerialName("device_secret") val deviceSecret: String,
    @SerialName("assistant_id") val assistantId: String,
)

@Serializable
private data class OAuthError(val error: String? = null)

sealed interface PairTokenResult {
    data class Paired(val credential: DeviceCredential) : PairTokenResult
    data object Pending : PairTokenResult
    data object Expired : PairTokenResult
}

/**
 * Map a /device/pair/token reply. Anything that is neither a credential nor
 * `expired_token` (429, 5xx, network errors) counts as still pending.
 */
fun parsePairToken(status: Int, body: String?): PairTokenResult {
    if (body == null) return PairTokenResult.Pending
    return try {
        when (status) {
            200 -> PairTokenResult.Paired(WireJson.decodeFromString<DeviceCredential>(body))
            400 -> if (WireJson.decodeFromString<OAuthError>(body).error == "expired_token") {
                PairTokenResult.Expired
            } else {
                PairTokenResult.Pending
            }
            else -> PairTokenResult.Pending
        }
    } catch (_: SerializationException) {
        PairTokenResult.Pending
    } catch (_: IllegalArgumentException) {
        PairTokenResult.Pending
    }
}

// ── Voice token ─────────────────────────────────────────────────

@Serializable
data class SessionToken(
    val token: String,
    @SerialName("expires_in") val expiresIn: Long,
    @SerialName("websocket_url") val websocketUrl: String,
    @SerialName("assistant_id") val assistantId: String,
)

sealed interface SessionTokenResult {
    data class Issued(val token: SessionToken) : SessionTokenResult

    /** 401: the device is gone. Forget the credential and pair again. */
    data object Unpaired : SessionTokenResult

    /** 403: the owner lost access to the assistant. Keep the credential. */
    data object Forbidden : SessionTokenResult
    data object Failed : SessionTokenResult
}

fun parseSessionToken(status: Int, body: String?): SessionTokenResult = when (status) {
    200 -> try {
        SessionTokenResult.Issued(WireJson.decodeFromString<SessionToken>(body.orEmpty()))
    } catch (_: SerializationException) {
        SessionTokenResult.Failed
    } catch (_: IllegalArgumentException) {
        SessionTokenResult.Failed
    }
    401 -> SessionTokenResult.Unpaired
    403 -> SessionTokenResult.Forbidden
    else -> SessionTokenResult.Failed
}

// ── Voice WebSocket ─────────────────────────────────────────────

/** How the server sends reply audio. Uplink is always PCM16 at 16 kHz. */
enum class OutputFormat(val wire: String, val sampleRate: Int) {
    // PCM costs ~256 kbps at 16 kHz, so ask for the lower rate.
    PCM("pcm", 16000),

    // Opus is ~32 kbps at either rate, so ask for the better one.
    OPUS("opus", 24000),
}

const val UPLINK_SAMPLE_RATE = 16000
const val FRAME_DURATION_MS = 60

/** One 60 ms PCM16 mono frame at 16 kHz. */
const val UPLINK_FRAME_BYTES = UPLINK_SAMPLE_RATE / 1000 * FRAME_DURATION_MS * 2

@Serializable
data class AudioParams(
    val format: String,
    @SerialName("sample_rate") val sampleRate: Int,
    val channels: Int,
    @SerialName("frame_duration") val frameDuration: Int,
    @SerialName("output_format") val outputFormat: String? = null,
)

@Serializable
data class Features(val mcp: Boolean, val contract: Int? = null)

@Serializable
data class Hello(
    val type: String,
    @SerialName("audio_params") val audioParams: AudioParams,
    val features: Features,
)

fun hello(output: OutputFormat) = Hello(
    type = "hello",
    audioParams = AudioParams(
        format = "pcm",
        sampleRate = output.sampleRate,
        channels = 1,
        frameDuration = FRAME_DURATION_MS,
        outputFormat = output.wire,
    ),
    features = Features(mcp = false, contract = CONTRACT_VERSION),
)

@Serializable
data class Listen(
    val type: String,
    val state: String,
    val mode: String,
    @SerialName("session_id") val sessionId: String?,
)

/** Start a turn in `auto` mode: the server's VAD ends it when the user stops talking. */
fun listenStart(sessionId: String?) = Listen("listen", "start", "auto", sessionId)

fun listenStop(sessionId: String?) = Listen("listen", "stop", "auto", sessionId)

@Serializable
data class Abort(
    val type: String,
    @SerialName("session_id") val sessionId: String?,
    val reason: String,
)

fun abort(sessionId: String?) = Abort("abort", sessionId, "user_requested")

/** Any JSON message from the server; fields a type doesn't use stay null. */
@Serializable
data class ServerMessage(
    val type: String,
    val state: String? = null,
    val text: String? = null,
    val code: String? = null,
    val message: String? = null,
    // Set on the `llm` message that only carries the reply's emoji.
    val emotion: String? = null,
    @SerialName("session_id") val sessionId: String? = null,
    @SerialName("audio_params") val audioParams: AudioParams? = null,
    val features: Features? = null,
)

/** Null for anything that isn't a JSON object with a `type`. */
fun parseServerMessage(text: String): ServerMessage? = try {
    WireJson.decodeFromString<ServerMessage>(text)
} catch (_: SerializationException) {
    null
} catch (_: IllegalArgumentException) {
    null
}

/**
 * The reply format the server settled on in its hello, or null if it serves
 * another contract version or a format we can't play.
 */
fun replyFormat(hello: ServerMessage): Pair<OutputFormat, Int>? {
    if (hello.features?.contract != CONTRACT_VERSION) return null
    val params = hello.audioParams ?: return null
    val format = OutputFormat.entries.firstOrNull { it.wire == params.format } ?: return null
    return format to params.sampleRate
}
