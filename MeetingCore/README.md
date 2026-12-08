# Local Transcribe

**Local Transcribe records meetings, transcribes speech on-device, and creates notes through a local model server. Audio and transcripts do not leave the Mac.**

## 1. Privacy model

The live transcription path is local. It uses ScreenCaptureKit, AVAudioEngine, WhisperKit, Core ML, SQLite, and the Apple Neural Engine when available.

The summarization path is local. It sends only the saved transcript to a loopback OpenAI-compatible endpoint. Remote endpoint addresses are rejected in code.

Whisper model files can require one explicit download from the Argmax Hugging Face repository. The download sends no audio and no transcripts. After the download, transcription uses the local cache.

## 2. Main capabilities

- Record microphone input and system audio without a virtual audio driver.
- Show separate microphone and system audio level meters.
- Detect speech with an energy-based voice activity detector.
- Transcribe 5–10 second speech segments with WhisperKit.
- Store every completed transcript segment immediately in SQLite.
- Merge the two channels by timestamp in the transcript view.
- Create structured Markdown notes after the meeting ends.
- Copy Markdown or export a `.md` file.

## 3. Requirements

- macOS 14.0 or later.
- Xcode 16.0 or later.
- Apple Silicon Mac.
- Ollama or another OpenAI-compatible local server for summaries.

## 4. Project layout

```text
LocalTranscribe/             SwiftUI macOS app
MeetingCore/                 Testable audio, database, transcription, and summarization code
Tools/CaptureSmoke/          Command-line audio-capture verification harness
LocalTranscribe.xcodeproj/   Xcode app project
Package.swift                SwiftPM entry point for the verification harness
```

## 5. Build and test

1. Open `LocalTranscribe.xcodeproj` in Xcode.
2. Run the `LocalTranscribe` scheme.
3. Run core tests with these commands:

```bash
cd MeetingCore
swift test
```

4. Build the command-line verification harness with this command:

```bash
swift build
```

5. Run the capture harness when you approve microphone and screen-audio access:

```bash
swift run CaptureSmoke --duration 5
```

The harness prints buffer counts for both audio paths. Do not run it during a confidential meeting.

## 6. First-run setup

1. Start the app.
2. Grant Microphone access.
3. Grant Screen Recording access. Restart the app if macOS requires a restart.
4. Open Settings.
5. Select a Whisper model.
6. Select **Download Model** if the model is not installed.
7. Start Ollama or your local model server.
8. Set the local endpoint and model name in Settings.

The default endpoint is `http://localhost:11434/v1/chat/completions`. The default model name is `llama3.1:8b`.

## 7. Ollama setup

Install and start Ollama with these commands:

```bash
brew install ollama
ollama pull llama3.1:8b
ollama serve
```

If the server is offline, summarization fails without data loss. The transcript stays in SQLite. Use **Summarize Now** after the server starts.

## 8. Meeting workflow

1. Select **Start**.
2. Confirm that both level meters move.
3. Use **Pause** when recording must stop temporarily.
4. Use **Stop** when the meeting ends.
5. Wait for final speech segments to transcribe.
6. Wait for automatic summarization or select **Summarize Now**.
7. Use **Copy Markdown** or **Export .md**.

The Notes view has these sections:

- `## Executive Summary`
- `## Key Decisions`
- `## Action Items`
- `## Follow-up Questions`

## 9. Thermal policy

The live path runs only capture, voice activity detection, and Whisper transcription. LLM summarization does not run during active recording. This rule reduces heat and memory pressure on fanless hardware.

The app also blocks a new recording while a local summary is running. This rule prevents LLM inference from overlapping with a meeting.

## 10. Data locations

The app stores its database and model cache under Application Support:

```text
~/Library/Application Support/LocalTranscribe/
```

The SQLite database uses write-ahead logging. Transcript segments are inserted after each completed Whisper result. A crash can lose only speech that has not completed transcription.

## 11. SQLite schema

The database has four tables:

- `meetings` stores meeting metadata and status.
- `transcript_segments` stores timestamped speech text and channel labels.
- `summaries` stores generated Markdown notes.
- `app_settings` stores user settings.

The transcript table has an index on `(meeting_id, start_ms)`. The microphone channel is labeled `Me`. The system-audio channel is labeled `Remote`.

## 12. Long-meeting behavior

The summarizer splits transcripts that exceed the configured input limit. It summarizes each chunk first. It then combines the partial notes into one final result. The default limit is 6,000 estimated tokens.

## 13. Known limits

- Speaker labels identify channels, not individual remote speakers.
- The voice activity detector is energy-based. It is not a neural VAD.
- Whisper model quality depends on the selected model.
- LLM note quality depends on the selected local model.
- Screen Recording permission can require an app restart on macOS.
