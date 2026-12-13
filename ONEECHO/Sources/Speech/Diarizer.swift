import Accelerate
import AVFoundation
import Foundation

/// Apple's Speech framework does not expose speaker diarization — the module
/// list is transcriber, dictation, voice-activity only. So this estimates it
/// acoustically: find speech regions from the energy envelope, describe each
/// one with MFCCs (which encode the vocal-tract shape that distinguishes
/// voices), then split them into two clusters and map the clusters back onto
/// transcript segments by time overlap.
///
/// It reports a single speaker whenever the clusters are not clearly apart,
/// because a wrong split is worse than none.
enum Diarizer {
    struct Outcome {
        var segments: [TranscriptSegment]
        var speakerCount: Int
    }

    struct SpeechRegion {
        var start: TimeInterval
        var end: TimeInterval
        var duration: TimeInterval { max(0, end - start) }
    }

    /// Below this ratio of between-cluster distance to within-cluster spread the
    /// audio is treated as one voice.
    private static let separationThreshold: Float = 1.15
    /// Fixed analysis windows instead of merged energy runs: merging across a
    /// short pause blends two voices into one feature vector, and a short pause
    /// is exactly where a conversation changes speaker.
    private static let analysisWindow: TimeInterval = 1.2
    private static let analysisHop: TimeInterval = 0.6
    private static let maximumWindows = 200
    private static let minimumSpeechShare: Float = 0.55

    static func separate(segments: [TranscriptSegment], audio: URL, maxSpeakers: Int = 2) -> Outcome {
        let unchanged = Outcome(segments: segments, speakerCount: 0)
        guard segments.count >= 4 else { return unchanged }
        guard let envelope = try? AudioSampler.envelope(url: audio) else { return unchanged }

        let windows = speechWindows(from: envelope)
        guard windows.count >= 6 else { return unchanged }

        var sampled: [(region: SpeechRegion, features: [Float])] = []
        for window in windows {
            guard let samples = try? AudioSampler.mono(
                url: audio,
                start: window.start,
                duration: window.duration
            ), samples.count >= 1_600 else { continue }
            sampled.append((window, MFCC.mean(samples)))
        }
        guard sampled.count >= 6 else { return unchanged }

        let clustered = cluster(sampled.map { $0.features }, k: min(maxSpeakers, sampled.count))
        guard clustered.separation >= separationThreshold else { return unchanged }

        // Majority vote: each transcript segment takes whichever cluster covers
        // the most of its time span. Short segments inherit the previous speaker
        // rather than flickering.
        var rawLabels: [Int] = []
        var previous = clustered.labels.first ?? 0
        for segment in segments {
            var totals: [Int: TimeInterval] = [:]
            for (index, item) in sampled.enumerated() {
                let overlap = min(segment.end, item.region.end) - max(segment.start, item.region.start)
                if overlap > 0 {
                    totals[clustered.labels[index], default: 0] += overlap
                }
            }
            if let best = totals.max(by: { $0.value < $1.value }), best.value >= 0.08 {
                previous = best.key
            }
            rawLabels.append(previous)
        }

        // Renumber by first appearance so "Người nói 1" is whoever speaks first.
        var mapping: [Int: Int] = [:]
        var result: [TranscriptSegment] = []
        result.reserveCapacity(segments.count)
        for (index, segment) in segments.enumerated() {
            let raw = rawLabels[index]
            if mapping[raw] == nil { mapping[raw] = mapping.count + 1 }
            var copy = segment
            copy.speaker = mapping[raw] ?? 0
            result.append(copy)
        }

        let speakerCount = Set(result.map { $0.speaker }).count
        guard speakerCount >= 2 else { return unchanged }
        return Outcome(segments: result, speakerCount: speakerCount)
    }

    // MARK: - Windows

    /// Fixed windows that are mostly speech, evenly thinned so a long file does
    /// not produce thousands of feature vectors.
    private static func speechWindows(from envelope: AudioSampler.Envelope) -> [SpeechRegion] {
        let values = envelope.values
        guard !values.isEmpty else { return [] }

        let sorted = values.sorted()
        let noiseFloor = sorted[Int(Double(sorted.count - 1) * 0.20)]
        let loud = sorted[Int(Double(sorted.count - 1) * 0.92)]
        let threshold = max(noiseFloor * 2.2, loud * 0.10, 0.0015)

        let window = envelope.windowSeconds
        let span = max(1, Int((analysisWindow / window).rounded()))
        let hop = max(1, Int((analysisHop / window).rounded()))
        guard span <= values.count else { return [] }

        var candidates: [SpeechRegion] = []
        var start = 0
        while start + span <= values.count {
            var loudCount = 0
            for index in start..<(start + span) where values[index] >= threshold {
                loudCount += 1
            }
            if Float(loudCount) / Float(span) >= minimumSpeechShare {
                candidates.append(SpeechRegion(
                    start: Double(start) * window,
                    end: Double(start + span) * window
                ))
            }
            start += hop
        }

        guard candidates.count > maximumWindows else { return candidates }
        let stride = Double(candidates.count) / Double(maximumWindows)
        return (0..<maximumWindows).map { candidates[min(candidates.count - 1, Int(Double($0) * stride))] }
    }

    // MARK: - Clustering

    private static func cluster(_ features: [[Float]], k: Int) -> (labels: [Int], separation: Float) {
        guard features.count >= 4, k >= 2 else {
            return ([Int](repeating: 0, count: features.count), 0)
        }

        let points = standardize(features)
        guard let dimensions = points.first?.count, dimensions > 0 else {
            return ([Int](repeating: 0, count: features.count), 0)
        }

        // Farthest-point seeding keeps the result deterministic.
        var centroids: [[Float]] = [points[0]]
        while centroids.count < k {
            var bestIndex = 0
            var bestDistance = -Float.greatestFiniteMagnitude
            for (index, point) in points.enumerated() {
                let nearest = centroids.map { distance(point, $0) }.min() ?? 0
                if nearest > bestDistance {
                    bestDistance = nearest
                    bestIndex = index
                }
            }
            centroids.append(points[bestIndex])
        }

        var labels = [Int](repeating: 0, count: points.count)
        for _ in 0..<30 {
            var changed = false
            for (index, point) in points.enumerated() {
                var best = 0
                var bestDistance = Float.greatestFiniteMagnitude
                for (label, centroid) in centroids.enumerated() {
                    let candidate = distance(point, centroid)
                    if candidate < bestDistance {
                        bestDistance = candidate
                        best = label
                    }
                }
                if labels[index] != best {
                    labels[index] = best
                    changed = true
                }
            }

            var sums = [[Float]](repeating: [Float](repeating: 0, count: dimensions), count: centroids.count)
            var counts = [Int](repeating: 0, count: centroids.count)
            for (index, point) in points.enumerated() {
                let label = labels[index]
                counts[label] += 1
                for dimension in 0..<dimensions {
                    sums[label][dimension] += point[dimension]
                }
            }
            for label in centroids.indices where counts[label] > 0 {
                for dimension in 0..<dimensions {
                    sums[label][dimension] /= Float(counts[label])
                }
                centroids[label] = sums[label]
            }

            if !changed { break }
        }

        // A cluster with one member is noise, not a speaker.
        let counts = clusterCounts(labels, k: k)
        guard counts.allSatisfy({ $0 >= 2 }) else { return (labels, 0) }

        let between = minimumPairDistance(centroids)
        let within = averageSpread(points, labels: labels, centroids: centroids)
        return (labels, between / max(within, 1e-4))
    }

    private static func clusterCounts(_ labels: [Int], k: Int) -> [Int] {
        var counts = [Int](repeating: 0, count: k)
        for label in labels where label >= 0 && label < k { counts[label] += 1 }
        return counts
    }

    private static func standardize(_ features: [[Float]]) -> [[Float]] {
        guard let dimensions = features.first?.count, dimensions > 0 else { return features }
        var means = [Float](repeating: 0, count: dimensions)
        for point in features {
            for dimension in 0..<dimensions { means[dimension] += point[dimension] }
        }
        for dimension in 0..<dimensions { means[dimension] /= Float(features.count) }

        var deviations = [Float](repeating: 0, count: dimensions)
        for point in features {
            for dimension in 0..<dimensions {
                let delta = point[dimension] - means[dimension]
                deviations[dimension] += delta * delta
            }
        }
        for dimension in 0..<dimensions {
            deviations[dimension] = (deviations[dimension] / Float(features.count)).squareRoot()
        }

        return features.map { point in
            (0..<dimensions).map { dimension in
                let spread = deviations[dimension]
                return spread > 1e-6 ? (point[dimension] - means[dimension]) / spread : 0
            }
        }
    }

    private static func distance(_ lhs: [Float], _ rhs: [Float]) -> Float {
        var sum: Float = 0
        for index in 0..<min(lhs.count, rhs.count) {
            let delta = lhs[index] - rhs[index]
            sum += delta * delta
        }
        return sum.squareRoot()
    }

    private static func minimumPairDistance(_ centroids: [[Float]]) -> Float {
        guard centroids.count >= 2 else { return 0 }
        var best = Float.greatestFiniteMagnitude
        for first in 0..<centroids.count {
            for second in (first + 1)..<centroids.count {
                best = min(best, distance(centroids[first], centroids[second]))
            }
        }
        return best
    }

    private static func averageSpread(_ points: [[Float]], labels: [Int], centroids: [[Float]]) -> Float {
        guard !points.isEmpty else { return 0 }
        var total: Float = 0
        for (index, point) in points.enumerated() {
            let label = labels[index]
            guard label < centroids.count else { continue }
            total += distance(point, centroids[label])
        }
        return total / Float(points.count)
    }
}

/// Mel-frequency cepstral coefficients — the standard cheap description of a
/// vocal tract. Only the averages per region are used, which is all that speaker
/// clustering needs.
enum MFCC {
    static let sampleRate: Double = 16_000
    static let fftSize = 512
    static let frameLength = 400
    static let hop = 160
    private static let filterCount = 26
    private static let coefficientCount = 13

    static func mean(_ samples: [Float]) -> [Float] {
        let empty = [Float](repeating: 0, count: coefficientCount)
        guard samples.count >= frameLength,
              let setup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(fftSize), vDSP_DFT_Direction.FORWARD) else {
            return empty
        }
        defer { vDSP_DFT_DestroySetup(setup) }

        let window = hannWindow(frameLength)
        var accumulator = [Float](repeating: 0, count: coefficientCount)
        var frames = 0
        var offset = 0

        while offset + frameLength <= samples.count {
            let frame = Array(samples[offset..<(offset + frameLength)])
            let coefficients = transform(frame, window: window, setup: setup)
            for index in 0..<coefficientCount { accumulator[index] += coefficients[index] }
            frames += 1
            offset += hop
        }

        guard frames > 0 else { return empty }
        return accumulator.map { $0 / Float(frames) }
    }

    // MARK: - Internals

    private static func transform(_ frame: [Float], window: [Float], setup: vDSP_DFT_Setup) -> [Float] {
        var prepared = [Float](repeating: 0, count: fftSize)
        var previous: Float = 0
        for index in 0..<frameLength {
            // Pre-emphasis flattens the spectrum so cepstral coefficients are not
            // swamped by low frequencies.
            let emphasised = frame[index] - 0.97 * previous
            previous = frame[index]
            prepared[index] = emphasised * window[index]
        }

        let powers = powerSpectrum(prepared, setup: setup)
        var melEnergies = [Float](repeating: 0, count: filterCount)
        for filterIndex in 0..<filterCount {
            let weights = filters[filterIndex]
            var energy: Float = 0
            for bin in 0..<min(weights.count, powers.count) {
                energy += weights[bin] * powers[bin]
            }
            melEnergies[filterIndex] = log(energy + 1e-8)
        }

        return dct(melEnergies)
    }

    private static func powerSpectrum(_ samples: [Float], setup: vDSP_DFT_Setup) -> [Float] {
        let bins = fftSize / 2 + 1
        var real = samples
        var imaginary = [Float](repeating: 0, count: fftSize)
        var outReal = [Float](repeating: 0, count: fftSize)
        var outImaginary = [Float](repeating: 0, count: fftSize)

        vDSP_DFT_Execute(setup, &real, &imaginary, &outReal, &outImaginary)

        var powers = [Float](repeating: 0, count: bins)
        for bin in 0..<bins {
            powers[bin] = outReal[bin] * outReal[bin] + outImaginary[bin] * outImaginary[bin]
        }
        return powers
    }

    private static func dct(_ input: [Float]) -> [Float] {
        var output = [Float](repeating: 0, count: coefficientCount)
        let count = input.count
        for coefficient in 1...coefficientCount {
            var sum: Double = 0
            for index in 0..<count {
                sum += Double(input[index]) * cos(Double.pi * Double(coefficient) * (Double(index) + 0.5) / Double(count))
            }
            output[coefficient - 1] = Float(sum)
        }
        return output
    }

    private static func hannWindow(_ count: Int) -> [Float] {
        (0..<count).map { index in
            Float(0.5 - 0.5 * cos(2 * Double.pi * Double(index) / Double(max(1, count - 1))))
        }
    }

    private static let filters: [[Float]] = buildFilters()

    private static func buildFilters() -> [[Float]] {
        let bins = fftSize / 2 + 1
        let nyquist = sampleRate / 2

        func hzToMel(_ hz: Double) -> Double { 2595 * log10(1 + hz / 700) }
        func melToHz(_ mel: Double) -> Double { 700 * (pow(10, mel / 2595) - 1) }

        let lowMel = hzToMel(20)
        let highMel = hzToMel(min(7_600, nyquist - 100))

        var edges: [Double] = []
        for index in 0..<(filterCount + 2) {
            let mel = lowMel + (highMel - lowMel) * Double(index) / Double(filterCount + 1)
            edges.append(melToHz(mel))
        }

        var result: [[Float]] = []
        for filterIndex in 0..<filterCount {
            let left = edges[filterIndex]
            let center = edges[filterIndex + 1]
            let right = edges[filterIndex + 2]
            var weights = [Float](repeating: 0, count: bins)
            for bin in 0..<bins {
                let frequency = Double(bin) * nyquist / Double(bins - 1)
                guard frequency > left, frequency < right else { continue }
                let value: Double
                if frequency <= center {
                    value = (frequency - left) / max(center - left, 1e-6)
                } else {
                    value = (right - frequency) / max(right - center, 1e-6)
                }
                weights[bin] = Float(max(0, value))
            }
            result.append(weights)
        }
        return result
    }
}
