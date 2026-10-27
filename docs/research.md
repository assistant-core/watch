# AI Assistant trên Smartwatch — Nghiên cứu thị trường

Tổng hợp cách các công ty và developer triển khai AI assistant trên đồng hồ thông minh.

---

## 1. Các ông lớn — Built-in Assistants

### Google Gemini (Wear OS)

| Thông tin     | Chi tiết                                                                                                                  |
| ------------- | ------------------------------------------------------------------------------------------------------------------------- |
| **Ra mắt**    | Tháng 7/2025 trên Wear OS                                                                                                 |
| **Yêu cầu**   | Wear OS 4+                                                                                                                |
| **Device**    | Pixel Watch, Samsung Galaxy Watch 7/8, OPPO, OnePlus, Xiaomi                                                              |
| **Tính năng** | Set reminder, tóm tắt tin nhắn, dịch thuật, ghi nhớ nhanh (parking spot, locker number), contextual answers theo location |
| **Kiến trúc** | Cloud-based, xử lý trên server Google, watch chỉ gửi voice → nhận kết quả                                                 |

> Gemini thay thế Google Assistant trên Wear OS. Tích hợp sâu hơn dự kiến với Wear OS 6.

### Apple Siri + Apple Intelligence (watchOS)

| Thông tin         | Chi tiết                                                                          |
| ----------------- | --------------------------------------------------------------------------------- |
| **Platform**      | watchOS, tích hợp sẵn                                                             |
| **Tính năng**     | Voice commands, Siri Shortcuts, predictive text, health insights                  |
| **AI mới (2025)** | Apple Intelligence (iOS 18.2+) → ChatGPT integration qua Siri system-wide         |
| **Kiến trúc**     | Hybrid: on-device ML cho health/predictions + Private Cloud Compute cho LLM tasks |

### Samsung Bixby + Galaxy AI (Galaxy Watch)

| Thông tin      | Chi tiết                                                                  |
| -------------- | ------------------------------------------------------------------------- |
| **Device**     | Galaxy Watch 7/8 (Wear OS)                                                |
| **Assistants** | Bixby (mặc định), Google Assistant, Alexa (cài từ Play Store)             |
| **Galaxy AI**  | Tóm tắt cuộc hội thoại, smart replies, phân tích giấc ngủ/workout bằng AI |
| **Kiến trúc**  | Cloud-based, sensor data + third-party AI algorithms                      |

---

## 2. Third-party Apps — Cách indie developer triển khai

### Petey AI (Apple Watch)

| Thông tin      | Chi tiết                                       |
| -------------- | ---------------------------------------------- |
| **Platform**   | Apple Watch (watchOS)                          |
| **AI Backend** | OpenAI API (ChatGPT)                           |
| **Giá**        | Free download, $7.99/tháng hoặc $69.99/năm     |
| **Kiến trúc**  | Watch app → HTTPS → OpenAI API → text response |
| **Input**      | Voice (speech-to-text trên device) + text      |

### WearGPT (Wear OS)

| Thông tin      | Chi tiết                                      |
| -------------- | --------------------------------------------- |
| **Platform**   | Wear OS (Android watches)                     |
| **AI Backend** | OpenAI API                                    |
| **Giá**        | Miễn phí trên Google Play                     |
| **Kiến trúc**  | Watch app → REST API → OpenAI → text response |

### WristAssist (Galaxy Watch / Wear OS)

| Thông tin     | Chi tiết                                                                 |
| ------------- | ------------------------------------------------------------------------ |
| **Tính năng** | ChatGPT + DALL-E trên watch                                              |
| **Input**     | Voice, text, multiple model choices                                      |
| **Kiến trúc** | Companion phone app quản lý settings/API key + watch app cho interaction |

### WearAI (Wear OS)

| Thông tin     | Chi tiết                           |
| ------------- | ---------------------------------- |
| **Tính năng** | Real-time voice chat với AI        |
| **Kiến trúc** | Voice streaming trực tiếp từ watch |

---

## 3. Custom / Startup Solutions

### Amazfit Active 2 Square (OpenAI Partnership)

- Powered by OpenAI — direct integration vào firmware
- AI assistant built-in, không cần app store

### Guangfan AI Watch (Trung Quốc)

- Watch + earbuds hoạt động **độc lập, không cần phone**
- Contextual awareness + proactive interaction
- Kiến trúc phân tán: **cloud + edge + device**

### Bee (bee.computer)

- Wearable AI pendant + smartwatch integration
- Ghi âm, tóm tắt, insights, reminders
- Multiple microphones + noise filtering

---

## 4. Kiến trúc phổ biến

### Pattern A: REST API (Text-based) — Đơn giản nhất

```
Watch → Speech-to-Text (on-device) → REST API → LLM → Text response → Watch
```

- **Dùng bởi**: Petey AI, WearGPT, WristAssist
- **Ưu**: Đơn giản, dễ implement
- **Nhược**: Không có voice response, latency cao, không real-time

### Pattern B: WebSocket Streaming (Voice) — Như assistant-watch của bạn ✅

```
Watch → WebSocket → PCM audio stream → Server (STT → LLM → TTS) → Audio stream → Watch
```

- **Dùng bởi**: WearAI, Xiaozhi, assistant-watch
- **Ưu**: Real-time, voice-in/voice-out, low latency
- **Nhược**: Phức tạp hơn, tốn bandwidth + battery

### Pattern C: Companion App (Phone relay)

```
Watch ←BT→ Phone App → Cloud AI → Phone App ←BT→ Watch
```

- **Dùng bởi**: WristAssist, nhiều health AI apps
- **Ưu**: Phone xử lý nặng, watch nhẹ, easy settings management
- **Nhược**: Phụ thuộc phone, thêm latency do Bluetooth

### Pattern D: On-device AI — Tương lai

```
Watch → Local ML model → Response (trên watch)
```

- **Dùng bởi**: Apple (health predictions), một số tính năng offline
- **Ưu**: Privacy, không cần internet, instant response
- **Nhược**: Limited model size, chỉ dùng cho task đơn giản

---

## 5. So sánh với assistant-watch

| Tiêu chí        | Petey AI        | WearGPT         | Gemini Watch   | **assistant-watch**       |
| --------------- | --------------- | --------------- | -------------- | ------------------------- |
| **Kiến trúc**   | REST            | REST            | Cloud (native) | **WebSocket streaming**   |
| **Voice I/O**   | Voice→Text only | Voice→Text only | Full voice     | **Full voice (PCM→OPUS)** |
| **Real-time**   | ❌              | ❌              | ✅             | **✅**                    |
| **Custom LLM**  | OpenAI only     | OpenAI only     | Gemini only    | **Multi-LLM**             |
| **Self-hosted** | ❌              | ❌              | ❌             | **✅**                    |
| **Auth**        | API key         | API key         | Google Account | **JWT + device pairing**  |
| **Platform**    | watchOS         | Wear OS         | Wear OS        | **HarmonyOS**             |

> **Nhận xét**: Approach của bạn (WebSocket voice streaming + self-hosted multi-LLM) là **advanced hơn** hầu hết third-party apps hiện tại, ngang tầm với Gemini/Siri native integration nhưng với lợi thế **tự host** và **chọn LLM tùy ý**.

---

## 6. Takeaways

1. **Đa số third-party apps chỉ dùng REST + text** — chưa có voice streaming thực sự
2. **Voice streaming (WebSocket)** là hướng đi đúng — Google Gemini cũng dùng pattern tương tự
3. **Companion app pattern** đáng cân nhắc nếu cần hỗ trợ devices không có Developer Mode (như GT6 non-Pro)
4. **Thị trường HarmonyOS watch apps** còn rất mới — ít cạnh tranh, cơ hội lớn
5. **Privacy & self-hosted** là unique selling point mạnh so với các giải pháp cloud-only
