import Foundation
import Testing
@testable import VoxFlowCore

/// A cleaned reply that stopped at the token limit is missing the end of
/// what was said. These tests run the real engine parsing and the real
/// fallback decision together, because the bug lived between the two: the
/// parser ignored why the model stopped, and the 70% length check can't
/// notice an ending that is under 30% of the dictation.
@Suite("Cleanup reply cut off before the end")
struct CleanupCutOffReplyTests {
    private struct FixedReplyTransport: CleanupHTTPTransport {
        let body: Data

        func send(request: URLRequest, bodyData: Data) async throws -> (Data, URLResponse) {
            (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!)
        }
    }

    private static func madeUpDictation(words: Int) -> [String] {
        (0..<words).map { "word\($0)" }
    }

    private static func groq(replying content: String, finishReason: Any?) throws -> GroqCleanupEngine {
        var choice: [String: Any] = ["message": ["role": "assistant", "content": content]]
        choice["finish_reason"] = finishReason
        let body = try JSONSerialization.data(withJSONObject: ["choices": [choice]])
        return GroqCleanupEngine(apiKeyProvider: { "test-key" }, transport: FixedReplyTransport(body: body))
    }

    private static func ollama(replying content: String, doneReason: Any?) throws -> OllamaCleanupEngine {
        var reply: [String: Any] = ["message": ["role": "assistant", "content": content], "done": true]
        reply["done_reason"] = doneReason
        let body = try JSONSerialization.data(withJSONObject: reply)
        return OllamaCleanupEngine(transport: FixedReplyTransport(body: body))
    }

    private static func textToInsert(_ transcript: String, using engine: CleanupEngine) async -> (text: String, source: CleanupSource) {
        let outcome: Result<CleanupResult, Error>
        do {
            outcome = .success(try await engine.clean(transcript: transcript))
        } catch {
            outcome = .failure(error)
        }
        return CleanupOutcomeResolver.resolve(originalTranscript: transcript, cleanupOutcome: outcome)
    }

    private static func rawReason(_ source: CleanupSource) -> String? {
        if case .raw(let reason) = source { return reason }
        return nil
    }

    // MARK: - Groq

    @Test("a long dictation whose cleaned reply was cut at 200 words keeps its ending", arguments: [220, 260])
    func groqCutOffKeepsWholeDictation(words: Int) async throws {
        let spoken = Self.madeUpDictation(words: words)
        let engine = try Self.groq(replying: spoken.prefix(200).joined(separator: " "), finishReason: "length")

        let (text, source) = await Self.textToInsert(spoken.joined(separator: " "), using: engine)

        #expect(text == spoken.joined(separator: " "))
        #expect(Self.rawReason(source)?.contains("cut off") == true)
    }

    @Test("a cut-off reply is refused at any length, not only in long dictations", arguments: [8, 40, 110])
    func groqCutOffIsRefusedAtAnyLength(words: Int) async throws {
        let spoken = Self.madeUpDictation(words: words)
        let engine = try Self.groq(replying: spoken.dropLast().joined(separator: " "), finishReason: "length")

        let (text, _) = await Self.textToInsert(spoken.joined(separator: " "), using: engine)

        #expect(text == spoken.joined(separator: " "))
    }

    @Test("a missing, null or unknown finish_reason is not trusted", arguments: [nil, "", "content_filter", "tool_calls", "something_new"] as [String?])
    func groqUnconfirmedFinishUsesRawText(reason: String?) async throws {
        let spoken = Self.madeUpDictation(words: 40)
        let engine = try Self.groq(replying: spoken.dropLast(5).joined(separator: " "), finishReason: reason)

        let (text, source) = await Self.textToInsert(spoken.joined(separator: " "), using: engine)

        #expect(text == spoken.joined(separator: " "))
        #expect(Self.rawReason(source)?.contains("didn't confirm") == true)
    }

    @Test("an explicit JSON null finish_reason is not trusted")
    func groqNullFinishUsesRawText() async throws {
        let spoken = Self.madeUpDictation(words: 40).joined(separator: " ")
        let engine = try Self.groq(replying: Self.madeUpDictation(words: 35).joined(separator: " "), finishReason: NSNull())
        #expect(await Self.textToInsert(spoken, using: engine).text == spoken)
    }

    @Test("a reply that finished normally is still used")
    func groqFinishedReplyIsUsed() async throws {
        let engine = try Self.groq(replying: "The deadline moved to Friday.", finishReason: "stop")

        let (text, source) = await Self.textToInsert("um the deadline moved to friday", using: engine)

        #expect(text == "The deadline moved to Friday.")
        #expect(source == .cleaned(engineName: "groq:openai/gpt-oss-20b"))
    }

    // MARK: - Ollama

    @Test("Ollama: a reply cut at its context limit keeps the whole dictation", arguments: [220, 260])
    func ollamaCutOffKeepsWholeDictation(words: Int) async throws {
        let spoken = Self.madeUpDictation(words: words)
        let engine = try Self.ollama(replying: spoken.prefix(200).joined(separator: " "), doneReason: "length")

        let (text, source) = await Self.textToInsert(spoken.joined(separator: " "), using: engine)

        #expect(text == spoken.joined(separator: " "))
        #expect(Self.rawReason(source)?.contains("cut off") == true)
    }

    @Test("Ollama: a missing or unknown done_reason is not trusted", arguments: [nil, "unload"] as [String?])
    func ollamaUnconfirmedFinishUsesRawText(reason: String?) async throws {
        let spoken = Self.madeUpDictation(words: 40)
        let engine = try Self.ollama(replying: spoken.dropLast(5).joined(separator: " "), doneReason: reason)

        #expect(await Self.textToInsert(spoken.joined(separator: " "), using: engine).text == spoken.joined(separator: " "))
    }

    @Test("Ollama: a reply that finished normally is still used")
    func ollamaFinishedReplyIsUsed() async throws {
        let engine = try Self.ollama(replying: "The deadline moved to Friday.", doneReason: "stop")
        #expect(await Self.textToInsert("um the deadline moved to friday", using: engine).text == "The deadline moved to Friday.")
    }

    // MARK: - Failover chain and future engines

    @Test("a cut-off reply goes straight to the raw text, without waiting on the second engine")
    func chainDoesNotHideCutOff() async throws {
        let spoken = Self.madeUpDictation(words: 220).joined(separator: " ")
        let cutOff = Self.madeUpDictation(words: 200).joined(separator: " ")
        // The second engine would return the whole text, so a chain that
        // moved on to it would show up as `.cleaned`.
        let chain = CleanupFailoverChain(engines: [
            try Self.groq(replying: cutOff, finishReason: "length"),
            try Self.ollama(replying: spoken, doneReason: "stop")
        ])

        let (text, source) = await Self.textToInsert(spoken, using: chain)

        #expect(text == spoken)
        #expect(Self.rawReason(source)?.contains("cut off") == true)
    }

    @Test("an engine that doesn't report how its reply ended is not trusted")
    func silentEngineIsNotTrusted() {
        let (text, _) = CleanupOutcomeResolver.resolve(
            originalTranscript: "the deadline moved to friday not monday",
            cleanupOutcome: .success(CleanupResult(text: "The deadline moved to Friday.", engineName: "some-new-engine"))
        )
        #expect(text == "the deadline moved to friday not monday")
    }
}
