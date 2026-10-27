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
| Target OS    | HarmonyOS NEXT (≥ 5.0)      |
| Device       | Huawei Watch (wearable)     |

## Project Structure

```
harmony-os/entry/src/main/ets/
├── config/
│   └── VoiceConfig.ets         # Audio params, server URL, auth config
├── models/
│   └── VoiceModels.ets         # State enum, protocol message types
├── services/
│   ├── WebSocketService.ets    # WebSocket client (protocol handler)
│   ├── AudioService.ets        # Mic capture (PCM) + speaker playback
│   ├── PairingService.ets      # Pairing HTTP client (init/token/unpair)
│   └── TokenStorage.ets        # Persistent device credential storage
├── pages/
│   ├── Index.ets               # Main voice UI (PTT, transcript, status)
│   └── PairingPage.ets         # Pairing code display + token requests
└── entryability/
    └── EntryAbility.ets        # App entry point
```

## Setup

### Prerequisites

1. Install [DevEco Studio](https://developer.huawei.com/consumer/en/deveco-studio/)
2. HarmonyOS SDK (API 12+)
3. HarmonyOS Watch emulator or real device

### Configuration

Edit `entry/src/main/ets/config/VoiceConfig.ets`:

```typescript
export const SERVER_CONFIG = {
  BASE_URL: "https://your-server.com", // ← Your assistant-server URL
  // ...
};
```

## Authentication

### Pairing Flow

The watch pairs with the RFC 8628 Device Authorization Grant (no hardcoded credentials):

1. First launch → `POST /device/pair/init` returns a secret `device_code` and an 8-letter `user_code`, shown as `XXXX-XXXX`
2. The owner enters the code in **Web App → Settings → Devices**; the watch is linked to them and the assistant they have open
3. Every `interval` seconds the watch calls `POST /device/pair/token {device_code}`. It gets `400 {"error": "authorization_pending"}` until the code is entered, then `{device_id, device_secret, assistant_id}` once, and `expired_token` after that. It asks one last time when the countdown ends.
4. The credential is persisted — subsequent launches skip pairing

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

Each watch trades its device credential for a voice token before connecting:

```
Watch → POST /voice/device-session-token (Device-Id, Device-Secret) → voice token
Watch → WS /voice/ws?from=watch&device-id=xxx&assistant-id=yyy → authenticated connection
```

A `401` means the owner deleted the watch: the app clears its credential and returns to pairing.

This supports **multiple watches per user** — each watch connects independently.

### Build & Run

1. Open `harmony-os/` directory in DevEco Studio
2. Connect watch device or start emulator
3. Click **Run** (▶)

From the command line (unsigned HAP), using the tools bundled with DevEco Studio:

```bash
DEVECO=/Applications/DevEco-Studio.app/Contents
export DEVECO_SDK_HOME=$DEVECO/sdk JAVA_HOME=$DEVECO/jbr/Contents/Home
export PATH=$DEVECO/tools/node/bin:$JAVA_HOME/bin:$PATH
$DEVECO/tools/hvigor/bin/hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
```

## Protocol

Uses the same WebSocket protocol as `assistant-web`:

| Direction       | Format | Content                                 |
| --------------- | ------ | --------------------------------------- |
| Client → Server | JSON   | `hello`, `listen` (start/stop), `abort` |
| Client → Server | Binary | PCM audio frames (16kHz, mono, 16-bit)  |
| Server → Client | JSON   | `hello`, `stt`, `llm`, `tts`, `error`   |
| Server → Client | Binary | OPUS audio frames (TTS)                 |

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
