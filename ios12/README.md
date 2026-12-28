# iOS 12 test app

A small, throwaway app for the first iPad Air on iOS 12.5.8. It shows whether that iPad can play the videos, reach the TV and wake it, before AirTV itself is ported. It shares no code with `ios`, because that needs iOS 27.

- `App`: the screens and tests, in UIKit. `Link`: the connection to the TV, without anything newer than iOS 12.
- `Video`: reads MKV files and times Apple's own decoder, which VLC never uses for HEVC on this iPad.
- `Checks`: tests of `Link` and `Video` on Linux and on a Mac.
- Built by `.github/workflows/ios12.yml` with Xcode 16.4, the video engine being VLC's MobileVLCKit 3.7.4 from VideoLAN. It holds FFmpeg 8.1, which has fast HEVC code for this iPad's kind of chip. Version 3.6.0 held FFmpeg 4.4, which has little.
- The report holds no titles, file names, links, keys or addresses.
