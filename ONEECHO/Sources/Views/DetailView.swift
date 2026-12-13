import SwiftUI
import UIKit

struct DetailView: View {
    let id: UUID
    @ObservedObject var player: AudioPlayer
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var tab: Tab = .transcript
    @State private var editing = false
    @State private var draft = ""
    @State private var showDelete = false
    @State private var sheet: ActiveSheet?
    @State private var trimTarget: Recording?
    @State private var busyText: String?

    enum Tab: String, CaseIterable {
        case transcript, summary

        var title: String {
            switch self {
            case .transcript: return "Bản ghi"
            case .summary: return "Tóm tắt"
            }
        }
    }

    private var recording: Recording? { store.recording(with: id) }

    var body: some View {
        ZStack {
            EchoBackground()

            if let recording {
                content(recording)
            } else {
                VStack(spacing: 18) {
                    EmptyStateView(
                        icon: "trash",
                        title: "Bản ghi không còn",
                        message: "Tệp này đã bị xoá khỏi thiết bị."
                    )
                    SecondaryButton("Quay lại", systemImage: "chevron.left") { dismiss() }
                        .padding(.horizontal, 40)
                }
            }

            if let busyText {
                busyOverlay(busyText)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .tint(Echo.accent)
        .echoBanner()
        .sheet(item: $sheet) { active in
            switch active.kind {
            case .share(let items):
                ShareSheet(items: items)
            case .prompt(let state):
                TextPromptSheet(state: state)
            case .move(let recording):
                FolderPickerSheet(recording: recording)
            case .export(let recording):
                ExportSheet(recording: recording)
            }
        }
        .fullScreenCover(item: $trimTarget) { recording in
            TrimView(recording: recording, player: player)
        }
        .confirmationDialog("Xoá bản ghi?", isPresented: $showDelete, titleVisibility: .visible) {
            Button("Xoá", role: .destructive) {
                if let recording {
                    player.stop()
                    store.delete(recording)
                }
                dismiss()
            }
            Button("Huỷ", role: .cancel) {}
        } message: {
            Text("Tệp âm thanh và văn bản sẽ bị xoá khỏi thiết bị.")
        }
    }

    // MARK: - Content

    private func content(_ recording: Recording) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(recording)
                titleBlock(recording)
                playerCard(recording)
                transcriptMeta(recording)
                tabPicker
                tabContent(recording)
                infoCard(recording)
            }
            .padding(.horizontal, Echo.screenPadding)
            .padding(.top, 6)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
    }

    private func header(_ recording: Recording) -> some View {
        HStack {
            Button {
                Haptics.tap()
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Echo.text)
                    .frame(width: 38, height: 38)
                    .background(Echo.surface2, in: Circle())
            }
            .buttonStyle(.plain)

            Spacer()

            Menu {
                Button { rename(recording) } label: {
                    Label("Đổi tên", systemImage: "pencil")
                }
                Button { sheet = ActiveSheet(kind: .move(recording)) } label: {
                    Label("Chuyển thư mục", systemImage: "folder")
                }
                Button { openTrim(recording) } label: { Label("Cắt đoạn âm thanh", systemImage: "scissors") }
                Button { enhance(recording) } label: { Label("Làm sạch âm thanh", systemImage: "wand.and.stars") }
                Button { store.duplicate(recording) } label: { Label("Nhân bản", systemImage: "square.on.square") }
                Button { sheet = ActiveSheet(kind: .export(recording)) } label: {
                    Label("Xuất bản ghi", systemImage: "square.and.arrow.up")
                }
                Divider()
                Button(role: .destructive) { showDelete = true } label: { Label("Xoá", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Echo.text)
                    .frame(width: 38, height: 38)
                    .background(Echo.surface2, in: Circle())
            }
        }
    }

    private func titleBlock(_ recording: Recording) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(recording.title)
                .font(.echo(28, .bold))
                .foregroundStyle(Echo.text)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 7) {
                Text(Fmt.dateTime(recording.createdAt))
                Text("·")
                Text(Fmt.duration(recording.duration))
                if let folder = store.folderName(for: recording.folderID) {
                    Text("·")
                    Text(folder).foregroundStyle(Echo.accent)
                }
            }
            .font(.echo(12))
            .foregroundStyle(Echo.muted)
        }
    }

    // MARK: - Player

    private func playerCard(_ recording: Recording) -> some View {
        let active = player.isCurrent(recording.id)

        return EchoCard(padding: 16) {
            VStack(spacing: 14) {
                ScrubbableWaveform(
                    peaks: recording.peaks,
                    progress: active ? player.progress : 0
                ) { fraction in
                    if !player.isCurrent(recording.id) { player.load(recording) }
                    player.seek(fraction: fraction)
                }
                .frame(height: 74)

                HStack {
                    Text(Fmt.duration(active ? player.currentTime : 0))
                        .font(.numeral(12, .medium))
                        .foregroundStyle(Echo.text)
                    Spacer()
                    Text(Fmt.duration(recording.duration))
                        .font(.numeral(12, .medium))
                        .foregroundStyle(Echo.muted)
                }

                HStack(spacing: 34) {
                    Button { player.skip(-15) } label: {
                        Image(systemName: "gobackward.15")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(Echo.text)
                    }
                    .buttonStyle(.plain)

                    Button {
                        Haptics.press()
                        player.toggle(recording)
                    } label: {
                        ZStack {
                            Circle()
                                .fill(Echo.gradient)
                                .frame(width: 68, height: 68)
                                .shadow(color: Echo.accent.opacity(0.4), radius: 18, y: 8)
                            Image(systemName: player.isPlaying(recording.id) ? "pause.fill" : "play.fill")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(Echo.ink)
                                .offset(x: player.isPlaying(recording.id) ? 0 : 2)
                        }
                    }
                    .buttonStyle(.plain)

                    Button { player.skip(15) } label: {
                        Image(systemName: "goforward.15")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(Echo.text)
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity)

                HStack(spacing: 8) {
                    smallPill(title: rateLabel, icon: nil, active: player.rate != 1) {
                        player.cycleRate()
                    }
                    smallPill(
                        title: nil,
                        icon: "repeat",
                        active: player.isLooping
                    ) {
                        player.toggleLoop()
                    }

                    Spacer()

                    smallPill(title: "Cắt", icon: "scissors", active: false) {
                        openTrim(recording)
                    }
                    smallPill(title: nil, icon: "square.and.arrow.up", active: false) {
                        sheet = ActiveSheet(kind: .share([recording.fileURL]))
                    }
                }
            }
        }
    }

    private var rateLabel: String {
        let value = player.rate
        if value == floor(value) { return "\(Int(value))x" }
        return String(format: "%.2gx", value)
    }

    private func smallPill(title: String?, icon: String?, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                }
                if let title {
                    Text(title).font(.echo(12.5, .semibold))
                }
            }
            .foregroundStyle(active ? Echo.ink : Echo.muted)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(
                Capsule().fill(active ? AnyShapeStyle(Echo.gradient) : AnyShapeStyle(Echo.surface2))
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Transcript

    private func transcriptMeta(_ recording: Recording) -> some View {
        HStack(spacing: 8) {
            if recording.hasTranscript {
                Text(Fmt.readingTime(recording.transcript))
                    .font(.echo(11.5))
                    .foregroundStyle(Echo.muted)
            } else if recording.transcriptionState == .running {
                ProgressView().controlSize(.mini).tint(Echo.accent)
                Text("Đang chuyển văn bản…")
                    .font(.echo(11.5))
                    .foregroundStyle(Echo.muted)
            } else {
                Text("Chưa có văn bản")
                    .font(.echo(11.5))
                    .foregroundStyle(Echo.muted)
            }
            Spacer()
            if recording.hasTranscript {
                Button {
                    UIPasteboard.general.string = recording.transcript
                    Haptics.success()
                } label: {
                    Label("Chép", systemImage: "doc.on.doc")
                        .font(.echo(11.5, .semibold))
                        .foregroundStyle(Echo.muted)
                }
                .buttonStyle(.plain)

                Button {
                    exportText(recording)
                } label: {
                    Label("Xuất .txt", systemImage: "arrow.down.doc")
                        .font(.echo(11.5, .semibold))
                        .foregroundStyle(Echo.muted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 2)
    }

    private var tabPicker: some View {
        EchoSegmented(options: Tab.allCases, title: { $0.title }, selection: $tab)
    }

    @ViewBuilder
    private func tabContent(_ recording: Recording) -> some View {
        switch tab {
        case .transcript:
            transcriptTab(recording)
        case .summary:
            summaryTab(recording)
        }
    }

    @ViewBuilder
    private func transcriptTab(_ recording: Recording) -> some View {
        if recording.transcriptionState == .running && !recording.hasTranscript {
            EchoCard {
                VStack(spacing: 12) {
                    ProgressView().tint(Echo.accent)
                    Text("Đang nghe lại bản ghi để viết văn bản…")
                        .font(.echo(13))
                        .foregroundStyle(Echo.muted)
                    Text("Bản ghi dài được chia nhỏ để xử lý, có thể mất vài phút.")
                        .font(.echo(11))
                        .foregroundStyle(Echo.muted.opacity(0.8))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
        } else if recording.hasTranscript {
            EchoCard(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    if editing {
                        TextEditor(text: $draft)
                            .font(.echo(15))
                            .foregroundStyle(Echo.text)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 280)
                            .padding(8)
                            .background(Echo.surface2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                        HStack(spacing: 10) {
                            SecondaryButton("Huỷ", systemImage: "xmark") {
                                editing = false
                                draft = ""
                            }
                            PrimaryButton("Lưu văn bản", systemImage: "checkmark") {
                                var updated = recording
                                updated.transcript = draft
                                if !updated.hasSummary {
                                    updated.summary = Summarizer.summary(draft, duration: updated.duration)
                                }
                                store.update(updated)
                                editing = false
                                Haptics.success()
                            }
                        }
                    } else {
                        Text(recording.transcript)
                            .font(.echo(15))
                            .foregroundStyle(Echo.text.opacity(0.92))
                            .lineSpacing(6)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 10) {
                            SecondaryButton("Sửa", systemImage: "pencil") {
                                draft = recording.transcript
                                editing = true
                            }
                            SecondaryButton("Tạo lại", systemImage: "arrow.triangle.2.circlepath") {
                                store.transcribe(id: recording.id, force: true)
                            }
                        }
                        .padding(.top, 4)
                    }
                }
            }
        } else if recording.transcriptionState == .failed {
            EchoCard {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 26))
                        .foregroundStyle(Echo.warning)
                    Text("Chưa chuyển được văn bản")
                        .font(.echo(16, .semibold))
                        .foregroundStyle(Echo.text)
                    Text("Kiểm tra kết nối mạng, hoặc bật Nhận dạng giọng nói trong Cài đặt máy.")
                        .font(.echo(12.5))
                        .foregroundStyle(Echo.muted)
                        .multilineTextAlignment(.center)
                    PrimaryButton("Thử lại", systemImage: "arrow.clockwise") {
                        store.transcribe(id: recording.id, force: true)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
        } else {
            EchoCard {
                VStack(spacing: 12) {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 26))
                        .foregroundStyle(Echo.accent)
                    Text("Bản ghi chưa có văn bản")
                        .font(.echo(16, .semibold))
                        .foregroundStyle(Echo.text)
                    Text("Chuyển giọng nói thành văn bản ngay trên thiết bị, không gửi lên máy chủ.")
                        .font(.echo(12.5))
                        .foregroundStyle(Echo.muted)
                        .multilineTextAlignment(.center)
                    PrimaryButton("Tạo văn bản", systemImage: "waveform") {
                        store.transcribe(id: recording.id, force: true)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
        }
    }

    @ViewBuilder
    private func summaryTab(_ recording: Recording) -> some View {
        if recording.hasSummary {
            EchoCard(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 7) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 12))
                            .foregroundStyle(Echo.accent)
                        Text("Tóm tắt trên thiết bị")
                            .font(.echo(11, .bold))
                            .tracking(1)
                            .foregroundStyle(Echo.muted)
                    }
                    Text(recording.summary)
                        .font(.echo(15))
                        .foregroundStyle(Echo.text.opacity(0.92))
                        .lineSpacing(6)
                        .fixedSize(horizontal: false, vertical: true)
                    SecondaryButton("Tạo lại tóm tắt", systemImage: "arrow.triangle.2.circlepath") {
                        store.regenerateSummary(id: recording.id)
                    }
                }
            }
        } else {
            EchoCard {
                VStack(spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 26))
                        .foregroundStyle(Echo.accent)
                    Text("Chưa có tóm tắt")
                        .font(.echo(16, .semibold))
                        .foregroundStyle(Echo.text)
                    Text(recording.hasTranscript
                         ? "Tạo bản tóm tắt ngắn từ văn bản, tất cả ngay trên máy."
                         : "Cần có văn bản trước khi tóm tắt.")
                        .font(.echo(12.5))
                        .foregroundStyle(Echo.muted)
                        .multilineTextAlignment(.center)
                    if recording.hasTranscript {
                        PrimaryButton("Tạo tóm tắt", systemImage: "sparkles") {
                            store.regenerateSummary(id: recording.id)
                        }
                    } else {
                        PrimaryButton("Tạo văn bản trước", systemImage: "waveform") {
                            tab = .transcript
                            store.transcribe(id: recording.id, force: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
        }
    }

    // MARK: - Info

    private func infoCard(_ recording: Recording) -> some View {
        EchoCard(padding: 16) {
            VStack(spacing: 12) {
                infoRow(label: "Ngày tạo", value: Fmt.dateTime(recording.createdAt))
                infoRow(label: "Thời lượng", value: Fmt.duration(recording.duration))
                infoRow(label: "Dung lượng", value: Fmt.bytes(recording.fileSize))
                infoRow(label: "Thư mục", value: store.folderName(for: recording.folderID) ?? "Chưa xếp")
                infoRow(label: "Ngôn ngữ", value: SpeechLanguage.name(for: recording.language))
                infoRow(label: "Số từ", value: recording.hasTranscript ? "\(Fmt.words(recording.transcript))" : "—")
            }
        }
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.echo(12.5))
                .foregroundStyle(Echo.muted)
            Spacer()
            Text(value)
                .font(.echo(12.5, .medium))
                .foregroundStyle(Echo.text)
        }
    }

    // MARK: - Actions

    private func busyOverlay(_ text: String) -> some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView().tint(Echo.accent)
                Text(text)
                    .font(.echo(13, .medium))
                    .foregroundStyle(Echo.text)
            }
            .padding(26)
            .background(Echo.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Echo.border, lineWidth: 1)
            )
        }
        .transition(.opacity)
    }

    private func rename(_ recording: Recording) {
        sheet = ActiveSheet(kind: .prompt(PromptState(
            title: "Đổi tên bản ghi",
            initialText: recording.title,
            confirmTitle: "Lưu"
        ) { name in
            store.rename(recording, to: name)
        }))
    }

    private func openTrim(_ recording: Recording) {
        player.pause()
        trimTarget = recording
    }

    private func exportText(_ recording: Recording) {
        let url = LibraryPaths.uniqueExportURL(extension: "txt")
        let header = "\(recording.title)\n\(Fmt.dateTime(recording.createdAt)) · \(Fmt.duration(recording.duration))\n\n"
        do {
            try (header + recording.transcript).write(to: url, atomically: true, encoding: .utf8)
            sheet = ActiveSheet(kind: .share([url]))
        } catch {
            store.banner = "Không tạo được tệp văn bản."
        }
    }

    private func enhance(_ recording: Recording) {
        busyText = "Đang làm sạch âm thanh…"
        let url = recording.fileURL
        let title = recording.title
        let transcript = recording.transcript
        Task.detached(priority: .userInitiated) {
            do {
                let output = try AudioEditor.enhance(url: url)
                let duration = WaveformAnalyzer.duration(of: output)
                await MainActor.run {
                    store.addFile(
                        at: output,
                        title: "\(title) · sạch",
                        duration: duration,
                        transcript: transcript
                    )
                    busyText = nil
                    Haptics.success()
                }
            } catch {
                await MainActor.run {
                    busyText = nil
                    store.banner = "Không xử lý được tệp âm thanh."
                }
            }
        }
    }
}
