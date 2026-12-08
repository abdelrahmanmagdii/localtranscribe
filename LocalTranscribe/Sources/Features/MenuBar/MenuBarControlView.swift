import SwiftUI
import AppKit

struct MenuBarControlView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var permissions: PermissionManager
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Start Recording") {
            appState.startRecording(permissions: permissions)
        }
        .disabled(appState.isRecording || appState.isStarting || appState.isStopping)
        Button(appState.isPaused ? "Resume Recording" : "Pause Recording") {
            appState.pauseOrResumeRecording()
        }
        .disabled(!appState.isRecording)
        Button("Stop Recording") {
            appState.stopRecording()
        }
        .disabled(!appState.isRecording)

        Divider()

        Button("Open Local Transcribe") {
            openWindow(id: "main")
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
        Button("Quit Local Transcribe") {
            NSApplication.shared.terminate(nil)
        }
    }
}
