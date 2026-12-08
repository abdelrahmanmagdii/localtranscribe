import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit

final class SystemAudioCapture: @unchecked Sendable {
    typealias SampleHandler = @Sendable ([Float], Double) -> Void
    typealias ErrorHandler = @Sendable (String) -> Void

    private var stream: SCStream?
    private var streamOutput: SystemAudioStreamOutput?
    private let onSamples: SampleHandler
    private let onError: ErrorHandler

    init(onSamples: @escaping SampleHandler, onError: @escaping ErrorHandler) {
        self.onSamples = onSamples
        self.onError = onError
    }

    func start() async throws {
        guard stream == nil else {
            return
        }

        let content = try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: false
        )
        guard let display = content.displays.first else {
            throw AudioCaptureError.noDisplayAvailable
        }

        let filter = SCContentFilter(
            display: display,
            excludingApplications: [],
            exceptingWindows: []
        )
        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = true
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = 48_000
        configuration.channelCount = 2
        configuration.width = 2
        configuration.height = 2
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        configuration.showsCursor = false
        configuration.scalesToFit = true

        let output = SystemAudioStreamOutput(onSamples: onSamples, onError: onError)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: output)
        try stream.addStreamOutput(
            output,
            type: .screen,
            sampleHandlerQueue: DispatchQueue(label: "localtranscribe.system-video", qos: .utility)
        )
        try stream.addStreamOutput(
            output,
            type: .audio,
            sampleHandlerQueue: DispatchQueue(label: "localtranscribe.system-audio", qos: .userInitiated)
        )

        self.stream = stream
        self.streamOutput = output
        try await stream.startCapture()
    }

    func stop() async throws {
        guard let stream else {
            return
        }
        self.stream = nil
        self.streamOutput = nil
        try await stream.stopCapture()
    }
}

private final class SystemAudioStreamOutput: NSObject, SCStreamOutput, SCStreamDelegate {
    private let onSamples: SystemAudioCapture.SampleHandler
    private let onError: SystemAudioCapture.ErrorHandler
    private var didReportFormatError = false

    init(
        onSamples: @escaping SystemAudioCapture.SampleHandler,
        onError: @escaping SystemAudioCapture.ErrorHandler
    ) {
        self.onSamples = onSamples
        self.onError = onError
    }

    func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .audio else {
            return
        }
        guard let pcmBuffer = PCMBufferUtilities.pcmBuffer(from: sampleBuffer),
              let samples = PCMBufferUtilities.monoSamples(from: pcmBuffer)
        else {
            if !didReportFormatError {
                didReportFormatError = true
                onError("The system audio buffer format is not supported.")
            }
            return
        }
        onSamples(samples, pcmBuffer.format.sampleRate)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError(error.localizedDescription)
    }
}
