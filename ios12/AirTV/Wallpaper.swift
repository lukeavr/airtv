import CoreImage
import ImageIO
import UIKit

/// The picture behind the screens. A frosted copy for dark and one for light are made once, when it is chosen.
enum Wallpaper {
    private static let folder = URL.airTV.adding(path: "Background", isFolder: true)
    private static func file(_ name: String) -> URL { folder.adding(path: "\(name).jpg") }
    private static let largest = 2048
    /// Blurred pictures need no more, and this iPad has little memory.
    private static let frostedSize = 1024

    /// The one for the look in use. It stays in memory, because every screen shows it.
    private static var shown: (isDark: Bool, image: UIImage)?

    /// Every row asks this, so the disk is asked only once.
    private(set) static var isOn = FileManager.default.fileExists(atPath: file("image").path)
    static var original: Data? { try? Data(contentsOf: file("image")) }

    static var frosted: UIImage? {
        if let shown, shown.isDark == Theme.isDark { return shown.image }
        shown = UIImage(contentsOfFile: file(Theme.isDark ? "dark" : "light").path).map { (Theme.isDark, $0) }
        return shown?.image
    }

    /// Keeps a picture and frosts it, in the background. `done` hears whether it could be read.
    static func use(_ picture: Data, done: @escaping (Bool) -> Void) {
        let level = Options.frost
        Work.run({ save(picture, level) }) { isRight in
            shown = nil
            if isRight { isOn = true }
            done(isRight)
        }
    }

    /// After another choice of how strong the frosting is.
    static func frostAgain(done: @escaping () -> Void) {
        guard let original else { return done() }
        use(original) { _ in done() }
    }

    static func remove() {
        (shown, isOn) = (nil, false)
        try? FileManager.default.removeItem(at: folder)
    }

    private static func save(_ picture: Data, _ level: FrostLevel) -> Bool {
        guard let source = CGImageSourceCreateWithData(picture as CFData, nil), let small = scaled(source, to: frostedSize), let pixels = pixels(of: small) else { return false }
        let plan = FrostPlan(pixels: pixels, width: side, level: level)
        let input = CIImage(cgImage: small)
        let blurred = input.clampedToExtent().applyingGaussianBlur(sigma: Double(min(small.width, small.height)) * level.blurShare).cropped(to: input.extent)
        guard let frosted = CIContext().createCGImage(blurred, from: input.extent), let dark = tinted(frosted, .black, plan.darkTint), let light = tinted(frosted, .white, plan.lightTint),
              let large = scaled(source, to: largest).flatMap({ UIImage(cgImage: $0).jpegData(compressionQuality: 0.85) }) else { return false }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (name, data) in [("dark", dark), ("light", light), ("image", large)] { try data.write(to: file(name), options: .atomic) }
            return true
        } catch { return false }
    }

    private static func scaled(_ source: CGImageSource, to size: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: size,
        ] as CFDictionary)
    }

    private static func tinted(_ image: CGImage, _ colour: UIColor, _ share: Double) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        (format.scale, format.opaque) = (1, true)
        let area = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        return UIGraphicsImageRenderer(size: area.size, format: format).image { context in
            UIImage(cgImage: image).draw(in: area)
            colour.withAlphaComponent(CGFloat(share)).setFill()
            context.fill(area, blendMode: .normal)
        }.jpegData(compressionQuality: 0.9)
    }

    private static let side = 64

    /// The picture shrunk to 64 × 64 pixels, from which the tint is worked out.
    private static func pixels(of image: CGImage) -> [RGBColor]? {
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let isDrawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard isDrawn else { return nil }
        return stride(from: 0, to: bytes.count, by: 4).map { RGBColor(red: Double(bytes[$0]) / 255, green: Double(bytes[$0 + 1]) / 255, blue: Double(bytes[$0 + 2]) / 255) }
    }

    // MARK: Behind a screen

    static func view() -> UIView {
        let view = UIImageView(image: frosted)
        (view.contentMode, view.clipsToBounds, view.backgroundColor) = (.scaleAspectFill, true, Theme.background)
        return view
    }

    // MARK: Choosing one

    private static var picker: Picker?

    static func pick(on page: UIViewController, from source: UIView) {
        let chooser = UIImagePickerController()
        chooser.sourceType = .photoLibrary
        let picker = Picker { picture in
            self.picker = nil
            guard let picture else { return }
            use(picture) { isRight in if isRight { Change.look.post() } else { page.tell("This picture could not be used") } }
        }
        self.picker = picker
        chooser.delegate = picker
        chooser.modalPresentationStyle = .popover
        chooser.popoverPresentationController?.sourceView = source
        chooser.popoverPresentationController?.sourceRect = source.bounds
        page.show(chooser)
    }

    private final class Picker: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let done: (Data?) -> Void
        init(_ done: @escaping (Data?) -> Void) { self.done = done }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            let data = (info[.imageURL] as? URL).flatMap { try? Data(contentsOf: $0) } ?? (info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.9)
            picker.dismiss(animated: true) { self.done(data) }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { picker.dismiss(animated: true) { self.done(nil) } }
    }
}

extension UIView {
    /// Puts the wallpaper, or the plain background, behind what is in this view.
    func dress() {
        backgroundColor = Theme.background
        guard Wallpaper.isOn else { return }
        let picture = Wallpaper.view()
        if let table = self as? UITableView { return table.backgroundView = picture }
        picture.frame = bounds
        picture.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        insertSubview(picture, at: 0)
    }
}
