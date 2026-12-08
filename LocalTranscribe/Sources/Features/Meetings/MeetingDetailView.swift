import SwiftUI
import MeetingCore

struct MeetingDetailView: View {
    let meeting: Meeting

    var body: some View {
        TabView {
            NotesView(meeting: meeting)
                .tabItem {
                    Label("Notes", systemImage: "sparkles.rectangle.stack")
                }
            TranscriptView(meeting: meeting)
                .tabItem {
                    Label("Full Transcript", systemImage: "text.alignleft")
                }
        }
        .padding()
    }
}
