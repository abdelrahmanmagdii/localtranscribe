import Foundation

final class ChannelAudioPipeline: @unchecked Sendable {
    let channel: AudioChannel

    private let queue: DispatchQueue
    private let output: @Sendable (AudioCaptureEvent) -> Void
    private let segmenter: SpeechSegmenter
    private var resampler: PCMResampler?
    private var inputSampleRate: Double?
    private var paused = false
    private var finished = false

    init(
        channel: AudioChannel,
        configuration: SpeechSegmenterConfiguration,
        output: @escaping @Sendable (AudioCaptureEvent) -> Void
    ) {
        self.channel = channel
        self.output = output
        queue = DispatchQueue(label: "localtranscribe.audio.\(channel.rawValue)", qos: .userInitiated)
        segmenter = SpeechSegmenter(channel: channel, configuration: configuration)
    }

    func enqueueMonoSamples(_ samples: [Float], sampleRate: Double) {
        queue.async { [weak self] in
            self?.handle(samples, sampleRate: sampleRate)
        }
    }

    func pause() {
        queue.async { [weak self] in
            guard let self, !self.paused, !self.finished else {
                return
            }
            self.paused = true
            self.emitSegments(self.segmenter.finishSpeech())
        }
    }

    func resume() {
        queue.async { [weak self] in
            guard let self, !self.finished else {
                return
            }
            self.paused = false
        }
    }

    func finish() -> [SpeechSegment] {
        queue.sync { [weak self] in
            guard let self, !self.finished else {
                return []
            }
            self.finished = true
            return self.segmenter.finish()
        }
    }

    private func handle(_ samples: [Float], sampleRate: Double) {
        guard !finished else {
            return
        }

        if inputSampleRate != sampleRate {
            do {
                resampler = try PCMResampler(inputSampleRate: sampleRate)
                inputSampleRate = sampleRate
            } catch {
                output(.captureError(channel: channel, message: error.localizedDescription))
                return
            }
        }

        guard let resampler else {
            output(.captureError(channel: channel, message: AudioCaptureError.converterUnavailable.localizedDescription))
            return
        }

        do {
            let resampled = try resampler.resample(samples)
            output(.level(channel: channel, level: PCMBufferUtilities.level(of: resampled)))
            if paused {
                segmenter.skip(sampleCount: resampled.count)
                return
            }
            emitSegments(segmenter.append(resampled))
        } catch {
            output(.captureError(channel: channel, message: error.localizedDescription))
        }
    }

    private func emitSegments(_ segments: [SpeechSegment]) {
        for segment in segments {
            output(.speechSegment(segment))
        }
    }
}
