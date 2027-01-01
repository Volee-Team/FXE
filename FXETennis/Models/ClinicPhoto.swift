//
//  ClinicPhoto.swift
//  FXETennis
//
//  A picture made small enough for the message board, and read back from it
//  (Tara, 2026-11-23: "able to add pictures to the message board for a
//  clinic"). The server takes JPEG up to 1 MB and removes every profile and
//  tag (20261202000001), so the picture is turned upright and put in plain
//  sRGB here: a rotation tag or a P3 profile would not survive the upload.
//
//  Nothing here touches the main actor; callers run it off it.
//

import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ClinicPhoto {
    static let longSide = 1600
    /// Under the bucket's 1,048,576, with room to spare.
    static let mostBytes = 1_000_000

    /// Any picture the phone can read, as a JPEG no longer than `longSide`
    /// and no heavier than `mostBytes`: lower quality first, then smaller.
    /// Nil when it is not a picture.
    static func jpeg(from original: Data, longSide: Int = longSide, mostBytes: Int = mostBytes) -> Data? {
        autoreleasepool {
            guard let upright = image(from: original, longSide: longSide) else { return nil }
            var scale = 1.0
            while scale > 0.1 {
                guard let flat = plain(upright, scale: scale) else { return nil }
                for quality in [0.8, 0.6, 0.4] {
                    if let data = encoded(flat, quality: quality), data.count <= mostBytes { return data }
                }
                scale *= 0.75
            }
            return nil
        }
    }

    /// The picture, upright, no longer than `longSide` and never made bigger.
    /// ImageIO reads it at that size, so a 48-megapixel photo is never whole
    /// in memory.
    static func image(from data: Data, longSide: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: longSide,
        ] as CFDictionary)
    }

    /// Redrawn in sRGB on white (a PNG's clear parts would turn black).
    private static func plain(_ image: CGImage, scale: Double) -> CGImage? {
        let box = CGRect(x: 0, y: 0, width: max(1, (Double(image.width) * scale).rounded()),
                         height: max(1, (Double(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(box.width), height: Int(box.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(box)
        context.interpolationQuality = .high
        context.draw(image, in: box)
        return context.makeImage()
    }

    private static func encoded(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }
}
