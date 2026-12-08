# Local Transcribe

**Local Transcribe records meeting audio, transcribes it on-device, and summarizes it through a local model server.**

## 1. Privacy model

Audio and transcripts do not leave the Mac. Whisper transcription runs on Core ML. Summarization uses a loopback OpenAI-compatible endpoint. The default endpoint is Ollama at `http://localhost:11434/v1/chat/completions`.

Whisper model files can be downloaded once from the Argmax Hugging Face repository. Use the in-app download control when you approve that download. After the files exist in the local cache, transcription uses the local files.

## 2. Requirements

- macOS 14.0 or later.
- Xcode 16.0 or later.
- Apple Silicon Mac.
- Ollama or an OpenAI-compatible local server for summaries.

## 3. Project layout

```text
LocalTranscribe/             SwiftUI macOS app
MeetingCore/                 Testable audio, transcript, database, and summarization code
Tools/CaptureSmoke/          Command-line capture verification harness
LocalTranscribe.xcodeproj/   Xcode app project
Package.swift                SwiftPM entry point for the verification harness
```

## 4. Build

Open `LocalTranscribe.xcodeproj` in Xcode and run the `LocalTranscribe` scheme.

You can also build the command-line harness:

```bash
swift build
```

Run core tests:

```bash
cd MeetingCore
swift test
```

## 5. Permissions

The app needs Microphone access. It also needs Screen Recording access for system audio. macOS can require an app restart after Screen Recording access is granted.

No virtual audio driver is required. System audio uses `ScreenCaptureKit` directly.

## 6. Local summarization

Install Ollama and a local model. For example:

```bash
brew install ollama
ollama pull llama3.1:8b
ollama serve
```

Set the endpoint and model in the app settings. If the server is offline, the transcript stays saved. You can run summarization again later.

## 7. Thermal policy

The live path runs only capture, VAD, and Whisper transcription. LLM summarization starts after recording stops or after an explicit user action. This policy reduces thermal pressure during video calls on fanless hardware.
