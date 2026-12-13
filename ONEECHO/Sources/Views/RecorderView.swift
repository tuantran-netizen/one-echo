import AVFoundation
import SwiftUI
import UIKit

struct RecorderView: View {
    @ObservedObject var recorder: AudioRecorder
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var activeAlert: RecorderAlert?
    @State private var showDiscardWarning = false
    @State private var blink = false
    @State private var didFinish = false

    private enum RecorderAlert: Identifiable {
        case permission
        case error(String)

        var id: String {
            switch self {
            case .permission: return "permission"
            case .error(let message): return "error-\(message)"
            }
        }

        var title: String {
            switch self {
            case .permission: return "Cần quyền micro"
            case .error: return "Không ghi âm được"
            }
        }

        var message: String {
            switch self {
            case .permission: return "Bật Micro cho ONE Echo trong Cài đặt để bắt đầu ghi âm."
            case .error(let message): return message
            }
        }
    }

    var body: some View {
        ZStack {
            EchoBackground()

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 8)
                timerBlock
                bars
                caption
                Spacer(minLength: 8)
                controls
                hint
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 26)
        }
        .onAppear(perform: prepare)
        .onDisappear(perform: saveIfStillRecording)
        .onReceive(NotificationCenter.default.publisher(for: .recordingAutoStopped)) { note in
            guard !didFinish, let output = note.object as? AudioRecorder.Output else { return }
            didFinish = true
            store.addFile(
                at: output.url,
                title: store.suggestedTitle(),
                duration: output.duration,
                peaks: output.peaks,
                transcript: output.transcript
            )
            dismiss()
        }
        .alert(
            LocalizedStringKey(activeAlert?.title ?? ""),
            isPresented: Binding(
                get: { activeAlert != nil },
                set: { if !$0 { activeAlert = nil } }
            ),
            presenting: activeAlert
        ) { item in
            switch item {
            case .permission:
                Button("Mở Cài đặt") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                Button("Đóng", role: .cancel) { dismiss() }
            case .error:
                Button("Đóng", role: .cancel) {}
            }
        } message: { item in
            Text(item.message)
        }
        .confirmationDialog("Huỷ bản ghi này?", isPresented: $showDiscardWarning, titleVisibility: .visible) {
            Button("Xoá bản ghi", role: .destructive) {
                recorder.cancel()
                didFinish = true
                dismiss()
            }
            Button("Tiếp tục ghi", role: .cancel) {}
        } message: {
            Text("Đoạn ghi âm chưa lưu sẽ bị xoá.")
        }
        .onChange(of: recorder.errorMessage) { message in
            guard let message, !message.isEmpty else { return }
            activeAlert = .error(message)
            recorder.errorMessage = nil
        }
        .interactiveDismissDisabled(recorder.isRecording)
    }

    // MARK: - Sections

    private var topBar: some View {
        HStack {
            Button {
                if recorder.elapsed > 1 {
                    showDiscardWarning = true
                } else {
                    recorder.cancel()
                    didFinish = true
                    dismiss()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Echo.muted)
                    .frame(width: 38, height: 38)
                    .background(Echo.surface2, in: Circle())
            }
            .buttonStyle(.plain)

            Spacer()

            Text("GHI ÂM")
                .font(.echo(11, .bold))
                .tracking(2.2)
                .foregroundStyle(Echo.muted)

            Spacer()

            Text(store.preferredLanguageCode)
                .font(.echo(11, .semibold))
                .foregroundStyle(Echo.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Echo.accent.opacity(0.12), in: Capsule())
        }
    }

    private var timerBlock: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(recorder.isPaused ? Echo.warning : Echo.danger)
                    .frame(width: 8, height: 8)
                    .opacity(recorder.isPaused ? 1 : (blink ? 0.25 : 1))
                Text(recorder.isPaused ? "ĐÃ TẠM DỪNG" : "ĐANG GHI")
                    .font(.echo(10, .bold))
                    .tracking(2)
                    .foregroundStyle(recorder.isPaused ? Echo.warning : Echo.muted)
            }
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    blink = true
                }
            }

            Text(Fmt.duration(recorder.elapsed))
                .font(.numeral(66, .semibold))
                .foregroundStyle(Echo.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            Text("Tệp được lưu an toàn trên thiết bị")
                .font(.echo(12))
                .foregroundStyle(Echo.muted)
        }
        .padding(.top, 12)
    }

    private var bars: some View {
        LiveBars(levels: recorder.isPaused
                 ? Array(repeating: Float(0.02), count: recorder.levels.count)
                 : recorder.levels)
            .frame(height: 104)
            .padding(.horizontal, -6)
            .padding(.top, 22)
            .animation(.easeOut(duration: 0.12), value: recorder.levels)
    }

    @ViewBuilder
    private var caption: some View {
        let text = recorder.liveText.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack {
            if text.isEmpty {
                HStack(spacing: 7) {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 12))
                    Text(recorder.isPaused ? "Văn bản tạm dừng theo bản ghi" : "Đang nghe và viết văn bản…")
                        .font(.echo(12.5))
                }
                .foregroundStyle(Echo.muted)
            } else {
                Text(text)
                    .font(.echo(14))
                    .foregroundStyle(Echo.text.opacity(0.9))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Echo.surface.opacity(0.7), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Echo.border, lineWidth: 1)
                    )
            }
        }
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .center)
        .padding(.top, 12)
        .animation(.easeInOut(duration: 0.2), value: text)
    }

    private var controls: some View {
        HStack(spacing: 26) {
            CircleIcon(
                systemName: recorder.isPaused ? "play.fill" : "pause.fill",
                size: 56,
                tint: Echo.text,
                background: Echo.surface2
            ) {
                recorder.togglePause()
            }
            .disabled(!recorder.isRecording)
            .opacity(recorder.isRecording ? 1 : 0.4)

            RecordButton(isRecording: true, isPaused: recorder.isPaused) {
                finish()
            }

            CircleIcon(
                systemName: "trash",
                size: 56,
                tint: Echo.danger,
                background: Echo.surface2
            ) {
                showDiscardWarning = true
            }
            .opacity(recorder.elapsed > 1 ? 1 : 0.4)
            .disabled(recorder.elapsed <= 1)
        }
    }

    private var hint: some View {
        Text("Có thể khoá máy — ONE Echo vẫn ghi tiếp")
            .font(.echo(11))
            .foregroundStyle(Echo.muted.opacity(0.85))
            .padding(.top, 22)
    }

    // MARK: - Lifecycle

    private func prepare() {
        Haptics.enabled = UserDefaults.standard.object(forKey: Prefs.haptics) as? Bool ?? true
        recorder.usesLiveTranscription = true
        recorder.language = store.preferredLanguage
        guard !recorder.isRecording else { return }

        let permission = AVAudioSession.sharedInstance().recordPermission
        switch permission {
        case .granted:
            _ = recorder.start()
        case .undetermined:
            recorder.requestPermission { granted in
                if granted {
                    _ = recorder.start()
                } else {
                    activeAlert = .permission
                }
            }
        default:
            activeAlert = .permission
        }
    }

    private func finish() {
        guard !didFinish else { return }
        didFinish = true
        guard let output = recorder.stop() else {
            dismiss()
            return
        }
        store.addFile(
            at: output.url,
            title: store.suggestedTitle(),
            duration: output.duration,
            peaks: output.peaks,
            transcript: output.transcript
        )
        dismiss()
    }

    private func saveIfStillRecording() {
        guard !didFinish, recorder.isRecording else { return }
        didFinish = true
        if let output = recorder.stop() {
            store.addFile(
                at: output.url,
                title: store.suggestedTitle(),
                duration: output.duration,
                peaks: output.peaks,
                transcript: output.transcript
            )
        }
    }
}

extension LibraryStore {
    var preferredLanguageCode: String {
        if let code = UserDefaults.standard.string(forKey: Prefs.speechLanguage) {
            return code.uppercased()
        }
        return String(preferredLanguage.prefix(5)).uppercased()
    }
}
