import Foundation
import MeetingCore

actor CaptureEventCounter {
    private(set) var microphoneLevelCount = 0
    private(set) var systemLevelCount = 0
    private(set) var microphonePeak: Float = 0
    private(set) var systemPeak: Float = 0
    private(set) var speechSegmentCount = 0
    private(set) var errorMessages: [String] = []

    func record(_ event: AudioCaptureEvent) {
        switch event {
        case .level(let channel, let level):
            if channel == .mic {
                microphoneLevelCount += 1
                microphonePeak = max(microphonePeak, level.peak)
            } else {
                systemLevelCount += 1
                systemPeak = max(systemPeak, level.peak)
            }
        case .speechSegment:
            speechSegmentCount += 1
        case .captureError(_, let message):
            errorMessages.append(message)
        }
    }
}

var duration = 5
let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--duration"),
   arguments.indices.contains(index + 1),
   let parsed = Int(arguments[index + 1]), parsed > 0 {
    duration = parsed
}

let manager = AudioCaptureManager()
let counter = CaptureEventCounter()
let consumer = Task {
    for await event in manager.events {
        await counter.record(event)
    }
}

do {
    print("Starting capture for \(duration) seconds. Grant microphone and screen-recording access if asked.")
    try await manager.start()
    try await Task.sleep(nanoseconds: UInt64(duration) * 1_000_000_000)
    await manager.stop()
    try await Task.sleep(nanoseconds: 200_000_000)
    consumer.cancel()

    let microphoneLevels = await counter.microphoneLevelCount
    let systemLevels = await counter.systemLevelCount
    let microphonePeak = await counter.microphonePeak
    let systemPeak = await counter.systemPeak
    let segments = await counter.speechSegmentCount
    let errors = await counter.errorMessages

    print("microphone_level_buffers=\(microphoneLevels)")
    print("system_level_buffers=\(systemLevels)")
    print("microphone_peak=\(microphonePeak)")
    print("system_peak=\(systemPeak)")
    print("speech_segments=\(segments)")
    if !errors.isEmpty {
        print("errors=\(errors.joined(separator: " | "))")
    }

    if microphoneLevels == 0 || systemLevels == 0 {
        print("CaptureSmoke failed: one or both audio streams produced no buffers.")
        exit(2)
    }
    print("CaptureSmoke passed: both audio streams produced buffers.")
} catch {
    consumer.cancel()
    print("CaptureSmoke failed: \(error.localizedDescription)")
    exit(1)
}
