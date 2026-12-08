import Foundation

public struct SpeechSegmenterConfiguration: Sendable {
    public var sampleRate: Int
    public var frameMS: Int
    public var speechStartFrames: Int
    public var trailingSilenceMS: Int
    public var minimumSpeechMS: Int
    public var maximumSpeechMS: Int
    public var preRollMS: Int
    public var absoluteThreshold: Float
    public var noiseFloorMultiplier: Float

    public init(
        sampleRate: Int = 16_000,
        frameMS: Int = 30,
        speechStartFrames: Int = 2,
        trailingSilenceMS: Int = 500,
        minimumSpeechMS: Int = 250,
        maximumSpeechMS: Int = 8_000,
        preRollMS: Int = 200,
        absoluteThreshold: Float = 0.008,
        noiseFloorMultiplier: Float = 3.0
    ) {
        self.sampleRate = sampleRate
        self.frameMS = frameMS
        self.speechStartFrames = speechStartFrames
        self.trailingSilenceMS = trailingSilenceMS
        self.minimumSpeechMS = minimumSpeechMS
        self.maximumSpeechMS = maximumSpeechMS
        self.preRollMS = preRollMS
        self.absoluteThreshold = absoluteThreshold
        self.noiseFloorMultiplier = noiseFloorMultiplier
    }

    public var frameSize: Int {
        sampleRate * frameMS / 1_000
    }
}

public final class SpeechSegmenter: @unchecked Sendable {
    private struct Frame {
        var startSample: Int64
        var samples: [Float]

        var endSample: Int64 {
            startSample + Int64(samples.count)
        }
    }

    private let channel: AudioChannel
    private let configuration: SpeechSegmenterConfiguration
    private var nextSampleIndex: Int64 = 0
    private var pendingSamples: [Float] = []
    private var pendingStartSample: Int64 = 0
    private var recentFrames: [Frame] = []
    private var activeFrames: [Frame] = []
    private var activeEndSample: Int64 = 0
    private var trailingSilenceFrames = 0
    private var candidateSpeechFrames = 0
    private var noiseFloor: Float = 0.001

    public init(channel: AudioChannel, configuration: SpeechSegmenterConfiguration = SpeechSegmenterConfiguration()) {
        self.channel = channel
        self.configuration = configuration
    }

    public func append(_ samples: [Float]) -> [SpeechSegment] {
        guard !samples.isEmpty else {
            return []
        }

        if pendingSamples.isEmpty {
            pendingStartSample = nextSampleIndex
        }
        pendingSamples.append(contentsOf: samples)
        nextSampleIndex += Int64(samples.count)

        var emitted: [SpeechSegment] = []
        let frameSize = configuration.frameSize
        while pendingSamples.count >= frameSize {
            let frameSamples = Array(pendingSamples.prefix(frameSize))
            pendingSamples.removeFirst(frameSize)
            let frame = Frame(startSample: pendingStartSample, samples: frameSamples)
            pendingStartSample += Int64(frameSize)
            process(frame: frame, emitted: &emitted)
        }
        return emitted
    }

    public func skip(sampleCount: Int) {
        guard sampleCount > 0 else {
            return
        }
        pendingSamples.removeAll(keepingCapacity: true)
        recentFrames.removeAll(keepingCapacity: true)
        candidateSpeechFrames = 0
        nextSampleIndex += Int64(sampleCount)
        pendingStartSample = nextSampleIndex
    }

    public func finishSpeech() -> [SpeechSegment] {
        guard !activeFrames.isEmpty else {
            return []
        }
        return emitActiveSegment(force: true)
    }

    public func finish() -> [SpeechSegment] {
        var emitted: [SpeechSegment] = []
        if !pendingSamples.isEmpty {
            var frameSamples = pendingSamples
            pendingSamples.removeAll(keepingCapacity: false)
            let missing = configuration.frameSize - frameSamples.count
            if missing > 0 {
                frameSamples.append(contentsOf: repeatElement(0, count: missing))
            }
            let frame = Frame(startSample: pendingStartSample, samples: frameSamples)
            process(frame: frame, emitted: &emitted)
        }
        emitted.append(contentsOf: finishSpeech())
        return emitted
    }

    private func process(frame: Frame, emitted: inout [SpeechSegment]) {
        let energy = rms(of: frame.samples)
        let threshold = max(configuration.absoluteThreshold, noiseFloor * configuration.noiseFloorMultiplier)
        let isSpeech = energy >= threshold

        if activeFrames.isEmpty {
            processInactive(frame: frame, isSpeech: isSpeech, energy: energy)
            return
        }

        activeFrames.append(frame)
        activeEndSample = frame.endSample
        if isSpeech {
            trailingSilenceFrames = 0
        } else {
            trailingSilenceFrames += 1
            noiseFloor = noiseFloor * 0.98 + energy * 0.02
        }

        let silenceFramesNeeded = max(1, configuration.trailingSilenceMS / configuration.frameMS)
        let durationMS = durationMilliseconds(from: activeFrames[0].startSample, to: activeEndSample)
        if trailingSilenceFrames >= silenceFramesNeeded || durationMS >= configuration.maximumSpeechMS {
            emitted.append(contentsOf: emitActiveSegment(force: true))
        }
    }

    private func processInactive(frame: Frame, isSpeech: Bool, energy: Float) {
        if isSpeech {
            candidateSpeechFrames += 1
        } else {
            candidateSpeechFrames = 0
            noiseFloor = noiseFloor * 0.98 + energy * 0.02
        }

        recentFrames.append(frame)
        let maximumRecentFrames = max(
            1,
            configuration.preRollMS / configuration.frameMS + configuration.speechStartFrames
        )
        if recentFrames.count > maximumRecentFrames {
            recentFrames.removeFirst(recentFrames.count - maximumRecentFrames)
        }

        guard candidateSpeechFrames >= configuration.speechStartFrames else {
            return
        }

        activeFrames = recentFrames
        activeEndSample = frame.endSample
        trailingSilenceFrames = 0
        candidateSpeechFrames = 0
        recentFrames.removeAll(keepingCapacity: true)
    }

    private func emitActiveSegment(force: Bool) -> [SpeechSegment] {
        guard !activeFrames.isEmpty else {
            return []
        }

        var frames = activeFrames
        if trailingSilenceFrames > 0 {
            if trailingSilenceFrames >= frames.count {
                frames.removeAll()
            } else {
                frames.removeLast(trailingSilenceFrames)
            }
        }

        let startSample = frames.first?.startSample ?? activeFrames[0].startSample
        let droppedSamples = Int64(trailingSilenceFrames * configuration.frameSize)
        let endSample = max(startSample, activeEndSample - droppedSamples)
        let samples = frames.flatMap(\.samples)

        activeFrames.removeAll(keepingCapacity: true)
        trailingSilenceFrames = 0
        candidateSpeechFrames = 0

        let durationMS = durationMilliseconds(from: startSample, to: endSample)
        guard force, !samples.isEmpty, durationMS >= configuration.minimumSpeechMS else {
            return []
        }

        let segment = SpeechSegment(
            channel: channel,
            samples: samples,
            startMS: milliseconds(forSampleIndex: startSample),
            endMS: milliseconds(forSampleIndex: endSample)
        )
        return [segment]
    }

    private func rms(of samples: [Float]) -> Float {
        guard !samples.isEmpty else {
            return 0
        }
        var sumSquares: Float = 0
        for sample in samples {
            sumSquares += sample * sample
        }
        return sqrt(sumSquares / Float(samples.count))
    }

    private func milliseconds(forSampleIndex index: Int64) -> Int64 {
        index * 1_000 / Int64(configuration.sampleRate)
    }

    private func durationMilliseconds(from startSample: Int64, to endSample: Int64) -> Int {
        Int((endSample - startSample) * 1_000 / Int64(configuration.sampleRate))
    }
}
