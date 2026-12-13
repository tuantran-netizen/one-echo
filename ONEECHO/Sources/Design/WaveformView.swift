import SwiftUI

struct WaveformView: View {
    var peaks: [Float]
    var progress: Double = 0
    var barColor: Color = Echo.text.opacity(0.20)
    var activeColor: Color = Echo.accent
    var minimumBar: CGFloat = 2

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let values = peaks.isEmpty ? Self.placeholder : peaks
                let count = values.count
                guard count > 0, size.width > 0 else { return }

                let slot = size.width / CGFloat(count)
                let barWidth = max(1, slot * 0.54)

                for index in 0..<count {
                    let value = CGFloat(values[index])
                    let height = max(minimumBar, value * size.height)
                    let x = slot * CGFloat(index) + (slot - barWidth) / 2
                    let rect = CGRect(x: x, y: (size.height - height) / 2, width: barWidth, height: height)
                    let fraction = Double(index) / Double(max(1, count - 1))
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: barWidth / 2),
                        with: .color(fraction <= progress ? activeColor : barColor)
                    )
                }
            }
        }
        .drawingGroup()
        .accessibilityHidden(true)
    }

    static let placeholder: [Float] = (0..<64).map { index in
        let wave = sin(Double(index) * 0.42) * 0.5 + 0.5
        let fine = sin(Double(index) * 1.7) * 0.18
        return Float(max(0.08, min(1, 0.28 + wave * 0.55 + fine)))
    }
}

/// Rolling, mirror-symmetric bars for the recorder screen.
struct LiveBars: View {
    var levels: [Float]

    var body: some View {
        Canvas { context, size in
            let count = levels.count
            guard count > 0, size.width > 0 else { return }
            let slot = size.width / CGFloat(count)
            let barWidth = max(2, slot * 0.44)

            for index in 0..<count {
                let value = CGFloat(levels[index])
                let height = max(3, value * size.height)
                let x = slot * CGFloat(index) + (slot - barWidth) / 2
                let rect = CGRect(x: x, y: (size.height - height) / 2, width: barWidth, height: height)
                let fade = 0.22 + 0.78 * (CGFloat(index) / CGFloat(max(1, count - 1)))
                context.fill(
                    Path(roundedRect: rect, cornerRadius: barWidth / 2),
                    with: .linearGradient(
                        Gradient(colors: [Echo.accent.opacity(Double(fade)), Echo.cyan.opacity(Double(fade))]),
                        startPoint: CGPoint(x: 0, y: 0),
                        endPoint: CGPoint(x: 0, y: size.height)
                    )
                )
            }
        }
        .drawingGroup()
        .accessibilityHidden(true)
    }
}

struct RecordButton: View {
    var isRecording: Bool
    var isPaused: Bool
    var action: () -> Void

    @State private var pulse = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .stroke(Echo.accent.opacity(0.18), lineWidth: 1.5)
                    .frame(width: 150, height: 150)
                    .scaleEffect(pulse ? 1.05 : 0.9)
                    .opacity(isRecording && !isPaused ? 1 : 0)

                Circle()
                    .fill(Echo.accent.opacity(0.10))
                    .frame(width: 118, height: 118)

                Circle()
                    .fill(Echo.gradient)
                    .frame(width: 86, height: 86)
                    .shadow(color: Echo.accent.opacity(0.45), radius: 24, y: 10)

                RoundedRectangle(cornerRadius: isRecording ? 7 : 25, style: .continuous)
                    .fill(Echo.ink)
                    .frame(width: isRecording ? 26 : 44, height: isRecording ? 26 : 44)
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
        .accessibilityLabel(isRecording ? "Dừng ghi âm" : "Bắt đầu ghi âm")
    }
}

/// Waveform with a draggable playhead, used on the detail screen.
struct ScrubbableWaveform: View {
    var peaks: [Float]
    var progress: Double
    var onScrub: (Double) -> Void

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                WaveformView(
                    peaks: peaks,
                    progress: progress,
                    barColor: Echo.text.opacity(0.16),
                    activeColor: Echo.accent
                )

                Rectangle()
                    .fill(Echo.text.opacity(0.65))
                    .frame(width: 1.5)
                    .offset(x: max(0, min(geometry.size.width - 1.5, geometry.size.width * CGFloat(progress))))
                    .opacity(progress > 0.001 ? 1 : 0)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let fraction = Double(value.location.x / max(1, geometry.size.width))
                        onScrub(min(1, max(0, fraction)))
                    }
            )
        }
    }
}
