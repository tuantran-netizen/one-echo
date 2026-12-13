import AVFoundation
import Foundation
import Speech

enum RecorderError: LocalizedError {
    case noInput
    case permissionDenied
    case lowStorage
    case engineFailed

    var errorDescription: String? {
        switch self {
        case .noInput: return "Không tìm thấy micro trên thiết bị."
        case .permissionDenied: return "ONE Echo chưa được cấp quyền micro."
        case .lowStorage: return "Dung lượng trống quá thấp để ghi âm."
        case .engineFailed: return "Không khởi động được bộ ghi âm."
        }
    }
}

/// Records through AVAudioEngine so one PCM stream feeds three things at once:
/// the m4a file, the live waveform, and on-device speech recognition.
final class AudioRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var isPaused = false
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var levels: [Float] = Array(repeating: 0.02, count: 56)
    @Published private(set) var liveText: String = ""
    @Published private(set) var permissionDenied = false
    @Published var errorMessage: String?

    struct Output {
        let url: URL
        let duration: TimeInterval
        let transcript: String
        let language: String
        let peaks: [Float]
    }

    private let engine = AVAudioEngine()
    private var file: AVAudioFile?
    private var outputURL: URL?
    private var tapInstalled = false
    private var startedAt: Date?
    private var accumulated: TimeInterval = 0
    private var sampleRate: Double = 48_000
    private var timer: Timer?

    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var liveTranscript = ""

    private let levelCount = 56
    private let maxDuration: TimeInterval = 4 * 3600
    private var rollupPeaks: [Float] = []

    var usesLiveTranscription = true
    var language = "vi-VN"

    init() {
        permissionDenied = AVAudioSession.sharedInstance().recordPermission == .denied
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Permission

    func requestPermission(_ completion: @escaping (Bool) -> Void) {
        let handler: (Bool) -> Void = { granted in
            DispatchQueue.main.async {
                self.permissionDenied = !granted
                completion(granted)
            }
        }
        if #available(iOS 17.0, *) {
            AVAudioApplication.requestRecordPermission(completionHandler: handler)
        } else {
            AVAudioSession.sharedInstance().requestRecordPermission(handler)
        }
    }

    // MARK: - Lifecycle

    @discardableResult
    func start() -> Bool {
        guard !isRecording else { return true }

        guard AVAudioSession.sharedInstance().recordPermission != .denied else {
            permissionDenied = true
            errorMessage = RecorderError.permissionDenied.errorDescription
            return false
        }
        guard Device.freeSpace > 80 * 1024 * 1024 else {
            errorMessage = RecorderError.lowStorage.errorDescription
            return false
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                throw RecorderError.noInput
            }
            sampleRate = format.sampleRate

            let url = LibraryPaths.uniqueAudioURL()
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: Int(format.channelCount),
                AVEncoderBitRateKey: 96_000,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
            file = try AVAudioFile(
                forWriting: url,
                settings: settings,
                commonFormat: .pcmFormatFloat32,
                interleaved: format.isInterleaved
            )
            outputURL = url

            resetState()
            startRecognition()

            input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
                self?.consume(buffer)
            }
            tapInstalled = true

            engine.prepare()
            try engine.start()

            startedAt = Date()
            isRecording = true
            isPaused = false
            startTimer()
            Haptics.press()
            return true
        } catch {
            errorMessage = (error as? RecorderError)?.errorDescription ?? "Không bắt đầu ghi âm được."
            cleanup()
            return false
        }
    }

    func pause() {
        guard isRecording, !isPaused else { return }
        if let startedAt {
            accumulated += Date().timeIntervalSince(startedAt)
        }
        startedAt = nil
        isPaused = true
        Haptics.tap()
    }

    func resume() {
        guard isRecording, isPaused else { return }
        startedAt = Date()
        isPaused = false
        Haptics.tap()
    }

    func togglePause() {
        isPaused ? resume() : pause()
    }

    @discardableResult
    func stop() -> Output? {
        guard isRecording else { return nil }
        if let startedAt {
            accumulated += Date().timeIntervalSince(startedAt)
        }
        let duration = accumulated
        let url = outputURL
        let transcript = liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let peaks = rollupPeaks
        cleanup()

        guard let url else { return nil }
        if duration < 0.6 {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        Haptics.success()
        return Output(url: url, duration: duration, transcript: transcript, language: language, peaks: peaks)
    }

    func cancel() {
        if isRecording { cleanup() }
        if let url = outputURL {
            try? FileManager.default.removeItem(at: url)
        }
        outputURL = nil
    }

    // MARK: - Capture

    private func consume(_ buffer: AVAudioPCMBuffer) {
        guard isRecording, !isPaused else { return }

        if let file {
            do {
                try file.write(from: buffer)
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.errorMessage = "Ghi âm bị gián đoạn: không ghi được tệp."
                }
            }
        }

        request?.append(buffer)

        let level = Self.level(from: buffer)
        DispatchQueue.main.async { [weak self] in
            self?.push(level: level)
        }
    }

    private func push(level: Float) {
        var next = levels
        next.removeFirst()
        next.append(level)
        levels = next

        rollupPeaks.append(level)
        if rollupPeaks.count > 240 { rollupPeaks.removeFirst(180) }
    }

    private static func level(from buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData else { return 0 }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return 0 }
        let channels = Int(buffer.format.channelCount)
        var sum: Float = 0
        let step = max(1, frames / 512)
        var count = 0
        var i = 0
        while i < frames {
            var sample: Float = 0
            for channel in 0..<channels {
                sample += abs(data[channel][i])
            }
            sum += sample / Float(channels)
            count += 1
            i += step
        }
        guard count > 0 else { return 0 }
        let rms = sum / Float(count)
        let db = 20 * log10(max(rms, 0.0000001))
        let normalized = max(0, min(1, (db + 56) / 56))
        return pow(normalized, 1.35)
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            if let startedAt = self.startedAt {
                self.elapsed = self.accumulated + Date().timeIntervalSince(startedAt)
            }
            if self.elapsed >= self.maxDuration {
                if let output = self.stop() {
                    NotificationCenter.default.post(name: .recordingAutoStopped, object: output)
                }
            }
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    private func resetState() {
        accumulated = 0
        elapsed = 0
        liveTranscript = ""
        liveText = ""
        rollupPeaks = []
        levels = Array(repeating: 0.02, count: levelCount)
    }

    private func cleanup() {
        timer?.invalidate()
        timer = nil
        startedAt = nil

        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        if engine.isRunning { engine.stop() }

        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        recognizer = nil

        file = nil

        isRecording = false
        isPaused = false
        elapsed = accumulated
        levels = Array(repeating: 0.02, count: levelCount)

        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    // MARK: - Live speech

    private func startRecognition() {
        guard usesLiveTranscription else { return }
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            guard status == .authorized, let self else { return }
            DispatchQueue.main.async {
                self.beginRecognition()
            }
        }
    }

    private func beginRecognition() {
        guard isRecording || file != nil else { return }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)), recognizer.isAvailable else {
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        self.recognizer = recognizer
        self.request = request

        task = recognizer.recognitionTask(with: request) { [weak self] result, _ in
            guard let self, let result else { return }
            let text = result.bestTranscription.formattedString
            DispatchQueue.main.async {
                self.liveTranscript = text
                self.liveText = text
            }
        }
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let type = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: type) == .began
        else { return }
        DispatchQueue.main.async { self.pause() }
    }
}

extension Notification.Name {
    static let recordingAutoStopped = Notification.Name("oneecho.recordingAutoStopped")
}
