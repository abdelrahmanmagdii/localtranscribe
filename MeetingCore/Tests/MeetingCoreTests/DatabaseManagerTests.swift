import XCTest
@testable import MeetingCore

final class DatabaseManagerTests: XCTestCase {
    func testDatabaseStoresMeetingsSegmentsSummariesAndSettings() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LocalTranscribeTests")
            .appendingPathComponent(UUID().uuidString)
        let databaseURL = directory.appendingPathComponent("test.sqlite")
        defer { try? FileManager.default.removeItem(at: directory) }

        let database = try DatabaseManager(databaseURL: databaseURL)
        let meeting = try await database.createMeeting(
            whisperModel: "base.en",
            llmModel: "test-model",
            startedAt: Date(timeIntervalSince1970: 1_000)
        )

        try await database.appendTranscriptSegment(
            meetingID: meeting.id,
            startMS: 2_000,
            endMS: 3_000,
            channel: .system,
            text: "Remote text",
            confidence: 0.9
        )
        try await database.appendTranscriptSegment(
            meetingID: meeting.id,
            startMS: 1_000,
            endMS: 2_000,
            channel: .mic,
            text: "Local text",
            confidence: 0.8
        )
        try await database.insertSummary(
            meetingID: meeting.id,
            model: "test-model",
            promptVersion: "v1",
            markdown: "## Executive Summary\n\nTest."
        )
        try await database.setSetting(key: .llmModel, value: "test-model")

        let meetings = try await database.meetings()
        XCTAssertEqual(meetings.count, 1)
        XCTAssertEqual(meetings.first?.status, .recording)

        let segments = try await database.transcriptSegments(meetingID: meeting.id)
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments.first?.text, "Local text")
        XCTAssertEqual(segments.last?.text, "Remote text")
        XCTAssertEqual(segments.first?.sequence, 2)
        XCTAssertEqual(segments.last?.sequence, 1)

        let summary = try await database.latestSummary(meetingID: meeting.id)
        XCTAssertEqual(summary?.markdown, "## Executive Summary\n\nTest.")

        let setting = try await database.setting(key: .llmModel)
        XCTAssertEqual(setting, "test-model")

        try await database.markMeetingStopped(id: meeting.id, at: Date(timeIntervalSince1970: 2_000))
        let stopped = try await database.meeting(id: meeting.id)
        XCTAssertEqual(stopped?.status, .stopped)
        XCTAssertNotNil(stopped?.endedAt)
    }
}
