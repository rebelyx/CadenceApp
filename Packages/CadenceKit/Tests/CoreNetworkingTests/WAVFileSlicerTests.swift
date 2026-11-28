import CoreDomain
import Foundation
import XCTest
@testable import CoreNetworking

final class WAVFileSlicerTests: XCTestCase {
    private func fixtureURL() throws -> URL {
        try XCTUnwrap(Bundle.module.url(forResource: "tiny", withExtension: "wav"))
    }

    func testParseFormatReadsKnownFixtureValues() throws {
        let format = try WAVFileSlicer.parseFormat(fileURL: fixtureURL())
        XCTAssertEqual(format.sampleRate, 8000)
        XCTAssertEqual(format.channelCount, 1)
        XCTAssertEqual(format.bitsPerSample, 16)
        XCTAssertEqual(format.dataSize, 48_000)
    }

    func testDescriptorSlicesIntoExactOneSecondChunks() throws {
        let format = try WAVFileSlicer.parseFormat(fileURL: fixtureURL())
        let descriptor = WAVFileSlicer.descriptor(for: format, chunkDuration: 1.0)
        XCTAssertEqual(descriptor.totalFrameCount, 24_000)
        XCTAssertEqual(descriptor.framesPerChunk, 8_000)
        XCTAssertEqual(descriptor.chunkCount, 3)
    }

    func testChunksConcatenateBackToTheWholeDataSection() throws {
        let url = try fixtureURL()
        let format = try WAVFileSlicer.parseFormat(fileURL: url)
        let descriptor = WAVFileSlicer.descriptor(for: format, chunkDuration: 1.0)

        var reassembled = Data()
        for index in 0..<descriptor.chunkCount {
            let frameRange = descriptor.frameRange(forChunk: index)
            let chunk = try WAVFileSlicer.readChunk(fileURL: url, format: format, frameRange: frameRange)
            XCTAssertEqual(chunk.count, format.bytesPerFrame * frameRange.count)
            reassembled.append(chunk)
        }

        let wholeFile = try Data(contentsOf: url)
        XCTAssertEqual(reassembled, wholeFile.suffix(format.dataSize))
    }
}
