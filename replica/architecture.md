# Kiến trúc — ONE Echo

Bản dựng lại native của `tlm.voice.text.recorder`, viết mới bằng SwiftUI + AVFoundation. Không backend, không tài khoản, không đồng bộ.

## Chọn stack

| Lớp | Chọn | Lý do |
| --- | --- | --- |
| UI | SwiftUI, deployment target iOS 16.0 | Đúng target của app gốc; tránh API iOS 17 (`@Observable`, `.symbolEffect`, `onChange` hai tham số, `contentTransition`) để build được trên Xcode 15 lẫn 16 |
| Ghi âm | `AVAudioEngine` + một tap PCM | Một luồng mẫu nuôi ba đích: file m4a, waveform sống, nhận dạng giọng nói. `AVAudioRecorder` không làm được việc này mà không mở hai đường ghi |
| Mã hoá | `AVAudioFile` ghi AAC 96 kbps ở đúng sample rate / channel count của phần cứng | Không cần `AVAudioConverter`; tap và file cùng processing format nên ghi trực tiếp |
| Phát | `AVAudioPlayer` | Cần `rate` (0.5×–2×) và loop dễ hơn `AVPlayer`; đủ cho tệp cục bộ |
| Văn bản | `Speech` framework | On-device khi máy có model; live (buffer) và theo tệp (URL) |
| Cắt / xuất | `AVAudioFile` đọc–ghi khung | `AVAssetExportSession` không trả về đúng định dạng tuỳ biến (AAC bitrate, WAV 16-bit) một cách ổn định, và không cắt mẫu chính xác |
| Tóm tắt | Thuật toán trích xuất thuần Swift | Chạy offline, không giới hạn lượt, không phụ thuộc mạng hay khoá API |
| Lưu trữ | JSON + tệp trong `Documents` | Không cần migration, không phụ thuộc Core Data; dữ liệu người dùng mở được bằng app Files |
| Tạo project | XcodeGen (`project.yml`) | `project.pbxproj` là file nhị phân khó review; spec sinh lại được trên CI |
| Build IPA | GitHub Actions, không ký | Người dùng tự ký bằng Apple ID của mình |

## Bản đồ module

```
Sources/
  App/
    OneEchoApp.swift        @main; tạo LibraryStore; áp AppearanceMode; lưu khi rời foreground
    RootView.swift          3 tab, mini player, onboarding gate, chuyển filter
  Design/
    Theme.swift             Prefs keys, AppearanceMode, token Echo.*, Color(hex:), Font.echo/.numeral
    Components.swift        EchoBackground, EchoCard, Primary/SecondaryButton, CircleIcon, EchoChip,
                            EchoSegmented, EmptyStateView, EchoBanner (+ overlay modifier), ShareSheet, SectionLabel
    WaveformView.swift      WaveformView (Canvas), LiveBars, RecordButton, ScrubbableWaveform
  Models/
    Recording.swift         LibraryPaths, TranscriptionState, Recording, Folder, SortOption, LibraryFilter
  Store/
    LibraryStore.swift      @MainActor ObservableObject — nguồn dữ liệu duy nhất + SpeechLanguage
  Audio/
    AudioRecorder.swift     engine tap → file/level/speech; vòng đời ghi; RecorderError
    AudioPlayer.swift       transport dùng chung; Now Playing; remote commands
    AudioEditor.swift       trim, cut, enhance, export; ExportFormat; AudioEditorError
    WaveformAnalyzer.swift  peaks(from:count:), duration(of:)
  Speech/
    Transcriber.swift       chia đoạn + nhận dạng tuần tự + huỷ; TranscriptionJob, ResumeGate
    Summarizer.swift        tóm tắt trích xuất + stopwords vi/en
  Utilities/
    Formatters.swift        Fmt, Haptics, Device
  Views/
    LibraryView, RecordingRow, RecorderView, DetailView, TrimView, ExportSheet,
    FolderPickerSheet, FoldersView, SettingsView, OnboardingView, TextPromptSheet
```

## Trạng thái và luồng dữ liệu

`LibraryStore` là `@MainActor` và là nguồn duy nhất. View không giữ bản sao của `Recording`; view đọc qua `store.recording(with:)` để sau khi cập nhật thì mọi nơi thấy cùng dữ liệu.

```
View  --intent-->  LibraryStore  --mutate @Published-->  View (re-render)
                        |
                        +--> scheduleSave (debounce 400 ms) --> Documents/library.json
```

- `recordings` và `folders` là `private(set)`; thay đổi chỉ qua hàm của store.
- Ghi đĩa: debounce 400 ms cho thao tác thường, `saveNow()` cho thao tác mất dữ liệu (xoá, nhân bản, đổi thư mục) và khi app rời foreground.
- `didLoad` chặn ghi trước khi đọc xong, tránh ghi đè thư viện bằng danh sách rỗng lúc khởi động.

## Mô hình dữ liệu

```swift
struct Recording {
    id: UUID
    title: String
    fileName: String          // tên tệp trong Documents/Recordings
    createdAt: Date
    duration: TimeInterval
    folderID: UUID?
    isFavorite: Bool
    transcript: String
    summary: String
    peaks: [Float]            // 128 giá trị đã chuẩn hoá, dùng để vẽ
    transcriptionState: TranscriptionState  // idle | running | done | failed
    language: String          // "vi-VN" …
    fileSize: Int64
}

struct Folder { id: UUID; name: String; createdAt: Date }
```

Khoá ngoài là `folderID` (tuỳ chọn). Xoá thư mục chỉ bỏ liên kết, không xoá tệp.

Giải mã chịu lỗi: mỗi trường dùng `decodeIfPresent` với giá trị mặc định, nên một trường thiếu trong `library.json` không làm mất cả thư viện. `pruneMissingFiles()` loại bản ghi trỏ tới tệp đã bị xoá ngoài app (qua Files).

Đường dẫn:

```
Documents/Recordings/rec-<UUID>.m4a     tệp ghi âm, bản cắt, bản làm sạch
Documents/library.json                  chỉ mục
tmp/Exports/one-echo-<UUID>.<ext>       tệp xuất, không đụng bản gốc
```

## Đường ống ghi âm

```
AVAudioSession(.playAndRecord, .defaultToSpeaker, .allowBluetooth)
  → engine.inputNode.outputFormat(forBus: 0)
  → AVAudioFile(forWriting: AAC 96 kbps, processing: float32)
  → installTap(bus 0, bufferSize 2048)
        ├─ file.write(buffer)                 đĩa
        ├─ SFSpeechAudioBufferRecognitionRequest.append(buffer)   văn bản trực tiếp
        └─ level(buffer) → RMS → dB → chuẩn hoá → @Published levels (56 cột)
```

- Đồng hồ đếm chạy 30 Hz; `elapsed = accumulated + since(startedAt)` nên tạm dừng không trôi giờ.
- Bộ đếm cũng là nơi tự dừng: chạm `maxDuration = 4 * 3600` thì `stop()` và phát `.recordingAutoStopped` kèm `Output`. View bắt notification và lưu, nên ghi quá dài không mất dữ liệu.
- `stop()` trả `nil` nếu bản ghi ngắn dưới 0.6 giây, và xoá tệp rỗng — tránh rác trong thư viện khi người dùng bấm nhầm.
- Teardown có thứ tự: dừng timer → gỡ tap → dừng engine → đóng speech request → `file = nil` (giải phóng `AVAudioFile` để nó flush moov atom của AAC) → trả session về inactive.

Thứ tự đó quan trọng: đặt `file = nil` trước khi gỡ tap sẽ làm `write(from:)` ghi vào con trỏ đã giải phóng, và bỏ `file = nil` hoàn toàn sẽ để lại tệp m4a không có moov atom — tệp không phát được.

## Văn bản

Hai đường:

1. **Trực tiếp** — `SFSpeechAudioBufferRecognitionRequest` nhận buffer từ tap. `shouldReportPartialResults = true`, `addsPunctuation = true`, `taskHint = .dictation`. Khi máy hỗ trợ thì bật `requiresOnDeviceRecognition`.
2. **Theo tệp** — `Transcriber.transcribe(url:locale:onPartial:onFinish:)` chạy trong `Task.detached`:
   - tệp ≤ 52 giây: một request;
   - dài hơn: cắt thành đoạn 50 giây bằng `AudioEditor.trim` (AAC 160 kbps, thư mục tạm), nhận dạng tuần tự, ghép theo thứ tự, xoá đoạn tạm sau mỗi lần.
   - Mỗi request được gác bởi `ResumeGate` (một lần resume, dùng `NSLock`) và timeout 90 giây. Huỷ qua `TranscriptionJob.cancel()`, gọi cả `SFSpeechRecognitionTask.cancel()` lẫn resume continuation bằng `SpeechError.cancelled`, nên không có continuation treo.

Vì sao 50 giây: giới hạn thời lượng mỗi request của Speech framework không được công bố và thay đổi theo phiên bản iOS; 50 giây nằm dưới mọi ngưỡng đã gặp, và 90 giây timeout bao trùm cả đoạn dài nhất.

`onPartial` cập nhật `record.transcript` với `save: false` để không ghi đĩa 10 lần/giây; chỉ trạng thái cuối mới `save: true`.

## Tóm tắt

`Summarizer.summary(_:duration:)` — trích xuất:

1. Tách câu theo `.` `!` `?` `…` `\n`, bỏ câu dưới 12 ký tự.
2. Đếm tần suất từ sau khi lọc stopwords tiếng Việt và tiếng Anh.
3. Điểm câu = tổng tần suất từ / √(số từ) × hệ số vị trí (câu đầu 1.3, các câu sau giảm dần).
4. Lấy `min(3, max(1, n/3))` câu điểm cao nhất, sắp lại theo thứ tự gốc, thêm dòng đầu "Tóm tắt X phút ghi âm, Y từ."

Đây là tóm tắt trích xuất: câu trong kết quả là câu nguyên văn của bản ghi. Không sinh câu mới. Đổi lại: chạy offline, không giới hạn, không chi phí.

## Cắt, làm sạch, xuất

`AudioEditor` làm việc trên `AVAudioFile` với processing format của chính tệp nguồn:

- `trim(url:start:end:)` — chép `[startFrame, endFrame)` sang writer AAC 160 kbps; từ chối nếu còn ≤ 1000 frame.
- `cut(url:start:end:)` — chép phần trước và phần sau khoảng bị cắt, nối liền; từ chối nếu khoảng cắt trùm cả tệp.
- `enhance(url:)` — hai lượt: lượt 1 đo RMS từng cửa sổ 4096 frame và đỉnh, lấy phân vị 12% làm sàn nhiễu; lượt 2 gate mềm (RMS dưới `max(sàn × 1.9, 0.0012)` thì kéo về 0.15), làm mượt gain theo `0.55/0.45`, nhân hệ số chuẩn hoá `min(3.0, 0.86/peak)`, kẹp về `[-1, 1]`.
- `export(url:format:)` — `m4aHigh` 192 kbps, `m4aSmall` 64 kbps, `mp4` 128 kbps (AAC trong container MPEG-4), `wav` và `aifc` 16-bit PCM; chép toàn bộ khung. Container do đuôi tệp quyết định: `AVAudioFile` suy ra file type từ extension, nên `.aifc` ra AIFF-C và `.mp4` ra MPEG-4.

Mọi hàm trả `URL` trong `tmp/Exports`; không sửa tệp nguồn. Riêng luồng "thay thế bản gốc" trong `TrimView` mới di chuyển tệp mới vào `Documents/Recordings` rồi xoá tệp cũ và reset văn bản/tóm tắt/peaks.

## Trình bày (modals)

iOS 16 xử lý không ổn định khi một view gắn nhiều `.sheet`/`.alert`. Vì vậy mỗi màn hình có đúng **một** `@State var sheet: ActiveSheet?`:

```swift
struct ActiveSheet: Identifiable {
    let id = UUID()
    let kind: Kind
    enum Kind { case share([Any]), prompt(PromptState), move(Recording), export(Recording) }
}
```

`.confirmationDialog` dùng riêng vì không xung đột với `.sheet`; `.fullScreenCover` cho màn cắt cũng tách riêng.

Banner lỗi của store hiển thị inline ở Thư viện và qua modifier `.echoBanner()` ở các màn hình bị đẩy lên trên (chi tiết, cắt, xuất, thư mục), vì banner của Thư viện nằm sau modal.

## Đồng bộ và luồng nền

- `LibraryStore` là `@MainActor`: mọi thay đổi mô hình trên main.
- Việc nặng (phân tích peaks, cắt, làm sạch, xuất, nhận dạng) chạy trong `Task.detached`, kết quả trả về main bằng `await MainActor.run { }`.
- `refreshPeaks` chỉ điền peaks khi bản ghi còn ít hơn 64 giá trị, tránh ghi đè peaks đã có.

## Sai lệch so với bản gốc

| Điểm | Bản gốc | Bản này | Lý do |
| --- | --- | --- | --- |
| Đồng bộ iCloud | Có | Không | Cần entitlement `iCloud`; IPA không ký có entitlement sẽ bị iOS từ chối cài. Bật lại được nếu ký bằng tài khoản Developer |
| Tóm tắt | "AI summary" | Trích xuất on-device | Không phụ thuộc khoá API, chạy offline, không giới hạn lượt |
| Xuất MP4 | Có | Có (AAC trong MP4) | Giữ parity, không xuất video |
| Paywall | Có gói trả phí | Không có gì bị khoá | Yêu cầu: mọi tính năng miễn phí |

## Điểm cần kiểm khi chạy trên máy thật

- Thời lượng tối đa mỗi request nhận dạng: nếu iOS đổi ngưỡng, sửa `Transcriber.chunkSeconds` (50) và `chunkTimeout` (90).
- Bitrate AAC thực tế do encoder chọn có thể lệch mục tiêu vài %; `AVEncoderBitRateKey` là gợi ý, không phải hợp đồng.
- `UIBackgroundModes: audio` giữ engine chạy khi khoá máy, nhưng nếu người dùng bật Chế độ năng lượng thấp, iOS có thể ngắt session — `interruptionNotification` sẽ tạm dừng bản ghi và người dùng thấy đồng hồ đứng.
