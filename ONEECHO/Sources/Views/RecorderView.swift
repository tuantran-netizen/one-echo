import AVFoundation
import SwiftUI
import UIKit

struct RecorderView: View {
    @ObservedObject var recorder: AudioRecorder
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @AppStorage(Prefs.liveTranslationTarget) private var translationTarget = "en"
    @AppStorage(Prefs.autoDetectLanguage) private var autoDetect = true
    /// Remembered across recordings: once someone has picked a translation
    /// target, the language pack is already on the device and there is nothing
    /// left to prompt for.
    @AppStorage(Prefs.liveTranslationEnabled) private var translateLive = false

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
                timerBlock
                bars
                livePane
                controls
                hint
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 16)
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

    // MARK: - Top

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
                    .frame(width: 36, height: 36)
                    .background(Echo.surface2, in: Circle())
            }
            .buttonStyle(.plain)

            Spacer()

            Text("GHI ÂM")
                .font(.echo(11, .bold))
                .tracking(2.2)
                .foregroundStyle(Echo.muted)

            Spacer()

            Text(autoDetect ? "TỰ ĐỘNG" : store.preferredLanguageCode)
                .font(.echo(10.5, .semibold))
                .foregroundStyle(Echo.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Echo.accent.opacity(0.12), in: Capsule())
        }
    }

    /// The clock sits right under the bar so everything below it belongs to the
    /// live text.
    private var timerBlock: some View {
        VStack(spacing: 2) {
            HStack(spacing: 7) {
                Circle()
                    .fill(recorder.isPaused ? Echo.warning : Echo.danger)
                    .frame(width: 7, height: 7)
                    .opacity(recorder.isPaused ? 1 : (blink ? 0.25 : 1))
                Text(recorder.isPaused ? "ĐÃ TẠM DỪNG" : "ĐANG GHI")
                    .font(.echo(10, .bold))
                    .tracking(1.9)
                    .foregroundStyle(recorder.isPaused ? Echo.warning : Echo.muted)
            }
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    blink = true
                }
            }

            Text(Fmt.duration(recorder.elapsed))
                .font(.numeral(48, .semibold))
                .foregroundStyle(Echo.text)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .padding(.top, 4)
    }

    private var bars: some View {
        LiveBars(levels: recorder.isPaused
                 ? Array(repeating: Float(0.02), count: recorder.levels.count)
                 : recorder.levels)
            .frame(height: 56)
            .padding(.horizontal, -6)
            .padding(.top, 8)
            .animation(.easeOut(duration: 0.12), value: recorder.levels)
    }

    // MARK: - Live pane

    private var livePane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("VĂN BẢN TRỰC TIẾP")
                    .font(.echo(10, .bold))
                    .tracking(1.4)
                    .foregroundStyle(Echo.muted)
                Spacer()
                translateMenu
            }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        sourceText
                        if translateLive {
                            Divider().overlay(Echo.border)
                            liveTranslation
                        }
                        Color.clear.frame(height: 1).id("liveEnd")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.hidden)
                .onChange(of: recorder.liveText) { _ in
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("liveEnd", anchor: .bottom)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Echo.surface.opacity(0.82))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Echo.border, lineWidth: 1)
        )
        .padding(.top, 14)
    }

    @ViewBuilder
    private var sourceText: some View {
        let raw = recorder.liveText.trimmingCharacters(in: .whitespacesAndNewlines)

        if raw.isEmpty {
            HStack(spacing: 7) {
                Image(systemName: "text.bubble")
                    .font(.system(size: 12))
                Text(recorder.isPaused ? "Tạm dừng nghe" : "Đang nghe và viết văn bản…")
                    .font(.echo(13))
            }
            .foregroundStyle(Echo.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
        } else {
            Text(displayText(raw))
                .font(.echo(14.5))
                .foregroundStyle(Echo.text.opacity(0.95))
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var liveTranslation: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: "globe")
                    .font(.system(size: 10, weight: .bold))
                Text("DỊCH · \(Translator.name(for: translationTarget).uppercased())")
                    .font(.echo(9.5, .bold))
                    .tracking(1.1)
            }
            .foregroundStyle(Echo.accent)

            if #available(iOS 18.0, *) {
                LiveTranslationBox(text: recorder.liveText, target: translationTarget)
            } else {
                Text("Cần iOS 18 trở lên để dịch trực tiếp.")
                    .font(.echo(12))
                    .foregroundStyle(Echo.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var translateMenu: some View {
        Menu {
            Button {
                translateLive = false
                Haptics.selection()
            } label: {
                Label("Tắt dịch trực tiếp", systemImage: "xmark.circle")
            }
            Divider()
            ForEach(Translator.targets) { item in
                Button {
                    translationTarget = item.code
                    translateLive = true
                    Haptics.selection()
                } label: {
                    if translateLive && item.code == translationTarget {
                        Label(item.name, systemImage: "checkmark")
                    } else {
                        Text(item.name)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "globe")
                    .font(.system(size: 11, weight: .semibold))
                Text(translateLive ? Translator.name(for: translationTarget) : "Dịch")
                    .font(.echo(11, .semibold))
            }
            .foregroundStyle(translateLive ? Echo.accent : Echo.muted)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Echo.surface2, in: Capsule())
        }
    }

    /// Rendering every word of an hour-long recording into a ScrollView would
    /// make the pane the slowest thing on the screen; the tail is what anyone
    /// reads while talking anyway.
    private func displayText(_ raw: String) -> String {
        guard raw.count > 1_600 else { return raw }
        return "…" + String(raw.suffix(1_600))
    }

    // MARK: - Controls

    private var controls: some View {
        HStack(spacing: 26) {
            CircleIcon(
                systemName: recorder.isPaused ? "play.fill" : "pause.fill",
                size: 54,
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
                size: 54,
                tint: Echo.danger,
                background: Echo.surface2
            ) {
                showDiscardWarning = true
            }
            .opacity(recorder.elapsed > 1 ? 1 : 0.4)
            .disabled(recorder.elapsed <= 1)
        }
        .padding(.top, 14)
    }

    private var hint: some View {
        Text("Có thể khoá máy — ONE Echo vẫn ghi tiếp")
            .font(.echo(10.5))
            .foregroundStyle(Echo.muted.opacity(0.85))
            .padding(.top, 12)
    }

    // MARK: - Lifecycle

    private func prepare() {
        Haptics.enabled = UserDefaults.standard.object(forKey: Prefs.haptics) as? Bool ?? true
        recorder.usesLiveTranscription = true
        // The live recogniser has to be told a language; the file is re-read
        // afterwards and its language detected properly, so this is only a guess
        // at what to show while the person is talking.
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
