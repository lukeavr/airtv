// swift-tools-version: 5.9
import PackageDescription

// mpv and FFmpeg, from a build of MPVKit that can draw into the kind of layer picture in picture needs.
// https://github.com/streamyfin/MPVKit
let package = Package(
    name: "VideoEngine",
    platforms: [.iOS(.v17), .tvOS(.v17)],
    products: [.library(name: "VideoEngine", targets: ["VideoEngine"])],
    targets: [
        .binaryTarget(
            name: "MPVKit",
            url: "https://github.com/streamyfin/MPVKit/releases/download/1.1.1-av1/MPVKit.xcframework.zip",
            checksum: "6a377a3dfa45986febf3e1b3032bf735158a036938a9952c1d88a7eb9aecda1d"
        ),
        .target(
            name: "VideoEngine",
            dependencies: ["MPVKit"],
            linkerSettings: [
                "AVFAudio", "AVFoundation", "AudioToolbox", "CoreAudio", "CoreGraphics", "CoreImage", "CoreMedia", "CoreText", "CoreVideo",
                "Foundation", "IOSurface", "Metal", "OpenGLES", "QuartzCore", "Security", "UIKit", "VideoToolbox",
            ].map { .linkedFramework($0) } + [.linkedFramework("IOKit", .when(platforms: [.iOS]))] + ["bz2", "c++", "expat", "iconv", "resolv", "xml2", "z"].map { .linkedLibrary($0) }
        ),
    ]
)
