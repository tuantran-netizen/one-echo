# ONE Echo

Ứng dụng ghi âm giọng nói native cho iOS: ghi âm không giới hạn, chuyển giọng nói thành văn bản ngay trên máy, tóm tắt, cắt đoạn, làm sạch âm thanh và xuất tệp. Toàn bộ tính năng miễn phí — không mua trong ứng dụng, không quảng cáo, không tài khoản.

Đây là bản dựng lại (clone) của ứng dụng "Ghi âm giọng nói app" trên App Store Việt Nam, viết lại từ đầu bằng SwiftUI và AVFoundation. Không có mã nguồn, tài nguyên hay nội dung nào của ứng dụng gốc trong repo này.

## Tính năng

| Nhóm | Chi tiết |
| --- | --- |
| Ghi âm | Không giới hạn thời lượng, ghi tiếp khi khoá máy (background audio), tạm dừng/tiếp tục, tự dừng ở 4 giờ, chặn khởi động khi máy còn dưới 80 MB |
| Văn bản trực tiếp | Nhận dạng giọng nói on-device trong lúc ghi, hiện chữ ngay trên màn hình ghi âm; bật được dịch trực tiếp sang ngôn ngữ khác ngay dưới phần chữ |
| Văn bản sau khi ghi | Whisper (Core ML) chạy trước — chịu được nhạc, vang và tiếng ồn phòng. Chưa tải mô hình thì lùi về `SpeechAnalyzer` trên iOS 26 (đọc cả tệp trong một phiên), hoặc iOS 16–18 cắt tại điểm im lặng gần mốc 45 giây (không cắt giữa từ) |
| Nhận dạng AI | Whisper small (486 MB) hoặc large-v3 (627 MB), tải trong Cài đặt và chạy hoàn toàn trên máy. Mô hình tải lúc dùng, không nhúng vào IPA |
| Tiền xử lý | Trước khi nhận dạng, audio được dựng lại: cắt rumble dưới 90 Hz, giảm nhiễu phổ, nhấn 2,5 kHz và 4,5 kHz (vùng phụ âm), chuẩn hoá mức, soft-limit đỉnh thay vì cắt phẳng |
| Nhận diện ngôn ngữ | Whisper tự đoán ngôn ngữ trong lúc giải mã. Với engine của Apple, ứng dụng thử 22 giây đầu qua vài ngôn ngữ, chấm theo số từ × độ tin cậy rồi xác nhận lại bằng `NLLanguageRecognizer` |
| Dịch | iOS 18 trở lên: dịch cả bản ghi sang 12 ngôn ngữ bằng bộ dịch trên máy của Apple, giữ nguyên lượt người nói |
| Xem văn bản | Văn bản chia thành đoạn vài câu, hoặc theo từng lượt người nói; mỗi lượt có mốc thời gian. Đoạn lỗi không còn bị coi là xong — trạng thái ghi rõ "chỉ được một phần" |
| Tóm tắt | iOS 26 + Apple Intelligence: mô hình trên máy viết Tóm tắt / Ý chính / Việc cần làm. Máy không hỗ trợ thì dùng bộ trích xuất (chấm điểm câu theo tần suất từ). Giao diện ghi rõ engine đang dùng |
| Tách người nói | Gắn nhãn Người nói 1 / 2. Khi Whisper chạy thì SpeakerKit (pyannote) làm; không thì ứng dụng tự tính: năng lượng để tìm đoạn có tiếng, MFCC trên từng cửa sổ 1,2 giây, k-means hai cụm với ngưỡng tách rõ ràng. Không đủ rõ thì giữ nguyên một người nói |
| Sửa văn bản | Sửa tay, chép, tạo lại, xuất `.txt` |
| Cắt / xoá đoạn | Kéo hai đầu waveform để chọn đoạn giữ lại, nghe thử đoạn chọn, lưu thành bản mới hoặc thay thế bản gốc |
| Làm sạch | Noise gate theo ngưỡng nhiễu đo được của chính tệp, làm mượt gain, chuẩn hoá đỉnh về 0.86 |
| Xuất | M4A 192 kbps, M4A 64 kbps, WAV 16-bit PCM, AIFC 16-bit, MP4 (AAC 128 kbps), TXT — tạo trong thư mục tạm, không đụng bản gốc |
| Thư viện | Tìm theo tên và nội dung văn bản, lọc yêu thích/thư mục, sắp xếp mới nhất/cũ nhất/dài nhất/A–Z, nhóm theo ngày |
| Thư mục | Tạo, đổi tên, xoá (bản ghi bên trong vẫn giữ), chuyển bản ghi giữa các thư mục |
| Khác | Nhân bản, đổi tên, yêu thích, chia sẻ tệp, nhập tệp âm thanh từ Files, mini player, phát nền + điều khiển trên màn hình khoá, tua ±15 giây, đổi tốc độ 0.5×–2×, lặp lại |
| Giao diện | Tối trước, theme "ink + mint", chuyển sáng/tối/hệ thống, haptics |

## Yêu cầu

- iOS 16.0 trở lên (iPhone hoặc iPad).
- Bản IPA trong repo là **bản không ký (unsigned)**. iOS không cài tệp chưa ký, nên bạn phải tự ký bằng Apple ID của mình.
- Muốn build tại máy: macOS + Xcode 26 (iOS 26 SDK) + [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). Bản dựng vẫn chạy trên iOS 16; chỉ SDK lúc build cần 26 vì `SpeechAnalyzer` và `FoundationModels`.

## Cài lên iPhone

### Cách 1 — Sideloadly (Windows hoặc macOS)

1. Tải `One-Echo-unsigned.ipa` từ mục **Artifacts** của lần chạy GitHub Actions gần nhất, hoặc từ **Releases** nếu có tag.
2. Cài [Sideloadly](https://sideloadly.io) và iTunes (bản Windows, từ trang Apple) trên máy tính.
3. Cắm iPhone, mở Sideloadly, kéo tệp `.ipa` vào ô **IPA**.
4. Nhập Apple ID của bạn ở ô **Apple ID**. Sideloadly sẽ hỏi mật khẩu (dùng app-specific password nếu bật 2FA).
5. Bấm **Start**. Đợi đến khi Sideloadly báo hoàn tất.
6. Trên iPhone: **Cài đặt → Cài đặt chung → VPN & Quản lý thiết bị → Nhà phát triển của bạn → Tin cậy**.
7. Mở ONE Echo, cấp quyền Micro và Nhận dạng giọng nói.

Chữ ký miễn phí hết hạn sau **7 ngày** — cài lại bằng Sideloadly để gia hạn. Tài khoản Developer Program (99 USD/năm) cho 1 năm.

### Cách 2 — AltStore

1. Cài [AltServer](https://altstore.io) trên máy tính, cài AltStore lên iPhone.
2. Mở AltStore trên iPhone → tab **My Apps** → dấu **+** → chọn tệp `.ipa` đã tải về máy.
3. Đăng nhập Apple ID khi được hỏi, đợi cài xong.

AltStore tự làm mới chữ ký khi iPhone cùng mạng với máy tính có AltServer.

### Cách 3 — ESign / TrollStore

Thiết bị đã jailbreak hoặc đang ở iOS hỗ trợ TrollStore: mở tệp `.ipa` bằng ESign/TrollStore và cài trực tiếp. TrollStore giữ ứng dụng vĩnh viễn, không hết hạn chữ ký.

## Build bằng GitHub Actions

Workflow [`.github/workflows/ios.yml`](.github/workflows/ios.yml) chạy trên `macos-15`:

1. `brew install xcodegen`
2. `xcodegen generate` trong thư mục `ONEECHO`
3. `xcodebuild -configuration Release -sdk iphoneos` với `CODE_SIGNING_ALLOWED=NO`
4. Đóng gói `Payload/ONEECHO.app` → `One-Echo-unsigned.ipa`
5. Upload artifact `ONE-Echo-unsigned-ipa`
6. Push lên `main` thì IPA được đính kèm vào release `latest`; push tag `v1.0.0` thì vào release mang tên tag.

Chạy tự động khi push lên `main`/`master` hoặc bằng tay (**Actions → Build unsigned IPA → Run workflow**). Nếu build lỗi, artifact `xcodebuild-log` giữ toàn bộ log của `xcodebuild` để đọc chỗ sai.

## Build tại máy

```bash
brew install xcodegen
cd ONEECHO
xcodegen generate
open ONEECHO.xcodeproj
```

Chọn team ký của bạn trong **Signing & Capabilities**, cắm iPhone, chạy. Không cần sửa `project.yml` — ký được đặt ở mức Xcode, không nằm trong spec.

Build dòng lệnh không ký:

```bash
cd ONEECHO
xcodegen generate
xcodebuild -project ONEECHO.xcodeproj -scheme ONEECHO \
  -configuration Release -sdk iphoneos -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
```

## Cấu trúc

```
ONEECHO/
  project.yml                  spec XcodeGen (nguồn thật của project)
  Resources/Info.plist         background audio, quyền micro + speech, file sharing
  Resources/Assets.xcassets/   AppIcon, AccentColor, LaunchBackground
  Sources/
    App/                       OneEchoApp, RootView (tab bar, mini player, onboarding)
    Design/                    Theme (token màu/typography), Components, WaveformView
    Models/                    Recording, Folder, đường dẫn thư viện
    Store/                     LibraryStore — nguồn dữ liệu duy nhất
    Audio/                     AudioRecorder, AudioPlayer, AudioEditor, WaveformAnalyzer
    Speech/                    Transcriber (chọn engine, chạy tách người nói), AnalyzerTranscriber (iOS 26), LegacyTranscriber (chia đoạn theo điểm lặng), Diarizer + MFCC, Transcript (segment/turn), SummaryGenerator + Summarizer
    Utilities/                 Fmt, Haptics, Device
    Views/                     Library, Recorder, Detail, Trim, Export, Folders, Settings…
scripts/make_icon.py           render icon 1024×1024 (Pillow, không cần asset ngoài)
scripts/check_symbols.py       đối chiếu mọi `Echo.*`, `Fmt.*`, `Prefs.*`… với khai báo thật
scripts/check_types.py         liệt kê type khai báo nhưng không dùng
scripts/check_calls.py         đối chiếu nhãn tham số ở call site với init đã khai báo
scripts/check_syntax.py        kiểm tra ngoặc, chuỗi, comment chưa đóng trong toàn bộ .swift
scripts/check_yaml.py          parse workflow + project.yml
replica/                       tài liệu recon/kiến trúc/thiết kế của bản clone
.github/workflows/ios.yml      build IPA
```

## Dữ liệu và quyền riêng tư

- Bản ghi lưu tại `Documents/Recordings/`, chỉ mục thư viện tại `Documents/library.json`. Bật `UIFileSharingEnabled` nên bạn mở được bằng app Files.
- Không có tài khoản, không analytics, không SDK bên thứ ba, không gọi máy chủ nào của ONE Echo.
- Nhận dạng giọng nói chạy trên máy. Whisper qua Core ML (argmax `WhisperKit`) là engine chính khi bạn đã tải mô hình trong Cài đặt. Không có mô hình thì dùng Speech framework của Apple: trên iOS 26 `SpeechAnalyzer` xử lý cả tệp ngay trên máy; trên iOS 16–18 `requiresOnDeviceRecognition` được bật trước, và nếu ngôn ngữ chưa có model trên máy, iOS có thể xử lý qua máy chủ của Apple — đây là hành vi của hệ thống, không phải của ứng dụng.
- Tải mô hình Whisper cần mạng một lần; sau đó mọi bước nhận dạng chạy offline. Ứng dụng không gọi máy chủ nào của ONE Echo.
- Tóm tắt dùng mô hình trên máy của Apple Intelligence (Foundation Models) khi thiết bị hỗ trợ; không hỗ trợ thì dùng thuật toán trích xuất. Cả hai chạy trên máy, không gọi mạng.

## Khác biệt so với ứng dụng gốc

- **Không có đồng bộ iCloud.** Bản không ký không mang entitlement iCloud; thêm vào sẽ khiến IPA không cài được. Dữ liệu nằm trên máy, có thể chuyển qua Files/AirDrop.
- **Tách người nói là ước lượng**, không phải kết quả của hệ thống: có Whisper thì SpeakerKit (pyannote) làm, không thì dựa trên đặc trưng giọng (MFCC) rồi gom cụm. Hai giọng rất giống nhau có thể bị gộp làm một, và tạp âm lớn làm giảm độ chính xác. Thà gộp còn hơn gán sai.
- **Bản dịch cần iOS 18** vì dùng bộ dịch trên máy của Apple, và cần gói ngôn ngữ đã tải trong Cài đặt máy → Ứng dụng → Dịch. Ứng dụng không mang theo dữ liệu dịch riêng.
- **Mọi tính năng đều mở.** Không paywall, không khoá xuất WAV, không giới hạn thời lượng.

## Giấy phép

Mã nguồn trong repo này viết mới. Icon do `scripts/make_icon.py` sinh ra. Không sử dụng nhãn hiệu, logo hay nội dung của ứng dụng gốc.
