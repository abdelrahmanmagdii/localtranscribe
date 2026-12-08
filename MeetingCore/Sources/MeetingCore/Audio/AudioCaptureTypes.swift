import Foundation

public struct AudioLevel: Equatable, Sendable {
    public var rms: Float
    public var peak: Float

    public init(rms: Float, peak: Float) {
        self.rms = rms
        self.peak = peak
    }

    public var meterValue: Float {
        min(max(rms * 5, 0), 1)
    }
}

public struct SpeechSegment: Hashable, Identifiable, Sendable {
    public var id: UUID
    public var channel: AudioChannel
    public var samples: [Float]
    public var startMS: Int64
    public var endMS: Int64

    public init(
        id: UUID = UUID(),
        channel: AudioChannel,
        samples: [Float],
        startMS: Int64,
        endMS: Int64
    ) {
        self.id = id
        self.channel = channel
        self.samples = samples
        self.startMS = startMS
        self.endMS = endMS
    }

    public var durationMS: Int64 {
        endMS - startMS
    }
}

public enum AudioCaptureEvent: Sendable {
    case level(channel: AudioChannel, level: AudioLevel)
    case speechSegment(SpeechSegment)
    case captureError(channel: AudioChannel?, message: String)
}

public enum CaptureState: String, Sendable {
    case idle
    case starting
    case running
    case paused
    case stopped
    case failed
}

public enum AudioCaptureError: Error, LocalizedError, Sendable {
    case invalidInputFormat
    case noDisplayAvailable
    case invalidState(String)
    case converterUnavailable
    case conversionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidInputFormat:
            return "The audio input format is not valid."
        case .noDisplayAvailable:
            return "No capturable display is available."
        case .invalidState(let message):
            return message
        case .converterUnavailable:
            return "The audio converter could not be created."
        case .conversionFailed(let message):
            return "Audio conversion failed: \(message)"
        }
    }
}
