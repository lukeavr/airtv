# Keeping the apps in sync

AirTV is three apps: the iPad and iPhone app, the Apple TV app and the LG TV app. A change to one is finished when the other two have it too, or when the changelog says why they do not.

## What the Apple TV gets by itself

The Apple TV app is a second target in `ios/project.yml`. It compiles the same `Core`, `Services` and `Player` code as the iPad and iPhone app, so a rule, a service or a player change there reaches both. Every build of the `iOS` workflow makes both apps. A change that fits only one of them fails that build.

Code in those folders that needs something only one of them has goes in `#if os(iOS)` or `#if os(tvOS)`, or gets a stand-in with the same name in `ios/AppleTV/StandIns.swift` or `Hub.swift`.

## What has to be changed by hand

| Subject | iPad and iPhone | Apple TV | LG TV |
| --- | --- | --- | --- |
| Colours, wallpaper, cards, buttons | `Screens/Style.swift`, `Screens/Wallpaper.swift` | `AppleTV/Style.swift`, `Cards.swift`, `StandIns.swift` | `tv/app/src/look.ts`, `ui.ts` |
| Title, its frosting and the first heading | `FrostedTopBar` in `Screens/Wallpaper.swift`, `topSpace` in `LibraryView.swift` | `TitledPage` and `Measure` in `AppleTV/Style.swift` | `tv/app/src/ui.ts` |
| Library, Continue Watching, filters | `Screens/LibraryView.swift`, `Filters.swift` | `AppleTV/LibraryScreens.swift` | `tv/app/src/library.ts`, `filters.ts` |
| Local library: rules and storage | `Core/LocalLibrary.swift`, `Services/LocalStore.swift` | the same files | `tv/service/src/local.ts`, `tv/app/src/local.ts` |
| Choosing the library | `SettingsView.swift` | `SourceMenu` in `AppleTV/LibraryScreens.swift` | `chooseLibrary` in `tv/app/src/library.ts` |
| Explore and search | `Screens/ExploreView.swift` | `AppleTV/ExploreScreens.swift` | `tv/app/src/explore.ts` |
| A title's page | `Screens/TitleView.swift` | `AppleTV/TitleScreen.swift` | `tv/app/src/titles.ts` |
| Choosing a file or a stream | `Screens/WatchedMenu.swift`, `StremioView.swift` | `AppleTV/PickerScreens.swift` | `tv/app/src/main.ts` |
| Player controls | `Screens/PlayerView.swift` | `AppleTV/PlayerScreen.swift`, `TVPlayback.swift` | `tv/app/src/player.ts` |
| Pairing, handoff and control | `TV/TVModel.swift`; between iPhones and iPads `Devices` | `AppleTV/Hub.swift` | `tv/service/src/hub.ts` |
| What a remote sees and can do | `Player/SessionControl.swift` | the same file | `tv/app/src/player.ts` |
| Which places are in the bottom bar | `Core/Places.swift` | none | none |
| YouTube | `Screens/YouTubeControls.swift`, `TV/YouTubeOnTV.swift` | the button in `AppleTV/LibraryScreens.swift` | the button in `tv/app/src/library.ts` |
| Messages | `TV/Messages.swift` | the same file | `shared/protocol.ts` |

Rules in `Core` also exist in TypeScript for the LG TV. The handover document lists them under “Rules that exist twice”.

## Where they differ on purpose

- The LG TV cannot play DTS, TrueHD or picture subtitles. The Apple TV plays them with the same player as the iPad.
- The iPad arranges the library for the LG TV. The Apple TV arranges its own, from the matches that the iPad sends (`matches`).
- The LG TV is woken by the MagicPacket shortcut and LG's remote control. The Apple TV is woken and opened by Apple's remote control protocol, which Apple does not publish.
- The Apple TV can only be reached while AirTV is on screen there. The LG TV has a service in the background.
- The YouTube and Twitch places are only on the iPad and iPhone, because an Apple TV cannot show websites. They are switched on in Settings there, and the TVs show their YouTube button only while YouTube is on (`online.set`). On both TVs YouTube plays in its own app, and Twitch in AirTV.
- Control between iPhones and iPads is only in that app. A TV plays what it is sent, and its own screens do not offer to move a video.

## For every change

1. Look up the subject in the table, and change all three columns.
2. Run `swift test` in `ios`, and the tests in `tv` when that changed.
3. In the changelog, name the three apps under “What changed”, or say which one is left out and why.
4. Give test steps for each app that changed.
