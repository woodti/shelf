import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ShelfCore

@Suite("ImageOptimizer Tests")
struct ImageOptimizerTests {
    private func makeTestPNG(width: Int, height: Int, withFakeGPS: Bool = false) -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        for y in stride(from: 0, to: height, by: 16) {
            for x in stride(from: 0, to: width, by: 16) {
                let r = CGFloat((x * 7 + y * 3) % 255) / 255.0
                let g = CGFloat((x * 13 + y * 5) % 255) / 255.0
                let b = CGFloat((x * 17 + y * 11) % 255) / 255.0
                ctx.setFillColor(red: r, green: g, blue: b, alpha: 1.0)
                ctx.fill(CGRect(x: x, y: y, width: 16, height: 16))
            }
        }
        let image = ctx.makeImage()!
        let mutable = NSMutableData()
        let dest = CGImageDestinationCreateWithData(mutable, UTType.png.identifier as CFString, 1, nil)!
        var props: [CFString: Any] = [:]
        if withFakeGPS {
            props[kCGImagePropertyGPSDictionary] = [
                kCGImagePropertyGPSLatitude: 30.2741,
                kCGImagePropertyGPSLongitude: 120.1551,
            ]
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        CGImageDestinationFinalize(dest)
        return mutable as Data
    }

    @Test("Resizes oversized image to maxEdge without upscaling small images")
    func resizeAndNoUpscale() {
        let largePNG = makeTestPNG(width: 1600, height: 800)
        let config = OptimizationConfig(enabled: true, outputFormat: .jpeg, quality: 0.85, maxEdge: 800)
        let out = ImageOptimizer.optimize(data: largePNG, originalFileName: "banner.png", config: config)
        #expect(out.width == 800)
        #expect(out.height == 400)
        #expect(out.fileExtension == "jpg")
        #expect(out.mimeType == "image/jpeg")

        let smallPNG = makeTestPNG(width: 300, height: 200)
        let smallOut = ImageOptimizer.optimize(data: smallPNG, originalFileName: "icon.png", config: config)
        #expect(smallOut.width == 300)
        #expect(smallOut.height == 200)
    }

    @Test("Converts to native AVIF and respects maxFileSizeKB target")
    func avifAndTargetBudget() {
        let largePNG = makeTestPNG(width: 1200, height: 800)
        let config = OptimizationConfig(
            enabled: true,
            outputFormat: .avif,
            quality: 0.85,
            maxEdge: 1200,
            maxFileSizeKB: 40,
            stripMetadata: true
        )
        let out = ImageOptimizer.optimize(data: largePNG, originalFileName: "hero.png", config: config)
        #expect(out.fileExtension == "avif")
        #expect(out.mimeType == "image/avif")
        #expect(out.optimizedBytes <= 40 * 1024)
        #expect(out.optimizedBytes < largePNG.count)
    }

    @Test("Strips GPS metadata when stripMetadata is enabled")
    func stripsGPSMetadata() throws {
        let pngWithGPS = makeTestPNG(width: 400, height: 300, withFakeGPS: true)
        let config = OptimizationConfig(enabled: true, outputFormat: .jpeg, quality: 0.85, maxEdge: nil, stripMetadata: true)
        let out = ImageOptimizer.optimize(data: pngWithGPS, originalFileName: "photo.png", config: config)
        let src = try #require(CGImageSourceCreateWithData(out.data as CFData, nil))
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        #expect(props?[kCGImagePropertyGPSDictionary] == nil)
    }

    @Test("SVG vector files pass through untouched")
    func svgPassthrough() {
        let svg = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\"><circle cx=\"12\" cy=\"12\" r=\"10\"/></svg>".utf8)
        let out = ImageOptimizer.optimize(data: svg, originalFileName: "logo.svg", config: .websitePerformance)
        #expect(out.data == svg)
        #expect(out.fileExtension == "svg")
        #expect(out.mimeType == "image/svg+xml")
        #expect(out.wasOptimized == false)
    }
}
