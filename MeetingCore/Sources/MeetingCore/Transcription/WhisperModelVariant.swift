import Foundation

public enum WhisperModelVariant: String, CaseIterable, Identifiable, Sendable {
    case compressedLargeV3Turbo = "large-v3-v20240930_626MB"
    case baseEnglish = "base.en"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .compressedLargeV3Turbo:
            return "Large v3 Turbo, compressed"
        case .baseEnglish:
            return "Base English"
        }
    }

    public var repositoryFolderName: String {
        "openai_whisper-\(rawValue)"
    }

    public var tokenizerRepositoryID: String {
        switch self {
        case .compressedLargeV3Turbo:
            return "openai/whisper-large-v3"
        case .baseEnglish:
            return "openai/whisper-base.en"
        }
    }

    public var defaultLanguage: String? {
        switch self {
        case .compressedLargeV3Turbo:
            return nil
        case .baseEnglish:
            return "en"
        }
    }
}

public struct WhisperModelFiles: Sendable {
    public var variant: WhisperModelVariant
    public var downloadBase: URL

    public init(variant: WhisperModelVariant, downloadBase: URL) {
        self.variant = variant
        self.downloadBase = downloadBase
    }

    public var modelFolder: URL {
        repositoryRoot(for: "argmaxinc/whisperkit-coreml")
            .appendingPathComponent(variant.repositoryFolderName, isDirectory: true)
    }

    public var tokenizerFolder: URL {
        repositoryRoot(for: variant.tokenizerRepositoryID)
    }

    public var isLocallyAvailable: Bool {
        let modelFilesExist = ["MelSpectrogram", "AudioEncoder", "TextDecoder"].allSatisfy { name in
            let compiled = modelFolder.appendingPathComponent("\(name).mlmodelc", isDirectory: true)
            let package = modelFolder.appendingPathComponent("\(name).mlpackage", isDirectory: true)
            return FileManager.default.fileExists(atPath: compiled.path)
                || FileManager.default.fileExists(atPath: package.path)
        }
        let tokenizerExists = FileManager.default.fileExists(
            atPath: tokenizerFolder.appendingPathComponent("tokenizer.json").path
        )
        return modelFilesExist && tokenizerExists
    }

    private func repositoryRoot(for repositoryID: String) -> URL {
        var url = downloadBase.appendingPathComponent("models", isDirectory: true)
        for component in repositoryID.split(separator: "/") {
            url.appendPathComponent(String(component), isDirectory: true)
        }
        return url
    }
}
