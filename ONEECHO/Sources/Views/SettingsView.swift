import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @AppStorage(Prefs.appearance) private var appearanceRaw = AppearanceMode.system.rawValue
    @AppStorage(Prefs.autoTranscribe) private var autoTranscribe = true
    @AppStorage(Prefs.haptics) private var hapticsEnabled = true
    @AppStorage(Prefs.speechLanguage) private var language = ""
    @AppStorage(Prefs.separateSpeakers) private var separateSpeakers = true

    @State private var showDeleteAll = false

    private var appearance: AppearanceMode {
        AppearanceMode(rawValue: appearanceRaw) ?? .system
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                appearanceCard
                recordingCard
                storageCard
                aboutCard
                dangerCard
            }
            .padding(.horizontal, Echo.screenPadding)
            .padding(.top, 10)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background(EchoBackground())
        .onAppear {
            if language.isEmpty {
                language = SpeechLanguage.deviceDefault()
            }
        }
        .confirmationDialog("Xoá toàn bộ bản ghi?", isPresented: $showDeleteAll, titleVisibility: .visible) {
            Button("Xoá tất cả", role: .destructive) {
                store.deleteAll()
                Haptics.warning()
            }
            Button("Huỷ", role: .cancel) {}
        } message: {
            Text("Toàn bộ tệp âm thanh, văn bản và thư mục sẽ bị xoá khỏi thiết bị. Không thể hoàn tác.")
        }
    }

    // MARK: - Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("TUỲ CHỈNH")
                .font(.echo(10, .bold))
                .tracking(2.6)
                .foregroundStyle(Echo.accent)
            Text("Cài đặt")
                .font(.echo(32, .bold))
                .foregroundStyle(Echo.text)
        }
    }

    private var appearanceCard: some View {
        EchoCard(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                SectionLabel(title: "Giao diện")
                HStack(spacing: 10) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Button {
                            appearanceRaw = mode.rawValue
                            Haptics.selection()
                        } label: {
                            VStack(spacing: 8) {
                                Image(systemName: mode.icon)
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(appearance == mode ? Echo.accent : Echo.muted)
                                Text(mode.title)
                                    .font(.echo(12, .semibold))
                                    .foregroundStyle(appearance == mode ? Echo.text : Echo.muted)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .fill(appearance == mode ? Echo.accent.opacity(0.10) : Echo.surface2)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .strokeBorder(appearance == mode ? Echo.accent.opacity(0.5) : Color.clear, lineWidth: 1.5)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var recordingCard: some View {
        EchoCard(padding: 16) {
            VStack(spacing: 4) {
                toggleRow(
                    icon: "text.badge.checkmark",
                    title: "Tự động chuyển văn bản",
                    subtitle: "Tạo văn bản ngay sau khi lưu bản ghi",
                    isOn: $autoTranscribe
                )
                Divider().background(Echo.border)
                toggleRow(
                    icon: "person.2.wave.2",
                    title: "Tách người nói",
                    subtitle: "Gắn nhãn Người nói 1 / 2 theo giọng, ngay trên máy",
                    isOn: $separateSpeakers
                )
                Divider().background(Echo.border)
                toggleRow(
                    icon: "hand.tap",
                    title: "Phản hồi rung",
                    subtitle: "Rung nhẹ khi chạm và khi lưu",
                    isOn: $hapticsEnabled
                )
                Divider().background(Echo.border)
                languageRow
                Divider().background(Echo.border)
                infoRow(
                    icon: "sparkles",
                    title: "Tóm tắt",
                    subtitle: SummaryGenerator.availabilityLabel
                )
                Divider().background(Echo.border)
                infoRow(
                    icon: "lock.shield",
                    title: "Xử lý trên thiết bị",
                    subtitle: "Nhận dạng giọng nói và tóm tắt không gửi audio lên máy chủ của ONE Echo"
                )
            }
            .onChange(of: hapticsEnabled) { value in
                Haptics.enabled = value
            }
        }
    }

    private var languageRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "character.bubble")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Echo.accent)
                .frame(width: 32, height: 32)
                .background(Echo.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text("Ngôn ngữ nhận dạng")
                    .font(.echo(14, .medium))
                    .foregroundStyle(Echo.text)
                Text("Dùng cho bản ghi mới")
                    .font(.echo(11))
                    .foregroundStyle(Echo.muted)
            }

            Spacer()

            Menu {
                ForEach(SpeechLanguage.supported, id: \.code) { item in
                    Button {
                        language = item.code
                        Haptics.selection()
                    } label: {
                        if language == item.code {
                            Label(item.name, systemImage: "checkmark")
                        } else {
                            Text(item.name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(SpeechLanguage.name(for: language))
                        .font(.echo(12.5, .semibold))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(Echo.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Echo.accent.opacity(0.10), in: Capsule())
            }
        }
        .padding(.vertical, 10)
    }

    private var storageCard: some View {
        let used = store.storageBytes()
        let free = Device.freeSpace
        let total = max(used + free, 1)
        let fraction = min(1, Double(used) / Double(total))

        return EchoCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(title: "Bộ nhớ")
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Echo.surface2)
                        Capsule()
                            .fill(Echo.gradient)
                            .frame(width: max(6, geometry.size.width * CGFloat(fraction)))
                    }
                }
                .frame(height: 9)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Fmt.bytes(used))
                            .font(.echo(15, .semibold))
                            .foregroundStyle(Echo.text)
                        Text("Bản ghi của ONE Echo")
                            .font(.echo(11))
                            .foregroundStyle(Echo.muted)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Fmt.bytes(free))
                            .font(.echo(15, .semibold))
                            .foregroundStyle(Echo.text)
                        Text("Còn trống trên máy")
                            .font(.echo(11))
                            .foregroundStyle(Echo.muted)
                    }
                }
            }
        }
    }

    private var aboutCard: some View {
        EchoCard(padding: 16) {
            VStack(spacing: 4) {
                infoRow(
                    icon: "waveform.circle.fill",
                    title: "ONE Echo",
                    subtitle: "Toàn bộ tính năng miễn phí · không quảng cáo"
                )
                Divider().background(Echo.border)
                infoRow(
                    icon: "internaldrive",
                    title: "Dữ liệu ở lại trên máy",
                    subtitle: "Không tài khoản, không đồng bộ đám mây, không theo dõi"
                )
                Divider().background(Echo.border)
                HStack {
                    Text("Phiên bản")
                        .font(.echo(12.5))
                        .foregroundStyle(Echo.muted)
                    Spacer()
                    Text(Device.appVersion)
                        .font(.numeral(12.5, .medium))
                        .foregroundStyle(Echo.text)
                }
                .padding(.vertical, 10)
            }
        }
    }

    private var dangerCard: some View {
        Button {
            showDeleteAll = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "trash")
                    .font(.system(size: 14, weight: .semibold))
                Text("Xoá toàn bộ bản ghi")
                    .font(.echo(14, .semibold))
                Spacer()
                Text(Fmt.bytes(store.storageBytes()))
                    .font(.echo(12))
                    .opacity(0.7)
            }
            .foregroundStyle(Echo.danger)
            .padding(16)
            .background(Echo.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Echo.danger.opacity(0.25), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Rows

    private func toggleRow(icon: String, title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Echo.accent)
                .frame(width: 32, height: 32)
                .background(Echo.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.echo(14, .medium))
                    .foregroundStyle(Echo.text)
                Text(subtitle)
                    .font(.echo(11))
                    .foregroundStyle(Echo.muted)
                    .lineLimit(2)
            }

            Spacer()

            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(Echo.accent)
        }
        .padding(.vertical, 10)
    }

    private func infoRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Echo.accent)
                .frame(width: 32, height: 32)
                .background(Echo.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.echo(14, .medium))
                    .foregroundStyle(Echo.text)
                Text(subtitle)
                    .font(.echo(11))
                    .foregroundStyle(Echo.muted)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
    }
}
