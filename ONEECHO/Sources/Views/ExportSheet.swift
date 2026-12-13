import SwiftUI

struct ExportSheet: View {
    let recording: Recording
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var working: String?
    @State private var sharePayload: SharePayload?

    var body: some View {
        NavigationStack {
            ZStack {
                EchoBackground()

                ScrollView {
                    VStack(spacing: 16) {
                        fileCard

                        VStack(alignment: .leading, spacing: 10) {
                            SectionLabel(title: "Định dạng âm thanh")
                            ForEach(ExportFormat.allCases) { format in
                                formatRow(format)
                            }
                        }

                        if recording.hasTranscript {
                            VStack(alignment: .leading, spacing: 10) {
                                SectionLabel(title: "Kèm văn bản")
                                textRow
                            }
                        }

                        Text("Tệp xuất được tạo trong bộ nhớ tạm và không ảnh hưởng bản gốc.")
                            .font(.echo(11))
                            .foregroundStyle(Echo.muted)
                            .multilineTextAlignment(.center)
                            .padding(.top, 4)
                    }
                    .padding(.horizontal, Echo.screenPadding)
                    .padding(.vertical, 18)
                }
                .scrollIndicators(.hidden)

                if working != nil {
                    ZStack {
                        Color.black.opacity(0.35).ignoresSafeArea()
                        VStack(spacing: 12) {
                            ProgressView().tint(Echo.accent)
                            Text(working ?? "")
                                .font(.echo(13, .medium))
                                .foregroundStyle(Echo.text)
                        }
                        .padding(24)
                        .background(Echo.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                }
            }
            .navigationTitle("Xuất bản ghi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Xong") { dismiss() }
                        .font(.echo(14, .semibold))
                }
            }
            .sheet(item: $sharePayload) { payload in
                ShareSheet(items: payload.items)
            }
        }
        .presentationDetents([.medium, .large])
        .tint(Echo.accent)
        .echoBanner()
    }

    private var fileCard: some View {
        EchoCard(padding: 16) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Echo.accent.opacity(0.12))
                        .frame(width: 48, height: 48)
                    Image(systemName: "waveform")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Echo.accent)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(recording.title)
                        .font(.echo(15, .semibold))
                        .foregroundStyle(Echo.text)
                        .lineLimit(1)
                    Text("\(Fmt.duration(recording.duration)) · \(Fmt.bytes(recording.fileSize))")
                        .font(.echo(12))
                        .foregroundStyle(Echo.muted)
                }
                Spacer()
            }
        }
    }

    private func formatRow(_ format: ExportFormat) -> some View {
        Button {
            export(format)
        } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(format.title)
                        .font(.echo(14.5, .semibold))
                        .foregroundStyle(Echo.text)
                    Text(format.detail)
                        .font(.echo(11.5))
                        .foregroundStyle(Echo.muted)
                }
                Spacer()
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Echo.accent)
                    .frame(width: 34, height: 34)
                    .background(Echo.accent.opacity(0.12), in: Circle())
            }
            .padding(14)
            .background(Echo.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Echo.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var textRow: some View {
        Button {
            exportText()
        } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Văn bản · TXT")
                        .font(.echo(14.5, .semibold))
                        .foregroundStyle(Echo.text)
                    Text("\(Fmt.words(recording.transcript)) từ · UTF-8")
                        .font(.echo(11.5))
                        .foregroundStyle(Echo.muted)
                }
                Spacer()
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Echo.accent)
                    .frame(width: 34, height: 34)
                    .background(Echo.accent.opacity(0.12), in: Circle())
            }
            .padding(14)
            .background(Echo.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Echo.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Work

    private func export(_ format: ExportFormat) {
        working = "Đang tạo tệp \(format.fileExtension.uppercased())…"
        let source = recording.fileURL

        Task.detached(priority: .userInitiated) {
            do {
                let output = try AudioEditor.export(url: source, format: format)
                await MainActor.run {
                    working = nil
                    Haptics.success()
                    sharePayload = SharePayload(items: [output])
                }
            } catch {
                await MainActor.run {
                    working = nil
                    store.banner = "Không xuất được tệp."
                }
            }
        }
    }

    private func exportText() {
        let url = LibraryPaths.uniqueExportURL(extension: "txt")
        let header = "\(recording.title)\n\(Fmt.dateTime(recording.createdAt)) · \(Fmt.duration(recording.duration))\n\n"
        do {
            try (header + recording.transcript).write(to: url, atomically: true, encoding: .utf8)
            sharePayload = SharePayload(items: [url])
            Haptics.success()
        } catch {
            store.banner = "Không tạo được tệp văn bản."
        }
    }
}
