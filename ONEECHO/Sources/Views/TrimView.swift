import AVFoundation
import SwiftUI

struct TrimView: View {
    let recording: Recording
    @ObservedObject var player: AudioPlayer
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var startFraction: Double = 0.0
    @State private var endFraction: Double = 1.0
    @State private var preview: AVAudioPlayer?
    @State private var previewTicker: Timer?
    @State private var isPreviewing = false
    @State private var busy: String?
    @State private var showReplaceConfirm = false

    private let minGap: Double = 0.02
    private let waveSpace = "trim-wave"

    private var duration: TimeInterval { max(recording.duration, 0.1) }
    private var startTime: TimeInterval { startFraction * duration }
    private var endTime: TimeInterval { endFraction * duration }
    private var selectionLength: TimeInterval { max(0, endTime - startTime) }

    var body: some View {
        ZStack {
            EchoBackground()

            VStack(spacing: 20) {
                header
                infoRow
                waveform
                timeRow
                selectionCard
                Spacer(minLength: 0)
                actions
            }
            .padding(.horizontal, Echo.screenPadding)
            .padding(.top, 8)
            .padding(.bottom, 26)

            if let busy {
                ZStack {
                    Color.black.opacity(0.4).ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView().tint(Echo.accent)
                        Text(busy)
                            .font(.echo(13, .medium))
                            .foregroundStyle(Echo.text)
                    }
                    .padding(26)
                    .background(Echo.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
            }
        }
        .onAppear { player.pause() }
        .onDisappear { stopPreview() }
        .echoBanner()
        .confirmationDialog("Thay thế bản gốc?", isPresented: $showReplaceConfirm, titleVisibility: .visible) {
            Button("Thay thế", role: .destructive) { replaceOriginal() }
            Button("Huỷ", role: .cancel) {}
        } message: {
            Text("Bản ghi gốc sẽ bị cắt và văn bản cũ sẽ được tạo lại.")
        }
    }

    // MARK: - Pieces

    private var header: some View {
        HStack {
            Button {
                stopPreview()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Echo.muted)
                    .frame(width: 38, height: 38)
                    .background(Echo.surface2, in: Circle())
            }
            .buttonStyle(.plain)

            Spacer()

            VStack(spacing: 2) {
                Text("Cắt đoạn")
                    .font(.echo(16, .bold))
                    .foregroundStyle(Echo.text)
                Text(recording.title)
                    .font(.echo(11))
                    .foregroundStyle(Echo.muted)
                    .lineLimit(1)
            }

            Spacer()

            Menu {
                Button { saveAsNew() } label: { Label("Lưu thành bản mới", systemImage: "plus.square.on.square") }
                Button { showReplaceConfirm = true } label: { Label("Thay thế bản gốc", systemImage: "arrow.triangle.2.circlepath") }
            } label: {
                Text("Lưu")
                    .font(.echo(14, .bold))
                    .foregroundStyle(Echo.ink)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Echo.gradient, in: Capsule())
            }
        }
    }

    private var infoRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.draw")
                .font(.system(size: 11))
                .foregroundStyle(Echo.muted)
            Text("Kéo hai đầu để chọn đoạn giữ lại")
                .font(.echo(11.5))
                .foregroundStyle(Echo.muted)
            Spacer()
        }
    }

    private var waveform: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let startX = width * CGFloat(startFraction)
            let endX = width * CGFloat(endFraction)

            ZStack(alignment: .leading) {
                WaveformView(
                    peaks: recording.peaks,
                    progress: 0,
                    barColor: Echo.muted.opacity(0.30),
                    activeColor: Echo.accent.opacity(0.95),
                    minimumBar: 2
                )

                Rectangle()
                    .fill(Echo.bg.opacity(0.62))
                    .frame(width: max(0, startX))
                    .frame(maxHeight: .infinity, alignment: .leading)

                Rectangle()
                    .fill(Echo.bg.opacity(0.62))
                    .frame(width: max(0, width - endX))
                    .offset(x: endX)

                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Echo.accent, lineWidth: 2)
                    .frame(width: max(0, endX - startX))
                    .offset(x: startX)

                handle(x: startX)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named(waveSpace))
                            .onChanged { value in
                                let fraction = Double(value.location.x / width)
                                startFraction = min(max(0, fraction), endFraction - minGap)
                                stopPreview()
                            }
                    )

                handle(x: endX)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named(waveSpace))
                            .onChanged { value in
                                let fraction = Double(value.location.x / width)
                                endFraction = max(min(1, fraction), startFraction + minGap)
                                stopPreview()
                            }
                    )
            }
            .coordinateSpace(name: waveSpace)
        }
        .frame(height: 132)
        .frame(maxWidth: .infinity)
    }

    private func handle(x: CGFloat) -> some View {
        ZStack {
            Capsule()
                .fill(Echo.accent)
                .frame(width: 4, height: 132)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Echo.accent)
                .frame(width: 20, height: 44)
                .overlay(
                    VStack(spacing: 3) {
                        ForEach(0..<3, id: \.self) { _ in
                            Capsule()
                                .fill(Echo.ink)
                                .frame(width: 9, height: 1.6)
                        }
                    }
                )
                .shadow(color: Echo.accent.opacity(0.5), radius: 8)
        }
        .frame(width: 44, height: 132)
        .contentShape(Rectangle())
        .offset(x: x - 22)
    }

    private var timeRow: some View {
        HStack {
            timeBadge(title: "Bắt đầu", value: Fmt.duration(startTime))
            Spacer()
            timeBadge(title: "Đoạn giữ", value: Fmt.duration(selectionLength), highlighted: true)
            Spacer()
            timeBadge(title: "Kết thúc", value: Fmt.duration(endTime))
        }
    }

    private func timeBadge(title: String, value: String, highlighted: Bool = false) -> some View {
        VStack(spacing: 3) {
            Text(title.uppercased())
                .font(.echo(9.5, .bold))
                .tracking(1)
                .foregroundStyle(Echo.muted)
            Text(value)
                .font(.numeral(17, .semibold))
                .foregroundStyle(highlighted ? Echo.accent : Echo.text)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(highlighted ? Echo.accent.opacity(0.10) : Echo.surface)
        )
    }

    private var selectionCard: some View {
        EchoCard(padding: 16) {
            HStack(spacing: 14) {
                Button {
                    isPreviewing ? stopPreview() : playSelection()
                } label: {
                    ZStack {
                        Circle()
                            .fill(Echo.surface2)
                            .frame(width: 46, height: 46)
                        Image(systemName: isPreviewing ? "stop.fill" : "play.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Echo.text)
                            .offset(x: isPreviewing ? 0 : 1)
                    }
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 3) {
                    Text(isPreviewing ? "Đang nghe thử" : "Nghe thử đoạn chọn")
                        .font(.echo(14, .semibold))
                        .foregroundStyle(Echo.text)
                    Text("Bản gốc dài \(Fmt.duration(duration))")
                        .font(.echo(11.5))
                        .foregroundStyle(Echo.muted)
                }

                Spacer()

                Button {
                    startFraction = 0
                    endFraction = 1
                    stopPreview()
                } label: {
                    Text("Đặt lại")
                        .font(.echo(12, .semibold))
                        .foregroundStyle(Echo.muted)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Echo.surface2, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            SecondaryButton("Huỷ", systemImage: "xmark") {
                stopPreview()
                dismiss()
            }
            PrimaryButton("Lưu bản mới", systemImage: "checkmark") {
                saveAsNew()
            }
        }
    }

    // MARK: - Preview

    private func playSelection() {
        stopPreview()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
            try session.setActive(true)
            let audio = try AVAudioPlayer(contentsOf: recording.fileURL)
            audio.currentTime = startTime
            audio.prepareToPlay()
            audio.play()
            preview = audio
            isPreviewing = true

            let ticker = Timer(timeInterval: 0.05, repeats: true) { _ in
                guard let audio = preview else { return }
                if audio.currentTime >= endTime || !audio.isPlaying {
                    stopPreview()
                }
            }
            RunLoop.main.add(ticker, forMode: .common)
            previewTicker = ticker
        } catch {
            store.banner = "Không nghe thử được đoạn này."
        }
    }

    private func stopPreview() {
        previewTicker?.invalidate()
        previewTicker = nil
        preview?.stop()
        preview = nil
        isPreviewing = false
    }

    // MARK: - Commit

    private func saveAsNew() {
        guard selectionLength >= 0.5 else {
            store.banner = "Đoạn chọn quá ngắn."
            return
        }
        busy = "Đang cắt đoạn âm thanh…"
        let start = startTime
        let end = endTime
        let source = recording.fileURL
        let title = recording.title

        Task.detached(priority: .userInitiated) {
            do {
                let output = try AudioEditor.trim(url: source, start: start, end: end)
                let length = WaveformAnalyzer.duration(of: output)
                await MainActor.run {
                    store.addFile(at: output, title: "\(title) · cắt", duration: length > 0 ? length : end - start)
                    busy = nil
                    Haptics.success()
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    busy = nil
                    store.banner = "Không cắt được đoạn này."
                }
            }
        }
    }

    private func replaceOriginal() {
        guard selectionLength >= 0.5 else {
            store.banner = "Đoạn chọn quá ngắn."
            return
        }
        busy = "Đang thay thế bản gốc…"
        let start = startTime
        let end = endTime
        let source = recording.fileURL
        let original = recording

        Task.detached(priority: .userInitiated) {
            do {
                let output = try AudioEditor.trim(url: source, start: start, end: end)
                let destination = LibraryPaths.uniqueAudioURL()
                let manager = FileManager.default
                if manager.fileExists(atPath: destination.path) {
                    try? manager.removeItem(at: destination)
                }
                try manager.moveItem(at: output, to: destination)
                let length = WaveformAnalyzer.duration(of: destination)
                await MainActor.run {
                    if manager.fileExists(atPath: original.fileURL.path) {
                        try? manager.removeItem(at: original.fileURL)
                    }
                    var updated = original
                    updated.fileName = destination.lastPathComponent
                    updated.duration = length > 0 ? length : end - start
                    updated.fileSize = (try? manager.attributesOfItem(atPath: destination.path)[.size] as? Int64) ?? 0
                    updated.peaks = []
                    updated.transcript = ""
                    updated.summary = ""
                    updated.transcriptionState = .idle
                    store.update(updated)
                    store.refreshPeaks(for: updated.id)
                    busy = nil
                    Haptics.success()
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    busy = nil
                    store.banner = "Không thay thế được bản gốc."
                }
            }
        }
    }
}
