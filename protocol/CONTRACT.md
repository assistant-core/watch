<!-- Copied from assistant-platform assistant-server/docs/voice/watch.md @ 2bd97c4cb by protocol/sync.py. Edit the server copy, then sync. -->

# Watch Client Contract

What a watch app (HarmonyOS, Wear OS, …) needs from the server: pairing, the device credential, voice sessions, and the `/v1/voice` WebSocket. This page is the source of truth for every watch client. The examples marked `<!-- example: … -->` are checked against the server by `tests/unit/voice/test_watch_contract.py`.

## Table of Contents

- [Overview](#overview)
- [Pairing](#pairing)
- [Voice Session](#voice-session)
- [Voice WebSocket](#voice-websocket)
- [Errors](#errors)
- [Versioning](#versioning)

---

## Overview

```
watch                              server                         owner (web app)
  │ POST /device/pair/init ──────────▶│                                 │
  │◀──────── device_code, user_code ──│                                 │
  │ shows user_code                   │◀── enters code in Settings → Devices
  │ POST /device/pair/token (poll) ──▶│                                 │
  │◀── device_id, device_secret ──────│                                 │
  │ POST /voice/device-sessions ─────▶│                                 │
  │◀── token, websocket_url ──────────│                                 │
  │ WS /v1/voice, session.start ─────▶│                                 │
```

The watch never holds an account token. It holds a device credential (`device_id` + `device_secret`) and trades it for single-use voice session tokens.

## Pairing

Pairing follows the RFC 8628 device authorization grant.

### Start: `POST /device/pair/init`

No authentication. Every field is optional and shows up in the owner's device list.

<!-- example: pair_init_request -->

```json
{
  "board": "ALN-B19",
  "alias": "HUAWEI WATCH FIT 3",
  "app_version": "1.0.2",
  "os_version": "HarmonyOS 5.1.0"
}
```

<!-- example: pair_init_response -->

```json
{
  "device_code": "kJ3v…43+ url-safe characters…",
  "user_code": "BCDF-GHJK",
  "expires_in": 300,
  "interval": 5
}
```

- Keep `device_code` secret: it is what claims the credential.
- Show `user_code`. The owner opens their assistant's web app, goes to **Settings → Devices** and enters it. Case and the dash do not matter.
- The code works for `expires_in` seconds. After that, start again.

### Poll: `POST /device/pair/token`

Ask every `interval` seconds until a result other than `authorization_pending`.

<!-- example: pair_token_request -->

```json
{ "device_code": "kJ3v…" }
```

Success (200), sent once:

<!-- example: pair_token_response -->

```json
{
  "device_id": "0b6c1e3a-4f1d-4c8e-9a51-2f7d0c9e6b11",
  "device_secret": "…",
  "assistant_id": "6a2f9b0e-1c3d-4e5f-8a7b-9c0d1e2f3a4b"
}
```

Still waiting, or done (400):

<!-- example: pair_token_pending -->

```json
{ "error": "authorization_pending" }
```

<!-- example: pair_token_expired -->

```json
{ "error": "expired_token" }
```

`expired_token` covers an expired, unknown or already used `device_code`, and a watch the owner removed before it picked up its credential. Start pairing again.

Store `device_id`, `device_secret` and `assistant_id` in the OS's secure store (HarmonyOS Asset Store Kit, Android Keystore). The secret cannot be fetched again.

### Rate limits

Per IP address, with `429` and `Retry-After` when exceeded:

| Endpoint     | Limit          |
| ------------ | -------------- |
| `pair/init`  | 10 per 10 min  |
| `pair/token` | 120 per minute |

Treat `429`, `5xx` and network errors while polling as `authorization_pending` and keep polling until the code expires.

## Voice Session

### `POST /voice/device-sessions`

The device credential goes in headers; the body says how the session runs:

```http
POST /voice/device-sessions
Device-Id: 0b6c1e3a-4f1d-4c8e-9a51-2f7d0c9e6b11
Device-Secret: <device_secret>
Content-Type: application/json
```

<!-- example: voice_session_request -->

```json
{
  "mode": "standard",
  "turn_detection": "manual",
  "input_audio_format": {
    "codec": "pcm_s16le",
    "sample_rate_hz": 16000,
    "channels": 1
  },
  "output_audio_format": {
    "codec": "pcm_s16le",
    "sample_rate_hz": 16000,
    "channels": 1
  }
}
```

| Field                 | Watch value                                                                                          |
| --------------------- | ---------------------------------------------------------------------------------------------------- |
| `mode`                | `standard`. Devices run standard voice only; any other value returns `422`                           |
| `turn_detection`      | `manual` for hold to talk, `server_vad` for tap to talk (see [Turns](#turns))                        |
| `input_audio_format`  | `pcm_s16le` at `16000`, mono                                                                         |
| `output_audio_format` | `pcm_s16le` at `16000`, or `opus` at `24000` when the watch decodes Opus. Play at the rate asked for |

The body takes the other session options of the [Voice API](https://docs.assistantcore.com/en/developers/voice-api) too, for example `conversation_id` to continue a conversation. The session runs on the paired assistant, as its owner, and is billed to them.

Success (201):

<!-- example: voice_session_grant -->

```json
{
  "id": "sess_5f0c2a9e8b7d4c3a9e1f2b6d7c8a9e0f",
  "model": "gpt-5-mini",
  "token": "q8XvA2…43 url-safe characters…",
  "expires_at": "2026-10-28T09:30:00Z",
  "websocket_url": "wss://api.assistantcore.com/v1/voice"
}
```

The token is good for one connection, within two minutes: ask for a new session on every connect.

Errors carry a `code`:

<!-- example: voice_session_error -->

```json
{ "code": "VOICE_DISABLED", "message": "Voice is disabled for this assistant" }
```

| Status | Code                                                              | What the watch does                                    |
| ------ | ----------------------------------------------------------------- | ------------------------------------------------------ |
| 401    | —                                                                 | Unknown device: forget the credential and pair again   |
| 403    | `ASSISTANT_ACCESS_DENIED`, `VOICE_DISABLED`, `ASSISTANT_INACTIVE` | Show why; keep the credential                          |
| 404    | —                                                                 | The server is older than this contract: update the app |
| 402    | `INSUFFICIENT_CREDITS`                                            | Show "out of credits"                                  |
| 503    | `UPSTREAM_UNAVAILABLE`                                            | No voice model is set up: retry later                  |
| 503    | `DEPENDENCY_UNAVAILABLE`                                          | Server briefly unavailable: retry later                |

A 401 covers a watch the owner removed, a wrong secret, and an owner account that is gone.

## Voice WebSocket

Connect to `websocket_url` with no token in the URL or headers, and send `session.start` first, within 15 seconds:

<!-- example: session_start -->

```json
{ "type": "session.start", "token": "q8XvA2…" }
```

<!-- example: session_created -->

```json
{
  "type": "session.created",
  "sequence": 1,
  "session_id": "sess_5f0c2a9e8b7d4c3a9e1f2b6d7c8a9e0f"
}
```

From here the session speaks the [Voice API](https://docs.assistantcore.com/en/developers/voice-api) protocol (AsyncAPI contract: `assistant-docs/public/api/asyncapi.yaml`). Every server event carries an increasing `sequence`; ignore event types you do not know. A session on a watch never opens with a greeting.

### Turns

**Hold to talk** (`manual`): on press, send `input_audio.start` and stream the microphone. On release, send `input_audio.commit`.

<!-- example: input_audio_start -->

```json
{ "type": "input_audio.start" }
```

<!-- example: input_audio_commit -->

```json
{ "type": "input_audio.commit" }
```

Always commit a start, even when no audio was sent: an empty commit closes the input with `INVALID_EVENT`, while a start left open makes the next start fail with `INVALID_EVENT_ORDER`.

**Tap to talk** (`server_vad`): send `input_audio.start` once, after `session.created`. Input stays open for the whole session; the server hears where speech starts and ends. On each tap, stream the microphone. On `input_audio.speech_stopped`, stop it: the speaker sits next to the microphone, and the reply played into it would cancel itself as the user speaking.

<!-- example: speech_stopped -->

```json
{ "type": "input_audio.speech_stopped", "sequence": 3 }
```

`server_vad` takes no commit. To drop a turn the user is still speaking, close the session: frames stopped mid-speech would start the next turn.

### Replies

Each reply is one response, from `response.created` to `response.completed`; every `response.*` and `output_audio.*` event in between carries its `response_id`. `transcript.completed` gives what the server heard, `response.text.delta` the reply's text as it is written.

<!-- example: output_audio_started -->

```json
{
  "type": "output_audio.started",
  "sequence": 6,
  "response_id": "resp_1c9e4f7a2b3d4e5f8a9b0c1d2e3f4a5b"
}
```

Binary messages between `output_audio.started` and `output_audio.stopped` are the reply's audio. `output_audio.sentence_start` gives the `text` of each sentence as it starts to play. A reply that plays music has a second `output_audio.started`, with the track's `title`.

<!-- example: response_completed -->

```json
{
  "type": "response.completed",
  "sequence": 14,
  "response_id": "resp_1c9e4f7a2b3d4e5f8a9b0c1d2e3f4a5b",
  "status": "completed",
  "message_id": "7d1e2f3a-4b5c-4d6e-8f9a-0b1c2d3e4f5a",
  "text": "Hôm nay Hà Nội 24 độ, trời nắng nhẹ."
}
```

`status` is `completed`, `incomplete` (spoken and saved, but stopped at an output or tool step limit: treat it as completed), `cancelled` or `failed` (an `error` came first). The turn is over once `response.completed` has arrived and its audio has played out. When the assistant ends the conversation, the server closes with `1000` right after `response.completed`.

To stop a reply, send `response.cancel`, stop playback, and drop audio until its `response.completed` with `status: "cancelled"`:

<!-- example: response_cancel -->

```json
{ "type": "response.cancel" }
```

### Audio

- **Up (watch → server):** binary frames of PCM16 little-endian, mono, 16 kHz. Send 60 ms frames (1920 bytes).
- **Down (server → watch):** in the session's `output_audio_format`:
  - `opus`: one Opus packet of 60 ms per message.
  - `pcm_s16le`: up to 60 ms per message (1920 bytes at 16 kHz, 2880 at 24 kHz). A message may be shorter, for example at the end of a sentence, but always holds whole samples. Play messages back to back.

PCM costs about 256 kbps at 16 kHz and 384 kbps at 24 kHz, against roughly 32 kbps for Opus. Ask for PCM at 16 kHz unless the watch decodes Opus.

## Errors

The server sends `error` events; for connection errors it then closes the socket.

<!-- example: error_event -->

```json
{
  "type": "error",
  "sequence": 4,
  "error": {
    "code": "NO_SPEECH",
    "message": "No speech was recognized",
    "retryable": false
  }
}
```

| Code                                   | Close | What the watch does                                                                             |
| -------------------------------------- | ----- | ----------------------------------------------------------------------------------------------- |
| `INVALID_SESSION_TOKEN`                | 1008  | Ask for a new session                                                                           |
| `ASSISTANT_ACCESS_DENIED`              | 1008  | Ask for a new session: its `401` or `403` says whether to pair again                            |
| `VOICE_DISABLED`, `ASSISTANT_INACTIVE` | 1008  | Show why                                                                                        |
| `IDLE_TIMEOUT`                         | 1008  | Nothing: the session ended after two idle minutes; connect again on the next turn               |
| `NO_SPEECH`                            | —     | Show "didn't catch that"                                                                        |
| `INSUFFICIENT_CREDITS`                 | —     | Show "out of credits"; the session stays open                                                   |
| `UPSTREAM_UNAVAILABLE`                 | —     | Show an error; the next turn may work                                                           |
| `CONTEXT_TOO_LARGE`                    | —     | Show "conversation too long"; start a new conversation                                          |
| `INTERNAL_SERVER_ERROR`                | 1011  | Before the session starts: reconnect with backoff. Later, show an error; the next turn may work |

`retryable` says whether the same request can succeed later. Reconnect after other closes with backoff.

## Versioning

This page describes version **2**: the watch's session comes from `POST /voice/device-sessions` and speaks `/v1/voice`. The server tells versions apart by the route, so there is no version field on the wire.

- Additions (new optional fields, new event types a client ignores) keep the version.
- A breaking change bumps it. The server keeps serving the old version until the watch apps in the stores have moved on.
- Version 1 (`POST /voice/device-session-token` and `/voice/ws?from=watch`) was never released in a store and has been removed from the server: `/voice/ws` now serves XiaoZhi devices only.

## See Also

- [Voice API](https://docs.assistantcore.com/en/developers/voice-api)
- [Authentication](authentication.md)
- [Secure device rollout](../devices/secure-device-rollout.md)
