import AVFoundation
import Speech
import SwiftUI

struct OnboardingView: View {
    var onFinish: () -> Void

    @State private var appeared = false
    @State private var working = false

    var body: some View {
        ZStack {
            EchoBackground()

            RadialGradient(
                colors: [Echo.accent.opacity(0.20), .clear],
                center: UnitPoint(x: 0.5, y: 0.18),
                startRadius: 10,
                endRadius: 340
            )
            .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 40)

                EchoMark()
                    .frame(width: 132, height: 132)
                    .scaleEffect(appeared ? 1 : 0.85)
                    .opacity(appeared ? 1 : 0)
                    .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 10) {
                    Text("ONE Echo")
                        .font(.echo(38, .bold))
                        .foregroundStyle(Echo.text)
                    Text("Ghi âm, chuyển văn bản và tóm tắt — tất cả trên máy bạn.")
                        .font(.echo(16))
                        .foregroundStyle(Echo.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 30)

                VStack(spacing: 12) {
                    feature(icon: "waveform", title: "Ghi âm không giới hạn", subtitle: "Khoá máy vẫn ghi tiếp, không cắt ngang")
                    feature(icon: "text.bubble", title: "Văn bản khi đang nói", subtitle: "Nhận dạng giọng nói ngay trên thiết bị")
                    feature(icon: "scissors", title: "Cắt, làm sạch, xuất tệp", subtitle: "M4A, WAV hoặc văn bản chỉ với một chạm")
                }
                .padding(.top, 28)

                Spacer(minLength: 20)

                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Echo.accent)
                    Text("Miễn phí toàn bộ tính năng · không quảng cáo · không tài khoản")
                        .font(.echo(11.5))
                        .foregroundStyle(Echo.muted)
                }
                .padding(.bottom, 14)

                PrimaryButton("Bắt đầu", systemImage: "arrow.right", isLoading: working) {
                    requestAccess()
                }

                Button {
                    Haptics.tap()
                    onFinish()
                } label: {
                    Text("Để sau")
                        .font(.echo(13, .semibold))
                        .foregroundStyle(Echo.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 18)
        }
        .onAppear {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.8)) {
                appeared = true
            }
        }
    }

    private func feature(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Echo.accent)
                .frame(width: 42, height: 42)
                .background(Echo.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 13, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.echo(14.5, .semibold))
                    .foregroundStyle(Echo.text)
                Text(subtitle)
                    .font(.echo(11.5))
                    .foregroundStyle(Echo.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func requestAccess() {
        guard !working else { return }
        working = true

        let speaker = AudioRecorder()
        speaker.requestPermission { _ in
            SFSpeechRecognizer.requestAuthorization { _ in
                DispatchQueue.main.async {
                    working = false
                    Haptics.success()
                    onFinish()
                }
            }
        }
    }
}

struct EchoMark: View {
    var body: some View {
        ZStack {
            ring(radius: 52, width: 9, opacity: 0.9)
            ring(radius: 34, width: 8, opacity: 0.55)
            Capsule()
                .fill(Echo.gradient)
                .frame(width: 13, height: 76)
                .shadow(color: Echo.accent.opacity(0.5), radius: 14)
        }
    }

    private func ring(radius: CGFloat, width: CGFloat, opacity: Double) -> some View {
        ZStack {
            arc(radius: radius, width: width).opacity(opacity)
            arc(radius: radius, width: width).opacity(opacity).scaleEffect(x: -1, y: 1)
        }
    }

    private func arc(radius: CGFloat, width: CGFloat) -> some View {
        Circle()
            .trim(from: 0, to: 0.30)
            .stroke(Echo.gradient, style: StrokeStyle(lineWidth: width, lineCap: .round))
            .frame(width: radius * 2, height: radius * 2)
            .rotationEffect(.degrees(-54))
    }
}
