import Foundation
import Network

/// A tiny HTTP server on this Mac only, so the real network code can be
/// tested without the internet. Counts connections and requests.
final class LocalHTTPServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "local-http-server")
    private let lock = NSLock()
    private var connectionTotal = 0
    private var requestTotal = 0

    var connections: Int { lock.withLock { connectionTotal } }
    var requests: Int { lock.withLock { requestTotal } }
    var baseURL: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)/openai/v1")! }

    init() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            self.lock.withLock { self.connectionTotal += 1 }
            connection.start(queue: self.queue)
            self.serve(connection, received: Data())
        }
        try await withCheckedThrowingContinuation { (started: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { [listener] state in
                let result: Result<Void, Error>
                switch state {
                case .ready: result = .success(())
                case .failed(let error), .waiting(let error): result = .failure(error)
                case .cancelled: result = .failure(CancellationError())
                default: return
                }
                listener.stateUpdateHandler = nil
                started.resume(with: result)
            }
            listener.start(queue: queue)
        }
    }

    func stop() { listener.cancel() }

    private func serve(_ connection: NWConnection, received: Data) {
        var received = received
        if let end = received.range(of: Data("\r\n\r\n".utf8)) {
            let headers = String(decoding: received[..<end.lowerBound], as: UTF8.self).lowercased()
            let length = headers.components(separatedBy: "\r\n")
                .first { $0.hasPrefix("content-length:") }
                .flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
            if received.count >= end.upperBound + length {
                received = Data(received[(end.upperBound + length)...])
                lock.withLock { requestTotal += 1 }
                // Fits both the transcription and the cleanup reply.
                let body = #"{"text":"Hello.","choices":[{"finish_reason":"stop","message":{"content":"Hello."}}]}"#
                let reply = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
                connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in })
            }
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            guard let self, let data, !isComplete, error == nil else { return connection.cancel() }
            self.serve(connection, received: received + data)
        }
    }
}
