import Foundation

/// Finds a transcript's media again after it's closed.
///
/// Files are linked with a bookmark, never copied. Videos picked from Photos have no lasting
/// location to link to, so on iPhone those are copied into the app.
enum MediaStore {
    static let folder = URL.applicationSupportDirectory.appending(path: "Media")

    #if os(macOS)
    private static let creation: URL.BookmarkCreationOptions = [.withSecurityScope, .securityScopeAllowOnlyReadAccess]
    private static let resolution: URL.BookmarkResolutionOptions = .withSecurityScope
    #else
    private static let creation: URL.BookmarkCreationOptions = []
    private static let resolution: URL.BookmarkResolutionOptions = []
    #endif

    static func bookmark(_ url: URL) -> Data? { try? url.bookmarkData(options: creation) }

    /// Path relative to the app's media folder, or nil for a linked file. Relative, because iOS moves the app's folder on updates.
    static func storedPath(_ url: URL) -> String? {
        let root = folder.standardizedFileURL.path + "/", path = url.standardizedFileURL.path
        return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : nil
    }

    static func resolve(_ media: MediaInfo) -> URL? {
        if let stored = media.stored {
            // The path comes from a file someone may have been sent, so it must stay in the media folder.
            guard let url = folder.appending(safePath: stored) else { return nil }
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        var stale = false
        guard let data = media.bookmark, let url = try? URL(resolvingBookmarkData: data, options: resolution, bookmarkDataIsStale: &stale) else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        guard (try? url.checkResourceIsReachable()) == true else {
            if scoped { url.stopAccessingSecurityScopedResource() }
            return nil
        }
        return url
    }

    static func adopt(_ file: URL) throws -> URL {
        let target = folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        var root = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        let copy = target.appending(path: file.lastPathComponent)
        try FileManager.default.copyItem(at: file, to: copy)
        return copy
    }

    static var totalSize: Int64 {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        return (files?.allObjects as? [URL] ?? []).reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    static func removeAll() { try? FileManager.default.removeItem(at: folder) }
}

extension URL {
    /// Joins a relative path from an untrusted source, or returns nil if it could lead outside this folder.
    func appending(safePath path: String) -> URL? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        return appending(path: path)
    }
}
