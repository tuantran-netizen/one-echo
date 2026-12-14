import SwiftUI
import UIKit

#if canImport(Translation)
import Translation
#endif

/// The translation tab of a finished recording.
///
/// The work happens inside `.translationTask`, not in a background task, because
/// that is the only entry point Apple allows a programmatic session to request a
/// language download from. A session created any other way can only use a pair
/// that is already installed.
@available(iOS 18.0, *)
struct TranslationTab: View {
    let recording: Recording
    @EnvironmentObject private var store: LibraryStore

    @State private var target: String
    @State private var configuration: TranslationSession.Configuration?
    @State private var working = false
    @State private var failure: String?

    init(recording: Recording) {
        self.recording = recording
        _target = State(initialValue: recording.translationTarget.isEmpty ? "en" : recording.translationTarget)
    }

    private var matchesStored: Bool {
        recording.hasTranslation && recording.translationTarget == target
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            controls

            if let failure {
                Text(failure)
                    .font(.echo(12))
                    .foregroundStyle(Echo.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if recording.hasTranslation {
                translatedCard
                if !matchesStored {
                    Text("Bản dịch đang hiện là \(Translator.name(for: recording.translationTarget)).")
                        .font(.echo(11.5))
                        .foregroundStyle(Echo.muted)
                }
            } else {
                emptyCard
            }
        }
        .translationTask(configuration) { session in
            await run(session)
        }
    }

    // MARK: - Pieces

    private var controls: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(Translator.targets) { item in
                    Button {
                        target = item.code
                        configuration = nil
                        failure = nil
                    } label: {
                        if item.code == target {
                            Label(item.name, systemImage: "checkmark")
                        } else {
                            Text(item.name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "character.book.closed")
                        .font(.system(size: 12, weight: .semibold))
                    Text(Translator.name(for: target))
                        .font(.echo(12.5, .semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(Echo.text)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Echo.surface2, in: Capsule())
            }

            Spacer()

            Button {
                Haptics.selection()
                start()
            } label: {
                HStack(spacing: 6) {
                    if working {
                        ProgressView().controlSize(.mini).tint(Echo.ink)
                    } else {
                        Image(systemName: "globe")
                            .font(.system(size: 12, weight: .bold))
                    }
                    Text(working ? "Đang dịch…" : "Dịch")
                        .font(.echo(12.5, .bold))
                }
                .foregroundStyle(Echo.ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Echo.gradient, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(working || !recording.hasTranscript)
            .opacity(recording.hasTranscript ? 1 : 0.4)
        }
    }

    private var translatedCard: some View {
        EchoCard(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 7) {
                    Image(systemName: "globe")
                        .font(.system(size: 12))
                        .foregroundStyle(Echo.accent)
                    Text(sourceLabel)
                        .font(.echo(11, .bold))
                        .tracking(1)
                        .foregroundStyle(Echo.muted)
                    Spacer()
                    Button {
                        UIPasteboard.general.string = plainTranslation
                        Haptics.success()
                    } label: {
                        Label("Chép", systemImage: "doc.on.doc")
                            .font(.echo(11.5, .semibold))
                            .foregroundStyle(Echo.muted)
                    }
                    .buttonStyle(.plain)
                }

                VStack(alignment: .leading, spacing: 14) {
                    ForEach(recording.translation) { line in
                        lineView(line)
                    }
                }
            }
        }
    }

    private func lineView(_ line: TranslationLine) -> some View {
        let labeled = line.speaker > 0

        return VStack(alignment: .leading, spacing: 5) {
            if labeled {
                HStack(spacing: 6) {
                    Circle()
                        .fill(color(for: line.speaker))
                        .frame(width: 7, height: 7)
                    Text(TranscriptFormatter.speakerName(line.speaker))
                        .font(.echo(11, .bold))
                        .tracking(0.6)
                        .foregroundStyle(color(for: line.speaker))
                }
            }
            Text(line.text)
                .font(.echo(15))
                .foregroundStyle(Echo.text.opacity(0.92))
                .lineSpacing(6)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, labeled ? 13 : 0)
                .overlay(alignment: .leading) {
                    if labeled {
                        Capsule()
                            .fill(color(for: line.speaker).opacity(0.35))
                            .frame(width: 2.5)
                    }
                }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyCard: some View {
        EchoCard {
            VStack(spacing: 12) {
                Image(systemName: "globe")
                    .font(.system(size: 26))
                    .foregroundStyle(Echo.accent)
                Text("Chưa có bản dịch")
                    .font(.echo(16, .semibold))
                    .foregroundStyle(Echo.text)
                Text("Dịch toàn bộ bản ghi sang ngôn ngữ khác, ngay trên máy.")
                    .font(.echo(12.5))
                    .foregroundStyle(Echo.muted)
                    .multilineTextAlignment(.center)
                PrimaryButton("Dịch sang \(Translator.name(for: target))", systemImage: "globe") {
                    start()
                }
                .disabled(!recording.hasTranscript)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }

    // MARK: - Work

    private var sourceLabel: String {
        let source = recording.translationSource.isEmpty ? recording.language : recording.translationSource
        return "\(SpeechLanguage.name(for: source)) → \(Translator.name(for: recording.translationTarget))"
    }

    private var plainTranslation: String {
        recording.translation
            .map { line -> String in
                let name = TranscriptFormatter.speakerName(line.speaker)
                return name.isEmpty ? line.text : "\(name): \(line.text)"
            }
            .joined(separator: "\n\n")
    }

    private func start() {
        guard recording.hasTranscript, !working else { return }
        failure = nil
        // Same reason as the live box: an equal configuration does not re-run
        // the task, and pressing "Dịch" again with the same target must.
        if var existing = configuration,
           existing.target == Locale.Language(identifier: Translator.base(target)) {
            existing.invalidate()
            configuration = existing
        } else {
            configuration = Translator.configuration(source: recording.language, target: target)
        }
    }

    private func run(_ session: TranslationSession) async {
        guard recording.hasTranscript else { return }
        working = true
        defer { working = false }

        let lines = Translator.lines(for: recording)
        guard !lines.isEmpty else {
            failure = "Bản ghi chưa có văn bản để dịch."
            return
        }

        do {
            let translated = try await Translator.translate(lines, using: session)
            let changed = zip(translated, lines).contains { pair in
                pair.0.text != pair.1.text
            }
            guard changed else {
                failure = "Máy chưa có gói ngôn ngữ cho cặp này. Mở Cài đặt máy → Ứng dụng → Dịch để tải."
                return
            }
            store.setTranslation(translated, source: recording.language, target: target, for: recording.id)
            Haptics.success()
        } catch {
            failure = "Không dịch được. Kiểm tra gói ngôn ngữ trong Cài đặt máy → Dịch."
        }
    }

    private func color(for speaker: Int) -> Color {
        switch speaker {
        case 1: return Echo.accent
        case 2: return Echo.cyan
        case 3: return Echo.warning
        default: return Echo.muted
        }
    }
}

// MARK: - Live

/// The running translation under the live transcript. It re-requests only when a
/// sentence has finished, and only the last few sentences, so the round trip
/// stays short enough to read while the person is still talking.
@available(iOS 18.0, *)
struct LiveTranslationBox: View {
    let text: String
    let target: String

    @State private var configuration: TranslationSession.Configuration?
    @State private var output = ""
    @State private var working = false
    @State private var pending = false
    @State private var lastTranslated = ""

    var body: some View {
        Group {
            if !output.isEmpty {
                Text(output)
                    .font(.echo(14))
                    .foregroundStyle(Echo.text.opacity(0.92))
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if working {
                Text("Đang dịch…")
                    .font(.echo(12))
                    .foregroundStyle(Echo.muted)
            }
        }
        .translationTask(configuration) { session in
            await run(session)
        }
        .onChange(of: text) { _ in schedule() }
        .onChange(of: target) { _ in
            output = ""
            lastTranslated = ""
            pending = false
            configuration = nil
            schedule()
        }
        .onAppear(perform: schedule)
    }

    /// `.translationTask` re-runs its action when the configuration compares
    /// unequal, and two configurations built for the same pair compare equal —
    /// so handing it a fresh value per sentence runs the action once and then
    /// sits still. `invalidate()` bumps the version, which is the field the
    /// equality actually looks at.
    private func schedule() {
        let source = Translator.liveSource(text)
        guard !source.isEmpty, source != lastTranslated else { return }
        if working {
            // A sentence that landed mid-flight would otherwise never be
            // translated; it is picked up when the current one returns.
            pending = true
            return
        }
        if var existing = configuration,
           existing.target == Locale.Language(identifier: Translator.base(target)) {
            existing.invalidate()
            configuration = existing
        } else {
            configuration = Translator.configuration(source: nil, target: target)
        }
    }

    private func run(_ session: TranslationSession) async {
        let source = Translator.liveSource(text)
        guard !source.isEmpty else { return }
        working = true
        defer {
            working = false
            if pending {
                pending = false
                schedule()
            }
        }
        if let translated = try? await Translator.translate(source, using: session), !translated.isEmpty {
            output = translated
            lastTranslated = source
        }
    }
}
