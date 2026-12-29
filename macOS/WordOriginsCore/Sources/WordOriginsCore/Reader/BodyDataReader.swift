import Foundation
import zlib

public enum BodyDataError: LocalizedError, Sendable {
    case invalidHeader
    case outOfBounds(offset: Int, length: Int)
    case corruptRecord(offset: Int)
    case decompressionFailed(Int32)
    case invalidUTF8

    public var errorDescription: String? {
        switch self {
        case .invalidHeader: return "Invalid Body.data header."
        case .outOfBounds(let offset, let length): return "Body record at offset \(offset) exceeds file size \(length)."
        case .corruptRecord(let offset): return "Corrupt dictionary body record at offset \(offset)."
        case .decompressionFailed(let code): return "Failed to decompress dictionary entry (zlib code \(code))."
        case .invalidUTF8: return "Dictionary entry did not decode as valid UTF-8."
        }
    }
}

/// Pure-Swift random-access reader for Apple Dictionary Development Kit compression-mode-1 `Body.data`.
/// Reads individual zlib-compressed `<d:entry>` XML records directly via byte offsets stored in `search.sqlite`,
/// requiring zero private CoreServices APIs and zero duplicated dictionary text.
public enum BodyDataReader {
    /// Reads and inflates a single dictionary entry from `bodyDataURL`.
    /// - Parameters:
    ///   - bodyDataURL: Path to `Contents/Resources/Body.data` inside a `.dictionary` bundle.
    ///   - bodyOffset: Byte offset relative to the 64-byte file header (as recorded in `entry_body_list.txt` / `search.sqlite`).
    ///   - expectedRecordSize: Optional total record bytes (`size + 4`) for fast single-read IO.
    public static func readEntryXML(
        from bodyDataURL: URL,
        bodyOffset: Int64,
        expectedRecordSize: Int? = nil
    ) throws -> String {
        let handle = try FileHandle(forReadingFrom: bodyDataURL)
        defer { try? handle.close() }

        let fileOffset = UInt64(64 + bodyOffset)
        try handle.seek(toOffset: fileOffset)

        let recordData: Data
        if let expectedRecordSize, expectedRecordSize >= 12 {
            guard let chunk = try handle.read(upToCount: expectedRecordSize), chunk.count >= 12 else {
                throw BodyDataError.corruptRecord(offset: Int(bodyOffset))
            }
            recordData = chunk
        } else {
            guard let header = try handle.read(upToCount: 12), header.count == 12 else {
                throw BodyDataError.invalidHeader
            }
            let size = Int(readUInt32LE(header, at: 0))
            guard size >= 8 else { throw BodyDataError.corruptRecord(offset: Int(bodyOffset)) }
            guard let payload = try handle.read(upToCount: size - 8), payload.count == size - 8 else {
                throw BodyDataError.corruptRecord(offset: Int(bodyOffset))
            }
            var combined = Data(capacity: 12 + payload.count)
            combined.append(header)
            combined.append(payload)
            recordData = combined
        }

        let size = Int(readUInt32LE(recordData, at: 0))
        let inner = Int(readUInt32LE(recordData, at: 4))
        let uncompressedLength = Int(readUInt32LE(recordData, at: 8))

        guard size == inner + 4, size >= 8, recordData.count >= 4 + size else {
            throw BodyDataError.corruptRecord(offset: Int(bodyOffset))
        }

        let compressedSlice = recordData.subdata(in: 12..<(4 + size))
        let inflated = try inflateZlib(compressedSlice, expectedSize: uncompressedLength)

        guard let xml = String(data: inflated, encoding: .utf8) else {
            throw BodyDataError.invalidUTF8
        }
        return xml
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let b0 = UInt32(data[data.startIndex + offset])
        let b1 = UInt32(data[data.startIndex + offset + 1]) << 8
        let b2 = UInt32(data[data.startIndex + offset + 2]) << 16
        let b3 = UInt32(data[data.startIndex + offset + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    private static func inflateZlib(_ input: Data, expectedSize: Int) throws -> Data {
        var stream = z_stream()
        let initStatus = inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initStatus == Z_OK else {
            throw BodyDataError.decompressionFailed(initStatus)
        }
        defer { inflateEnd(&stream) }

        var output = Data(count: max(expectedSize, 256))
        var totalOut = 0

        try input.withUnsafeBytes { rawIn in
            guard let inBase = rawIn.bindMemory(to: Bytef.self).baseAddress else { return }
            stream.next_in = UnsafeMutablePointer(mutating: inBase)
            stream.avail_in = uInt(input.count)

            while true {
                if totalOut >= output.count {
                    output.count = max(output.count * 2, totalOut + 4096)
                }
                let status: Int32 = output.withUnsafeMutableBytes { rawOut in
                    guard let outBase = rawOut.bindMemory(to: Bytef.self).baseAddress else { return Z_MEM_ERROR }
                    stream.next_out = outBase.advanced(by: totalOut)
                    stream.avail_out = uInt(rawOut.count - totalOut)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                totalOut = Int(stream.total_out)
                if status == Z_STREAM_END {
                    break
                }
                if status != Z_OK {
                    throw BodyDataError.decompressionFailed(status)
                }
            }
        }

        output.count = totalOut
        return output
    }
}
