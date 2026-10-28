package com.assistantcore.watch.protocol

import kotlinx.serialization.SerialName
import kotlinx.serialization.SerializationException
import kotlinx.serialization.Serializable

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

// ── Voice session ───────────────────────────────────────────────

@Serializable
data class AudioFormat(
    val codec: String,
    @SerialName("sample_rate_hz") val sampleRateHz: Int,
    val channels: Int,
)

/** How the server sends reply audio. Uplink is always PCM16 at 16 kHz. */
enum class OutputFormat(val codec: String, val sampleRate: Int) {
    // PCM costs ~256 kbps at 16 kHz, so ask for the lower rate.
    PCM("pcm_s16le", 16000),

    // Opus is ~32 kbps and always 24 kHz.
    OPUS("opus", 24000),
    ;

    val audioFormat get() = AudioFormat(codec, sampleRate, channels = 1)
}

const val UPLINK_SAMPLE_RATE = 16000
const val FRAME_DURATION_MS = 60

/** One 60 ms PCM16 mono frame at 16 kHz. */
const val UPLINK_FRAME_BYTES = UPLINK_SAMPLE_RATE / 1000 * FRAME_DURATION_MS * 2

@Serializable
data class VoiceSessionRequest(
    val mode: String,
    @SerialName("turn_detection") val turnDetection: String,
    @SerialName("input_audio_format") val inputAudioFormat: AudioFormat,
    @SerialName("output_audio_format") val outputAudioFormat: AudioFormat,
)

/** Tap to talk: the server hears where each turn ends (`server_vad`). */
fun voiceSessionRequest(output: OutputFormat) = VoiceSessionRequest(
    mode = "standard",
    turnDetection = "server_vad",
    inputAudioFormat = AudioFormat("pcm_s16le", UPLINK_SAMPLE_RATE, channels = 1),
    outputAudioFormat = output.audioFormat,
)

@Serializable
data class VoiceSessionGrant(
    val id: String,
    val token: String,
    @SerialName("websocket_url") val websocketUrl: String,
)

@Serializable
private data class ApiError(val code: String? = null)

sealed interface VoiceSessionResult {
    data class Granted(val grant: VoiceSessionGrant) : VoiceSessionResult

    /** 401: the device is gone. Forget the credential and pair again. */
    data object Unpaired : VoiceSessionResult

    /** 404: the server predates this contract. */
    data object ServerTooOld : VoiceSessionResult

    /** Refused with an error [code], such as `VOICE_DISABLED`; the credential stays. */
    data class Refused(val code: String) : VoiceSessionResult
    data object Failed : VoiceSessionResult
}

fun parseVoiceSession(status: Int, body: String?): VoiceSessionResult = try {
    when (status) {
        201 -> VoiceSessionResult.Granted(WireJson.decodeFromString<VoiceSessionGrant>(body.orEmpty()))
        401 -> VoiceSessionResult.Unpaired
        404 -> VoiceSessionResult.ServerTooOld
        else -> body?.let { WireJson.decodeFromString<ApiError>(it).code }
            ?.let(VoiceSessionResult::Refused)
            ?: VoiceSessionResult.Failed
    }
} catch (_: SerializationException) {
    VoiceSessionResult.Failed
} catch (_: IllegalArgumentException) {
    VoiceSessionResult.Failed
}

// ── Voice WebSocket (/v1/voice) ─────────────────────────────────

@Serializable
data class ClientEvent(val type: String, val token: String? = null)

/** The first message on the socket. */
fun sessionStart(token: String) = ClientEvent("session.start", token)

/** In `server_vad`, sent once per session: input then stays open. */
val INPUT_AUDIO_START = ClientEvent("input_audio.start")

val RESPONSE_CANCEL = ClientEvent("response.cancel")

@Serializable
data class VoiceError(val code: String, val message: String? = null)

/** Any JSON event from the server; fields a type doesn't use stay null. */
@Serializable
data class ServerEvent(
    val type: String,
    @SerialName("session_id") val sessionId: String? = null,
    @SerialName("response_id") val responseId: String? = null,
    val status: String? = null,
    val text: String? = null,
    val transcript: String? = null,
    val error: VoiceError? = null,
)

/** Null for anything that isn't a JSON object with a `type`. */
fun parseServerEvent(text: String): ServerEvent? = try {
    WireJson.decodeFromString<ServerEvent>(text)
} catch (_: SerializationException) {
    null
} catch (_: IllegalArgumentException) {
    null
}
