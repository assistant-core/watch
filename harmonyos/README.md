# Assistant Watch — HarmonyOS Wearable Client

AI voice assistant client cho đồng hồ HarmonyOS (Huawei Watch), kết nối tới `assistant-server` qua WebSocket protocol.

## Architecture

```
Watch App ←WebSocket→ assistant-server (/voice/ws)
```

**Integration pattern**: Giống `assistant-web` — session-token auth, PCM audio (Phase 1).

## Tech Stack

| Component    | Technology                  |
| ------------ | --------------------------- |
| Language     | ArkTS (TypeScript superset) |
| UI Framework | ArkUI (declarative)         |
| IDE          | DevEco Studio               |
| Target OS    | HarmonyOS 6.0.1 (API 21) or later |
| Device       | Huawei WATCH 5 line (smart wearable; GT/Fit are lite) |

## Project Structure

```
harmonyos/entry/src/main/ets/
├── common/
│   └── Strings.ets             # Localized strings outside build()
├── config/
│   └── VoiceConfig.ets         # Audio params, server URL, auth config, session request
├── models/
│   └── VoiceModels.ets         # State enum, protocol message types
├── services/
│   ├── WebSocketService.ets    # WebSocket client (protocol handler)
│   ├── AudioService.ets        # Mic capture (PCM) + speaker playback
│   ├── PairingService.ets      # Pairing HTTP client (init/token/unpair)
│   └── TokenStorage.ets        # Device credential in the Asset Store
├── pages/
│   ├── Index.ets               # Main voice UI (PTT, transcript, status)
│   └── PairingPage.ets         # Pairing code display + token requests
└── entryability/
    └── EntryAbility.ets        # App entry point
```

## Setup

### Prerequisites

1. Install [DevEco Studio](https://developer.huawei.com/consumer/en/deveco-studio/)
2. HarmonyOS SDK (API 21)
3. HarmonyOS Watch emulator or real device

### Configuration

The server URL comes from the build mode, in `entry/build-profile.json5` (`buildProfileFields.BASE_URL`):

| Build mode | `BASE_URL`                      |
| ---------- | ------------------------------- |
| `debug`    | `http://localhost:7007`         |
| `release`  | `https://api.assistantcore.com` |

`localhost` on a watch or emulator is the watch itself. Forward its port 7007 to the server on your computer:

```bash
hdc rport tcp:7007 tcp:7007
```

Release builds only use HTTPS, but the app does not block cleartext HTTP. Forum posts put the `network_config.json` switch for that at API 23 (unconfirmed); the app targets API 21.

## Authentication

### Pairing Flow

The watch pairs with the RFC 8628 Device Authorization Grant (no hardcoded credentials):

1. First launch → `POST /device/pair/init` returns a secret `device_code` and an 8-letter `user_code`, shown as `XXXX-XXXX`
2. The owner enters the code on their assistant's page under **Settings → Devices** (the watch shows this instruction); the watch is linked to them and the assistant they have open
3. Every `interval` seconds the watch calls `POST /device/pair/token {device_code}`. It gets `400 {"error": "authorization_pending"}` until the code is entered, then `{device_id, device_secret, assistant_id}` once, and `expired_token` after that. It asks one last time when the countdown ends.
4. The credential is kept in the Asset Store (`@kit.AssetStoreKit`), encrypted by the system — subsequent launches skip pairing

The watch never holds an account token. Each pairing creates a new device.

### Device Metadata

During pairing, the watch sends device info to the server:

| Field         | HarmonyOS API               | Example                |
| ------------- | --------------------------- | ---------------------- |
| `board`       | `deviceInfo.productModel`   | `"ALN-B19"`            |
| `alias`       | `deviceInfo.marketName`     | `"HUAWEI WATCH FIT 3"` |
| `app_version` | `bundleManager.versionName` | `"1.0.2"`              |
| `os_version`  | `deviceInfo.osFullName`     | `"HarmonyOS 5.1.0"`    |

### Voice Authentication

Each watch trades its device credential for a single-use voice session before connecting:

```
Watch → POST /voice/device-sessions (Device-Id, Device-Secret, session options) → token, websocket_url
Watch → WS /v1/voice, session.start with the token → session.created
```

A `401` means the owner deleted the watch: the app clears its credential and returns to pairing.

This supports **multiple watches per user** — each watch connects independently.

### Build & Run

1. Open `harmonyos/` directory in DevEco Studio
2. Connect watch device or start emulator
3. Click **Run** (▶)

From the command line (unsigned HAP), using the tools bundled with DevEco Studio:

```bash
DEVECO=/Applications/DevEco-Studio.app/Contents
export DEVECO_SDK_HOME=$DEVECO/sdk JAVA_HOME=$DEVECO/jbr/Contents/Home
export PATH=$DEVECO/tools/node/bin:$JAVA_HOME/bin:$PATH
$DEVECO/tools/hvigor/bin/hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
```

### Tests

`entry/src/test/` runs on the computer, no watch needed. It checks the app's models against the examples in the server contract (`Fixtures.ets`, written by `protocol/sync.py`).

```bash
rm -f entry/.test/default/intermediates/test/coverage_data/coverage.log
$DEVECO/tools/hvigor/bin/hvigorw test -p module=entry@default -p product=default --no-daemon
grep -o "OHOS_REPORT_RESULT.*" entry/.test/default/intermediates/test/coverage_data/coverage.log
```

The command exits 0 even when a test fails: read the result line.

## Protocol

Uses `/v1/voice`, as `assistant-web` does, with `manual` turns: hold to talk.

| Direction       | Format | Content                                                                                         |
| --------------- | ------ | ----------------------------------------------------------------------------------------------- |
| Client → Server | JSON   | `session.start`, `input_audio.start` (press), `input_audio.commit` (release), `response.cancel` |
| Client → Server | Binary | PCM audio frames (16 kHz, mono, 16-bit)                                                         |
| Server → Client | JSON   | `session.created`, `transcript.completed`, `output_audio.*`, `response.completed`, `error`      |
| Server → Client | Binary | PCM16 at 16 kHz, between `output_audio.started` and `output_audio.stopped`                      |

## Permissions

- `ohos.permission.MICROPHONE` — voice capture
- `ohos.permission.INTERNET` — WebSocket + REST API

## Roadmap

- [x] Phase 1: WebSocket connection + PCM audio + basic UI
- [ ] Phase 2: OPUS encode/decode (reduce bandwidth)
- [x] Phase 3: Code-based pairing + credential persistence
- [x] Phase 4: Device-specific voice auth (device credential, no account token)
- [x] Phase 6: Device metadata collection during pairing
- [ ] Phase 7: Wake word detection
- [ ] Phase 8: IoT device control from watch
