# AirTV for iOS 12

AirTV for the first iPad Air, which stays on iOS 12.5.8. The main app in `ios` needs iOS 27, so the screens and the player are written again here, in UIKit and with VLC as the engine. The rules are shared: how files become titles, what counts as watched, what goes to the TV, and the settings file.

- `prepare.py` copies those rules from `ios/AirTV` to `Shared/` and changes what iOS 12 does not have. `Shared/` is not in git. When a change in `ios` no longer fits, `prepare.py` stops and says where. Run it before anything else here.
- `Shims`: small replacements for what later versions of iOS do by themselves.
- `AirTV`: the app. `Model` has the library and what was watched, `Titles` the movies and shows, `TV` and `LG` the TV. The rest are screens. Nothing waits for the network on the main thread: see `Work` in `Basics.swift`.
- `Link`: the connection to the TV. `Video`: reads what an MKV file holds.
- `Engine`: two changes to VLC while the app runs. Its own file stays as VideoLAN made it, so both must be checked when the VLC version changes. The build does that.
- `Checks`: tests. `logic.sh` runs the stores on Linux with made-up videos. `screens.sh` uses the whole app on a simulated iPad with iOS 18, and the screens without videos on one with iOS 15 (the oldest that GitHub can run), with a simulated TV, only when a commit message has `[screens]` or the workflow is started by hand.
- Built by `.github/workflows/ios12.yml` with Xcode 16.4, and VLC's MobileVLCKit 3.7.4 from VideoLAN.
- The problem report holds no titles, file names, links, keys or addresses.

## Changes

### 1.50 (in progress)

- From here on, all AirTV apps share one version number. An app without changes skips a number.
- What is not in TorBox can be marked as watched too: a movie, an episode, a season or a whole show. Touch and hold a poster in the Library or Explore, or use More on a title's page and the three dots of an episode. The rules are the main app's, in `Marking.swift`.

### 1.1.2 (29 December 2026)

- Several skips in a row become one, and a new one waits until the player has arrived. The problem report has every skip, with the memory in use. (The iPad Air restarted after skips and when it woke. It stopped when plugged in, so its old battery is the likely cause.)
- When the iPad sleeps or the app is left, the player lets go of the video completely. A touch on Play opens it again at the same place.
- The problem report keeps its last lines when the whole iPad restarts, and also those from before AirTV was opened more than once.
- Two quick taps on the picture no longer skip. The buttons for 10 seconds back and forward can be tapped quickly instead.

### 1.1.1 (29 December 2026)

- The player answers a tap at once. It used to wait for a second one first. Two quick taps on a side still skip 10 seconds, and two in the middle no longer pause.
- VLC no longer gets the taps, for which it made the app wait for its drawing. Screens behind the player rest while a video plays, and the next video is looked up only when it can have changed.

### 1.1 (29 December 2026)

Not yet tried on the iPad.

- Explore: rows of movies and shows, search, browsing with filters, and streaming providers. Every title has a page, also when it is not in the library, with "More like this".
- Stremio addons: adding, testing and removing them, their streams for a movie or episode with filters, and torrents that are added to TorBox. Addons that version 1.0 kept from an import work at once.
- Trakt on the iPad itself: signing in, history and places in both directions, Up Next, and what is playing now.
- English subtitles from the internet, lined up with the video, and remembered for each video. They go along to the TV.
- Buttons that skip intros and recaps, in the player and in the remote. The next episode can come from an addon.
- A wallpaper with frosting.
- Still not there: switching on an Apple TV, YouTube and Twitch.

### 1.0.1 (29 December 2026)

- Closing a video froze the app until iOS closed it. The most likely cause is that VLC was stopped on the main thread, where its own threads can wait for it. It now stops in the background, and each video gets a player of its own. Not yet confirmed on the iPad.
- The app did not notice that a video had started, because VLC puts another object in `player.media` once it plays. Pausing, skipping and remembering the place depend on that.
- The library asks for its sizes again when the iPad is turned.
- The problem report has each step of opening and closing a video.

### 1.0 (29 December 2026)

The first version of AirTV itself for iOS 12, in place of the test app, whose code is in git before this change. Not yet tried on the iPad.

- Library with posters, Continue Watching, sorting, filters and search. Title pages with seasons, episodes, files and watched marks. Folders.
- Plays with the engine that the test app proved: Apple's decoder inside VLC, and HDR converted. Sound, subtitles (also separate SRT files), resuming, and the next episode. 4K HEVC gives a warning that offers the TV, and can be played here anyway.
- The TV: pairing, profiles, waking it by its network address, handing videos over in both directions, a remote, and watch history in both directions.
- Import and export of the main app's settings file, also by AirDrop. Addons, Trakt and online services in it are kept for later and exported again.

### Results of test app 0.3 (first iPad Air, iOS 12.5.8)

- HEVC 1080p in 8 and 10 bits, and H.264 1080p: smooth, every picture shown for 4 minutes, at 110 to 150 MB of memory. Late pictures only just after a skip.
- HDR10 at 1080p is converted, and its colors look right.
- 4K HEVC HDR: the warning shows. Played here anyway, there was no picture (283 shown, 292 lost). Apple's decoder reaches 0.56 times the speed needed. Such videos are meant for the TV.

### Test app 0.3 (29 December 2026)

- **HEVC plays through Apple's decoder, inside VLC.** VLC asks whether the chip can decode HEVC and skips Apple's decoder if not. The app answers yes, because on iOS 12 that decoder also works without the chip. VLC's own decoder is still there to compare with.
- **HDR colors are converted for an ordinary screen.** VLC does not do this well here, for a reason not yet known. The app puts its own conversion in the code that VLC gives the graphics chip, in place of any that VLC has. Subtitles are left alone. The app reads from an MKV file whether it is HDR; for other files it goes by the name.
- 10-bit HEVC no longer gives a warning. 4K HEVC, 10-bit H.264 and Dolby Vision profile 5 do.
- "Faster decoding" is gone.

### Results of test app 0.2 (first iPad Air, iOS 12.5.8)

| Video | VLC's decoder | Apple's decoder, against the speed needed |
| --- | --- | --- |
| HEVC 1080p | 67 to 100% of pictures shown | not measured (not an MKV file) |
| HEVC 1080p 10-bit | 63% shown | 2.85 times |
| HEVC 4K 10-bit | not tried | 0.75 and 1.04 times |
| HEVC 720p 10-bit | not tried | 5.82 times |

Secure connections to all eight services work. HDR colors looked washed out.
