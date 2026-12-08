import SwiftUI

struct RecordingControlView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var permissions: PermissionManager

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button(appState.isStarting ? "Starting" : "Start") {
                    appState.startRecording(permissions: permissions)
                }
                .buttonStyle(.borderedProminent)
                .disabled(appState.isRecording || appState.isStarting || appState.isStopping)

                Button(appState.isPaused ? "Resume" : "Pause") {
                    appState.pauseOrResumeRecording()
                }
                .disabled(!appState.isRecording)

                Button(appState.isStopping ? "Stopping" : "Stop") {
                    appState.stopRecording()
                }
                .disabled(!appState.isRecording || appState.isStopping)
            }

            LevelMeter(label: "Mic", value: appState.microphoneLevel)
            LevelMeter(label: "System", value: appState.systemAudioLevel)
        }
    }
}

struct LevelMeter: View {
    let label: String
    let value: Float

    var body: some View {
        HStack {
            Text(label)
                .font(.caption)
                .frame(width: 48, alignment: .leading)
            ProgressView(value: Double(min(max(value, 0), 1)))
                .progressViewStyle(.linear)
        }
    }
}
