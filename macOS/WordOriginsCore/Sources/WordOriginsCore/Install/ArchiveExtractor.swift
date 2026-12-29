import AppleArchive
import Compression
import CryptoKit
import Foundation
import System

public enum ArchiveError: LocalizedError, Sendable {
    case checksumMismatch(expected: String, actual: String)
    case failedToOpenArchive(URL)
    case extractionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .checksumMismatch(let expected, let actual):
            return "Download verification failed (expected \(expected.prefix(12))…, got \(actual.prefix(12))…)."
        case .failedToOpenArchive(let url):
            return "Could not open downloaded archive at \(url.lastPathComponent)."
        case .extractionFailed(let detail):
            return "Could not extract dictionary pack: \(detail)"
        }
    }
}

/// In-process SHA-256 verifier and AppleArchive (`.aar`) LZFSE extractor.
/// Uses only public Apple SDK frameworks with zero subprocesses.
public enum ArchiveExtractor {
    public static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = try? handle.read(upToCount: 1_048_576)
            guard let chunk, !chunk.isEmpty else { return false }
            hasher.update(data: chunk)
            return true
        }) {}

        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func verifySHA256(of fileURL: URL, expectedHex: String) throws {
        let actual = try sha256Hex(of: fileURL)
        if actual.lowercased() != expectedHex.lowercased() {
            throw ArchiveError.checksumMismatch(expected: expectedHex.lowercased(), actual: actual)
        }
    }

    /// Extracts an `.aar` Apple Archive into `destinationDirectory` in-process.
    public static func extractAppleArchive(at archiveURL: URL, to destinationDirectory: URL) throws {
        try FileManager.default.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)

        let srcPath = FilePath(archiveURL.path)
        let dstPath = FilePath(destinationDirectory.path)

        guard let readStream = ArchiveByteStream.fileStream(
            path: srcPath,
            mode: .readOnly,
            options: [],
            permissions: FilePermissions(rawValue: 0o644)
        ) else {
            throw ArchiveError.failedToOpenArchive(archiveURL)
        }
        defer { try? readStream.close() }

        guard let decompressStream = ArchiveByteStream.decompressionStream(readingFrom: readStream) else {
            throw ArchiveError.extractionFailed("Unable to create decompression stream.")
        }
        defer { try? decompressStream.close() }

        guard let decodeStream = ArchiveStream.decodeStream(readingFrom: decompressStream) else {
            throw ArchiveError.extractionFailed("Unable to create decode stream.")
        }
        defer { try? decodeStream.close() }

        guard let extractStream = ArchiveStream.extractStream(
            extractingTo: dstPath,
            flags: [.ignoreOperationNotPermitted]
        ) else {
            throw ArchiveError.extractionFailed("Unable to create extract stream.")
        }
        defer { try? extractStream.close() }

        _ = try ArchiveStream.process(readingFrom: decodeStream, writingTo: extractStream)
    }

    /// Creates an LZFSE `.aar` archive from `sourceDirectory` (preserving its directory name if `wrapRoot` is true).
    public static func createAppleArchive(
        fromDirectory sourceDirectory: URL,
        to archiveURL: URL
    ) throws {
        if FileManager.default.fileExists(atPath: archiveURL.path) {
            try FileManager.default.removeItem(at: archiveURL)
        }
        let parentDir = sourceDirectory.deletingLastPathComponent()
        let folderName = sourceDirectory.lastPathComponent

        let stagingParent = FileManager.default.temporaryDirectory
            .appendingPathComponent("wo-aar-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingParent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stagingParent) }

        let stagedCopy = stagingParent.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.copyItem(at: parentDir.appendingPathComponent(folderName), to: stagedCopy)

        guard let writeStream = ArchiveByteStream.fileStream(
            path: FilePath(archiveURL.path),
            mode: .writeOnly,
            options: [.create, .truncate],
            permissions: FilePermissions(rawValue: 0o644)
        ) else {
            throw ArchiveError.failedToOpenArchive(archiveURL)
        }
        defer { try? writeStream.close() }

        guard let compressStream = ArchiveByteStream.compressionStream(
            using: .lzfse,
            writingTo: writeStream
        ) else {
            throw ArchiveError.extractionFailed("Unable to create LZFSE compression stream.")
        }
        defer { try? compressStream.close() }

        guard let encodeStream = ArchiveStream.encodeStream(writingTo: compressStream) else {
            throw ArchiveError.extractionFailed("Unable to create encode stream.")
        }
        defer { try? encodeStream.close() }

        guard let keySet = ArchiveHeader.FieldKeySet("TYP,PAT,LNK,DEV,DAT,UID,GID,MOD,FLG,MTM,BTM,CTM") else {
            throw ArchiveError.extractionFailed("Invalid archive key set.")
        }
        try encodeStream.writeDirectoryContents(
            archiveFrom: FilePath(stagingParent.path),
            keySet: keySet
        )
    }
}
