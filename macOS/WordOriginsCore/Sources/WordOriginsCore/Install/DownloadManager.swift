import Foundation

public struct DownloadProgress: Sendable {
    public let packId: String
    public let fractionCompleted: Double
    public let bytesReceived: Int64
    public let totalBytes: Int64
}

public enum DownloadManagerError: LocalizedError, Sendable {
    case invalidDownloadURL(String)
    case httpStatus(Int)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidDownloadURL(let url): return "Invalid pack download URL: \(url)"
        case .httpStatus(let code):
            if code == 404 {
                return "This language pack hasn't been published to the configured catalog URL yet. Publish a GitHub Release via the Actions workflow or update the Catalog Feed URL in Settings."
            }
            return "Download failed with HTTP status \(code)."
        case .cancelled: return "Download was cancelled."
        }
    }
}

/// Downloads `.aar` pack archives with live progress tracking and cancellation support.
/// Handles both remote HTTPS URLs and local `file://` URLs for dev feeds.
public final class PackDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let downloadsDirectory: URL
    private let lock = NSLock()
    private var session: URLSession!

    private struct ActiveTask {
        let packId: String
        let expectedBytes: Int64
        let onProgress: @Sendable (DownloadProgress) -> Void
        let continuation: CheckedContinuation<URL, Error>
    }

    private var tasksByID: [Int: ActiveTask] = [:]
    private var taskByPackID: [String: URLSessionDownloadTask] = [:]

    public init(downloadsDirectory: URL) {
        self.downloadsDirectory = downloadsDirectory
        super.init()
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        config.httpMaximumConnectionsPerHost = 2
        self.session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    public func download(
        pack: LanguagePack,
        onProgress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> URL {
        guard let url = URL(string: pack.downloadUrl) else {
            throw DownloadManagerError.invalidDownloadURL(pack.downloadUrl)
        }
        try FileManager.default.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
        let destURL = downloadsDirectory.appendingPathComponent("\(pack.id)-\(UUID().uuidString).aar")

        if url.isFileURL {
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? pack.downloadBytes
            onProgress(DownloadProgress(packId: pack.id, fractionCompleted: 0.5, bytesReceived: size / 2, totalBytes: size))
            try FileManager.default.copyItem(at: url, to: destURL)
            onProgress(DownloadProgress(packId: pack.id, fractionCompleted: 1.0, bytesReceived: size, totalBytes: size))
            return destURL
        }

        return try await withCheckedThrowingContinuation { continuation in
            let task = session.downloadTask(with: url)
            lock.lock()
            tasksByID[task.taskIdentifier] = ActiveTask(
                packId: pack.id,
                expectedBytes: pack.downloadBytes,
                onProgress: onProgress,
                continuation: continuation
            )
            taskByPackID[pack.id] = task
            lock.unlock()
            task.resume()
        }
    }

    public func cancel(packId: String) {
        lock.lock()
        let task = taskByPackID[packId]
        lock.unlock()
        task?.cancel()
    }

    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        lock.lock()
        let active = tasksByID[downloadTask.taskIdentifier]
        lock.unlock()
        guard let active else { return }

        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : max(active.expectedBytes, totalBytesWritten)
        let fraction = total > 0 ? min(1.0, max(0.0, Double(totalBytesWritten) / Double(total))) : 0
        active.onProgress(
            DownloadProgress(
                packId: active.packId,
                fractionCompleted: fraction,
                bytesReceived: totalBytesWritten,
                totalBytes: total
            )
        )
    }

    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        lock.lock()
        let active = tasksByID.removeValue(forKey: downloadTask.taskIdentifier)
        if let active {
            taskByPackID.removeValue(forKey: active.packId)
        }
        lock.unlock()
        guard let active else { return }

        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            active.continuation.resume(throwing: DownloadManagerError.httpStatus(http.statusCode))
            return
        }

        do {
            try FileManager.default.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
            let destURL = downloadsDirectory.appendingPathComponent("\(active.packId)-\(UUID().uuidString).aar")
            try FileManager.default.moveItem(at: location, to: destURL)
            active.continuation.resume(returning: destURL)
        } catch {
            active.continuation.resume(throwing: error)
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        lock.lock()
        let active = tasksByID.removeValue(forKey: task.taskIdentifier)
        if let active {
            taskByPackID.removeValue(forKey: active.packId)
        }
        lock.unlock()
        guard let active else { return }

        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            active.continuation.resume(throwing: DownloadManagerError.cancelled)
        } else {
            active.continuation.resume(throwing: error)
        }
    }
}
