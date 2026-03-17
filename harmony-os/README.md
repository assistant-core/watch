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
│   ├── PairingService.ets      # Pairing HTTP client (init/poll/refresh)
│   ├── TokenStorage.ets        # Persistent token/credential storage
│   └── TokenManager.ets        # JWT lifecycle (auto-refresh before expiry)
├── pages/
│   ├── Index.ets               # Main voice UI (PTT, transcript, status)
│   └── PairingPage.ets         # Pairing code display + polling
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

The watch uses a **code-based pairing flow** (no hardcoded credentials):

1. First launch → watch shows a **6-character pairing code**
2. Admin enters the code in **Admin Dashboard → Devices**
3. Admin selects user + assistant → clicks **Bind**
4. Watch auto-detects pairing → receives JWT tokens + device ID
5. Tokens are persisted — subsequent launches skip pairing

> The pairing reuses the same device activation flow as ESP32 devices.

### Device Metadata

During pairing, the watch sends device info to the server:

| Field         | HarmonyOS API               | Example                |
| ------------- | --------------------------- | ---------------------- |
| `board`       | `deviceInfo.productModel`   | `"ALN-B19"`            |
| `alias`       | `deviceInfo.marketName`     | `"HUAWEI WATCH FIT 3"` |
| `app_version` | `bundleManager.versionName` | `"1.0.2"`              |
| `os_version`  | `deviceInfo.osFullName`     | `"HarmonyOS 5.1.0"`    |

### JWT Auto-Refresh

`TokenManager` handles token lifecycle automatically:

- **Proactive timer** — refreshes JWT 5 minutes before expiry
- **401 fallback** — if timer misses (app suspended), intercepts 401 on `getSessionToken()` and retries after refresh
- **Failure handling** — if refresh token is revoked, clears credentials and redirects to pairing

### Voice Authentication

Each watch authenticates WebSocket connections using its unique `device_id`:

```
Watch → GET /session-token?device_id=xxx → device-aware token
Watch → WS /voice/ws?device-id=xxx&token=yyy → authenticated connection
```

This supports **multiple watches per user** — each watch connects independently.

### Build & Run

1. Open `harmony-os/` directory in DevEco Studio
2. Connect watch device or start emulator
3. Click **Run** (▶)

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
- [x] Phase 4: Device-specific voice auth (device_id in token)
- [x] Phase 5: JWT auto-refresh (TokenManager)
- [x] Phase 6: Device metadata collection during pairing
- [ ] Phase 7: Wake word detection
- [ ] Phase 8: IoT device control from watch
