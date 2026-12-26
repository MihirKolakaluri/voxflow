import Foundation
import Testing
@testable import VoxFlowCore

/// Every test works in its own temporary folder, with a made-up key.
@Suite("Old request cache")
struct OldRequestCacheTests {
    private let files = FileManager.default
    private let key = "made-up-key-\(UUID().uuidString)"

    /// A stand-in for ~/Library/Caches.
    private func makeCachesFolder() throws -> URL {
        let caches = files.temporaryDirectory.appendingPathComponent("voxflow-old-cache-\(UUID().uuidString)")
        try files.createDirectory(at: caches, withIntermediateDirectories: true)
        return caches
    }

    private func write(_ text: String, to url: URL) throws {
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    /// Writes all the files an old version could have left.
    private func fill(_ folder: URL) throws {
        for name in ["Cache.db", "Cache.db-wal", "Cache.db-shm", "fsCachedData/0736439D"] {
            try write("Bearer \(key)", to: folder.appendingPathComponent(name))
        }
    }

    private func filesHoldingKey(in folder: URL) -> [String] {
        let all = files.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return all.filter { (try? Data(contentsOf: $0))?.range(of: Data(key.utf8)) != nil }.map(\.lastPathComponent).sorted()
    }

    @Test("a cache written by macOS itself: the key is in it before and gone after")
    func removesARealCache() async throws {
        let caches = try makeCachesFolder()
        defer { try? files.removeItem(at: caches) }
        let folder = caches.appendingPathComponent(AppInfo.bundleIdentifier)
        let server = try await LocalHTTPServer()
        defer { server.stop() }

        // What the old versions did: a request with the key on a session that has a cache.
        let configuration = URLSessionConfiguration.default
        let cache = URLCache(memoryCapacity: 1 << 20, diskCapacity: 50 << 20, directory: folder)
        configuration.urlCache = cache
        var request = URLRequest(url: server.baseURL)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        _ = try await URLSession(configuration: configuration).upload(for: request, from: Data("made-up text".utf8))
        // A large reply, which macOS keeps in fsCachedData.
        let large = URLRequest(url: server.baseURL.appendingPathComponent("large"))
        cache.storeCachedResponse(CachedURLResponse(
            response: HTTPURLResponse(url: large.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Cache-Control": "max-age=3600"])!,
            data: Data(repeating: 0x41, count: 1 << 20)
        ), for: large)
        for _ in 0..<100 where filesHoldingKey(in: folder).isEmpty || !files.fileExists(atPath: folder.appendingPathComponent("fsCachedData").path) {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        #expect(!filesHoldingKey(in: folder).isEmpty)
        // Fails if a future macOS adds a file this doesn't know about.
        #expect(Set(try files.contentsOfDirectory(atPath: folder.path)).isSubset(of: Set(OldRequestCache.itemNames)))

        #expect(OldRequestCache.remove(fromCachesFolder: caches) == [])

        #expect(filesHoldingKey(in: caches).isEmpty)
        #expect(try files.contentsOfDirectory(atPath: folder.path) == [])
    }

    @Test("other files and other apps' caches are left alone")
    func leavesNeighboursAlone() throws {
        let caches = try makeCachesFolder()
        defer { try? files.removeItem(at: caches) }
        let folder = caches.appendingPathComponent(AppInfo.bundleIdentifier)
        try fill(folder)
        let neighbours = [
            folder.appendingPathComponent("Cache.db.backup"),
            folder.appendingPathComponent("something-else/Cache.db"),
            caches.appendingPathComponent("Cache.db"),
            caches.appendingPathComponent(AppInfo.bundleIdentifier + ".helper/Cache.db"),
            caches.appendingPathComponent("com.example.other/Cache.db")
        ]
        for url in neighbours { try write("keep", to: url) }

        #expect(OldRequestCache.remove(fromCachesFolder: caches) == [])

        #expect(filesHoldingKey(in: caches).isEmpty)
        for url in neighbours { #expect(try String(contentsOf: url, encoding: .utf8) == "keep") }
    }

    @Test("a linked cache folder is left alone, and so is what it points to")
    func doesNotFollowALinkedFolder() throws {
        let caches = try makeCachesFolder()
        defer { try? files.removeItem(at: caches) }
        let elsewhere = caches.appendingPathComponent("elsewhere")
        try fill(elsewhere)
        try files.createSymbolicLink(at: caches.appendingPathComponent(AppInfo.bundleIdentifier), withDestinationURL: elsewhere)

        #expect(OldRequestCache.remove(fromCachesFolder: caches) == [])

        #expect(filesHoldingKey(in: elsewhere).count == 4)
    }

    @Test("a link inside the folder is removed, but not what it points to")
    func doesNotFollowLinksInside() throws {
        let caches = try makeCachesFolder()
        defer { try? files.removeItem(at: caches) }
        let folder = caches.appendingPathComponent(AppInfo.bundleIdentifier)
        try fill(folder)
        let outside = caches.appendingPathComponent("outside")
        try write("keep", to: outside.appendingPathComponent("file"))
        let nested = folder.appendingPathComponent("fsCachedData/link")
        try files.createSymbolicLink(at: nested, withDestinationURL: outside)
        try files.removeItem(at: folder.appendingPathComponent("Cache.db-shm"))
        try files.createSymbolicLink(at: folder.appendingPathComponent("Cache.db-shm"), withDestinationURL: outside.appendingPathComponent("file"))

        #expect(OldRequestCache.remove(fromCachesFolder: caches) == [])

        #expect(try files.contentsOfDirectory(atPath: folder.path) == [])
        #expect(try String(contentsOf: outside.appendingPathComponent("file"), encoding: .utf8) == "keep")
    }

    @Test("nothing there: no error, and no folder is created")
    func missingFolder() throws {
        let caches = try makeCachesFolder()
        defer { try? files.removeItem(at: caches) }

        #expect(OldRequestCache.remove(fromCachesFolder: caches) == [])
        #expect(OldRequestCache.remove(fromCachesFolder: caches.appendingPathComponent("missing")) == [])

        #expect(try files.contentsOfDirectory(atPath: caches.path) == [])
    }

    @Test("a locked file is reported and the rest is still removed")
    func lockedFile() throws {
        let caches = try makeCachesFolder()
        let folder = caches.appendingPathComponent(AppInfo.bundleIdentifier)
        try fill(folder)
        let locked = folder.appendingPathComponent("Cache.db").path
        try files.setAttributes([.immutable: true], ofItemAtPath: locked)
        defer {
            try? files.setAttributes([.immutable: false], ofItemAtPath: locked)
            try? files.removeItem(at: caches)
        }

        #expect(OldRequestCache.remove(fromCachesFolder: caches) == ["Cache.db"])

        #expect(filesHoldingKey(in: folder) == ["Cache.db"])
    }

    @Test("a folder that can't be changed is reported and doesn't stop anything")
    func readOnlyFolder() throws {
        let caches = try makeCachesFolder()
        let folder = caches.appendingPathComponent(AppInfo.bundleIdentifier)
        try fill(folder)
        try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer {
            try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? files.removeItem(at: caches)
        }

        #expect(OldRequestCache.remove(fromCachesFolder: caches).contains("Cache.db"))
    }
}
