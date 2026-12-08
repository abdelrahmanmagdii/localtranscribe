import Foundation

public enum MeetingStatus: String, Codable, CaseIterable, Sendable {
    case idle
    case recording
    case paused
    case stopped
    case failed
}

public enum SummaryStatus: String, Codable, CaseIterable, Sendable {
    case pending
    case running
    case completed
    case failed
}

public enum AudioChannel: String, Codable, CaseIterable, Sendable {
    case mic
    case system

    public var speakerLabel: String {
        switch self {
        case .mic:
            return "Me"
        case .system:
            return "Remote"
        }
    }
}

public struct Meeting: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var createdAt: Date
    public var startedAt: Date?
    public var endedAt: Date?
    public var status: MeetingStatus
    public var whisperModel: String
    public var llmModel: String?
    public var summaryStatus: SummaryStatus
    public var summaryError: String?

    public init(
        id: String,
        title: String,
        createdAt: Date,
        startedAt: Date? = nil,
        endedAt: Date? = nil,
        status: MeetingStatus,
        whisperModel: String,
        llmModel: String? = nil,
        summaryStatus: SummaryStatus = .pending,
        summaryError: String? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.status = status
        self.whisperModel = whisperModel
        self.llmModel = llmModel
        self.summaryStatus = summaryStatus
        self.summaryError = summaryError
    }
}

public struct TranscriptSegment: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var meetingID: String
    public var sequence: Int64
    public var startMS: Int64
    public var endMS: Int64
    public var channel: AudioChannel
    public var speakerLabel: String
    public var text: String
    public var confidence: Double?
    public var createdAt: Date

    public init(
        id: String,
        meetingID: String,
        sequence: Int64,
        startMS: Int64,
        endMS: Int64,
        channel: AudioChannel,
        speakerLabel: String? = nil,
        text: String,
        confidence: Double? = nil,
        createdAt: Date
    ) {
        self.id = id
        self.meetingID = meetingID
        self.sequence = sequence
        self.startMS = startMS
        self.endMS = endMS
        self.channel = channel
        self.speakerLabel = speakerLabel ?? channel.speakerLabel
        self.text = text
        self.confidence = confidence
        self.createdAt = createdAt
    }
}

public struct Summary: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var meetingID: String
    public var model: String
    public var promptVersion: String
    public var markdown: String
    public var createdAt: Date

    public init(
        id: String,
        meetingID: String,
        model: String,
        promptVersion: String,
        markdown: String,
        createdAt: Date
    ) {
        self.id = id
        self.meetingID = meetingID
        self.model = model
        self.promptVersion = promptVersion
        self.markdown = markdown
        self.createdAt = createdAt
    }
}

public enum AppSettingKey: String, CaseIterable, Sendable {
    case whisperModel = "whisper_model"
    case llmEndpoint = "llm_endpoint"
    case llmModel = "llm_model"
    case autoSummarize = "auto_summarize"
}
