<!-- Copied from assistant-platform assistant-server/docs/voice/watch.md @ 1224b721 by protocol/sync.py. Edit the server copy, then sync. -->

# Watch Client Contract

What a watch app (HarmonyOS, Wear OS, …) needs from the server: pairing, the device credential, voice tokens, and the voice WebSocket. This page is the source of truth for every watch client. The examples marked `<!-- example: … -->` are checked against the server by `tests/unit/voice/test_watch_contract.py`.

## Table of Contents

- [Overview](#overview)
- [Pairing](#pairing)
- [Voice Token](#voice-token)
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
  │ POST /voice/device-session-token ▶│                                 │
  │◀── token, websocket_url ──────────│                                 │
  │ WS /voice/ws?from=watch … ───────▶│                                 │
```

The watch never holds an account token. It holds a device credential (`device_id` + `device_secret`) and trades it for short voice tokens.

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

Treat `429` and network errors while polling as `authorization_pending` and keep polling until the code expires.

## Voice Token

### `POST /voice/device-session-token`

No body. The device credential goes in headers:

```http
POST /voice/device-session-token
Device-Id: 0b6c1e3a-4f1d-4c8e-9a51-2f7d0c9e6b11
Device-Secret: <device_secret>
```

<!-- example: device_session_token_response -->

```json
{
  "token": "3f9a…c1.1761552000",
  "expires_in": 2592000,
  "websocket_url": "wss://api.assistantcore.com/voice/ws?from=watch",
  "assistant_id": "6a2f9b0e-1c3d-4e5f-8a7b-9c0d1e2f3a4b"
}
```

| Status | Meaning                                                      | What the watch does                  |
| ------ | ------------------------------------------------------------ | ------------------------------------ |
| 200    | Token issued                                                 | Connect                              |
| 401    | Unknown device: removed, wrong secret, or owner account gone | Forget the credential and pair again |
| 403    | The owner lost access to the assistant                       | Show an error; keep the credential   |

Ask for a fresh token on every connect. Tokens are valid for `expires_in` seconds.

## Voice WebSocket

Connect to `websocket_url` with the device and assistant in the query and the token as a bearer:

```http
GET /voice/ws?from=watch&device-id=<device_id>&assistant-id=<assistant_id>
Authorization: Bearer <token>
```

Then follow the [Voice WebSocket Protocol](#): `hello`, `listen`, `tts`, `llm`, `abort`. The parts specific to watches:

### Hello

<!-- example: hello_request -->

```json
{
  "type": "hello",
  "audio_params": {
    "format": "pcm",
    "sample_rate": 16000,
    "channels": 1,
    "frame_duration": 60,
    "output_format": "pcm"
  },
  "features": { "mcp": false, "contract": 1 }
}
```

<!-- example: hello_response -->

```json
{
  "type": "hello",
  "session_id": "550e8400e29b41d4a716446655440000",
  "transport": "websocket",
  "audio_params": {
    "format": "pcm",
    "sample_rate": 16000,
    "channels": 1,
    "frame_duration": 60
  },
  "features": { "mcp": false, "contract": 1 }
}
```

| Field                        | Direction | Meaning                                                                                        |
| ---------------------------- | --------- | ---------------------------------------------------------------------------------------------- |
| `audio_params.format`        | up        | Format of the audio the watch sends: `pcm` or `opus`                                           |
| `audio_params.sample_rate`   | up        | Rate the watch wants to receive: `16000` or `24000`                                            |
| `audio_params.output_format` | up        | `pcm` to receive raw PCM instead of Opus (no Opus decoder on the watch). Default `opus`        |
| `audio_params` (reply)       | down      | What the server will send. Play at the reply's `sample_rate`, not the one requested            |
| `features.contract`          | both      | Contract version: the watch sends the one it speaks, the server answers with the one it serves |

### Audio

- **Up (watch → server):** binary frames of 60 ms, mono. PCM16 little-endian at 16 kHz (1920 bytes per frame) with `format: "pcm"`, or Opus with `format: "opus"`.
- **Down (server → watch):** binary frames between `tts start` and `tts stop`, in the reply's `audio_params`:
  - `opus`: one Opus packet per frame.
  - `pcm`: PCM16 little-endian, mono, up to 60 ms per frame (1920 bytes at 16 kHz, 2880 at 24 kHz). Any frame may be shorter, for example at the end of a sentence, but always holds whole samples (an even number of bytes). Play frames back to back. Music played by the assistant arrives the same way.

PCM costs about 256 kbps at 16 kHz and 384 kbps at 24 kHz, against roughly 32 kbps for Opus. Ask for 16 kHz unless the watch decodes Opus.

## Errors

The server sends `{"type": "error", "code": …, "message": …}` and, for connection errors, closes the socket.

| Code                       | Close | What the watch does                                       |
| -------------------------- | ----- | --------------------------------------------------------- |
| `unauthorized`             | 1008  | Get a new token; on `401` from the token call, pair again |
| `device_not_bound`         | 1008  | Pair again                                                |
| `voice_disabled`           | 1008  | Show "voice is turned off for this assistant"             |
| `voice_config_unavailable` | 1011  | Retry later                                               |
| `insufficient_credits`     | —     | Show "out of credits"                                     |

Reconnect after other closes with backoff.

## Versioning

The contract version is `features.contract` in `hello`; this page describes version **1**.

- Additions (new optional fields, new message types a client may ignore) keep the version.
- A breaking change bumps it. The server keeps serving the old version until the watch apps in the stores have moved on.
- Do not confuse it with xiaozhi's `Protocol-Version` header or `hello.version`: those choose the binary frame layout for ESP32 firmware.

## See Also

- [Voice WebSocket Protocol](#)
- [Authentication](authentication.md)
- [Secure device rollout](../devices/secure-device-rollout.md)
