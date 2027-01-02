# Changelog

## Titles outside TorBox can be marked as watched (1.50, all apps)

From this version on, every app has the same version number. An app that a version does not change skips that number.

### What changed

- **iPhone, iPad, iPadOS 16, Apple TV and LG TV:** Mark as watched and Mark as unwatched are also there for what is not in TorBox: on posters in the Library and Explore, on the page of a title, on seasons and episodes, and on a next episode in Continue Watching.
- A season or a show takes every episode that has come out, by The Movie Database's dates. For a show that is partly in TorBox, that now includes the episodes that are not. An episode without a date can be marked by itself.
- Mark show leaves out specials that are not in TorBox. Those can be marked by themselves, or with the specials as a season.
- A show that is not in TorBox gets the tick on its poster when all its episodes have been watched. When a new one comes out, the tick goes. The filter Watched follows the same rule.
- When the list of episodes cannot be loaded, the app says that not everything was marked.
- Marks reach the other devices and Trakt as before.
- **LG TV:** the marks of one show reach Trakt together, instead of one each second, and no longer stop at the last 100.
- **iOS 12:** follows on its own branch, with the same rules.

### How

- No new kind of record. A movie or episode without a file has a position record under the ID that an addon's link to it has (`link:15:100002`), so older versions of the apps understand it too.
- The rules are in `Core/Marking.swift` and, for the LG TV, in `titles.ts`. Loading the lists of episodes is in `TitleStore.swift` and the new `episodes` call of the TV's service.
- A watched mark without a file is no longer forgotten after 90 days.
- The LG TV still keeps the newest 3,000 positions. A few very long shows can fill that; the oldest marks then go from the TV, and stay on the other devices.

### Test steps

A172 to A176 in the functional spec.

## The Apple TV app closed when a video started (Apple TV 0.12)

### Cause

When a video starts, the app asks the TV for the video's frame rate and HDR. It does that through something that Apple's AVKit adds to every window. The code named nothing else in AVKit, so the linker left AVKit out of the app, and the question ended the app. This has been in the code since the first Apple TV app (0.1). It happened with videos chosen on the Apple TV and with ones handed over. It was found by playing a sample in a simulated Apple TV; Luke's own crash gave no report, so that it is the same one is inferred from when it happens.

### What changed

- **Apple TV:** AVKit is always part of the app, and the build fails without it. If it were ever missing, the video plays without changing the TV.
- **Apple TV:** if the app ever closes by itself, Settings shows **Last crash** the next time, with where it happened. A photo of that page is enough for a report. It holds no titles, links or keys.
- **Apple TV:** 0.12 also has the Twitch changes of 0.40, below.
- The iPhone, iPad and LG TV apps do not change.
- **Builds:** `appletv.yml` builds only the Apple TV app, and `appletv-player.yml` plays a sample in a simulated Apple TV: chosen there, with subtitles, a pause and a skip, and handed over. Both use GitHub's usual Macs.

### Files

- `ios/project.yml`, `AppleTV/DisplayMode.swift`, `CrashNote.swift` (new), `AirTVForAppleTV.swift`, `SettingsScreens.swift`, `Services/EventLog.swift`
- `.github/workflows/appletv.yml`, `appletv-player.yml`, `ios.yml`, `scripts/appletv-player.sh`

### Test steps

A170 and A171 in the functional spec.

### Tested

Luke tested 0.12 on the Apple TV on 29 December 2026: it works correctly. Last crash in Settings has not been seen there, because nothing crashed.

## AirTV for iPadOS 16 (0.37 and later)

### What changed

- **New:** the whole app for iPads that stop at iPadOS 16, for the first 12.9-inch iPad Pro. It is not a separate app: `ipados16/prepare.py` makes it from the code in `ios/` each time it is built, so later changes come along. The code in `ios/` is not changed for it.
- What came after iPadOS 16 is filled in under Apple's own names. Liquid Glass is a plain blur, and over a video a dark background. iPadOS decides the room above a list and between its sections.
- Foreign titles are not translated on this iPad.
- Views follow changes through [swift-perception](https://github.com/pointfreeco/swift-perception) 2.0.11 (MIT), because `@Observable` needs iOS 17.
- It is built with Xcode 26, for which GitHub has more Macs. Start **iPadOS 16** under Actions for each new version. If the main app has moved on and a change no longer fits, `prepare.py` stops and names it.

**After Luke's test of 0.37:** it works very well on the iPad Pro. The TV is not tested yet, and the Library and Explore stutter a little while scrolling. From 0.38 on, only in this app:

- The touch and hold menu of a poster is made once the page stands still, one at a time. It goes through every episode of a show, for every poster that comes on screen.
- Pictures are prepared one after another, behind everything else.
- The tick on a watched poster has a plain border, without a blur of its own.
- Cards and watch positions are found directly, instead of by going through the library.
- The problem report says how many pictures came late while scrolling, by place. **The causes are found by reading the code, not measured.**

**After Luke's test of 0.38:** scrolling was not better. The problem report shows about a third of the pictures coming late, on both pages, so the app itself was too busy.

- The posters of the Library and Explore are now drawn by UIKit (`ipados16/Shims/Posters.swift`). SwiftUI built every card from nothing when it scrolled into view. Now a card that leaves the screen is used again, and only the rows near the screen have cards at all.
- A poster is made in its own size with its corners cut off, away from the main thread, so that nothing is clipped while it moves.
- The menu of a poster is made when a finger rests on it, not before.
- All rows of the Library have the same height, with room for two lines of name.
- The problem report also says how busy the app was while scrolling. Many late pictures with a low number would mean that drawing is the slow part.

**Also from Luke's test of 0.38:**

- The menus of the player (skip times, audio, subtitles and Play on) opened blank. They were there, in white on white: the player is dark in light mode too, but iPadOS 16 draws the popover itself in the mode of the device. They now have a dark background.
- The buttons of the player often took several taps. Read from the code, not measured: only the small symbol took touches, and a tap beside it went to the video, which showed or hid the controls. The whole room of a button now takes touches, also in the live player, the remote and YouTube's controls. The first tap on the picture also shows the controls at once.
- The picture in picture window opened empty. The sound goes on, it is the same from the Home Screen and with 1080p without HDR, and it does not open by itself on leaving AirTV. **The cause is not proven.** The video's layer is now that of its view, as in Apple's example, and the picture starts again once the window is open. The problem report says what iPadOS makes of it, on the lines that start with "Small window".

**After Luke's test of 0.39:** scrolling is smooth. The picture in picture window still opened empty and did not open by itself, and closing the player still took several taps, playing or paused.

- Picture in picture now uses the window that Apple has for video calls, which AirTV fills itself (`Shims/OwnSmallWindow.swift`). **It has no pause and skip buttons**; pause from Control Centre, or go back to AirTV. Why iPadOS's own kind stays empty is not known. To try that one again, now made once the video is on the screen, touch and hold the picture in picture button.
- The button that closes the player is made by UIKit. It pauses the video at once and closes the player directly, and a tap just beside it counts too. The problem report says when it was tapped and how long closing took.
- The menus of the player are dark whatever the mode.
- The rows of Folders make their touch and hold menu once the page stands still, as the posters did. The report for 0.39 showed most late pictures there.

**After Luke's test of 0.39 (11):** AirTV closed as soon as a video opened. Which of the two new parts did it is not known: the small window or the button that closes the player.

- The button takes its touches in another way, and the small window is only offered while a video plays.
- If AirTV closes right after the small window is offered, the next start leaves that window out, so that videos play. The picture in picture button then opens iPadOS's own kind.
- The problem report says why AirTV closed by itself, on a line that starts with "AirTV closed by itself".

### Files

- New: `ipados16/`, `.github/workflows/ipados16.yml`

### Test steps

1. Install it and add the TorBox key, or import the settings file from another device.
2. Go through every place in the bottom bar, with and without a wallpaper, in light and dark mode. Check that titles, filters and the last row of each page can be read and tapped.
3. Open a movie and a show, mark an episode as watched and go back. The mark shows at once, on the page and in the library.
4. Play H.264 1080p, HEVC 8-bit, HEVC 10-bit and 4K, about 2 minutes each. Note which stutter or stay black.
5. During a video: skip, scrub, change audio and subtitles, swipe for volume and brightness, and use picture in picture.
6. Open the stream list of a title and play a stream.
7. Play something on the TV, use the remote, and bring it back to the iPad.
8. Open YouTube and Twitch, and play one of each.
9. Leave AirTV during a video, lock the iPad, and come back.
10. Share the problem report from Settings.

### What has not run on a device

Playing to and controlling a TV, and the smoother scrolling. Luke has not said how each video format plays.

## Twitch pauses on the iPad (0.40)

### Cause

Luke's report shows a stream that got nothing new for 20 seconds, with nothing left to play, and was then opened again. A test with a stand-in for Twitch gives the same picture when one request never gets an answer: the player waited up to 60 seconds for it, while only 5 seconds of video were ready. In the same test, a few seconds of refused requests, or a list without new parts, made the player take the stream as finished. Why a request to Twitch gets no answer on that connection is not known.

### What changed

- **iPhone, iPad and Apple TV:** a request for a live stream that gets no answer is given up after 4 seconds and made again. Refused requests are made again too, and a list without new parts no longer ends the stream.
- **iPhone, iPad and Apple TV:** about 11 seconds of a live stream are kept ready instead of 5, so a short break is not seen. The picture is about 6 seconds further behind the live moment.
- **iPhone, iPad and Apple TV:** if the stream still stops, it is opened again after 10 seconds instead of 20. The last picture is meant to stay on the screen, instead of black, and Twitch is asked for up to 30 seconds while the connection is away.
- **Problem report:** says how long a live stream waited, and how many requests failed.
- The version of the Apple TV app is not raised here. The LG TV app has another player and does not change.

### Files

- `Player/MPVCore.swift`, `Player/LiveSession.swift`, `Screens/LivePlayerView.swift`, `AppleTV/LiveScreen.swift`

### Test steps

A168 and A169 in the functional spec.

### What has not run on a device

All of it. The settings of the player were tested with mpv 0.37 on Linux, not with the app's own player.

## Notes on build 0.38 (0.39)

### What changed

- **iPhone and iPad:** in light mode, the rows of every list have light cards with black text, also over a dark wallpaper: streams, TorBox files, Folders and the search results. The system drew the cards in the mode of the whole list, which was dark there so that text on the wallpaper is white. A list has the mode of its cards now: that of the device, or dark when the page of a movie or show, or the player, opened it. Only what stands on the wallpaper itself keeps the white text.
- The Apple TV and LG TV apps do not change.

### Files

- `Screens/Wallpaper.swift` (`CardList`, `OnWallpaper`, `CardRows`), `Style.swift`, `StremioView.swift`, `WatchedMenu.swift`, `LibraryView.swift`, `Services/Appearance.swift`

### Test steps

A166 and A167 in the functional spec.

### What has not run on a device

All of it.

## Notes on build 0.37 (0.38)

### What changed

- **iPhone and iPad:** the lists of streams and of TorBox files have the clear wallpaper of the Library behind them, with its cards and its frosted title bar. In 0.37 they were meant to show the page behind them, but iOS puts a solid layer under every large sheet, so the background came out pale and solid.
- **iPhone and iPad:** the filters of those lists start 32 points below Close, so the frosting ends half way between the two. The list had ignored the margin that was to give half of that room. It belongs to the first row now.
- **iPhone and iPad:** the list of a filter fades in below it. The system’s menu grew out of a drop of glass that squashed the filter. This is the same for the filters of the Library and Explore, and for Providers.
- **iPhone and iPad:** the cross and the text of Clear are as close together as in the other filters.
- **iPhone and iPad:** the number of TorBox files has the look and place of the number of streams.
- The Apple TV and LG TV apps do not change.

### Files

- `Screens/FilterList.swift` (new), `Filters.swift`, `Style.swift` (`PickerPage`, `PickerTop`), `Wallpaper.swift` (`pickerBackground`), `StremioView.swift`, `WatchedMenu.swift`, `ExploreView.swift`, `RootView.swift`, `Services/Appearance.swift`, `Core/AccentMatch.swift`

### Test steps

A161, A162, A164 and A165 in the functional spec.

### What has not run on a device

All of it.

## Notes on build 0.36 (0.37)

### What changed

- **iPhone:** the pages of YouTube and Twitch are clear and take taps again. The new title bar of 0.36 put a frosted layer over them. Websites have the bar of the iPad now, because nothing scrolls under it there.
- **iPhone and iPad:** over a wallpaper, the items of the bottom bar and the choices of More have the colour of Continue Watching. The glass takes the colour of the wallpaper, and the chosen item a shade of the accent that can be read on it.
- **iPhone and iPad:** every page can be scrolled until its last row is above the bottom bar, and above the bars for what plays elsewhere. A website ends above them.
- **iPhone and iPad:** the first filter of the stream list, such as Clear, is whole. The rounded corner of the list's row cut into it. The filters now scroll through the whole width of the menu.
- **iPhone and iPad:** the stream list has 32 points between Close and the filters, instead of 16, and the frosting ends half way.
- **iPhone and iPad:** the lists of streams and of TorBox files are see-through: the page behind them shows, blurred, under the frosting of the title bar at half its strength. Increase Contrast makes them more solid, and without a wallpaper they stay plain.
- **iPhone and iPad:** the list of TorBox files has the title, the Close button and the room below them of the stream list.
- **iPad:** the magnifying glass of the search has the accent, like the buttons beside it.
- The Apple TV and LG TV apps do not change.

### Files

- `Screens/Wallpaper.swift`, `Style.swift` (`PickerPage`), `StremioView.swift`, `WatchedMenu.swift`, `Filters.swift`, `BottomBar.swift`, `RootView.swift`, `PageSearch.swift`, `OnlineView.swift`, `Services/Appearance.swift`, `Core/AccentMatch.swift`, `CoreTests/AccentTests.swift`

### Test steps

A157 to A163 in the functional spec.

### What has not run on a device

All of it. The search on the iPad belongs to iOS, which has no official way to colour its magnifying glass, so that one is the least certain.

## Notes on build 0.35 (0.36, Apple TV 0.11)

### What changed

- **iPhone:** the frosting behind a page's title keeps the light or dark mode of the device while the page scrolls. iOS chose it by what scrolled underneath. Its effect is off there now, and the wallpaper itself lies under the frosting. The iPad keeps its bar.
- **iPhone and iPad:** over a wallpaper, the titles of all pages and sheets and the text of all filters have the colour of Continue Watching. In light mode over a dark wallpaper that is white. The frosting behind them is then a little darker or has more of the accent, just enough to read white text (3 to 1, or 4.5 with Increase Contrast).
- **iPhone and iPad:** a filter is as wide as its text again after a choice, in the list of streams, the Library and Explore.
- **iPhone and iPad:** a YouTube video or live is paused on going to another place in AirTV. One in the small window plays on, until it is put back on the page. Leaving AirTV does not pause anything.
- **iPhone, iPad and Apple TV:** another quality for a Twitch stream replaces the old one in the player, without asking Twitch again. Before, the player was stopped, its picture taken down and built again. **The cause of the crash on the iPad is inferred, not proven.** The problem report now names each change of quality.
- The LG TV app does not change.

### Files

- `Services/Appearance.swift`, `Core/AccentMatch.swift` (`WhiteTextFrosting`), `Screens/Wallpaper.swift`, `PageSearch.swift`, `Filters.swift`, `StremioView.swift`, and `pageTitle` in the other pages
- `Player/LiveSession.swift`, `MPVCore.swift`, `Devices/YouTubeHere.swift`, `TV/YouTubePage.swift`, `Screens/RootView.swift`

### Test steps

A152 to A156 in the functional spec.

### What has not run on a device

All of it.

## One row of buttons, Settings and Twitch on the TVs (0.35, Apple TV 0.10, LG TV 0.16.0)

### What changed

- **Apple TV and LG TV:** the first page has one row of buttons: Search, Explore, YouTube, Twitch, Settings and More, with Refresh at the right end. YouTube and Twitch show when they are on in the iPhone or iPad's settings. On the LG TV, Explore has Refresh in its row too. The Apple TV shows its name in Settings, because the row needs the room.
- **Apple TV and LG TV:** Settings has the profiles, the library shown, the Stremio addons, Twitch, and the linked iPhones and iPads with **Unlink**. More has All titles and a page for each kind. Unlinking a device and removing an addon are asked first.
- **Apple TV and LG TV:** the Twitch button shows the live channels you follow, which play in AirTV, or opens a Twitch app. The page also has the channels that played on that TV, and a field for another channel. The choice, the account and the app belong to one profile on one TV.
- **LG TV:** the app can be Twitch, Twitch Lite, Twitch AdFree, another one that the TV lists, or one whose app id is typed. **Apple TV:** it is Twitch's own app.
- **iPhone and iPad:** Settings, YouTube and Twitch, has a field for a Twitch Client ID, which goes to the TVs and is in the exported settings. `online.set` also has `twitch` and `twitchClient`.
- Signing in uses Twitch's code for devices without a keyboard, with only the right to read which channels are followed. The sign-in stays on the TV: in the Keychain on the Apple TV, and in AirTV's own database on the LG TV, like the other keys.

### Files

- `AppleTV/SettingsScreens.swift`, `TwitchAccount.swift`, `LibraryScreens.swift`, `Style.swift`, `Hub.swift`, `HomeOnTV.swift`, `Core/Twitch.swift`, `Screens/SettingsView.swift`
- `tv/app/src/library.ts`, `tv/service/src/twitchaccount.ts`, `hub.ts`, `home.ts`, `shared/twitch.ts`

### Test steps

A147 to A151 in the functional spec.

### What has not run on a device

All of it. Whether LG lets AirTV list the TV's apps, and whether Twitch's app on the Apple TV opens from AirTV, is only known after a test. Neither has a documented answer.

## YouTube's desktop site and picture in picture (0.35)

### What changed

- **iPhone and iPad:** **Desktop site**, under More on YouTube's page, changes to the desktop site and back. The page and the place in the video stay, and AirTV remembers the choice on that device.
- **iPhone and iPad:** a button on YouTube's page puts the video in the small window, which stays when AirTV is left. iOS does not open that window by itself for a video on a web page, unless it fills the screen. That works already.
- **iPhone and iPad:** Home of YouTube's page is under More too, to make room.
- **Apple TV and LG TV:** no change. They play YouTube in its own app.

### Files

- `Screens/SiteBrowser.swift`, `OnlineView.swift`, `YouTubeControls.swift`, `TV/YouTubePage.swift`, `YouTubeQualityOnPage.swift`, `YouTubeOnTV.swift`, `Devices/YouTubeHere.swift`, `Core/YouTube.swift`

### Test steps

A144 to A146 in the functional spec.

### What has not run on a device

All of it. The page's scripts ran in a browser against a copy of the player, not against YouTube.

## Page titles with the frosting of the filters (0.35)

### What changed

- **iPhone and iPad:** the bar behind the title of every page and sheet has the same frosting as the filters of the Library and Explore: as solid as a card, with 30% of the accent over it. Its size and place do not change.
- The Apple TV and LG TV apps do not change, because this was asked for on iOS.

### Files

- `ios/AirTV/Screens/Wallpaper.swift` (`FilterFrosting`), `Services/Appearance.swift`, `Core/AccentMatch.swift`, `CoreTests/AccentTests.swift`

### Test steps

1. With a wallpaper on, open the Library and Explore in light and dark mode. The bar behind the title matches the filters.
2. Open the other places, a folder, a sheet and several pages of Settings. Each has the same bar, and every title and button is easy to read.
3. On the iPad, tap a text field on a page of Settings. The keyboard opens and nothing freezes.

### What has not run on a device

All of it.

## YouTube between iPhones and iPads (0.35)

### What changed

- **iPhone and iPad:** a YouTube video or live that plays on one shows on the others, with the bar, the remote, the volume buttons and the lock screen. It can move between them, and to YouTube's app on the TV.
- **iPhone and iPad:** the remote for such a video has the **Quality** button too, when YouTube's page offers a choice.
- **iPhone and iPad:** holding the TV button on YouTube's page also lists the other iPhones and iPads.
- **iPhone and iPad:** the list of the remote's wide button should no longer flash. It was made anew every second, with each report from the device that plays.
- **iPhone and iPad:** a video that starts on another device no longer stops YouTube's page here.
- **iPhone and iPad:** the app closed once after a Twitch stream was moved away from an iPhone. The cause is not known. A button of the lock screen that iOS reports in an unusual way could have ended the app, and no longer can. The problem report now says when another device stops a video here.
- **Apple TV and LG TV:** no change. They play YouTube in its own app.

### Files

- New: `Devices/YouTubeHere.swift`
- `Core/YouTube.swift`, `TV/YouTubePage.swift`, `YouTubeOnTV.swift`, `TVControls.swift`, `Player/NowPlaying.swift`, `Devices/SharedPlayer.swift`, `OtherDevice.swift`, `PlaybackSource.swift`, `Screens/MoveMenu.swift`, `RemoteView.swift`, `RootView.swift`, `SiteBrowser.swift`, `YouTubeControls.swift`

### Test steps

A140 to A143 in the functional spec.

### What has not run on a device

All of it. It has not been compiled with Apple's tools yet, because that needs a Mac build.

## Volume buttons, lock screen and quality for YouTube on the TV (0.35)

### What changed

- **iPhone and iPad:** while YouTube plays on the TV, the volume buttons change the TV's volume, and the video shows in Control Centre and on the lock screen with its name, place, pause and skips. This works as for AirTV's own videos.
- **iPhone and iPad:** AirTV stays connected to YouTube on the TV while the device is locked. When YouTube ends the connection or the network is away for a moment, AirTV connects again by itself.
- **iPhone and iPad:** the remote for YouTube on the TV can choose the quality, for a TV whose YouTube app says which ones it has. If the TV does not change it, AirTV says so.
- **Apple TV and LG TV:** no change.

### Files

- New: `TV/YouTubeQualityOnPage.swift`
- `YouTubeOnTV.swift`, `YouTubeRemote.swift`, `YouTubeControls.swift`, `TVControls.swift`, `Core/YouTube.swift`, `CoreTests/YouTubeTests.swift`

### Test steps

See `airtv-youtube-test.md`, version 2.5, step 4.

### What has not run on a device

All of it. iOS decides which video Control Centre shows, so it could still show the paused video of YouTube's page. YouTube does not document the message that sets the quality, so a TV can ignore it.

## The quality of a live channel on the remote (0.35, Apple TV 0.10, LG TV 0.16.0)

### What changed

- **iPhone and iPad:** while a Twitch channel plays on a TV or on another iPhone or iPad, the remote has a **Quality** button beside Stop. It lists what the channel offers, such as 1080p60, 720p60 and Audio only, with a tick at the one in use.
- **Apple TV:** plays the quality chosen on the remote, and keeps it for the next channel. The channel starts again at the live moment.
- **LG TV:** the same. Its list also has **Auto**, with which the TV chooses by its connection. That is how it starts, as before. If the TV cannot play a chosen quality, it goes back to Auto for that channel.
- The TV or device that plays has to have this version too. Otherwise the button is not there.
- Videos from TorBox have no choice of quality, because each file has only one.

### Files

- New: `Screens/QualityMenu.swift`
- `RemoteView.swift`, `SessionControl.swift`, `Messages.swift`, `SharedPlayer.swift`, `AppleTV/TVPlayback.swift`
- `shared/protocol.ts`, `shared/twitch.ts`, `tv/service/src/twitch.ts`, `hub.ts`, `main.ts`, `tv/app/src/player.ts`, `main.ts`

### Test steps

1. Hand a live Twitch channel to the Apple TV, open the remote and tap the cog. Choose 480p. The channel starts again with a softer picture, and the tick moves.
2. Stop, and hand over another channel. It starts in 480p. Choose the best quality again.
3. Do both steps with the LG TV. Try every quality once, also Audio only, and end with Auto.
4. Play a channel on the iPad, and change its quality from the iPhone's remote. Do it the other way round too.
5. Play a video from TorBox. The remote has no cog.

### What has not run on a device

All of it. The LG TV app has passed its tests on a computer with a stand-in for Twitch. Whether the LG TV plays one quality by itself as well as the whole list is not known yet. The new menu on the iPhone and iPad has not been compiled yet, because that needs a Mac build.

## Export and import of settings (0.35)

### What changed

- **iPhone and iPad:** Settings, Export and import. **Export settings** makes a text file with the keys, addons, local library, Continue Watching, watched marks, matched titles, settings and wallpaper. It can be changed in a text editor. **Import settings** shows what is in a file and lets you choose, and is also on the first screen of a new device.
- **iPhone and iPad:** the sign-in to Trakt and the links with TVs are not in the file. AirTV says after an import what is left to do.
- **Apple TV and LG TV:** no change to these apps, because they cannot open or save files. The linked device sends them what was imported, now also a TorBox key that was changed by the import.

### Files

- New: `Core/Backup.swift`, `Services/SettingsBackup.swift`, `Screens/BackupPages.swift`, `CoreTests/BackupTests.swift`, `HomeTests/Tests/ImportTests.swift`
- `AppModel.swift`, `TitleStore.swift`, `LocalStore.swift`, `TraktStore.swift`, `Appearance.swift`, `TVModel.swift`, `PairedTV.swift`, `SettingsView.swift`, `WelcomeView.swift`, `ReportShare.swift`, `scripts/test-homes.sh`

### Test steps

See `airtv-export-import-test.md`.

### What has not run on a device

All of it. The file, its rules and the stores have passed their tests on a computer. The new pages have not been compiled yet, because that needs a Mac build.

## Notes on 0.34 (0.35, Apple TV 0.10, LG TV 0.16.0)

### What changed

- **All apps:** a movie or episode keeps its place when it plays from another source, such as a file in TorBox, a torrent from an addon or an addon's own link. The same source carries on exactly there, another one 10 seconds earlier. Watched marks and Continue Watching follow the source that was used last.
- **All apps:** a main TV and the devices linked to it, or to one of its profiles, share their addons. Adding or removing one on a device or TV does the same on the others. Lists that differ are joined the first time. Clear saved data no longer removes them from the TV and the other devices. All of them need this version.
- **iPhone and iPad:** the title of the stream list is larger, 26 points, and in the middle of the menu. A long one gets smaller or takes two lines, so that it stays clear of the Close button.
- **iPhone and iPad:** on the first page of Explore, the space below the filters is the same as the space above them. Pages with filters have 16 points between the filters and the posters.
- **iPhone and iPad:** the frosting above the list of streams ends higher, and there is less space around the filters. The number of streams and the addons that are still being asked are on one line. The Apple TV and the LG TV have neither that frosting nor a Close button, so nothing changes there.

### Files

- New: `Core/AddonList.swift`, `CoreTests/AddonTests.swift`, `tv/service/src/addons.ts`
- `Core/Positions.swift`, `Catalogue.swift`, `CardMenus.swift`, `Services/TitleStore.swift`, `StremioStore.swift`, `AppModel.swift`, `PlayerSession.swift`, `RootView.swift`, `WatchedMenu.swift`, `Messages.swift`, `TVModel.swift`
- `Screens/StremioView.swift`, `StremioSettingsView.swift`, `Wallpaper.swift`, `Style.swift`, `AppleTV/Hub.swift`, `HomeOnTV.swift`, `TVPlayback.swift`, `PickerScreens.swift`, `AirTVForAppleTV.swift`
- `shared/protocol.ts`, `streams.ts`, `tv/service/src/home.ts`, `hub.ts`, `main.ts`, `store.ts`, `tv/app/src/titles.ts`, `library.ts`

### Test steps

See `airtv-stream-providers-test.md`.

### What has not run on a device

All of it. The new layout on the iPhone and iPad has not been compiled or seen.

## The addons' own links, and stream filters (0.34, Apple TV 0.9, LG TV 0.15.0)

### What changed

- **All apps:** a stream that is not a torrent for TorBox plays from the addon's own link. This is meant to make AIOStreams, Comet and MediaFusion work with a TorBox key, and any addon with a Real-Debrid key. The key stays in the addon. Continue Watching, watched marks, Trakt, skip times, next episode, subtitles and moving between devices work as for other videos.
- **All apps:** the list of streams opens at once and fills as each addon answers.
- **All apps:** two filters at the top of that list, debrid service and addon, with the look of the filters in the Library and Explore. They are remembered for every title, and for each profile on the TVs.
- **All apps:** languages, subtitle mark, peers and size are also read from MediaFusion, AIOStreams and Comet, and each stream shows its debrid service.
- **All apps:** addon faults fixed. IMDb IDs are asked first, because most addons know nothing else. An addon has 30 seconds to answer. An addon's error messages are shown as messages. Addresses that begin with `stremio://` can be pasted.
- **iPhone, iPad and Apple TV:** an addon on the internet whose address begins with `http` is refused with an explanation. The LG TV takes it.

### Files

- New: `Core/StreamList.swift`, `LinkedTitles.swift`
- `Core/StremioRules.swift`, `FileID.swift`, `Catalogue.swift`, `UpNext.swift`, `Trakt.swift`, `CardMenus.swift`, `Services/StremioAddon.swift`, `StremioStore.swift`, `TorBox.swift`, `AppModel.swift`, `TitleStore.swift`, `TraktStore.swift`
- `Messages.swift`, `TVModel.swift`, `OtherDevice.swift`, `PlaybackSource.swift`, `PlayerSession.swift`, `SessionControl.swift`, `NowPlaying.swift`, `StremioView.swift`, `Filters.swift`, `Cards.swift`, `LibraryView.swift`, `RemoteView.swift`
- `AppleTV/PickerScreens.swift`, `LibraryScreens.swift`, `Cards.swift`, `TVPlayback.swift`
- `shared/protocol.ts`, `internal.ts`, `streams.ts`, `tv/service/src/stremio.ts`, `fetch.ts`, `main.ts`, `hub.ts`, `home.ts`, `store.ts`, `moviedb.ts`, `tv/app/src/library.ts`, `main.ts`, `titles.ts`, `player.ts`

### Test steps

See `airtv-stream-providers-test.md`.

### What has not run on a device

All of it. The LG TV app and the shared rules have passed their tests on a computer, with made-up addons. No real addon or debrid account was used. The apps for the iPhone, iPad and Apple TV build without errors, but their screens have not been tried.

## Profiles on the TVs (0.33, Apple TV 0.8, LG TV 0.14.0)

### What changed

- **LG TV and Apple TV:** profiles. Each has its own libraries, Continue Watching, watched marks, TorBox key, Trakt sign-in, key for The Movie Database, addons, YouTube button, accent, wallpaper and languages. Everything that was on the TV belongs to the first profile, and no device has to be linked again.
- **LG TV and Apple TV:** a circle with the profile’s letter at the top of the first page, Explore, Search and All titles. It opens a page to switch, add, rename and remove profiles.
- **LG TV and Apple TV:** with more than one profile, AirTV asks who is watching each time it starts. With one, it never asks.
- **iPhone and iPad:** each is linked to one profile on a TV. A device that is added to a TV with several profiles chooses one, or makes a new one. Settings, TV, Profile changes it later without a new code.
- **iPhone and iPad:** handing over changes the TV to the device’s profile. While someone else’s video plays there, AirTV asks before it takes its place.
- **iPhone and iPad:** devices of the same profile on the same TV can control each other, also when the TV is off. Devices of different profiles cannot, also with the same TorBox key. Devices without a TV still go by the TorBox key. Both devices need this version, and have to connect to the updated TV once.
- **iPhone and iPad:** for a device of another profile, the TV is only “In use by” that profile, without a title or a remote.
- A TV remembers 20 devices instead of 10.

### Files

- New: `Core/Profiles.swift`, `Services/Home.swift`, `Devices/DeviceKeys.swift`, `Screens/ProfileChoice.swift`, `AppleTV/HomeOnTV.swift`, `AppleTV/ProfileScreens.swift`, `CoreTests/ProfileTests.swift`, `HomeTests`, `scripts/test-homes.sh`, `tv/service/src/home.ts`, `tv/app/src/profiles.ts`, `tv/test/profiles.test.mjs`
- Every store in `Services` belongs to a `Home` now: `AppModel.swift`, `TitleStore.swift`, `LocalStore.swift`, `TraktStore.swift`, `StremioStore.swift`, `SubtitleFinder.swift`
- `Messages.swift`, `PairedTV.swift`, `TVModel.swift`, `LGRemote.swift`, `Devices`, `AddTVView.swift`, `TVSettings.swift`, `PlayOnMenu.swift`
- `AppleTV/Hub.swift`, `AirTVForAppleTV.swift`, `StandIns.swift`, `Style.swift`, `TVPlayback.swift`
- `shared/protocol.ts`, `shared/internal.ts`, `tv/service/src/hub.ts`, `store.ts`, `main.ts`, `trakt.ts`, `tv/app/src/main.ts`, `library.ts`, `look.ts`, `luna.ts`

### Test steps

See `airtv-profiles-test.md`.

### What has not run on a device

All of it. The LG TV app has passed its tests on a computer. The Apple TV’s rules and storage have too, with stand-ins for its player, network and screen. The screens of the iPhone, iPad and Apple TV have not been tried.

## A local library (0.32, Apple TV 0.7, LG TV 0.13.0)

### What changed

- **All apps:** a local library, which has only the movies and shows that you add yourself. It is separate from TorBox: nothing is downloaded, and adding or removing a title changes nothing in TorBox. It is shown first, so the Library is empty after the update until something is added.
- **All apps:** **Add to Library** is in the menu of every movie and show, directly below Play, or at the top of a menu without Play. It is also a button on a title's page. It is **Remove from Library** once the title is in the library. Something The Movie Database does not know cannot be added.
- **iPhone and iPad:** Settings, Library chooses between the local library and the TorBox library. The empty page offers it too. Sorting, filters, Recently added and search use the chosen one. Folders always shows TorBox, and Continue Watching is the same in both.
- **Apple TV and LG TV:** a button on the first page makes the same choice, because they have no Settings. Each device and TV chooses for itself.
- **All apps:** a main TV and the devices linked to it share one local library. A new message, `local`, carries it. For each title, whatever was done last counts, also when a device was away. Another TV than the main TV is left out, as with positions.
- A title in the local library that is also in TorBox has its files, so it plays and shows what was watched. Another one plays through the Stremio addons, as in Explore.
- **LG TV:** the page of a title that is not in TorBox starts on Add to Library or Play instead of Back.

### Files

- New: `Core/LocalLibrary.swift`, `Services/LocalStore.swift`, `CoreTests/LocalLibraryTests.swift`, `shared/local.ts`, `tv/service/src/local.ts`, `tv/app/src/local.ts`
- `Catalogue.swift`, `TitleStore.swift`, `AppModel.swift`, `TVModel.swift`, `Cards.swift`, `WatchedMenu.swift`, `TitleView.swift`, `LibraryView.swift`, `PageSearch.swift`, `ExploreView.swift`, `SettingsView.swift`
- `AppleTV/Hub.swift`, `LibraryScreens.swift`, `Cards.swift`, `TitleScreen.swift`
- `shared/protocol.ts`, `shared/internal.ts`, `tv/service/src/hub.ts`, `main.ts`, `moviedb.ts`, `tv/app/src/library.ts`, `main.ts`

### Test steps

See `airtv-local-library-test.md`.

### What has not run on a device

All of it. The rules and the LG TV app have passed their tests on a computer. The screens of the iPhone, iPad and Apple TV have not been tried.

## YouTube and Twitch in the bottom bar (0.31, Apple TV 0.6, LG TV 0.12.0)

### What changed

- **iPhone and iPad:** the Online place is split into **YouTube** and **Twitch**, each with its own place in the bottom bar. While either is on, Continue Watching is the first choice under More.
- **iPhone and iPad:** Settings has a page **YouTube and Twitch**, with a switch for each. Both start switched off, also after an update from 0.30 or older. With both off, Watching is back in the bottom bar and is no longer under More.
- Switching a service off closes its page and hides what belongs to it. For YouTube, that is also the bar for what it plays on the TV, and the link in Settings, TV. The sign-in to the site and the link with the TV are kept.
- **iPhone and iPad:** the Twitch test in Settings is gone, because the Twitch place does the same.
- **Apple TV and LG TV:** the **YouTube** button on the first page only shows while YouTube is on in the settings of an iPhone or iPad. If they differ, the one that was changed last counts. A new message, `online.set`, tells the TV. Twitch has nothing of its own on the TVs, and streams play there as before.

### Files

- New: `Core/Places.swift`, `CoreTests/PlacesTests.swift`
- `BottomBar.swift`, `RootView.swift`, `OnlineView.swift`, `SiteBrowser.swift`, `SettingsView.swift`, `TVSettings.swift`, `LibraryView.swift`, `LivePlayerView.swift`, `AppModel.swift`, `YouTubeOnTV.swift`, `TVModel.swift`, `Messages.swift`, `AirTVApp.swift`
- `AppleTV/Hub.swift`, `LibraryScreens.swift`
- `shared/protocol.ts`, `shared/internal.ts`, `tv/service/src/hub.ts`, `main.ts`, `tv/app/src/library.ts`, `main.ts`

### Test steps

See `airtv-build-0.31-test.md`.

### What has not run on a device

All of it. The rules for the places and the LG TV's button have passed their tests on a computer.

## Fixes for YouTube after the first test (0.31)

### What changed

- **iPhone and iPad:** a video that is handed to the TV stops on the device. AirTV now stops YouTube's page also when the TV gives another answer than expected, looks whether it stays stopped, and says so in the problem report if it does not. If the TV's YouTube app opens but does not answer, the page stops too, and AirTV offers to link again.
- **iPhone and iPad:** YouTube's page has a TV button at the top, beside Back. One tap starts the video on the connected TV, stops it on the device and opens the remote. Holding it shows the other TVs. It takes the place of Play on TV under the page.
- **iPhone and iPad:** YouTube's full screen button opens Apple's video player. The quality is chosen on the page, outside full screen.
- **iPhone and iPad:** YouTube only offered 360p, because the web view does not say which version of Safari it is. On YouTube's own pages it now does. Google's sign-in still sees that it is inside an app.
- **iPhone and iPad:** YouTube's site is dark when the device is, and changes with it. This replaces the theme that was chosen on the site.
- **Apple TV and LG TV:** no change. YouTube plays in its own app there.

### Files

- `YouTubeOnTV.swift`, `YouTubePage.swift`, `YouTubeControls.swift`, `OnlineView.swift`, `SiteBrowser.swift`, `Core/YouTube.swift`, `CoreTests/YouTubeTests.swift`

### Test steps

See `airtv-youtube-test.md`, version 2.4.

### What has not run on a device

All of it. The rules for the browser's name and the theme have passed their tests on a computer. None of it has met the real YouTube.

## The iPhone, iPad and TV control each other (0.30, Apple TV 0.5)

### What changed

- **iPhone and iPad:** while AirTV plays on one, the other shows it in a bar above the bottom bar, like the TV. The bar opens the same remote as for the TV. Both need the same TorBox key and Wi-Fi, and AirTV open.
- **iPhone and iPad:** the volume buttons, Control Centre and the lock screen work whatever plays elsewhere, on the TV or on the other device.
- **iPhone and iPad:** the remote has a wide button that says where the video plays. It moves the video between the TV, the iPad and the iPhone. It replaces the Play here icon, so the row below it has Audio, Subtitles and Stop.
- **iPhone and iPad:** the TV button in the player also lists the other devices, for videos and for Twitch channels.
- **iPhone and iPad:** Settings has a page **Other devices**, with a switch for all of this. It takes the place of the test page.
- **Apple TV:** nothing looks different. What a remote sees of a video, and what it can do, is now the same code as on the iPhone and iPad.
- **LG TV:** no change, still 0.11.0. The remote and moving a video use the messages it already has.

### Files

- New: `Devices/OtherDevice.swift`, `OtherDevices.swift`, `PlaybackSource.swift`, `Player/SessionControl.swift`, `Screens/MoveMenu.swift`. Removed: `Devices/DeviceRemote.swift`, `DeviceTestPage.swift`
- `Devices/SharedPlayer.swift`, `DeviceMessages.swift`, `TVModel.swift`, `TVControls.swift`, `RemoteView.swift`, `RootView.swift`, `PlayOnMenu.swift`, `PlayerView.swift`, `LivePlayerView.swift`, `SettingsView.swift`, `PlayerSession.swift`, `AppModel.swift`, `StremioStore.swift`, `TraktStore.swift`, `AirTVApp.swift`
- `AppleTV/TVPlayback.swift`

### Test steps

See `airtv-build-0.31-devices-test.md`. Version 0.30 was never built, so all of this first comes with 0.31.

### What has not run on a device

All of it in this form. Seeing and controlling the other device, and its volume, worked in the test page of 0.26.

## The iPad's titles and buttons lower again (0.30)

### What changed

- **iPad:** titles and the buttons at the top are drawn 4 points lower, half way between the status bar and the end of the frosting, as in 0.25. This time only the drawing moves. The bar keeps its place and size, so the screen is not laid out again.
- **iPad:** Continue Watching in the Library is 4 points higher, so that the frosting still ends half way between it and the title.
- The iPhone, Apple TV and LG TV apps do not change.

### Files

- `ios/AirTV/Screens/PageSearch.swift` (`LowerBarContent`), `LibraryView.swift`

### Test steps

1. On the iPad, open several pages of Settings, and tap a text field on one, such as Addon address under Stremio. The keyboard opens and nothing freezes.
2. Open every place, in both orientations. Titles, search and sorting are half way between the status bar and the end of the frosting.
3. Tap search, sorting and a Back button near their upper and lower edges. They all respond.

### What has not run on a device

All of it.

## YouTube on the TV (0.29, Apple TV 0.4, LG TV 0.11.0)

### What changed

- **iPhone and iPad:** a video chosen on YouTube's page in **Online** plays on that page. **Play on TV** under the page hands it to YouTube's own app on the TV, at the same place. The page plays on until the TV has it.
- While the TV plays something, in AirTV or in YouTube, a new choice goes there and replaces it: a YouTube video, a Twitch channel or a video from the library. Shorts, and the video that follows one already playing on the page, stay on the device.
- A bar above the bottom bar shows what YouTube plays on the TV, with a remote: pause, skips, position, volume, Stop and Play here.
- This needs a link with YouTube on the TV once, with a TV code. It is in Settings, TV, and is offered after the first handover. A link from the YouTube test still counts. Without it, a video can be opened on the TV and nothing more.
- The YouTube test in Settings is gone, because Online does all of it.
- **Apple TV and LG TV:** a **YouTube** button on the first page opens YouTube's own app.
- The lock screen and the volume buttons do not work YouTube on the TV.

### Files

- New: `TV/YouTubeOnTV.swift`, `TV/YouTubePage.swift`, `Screens/YouTubeControls.swift`. Removed: `Screens/YouTubeTest.swift`
- `YouTubeRemote.swift`, `TVModel.swift`, `LGRemote.swift`, `RootView.swift`, `OnlineView.swift`, `SiteBrowser.swift`, `TVSettings.swift`, `SettingsView.swift`, `PlayOnMenu.swift`, `AirTVApp.swift`
- `AppleTV/LibraryScreens.swift`, `tv/app/src/library.ts`, `tv/test/tv.test.mjs`

### Test steps

See `airtv-youtube-test.md`, version 2.0.

### What has not run on a device

All of it. In the YouTube test, opening YouTube, pairing, pausing and skipping worked on the LG TV. Opening it on the Apple TV is not confirmed.

## Online, with the sites' own pages (0.28, Apple TV 0.3)

### What changed

- **iPhone and iPad:** More has a new place, **Online**, with the sites of YouTube and Twitch themselves, for browsing and signing in.
- A Twitch channel that is tapped there plays in AirTV. While a TV is playing in AirTV, the channel goes there and replaces what it plays. If the TV does not take it, it plays on the iPhone or iPad.
- YouTube plays on its own page for now. Handing over to the TV comes in a later build.
- The Twitch test no longer has a button for Twitch's own app.
- **Apple TV and LG TV:** they get streams from the iPhone and iPad as before. They have no Online place, because browsing is for the iPhone and iPad, and an Apple TV cannot show websites.
- 0.27 was never built, so this is the first build with its fix for Twitch streams.

### Files

- New: `Screens/OnlineView.swift`, `Screens/SiteBrowser.swift`
- `RootView.swift`, `BottomBar.swift`, `LivePlayerView.swift`, `LiveSession.swift`, `TVModel.swift`, `LGRemote.swift`, `Core/Twitch.swift`, `CoreTests/TwitchTests.swift`

### Test steps

See `airtv-twitch-test.md`, version 2.0.

### What has not run on a device

All of it. Whether Twitch lets you sign in inside AirTV is not known.

## Twitch streams that did not start (0.27, Apple TV 0.3)

### What changed

- **iPhone, iPad and Apple TV:** a live stream no longer uses the setting that reconnects a broken video. With it, the player took the end of every small part of a stream for a break and waited seconds each time. This was reproduced with a stand-in stream, not with Twitch.
- The problem report says how long Twitch took to give an address, and which steps the player reached.
- The iPad and iPhone app also finds a Twitch app on the LG TV whose name has more words than Twitch.
- The LG TV app does not change, because it plays streams with LG's own player.
- Includes the fix for the iPad from 0.26.

### Files

- `MPVCore.swift`, `LiveSession.swift`, `LGRemote.swift`, `ios/project.yml`

### Test steps

1. **iPad:** open every page of Settings and go back. AirTV does not freeze.
2. **iPhone and iPad:** play a live channel in Settings, Twitch test.
3. **Apple TV:** hand the channel over.

### What has not run on a device

All of it.

## Freeze when a Settings page opens on the iPad (0.26)

### What changed

- On the iPad, 0.25 froze when a page of Settings opened, and iOS closed AirTV. The report shows a layout that never finished. The suspected cause is the space of 4 points that 0.23 put around every page to lower the top bar. That space is gone, so the iPad's titles and top buttons are 4 points higher again. The cause is not proven.
- The iPad's title no longer measures its own place, which could also go on without end. It keeps a fixed place instead.
- The Twitch test and YouTube test have a **Paste** button, which needs no keyboard.
- Only the iPad and iPhone app changes. The Apple TV and LG TV apps have neither the space nor these pages.

### Files

- `Wallpaper.swift`, `RootView.swift`, `LibraryView.swift`, `PageSearch.swift`, `LivePlayerView.swift`, `YouTubeTest.swift`, `ios/project.yml`

### Test steps

1. On the iPad, open every page of Settings and go back. AirTV does not freeze.
2. Type in Settings, Twitch test, and in Settings, Stremio.
3. Copy a channel's name and tap Paste.

### What has not run on a device

The Paste buttons. Luke confirmed on 28 December 2026 that 0.26 no longer freezes on the iPad. Which of the two changes caused it is not known.

## Twitch test (0.25, Apple TV 0.2, LG TV 0.10.0)

### What changed

- **iPhone and iPad:** Settings has a page **Twitch test**. Type a channel's name and it plays in AirTV's own player, with pause, back to live, quality, picture in picture and Play on TV. A button opens Twitch's own app on the TV, to see whether it opens at the channel.
- **Apple TV and LG TV:** both play a channel that is handed over. The panel has only Pause and Back to live.
- On all three, a live channel has no position or skips. It is not remembered, and nothing about it goes to Trakt. The remote on the iPhone and iPad shows Back to live instead of the skip buttons.
- Each device asks Twitch for the stream itself, without a sign-in and in the way that Twitch's website does. Adverts stay in the stream. Twitch does not document this, so it can stop working at any time.
- After a pause of more than 20 seconds, the stream starts again at the live moment.
- Includes the YouTube test and the iPhone and iPad test from 0.24.

### Files

- New for iPhone, iPad and Apple TV: `Core/Twitch.swift`, `Services/TwitchStreams.swift`, `Player/LiveSession.swift`, `Screens/LivePlayerView.swift`, `ios/AppleTV/LiveScreen.swift`, `CoreTests/TwitchTests.swift`
- New for the LG TV: `shared/twitch.ts`, `tv/service/src/twitch.ts`
- `TVModel.swift`, `LGRemote.swift`, `MPVCore.swift`, `NowPlaying.swift`, `PlayOnMenu.swift`, `PlayerView.swift`, `RemoteView.swift`, `RootView.swift`, `SettingsView.swift`, `TVPlayback.swift`, `PlayerScreen.swift`, `AirTVForAppleTV.swift`, `ios/project.yml`
- `shared/protocol.ts`, `tv/service/src/hub.ts`, `main.ts`, `tv/app/src/player.ts`, `main.ts`, `ui.ts`, `appinfo.json`

### Test steps

1. **iPhone and iPad:** open Settings, Twitch test, type a channel that is live and press Play.
2. **LG TV:** tap the TV icon over the stream, and choose the TV.
3. **Apple TV:** do the same with the Apple TV.
4. On the remote, try Pause, Back to live, Play here and Stop.

### What has not run on a device

All of it. Nor has it been tried against Twitch itself, only against a stand-in.

## YouTube test (0.24)

### What changed

- **Settings, YouTube test**, only in the iPad and iPhone app. It tries what a YouTube page would need: opening a video or live in YouTube's own app on the LG TV and the Apple TV, pause, skip and place through YouTube's remote connection, and YouTube's embedded player with a sign-in.
- The Apple TV and LG TV apps do not change, because this only finds out what is possible. The page itself will be for all three.
- YouTube does not document its remote connection, so it can stop working at any time.

### Files

- New: `Core/YouTube.swift`, `TV/YouTubeRemote.swift`, `Screens/YouTubeTest.swift`, `CoreTests/YouTubeTests.swift`
- `LGRemote.swift`, `AppleRemote.swift`, `TVModel.swift`, `SettingsView.swift`

### What has not run on a device

All of it.

## Test: control between iPhone and iPad (0.24)

### What changed

- Settings has a page **iPhone and iPad test**. It finds the video that is open in AirTV on your other iPhone or iPad, and can play, pause, skip, move along the video and set the volume there. The lock screen controls work too.
- It also shows the test results: how long connecting took, how long the connection has lasted, and how often it ended.
- The devices recognise each other by the TorBox key. The key itself is not sent.
- This is a test page, not the final remote. The Apple TV and LG TV apps are left out, because an iPhone and an iPad can already both control a TV that they are paired with.

### Files

- New: `ios/AirTV/Devices`
- `ios/AppleTV/HubIdentity.swift`, `HubListener.swift`, which the iPad and iPhone app now uses too, `ios/project.yml`, `ios/AirTV/AirTVApp.swift`, `Screens/SettingsView.swift`, `Services/TraktStore.swift`, `TV/TVControls.swift`

### Test steps

1. Open a video on the iPad, and this page on the iPhone. The video appears within about 2 seconds.
2. Press play and pause, skip, and set the volume.
3. Put the video in the small window on the iPad and lock the iPhone for 30 minutes. The connection has not ended.
4. Do the same the other way round.

### What has not run on a device

All of it.

## Notes on 0.22 (0.23)

### What changed

- On the iPad, the title of each of the six places starts in line with the content below it.
- On the iPad, titles and the buttons at the top are 4 points lower, half way between the status bar and the end of the frosting. The frosting itself ends where it did.
- Continue Watching in the Library moves up 4 points on the iPad, so that the frosting still ends half way between it and the title.
- These three are only for the iPad. The iPhone already had the first two, and the Apple TV and LG TV apps have no status bar and their own margins.
- On the iPhone, iPad and Apple TV, the tick on a watched title has a frosted border instead of a white one. The picture behind it shows through. The LG TV app keeps its black border, because the change was asked for on the other three.

### Files

- `ios/AirTV/Screens/PageSearch.swift`, `Wallpaper.swift`, `RootView.swift`, `LibraryView.swift`, `SettingsView.swift`, `Style.swift`, `ios/AppleTV/Style.swift`

### Test steps

1. On the iPad, open all six places in both orientations. The first letter of each title is in line with the left of the content below.
2. Titles, search and sorting are half way between the status bar and the end of the frosting. Look at an opened page with a Back button too.
3. On the iPhone, no title or button has moved.
4. Look at watched titles with light and dark pictures, in light and dark mode, and on the Apple TV. The border of the tick is frosted, with the colours of the picture in it. Scroll through many of them.

### What has not run on a device

All of it.

## Apple TV app and a main TV (0.22, Apple TV 0.1)

### What changed

- **Apple TV app**, for an Apple TV 4K with tvOS 26 or later. It has the features of the LG TV app: library, Continue Watching, filters, Explore with Providers, search, Stremio addons, Trakt, skip buttons, next episode, subtitles from the web, and handoff in step with the iPad or iPhone. It takes the accent and wallpaper chosen there.
- It plays with the same player as the iPad, so DTS, TrueHD and picture subtitles work too.
- **Several TVs.** An iPad or iPhone can be paired with an LG TV and an Apple TV at the same time.
- **Main TV** in Settings, TV. Each iPad and iPhone has its own. It connects to that one by itself. Another TV that was chosen by hand is used until AirTV has been away from the screen for an hour, or for four hours when a video was playing there.
- **Watch history and Continue Watching** are kept in step with the main TV only. The exception is a video that was sent from this device to another TV: its place comes back here.
- **TV button** at the top right of the Library and Explore, for changing the connected TV. It shows once two TVs are paired. The same menu is on the TV's name in the remote, and the player's Play on list has every TV.
- **Switch on and open** for an Apple TV, in Settings, TV. It uses Apple's own remote control protocol, which Apple does not publish.

### Files

- New: `ios/AppleTV`, `Core/AppleRemoteCoding.swift`, `Core/MatchesForTV.swift`, `Core/SelfSigned.swift`, `Core/TVChoice.swift`, `TV/AppleRemote.swift`, `TV/ApplePairing.swift`, `Screens/TVMenu.swift`
- `TVModel.swift`, `PairedTV.swift`, `TVFinder.swift`, `TVSettings.swift`, `PlayOnMenu.swift`, `RemoteView.swift`, `PlayerSession.swift`
- `shared/protocol.ts` names the new optional fields. The LG TV app has not changed.

### What has not run on a device

All of it. The connection between the two apps was tested on a Mac, and the remote control protocol against a simulated Apple TV.

## Notes on 0.21 (0.22)

### What changed

- The frosting behind the title goes 8 points further down, on every page and sheet of the iPad and iPhone.
- In the Library, Continue Watching is closer to the title, and the frosting ends half way between the two. Continue Watching and Recently added start at the same height as the Library, as before.
- The Apple TV app has the same, at the size of a television: a clearer strip of frosting behind the title and its buttons, which ends half way between the title and Continue Watching. There the title moves away when the page is scrolled.
- The LG TV app has not changed.

### Files

- `ios/AirTV/Screens/Wallpaper.swift`, `LibraryView.swift`, `ios/AppleTV/Style.swift` (`TitledPage`)

### Test steps

1. With a wallpaper on, open all six places, a folder and a page of Settings, on the iPhone and iPad. The frosting ends a little lower below each title.
2. In the Library, the frosting ends half way between the title and Continue Watching.
3. On the iPhone, open search in the Library. The frosting ends just below the search field.

### What has not run on a device

All of it. The distances are worked out from pictures of earlier builds.

## Providers in Explore (0.21, TV 0.9.0)

### What changed

- **Providers** is a third button in Explore, next to Movies and TV shows, on the iPad, iPhone and TV. It opens a page for one provider, with its TV shows and movies. Genre, Year, Theme, Rating and Language work on top. Clear keeps the provider.
- **TV shows** go by who first showed them.
- **Movies** go by where they stream in South Africa: Netflix, Prime Video, Apple TV, Disney+ and Crunchyroll. The Movie Database keeps no network for movies.
- **BBC, HBO and Channel 4** are not in the South African list, so their movies are those made by BBC Film, HBO and Film4.
- **Showmax, M-Net, ITV, Paramount+, Hulu and Peacock** have only TV shows.
- JustWatch is named wherever its data is used, as The Movie Database requires.

### Files

- `shared/providers.ts` and `ios/AirTV/Core/Provider.swift` hold the same list. Change both.
- `Explore.swift`, `ExploreView.swift`, `Filters.swift`, `SettingsView.swift`, `moviedb.ts`, `library.ts`

### Test steps

1. In Explore, open Providers and choose BBC, then Showmax. Both show TV shows that belong to them. Do the same on the TV.
2. Choose Netflix, switch to Movies, and add a genre. Clear removes the genre and keeps Netflix.
3. Go through the other providers. Report any that is empty or shows the wrong titles.

### What has not run on a device

All of it. The numbers of the providers were not tried against The Movie Database itself, so how long each list is, is not known.

## Notes on 0.19 (0.20)

### What changed

- Page titles are shown in full again, and are two points larger.
- The top bar is clearer: 70% of the strength of a card.
- The tick on a watched title has a white border on the iPad and iPhone, in light and dark mode.

### Files

- `ios/AirTV/Screens/PageSearch.swift`, `Wallpaper.swift`, `Style.swift`, `ios/AirTV/Services/Appearance.swift`, `ios/AirTV/Core/AccentMatch.swift`

### Test steps

1. Open all six places on the iPhone and iPad. Each title is shown in full, also Continue Watching on the iPhone.
2. Scroll in the Library, and look at the top bar over a light and a dark part of the wallpaper.
3. Look at a watched title in light and dark mode.

### What has not run on a device

All of it. The test on Linux checks that a title stays readable on the clearer bar.

## Notes on the first two Liquid Glass builds (0.19)

### What changed

- **White or black bar at the bottom.** The wallpaper was measured without the parts under the status bar and the Home indicator, so it was too short. It now fills the window, and a stretched copy lies under it for the moments in which a size changes.
- **Frosting.** The top bar has the frosting that the filters had, on every page and sheet. The filters have the one with a little accent that the top bar had, and so do All, Movies and TV shows, in the Library and in Explore. A filter that is on has the accent colour.
- **Titles** keep their size and place while a page scrolls.
- **No glow** behind the text under pictures.
- **TorBox and stream lists** open at full height.
- **Search on the iPhone.** The keyboard stays open when the first letter is typed or deleted.
- **Keyboard.** The wallpaper stays where it is when the keyboard opens, on the iPhone and iPad.
- **Shortcuts.** AirTV asks iOS to read its actions again each time it is opened. An iPhone did not list them, while an iPad with the same build did. It is not certain that this helps, because the cause seems to be in iOS 27.

### Files

- `ios/AirTV/Screens/Wallpaper.swift`, `RootView.swift`: the size of the window, the top bar and the cards.
- `ios/AirTV/Screens/PageSearch.swift`: the title. `Filters.swift`, `LibraryView.swift`: the filters and All, Movies and TV shows.
- `ios/AirTV/Screens/Style.swift`: the height of the lists. `ios/AirTV/Core/AccentMatch.swift`: the shade is gone.

### Test steps

1. With a wallpaper, open every place, a folder and Settings in light and dark mode, on the iPad in both directions. No bar shows at the bottom.
2. Scroll in each place. The title does not move or shrink, and is level with the buttons.
3. Open TorBox and Stremio Addons from a poster and from a title’s page.
4. On the iPhone, search in the Library, in Explore and in a folder. Type a word, delete it letter by letter, and type again without touching the field. The keyboard stays open and the wallpaper does not move. Open the keyboard on the iPad too.
5. Read the names under posters over a busy part of the wallpaper.

### What has not run on a device

All of it.

## Four items in the bottom bar (0.18)

### What changed

- The bottom bar on the iPhone and iPad has Library, Explore, Watching and **More**. More opens Recently added, Folders and Settings above the bar.
- One drag does it all: take the disc onto More, move up without lifting the finger, and let go on a choice. Settings is nearest to the bar.

### Files

- `ios/AirTV/Screens/BottomBar.swift`, `ios/AirTV/Screens/RootView.swift`: the bar, More and its choices.
- `ios/AirTV/Core/MoreMenu.swift`, `ios/CoreTests/MoreMenuTests.swift`: which choice a finger is on.

### Test steps

1. Drag from Library onto More and up to Settings in one movement. Do the same for Folders and Recently added.
2. Tap More, and tap beside the choices. They close, and nothing behind them opens.
3. Open Folders from More. The disc stays on More, and Folders has the accent colour when More is opened again.

### What has not run on a device

All of it. The rules for the choices pass their tests on Linux.

## The Liquid Glass design (0.17, TV 0.8.0)

### What changed

- **Background.** Settings, Appearance, Background offers Plain or Wallpaper, from a photo or from the new Shortcuts action **Set AirTV Background**. The five library places have a light frosting, Settings more, and opened pages and sheets the most. Light, Standard and Strong change all three. The wallpaper stays on the device, apart from a small blurred copy for your own TV.
- **Accent and app icon.** Eight colours, or Match background. The icon follows.
- **Bottom bar.** It has a sliding disc that can be dragged, and grows a little under a finger.
- **Top bar.** The title stays on the same line as the buttons at the top right. Over the wallpaper the bar has the frosting that Habiti uses for a completed day.
- **Lists and filters** are frosted cards and capsules. Glass is only for controls.
- **Streams and TorBox** open as half sheets with one design.
- **Titles and the remote** continue the title’s picture as a frosted background. A setting makes them black again.
- **Settings** is a short list that opens pages.
- **The TV** takes over the accent and a still of the wallpaper from the device whose look was changed last. A title’s page lies over a frosted copy of its picture.

### Test steps

1. Install the iPad and iPhone app and the TV app.
2. Choose a wallpaper in Settings, Appearance, Background. Open every place, a folder, a movie and a show, in light and in dark mode, and swipe back from each.
3. Add **Set AirTV Background** to your daily automation, after Get Wallpaper, and run it.
4. Pick another accent, and look at the bottom bar, the icon and the TV.
5. Touch and hold a poster and open **TorBox** and **Stremio Addons**, from the Library and from a title’s page.
6. Use the player and the remote with a video on the TV.

### What has not run on a device

Nothing in this change has run on an iPad, iPhone or TV. The rules tests pass on Linux, and the TV app passes its tests in a browser.

## One card for titles linked by hand

### What changed

- Files that you linked to a movie or show with **Change this title** or **Find this title** now share one card with the files that AirTV matched to it by itself. A different year in a file’s name kept them apart before.
- Files linked to a show go under their own season and episode, also when their names have no usual number. AirTV looks for words such as “Season 2 Episode 3”, the date it was first shown, and the episode’s name in The Movie Database. What fits nothing comes after the last episode of the season.
- The TV shows the same cards, because it gets them from the iPad or iPhone. The TV app itself has not changed.

### Test steps

1. Install the iPad and iPhone app. Titles that you linked before combine by themselves.
2. Find a show with files matched by AirTV and a file it did not match. Touch and hold the unmatched one, choose the show, and check that only one card is left, with the file under the right season and episode.
3. Do the same with a movie. **TorBox** in its menu lists both files.
4. Open the TV app once the iPad or iPhone has connected to it, and check the same two titles.

### What has not run on a device

Nothing in this change has run on an iPad, iPhone or TV. The rules tests pass.

## Light and dark menus, and the TorBox list

### What changed

- In light mode, the page of a movie or show is dark. Now everything opened from it is dark too: the touch-and-hold menus, the season and length menus, the stream list, the TorBox list, Change this title and all questions. The bottom bar and the TV bar are dark while such a page is open.
- Opened from anywhere else, such as Continue Watching, all of these follow the device’s setting. The stream list and its wait screen used to be dark everywhere.
- What opens from the player and the full-screen remote is dark, as those screens are.
- **TorBox** in every touch-and-hold menu opens its files over the page, in the look of the stream list, instead of on a page of its own. Touch and hold a file there to play it from the beginning or mark it.
- The TV app has not changed. It is always dark, and its TorBox list already looks like its stream list.

### Files

`RootView.swift`, `StremioView.swift`, `WatchedMenu.swift`, `TitleView.swift`, `PlayerView.swift`, `RemoteView.swift` and `Style.swift` in `ios/AirTV/Screens`, both documents in `docs`, `CHANGELOG.md`.

### Test steps

1. Set the device to light mode. Touch and hold a video in Continue Watching: the menu, **TorBox** and **Stremio Addons** are all light.
2. Open a movie or show from the Library and from Explore. The bottom bar turns dark, and so does the TV bar while the TV is playing. Touch and hold Play and an episode: the menu and both lists are dark.
3. Go back, also by swiping from the edge. Everything is light again.
4. Choose a file in the TorBox list. The list closes and the file plays from where that title was left.
5. Set the device to dark mode. Everything is dark everywhere.

### What has not run on a device

None of this has run on a device.

## Episodes that are not out yet (version 12.11)

### What changed

- When you have watched everything of a show that is out, Continue Watching has its next episode with **Releasing on 2027/01/05 at 21:00**, on the iPad, iPhone and TV. The time is in the device’s time zone.
- The moment comes from Trakt. When it has none, the day comes from The Movie Database. Without either, the card says **Release date not known**.
- Choosing such a card opens the show.

### Test steps

1. Install both apps, because the TV app has changed too.
2. Mark the latest episode of a running show as watched and pull down in the library. Its next episode appears with its date.
3. Compare the date and time with Trakt’s site, and check that the TV has the same card.

### What has not run on a device

You tested this version. The build that joins it with the other changes of that day has not run on a device.

## Titles in line with search

### What changed

- On the iPad and iPhone, the title of each page is on the same line as the buttons at the top right.
- The iPhone has a search button at the top right of every page except Settings, beside the sort button where there is one. The field above the bottom bar is gone.
- On a folder, a show or a list, search covers the whole library, or The Movie Database when the page was opened from Explore.

### Test steps

1. Open each of the six places on the iPad and iPhone. The title is level with the buttons at the top right.
2. On the iPhone, open a folder and a show, choose Search and type. Results cover the page; the cross brings the page back.
3. Open a result, then go back. The search is still there and the keyboard stays closed.

### What has not run on a device

None of this has run on a device.

## Shows that Up Next lacks (version 12.10)

### What changed

- An episode left partway no longer holds its show’s card after you watch an earlier one. With S3 E12 left partway and S3 E8 watched last, the card shows S3 E9. S3 E12 keeps its place.
- A finished show that you start again gets a card, for up to 90 days after its last play. Dropping it on Trakt removes it.
- Settings, Trakt, **Up Next** marks these shows with **added by AirTV**.
- Removing a next episode that is not in TorBox also forgets where the show’s other episodes were left, so that none takes its place. This is the only change in the TV app.

### Test steps

1. Leave a later episode of a show partway, then mark an earlier one as watched on Trakt. After **Sync now**, the card shows the one after it.
2. Mark an early episode of a show you have finished as watched. Its next episode appears in Continue Watching.
3. Check that the TV shows the same cards.

### What has not run on a device

You tested this version. The build that joins it with the other changes of that day has not run on a device.

## Questions that open in the wrong place on the iPad

### What changed

- **Clear saved data** in Settings opens its question beside its own row. It was attached to the whole page, so the iPad opened it elsewhere. The same is done for removing the TorBox key, forgetting the TV and removing a Stremio addon.

### Files

`ios/AirTV/Screens/SettingsView.swift`, `ios/AirTV/Screens/TVSettings.swift`, `ios/AirTV/Screens/StremioSettingsView.swift`, `CHANGELOG.md`.

### Test steps

1. On the iPad, choose Clear saved data, Remove under TorBox, Forget this TV, and Remove on a Stremio addon. Each question opens beside what was tapped. Tap outside it to cancel.
2. With two addons, choose Remove on the second one: the question is beside that one.

### What has not run on a device

None of this has run on a device.

## Sharing a problem report

### What changed

- **Share a problem report** in Settings opens iOS’s share options itself, from the row that was tapped, and shares the report as a text file. It used SwiftUI’s own share button, which stopped showing the options after Settings moved from a sheet to the bottom bar.

### Files

`ios/AirTV/Screens/ReportShare.swift` (new), `ios/AirTV/Screens/SettingsView.swift`, `CHANGELOG.md`.

### Test steps

1. In Settings, choose Share a problem report on the iPad and iPhone. The usual share options open, and nothing appears over the Settings title. Save the report to Files and open it.
2. On the iPad, do the same in portrait and landscape, and after closing the options once.

### What has not run on a device

A screenshot from the iPad (build 47) shows the share options squeezed into the gap above the page, pointing at the whole page instead of the row. The new button has not run on a device.

## Crash when switching from a show to Explore

### What changed

- Each place in the bottom bar now has its own stack of pages. Before, all places shared one, so choosing Explore from a show’s page replaced the first page and closed the show in the same moment.
- The rows on the Explore page are no longer a lazy list that holds other lazy lists. The Library page had the same change in 0.11, after a freeze when going back from a show. All rows are now fetched when Explore opens, instead of while scrolling.

### Files

`ios/AirTV/Screens/RootView.swift`, `ios/AirTV/Screens/ExploreView.swift`, `CHANGELOG.md`.

### Test steps

1. Open a show in the Library, then choose Explore in the bottom bar. Do this ten times, with different shows, on the iPad and iPhone.
2. Do the same from a movie, a folder and a show opened in Explore, and with each of the other places.
3. In Explore, open a show and go back. Scroll to the last row: every row loads.

### What has not run on a device

The cause is inferred from the code. The crash was not reproduced, and there was no crash report to confirm it.

## More skip times (version 12.9)

### What changed

- The skip buttons also use the names of the video’s own chapters, SkipDB and IntroDB. TheIntroDB stays, and each part comes from the best source that has it.
- The search still starts only once the video plays. A source that is slow or down does not hold back the others for more than 6 seconds.
- The problem report says where each part came from.

This branch starts from `subtitles`, because the TV reads chapters with the MKV reader made there.

### Files

- New: `tv/test/skips.test.mjs`.
- Changed: `ios/AirTV/Core/SkipPart.swift`, `ios/AirTV/Services/SkipTimes.swift`, `ios/AirTV/Player/MPVCore.swift`, `ios/AirTV/Player/PlayerSession.swift`, `ios/AirTV/Screens/SettingsView.swift`, `ios/CoreTests/SkipTests.swift`, `tv/service/src/skips.ts`, `tv/service/src/mkv.ts`, `tv/service/src/main.ts`, `tv/app/src/main.ts`, the TV test helpers and tests, and the spec and design document.

### Test steps

A78 to A80 in the functional spec.

### What has not run on a device

Nothing in this version has run on an iPad, iPhone or TV yet. The TV checks ran against a simulated TV.

## English subtitles found online (version 12.8)

### What changed

- **Find English subtitles** in the subtitles menu of the player, the remote and the TV finds free subtitles for a movie or episode by its IMDb ID, through Stremio’s OpenSubtitles service. No key or account is needed.
- With English as the subtitle language, the iPad and iPhone look for them by themselves when the video has none.
- They are lined up with the video by themselves when its index says when its own subtitles appear, which most MKV files do. Subtitles for another cut or title are left out. **Earlier** and **Later** move them by hand.
- Subtitles that the TV can show always come first. The chosen one and its timing move along to the TV and back.

### Files

- New: `ios/AirTV/Core/SubtitleIndex.swift`, `ios/AirTV/Core/WebSubtitles.swift`, `ios/AirTV/Services/SubtitleFinder.swift`, `ios/CoreTests/SubtitleTests.swift`, `shared/subtitles.ts`, `tv/service/src/mkv.ts`, `tv/service/src/subtitles.ts`, `tv/test/subtitles.test.mjs`.
- Changed: the player, its menu, the remote, Settings and the handoff on the iPad and iPhone; the player, its menu and the service on the TV; `docs/AirTV functional spec.md`.

### Test steps

A73 to A77 in the functional spec.

### What has not run on a device

Nothing in this version has run on an iPad, iPhone or TV yet. The rules were tried on a computer with real subtitles from the service. The TV checks ran against a simulated TV.

## An earlier episode overrides Up Next (version 12.7)

### What changed

- When the last play of a show in Trakt’s history is an earlier episode than the one Up Next has, Continue Watching shows the episode after that play. With S1 E11 watched last, that is S1 E12, or S2 E1 after the end of the season, instead of S3 E4. Marks by hand count too.
- It uses Trakt’s history rather than each device’s own, so the iPad, iPhone and TV agree.
- Settings, Trakt, **Up Next** also says which episode Trakt has, when it is another one.

### Test steps

1. Pick a show that is well along in Up Next, and mark an early episode as watched. After a few seconds its card shows the episode after it.
2. Mark the last episode of a season: the card shows the first one of the next season.
3. Play or mark the furthest episode again: the card follows Trakt again.

The TV app is the same as in version 12.6. The TV gets the result from the iPad or iPhone.

### What has not run on a device

You tested this version. The build that joins it with the other changes of that day has not run on a device.

## Up Next in Continue Watching (version 12.6)

### What changed

- Trakt’s Up Next list now decides the next episode of each show in Continue Watching, on the iPad, iPhone and TV. A show you are rewatching gets its next episode too, if Trakt lists it, and watched episodes keep their mark.
- A next episode that is not in TorBox has a card as well. Choosing it goes the same way as the player’s Next episode button, which itself is unchanged.
- Remove from Continue Watching leaves a show out on every device until another episode of it is played. Nothing changes on Trakt.
- Settings, Trakt, **Up Next** lists what Trakt returned, to compare with Trakt’s own app.
- Places in videos you started work as before. Until Up Next has been read once, the rule of version 12.5 applies.

### Test steps

1. Open Settings, tap **Sync now**, then **Up Next**. Compare it with Continue Watching in Trakt’s app, and look for a show you are rewatching.
2. That show is in Continue Watching with **Next episode**. Its episodes keep their watched marks.
3. Choose a card that says **not in TorBox**, on the iPad and on the TV: it opens like the player’s Next episode button.
4. Remove a next episode on the TV. It goes from the iPad and iPhone too, and returns after you play another episode of the show.

Install both apps. With the older TV app, the TV keeps its own list.

### What has not run on a device

You tested this version. The build that joins it with the other changes of that day has not run on a device.

## Continue Watching after a Trakt play (version 12.5)

### What changed

- Continue Watching now shows a show’s next episode after any episode is played on Trakt, whichever device or app watched it, as Trakt’s own shelf does: the next episode the library has stands in Continue Watching with **Next episode** until it is played or another play moves the show on. Its place is not sent back to Trakt. This works on the iPad, iPhone and TV.

### Files

`ios/AirTV/Core/Positions.swift`, `ios/AirTV/Core/Trakt.swift`, `ios/AirTV/Screens/Cards.swift`, `ios/AirTV/Services/AppModel.swift`, `shared/internal.ts`, `shared/protocol.ts`, `tv/app/src/library.ts`, `tv/app/src/titles.ts`, `tv/service/src/positions.ts`, `tv/test/tv.test.mjs`, `ios/CoreTests/TraktTests.swift`, `docs/AirTV functional spec.md`, `docs/AirTV design document.md`, `CHANGELOG.md`.

### Test steps

1. Watch an episode of a show to its end on Trakt from another device, then check Continue Watching on the iPad and TV: the show’s next episode appears with **Next episode**. Play it: it leaves Continue Watching and the one after it takes its place, as on Trakt. Watch an episode partway on Trakt: it is in Continue Watching as before, with its place.

### What has not run on a device

iOS was not compiled or run here (no Xcode); it was reviewed by hand, and CI is the first Swift build. TV checks (`tsc`, `node scripts/build.mjs`, `node --test test/tv.test.mjs test/stremio.test.mjs`) ran locally and passed (37/37); the real TV has not run.

## Stremio testing round 3 (version 12.4)

### What changed

- Explore title cards on the iPad and iPhone are all the same size again: the name takes up to three lines and wraps, and the year, seasons and “In TorBox” stay directly below the name, with blank space below shorter names. Library cards are unchanged. No extra The Movie Database requests.
- A **Next episode** button shows for an episode throughout the video, hiding and returning with the player controls, whenever The Movie Database lists a later episode, even when no skip times were found. Pressing it uses the existing TorBox-first, then addon route with the chosen audio and subtitles; the credits rules are unchanged.

### Files

`ios/AirTV/Screens/ExploreView.swift`, `ios/AirTV/Screens/PlayerView.swift`, `ios/AirTV/Screens/RemoteView.swift`, `tv/app/src/main.ts`, `tv/test/tv.test.mjs`, `docs/AirTV functional spec.md`, `docs/AirTV design document.md`, `CHANGELOG.md`.

### Test steps

1. Open Explore on the iPad and iPhone; every card in a row and in a full list (View all / search) is the same size; a long name wraps to up to three lines and the card height does not grow; the detail line sits immediately below the name; short names leave blank space under the detail; no extra TMDB requests; Library cards keep their current look.
2. Play an episode that has no skip times but a later episode at The Movie Database: Next episode shows with the controls on the iPad, iPhone and TV and hides with them; pressing it plays the next episode. Play a last episode with no next one: no Next episode button.

### What has not run on a device

iOS was not compiled or run here (no Xcode); it was reviewed by hand, and CI is the first Swift build. TV checks (`tsc`, `node scripts/build.mjs`, `node --test test/tv.test.mjs test/stremio.test.mjs`) ran locally and passed (36/36); the real TV has not run.

## Stremio testing round 2 (version 12.3)

The changes you asked for after testing the Stremio build on the iPad, iPhone and TV.

### What changed

- **Bottom navigation.** A Liquid Glass bar along the bottom on both the iPad and the iPhone, with all six places: Library, Explore, Continue Watching, Recently added, Folders and Settings. The sidebar and the Settings sheet are gone. Settings opens as a place, each place keeps its own stack of pages, choosing a place clears that stack, and tapping the place already on screen returns to its first page. The TV bar stays above the bottom bar while the paired TV plays.
- **iPhone search.** On the iPhone the search field sits in a glass capsule just above the bottom bar, with a little padding, so it does not cover too much of the screen. The iPad keeps the system search field.
- **Pull to refresh.** Pulling down in the iPad or iPhone library now refreshes TorBox and Trakt before the pull finishes, so Continue Watching updates, and then checks the paired TV so the TV bar appears if it is playing.
- **Remote buttons.** The bottom row of the remote screen is always four icon-only glass buttons with spoken labels: Audio, Subtitles, Stop and Play here. The menus open even with no tracks; audio shows Track 1. A skip button on the remote follows the new next-episode rules.
- **Trailer.** The Trailer button is an icon only, with a spoken label, on both the iPhone and the iPad, so it is never clipped.
- **Long-press menus.** The menus of title cards, Explore cards, play buttons, episode cards and Continue Watching were rebuilt around **TorBox** and **Stremio Addons**, and “Browse TorBox files” and the file-version list were removed from them:
  - Library card: Play at the top, then TorBox, Stremio Addons (when add-ons are added), the watched marks, and **Change this title** only here and on the title page.
  - Explore card: the same list when the title is in TorBox, without Change this title; a title not in the library shows only Stremio Addons.
  - Play buttons (title page, episode cards, video rows, Continue Watching): TorBox first, then Stremio Addons, Play from the beginning, watched marks, Remove from Continue Watching when it is there, and Show original file name.
  - Continue Watching episode: Play from the beginning, Go to show, TorBox, Stremio Addons, marks, Remove from Continue Watching, Show original file name.
  - TorBox opens the file list at the show’s last-watched episode, or the next one when the last was marked watched. Stremio Addons opens the stream list for the same episode. The TV uses the same menus and defaults.
- **Add-on wait screen always dark.** The stream list and the “Adding to Torbox, please wait.” screen are white on black in light mode too, as they were in dark mode. This replaces the 12.2 rule that followed the device’s light or dark mode.
- **Explore cards.** Title cards take up to three lines without reserved blank lines, the details (year, seasons when known, “In TorBox” when present) sit directly below the last line, and cards can differ in height. No extra requests to The Movie Database are made for cards.
- **Manual marks and Trakt.** A mark as watched made by hand on the iPad, iPhone or TV adds a Trakt play at the current date and time, and the other device waits so the play is not added twice. Marking unwatched adds no play. The TV tells Trakt itself for marks on it, also for a video that came from an add-on; on the iPad, “Sync now” in Trakt settings now runs a fresh sync.
- **TV Refresh.** A Refresh button on the TV Library (home) and Explore pages. It asks the paired iPad or iPhone to refresh its library and Trakt history, clears the fetched Explore lists so they are fetched again, and sends a fresh snapshot so the TV redraws. With no connected device it still refreshes Explore and says “Connect your iPad or iPhone to refresh the library.”
- **Skip times.** Both players have a skip-times option in the player menu listing the parts found for the current video with their times (for example “Intro 1:30–2:30”), or “No skip times found.”; it is read-only. Skip times are looked up for every video, whether it came from the Library, Explore or an add-on.
- **Skip button with the UI hidden.** A found skip part shows its button for the whole part. With the player controls hidden, only that skip or Next episode button remains; Back puts it away.
- **Next episode or Skip credits.** During an episode’s credits the button says **Next episode** only when The Movie Database lists a later episode, otherwise **Skip credits**, even on the last episode; an episode’s credits are never hidden. Next episode comes from the TorBox library first, then from the add-ons: the best stream of the add-on that is playing now is chosen at once when it has one, otherwise the stream list opens. The chosen audio track and subtitle option carry on to the next episode. The remote’s Next episode uses the same rules.
- **TV service.** New `/next` (the next episode by The Movie Database), `/refresh` and `/skips`/`/open`/`/playStream` carry the add-on source and the chosen audio and subtitle. Stored sources let skip times and the next episode be found for videos that are not in the library.

### Files

- New: `ios/AirTV/Services/EpisodeLookup.swift`.
- Changed: `shared/protocol.ts`, `ios/AirTV/Core/Positions.swift`, `ios/AirTV/Core/SkipPart.swift`, `ios/AirTV/Core/Trakt.swift`, `ios/AirTV/Player/PlayerSession.swift`, `ios/AirTV/Screens/Cards.swift`, `ios/AirTV/Screens/ExploreView.swift`, `ios/AirTV/Screens/LibraryView.swift`, `ios/AirTV/Screens/PlayerView.swift`, `ios/AirTV/Screens/RemoteView.swift`, `ios/AirTV/Screens/RootView.swift`, `ios/AirTV/Screens/SettingsView.swift`, `ios/AirTV/Screens/StremioView.swift`, `ios/AirTV/Screens/TitleView.swift`, `ios/AirTV/Screens/TraktSettings.swift`, `ios/AirTV/Screens/WatchedMenu.swift`, `ios/AirTV/Services/AppModel.swift`, `ios/AirTV/Services/SkipTimes.swift`, `ios/AirTV/Services/StremioStore.swift`, `ios/AirTV/Services/TitleStore.swift`, `ios/AirTV/Services/TraktStore.swift`, `ios/AirTV/TV/Messages.swift`, `ios/AirTV/TV/TVModel.swift`, `ios/CoreTests/SkipTests.swift`, `ios/CoreTests/TraktTests.swift`, `tv/app/src/explore.ts`, `tv/app/src/library.ts`, `tv/app/src/main.ts`, `tv/app/src/ui.ts`, `tv/app/static/style.css`, `tv/service/src/hub.ts`, `tv/service/src/library.ts`, `tv/service/src/main.ts`, `tv/service/src/moviedb.ts`, `tv/service/src/store.ts`, `tv/service/src/trakt.ts`, `tv/test/tv.test.mjs`, `tv/test/helpers/tv.mjs`, `docs/AirTV functional spec.md`, `docs/AirTV design document.md`.

### Test steps

1. **Bottom bar.** Open the app on the iPad and iPhone: all six places are in a glass bar at the bottom. Settings opens as a place. Each place keeps its own pages; choosing a place goes back to its first page. On the iPhone, search sits just above the bar. With the paired TV playing, its bar sits above the places bar.
2. **Pull to refresh.** Pull down in the library while the TV plays another video: Continue Watching updates after Trakt answers, and the TV bar appears.
3. **Remote and Trailer.** Open the remote screen: four icon-only buttons with spoken labels. Open a title page: Trailer is an icon only, with a spoken label, and is not clipped on the iPhone.
4. **Menus.** Touch and hold a Library card, an Explore card, a play button, an episode and a Continue Watching episode. Check the order: Play first on cards; TorBox then Stremio Addons on play buttons; Go to show after Play from the beginning in Continue Watching; Change this title only on Library cards and the title page. An Explore card not in TorBox shows only Stremio Addons. On the TV hold OK for the same menus. “Browse TorBox files” and the version list are gone.
5. **Wait screen in light mode.** In light mode, open a title with an add-on and choose a stream: the stream list and “Adding to Torbox, please wait.” are white on black.
6. **Explore.** Cards take up to three lines, details sit right under the last line, no blank lines are reserved, and no extra The Movie Database requests are made.
7. **Manual Trakt marks.** Mark a movie or episode as watched by hand on the iPad and then on the TV, with Trakt signed in: Trakt gets one play at the current time. Marking unwatched adds none. “Sync now” in Trakt settings runs a fresh sync.
8. **TV Refresh.** Press Refresh on the TV Library and Explore pages: the paired device is asked to refresh, Explore lists are fetched again, and with no device the TV says to connect one.
9. **Skip times.** Open the skip-times option in both players: the found parts are listed with their times, or “No skip times found.”; the video keeps playing. A video from Explore or an add-on shows its skip times too.
10. **Skip with the UI hidden.** Reach a skip part with the controls hidden: only the skip or Next episode button remains, for the whole part. Back puts it away; OK on the TV presses it.
11. **Credits and the next episode.** On an episode whose next episode The Movie Database lists, the credits button says Next episode; on the last episode it says Skip credits. Next episode plays from the TorBox library first, else from the add-on that is playing now or the stream list, with the chosen audio and subtitles carried on. The remote’s Next episode does the same.

### What has not run on a device

- **iOS:** no Swift compiler or Xcode is available here, so the iPad/iPhone app and its Core tests (`swift test`) have **not been compiled or run**; the Swift changes, including the new Core tests, were reviewed by hand only.
- **TV app UI:** `node --test test/tv.test.mjs test/stremio.test.mjs` passes locally against the simulated TV in Chrome: 35 of 35, including new tests for Refresh, Explore refetching and the no-device message, the skip-times menu, only the skip button with the panel hidden, Skip credits on the last episode, Next episode from an add-on with the audio and subtitles carried on, and a TV mark by hand adding a Trakt play. `tsc` and the build pass. The real TV has **not** run.
- **Real services and devices:** nothing has run on an iPad, iPhone or LG TV; the stand-ins model TorBox, The Movie Database, Trakt, TheIntroDB and Stremio add-ons.

## Stremio testing round (version 12.2)

The ten changes you asked for after testing the Stremio build on the iPad and TV.

### What changed

- **iPad light mode.** The "Adding to Torbox, please wait." screen follows the device's own light or dark mode instead of the dark mode a title page sets for its artwork. Text is black on a white background in light mode, and white on a dark background in dark mode. The TV was already right.
- **Go to show.** Touch and hold an episode of a show in Continue Watching, or hold OK on it on the TV, and the menu now has **Go to show**, above Browse TorBox files. It opens the show's page. No other menu changed.
- **Every season and episode.** A show in the Library or Explore lists every season and episode, from TorBox and The Movie Database, also those not in TorBox. Choosing an episode that is not in TorBox opens the stream list used for Explore titles, so streams from Torrentio can be used. The season menu stays as before.
- **Specials.** A separate Specials section below the episodes lists every Special from The Movie Database, also when it is not in TorBox, including Christmas and other movie specials. A length menu sits to the right of the season menu, with Any length, Under 30 min, 30 to 60 min and Over 60 min; a Special with no known length always shows. Specials are still in the season menu.
- **First release date.** Each episode in a show's menu now shows the date it first released, below its runtime.
- **Explore cards.** Every title card in the iPad Explore page is the same size, with room kept for two lines of name and one of details.
- **Languages and subtitles in streams.** The stream list shows the stream's languages to the right of the number of peers, at most three then a count such as "+2". When Torrentio with TorBox gives the file's OpenSubtitles hash (`behaviorHints.videoHash`), a subtitle icon is shown; without it there is none. Both apps share these rules.
- **Peers spacing.** The gap between the peers icon and its number on the iPad and iPhone stream list is half what it was.

### Files

- New: `shared/streams.ts`.
- Changed: `ios/AirTV/Core/StremioRules.swift`, `ios/AirTV/Screens/StremioView.swift`, `ios/AirTV/Screens/TitleView.swift`, `ios/AirTV/Screens/Cards.swift`, `ios/AirTV/Screens/LibraryView.swift`, `ios/AirTV/Screens/ExploreView.swift`, `ios/CoreTests/StremioTests.swift`, `shared/protocol.ts`, `shared/internal.ts`, `tv/service/src/stremio.ts`, `tv/service/src/moviedb.ts`, `tv/app/src/library.ts`, `tv/app/static/style.css`, `tv/test/stremio.test.mjs`, `tv/test/tv.test.mjs`, `tv/test/helpers/tv.mjs`, `docs/AirTV functional spec.md`, `docs/AirTV design document.md`.

### Test steps

1. **Light mode on the iPad.** In light mode, open a title with an addon and choose a stream. The wait screen should be black text on white; in dark mode, white on dark.
2. **Go to show.** In Continue Watching, touch and hold a show episode: **Go to show** is above Browse TorBox files. Do the same with OK held on the TV. Other episodes' menus do not have it.
3. **All episodes.** Open a show that is in TorBox and one that is not. Every season and episode appears; an episode not in TorBox opens the stream list when chosen.
4. **Specials.** On a show with Specials, the Specials section appears below the episodes, even for Specials not in TorBox. The length menu beside the season menu filters them; Specials still appear in the season menu.
5. **Release date.** An episode where The Movie Database has an air date shows "First released ..." below its runtime.
6. **Explore cards.** All cards in the iPad Explore page are the same size.
7. **Streams.** Open the stream list for Torrentio streams: languages appear right of the peers (no more than three, then a count), and the subtitle icon appears only when Torrentio gives a `videoHash`.
8. **Peer spacing.** On the iPad and iPhone the peers icon sits closer to its number.

### What has not run on a device

- **iOS:** no Swift compiler or Xcode is available here, so the iPad/iPhone app and its Core tests have **not been compiled or run**; the Swift changes were reviewed by hand only.
- **TV app UI:** `node --test test/tv.test.mjs test/stremio.test.mjs` passes locally against the simulated TV in Chrome: 31 of 31, including new tests for every season and episode, Specials and their length filter, Go to show, the release date, languages and the subtitle mark. `tsc` and the build pass. The real TV has **not** run.
- **Real services and devices:** the real Torrentio answer shape was checked for languages (`streamLanguages` read 226 of 500 streams in one live answer); nothing has run on an iPad, iPhone or LG TV.

## Stremio addons (read-only)

Adds read-only Stremio addon support to both the iPad/iPhone app and the TV app, so a title that is not in TorBox can be played from an addon.

### What changed

- **Settings, both apps.** A "Stremio addons" row on the iPad/iPhone (Settings → Stremio addons → Manage) and a "Stremio addons" page on the TV. Add an addon address, remove one, and Test it (fetches `/manifest.json` and shows the addon's name or why it did not answer). Addresses are kept in the Keychain on the iPad/iPhone and in the TV's database on the TV; they are never logged.
- **Synced to the TV.** The addon list is sent to the TV the same way the TMDB key is: on connect, when it changes, and it is kept in the TV's database so the TV works without the iPad/iPhone. Forgetting the last paired device clears it.
- **Addon client, both languages.** `ios/AirTV/Services/StremioAddon.swift` and `tv/service/src/stremio.ts` ask `stream/{movie|series}/tmdb:<id>[:S:E].json`. When the addon has nothing for the TMDB ID (Torrentio answers an empty list for `tmdb:` IDs), IMDb's ID is looked up through TMDB and tried. Only torrents (info hash, magnet, or a debrid resolve link) are kept; other direct links are ignored.
- **Debrid resolve links.** Torrentio set up with a TorBox key answers every stream as a link of the form `resolve/torbox/<key>/<hash>/<name>/<index>/<file>`, with no `infoHash`. Both parsers now read the hash (hex or base32) and the file index from such a link, so those streams appear and can be added to TorBox. The link's own error videos (such as `/videos/failed_access_v3.mp4`) are still ignored.
- **Play from addons.** On a title page (and on episode cards for shows not in TorBox), "Not in TorBox" is replaced by a Play button when an addon is configured. It lists the streams with title, quality, seeders and size. On the TV, Play comes first and Back is on its right; the button is just Play with the play icon. On the iPad and iPhone, Explore cards keep a single play mark at the top right of the picture, shown only for titles in TorBox; the card opens the title's page.
- **TorBox flow.** The chosen stream's hash is checked with `checkcached`. Cached: `createtorrent` with `add_only_if_cached=true`, then `requestdl` and play at once. Not cached: `createtorrent` with `as_queued=true`, the queued torrent is started (`queued/controlqueued`), and the app waits for TorBox to have the video. Both show the exact splash "Adding to Torbox, please wait." A torrent already in the account is found by its hash instead of being added twice.
- **No secrets in logs.** Addon addresses, stream titles and links are never written to either app's log or problem report.

### Files

- New: `ios/AirTV/Core/StremioRules.swift`, `ios/AirTV/Services/StremioAddon.swift`, `ios/AirTV/Services/StremioStore.swift`, `ios/AirTV/Screens/StremioSettingsView.swift`, `ios/AirTV/Screens/StremioView.swift`, `ios/CoreTests/StremioTests.swift`, `tv/service/src/stremio.ts`, `tv/test/stremio.test.mjs`.
- Changed: `ios/AirTV/Core/Download.swift`, `ios/AirTV/Services/TorBox.swift`, `ios/AirTV/Services/MovieDatabase.swift`, `ios/AirTV/Services/AppModel.swift`, `ios/AirTV/TV/Messages.swift`, `ios/AirTV/TV/TVModel.swift`, `ios/AirTV/Screens/SettingsView.swift`, `ios/AirTV/Screens/TitleView.swift`, `ios/AirTV/Screens/ExploreView.swift`, `shared/protocol.ts`, `shared/internal.ts`, `tv/service/src/main.ts`, `tv/service/src/hub.ts`, `tv/service/src/torbox.ts`, `tv/service/src/moviedb.ts`, `tv/service/src/store.ts`, `tv/service/src/fetch.ts`, `tv/app/src/library.ts`, `tv/app/src/main.ts`, `tv/app/static/style.css`, `tv/package.json`, `tv/test/helpers/tv.mjs`, `tv/test/tv.test.mjs`.

### Test steps

1. **iPad/iPhone.** Settings → Stremio addons → Manage. Add a Torrentio address (for example `https://torrentio.strem.fun`). It should show the addon's name. Test it; remove it; add it again. The row in Settings should show the count and names.
2. **TV.** With the iPad/iPhone paired, open the TV app. Home shows "Stremio addons (1)". Open it: the addon is listed, with Test and Remove. The address field adds one on the TV too.
3. **Play a title that is not in TorBox.** Search for a movie or show that is not in TorBox, open it, and press Play. The stream list should show title, quality, seeders and size. Choose a cached stream: the splash "Adding to Torbox, please wait." shows, then the video plays. Choose an uncached stream: the same splash shows while TorBox downloads it, then it plays. With Torrentio set up with a TorBox key, the streams arrive from its `resolve` links.
4. **Already in TorBox.** Choose the same stream again: it plays without being added a second time.
5. **TV without the iPad/iPhone.** Close the iPad/iPhone app and play a title through the TV's addons page: it still works, because the addons are kept on the TV.
6. **Clear saved data.** On the iPad/iPhone, Settings → Clear saved data: the addons are forgotten, and the TV forgets them too.

### What has not run on a device

- **iOS:** no Swift compiler or Xcode is available in this environment, so the iPad/iPhone app, its Core tests (`swift test`) and the UI have **not been compiled or run**. The Swift changes were reviewed by hand only.
- **TV app UI:** the TV integration tests (`node --test test/tv.test.mjs test/stremio.test.mjs`) run and pass locally against the simulated TV in Chrome: 29 of 29. The TV service's Stremio methods were also exercised in-process against the stand-ins (add/list/test/remove, TMDB→IMDb fallback, cached add, queued add, duplicate lookup, bad stream refusal), and the real Torrentio was checked for its manifest, its empty `tmdb:` answer, its `tt` stream list and the shape of its `resolve` links. The real TV has **not** run.
- **Real services:** no call was made to the real TorBox API (or a real addon with a working TorBox key) from this environment; the stand-ins model the documented responses and the resolve-link shape taken from Torrentio's source.
- **Real devices:** nothing has run on an iPad, iPhone or LG TV.
