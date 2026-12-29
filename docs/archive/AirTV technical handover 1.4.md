# AirTV technical handover

Dec 26, 2026 · @Luke

**Version 1.4**

## Where things stand

The newest version is app 0.16 (build 37) with TV app 0.7.0, on the branch `skip`. Both are built and pass their rules and simulated TV tests, but neither 0.15 nor 0.16 has run on a real device yet. The last version confirmed on the owner’s iPad and TV is 0.14.

This document covers how the apps are built and why. What they should do is in the [functional spec](https://claude.ai/artifact/7BwMj8AxrsWAugm417zw8u), and the decisions behind that are in the [design document](https://claude.ai/artifact/FTKuWRpyaMHf18WhEDC6dU).

| Item | Where |
| --- | --- |
| Code | [lukeavr/airtv](https://github.com/lukeavr/airtv), a public repository |
| Newest code | Branch `skip`. `main` holds the same code since 26 December 2026. |
| Test guides, results and older documents | The project’s files: `documents`, `ios-test`, `tv-test` |
| Running status | `documents/airtv-status.md` in the project’s files |

### Before changing anything

1. Start a new branch from `main`, and merge it back when the owner agrees. Pushing to a branch cancels the iOS build that is running on it.
2. Never commit keys, video links or home network details. Run `sh scripts/check-secrets.sh` before every commit; the builds run it too.
3. Never write titles, file names, links, keys or addresses to either app’s log. The problem report is made to be shared.
4. Change a shared rule in both languages. They are listed under “Rules that exist twice”.
5. Give each build test steps, and say plainly what has not run on a device.

## Code layout

The repository holds two apps and the message format between them. The iPad and iPhone app is Swift. The TV app and its background service are TypeScript.

*Diagram: The TV service works for both the iPad and the TV app (The parts and their connections)*

iPad or iPhone\
LG TV, webOS 22\
Library and player · TorBox lists matched to titles, · played with mpv\
AirTV connection · Pairing, handoff, control, positions, · library\
LG remote connection · Opens AirTV, reads the power state, · sets the volume\
TV app · Screens and the TV’s own video · player, in Chrome 87\
Background service · Network, storage and sign-ins, · in Node.js 12\
webOS · LG’s own remote control service\
port 8766\
port 3001\
Luna messages\
TorBox, The Movie Database, Trakt and TheIntroDB

The iPad and the TV each talk to the outside services with their own copy of the keys, so the TV can carry on when the iPad is asleep.

| Folder | Contents |
| --- | --- |
| `ios/AirTV/Core` | Rules without screens or network: matching, positions, Trakt merging, skip parts, filters. Tested with `swift test`, also on Linux. |
| `ios/AirTV/Services` | TorBox, The Movie Database, Trakt, TheIntroDB, saved files, Keychain, the event log |
| `ios/AirTV/Player` | mpv, picture in picture, Control Centre, and one visit to the player (`PlayerSession`) |
| `ios/AirTV/TV` | Finding, pairing with and controlling the TV |
| `ios/AirTV/Wake` | The notification that starts the wake shortcut, and the check that the TV answers |
| `ios/AirTV/Screens` | SwiftUI screens |
| `ios/VideoEngine` | A small package around the ready-made mpv and FFmpeg |
| `tv/app/src` | The TV app: screens, player, library, Explore |
| `tv/service/src` | The background service: network, pairing, storage, TorBox, Trakt |
| `tv/install` | Windows installer over SSH |
| `shared/protocol.ts` | Messages between iPad and TV |
| `shared/internal.ts` | Messages between the TV app and its service |

### iPad and iPhone app

- **Project file:** there is no Xcode project in the repository. XcodeGen makes it from `ios/project.yml`, which also holds the version number and permissions.
- **Language:** Swift 5 mode, `@Observable` models, iOS 27 or later.
- **`AppModel`** holds the TorBox key, library, positions and settings. `TitleStore` holds movies and shows, `TraktStore` the Trakt sync, and `TVModel` everything about the TV.
- **`MPVCore`** is the only code that calls mpv. All calls run on one queue, and it reads the state every 0.25 seconds.
- **File names must be unique across folders.** Two Swift files with the same name in one target break the Xcode build, although Linux tests pass.

### TV app and service

- **App:** plain TypeScript without a framework, bundled for Chrome 87. It cannot reach the network service directly, so it asks the service through webOS’s message system, Luna.
- **Service:** bundled for Node.js 12.21. `hub.ts` handles devices, pairing, handoffs and positions. `main.ts` registers the methods that the app can call.
- **Events:** the app opens one long subscription called `events`. The service sends a new snapshot over it whenever something changes.
- **Staying alive:** `activityManager.create` keeps the service running after the app closes. After a TV restart it starts only when AirTV is opened, unless the iPad opens it.

### Where data is kept

| Data | Place |
| --- | --- |
| Keys, Trakt sign-in, the paired TV, LG’s permission key | iPad Keychain, on this device only |
| TorBox lists, positions, matches, title details, Trakt state, track choices, load times | JSON files in the app’s Application Support folder, through `SavedFile` |
| Simple settings | iOS `UserDefaults` |
| TV certificate, paired devices, TorBox key, positions, library, Trakt sign-in | The TV’s own database, DB8, through `DatabaseStore` |
| The TV’s learned start delay | `localStorage` in the TV app |

The service reads its whole database once at the start and works from memory. Pairing secrets are stored only as SHA-256 hashes. If the database is not available the service carries on in memory, and the problem report then shows storage as `memory`.

### Rules that exist twice

The TV works without the iPad, so some rules exist in both languages. Nothing checks automatically that they match.

| Rule | iPad (Swift) | TV (TypeScript) |
| --- | --- | --- |
| When a video counts as watched or started again | `Core/Viewing.swift` | `service/src/positions.ts` |
| Which skip button shows | `Core/SkipPart.swift` | `service/src/skips.ts`, `app/src/main.ts` |
| What Trakt hears while playing | `Core/Trakt.swift` (`TraktLive`) | `service/src/trakt.ts` |
| Lists in Explore | `Core/Explore.swift` | `service/src/moviedb.ts`, `app/src/explore.ts` |
| Next and current episode | `Core/Catalogue.swift` | `app/src/titles.ts` |
| Filters | `Core/TitleFilter.swift` | `app/src/filters.ts` |
| Message format | `TV/Messages.swift` | `shared/protocol.ts` |

Matching file names to titles happens only on the iPad or iPhone. The TV receives the result.

### Messages missing from the shared format

`shared/protocol.ts` describes the main messages but has fallen behind. The working definitions are in `Messages.swift` and `hub.ts`. Missing are:

- `trakt.set`, which signs the TV in to or out of Trakt, and `trakt`, the TV’s answer about it
- the `library`, `trakt` and `storage` fields of `welcome`
- the messages `tv.rename` and `device.forget`
- the value `moved` for the `stop` control, which tells the TV that the iPad carries on with the video, so that the TV does not report its end to Trakt

## Findings that shaped the code

Much of the code looks unusual because of how this TV, iOS and the outside services behave. Read the matching part before simplifying it.

### The iPad player

- **Engine:** mpv 0.42.0 with FFmpeg, from Streamyfin’s build of MPVKit, `1.1.1-av1`. It is used because it can draw into an `AVSampleBufferDisplayLayer`, which picture in picture needs (`vo=avfoundation`).
- **One layer for everything:** the app and the small window share the same video layer. An earlier version drew into a second one, which took about 4 seconds to switch and washed out HDR.
- **The layer’s clock never changes.** Every picture is marked with its time, so changing the clock would hold pictures back.
- **Locking takes the video chip away.** iOS stops hardware decoding, and mpv falls back to software with washed-out HDR. `regainChip` switches `hwdec` off and on again, up to six times, 1.5 seconds apart.
- **A paused picture has to be redrawn** after returning to the app. A seek to the same place does it.
- **iOS asks for a pause around a skip in the small window.** `PictureInPicture` ignores that request while a skip is under way.
- **`audio-exclusive=yes`** makes iOS treat AirTV as the app that is playing. Without it, other apps keep playing and Control Centre does not show the video.
- **Certificates:** mpv cannot read the list that iOS trusts, so Mozilla’s list ships as `cacert.pem`. It needs replacing now and then.
- **A refused link** is replaced by itself at most once a minute (`recover`). A video that ends more than 15 seconds early counts as a lost connection.

### Slow starts on the iPad

Starts on the iPad take about 7 to 10 seconds, against a target of 3. Two causes were found from the opening steps in the problem reports:

1. An exact start had to download and decode everything since the last whole picture, which took 1.5 to 3 seconds. Since 0.12 a normal start begins at that whole picture (`hr-seek=no`), so it can start a few seconds early. A paused start stays exact, because it has to meet the TV.
2. Opening an MKV jumps between its start, index and saved place. Each jump makes a new connection, three or four per start. This is not fixed. The plan is a download reader of our own that reuses connections.

### Playing on the TV

- **MKV files are labelled `video/mp4`.** The TV refuses the MKV label but plays the same file as MP4. The start position goes in LG’s `mediaOption`, in milliseconds.
- **The first reported position is 0**, wherever the video starts. The player waits until the position is within 5 seconds of the one asked for.
- **The TV jumps just after starting.** It can begin early and then move to its place, or play the wrong audio track for a moment. The sound therefore stays off until it settles, for at most 2.5 seconds.
- **The start delay is learned.** The TV needs time to move after being told to play. The player begins with 0.9 seconds, measures each handoff between 1.5 and 4.5 seconds after it starts, and saves the corrected value.
- **Embedded subtitles are invisible to web pages.** They are switched on through `luna://com.webos.media`, with the `mediaId` of the video element.
- **Only one video can be decoded at a time**, so the old video element is emptied fully before the next one loads.
- **Some remotes do not report letting go of a key.** Skips and long presses therefore also work with a timer.
- **The service has Node.js 12.** Its text decoder has no Windows-1252, so `torbox.ts` holds the table for it. Node makes the RSA key, because plain JavaScript takes many seconds on the TV.

### Connecting and handing over

- **Two connections:** LG’s own remote control on port 3001 opens AirTV, reads the power state and sets the volume. AirTV’s own connection uses port 8766, or the next free one up to 8770.
- **Certificates:** AirTV’s TV certificate is self-signed and pinned by its fingerprint at pairing. LG’s certificate is not checked, so nothing secret goes over that connection.
- **`NWConnection`, not `URLSession`:** the first version closed the connection when the TV’s regular ping arrived, because a ping has no content. `WebSocketLink` ignores empty control messages.
- **Clocks:** `hello` and `welcome` carry each side’s time. All positions and planned start times are corrected with the difference.
- **Meeting the TV:** the iPad plays on and asks the TV to start at a point ahead: the slowest of the last five loading times plus 2.5 seconds, or 7 seconds the first time. Times after waking are kept apart.
- **Large libraries** are sent in parts of about 400 KB, because the TV accepts at most 1 MB in a message. The version is a checksum, so an unchanged library is not sent again.
- **Error 53** in a report is normal. iOS closes the connection when the app leaves the screen, and it is opened again on return.

### Working the TV while the iPad is locked

iOS gives Control Centre and the volume buttons only to an app that plays sound. `TVControls` therefore plays silence while a video is on the TV, which also keeps the connection open. The volume buttons change the iPad’s own volume; each change is passed to the TV, and the iPad’s volume is put back to the middle.

### Waking the TV

This TV wakes only from a signal sent to the whole network. A signal sent straight to its address fails, and iOS does not let an app from a free Apple account send network-wide. AirTV sends a silent notification, an automation in Shortcuts reacts to it, and that runs the owner’s MagicPacket shortcut. In the first test 10 of 11 automations ran, most within 2 seconds. Opening Shortcuts by its link is the backup.

### Matching files to titles

- `Guess` reads the name, year, season and episode from a file and its folders. `Title.queries` makes shorter versions of the name to search for.
- `TitleMatch.best` scores the results by likeness of name and by year, with popularity only as a tie-breaker. No match is better than a wrong one.
- **When the rules improve, raise `Matches.newestRules`.** Everything without a match is then tried again. Otherwise that happens only after 7 days. Titles chosen by hand are never touched.
- Names in other languages are searched as they are, then translated on the device with languages already downloaded in iOS.
- Trakt is asked last, at most once every 0.8 seconds, because its limit is shared with the history sync. It returns a number at The Movie Database, and the details come from there.
- In the 0.14 report, 383 of 391 titles without a match did get search results, but none close enough. Most are probably not movies or shows by name.

### Trakt

- **Each device has its own sign-in.** A renewal token works only once, so two devices sharing one would sign each other out. The iPad signs the TV in separately and passes the tokens on.
- **The iPad compares the full history; the TV reports only what plays on it.** The newest action for each movie or episode wins.
- **The `told` list** remembers what Trakt has heard. It prevents a play that was deleted on Trakt’s site from being added again.
- **The first 10 minutes belong to the device that played the video** (`othersFirst`). Only then may another device report it, which prevents double plays.
- **Trakt does not remove duplicates**, so the TV first asks whether a play exists. Plays it could not deliver are kept and retried every minute.
- **Playing now:** Trakt counts the time itself. It hears only about a start, a pause or a skip of more than 30 seconds, and only if the change is still there at the next look, 2 seconds later.
- **Starting playback on Trakt clears the saved place there.** `left` marks places that AirTV itself left, so that they do not come back as news.
- **Limits:** one change a second, and 500 reads in five minutes.
- **A lost history has another cause.** Trakt’s account setting “Disable multiple plays” makes a new play overwrite the older one. The owner has now allowed multiple plays. AirTV has no code that deletes plays.

### Skip buttons

TheIntroDB, version 4, gives the times by The Movie Database’s number, season, episode and length. Reading needs no key. A missing start means the start of the video and a missing end means its end. Only times that were found are remembered, because others can be added later.

## Building and testing

Everything is built on GitHub, because the owner has no Mac. The rules tests and all TV tests also run on Linux.

### On your own machine

| What | Command | Needs |
| --- | --- | --- |
| iPad rules tests (64) | `swift test` in `ios` | Swift on Linux or a Mac |
| TV types | `npm ci`, then `npm run check` in `tv` | Node.js 22 |
| TV tests (26, about 70 seconds) | `CHROME=/path/to/chrome npm test` in `tv` | Chrome or Chromium |
| TV package | `npm run package` in `tv` | Node.js 22 |
| Xcode project | `xcodegen generate` in `ios` | A Mac with Xcode 27 |
| Private details | `sh scripts/check-secrets.sh` | Nothing |

Linux cannot compile the screens, because it has no SwiftUI. `swiftc -frontend -parse` over all files finds typing errors only. Type errors in the screens first show in the build on GitHub.

Run the TV tests with nothing heavy beside them. They depend on timing, and one failed once on a busy machine.

### Builds on GitHub

| Workflow | Starts on | Does | Result |
| --- | --- | --- | --- |
| `ios.yml` | Changes in `ios` or `scripts` | Checks for private details, then builds unsigned | `AirTV-ipa`, and `symbols` for reading crash reports |
| `tv.yml` | Changes in `tv`, `shared`, `scripts` or `ios/Fixtures` | Checks types, tests with the TV’s version of Node.js, packages | `AirTV-TV`, with the installer |
| `connection.yml` | Changes in the connection code, `shared` or `tv` | Runs the iPad’s own connection code on a Mac against the TV service | Pass or fail |

- Results are kept for 30 days.
- The iOS build number is the number of the workflow run. The version is `MARKETING_VERSION` in `ios/project.yml`. The TV version is in `tv/app/static/appinfo.json`.
- **Waiting for a Mac:** the `xcode-27` Macs are often busy. A job that gets none within 15 minutes is cancelled, and looks like a failure without a log. Run the failed jobs again.
- **Simulator tests** run only when the iOS workflow is started by hand, or for a tag that starts with `v`. A tag also publishes a GitHub release.

### Tests without real services

The simulated TV in `tv/test/helpers/tv.mjs` runs the real service and the real app in Chrome, with a stand-in for webOS’s message system. Other addresses can be set for each service:

| Variable | Replaces | Read by |
| --- | --- | --- |
| `AIRTV_TORBOX` | TorBox | iPad app in debug builds, TV service |
| `AIRTV_TMDB` | The Movie Database | iPad app in debug builds, TV service |
| `AIRTV_TRAKT` | Trakt | TV service |
| `AIRTV_SKIPS` | TheIntroDB | TV service |

The stand-ins cannot show how the real TV’s player behaves. Timing, tracks, HDR and waking must be tested on the devices.

### Installing

- **iPad and iPhone:** install `AirTV.ipa` with Sideloadly on Windows. With a free Apple account the app expires after 7 days unless it is renewed.
- **TV:** unzip `AirTV-TV` and run `Install AirTV.bat`. It copies the package over SSH as root, stops the old service and installs. An updated service starts only once the old one has stopped.

### Reading a problem report

The owner shares it from Settings. These lines help most:

- `Started in … link … file open at …` and `Opening steps after the link` show which part of a start was slow. Each `jump` is a new connection.
- `TV: started … after the tap, loaded in …, … behind` shows how a handoff went.
- `Skip times: none` means that TheIntroDB has no times for that video.
- A crash or freeze lists places in the code. The `symbols` download of the same build turns them into names.

## Known problems and open work

### Not solved or not proven

| Item | What is known |
| --- | --- |
| Slow starts on the iPad | 7 to 10 seconds against a target of 3. The new connections at each jump are the main cause left. |
| Freeze when going back from a show | Seen once, in 0.8, without a log. Lazy lists inside each other were suspected and changed in 0.11. It has not been reported since, but the cause was never proven. |
| Simulator tests | They have never finished, because the simulator hangs GitHub’s Macs. The run for 0.14 hit its time limit. The run for 0.16 got no Mac in three tries on 26 December 2026, so it has not been tested this way. |
| iPad connection check | Passes on 0.16. Before that it had not finished since the branch `tv-button`, before 0.6. The runs in between were cancelled, the latest because no Mac was free. |
| Versions 0.15 and 0.16 | Tested only against stand-ins. |

The acceptance tests still to do on the devices are T6, T8, T9, T10, T12, T13, A5 to A14 and A40 to A43, as numbered in the functional spec.

### Next work

1. Fix what the tests of 0.15 and 0.16 show.
2. Write the download reader that reuses connections, when the owner asks for it. It is on hold.
3. Finish polish, accessibility and speed, step 5 of the spec.
4. Bring `shared/protocol.ts` and the repository’s README up to date.
5. Agree with the owner when each new version is merged into `main`. Everything up to 0.16 is merged.

Family videos and adding videos to TorBox are planned only, as described in the design document. A torrent tracker search, indexers and general Stremio add-ons are deliberately left out.

## Versions

Each branch starts from the one before it. All of these date from 25 December 2026.

| App | TV app | Branch | Main change |
| --- | --- | --- | --- |
| 0.16 (37) | 0.7.0 | `skip` | Skip buttons, Next episode, more lists in Explore, Trakt search as a backup |
| 0.15 (36) | 0.6.0 | `tvtrakt` | The TV tells Trakt by itself |
| 0.14 (34) | 0.5.0 | `live` | Trakt shows what is playing |
| 0.13 | 0.5.0 | `trakt` | Trakt history both ways |
| 0.12 (32) | 0.5.0 | `filters` | Filters, watched marks, faster starts |
| 0.11 (31) | 0.4.3 | `controls`, `menus` | Touch and hold menus, TV in Control Centre, log that survives a freeze |
| 0.10 | 0.4.1 | `matching` | Better matching, choosing a title by hand |
| 0.9 (27) | 0.4.0 | `explore` | Explore, search, app icon |
| 0.8 (26) | 0.3.0 | `title-cards` | Movies and shows |
| 0.7 | 0.2.0 | `tv-notes` | Fixes from the first TV button test |
| 0.6 | 0.1.0 | `one-picture` | One video layer for the app and picture in picture |
| 0.5 (18) | 0.1.0 | `tv-button` | TV button, pairing, waking, remote |
| 0.5 (16) | 0.1.0 | `picture-in-picture` | Picture in picture |
| 0.1 to 0.4 | 0.1.0 | `first-ipad-build` | Playback and wake test, first handoff, library and player |

## Document history

| Version | Date | Change |
| --- | --- | --- |
| 1.4 | 26 December 2026 | The simulator tests of 0.16 could not run. |
| 1.3 | 26 December 2026 | Everything up to 0.16 is merged into main. |
| 1.2 | 26 December 2026 | The iPad connection check now passes on 0.16. |
| 1.1 | 26 December 2026 | Removed the list of differences between the spec and the code, because functional spec 11.1 corrects them. |
| 1.0 | 26 December 2026 | First technical handover. It replaces the handover of 25 December, which was written before the apps were built. |
