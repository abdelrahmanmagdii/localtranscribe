import Foundation
import MeetingCore

@MainActor
final class AppState: ObservableObject {
    @Published var isRecording = false
    @Published var isPaused = false
    @Published var isStarting = false
    @Published var isStopping = false
    @Published var microphoneLevel: Float = 0
    @Published var systemAudioLevel: Float = 0
    @Published var meetings: [Meeting] = []
    @Published var selectedMeetingID: String?
    @Published var currentMeetingID: String?
    @Published var transcriptSegments: [TranscriptSegment] = []
    @Published var whisperModel = WhisperModelChoice.compressedLargeV3Turbo.rawValue
    @Published var llmEndpoint = "http://localhost:11434/v1/chat/completions"
    @Published var llmModel = "llama3.1:8b"
    @Published var autoSummarize = true
    @Published var lastErrorMessage: String?
    @Published var transcriptionWarningMessage: String?
    @Published var transcriptionStatusMessage: String?
    @Published var isWhisperModelAvailable = false
    @Published var whisperModelStatusMessage = "Not checked"
    @Published var isWhisperModelDownloadInProgress = false
    @Published var summariesByMeetingID: [String: Summary] = [:]
    @Published var summarizingMeetingIDs: Set<String> = []
    @Published var summaryErrorMessages: [String: String] = [:]

    let database: DatabaseManager?

    private var captureManager: AudioCaptureManager?
    private var captureEventsTask: Task<Void, Never>?
    private var transcriptionProcessingTask: Task<Void, Never>?
    private var pendingSpeechSegments: [SpeechSegment] = []
    private var transcriptionEngine: TranscriptionEngine?
    private var transcriptionEngineModel: WhisperModelVariant?
    /// The engine loaded for the active recording. Settings changes replace
    /// `transcriptionEngine` but never this one, so queued speech is not dropped.
    private var recordingTranscriptionEngine: TranscriptionEngine?

    init(database: DatabaseManager?) {
        self.database = database
    }

    static func makeDefault() -> AppState {
        do {
            let database = try DatabaseManager(databaseURL: databaseURL())
            return AppState(database: database)
        } catch {
            let state = AppState(database: nil)
            state.lastErrorMessage = error.localizedDescription
            return state
        }
    }

    static func applicationSupportURL() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LocalTranscribe", isDirectory: true)
    }

    static func databaseURL() -> URL {
        applicationSupportURL().appendingPathComponent("local-transcribe.sqlite")
    }

    static func modelCacheURL() -> URL {
        applicationSupportURL().appendingPathComponent("Models", isDirectory: true)
    }

    var selectedMeeting: Meeting? {
        meetings.first { $0.id == selectedMeetingID } ?? meetings.first
    }

    func refreshMeetings() async {
        guard let database else {
            return
        }
        do {
            meetings = try await database.meetings()
            if selectedMeetingID == nil {
                selectedMeetingID = meetings.first?.id
            }
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    func loadSettings() async {
        guard let database else {
            return
        }
        do {
            if let value = try await database.setting(key: .whisperModel) {
                whisperModel = value
            }
            if let value = try await database.setting(key: .llmEndpoint) {
                llmEndpoint = value
            }
            if let value = try await database.setting(key: .llmModel) {
                llmModel = value
            }
            if let value = try await database.setting(key: .autoSummarize) {
                autoSummarize = value == "true"
            }
            refreshWhisperModelStatus()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    func saveSettings() async {
        guard let database else {
            return
        }
        do {
            try await database.setSetting(key: .whisperModel, value: whisperModel)
            try await database.setSetting(key: .llmEndpoint, value: llmEndpoint)
            try await database.setSetting(key: .llmModel, value: llmModel)
            try await database.setSetting(key: .autoSummarize, value: autoSummarize ? "true" : "false")
            if transcriptionEngineModel?.rawValue != whisperModel {
                transcriptionEngine = nil
                transcriptionEngineModel = nil
            }
            refreshWhisperModelStatus()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    func refreshWhisperModelStatus() {
        let files = transcriptionConfiguration().modelFiles
        isWhisperModelAvailable = files.isLocallyAvailable
        if isWhisperModelAvailable {
            whisperModelStatusMessage = "Installed locally"
        } else {
            whisperModelStatusMessage = "Not installed"
        }
    }

    func downloadWhisperModel() {
        guard !isWhisperModelDownloadInProgress else {
            return
        }
        Task {
            isWhisperModelDownloadInProgress = true
            whisperModelStatusMessage = "Downloading model files"
            do {
                let engine = transcriptionEngineForCurrentSettings()
                try await engine.prepare(allowDownload: true)
                whisperModelStatusMessage = "Installed locally"
                isWhisperModelAvailable = true
            } catch {
                whisperModelStatusMessage = "Download failed"
                lastErrorMessage = error.localizedDescription
                isWhisperModelAvailable = transcriptionConfiguration().modelFiles.isLocallyAvailable
            }
            isWhisperModelDownloadInProgress = false
        }
    }

    func startRecording(permissions: PermissionManager) {
        guard summarizingMeetingIDs.isEmpty else {
            lastErrorMessage = "Wait for the current local summary to finish before starting a new recording."
            return
        }
        guard !isRecording, !isStarting, !isStopping else {
            return
        }
        Task {
            await startRecordingAsync(permissions: permissions)
        }
    }

    func pauseOrResumeRecording() {
        guard let captureManager, isRecording else {
            return
        }

        if isPaused {
            captureManager.resume()
            isPaused = false
            updateMeetingStatusAfterResume()
        } else {
            captureManager.pause()
            isPaused = true
            updateMeetingStatusAfterPause()
        }
    }

    func stopRecording() {
        guard isRecording, !isStopping else {
            return
        }
        Task {
            await stopRecordingAsync()
        }
    }

    func transcript(meetingID: String) async -> [TranscriptSegment] {
        guard let database else {
            return []
        }
        do {
            return try await database.transcriptSegments(meetingID: meetingID)
        } catch {
            lastErrorMessage = error.localizedDescription
            return []
        }
    }

    func summary(meetingID: String) async -> Summary? {
        if let cached = summariesByMeetingID[meetingID] {
            return cached
        }
        guard let database else {
            return nil
        }
        do {
            let summary = try await database.latestSummary(meetingID: meetingID)
            if let summary {
                summariesByMeetingID[meetingID] = summary
            }
            return summary
        } catch {
            return nil
        }
    }

    func markdown(for meeting: Meeting) async -> String {
        let segments = await transcript(meetingID: meeting.id)
        let summary = await summary(meetingID: meeting.id)
        return MarkdownExporter.markdown(meeting: meeting, segments: segments, summary: summary)
    }

    func summarizeMeeting(meetingID: String) {
        guard !isRecording else {
            summaryErrorMessages[meetingID] = "Summarization is disabled during active recording."
            return
        }
        guard !summarizingMeetingIDs.contains(meetingID), database != nil else {
            return
        }

        summarizingMeetingIDs.insert(meetingID)
        summaryErrorMessages[meetingID] = nil
        Task {
            await runSummarization(meetingID: meetingID)
            summarizingMeetingIDs.remove(meetingID)
        }
    }

    private func runSummarization(meetingID: String) async {
        guard let database else {
            return
        }
        do {
            try await database.updateSummaryState(id: meetingID, status: .running, error: nil)
            await refreshMeetings()

            let segments = try await database.transcriptSegments(meetingID: meetingID)
            let transcript = TranscriptFormatter.mergedTranscript(segments: segments)
            let service = SummarizationService(
                configuration: LLMConfiguration(endpoint: llmEndpoint, model: llmModel)
            )
            let markdown = try await service.summarize(transcript: transcript)
            let summary = try await database.insertSummary(
                meetingID: meetingID,
                model: llmModel,
                promptVersion: SummarizationService.promptVersion,
                markdown: markdown
            )
            try await database.updateSummaryState(id: meetingID, status: .completed, error: nil)
            summariesByMeetingID[meetingID] = summary
            await refreshMeetings()
        } catch {
            do {
                try await database.updateSummaryState(id: meetingID, status: .failed, error: error.localizedDescription)
            } catch {
                lastErrorMessage = error.localizedDescription
            }
            summaryErrorMessages[meetingID] = error.localizedDescription
            await refreshMeetings()
        }
    }

    private func startRecordingAsync(permissions: PermissionManager) async {
        isStarting = true
        transcriptionWarningMessage = nil
        transcriptionStatusMessage = nil

        await permissions.requestRequiredPermissionsIfNeeded()
        permissions.refresh()
        guard permissions.microphoneStatus == .granted, permissions.screenAudioStatus == .granted else {
            lastErrorMessage = "Microphone and system audio permissions are required before recording."
            isStarting = false
            return
        }
        guard let database else {
            lastErrorMessage = "The local database is not available."
            isStarting = false
            return
        }

        do {
            let configuration = transcriptionConfiguration()
            guard configuration.modelFiles.isLocallyAvailable else {
                throw TranscriptionError.modelMissing(configuration.modelVariant.rawValue)
            }

            transcriptionStatusMessage = "Loading Whisper model"
            let engine = transcriptionEngineForCurrentSettings()
            try await engine.prepare(allowDownload: false)
            recordingTranscriptionEngine = engine
            transcriptionStatusMessage = nil

            let meeting = try await database.createMeeting(
                whisperModel: whisperModel,
                llmModel: llmModel,
                startedAt: Date()
            )
            currentMeetingID = meeting.id
            transcriptSegments = []
            pendingSpeechSegments = []

            let capture = AudioCaptureManager()
            captureManager = capture
            captureEventsTask = Task { [weak self] in
                await self?.consumeCaptureEvents(capture.events)
            }

            do {
                try await capture.start()
            } catch {
                captureEventsTask?.cancel()
                captureEventsTask = nil
                try await database.markMeetingFailed(id: meeting.id)
                captureManager = nil
                throw error
            }

            isRecording = true
            isPaused = false
            selectedMeetingID = meeting.id
            await refreshMeetings()
        } catch {
            recordingTranscriptionEngine = nil
            transcriptionStatusMessage = nil
            lastErrorMessage = error.localizedDescription
        }

        isStarting = false
    }

    private func stopRecordingAsync() async {
        isStopping = true
        let meetingID = currentMeetingID
        let capture = captureManager

        if let capture {
            await capture.stop()
        }
        if let captureEventsTask {
            await captureEventsTask.value
        }
        captureEventsTask = nil
        captureManager = nil

        isRecording = false
        isPaused = false
        microphoneLevel = 0
        systemAudioLevel = 0

        if let meetingID, let database {
            do {
                try await database.markMeetingStopped(id: meetingID)
            } catch {
                lastErrorMessage = error.localizedDescription
            }
        }

        if transcriptionProcessingTask == nil, !pendingSpeechSegments.isEmpty {
            startTranscriptionProcessingIfNeeded()
        }
        if let transcriptionProcessingTask {
            await transcriptionProcessingTask.value
        }
        transcriptionProcessingTask = nil
        recordingTranscriptionEngine = nil

        if let meetingID {
            transcriptSegments = await transcript(meetingID: meetingID)
        }
        await refreshMeetings()

        if let meetingID {
            await summarizeMeetingIfNeeded(meetingID: meetingID)
        }
        isStopping = false
    }

    private func consumeCaptureEvents(_ events: AsyncStream<AudioCaptureEvent>) async {
        for await event in events {
            switch event {
            case .level(let channel, let level):
                if channel == .mic {
                    microphoneLevel = level.meterValue
                } else {
                    systemAudioLevel = level.meterValue
                }
            case .speechSegment(let segment):
                enqueueTranscription(segment)
            case .captureError(_, let message):
                transcriptionWarningMessage = message
            }
        }
    }

    private func enqueueTranscription(_ segment: SpeechSegment) {
        pendingSpeechSegments.append(segment)
        startTranscriptionProcessingIfNeeded()
    }

    private func startTranscriptionProcessingIfNeeded() {
        guard transcriptionProcessingTask == nil else {
            return
        }
        transcriptionProcessingTask = Task { [weak self] in
            await self?.processTranscriptionQueue()
        }
    }

    private func processTranscriptionQueue() async {
        while !Task.isCancelled {
            if pendingSpeechSegments.isEmpty {
                if isRecording || isStarting {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    continue
                }
                break
            }

            let speechSegment = pendingSpeechSegments.removeFirst()
            guard let engine = recordingTranscriptionEngine,
                  let meetingID = currentMeetingID,
                  let database
            else {
                transcriptionWarningMessage = "A speech segment was skipped because no transcription engine was active."
                continue
            }

            do {
                let results = try await engine.transcribe(speechSegment)
                for result in results {
                    let storedSegment = try await database.appendTranscriptSegment(
                        meetingID: meetingID,
                        startMS: result.startMS,
                        endMS: result.endMS,
                        channel: speechSegment.channel,
                        text: result.text,
                        confidence: result.confidence
                    )
                    insertTranscriptSegment(storedSegment)
                }
            } catch {
                transcriptionWarningMessage = error.localizedDescription
            }
        }
        transcriptionProcessingTask = nil
    }

    private func insertTranscriptSegment(_ segment: TranscriptSegment) {
        guard !transcriptSegments.contains(where: { $0.id == segment.id }) else {
            return
        }
        let insertionIndex = transcriptSegments.firstIndex { existing in
            if existing.startMS == segment.startMS {
                return existing.sequence > segment.sequence
            }
            return existing.startMS > segment.startMS
        } ?? transcriptSegments.count
        transcriptSegments.insert(segment, at: insertionIndex)
    }

    private func updateMeetingStatusAfterPause() {
        guard let currentMeetingID, let database else {
            return
        }
        Task {
            do {
                try await database.markMeetingPaused(id: currentMeetingID)
                await refreshMeetings()
            } catch {
                lastErrorMessage = error.localizedDescription
            }
        }
    }

    private func updateMeetingStatusAfterResume() {
        guard let currentMeetingID, let database else {
            return
        }
        Task {
            do {
                try await database.markMeetingResumed(id: currentMeetingID)
                await refreshMeetings()
            } catch {
                lastErrorMessage = error.localizedDescription
            }
        }
    }

    private func transcriptionConfiguration() -> TranscriptionConfiguration {
        let variant = WhisperModelVariant(rawValue: whisperModel) ?? .compressedLargeV3Turbo
        return TranscriptionConfiguration(
            modelVariant: variant,
            modelCacheURL: Self.modelCacheURL(),
            language: variant.defaultLanguage,
            concurrentWorkerCount: 1
        )
    }

    private func transcriptionEngineForCurrentSettings() -> TranscriptionEngine {
        let variant = WhisperModelVariant(rawValue: whisperModel) ?? .compressedLargeV3Turbo
        if let transcriptionEngine, transcriptionEngineModel == variant {
            return transcriptionEngine
        }
        let engine = TranscriptionEngine(configuration: transcriptionConfiguration())
        transcriptionEngine = engine
        transcriptionEngineModel = variant
        return engine
    }

    private func summarizeMeetingIfNeeded(meetingID: String) async {
        if autoSummarize {
            summarizeMeeting(meetingID: meetingID)
        }
    }
}
