import QuartzCore
import UIKit

/// The layer mpv draws into. Both overrides follow MPVKit's example app.
final class MetalLayer: CAMetalLayer {
    /// MoltenVK briefly asks for a 1 by 1 drawable, which causes flicker.
    /// See https://github.com/mpv-player/mpv/pull/13651
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            if newValue.width > 1, newValue.height > 1 {
                super.drawableSize = newValue
            }
        }
    }

    /// HDR only switches on when this is set from the main thread.
    override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            if Thread.isMainThread {
                super.wantsExtendedDynamicRangeContent = newValue
            } else {
                DispatchQueue.main.async {
                    super.wantsExtendedDynamicRangeContent = newValue
                }
            }
        }
    }
}
