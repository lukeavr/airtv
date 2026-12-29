import Foundation

/// Prints what the app's own MKV code finds, for `matroska.sh` to compare with ffprobe.
/// `matroska FILE` reads it all. `matroska FILE START` reads the pictures from the middle, as the app does.
/// `matroska FILE streams` lists the sound and subtitles.
@main
enum MatroskaCheck {
    static func main() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        if CommandLine.arguments.last == "streams" {
            guard let contents = Matroska.contents(of: Data(data.prefix(2_000_000))) else { return print("no contents") }
            print(Int(contents.duration.rounded()))
            for stream in contents.audio + contents.subtitles { print(stream.codec, stream.language, stream.name) }
            return
        }
        guard let track = Matroska.track(in: Data(data.prefix(2_000_000))) else { return print("no track") }
        let piece = CommandLine.arguments.count > 2 ? Data(data.dropFirst(Int(CommandLine.arguments[2])!)) : data
        print("\(track.codec) \(track.width)x\(track.height) \(track.depth ?? 0)-bit \(track.transfer ?? 0) \(HEVCSettings.transfer(track.settings) ?? 0)")
        for picture in Matroska.pictures(in: piece, track: track.number) {
            print(picture.time, picture.place.count + track.missing.count, picture.isKey ? "key" : "")
        }
    }
}
