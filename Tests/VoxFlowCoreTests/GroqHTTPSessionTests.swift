import Foundation
import Testing
@testable import VoxFlowCore

@Suite("GroqHTTPSession")
struct GroqHTTPSessionTests {
    @Test("the warm-up's connection is reused by transcription and cleanup")
    func warmUpConnectionIsReused() async throws {
        let server = try await LocalHTTPServer()
        defer { server.stop() }
        let request = URLRequest(url: server.baseURL).withMethod("POST")

        try await GroqHTTPSession.warmUp(server.baseURL.appendingPathComponent("models"))
        _ = try await URLSessionTranscriptionTransport().upload(request: request, bodyData: Data("audio".utf8))
        _ = try await URLSessionCleanupHTTPTransport().send(request: request, bodyData: Data("text".utf8))

        #expect(server.requests == 3)
        #expect(server.connections == 1)
    }

    @Test("a warm-up on another session wouldn't help, so the count above means something")
    func otherSessionOpensItsOwnConnection() async throws {
        let server = try await LocalHTTPServer()
        defer { server.stop() }

        _ = try await URLSession(configuration: .ephemeral).data(from: server.baseURL)
        try await GroqHTTPSession.warmUp(server.baseURL)

        #expect(server.connections == 2)
    }

    @Test("every other setting is the same as URLSession.shared")
    func onlyTheCacheDiffers() {
        let ours = GroqHTTPSession.shared.configuration
        let system = URLSession.shared.configuration

        #expect(ours.urlCache == nil)
        #expect(ours.identifier == system.identifier)
        #expect(ours.timeoutIntervalForRequest == system.timeoutIntervalForRequest)
        #expect(ours.timeoutIntervalForResource == system.timeoutIntervalForResource)
        #expect(ours.waitsForConnectivity == system.waitsForConnectivity)
        #expect(ours.requestCachePolicy == system.requestCachePolicy)
        #expect(ours.networkServiceType == system.networkServiceType)
        #expect(ours.allowsCellularAccess == system.allowsCellularAccess)
        #expect(ours.allowsExpensiveNetworkAccess == system.allowsExpensiveNetworkAccess)
        #expect(ours.allowsConstrainedNetworkAccess == system.allowsConstrainedNetworkAccess)
        #expect(ours.connectionProxyDictionary as NSDictionary? == system.connectionProxyDictionary as NSDictionary?)
        #expect(ours.proxyConfigurations.count == system.proxyConfigurations.count)
        #expect(ours.tlsMinimumSupportedProtocolVersion == system.tlsMinimumSupportedProtocolVersion)
        #expect(ours.tlsMaximumSupportedProtocolVersion == system.tlsMaximumSupportedProtocolVersion)
        #expect(ours.httpMaximumConnectionsPerHost == system.httpMaximumConnectionsPerHost)
        #expect(ours.httpShouldUsePipelining == system.httpShouldUsePipelining)
        #expect(ours.httpShouldSetCookies == system.httpShouldSetCookies)
        #expect(ours.httpCookieAcceptPolicy == system.httpCookieAcceptPolicy)
        #expect(ours.httpCookieStorage === system.httpCookieStorage)
        #expect(ours.urlCredentialStorage === system.urlCredentialStorage)
        #expect(ours.httpAdditionalHeaders as NSDictionary? == system.httpAdditionalHeaders as NSDictionary?)
        #expect(ours.shouldUseExtendedBackgroundIdleMode == system.shouldUseExtendedBackgroundIdleMode)
        #expect(ours.protocolClasses?.count == system.protocolClasses?.count)
    }
}

private extension URLRequest {
    func withMethod(_ method: String) -> URLRequest {
        var copy = self
        copy.httpMethod = method
        return copy
    }
}
