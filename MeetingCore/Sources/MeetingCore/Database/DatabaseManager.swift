import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum DatabaseError: Error, LocalizedError, Sendable {
    case openFailed(String)
    case executionFailed(String)
    case prepareFailed(String)
    case stepFailed(String)
    case missingMeeting(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let message):
            return "Could not open the database: \(message)"
        case .executionFailed(let message):
            return "Could not execute the database statement: \(message)"
        case .prepareFailed(let message):
            return "Could not prepare the database statement: \(message)"
        case .stepFailed(let message):
            return "Could not step through the database statement: \(message)"
        case .missingMeeting(let id):
            return "No meeting exists with id \(id)."
        }
    }
}

public actor DatabaseManager {
    private var db: OpaquePointer?

    public init(databaseURL: URL) throws {
        let directory = databaseURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var openedDatabase: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(databaseURL.path, &openedDatabase, flags, nil)
        guard result == SQLITE_OK, let openedDatabase else {
            let message = openedDatabase.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "SQLite error \(result)"
            if let openedDatabase {
                sqlite3_close_v2(openedDatabase)
            }
            throw DatabaseError.openFailed(message)
        }

        db = openedDatabase

        do {
            guard sqlite3_exec(openedDatabase, DatabaseSchema.statements, nil, nil, nil) == SQLITE_OK else {
                let message = sqlite3_errmsg(openedDatabase).map { String(cString: $0) } ?? "Unknown SQLite error."
                throw DatabaseError.executionFailed(message)
            }
        } catch {
            sqlite3_close_v2(openedDatabase)
            throw error
        }
    }

    deinit {
        if let db {
            sqlite3_close_v2(db)
        }
    }

    @discardableResult
    public func createMeeting(
        title: String? = nil,
        whisperModel: String,
        llmModel: String? = nil,
        startedAt: Date? = nil
    ) throws -> Meeting {
        let now = Date()
        let meeting = Meeting(
            id: UUID().uuidString,
            title: title ?? MeetingTitleFormatter.string(from: startedAt ?? now),
            createdAt: now,
            startedAt: startedAt,
            status: startedAt == nil ? .idle : .recording,
            whisperModel: whisperModel,
            llmModel: llmModel
        )

        let statement = try preparedStatement("""
        INSERT INTO meetings (
            id, title, created_at, started_at, ended_at, status,
            whisper_model, llm_model, summary_status, summary_error
        ) VALUES (?, ?, ?, ?, NULL, ?, ?, ?, 'pending', NULL);
        """)
        defer { sqlite3_finalize(statement) }

        bindText(meeting.id, at: 1, in: statement)
        bindText(meeting.title, at: 2, in: statement)
        sqlite3_bind_double(statement, 3, meeting.createdAt.timeIntervalSince1970)
        bindOptionalDate(meeting.startedAt, at: 4, in: statement)
        bindText(meeting.status.rawValue, at: 5, in: statement)
        bindText(meeting.whisperModel, at: 6, in: statement)
        bindOptionalText(meeting.llmModel, at: 7, in: statement)
        try stepDone(statement)
        return meeting
    }

    public func markMeetingStarted(id: String, at date: Date = Date()) throws {
        try executeMeetingUpdate(
            id: id,
            sql: "UPDATE meetings SET status = ?, started_at = ? WHERE id = ?;",
            bind: { statement in
                self.bindText(MeetingStatus.recording.rawValue, at: 1, in: statement)
                sqlite3_bind_double(statement, 2, date.timeIntervalSince1970)
                self.bindText(id, at: 3, in: statement)
            }
        )
    }

    public func markMeetingPaused(id: String) throws {
        try executeMeetingUpdate(
            id: id,
            sql: "UPDATE meetings SET status = ? WHERE id = ?;",
            bind: { statement in
                self.bindText(MeetingStatus.paused.rawValue, at: 1, in: statement)
                self.bindText(id, at: 2, in: statement)
            }
        )
    }

    public func markMeetingResumed(id: String) throws {
        try executeMeetingUpdate(
            id: id,
            sql: "UPDATE meetings SET status = ? WHERE id = ?;",
            bind: { statement in
                self.bindText(MeetingStatus.recording.rawValue, at: 1, in: statement)
                self.bindText(id, at: 2, in: statement)
            }
        )
    }

    public func markMeetingStopped(id: String, at date: Date = Date()) throws {
        try executeMeetingUpdate(
            id: id,
            sql: "UPDATE meetings SET status = ?, ended_at = ? WHERE id = ?;",
            bind: { statement in
                self.bindText(MeetingStatus.stopped.rawValue, at: 1, in: statement)
                sqlite3_bind_double(statement, 2, date.timeIntervalSince1970)
                self.bindText(id, at: 3, in: statement)
            }
        )
    }

    public func markMeetingFailed(id: String) throws {
        try executeMeetingUpdate(
            id: id,
            sql: "UPDATE meetings SET status = ? WHERE id = ?;",
            bind: { statement in
                self.bindText(MeetingStatus.failed.rawValue, at: 1, in: statement)
                self.bindText(id, at: 2, in: statement)
            }
        )
    }

    public func updateMeetingTitle(id: String, title: String) throws {
        try executeMeetingUpdate(
            id: id,
            sql: "UPDATE meetings SET title = ? WHERE id = ?;",
            bind: { statement in
                self.bindText(title, at: 1, in: statement)
                self.bindText(id, at: 2, in: statement)
            }
        )
    }

    public func updateSummaryState(id: String, status: SummaryStatus, error: String? = nil) throws {
        try executeMeetingUpdate(
            id: id,
            sql: "UPDATE meetings SET summary_status = ?, summary_error = ? WHERE id = ?;",
            bind: { statement in
                self.bindText(status.rawValue, at: 1, in: statement)
                self.bindOptionalText(error, at: 2, in: statement)
                self.bindText(id, at: 3, in: statement)
            }
        )
    }

    @discardableResult
    public func appendTranscriptSegment(
        meetingID: String,
        startMS: Int64,
        endMS: Int64,
        channel: AudioChannel,
        text: String,
        confidence: Double? = nil,
        createdAt: Date = Date()
    ) throws -> TranscriptSegment {
        let sequence = try nextSequence(for: meetingID)
        let segment = TranscriptSegment(
            id: UUID().uuidString,
            meetingID: meetingID,
            sequence: sequence,
            startMS: startMS,
            endMS: endMS,
            channel: channel,
            text: text,
            confidence: confidence,
            createdAt: createdAt
        )

        let statement = try preparedStatement("""
        INSERT INTO transcript_segments (
            id, meeting_id, sequence, start_ms, end_ms, channel,
            speaker_label, text, confidence, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """)
        defer { sqlite3_finalize(statement) }

        bindText(segment.id, at: 1, in: statement)
        bindText(segment.meetingID, at: 2, in: statement)
        sqlite3_bind_int64(statement, 3, segment.sequence)
        sqlite3_bind_int64(statement, 4, segment.startMS)
        sqlite3_bind_int64(statement, 5, segment.endMS)
        bindText(segment.channel.rawValue, at: 6, in: statement)
        bindText(segment.speakerLabel, at: 7, in: statement)
        bindText(segment.text, at: 8, in: statement)
        if let confidence {
            sqlite3_bind_double(statement, 9, confidence)
        } else {
            sqlite3_bind_null(statement, 9)
        }
        sqlite3_bind_double(statement, 10, segment.createdAt.timeIntervalSince1970)
        try stepDone(statement)
        return segment
    }

    public func meetings() throws -> [Meeting] {
        let statement = try preparedStatement("""
        SELECT id, title, created_at, started_at, ended_at, status,
               whisper_model, llm_model, summary_status, summary_error
        FROM meetings
        ORDER BY created_at DESC;
        """)
        defer { sqlite3_finalize(statement) }

        var result: [Meeting] = []
        while true {
            let stepResult = sqlite3_step(statement)
            if stepResult == SQLITE_DONE {
                break
            }
            guard stepResult == SQLITE_ROW else {
                throw DatabaseError.stepFailed(errorMessage)
            }
            result.append(try meetingRow(from: statement))
        }
        return result
    }

    public func meeting(id: String) throws -> Meeting? {
        let statement = try preparedStatement("""
        SELECT id, title, created_at, started_at, ended_at, status,
               whisper_model, llm_model, summary_status, summary_error
        FROM meetings
        WHERE id = ?;
        """)
        defer { sqlite3_finalize(statement) }
        bindText(id, at: 1, in: statement)

        let stepResult = sqlite3_step(statement)
        if stepResult == SQLITE_DONE {
            return nil
        }
        guard stepResult == SQLITE_ROW else {
            throw DatabaseError.stepFailed(errorMessage)
        }
        return try meetingRow(from: statement)
    }

    public func transcriptSegments(meetingID: String) throws -> [TranscriptSegment] {
        let statement = try preparedStatement("""
        SELECT id, meeting_id, sequence, start_ms, end_ms, channel,
               speaker_label, text, confidence, created_at
        FROM transcript_segments
        WHERE meeting_id = ?
        ORDER BY start_ms ASC, end_ms ASC, sequence ASC;
        """)
        defer { sqlite3_finalize(statement) }
        bindText(meetingID, at: 1, in: statement)

        var result: [TranscriptSegment] = []
        while true {
            let stepResult = sqlite3_step(statement)
            if stepResult == SQLITE_DONE {
                break
            }
            guard stepResult == SQLITE_ROW else {
                throw DatabaseError.stepFailed(errorMessage)
            }
            result.append(try transcriptRow(from: statement))
        }
        return result
    }

    @discardableResult
    public func insertSummary(
        meetingID: String,
        model: String,
        promptVersion: String,
        markdown: String,
        createdAt: Date = Date()
    ) throws -> Summary {
        let summary = Summary(
            id: UUID().uuidString,
            meetingID: meetingID,
            model: model,
            promptVersion: promptVersion,
            markdown: markdown,
            createdAt: createdAt
        )
        let statement = try preparedStatement("""
        INSERT INTO summaries (id, meeting_id, model, prompt_version, markdown, created_at)
        VALUES (?, ?, ?, ?, ?, ?);
        """)
        defer { sqlite3_finalize(statement) }

        bindText(summary.id, at: 1, in: statement)
        bindText(summary.meetingID, at: 2, in: statement)
        bindText(summary.model, at: 3, in: statement)
        bindText(summary.promptVersion, at: 4, in: statement)
        bindText(summary.markdown, at: 5, in: statement)
        sqlite3_bind_double(statement, 6, summary.createdAt.timeIntervalSince1970)
        try stepDone(statement)
        return summary
    }

    public func latestSummary(meetingID: String) throws -> Summary? {
        let statement = try preparedStatement("""
        SELECT id, meeting_id, model, prompt_version, markdown, created_at
        FROM summaries
        WHERE meeting_id = ?
        ORDER BY created_at DESC
        LIMIT 1;
        """)
        defer { sqlite3_finalize(statement) }
        bindText(meetingID, at: 1, in: statement)

        let stepResult = sqlite3_step(statement)
        if stepResult == SQLITE_DONE {
            return nil
        }
        guard stepResult == SQLITE_ROW else {
            throw DatabaseError.stepFailed(errorMessage)
        }
        return Summary(
            id: try requiredText(at: 0, in: statement),
            meetingID: try requiredText(at: 1, in: statement),
            model: try requiredText(at: 2, in: statement),
            promptVersion: try requiredText(at: 3, in: statement),
            markdown: try requiredText(at: 4, in: statement),
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 5))
        )
    }

    public func setSetting(key: AppSettingKey, value: String, updatedAt: Date = Date()) throws {
        let statement = try preparedStatement("""
        INSERT INTO app_settings (key, value, updated_at)
        VALUES (?, ?, ?)
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;
        """)
        defer { sqlite3_finalize(statement) }
        bindText(key.rawValue, at: 1, in: statement)
        bindText(value, at: 2, in: statement)
        sqlite3_bind_double(statement, 3, updatedAt.timeIntervalSince1970)
        try stepDone(statement)
    }

    public func setting(key: AppSettingKey) throws -> String? {
        let statement = try preparedStatement("SELECT value FROM app_settings WHERE key = ?;")
        defer { sqlite3_finalize(statement) }
        bindText(key.rawValue, at: 1, in: statement)

        let stepResult = sqlite3_step(statement)
        if stepResult == SQLITE_DONE {
            return nil
        }
        guard stepResult == SQLITE_ROW else {
            throw DatabaseError.stepFailed(errorMessage)
        }
        return try requiredText(at: 0, in: statement)
    }

    private func executeMeetingUpdate(
        id: String,
        sql: String,
        bind: (OpaquePointer) -> Void
    ) throws {
        let statement = try preparedStatement(sql)
        defer { sqlite3_finalize(statement) }
        bind(statement)
        try stepDone(statement)
        guard sqlite3_changes(db) > 0 else {
            throw DatabaseError.missingMeeting(id)
        }
    }

    private func nextSequence(for meetingID: String) throws -> Int64 {
        let statement = try preparedStatement("""
        SELECT COALESCE(MAX(sequence) + 1, 1) FROM transcript_segments WHERE meeting_id = ?;
        """)
        defer { sqlite3_finalize(statement) }
        bindText(meetingID, at: 1, in: statement)
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw DatabaseError.stepFailed(errorMessage)
        }
        return sqlite3_column_int64(statement, 0)
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw DatabaseError.executionFailed(errorMessage)
        }
    }

    private func preparedStatement(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw DatabaseError.prepareFailed(errorMessage)
        }
        return statement
    }

    private func stepDone(_ statement: OpaquePointer) throws {
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(errorMessage)
        }
    }

    private func bindText(_ value: String, at index: Int32, in statement: OpaquePointer) {
        sqlite3_bind_text(statement, index, (value as NSString).utf8String, -1, sqliteTransient)
    }

    private func bindOptionalText(_ value: String?, at index: Int32, in statement: OpaquePointer) {
        if let value {
            bindText(value, at: index, in: statement)
        } else {
            sqlite3_bind_null(statement, index)
        }
    }

    private func bindOptionalDate(_ value: Date?, at index: Int32, in statement: OpaquePointer) {
        if let value {
            sqlite3_bind_double(statement, index, value.timeIntervalSince1970)
        } else {
            sqlite3_bind_null(statement, index)
        }
    }

    private func optionalText(at index: Int32, in statement: OpaquePointer) -> String? {
        guard let bytes = sqlite3_column_text(statement, index) else {
            return nil
        }
        let length = Int(sqlite3_column_bytes(statement, index))
        let data = Data(bytes: bytes, count: length)
        return String(data: data, encoding: .utf8)
    }

    private func requiredText(at index: Int32, in statement: OpaquePointer) throws -> String {
        guard let value = optionalText(at: index, in: statement) else {
            throw DatabaseError.stepFailed("A required text column was NULL.")
        }
        return value
    }

    private func optionalDate(at index: Int32, in statement: OpaquePointer) -> Date? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else {
            return nil
        }
        return Date(timeIntervalSince1970: sqlite3_column_double(statement, index))
    }

    private func meetingRow(from statement: OpaquePointer) throws -> Meeting {
        guard
            let status = MeetingStatus(rawValue: try requiredText(at: 5, in: statement)),
            let summaryStatus = SummaryStatus(rawValue: try requiredText(at: 8, in: statement))
        else {
            throw DatabaseError.stepFailed("A meeting row contained an unknown status.")
        }

        return Meeting(
            id: try requiredText(at: 0, in: statement),
            title: try requiredText(at: 1, in: statement),
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 2)),
            startedAt: optionalDate(at: 3, in: statement),
            endedAt: optionalDate(at: 4, in: statement),
            status: status,
            whisperModel: try requiredText(at: 6, in: statement),
            llmModel: optionalText(at: 7, in: statement),
            summaryStatus: summaryStatus,
            summaryError: optionalText(at: 9, in: statement)
        )
    }

    private func transcriptRow(from statement: OpaquePointer) throws -> TranscriptSegment {
        guard let channel = AudioChannel(rawValue: try requiredText(at: 5, in: statement)) else {
            throw DatabaseError.stepFailed("A transcript row contained an unknown channel.")
        }

        let confidence: Double?
        if sqlite3_column_type(statement, 8) == SQLITE_NULL {
            confidence = nil
        } else {
            confidence = sqlite3_column_double(statement, 8)
        }

        return TranscriptSegment(
            id: try requiredText(at: 0, in: statement),
            meetingID: try requiredText(at: 1, in: statement),
            sequence: sqlite3_column_int64(statement, 2),
            startMS: sqlite3_column_int64(statement, 3),
            endMS: sqlite3_column_int64(statement, 4),
            channel: channel,
            speakerLabel: try requiredText(at: 6, in: statement),
            text: try requiredText(at: 7, in: statement),
            confidence: confidence,
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 9))
        )
    }

    private var errorMessage: String {
        guard let db, let message = sqlite3_errmsg(db) else {
            return "Unknown SQLite error."
        }
        return String(cString: message)
    }
}

public enum MeetingTitleFormatter {
    public static func string(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return "Meeting \(formatter.string(from: date))"
    }
}
