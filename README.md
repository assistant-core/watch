# Assistant Watch

Client giọng nói cho đồng hồ thông minh, kết nối tới `assistant-server` qua Voice API (`/v1/voice`). Mỗi hệ điều hành đồng hồ có một thư mục riêng; mọi app dùng chung một contract.

## Platforms

| Platform      | Thư mục                    | Trạng thái      | Thiết bị                          |
| ------------- | -------------------------- | --------------- | --------------------------------- |
| **HarmonyOS** | [`harmonyos/`](harmonyos/) | Đang phát triển | Huawei WATCH 5 (smart wearable); dòng GT/Fit là lite wearable, chưa chạy được |
| **Wear OS**   | [`wearos/`](wearos/)       | Đang phát triển | Wear OS 3+: Galaxy Watch 4+, Pixel Watch |
| **watchOS**   | —                          | Cần spike       | Apple Watch                       |

## Contract

Server là nguồn chuẩn: `assistant-server/docs/voice/watch.md` trong repo `assistant-platform`. Bản sao nằm ở [`protocol/CONTRACT.md`](protocol/CONTRACT.md), còn các ví dụ JSON nằm ở [`protocol/fixtures/`](protocol/fixtures/) để test của client đọc.

Đồng bộ lại sau mỗi lần contract đổi:

```bash
python3 protocol/sync.py ../assistant-platform
```

Tóm tắt:

1. **Ghép đôi** (RFC 8628): `POST /device/pair/init` → watch hiện `user_code`, chủ nhập mã ở Settings → Devices trên trang assistant → watch hỏi `POST /device/pair/token` theo `interval` và nhận `device_id` + `device_secret` đúng một lần.
2. **Phiên voice**: `POST /voice/device-sessions` với header `Device-Id`/`Device-Secret` và body chọn `turn_detection` + định dạng âm thanh (PCM, hoặc Opus nếu đồng hồ giải mã được). `401` thì ghép đôi lại.
3. **Voice**: mở `websocket_url` (`/v1/voice`), gửi `session.start` với token dùng một lần, rồi nói theo giao thức `/v1/voice`.

## Cấu trúc

```
protocol/      Bản sao contract + fixtures, sync.py
harmonyos/     App HarmonyOS (ArkTS)
wearos/        App Wear OS (Kotlin)
```
