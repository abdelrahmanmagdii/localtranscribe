import XCTest
@testable import MeetingCore

final class AudioProcessingTests: XCTestCase {
    func testResamplerConvertsOneSecondWithinTolerance() throws {
        let resampler = try PCMResampler(inputSampleRate: 48_000)
        var outputCount = 0
        var inputCount = 0
        let chunkSize = 1_024

        while inputCount < 48_000 {
            let count = min(chunkSize, 48_000 - inputCount)
            let input = (0..<count).map { index -> Float in
                sin(Float(inputCount + index) / 48_000 * .pi * 2 * 10) * 0.2
            }
            outputCount += try resampler.resample(input).count
            inputCount += count
        }

        XCTAssertEqual(outputCount, 16_000, accuracy: 100)
    }

    func testSpeechSegmenterIgnoresSilence() {
        let segmenter = SpeechSegmenter(channel: .mic)
        var emitted: [SpeechSegment] = []
        let silence = [Float](repeating: 0, count: 480)
        for _ in 0..<100 {
            emitted.append(contentsOf: segmenter.append(silence))
        }
        emitted.append(contentsOf: segmenter.finish())
        XCTAssertTrue(emitted.isEmpty)
    }

    func testSpeechSegmenterEmitsSpeechAfterTrailingSilence() {
        let segmenter = SpeechSegmenter(channel: .system)
        var emitted: [SpeechSegment] = []
        let speechFrame = sineFrame(count: 480)
        let silenceFrame = [Float](repeating: 0, count: 480)

        for _ in 0..<34 {
            emitted.append(contentsOf: segmenter.append(speechFrame))
        }
        for _ in 0..<34 {
            emitted.append(contentsOf: segmenter.append(silenceFrame))
        }

        XCTAssertEqual(emitted.count, 1)
        XCTAssertEqual(emitted[0].channel, .system)
        XCTAssertGreaterThan(emitted[0].durationMS, 850)
        XCTAssertLessThan(emitted[0].durationMS, 1_200)
    }

    func testSpeechSegmenterFinishEmitsTrailingPartialSpeechOnce() {
        let segmenter = SpeechSegmenter(channel: .mic)
        var emitted: [SpeechSegment] = []
        let speechFrame = sineFrame(count: 480)

        for _ in 0..<20 {
            emitted.append(contentsOf: segmenter.append(speechFrame))
        }
        emitted.append(contentsOf: segmenter.append(Array(speechFrame.prefix(240))))
        XCTAssertTrue(emitted.isEmpty)

        let finished = segmenter.finish()
        XCTAssertEqual(finished.count, 1)
        XCTAssertGreaterThan(finished[0].durationMS, 500)
        XCTAssertTrue(segmenter.finish().isEmpty)
    }

    func testSpeechSegmenterSplitsLongSpeech() {
        let segmenter = SpeechSegmenter(channel: .mic)
        var emitted: [SpeechSegment] = []
        let speechFrame = sineFrame(count: 480)
        for _ in 0..<334 {
            emitted.append(contentsOf: segmenter.append(speechFrame))
        }
        emitted.append(contentsOf: segmenter.finish())

        XCTAssertEqual(emitted.count, 2)
        XCTAssertGreaterThanOrEqual(emitted[0].durationMS, 7_900)
        XCTAssertLessThanOrEqual(emitted[0].durationMS, 8_200)
    }

    func testPCMLevel() {
        let level = PCMBufferUtilities.level(of: [0, 0.5, -0.5, 0])
        XCTAssertEqual(level.peak, 0.5)
        XCTAssertEqual(level.rms, 0.3535534, accuracy: 0.0001)
    }

    private func sineFrame(count: Int) -> [Float] {
        (0..<count).map { index in
            sin(Float(index) / Float(count) * .pi * 2 * 6) * 0.2
        }
    }
}
