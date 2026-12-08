import AVFoundation
import Foundation

public final class PCMResampler: @unchecked Sendable {
    public static let outputSampleRate: Double = 16_000

    private let inputSampleRate: Double
    private let inputFormat: AVAudioFormat
    private let outputFormat: AVAudioFormat
    private let converter: AVAudioConverter?

    public init(inputSampleRate: Double) throws {
        guard inputSampleRate > 0,
              let inputFormat = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32,
                  sampleRate: inputSampleRate,
                  channels: 1,
                  interleaved: false
              ),
              let outputFormat = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32,
                  sampleRate: Self.outputSampleRate,
                  channels: 1,
                  interleaved: false
              )
        else {
            throw AudioCaptureError.invalidInputFormat
        }

        self.inputSampleRate = inputSampleRate
        self.inputFormat = inputFormat
        self.outputFormat = outputFormat
        converter = AVAudioConverter(from: inputFormat, to: outputFormat)
        if inputSampleRate != Self.outputSampleRate, converter == nil {
            throw AudioCaptureError.converterUnavailable
        }
    }

    public func resample(_ samples: [Float]) throws -> [Float] {
        guard !samples.isEmpty else {
            return []
        }
        if inputSampleRate == Self.outputSampleRate {
            return samples
        }
        guard let converter else {
            throw AudioCaptureError.converterUnavailable
        }

        guard let inputBuffer = AVAudioPCMBuffer(
            pcmFormat: inputFormat,
            frameCapacity: AVAudioFrameCount(samples.count)
        ) else {
            throw AudioCaptureError.invalidInputFormat
        }
        inputBuffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let baseAddress = source.baseAddress {
                inputBuffer.floatChannelData?[0].update(from: baseAddress, count: samples.count)
            }
        }

        let ratio = Self.outputSampleRate / inputSampleRate
        let outputCapacity = max(
            AVAudioFrameCount(ceil(Double(samples.count) * ratio) + 64),
            64
        )
        guard let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: outputFormat,
            frameCapacity: outputCapacity
        ) else {
            throw AudioCaptureError.conversionFailed("Could not allocate the output buffer.")
        }
        outputBuffer.frameLength = 0

        var inputConsumed = false
        var conversionError: NSError?
        let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            if inputConsumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            inputConsumed = true
            outStatus.pointee = .haveData
            return inputBuffer
        }

        if let conversionError {
            throw AudioCaptureError.conversionFailed(conversionError.localizedDescription)
        }
        guard status != .error else {
            throw AudioCaptureError.conversionFailed("AVAudioConverter returned an error.")
        }

        let outputFrameCount = Int(outputBuffer.frameLength)
        guard outputFrameCount > 0, let channelData = outputBuffer.floatChannelData else {
            return []
        }
        return Array(UnsafeBufferPointer(start: channelData[0], count: outputFrameCount))
    }
}
