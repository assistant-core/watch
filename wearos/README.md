# Assistant Watch — Wear OS

App Wear OS (Kotlin, Compose for Wear OS Material 3) nói chuyện với `assistant-server` theo [contract](../protocol/CONTRACT.md). App chạy độc lập (standalone), không cần app trên điện thoại.

## Cách dùng

1. Mở app lần đầu: đồng hồ hiện mã ghép đôi. Mở trang trợ lý, vào **Cài đặt › Thiết bị** và nhập mã.
2. **Chạm để nói.** Đồng hồ nghe đến khi bạn ngừng nói (VAD của server, `turn_detection: server_vad`), rồi đọc câu trả lời. Chạm lần nữa khi đang nghe để gửi ngay; chạm khi đang trả lời để dừng.
3. Mỗi lượt là một lần chạm. Không có hội thoại rảnh tay hay chạy nền.

## Cấu trúc

```
app/src/main/java/com/assistantcore/watch/
  protocol/   Message của contract (kotlinx.serialization)
  net/        ApiClient (OkHttp) + VoiceSocket (WebSocket)
  auth/       CredentialStore: DataStore + Tink, khoá trong Android Keystore
  audio/      Recorder (PCM16 16 kHz, khung 60 ms), ReplyPlayer (Opus/PCM), AudioSession
  pairing/    Màn hình ghép đôi (RFC 8628)
  voice/      Màn hình nói chuyện + VoiceViewModel
app/src/test/         Test JVM đọc protocol/fixtures
app/src/androidTest/  Test trên máy: giải mã Opus và phát hết câu trả lời
```

## Quyết định

| Chủ đề | Chọn | Lý do |
| --- | --- | --- |
| Hội thoại | Chạm để nói, từng lượt, phiên `/v1/voice` với `turn_detection: server_vad`; chạm khi đang nghe là huỷ lượt | Giống trợ lý trên Wear OS; không giữ mic/FGS, đỡ pin |
| Âm thanh trả lời | Opus nếu máy có decoder `audio/opus` (24 kHz), không thì PCM 16 kHz | Opus ~32 kbps so với PCM ~256 kbps qua Bluetooth proxy của điện thoại |
| Âm thanh gửi lên | PCM16 16 kHz | ASR của server nhận 16 kHz |
| Credential | DataStore + `datastore-tink`, khoá AES-GCM bọc bởi Keystore | `EncryptedSharedPreferences` đã deprecated |
| Backup | Tắt (`allowBackup=false`, `dataExtractionRules` loại trừ hết) | Secret gắn với đồng hồ này |
| Socket | Mở khi chạm, đóng sau 30 s rảnh hoặc khi app rời màn hình | Phiên giữ tài nguyên server; server tự đóng sau 120 s rảnh |
| Không có loa | Chỉ hiện chữ | Nhiều đồng hồ không có loa |

Một lượt nói giữ màn hình sáng; khi app rời màn hình, lượt đó dừng.

## Build

Cần JDK 17+ (dùng JBR của Android Studio) và Android SDK với `platforms;android-37.0`.

```bash
export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
./gradlew assembleDebug lintDebug testDebugUnitTest
./gradlew connectedDebugAndroidTest   # cần emulator hoặc đồng hồ
```

## Chạy với server local

```bash
adb reverse tcp:7007 tcp:7007
./gradlew installDebug
```

Bản debug gọi `http://localhost:7007` (chỉ bản debug được phép cleartext tới localhost). Bản release gọi `https://api.assistantcore.com`.

| Mục | Giá trị |
| --- | --- |
| applicationId | `com.assistantcore.watch` |
| minSdk / targetSdk / compileSdk | 30 / 36 / 37 |
| Thiết bị | Wear OS 3+ (Galaxy Watch 4+, Pixel Watch) |

## Chưa kiểm chứng

- Chưa chạy trên đồng hồ thật; mới chạy trên emulator Wear OS 5 (API 34).
- Chưa thử một lượt nói có câu trả lời thật (tốn phí ASR/LLM/TTS).
- Bản release (R8) chưa cài thử.
