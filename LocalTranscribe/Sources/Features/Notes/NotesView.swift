import AppKit
import SwiftUI
import MeetingCore

struct NotesView: View {
    @EnvironmentObject private var appState: AppState
    let meeting: Meeting
    @State private var loadedSummary: Summary?
    @State private var exportErrorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("AI Summary")
                    .font(.title2.bold())
                Spacer()
                if appState.summarizingMeetingIDs.contains(meeting.id) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Summarizing")
                        .foregroundStyle(.secondary)
                }
                Button("Summarize Now") {
                    appState.summarizeMeeting(meetingID: meeting.id)
                }
                .disabled(appState.isRecording || appState.summarizingMeetingIDs.contains(meeting.id))
                Button("Copy Markdown") {
                    copyMarkdown()
                }
                Button("Export .md") {
                    exportMarkdown()
                }
            }

            if appState.isRecording, meeting.id == appState.currentMeetingID {
                Label("Summarization starts after recording stops.", systemImage: "thermometer.medium")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let error = appState.summaryErrorMessages[meeting.id] ?? meeting.summaryError {
                VStack(alignment: .leading, spacing: 6) {
                    Label("The last summarization attempt failed.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("The transcript is still saved. Start the local model server and use Summarize Now to retry.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding()
                .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            if let summary = visibleSummary {
                ScrollView {
                    MarkdownNotesText(markdown: summary.markdown)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, 12)
                }
            } else {
                ContentUnavailableView(
                    "No Summary",
                    systemImage: "sparkles.rectangle.stack",
                    description: Text("Run a local model server and use Summarize Now after the meeting ends.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: meeting.id) {
            loadedSummary = await appState.summary(meetingID: meeting.id)
        }
        .alert("Export Failed", isPresented: exportErrorIsPresented) {
            Button("OK") {
                exportErrorMessage = nil
            }
        } message: {
            Text(exportErrorMessage ?? "")
        }
    }

    private var visibleSummary: Summary? {
        appState.summariesByMeetingID[meeting.id] ?? loadedSummary
    }

    private func copyMarkdown() {
        Task {
            let markdown = await appState.markdown(for: meeting)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(markdown, forType: .string)
        }
    }

    private func exportMarkdown() {
        Task {
            let markdown = await appState.markdown(for: meeting)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = MarkdownExporter.fileName(for: meeting)
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else {
                return
            }
            do {
                try markdown.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                exportErrorMessage = error.localizedDescription
            }
        }
    }

    private var exportErrorIsPresented: Binding<Bool> {
        Binding(
            get: { exportErrorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    exportErrorMessage = nil
                }
            }
        )
    }
}

/// Renders the summary's block-level Markdown (headings, bullets, checkboxes).
/// `Text(AttributedString(markdown:))` only handles inline styling and merges
/// blocks into one paragraph, so each line is laid out here instead.
struct MarkdownNotesText: View {
    let markdown: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(markdown.components(separatedBy: .newlines).enumerated()), id: \.offset) { _, rawLine in
                line(rawLine.trimmingCharacters(in: .whitespaces))
            }
        }
    }

    @ViewBuilder
    private func line(_ line: String) -> some View {
        if line.isEmpty {
            Spacer().frame(height: 4)
        } else if let heading = strip(line, prefixes: ["### "]) {
            inline(heading).font(.headline)
        } else if let heading = strip(line, prefixes: ["## ", "# "]) {
            inline(heading).font(.title3.bold()).padding(.top, 6)
        } else if let item = strip(line, prefixes: ["- [x] ", "- [X] ", "* [x] ", "* [X] "]) {
            row(symbol: "checkmark.square", text: item)
        } else if let item = strip(line, prefixes: ["- [ ] ", "* [ ] "]) {
            row(symbol: "square", text: item)
        } else if let item = strip(line, prefixes: ["- ", "* ", "• "]) {
            row(symbol: "circle.fill", text: item, symbolScale: 0.35)
        } else {
            inline(line)
        }
    }

    private func row(symbol: String, text: String, symbolScale: CGFloat = 1) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .scaleEffect(symbolScale)
                .foregroundStyle(.secondary)
                .frame(width: 14)
            inline(text)
        }
    }

    private func inline(_ text: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let attributed = try? AttributedString(markdown: text, options: options) {
            return Text(attributed)
        }
        return Text(text)
    }

    private func strip(_ line: String, prefixes: [String]) -> String? {
        for prefix in prefixes where line.hasPrefix(prefix) {
            return String(line.dropFirst(prefix.count))
        }
        return nil
    }
}
