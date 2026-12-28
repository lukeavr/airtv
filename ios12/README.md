# iOS 12 test app

A small, throwaway app for the first iPad Air on iOS 12.5.8. It shows whether that iPad can play the videos, use TorBox's stream, reach the TV and wake it, before AirTV itself is ported. It shares no code with `ios`, because that needs iOS 27.

- `App`: the screens and tests, in UIKit. `Link`: the connection to the TV, without anything newer than iOS 12.
- `Checks`: tests of `Link` on Linux and on a Mac.
- Built by `.github/workflows/ios12.yml` with Xcode 16.4, the video engine being VLC's MobileVLCKit 3.6.0.
- The report holds no titles, file names, links, keys or addresses.
