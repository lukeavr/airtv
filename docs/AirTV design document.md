# AirTV design document

2 Jan 2027 · @Luke

**Version 15.11**

AirTV lets you start a TorBox video on an iPad or iPhone, tap a TV icon, and carry on from the same spot on the TV. A video can also move between the iPad and the iPhone, and each can control what plays on the other. It is three apps: one for iOS and iPadOS 27, one for a rooted Dixon TV running webOS 22 (7.3.2), and one for an Apple TV 4K. Two more bring it to older iPads, on iPadOS 16 and iOS 12. They are kept in step with each other and share one version number: see [Keeping the apps in sync](Keeping%20the%20apps%20in%20sync.md). It is for personal use and is installed directly, not through an app store.

From version 12.0, read-only Stremio add-ons can play a title that is not in TorBox. From version 15.1, they can play from the add-on’s own links too, also with Real-Debrid.

Decisions D1 to D31 are settled, except that D26 is a default you can still change. The screen mockups (D9) are approved. The TV tests (D8) proved the connection and playback, but the wake method in D4 failed, so D16 replaces it. You approved version 1.0 on 25 Dec 2026. Version 1.1 records your change to waking: the iPad keeps playing until the TV starts. Version 2.0 adds your notes from testing the player: gestures, Control Centre and picture in picture. Version 2.1 changes how picture in picture works, after your test of it. Version 3.0 shows the library as movies and shows, on the TV as well. The [functional spec](AirTV%20functional%20spec.md) is written against it.

On 2 Jan 2027, marking titles outside TorBox as watched and the iOS 12 app were built but not merged. They waited for your test.

## Decisions to review

| ID | Question | Recommendation | Why | Status |
| --- | --- | --- | --- | --- |
| D1 | Should the TV store your TorBox API key? | Yes, sent once at pairing | Links expire. With the key, the TV can fetch a new one while the iPad is asleep or away. Without it, a long pause can end playback. The trade-off is that anyone with root access to the TV could read the key. | Accepted |
| D2 | Can you browse your library on the TV? | Yes, with the same movies and shows as on the iPad | You asked for one library on both. The iPad matches the files and sends the result, so the TV only has to show it. Before version 3.0 this was not planned for the first release. | Accepted |
| D3 | Which subtitles work on the TV? | Embedded text subtitles and separate SRT files | The TV can draw text subtitles itself. Image subtitles, common on Blu-ray rips, would work on the iPad only. | Accepted |
| D4 | How does the iPad wake the TV? | A wake signal sent straight to the TV’s address, which the app finds automatically | A free Apple account cannot send the usual network-wide wake signal. The direct version failed in both TV tests, so D16 replaces this decision. | Changed |
| D5 | Should the library show posters? | Yes, from The Movie Database | You asked for title cards now. Trakt can later use the same matching. Before version 3.0, posters were to wait for Trakt. | Accepted |
| D6 | How does the app get onto your iPad and iPhone without a Mac? | Sideloadly on a Windows PC | It lists iOS 27 support and can renew the app before the 7-day limit. SideStore renews on the device itself, but needs a computer for setup and is harder to set up. Either tool signs in to your Apple Account, so a separate account is safer. | Accepted |
| D7 | Should the GitHub code be private or public? | Public for now (private was recommended) | Public code has no monthly limit on standard Mac builds. The free private plan covers about 190 minutes, which may not be enough. Anyone can read the code, so it must never contain keys, links or home network details. | Changed |

The limits behind D3 and D4 are documented: webOS apps [cannot see embedded subtitles directly, but can ask the TV’s media service to draw them](https://github.com/professorDeveloper/sozo-tv/blob/master/webos/README.md), and Apple [does not grant the broadcast permission to free accounts](https://developer.apple.com/forums/thread/736981).

### Raised in version 0.3

| ID | Question | Recommendation | Why | Status |
| --- | --- | --- | --- | --- |
| D8 | Test the TV before the spec is finalised? | Yes, with a small throwaway test | How the TV opens the app, shows subtitles and starts mid-video could each change the spec. Testing first avoids leaving choices open. | Accepted |
| D9 | Mock up the main screens before the spec? | Yes: library, player, TV picker, remote and TV player | Layout and style are easier to judge by eye, and the spec can then point to approved screens. | Accepted |
| D10 | Who will use the apps? | Only you in the first release | Family would need the apps installed, renewed weekly and given access to TorBox. Sharing your key gives them your whole account. | Accepted |
| D11 | How do the iPad and iPhone share watch positions? | Through the TV, whenever either connects to it | Apple’s iCloud sync needs a paid account. Between connections, each device keeps its own positions. From version 14.2, the position of a video that is playing also goes straight to the other device. | Accepted |
| D12 | What happens when a video ends? | Show a Play next button for the next file in the folder; autoplay can be added later | It saves going back to the library, without a video starting on its own. | Accepted |
| D13 | What happens when you leave the iPad app mid-video? | Continue in picture in picture; pause and save if the device is locked | You asked to move between the app and a small window without a break. The first version took 4 seconds to switch and washed out HDR, so build 0.6 shows one picture in both places. If that fails too, leaving the app pauses and saves. Playback on the TV is not affected. | Changed |
| D14 | What does the library show? | One combined library of everything in TorBox, in its folders, videos only | Torrents, Usenet and web downloads appear together. Samples and other file types are hidden, with a setting to show them. | Accepted |
| D15 | What is the visual style? | Follow the device’s light or dark setting; player and TV always dark; amber accent; all within Liquid Glass principles | Amber stands out over dark video and is distinct from Apple’s default blue. | Accepted |

### Raised in version 0.7

| ID | Question | Recommendation | Why | Status |
| --- | --- | --- | --- | --- |
| D16 | How does AirTV wake the TV, now that the direct signal in D4 has failed? | AirTV triggers your existing MagicPacket wake shortcut with a notification, and the video keeps playing until the TV starts. Opening Shortcuts by name is the backup. | Only the network-wide signal woke the TV, and a free Apple account cannot send it. MagicPacket can. | Accepted |

**Options for D16**

| Option | Cost | What it is like to use | What is uncertain |
| --- | --- | --- | --- |
| AirTV runs a MagicPacket shortcut (chosen) | None, as you already use MagicPacket | Uses the wake shortcut you already have; each device needs a copy and a one-time automation that [runs it when AirTV sends a notification](https://www.macstories.net/ios/deflector-turns-ios-27-notification-triggers-into-a-shortcut-launcher/). With the backup, [the Shortcuts app has to open](https://swiftrocks.com/running-other-apps-siri-shortcuts-through-deep-links-in-swift) before [returning to AirTV](https://support.apple.com/guide/shortcuts/use-x-callback-url-apdcd7f20a6f/ios). | Whether the notification works while AirTV is on screen |
| Paid Apple account | US$99 a year | Fully inside AirTV, with no weekly renewal | [Apple must approve the network-wide permission](https://developer.apple.com/forums/thread/736981) |
| Quick Start+ on the TV | More standby power | Fully inside AirTV | Whether this TV has the setting, stays reachable when off, and can then be switched on directly |
| Helper on an always-on device | A device that never sleeps | Fully inside AirTV | Whether you have such a device; it also needs upkeep |

### Raised in version 3.0

| ID | Question | Recommendation | Why | Status |
| --- | --- | --- | --- | --- |
| D17 | How do files become movies and shows? | One card per title, matched by name with The Movie Database, also by part of the name or in another language. Files with different years never share a card, except seasons of one show that carry on as the years go up. Files whose names differ in only a few numbers or letters share one. An episode that is not found as a show is looked up as a movie. Touch and hold a card to change its title. The file opened last plays by default, or else the largest. Touch and hold a play button to choose another file. | You see each title once, however many files it has. The Movie Database is free for personal use and needs a key of your own. | Accepted |

### Raised in version 12.0

| ID | Question | Recommendation | Why | Status |
| --- | --- | --- | --- | --- |
| D18 | Should AirTV use Stremio add-ons to find a torrent for a title that is not in TorBox? | Read-only: add an add-on’s address, show its streams for a title, and add a chosen stream to TorBox. No add-on catalogue and no tracker search of AirTV’s own. | You asked for it. The add-on holds the catalogue, so AirTV only asks it for one title’s streams and the add-on’s name and address stay hidden from the log. | Accepted |

### Raised in version 14.2

| ID | Question | Recommendation | Why | Status |
| --- | --- | --- | --- | --- |
| D19 | How do the iPad and iPhone control each other? | Directly over the home network, with the TorBox key that both already have as the proof that they are yours | Nothing has to be paired, and no server or paid Apple account is needed. Both need AirTV open, because iOS stops an app that is neither on screen nor playing. | Accepted, after your test of build 0.26 |

### Raised in version 14.4

| ID | Question | Recommendation | Why | Status |
| --- | --- | --- | --- | --- |
| D20 | Does each device have its own local library? | One list, shared by a main TV and the devices linked to it | It works like Continue Watching, and a profile on the TV can own it later | Accepted |

### Raised in version 15.0

| ID | Question | Recommendation | Why | Status |
| --- | --- | --- | --- | --- |
| D21 | Where do profiles live, and what does an iPhone or iPad have to do with them? | On the TVs only. Each iPhone and iPad is linked to one profile on a TV | A TV is shared and a phone is not. It keeps two people’s history apart without a sign-in or a PIN | Accepted |
| D22 | Which iPhones and iPads may control each other? | Those of the same profile on the same TV, recognised by a key that the TV gives them. Without a TV, those with the same TorBox key | It also works while the TV is off, and two people with one TorBox account stay apart | Accepted |
| D23 | How should AirTV support MediaFusion, AIOStreams and Real-Debrid? | Play the add-ons’ own links. A torrent that is meant for TorBox is still added to TorBox. | One change makes all of them work in all three apps, and AirTV needs no Real-Debrid key. A direct connection to Real-Debrid stays possible later; it would add a second library to keep up. | Accepted |

### Raised in version 15.3

| ID | Question | Recommendation | Why | Status |
| --- | --- | --- | --- | --- |
| D25 | How is the file with exported settings protected? | Not by AirTV: it is plain text, with a warning before it is made | You want to change it by hand, for example to swap a Trakt key, and a file with a password cannot be edited. Keep it somewhere private and delete it when it is no longer needed. | Your choice |
| D26 | Does the file have the sign-in to Trakt and the links with TVs? | No. AirTV fills in the Client ID and says what is left to do | Two devices with one Trakt sign-in would sign each other out, and a TV would take two devices for one | Used unless you object |

### Raised in version 15.11

These were settled while building, on 29 Dec 2026, and are written down here for the first time.

| ID | Question | Choice | Why | Status |
| --- | --- | --- | --- | --- |
| D27 | How does AirTV come to an iPad that stops at iPadOS 16? | The whole app, made from the main app’s code at each build | The video engine works there, and little is missing. Later features come along by themselves | Built, and in use on your iPad Pro |
| D28 | What should the iOS 12 version for the first iPad Air be? | A full port that plays up to 1080p on the iPad. 4K HEVC is offered to the TV, and can still be played on the iPad | In the test app, Apple’s decoder showed every picture at 1080p. 4K is beyond that iPad. SwiftUI does not exist there, so the screens are written again and the rules are shared | Your choice |
| D29 | How are versions numbered? | One number for every app, from 1.50. An app without changes skips a number | One number then means the same release on every device | Your choice |
| D30 | How is a title without a file marked as watched? | With the same record as an add-on’s link to it, one for each episode | It reaches the other devices and Trakt without a new message, and older versions understand it | Built in 1.50, not tested by you yet |
| D31 | What does marking a whole show or season take? | Every episode that has come out, in TorBox or not. Specials outside TorBox stay out of a whole show | It is what “watched the show” means, and Trakt hears the same | Built in 1.50, not tested by you yet |

**Smaller defaults, used unless you object**

- There can be 8 profiles on a TV. A profile without a name is called Profile 2 and so on, and its colour is chosen by itself.
- The devices of a removed profile have to choose again, also when one profile is left, so that two histories never come together by themselves.

- A video opened on one device does not replace what the other iPhone or iPad plays. On a TV that is playing, it still does.
- The iPhone asks once before streaming over mobile data.
- If two devices control the TV at once, the latest command wins.
- Leaving AirTV on the TV stops the video and saves the position.
- Downloading videos for offline viewing is left for later.

**Needed from you before building:** your review of the functional spec. Confirmed: iPad and iPhone on iOS 27, a Windows PC with Sideloadly, and a GitHub account.

## Scope

The first release covers browsing, playback, handoff and remote control.

| First release | Later | Not planned |
| --- | --- | --- |
| Browse movies and shows with posters on the iPad, iPhone and TV, explore and search The Movie Database, open TorBox files in folders on the iPad and iPhone, and share your watch history with Trakt | Faster downloads on the iPad | App store release |
| Play MKV and MP4 on iPad and iPhone | AirPlay, repackaging MKV in chunks without re-encoding | Re-encoding video |
| Hand off to the TV and take playback back | Browsing TorBox folders on the TV | DTS or TrueHD on the TV |
| Use the iPad or iPhone as the remote of the TV and of each other. Several TVs, of which one is the main TV |  |  |
| Resume positions and Continue Watching. Picture in picture and Control Centre on the iPad and iPhone | Autoplay |  |
| Read-only Stremio add-ons, for playing a title that is not in TorBox | Family videos and public domain films, described below |  |

### Explore, and planned family videos

Explore is built and not yet tested on a device. Nothing else here is built yet.

- **Providers in Explore** was added in version 13.4. TV shows go by who first showed them. Movies go by where they stream in South Africa, or by the provider’s own film company, because The Movie Database keeps no network for movies.
- **Explore** was added in version 4.0, for the iPad, iPhone and TV. You can browse The Movie Database by what people are watching, titles like the ones you watched last, what is in cinemas, new to watch at home or coming soon, new episodes, the highest rated, hidden gems, genre, decade, theme, rating and language, and search it by name. Titles in your TorBox library are marked and play from their page. For any other title, AirTV shows the details only, and from version 12.0 plays it through your Stremio add-ons when any are added (D18). The exact behaviour is in the functional spec.
- **Family videos** are your relative’s own videos. There are thousands of torrents, so they have to arrive without adding each one by hand. The two options are below.

**Getting the family videos into TorBox**

| Option | How it works | Still to check |
| --- | --- | --- |
| 1. A private feed (recommended) | Your relative’s computer publishes an RSS feed that lists only their own videos. You add it once to TorBox, which checks it every hour, or as often as every 10 minutes, and adds what is new. AirTV then shows the videos like any others. | Whether your TorBox plan includes feeds, as TorBox’s developer documentation asks for the Pro plan to read them. Whether videos already in the feed are added too. How many downloads your account can run at once. |
| 2. Bulk import | Your relative sends one folder of torrent files, or one text file of magnet links. AirTV adds them to TorBox a few at a time. | TorBox’s limits on how many can be added in an hour |

The feed details come from TorBox’s own [JavaScript package](https://www.npmjs.com/package/@torbox/torbox-api). Neither option has been tried.

**Adding videos by hand**

- **Search the family list.** You search your relative’s private feed or list by name, date or folder, then choose what AirTV adds to TorBox. This also covers older videos, if the feed only adds new ones.
- **Add to TorBox.** You paste a magnet link, or open a torrent file that someone sent you, and AirTV adds it.

**The family site**

Your uncle may set up his own site that holds only the family’s videos. The search of the family list would then work like this:

1. The site publishes one list of all its videos, behind a password. It uses HTTPS, so the password and the list stay private on the way.
2. You enter the site’s address and password once, in Settings. The password is kept in the Keychain.
3. AirTV downloads the list and searches it on the iPad, so results appear as you type, even with thousands of videos.
4. You press Play once. AirTV adds the video to TorBox, shows how far it is, and starts it when it is ready. Videos that are already there are marked, and play straight away. How long a new one takes depends on TorBox and on your uncle’s computer, which has to be on.

| In the list, for each video | Example |
| --- | --- |
| Name | Christmas at the lake |
| Date | 1994-12-25 |
| Folder | Holidays |
| Magnet link, or the address of its torrent file | A link on the same site |
| Description, people and tags (optional) | The whole family at the lake; Gran, Peter; Christmas, snow |
| Picture (optional) | The address of a picture on the same site |
| Series, season and episode (optional) | Christmases, 1994, 1 |
| TMDB ID (optional), if your uncle has added the family video to The Movie Database | movie:123 |

The list is a simple file (JSON) in a format we agree with your uncle. AirTV reads only this format from this one site. It is not a general connector for torrent sites or search services.

**Details from The Movie Database.** If a video in the list has a TMDB ID, AirTV shows the title, picture and description from there. Otherwise it uses the details in the list. This goes one way only: from a video in the family list to its details. AirTV does not take a title from The Movie Database and look for files.

**Dropped for now:** a separate Family page of title cards, planned in version 3.6.

**Public domain films and shows.** Explore also gets a section of older films and shows that are free to watch, meant for your parents.

- **The list** is checked by hand. A title is added only after its rights are checked for the country where it will be watched.
- **The files** have no source yet. You would rather not use the Internet Archive, so this is undecided and the section cannot be built until it is settled.
- **Posters and details** come from The Movie Database. We know of no public domain marker there, so it cannot supply the list.
- **What to expect:** a small selection from the 1970s, and more from earlier decades. In the United States, works published from 1931 to 1963 without a renewed copyright are in the public domain, and so are works up to 1977 without a copyright notice. Works from 1964 to 1977 with a notice are protected for 95 years. This follows [Cornell’s chart](https://guides.library.cornell.edu/copyright/publicdomain). Other countries have other rules.

**Not included:** searching torrent trackers for titles from The Movie Database, including trackers you add yourself and searches you type by hand. AirTV has no add-on catalogue and no tracker search of its own. From version 12.0 it does use a Stremio add-on that you add by hand, read-only, to find a stream for one title (D18); the add-on decides which sources it consults.

## How handoff works

The iPad sends a small message, not the video, so handoff speed does not depend on the size of the file.

**The TV streams straight from TorBox, not through the iPad:**

+ TorBox · Your files and their direct links
+ AirTV on iPad and iPhone · Shows TorBox files in folders · Plays them with mpv · Becomes the remote after handoff
+ AirTV on the TV · Opens at the same position · Plays with the built-in decoder · Keeps playing if the iPad sleeps
+ TorBox → AirTV on iPad and iPhone: 1. File list and video
+ TorBox → AirTV on the TV: 3. Video, direct
+ AirTV on the TV → AirTV on iPad and iPhone: 4. Live status
+ AirTV on iPad and iPhone → AirTV on the TV: 2. Link and position (highlighted)

1. You tap the TV icon in the player and choose the TV.
2. The iPad checks that the TV can play the file, using the track details mpv has already read.
3. If AirTV is closed on the TV, the iPad opens it through LG’s network remote connection.
4. The iPad sends the file’s TorBox IDs, its direct link, the position, and the chosen audio and subtitle tracks.
5. The TV starts at that position. The iPad pauses only once the TV reports that it is playing.
6. The iPad player turns into a remote. **Play on** moves playback back to the iPad, or to another iPhone or iPad, at the TV’s position.

If the TV fails to start, the iPad keeps playing and shows the reason.

## Design principles

AirTV should feel clean, modern and immediate: the video and your files come first, and controls stay out of the way.

The [AirTV screen mockups](https://claude.ai/artifact/YTMkrrCEsg7rNyBcDGZ2ME) show the ten main screens. They were approved on 25 Dec 2026. The titles and video frame in them are samples.

- **Respond first, load second.** Every tap gives feedback at once. Saved content appears immediately and refreshes quietly.
- **One main action per screen.** Play in the library, the TV icon in the player, play/pause on the remote.
- **Plain words.** Errors say what happened and what to do next.
- **Familiar on both screens.** The same names, icons, accent colour and progress bar appear on the iPad and the TV.

### Liquid Glass on iOS 27

AirTV uses Apple’s standard controls wherever possible, so it picks up the system look and any later refinements.

- **Glass is for controls only.** The bottom bar, search field, toolbars, player controls and TV picker use glass. File lists and video do not, which follows [Apple’s split between controls and content](https://liquidglassdesign.com/blog/ios-27-liquid-glass-changes).
- **Lists and filters are frosted cards and capsules.** They sit on the background, so they are not glass.
- **The background is plain or your wallpaper**, frosted a little behind the places, more behind Settings, and most behind opened pages and sheets. Over a dark wallpaper, text on the background is white. Cards are made just solid enough to read. The lists of streams and files have the clearer wallpaper of the places, so that they are more see-through than their title bar. The cards of every list are light in light mode, and dark when the list opens from a dark page.
- **The top bar has the system’s own buttons, with the title on the same line.** Over the wallpaper it gets the frosted background of the filters, on every page, which ends a little below the title. In the Library it ends half way between the title and Continue Watching. Titles are in line with the left of the content below them, and half way between the status bar and the end of the frosting. The top bar, the filters, and All, Movies and TV shows, have a little of the accent over their frosting. A title keeps its size and place while the page scrolls. No text on the wallpaper has a glow.
- **Custom glass in three places.** The player’s controls use clear glass, grouped so that they move and merge as one. The bottom bar has a sliding disc that follows a finger and grows a little under it. The choices of More open on glass above it. Over a wallpaper, that glass takes the wallpaper’s colour and its text that of Continue Watching. The list that a filter opens is on glass too, because it floats over the page. It fades in below its filter, which does not move or change its shape.
- **One accent everywhere.** It can match the wallpaper, or be amber, teal, blue, indigo, purple, pink, green or graphite. The app icon follows.
- **A title brings its own background.** Its page is dark, and its picture fades into a frosted copy of itself. The remote uses the same picture. A setting turns this off.
- **Your settings win.** Layouts must stay readable across the iOS 27 glass slider, and with Reduce Transparency, Increase Contrast, Reduce Motion and larger text.

### The same feel on the TV

The TV app borrows the rounded shapes, spacing and restraint, but uses plain translucent panels. Live glass blur over video would risk stutter on the TV’s processor. The iPad or iPhone sends its accent and one small still of its frosted wallpaper, so the TV only stretches a finished picture. A title’s page lies over a frosted copy of its own picture, which is made once by shrinking it.

## iPad and iPhone app

The app has six places, and two more for YouTube and Twitch. A Liquid Glass bar along the bottom, the same on the iPad and the iPhone, has four items: Library, Explore, Watching and More. More opens Recently added, Folders and Settings above the bar. YouTube and Twitch are off until they are switched on in Settings; each one that is on stands between Explore and More, and Watching then moves to the top of More. One drag can take the disc onto More and up onto any of its choices; the one the finger ends on opens. Settings is nearest to the bar. The sidebar is gone. Each place keeps its own stack of pages, and choosing a place clears its stack; tapping the place already on screen returns to its first page. The bottom bar and its places do not swipe. The TV bar stays above the bottom bar while the paired TV plays.

| Screen | What it does |
| --- | --- |
| Library | The titles you added yourself, or everything in TorBox, as chosen in Settings. Continue Watching at the top, then a poster for each movie and show. Filter by movies, shows, genre, year, theme, rating, language, watched, or titles without details. A watched title is darker, with a tick in the accent colour. Search, and sort by name, date added or size. Pull down to refresh. Recently added and Folders have their own places. |
| Folder | Video files as they are in TorBox, with the title, season and episode from The Movie Database where known, or else a tidy name, and their quality, size and progress. The original file name is one tap away. |
| Player | Full-screen video with play/pause, 10-second skips, a scrub bar, audio and subtitle menus, and the TV icon. |
| Remote | For the TV, or another iPhone or iPad. Replaces the player after handoff: title, live position, play/pause, skip, scrub, tracks, volume, Stop, and a button that says where the video plays and moves it. Swipe down to close it; the video plays on. |
| Settings | A place of its own, under More in the bottom bar: TorBox key, paired TV, key for The Movie Database, Stremio addons, name of your wake shortcut, default audio and subtitle languages, clear saved data, share a problem report. A short list opens a page for each, with Appearance for the accent, icon, background and artwork. |

**Title page.** This screen follows the layout of Apple’s TV app: a large picture, the genres, year, age rating, score and a short description, with a Play or Resume button. A show opens at the season and episode you watched last; every season and episode from TorBox and The Movie Database is listed, and an episode not in TorBox opens the stream list. A separate Specials section sits below the episodes, with a length filter beside the season menu, and Specials remain in the season menu too. Each episode shows its first release date below its runtime. The Trailer button is an icon only, with a spoken label, on both the iPhone and the iPad, so it is never clipped. Below are the cast and crew and further details. Touch and hold a play button, episode, season or title card, or hold OK on the TV, to open **TorBox** (the file list, in the same look as the stream list), **Stremio Addons** (the stream list) and the other options: Play from the beginning, watched marks, and everything up to it as watched. A show’s TorBox list starts at the last-watched episode, or the next one when the last was marked watched. For a card, **Play** is at the top, then TorBox, Stremio Addons and the rest; an Explore card keeps the same choices only when the title is in TorBox, and otherwise shows only Stremio Addons. **Change this title** stays in Library cards and the title page only. An episode in Continue Watching also offers **Play from the beginning** first and **Go to show** next.

**Player behaviour.** Controls hide after three seconds. Double-tapping the left or right side skips 10 seconds, with a ripple at each tap and the total shown. A two-finger tap pauses or resumes. Swiping up or down changes the volume on the right and the brightness on the left. Control Centre and the lock screen show the title, episode, series and poster, and control the video. If a file has only DTS or TrueHD audio, the TV icon explains that it can only play on this device. A skip-times option in the player lists the parts found for the current video with their times, or says “No skip times found.”; it is read-only. When a found skip part starts, its button appears; while the controls are hidden, only that skip or Next episode button remains. An episode with a later episode at The Movie Database also shows a Next episode button throughout the video, even without skip times; it hides with the player controls and while a skip part’s own button is showing. At an episode’s credits, Next episode appears only when The Movie Database knows a later episode; otherwise Skip credits appears. The next episode comes from TorBox first, then from addons (the same addon first, else the stream list), carrying the chosen audio and subtitles.

**Watched marks.** Anything can be marked as watched or unwatched, in TorBox or not: a movie, an episode, a season, a show, or everything up to an episode. A show outside TorBox has the tick once every episode that has come out is watched, and loses it when a new one comes out.

**After handoff.** A small bar showing what is on the TV stays visible while you browse. Control Centre, the lock screen and the volume buttons control the TV. Starting another video replaces the one on the TV. If the app is closed and reopened, it reconnects and shows the current position.

**First run.** Enter the TorBox key, see your files, and start watching. TV pairing is offered the first time you tap the TV icon.

**Stremio addons.** Settings has a Stremio addons row where add-ons are added by address, tested and removed. An add-on’s own name is shown once it answers. The main TV and the devices linked to it, or to one of its profiles, share the same add-ons: whatever was done last with each add-on counts. A title that is not in TorBox shows **Play** in place of “Not in TorBox” when any add-on is added. The list fills as each add-on answers. At its top are two filters in the look of the Library’s: debrid service and add-on, remembered for every title. Play opens the title’s streams, each with its title, quality, seeders, size, languages and add-on; the languages sit right of the peers, at most three then a count, and a subtitle icon shows when the add-on gives a `videoHash`. A chosen stream is added to TorBox: a cached one is ready at once, and an uncached one is queued, started and waited for. The stream list, the TorBox file list and the “Adding to Torbox, please wait.” screen are dark when opened from a title’s page or the player, and follow the device’s setting everywhere else. Where a video came from an addon, its title number, season, episode and the addon’s name are kept with the video, so skip times and the next episode can be found without it being in the library. Addresses, streams and titles are never logged.

Torrentio, set up with a TorBox key, answers only debrid links of the form `resolve/torbox/<key>/<hash>/<name>/<index>/<file>`, with no info hash of its own. AirTV reads the hash and file index from that link, so those streams can be added to TorBox like any other torrent. An add-on’s error videos are recognised and shown as a message. From version 15.1, any other link plays directly (D23): the debrid key stays in the add-on, nothing is added to TorBox, and the link is followed again each time the video starts because debrid links expire. On the iPad and iPhone the only play mark on an Explore card is the one at the top right of the picture, shown when the title is in TorBox; the card opens the title’s page, where Play is offered.

## TV app

The TV app plays the video itself and keeps its own watch positions. From build 0.15 it tells Trakt by itself what is watched on it. Marks by hand stay in AirTV, and from this version also add a play to the TV’s Trakt account at the time they were made; the iPad or iPhone waits for the TV so the play is not added twice.

| Screen | What it does |
| --- | --- |
| Ready | Once your iPad or iPhone has sent the library: Continue Watching, Recently added, TV shows, Movies and other videos, with a page for each title. Before that, it shows that the TV is ready to receive a video. **Refresh** asks the paired device to refresh and clears the fetched lists; without one, it says to connect the iPad or iPhone. With Stremio addons added, a title that is not in TorBox can be played through them, and the addons page adds, tests and removes them on the TV too. |
| Pairing | Shows a six-digit code to enter on the iPad. Needed once per device. |
| Player | Full-screen video. OK pauses, left and right skip 10 seconds, up opens the panel with audio, subtitles and the skip-times list, Back leaves. When a skip part is on screen and the panel is hidden, only its skip or Next episode button remains. An episode with a later episode at The Movie Database shows a Next episode button throughout, even without skip times, hidden with the panel. |
| Error | Says what went wrong in one sentence, with Try again and Back. |

**Handoff.** A new video replaces the current one after saving its position. The title and the app’s icon, large, appear at once, so the TV never looks frozen.

**Without the iPad.** Playback continues if the iPad sleeps, leaves the network or closes the app. The TV remote always works.

**Local library.** A button on the first page chooses between the titles you added yourself and everything in TorBox. The TV shares the first list with the devices linked to it, and a title can be added or removed on any of them.

**Profiles.** The TV can have several, each with its own libraries, history, sign-ins, look and linked devices. With one, nothing about it is asked. With more, AirTV asks who is watching each time it starts, and a video that is handed over changes the TV to the profile of the device it came from. The Apple TV does the same.

**Finishing.** A video counts as watched at 90% and leaves Continue Watching. Playing more than 60 seconds of it again brings it back, at the new place. A Play next button then offers the next episode of a show, or the next file in the folder. From build 0.16, both players also have a button to skip a recap, intro, preview or credits, with times from the video’s own chapter names, TheIntroDB, SkipDB and IntroDB. For an episode with a later episode at The Movie Database, a Next episode button also shows throughout the video, even without skip times, hiding with the player controls; it uses the same route as the credits button. During the credits of an episode it says Next episode when The Movie Database lists a later episode, and plays the next one in your library, whichever folder it is in, or through an addon when it is not in TorBox; without a later episode it says Skip credits. Nothing starts automatically in the first release.

## Apple TV app

The Apple TV app has the same features as the TV app, and looks like it. It is built from the same code as the iPad and iPhone app, apart from its screens and its side of the connection, so it plays with mpv and needs no other sound or subtitles than the iPad does.

- **Installing.** It is unsigned and installed with atvloadly, with a free Apple account. That lasts 7 days and is renewed by the computer that atvloadly runs on.
- **Storage.** An Apple TV can clear an app’s files. Keys and pairings are in its Keychain; the rest comes back from TorBox and from the main iPad or iPhone.
- **Opening it.** AirTV can be reached only while it is on screen. The iPad and iPhone can switch the Apple TV on and open AirTV with Apple’s own remote control protocol, which Apple does not publish and can change.

- **If it closes by itself,** Settings shows Last crash the next time. tvOS shows its own crash reports to nobody without a Mac.

### Several TVs and a main TV

Each iPad and iPhone can be paired with several TVs and has one main TV. It connects to that one by itself. Watch history and Continue Watching are kept in step with the main TV only. Another TV can be chosen from the TV button for a while, and only the videos sent there from this device come back into its history.

## Older iPads

Both versions aim for the same AirTV. Where an old iPad cannot keep up, a smooth page or a steady video comes before the look.

- **iPadOS 16,** for the first 12.9-inch iPad Pro. It has every place and feature of the main app, apart from translating foreign titles. Glass becomes a plain blur. UIKit draws the posters, because SwiftUI built each one from nothing and about a third of the pictures came late while scrolling. Picture in picture is a window that AirTV fills itself, without pause and skip, because iPadOS’s own stayed empty.
- **iOS 12,** for the first iPad Air. Its screens are simpler and made with UIKit: Library, Explore, Folders and Settings. VLC plays the video through Apple’s decoder. It has the library, Explore, add-ons, Trakt, the TV and its remote, and import and export. It does not have YouTube, Twitch, control between iPhones and iPads, picture in picture, or switching on an Apple TV.
- **Few things at once.** On iOS 12 quick skips become one, and the video is let go when the iPad sleeps. The screens behind the player rest.

## Trakt

AirTV keeps its own watch history and Trakt’s in step, both ways, much as Infuse does. You chose this on 25 Dec 2026.

- **Signing in.** You create a free app on Trakt’s developer site and enter its Client ID in Settings, then approve AirTV on Trakt’s site with a short code. Each iPad and iPhone signs in by itself. From build 0.15 the TV has its own sign-in too, which you approve once from the iPad or iPhone. Without it, its watching reaches Trakt through them, with the right date.
- **Watch history.** Finishing a movie or episode adds a play to Trakt. Finishing it again adds another one, as long as multiple plays are allowed in Trakt’s own settings. Otherwise Trakt replaces the older play. From build 0.14, Trakt also shows what is playing now.
- **Rewatching.** AirTV decides by itself what is in Continue Watching, and the newest action wins. If you start something again after you finished it, it goes on the shelf, even though Trakt counts it as watched. Trakt’s own rewatch progress is for its paying members, so its site can keep showing the show as finished. Whether Up Next lists a show you rewatch is up to Trakt.
- **From Trakt.** What you watched in other apps is marked in AirTV, videos you left partway appear in Continue Watching with their place, and Trakt’s Up Next list decides the next episode of each show there, also while you rewatch it. When the last episode you watched or marked is an earlier one, the show carries on after that one instead. That also holds for shows that Up Next lacks: finished ones that you start again, and ones with a later episode left partway. When you have watched everything that is out, the next episode is there with its release date. A next episode that is not in TorBox opens in the same way as with the player’s Next episode button.
- **Marking as watched by hand** adds a play to Trakt with the current date and time, on the iPad, iPhone and TV, also for a video that is not in the library when its title is known. **Marking as unwatched** changes AirTV only; AirTV never removes plays from Trakt.
- **Only titles found in The Movie Database** are added to your history, by their number there. From build 0.16, AirTV also looks up names in Trakt that The Movie Database did not match. File names and links are never sent.

**Moving between devices.** A video counts as one viewing, however often it moves. The device on which it ends adds the play, and the others wait before they step in.

## Implementation outline

The functional spec will fix exact versions, messages and file structure. This section sets the approach.

| Part | Approach |
| --- | --- |
| iOS app | Swift and SwiftUI, iOS and iPadOS 27 only, one app for both devices |
| Apple TV app | A second target of the iOS project, with the same rules, services and player |
| iPadOS 16 app | Made from the iOS app’s code by a script, with stand-ins for what came later |
| iOS 12 app | UIKit and VLC, with the rules copied from the iOS app by a script |
| iOS playback | mpv through a build of MPVKit that draws into Apple’s video layer, with hardware decoding |
| iOS storage | A small local database for the file list and positions; keys in the Keychain |
| TV app | A webOS web app in TypeScript, using the TV’s own video player |
| TV service | A small background service that ships with the TV app. It receives handoffs, stores the key and refreshes links. webOS 22 runs services on [Node.js 12](https://webostv.developer.lge.com/develop/guides/js-service-basics). |

### TorBox

- **Browsing.** The app reads the file list from the TorBox API and builds the folder view from it. The list already contains the IDs that handoff needs.
- **Adding a stream from an add-on.** A torrent is checked with `checkcached`. A cached one is added with `add_only_if_cached=true` and played at once. An uncached one is added with `as_queued=true`, started, and waited for until TorBox has its video. A torrent already in the account is used again by its hash. Add-on addresses and stream links are never logged.
- **Freshness.** TorBox [updates that list every 10 minutes unless asked for a fresh copy](https://api-docs.torbox.app/docs/torrents). Pulling to refresh asks for one; normal use does not.
- **Links.** A direct link [stays open for three hours for starting a download](https://api-docs.torbox.app/docs/torrents). AirTV reuses it when you skip around, and replaces it if TorBox refuses it.

### Connecting to the TV

- **Finding it.** While AirTV is open on the TV, it announces itself on the home network and appears by name in the iPad’s TV list. The iPad saves its network address and updates it if it changes. Typing the address in is a fallback.
- **Opening the app.** The iPad uses LG’s network remote connection, which shows a permission prompt on the TV the first time. If the Dixon TV refuses it, the background service starts with the TV instead, using its root access.
- **Talking to it.** A two-way encrypted connection carries commands to the TV and its position back, about once a second.
- **Starting in the right place.** LG’s player accepts [a start position before it loads the video](https://webostv.developer.lge.com/develop/guides/resuming-media-with-mediaoption), which avoids buffering the beginning first.

**Waking it.** When the TV is off, tapping it makes AirTV send itself a silent notification. A one-time automation in Shortcuts answers it by running your MagicPacket wake shortcut, without Shortcuts opening. The video keeps playing while the TV comes on, the TV app opens and the TV’s video starts. If the notification method does not work, AirTV opens Shortcuts briefly to run the shortcut by name. If no shortcut is set, or the TV does not come on, AirTV asks you to switch it on.

### Security

- The TorBox key goes only to TorBox and to the paired TV over the encrypted connection.
- The iPad remembers the TV’s identity at pairing and refuses a different device at the same address.
- Keys and direct links never appear in logs or error messages.
- An exported settings file is the one place where the keys are readable. It is only made when you ask for it, after a warning (D25).

### Building and installing without a Mac

- **iOS, iPadOS 16, iOS 12 and Apple TV apps.** GitHub builds them on hosted Macs with the Xcode that each needs. The iOS one that [includes Xcode 27](https://github.blog/changelog/2026-10-15-xcode-27-runner-image-generally-available/) and produces an installable app file. A tool on your own computer signs and installs it, as set out in D6.
- **TV app.** GitHub builds it on Linux. It installs on the TV over the same SSH access you already use.
- **Checking.** Each iOS build also tests the rules. Screens are tested by you on the devices, because the simulator hangs GitHub’s Macs. The iOS 12 app is the exception: it is used on a simulated iPad before you get it, at your request.
- **Finding faults.** There is no live debugging without a Mac. The app keeps a short log, with keys and links removed, that you can share from Settings.
- **Secrets.** The TorBox key is typed into the app and never stored in GitHub. Stremio add-on addresses are kept in the keychain of the device and in the TV’s database, and never in the log.

## Playback formats

The iPad and iPhone column is for iOS 27. The first iPad Air on iOS 12 plays H.264 and HEVC up to 1080p smoothly, and not 4K HEVC. The TV column is for the LG TV; the Apple TV plays with the same engine as the iPad. It is based on [LG’s list for webOS 22](https://webostv.developer.lge.com/develop/specifications/video-audio-220). Dixon publishes no list of its own. One file has been tested on the TV so far: a 1080p 10-bit HEVC MKV with AAC 5.1, which played.

| Format | iPad and iPhone | TV |
| --- | --- | --- |
| H.264, HEVC | Yes | Yes |
| AV1, VP9 | Yes, but may use more battery on older devices | Expected; test |
| AAC, MP3, Dolby Digital, Dolby Digital Plus | Yes | Yes |
| DTS, TrueHD | Yes | Off by design |
| Text subtitles (SRT) | Yes | Yes |
| Styled subtitles (ASS) | Yes | Test; styling may be lost |
| Image subtitles (PGS) | Yes | No |
| Dolby Vision in MKV | Plays; colours to be tested | [Dolby Vision data is ignored](https://github.com/kewe87/webos22-mkv-dolbyvision); some files may show wrong colours |

When the chosen audio track is DTS or TrueHD, handoff switches to a supported track in the same language, then to any supported track. If there is none, handoff is refused with an explanation.

## Speed targets

These are proposed targets, not measurements. They assume a good home connection and will be checked on your devices.

| Action | Target |
| --- | --- |
| Any tap shows a response | Under 0.1 seconds |
| Library appears from saved data | Under 1 second from opening the app |
| Video starts on the iPad | Under 3 seconds |
| Handoff, AirTV already open on the TV | Under 4 seconds |
| Handoff, AirTV closed on the TV | Under 8 seconds |
| Remote command takes effect on the TV | Under 0.3 seconds |
| Position after handoff | Within 2 seconds of where you were |

## Risks and build order

The Dixon TV is the biggest unknown, so it is tested before any screens are built.

| Risk | Early test | Fallback |
| --- | --- | --- |
| The TV refuses LG’s network remote connection | Pair and open an app from a computer | Background service starts with the TV |
| Embedded subtitles do not appear | Play an MKV with SRT tracks in a test page | Separate SRT files only |
| The TV starts at the wrong position | Open a TorBox link one hour in | Start, then skip to the position |
| The notification does not run the wake shortcut while a video plays | Run it from the first iPad build after 10 minutes, then overnight | Open Shortcuts briefly to run it, then ask you to switch the TV on |
| Free Apple account limits | None needed | Renew the app every 7 days, or pay US$99 a year |
| A GitHub build does not install or run on iOS 27 | Build and install a tiny app that plays one MKV with mpv | Try SideStore, then a rented cloud Mac or a paid account |
| mpv cannot draw in picture in picture, which needs Apple’s own video layer | Build 0.5 handed mpv’s frames to that layer and took 4 seconds to switch. Build 0.6 has mpv draw into that layer all the time. | Pausing when you leave |

**Build order**

1. Early tests from the table above, on the TV and with a first GitHub build on the iPad
2. TV player and background service
3. iPad and iPhone library and player
4. Pairing, handoff and remote control
5. Polish, accessibility and speed checks
6. Movies and shows with posters, added in version 3.0, then Explore and the app icon, added in version 4.0. Then Trakt, added in version 9.0. Later: faster downloads on the iPad, AirPlay in chunks, then family videos

### First TV test, 25 Dec 2026

The connection to the TV works. This test left playback and waking open.

| Check | Result |
| --- | --- |
| LG’s network remote connection | Works, on secure port 3001 |
| Opening the app over the network | Works |
| Background service | Runs on Node.js 12.21.0, and keeps running after the app closes |
| Automatic discovery | Possible |
| Playing an MKV from a TorBox link | Failed both times, with AirTV open and closed |
| Start position, subtitles, sound and start time | Not tested, because nothing played |
| Direct wake after 1 minute in standby | Failed |

**Playback.** The likely cause is that the test told the TV the file was an MKV. Another developer reports that [webOS refuses that label but plays the same file without it](https://github.com/iqui27/NuvioTVSmart-legacy-webos/blob/legacy-tv/LEGACY-WEBOS.md). The second test checks this on your TV, and also checks the link itself.

**Waking.** The MagicPacket app on your iPhone wakes the TV after about 30 seconds off, using the same hardware address and port 9. [It can signal one address or the whole network](https://magicpacket.somenkov.ru/en/). The second test compares both.

### Second TV test, 25 Dec 2026

MKV playback works. Only the network-wide signal wakes the TV. Times come from a single run each.

| Check | Result |
| --- | --- |
| MKV labelled as MKV | Refused every time, so this was the fault in the first test |
| MKV labelled as MP4, with a start position | Your video started after 5.3 seconds and played steadily from the right place |
| MKV with no label, then a skip | Your video started after 2.9 seconds, but moved on only 1 second in the next 6 |
| Handoff with AirTV closed | Playing after 7.6 seconds, against a target of 8 |
| Picture and sound | Good, on a 1.66 GB HEVC file with AAC sound |
| Embedded text subtitles | Work on the sample clip, including changing track |
| Subtitles in your video | Did not appear. The only subtitle track found was an image one (PGS), which the TV app does not support (D3). |
| Direct wake after 2 minutes in standby | Failed. The PC could not find the sleeping TV on the network. |
| Network-wide wake | Worked |

**Playback method.** AirTV labels every file as MP4 and passes the start position with it. The skip method is the fallback. The TV first reports position 0 with this method, so AirTV must wait for a real position before showing it on the iPad.

**Speed.** With AirTV open, 5.3 seconds misses the 4-second target. The target stays for now, and start time is measured again when the TV player is built.

## Version history

Drafts are numbered 0.1, 0.2 and so on. Your approval makes the document 1.0, and the functional spec is written against that version. After that, small changes add 0.1 and changes to what the apps do add 1.0. Every version gets a row here, newest first, and rows are never edited or removed.

| Version | Date | What changed | Reason | Decisions affected |
| --- | --- | --- | --- | --- |
| 15.11 | 2 Jan 2027 | The apps for iPadOS 16 and iOS 12, marking titles outside TorBox as watched, one version number, and the Apple TV’s Last crash. Brought up to date for the handover. D27 to D31 added. | You asked for them on 29 Dec, and for the handover on 2 Jan | D27 to D31 |
| 15.10 | 29 Dec 2026 | The cards of every list are light in light mode. | Your notes on build 0.38 | None |
| 15.9 | 29 Dec 2026 | The lists of streams and files have the wallpaper of the places, and the lists of filters fade in. | Your notes on build 0.37 | None |
| 15.8 | 29 Dec 2026 | The bottom bar takes the colours of the wallpaper, pages end above it, and the lists of streams and files share one frosted look. | Your notes on build 0.36 | None |
| 15.7 | 29 Dec 2026 | Page titles and filters have the colour of Continue Watching, and the iPhone’s title bar keeps its mode while scrolling. YouTube pauses in other places. | Your notes on build 0.35 | None |
| 15.6 | 29 Dec 2026 | One row of buttons, Settings, More and Twitch on the TVs, with the followed live channels or an app of your choice. | Your notes on build 0.34 |
| 15.5 | 29 Dec 2026 | YouTube’s desktop site and a button for picture in picture on YouTube’s page. | Your notes on build 0.34 |
| 15.4 | 29 Dec 2026 | iPhones and iPads also control what plays on YouTube’s page on each other. | Your notes on build 0.34 | D19 |
| 15.3 | 29 Dec 2026 | Export and import of settings on the iPad and iPhone, as a text file that can be edited. The TVs get what is imported from the linked device. D25 and D26 added. | You asked for it, and for a file that you can edit | D25, D26 |
| 15.2 | 29 Dec 2026 | A movie or episode keeps its place across sources, 10 seconds earlier in another one. Devices linked to the same TV and profile share their add-ons. | Your notes on build 0.34 | D18, D21 |
| 15.1 | 29 Dec 2026 | Add-ons’ own links play, also with Real-Debrid. The stream list fills as add-ons answer and has two filters. D23 added, D18 extended. | You chose it after the stream provider investigation, and asked for the filters | D18, D23 |
| 15.0 | 29 Dec 2026 | Profiles on the TVs, each with its own data and linked devices. Control between iPhones and iPads goes by profile. D21 and D22 added. | You asked for it | D21, D22 |
| 14.4 | 29 Dec 2026 | A local library of titles that you add yourself, beside the TorBox library and shown first. A main TV and its devices share it. D20 added. | You asked for it | D20 |
| 14.3 | 28 Dec 2026 | YouTube and Twitch have their own places in the bottom bar, each with a switch in Settings that is off at first. While either is on, Watching is under More. The TVs show their YouTube button only while YouTube is on. | You asked for it after testing build 0.29 | None |
| 14.2 | 28 Dec 2026 | The iPad and iPhone show, control and take over what plays on each other, and move videos between themselves and the TV. D19 added, D11 extended. | You asked for it after testing it in build 0.26 | See D19 |
| 14.1 | 28 Dec 2026 | On the iPad, titles are in line with the content below them, and titles and buttons are lower in the top bar. The iPhone already had both. The watched tick has a frosted border on the iPad, iPhone and Apple TV. | Your notes on build 0.22 | None |
| 14.0 | 28 Dec 2026 | An app for Apple TV 4K. Several paired TVs with one main TV, a TV button to change the connected one, and watch history only with the main TV. | You asked for the Apple TV app, and for the main TV and its menu | None |
| 13.5 | 28 Dec 2026 | The frosting of the top bar ends a little lower, and Continue Watching is closer to the Library title, on the iPad and iPhone only. | Your notes on build 0.21 | None |
| 13.4 | 28 Dec 2026 | Providers in Explore, on the iPad, iPhone and TV: the TV shows and movies of one streaming service or broadcaster. | You asked for it | None |
| 13.3 | 28 Dec 2026 | A clearer top bar, larger titles that are never cut off, and a white border around the watched tick on the iPad and iPhone. | Your notes on build 0.19 | None |
| 13.2 | 28 Dec 2026 | The top bar and the filters exchange their frosting, and every page has the new top bar. Titles stay put while scrolling. No glow behind text. The lists of files and streams open at full height. | Your notes on builds 0.17 and 0.18 | None |
| 13.1 | 28 Dec 2026 | The bottom bar has four items: Library, Explore, Watching and More, which opens Recently added, Folders and Settings. One drag reaches each of them. | You asked for it for both the iPad and the iPhone | None |
| 13.0 | 28 Dec 2026 | The Liquid Glass design: wallpaper with three depths of frosting, an accent that can match it, an icon in each colour, Set AirTV Background in Shortcuts, titles over their own frosted picture, Settings in pages, and the same look on the TV. | You accepted the proposal, asked for the TV in the same update, and chose the top bar in Habiti | None |
| 12.11 | 28 Dec 2026 | Continue Watching also has next episodes that are not out yet, with their release date. | You asked for it after testing version 12.10 | None |
| 12.10 | 28 Dec 2026 | The override also covers shows that are not in Up Next. | You asked for it after testing version 12.7 | None |
| 12.7 | 28 Dec 2026 | An earlier episode that was watched or marked last overrides Up Next, from Trakt’s watch history, so that every device agrees. | Your notes after testing Up Next | None |
| 12.6 | 28 Dec 2026 | Trakt’s Up Next list decides the next episode of each show in Continue Watching, also for shows being rewatched and for episodes that are not in TorBox. | You approved it after comparing AirTV with Trakt’s own shelf | None |
| 12.5 | 28 Dec 2026 | Continue Watching shows the next episode of a show after an episode is played on Trakt, whichever device watched it, as Trakt’s own shelf does; it is not sent back to Trakt as a place. | Your question about the next episode not showing after a Trakt play | None |
| 12.4 | 28 Dec 2026 | Explore title cards on the iPad and iPhone are all the same size again, with the name up to three lines and the details directly below it, leaving blank space below shorter names. A Next episode button shows for an episode throughout the video whenever The Movie Database lists a later episode, even without skip times, hiding with the player controls. | Your notes after testing the Stremio build | D9: the Explore card layout with a reserved three-line text block |
| 12.3 | 27 Dec 2026 | A Liquid Glass bottom bar with all six places on the iPad and iPhone, Settings as a place, and the iPhone search field above it. Pulling down refreshes Trakt and checks the TV. TorBox and Stremio Addons in the play button, card and episode menus with the agreed order, and TorBox file lists for the current or next episode. Icon-only Remote and Trailer buttons. Explore cards with up to three lines and the details directly below the last line, with no blank lines and differing heights. The addon stream list and wait screen are always white on black. Skip times for every video, a read-only skip-times option, only the skip button while the controls are hidden, and Next episode decided by The Movie Database, from TorBox then addons, carrying audio and subtitles. Manual marks add a Trakt play at the current time. The TV has Refresh on Library and Explore, the same menus, the skip-times option and Next episode. | Your notes after testing the Stremio build | D9: the bottom bar, card layout and always-dark wait screen; D18: addon provenance for skip times and next episode |
| 12.2 | 27 Dec 2026 | The add-on wait screen follows the device’s light or dark mode on the iPad. An episode in Continue Watching offers **Go to show**, above Browse TorBox files. Every season and episode is listed, with a separate Specials section and a length filter beside the season menu. Episodes show their first release date. Explore cards are all one size. Streams show their languages and a subtitle icon when the add-on knows it. | Your notes after testing the Stremio build | D9: the light-mode wait screen and Explore card sizes; D18: every season, Specials, languages and subtitles |
| 12.1 | 26 Dec 2026 | Streams from an add-on set up with a TorBox key are read from its resolve links, so they are no longer shown as empty. Explore cards keep one play mark, at the top right of the picture. On the TV, Play comes first and Back is on its right. | Your notes after testing the first build | None |
| 12.0 | 26 Dec 2026 | Read-only Stremio add-ons: add, test and remove an add-on in both apps, sync it to the TV, and play a title that is not in TorBox through its streams. TorBox calls to add cached and uncached torrents. | You asked for read-only Stremio addon support | D18 added |
| 11.0 | 25 Dec 2026 | Buttons to skip intros and credits, Next episode across folders, more lists in Explore, and Trakt as a second place to look titles up, in build 0.16. | Your notes after testing build 0.14 | D12: Play next follows the show’s episodes instead of the folder. It still needs a tap. |
| 10.0 | 25 Dec 2026 | The TV tells Trakt by itself, and a video that moves between devices counts once. | You asked for it and approved the plan | The TV gets its own Trakt sign-in |
| 9.1 | 25 Dec 2026 | Trakt shows what is playing now, in build 0.14. | You asked for it, as in Infuse | None |
| 9.0 | 25 Dec 2026 | Trakt is part of the app, in build 0.13. | You asked for it to follow build 0.12 | Trakt moves into the first release. It replaces S7. |
| 8.0 | 25 Dec 2026 | Names from The Movie Database everywhere, more filters, clearer watched marks, similar names grouped, clear glass in the player, and the icon as the TV’s loading screen. Trakt sync planned. | Your list after testing build 0.11, and your choice of two-way Trakt sync | Trakt moves from after the first release to build 0.13 |
| 7.0 | 25 Dec 2026 | Episodes, seasons and title cards have a menu to browse files and mark them as watched, on the iPad, iPhone and TV | Your request after testing build 0.8 | None |
| 6.0 | 25 Dec 2026 | A new video on the iPad replaces the one on the TV. Control Centre and the lock screen show the title, episode, series and poster. Watched videos can return to Continue Watching. | Your second list from testing, for build 0.11 | None |
| 5.1 | 25 Dec 2026 | Seasons of one show that carry on in later years share a card | Your answer about shows with a year for each season | D17 changed |
| 5.0 | 25 Dec 2026 | Titles are matched by part of their name and in other languages, similar names are grouped, and different years stay apart. A title can be changed from its card. Moving between the app and picture in picture is confirmed to be seamless in build 0.8. | Your notes from testing build 0.8 | D17 changed |
| 4.0 | 25 Dec 2026 | Explore moves from planned to built: browsing and searching The Movie Database on the iPad, iPhone and TV. An app icon is added: an amber play symbol on a light or dark background. Trackers stay left out. | Your request while testing build 0.8. The number goes up by 1.0 because what the app does changes. | None |
| 3.7 | 25 Dec 2026 | Planned features: the Family page is dropped. One press of Play adds a family video and starts it when ready. The family list can point to details in The Movie Database, and the privacy reason against that is removed. | Your decision. The videos are mostly performances, some already public, and your uncle has used The Movie Database for this before. | None; D10 stays as it is |
| 3.6 | 25 Dec 2026 | Planned features: a Family page with title cards and one press to play, using details from the family list | Your uncle plans to add details to the videos, and typing is slow for your parents | None yet; D10 to be looked at again |
| 3.5 | 25 Dec 2026 | Planned features: a family site with one private list, which AirTV can search and add to TorBox from | Your idea of a site that holds only your uncle’s videos | None |
| 3.4 | 25 Dec 2026 | Planned features: searching the family list by hand, and adding a magnet link or torrent file to TorBox. A manual search of general trackers is left out. | Your question about a manual tracker search | None |
| 3.3 | 25 Dec 2026 | Planned features: Explore plays titles you already have, family videos arrive through a private feed or a bulk import, and public domain titles have no source for now. Tracker search and Stremio add-ons are left out. | Your notes on the Internet Archive, trackers, Stremio and the thousands of family torrents | None |
| 3.2 | 25 Dec 2026 | Public domain films and shows added to the planned Explore page | Your request for older films and shows for your parents | None |
| 3.1 | 25 Dec 2026 | Explore and family videos described under Later, in place of discovering titles from an undecided link source. Tracker searches are left out. | Your question about an Explore page | None |
| 3.0 | 25 Dec 2026 | The library shows one card for each movie or show, with a page for each title, on the iPad, iPhone and TV. Details come from The Movie Database. | Your request after testing the TV button, and your answers about which file plays | D2 and D5 changed; D17 added |
| 2.1 | 25 Dec 2026 | Picture in picture shows the same picture as the player, so nothing has to switch. This uses a build of MPVKit made for it. | Your test of build 0.5 (16): 4 seconds to switch and washed-out HDR | D13, how it works only |
| 2.0 | 25 Dec 2026 | Player gestures, Control Centre and picture in picture join the first release; title cards added to Later | Your notes from testing the library and player | D13 changed |
| 1.1 | 25 Dec 2026 | The iPad keeps playing while the TV wakes; a notification runs the wake shortcut, with opening Shortcuts as the backup | Your review of the functional spec (R5) | D16 method refined |
| 1.0 | 25 Dec 2026 | Approved, with no changes to the design | Your approval of version 0.8 | None |
| 0.8 | 25 Dec 2026 | AirTV wakes the TV through your existing MagicPacket shortcut; Settings, wake risk and test updated | Your decision on D16 | D16 accepted; D4 changed |
| 0.7 | 25 Dec 2026 | Second TV test results added; playback method chosen; wake options added | Second TV test: MKV playback works, direct wake does not | D16 raised, to replace D4 |
| 0.6 | 25 Dec 2026 | Mockups approved; first TV test results added; second TV test prepared for playback and waking | Mockup review; the video did not play in the first TV test | None |
| 0.5 | 25 Dec 2026 | Screen mockups added; TV test prepared, results pending | D8 and D9 accepted | None |
| 0.4 | 25 Dec 2026 | Remaining decisions recorded; autoplay added to Later; library wording clarified | Review of version 0.3 | D8 to D15 accepted |
| 0.3 | 25 Dec 2026 | Install method and code visibility settled; remaining questions and smaller defaults added | Review of version 0.2 | D6 accepted; D7 changed from private to public; D8 to D15 raised |
| 0.2 | 25 Dec 2026 | Automatic TV discovery; building through GitHub without a Mac; problem report in Settings; title discovery moved from Not planned to Later | Review of version 0.1; no Mac available | D1 to D5 accepted; D6 and D7 raised |
| 0.1 | 25 Dec 2026 | First draft | Start of the project | D1 to D5 raised |

### Decisions already made

| ID | Decision | Date |
| --- | --- | --- |
| S1 | Personal use only | 25 Dec 2026 |
| S2 | Built without a paid Apple Developer account for now | 25 Dec 2026 |
| S3 | The TV app plays the video itself | 25 Dec 2026 |
| S4 | Browse through the TorBox API, shown as folders | 25 Dec 2026 |
| S5 | DTS is off on the TV | 25 Dec 2026 |
| S6 | AirPlay is parked; when built, it works in chunks | 25 Dec 2026 |
| S7 | Trakt comes after the first release. Replaced on 25 Dec 2026: Trakt is in build 0.13, with sync in both directions. | 25 Dec 2026 |
| S8 | Both apps are built through GitHub, without a Mac | 25 Dec 2026 |
