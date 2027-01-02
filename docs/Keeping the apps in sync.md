# Keeping the apps in sync

AirTV is three apps: the iPad and iPhone app, the Apple TV app and the LG TV app. Two more are made for older iPads: iPadOS 16 (`ipados16/`) and iOS 12 (`ios12/`, on pull request 9 until that is merged). A change to one is finished when the others have it too, or when the changelog says why they do not.

## What the Apple TV gets by itself

The Apple TV app is a second target in `ios/project.yml`. It compiles the same `Core`, `Services` and `Player` code as the iPad and iPhone app, so a rule, a service or a player change there reaches both. Every build of the `iOS` workflow makes both apps. A change that fits only one of them fails that build.

Code in those folders that needs something only one of them has goes in `#if os(iOS)` or `#if os(tvOS)`, or gets a stand-in with the same name in `ios/AppleTV/StandIns.swift` or `Hub.swift`.

Everything that belongs to one person hangs on a `Home` (`Services/Home.swift`). The iPad and iPhone app has one. The Apple TV app has one for each profile, and `Homes.shared.current` is the one on the screen. So a store in `Services` never uses `AppModel.shared` or another `shared` store: it uses `home`, and saves under the names that `home.file`, `home.secret` and `home.choice` give. `shared` is for screens. `scripts/test-homes.sh` tests this without a Mac.

## What the older iPads get by themselves

**iPadOS 16.** `ipados16/prepare.py` makes the whole app from `ios/` at each build, so nearly everything comes along. It stops and names the change when one of its patches no longer fits. By hand:

- `PosterCard`, `ExploreCard` and `CardMenu` have their own version in `ipados16/Shims/Posters.swift`.
- Something from Apple that is newer than iPadOS 16 needs a stand-in in `Shims/NewerThan16.swift` or `Glass.swift`.
- Its build starts only by hand or after a change in `ipados16/`.

**iOS 12.** `ios12/prepare.py` copies `Core` and some of `Services`, and stops in the same way. So rules come along, and screens, the player, the stores and the connection to the TV do not: they are in `ios12/AirTV` and `ios12/Link`. Keep new rules in `Core` free of SwiftUI, `async` and `AppModel`, or they cannot be copied.

## What has to be changed by hand

| Subject | iPad and iPhone | Apple TV | LG TV |
| --- | --- | --- | --- |
| Colours, wallpaper, cards, buttons | `Screens/Style.swift`, `Screens/Wallpaper.swift` | `AppleTV/Style.swift`, `Cards.swift`, `StandIns.swift` | `tv/app/src/look.ts`, `ui.ts` |
| Title, its frosting and the first heading | `FrostedTopBar` in `Screens/Wallpaper.swift`, `topSpace` in `LibraryView.swift` | `TitledPage` and `Measure` in `AppleTV/Style.swift` | `tv/app/src/ui.ts` |
| Library, Continue Watching, filters | `Screens/LibraryView.swift`, `Filters.swift` | `AppleTV/LibraryScreens.swift` | `tv/app/src/library.ts`, `filters.ts` |
| Local library: rules and storage | `Core/LocalLibrary.swift`, `Services/LocalStore.swift` | the same files | `tv/service/src/local.ts`, `tv/app/src/local.ts` |
| Shared addons: rules and storage | `Core/AddonList.swift`, `Services/StremioStore.swift` | the same files, `HomeOnTV.swift` | `tv/service/src/addons.ts` |
| Where a video carries on, whatever its source | `Core/Positions.swift`, `start(of:)` in `Services/TitleStore.swift` | the same files | `startOf` in `shared/streams.ts`, `start` in `tv/service/src/home.ts` |
| Choosing the library | `SettingsView.swift` | `SourceMenu` in `AppleTV/LibraryScreens.swift` | `chooseLibrary` in `tv/app/src/library.ts` |
| Explore and search | `Screens/ExploreView.swift` | `AppleTV/ExploreScreens.swift` | `tv/app/src/explore.ts` |
| A title's page | `Screens/TitleView.swift` | `AppleTV/TitleScreen.swift` | `tv/app/src/titles.ts` |
| Choosing a file or a stream | `Screens/WatchedMenu.swift`, `StremioView.swift` | `AppleTV/PickerScreens.swift` | `StreamList` in `tv/app/src/library.ts`, `main.ts` |
| Filters of the stream list | `StreamFilterBar` in `Screens/Filters.swift` | `StreamFilterBar` in `AppleTV/LibraryScreens.swift` | `StreamList` in `tv/app/src/library.ts` |
| Reading what an addon answers, and following its links | `Core/StremioRules.swift`, `StreamList.swift`, `Services/StremioAddon.swift` | the same files | `tv/service/src/stremio.ts`, `shared/streams.ts` |
| Player controls | `Screens/PlayerView.swift` | `AppleTV/PlayerScreen.swift`, `TVPlayback.swift` | `tv/app/src/player.ts` |
| Pairing, handoff and control | `TV/TVModel.swift`; between iPhones and iPads `Devices` | `AppleTV/Hub.swift` | `tv/service/src/hub.ts` |
| What a remote sees and can do | `Player/SessionControl.swift` | the same file | `tv/app/src/player.ts` |
| Which places are in the bottom bar | `Core/Places.swift` | none | none |
| YouTube | `Screens/YouTubeControls.swift`, `TV/YouTubeOnTV.swift` | the button in `AppleTV/LibraryScreens.swift` | the button in `tv/app/src/library.ts` |
| Profiles: names, colours and the most there can be | `Core/Profiles.swift` | the same file | `tv/service/src/home.ts`, `avatar` in `tv/app/src/profiles.ts` |
| Profiles: choosing, adding, renaming, removing | `Screens/ProfileChoice.swift`, for this device only | `AppleTV/ProfileScreens.swift` | `tv/app/src/profiles.ts` |
| Profiles: whose data and devices are whose | `Devices/DeviceKeys.swift` between iPhones and iPads | `Services/Home.swift`, `AppleTV/HomeOnTV.swift`, `Hub.swift` | `tv/service/src/home.ts`, `store.ts`, `hub.ts` |
| Export and import: the file and its rules | `Core/Backup.swift`, `Services/SettingsBackup.swift`, `Screens/BackupPages.swift` | none: gets it from a linked device | none: gets it from a linked device |
| Quality of a live channel | `Screens/QualityMenu.swift`, `Player/LiveSession.swift` | the same `LiveSession` | `tv/app/src/player.ts`, `shared/twitch.ts` |
| Messages | `TV/Messages.swift` | the same file | `shared/protocol.ts` |

Rules in `Core` also exist in TypeScript for the LG TV. The [handover](AirTV%20handover.md) lists them under “Rules that exist twice”.

## Where they differ on purpose

- The LG TV cannot play DTS, TrueHD or picture subtitles. The Apple TV plays them with the same player as the iPad.
- The iPad arranges the library for the LG TV. The Apple TV arranges its own, from the matches that the iPad sends (`matches`).
- The LG TV is woken by the MagicPacket shortcut and LG's remote control. The Apple TV is woken and opened by Apple's remote control protocol, which Apple does not publish.
- The Apple TV can only be reached while AirTV is on screen there. The LG TV has a service in the background.
- The YouTube and Twitch places are only on the iPad and iPhone, because an Apple TV cannot show websites. They are switched on in Settings there, and the TVs show their YouTube button only while YouTube is on (`online.set`). On both TVs YouTube plays in its own app, and Twitch in AirTV.
- Profiles are only on the TVs. An iPhone or iPad belongs to one person, and is linked to one profile on each TV.
- When an iPhone or iPad opens AirTV on the LG TV to hand over a video, nobody is asked who is watching. An Apple TV cannot be told why it is opened, so the question can show there for a few seconds, and goes when the video arrives.
- When the last device of a profile is forgotten, the LG TV keeps the profile's watch history and the Apple TV clears it, as before there were profiles.
- The LG TV takes addons whose address begins with `http`. The iPhone, iPad and Apple TV take them only from the home network, because Apple's rules for connections stay as strict as they are.
- Export and import of settings is only on the iPhone and iPad, because the TVs cannot open or save files. What is imported there reaches the linked TV through the usual messages. Something new that the TVs keep has to be in the file too, and has to be sent after an import.
- Control between iPhones and iPads is only in that app. A TV plays what it is sent, and its own screens do not offer to move a video.

## Version numbers

Every app has the same version number, from 1.50 on. A new version gets the next number, for every app that it changes. An app without a change skips it. The numbers are in `ios/project.yml`, once for the iPhone and iPad and once for the Apple TV, and in `tv/app/static/appinfo.json`, where webOS wants three parts, such as `1.50.0`. The iPadOS 16 app takes the number of the iPhone and iPad.

## For every change

1. Look up the subject in the table, and change all three columns. Then run `python3 -I ipados16/prepare.py` and `python3 -I ios12/prepare.py`, and change the older iPads where needed. The iOS 12 app has its own number, in `ios12/project.yml`.
2. Run `swift test` in `ios`, `scripts/test-homes.sh`, and the tests in `tv` when that changed.
3. In the changelog, name the three apps under “What changed”, or say which one is left out and why.
4. Give test steps for each app that changed.
