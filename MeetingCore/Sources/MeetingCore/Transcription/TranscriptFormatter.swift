import Foundation

public enum TranscriptFormatter {
    public static func timestamp(milliseconds: Int64) -> String {
        let totalSeconds = max(0, milliseconds / 1_000)
        let hours = totalSeconds / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    public static func line(for segment: TranscriptSegment) -> String {
        "[\(timestamp(milliseconds: segment.startMS))] [\(segment.speakerLabel)]: \(segment.text)"
    }

    public static func mergedTranscript(segments: [TranscriptSegment]) -> String {
        segments
            .sorted { left, right in
                if left.startMS == right.startMS {
                    return left.sequence < right.sequence
                }
                return left.startMS < right.startMS
            }
            .map(line(for:))
            .joined(separator: "\n")
    }
}
