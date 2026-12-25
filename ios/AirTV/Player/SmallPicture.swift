import Accelerate
import AVFoundation
import Libmpv

/// Draws the video for picture in picture. iOS shows only Apple's own video layer there, which mpv cannot draw into.
/// So mpv makes each picture in memory, with the subtitles on it, and this passes the pictures on.
final class SmallPicture {
    private let output: AVSampleBufferVideoRenderer
    private let queue = DispatchQueue(label: "app.airtv.small", qos: .userInteractive)
    private var context: OpaquePointer?
    private var pool: (width: Int, height: Int, pool: CVPixelBufferPool)?
    private var size = (width: 960, height: 540)
    private var drawTime = 0.0
    private var firstPicture: (() -> Void)?
    private var count = 0

    /// Large enough for the widest window on an iPad, and small enough to make without the graphics chip.
    private static let longSide = 960.0

    init(output: AVSampleBufferVideoRenderer) { self.output = output }

    /// Call once, after mpv has started. mpv uses it whenever its output is `libmpv`.
    func attach(to mpv: OpaquePointer) -> Bool {
        let made = MPV_RENDER_API_TYPE_SW.withCString { type in
            var parameters = [
                mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: UnsafeMutableRawPointer(mutating: type)),
                mpv_render_param(),
            ]
            return mpv_render_context_create(&context, mpv, &parameters)
        }
        guard made >= 0 else { return false }
        mpv_render_context_set_update_callback(context, { pointer in
            guard let pointer else { return }
            let picture = Unmanaged<SmallPicture>.fromOpaque(pointer).takeUnretainedValue()
            picture.queue.async { picture.draw() }
        }, Unmanaged.passUnretained(self).toOpaque())
        return true
    }

    /// Prepares for a video of this shape. `firstPicture` is called when its first picture is ready.
    func begin(aspect: Double, firstPicture: @escaping () -> Void) {
        queue.async {
            self.size = Self.size(aspect)
            (self.count, self.drawTime) = (0, 0)
            self.firstPicture = firstPicture
        }
    }

    /// The pictures drawn since `begin`, and the average time each took, in milliseconds.
    func result() -> (count: Int, milliseconds: Double) {
        queue.sync { (count, count > 0 ? drawTime / Double(count) * 1000 : 0) }
    }

    /// Shows one picture before the small window opens, so that it does not open empty. Without data, the picture is black.
    func show(_ data: UnsafeRawPointer?, width: Int, height: Int, stride: Int) {
        let aspect = Double(width) / Double(max(1, height))
        queue.sync {
            size = Self.size(aspect)
            guard let buffer = nextBuffer() else { return }
            CVPixelBufferLockBaseAddress(buffer, [])
            var target = Self.image(buffer)
            if let data {
                var source = vImage_Buffer(
                    data: UnsafeMutableRawPointer(mutating: data), height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: stride
                )
                vImageScale_ARGB8888(&source, &target, nil, vImage_Flags(kvImageNoFlags))
            } else {
                memset(target.data, 0, target.rowBytes * Int(target.height))
            }
            finish(&target, buffer)
        }
    }

    private func draw() {
        guard let context, mpv_render_context_update(context) & UInt64(MPV_RENDER_UPDATE_FRAME.rawValue) != 0, let buffer = nextBuffer() else { return }
        let started = Self.workTime
        CVPixelBufferLockBaseAddress(buffer, [])
        var target = Self.image(buffer)
        var dimensions = [Int32(size.width), Int32(size.height)]
        var stride = target.rowBytes
        let result = "bgr0".withCString { format in
            dimensions.withUnsafeMutableBufferPointer { dimensions in
                withUnsafeMutablePointer(to: &stride) { stride in
                    var parameters = [
                        mpv_render_param(type: MPV_RENDER_PARAM_SW_SIZE, data: UnsafeMutableRawPointer(dimensions.baseAddress)),
                        mpv_render_param(type: MPV_RENDER_PARAM_SW_FORMAT, data: UnsafeMutableRawPointer(mutating: format)),
                        mpv_render_param(type: MPV_RENDER_PARAM_SW_STRIDE, data: UnsafeMutableRawPointer(stride)),
                        mpv_render_param(type: MPV_RENDER_PARAM_SW_POINTER, data: target.data),
                        mpv_render_param(),
                    ]
                    // Returns at the moment the picture should be shown.
                    return mpv_render_context_render(context, &parameters)
                }
            }
        }
        guard result >= 0 else {
            CVPixelBufferUnlockBaseAddress(buffer, [])
            return
        }
        finish(&target, buffer)
        count += 1
        drawTime += Self.workTime - started
        firstPicture?()
        firstPicture = nil
    }

    /// mpv leaves the fourth byte of each pixel empty, which iOS would read as fully transparent.
    private func finish(_ target: inout vImage_Buffer, _ buffer: CVPixelBuffer) {
        var copy = target
        vImageOverwriteChannelsWithScalar_ARGB8888(255, &copy, &target, 0x1, vImage_Flags(kvImageNoFlags))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        guard let sample = Self.sample(buffer) else { return }
        if output.status == .failed { output.flush() }
        output.enqueue(sample)
    }

    private func nextBuffer() -> CVPixelBuffer? {
        if pool?.width != size.width || pool?.height != size.height {
            let format: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: size.width,
                kCVPixelBufferHeightKey: size.height,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any],
            ]
            var made: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, nil, format as CFDictionary, &made)
            pool = made.map { (size.width, size.height, $0) }
        }
        var buffer: CVPixelBuffer?
        if let pool { CVPixelBufferPoolCreatePixelBuffer(nil, pool.pool, &buffer) }
        return buffer
    }

    /// The time this thread has worked, without the time it waited, in seconds.
    private static var workTime: Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000_000 }

    private static func size(_ aspect: Double) -> (width: Int, height: Int) {
        let aspect = aspect.isFinite && aspect > 0.1 ? aspect : 16 / 9
        let (width, height) = aspect >= 1 ? (longSide, longSide / aspect) : (longSide * aspect, longSide)
        return (max(2, Int(width / 2) * 2), max(2, Int(height / 2) * 2))
    }

    private static func image(_ buffer: CVPixelBuffer) -> vImage_Buffer {
        vImage_Buffer(
            data: CVPixelBufferGetBaseAddress(buffer), height: vImagePixelCount(CVPixelBufferGetHeight(buffer)),
            width: vImagePixelCount(CVPixelBufferGetWidth(buffer)), rowBytes: CVPixelBufferGetBytesPerRow(buffer)
        )
    }

    /// Each picture is shown as soon as it arrives, because mpv already decides when that is.
    private static func sample(_ buffer: CVPixelBuffer) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: buffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample
        )
        guard let sample, let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] else { return nil }
        attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        return sample
    }
}
