import SwiftUI
import MeetingCore

struct TranscriptView: View {
    @EnvironmentObject private var appState: AppState
    let meeting: Meeting
    @State private var storedSegments: [TranscriptSegment] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Full Transcript")
                    .font(.title2.bold())
                Spacer()
                if meeting.id == appState.currentMeetingID {
                    if appState.isRecording {
                        Label(appState.isPaused ? "Paused" : "Recording", systemImage: appState.isPaused ? "pause.circle" : "record.circle")
                            .foregroundStyle(appState.isPaused ? .orange : .red)
                    }
                    if appState.isStopping {
                        Label("Finishing transcription", systemImage: "ellipsis.circle")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let warning = appState.transcriptionWarningMessage, meeting.id == appState.currentMeetingID {
                Text(warning)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if visibleSegments.isEmpty {
                ContentUnavailableView(
                    "No Transcript",
                    systemImage: "text.alignleft",
                    description: Text("Speech segments appear here after Whisper transcribes them.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(visibleSegments) { segment in
                                TranscriptRow(segment: segment)
                                    .id(segment.id)
                            }
                            Color.clear
                                .frame(height: 1)
                                .id("transcript-bottom")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onChange(of: visibleSegments.count) {
                        withAnimation {
                            proxy.scrollTo("transcript-bottom", anchor: .bottom)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: "\(meeting.id)-\(meeting.id == appState.currentMeetingID)") {
            if meeting.id != appState.currentMeetingID {
                storedSegments = await appState.transcript(meetingID: meeting.id)
            }
        }
    }

    private var visibleSegments: [TranscriptSegment] {
        if meeting.id == appState.currentMeetingID {
            return appState.transcriptSegments
        }
        return storedSegments
    }
}

struct TranscriptRow: View {
    let segment: TranscriptSegment

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(TranscriptFormatter.timestamp(milliseconds: segment.startMS))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
            Text("[\(segment.speakerLabel)]")
                .font(.caption.bold())
                .foregroundStyle(segment.channel == .mic ? Color.blue : Color.purple)
                .frame(width: 62, alignment: .leading)
            Text(segment.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
