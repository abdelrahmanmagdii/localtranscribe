import Foundation

public enum DatabaseSchema {
    public static let version = 1

    public static let statements = """
PRAGMA foreign_keys = ON;
PRAGMA journal_mode = WAL;
PRAGMA synchronous = FULL;

CREATE TABLE IF NOT EXISTS meetings (
    id TEXT PRIMARY KEY,
    title TEXT NOT NULL,
    created_at REAL NOT NULL,
    started_at REAL,
    ended_at REAL,
    status TEXT NOT NULL CHECK (
        status IN ('idle', 'recording', 'paused', 'stopped', 'failed')
    ),
    whisper_model TEXT NOT NULL,
    llm_model TEXT,
    summary_status TEXT NOT NULL DEFAULT 'pending' CHECK (
        summary_status IN ('pending', 'running', 'completed', 'failed')
    ),
    summary_error TEXT
);

CREATE TABLE IF NOT EXISTS transcript_segments (
    id TEXT PRIMARY KEY,
    meeting_id TEXT NOT NULL REFERENCES meetings(id) ON DELETE CASCADE,
    sequence INTEGER NOT NULL,
    start_ms INTEGER NOT NULL,
    end_ms INTEGER NOT NULL,
    channel TEXT NOT NULL CHECK (channel IN ('mic', 'system')),
    speaker_label TEXT NOT NULL CHECK (speaker_label IN ('Me', 'Remote')),
    text TEXT NOT NULL,
    confidence REAL,
    created_at REAL NOT NULL,
    UNIQUE (meeting_id, sequence)
);

CREATE INDEX IF NOT EXISTS idx_segments_meeting_time
ON transcript_segments (meeting_id, start_ms);

CREATE TABLE IF NOT EXISTS summaries (
    id TEXT PRIMARY KEY,
    meeting_id TEXT NOT NULL REFERENCES meetings(id) ON DELETE CASCADE,
    model TEXT NOT NULL,
    prompt_version TEXT NOT NULL,
    markdown TEXT NOT NULL,
    created_at REAL NOT NULL
);

CREATE TABLE IF NOT EXISTS app_settings (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL,
    updated_at REAL NOT NULL
);

PRAGMA user_version = 1;
"""
}
