# Assistant Core Watch

App trợ lý giọng nói cho đồng hồ thông minh, chạy trên [Assistant Core](https://assistantcore.com). Đồng hồ ghép đôi với tài khoản của bạn bằng một mã 8 chữ cái, rồi nói chuyện với trợ lý qua Voice API (`/v1/voice`) bằng phiên dành cho thiết bị: đồng hồ không bao giờ giữ API key hay token tài khoản. Mỗi hệ điều hành đồng hồ có một thư mục riêng; mọi app dùng chung một contract.

Xem thêm: [Thiết bị](https://docs.assistantcore.com/devices) và [Voice API](https://docs.assistantcore.com/developers/voice-api) trong tài liệu, cùng các client giọng nói khác: [character-web](https://github.com/assistant-core/character-web) (web), [character-ios](https://github.com/assistant-core/character-ios) (iOS) và firmware loa ESP32 [xiaozhi-esp32](https://github.com/assistant-core/xiaozhi-esp32).

## Nền tảng

| Nền tảng      | Thư mục                    | Trạng thái      | Thiết bị                          |
| ------------- | -------------------------- | --------------- | --------------------------------- |
| **HarmonyOS** | [`harmonyos/`](harmonyos/) | Đang phát triển | Huawei WATCH 5 (smart wearable); dòng GT/Fit là lite wearable, chưa chạy được |
| **Wear OS**   | [`wearos/`](wearos/)       | Đang phát triển | Wear OS 3+: Galaxy Watch 4+, Pixel Watch |
| **watchOS**   | —                          | Cần spike       | Apple Watch                       |

## Chạy thử

Bạn cần một trợ lý trên Assistant Core (tạo ở [assistantcore.com](https://assistantcore.com)). Bản release của mỗi app gọi `https://api.assistantcore.com`; bản debug gọi `http://localhost:7007` để chạy với server local.

- **HarmonyOS:** DevEco Studio, HarmonyOS SDK API 21. Xem [`harmonyos/README.md`](harmonyos/README.md).
- **Wear OS:** JDK 17+ và Android SDK `platforms;android-37.0`. Xem [`wearos/README.md`](wearos/README.md).

Lần mở đầu, đồng hồ hiện mã ghép đôi. Mở trang trợ lý, vào **Cài đặt › Thiết bị** và nhập mã.

## Cách hoạt động

```
đồng hồ                                         Assistant Core
  POST /device/pair/init ─────────────────────▶ user_code (hiện trên đồng hồ)
  POST /device/pair/token (hỏi theo interval) ─▶ device_id + device_secret (một lần)
  POST /voice/device-sessions ────────────────▶ token dùng một lần + websocket_url
  mic PCM 16 kHz ── WebSocket /v1/voice ──────▶ VAD → ASR → LLM → TTS
  loa + chữ      ◀─ PCM hoặc Opus, transcript ─
```

1. **Ghép đôi** (RFC 8628): `POST /device/pair/init` → đồng hồ hiện `user_code`, chủ nhập mã ở **Cài đặt › Thiết bị** trên trang trợ lý → đồng hồ hỏi `POST /device/pair/token` theo `interval` và nhận `device_id` + `device_secret` đúng một lần.
2. **Phiên voice**: `POST /voice/device-sessions` với header `Device-Id`/`Device-Secret` và body chọn `turn_detection` + định dạng âm thanh (PCM, hoặc Opus nếu đồng hồ giải mã được). `401` thì ghép đôi lại.
3. **Voice**: mở `websocket_url` (`/v1/voice`), gửi `session.start` với token dùng một lần, rồi nói theo giao thức `/v1/voice`.

Chi tiết đầy đủ nằm ở [`protocol/CONTRACT.md`](protocol/CONTRACT.md); các ví dụ JSON ở [`protocol/fixtures/`](protocol/fixtures/) là dữ liệu cho test của cả hai app.

```
protocol/      Contract + fixtures, sync.py
harmonyos/     App HarmonyOS (ArkTS)
wearos/        App Wear OS (Kotlin)
```

## Test

Mỗi app có test chạy trên máy tính, đọc `protocol/fixtures/`. Lệnh cụ thể nằm trong README của từng thư mục; CI chạy phần Wear OS trên mỗi push và pull request.

## Đồng bộ contract (dành cho maintainer)

Bản gốc của contract nằm trong repo server (private). `protocol/` là bản sao, đừng sửa tay. Sau khi contract đổi, maintainer có quyền truy cập repo server chạy:

```bash
python3 protocol/sync.py ../assistant-platform
```

Workflow `contract` kiểm tra bản sao còn khớp mỗi ngày; nó cần deploy key nên bỏ qua pull request từ fork.

## Giấy phép

[MIT](LICENSE)
