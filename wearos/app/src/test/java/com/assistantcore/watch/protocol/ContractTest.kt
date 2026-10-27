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
    fun `hello asking for PCM matches the contract`() {
        assertEquals(tree(fixture("hello_request")), tree(WireJson.encodeToString(hello(OutputFormat.PCM))))
    }

    @Test
    fun `hello asking for Opus differs only in output format and rate`() {
        val expected = tree(fixture("hello_request")).jsonObject.let { hello ->
            val params = hello.getValue("audio_params").jsonObject +
                mapOf("output_format" to JsonPrimitive("opus"), "sample_rate" to JsonPrimitive(24000))
            JsonObject(hello + ("audio_params" to JsonObject(params)))
        }
        assertEquals(expected, tree(WireJson.encodeToString(hello(OutputFormat.OPUS))))
    }

    @Test
    fun `server hello gives the reply format`() {
        val hello = parseServerMessage(fixture("hello_response"))!!
        assertEquals("550e8400e29b41d4a716446655440000", hello.sessionId)
        assertEquals(OutputFormat.PCM to 16000, replyFormat(hello))
    }

    @Test
    fun `server hello without our contract version is refused`() {
        val old = parseServerMessage("""{"type":"hello","audio_params":{"format":"pcm","sample_rate":16000,"channels":1,"frame_duration":60},"features":{"mcp":false}}""")!!
        assertNull(replyFormat(old))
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
    fun `session token replies map to results`() {
        val issued = parseSessionToken(200, fixture("device_session_token_response"))
        assertEquals("wss://api.assistantcore.com/voice/ws?from=watch", (issued as SessionTokenResult.Issued).token.websocketUrl)
        assertEquals(SessionTokenResult.Unpaired, parseSessionToken(401, """{"detail":"Unknown device"}"""))
        assertEquals(SessionTokenResult.Forbidden, parseSessionToken(403, """{"detail":"No access"}"""))
        assertEquals(SessionTokenResult.Failed, parseSessionToken(500, null))
    }

    @Test
    fun `server messages parse loosely`() {
        val stt = parseServerMessage("""{"type":"stt","text":"hello","session_id":"s","extra":1}""")!!
        assertEquals("stt" to "hello", stt.type to stt.text)
        val emotion = parseServerMessage("""{"type":"llm","text":"🙂","emotion":"happy"}""")!!
        assertEquals("happy", emotion.emotion)
        assertEquals("future", parseServerMessage("""{"type":"future","payload":{"nested":true}}""")?.type)
        // A field we know arriving with another shape drops the message instead of throwing.
        assertNull(parseServerMessage("""{"type":"future","state":{"nested":true}}"""))
        assertNull(parseServerMessage("not json"))
        assertNull(parseServerMessage("""{"no_type":true}"""))
    }

    @Test
    fun `listen and abort messages`() {
        assertEquals(
            tree("""{"type":"listen","state":"start","mode":"auto","session_id":"s"}"""),
            tree(WireJson.encodeToString(listenStart("s"))),
        )
        assertEquals(
            tree("""{"type":"listen","state":"stop","mode":"auto"}"""),
            tree(WireJson.encodeToString(listenStop(null))),
        )
        assertEquals(
            tree("""{"type":"abort","session_id":"s","reason":"user_requested"}"""),
            tree(WireJson.encodeToString(abort("s"))),
        )
    }

    @Test
    fun `an uplink frame is 60 ms of 16 kHz PCM16`() {
        assertEquals(1920, UPLINK_FRAME_BYTES)
    }
}
