import CoreMedia
import Foundation
import VideoToolbox

/// Times Apple's own decoder on the pictures of a piece of an MKV file.
final class DecoderSpeed {
    private struct Outcome {
        var good = 0
        var bad = 0
        var lastError: OSStatus = 0
    }

    private static let longest = 40.0

    /// Gets a picture now and then, on the decoder's own threads.
    var show: (CVImageBuffer) -> Void = { _ in }

    private let lock = NSLock()
    private var outcome = Outcome()
    private var isAsked = false

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isAsked
    }

    func stop() {
        lock.lock()
        isAsked = true
        lock.unlock()
    }

    /// The result in words. This takes up to 40 seconds, so it must not run on the main thread.
    func run(_ piece: Data, _ track: Matroska.Track) -> String {
        var pictures = Matroska.pictures(in: piece, track: track.number)
        guard let first = pictures.firstIndex(where: { $0.isKey }) else { return "found no place to start" }
        pictures.removeFirst(first)
        // Pictures shown before the first whole one need others that are not in this piece.
        let start = pictures[0].time
        pictures.removeAll { $0.time < start }
        guard pictures.count > 50 else { return "found only \(pictures.count) pictures" }

        let about = "\(track.isHEVC ? "HEVC" : "H.264") \(track.width)x\(track.height) \(track.depth.map { "\($0)-bit" } ?? "")"
        let atoms = [track.isHEVC ? "hvcC" : "avcC": track.settings] as CFDictionary
        var format: CMVideoFormatDescription?
        var status = CMVideoFormatDescriptionCreate(
            allocator: nil, codecType: track.isHEVC ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264, width: Int32(track.width), height: Int32(track.height),
            extensions: [kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms: atoms] as CFDictionary, formatDescriptionOut: &format
        )
        guard status == noErr, let picture = format else { return "\(about), refused the format (\(status))" }

        // An 8-bit picture is asked for, because this iPad's graphics chip may not show a 10-bit one.
        var session: VTDecompressionSession?
        let wanted: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferIOSurfacePropertiesKey: [String: Any](),
        ]
        status = VTDecompressionSessionCreate(
            allocator: nil, formatDescription: picture, decoderSpecification: nil, imageBufferAttributes: wanted as CFDictionary,
            outputCallback: nil, decompressionSessionOut: &session
        )
        guard status == noErr, let decoder = session else { return "\(about), would not start (\(status))" }
        defer { VTDecompressionSessionInvalidate(decoder) }

        // At most six pictures wait at once, so that memory stays low.
        let room = DispatchSemaphore(value: 0)
        for _ in 0..<6 { room.signal() }
        let clock = ProcessInfo.processInfo
        let begun = clock.systemUptime
        var given = 0
        var isStuck = false
        for (index, item) in pictures.enumerated() {
            if isStopped || clock.systemUptime - begun > Self.longest { break }
            guard room.wait(timeout: .now() + 5) == .success else {
                isStuck = true
                break
            }
            autoreleasepool {
                guard let sample = Self.sample(track.missing + piece[item.place], time: item.time, format: picture) else {
                    room.signal()
                    return
                }
                let result = VTDecompressionSessionDecodeFrame(
                    decoder, sampleBuffer: sample, flags: ._EnableAsynchronousDecompression, infoFlagsOut: nil
                ) { [weak self] status, _, image, _, _ in
                    self?.count(status, image, isShown: index % 12 == 0)
                    room.signal()
                }
                if result != noErr {
                    count(result, nil, isShown: false)
                    room.signal()
                }
            }
            given = index + 1
        }
        VTDecompressionSessionWaitForAsynchronousFrames(decoder)
        let time = clock.systemUptime - begun

        lock.lock()
        let outcome = self.outcome
        lock.unlock()
        let times = pictures.prefix(given).map { $0.time }
        let length = Double((times.max() ?? 0) - (times.min() ?? 0)) / 1000
        guard outcome.good > 0, length > 0 else { return "\(about), decoded nothing (\(outcome.lastError))" }
        let ratio = Double(outcome.good) / Double(given) * length / time
        let verdict = ratio >= 1.3 ? "fast enough" : ratio >= 1 ? "only just fast enough" : "too slow"
        return [
            String(format: "%@, %.2f times the speed it needs", verdict, ratio), about,
            String(format: "%d pictures in %.1f s, which is %.0f a second and %.0f are needed", outcome.good, time, Double(outcome.good) / time, Double(given) / length),
            "failed \(outcome.bad)" + (outcome.bad > 0 ? " (\(outcome.lastError))" : ""), isStuck ? "it got stuck" : nil,
            "chip has a decoder for it: \(VTIsHardwareDecodeSupported(track.isHEVC ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264) ? "yes" : "no")",
        ].compactMap { $0 }.joined(separator: ", ")
    }

    private func count(_ status: OSStatus, _ image: CVImageBuffer?, isShown: Bool) {
        lock.lock()
        if status == noErr, image != nil { outcome.good += 1 } else { (outcome.bad, outcome.lastError) = (outcome.bad + 1, status) }
        lock.unlock()
        guard isShown, let image = image else { return }
        show(image)
    }

    private static func sample(_ data: Data, time: Int, format: CMVideoFormatDescription) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: data.count, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: data.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        ) == noErr, let bytes = block else { return nil }
        let copied = data.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: bytes, offsetIntoDestination: 0, dataLength: data.count) }
        guard copied == noErr else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: Int64(time), timescale: 1000), decodeTimeStamp: .invalid)
        var length = data.count
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: bytes, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &length, sampleBufferOut: &sample
        )
        return sample
    }
}
