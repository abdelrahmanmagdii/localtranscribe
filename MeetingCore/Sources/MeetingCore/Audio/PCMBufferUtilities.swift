import AVFoundation
import CoreMedia
import Foundation

public enum PCMBufferUtilities {
    public static func pcmBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard CMSampleBufferDataIsReady(sampleBuffer),
              let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer)
        else {
            return nil
        }

        let format = AVAudioFormat(cmAudioFormatDescription: formatDescription)
        let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frameCount > 0,
              let pcmBuffer = AVAudioPCMBuffer(
                  pcmFormat: format,
                  frameCapacity: AVAudioFrameCount(frameCount)
              )
        else {
            return nil
        }

        pcmBuffer.frameLength = AVAudioFrameCount(frameCount)
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(frameCount),
            into: pcmBuffer.mutableAudioBufferList
        )
        guard status == noErr else {
            return nil
        }
        return pcmBuffer
    }

    public static func monoSamples(from pcmBuffer: AVAudioPCMBuffer) -> [Float]? {
        let frameCount = Int(pcmBuffer.frameLength)
        let channelCount = max(Int(pcmBuffer.format.channelCount), 1)
        guard frameCount > 0 else {
            return []
        }

        switch pcmBuffer.format.commonFormat {
        case .pcmFormatFloat32:
            guard let channelData = pcmBuffer.floatChannelData else {
                return nil
            }
            if pcmBuffer.format.isInterleaved {
                let samples = channelData[0]
                return monoSamples(frameCount: frameCount, channelCount: channelCount) { channel, frame in
                    samples[frame * channelCount + channel]
                }
            }
            return monoSamples(frameCount: frameCount, channelCount: channelCount) { channel, frame in
                channelData[channel][frame]
            }

        case .pcmFormatInt16:
            guard let channelData = pcmBuffer.int16ChannelData else {
                return nil
            }
            if pcmBuffer.format.isInterleaved {
                let samples = channelData[0]
                return monoSamples(frameCount: frameCount, channelCount: channelCount) { channel, frame in
                    Float(samples[frame * channelCount + channel]) / 32768.0
                }
            }
            return monoSamples(frameCount: frameCount, channelCount: channelCount) { channel, frame in
                Float(channelData[channel][frame]) / 32768.0
            }

        case .pcmFormatInt32:
            guard let channelData = pcmBuffer.int32ChannelData else {
                return nil
            }
            if pcmBuffer.format.isInterleaved {
                let samples = channelData[0]
                return monoSamples(frameCount: frameCount, channelCount: channelCount) { channel, frame in
                    Float(samples[frame * channelCount + channel]) / 2147483648.0
                }
            }
            return monoSamples(frameCount: frameCount, channelCount: channelCount) { channel, frame in
                Float(channelData[channel][frame]) / 2147483648.0
            }

        default:
            return nil
        }
    }

    public static func level(of samples: [Float]) -> AudioLevel {
        guard !samples.isEmpty else {
            return AudioLevel(rms: 0, peak: 0)
        }

        var sumSquares: Float = 0
        var peak: Float = 0
        for sample in samples {
            let magnitude = abs(sample)
            sumSquares += sample * sample
            peak = max(peak, magnitude)
        }
        return AudioLevel(rms: sqrt(sumSquares / Float(samples.count)), peak: peak)
    }

    private static func monoSamples(
        frameCount: Int,
        channelCount: Int,
        readSample: (Int, Int) -> Float
    ) -> [Float] {
        var result: [Float] = []
        result.reserveCapacity(frameCount)
        for frame in 0..<frameCount {
            var sum: Float = 0
            for channel in 0..<channelCount {
                sum += readSample(channel, frame)
            }
            result.append(sum / Float(channelCount))
        }
        return result
    }
}
