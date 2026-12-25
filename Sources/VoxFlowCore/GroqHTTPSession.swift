import Foundation

/// The one web session for transcription, cleanup and the warm-up. They
/// have to share it: a session keeps its connections to itself, so a
/// warm-up on another session wouldn't speed up the first dictation.
/// Cleanup requests to a local Ollama go through it too.
public enum GroqHTTPSession {
    /// Same settings as `URLSession.shared`, minus the URL cache, which can
    /// save whole requests to disk, headers included. No reply here is ever
    /// worth reusing.
    public static let shared: URLSession = {
        let configuration = URLSession.shared.configuration
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    /// Opens the connection that the first real request then reuses. Any
    /// HTTP answer will do, so this sends no key.
    public static func warmUp(_ url: URL) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 5
        _ = try await shared.data(for: request)
    }
}
