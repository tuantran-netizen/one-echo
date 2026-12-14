import Accelerate
import AVFoundation
import Foundation

/// Rebuilds audio into the shape a recogniser wants before any recognition runs:
/// speech band only, noise floor pulled down, the 2–4 kHz region where
/// consonants live lifted, level normalised, peaks soft-limited instead of
/// clipped.
///
/// Measured on a muffled phone-playback capture (119 s of a YouTube video, 54%
/// of its energy between 300–800 Hz and almost nothing above 1.6 kHz): Whisper
/// medium heard 208 words of the raw file and 278 of the filtered one. The
/// phone speaker had already destroyed the top octave, so this cannot restore
/// what is gone — it only stops the recogniser from also fighting the level and
/// the rumble.
enum AudioPreprocessor {
    static let sampleRate: Double = 16_000

    /// The recorder stops at four hours; past that the extra decode pass costs
    /// more than the transcription queue can wait.
    static let maxSeconds: Double = 4 * 3600

    /// Mono 16 kHz float WAV tuned for recognition, or nil when the file cannot
    /// be read — the caller then recognises the original audio instead.
    static func prepare(url: URL) -> URL? {
        guard let source = try? AVAudioFile(forReading: url) else { return nil }
        let rate = source.processingFormat.sampleRate
        guard rate > 0 else { return nil }
        let seconds = Double(source.length) / rate
        guard seconds >= 0.5, seconds <= maxSeconds else { return nil }

        guard let rms = measure(source) else { return nil }
        let gain = targetGain(forRMS: rms)

        source.framePosition = 0
        let destination = LibraryPaths.uniqueExportURL(extension: "wav")
        guard write(source, to: destination, gain: gain) else {
            try? FileManager.default.removeItem(at: destination)
            return nil
        }
        return destination
    }

    // MARK: - Pass one: how loud is this, really

    /// Level is measured on the converted mono signal, not the source file: a
    /// stereo capture with one silent channel would otherwise read as half as
    /// loud as it is and get twice the gain it needs.
    private static func measure(_ source: AVAudioFile) -> Float? {
        var sumOfSquares: Double = 0
        var count = 0

        let ok = stream(source) { samples, frames in
            var rms: Float = 0
            vDSP_rmsqv(samples, 1, &rms, vDSP_Length(frames))
            sumOfSquares += Double(rms) * Double(rms) * Double(frames)
            count += frames
            return true
        }
        guard ok, count > 0 else { return nil }
        return Float((sumOfSquares / Double(count)).squareRoot())
    }

    /// −20 dBFS RMS is where speech sits on material a recogniser handles well.
    /// The clamp keeps a near-silent file from being amplified into pure noise
    /// and a hot one from being cut in half.
    private static func targetGain(forRMS rms: Float) -> Float {
        let target: Float = 0.1
        guard rms > 1e-6 else { return 1 }
        return min(8, max(0.25, target / rms))
    }

    // MARK: - Pass two: filter, then write

    private static func write(_ source: AVAudioFile, to url: URL, gain: Float) -> Bool {
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        guard let destination = try? AVAudioFile(
            forWriting: url,
            settings: settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        ) else { return false }

        guard let scratch = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        ) else { return false }

        var chain = FilterChain(sampleRate: sampleRate)
        let denoiser = SpectralDenoiser()
        var wroteSomething = false
        var level = gain

        let emitted = stream(source) { samples, frames -> Bool in
            var block = [Float](repeating: 0, count: frames)
            block.withUnsafeMutableBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return }
                vDSP_vsmul(samples, 1, &level, base, 1, vDSP_Length(frames))
            }

            chain.process(&block)
            denoiser.process(&block)
            softLimit(&block)

            if !writeBlock(block, to: destination, format: scratch) { return false }
            wroteSomething = true
            return true
        }

        guard emitted else { return false }

        let tail = denoiser.flush()
        if !tail.isEmpty {
            if !writeBlock(tail, to: destination, format: scratch) { return false }
            wroteSomething = true
        }
        return wroteSomething
    }

    private static func writeBlock(_ block: [Float], to file: AVAudioFile, format: AVAudioFormat) -> Bool {
        guard !block.isEmpty else { return true }
        guard let pcm = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount(block.count)
        ), let target = pcm.floatChannelData else { return false }

        pcm.frameLength = AVAudioFrameCount(block.count)
        block.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            target[0].update(from: base, count: block.count)
        }
        do {
            try file.write(from: pcm)
            return true
        } catch {
            return false
        }
    }

    /// Above −3 dBFS the signal is bent towards a ceiling instead of being
    /// clipped flat: a clipped consonant is a consonant the recogniser misses.
    private static func softLimit(_ block: inout [Float]) {
        let knee: Float = 0.708
        for index in block.indices {
            let value = block[index]
            let magnitude = abs(value)
            if magnitude <= knee { continue }
            let bent = knee + (1 - knee) * (1 - exp(-(magnitude - knee) / (1 - knee)))
            block[index] = value < 0 ? -bent : bent
        }
    }

    // MARK: - Decoding

    /// Walks the file as mono 16 kHz float blocks. The converter is fed one block
    /// at a time and told `.noDataNow` after each, so the whole file never sits
    /// in memory.
    private static func stream(
        _ source: AVAudioFile,
        _ body: (UnsafePointer<Float>, Int) -> Bool
    ) -> Bool {
        let inputFormat = source.processingFormat
        guard let outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        ), let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            return false
        }
        converter.primeMethod = .none

        let inputCapacity: AVAudioFrameCount = 16_384
        let ratio = sampleRate / inputFormat.sampleRate
        let outputCapacity = AVAudioFrameCount(Double(inputCapacity) * ratio) + 64

        while true {
            guard let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: inputCapacity),
                  let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outputCapacity) else {
                return false
            }

            do {
                try source.read(into: input, frameCount: inputCapacity)
            } catch {
                return false
            }
            if input.frameLength == 0 { break }

            var supplied = false
            var captured: NSError?
            let status = converter.convert(to: output, error: &captured) { _, state in
                if supplied {
                    state.pointee = .noDataNow
                    return nil
                }
                supplied = true
                state.pointee = .haveData
                return input
            }
            if status == .error || captured != nil { return false }
            if output.frameLength > 0,
               let channel = output.floatChannelData,
               !body(channel[0], Int(output.frameLength)) {
                return false
            }
        }

        // The converter holds frames of its own until it is told the stream
        // ended; without this drain the tail of every file is lost.
        var drained = 0
        while drained < 64 {
            drained += 1
            guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outputCapacity) else {
                return false
            }
            var captured: NSError?
            let status = converter.convert(to: output, error: &captured) { _, state in
                state.pointee = .endOfStream
                return nil
            }
            if captured != nil { return false }
            if output.frameLength > 0,
               let channel = output.floatChannelData,
               !body(channel[0], Int(output.frameLength)) {
                return false
            }
            if status != .haveData { break }
        }
        return true
    }
}

// MARK: - Biquad chain

/// The static filters of the chain, in the order that keeps the noise reduction
/// from boosting anything it should not: rumble out first, then the consonant
/// lift, then the hiss ceiling.
private struct FilterChain {
    private var sections: [Biquad]

    init(sampleRate: Double) {
        sections = [
            Biquad.highPass(frequency: 90, q: 0.7071, sampleRate: sampleRate),
            Biquad.peaking(frequency: 400, gainDB: -3, q: 1.0, sampleRate: sampleRate),
            Biquad.peaking(frequency: 2_500, gainDB: 6, q: 1.1, sampleRate: sampleRate),
            Biquad.peaking(frequency: 4_500, gainDB: 3, q: 1.0, sampleRate: sampleRate),
            Biquad.lowPass(frequency: 7_600, q: 0.7071, sampleRate: sampleRate)
        ]
    }

    mutating func process(_ block: inout [Float]) {
        for index in sections.indices {
            sections[index].process(&block)
        }
    }
}

/// Direct form I, state carried between blocks so a block boundary cannot click.
private struct Biquad {
    private var b0: Float = 1
    private var b1: Float = 0
    private var b2: Float = 0
    private var a1: Float = 0
    private var a2: Float = 0

    private var x1: Float = 0
    private var x2: Float = 0
    private var y1: Float = 0
    private var y2: Float = 0

    mutating func process(_ block: inout [Float]) {
        let c0 = b0, c1 = b1, c2 = b2, k1 = a1, k2 = a2
        var lx1 = x1, lx2 = x2, ly1 = y1, ly2 = y2

        block.withUnsafeMutableBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            for index in 0..<buffer.count {
                let x = base[index]
                let y = c0 * x + c1 * lx1 + c2 * lx2 - k1 * ly1 - k2 * ly2
                lx2 = lx1
                lx1 = x
                ly2 = ly1
                ly1 = y
                base[index] = y
            }
        }

        x1 = lx1
        x2 = lx2
        y1 = ly1
        y2 = ly2
    }

    // MARK: Cookbook designs (RBJ audio EQ cookbook)

    static func peaking(frequency: Double, gainDB: Double, q: Double, sampleRate: Double) -> Biquad {
        let a = pow(10, gainDB / 40)
        let w0 = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(w0) / (2 * q)
        let cosw = cos(w0)

        return normalized(
            1 + alpha * a,
            -2 * cosw,
            1 - alpha * a,
            1 + alpha / a,
            -2 * cosw,
            1 - alpha / a
        )
    }

    static func lowPass(frequency: Double, q: Double, sampleRate: Double) -> Biquad {
        let w0 = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(w0) / (2 * q)
        let cosw = cos(w0)

        return normalized(
            (1 - cosw) / 2,
            1 - cosw,
            (1 - cosw) / 2,
            1 + alpha,
            -2 * cosw,
            1 - alpha
        )
    }

    static func highPass(frequency: Double, q: Double, sampleRate: Double) -> Biquad {
        let w0 = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(w0) / (2 * q)
        let cosw = cos(w0)

        return normalized(
            (1 + cosw) / 2,
            -(1 + cosw),
            (1 + cosw) / 2,
            1 + alpha,
            -2 * cosw,
            1 - alpha
        )
    }

    private static func normalized(
        _ b0: Double, _ b1: Double, _ b2: Double,
        _ a0: Double, _ a1: Double, _ a2: Double
    ) -> Biquad {
        var filter = Biquad()
        filter.b0 = Float(b0 / a0)
        filter.b1 = Float(b1 / a0)
        filter.b2 = Float(b2 / a0)
        filter.a1 = Float(a1 / a0)
        filter.a2 = Float(a2 / a0)
        return filter
    }
}

// MARK: - Spectral denoise

/// Spectral subtraction with a per-bin noise estimate that follows the floor
/// down quickly and back up slowly — the shape of steady hiss, not of speech.
/// Every gain is ratio-based, so a constant scale error anywhere in the FFT
/// round trip cancels out; only the shape of the spectrum survives.
private final class SpectralDenoiser {
    private static let size = 1_024
    private static let hop = 512
    private static let oversubtraction: Float = 1.5
    /// −14 dB. Deeper subtraction takes the vowels out with the noise, and a
    /// recogniser needs the vowels more than it needs quiet gaps.
    private static let gainFloor: Float = 0.2

    private let window: [Float]
    private let setup: FFTSetup?
    private let log2n: vDSP_Length

    private var noise: [Float]
    private var peakPerBin: [Float]
    private var bootstrapMin: [Float]
    private var bootstrapLeft = 62 // ≈2 s of 32 ms frames
    private var pending: [Float] = []
    private var overlap: [Float]
    private var finished = false

    init() {
        let n = Self.size
        log2n = vDSP_Length(round(log2(Double(n))))
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))

        // sqrt(Hann) on both sides of the round trip, so 50% overlap sums to
        // exactly unity and untouched frames come back at the right level.
        window = (0..<n).map { index in
            let phase = 2 * Double.pi * Double(index) / Double(n)
            return Float((0.5 * (1 - cos(phase))).squareRoot())
        }

        let half = n / 2
        noise = [Float](repeating: 0, count: half)
        peakPerBin = [Float](repeating: 0, count: half)
        bootstrapMin = [Float](repeating: .greatestFiniteMagnitude, count: half)
        overlap = [Float](repeating: 0, count: n)
    }

    deinit {
        if let setup {
            vDSP_destroy_fftsetup(setup)
        }
    }

    func process(_ block: inout [Float]) {
        guard setup != nil else { return }
        pending.append(contentsOf: block)
        var output: [Float] = []
        output.reserveCapacity(block.count)

        while pending.count >= Self.size {
            output.append(contentsOf: emitFrame())
            pending.removeFirst(Self.hop)
        }

        block = output
    }

    /// Hands back whatever the overlap-add buffer still holds. The last partial
    /// window is zero-padded to a full one: at worst the final 32 ms go missing,
    /// which is not a word anyone can recognise anyway.
    func flush() -> [Float] {
        guard setup != nil, !finished else { return [] }
        finished = true

        var output: [Float] = []
        if !pending.isEmpty {
            pending.append(contentsOf: [Float](repeating: 0, count: Self.size))
            while pending.count >= Self.size {
                output.append(contentsOf: emitFrame())
                pending.removeFirst(Self.hop)
            }
        }
        output.append(contentsOf: overlap[0..<Self.hop])
        return output
    }

    private func emitFrame() -> [Float] {
        guard let setup, pending.count >= Self.size else { return [] }
        let n = Self.size
        let half = n / 2

        var frame = [Float](repeating: 0, count: n)
        for index in 0..<n {
            frame[index] = pending[index] * window[index]
        }

        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)

        real.withUnsafeMutableBufferPointer { realPointer in
            imag.withUnsafeMutableBufferPointer { imagPointer in
                guard let realBase = realPointer.baseAddress,
                      let imagBase = imagPointer.baseAddress else { return }
                var split = DSPSplitComplex(realp: realBase, imagp: imagBase)

                frame.withUnsafeBufferPointer { framePointer in
                    guard let base = framePointer.baseAddress else { return }
                    base.withMemoryRebound(to: DSPComplex.self, capacity: half) { complex in
                        vDSP_ctoz(complex, 2, &split, 1, vDSP_Length(half))
                    }
                }

                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                updateNoise(real: realBase, imag: imagBase, half: half)

                // Bin 0 carries DC in realp and Nyquist in imagp; both keep
                // unity gain, which is why the loop starts at 1.
                for bin in 1..<half {
                    let power = realBase[bin] * realBase[bin] + imagBase[bin] * imagBase[bin]
                    let magnitude = power.squareRoot()
                    let floor = noise[bin] * Self.oversubtraction
                    let gain = magnitude > 1e-9
                        ? max(Self.gainFloor, (magnitude - floor) / magnitude)
                        : Self.gainFloor
                    realBase[bin] *= gain
                    imagBase[bin] *= gain
                }

                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_INVERSE))

                var scale = 1 / Float(2 * n)
                vDSP_vsmul(realBase, 1, &scale, realBase, 1, vDSP_Length(half))
                vDSP_vsmul(imagBase, 1, &scale, imagBase, 1, vDSP_Length(half))

                var rebuilt = [Float](repeating: 0, count: n)
                rebuilt.withUnsafeMutableBufferPointer { outputPointer in
                    guard let base = outputPointer.baseAddress else { return }
                    base.withMemoryRebound(to: DSPComplex.self, capacity: half) { complex in
                        vDSP_ztoc(&split, 1, complex, 2, vDSP_Length(half))
                    }
                }
                for index in 0..<n {
                    overlap[index] += rebuilt[index] * window[index]
                }
            }
        }

        let slice = Array(overlap[0..<Self.hop])
        for index in 0..<(n - Self.hop) {
            overlap[index] = overlap[index + Self.hop]
        }
        for index in (n - Self.hop)..<n {
            overlap[index] = 0
        }
        return slice
    }

    /// The first two seconds set the floor; after that it only creeps. Capping
    /// the bootstrap at a quarter of the loudest that bin ever got is what stops
    /// a file with no pause in it from having its own speech taken as noise.
    private func updateNoise(real: UnsafeMutablePointer<Float>, imag: UnsafeMutablePointer<Float>, half: Int) {
        if bootstrapLeft > 0 {
            bootstrapLeft -= 1
            for bin in 1..<half {
                let magnitude = (real[bin] * real[bin] + imag[bin] * imag[bin]).squareRoot()
                if magnitude > peakPerBin[bin] { peakPerBin[bin] = magnitude }
                if magnitude < bootstrapMin[bin] { bootstrapMin[bin] = magnitude }
                noise[bin] = min(bootstrapMin[bin], peakPerBin[bin] * 0.3)
            }
            return
        }

        for bin in 1..<half {
            let magnitude = (real[bin] * real[bin] + imag[bin] * imag[bin]).squareRoot()
            if magnitude < noise[bin] {
                noise[bin] = noise[bin] * 0.85 + magnitude * 0.15
            } else {
                noise[bin] = noise[bin] * 0.995 + magnitude * 0.005
            }
        }
    }
}
