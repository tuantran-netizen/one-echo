import SwiftUI

struct RecordingRow: View {
    let recording: Recording
    let folderName: String?
    @ObservedObject var player: AudioPlayer

    var onOpen: () -> Void
    var onFavorite: () -> Void
    var onRename: () -> Void
    var onMove: () -> Void
    var onDuplicate: () -> Void
    var onShare: () -> Void
    var onDelete: () -> Void

    private var isCurrent: Bool { player.isCurrent(recording.id) }

    var body: some View {
        EchoCard(padding: 12) {
            HStack(spacing: 12) {
                playButton

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(recording.title)
                            .font(.echo(15, .semibold))
                            .foregroundStyle(Echo.text)
                            .lineLimit(1)
                        if recording.isFavorite {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(Echo.warning)
                        }
                    }

                    HStack(spacing: 6) {
                        Text(Fmt.clock(recording.createdAt))
                            .font(.numeral(11.5, .medium))
                            .foregroundStyle(Echo.muted)
                        Text("·")
                            .font(.echo(11.5))
                            .foregroundStyle(Echo.muted.opacity(0.5))
                        Text(Fmt.duration(max(recording.duration, 0)))
                            .font(.numeral(11.5, .medium))
                            .foregroundStyle(Echo.muted)
                        if recording.transcriptionState == .running {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(Echo.accent)
                        }
                        if let folderName {
                            folderTag(folderName)
                        }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture(perform: onOpen)

                Spacer(minLength: 4)

                if !recording.peaks.isEmpty {
                    WaveformView(
                        peaks: Array(recording.peaks.prefix(44)),
                        progress: isCurrent ? player.progress : 0,
                        barColor: Echo.muted.opacity(0.28),
                        activeColor: Echo.accent,
                        minimumBar: 1.5
                    )
                    .frame(width: 42, height: 22)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onOpen)
                }

                menu
            }
        }
    }

    private var playButton: some View {
        Button {
            Haptics.tap()
            player.toggle(recording)
        } label: {
            ZStack {
                Circle()
                    .fill(isCurrent ? AnyShapeStyle(Echo.gradient) : AnyShapeStyle(Echo.surface2))
                    .frame(width: 40, height: 40)
                Image(systemName: player.isPlaying(recording.id) ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(isCurrent ? Echo.ink : Echo.text)
                    .offset(x: player.isPlaying(recording.id) ? 0 : 1)
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(player.isPlaying(recording.id) ? "Tạm dừng" : "Phát")
    }

    private func folderTag(_ name: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "folder.fill")
                .font(.system(size: 8))
            Text(name)
                .font(.echo(10, .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(Echo.accent)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Echo.accent.opacity(0.12), in: Capsule())
    }

    private var menu: some View {
        Menu {
            Button { onOpen() } label: { Label("Mở chi tiết", systemImage: "arrow.up.right.square") }
            Button { onFavorite() } label: {
                Label(recording.isFavorite ? "Bỏ yêu thích" : "Yêu thích",
                      systemImage: recording.isFavorite ? "star.slash" : "star")
            }
            Button { onRename() } label: { Label("Đổi tên", systemImage: "pencil") }
            Button { onMove() } label: { Label("Chuyển thư mục", systemImage: "folder") }
            Button { onDuplicate() } label: { Label("Nhân bản", systemImage: "square.on.square") }
            Button { onShare() } label: { Label("Chia sẻ tệp", systemImage: "square.and.arrow.up") }
            Divider()
            Button(role: .destructive) { onDelete() } label: { Label("Xoá", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Echo.muted)
                .frame(width: 30, height: 36)
                .contentShape(Rectangle())
        }
    }
}
