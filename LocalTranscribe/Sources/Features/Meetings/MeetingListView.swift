import SwiftUI

struct MeetingListView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        PermissionNoticeView()
        List(selection: $appState.selectedMeetingID) {
            ForEach(appState.meetings) { meeting in
                VStack(alignment: .leading, spacing: 4) {
                    Text(meeting.title)
                        .font(.headline)
                    Text("\(meeting.status.rawValue.capitalized) · \(meeting.summaryStatus.rawValue.capitalized)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .tag(meeting.id)
            }
        }
        .navigationTitle("Meetings")
        .safeAreaInset(edge: .bottom) {
            RecordingControlView()
                .padding()
                .background(.bar)
        }
    }
}
