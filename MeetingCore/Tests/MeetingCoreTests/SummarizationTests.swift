import XCTest
@testable import MeetingCore

final class SummarizationTests: XCTestCase {
    func testTranscriptChunksRespectMaximumSize() {
        let line = String(repeating: "a", count: 100)
        let text = (0..<100).map { _ in line }.joined(separator: "\n")
        let chunks = SummarizationService.chunks(of: text, maximumCharacters: 1_000)

        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 1_000 })
        XCTAssertEqual(chunks.joined(separator: "\n").count, text.count)
    }

    func testLongSingleLineIsSplit() {
        let text = String(repeating: "a", count: 2_500)
        let chunks = SummarizationService.chunks(of: text, maximumCharacters: 1_000)

        XCTAssertEqual(chunks.count, 3)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 1_000 })
    }

    func testOpenAICompatibleClientDecodesLocalResponse() async throws {
        final class Box {
            var path: String?
            var method: String?
        }
        let box = Box()
        MockURLProtocol.handler = { request in
            box.path = request.url?.path
            box.method = request.httpMethod
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = Data("""
            {"choices":[{"message":{"content":"## Executive Summary\\n\\nDone."}}]}
            """.utf8)
            return (response, data, nil)
        }
        defer { MockURLProtocol.handler = nil }

        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: sessionConfiguration)
        let client = OpenAICompatibleClient(
            configuration: LLMConfiguration(
                endpoint: "http://localhost:11434/v1/chat/completions",
                model: "test-model"
            ),
            session: session
        )

        let output = try await client.complete(system: "system", user: "user")
        XCTAssertEqual(output, "## Executive Summary\n\nDone.")
        XCTAssertEqual(box.path, "/v1/chat/completions")
        XCTAssertEqual(box.method, "POST")
    }

    func testLongMeetingFinalRequestStaysWithinInputLimit() async throws {
        final class Box {
            var userMessages: [String] = []
        }
        let box = Box()
        let partialNote = String(repeating: "n", count: 1_500)
        MockURLProtocol.handler = { request in
            if let body = request.bodyData(),
               let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
               let messages = json["messages"] as? [[String: Any]],
               let user = messages.last?["content"] as? String {
                box.userMessages.append(user)
            }
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let data = try! JSONSerialization.data(withJSONObject: [
                "choices": [["message": ["content": partialNote]]]
            ])
            return (response, data, nil)
        }
        defer { MockURLProtocol.handler = nil }

        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [MockURLProtocol.self]
        let configuration = LLMConfiguration(
            endpoint: "http://localhost:11434/v1/chat/completions",
            model: "test-model",
            maxInputTokens: 1_000
        )
        let service = SummarizationService(
            configuration: configuration,
            session: URLSession(configuration: sessionConfiguration)
        )

        let line = String(repeating: "word ", count: 200)
        let transcript = (0..<40).map { "[00:00] [Me]: \($0) \(line)" }.joined(separator: "\n")
        _ = try await service.summarize(transcript: transcript)

        let limit = configuration.maximumChunkCharacters
        let promptOverhead = 200
        XCTAssertGreaterThan(box.userMessages.count, 11, "Expected map calls plus at least one merge round.")
        XCTAssertTrue(
            box.userMessages.allSatisfy { $0.count <= limit + promptOverhead },
            "Largest request: \(box.userMessages.map(\.count).max() ?? 0), limit: \(limit)"
        )
    }

    func testNoteGroupsAlwaysShrink() {
        let notes = (0..<7).map { _ in String(repeating: "x", count: 3_000) }
        let groups = SummarizationService.groups(of: notes, maximumCharacters: 4_000)
        XCTAssertLessThan(groups.count, notes.count)
    }

    func testOpenAICompatibleClientRejectsRemoteEndpoint() async {
        let client = OpenAICompatibleClient(
            configuration: LLMConfiguration(
                endpoint: "https://example.com/v1/chat/completions",
                model: "test-model"
            )
        )
        do {
            _ = try await client.complete(system: "system", user: "user")
            XCTFail("A remote endpoint must be rejected.")
        } catch SummarizationError.nonLoopbackEndpoint {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testMarkdownExportContainsSummaryAndTranscript() {
        let meeting = Meeting(
            id: "meeting",
            title: "Meeting 2026-12-03 15.00",
            createdAt: Date(timeIntervalSince1970: 1_000),
            status: .stopped,
            whisperModel: "base.en"
        )
        let segment = TranscriptSegment(
            id: "segment",
            meetingID: meeting.id,
            sequence: 1,
            startMS: 0,
            endMS: 1_000,
            channel: .mic,
            text: "Hello",
            createdAt: Date(timeIntervalSince1970: 1_000)
        )
        let summary = Summary(
            id: "summary",
            meetingID: meeting.id,
            model: "test",
            promptVersion: "v1",
            markdown: "## Executive Summary\n\nSummary text.",
            createdAt: Date(timeIntervalSince1970: 1_000)
        )

        let markdown = MarkdownExporter.markdown(meeting: meeting, segments: [segment], summary: summary)
        XCTAssertTrue(markdown.contains("## Executive Summary"))
        XCTAssertTrue(markdown.contains("Summary text."))
        XCTAssertTrue(markdown.contains("[00:00] [Me]: Hello"))
    }
}


private final class MockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) -> (HTTPURLResponse, Data, Error?))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let (response, data, error) = handler(request)
        if let error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
    }
}

private extension URLRequest {
    /// URLProtocol receives POST bodies as a stream, not `httpBody`.
    func bodyData() -> Data? {
        if let httpBody {
            return httpBody
        }
        guard let stream = httpBodyStream else {
            return nil
        }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else {
                break
            }
            data.append(buffer, count: read)
        }
        return data
    }
}
