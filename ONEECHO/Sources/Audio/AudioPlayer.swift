import AVFoundation
import Foundation
import MediaPlayer

/// Single shared transport. One recording plays at a time, everywhere.
final class AudioPlayer: NSObject, ObservableObject {
    @Published private(set) var recordingID: UUID?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var rate: Float = 1
    @Published private(set) var isLooping = false

    private var player: AVAudioPlayer?
    private var ticker: Timer?
    private var title: String = ""

    override init() {
        super.init()
        configureRemoteCommands()
    }

    deinit {
        ticker?.invalidate()
    }

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, currentTime / duration))
    }

    func isCurrent(_ id: UUID) -> Bool { recordingID == id }

    func isPlaying(_ id: UUID) -> Bool { recordingID == id && isPlaying }

    // MARK: - Transport

    func toggle(_ recording: Recording) {
        if recordingID == recording.id {
            isPlaying ? pause() : play()
            return
        }
        load(recording)
        play()
    }

    func load(_ recording: Recording) {
        stopEngine()
        recordingID = recording.id
        title = recording.title
        duration = recording.duration
        currentTime = 0
        rate = 1
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
            try session.setActive(true)
            let player = try AVAudioPlayer(contentsOf: recording.fileURL)
            player.delegate = self
            player.enableRate = true
            player.rate = 1
            player.prepareToPlay()
            self.player = player
            duration = player.duration
        } catch {
            self.player = nil
            recordingID = nil
        }
    }

    func play() {
        guard let player else { return }
        player.enableRate = true
        player.rate = rate
        player.play()
        isPlaying = true
        startTicker()
        updateNowPlaying()
    }

    func pause() {
        player?.pause()
        isPlaying = false
        stopTicker()
        updateNowPlaying()
    }

    func stop() {
        stopEngine()
        recordingID = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        clearNowPlaying()
    }

    func seek(to time: TimeInterval) {
        guard let player else { return }
        let target = max(0, min(player.duration, time))
        player.currentTime = target
        currentTime = target
        updateNowPlaying()
    }

    func seek(fraction: Double) {
        guard duration > 0 else { return }
        seek(to: duration * max(0, min(1, fraction)))
    }

    func skip(_ delta: TimeInterval) {
        guard let player else { return }
        seek(to: player.currentTime + delta)
    }

    func cycleRate() {
        let options: [Float] = [1, 1.25, 1.5, 2, 0.75, 0.5]
        let index = options.firstIndex(of: rate) ?? 0
        rate = options[(index + 1) % options.count]
        if isPlaying {
            player?.rate = rate
            updateNowPlaying()
        }
        Haptics.selection()
    }

    func toggleLoop() {
        isLooping.toggle()
        Haptics.tap()
    }

    // MARK: - Ticker

    private func startTicker() {
        stopTicker()
        let timer = Timer(timeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            guard let self, let player = self.player else { return }
            self.currentTime = player.currentTime
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    private func stopEngine() {
        player?.stop()
        player = nil
        stopTicker()
    }

    // MARK: - Now Playing

    private func updateNowPlaying() {
        guard let player else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "ONE Echo",
            MPMediaItemPropertyPlaybackDuration: player.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rate : 0
        ]
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    private func clearNowPlaying() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.skipForwardCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.isEnabled = true
        center.skipBackwardCommand.preferredIntervals = [15]
        center.changePlaybackPositionCommand.isEnabled = true

        center.playCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.play() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.pause() }
            return .success
        }
        center.skipForwardCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.skip(15) }
            return .success
        }
        center.skipBackwardCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.skip(-15) }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            DispatchQueue.main.async { self?.seek(to: event.positionTime) }
            return .success
        }
    }
}

extension AudioPlayer: AVAudioPlayerDelegate {
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        if isLooping {
            player.currentTime = 0
            player.rate = rate
            player.play()
            currentTime = 0
            updateNowPlaying()
            return
        }
        isPlaying = false
        currentTime = player.duration
        stopTicker()
        updateNowPlaying()
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        isPlaying = false
        stopTicker()
    }
}
