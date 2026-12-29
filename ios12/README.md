# iOS 12 test app

A small, throwaway app for the first iPad Air on iOS 12.5.8. It shows whether that iPad can play the videos, reach the TV and wake it, before AirTV itself is ported. It shares no code with `ios`, because that needs iOS 27.

- `App`: the screens and tests, in UIKit. `Link`: the connection to the TV, without anything newer than iOS 12.
- `Video`: reads MKV files and their HDR details, and times Apple's own decoder.
- `Engine`: two changes to VLC while the app runs. Its own file stays as VideoLAN made it, so both must be checked when the VLC version changes. The build does that.
- `Checks`: tests of `Link` and `Video` on Linux and on a Mac.
- Built by `.github/workflows/ios12.yml` with Xcode 16.4, the video engine being VLC's MobileVLCKit 3.7.4 from VideoLAN. It holds FFmpeg 8.1, which has fast HEVC code for this iPad's kind of chip. Version 3.6.0 held FFmpeg 4.4, which has little.
- The report holds no titles, file names, links, keys or addresses.

## Changes

### 0.3 (29 December 2026)

Not yet tried on the iPad.

- **HEVC plays through Apple's decoder, inside VLC.** VLC asks whether the chip can decode HEVC and skips Apple's decoder if not. The app answers yes, because on iOS 12 that decoder also works without the chip. VLC's own decoder is still there to compare with.
- **HDR colors are converted for an ordinary screen.** VLC does not do this well here, for a reason not yet known. The app puts its own conversion in the code that VLC gives the graphics chip, in place of any that VLC has. Subtitles are left alone. The app reads from an MKV file whether it is HDR; for other files it goes by the name.
- 10-bit HEVC no longer gives a warning. 4K HEVC, 10-bit H.264 and Dolby Vision profile 5 do.
- "Faster decoding" is gone.

### Results of 0.2 (first iPad Air, iOS 12.5.8)

| Video | VLC's decoder | Apple's decoder, against the speed needed |
| --- | --- | --- |
| HEVC 1080p | 67 to 100% of pictures shown | not measured (not an MKV file) |
| HEVC 1080p 10-bit | 63% shown | 2.85 times |
| HEVC 4K 10-bit | not tried | 0.75 and 1.04 times |
| HEVC 720p 10-bit | not tried | 5.82 times |

Secure connections to all eight services work. HDR colors looked washed out.
