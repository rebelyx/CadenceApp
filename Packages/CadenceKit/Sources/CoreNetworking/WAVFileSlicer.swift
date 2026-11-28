import CoreDomain
import Foundation

/// Parses the RIFF/WAVE chunk structure to find `fmt `/`data` rather than assuming the
/// textbook 44-byte header — `fmt ` can be a different size (e.g. WAVE_FORMAT_EXTENSIBLE).
enum WAVFileSlicer {
    struct Format {
        let sampleRate: Double
        let channelCount: UInt32
        let bitsPerSample: UInt32
        let dataOffset: Int
        let dataSize: Int

        var bytesPerFrame: Int { Int(channelCount) * Int(bitsPerSample / 8) }
    }

    enum ParsingError: Error {
        case notARIFFWaveFile
        case missingFormatChunk
        case missingDataChunk
    }

    static func parseFormat(fileURL: URL) throws -> Format {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        guard let riffHeader = try handle.read(upToCount: 12), riffHeader.count == 12,
              riffHeader[riffHeader.startIndex..<riffHeader.startIndex + 4].elementsEqual(Array("RIFF".utf8)),
              riffHeader[riffHeader.startIndex + 8..<riffHeader.startIndex + 12].elementsEqual(Array("WAVE".utf8))
        else {
            throw ParsingError.notARIFFWaveFile
        }

        var sampleRate: Double?
        var channelCount: UInt32?
        var bitsPerSample: UInt32?
        var dataOffset: Int?
        var dataSize: Int?
        var position = 12

        while dataOffset == nil {
            guard let chunkHeader = try handle.read(upToCount: 8), chunkHeader.count == 8 else { break }
            let chunkID = String(decoding: chunkHeader[chunkHeader.startIndex..<chunkHeader.startIndex + 4], as: UTF8.self)
            let chunkSize = Int(readUInt32LE(chunkHeader, at: 4))

            switch chunkID {
            case "fmt ":
                guard let body = try handle.read(upToCount: chunkSize), body.count >= 16 else {
                    throw ParsingError.missingFormatChunk
                }
                channelCount = UInt32(readUInt16LE(body, at: 2))
                sampleRate = Double(readUInt32LE(body, at: 4))
                bitsPerSample = UInt32(readUInt16LE(body, at: 14))
            case "data":
                dataOffset = position + 8
                dataSize = chunkSize
            default:
                _ = try handle.read(upToCount: chunkSize)
            }
            position += 8 + chunkSize + (chunkSize % 2) // chunks are word-aligned
        }

        guard let sampleRate, let channelCount, let bitsPerSample else { throw ParsingError.missingFormatChunk }
        guard let dataOffset, let dataSize else { throw ParsingError.missingDataChunk }
        return Format(sampleRate: sampleRate, channelCount: channelCount, bitsPerSample: bitsPerSample, dataOffset: dataOffset, dataSize: dataSize)
    }

    static func descriptor(for format: Format, chunkDuration: TimeInterval) -> StreamDescriptor {
        let totalFrames = Int64(format.dataSize / format.bytesPerFrame)
        let framesPerChunk = max(1, Int64(format.sampleRate * chunkDuration))
        return StreamDescriptor(
            sampleRate: format.sampleRate,
            channelCount: format.channelCount,
            bitsPerSample: format.bitsPerSample,
            totalFrameCount: totalFrames,
            framesPerChunk: framesPerChunk
        )
    }

    static func readChunk(fileURL: URL, format: Format, frameRange: Range<Int64>) throws -> Data {
        let byteOffset = format.dataOffset + Int(frameRange.lowerBound) * format.bytesPerFrame
        let byteLength = Int(frameRange.count) * format.bytesPerFrame
        guard byteLength > 0 else { return Data() }
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(byteOffset))
        return try handle.read(upToCount: byteLength) ?? Data()
    }

    // Foundation's `load(as:)` needs aligned memory Data doesn't guarantee for arbitrary
    // slices — reconstruct integers byte-by-byte instead.
    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        return UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        var value: UInt32 = 0
        for i in 0..<4 {
            value |= UInt32(data[base + i]) << (8 * i)
        }
        return value
    }
}
