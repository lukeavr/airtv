# AirTV for iPadOS 16

For iPads that stop at iPadOS 16, such as the first 12.9-inch iPad Pro. It is the whole app, not a separate one: `prepare.py` copies the code in `ios/` and changes only what iPadOS 16 does not have. Nothing in `ios/` is changed for it.

- `prepare.py`: makes `build/`, with the project and the changed code. It stops with a message when the main app has moved on and one of its changes no longer fits.
- `Shims/`: what came after iPadOS 16, under Apple's own names.
- `check-symbols.py`: finds symbols that iPadOS 16 does not have. Needs a Mac.

To build it, start **iPadOS 16** under Actions on the branch that you want. It uses Xcode 26, for which GitHub has more Macs than for Xcode 27. On a Mac: `python3 prepare.py && cd build && xcodegen generate`.

`@Observable` needs iOS 17. [swift-perception](https://github.com/pointfreeco/swift-perception) (MIT) does the same here.

## Differences from the main app

- Liquid Glass is a plain blur, and over a video a dark background.
- No translation of foreign titles on the iPad.
- Get Wallpaper is not connected to Set AirTV Background by itself in Shortcuts.
- iPadOS decides the room above a list and between its sections.
- UIKit draws the posters of the Library and Explore, for smooth scrolling: see `Shims/Posters.swift`. A change to `PosterCard`, `ExploreCard` or `CardMenu` in the main app has to be made there too.
- In lists, the touch and hold menu of a title is ready a moment after scrolling stops. See `Shims/Scrolling.swift`.
- The tick on a watched poster has a plain border.
- Picture in picture is a window that AirTV fills itself, without pause and skip: see `Shims/OwnSmallWindow.swift`.
