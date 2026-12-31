import CryptoKit
import Foundation

enum ModelDownloadError: LocalizedError {
    case server(Int), damaged, noSpace(Int64)

    var errorDescription: String? {
        switch self {
        case .server: String(localized: "The model server didn’t respond as expected. Try again in a few minutes.")
        case .damaged: String(localized: "The download was damaged. Try again.")
        case .noSpace(let n): String(localized: "There isn’t enough free space. The model needs \(n.formatted(.byteCount(style: .file))).")
        }
    }
}

/// Fetches a model's files, checks them against published checksums, then moves the finished
/// folder into place. A half-finished download is never mistaken for an installed model.
struct ModelDownloader: Sendable {
    private struct Entry: Decodable {
        struct LFS: Decodable { var oid: String }
        var type: String, path: String, size: Int64, oid: String
        var lfs: LFS?
    }
    private struct Item { var url: URL, path: String, size: Int64, checksum: String, isLarge: Bool }

    static func download(_ model: SpeechModel, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Downloading a speech model")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        var items: [Item] = []
        for source in model.sources {
            let folder = source.folder.isEmpty ? "" : "/" + source.folder
            let list = URL(string: "https://huggingface.co/api/models/\(source.repository)/tree/\(source.revision)\(folder)?recursive=true")!
            let (data, response) = try await URLSession.shared.data(from: list)
            try check(response)
            var found: [Item] = []
            for entry in try JSONDecoder().decode([Entry].self, from: data) where entry.type == "file" {
                let path = source.folder.isEmpty ? entry.path : String(entry.path.dropFirst(source.folder.count + 1))
                guard source.items.contains(String(path.prefix { $0 != "/" })) else { continue }
                let url = URL(string: "https://huggingface.co/\(source.repository)/resolve/\(source.revision)/\(entry.path)")!
                found.append(Item(url: url, path: path, size: entry.size, checksum: entry.lfs?.oid ?? entry.oid, isLarge: entry.lfs != nil))
            }
            guard fingerprint(found) == source.fingerprint else { throw ModelDownloadError.damaged }
            items += found
        }

        let files = FileManager.default
        let staging = destination.deletingLastPathComponent().appending(path: ".downloading-\(destination.lastPathComponent)")
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        // Models can always be downloaded again, so they stay out of backups.
        var root = destination.deletingLastPathComponent(), values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)

        let total = items.reduce(0) { $0 + $1.size }
        let free = try staging.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? .max
        guard free > total + 200_000_000 else { throw ModelDownloadError.noSpace(total) }

        var done: Int64 = 0
        for item in items {
            try Task.checkCancellation()
            guard let target = staging.appending(safePath: item.path) else { throw ModelDownloadError.damaged }
            // Files finished before an interruption are kept, so a retry resumes from there.
            if (try? files.attributesOfItem(atPath: target.path)[.size] as? Int64) != item.size {
                let base = done
                let temporary = try await fetch(item.url) { progress(Double(base + $0) / Double(max(total, 1))) }
                defer { try? files.removeItem(at: temporary) }
                try verify(temporary, item)
                try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? files.removeItem(at: target)
                try files.moveItem(at: temporary, to: target)
            }
            done += item.size
            progress(Double(done) / Double(max(total, 1)))
        }
        try? files.removeItem(at: destination)
        try files.moveItem(at: staging, to: destination)
    }

    private static func check(_ response: URLResponse, allowingPartial: Bool = false) throws {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 || (allowingPartial && code == 206) else { throw ModelDownloadError.server(code) }
    }

    private static func verify(_ file: URL, _ item: Item) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        // Large files are listed by SHA-256; small ones by Git's own checksum, which includes the size.
        var hash = SHA256(), gitHash = Insecure.SHA1(), size: Int64 = 0
        gitHash.update(data: Data("blob \(item.size)\0".utf8))
        while let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: 4 << 20) }), !chunk.isEmpty {
            if item.isLarge { hash.update(data: chunk) } else { gitHash.update(data: chunk) }
            size += Int64(chunk.count)
        }
        let digest = item.isLarge ? hex(hash.finalize()) : hex(gitHash.finalize())
        guard size == item.size, item.checksum == digest else { throw ModelDownloadError.damaged }
    }

    private static func fingerprint(_ items: [Item]) -> String {
        hex(SHA256.hash(data: Data(items.map { "\($0.path):\($0.size):\($0.checksum)" }.sorted().joined(separator: "\n").utf8)))
    }

    private static func hex(_ digest: some Sequence<UInt8>) -> String { digest.map { String(format: "%02x", $0) }.joined() }

    /// Survives sleep and dropped connections by resuming from the last byte received.
    static func fetch(_ url: URL, received: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        var resume: Data?, failures = 0
        while true {
            do { return try await attempt(url, resumingFrom: resume, received: received) } catch let error as URLError {
                try Task.checkCancellation()
                let data = error.downloadTaskResumeData
                // Only failures that made no progress count towards giving up.
                failures = data != nil && data != resume ? 1 : failures + 1
                guard failures <= 5 else { throw error }
                resume = data
                try await Task.sleep(for: .seconds(min(2 * failures, 10)))
            }
        }
    }

    private static func attempt(_ url: URL, resumingFrom data: Data?, received: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let delegate = FetchDelegate(received: received)
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.waitsForConnectivity = true
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = data.map(session.downloadTask(withResumeData:)) ?? session.downloadTask(with: url)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { delegate.start(task, $0) }
        } onCancel: { task.cancel() }
    }

    /// All callbacks arrive on the session's own serial queue; `start` runs before the task resumes.
    private final class FetchDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let received: @Sendable (Int64) -> Void
        private var continuation: CheckedContinuation<URL, any Error>?
        private var result: Result<URL, any Error>?

        init(received: @escaping @Sendable (Int64) -> Void) { self.received = received }

        func start(_ task: URLSessionDownloadTask, _ continuation: CheckedContinuation<URL, any Error>) {
            self.continuation = continuation
            task.resume()
        }

        func urlSession(_: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            received(totalBytesWritten)
        }

        func urlSession(_: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            // The system deletes `location` when this method returns.
            result = Result {
                if let response = downloadTask.response { try ModelDownloader.check(response, allowingPartial: true) }
                let kept = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                try FileManager.default.moveItem(at: location, to: kept)
                return kept
            }
        }

        func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            if let error, (error as? URLError)?.code == .cancelled { result = .failure(CancellationError()) } else if let error { result = .failure(error) }
            continuation?.resume(with: result ?? .failure(ModelDownloadError.damaged))
            continuation = nil
        }
    }
}
