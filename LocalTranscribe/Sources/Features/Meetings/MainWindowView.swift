import SwiftUI

struct MainWindowView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var permissionManager: PermissionManager

    var body: some View {
        NavigationSplitView {
            MeetingListView()
        } detail: {
            if let meeting = appState.selectedMeeting {
                MeetingDetailView(meeting: meeting)
            } else {
                ContentUnavailableView(
                    "No Meetings",
                    systemImage: "waveform",
                    description: Text("Start a recording to create the first meeting.")
                )
            }
        }
        .task {
            await appState.loadSettings()
            await appState.refreshMeetings()
            await permissionManager.requestRequiredPermissionsIfNeeded()
        }
        .alert("Local Transcribe", isPresented: errorIsPresented) {
            Button("OK") {
                appState.lastErrorMessage = nil
            }
        } message: {
            Text(appState.lastErrorMessage ?? "")
        }
    }

    private var errorIsPresented: Binding<Bool> {
        Binding(
            get: { appState.lastErrorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    appState.lastErrorMessage = nil
                }
            }
        )
    }
}
