package com.assistantcore.watch.net

import com.assistantcore.watch.protocol.DeviceCredential
import com.assistantcore.watch.protocol.PairInitRequest
import com.assistantcore.watch.protocol.PairInitResponse
import com.assistantcore.watch.protocol.PairTokenRequest
import com.assistantcore.watch.protocol.PairTokenResult
import com.assistantcore.watch.protocol.VoiceSessionRequest
import com.assistantcore.watch.protocol.VoiceSessionResult
import com.assistantcore.watch.protocol.WireJson
import com.assistantcore.watch.protocol.parsePairToken
import com.assistantcore.watch.protocol.parseVoiceSession
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerializationException
import kotlinx.serialization.encodeToString
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException

private val JSON_TYPE = "application/json".toMediaType()

/** The REST half of the watch contract: pairing and voice sessions. */
class ApiClient(private val baseUrl: String, private val http: OkHttpClient) {

    /** Start pairing, or null if the server could not be reached. */
    suspend fun pairInit(request: PairInitRequest): PairInitResponse? {
        val (status, body) = post("/device/pair/init", WireJson.encodeToString(request)) ?: return null
        if (status != 200 || body == null) return null
        return try {
            WireJson.decodeFromString<PairInitResponse>(body)
        } catch (_: SerializationException) {
            null
        }
    }

    suspend fun pairToken(deviceCode: String): PairTokenResult {
        val (status, body) = post("/device/pair/token", WireJson.encodeToString(PairTokenRequest(deviceCode)))
            ?: return PairTokenResult.Pending
        return parsePairToken(status, body)
    }

    suspend fun voiceSession(credential: DeviceCredential, options: VoiceSessionRequest): VoiceSessionResult {
        val request = Request.Builder()
            .url("$baseUrl/voice/device-sessions")
            .header("Device-Id", credential.deviceId)
            .header("Device-Secret", credential.deviceSecret)
            .post(WireJson.encodeToString(options).toRequestBody(JSON_TYPE))
            .build()
        val (status, body) = execute(request) ?: return VoiceSessionResult.Failed
        return parseVoiceSession(status, body)
    }

    private suspend fun post(path: String, json: String): Pair<Int, String?>? =
        execute(Request.Builder().url("$baseUrl$path").post(json.toRequestBody(JSON_TYPE)).build())

    private suspend fun execute(request: Request): Pair<Int, String?>? = withContext(Dispatchers.IO) {
        try {
            http.newCall(request).execute().use { it.code to it.body.string() }
        } catch (_: IOException) {
            null
        }
    }
}
