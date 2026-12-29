import Foundation

/// Reads the pictures out of a piece of an MKV file, so that Apple's own decoder can be tried on them.
enum Matroska {
    struct Track {
        var number = 0
        var codec = ""
        /// The decoder's settings: an hvcC or avcC record.
        var settings = Data()
        var width = 0
        var height = 0
        /// Bytes that the file leaves out of the start of every picture.
        var missing = Data()
        /// How brightness is stored, if the file says so outside the video itself.
        var statedTransfer: Int?
        /// The Dolby Vision profile. Profile 5 has no ordinary HDR picture in it, so its colors come out wrong.
        var dolbyProfile: Int?
        var isDolbySettings = false

        /// 16 is PQ (HDR10), 18 is HLG. The file's own word comes first, then the decoder's settings.
        var transfer: Int? {
            if let stated = statedTransfer, stated != 2 { return stated }
            return isHEVC ? HEVCSettings.transfer(settings) : nil
        }

        var isHEVC: Bool { codec == "V_MPEGH/ISO/HEVC" }
        var isH264: Bool { codec == "V_MPEG4/ISO/AVC" }

        /// Bits for each color, when the settings say so.
        var depth: Int? {
            let bytes = [UInt8](settings.prefix(18))
            if isHEVC, bytes.count == 18 { return Int(bytes[17] & 7) + 8 }
            if isH264, bytes.count > 1 { return bytes[1] == 110 ? 10 : 8 }
            return nil
        }
    }

    struct Picture {
        /// In the file's own steps, which are nearly always milliseconds.
        var time: Int
        var isKey: Bool
        var place: Range<Int>
    }

    /// The video track, from the first part of a file.
    static func track(in head: Data) -> Track? {
        guard head.starts(with: [0x1A, 0x45, 0xDF, 0xA3]) else { return nil }
        var tracks: [Track] = []
        var isVideo: [Bool] = []
        walk(head, from: 0, into: [0x1853_8067, 0x1654_AE6B, 0xAE, 0xE0, 0x6D80, 0x6240, 0x5034, 0x55B0, 0x41E4]) { id, place in
            if id == 0xAE {
                tracks.append(Track())
                isVideo.append(false)
            }
            // The first cluster ends the part that describes the file.
            guard id != 0x1F43_B675 else { return false }
            guard let last = tracks.indices.last else { return true }
            switch id {
            case 0xD7: tracks[last].number = number(head, place)
            case 0x83: isVideo[last] = number(head, place) == 1
            case 0x86: tracks[last].codec = String(decoding: head[place], as: UTF8.self).trimmingCharacters(in: ["\0"])
            case 0x63A2: tracks[last].settings = Data(head[place])
            case 0xB0: tracks[last].width = number(head, place)
            case 0xBA: tracks[last].height = number(head, place)
            case 0x55BA: tracks[last].statedTransfer = number(head, place)
            case 0x41E7: tracks[last].isDolbySettings = [0x6476_6343, 0x6476_7643].contains(number(head, place))
            case 0x41ED: if tracks[last].isDolbySettings, place.count > 2 { tracks[last].dolbyProfile = Int(head[place.lowerBound + 2] >> 1) }
            case 0x4255: tracks[last].missing = Data(head[place])
            default: break
            }
            return true
        }
        return zip(tracks, isVideo).first { $0.1 }?.0
    }

    /// Every whole picture of one track in a piece from anywhere in a file, in decoding order.
    static func pictures(in piece: Data, track: Int) -> [Picture] {
        var found: [Picture] = []
        var start = 0
        // A piece begins in the middle of something, so look for the next cluster. It starts with its time, a checksum or padding.
        while let next = piece.range(of: Data([0x1F, 0x43, 0xB6, 0x75]), in: start..<piece.count) {
            start = next.lowerBound
            if let size = length(piece, next.upperBound), size.next < piece.count, [0xE7, 0xBF, 0xEC].contains(piece[size.next]) { break }
            start = next.upperBound
        }
        guard start < piece.count else { return [] }
        var clusterTime = 0
        var isInGroup = false
        walk(piece, from: start, into: [0x1F43_B675, 0xA0]) { id, place in
            switch id {
            case 0xE7: clusterTime = number(piece, place)
            case 0xA0: isInGroup = true
            // The picture before this one depends on others, so it is not a place to start.
            case 0xFB: if isInGroup, !found.isEmpty { found[found.count - 1].isKey = false }
            case 0xA3, 0xA1:
                if id == 0xA3 { isInGroup = false }
                guard let name = length(piece, place.lowerBound), name.next + 3 <= place.upperBound, name.value == track else {
                    // A group for another track must not change the last picture of this one.
                    if id == 0xA1 { isInGroup = false }
                    break
                }
                let step = Int(Int16(bitPattern: UInt16(piece[name.next]) << 8 | UInt16(piece[name.next + 1])))
                let isKey = id == 0xA1 || piece[name.next + 2] & 0x80 != 0
                found.append(Picture(time: clusterTime + step, isKey: isKey, place: name.next + 3..<place.upperBound))
            default: break
            }
            return true
        }
        return found
    }

    /// Visits each element in order, going into the listed kinds. Stops at the end of the piece or when `visit` says so.
    private static func walk(_ data: Data, from start: Int, into parents: Set<Int>, visit: (Int, Range<Int>) -> Bool) {
        var at = start
        while at < data.count {
            let width = data[at].leadingZeroBitCount + 1
            guard width <= 4, at + width < data.count else { return }
            let id = data[at..<at + width].reduce(0) { $0 << 8 | Int($1) }
            guard let size = length(data, at + width) else { return }
            if parents.contains(id) {
                guard visit(id, size.next..<size.next) else { return }
                at = size.next
            } else {
                guard size.value >= 0, size.value <= data.count - size.next else {
                    // Cut off by the end of the piece. The caller may still want to know what it was.
                    _ = visit(id == 0x1F43_B675 ? id : 0, size.next..<size.next)
                    return
                }
                guard visit(id, size.next..<size.next + size.value) else { return }
                at = size.next + size.value
            }
        }
    }

    /// A variable-length number, and where the next byte is. An unknown length comes back as -1.
    private static func length(_ data: Data, _ at: Int) -> (value: Int, next: Int)? {
        guard at < data.count else { return nil }
        let width = data[at].leadingZeroBitCount + 1
        guard width <= 8, at + width <= data.count else { return nil }
        let mask = width == 8 ? 0 : Int(0xFF >> width)
        let value = data[at + 1..<at + width].reduce(Int(data[at]) & mask) { $0 << 8 | Int($1) }
        return (value == (1 << (7 * width)) - 1 ? -1 : value, at + width)
    }

    private static func number(_ data: Data, _ place: Range<Int>) -> Int {
        data[place].prefix(8).reduce(0) { $0 << 8 | Int($1) }
    }
}
