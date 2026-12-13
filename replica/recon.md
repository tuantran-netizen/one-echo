# Recon — Ghi âm giọng nói app (Rhythmix OU)

Nguồn: `https://apps.apple.com/vn/app/id1515080485`, metadata từ `itunes.apple.com/lookup?id=1515080485&country=vn`, và 6 ảnh marketing lưu tại `replica/screens/original-1..6.jpg`.

| Trường | Giá trị |
| --- | --- |
| Tên hiển thị | Ghi âm giọng nói app |
| Nhà phát triển | Rhythmix OU |
| Bundle id | `tlm.voice.text.recorder` |
| App Store id | 1515080485 |
| Yêu cầu hệ thống | iOS 16.0+ |
| Danh mục | Productivity / Utilities |
| Mô hình doanh thu | Mua trong ứng dụng (paywall cho tính năng nâng cao) |

## Định vị

Ứng dụng ghi âm theo hướng "ghi âm xong là có văn bản": ghi âm dài, chuyển giọng nói thành văn bản, tóm tắt bằng AI, cắt và xuất tệp. Bán theo gói thuê bao; bản dựng lại này bỏ toàn bộ paywall.

## Màn hình suy ra từ ảnh marketing + mô tả

| # | Màn hình | Thành phần chính |
| --- | --- | --- |
| S01 | Thư viện / danh sách bản ghi | Danh sách bản ghi kèm thời lượng, ngày, nút phát nhanh; nút ghi âm nổi |
| S02 | Đang ghi âm | Đồng hồ đếm, waveform sống, nút tạm dừng / dừng, chỉ báo ghi |
| S03 | Chi tiết bản ghi | Phát lại + waveform, hai tab Văn bản / Tóm tắt, menu hành động |
| S04 | Chuyển văn bản trực tiếp | Văn bản hiện dần trong lúc nói |
| S05 | Cắt / xoá đoạn | Hai tay kéo trên waveform, nghe thử, lưu |
| S06 | Xuất / chia sẻ | Chọn định dạng, share sheet của hệ thống |
| S07 | Thư mục | Nhóm bản ghi theo môn học / dự án |
| S08 | Cài đặt | Giao diện, ngôn ngữ nhận dạng, iCloud |

## Luồng người dùng

```
Mở app → (lần đầu) onboarding xin quyền micro + speech
      → Thư viện
Ghi âm: Thư viện → nút ghi → ghi (văn bản hiện dần) → dừng → lưu vào Thư viện
Văn bản: Thư viện → chọn bản ghi → tab Văn bản → (tự động hoặc bấm tạo) → sửa/chép/xuất
Tóm tắt: Chi tiết → tab Tóm tắt → tạo → đọc
Cắt: Chi tiết → Cắt → kéo hai đầu → nghe thử → lưu bản mới | thay bản gốc
Xuất: Chi tiết → Xuất → chọn M4A/WAV/TXT → share sheet
Tổ chức: Thư mục → tạo → chuyển bản ghi vào thư mục
```

## Mô hình dữ liệu suy ra

```
Recording  1 —— *  (thuộc) Folder? 
Recording:
  id, title, fileName, createdAt, duration
  folderID?, isFavorite
  transcript, summary, peaks[]
  transcriptionState, language, fileSize
Folder:
  id, name, createdAt
```

Quan hệ: một bản ghi thuộc tối đa một thư mục; xoá thư mục không xoá bản ghi.

## Ghi chú

- Ảnh marketing chỉ cho thấy trạng thái "đẹp nhất"; các trạng thái rỗng, lỗi, đang xử lý, mất quyền đều là suy luận từ hành vi chuẩn của iOS.
- Mức độ "AI summary" của bản gốc không kiểm chứng được từ bên ngoài (không rõ on-device hay gọi server). Bản dựng lại chọn hướng on-device trích xuất, ghi rõ trong `architecture.md`.
- Số liệu giá và các gói IAP không đưa vào đây vì bản dựng lại bỏ toàn bộ paywall.
