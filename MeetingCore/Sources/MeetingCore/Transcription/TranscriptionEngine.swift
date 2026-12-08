import Foundation
import WhisperKit

public struct TranscriptionConfiguration: Sendable {
    public var modelVariant: WhisperModelVariant
    public var modelCacheURL: URL
    public var language: String?
    public var concurrentWorkerCount: Int

    public init(
        modelVariant: WhisperModelVariant,
        modelCacheURL: URL,
        language: String? = nil,
        concurrentWorkerCount: Int = 1
    ) {
        self.modelVariant = modelVariant
        self.modelCacheURL = modelCacheURL
        self.language = language
        self.concurrentWorkerCount = max(1, concurrentWorkerCount)
    }

    public var modelFiles: WhisperModelFiles {
        WhisperModelFiles(variant: modelVariant, downloadBase: modelCacheURL)
    }
}

public enum TranscriptionError: Error, LocalizedError, Sendable {
    case modelMissing(String)
    case modelNotLoaded
    case emptyAudio

    public var errorDescription: String? {
        switch self {
        case .modelMissing(let model):
            return "The Whisper model \(model) is not installed locally. Download it from Settings before recording."
        case .modelNotLoaded:
            return "The Whisper model is not loaded."
        case .emptyAudio:
            return "The speech segment contains no audio."
        }
    }
}

public enum TranscriptionPreparationState: Equatable, Sendable {
    case idle
    case loading
    case ready
    case failed(String)
}

public struct TranscribedSegment: Equatable, Sendable {
    public var startMS: Int64
    public var endMS: Int64
    public var text: String
    public var confidence: Double?

    public init(startMS: Int64, endMS: Int64, text: String, confidence: Double?) {
        self.startMS = startMS
        self.endMS = endMS
        self.text = text
        self.confidence = confidence
    }
}

public actor TranscriptionEngine {
    private let configuration: TranscriptionConfiguration
    private var whisperKit: WhisperKit?
    private var loadedModelVariant: WhisperModelVariant?
    public private(set) var preparationState: TranscriptionPreparationState = .idle

    public init(configuration: TranscriptionConfiguration) {
        self.configuration = configuration
    }

    public func prepare(allowDownload: Bool) async throws {
        if whisperKit != nil, loadedModelVariant == configuration.modelVariant {
            return
        }

        if let whisperKit {
            await whisperKit.unloadModels()
        }
        whisperKit = nil
        loadedModelVariant = nil
        preparationState = .loading

        do {
            try FileManager.default.createDirectory(
                at: configuration.modelCacheURL,
                withIntermediateDirectories: true
            )

            let files = configuration.modelFiles
            let useLocalModel = files.isLocallyAvailable
            guard useLocalModel || allowDownload else {
                throw TranscriptionError.modelMissing(configuration.modelVariant.rawValue)
            }

            let computeOptions = ModelComputeOptions(
                melCompute: .cpuAndGPU,
                audioEncoderCompute: .cpuAndNeuralEngine,
                textDecoderCompute: .cpuAndNeuralEngine
            )
            let config = WhisperKitConfig(
                model: useLocalModel ? nil : configuration.modelVariant.rawValue,
                downloadBase: configuration.modelCacheURL,
                modelFolder: useLocalModel ? files.modelFolder.path : nil,
                tokenizerFolder: configuration.modelCacheURL,
                computeOptions: computeOptions,
                verbose: false,
                prewarm: false,
                load: true,
                download: useLocalModel ? false : true
            )
            whisperKit = try await WhisperKit(config)
            loadedModelVariant = configuration.modelVariant
            preparationState = .ready
        } catch {
            preparationState = .failed(error.localizedDescription)
            throw error
        }
    }

    public func transcribe(_ speechSegment: SpeechSegment) async throws -> [TranscribedSegment] {
        guard !speechSegment.samples.isEmpty else {
            throw TranscriptionError.emptyAudio
        }
        if whisperKit == nil {
            try await prepare(allowDownload: false)
        }
        guard let whisperKit else {
            throw TranscriptionError.modelNotLoaded
        }

        let language = configuration.language ?? configuration.modelVariant.defaultLanguage
        var decodeOptions = DecodingOptions(
            verbose: false,
            language: language,
            wordTimestamps: false,
            concurrentWorkerCount: configuration.concurrentWorkerCount,
            chunkingStrategy: nil
        )
        decodeOptions.detectLanguage = language == nil
        decodeOptions.temperature = 0
        decodeOptions.noSpeechThreshold = 0.6
        decodeOptions.compressionRatioThreshold = 2.4
        decodeOptions.logProbThreshold = -1.0

        let results = try await whisperKit.transcribe(
            audioArray: speechSegment.samples,
            decodeOptions: decodeOptions
        )

        var transcribed: [TranscribedSegment] = []
        for result in results {
            for resultSegment in result.segments {
                let cleanedText = clean(resultSegment.text)
                guard !cleanedText.isEmpty else {
                    continue
                }
                if resultSegment.noSpeechProb > 0.85 && resultSegment.avgLogprob < -0.8 {
                    continue
                }

                let startMS = speechSegment.startMS + Int64((resultSegment.start * 1_000).rounded())
                let endMS = max(
                    startMS + 1,
                    speechSegment.startMS + Int64((resultSegment.end * 1_000).rounded())
                )
                let confidence = min(max(exp(Double(resultSegment.avgLogprob)), 0), 1)
                transcribed.append(
                    TranscribedSegment(
                        startMS: startMS,
                        endMS: endMS,
                        text: cleanedText,
                        confidence: confidence
                    )
                )
            }
        }
        return transcribed.sorted { left, right in
            if left.startMS == right.startMS {
                return left.endMS < right.endMS
            }
            return left.startMS < right.startMS
        }
    }

    public func unload() async {
        await whisperKit?.unloadModels()
        whisperKit = nil
        loadedModelVariant = nil
        preparationState = .idle
    }

    private func clean(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
