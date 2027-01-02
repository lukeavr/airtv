# AirTV handover

Version 3.0 · 2 Jan 2027 · For the original AirTV project coordinator · Covers 29 Dec 2026 to 2 Jan 2027, from build 0.35 to 1.50

You handed this project over on 29 Dec 2026 with handover 2.1, at build 0.35. This says what has changed since, what is unfinished, and what Luke has to do. You can't see this project's chat or threads; everything needed is in the repository.

**In short**

- Everything up to 0.40 is in `main`, and Luke has tested it or asked to treat it as working.
- Version 1.50 is built for every app. It waits for Luke's test, and then for two merges: pull request 13, then pull request 9.
- Two apps are new: AirTV for iPadOS 16 and AirTV for iOS 12.
- All apps share one version number from 1.50 on.

| Read next | For |
| --- | --- |
| [Starting message](AirTV%20starting%20message.md) | The message that Luke pastes into your project |
| [Design document](AirTV%20design%20document.md), 15.11 | What AirTV should be, and decisions D1 to D31 |
| [Functional spec](AirTV%20functional%20spec.md), 15.13 | Exact behaviour, and the test steps |
| [Keeping the apps in sync](Keeping%20the%20apps%20in%20sync.md) | Which files to change for each subject |
| [Changelog](../CHANGELOG.md) | Each version, with its files and causes |
| [Archive](archive/README.md) | Older versions of these documents |

## What Luke has to do

In this order. Steps 1 to 4 don't depend on the new coordinator.

1. **Check Trakt.** Since 1 Jan 2027, Trakt only accepts apps whose maker has linked a GitHub account. Without it, [Trakt signs everyone out of that app](https://github.com/trakt/trakt-api/discussions/1031). Open [My Apps on Trakt](https://developer.trakt.tv/apps) with the account that made the Client ID.
   - GitHub is linked and AirTV still shows you as signed in: nothing to do.
   - Not linked: link it, then sign in to Trakt again on each iPhone, iPad and TV. Trakt does not say how quickly the app works again. AirTV keeps its own watch history meanwhile.
   - Your app is gone from that page: make a new one, and enter its Client ID in AirTV's settings.
   - A second Trakt account gets an error when it signs in: add it under **Members** of the app first. You met this on 29 Dec, and no result was reported.
2. **Install 1.50 and test it.** The downloads are kept until 28 Jan 2027, and you have to be signed in to GitHub.

   | Device | Download | Install with |
   | --- | --- | --- |
   | iPhone and iPad | [AirTV 1.50](https://github.com/lukeavr/airtv/actions/runs/52599789534/artifacts/18177914794) | Sideloadly |
   | iPad Pro, iPadOS 16 | [AirTV 1.50 for iPadOS 16](https://github.com/lukeavr/airtv/actions/runs/52599786921/artifacts/18179053372) | Sideloadly |
   | iPad Air, iOS 12 | [AirTV 1.50 for iOS 12](https://github.com/lukeavr/airtv/actions/runs/52603192404/artifacts/18180836943) | Sideloadly |
   | Apple TV | [AirTV 1.50 for Apple TV](https://github.com/lukeavr/airtv/actions/runs/52599789534/artifacts/18179022777) | atvloadly |
   | LG TV | [AirTV 1.50 for LG TV](https://github.com/lukeavr/airtv/actions/runs/52595496055/artifacts/18176735998) | `Install AirTV.bat` |

   - In Explore, hold a movie that isn't in TorBox and mark it as watched. The tick shows on the other devices, and Trakt gets one play (A172).
   - Do the same with a show, one season, and "Mark all up to here" (A173 to A175). Every episode that has come out gets a tick. Marking a whole show skips specials.
   - With the iPad offline, mark a show you never opened. AirTV says that nothing was marked (A176).
   - Check that the iPad still connects to the LG TV. The automatic check of that did not run.
   - **iPad Air, plugged in:** mark a season as watched, and check that the show keeps its Play button. Then try quick skips, the sleep button during a video, and handing a video to the Apple TV (B3 to B6).
   - **iPad Pro:** hand a video to the Apple TV and bring it back (B3). Also say whether picture in picture shows the video and whether the X closes on the first tap (B1 and B2). You said that version works, without naming these.
3. **Share a problem report** (Settings) for anything that fails, and say which device it was.
4. **Say that 1.50 may be merged** if all is well: pull request 13 first, then 9. Merge the documents too, if that has not been done.
5. **Hand the project over.** Paste the [starting message](AirTV%20starting%20message.md) into the original project. Make sure this project starts nothing more, so that two coordinators never change the same branch.

**When you have time**

- Import a settings file in the main iPhone or iPad app. Import worked in the iOS 12 app, and was not reported for the main app.
- If Twitch goes black on the iPad again, share a problem report. You asked to treat the fix in 0.40 as working, and it was never tested for long.
- Decide on an old offer: an option to hide titles or files in the TorBox library.

## Status on 2 Jan 2027

| App | In `main` | Luke's last test | Built, not merged |
| --- | --- | --- | --- |
| iPhone and iPad, iOS 27 | 0.40 | 0.39: no notes. 0.40: asked to treat as working | 1.50, pull request 13 |
| iPadOS 16 | 0.40 (12) | 0.40 (12): works. Not yet with the Apple TV | 1.50, pull request 13 |
| Apple TV | 0.12 | 0.12: works correctly | 1.50, pull request 13 |
| LG TV | 0.16.0 | 0.16.0: no problems | 1.50, pull request 13 |
| iOS 12 | Not there | 1.0.1: closing and skipping work. 1.1.1: Trakt works | 1.50, pull request 9 (draft) |

| Branch | What it is |
| --- | --- |
| `main` | Everything up to 0.40. **Start new work here.** It replaced `next`, which is fully contained in it |
| `claude/project-thread-6vnxly` | Pull request 13, at `17cdce7` |
| `claude/project-thread-ujc5jf` | Pull request 9, at `cf61f80`. **It contains pull request 13 as well** |
| `claude/project-thread-3m8kzn` | These documents |
| The others | Merged or replaced. Nothing open is on them |

### Merging 1.50

1. Merge pull request 13 into `main`, then take 9 out of draft and merge that. Merging 9 first would bring 13 along.
2. Use merge commits, not squash: 9 shares its commits with 13, and a squash would make them conflict.
3. Put `[skip ci]` in the merge message, unless a new build is wanted. Otherwise each merge starts several Mac jobs.
4. Afterwards, take the note "What it describes" out of the functional spec and the matching line out of the design document, and update this page and the README.

## What changed since 0.35

### iPhone and iPad: 0.36 to 0.40

| Version | Changes | Pull request |
| --- | --- | --- |
| 0.36 | Titles and filters in the colour of Continue Watching over a wallpaper. The iPhone's title bar keeps its light or dark mode. Filters are as wide as their text. YouTube pauses when you go to another place. Another Twitch quality no longer rebuilds the player, which was the likely cause of a crash | [7](https://github.com/lukeavr/airtv/pull/7) |
| 0.37 | YouTube and Twitch pages on the iPhone take taps again. The bottom bar takes the wallpaper's colours, and every page scrolls clear of it. One look for the lists of streams and TorBox files | 7 |
| 0.38 | Those lists have the wallpaper behind them, because iOS puts a solid layer under large sheets. The lists of filters fade in, drawn by AirTV | 7 |
| 0.39 | Light cards in every list in light mode, and dark ones when the list opens from a movie or show's page or the player | 7 |
| 0.40 | Twitch streams survive a request that gets no answer | [10](https://github.com/lukeavr/airtv/pull/10) |

### Apple TV: 0.11 and 0.12

- **0.11** has the change of Twitch quality from 0.36.
- **0.12** ([pull request 11](https://github.com/lukeavr/airtv/pull/11)) fixes every video closing the app. `DisplayMode.swift` asks the window for something that AVKit adds, but nothing else named AVKit, so the linker left it out. AVKit is now linked in `ios/project.yml`, the build fails without it, and the code checks before asking. The crash had been there since the first Apple TV app.
- Settings has **Last crash** after a crash.
- There are two new workflows: one builds only this app, one plays a sample in a simulated Apple TV.

### LG TV

Nothing changed between 0.16.0 and 1.50.

### iPadOS 16: new

[Pull request 8](https://github.com/lukeavr/airtv/pull/8), for Luke's first 12.9-inch iPad Pro. `ipados16/prepare.py` makes the whole app from `ios/` at each build.

- Luke's notes led to posters drawn by UIKit, dark player menus, larger touch areas, a close button made by UIKit, and a picture in picture window that AirTV fills itself.
- 0.39 (11) closed as soon as a video opened. 0.40 (12) changed both suspects, the window and the close button, so which one it was is not known.

### iOS 12: new

[Pull request 9](https://github.com/lukeavr/airtv/pull/9), for Luke's first iPad Air (iPad4,1, iOS 12.5.8, 1 GB of memory). Your test app 0.2 settled the question: VLC's decoder stutters with 1080p HEVC, and Apple's decoder runs it at 2.85 times the speed needed. Luke chose a full port, with 4K HEVC offered to the TV.

- Versions 0.3, 1.0, 1.0.1, 1.1, 1.1.1, 1.1.2 and 1.50 followed. What each changed is in `ios12/README.md` on that branch.
- The iPad restarted by itself on 1.1.1, and stopped doing so once plugged in. An old battery is the likely cause, not AirTV.

### 1.50: marking what is not in TorBox

[Pull request 13](https://github.com/lukeavr/airtv/pull/13), and 9 for iOS 12. Movies, episodes, seasons and shows can be marked as watched or unwatched wherever they appear. See "Watched marks" below.

## Technical details

### How the apps share code

| App | Code | Engine | Built with |
| --- | --- | --- | --- |
| iPhone and iPad | `ios/AirTV` | mpv 0.42 in Streamyfin's MPVKit `1.1.1-av1` | Xcode 27 |
| Apple TV | `ios/AppleTV`, with `Core`, `Services` and `Player` of `ios/AirTV` | The same | Xcode 26 or 27 |
| iPadOS 16 | `ios/`, patched by `ipados16/prepare.py`, with `ipados16/Shims` | The same | Xcode 26 |
| iOS 12 | `ios12/`, with rules copied by `ios12/prepare.py` | MobileVLCKit 3.7.4 | Xcode 16.4 |
| LG TV | `tv/app`, `tv/service`, `shared` | The TV's own | Node.js |

Both `prepare.py` scripts look for exact lines in `ios/`, and stop with the name of the patch when one has moved. Run them after any change in `ios/`.

### Live streams

`Player/MPVCore.swift` gives live streams their own settings:

- `network-timeout` is 4 seconds instead of 60.
- `demuxer-lavf-o` is `live_start_index=-6,max_reload=1000`, which keeps about 11 seconds ready. The picture is about 6 seconds further behind live.
- `stream-lavf-o` also retries after 5xx answers.

`Player/LiveSession.swift` opens a stream again after 10 seconds without anything new, asks for up to 30 seconds, and keeps the last picture. Luke's report showed 20 seconds without data, then a reopening. Why a request to Twitch gets no answer there is not known.

### Watched marks

- **Record.** An ordinary position record for each movie or episode, under the ID that an addon's link has: `link:<number × 2, plus 1 for a show>:<season × 100000 + episode>`, and `:0` for a movie. There is none for a whole show. No message changed, so older versions understand it.
- **Rules.** `ios/AirTV/Core/Marking.swift`, and `tv/app/src/titles.ts` for the LG TV. Loading the lists of episodes is in `Services/TitleStore.swift` and the TV service's `episodes` call.
- **Which episodes.** Those with a date up to today at The Movie Database. One without a date can only be marked by itself. Without a key for The Movie Database, a show can only be marked as far as it is in TorBox.
- **Keeping them.** `Positions.prune` keeps watched `link:` records for good, and others for 90 days.
- **Trakt on the LG TV.** Marks of one show go together, up to 200 at once, with up to 2,000 waiting.
- **Limit.** The LG TV keeps the newest 3,000 positions. A few very long shows can fill that. The oldest marks then go from the TV and stay on the other devices.

### iPadOS 16

| Part | File in `ipados16/Shims` |
| --- | --- |
| Posters that are used again while scrolling | `Posters.swift` |
| Work that waits until scrolling stops | `Scrolling.swift` |
| Picture in picture through Apple's window for video calls | `OwnSmallWindow.swift` |
| iPadOS's own picture in picture, which stayed empty | `SmallWindow.swift` |
| The close button | `ExitButton.swift`, `PlayerExit.swift` |
| Larger touch areas | `RoomyButton.swift` |
| Stand-ins for newer parts of iOS | `NewerThan16.swift`, `Glass.swift`, `Tracking.swift` |

`@Observable` needs iOS 17, so swift-perception 2.0.11 stands in for it.

### iOS 12

- `Engine/EngineFixes.c` points two functions in VLC's own table elsewhere while the app runs. `VTIsHardwareDecodeSupported` answers yes for HEVC, and `glShaderSource` gets AirTV's conversion of HDR colours (`Engine/Shader.c`). Nothing in VLC's file changes.
- `Video/Matroska.swift` and `HEVCSettings.swift` read from an MKV file what it holds, for the 4K warning and HDR.
- Stopping VLC on the main thread froze the app. It now stops in the background, and each video gets a new player.
- VLC puts another object in `player.media` once it plays, so never compare that with your own.
- Touches go to a view above the picture. VLC's own recogniser makes the main thread wait for its drawing.
- Not there: switching on an Apple TV, YouTube, Twitch, control between iPhones and iPads, picture in picture, and the video on the lock screen.

### Rules that exist twice

The LG TV works by itself, so these rules are in Swift and in TypeScript. Nothing checks that they match.

| Rule | Swift, in `ios/AirTV` | TypeScript, in `tv` |
| --- | --- | --- |
| Marking as watched, from 1.50 | `Core/Marking.swift` | `app/src/titles.ts` |
| When a video counts as watched | `Core/Viewing.swift` | `service/src/positions.ts` |
| Which skip button shows | `Core/SkipPart.swift` | `service/src/skips.ts`, `app/src/main.ts` |
| What Trakt hears while playing | `Core/Trakt.swift` | `service/src/trakt.ts` |
| Lists in Explore | `Core/Explore.swift` | `service/src/moviedb.ts`, `app/src/explore.ts` |
| Next and current episode | `Core/Catalogue.swift` | `app/src/titles.ts` |
| Filters | `Core/TitleFilter.swift` | `app/src/filters.ts` |
| Messages | `TV/Messages.swift` | `shared/protocol.ts` |

### Builds

| Workflow | Starts by itself after a change in | Makes |
| --- | --- | --- |
| `ios.yml` | `ios`, `scripts` | iPhone, iPad and Apple TV apps, and the rules tests |
| `appletv.yml` | `ios/AppleTV`, on `claude/` branches | The Apple TV app only |
| `appletv-player.yml` | Its own files, on `claude/` branches | A test in a simulated Apple TV |
| `ipados16.yml` | `ipados16` only. **Start it by hand after a change in `ios`** | The iPadOS 16 app |
| `ios12.yml`, on pull request 9 | `ios12` only. Simulated iPads with `[screens]` in the message, or by hand | The iOS 12 app |
| `tv.yml` | `tv`, `shared`, `scripts`, `ios/Fixtures` | The LG TV app and its tests |
| `connection.yml` | The connection code, `shared`, `tv` | A check of the iPad's link to the TV service |

- GitHub is short of Macs. A job that gets none in 15 minutes is cancelled and looks like a failure without a log. Run the failed jobs again.
- Commits with `[skip ci]` start nothing. The version numbers are listed under "Version numbers" in Keeping the apps in sync.
- On Linux: `swift test` in `ios`, `scripts/test-homes.sh`, `ios12/Checks/logic.sh`, and `npm ci`, `npm run check` and `npm test` in `tv`. `scripts/check-secrets.sh` looks for keys and home addresses.

## What is not tested

| What | What is known |
| --- | --- |
| 1.50 on any device | The apps build. The rules tests and the LG TV tests pass |
| The iPad's link to the LG TV at 1.50 | `connection.yml` got no result for pull request 13. The iOS 12 app's own check of its link passed |
| `scripts/test-homes.sh` at 1.50 | Not run, because Swift could not be installed there |
| iOS 12 on a simulated iPad with iOS 18 | All eight tests passed at `b8b13cf` ([run 52596878848](https://github.com/lukeavr/airtv/actions/runs/52596878848)) |
| iOS 12 on a simulated iPad with iOS 15 | In the same run, the test of marks failed: the show's page was not open. The test now tries again, which suggests a tap that came too early. **It has not run since** |
| The last iOS 12 change, `cf61f80` | It keeps the Play button after marking a season. Built, and the simulator test was cancelled without a Mac |
| Handing a video from the iPad Pro or the iPad Air to the Apple TV | Never tried with a working Apple TV app |
| 0.40's Twitch fix | The settings were tried with mpv on Linux. Luke asked to treat it as working |

## Known problems and open points

- iPadOS 16: why Apple's own picture in picture window stays empty is not known. The one in use has no pause or skip.
- iOS 12: 4K HEVC shows no picture. Keep the iPad Air plugged in.
- The iPad dropped its connection to the TV several times in Luke's reports (network errors 53, 54 and 57) and connected again at once. Luke did not report it as a problem, and it was not looked into.
- Slow starts: 4 to 12 seconds in Luke's reports, against a target of 3. The plan for a download reader of AirTV's own is on hold.
- The crash after moving a Twitch stream, from your handover, has not been reported again.
- Real-Debrid works only through an addon.
- With a free Apple account, sideloaded apps stop after 7 days unless they are renewed.

## Luke's rules

Copy these into the project instructions.

- One shared version number for all apps (iPhone and iPad, iPadOS 16, iOS 12, Apple TV, LG TV). Version 1.50 is the first, and later releases count up from there. An app without changes in a release skips that number.
- Keep the Apple TV app in sync with the LG, iPhone and iPad apps, and bring features to the older iPads too where they can run.
- When a build is ready for Luke, mark that thread as waiting on Luke, and start no more Mac jobs from it until Luke has tested.
- iOS 12 builds pass a simulated iPad before Luke gets them. Other builds go straight to Luke's devices.
- When Luke asks for a merge, cancel the runs that it starts. `[skip ci]` in the merge message avoids them.
- Give a recommendation with any decision.
- Keep token use low: short replies, few checks.
- Don't build while Luke says notes are still coming.
- The repository is public. Never commit keys, addon addresses or personal details.

## Where each piece of work ended

| Work in this project | Result | Left to do |
| --- | --- | --- |
| Find where AirTV work left off | Done | Nothing |
| Fix build 0.35 test feedback | 0.36 to 0.39, merged | Nothing |
| iOS 16 port | 0.40 (12), merged | Test with the Apple TV |
| Twitch fixes | 0.40, merged | A report if it returns |
| Apple TV fixes | 0.12, merged | Nothing |
| iOS 12 port | 1.50, pull request 9 open | Luke's test, then the merge |
| Mark titles outside TorBox as watched | 1.50, pull request 13 open | Luke's test, then the merge |
