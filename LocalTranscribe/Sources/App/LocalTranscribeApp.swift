import SwiftUI

@main
struct LocalTranscribeApp: App {
    @StateObject private var appState = AppState.makeDefault()
    @StateObject private var permissionManager = PermissionManager()

    var body: some Scene {
        WindowGroup(id: "main") {
            MainWindowView()
                .environmentObject(appState)
                .environmentObject(permissionManager)
                .frame(minWidth: 880, minHeight: 560)
        }
        .windowResizability(.contentSize)

        MenuBarExtra("Local Transcribe", systemImage: appState.isRecording ? "record.circle.fill" : "waveform") {
            MenuBarControlView()
                .environmentObject(appState)
                .environmentObject(permissionManager)
        }

        Settings {
            SettingsView()
                .environmentObject(appState)
        }
    }
}
