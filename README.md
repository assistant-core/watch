# Assistant Watch

Client giọng nói cho đồng hồ thông minh, kết nối tới `assistant-server` qua `/voice/ws`. Mỗi hệ điều hành đồng hồ có một thư mục riêng; mọi app dùng chung một contract.

## Platforms

| Platform      | Thư mục                    | Trạng thái      | Thiết bị                          |
| ------------- | -------------------------- | --------------- | --------------------------------- |
| **HarmonyOS** | [`harmonyos/`](harmonyos/) | Đang phát triển | Huawei Watch GT6, Watch Fit 3     |
| **Wear OS**   | `wearos/`                  | Kế hoạch        | Samsung Galaxy Watch, Pixel Watch |
| **watchOS**   | —                          | Cần spike       | Apple Watch                       |

## Contract

Server là nguồn chuẩn: `assistant-server/docs/voice/watch.md` trong repo `assistant-platform`. Bản sao nằm ở [`protocol/CONTRACT.md`](protocol/CONTRACT.md), còn các ví dụ JSON nằm ở [`protocol/fixtures/`](protocol/fixtures/) để test của client đọc.

Đồng bộ lại sau mỗi lần contract đổi:

```bash
python3 protocol/sync.py ../assistant-platform
```

Tóm tắt:

1. **Ghép đôi** (RFC 8628): `POST /device/pair/init` → watch hiện `user_code`, chủ nhập mã ở Settings → Devices trên trang assistant → watch hỏi `POST /device/pair/token` theo `interval` và nhận `device_id` + `device_secret` đúng một lần.
2. **Voice token**: `POST /voice/device-session-token` với header `Device-Id`/`Device-Secret`. `401` thì ghép đôi lại.
3. **Voice**: `WS /voice/ws?from=watch&device-id=…&assistant-id=…`. `hello` gửi `output_format: "pcm"` nếu đồng hồ không giải mã được Opus, và `features.contract: 1`.

## Cấu trúc

```
protocol/      Bản sao contract + fixtures, sync.py
harmonyos/     App HarmonyOS (ArkTS)
wearos/        App Wear OS (Kotlin, sắp có)
docs/          Nghiên cứu thị trường và nền tảng
```

## Docs

- [Nghiên cứu: trợ lý AI trên đồng hồ](docs/research.md)
