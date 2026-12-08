import Foundation

public enum MarkdownExporter {
    public static func markdown(
        meeting: Meeting,
        segments: [TranscriptSegment],
        summary: Summary?
    ) -> String {
        var lines: [String] = []
        lines.append("# \(meeting.title)")
        lines.append("")
        lines.append("- Date: \(dateString(meeting.startedAt ?? meeting.createdAt))")
        lines.append("- Status: \(meeting.status.rawValue)")
        if let endedAt = meeting.endedAt {
            lines.append("- Ended: \(dateString(endedAt))")
        }
        lines.append("")
        if let summary {
            lines.append(summary.markdown.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            lines.append("## Executive Summary")
            lines.append("")
            lines.append("No AI summary has been generated.")
        }
        lines.append("")
        lines.append("## Full Transcript")
        lines.append("")
        let transcript = TranscriptFormatter.mergedTranscript(segments: segments)
        lines.append(transcript.isEmpty ? "No transcript segments are stored." : transcript)
        lines.append("")
        return lines.joined(separator: "\n")
    }

    public static func fileName(for meeting: Meeting) -> String {
        let base = meeting.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
        return "\(base).md"
    }

    private static func dateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
