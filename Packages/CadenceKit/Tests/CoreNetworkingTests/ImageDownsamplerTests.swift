import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import CoreNetworking

final class ImageDownsamplerTests: XCTestCase {
    /// A plain generated square (no bundled art needed) — only its pixel dimensions matter.
    private func makeJPEGData(width: Int, height: Int) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        )
        context.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cgImage = try XCTUnwrap(context.makeImage())

        let mutableData = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(mutableData, UTType.jpeg.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return mutableData as Data
    }

    private func pixelSize(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            return nil
        }
        return (width, height)
    }

    func testDownsampleShrinksALargeSquareToTheTargetMaxPixelSize() throws {
        let original = try makeJPEGData(width: 800, height: 800)

        let downsampled = try XCTUnwrap(ImageDownsampler.downsample(data: original, maxPixelSize: 200))

        let size = try XCTUnwrap(pixelSize(of: downsampled))
        XCTAssertLessThanOrEqual(max(size.width, size.height), 200)
        XCTAssertLessThan(downsampled.count, original.count)
    }

    func testDownsampleLeavesAnAlreadySmallImageAtOrBelowTheTarget() throws {
        let original = try makeJPEGData(width: 100, height: 100)

        let downsampled = try XCTUnwrap(ImageDownsampler.downsample(data: original, maxPixelSize: 200))

        let size = try XCTUnwrap(pixelSize(of: downsampled))
        XCTAssertLessThanOrEqual(max(size.width, size.height), 200)
    }
}
