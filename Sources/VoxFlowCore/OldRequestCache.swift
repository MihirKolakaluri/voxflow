import Foundation

/// Clears what earlier versions may have left behind. Their requests went
/// through macOS's URL cache, which can save them to disk whole: the Groq
/// key, the recording and the text. `GroqHTTPSession` doesn't use that
/// cache, so nothing would ever replace or remove those files.
public enum OldRequestCache {
    /// Everything macOS puts in an app's URL cache folder. `fsCachedData`
    /// is a folder for larger replies.
    static let itemNames = ["Cache.db", "Cache.db-wal", "Cache.db-shm", "fsCachedData"]

    /// Removes those items from VoxFlow's own folder inside `cachesFolder`
    /// and nothing else. Returns the names it couldn't remove, and never
    /// throws. There is no default folder, so a test can't reach the real one.
    @discardableResult
    public static func remove(fromCachesFolder cachesFolder: URL) -> [String] {
        let folder = cachesFolder.appendingPathComponent(AppInfo.bundleIdentifier, isDirectory: true)
        // Looks at the folder itself, so a link to somewhere else is left alone.
        let attributes = try? FileManager.default.attributesOfItem(atPath: folder.path)
        guard attributes?[.type] as? FileAttributeType == .typeDirectory else { return [] }

        return itemNames.filter { name in
            do {
                // Removing a link removes the link, never what it points to.
                try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
                return false
            } catch CocoaError.fileNoSuchFile {
                return false
            } catch {
                return true
            }
        }
    }
}
