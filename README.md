# Assistant Watch — Wearable Voice Client

AI voice assistant client cho smartwatch, kết nối tới `assistant-server` qua WebSocket protocol. Hỗ trợ nhiều nền tảng watch OS.

## Architecture

```
Watch App ←WebSocket→ assistant-server (/voice/ws)
```

Tất cả platform implementations chia sẻ chung:

- **Protocol**: WebSocket (JSON control + binary audio)
- **Auth**: JWT device pairing (code-based, reuse ESP32 flow)
- **Audio**: PCM input (16kHz, mono, 16-bit) → OPUS output (TTS)

## Supported Platforms

| Platform      | Directory                    | Status     | Device                            |
| ------------- | ---------------------------- | ---------- | --------------------------------- |
| **HarmonyOS** | [`harmony-os/`](harmony-os/) | ✅ Active  | Huawei Watch GT6, Watch Fit 3     |
| **Wear OS**   | `wear-os/`                   | 🔜 Planned | Samsung Galaxy Watch, Pixel Watch |
| **watchOS**   | `watch-os/`                  | 🔜 Planned | Apple Watch                       |

> Mỗi platform có folder riêng với README chi tiết về setup, build, và deploy.

## Shared Protocol

Tất cả watch clients sử dụng chung WebSocket protocol với `assistant-web`:

| Direction       | Format | Content                                 |
| --------------- | ------ | --------------------------------------- |
| Client → Server | JSON   | `hello`, `listen` (start/stop), `abort` |
| Client → Server | Binary | PCM audio frames (16kHz, mono, 16-bit)  |
| Server → Client | JSON   | `hello`, `stt`, `llm`, `tts`, `error`   |
| Server → Client | Binary | OPUS audio frames (TTS)                 |

## Shared Auth Flow

Tất cả watch clients sử dụng chung code-based pairing flow:

1. First launch → watch hiển thị **6-character pairing code**
2. Admin nhập code tại **Admin Dashboard → Devices**
3. Admin chọn user + assistant → click **Bind**
4. Watch nhận JWT tokens + device ID → lưu persistent
5. Lần launch tiếp theo → skip pairing, dùng token đã lưu

```
Watch → GET /session-token?device_id=xxx → device-aware token
Watch → WS /voice/ws?device-id=xxx&token=yyy → authenticated connection
```

Hỗ trợ **multiple watches per user** — mỗi watch connect độc lập.

### JWT Auto-Refresh

- **Proactive timer** — refresh JWT 5 phút trước khi hết hạn
- **401 fallback** — nếu timer miss (app suspended), intercept 401 và retry sau refresh
- **Failure handling** — nếu refresh token bị revoke, clear credentials và redirect về pairing

## Project Structure

```
assistant-watch/
├── README.md                  # This file — overview
├── docs/
│   └── watch_assistant_research.md  # Market research & architecture patterns
├── harmony-os/                # HarmonyOS implementation (ArkTS)
│   ├── README.md
│   └── entry/src/main/ets/
│       ├── config/
│       ├── models/
│       ├── services/
│       └── pages/
├── wear-os/                   # (Planned) Wear OS implementation (Kotlin)
└── watch-os/                  # (Planned) watchOS implementation (Swift)
```

## Roadmap

### Core Features

- [x] WebSocket voice streaming (PCM in / OPUS out)
- [x] Code-based device pairing
- [x] Device-specific voice auth (device_id in token)
- [x] JWT auto-refresh (TokenManager)
- [x] Device metadata collection during pairing
- [ ] OPUS encode/decode on client (reduce bandwidth)
- [ ] Wake word detection
- [ ] IoT device control from watch

### Platform Expansion

- [x] HarmonyOS (Huawei Watch)
- [ ] Wear OS (Samsung, Pixel, etc.)
- [ ] watchOS (Apple Watch)

## Docs

- [Market Research — AI Assistants on Smartwatches](docs/watch_assistant_research.md)
