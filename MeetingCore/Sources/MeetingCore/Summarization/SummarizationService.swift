import Foundation

public struct LLMConfiguration: Sendable {
    public var endpoint: String
    public var model: String
    public var maxInputTokens: Int
    public var charactersPerToken: Int
    public var requestTimeout: TimeInterval
    public var temperature: Double

    public init(
        endpoint: String,
        model: String,
        maxInputTokens: Int = 6_000,
        charactersPerToken: Int = 4,
        requestTimeout: TimeInterval = 300,
        temperature: Double = 0.2
    ) {
        self.endpoint = endpoint
        self.model = model
        self.maxInputTokens = maxInputTokens
        self.charactersPerToken = charactersPerToken
        self.requestTimeout = requestTimeout
        self.temperature = temperature
    }

    public var maximumChunkCharacters: Int {
        max(4_000, maxInputTokens * charactersPerToken - 2_000)
    }
}

public enum SummarizationError: Error, LocalizedError, Sendable {
    case invalidEndpoint(String)
    case nonLoopbackEndpoint(String)
    case emptyTranscript
    case emptyModelName
    case emptyResponse
    case serverError(Int, String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let endpoint):
            return "The LLM endpoint \(endpoint) is not a valid URL."
        case .nonLoopbackEndpoint(let endpoint):
            return "The LLM endpoint \(endpoint) is not a loopback address. Remote inference is disabled."
        case .emptyTranscript:
            return "The meeting has no transcript to summarize."
        case .emptyModelName:
            return "The LLM model name is empty."
        case .emptyResponse:
            return "The local LLM returned an empty response."
        case .serverError(let status, let body):
            return "The local LLM server returned HTTP \(status): \(body)"
        }
    }
}

public struct OpenAICompatibleClient: Sendable {
    public var configuration: LLMConfiguration
    private let session: URLSession

    public init(configuration: LLMConfiguration, session: URLSession = .shared) {
        self.configuration = configuration
        self.session = session
    }

    public func complete(system: String, user: String) async throws -> String {
        let endpointURL = try validatedEndpoint(configuration.endpoint)
        guard !configuration.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SummarizationError.emptyModelName
        }

        var request = URLRequest(url: endpointURL, timeoutInterval: configuration.requestTimeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = ChatCompletionRequest(
            model: configuration.model,
            messages: [
                ChatMessage(role: "system", content: system),
                ChatMessage(role: "user", content: user)
            ],
            temperature: configuration.temperature,
            stream: false
        )
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw SummarizationError.emptyResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            let bodyText = String(data: data, encoding: .utf8) ?? "No response body."
            throw SummarizationError.serverError(httpResponse.statusCode, bodyText)
        }

        let decoded = try JSONDecoder().decode(ChatCompletionResponse.self, from: data)
        guard let content = decoded.choices.first?.message.content,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            throw SummarizationError.emptyResponse
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func validatedEndpoint(_ endpoint: String) throws -> URL {
        guard let url = URL(string: endpoint), let host = url.host?.lowercased() else {
            throw SummarizationError.invalidEndpoint(endpoint)
        }
        let loopbackHosts = ["localhost", "127.0.0.1", "::1", "[::1]"]
        guard loopbackHosts.contains(host) else {
            throw SummarizationError.nonLoopbackEndpoint(endpoint)
        }
        return url
    }
}

private struct ChatCompletionRequest: Encodable {
    var model: String
    var messages: [ChatMessage]
    var temperature: Double
    var stream: Bool
}

private struct ChatMessage: Encodable {
    var role: String
    var content: String
}

private struct ChatCompletionResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable {
            var content: String
        }
        var message: Message
    }
    var choices: [Choice]
}

public struct SummarizationService: Sendable {
    public static let promptVersion = "meeting-notes-v1"

    public var configuration: LLMConfiguration
    private let client: OpenAICompatibleClient

    public init(configuration: LLMConfiguration, session: URLSession = .shared) {
        self.configuration = configuration
        client = OpenAICompatibleClient(configuration: configuration, session: session)
    }

    public func summarize(transcript: String) async throws -> String {
        let cleanedTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedTranscript.isEmpty else {
            throw SummarizationError.emptyTranscript
        }

        let chunks = Self.chunks(
            of: cleanedTranscript,
            maximumCharacters: configuration.maximumChunkCharacters
        )
        if chunks.count == 1 {
            return try await client.complete(
                system: Self.finalSystemPrompt,
                user: "Create meeting notes from this transcript.\n\n" + cleanedTranscript
            )
        }

        var partialNotes: [String] = []
        for (index, chunk) in chunks.enumerated() {
            let partial = try await client.complete(
                system: Self.mapSystemPrompt,
                user: "This is transcript chunk \(index + 1) of \(chunks.count). Extract only facts present in the chunk.\n\n" + chunk
            )
            partialNotes.append("### Chunk \(index + 1)\n" + partial)
        }

        partialNotes = try await reduceUntilWithinLimit(partialNotes)

        return try await client.complete(
            system: Self.finalSystemPrompt,
            user: "Create one unified set of meeting notes from these chunk notes. Remove duplicates.\n\n" + partialNotes.joined(separator: "\n\n")
        )
    }

    /// Long meetings produce many chunk notes. Joined together they can exceed the
    /// model's input limit, so merge them in groups until the final request fits.
    private func reduceUntilWithinLimit(_ notes: [String]) async throws -> [String] {
        let limit = configuration.maximumChunkCharacters
        var current = notes
        var round = 0
        while current.joined(separator: "\n\n").count > limit, current.count > 1 {
            round += 1
            let groups = Self.groups(of: current, maximumCharacters: limit)
            var merged: [String] = []
            for (index, group) in groups.enumerated() {
                let note = try await client.complete(
                    system: Self.mapSystemPrompt,
                    user: "Merge these partial meeting notes into one shorter set. Remove duplicates. Keep every decision, action, and open question.\n\n" + group
                )
                merged.append("### Part \(round).\(index + 1)\n" + note)
            }
            // A round that cannot shrink the note count would loop forever.
            if merged.count >= current.count {
                current = merged
                break
            }
            current = merged
        }
        return current
    }

    /// Packs whole notes into groups no larger than `maximumCharacters`,
    /// always at least two per group so every merge round makes progress.
    static func groups(of notes: [String], maximumCharacters: Int) -> [String] {
        var groups: [String] = []
        var current: [String] = []
        var currentCount = 0
        for note in notes {
            let addition = note.count + (current.isEmpty ? 0 : 2)
            if current.count >= 2, currentCount + addition > maximumCharacters {
                groups.append(current.joined(separator: "\n\n"))
                current = []
                currentCount = 0
            }
            currentCount += note.count + (current.isEmpty ? 0 : 2)
            current.append(note)
        }
        if !current.isEmpty {
            groups.append(current.joined(separator: "\n\n"))
        }
        return groups
    }

    public static func estimatedTokens(for text: String) -> Int {
        Int(ceil(Double(text.count) / 4.0))
    }

    public static func chunks(of text: String, maximumCharacters: Int) -> [String] {
        guard text.count > maximumCharacters else {
            return text.isEmpty ? [] : [text]
        }

        var chunks: [String] = []
        var current = ""
        for line in text.components(separatedBy: "\n") {
            let addition = line.count + 1
            if line.count > maximumCharacters {
                if !current.isEmpty {
                    chunks.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
                    current = ""
                }
                var remaining = line
                while remaining.count > maximumCharacters {
                    let part = String(remaining.prefix(maximumCharacters))
                    chunks.append(part)
                    remaining = String(remaining.dropFirst(maximumCharacters))
                }
                if !remaining.isEmpty {
                    current = remaining + "\n"
                }
                continue
            }

            if current.count + addition > maximumCharacters, !current.isEmpty {
                chunks.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
                current = ""
            }
            current += line + "\n"
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            chunks.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return chunks.filter { !$0.isEmpty }
    }

    public static let finalSystemPrompt = """
You are a local meeting-notes assistant. Produce clean Markdown with exactly these sections in this order:

## Executive Summary
## Key Decisions
## Action Items
## Follow-up Questions

Requirements:
- Use only facts explicitly present in the transcript.
- Do not invent owners, dates, decisions, or commitments.
- Write concise bullets.
- Put action items in checkbox form when an owner or action is clear.
- Write "None stated" under a section when the transcript has no relevant content.
"""

    private static let mapSystemPrompt = """
You extract meeting facts from one transcript chunk.
Return concise Markdown bullets grouped under these labels: Decisions, Actions, Open Questions, Context.
Use only facts explicitly present in the chunk.
Do not invent owners, dates, decisions, or commitments.
"""
}
