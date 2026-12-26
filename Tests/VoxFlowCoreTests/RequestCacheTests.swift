import Foundation
import Testing
@testable import VoxFlowCore

/// Uses the real transports against a server on this Mac, with a made-up key.
@Suite("Groq requests aren't cached")
struct RequestCacheTests {
    @Test("neither the key nor a request is written to the URL cache folder")
    func nothingIsWrittenToDisk() async throws {
        // Points the process-wide cache at an empty folder that can be searched.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("voxflow-cache-test-\(UUID().uuidString)")
        let cache = URLCache(memoryCapacity: 1 << 20, diskCapacity: 10 << 20, directory: folder)
        let previous = URLCache.shared
        URLCache.shared = cache
        defer {
            URLCache.shared = previous
            try? FileManager.default.removeItem(at: folder)
        }

        let server = try await LocalHTTPServer()
        defer { server.stop() }
        let key = "made-up-key-\(UUID().uuidString)"
        let recording = FileManager.default.temporaryDirectory.appendingPathComponent("cache-test-\(UUID().uuidString).wav")
        try WAVEncoder.makeSilentWAV(durationSeconds: 0.2).write(to: recording)
        defer { try? FileManager.default.removeItem(at: recording) }

        let transcription = GroqTranscriptionEngine(apiKeyProvider: { key }, configuration: .init(baseURL: server.baseURL))
        let cleanup = GroqCleanupEngine(apiKeyProvider: { key }, configuration: .init(baseURL: server.baseURL))
        _ = try await transcription.transcribe(audioFileURL: recording, biasPrompt: nil)
        _ = try await cleanup.clean(transcript: "hello")
        #expect(server.requests == 2)

        // The cache writes a moment later, so give it time to.
        try await Task.sleep(nanoseconds: 1_500_000_000)

        #expect(Self.files(in: folder, containing: key).isEmpty)
        #expect(Self.files(in: folder, containing: "/openai/v1").isEmpty)
    }

    private static func files(in folder: URL, containing text: String) -> [String] {
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return all.filter { (try? Data(contentsOf: $0))?.range(of: Data(text.utf8)) != nil }.map(\.lastPathComponent)
    }
}
