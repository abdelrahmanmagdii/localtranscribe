import AVFoundation
import Foundation

final class MicrophoneCapture: @unchecked Sendable {
    typealias SampleHandler = @Sendable ([Float], Double) -> Void
    typealias ErrorHandler = @Sendable (String) -> Void

    private var engine: AVAudioEngine?
    private let onSamples: SampleHandler
    private let onError: ErrorHandler

    init(onSamples: @escaping SampleHandler, onError: @escaping ErrorHandler) {
        self.onSamples = onSamples
        self.onError = onError
    }

    func start() throws {
        guard engine == nil else {
            return
        }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw AudioCaptureError.invalidInputFormat
        }

        let sampleHandler = onSamples
        let errorHandler = onError
        inputNode.installTap(onBus: 0, bufferSize: 1_024, format: inputFormat) { buffer, _ in
            guard let samples = PCMBufferUtilities.monoSamples(from: buffer) else {
                errorHandler("The microphone buffer format is not supported.")
                return
            }
            sampleHandler(samples, inputFormat.sampleRate)
        }

        try engine.start()
        self.engine = engine
    }

    func stop() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }
}
