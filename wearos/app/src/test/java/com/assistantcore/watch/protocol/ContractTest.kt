package com.assistantcore.watch.protocol

import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The examples in protocol/fixtures, which the server checks against the same contract. */
class ContractTest {

    private fun fixture(name: String): String =
        checkNotNull(javaClass.classLoader!!.getResource("$name.json")) { "missing fixture $name" }.readText()

    private fun tree(json: String): JsonElement = Json.parseToJsonElement(json)

    @Test
    fun `voice session asks for tap to talk and PCM`() {
        val expected = tree(fixture("voice_session_request")).jsonObject + ("turn_detection" to JsonPrimitive("server_vad"))
        assertEquals(JsonObject(expected), tree(WireJson.encodeToString(voiceSessionRequest(OutputFormat.PCM))))
    }

    @Test
    fun `voice session asking for Opus differs only in its output format`() {
        val request = tree(WireJson.encodeToString(voiceSessionRequest(OutputFormat.OPUS))).jsonObject
        assertEquals(
            tree("""{"codec":"opus","sample_rate_hz":24000,"channels":1}"""),
            request.getValue("output_audio_format"),
        )
        assertEquals(
            tree(WireJson.encodeToString(voiceSessionRequest(OutputFormat.PCM))).jsonObject - "output_audio_format",
            request - "output_audio_format",
        )
    }

    @Test
    fun `pair init request matches the contract`() {
        val request = PairInitRequest(
            board = "ALN-B19",
            alias = "HUAWEI WATCH FIT 3",
            appVersion = "1.0.2",
            osVersion = "HarmonyOS 5.1.0",
        )
        assertEquals(tree(fixture("pair_init_request")), tree(WireJson.encodeToString(request)))
    }

    @Test
    fun `pair init response parses`() {
        val response = WireJson.decodeFromString<PairInitResponse>(fixture("pair_init_response"))
        assertEquals("BCDF-GHJK", response.userCode)
        assertEquals(300, response.expiresIn)
        assertEquals(5, response.interval)
    }

    @Test
    fun `pair token request matches the contract`() {
        assertEquals(
            tree(fixture("pair_token_request")),
            tree(WireJson.encodeToString(PairTokenRequest("kJ3v…"))),
        )
    }

    @Test
    fun `pair token replies map to results`() {
        assertEquals(
            PairTokenResult.Paired(
                DeviceCredential(
                    deviceId = "0b6c1e3a-4f1d-4c8e-9a51-2f7d0c9e6b11",
                    deviceSecret = "…",
                    assistantId = "6a2f9b0e-1c3d-4e5f-8a7b-9c0d1e2f3a4b",
                ),
            ),
            parsePairToken(200, fixture("pair_token_response")),
        )
        assertEquals(PairTokenResult.Pending, parsePairToken(400, fixture("pair_token_pending")))
        assertEquals(PairTokenResult.Expired, parsePairToken(400, fixture("pair_token_expired")))
    }

    @Test
    fun `rate limits, server errors and garbage keep polling`() {
        assertEquals(PairTokenResult.Pending, parsePairToken(429, """{"detail":"Too many requests"}"""))
        assertEquals(PairTokenResult.Pending, parsePairToken(502, "<html>"))
        assertEquals(PairTokenResult.Pending, parsePairToken(200, "<html>"))
        assertEquals(PairTokenResult.Pending, parsePairToken(200, null))
    }

    @Test
    fun `voice session replies map to results`() {
        val granted = parseVoiceSession(201, fixture("voice_session_grant"))
        assertEquals("wss://api.assistantcore.com/v1/voice", (granted as VoiceSessionResult.Granted).grant.websocketUrl)
        assertEquals(VoiceSessionResult.Refused("VOICE_DISABLED"), parseVoiceSession(403, fixture("voice_session_error")))
        assertEquals(VoiceSessionResult.Unpaired, parseVoiceSession(401, """{"code":"UNAUTHORIZED"}"""))
        assertEquals(VoiceSessionResult.ServerTooOld, parseVoiceSession(404, """{"detail":"Not Found"}"""))
        assertEquals(VoiceSessionResult.Failed, parseVoiceSession(502, "<html>"))
        assertEquals(VoiceSessionResult.Failed, parseVoiceSession(500, null))
    }

    @Test
    fun `client events match the contract`() {
        assertEquals(tree(fixture("session_start")), tree(WireJson.encodeToString(sessionStart("q8XvA2…"))))
        assertEquals(tree(fixture("input_audio_start")), tree(WireJson.encodeToString(INPUT_AUDIO_START)))
        assertEquals(tree(fixture("response_cancel")), tree(WireJson.encodeToString(RESPONSE_CANCEL)))
    }

    @Test
    fun `server events in the contract parse`() {
        assertEquals("sess_5f0c2a9e8b7d4c3a9e1f2b6d7c8a9e0f", parseServerEvent(fixture("session_created"))!!.sessionId)
        assertEquals("input_audio.speech_stopped", parseServerEvent(fixture("speech_stopped"))!!.type)
        val started = parseServerEvent(fixture("output_audio_started"))!!
        val completed = parseServerEvent(fixture("response_completed"))!!
        assertEquals(started.responseId, completed.responseId)
        assertEquals("completed" to "Hôm nay Hà Nội 24 độ, trời nắng nhẹ.", completed.status to completed.text)
        assertEquals("NO_SPEECH", parseServerEvent(fixture("error_event"))!!.error?.code)
    }

    @Test
    fun `server events parse loosely`() {
        val transcript = parseServerEvent("""{"type":"transcript.completed","sequence":2,"transcript":"hello","extra":1}""")!!
        assertEquals("transcript.completed" to "hello", transcript.type to transcript.transcript)
        assertEquals("future", parseServerEvent("""{"type":"future","payload":{"nested":true}}""")?.type)
        // A field we know arriving with another shape drops the event instead of throwing.
        assertNull(parseServerEvent("""{"type":"future","status":{"nested":true}}"""))
        assertNull(parseServerEvent("not json"))
        assertNull(parseServerEvent("""{"no_type":true}"""))
    }

    @Test
    fun `an uplink frame is 60 ms of 16 kHz PCM16`() {
        assertEquals(1920, UPLINK_FRAME_BYTES)
    }
}
