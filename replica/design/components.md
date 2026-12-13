# Thành phần — ONE Echo

Spec của từng component, đúng như code trong `ONEECHO/Sources/Design/Components.swift` và các view. Số đo tính bằng point, hệ 4.

## Nguyên tắc chung

- Nền luôn là `EchoBackground` (bg + hai quầng radial). Không đặt view trực tiếp lên `Color.black`.
- Nội dung nằm trong card (`surface`) có hairline `border` 1 pt, bán kính 24 (card lớn) hoặc 20 (card nhỏ, tile).
- Chữ trên gradient là `Echo.ink`, không bao giờ là trắng.
- Mọi nút chỉ có icon phải có `accessibilityLabel`.
- Vùng chạm tối thiểu 44 × 44. Icon 15 pt vẫn nằm trong frame 38–44.

## EchoBackground

Quầng sáng trang trí phía sau toàn màn hình.

| Lớp | Giá trị |
| --- | --- |
| Nền | `Echo.bg` |
| Quầng 1 | mint, opacity 0.14, center (0.92, −0.05), endRadius 520 |
| Quầng 2 | cyan, opacity 0.10, center (0.05, 1.02), endRadius 480 |
| Kích thước | `ignoresSafeArea()` |

Quầng là gradient dọc, không phải blur ảnh — không tốn bộ nhớ texture và giữ được độ trong suốt khi chuyển theme.

## EchoCard

Khung chứa nội dung. `EchoCard(padding:content:)`, padding mặc định 18.

```
content
  .padding(padding)
  .frame(maxWidth: .infinity, alignment: .leading)
  .background(surface, radius 24)
  .overlay(strokeBorder border 1 pt, radius 24)
```

| Biến thể | padding | Dùng ở |
| --- | --- | --- |
| Mặc định | 18 | Khối trạng thái rỗng, info |
| Compact | 16 | Player card, transcript, settings |
| Row | 12 | `RecordingRow` |

Trạng thái: chỉ có một — card không đổi khi nhấn; phản hồi chạm nằm ở phần tử bên trong. Card nào bấm được thì bọc trong `Button` và đặt `.buttonStyle(.plain)`.

## PrimaryButton

Nút hành động chính, một nút mỗi màn hình.

| Thuộc tính | Giá trị |
| --- | --- |
| Cao | 52 |
| Bán kính | 18 |
| Nền | gradient mint → cyan |
| Chữ | `Echo.ink`, 16 semibold, icon 15 bold, cách chữ 8 |
| Rộng | `maxWidth: .infinity` |

Trạng thái:

- **Thường** — như trên, chạm phát `Haptics.tap()`.
- **Loading** — `ProgressView` thay icon, opacity nền 0.75, `disabled`.
- **Disabled** — dùng `.disabled` + `.opacity(0.5)` ở nơi gọi (TextPromptSheet khi ô tên rỗng).

## SecondaryButton

Hành động phụ, cùng hàng với Primary.

| Thuộc tính | Giá trị |
| --- | --- |
| Cao | 46 |
| Bán kính | 15 |
| Nền | `Echo.surface2` |
| Chữ | `Echo.text` 15 semibold; `destructive: true` → `Echo.danger` |

Trạng thái: thường, destructive. Không có loading — hành động phụ không được phép chặn UI.

## CircleIcon

Nút tròn chỉ icon (tạm dừng, xoá, đóng, back).

| Thuộc tính | Mặc định |
| --- | --- |
| Đường kính | 44 (Recorder dùng 56, header dùng 38) |
| Cỡ icon | `size × 0.36`, semibold |
| Nền | `Echo.surface2`, hình `Circle` |
| Màu icon | `Echo.text` |

Trạng thái: thường; `.disabled` + `.opacity(0.4)` khi hành động chưa hợp lệ (ví dụ xoá khi bản ghi dưới 1 giây). `.contentShape(Circle())` để cả vòng tròn nhận chạm.

## EchoChip

Chip lọc trong hàng cuộn ngang.

| Thuộc tính | Giá trị |
| --- | --- |
| Cao hiệu dụng | 9 × 2 padding dọc + 13 pt chữ ≈ 34 |
| Bán kính | capsule |
| Chọn | nền gradient, chữ `Echo.ink`, viền trong suốt |
| Không chọn | nền `surface2`, chữ `Echo.muted`, viền `border` 1 pt |
| Icon | 12 semibold, cách chữ 6 |

Trạng thái: chọn / không chọn. Chip "Thư mục mới" luôn ở trạng thái không chọn và mở sheet tạo thư mục.

## EchoSegmented

Segmented control tự vẽ, dùng cho tab Văn bản / Tóm tắt.

- Khung: `surface2`, bán kính 16, padding 4, khoảng cách 4.
- Mỗi đoạn: chữ 14 semibold, padding dọc 9, `maxWidth: .infinity`.
- Đoạn được chọn: nền `surface`, bán kính 12, đổ bóng đen 0.14 / radius 5 / y 2, di chuyển bằng `matchedGeometryEffect(id: "segment")`.
- Chuyển bằng spring response 0.3, damping 0.85 + `Haptics.selection()`.

## EmptyStateView

Trạng thái rỗng có hướng dẫn.

```
Vòng tròn 92 pt, accent 10%
  icon 34 light, accent
Tiêu đề 19 semibold
Mô tả 14, muted, căn giữa, lineSpacing 3
[Nút tuỳ chọn] chữ 14 semibold trên gradient, padding 20/11, capsule
```

Dùng ở: Thư viện rỗng, không có kết quả tìm, chưa có yêu thích, chưa có thư mục, bản ghi đã bị xoá. Nút chỉ hiện khi truyền `actionTitle` + `action`.

## EchoBanner

Thông báo lỗi không chặn.

- Nền `surface2`, bán kính 14, padding 12, viền `border`.
- Icon `info.circle.fill` 15, màu `Echo.warning`.
- Chữ 13, `Echo.text`, xuống dòng tự do.
- Nút đóng: `xmark` 11 bold, `muted`, padding 4.

Vị trí: inline dưới header ở Thư viện; overlay trên cùng ở màn chi tiết / cắt / xuất / thư mục qua `.echoBanner()` (vì banner của Thư viện bị modal che). Xuất hiện bằng `move(edge: .top) + opacity`, spring response 0.35.

## SectionLabel

Nhãn nhóm.

- Chữ 11 bold, in hoa, tracking 1.2, `Echo.muted`.
- Bên phải: giá trị phụ 11 semibold cùng màu ("6 bản ghi").

## WaveformView

Waveform tĩnh vẽ bằng `Canvas`.

| Tham số | Mặc định | Ghi chú |
| --- | --- | --- |
| `peaks` | — | 128 giá trị 0…1; rỗng → dùng `placeholder` 64 cột |
| `progress` | 0 | Phần đã phát tô `activeColor` |
| `barColor` | text 20% | Phần chưa phát |
| `activeColor` | accent | Phần đã phát |
| `minimumBar` | 2 | Chiều cao tối thiểu để cột luôn thấy |

Cách vẽ: mỗi cột rộng `slot × 0.54` (tối thiểu 1), căn giữa theo trục dọc, bán kính bằng nửa bề rộng cột. `.drawingGroup()` gộp thành một layer. `accessibilityHidden(true)` — thông tin âm thanh đã có ở thời lượng và nút phát.

Kích thước dùng: 42 × 22 trong row, 74 cao ở chi tiết, 132 ở màn cắt.

## LiveBars

Waveform cuộn cho màn ghi âm.

- 56 cột, cập nhật 30 Hz.
- Mỗi cột cao `max(3, level × height)`, rộng `slot × 0.44`.
- Gradient dọc mint → cyan, độ mờ tăng dần từ trái sang phải (`0.22 + 0.78 × i/(n−1)`) để mắt bám mép phải.
- Khi tạm dừng: mọi cột về 0.02, animation easeOut 0.12.

## RecordButton

Nút ghi âm chính.

| Vòng | Đường kính | Vai trò |
| --- | --- | --- |
| Halo | 150 | Viền accent 18%, chỉ hiện khi đang ghi và không tạm dừng; nhấp nhô 0.9 ↔ 1.05, 1.8 s |
| Quầng | 118 | accent 10% |
| Lõi | 86 | gradient + bóng accent 0.45 / radius 24 / y 10 |
| Glyph | 44 → 26 | vuông bo góc: 25 khi rảnh (hình tròn), 7 khi đang ghi (hình vuông dừng) |

Trạng thái: rảnh (tròn), đang ghi (vuông), tạm dừng (vuông, halo tắt). Animation glyph bằng spring mặc định của SwiftUI.

## ScrubbableWaveform

Waveform có playhead kéo được, dùng ở màn chi tiết.

- Waveform nền + đường playhead 1.5 pt cao hết khung, màu `text` 65%, ẩn khi progress < 0.001.
- `DragGesture(minimumDistance: 0)`: mọi chạm đều nhảy playhead tới vị trí chạm (`fraction = x / width`, kẹp 0…1), gọi `onScrub`.
- Không có haptic riêng khi kéo — haptic chỉ ở nút phát.

## RecordingRow

Một dòng bản ghi.

```
[Play 40]  Tiêu đề 15 semibold [+ sao 9]      [Waveform 42×22]  [⋯]
           giờ · thời lượng · spinner · [tag thư mục]
```

- Card compact padding 12, bán kính 24.
- Play: tròn 40, gradient khi là bản đang phát, `surface2` khi không; icon play/pause 13 bold, lệch 1 pt khi là play để quang học cân.
- Tag thư mục: capsule accent 12%, chữ 10 semibold, icon 8.
- Tiêu đề không vượt quá một dòng; phần giữa bấm mở chi tiết; waveform cũng mở chi tiết.
- Menu: Mở chi tiết, Yêu thích, Đổi tên, Chuyển thư mục, Nhân bản, Chia sẻ, Xoá (destructive).

## MiniPlayerBar

Thanh phát thu nhỏ, nằm trên tab bar.

- Nền `ultraThinMaterial`, bán kính 20, viền border, bóng đen 0.18.
- Play 38 gradient; tiêu đề 13 semibold; thanh tiến trình cao 3; thời lượng `monospacedDigit` 11; nút đóng 26.
- Bấm phần giữa mở chi tiết; nút đóng gọi `player.stop()`.
- Chỉ hiện khi `player.recordingID != nil` và không ở màn chi tiết; chuyển bằng `move(edge: .bottom) + opacity`.

## EchoTabBar

Thanh tab nổi.

- Nền `ultraThinMaterial`, capsule, viền border, bóng đen 0.22 / radius 18 / y 10.
- Mỗi tab: icon 15 semibold; tab đang chọn mở rộng hiện thêm chữ 12.5 semibold.
- Nền tab chọn: capsule `surface2` di chuyển bằng `matchedGeometryEffect(id: "tabHighlight")`, spring response 0.32.
- Chữ tab chọn `Echo.text`, còn lại `Echo.muted`.

## TextPromptSheet

Sheet nhập một dòng (đổi tên, tạo thư mục).

- `NavigationStack`, title inline, nút Huỷ ở phải.
- Ô nhập: nền `surface`, bán kính 14, padding 14, viền border; `submitLabel(.done)`.
- Nút xác nhận là PrimaryButton; disabled + opacity 0.5 khi chuỗi rỗng sau khi trim.
- `presentationDetents([.height(240)])`, tự focus sau 0.35 s để bàn phím đã trượt lên xong.

## ExportSheet

Sheet xuất tệp.

- `presentationDetents([.medium, .large])`.
- Card đầu: icon 48 trong tile accent 12%, tiêu đề 15 semibold, dòng phụ "thời lượng · dung lượng" 12.
- Năm hàng định dạng (M4A cao, M4A nhẹ, WAV, AIFC, MP4) là một hàng bấm được: tiêu đề 14.5 semibold + mô tả 11.5 muted + nút share 34 trong vòng accent 12%; nền `surface` bán kính 18, viền border. Nội dung cuộn được nên detent `.medium` vẫn dùng được.
- Đang xử lý: lớp phủ đen 0.35 + card `surface` với spinner và chữ trạng thái.
- Xong: mở `ShareSheet` (UIActivityViewController) ngay trong sheet.

## FolderPickerSheet

- Danh sách hàng chọn: icon trong tile 30, chữ 14.5 medium, dấu check khi đang thuộc thư mục đó; viền accent 40% cho hàng đang chọn.
- Khối tạo mới: ô nhập + nút "Tạo" trên gradient; tạo xong chuyển bản ghi vào thư mục mới và đóng.

## Rows trong Settings

- `toggleRow`: icon 14 semibold trong tile 32, tiêu đề 14 medium, phụ 11 muted (tối đa 2 dòng), `Toggle` tint accent, nhãn ẩn.
- `infoRow`: như trên nhưng không có toggle; phụ tối đa 3 dòng, `fixedSize` dọc.
- Thanh dung lượng: capsule cao 9, nền `surface2`, phần đã dùng gradient, tối thiểu 6 pt để luôn thấy.
- Card nguy hiểm: toàn bộ là nút, chữ + icon `Echo.danger`, nền danger 8%, viền danger 25%.

## Trim scrubber

- Hai tay kéo: capsule accent rộng 4 chạm hết chiều cao 132, tay nắm 20 × 44 bo 4 có 3 vạch ink, bóng accent 0.5; vùng chạm 44 × 132.
- Vùng ngoài đoạn chọn: `bg` opacity 0.62.
- Khung đoạn chọn: `strokeBorder` accent 2 pt, bán kính 10.
- Ba badge thời gian: nhãn 9.5 bold in hoa tracking 1, giá trị 17 semibold monospaced; badge "Đoạn giữ" nền accent 10% và chữ accent.
- Ràng buộc: hai tay không gần nhau dưới 2% thời lượng; kéo tay nào cũng dừng preview.

## Trạng thái toàn cục

| Trạng thái | Cách thể hiện |
| --- | --- |
| Đang tải danh sách | Không có spinner toàn màn hình; dữ liệu đọc đồng bộ từ JSON nhỏ |
| Đang chuyển văn bản | Spinner mini cạnh thời lượng trong row; card tiến trình ở tab Văn bản |
| Đang xử lý âm thanh | Lớp phủ mờ + spinner + chữ ("Đang cắt đoạn âm thanh…") |
| Lỗi | `EchoBanner` trong ngữ cảnh; alert riêng cho quyền micro |
| Mất quyền | Alert "Cần quyền micro" → mở Cài đặt hệ thống |
| Bản ghi bị xoá khi đang mở | EmptyStateView "Bản ghi không còn" + nút quay lại |
