# Assistant Watch — Wearable Voice Client

AI voice assistant client cho smartwatch, kết nối tới `assistant-server` qua WebSocket protocol. Hỗ trợ nhiều nền tảng watch OS.

## Architecture

```
Watch App ←WebSocket→ assistant-server (/voice/ws)
```

Tất cả platform implementations chia sẻ chung:

- **Protocol**: WebSocket (JSON control + binary audio)
- **Auth**: RFC 8628 device pairing (code entered in the web app), device credential instead of JWT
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

Tất cả watch clients dùng chung luồng ghép đôi theo RFC 8628 (Device Authorization Grant):

1. Watch gọi `POST /device/pair/init` → nhận `device_code` (bí mật, chỉ watch giữ) và `user_code` 8 chữ cái, hiển thị dạng `XXXX-XXXX`
2. Chủ watch nhập mã trong **Web App → Settings → Devices**; watch được gán cho chính người đó và assistant đang mở
3. Watch gọi `POST /device/pair/token {device_code}` mỗi `interval` giây: nhận `400 {"error": "authorization_pending"}` cho tới khi mã được nhập, sau đó nhận `{device_id, device_secret, assistant_id}` đúng một lần; các lần sau nhận `expired_token`
4. Watch lưu `device_id` + `device_secret`; lần launch tiếp theo bỏ qua bước ghép đôi

Watch không bao giờ nhận token tài khoản (JWT). Mỗi lần nói chuyện, watch đổi credential của device lấy voice token:

```
Watch → POST /voice/device-session-token (Device-Id, Device-Secret) → voice token
Watch → WS /voice/ws?from=watch&device-id=xxx&assistant-id=yyy → authenticated connection
```

`401` nghĩa là chủ đã xóa watch: app xóa credential và quay lại màn hình ghép đôi. Mỗi lần ghép đôi tạo một device mới.

Hỗ trợ **multiple watches per user** — mỗi watch connect độc lập.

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
- [x] Device-specific voice auth (device credential, no account token)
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
