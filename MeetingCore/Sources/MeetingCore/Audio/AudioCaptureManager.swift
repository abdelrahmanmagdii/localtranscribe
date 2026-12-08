import Foundation

public final class AudioCaptureManager: @unchecked Sendable {
    public let events: AsyncStream<AudioCaptureEvent>

    private var continuation: AsyncStream<AudioCaptureEvent>.Continuation?
    private let configuration: SpeechSegmenterConfiguration
    private let lock = NSLock()
    private var stateStorage: CaptureState = .idle
    private var microphoneCapture: MicrophoneCapture?
    private var systemAudioCapture: SystemAudioCapture?
    private var microphonePipeline: ChannelAudioPipeline?
    private var systemPipeline: ChannelAudioPipeline?

    public var state: CaptureState {
        locked { stateStorage }
    }

    public init(configuration: SpeechSegmenterConfiguration = SpeechSegmenterConfiguration()) {
        self.configuration = configuration
        var createdContinuation: AsyncStream<AudioCaptureEvent>.Continuation?
        events = AsyncStream(bufferingPolicy: .unbounded) { continuation in
            createdContinuation = continuation
        }
        continuation = createdContinuation
    }

    public func start() async throws {
        try locked {
            guard stateStorage == .idle else {
                throw AudioCaptureError.invalidState("Capture cannot start from the \(stateStorage.rawValue) state.")
            }
            stateStorage = .starting
        }

        let microphonePipeline = makePipeline(channel: .mic)
        let systemPipeline = makePipeline(channel: .system)
        let microphoneCapture = MicrophoneCapture(
            onSamples: { samples, sampleRate in
                microphonePipeline.enqueueMonoSamples(samples, sampleRate: sampleRate)
            },
            onError: { [weak self] message in
                self?.emit(.captureError(channel: .mic, message: message))
            }
        )
        let systemAudioCapture = SystemAudioCapture(
            onSamples: { samples, sampleRate in
                systemPipeline.enqueueMonoSamples(samples, sampleRate: sampleRate)
            },
            onError: { [weak self] message in
                self?.emit(.captureError(channel: .system, message: message))
            }
        )

        do {
            try await systemAudioCapture.start()
            try microphoneCapture.start()

            locked {
                self.microphonePipeline = microphonePipeline
                self.systemPipeline = systemPipeline
                self.microphoneCapture = microphoneCapture
                self.systemAudioCapture = systemAudioCapture
                self.stateStorage = .running
            }
        } catch {
            microphoneCapture.stop()
            try? await systemAudioCapture.stop()
            _ = microphonePipeline.finish()
            _ = systemPipeline.finish()

            locked {
                stateStorage = .failed
            }
            emit(.captureError(channel: nil, message: error.localizedDescription))
            throw error
        }
    }

    public func pause() {
        let pipelines: (ChannelAudioPipeline?, ChannelAudioPipeline?)? = locked {
            guard stateStorage == .running else {
                return nil
            }
            stateStorage = .paused
            return (microphonePipeline, systemPipeline)
        }

        guard let pipelines else {
            return
        }
        pipelines.0?.pause()
        pipelines.1?.pause()
    }

    public func resume() {
        let pipelines: (ChannelAudioPipeline?, ChannelAudioPipeline?)? = locked {
            guard stateStorage == .paused else {
                return nil
            }
            stateStorage = .running
            return (microphonePipeline, systemPipeline)
        }

        guard let pipelines else {
            return
        }
        pipelines.0?.resume()
        pipelines.1?.resume()
    }

    public func stop() async {
        let resources: (
            microphoneCapture: MicrophoneCapture?,
            systemAudioCapture: SystemAudioCapture?,
            microphonePipeline: ChannelAudioPipeline?,
            systemPipeline: ChannelAudioPipeline?
        )? = locked {
            guard stateStorage == .running || stateStorage == .paused || stateStorage == .failed else {
                return nil
            }
            stateStorage = .stopped
            let resources = (
                microphoneCapture: microphoneCapture,
                systemAudioCapture: systemAudioCapture,
                microphonePipeline: microphonePipeline,
                systemPipeline: systemPipeline
            )
            microphoneCapture = nil
            systemAudioCapture = nil
            microphonePipeline = nil
            systemPipeline = nil
            return resources
        }

        guard let resources else {
            return
        }

        resources.microphoneCapture?.stop()
        do {
            try await resources.systemAudioCapture?.stop()
        } catch {
            emit(.captureError(channel: .system, message: error.localizedDescription))
        }
        let microphoneSegments = resources.microphonePipeline?.finish() ?? []
        let systemSegments = resources.systemPipeline?.finish() ?? []
        for segment in (microphoneSegments + systemSegments).sorted(by: { $0.startMS < $1.startMS }) {
            emit(.speechSegment(segment))
        }
        continuation?.finish()
    }

    private func makePipeline(channel: AudioChannel) -> ChannelAudioPipeline {
        ChannelAudioPipeline(channel: channel, configuration: configuration) { [weak self] event in
            self?.emit(event)
        }
    }

    private func emit(_ event: AudioCaptureEvent) {
        continuation?.yield(event)
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }
}
