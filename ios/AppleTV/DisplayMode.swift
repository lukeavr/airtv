import AVKit
import UIKit

/// Asks the TV for the video's own frame rate and HDR, when Match Content is on in the Apple TV's settings.
@MainActor
enum DisplayMode {
    private static var asked = ""
    /// Some TVs take a few seconds to show a picture again.
    private static let limit = 6.0

    private static var manager: AVDisplayManager? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first else { return nil }
        // AVKit adds this to every window. Asking a window without it would end the app, and a video can do without a change of the TV.
        guard window.responds(to: #selector(getter: UIWindow.avDisplayManager)) else {
            EventLog.shared.add("Picture: the TV cannot be asked, AVKit is missing")
            return nil
        }
        return window.avDisplayManager
    }

    /// Whether the TV has to change for this video.
    static func differs(_ rate: Double, _ gamma: String) -> Bool { rate > 0 && !gamma.isEmpty && name(rate, gamma) != asked }

    private static func name(_ rate: Double, _ gamma: String) -> String { "\(Int((rate * 1000).rounded())) \(["pq", "hlg"].contains(gamma) ? gamma : "sdr")" }

    /// Changes the TV, and waits until its picture is back.
    static func match(rate: Double, gamma: String) async {
        guard differs(rate, gamma) else { return }
        asked = name(rate, gamma)
        guard let manager, manager.isDisplayCriteriaMatchingEnabled, let description = description(gamma) else { return }
        manager.preferredDisplayCriteria = AVDisplayCriteria(refreshRate: Float(rate), formatDescription: description)
        let end = Date.now.addingTimeInterval(limit)
        // The change begins a moment after it was asked for, or not at all.
        try? await Task.sleep(for: .milliseconds(250))
        while manager.isDisplayModeSwitchInProgress, Date.now < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
        EventLog.shared.add("Picture: asked the TV for \(asked)")
    }

    /// Gives the TV back to the rest of tvOS.
    static func reset() {
        guard !asked.isEmpty else { return }
        asked = ""
        manager?.preferredDisplayCriteria = nil
    }

    private static func description(_ gamma: String) -> CMFormatDescription? {
        let isWide = gamma == "pq" || gamma == "hlg"
        let transfer = switch gamma {
        case "pq": kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ
        case "hlg": kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG
        default: kCMFormatDescriptionTransferFunction_ITU_R_709_2
        }
        let extensions: [CFString: Any] = [
            kCMFormatDescriptionExtension_ColorPrimaries: isWide ? kCMFormatDescriptionColorPrimaries_ITU_R_2020 : kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
            kCMFormatDescriptionExtension_TransferFunction: transfer,
            kCMFormatDescriptionExtension_YCbCrMatrix: isWide ? kCMFormatDescriptionYCbCrMatrix_ITU_R_2020 : kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2,
        ]
        var made: CMFormatDescription?
        CMVideoFormatDescriptionCreate(
            allocator: nil, codecType: kCMVideoCodecType_HEVC, width: isWide ? 3840 : 1920, height: isWide ? 2160 : 1080,
            extensions: extensions as CFDictionary, formatDescriptionOut: &made
        )
        return made
    }
}
