import CoreImage
import ImageIO
import UIKit

/// Blurs and measures pictures. Nothing here touches the screen, so it runs away from the main thread.
enum Frosting {
    static let sample = 64

    static func scaled(_ source: CGImageSource, to side: Double) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ] as CFDictionary)
    }

    /// `share` is the blur, as a share of the shorter side.
    static func blurred(_ image: CGImage, share: Double) -> UIImage? {
        let input = CIImage(cgImage: image)
        let output = input.clampedToExtent().applyingGaussianBlur(sigma: Double(min(image.width, image.height)) * share).cropped(to: input.extent)
        return CIContext().createCGImage(output, from: input.extent).map { UIImage(cgImage: $0) }
    }

    /// The picture shrunk to 64 × 64 pixels.
    static func pixels(of image: CGImage) -> [RGBColor]? {
        var bytes = [UInt8](repeating: 0, count: sample * sample * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
                data: buffer.baseAddress, width: sample, height: sample, bitsPerComponent: 8, bytesPerRow: sample * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: sample, height: sample))
            return true
        }
        guard drawn else { return nil }
        return stride(from: 0, to: bytes.count, by: 4).map {
            RGBColor(red: Double(bytes[$0]) / 255, green: Double(bytes[$0 + 1]) / 255, blue: Double(bytes[$0 + 2]) / 255)
        }
    }

    /// A title's picture, frosted and darkened until white text is easy to read on it.
    static func dark(_ picture: UIImage) -> UIImage? {
        guard let image = picture.cgImage, let blurred = blurred(image, share: FrostLevel.strong.blurShare), let pixels = pixels(of: image) else { return nil }
        let tint = FrostPlan(pixels: pixels, width: sample, level: .strong).darkTint
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: image.width, height: image.height)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            blurred.draw(in: CGRect(origin: .zero, size: size))
            UIColor.black.withAlphaComponent(tint).setFill()
            context.fill(CGRect(origin: .zero, size: size), blendMode: .normal)
        }
    }
}
