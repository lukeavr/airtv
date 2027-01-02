# AirTV functional spec

2 Jan 2027 · @Luke

**Version 15.13 (1.0 approved)**

This spec sets out exactly what AirTV does and how it is built. It is written against version 15.11 of the [AirTV design document](AirTV%20design%20document.md). You approved version 1.0 on 25 Dec 2026, and the build follows it.

**What it describes.** Version 1.50 of every app. On 2 Jan 2027 the branch `main` held 0.40 (Apple TV 0.12, LG TV 0.16.0). Two parts were built but not merged, and waited for your test:

- Marking what is not in TorBox as watched: [pull request 13](https://github.com/lukeavr/airtv/pull/13)
- The iOS 12 app: [pull request 9](https://github.com/lukeavr/airtv/pull/9)

Unless a section says otherwise, “iPad and iPhone” means the app for iOS 27. What differs on older iPads is under [Older iPads](#older-ipads).

## Points to review

These are the places where writing the detail forced a choice about how AirTV behaves. You reviewed all five on 25 Dec 2026: R1 to R4 stand as recommended, and R5 is your change.

| ID | Question | Used in this spec | Why |
| --- | --- | --- | --- |
| R1 | What if a video only has image subtitles, like the one you tested? | Hand off anyway, and say on the iPad that its subtitles cannot show on the TV | Stopping the handoff would be worse, and the message explains why they are missing |
| R2 | Does a video on its own in a download need a folder? | No. It appears directly in the Library list | It saves a tap for every single-file download |
| R3 | What if the start time stays above 4 seconds with AirTV open? | Release it if it is under 8 seconds, and report the measured time | Your test took 5.3 seconds, and much of the wait may be the TV and TorBox rather than AirTV |
| R4 | What about Dolby Vision files that rely on Dolby Vision data for their colours? | Ask before handing off: **Play anyway** or **Keep playing here** | The TV ignores that data, so skin and sky can look green or purple |
| R5 | What happens to the iPad video while the TV wakes? | It keeps playing until the TV’s video starts | Your choice: the move to the TV should be as seamless as possible |

Pairing takes two short steps the first time: the TV asks you to allow the connection, then shows a six-digit code. The first is LG’s own prompt and cannot be skipped.

## Parts and versions

| Part | Identifier | Built with |
| --- | --- | --- |
| iOS and iPadOS app | `app.airtv.ios`, link scheme `airtv` | Swift and SwiftUI, Xcode 27, minimum iOS and iPadOS 27.0 |
| iPadOS 16 app | The same as the iOS app | Made from `ios/` by `ipados16/prepare.py` at each build. Xcode 26, minimum 16.6. [swift-perception](https://github.com/pointfreeco/swift-perception) 2.0.11 in place of Observation |
| iOS 12 app | `app.airtv.ios12` | Swift and UIKit, Xcode 16.4, minimum 12.2, 64-bit only. Rules copied from `ios/` by `ios12/prepare.py`. VideoLAN’s MobileVLCKit 3.7.4 |
| Apple TV app | `app.airtv.tv` | A second target in `ios/project.yml`. Swift and SwiftUI, minimum tvOS 26.0. The iOS app’s rules, services and player |
| iOS player, also for iPadOS 16 and the Apple TV | Package product `MPVKit` | [Streamyfin’s build of MPVKit](https://github.com/streamyfin/MPVKit), release `1.1.1-av1`, pinned by its checksum. It contains mpv 0.42.0 and FFmpeg 9.1. |
| LG TV app | `app.airtv.tv` | TypeScript, no framework, bundled for Chrome 87 |
| LG TV service | `app.airtv.tv.service` | TypeScript, bundled for Node.js 12.21 |
| Repository | `lukeavr/airtv`, public | Folders `ios`, `ios/AppleTV`, `ipados16`, `ios12` (pull request 9), `tv/app`, `tv/service`, `shared` |

Every app has the same version number from 1.50 on. An app that a version does not change skips it.

The LG TV service uses three packages, all plain JavaScript as [LG requires](https://webostv.developer.lge.com/develop/guides/js-service-basics): `ws` 8.x for the connection, `multicast-dns` 7.x for discovery, and `node-forge` 1.x to create its certificate. Exact versions are fixed in the lock file.

This build has the same mpv as the original MPVKit 1.1.1, plus an output that draws into Apple’s own video layer, which picture in picture needs. It is made for the Streamyfin app, which uses it for the same purpose. Pinning one version keeps it predictable. If it fails its test, the fallback is the original MPVKit 1.1.1, used up to build 0.5. The player sits behind one internal interface so it can be replaced without touching the screens.

### Early tests

Each item below has not been proven yet. It is tested before the screens that depend on it are built, and the fallback is used without a new decision if it fails.

| ID | What is tested | Passes when | Fallback |
| --- | --- | --- | --- |
| T1 | GitHub build installed with Sideloadly | The app opens on the iPad and iPhone, and plays an MKV with MPVKit 1.1.1 | MPVKit 1.0.0, then SideStore |
| T2 | TorBox lists | Torrents, Usenet and web downloads all load with names, sizes and working links | Hide the type that fails and show a message |
| T3 | Wake shortcut | With a video playing in AirTV, its notification runs your shortcut 10 times out of 10, counting repeats. Shortcuts does not appear and the video does not stop. It also wakes the TV after 10 minutes and after a night in standby. | Open Shortcuts briefly to run it, with the sound carrying on. If that fails too, ask you to switch the TV on. |
| T4 | Encrypted connection to the TV service | The iPad connects and recognises the same TV after a restart | None needed for playback tests; without it, the build stops and I bring you options |
| T5 | Finding the TV by name | The TV appears in the list within 5 seconds while AirTV is open on it | Type in the address |
| T6 | TV storage | Pairing and positions survive an AirTV update and a TV restart | Store them in a file in the TV’s root home folder |
| T7 | Choosing audio and subtitle tracks on the TV | The chosen track plays, including in a file that mixes image and text subtitles | See Tracks, under TV app |
| T8 | AV1, VP9, styled subtitles and Dolby Vision on the TV | Each plays with correct picture and sound | The normal failure rule: the iPad keeps playing and explains |
| T9 | Reading the TV’s power state | The TV reports off as soon as it is switched off | Decide by whether the TV answers at all |
| T10 | Holding a loaded video on the TV | The TV loads a video, waits, and starts within 0.3 seconds of the moment asked for | Start as soon as it loads, which can be a few seconds ahead of or behind the iPad |
| T11 | Picture in picture on the iPad | Leaving AirTV and coming back has no break or pause in the sound or picture, with subtitles and the right HDR colours, 10 times out of 10. Build 0.5 failed: 4 seconds each way and washed-out HDR. Build 0.6 uses the mpv build made for it. | If build 0.6 fails too, leaving the app pauses and saves. |
| T12 | Controlling the TV from the lock screen | With the iPad locked and the TV playing, pause, skip and the volume buttons all work on the TV after 10 minutes | The remote screen in AirTV controls the TV, as before |
| T13 | Matching your library | At least 9 in 10 movies and shows find the right title by themselves | Improve the rules with the names that failed. Until then, correct them by hand. |

## TorBox

All calls go to `https://api.torbox.app`. The fields and parameters come from TorBox’s own [JavaScript package](https://www.npmjs.com/package/@torbox/torbox-api), version 9.4. They have not been checked against your account yet (T2).

| Purpose | Call | Notes |
| --- | --- | --- |
| Check the key | `GET /v1/api/user/me` | Run once when the key is entered |
| List torrents | `GET /v1/api/torrents/mylist` | `limit=1000`, then raise `offset` until a page has fewer than 1000 items |
| List Usenet | `GET /v1/api/usenet/mylist` | Same |
| List web downloads | `GET /v1/api/webdl/mylist` | Same |
| Check which torrents are cached | `GET /v1/api/torrents/checkcached` | `hash` repeated, `format=list`; up to 100 hashes at a time |
| Add a torrent | `POST /v1/api/torrents/createtorrent` | Multipart form: `magnet`, `details=true`, and `add_only_if_cached=true` or `as_queued=true` |
| Start a queued torrent | `POST /v1/api/queued/controlqueued` | JSON: `operation=start`, `queued_id` |
| One torrent with its files | `GET /v1/api/torrents/myitem` | `id`; `bypass_cache=true` while waiting for one being added |
| Link to a torrent file | `GET /v1/api/torrents/requestdl` | `token`, `torrent_id`, `file_id` |
| Link to a Usenet file | `GET /v1/api/usenet/requestdl` | `token`, `usenet_id`, `file_id` |
| Link to a web download file | `GET /v1/api/webdl/requestdl` | `token`, `web_id`, `file_id` |

- **Signing in.** The key is sent as `Authorization: Bearer <key>`, except on the link calls, where TorBox requires it in the address as `token`. Those addresses are never logged.
- **Replies.** Every reply has `success`, `error`, `detail` and `data`. A link call returns the link as text in `data`.
- **Time limit.** Each call gives up after 15 seconds.

### Fields used

Every field except the IDs is treated as optional, so one odd item never stops the library loading.

| From | Fields | Used for |
| --- | --- | --- |
| Download | `id`, `name`, `created_at`, `updated_at`, `download_present`, `files` | Folder, date added, whether it is ready |
| File | `id`, `name`, `short_name`, `size`, `mimetype`, `infected`, `zipped` | Path, title, size, filtering |

A file’s permanent ID in AirTV is its type, download ID and file ID, for example `torrent:123:4`.

### When the list refreshes

- **On opening the app** and on returning after more than 10 minutes, AirTV shows the saved list at once and then loads a new one.
- **On pulling down,** it adds `bypass_cache=true` to ask for a fresh copy. This is limited to once every 30 seconds.
- **The three lists load side by side.** If one fails, its saved items stay visible and a message names the list that failed.
- **A download that has gone** is removed only after its list loads fully. Its watch position is kept for 90 days. A watched mark on something that never had a file in TorBox is kept for good.

### Links

- A link is requested when you press play and kept in memory for 2 hours 45 minutes, inside [TorBox’s 3-hour limit](https://api-docs.torbox.app/docs/torrents). It is never saved to disk.
- If a link is refused (code 401, 403, 404 or 410), AirTV requests one new link and carries on from the same position. A second refusal shows an error.

### TorBox errors

[TorBox’s error codes](https://api-docs.torbox.app/docs/errors) are grouped as follows.

| Code from TorBox | What AirTV does |
| --- | --- |
| `BAD_TOKEN`, `NO_AUTH`, `AUTH_ERROR` | Asks for the key again and keeps the saved library |
| `RATE_LIMIT_EXCEEDED` | Waits 60 seconds, then tries once more |
| `ITEM_NOT_FOUND` | Says the file is no longer in TorBox, and refreshes the list |
| `DAILY_BANDWIDTH_LIMIT_EXCEEDED`, `MONTHLY_LIMIT`, `COOLDOWN_LIMIT`, `PLAN_RESTRICTED_FEATURE` | Shows TorBox’s own explanation |
| Codes 500 to 599, or no answer | Tries again after 2 and 5 seconds, then shows an error |
| `DUPLICATE_ITEM` | Uses the torrent already in the account, found by its hash, when a stream from an addon is added |
| `DOWNLOAD_NOT_CACHED` | Says the torrent is not cached in TorBox |
| `BOZO_TORRENT`, `DOWNLOAD_TOO_LARGE`, `MISSING_REQUIRED_OPTION`, `INVALID_HASH`, `MISSING_DATA`, `INVALID_OPTION`, `TOOMANY_OPTIONS`, `TOO_MANY_OPTIONS`, `URL_NOT_ALLOWED`, `BAD_REQUEST`, `DIFF_ISSUE`, `UNSUPPORTED_SITE` | Says TorBox did not take this torrent |

## Library and saved data

### What appears

- A download appears once `download_present` is true and it has at least one visible file.
- **Videos** are files ending in mkv, mp4, m4v, mov, webm, avi, ts, m2ts, mpg, mpeg, wmv or flv.
- **Hidden files** are everything else, files TorBox marks as infected or zipped, and samples. A sample is a video under 300 MB with the separate word “sample” in its name or folder.
- **Show hidden files** in Settings reveals them, except infected files. Files that are not videos appear greyed out and cannot be opened.

### Folders

1. Each download is one folder in the Library. Two downloads with the same name stay separate. Folder names are tidied in the same way as titles.
2. Folders inside it come from the file’s `name`, split at each `/`. A first part that repeats the download’s name is dropped.
3. A download with one visible video and no other visible files appears as that video, not as a folder (R2).
4. A folder’s count includes the videos in its subfolders.

### Tidy titles

The title is made from the file name in this order:

1. Remove the file extension.
2. Replace dots and underscores with spaces, unless the dot sits between two single digits, as in 5.1.
3. If there is a season and episode, such as `S02E05` or `2x05`, show **Show name**, then **S2 E5**, then any episode name before the first technical word.
4. Otherwise, if there is a year from 1900 to next year after the first word, keep the text before the last such year and add the year in brackets.
5. Cut the text at the first technical word: 480p, 720p, 1080p, 2160p, 4K, UHD, BluRay, BDRip, BRRip, WEB, WEBRip, WEB-DL, HDTV, DVDRip, REMUX, HDR, HDR10, DV, x264, x265, H264, H265, HEVC, AVC, AV1, AAC, AC3, EAC3, DDP, DTS, TrueHD, Atmos, 10bit, PROPER, REPACK.
6. Remove empty brackets, a leading group name in square brackets, and spare spaces or dashes at the ends.
7. If nothing is left, show the original file name.

| File name | Title |
| --- | --- |
| `Garden.Route.2019.1080p.BluRay.x265.mkv` | Garden Route (2019) |
| `Family_Holidays_S02E05_The_Beach_720p.mkv` | Family Holidays, S2 E5, The Beach |
| `Drakensberg holiday, part 2.mp4` | Drakensberg holiday, part 2 |

### Sorting and search

- Sort by name (the default), date added or size. The choice is remembered. Names sort naturally, so part 2 comes before part 10.
- Folders come before videos when sorting by name. Otherwise they are mixed.
- Search looks at tidy titles, original file names and folder names, ignoring capitals and accents. Results appear as you type, a moment after the last letter, so that typing stays smooth. The first 200 are shown.
- Recently added is described under Movies and shows.

### Watch positions

| Rule | Value |
| --- | --- |
| Saved | Every 5 seconds while playing, and on pause, skip, stop, close or handoff |
| Appears in Continue Watching | After 60 seconds of a video, until it is watched. A watched video returns once more than 60 seconds of it have been played again, and resumes at the place reached this time. Skips do not count as playing, and the last 10% still counts as watched. |
| Watched | At 90% of its length. It leaves Continue Watching and starts from the beginning next time. Its picture is darkened, with a tick at the top right: in the accent colour on the iPad, iPhone and Apple TV, with a frosted border through which the picture shows, amber with a black border on the LG TV. A show’s poster gets this once every episode you have is watched. For a show that is not in TorBox, that is every episode that has come out, without the specials. |
| Order | Most recently watched first, up to 20 videos |
| Remove or mark by hand | Touch and hold an episode, movie, title card or video, or hold OK on the TV: Mark as watched, Mark as unwatched, Remove from Continue Watching. An episode also has Mark all up to here as watched. An episode in Continue Watching also has **Play from the beginning** and **Go to show**, then **TorBox**, **Stremio Addons** and the rest of the menu; a movie card has **Play from the beginning**, **TorBox**, **Stremio Addons** and the rest. Tapping or holding the season’s name, or holding OK on it on the TV, marks the season or everything up to its end. A title card marks the whole show. A show then carries on after the last episode marked as watched, or at the first one marked as unwatched. Specials are kept apart. What is not in TorBox can be marked in the same places. A season or a show takes every episode that has come out by The Movie Database’s dates, whether or not it is in TorBox; specials outside TorBox are left out of a whole show. If the list of episodes cannot be loaded, AirTV says that not everything was marked. The TV and the iPad share the marks at once while they are connected. A mark as watched also adds a play to Trakt with the current date and time (see Trakt). |

A position record holds the file ID, title, folder, position, length, watched mark, whether it was marked as watched by hand, the time it changed and the device name. When two devices differ, the most recent change wins. Each device compares clocks when it connects, so a wrong clock on the TV does not cause mistakes.

### Where data is kept

| Data | Place |
| --- | --- |
| TorBox key, key for The Movie Database, TV pairing secrets, Stremio addon addresses and their names | iOS Keychain, on this device only |
| File list, positions, settings, local library | Files in the app’s own storage. The Apple TV also keeps the local library in its preferences, up to 300 KB compressed, because it can delete files. The LG TV has it in its database |
| Wallpaper and its frosted copies | Files in the app’s own storage. Choosing Plain deletes them. The TV gets one small blurred copy |
| Links | Memory only |

**Movies and shows.** Matches are kept in one file, and the details of each title in a file of its own, so they never slow down the file list.

**Clear saved data** asks first, then removes everything above and returns to the first screen. Files in TorBox are never changed. AirTV has no delete feature.

## Movies and shows

The library shows one card for each movie or show, however many files belong to it (D17). The iPad or iPhone does the matching. Files are never changed or renamed.

### The Movie Database

You need a free key from [your account there](https://www.themoviedb.org/settings/api). You enter it in Settings, and it is kept in the Keychain. Both kinds of key work: the short one and the read access token. Without a key, titles still appear once each, by name and without pictures.

AirTV sends The Movie Database only the names and years of titles, their numbers there, and what you search for or choose in Explore. File names, links and your TorBox key are never sent.

### From a file to a title

1. **Extras are left out:** trailers, featurettes, deleted scenes and similar files stay in Folders only.
2. **The name is cleaned first.** Quality words, full dates, text in square brackets at the start, and signs that only keep words apart, such as `|`, `~` or a dash between spaces, are removed.
3. **A show** is a file with a season and episode in its name, such as `S02E05`, `2x05` or `S01E01E02`. A number alone counts when the folder names the season, or when several files are named like “Sea Life - 05”. If the file does not name the show, the nearest folder does.
4. **A movie** is any other file with a year in its name or folder, or a file on its own.
5. **Similar names go together.** Files such as “Story 1 Introduction” and “Story 2 Practice” share one card named Story, wherever they are in TorBox. Names that say nothing, such as “Clip 1”, stay in their folder. Names without a match that differ only in their numbers, or in up to 3 letters, also share a card: one letter for every 7 in the name. Each is still looked up by itself first.
6. **Other videos,** without a year or with a full date, and with other files beside them, such as home videos, stay together as one card for their folder.
7. **Different years never share a card,** even with the same name, season and episode. This also holds when both match the same title, and for folders and similar names. The one exception is a show whose seasons carry on as the years go up: 2019 S01 and 2020 S02 share a card, but 2008 S01 and 2018 S01 do not, and 2018 S02 then joins 2018 S01. The year can be in the name, in a date, or alone or in brackets after the episode number. Files without a year join the card whose year fits the title, or else the earliest. Files that you linked to a title by hand join that card too, whatever year their names have.

**Searching for the title.** AirTV tries these in order and stops at the first good match:

1. The name with its year. The year of a full date is left out, because it says when a recording was made.
2. The name without a year.
3. The name without words about the file, such as Extended, Remastered, a website or a file size, and without anything in brackets.
4. The first words of the name, dropping one word from the end at a time, down to half of them. Then its first two words, its second half and its first word, because a subtitle can follow a title with nothing in between.
5. If the name does not seem to be English, the name in its own language, because The Movie Database knows many titles in other languages.
6. The name translated into English on the device. iOS needs the language for this. If it is missing, Settings offers to download it. If a show is still not found, each episode is looked up as a movie, by the name after its number. Only exactly the same name counts then. A show with a single file is also looked up as a movie by its own name. If you are signed in to Trakt, whatever is left is then looked up there, from build 0.16. Trakt also knows other names of a title. A title found by another name counts only if the whole name is the same and the year agrees, or if nothing else has that name. The details still come from The Movie Database. This runs in the background at less than two questions a second, because Trakt limits them.

**What counts as a match.** The best result wins if the name is close enough and the year is at most 1 year off. A year may be 2 off when the name is exactly the same. Without a year, the name must be very close, or one name must hold the whole of the other, with at least two words and the same numbers. When the year is the same, it is enough that one name begins with the other. Other words in the file name count a little if they appear in the title’s description or genres. Between equals, the more popular title wins. If nothing fits, the card keeps its TorBox name and is looked up again after 7 days.

Six titles are looked up at a time, and the library updates after every 40. Each name is looked up once, and the result is kept. After that, AirTV asks once for each title’s themes and language, for the filters.

**Correcting a match.** Touch and hold a card in the Library or a search result and choose Change this title, or Find this title if it has none. Explore cards do not offer it. It opens with up to 20 suggestions that share words with the card or its file name, and a bar to search yourself. On the title’s page, the same choice is under **More**. You can also use the TorBox name. Your choice covers every file on the card and is never replaced by a new match. Files linked by hand share one card with the files that AirTV matched to the same title by itself, on the iPad, iPhone and TV.

**Episodes of files linked by hand.** A file without a usual episode number gets its place in a show from the first of these that works:

1. Words such as “Season 2 Episode 3” in its name. The season can also come from its folder.
2. A date that begins with the year, when one episode was first shown on that day.
3. The name of one episode, as The Movie Database lists it.
4. A number after a name, such as “Story 3 Ending”, when the season has that episode.
5. Otherwise the files follow in name order: after the last episode of the season when the card has other episodes of it, and from episode 1 when it has none. Without a season, that is season 1.

### Which file plays

- **By default,** the file you opened last. If none has been opened, the largest one.
- **TorBox**, in the play button, card and episode menus, lists every file of the title or episode with its quality, size and file name. On the iPad and iPhone the list opens over the page, in the same look as the addon streams, and the chosen file plays once the list has closed. Touch and hold a file to play it from the beginning or mark it. For a show it starts at the episode watched last, or the next one when the last was marked as watched. **Touch and hold any play button,** poster or episode to open the menu: **TorBox** first when the title is in the library, then **Stremio Addons** when add-ons are added, then the other options (Play from the beginning, watched marks, Remove from Continue Watching, Show original file name). A card in the Library has **Play** at the top, then **TorBox**, **Stremio Addons** and the rest, with **Change this title** at the end. An Explore card that is in the library has the same choices, without Change this title; one that is not has only **Stremio Addons**. On the TV, hold OK, or press **Choose a file** on the title page. The old list of file versions is no longer in a play button’s menu.
- **The place belongs to the movie or episode,** so another file or addon carries on from there. See Stremio addons.
- **Play next** offers the next episode of a show that you have, by its season and episode number, also from another folder or season. If there are several files, one in the same folder comes first, then the one watched last, then the largest. Specials never follow a normal season. For any other video, it offers the next one in the same folder.

### The library screen

- **Continue Watching** shows each movie or show once, with its picture and the time left.
- **Posters** follow, sorted by name, date added or size, and filtered by movies or TV shows, genre, decade, theme, lowest rating, language, and unwatched, started or watched. Without details shows only what was not found in The Movie Database. Filters work together, and Clear removes them. Themes are The Movie Database’s keywords that at least two of your titles share, up to 60.
- **Recently added** shows the 60 newest titles. **Folders** shows TorBox as it is.
- **Search** lists titles first, then files and folders.

### The local library

The Library shows one of two lists. The **local library** has the movies and shows that were added by hand, and is shown first. The **TorBox library** has everything in TorBox.

- **Choosing.** Settings, Library on the iPad and iPhone; a button on the first page of both TV apps. Each device and TV chooses for itself.
- **Adding.** **Add to Library** is directly below Play in the menu of a movie, show or episode, and at the top of a menu without Play. A title’s page also has it as a button. It becomes **Remove from Library** once the title is there. Adding a title from an episode adds the whole show. Only titles of The Movie Database can be added.
- **Nothing changes in TorBox**, and nothing is downloaded.
- **What it uses.** Sorting, filters, Recently added and search use the chosen library. Date added is when the title was added to it. Folders always shows TorBox. Continue Watching, Trakt and next episodes are the same in both.
- **Files.** A title that is also in TorBox keeps its files, marks and progress. Another one plays through the Stremio addons, and can be marked as watched in the same way.
- **What is saved** for each title: its number, when it was added or removed, name, year, genres, score, picture paths, language and themes. The description is looked up when its page opens.
- **Sharing.** A main TV and the devices linked to it have the same local library. Each keeps a copy that works by itself. When they connect, both send everything they have. For each title, whatever was done last counts, so a removed title is remembered for a year. Two times within 5 seconds count as the same action.
- **Clear saved data** empties it on that device, and it comes back from the main TV if that one is added again. Forgetting the last device empties it on the TV.

### The page of a title

| Part | Contents |
| --- | --- |
| Top | Large picture, name, up to 3 genres, year, age rating (US), score, and length or number of seasons |
| Buttons | **Play** or **Resume** with the time left, from the beginning, and the trailer on YouTube as an icon only with a spoken label on both the iPhone and the iPad. A title or episode that is not in TorBox has **Play** through the Stremio addons when any are added |
| Description | 3 lines; tap to read all of it |
| Episodes | A season menu and a row of episodes, each with a picture, name, description, length, first release date and progress. Every season and episode of a show is listed, from TorBox and The Movie Database, including those not in TorBox. Choosing an episode that is not in TorBox opens the stream list (see Stremio addons). |
| Specials | A separate Specials section below the episodes, listing every Special from The Movie Database even when it is not in TorBox. A length menu beside the season menu filters them: Any length, Under 30 min, 30 to 60 min, Over 60 min. Specials are still in the season menu too. |
| Cast and crew | Directors and writers, or creators, then up to 20 actors |
| About | Tagline, original title, release date, status, genres, studio or network, languages, country, and the number and size of your files |

**A show opens at the episode you watched last.** If you finished it, the page opens at the next one you have, even in the next season.

**Background.** The page is always dark. The large picture fades into a copy of itself, 780 pixels wide, blurred by 14% of its shorter side and darkened until white text reaches a contrast of 4.5. Without a picture, with **Artwork on title pages** off or with Reduce Transparency on, the page is black.

Details are kept on the device for 7 days before they are fetched again. Up to 500 MB of pictures are kept.

### Explore

Explore shows titles from The Movie Database, whether or not you have them. It needs the same key. It never looks for files itself; with Stremio addons added, a title that is not in TorBox can be played through them.

| Part | What it shows |
| --- | --- |
| Rows | Movies and TV shows people are watching; Because you watched, for the last two titles; In cinemas; New to watch at home, released in the last 90 days in the United States; Coming soon, in the next 120 days; New episodes this week; Highest rated movies and TV shows; Hidden gems, rated 7.3 or higher by 150 to 900 people. A row opens as a full list. |
| Movies and TV shows | Every title, most popular first, by genre, decade back to the 1920s, theme from a fixed list of 34, lowest rating with at least 50 votes, and language |
| Search bar | Movies and TV shows by name, a moment after you stop typing. People are left out. |
| Marks | A play symbol and “In TorBox” on the titles you have, shown at the top right of the picture. Watched titles have the tick instead, also when they are not in TorBox. Every title card on the Explore page is the same size. The name takes up to three lines and wraps, and the details sit directly below its last line, so shorter names leave blank space below the details: the year, the number of seasons when known, and “In TorBox” when present. Library cards are unchanged. The Movie Database is only asked for the episodes of a show that is not in TorBox and has watched episodes. |

- **A title you have** opens its usual page, where it plays.
- **A title you do not have** opens the same page with Play through the Stremio addons when any are added, or “Not in TorBox” when none are. Its seasons, episodes, cast and trailer are shown.
- **Lists arrive 20 titles at a time** as you scroll. If The Movie Database does not answer, the list says so and offers **Try again**.
- **Providers** is a button beside Movies and TV shows on the iPad, iPhone and TV. It lists Netflix, Prime Video, Apple TV, Disney+, BBC, Showmax, M-Net, HBO, Channel 4, ITV, Paramount+, Hulu, Peacock and Crunchyroll, and opens a page for one of them, where the provider can be changed. TV shows are those the provider showed first. Movies are those that stream there in South Africa (Netflix, Prime Video, Apple TV, Disney+ and Crunchyroll), or those made by its film company (BBC, HBO and Channel 4); the other providers have only TV shows. A line on the page says which, and names JustWatch where its data is used. The other filters work on top, and Clear keeps the provider.
- **On the TV,** Search and Explore are the first buttons in the row at the top of the library, and Refresh is at its right end. The TV asks The Movie Database itself. Search opens the TV’s keyboard; OK moves to the results. The TV has no trailers. Explore and Search are hidden until the key arrives with the library. Explore has a Library button beside Search, which returns to the library.
- **Lists are fetched again** each time you open Explore on the iPad and iPhone, after 3 hours on the TV, and when **Refresh** is pressed on the TV’s Explore page. Refresh clears the lists the TV fetched and asks for them again.

### The library on the TV

1. When the iPad or iPhone connects, the TV says which version of the library it has. If it differs, the whole library is sent, in parts of about 400 KB.
2. The TV keeps it and then works by itself. It fetches pictures, and the details of a title you open, straight from The Movie Database. The details use the same key, which is sent with the library.
3. New downloads appear on the TV after the iPad or iPhone next connects.
4. A device without a key does not replace a library that is already on the TV.
5. Forgetting the last device also removes the library and this key from the TV.
6. The Stremio addons are kept in the TV’s database too, and are sent the same way.
7. **Refresh** on the TV’s library page asks the paired iPad or iPhone to refresh its TorBox lists and Trakt history. The updated positions and library then arrive as usual, and the TV redraws. Without a connected device, the TV refreshes what it can and says to connect the iPad or iPhone.

## Stremio addons

Stremio addons are a read-only way to find a stream for a title that is not in TorBox. A torrent for TorBox is added to TorBox; any other stream plays from the addon’s own link. Addresses are never written to a log, and an addon is sent only the title’s ID and, for a show, the season and episode.

### Adding and removing

- **iPad and iPhone:** Settings has a **Stremio addons** row, with the addons’ names or “None added”, and **Manage Stremio addons**. The page has a field for an addon’s address and **Add addon**. Each addon shows its name, its host, **Test** and **Remove**.
- **TV:** Settings has **Stremio addons**. Its page lists the same addons with **Test** and **Remove**, and has the same field and **Add addon**.
- **An address** is an `http` or `https` address. `manifest.json` and a trailing slash are removed before it is kept.
- **Adding** fetches the addon’s manifest and keeps the addon’s own name. **Testing** fetches it again and shows the name, or why it did not answer. **Remove** asks first on the iPad and iPhone.
- **Where they are kept:** the addresses and names are in the iPad’s Keychain, and in the TV’s database.
- **Shared addons.** The main TV and the devices linked to it have the same addons, or those of one profile when the TV has several. An addon that is added, removed or renamed on one of them changes on the others when they are connected to the TV. For each addon, whatever was done last counts, so a device that was away does not bring a removed addon back. Lists that differed before this version are joined the first time, and nothing is lost. A removed addon keeps only a hash of its address for a year, because the address can hold a key. Another TV than the main TV gets the addons, and does not change those of the device.
- **Clear saved data** forgets the addons on that device only. Forgetting the last device of a TV or profile removes them from the TV.

### Which titles

- On the iPad and iPhone, a title’s page has **Play** in place of “Not in TorBox” when an addon is added. An episode of a show that is not in TorBox has the same button. An Explore card opens the title’s page, where it plays.
- On the TV, a title’s page has **Play**, with the usual play icon, in place of “Not in TorBox”, and its episodes have it too. Play is first and **Back** is on its right.

### Asking an addon

- AirTV looks up the title’s IMDb ID through The Movie Database and asks `stream/{movie|series}/tt<number>[:S:E].json`. Only when that gives no streams, or there is no IMDb ID, it asks `stream/{movie|series}/tmdb:<number>[:S:E].json`. Almost every addon knows only IMDb IDs. An addon has 30 seconds to answer, because some of them ask many others first.
- **As they come.** The list opens at once and fills as each addon answers. On the iPad and iPhone, the line below the filters says how many streams there are, and which addons are still being asked. The addon answers do not wait for each other, and one that fails does not hold up the rest.
- **Two filters** are at the top of the list, in the same look as the filters of the Library and Explore. **Debrid service** offers TorBox and Real-Debrid, as far as the streams come from them. **Addon** offers each addon that was added. Both can be used together, and there is a button to clear them. The choice is remembered on each device, or for each profile on a TV, and counts for every title until it is changed. An addon that has been removed is no choice any more.
- **Title of the stream list** on the iPad and iPhone: 26 points and bold, just smaller than the 30 points of the page titles, in the middle of the menu’s full width. A title that would reach the Close button gets smaller, down to 20 points, and then takes two lines of 17 points. If it is still too long its middle is left out, so that the season and episode stay.
- **Space around the filters** on the iPad and iPhone: 32 points from the bottom of the Close button to the filters, and 16 from the filters to the number of streams. The frosting of the top bar ends half way between the Close button and the filters. The list of TorBox files has the same room below its Close button. On the first page of Explore, the space between the filters and the first heading is the same as between the title and the filters: 34 points on the iPhone and 30 on the iPad, from the lowest point of the title to the top of the heading’s capitals. A page of Explore with filters has 16 points between them and the posters.
- **Which service** a stream uses is read from its link, its name (`TB`, `RD` and the like), its description, or the addon’s name, in that order. A stream whose service cannot be told shows only with All debrid services.
- **What is kept:** an info hash, a magnet link, or a debrid link for TorBox whose hash and file can be read from the address, such as Torrentio’s `resolve/torbox/<key>/<hash>/…` and MediaFusion’s `streaming_provider/<key>/playback/torbox/<hash>`, is added to TorBox. Every other `https` link plays directly; see Playing an addon’s own link.
- Each stream shows its title, quality, seeders, size, debrid service and the addon’s name. Streams that are not ready yet are last; the rest are sorted by quality, then seeders, then size.
- If an addon refuses or does not answer, its name and the reason are shown. What an addon puts in the list as a message, such as a wrong key, is shown as a message too and not as a stream. An addon that does not know the title is not an error.
- **Languages** are read from the last line of Torrentio’s or Comet’s title when it names only languages (flags such as 🇬🇧 or “Multi Audio”, “Dubbed”), and from the marked lines of MediaFusion and AIOStreams, whose names become the same flags. They are shown right after the number of peers. At most three are shown; any more are counted, such as “+2”. On the iPad and iPhone the gap between the peers icon and its number is tightened.
- **Subtitles:** when the addon’s `behaviorHints` has a `videoHash` (Torrentio with a TorBox key sets the file’s OpenSubtitles hash), or its description has a line of subtitles, a subtitle icon is shown in the stream’s facts. Without either there is no icon.
- An addon with a magnet that names no trackers gets four public trackers.

### Adding the torrent to TorBox

- The stream’s hash is checked with `checkcached`.
- **Cached:** it is added with `add_only_if_cached=true`. It is ready at once, and AirTV asks TorBox for its link and plays the video.
- **Not cached:** it is added with `as_queued=true` and started with `controlqueued`. AirTV waits for the torrent to have its video, asking TorBox with `bypass_cache=true` every 2 seconds for up to 15 minutes, then plays it.
- **Already in TorBox:** if TorBox answers `DUPLICATE_ITEM`, the torrent is found in the account by its hash and used instead of being added again.
- **The video** is the addon’s file name when it matches one, else the file at the addon’s index, else the largest real video. Samples, infected and zipped files are left out.
- **The place belongs to the movie or episode.** It is kept when it plays from another source: another file in TorBox, a torrent from an addon or an addon’s own link. The source that was used last says where. The same source carries on exactly there, and another one 10 seconds earlier, because its opening can have another length. Once it was watched to the end in any source, it is watched, and starts at the beginning.
- **While adding,** both apps show the title and “Adding to Torbox, please wait.” The iPad sheet can be cancelled; after a failure both apps offer **Try again** and a way back.
- **Dark pages and their menus.** On the iPad and iPhone, the page of a movie or show is dark in light mode too, and so are the bottom bar, the TV bar and every menu, list and question opened from that page. The same goes for what opens from the player and the full-screen remote. Everywhere else, all of these follow the device’s light or dark setting. The stream list, the TorBox list and the “Adding to Torbox, please wait.” screen follow this rule, which replaces the 12.3 rule that the stream list and wait screen are always dark.
- **No library needed.** A video added from an addon keeps the title number, season and episode it came from, and the addon’s name, so that its skip times and next episode can be found without the library knowing the addon.

### Playing an addon’s own link

- **When.** Every stream that is not a torrent for TorBox: Real-Debrid through any addon, all of AIOStreams and Comet that gives only links, MediaFusion with a hidden hash, and Usenet files. The debrid service’s key stays in the addon. AirTV never asks for it, and nothing is added to the TorBox library.
- **Opening.** AirTV shows “Opening the stream, please wait.” and follows the link until it reaches the video. The final address is found anew each time the video starts or its link stops working, because debrid links expire.
- **Not ready.** An addon can answer with a short message video, for a wrong key or a file that is still being fetched. AirTV recognises it, and says so instead of playing it.
- **What works as for TorBox:** its place, Continue Watching, watched marks, Trakt, skip times, next episode, English subtitles, handing over to a TV, and moving between the iPad, the iPhone and the TV. The link travels with the video to a device that is paired. A device that has only the video’s place, such as after a sync, opens the stream list when the video is chosen.
- **A video’s ID** is `link:<title>:<place>`: the title’s number doubled, plus 1 for a show, then the season times 100,000 plus the episode, or 0 for a movie. It belongs to the title and not to the link, so another stream of the same title carries on from the same place.
- **Where links are kept:** with the addon addresses, in the Keychain and in the TV’s database, because a link can hold a key. The TV keeps the last 100. They are never logged, and forgetting the last device clears them.
- **Only `https`.** The iPad, iPhone and Apple TV refuse an addon on the internet whose address begins with `http`, and say so. The LG TV takes both.
- **After a failure** the LG TV offers **Choose another stream**. The other apps offer **Try again** and a way back to the list.

## iPad and iPhone app

The approved [mockups](https://claude.ai/artifact/YTMkrrCEsg7rNyBcDGZ2ME) set the layout, colours and spacing. This section sets the behaviour. Standard Apple controls supply the Liquid Glass look; only the player controls use custom glass, in its clear form, over a picture that is darkened slightly at the edges. Movies and episodes have their names from The Movie Database wherever they are named, such as “Sea Life, S1 E3 · The reef”. The file’s own name shows only when there is no match, and in the lists of files. Pictures of episodes have one fixed size, as wide as the description below them.

### First run

1. **Welcome** has one field for the TorBox key, a link to the TorBox settings page where it is found, and **Continue**.
2. Continue checks the key. A wrong key shows the message under the field and keeps what was typed.
3. The Library opens and loads. TV pairing is offered only when you first tap the TV icon.

**Import settings from a file** below the field takes everything over from another device instead. See Exporting and importing settings.

### Library and folders

- **iPad and iPhone:** a Liquid Glass bar along the bottom with Library, Explore, Watching and More. More opens Recently added, Folders and Settings above the bar. Settings, YouTube and Twitch, has a switch for each service, off at first. A service that is on has its own place between Explore and More, and Watching then moves to the top of More. The sidebar is gone. Each place keeps its own stack of pages, and choosing a place clears that stack. Settings opens as a place, not a sheet.
- **Going to another place in AirTV** pauses the video or live on YouTube’s page. One in the small window plays on. Going to another app does not pause it.
- **YouTube’s page on the iPad and iPhone:** the title bar has Back, the TV button, **Picture in picture**, Reload, and More with Home and **Desktop site**. Desktop site changes to YouTube’s site for computers, keeps the page and the place in the video, and is remembered on that device; the button then reads **Mobile site**. Picture in picture opens iOS’s small window, which stays when AirTV is left. iOS opens it by itself only when the video fills the screen, not from the page. The window closes when the video moves to a TV or another device.
- **Titles** are on the same line as the buttons at the top right: large on the left for the six places, small in the middle for pages opened from them. The large ones are 30 points, always shown in full. All keep their size and place while the page scrolls.
- **Search on the iPhone** is a button at the top right of every page except Settings and its pages, beside Sort where there is one. It opens a glass field below the title, and becomes the button that closes it. On a page opened from a place, such as a folder or a show, it searches the whole library, or The Movie Database when the page was opened from Explore; the results cover the page until the search is closed. The iPad has the system search field at the top right of the places.
- **The bars for other devices** stay above the bottom bar: one for the paired TV while it plays, and one for each other iPhone or iPad that plays. A tap opens its remote. Pulling down in the library brings TorBox and Trakt up to date before it finishes, and checks the paired TV so that its bar appears if it is playing.
- **Tapping a video** plays it from its saved position. Touch and hold also offers **Play from the beginning** and **Show original file name**.
- **Empty library:** “No videos in TorBox yet”, with **Refresh**.
- **No internet:** the saved library stays visible under a line saying “Offline”.

### Player

| Action | Result |
| --- | --- |
| Tap the video | Shows or hides the controls. They hide after 3 seconds, but not while paused or while a menu is open. The clock and battery stay hidden the whole time, so nothing on the screen moves. |
| Double-tap the left or right third | Skips 10 seconds back or forward. Further taps add up. A ripple spreads from each tap, and the total, such as “20 seconds”, shows on that side. |
| Tap with two fingers | Pauses or resumes, anywhere on the picture |
| Swipe up or down on the right half | Raises or lowers the device’s volume. 70% of the screen’s height covers the whole range. |
| Swipe up or down on the left half | Raises or lowers the screen’s brightness in the same way. Closing the player restores the earlier brightness. |
| Drag the scrub bar | Shows the time while dragging, and moves on release |
| Audio button | Lists audio tracks by language, then name and format |
| Subtitles button | Lists Off, tracks in the video, separate SRT files, and English subtitles found online |
| TV icon | Opens **Play on**, described below |
| Close | Saves the position and returns to where you were |

- **Tracks at the start.** Audio uses your default language, then the video’s own default, then the first track. Subtitles use your default language, or stay off if you chose Off, which is the initial setting. A track you choose by hand is remembered for that folder.
- **Separate SRT files** are offered when they are in the same folder and start with the video’s file name. If the folder has only one video, every SRT file in it is offered.
- **English subtitles found online.** See English subtitles, below.
- **Buffering** shows a small spinner after half a second. After 20 seconds it adds “Slow connection” and **Try again**.
- **At the end,** Play next appears if there is another episode, or another video in the same folder in name order. Nothing starts by itself. Without one, the player closes after 5 seconds.
- **Locking the device or a phone call** pauses and saves, also in the small window. The video stays paused when you return. The one exception is when AirTV itself opens Shortcuts to wake the TV. When you press play again, in the app or in the small window, AirTV first takes back the video chip that iOS removed on locking, so that HDR colours stay right.
- **Headphones unplugged** pauses the video.
- **Live streams from Twitch,** also on the Apple TV: a request without an answer is given up after 4 seconds and made again. About 11 seconds are kept ready. When nothing new has come for 10 seconds and nothing is left, the stream is opened again, for up to 30 seconds, with the last picture on the screen.
- **Mobile data.** The iPhone asks once: **Stream over mobile data?** Your answer is saved and can be changed in Settings. If you decline, videos do not start without Wi-Fi.

**Skip buttons.** From build 0.16, a button appears during a recap, intro, preview or credits. Not every title has them. The times come from four places, best first:

| Source | What it is | What AirTV sends |
| --- | --- | --- |
| Chapters in the video | Names such as “Intro” or “End Credits” in the file itself. For a movie only the credits count, because its first scene is often called “Opening”. The TV reads them from MKV files only. | Nothing |
| [TheIntroDB](https://theintrodb.org) | A free database that people fill in | The title’s number at The Movie Database, the season and episode, and the video’s length |
| [SkipDB](https://skipdb.tv) | The same. It leaves out or moves times when the length differs. | The IMDb ID, the season and episode, and the length |
| [IntroDB](https://introdb.app) | The same, without comparing lengths. It has no specials. | The IMDb ID, and the season and episode |

- **Choosing.** Each kind of part comes from the first place that has it. A part that mostly covers the same moment as one from a better source is left out, and so are times that end after the video.
- **When.** The search starts once the video plays, so starting takes no longer. After 6 seconds, whatever has been found is used. If nothing has been found by then, AirTV waits for the rest.
- **IMDb ID.** The last two need the key for The Movie Database, which gives the ID.
- **Remote.** For a video that has not played on the iPad or iPhone since AirTV was opened, the remote does not know the chapters. The TV’s own button does.
- **Credit.** Settings names the sources. SkipDB and IntroDB share their data under the Open Database License.


- **Skip recap, Skip intro, Skip preview and Skip credits** go to the end of that part.
- **Next episode** takes the place of Skip credits during an episode’s credits when The Movie Database lists an episode after this one. A tap plays it and marks the current one as watched, even before 90%. Scenes after the credits are then left out. Without a next episode in The Movie Database, the button says **Skip credits**, even on the last episode; an episode’s credits button is never hidden.
- **Play next** shows when nothing comes after the credits of a movie and there is another video in the folder. Without one, there is no button.
- **Where the next episode comes from.** First the next episode in your TorBox library. If it is not in TorBox, the Stremio addons are asked: when the current video came from an addon, the best stream from the same addon is chosen by itself; otherwise the existing stream list opens. The audio track and subtitle choice carry on to the next episode.
- **Skip times button.** A menu like the audio and subtitle menus lists the parts found for the current video, with their times, such as “Recap 0:00–1:20” and “Intro 1:20–2:00”. It is only for looking; nothing in it changes playback. When nothing was found it says “No skip times found.” Skip times are looked up for every video, whether it came from the Library, Explore or an addon.
- **When it shows.** The button appears whenever the video reaches a found skip time. With the player controls hidden, only the skip or Next episode button remains on screen. Parts shorter than 5 seconds have no button.
- **Next episode without skip times.** For an episode, **Next episode** also shows on its own throughout the video whenever The Movie Database lists a later episode, even when no skip times were found. Unlike a skip part’s button, it hides with the rest of the player controls and returns when they are shown again. While a skip part’s own button is showing, it takes the place of this button. A tap plays the next episode by the usual route: TorBox first, then addons, carrying the chosen audio track and subtitles, and marks the current one as watched.
- **On the TV,** OK presses the button while the panel is hidden, and Back puts it away. With the panel open, Up reaches it. The direct skip-times menu lists the known times, or says “No skip times found.” The remote screen on the iPad and iPhone has the button too.

**Swipes near the edges.** Swipes that start within 40 points of the top or bottom are left to iPadOS and iOS.

**Control Centre and lock screen.** For a movie they show its title, year and poster. For an episode they show its number and name, the series and the poster. Other videos show their own name and folder. They also show the position and length, with play or pause, 10-second skips and a movable position. Starting a video stops sound from other apps. Closing the player clears the entry and lets the other app carry on if it supports that.

**Picture in picture.** This depends on test T11.

- Going to the Home Screen or another app while a video plays continues it in a small window, without a tap. A paused video stays paused in AirTV.
- The small window has play or pause and 10-second skips, and shows the chosen subtitles and the right HDR colours. A skip never pauses the video.
- Returning to AirTV, or tapping the window’s return button, puts the video back in the player at the same moment.
- Closing the small window pauses and saves.
- A picture-in-picture button in the player starts it by hand, and you can then browse the library while it plays.

The player starts mpv with `vo=avfoundation`, `avfoundation-composite-osd=yes`, `hwdec=videotoolbox`, `keep-open=yes`, `start=<position>` and a 150 MB forward cache. A saved place opens at the whole picture before it, usually a few seconds earlier, because an exact start first has to download and decode everything in between. When a video moves back from the TV, the start is exact. mpv draws into one Apple video layer. The small window takes over that same layer, so moving in or out does not touch the video or its sound, and iOS shows HDR itself. Subtitles are drawn into the picture, so they stay inside it and not in black bars below. mpv does not know which certificates iOS trusts, so Mozilla’s list comes with the app and links are checked against it.

### English subtitles

The iPad, the iPhone and the TV can each find English subtitles for a movie or episode that The Movie Database knows.

- **Where they come from.** The OpenSubtitles service that Stremio runs for its own app. It needs no key or account, and makes no promise to other apps, so it can change or stop. The title’s IMDb ID is sent, with the season and episode. Nothing else is. Only subtitles marked as English are used.
- **When.** **Find English subtitles** in the subtitles menu of the player, the remote and the TV looks for them. On the iPad and iPhone it also happens by itself when the subtitle language is English, the video has no English track, its folder has no SRT file, and nothing was chosen by hand for that folder. The next episode looks for its own when they were on.
- **Which one.** Names of the same release come first: the same group, then the same kind of source. Up to 6 are downloaded at a time, and up to 18 when none of them fit the video. The menu lists the best 5.
- **The TV comes first.** Subtitles that the TV can show, which are SRT files, are always used first. Styled ones are offered on the iPad and iPhone only when there is nothing else, and are marked “not on the TV”.
- **Lining them up.** The index of an MKV usually says when each of its own subtitles appears, also for pictures and other languages. AirTV reads only that index, compares those times with the lines of each download, and works out one shift of up to 2 minutes and one speed. This is done once, before they show. A subtitle fits when 40% of its lines start within 0.2 seconds. Those that do not fit are for another cut or title and are left out. The ones that fit are marked “synced”.
- **When that is not possible,** as with MP4 files and videos without subtitles of their own, the best name is used as it is, and a message says that it may not be in time.
- **Moving them.** **Earlier** and **Later** move the words by a quarter of a second.
- **Between devices.** The chosen subtitle and its timing go along to the TV and back, and are remembered for the video. When picture subtitles in English are on, the TV looks for text ones, because it cannot show pictures.

### Play on

The menu lists this device, the connected TV and its status, the other paired TVs, and **Add a TV**. Choosing another TV connects to it first.

For an Apple TV none of the checks below apply, because it plays with the same player.

| Status | Meaning |
| --- | --- |
| Ready | AirTV is open on the TV |
| On | The TV is on and AirTV will open there |
| Off | The TV will be woken with your shortcut |
| Playing | A video is already playing, or paused; tapping replaces it after saving its position. A new video started from the library does this by itself: the iPad opens it without playing it, to read its tracks, and the TV plays the old video until the new one is sent. If it cannot go to the TV, or you tap Cancel, it plays on the iPad. Starting the video that is already on the TV opens the remote screen. |

Before handing off, AirTV checks the tracks that mpv has already read:

| What it finds | What happens |
| --- | --- |
| Chosen audio is DTS or TrueHD, and another track is not | Switches to a supported track in the same language, then to any supported track, and says so on the remote screen |
| Every audio track is DTS or TrueHD | Refuses, with an explanation |
| Picture is not H.264, HEVC, AV1, VP9, VP8, MPEG-4 or MPEG-2 | Refuses, with an explanation |
| Chosen subtitles are images | Continues without them, and says so (R1) |
| Dolby Vision profile 5 | Asks first (R4) |

### TV remote

- It shows the title, folder, position, play or pause, 10-second skips, scrub bar and volume. Below them is a wide button that says where the video plays, such as **Playing on Living room TV**, and a row of three icon buttons with spoken labels: **Audio**, **Subtitles** and **Stop**. The three are always there for a video; Audio and Subtitles open their menus even with one track or none. A live channel has only Stop.
- **The wide button** opens **Play on**, a list of the places that the video can move to: this device, the user’s other iPhones and iPads, and the TV. The current place has a tick. A device where AirTV is not on screen is grey, with “Open AirTV there first”. While the video moves, the button shows how far it has got, with **Cancel**.
- The position moves smoothly between the TV’s updates and corrects itself when it is more than 1 second out.
- **Moving it to this device** starts the video on the iPad at the TV’s position. The iPad opens the video slightly ahead of the TV and starts when the TV gets there. The TV then stops. If the timing is off, a moment repeats rather than being skipped.
- **Stop** ends playback on the TV, saves the position and returns to the Library.
- **Going back** with the button or by swiping down anywhere outside the controls keeps the TV playing. The small bar at the bottom shows the title and pause, and opens the remote again.
- **If the connection drops,** the screen says “Reconnecting” and tries again after 1, 2, 4 and then every 8 seconds. The TV keeps playing.

**Control Centre and volume buttons.** While the TV plays, Control Centre and the lock screen show the TV’s video and control it, with the same title, series and poster as for a video on the iPad. While the TV is paused, a pause from Control Centre resumes it, because iOS sends pause again there. The iPad’s volume buttons change the TV’s volume on every screen of AirTV, in other apps and while the iPad is locked. They change the iPad’s own volume while a video is open on the iPad, or when other sound was already playing there. If the TV has ended the connection for the volume, AirTV opens it again and sends the change. For this, AirTV plays silence in the background, which stops 30 minutes after a pause. If the volume buttons do not work while locked (T12), they work only with AirTV on the screen.

### Other iPhones and iPads

iPhones and iPads that are linked to the same profile on the same TV see what plays on each other, control it, and move videos between them, also while the TV is off. On a TV with one profile, that is every device linked to it. Devices without a TV do the same when they have the same TorBox key. A device of another profile is left alone, whatever its TorBox key.

- **When it works.** Both are on the same Wi-Fi with AirTV open, on screen or playing in the small window. iOS stops AirTV a few seconds after it leaves the screen, unless it plays. A locked device that controls another one stays connected, because AirTV plays silence there, as it does for the TV.
- **The bar and the remote** are the same as for the TV: title, position, skips, Next episode, sound, subtitles, volume and Stop. A new video opened on this device plays here, and does not replace what the other one plays.
- **Volume buttons and Control Centre** work whatever plays elsewhere: the TV or the other device. When several play, they work the one whose remote was opened last, or else the one that started last. A press changes the other device by one of its own 16 steps.
- **Moving a video.** From the remote of another iPhone or iPad, the video can go to this device or to a TV on which both are linked to the same profile, which also wakes that TV as usual. From the remote of the TV, it can go to this device or to another iPhone or iPad. From the player, the TV button lists the TVs and the other devices. The old place plays on until the new one has the video, and both meet at the same moment. Sound, subtitles and their timing come along.
- **When it cannot.** “Open AirTV on [device], then try again”, or that a list or page has to be closed there first. The video goes on where it was.
- **Positions.** While a video plays, its position goes to the connected devices that share the profile of the main TV, once it is saved, so that Continue Watching is right on both. Trakt is told by the device that plays.
- **Losing the connection.** The remote says “Reconnecting” for 10 seconds and then closes. The other device plays on.
- **YouTube on its own page** works in the same way, for videos, Shorts and lives. The remote has play, pause, skips, position, volume and Stop; a live has no position, and gets **Back to live**. Sound, subtitles and skip times belong to YouTube’s page. The video can move to this device, or to YouTube’s own app on a TV, and from the page’s TV button, held, to another iPhone or iPad. It opens on YouTube’s page there, within 2 seconds of the same place, so YouTube has to be on in Settings on that device. The remote has **Quality** when the page offers a choice. A video that has been paused for 10 minutes, or whose page was left, no longer shows. During an advert the remote says so, and shows no position.
- **Not covered.** Moving a video from one TV to another TV, or from another device to a third one. The TV apps control nothing but themselves.

**How it connects.** Each device announces `_airtv-device._tcp` while AirTV is on screen or plays, with a certificate of its own, and connects to every other one it finds. Every TV gives each profile a key of its own, and gives it only to the devices of that profile. The devices first find which of those keys they have in common, by tags that are different each time, and then show that they have them without sending them: each signs a random text of the other, together with the certificate, with HMAC-SHA256. Devices without a TV use the TorBox key in the same way. A device without a common key is left alone. When a device leaves a profile, the TV makes a new key for the profile, which the other devices get when they next connect to that TV. The messages are those between the iPad and the TV: `state`, `control`, `handoff`, `started` and `failed`, and besides them `about` (name, volume, whether AirTV is on screen, and its TVs), `move`, `moved` and `position`.

### Look

- **Background.** Plain follows iOS. Wallpaper uses a photo, or the image that the Shortcuts action **Set AirTV Background** receives. It is drawn 13% larger than the screen, from the middle, as iOS draws it on the Home Screen.
- **Frosting.** Light, Standard or Strong set the blur and the least tint. The six places use the clear copy, Settings the blurred one, and opened pages and sheets the blurred one with a stronger tint. The tint and the cards become stronger until text reaches a contrast of 4.5.
- **Accent.** Match background groups the wallpaper’s colours, takes the most common strong one, and makes it lighter or darker until it stands out from the cards by 3 to 1. An almost grey wallpaper gives graphite. Picking a preset stops the matching.
- **App icon.** One for each preset. With Match background it is the one closest in hue. It changes when AirTV is open, because iOS shows a notice.
- **Shortcut.** It works while AirTV is closed. When it switches the wallpaper on, Match background comes on too; a preset picked after that is kept. With **Update daily with Shortcuts** on, a note appears after 3 days without an update. iPadOS has no Get Wallpaper action, so the daily option is on the iPhone only.
- **Bottom bar.** A tap or a drag moves the disc to a place. Letting go selects it. A tap on More opens its choices, and a tap beside them closes them. When a drag reaches More the choices open too, and the same finger can move up onto one: letting go there opens it, letting go on More leaves the choices open, and letting go above them chooses nothing. The choices are rows of 50 points in the order Recently added, Folders, Settings, with Continue Watching before them while YouTube or Twitch is on. While one of them is on screen, the disc is on More. The bar grows by 4% while it is held, except with Reduce Motion.
- **Colours of the bottom bar.** Over a wallpaper, its items have the colour of Continue Watching, its glass is tinted with 60% of the wallpaper’s average colour, and the chosen item has a shade of the accent with a contrast of 3 on that. The choices of More are the same.
- **Room for the bottom bar.** Every page ends above it, and above the bars for what plays elsewhere, when it is scrolled to its end.
- **Lists of files and streams** open at full height on the iPhone and iPad. Over a wallpaper they have the clear copy that the places have, with the cards of Folders and the title bar of the Library, so that the background is more see-through than the title bar. Each stream and file, and each row of Folders and of the search results, has a white card with black text in light mode, and a dark card with white text in dark mode. Opened from the page of a movie or show, or from the player, the cards are always dark. A sheet this large can’t show the page behind it, because iOS puts a solid layer under it. Both lists have the same title: 26 points, or less for a long one. The first row starts 32 points below Close, and the frosting ends half way.
- **Lists of filters.** A tap on a filter opens its list 8 points below it, or above it where there is little room. The list is 260 points wide, on glass that is 70% white, or black in dark mode. It fades in and out in 0.15 seconds, and the filter keeps its shape. A tap beside it closes it.
- **The search of the iPad** has the accent for its magnifying glass.
- **Top bar and filters.** Over the wallpaper, the top bar of every page and sheet has the frosting of the filters: a card with 30% of the accent over it. The page of a title keeps its picture there. On the iPad and iPhone it ends 8 points below the system’s bar, and the Library’s first heading follows 20 points after that, so that the frosting ends half way between the title and Continue Watching. The Apple TV app does the same at its own size: 16 points of frosting below the line of the title, and 22 to the first heading. The filters, and All, Movies and TV shows, have the same frosting. A filter that is on has the accent itself. Page titles and the text of filters have the colour of Continue Watching: white in light mode over a dark wallpaper too. There, the card behind them gets less white, and if needed more of the accent, until white reaches a contrast of 3. On the iPhone the bar has the wallpaper under its frosting and hides what scrolls there, so that iOS does not change it to the other mode. Text under pictures has no shade behind it.
- **Titles on the iPad.** In a wide window a title starts where the content below it does: 28 points from the edge, and 20 in Folders and Settings. The title and buttons of the system’s bar are drawn 4 points lower, while the bar itself and the frosting stay where they are, so that nothing is laid out again. The Library’s first heading follows after 16 points instead of 20, so that the frosting still ends half way.
- **No system background shows.** The wallpaper is measured from the whole window, with the parts under the status bar and the Home indicator, and a stretched copy lies under it.
- **Accessibility.** Reduce Transparency gives the plain background. Increase Contrast makes the cards almost solid.

### Settings

The first page has three groups: TorBox, Movie and show details, Trakt and Stremio addons; Appearance, Playing, TV and Library; and Export and import, the problem report, Clear saved data and About. Each opens a page, apart from the report and Clear saved data.

| Setting | Details |
| --- | --- |
| TorBox key | Hidden except for the last 4 characters. **Change** and **Remove**. |
| TV | **Main TV** and **Connected TV** when there are several. For the connected one: name, status, **Update TorBox key on TV**, **Forget this TV** |
| Switch on and open from here | Apple TV only: **Set up**, **Test** and **Turn off** |
| Wake shortcut | Setup steps, the shortcut’s exact name for the backup method, and **Test**. See Waking the TV. |
| Audio language | English to start with |
| Subtitle language | Off to start with. With English, a video without English subtitles gets them online. |
| Mobile data | iPhone only: Ask, Allow or Never |
| Other devices | **Control playback between devices**, on to start with, and the devices that are connected now |
| Library | **Show**: Local library, to start with, or TorBox library |
| Show hidden files | Off to start with |
| Appearance | Accent colour, app icon, background with its photo, frosting and daily update, and Artwork on title pages |
| Export and import | **Export settings** and **Import settings**. See the next section. |
| Problem report | Opens the share sheet with a text file. See Security. |
| Clear saved data | Asks first |
| About | App version, MPVKit version and the credit that The Movie Database asks for |
| Movie and show details | The key for The Movie Database, how many titles are still to be looked up, Change and Remove |
| Stremio addons | The addons added, their names, Add, Test and Remove. See Stremio addons. |

### Exporting and importing settings

**Export settings** warns that the file holds your keys, then opens the share sheet, for example for Save to Files or AirDrop. The file is called `AirTV settings 2026-12-29.json`. It is plain text, so that you can change it in a text editor before you import it, for example to swap the Trakt Client ID. AirTV deletes its own copy once the share sheet closes.

| Part of the file | What it has | When imported |
| --- | --- | --- |
| `keys` | TorBox key, key for The Movie Database, Trakt Client ID | Replaces the ones here. An empty or missing key changes nothing |
| `addons` | Names and addresses of the Stremio addons, in order | Added, also when one was removed here before |
| `settings` | Languages, mobile data, hidden files, sorting, library shown, wake shortcut, control between devices, YouTube and Twitch, stream filters | Replaces the ones here |
| `appearance`, `wallpaper` | Accent, frosting, artwork on title pages, and the wallpaper | Replaces the ones here. Without the picture, the wallpaper here stays |
| `localLibrary` | Your titles, with what The Movie Database says about them | Added. A title keeps the day it was added. One that was removed here comes back as new |
| `continueWatching`, `upNext`, `trackChoices`, `addonVideos` | Watch positions, watched marks, Trakt’s Up Next, tracks chosen by hand, and which title a video from an addon is | Added. For each video, the newest change wins. A time in the future counts as now |
| `trakt` | The account’s name, and what AirTV has told it | Added when it is the same account, so that a play deleted on Trakt does not come back |
| `matchedTitles` | Which titles your TorBox files are, also those you chose by hand | Added. What you chose by hand here stays |

- **Import settings** opens a file, then lists what is in it with a switch for each part. Nothing changes before you tap **Import**, and an import never removes anything.
- A whole part can be left out of the file. A comma too many does not matter. For another mistake, AirTV says near which line or in which part it is, and imports nothing.
- **Not in the file:** the sign-in to Trakt, because each one can be renewed by one device only, and the links with TVs, because each device has its own. AirTV says after the import which of these are left to do. Sign-ins to the YouTube and Twitch sites are not in it either.
- After another Trakt Client ID, you sign in to Trakt again. The history carries on when it is the same account.
- Keys are not checked while importing. A wrong one shows its usual message when it is used.
- **The TVs** have no Export or Import, because they cannot open or save files. A linked TV gets what was imported through the usual messages, at once or the next time it is connected: the TorBox key, the key for The Movie Database, addons, local library, history, look and the YouTube button, and an Apple TV also the languages. A TV’s own sign-in to Trakt stays as it is. An addon address can only be used by an app that takes it: see Adding and removing.

### Accessibility

Every control has a spoken label and is at least 44 by 44 points. Text grows with the system setting, and lists reflow rather than cut off. Reduce Motion, Reduce Transparency and Increase Contrast are followed. The scrub bar moves in 10-second steps with VoiceOver.

## Older iPads

Two apps bring AirTV to iPads that cannot have iOS 27. They use the same TorBox key, messages, profiles and watch history, and take the same settings file.

### iPadOS 16

For iPads that stop at iPadOS 16. Tested on the first 12.9-inch iPad Pro with iPadOS 16.7. It is the whole app for iOS 27, made from its code, with these differences:

| Subject | On iPadOS 16 |
| --- | --- |
| Liquid Glass | A plain blur, with a dark background over a video |
| Foreign titles | Not translated |
| Posters in the Library and Explore | Drawn by UIKit and used again while scrolling. Every row of the Library has room for two lines of name. The tick has a plain border |
| Touch and hold in lists | The menu is ready a moment after scrolling stops |
| Player menus | Always on a dark background |
| Player buttons | The whole room of a button takes the touch. The first tap on the picture shows the controls at once. The close button pauses and closes on the first tap, also just beside it |
| Picture in picture | A window that AirTV fills itself, without pause and skip: pause from Control Centre or go back to AirTV. Touch and hold the button to try iPadOS’s own window, which stayed empty in the tests. If AirTV closes right after the small window is offered, the next start leaves it out and uses iPadOS’s own |
| Get Wallpaper in Shortcuts | Not connected to Set AirTV Background by itself |
| Problem report | Also has late pictures while scrolling, the state of the small window, taps on the close button, and why AirTV closed by itself |

### iOS 12

For the first iPad Air, which stops at iOS 12.5.8. Its screens and player are its own. It is an ordinary app for iPhones with a 64-bit chip too, but has only been tried on that iPad. It installs beside the old test app.

| Subject | On iOS 12 |
| --- | --- |
| Places | Library, Explore, Folders and Settings in a tab bar, with a bar above it while the TV plays |
| Library | Posters, Continue Watching, search, sorting, movies or shows, and the TorBox or local library. It starts with the TorBox library. **Add to local library** is under More on a title’s page |
| Watched marks | As in the other apps. Touch and hold a poster; seasons and shows are under More, episodes under their three dots |
| Look | Dark to start with, or light, because iOS 12 has no dark mode. Accent, and a wallpaper with frosting |
| Plays here | Up to 1080p: H.264 in 8 bits, and HEVC in 8 and 10 bits. HDR10 and HLG are converted for an ordinary screen |
| Warns first | 4K HEVC, 10-bit H.264 and Dolby Vision profile 5. The warning has **Play on** the TV, when one is added, **Play here anyway** and **Cancel**. 4K HEVC showed no picture on the iPad Air |
| Skips | Buttons for 10 seconds back and forward. There is no double tap. Several skips in a row become one, sent 0.4 seconds after the last, and the next waits until the player has arrived |
| Sleep, or leaving the app | The player lets go of the video. Play opens it again at the same place |
| Subtitles | In the video, separate SRT files, and English ones found online |
| Skip buttons and next episode | As in the other apps, also through an addon |
| Trakt and Stremio addons | As in the other apps |
| The TV | Pairing, profiles, handing over in both directions, the remote and watch history. The LG TV is woken by the network-wide signal itself, with the hardware address typed in on the TV’s page in Settings |
| Export and import | The same file, also by AirDrop |
| **Not there** | Switching on an Apple TV, YouTube, Twitch, control between iPhones and iPads, picture in picture, and the video on the lock screen |

**How it plays.** VLC asks whether the chip can decode HEVC and skips Apple’s decoder if not. On iOS 12 Apple’s decoder also works without the chip, so the app answers yes. VLC’s own conversion of HDR colours is replaced by AirTV’s. Both are done while the app runs, and the build stops when a new version of VLC no longer has those places.

| Measured on the first iPad Air | Result |
| --- | --- |
| HEVC 1080p, 8 and 10-bit, and H.264 1080p | Smooth: every picture shown, for 4 minutes with 10-bit HEVC |
| HEVC 1080p with VLC’s own decoder | 63 to 100% of the pictures shown in each minute |
| HEVC 4K 10-bit, Apple’s decoder | 0.56 to 1.04 times the speed needed |

### Tests for the older iPads

The acceptance tests apply to them too, for what they have. These are for what is different.

| ID | Do this | Passes when |
| --- | --- | --- |
| B1 | iPadOS 16: play a video, tap picture in picture, then go to the Home Screen during another | The small window shows the video both times, and opens by itself the second time |
| B2 | iPadOS 16: tap the X while playing, and again while paused | The player closes on the first tap |
| B3 | iPadOS 16 and iOS 12: hand a video to the Apple TV, use the remote, and bring it back | It carries on at the same place each time |
| B4 | iOS 12: mark a season as watched, then look at the show’s page | The episodes have the mark, and the page still has its Play button |
| B5 | iOS 12, plugged in: tap skip quickly several times, then press the sleep button, wake the iPad and tap Play | One jump to the right place, and the video carries on where it was |
| B6 | iOS 12: open a 4K HEVC video | The warning offers the TV first |

## Connecting to the TV

The iPad uses two connections. LG’s own remote connection opens AirTV and changes the volume. AirTV’s own encrypted connection carries everything else.

| Connection | Address | Used for |
| --- | --- | --- |
| LG remote | `wss://<TV>:3001` | Allowing the device, reading the power state, opening AirTV, volume |
| AirTV | `wss://<TV>:8766/v1` | Pairing, handoff, control, positions |

### Adding the TV

1. **Add a TV** asks you to open AirTV on the TV, and lists TVs it finds. AirTV on the TV announces itself as `_airtv._tcp`. **Enter address** is always available.
2. iOS asks for permission to use the local network. If you decline, AirTV explains how to allow it in iOS Settings.
3. You pick the TV. LG’s prompt appears there, and you choose Allow. The iPad saves the key the TV returns.
4. The TV shows a six-digit code, and you type it on the iPad. It lasts 2 minutes. Five wrong tries cancel it.
5. The iPad saves the TV’s certificate fingerprint and a secret for this pairing, then sends the TorBox key.
6. The TV confirms, and the video you were watching hands off if you started from the player.

The TV’s name is “Living room TV” to start with and can be changed on the iPad. Several TVs can be paired from version 14.0. The TV remembers up to 20 devices.

### Profiles

Profiles are only on the LG TV and the Apple TV. Each has its own local library and choice of library, Continue Watching, watched marks and next episodes, TorBox library, Trakt sign-in, key for The Movie Database, Stremio addons, YouTube button, accent, wallpaper, and languages for sound and subtitles. The TV’s name, its certificate and the posters it has fetched are shared.

- **To start with** there is one profile, with everything that was on the TV before. Every device linked to the TV belongs to it, and nothing has to be linked again.
- **The icon** is a circle in the profile’s colour with its first letter, or its number while it has no name of its own. It is at the top of the first page, Explore, Search and All titles, and opens the page **Profiles**: switch to one, add, rename or remove. There can be 8. A name has up to 24 characters. Without a name, a profile is called Profile 2 and so on.
- **Who is watching?** With more than one profile, AirTV asks this each time it starts. It does not ask when it is opened again while it is still running, or when an iPad or iPhone opens it to hand over a video.
- **Linking a device.** It is linked to one profile on each TV. With one profile on the TV, it joins that one after the code. Otherwise it then shows the profiles and **New profile**, and shares nothing until one is chosen. **Profile** in Settings, TV changes it later, without a new code. The device brings along what it has, and gets what the new profile has.
- **Handing over** changes the TV to the profile of the device. While a video of another profile plays, the device first asks: “Anna is watching on Living room TV. Play this instead?”
- **Other profiles’ devices** see only that the TV is in use, and by whom. They get no title and no remote.
- **Removing a profile** asks first. It deletes everything of that profile on the TV and unlinks its devices, which have to choose a profile again. Nothing changes on those devices, in TorBox or on Trakt. The last profile cannot be removed.
- **A profile without a device** can be chosen, and says how to link one.
- **No PIN.** Anyone at the TV can choose any profile. YouTube on the TV uses the account in YouTube’s own app.

### Main TV and connected TV

- The first TV that is paired is the main TV. **Main TV** in Settings changes it. Each iPad and iPhone has its own.
- The device connects to the main TV by itself. A TV chosen by hand is used instead until AirTV has been off the screen for an hour, or for four hours when a video was playing there.
- The **TV button** at the top right of the Library and Explore changes the connected TV. It shows from two paired TVs. The TV’s name on the remote opens the same menu.
- Positions, watched marks, Continue Watching and Up Next go to and come from the main TV only. From another TV, only the places of videos that this device sent there are taken in, and of the next episodes that followed them. The library, key, addons and look go to every TV when it is connected.
- **Forget this TV** forgets the connected one. When that was the main TV, the next one takes its place.

### Apple TV

- It announces itself like the LG TV, with `kind=appletv`, and uses the same messages, ports and pairing code. `welcome` adds `kind`, `app` and `isEmpty`.
- It gets `matches` (which files belong to which titles) and `choices` (languages and hidden files) instead of `library`, and reads TorBox by itself.
- **Switch on and open from here** in Settings asks the Apple TV for a code of four digits once. After that, a handoff wakes it, opens AirTV and waits up to 30 seconds for it. The volume in the remote uses the same connection.
- Without that, AirTV has to be open on the Apple TV, and the app says so.
- When a video starts, AirTV asks the TV for its frame rate and HDR, if Match Content is on in the Apple TV’s settings. It waits up to 6 seconds for the picture to come back.
- **Last crash.** If AirTV closed by itself, Settings shows this line the next time, with where it happened. It has no titles, links or keys.

### Is the TV on?

1. The iPad tries port 3001 at the saved address, waiting up to 1.5 seconds.
2. **No answer:** it looks for the TV by name for 2 seconds, in case its address changed. If that finds nothing, the TV is off.
3. **An answer:** it asks for the power state (`com.webos.service.tvpower/power/getPowerState`). Active Standby, Suspend, Power Off, or a change towards one of these, means off. Anything else means on.
4. If the TV will not share its power state, an answer on port 3001 counts as on (T9).

### Waking the TV

AirTV uses the MagicPacket shortcut you already have, and the video keeps playing on the iPad throughout. iOS does not let an app run another app’s shortcut directly. Since iOS 27, though, Shortcuts can [run an automation when a notification arrives](https://www.macstories.net/ios/deflector-turns-ios-27-notification-triggers-into-a-shortcut-launcher/), without opening. AirTV sends that notification to itself.

**Setting it up, once on each device.** Settings shows these steps:

1. Allow notifications from AirTV. It sends no other kind.
2. In Shortcuts, create an automation for when a notification arrives from AirTV with “AirTV wake” in its title. Its action runs your MagicPacket shortcut.
3. Leave the automation on, without asking for confirmation.
4. In AirTV, type the shortcut’s exact name. Only the backup method uses it.
5. Switch the TV off and tap **Test**. It passes when the TV answers.

**When you tap a TV that is off:**

1. The video keeps playing. A small line over it says “Waking Living room TV”, with **Cancel**.
2. AirTV sends the “AirTV wake” notification to itself, with no sound or banner. Your automation runs the shortcut, usually about a second later.
3. AirTV checks for the TV once a second. If there is no answer, it sends the notification again after 3 and 8 seconds, because [iOS can miss one](https://developer.apple.com/forums/thread/852334). A repeated wake signal does no harm.
4. When the TV answers, the handoff continues by itself. The iPad is still playing.
5. After 45 seconds, the line says “The TV did not switch on”, with **Try again** and **Keep watching here**. The video has not stopped.

If notifications are blocked while AirTV is on screen, T3 tries again with a visible banner before moving to the backup.

**Backup method.** AirTV uses this if notifications are off, if T3 fails, or when you tap **Try again**. It opens `shortcuts://x-callback-url/run-shortcut` with the shortcut’s name and three return addresses: `airtv://wake/done`, `airtv://wake/cancelled` and `airtv://wake/failed`. This is [Apple’s documented method](https://support.apple.com/guide/shortcuts/use-x-callback-url-apdcd7f20a6f/ios), and it shows Shortcuts for a moment. The sound carries on meanwhile. If iOS stops it, the video resumes as soon as AirTV returns.

On **cancelled** or **failed**, the two choices in step 5 appear at once. If neither method is set up, AirTV asks you to switch the TV on, waits in the same way with the video playing, and links to the setting.

If you leave AirTV while the TV wakes, the video carries on in picture in picture, or pauses if that is not possible. The handoff waits for 3 minutes and continues if you come back in that time.

## Handoff

**The iPad keeps playing until the TV starts:**

+ You tap the TV; tracks checked
+ Is the TV on?
+ Run the MagicPacket shortcut · iPad plays on, for up to 45 seconds
+ Open AirTV on the TV
+ Send link, position and tracks
+ TV playing?
+ iPad simply keeps playing · The reason is shown
+ iPad pauses, becomes remote (highlighted)
+ You tap the TV; tracks checked → Is the TV on?
+ Is the TV on? → Open AirTV on the TV: yes
+ Is the TV on? → Run the MagicPacket shortcut: no
+ Run the MagicPacket shortcut → Open AirTV on the TV: TV answers
+ Open AirTV on the TV → Send link, position and tracks
+ Send link, position and tracks → TV playing?
+ TV playing? → iPad pauses, becomes remote: yes
+ TV playing? → iPad simply keeps playing: no, after 30 seconds

The iPad keeps playing at every step, including while the TV wakes. It pauses only when the TV’s video is moving. If the handoff fails, there is nothing to resume, because the iPad never stopped.

1. **Open.** The iPad connects to AirTV on port 8766. The service can keep running after the TV app closes, so the welcome message says whether the app is on screen. If it is not, or there is no answer, the iPad opens the TV app through LG’s remote connection. It then checks every half second for up to 15 seconds until the app is on screen. No link or key is included when opening the app, because the TV may log it.
2. **Send.** Once the app is on screen, the iPad reads its own position and sends `handoff`. It asks for a point slightly ahead: the slowest of the last five loading times plus 2.5 seconds, or 7 seconds the first time. It also says when it will reach that point. Loading times just after a wake are kept separately, because the TV may be slower then.
3. **Load.** The TV shows the title and AirTV’s icon, large, at once, and loads the video at that point.
4. **Play.** If the TV is ready early, it holds the first picture and starts at the moment the iPad arrives there, allowing for the TV’s own delay. That allowance begins at 0.9 seconds. After each handoff the TV measures how far off it was and adjusts it, up to 3 seconds. If it is late, it starts at once, and that much of the video repeats. It reports `started` once the position is within 5 seconds of the one asked for and moving, with the time it took to load, not counting any wait.
5. **Finish.** The iPad pauses as soon as `started` arrives, saves and becomes the remote. Both may be heard for a fraction of a second.
6. **Fail.** After an error, or 30 seconds without `started`, the iPad tells the TV to stop trying and keeps playing, with the reason shown.

If the iPad is already paused when you tap, or you pause it while waiting, the TV starts from that exact position as soon as it is ready. If you skip after the handoff is sent, the iPad sends it again for the new place. If the video ends first, the handoff is cancelled.

A second handoff, from either device, replaces the first. The latest command always wins.

### Messages

Messages are JSON text. Each has `v` (always 1), `type`, `id` and `body`. Replies repeat the `id`. Positions and lengths are in seconds, and times are in milliseconds since 1970. Unknown message types are ignored. A different `v` gives the “Update AirTV” error.

| Message | From | Body |
| --- | --- | --- |
| `pair.start` | iPad | `deviceId`, `deviceName` |
| `pair.code` | iPad | `code` |
| `pair.done` | TV | `tvId`, `tvName`, `secret`, `profiles`, `profile`, `group` |
| `hello` | iPad | `deviceId`, `secret`, `time`, `lastSync` |
| `welcome` | TV | `tvName`, `appVersion`, `time`, `state`, appOpen, `hasKey`, `stremio`, `look`: when the look it has was changed, `profiles`: the `id`, `name` and `colour` of each, `profile`: that of this device, left out until it has chosen one, and `group`: the key of that profile |
| `profiles` | TV | `profiles`, `profile` and `group`, after any change to them |
| `profile.set` | iPad | `id` of a profile, or `name` for a new one. The only message besides `device.forget` that a device without a profile can send |
| `profile.done` | TV | `profile`. The TV then closes the connection, and the device connects again for its new profile |
| `key.set` | iPad | `torboxKey` |
| `handoff` | iPad | `file`, `link`, `title`, `folder`, `position`, `duration`, `audio`, `subtitle`, `srt`, `next`, tracks, `deviceName`, playAt, source, `replaces`: take the place of another profile’s video |
| `started` | TV | `file`, `position`, `loadTime` |
| `failed` | TV | `file`, `reason` |
| `control` | iPad | `action`: `play`, `pause`, `seek`, `audio`, `subtitle`, `next` or `stop`; and `value` |
| `state` | TV | `status`, `file`, `title`, `folder`, `position`, `duration`, `audio`, `subtitle`, `tracks`. The devices of another profile get `idle` with `busy`: the name of the profile that is watching |
| `positions` | Both | Position records changed since the last sync, up to 500 at a time. A record from a mark by hand also carries `marked: true`. |
| tv.rename | iPad | The new TV name |
| device.forget | iPad | Nothing; the TV removes the device that sent it |
| `error` | Both | `code` |
| `upnext` | Both | `episodes`, `read` and `hidden`: Trakt’s Up Next, with a `release` for episodes that are not out yet, when it was read, and the shows removed by hand. The newest reading wins. |
| `local` | Both | `entries`, up to 400 at a time: `id`, `changed` and either `removed` or the title’s `name`, `originalName`, `year`, `genres`, `rating`, `poster`, `backdrop`, `language` and `themes`. Everything after `hello` and `welcome`, and then each change. The TV passes on what was new to it. Only for the main TV. |
| library | iPad | version, part, parts, movieKey, titles. Each title has its details and files. The TV’s welcome message says which version it has, in library. |
| `stremio.set` | iPad | addons: each one’s address and name |
| `addons` | iPad and TV | entries: for each addon `id` (a SHA-256 of its address), `changed`, and its address and name, or `removed`. A TV that takes it says `sharesAddons` in `welcome`; older ones still get `stremio.set` |
| `look.set` | iPad | `accent` and `onAccent` such as `#FFB020`, `picture`: a frosted JPEG of 640 by 360 as Base64, or empty, `art`: whether titles use their own picture, and `changed`. The TV keeps the look that was changed last on any device. It is sent only to a TV whose `welcome` has `look`. |
| `refresh` | TV | Nothing. Asks a paired iPad or iPhone to refresh its TorBox lists and Trakt history. Each refreshes once at a time. |

- **`file`** is the permanent file ID, such as `torrent:123:4`.
- **`audio`** is the track’s place among audio tracks, counting from 0.
- **`subtitle`** is `off`, `text:<place among text tracks>`, `srt:<file ID>`, `web:auto` to let the TV find English subtitles, or `web:<file number>:<shift in milliseconds>:<speed>` for one that was found.
- **`next`** lists up to 50 videos that come next, each with its file ID and title, so that Play next works without the iPad.
- **`status`** is `idle`, `loading`, `playing`, `paused`, `buffering`, `ended` or `error`.
- **`failed`** has the reason `busy` when another profile’s video plays and `replaces` was left out, and `noProfile` when the device has not chosen one.
- **`state`** is sent to every connected device of the profile once a second while playing, and at once after any change.
- **Any message before `hello` or `pair.start`** closes the connection. A check is sent every 10 seconds, and two missed replies close it.
- **`tracks`** lists the language, name and format of each audio track and each text subtitle, so the TV can show them in its menus.
- **`srt`** lists the file ID and name of each separate SRT file.
- **`playAt`** is the time the iPad will reach `position`, corrected for any difference between the two clocks. It is left out when the iPad is paused, and the TV then starts as soon as it is ready.
- **`source`** is where a video that came from an addon came from: its title ID, name and kind, season and episode, and the addon’s name. It is left out for a video in the library.
- For a video that plays through an addon’s own link, `source` also has `link` and `fileName`, and `state` has the `source` of what plays, so that the video can move back. `failed` can have the reasons `ended` and `waiting`.

### Sharing positions

This is only for the main TV. After `hello`, both sides send the records changed since they last met. The newer change to each file wins. The TV keeps the newest 3,000 records, which is how the iPad and iPhone share positions (D11).

## TV app

The TV app draws the screens and plays the video. The background service handles the network, storage and TorBox. They talk through the TV’s internal message system, and the app starts the service when it opens.

### Screens

| Screen | Contents and behaviour |
| --- | --- |
| Ready | One row of buttons: Search, Explore, YouTube, Twitch, Settings, More, and Refresh at the right end. More has All titles and a page for each kind. Then rows for Continue Watching, Recently added, TV shows, Movies and Other videos. Each row shows 24 titles. View all, beside the heading and at the end of the row, opens every title with the same filters as on the iPad. Up reaches the button beside the heading, and Down goes past it. Long names wrap below the picture. Continue Watching leaves out videos that are not in the library. OK opens a title’s page, or plays from Continue Watching with a link the TV requests itself. While AirTV opens, only its icon shows, large. Without a library: “Ready to play”, a hint and the Continue Watching cards. |
| Pairing | The six-digit code and **Cancel**. It closes when pairing finishes or the code expires. |
| Player | Full-screen video with a panel showing the title, “Continued from \<device name>”, position, audio, subtitles and pause |
| Play next | Shown at the end when there is a next video: **Play next** and **Back**. It returns to Ready after 5 minutes. |
| Error | One sentence with **Try again** and **Back** |
| Title | Picture, year, age rating, score, genres, description and up to 6 actors. Play or Resume, From the beginning and Choose a file. A title that is not in TorBox has **Play** in place of “Not in TorBox” when addons are added, as do its episodes; Play comes first and Back is on its right. Shows add every season and episode, from TorBox and The Movie Database, opening at the current one; an episode not in TorBox opens the stream list. A separate Specials section lists every Special, with a length filter beside the season buttons. Episode cards show the first release date below the runtime. Back returns to the same place in the library. |
| Stremio addons | The addons kept on the TV, each with its name, host, Test and Remove. A field and Add addon add one here too. Remove is asked first. Back returns to Settings. |
| Settings | For the profile on the screen: Profiles, Library, Stremio addons, Twitch, and the linked iPhones and iPads with **Unlink**, which is asked first. Unlinking the last one removes the library, addons and sign-ins from the TV |
| Twitch | Live channels you follow, with picture, game, number of viewers and title; channels that played on this TV; and a field for another channel. They play in AirTV |
| Twitch settings | What the Twitch button opens: the live channels or a Twitch app. On the LG TV the app is chosen from a list or by app id. Signing in shows a code for twitch.tv/activate, with the Client ID from the iPhone or iPad |
| Adding | The title and “Adding to Torbox, please wait.” while a chosen stream is added to TorBox. |

### Remote buttons

| Button | In the player | Elsewhere |
| --- | --- | --- |
| OK | Pauses or plays when the panel is hidden; presses the chosen button when it is shown | Selects. Holding it on a play button, episode, season or card opens its menu: TorBox, Stremio Addons and the other options. |
| Left, right | Skips 10 seconds when the panel is hidden or the progress bar is chosen | Moves |
| Up | Opens the panel, with audio chosen first | Moves |
| Down | Closes the panel | Moves |
| Back | Closes a menu, then the panel, then stops and returns to Ready | Goes back one page, also when it is held; from Ready, closes AirTV |
| Play, Pause, Stop, Rewind, Fast forward | Do what they say; the last two skip 30 seconds | Nothing |

The panel hides after 5 seconds of playing, and stays while paused. Holding left or right repeats the skip, and the video moves only when you let go.

### Starting a video

This follows the second TV test.

1. Create a video element with one source, labelled `video/mp4` for every file, with the start position passed in LG’s [`mediaOption`](https://webostv.developer.lge.com/develop/guides/mediaoption-parameter) setting in milliseconds. The label `video/x-matroska` is never used, because the TV refuses it.
2. Ignore a reported position of 0 until it is close to the one asked for, because the TV reports 0 first.
3. If this fails or takes 15 seconds, load the link once with no label, then skip to the position.
4. If that also fails or takes another 10 seconds, send `failed`.
5. If the TV service finds the link was refused, it requests a new one with the stored key and starts again at step 1, once. During a handoff, all of this stays inside the iPad’s 30-second limit.

The same link recovery applies if playback stops midway, for example after a long pause.

### Tracks

- **Audio** is switched with the video element’s `audioTracks` list, [as LG’s forum describes](https://forum.webostv.developer.lge.com/t/video-multi-audio/24156). If that does not work in T7, the TV’s media service (`selectTrack`, type `audio`) is used. If neither works, the TV plays the file’s default audio and hides the audio button.
- **Embedded text subtitles** are switched with the TV’s media service: `setSubtitleEnable`, then `selectTrack` with type `text`. This worked in the second TV test. If a file mixes image and text subtitles and the wrong one appears in T7, tracks are counted across all subtitles instead of text ones only.
- **Separate SRT files** are downloaded by the service, up to 5 MB, and drawn by the TV app: white text with a dark outline, centred near the bottom. Files are read as UTF-8, then as Windows-1252 if that fails.
- **English subtitles found online** are looked for by the service with the rules under English subtitles, and drawn in the same way as separate files.
- **Track names** come from the iPad’s handoff. When the TV starts a video by itself, it uses the tracks saved from last time, or shows “Track 1”, “Track 2”.

### Background service

- It listens on port 8766, announces `_airtv._tcp` with the TV’s name, and stays running after the app closes. After a TV restart it starts when AirTV is next opened.
- It creates its own certificate the first time it runs, and keeps it. A new certificate means pairing again.
- It stores its certificate, paired devices, the TorBox key and position records in [the TV’s database](https://webostv.developer.lge.com/develop/guides/db8-basic).
- It saves the position every 5 seconds, so a power cut loses at most that much.
- If the port is in use, it tries 8767 to 8770 and announces the one it used. The iPad tries the same range.

### Look

Colours, sizes and focus rings follow the approved mockups, at 1920 by 1080. The app icon is the amber play symbol on a dark background, as on the iPad and iPhone in dark mode. In light mode their background is light. While AirTV opens and while a video loads, the same symbol shows large in the middle of a dark screen. The accent and wallpaper come from the iPad or iPhone, in their dark version. A title’s page lies over its own picture, shrunk to 14 pixels across, stretched and darkened, so nothing is blurred live. A watched video’s picture is darkened, with an amber tick. Panels are plain and translucent with no live blur. Text is at least 28 pixels tall.

## Trakt

The iPad and iPhone app shares everything with Trakt, in both directions. From build 0.15, the TV app also tells Trakt what is watched on it. The rules below follow [Trakt’s own API description](https://github.com/trakt/trakt-api).

### Signing in to Trakt

1. In Settings, tap **Sign in** under Trakt. The page links to Trakt’s site, where you create an app entry of your own. If Trakt asks for a redirect URI, it is `airtv://trakt`.
2. Enter the entry’s Client ID. No Client Secret is needed.
3. AirTV shows a code. **Copy the code and open Trakt** opens Trakt’s site, where you paste it and allow AirTV.
4. AirTV notices this by itself and starts the first sync.

The Client ID and the sign-in are kept in the Keychain of that device, and each device signs in once. A sign-in lasts 7 days, and AirTV renews it before it ends. If Trakt refuses, Settings asks you to sign in again. Signing out also ends it on Trakt’s side.

### What is shared

| In AirTV | On Trakt |
| --- | --- |
| A video is watched to 90% | A play with the time it was watched |
| The same video is watched again | Another play, if it ends later than the last play by at least half the video’s length, and at least 5 minutes |
| A video is marked as watched by hand | A play with the current date and time, on the iPad, iPhone and TV. A play that Trakt already has from about that moment is not added twice. |
| A video is left between 1 minute and 90% | Its place, as a percentage, once the video is closed |
| A video is removed from Continue Watching, finished, or marked as unwatched | Its place is removed. Plays stay. |

| On Trakt | In AirTV |
| --- | --- |
| A play that is newer than AirTV’s own record | Marked as watched, with Trakt’s date |
| A place that is newer than AirTV’s own record | In Continue Watching. The place is that share of the video’s length. If AirTV does not know the length yet, it uses Trakt’s, so the place can be a little off. |
| A show is in Up Next | Its next episode stands in Continue Watching with **Next episode**, also when it was watched before. A watched mark stays. It is not sent back to Trakt as a place. |
| A play is removed | Nothing changes, and AirTV does not add it again |

- **Only titles found in The Movie Database** are shared, by their number there, with the season and episode. Everything else stays in AirTV.
- **The newest action wins** for each movie and episode, whichever file it was.
- **Rewatching.** A video you start again after finishing it is in Continue Watching, because AirTV decides this by itself. Trakt gets the place and later the new play. Its own page shows a finished show as finished, because rewatch progress there is for paying members.
- **Up Next** is the list that Trakt’s own web app uses for its shelf. Each show has one card: the video you started, when that happened after the last play in Up Next or is the next episode itself, and otherwise the next episode. An episode finished in AirTV leaves at once, before Trakt has answered again. Continue Watching holds the 20 newest cards.
- **An earlier episode overrides Up Next.** Trakt counts on from the furthest episode. If the show’s last play in Trakt’s history is an earlier one, its card shows the episode after that play: with S1 E11 watched last, S1 E12 or the first of season 2 instead of S3 E4. Marks by hand count, because they are plays on Trakt too. Specials do not count, and of episodes marked at the same moment the furthest does. The episode after comes from The Movie Database, as for the Next episode button. Until it answers, Trakt’s own next episode stays. Playing a later episode ends the override.
- **Shows that Up Next lacks follow the same rule.** AirTV adds one when its last play in Trakt’s history is of an earlier episode than one you watched or left partway before. An episode left partway keeps its place, and gives way until you reach it or play it again. A finished show that you start again leaves the shelf 90 days after its last play, or when you hide or drop it on Trakt after that play. AirTV adds only episodes up to the furthest one you had reached, because later ones may not be out yet.
- **A next episode that is not out yet** stands in Continue Watching when you have watched everything before it. The place of the play icon and **Next episode** has **Releasing on 2027/01/05 at 21:00**, in the time zone of the device. The episode comes from The Movie Database and its moment from Trakt. When Trakt has no moment, The Movie Database gives only the day, and without either the card says **Release date not known**. Choosing the card opens the show. Once the episode is out, the card is a usual next episode. An episode that neither site lists has no card, and one that is already in TorBox can be played as usual. AirTV looks at the 40 shows watched last, and reads each date again after a day.
- **A next episode that is not in TorBox** says so on its card. Choosing it does what the player’s Next episode button does: the stream of the addon that the show’s last addon video came from is taken at once, and otherwise the streams are listed. Without addons, AirTV says that the episode is not in the library.
- **Remove from Continue Watching** leaves the show out on every device until another episode of it is played. Nothing changes on Trakt.
- **Until Up Next has been read once,** AirTV works out the next episode itself: the first one in the library after the last play. If a later reading fails, the last list stays.
- **To compare with Trakt’s app,** Settings has **Up Next** under Trakt, with every show Trakt returned and its next episode.
- **A file with several episodes** counts for all of them when it is finished. Its place is not shared.
- **From the TV.** If the TV is not signed in to Trakt, what you watch there reaches Trakt when an iPad or iPhone that is signed in next connects to the TV. Plays keep their own date. Places get the time at which they are sent. What comes from Trakt goes to the TV in the same way.

### Playing now

From build 0.14, Trakt shows what is playing on this device, or on the TV while this device is connected to it.

- AirTV looks every 2 seconds and tells Trakt when a video starts, pauses or closes, or when its place is more than 30 seconds from what Trakt expects, such as after a skip. A change counts when it is still there at the next look, so a short pause or the move to the TV sends nothing.
- Trakt follows the time by itself in between.
- Pausing or closing leaves the place on Trakt. It never counts as a play. If the video was finished, or a watched video was only looked at for less than a minute, AirTV removes that place again.
- If Trakt cannot be reached, AirTV tries again after 30 seconds. If AirTV closes unexpectedly, Trakt stops showing the video once it would have ended.
- Files with several episodes, and videos without a match, are not shown.

### Trakt on the TV

1. In Settings on the iPad or iPhone, under Trakt, tap **Sign the TV in** while the TV is connected. AirTV shows a new code, which you approve on Trakt’s site with the same account. It passes the sign-in to the TV over their own encrypted connection.
2. The TV needs a sign-in of its own, because Trakt lets each one be renewed by one device only. The Client ID is shared.
3. The TV then tells Trakt what is playing on it, where it was left, and what was finished on it. This also works while the iPad and iPhone are off.
4. Marks by hand on the TV go to the TV’s own Trakt account too, at the time they were made, also for a video that came from an addon and is not in the library. What was watched elsewhere still goes through the iPad or iPhone.
5. **Sign the TV out** ends it, and so does forgetting the last device. Signing the iPad out does not sign the TV out.

**No double plays.** The devices follow the same rules:

- The device on which a video ends adds the play. Another device leaves it for 10 minutes, and then adds it only if Trakt still does not have it.
- A mark as watched by hand waits for the device that made it to tell Trakt itself; a mark made on the iPad or iPhone is always told from there. A play Trakt already has from about the same time is not added twice.
- Before the TV adds a play, it asks Trakt whether there is one at about the same time: within half the video’s length, and at least 5 minutes.
- When a video moves to the TV, the iPad says nothing about a pause, and the TV carries on. When it moves back, the iPad tells the TV that it has taken over, and the TV says nothing about the end.
- If Trakt cannot be reached, the TV keeps the play, also when it is switched off, and tries again every minute while AirTV’s service runs.

### When it syncs

- When the app opens or returns, if the last sync was over 5 minutes ago
- A second after a video closes, and a few seconds after a mark or after the TV stops
- When you pull down in the library, or tap **Sync now** in Settings

AirTV first asks Trakt whether anything has changed, and reads only new plays. Up Next is read again after a play, after a show is hidden or dropped on Trakt, and when it is over an hour old, because new episodes come out. Everything is read again once a week, which finds plays added with an old date. Changes are sent at most once a second, as Trakt asks. If Trakt is busy or offline, nothing is lost, and the next sync sends it. Syncing waits until **Finding details** has finished.

## Messages you may see

| Situation | Wording | Choices |
| --- | --- | --- |
| Wrong TorBox key | TorBox did not accept this key. Check it and try again. | Edit |
| TorBox not answering | TorBox is not responding. Your saved library is still here. | Try again |
| File gone | This video is no longer in TorBox. | OK |
| Video will not play on the iPad | This video could not be played. | Try again, Close |
| Only DTS or TrueHD audio | This video’s sound only works on this device, not on the TV. | OK |
| Picture format not supported | The TV cannot play this type of video. | OK |
| Image subtitles | This video’s subtitles cannot be shown on the TV. | None; hides after 5 seconds |
| No English subtitles exist | No English subtitles were found. | None; hides after 5 seconds |
| The subtitle service does not answer | English subtitles could not be loaded. | None; hides after 5 seconds |
| Subtitles could not be lined up | These subtitles may not be in time. Move them in the subtitles menu. | None; hides after 5 seconds |
| Dolby Vision | Colours may look wrong on the TV. | Play anyway, Keep playing here |
| TV did not wake | The TV did not switch on. | Try again, Keep watching here |
| No wake shortcut | Switch the TV on to continue. | Set up waking, Cancel |
| Handoff failed | The TV could not play this video. | Try again, Keep watching here |
| TV identity changed | This is not the TV you paired. Pair again if you reinstalled AirTV on it. | Pair again, Cancel |
| Versions differ | Update AirTV on the TV and on this device. | OK |
| Another profile is watching | Anna is watching on Living room TV. Play this instead? | Replace, Cancel |
| No profile chosen yet | Choose your profile on Living room TV first, in Settings, under TV. | OK |
| Adding to TorBox | Adding to Torbox, please wait. | Cancel on the iPad; none on the TV |
| Torrent not cached | This torrent is not cached in TorBox. | Try again |
| Torrent refused | TorBox did not take this torrent. | Try again |
| Opening a stream | Opening the stream, please wait. | Cancel on the iPad; none on the TV |
| Link does not work any more | The addon’s link does not lead to the video any more. Choose a stream again. | Try again |
| Link is not ready | The debrid service is still fetching this video. Try again in a few minutes, or choose another stream. | Try again |
| Stream list empty | The addons have nothing for this title. With a filter on: Nothing matches these filters. | Close on the iPad; Back on the TV |
| Addon did not answer | This addon is not responding. | None on the iPad; Back on the TV |
| Addon address wrong | That is not an addon address. | None |
| Imported file is something else | This is not a file with AirTV settings. | OK |
| Imported file has a mistake | This file can’t be read. The problem is near line 12. If you edited it, check for a missing comma, quotation mark or bracket. | OK |
| One part of the file is wrong | The part “addons” of this file can’t be read. If you edited it, compare it with a new export. | OK |
| Imported file is too new | This file was made by a newer version of AirTV. Update AirTV on this device first. | OK |

## Security

- The TorBox key goes only to TorBox and to the paired TV. Anyone with root access to the TV could read it there (D1).
- The iPad accepts only the TV certificate it saved at pairing. The TV accepts only devices that hold their pairing secret.
- LG’s remote connection carries nothing secret.
- An iPhone or iPad lets another one control it only when that one proves that it is linked to the same profile on the same TV, or, without a TV, that it has the same TorBox key. The keys themselves are never sent between them. The addresses of videos go only over that encrypted connection.
- Pairing assumes your home network is safe during those two minutes. After that, other devices on the network cannot read or control AirTV.
- **Forget this TV** makes the TV delete that device’s secret. When the last device of a profile is forgotten, the TV also deletes that profile’s TorBox key.
- **An exported file** holds your keys and addon addresses as plain text, because you want to be able to edit it. AirTV warns before it makes one, and never sends it anywhere by itself. Anyone who has the file can use your accounts.
- **The problem report** holds the last 500 events: app versions, screens opened, error codes, track formats and timings. It also has the last 150 events from before AirTV was last opened, a note when the screen stopped responding for more than 3 seconds, and the place in the code that iOS recorded for a crash or freeze. Titles, file names, links, keys and network addresses are never written to it.

## Builds

| Build | Runs on | Steps | Result |
| --- | --- | --- | --- |
| iOS (`ios.yml`) | GitHub’s [`xcode-27` runner](https://github.blog/changelog/2026-10-15-xcode-27-runner-image-generally-available/) | Create the project with XcodeGen, build unsigned for devices, test the rules on Linux | `AirTV.ipa` for Sideloadly, and `AirTV-AppleTV.ipa` for atvloadly |
| Apple TV (`appletv.yml`) | `macos-26`, which is free more often | Builds only the Apple TV app, and fails without AVKit | `AirTV-AppleTV.ipa` |
| Apple TV player (`appletv-player.yml`) | `macos-26` | Plays a sample in a simulated Apple TV, chosen there and handed over | Pass or fail |
| iPadOS 16 (`ipados16.yml`) | `macos-26-intel` | `prepare.py`, then a check for what iPadOS 16 lacks, then the build | `AirTV-iPadOS16.ipa` |
| iOS 12 (`ios12.yml`, pull request 9) | `macos-15-intel`; `macos-15` for the simulator | `prepare.py`, checks of the engine, the build, a check that iOS 12 can open it, and the connection to the TV service | `AirTV-iOS12.ipa` |
| LG TV (`tv.yml`) | GitHub on Linux | Check types, run tests, package with LG’s `ares-package` | `airtv.ipk` and an install script for SSH |
| Connection (`connection.yml`) | `xcode-27` | The iPad’s connection code against the TV service | Pass or fail |

- Each runs when its own files change, and on request. `[skip ci]` in a commit message starts none. The iPadOS 16 app does not build by itself after a change in `ios/`: start it by hand. The simulated iPads for iOS 12 run only by hand or with `[screens]` in the message.
- Results are kept for 30 days, and tagged versions are kept as GitHub releases.
- Tests use made-up library data. No key, link or home address is stored in the repository or in GitHub.
- A check on every change searches for anything that looks like a key, a link with a token or a home network address, and fails the build if it finds one.
- The iOS app’s screenshots on a simulated iPad and iPhone run only by hand or for a tag, because the simulator hangs GitHub’s Macs.

**iOS permissions.** The app declares local network use, the Bonjour types `_airtv._tcp` and `_airtv-device._tcp`, the `airtv` link scheme, notifications, playing sound in the background (for picture in picture and the backup wake method) and permission to open `shortcuts` links. It uses Apple’s Network framework for both TV connections. Finding the TV through Bonjour [does not need Apple’s special permission](https://developer.apple.com/forums/thread/803362), so a free account is enough.

### Order of work

1. Create the repository and the two builds, then run T1 and T3 with a small app that plays one video and runs your shortcut.
2. TV player and service, with T4 to T10.
3. iPad and iPhone library and player, with T2.
4. Pairing, handoff, waking and the remote.
5. Accessibility, wording and speed.

You install and try the result of each step before the next one starts.

## Acceptance tests

The first release is ready when all of these pass on your iPad, iPhone and TV.

| ID | Test | Passes when |
| --- | --- | --- |
| A1 | Enter the TorBox key | All your videos appear in their folders, with nothing missing compared with TorBox |
| A2 | Open the app again | The library appears in under 1 second |
| A3 | Play an MKV and an MP4 on the iPad | Each starts in under 3 seconds, with picture, sound and subtitles |
| A4 | Resume a video | It starts within 2 seconds of where you left it |
| A5 | Pair the TV | Done once, and still works after the TV restarts |
| A6 | Hand off with AirTV open on the TV, 5 times | The middle time is under 4 seconds; under 8 is accepted (R3). The TV starts within 2 seconds of the iPad’s position at that moment. |
| A7 | Hand off with AirTV closed on the TV, 5 times | The middle time is under 8 seconds |
| A8 | Hand off with the TV off | The video starts on the TV without another tap, within 2 seconds of the iPad’s position. The iPad plays without a break until then, and Shortcuts does not appear (unless T3 led to the backup method). |
| A9 | Use every control on the remote screen | Each takes effect in under 0.3 seconds, apart from the time a skip takes to load |
| A10 | Lock the iPad for 10 minutes during TV playback | The TV keeps playing and the remote reconnects |
| A11 | Move the video from the TV to the iPad with Play on | The video returns to the iPad within 2 seconds of the TV’s position |
| A12 | Watch on the TV, then open the iPhone | The iPhone shows the new position |
| A13 | Pause on the TV for 4 hours, then play | It continues, with a new link if needed |
| A14 | Hand off your PGS video, a DTS-only file and a file the TV cannot play | Each shows the right message and the iPad never loses its place |
| A15 | Finish a video in a folder | It is marked watched, and Play next offers the right one |
| A16 | Read a problem report | It has no titles, links, keys or addresses |
| A17 | Start a video while music plays, then open Control Centre | The music stops, and Control Centre shows and controls the video |
| A18 | Leave the app during a video and come back | The video carries on in a small window with subtitles, then returns to the player (unless T11 led to pausing) |
| A19 | Open the library after matching | Each movie and show appears once, on the iPad and the TV, also when it has several files |
| A20 | Open a show you are watching | It opens at the right season and episode, and Resume starts at the right place |
| A21 | Touch and hold Play on a title with several files, and choose another | That file plays from the same place, and is the one that plays next time |
| A22 | Open Explore, then a title you have and one you do not | The one you have is marked and plays. The other shows its details and “Not in TorBox”. The same happens on the TV. |
| A23 | Search for a movie or show by name, on the iPad and with the TV remote | It appears among the first results |
| A24 | Touch and hold a card and choose another title | The right title is among the suggestions or found by searching, and the card changes at once |
| A25 | Lock the iPad while an HDR video plays in the small window, unlock it, and press play there | The colours are the same as in the app |
| A26 | Pause and resume the TV from Control Centre, and change its volume from another app | Both work, and Control Centre shows the title, episode, series and poster |
| A27 | Start another video on the iPad while the TV is playing | It replaces the video on the TV, and the old one keeps its place |
| A28 | Play more than 60 seconds of a watched episode again, then close it | It is back in Continue Watching and resumes where you closed it |
| A29 | Mark all up to an episode as watched, on the iPad and then on the TV | The show carries on at the next episode, and the other device shows the same marks |
| A30 | Open a show from far down the library and go back, 20 times | AirTV never freezes or closes |
| A31 | Filter the library by two things at once, and by Without details, on the iPad and the TV | Both show the same titles |
| A32 | Swipe down on the remote screen while a video plays on the TV | The page you came from is back, and the TV plays on |
| A33 | Resume a video on the iPad, 5 times | It starts at most about 10 seconds before the saved place, and sooner than build 0.11 did |
| A34 | Finish an episode, then finish it again later, with a free Trakt account | Trakt’s history has two plays with the right times |
| A35 | Start a watched episode again, stop halfway and sync | It stays in Continue Watching in AirTV, also after opening the app again |
| A36 | Mark an episode as watched on Trakt’s site, and finish another on the TV with the iPad’s app closed | After the iPad connects, all three show both as watched |
| A37 | Play, skip, pause and move a video to the TV while watching your profile on Trakt’s site | Trakt shows it as playing within 10 seconds, follows the skip, and stops showing it after the pause |
| A38 | Sign the TV in to Trakt, close AirTV on the iPad and iPhone, and finish a video on the TV | Trakt shows it while it plays, and has one play at the end, also after the iPad has connected again |
| A39 | Start a video on the iPad, move it to the TV, back to the iPad, and to the TV again, and finish it there | Trakt shows it as playing throughout and has exactly one play |
| A40 | Play a popular show on the iPad and on the TV, and use the button during the intro | The video goes on where the intro ends |
| A41 | Choose Next episode during the credits, when the next episode is in another folder | The right episode plays, and the first one is marked as watched in AirTV and on Trakt |
| A42 | Open Explore on the iPad and the TV after watching something | Both show the new rows, with titles like the ones watched last |
| A43 | Leave AirTV open for 10 minutes with titles that have no details | The problem report says how many of them Trakt found, and no title gets the wrong details |
| A44 | Add a Stremio addon on the iPad, test it, remove it and add it again | Its name shows once it answers; removing asks first; the TV lists the same addon while connected |
| A45 | Open a title that is not in TorBox with an addon added, on the iPad and the TV | Play opens the stream list, which has title, quality, seeders, size, debrid service and addon |
| A46 | Choose a cached stream and an uncached stream from the addons | Each shows “Adding to Torbox, please wait.”; the cached one plays at once, the other when TorBox has it |
| A47 | Choose the same stream twice | It plays again without being added twice |
| A48 | Forget the last device, or clear saved data on the iPad | The TV forgets the addons too |
| A49 | Open the addon wait screen on the iPad in light mode | Replaced by A66 |
| A50 | Touch and hold an episode in Continue Watching on the iPad, and hold OK on it on the TV | **Play from the beginning** is first, **Go to show** is next, then **TorBox** and **Stremio Addons**; Go to show opens the show’s page |
| A51 | Open a show on the iPad and the TV | Every season and episode from TorBox and The Movie Database is listed; an episode not in TorBox opens the stream list |
| A52 | Open a show with Specials | A Specials section is below the episodes, a length filter sits beside the season menu, and Specials are also in the season menu |
| A53 | Look at an episode where The Movie Database has its release date | The first release date is below the runtime, on the iPad and the TV |
| A54 | Look at the Explore page on the iPad | Superseded by A67: every Explore card is the same size, with up to three lines of name |
| A55 | Open the stream list for Torrentio streams | The languages are to the right of the peers, no more than three then a count; a subtitle icon shows when Torrentio gives a hash and is absent otherwise |
| A56 | Open a movie or show on the iPad, iPhone and TV | All six places are in a glass bar at the bottom on both sizes; the sidebar is gone; Settings opens as a place. The iPhone search field above the bar is superseded by A84 |
| A57 | Pull down in the iPad or iPhone library with the TV playing another video | Trakt and TorBox are refreshed before the pull finishes, Continue Watching updates, and the TV bar appears above the bottom bar |
| A58 | Touch and hold a play button, a Library card, an Explore card and a Continue Watching episode on the iPad and TV | A Library card shows Play first, then TorBox, Stremio Addons (when add-ons are added) and the rest; a play button puts TorBox first; Continue Watching keeps Play from the beginning and Go to show first; Explore cards not in the library show only Stremio Addons; no Browse TorBox files or file-version list remains |
| A59 | Look at the Explore page on the iPad | Superseded by A67: every Explore card is the same size, with the details directly below the name and blank space below shorter names |
| A60 | Choose the skip-times option in the player on the iPad and TV | It lists the found parts with times, or says “No skip times found.”; the video plays on unchanged |
| A61 | Play a video from Explore or an addon on the iPad, iPhone or TV | Skip times appear at the right times although the title is not in the library |
| A62 | Reach a skip part with the player controls hidden | Only the skip or Next episode button is shown; it stays for the whole part |
| A63 | Reach the credits of an episode | Next episode shows only when The Movie Database has a later episode; otherwise Skip credits shows; the next episode comes from TorBox first, then from addons, and carries the audio track and subtitles |
| A64 | Mark a movie or episode as watched by hand on the iPad, iPhone or TV | Trakt gets a play with the current date and time; a second sync does not add another |
| A65 | Press Refresh on the TV Library and Explore pages | The TV asks the paired iPad or iPhone to refresh; Explore lists are fetched again; with no device, a message says to connect one |
| A66 | In light mode, open the stream list, the TorBox list and the addon wait screen from Continue Watching, then from the page of a movie or show | From Continue Watching they are light; from the title’s page they are dark, and so are the bottom bar and the TV bar |
| A67 | Look at the Explore page on the iPad and iPhone | Every title card is the same size; the name takes up to three lines and wraps; the details sit directly below the name, with blank space below shorter names; no extra requests to The Movie Database |
| A68 | Play an episode on the iPad, iPhone or TV that has no skip times, but The Movie Database lists a later episode | A Next episode button shows throughout the video with the player controls, hiding when they hide; pressing it plays the next episode by the usual TorBox-first, then addons route |
| A69 | Watch an episode of a show to its end on Trakt from another device, then look at Continue Watching on the iPad and TV | The show’s next episode appears with **Next episode**, and leaves once it is played or another play moves the show on |
| A70 | Compare Settings, Trakt, Up Next with the shelf in Trakt’s app, with a show that you are rewatching | Both have the same shows and next episodes. The rewatched one is in Continue Watching on the iPad, iPhone and TV, and its episodes keep their watched marks |
| A71 | Choose a next episode in Continue Watching that is not in TorBox, on the iPad and on the TV | The addon that the show’s last addon video came from is used at once, or its streams are listed, as with the player’s Next episode button |
| A72 | Remove a next episode from Continue Watching on the TV, then play another episode of the show | It leaves on every device, and the show returns with the episode after that play |
| A73 | Play an MKV that has subtitles in pictures or another language, then choose Find English subtitles | English words appear within a few seconds, marked as synced, and match the speech at the start, middle and end |
| A74 | Move that video to the TV, then back | The same subtitles are on, and still in time, on each |
| A75 | Do the same with a video that has no subtitles of its own | English words appear with a message that they may not be in time; Earlier and Later move them |
| A76 | With English as subtitle language, play a video without English subtitles, then the next episode | Both find subtitles by themselves; after choosing Off, the video stays without |
| A77 | Start a video from the TV’s own library and choose Find English subtitles there | The same as A73, without the iPad |
| A78 | Play an episode that had no skip times before, on the iPad and on the TV | If one of the databases has it, the skip button appears at the right time on both. The problem report names the source, such as “intro (SkipDB)” |
| A79 | Play an MKV with chapters named Intro or Credits, on the iPad and on the TV | The buttons follow those chapters exactly |
| A80 | Compare how fast a video starts with the version before | No slower on either device |
| A81 | Mark an early episode as watched, of a show that Up Next has further on, on the iPad, the TV and Trakt’s site in turn | After a sync, Continue Watching shows the episode after it on every device. Settings, Trakt, Up Next also says which episode Trakt has |
| A82 | For a show that Up Next lacks, watch an earlier episode on Trakt: once with a later episode left partway in AirTV, once with a show you have finished | After a sync, Continue Watching shows the episode after it on every device. The one left partway still resumes from its place. Settings, Trakt, Up Next says **added by AirTV** |
| A83 | Mark the latest episode of a running show as watched | After a sync, its next episode is in Continue Watching on the iPad, iPhone and TV, with its release date and time. Choosing it opens the show |
| A84 | Open every place and a folder, a show and a list in Explore, on the iPhone and iPad | Each title is on the same line as the buttons at the top right. On the iPhone, search is there on every page except Settings, and searches the library, or The Movie Database in Explore |
| A85 | Choose a photo in Settings, Appearance, Background, in light and in dark mode | Every place, page and sheet shows it with its own frosting. All text is easy to read, and nothing flashes white when a page opens, closes or is swiped back |
| A86 | Run Set AirTV Background from Shortcuts with AirTV closed, then open AirTV | The wallpaper, the accent and the icon have changed |
| A87 | Pick each accent, then Match background | Buttons, marks, the bottom bar and the TV follow. The icon changes once |
| A88 | Open a movie, a show and the remote, with Artwork on title pages on and then off | The picture fades into its frosted copy, or into black |
| A89 | Turn on Reduce Transparency, then Increase Contrast, then Reduce Motion | The plain background; almost solid cards; the bottom bar does not grow |
| A90 | Change the accent and wallpaper while the TV is connected, and restart AirTV on the TV | The TV follows within a few seconds and keeps the look. Moving through a page is as smooth as before |
| A91 | On the iPhone and iPad, drag the disc from Library onto More and up, in one movement, and let go on Settings. Do the same for Folders and for Recently added | The choices open when the disc reaches More, and the one the finger ends on opens. This replaces the six items of A56 |
| A92 | Tap More, then tap beside the choices; tap More again and choose Folders | The first tap beside them only closes them; Folders opens, and the disc stays on More |
| A93 | With a wallpaper, open every place, page and sheet on the iPad and iPhone, in light and dark mode, and turn the iPad | No white or black bar at the bottom, also in the lists of files and streams |
| A94 | Scroll down in each place | The title keeps its size and place, level with the buttons |
| A95 | Open TorBox and Stremio Addons from a poster and from a title’s page | Both open at full height |
| A96 | On the iPhone, search on a place and on a folder: type a word, delete all of it and type again. Open the keyboard on the iPad too | The keyboard stays open throughout, and the wallpaper does not move |
| A97 | Open all six places on the iPhone and iPad, and look at a watched title in light and dark mode | Every title is shown in full, also Continue Watching on the iPhone. The tick has a frosted border, through which the picture shows |
| A98 | In Explore, open Providers and choose each one in turn, on the iPad or iPhone and on the TV | Each list has titles that belong to that provider. Movies are offered for the eight that have them |
| A99 | With a wallpaper on, open every place, a folder and a page of Settings on the iPhone and iPad | The frosting ends a little below each title. In the Library it ends half way between the title and Continue Watching |
| A100 | Pair an Apple TV next to the LG TV, and send a video to each | Each video carries on from the same moment |
| A101 | Choose the TV that is not the main one, then leave AirTV for more than an hour | The device is connected to the main TV again |
| A102 | Watch something on the TV that is not the main one, with its own remote | It does not appear in Continue Watching on the iPad or iPhone |
| A103 | Send a video to an Apple TV that is asleep, after setting up opening | It switches on, opens AirTV and plays |
| A104 | Open all six places on the iPad, in both orientations | The first letter of each title is in line with the left of the content below. Titles and buttons are half way between the status bar and the end of the frosting |
| A105 | Play a video on the iPad and open AirTV on the iPhone, then the other way round | A bar with the title and the device’s name appears within 5 seconds, and opens the remote |
| A106 | Press the volume buttons while only the other device plays, in AirTV and with the device locked | The volume of the device that plays changes, and the one in your hand does not |
| A107 | With the remote for the iPad open on the iPhone, move the video to the iPhone, back to the iPad, and to the TV | Each time the video carries on from the same moment, and the remote follows it |
| A108 | With the remote for the TV open on the iPhone, move the video to the iPad | The iPad plays it within 2 seconds of the TV’s position, and the TV stops |
| A109 | Move a video to a device where AirTV is not on screen | The device cannot be chosen, and the video goes on |
| A110 | On a new install, look at the bottom bar and More | Library, Explore, Watching and More; More has Recently added, Folders and Settings. Nothing about YouTube or Twitch shows |
| A111 | In Settings, YouTube and Twitch, switch on one service, then the other, then both off | Each has its own place while it is on, with Continue Watching at the top of More. With both off, Watching is back in the bar |
| A112 | Switch YouTube on, then off, with a TV connected | The YouTube button on the TV’s first page appears, then goes |
| A113 | Open the Library after the update, then choose TorBox library in Settings | It is empty and says how to add a title; then it is as it was |
| A114 | Add a movie from Explore and a show that is in TorBox, by touching and holding | Both show in the Library. The show plays from TorBox. The menus say Remove from Library |
| A115 | With the main TV connected, add a title on one device and remove another on the TV | Both changes show on the TV and every linked device |
| A116 | Turn Wi-Fi off on the iPhone, remove a title, and connect again | It goes everywhere, and does not come back |
| A117 | Update all apps, and open AirTV on each TV | No question. The library, Continue Watching, Trakt and look are as they were, and every device connects without a code |
| A118 | Add a profile on the TV, watch something in it, and switch back | The new profile starts empty. Neither profile shows what the other watched |
| A119 | Link the iPhone to the new profile in Settings, TV | Its library and history show in that profile only. The iPad no longer sees or controls the iPhone |
| A120 | Close AirTV on the TV and open it | It asks who is watching. Leaving AirTV for a moment and coming back does not ask |
| A121 | Hand over from the iPad while the TV shows the other profile | The TV changes to the iPad’s profile and plays |
| A122 | Hand over from the iPhone while the iPad’s video plays on the TV | The iPhone says who is watching and asks. The iPad’s video keeps its place when it is replaced |
| A123 | Remove the new profile | It asks first. The iPhone has to choose a profile again, and the first profile is as it was |
| A124 | Open the stream list with two addons, one slow | The streams of the quick one show at once, and those of the slow one are added when it answers |
| A125 | Choose a debrid service and an addon at the top of the list, then open another title, and start AirTV again | Both choices still count. Clear shows everything again. The filters look like those of the Library |
| A126 | Play a stream from AIOStreams or MediaFusion set up with TorBox, in each app | It plays. Continue Watching has it, and it carries on from the same place |
| A127 | Play a Real-Debrid stream in each app, and hand it over from the iPad to each TV and back | It plays, and carries on from the same moment each time |
| A128 | Compare the streams of MediaFusion, AIOStreams and Torrentio | Languages, subtitle icon, quality, peers and size stand in the same places, where the addon gives them |
| A129 | Set an addon up with a wrong key and open the stream list | The addon’s message is shown, and no stream that plays an error video |
| A130 | Watch part of an episode from TorBox, then play it from an addon, then from another addon, in each app | Each carries on about 10 seconds before the place where the last one stopped. Continue Watching has it once |
| A131 | Finish that episode from the addon, and open the show | It is marked as watched, and the show carries on with the next episode |
| A132 | Look at the top of the stream list on the iPhone and iPad, with a wallpaper, for a title with a short name and an episode with a long one | The title is in the middle of the menu, clear of the Close button. The filters are as far from the Close button as from the number of streams. The frosting ends half way between the button and the filters |
| A133 | Link two devices with different addons to the same TV and profile | Both, and the TV, have all of them |
| A134 | Remove an addon on one device while the other is off, then connect the other | It is gone there too, and does not come back |
| A135 | Export on the iPad, open the file on a computer, and import it on the iPhone after Clear saved data | The first screen offers the import. Addons, local library, Continue Watching, watched marks, settings and wallpaper are as on the iPad |
| A136 | Change only the Trakt Client ID in the file, and import only Keys | AirTV uses the new Client ID and asks to sign in to Trakt. Everything else is unchanged |
| A137 | Remove a quotation mark from the file and import it | AirTV says near which line the mistake is, and nothing has changed |
| A138 | Import a file with another addon and title while each TV is connected | Both appear on the TV without doing anything there |
| A139 | Import an old file on a device with newer history | The newer places stay, and nothing is removed |
| A140 | Play a YouTube video on the iPad, and control it from the iPhone | The bar and remote show its name and place. Play, pause, skips, position, volume and Stop work |
| A141 | Do the same with a YouTube live | Play, pause and Back to live work, and no position is shown |
| A142 | Move a YouTube video from the iPad to the iPhone in the remote, and back by holding the page’s TV button | Each time it plays on within 2 seconds of the same place, and stops where it was |
| A143 | Keep the list of the remote’s wide button open for 10 seconds while something plays | It does not flash |
| A144 | On YouTube’s page, play a video and tap More, Desktop site, close AirTV fully and open it, then tap More, Mobile site | The page changes each time and the video goes on from its place. The choice is still there after AirTV was closed |
| A145 | With the desktop site on, hand a video to the TV, control it from another device, choose its quality, use full screen, and play a Short | All work as on the mobile site, and the page stops after it was handed over |
| A146 | Tap Picture in picture on a playing video, then go to the Home Screen. Also hand such a video to the TV | The small window plays on. It closes once the TV has the video |
| A147 | With YouTube and Twitch on, open the first page of each TV | One row: Search, Explore, YouTube, Twitch, Settings, More, and Refresh at the right end |
| A148 | In the TV's Settings, unlink one of two devices, first with Cancel | Cancel changes nothing. After Unlink, that device can no longer use the TV, and the other one still can |
| A149 | Remove an addon in the TV's Settings | It is asked first, and the addon also goes from the linked devices |
| A150 | Add the Client ID on the iPhone, then sign in on each TV in Settings, Twitch | A code shows. After entering it at twitch.tv/activate, the Twitch button shows the followed channels that are live, and one plays |
| A151 | Let the Twitch button open the app, on the LG TV also with a typed app id | That app opens. If it is not installed, AirTV says so |
| A152 | On the iPhone in light mode with a dark wallpaper, scroll every place, a folder and a page of Settings over dark and light posters. Repeat in dark mode | The frosting behind the title does not change |
| A153 | With the same wallpaper, compare titles and filters with Continue Watching, on the iPhone and iPad | They have the same colour and are easy to read |
| A154 | In the list of streams, choose a debrid service and an addon with a long name, then a short one, then all | Each filter is as wide as its text every time |
| A155 | Play a YouTube video, then a live, and go to the Library. Go back. Then play one in the small window and go to the Library. Then play one in full screen and go to the Home Screen | It pauses in the Library and has kept its place. The one in the small window plays on. Full screen opens the small window on the Home Screen |
| A156 | From the iPhone's remote, change the quality of a Twitch stream on the iPad ten times, some quickly after each other | The stream starts again each time in the chosen quality, and AirTV stays open |
| A157 | On the iPhone, open YouTube and Twitch, tap a video, a channel and a button of the site, and scroll | The page is clear, and every tap and swipe works |
| A158 | With a wallpaper, look at the bottom bar and the choices of More over dark and light posters, on the iPhone and iPad | The items have the colour of Continue Watching, the chosen one the accent, and all are easy to read |
| A159 | Scroll Settings, a page of Settings, the Library, Folders, a show's page and YouTube to the end, also while something plays elsewhere | The last row is above the bars and can be tapped |
| A160 | In the list of streams, choose a filter so that Clear shows, and scroll the filters | Clear and every other filter are whole |
| A161 | Look at the top of the list of streams, with and without a chosen filter | The frosting ends half way between the bottom of Close and the top of the filters |
| A162 | Open the TorBox files and the streams of the same title | Both have the same title and Close button. The background below the title bar shows more of the wallpaper than the title bar does, and all text is easy to read |
| A163 | On the iPad, look at the magnifying glass in the Library and Explore, open the search and close it, and turn the iPad | It has the accent each time |
| A164 | Open and close the list of each filter in the streams, the Library and Explore, also Providers, and choose something | The list fades in and out. The filter does not move, stretch or get squashed, and is as wide as its text |
| A165 | Open a long list of a filter near the bottom of the screen, scroll it, and tap beside it | The list stays on the screen, scrolls, and closes without choosing anything |
| A166 | In light mode with a dark wallpaper, hold a movie and a show in the Library and in Explore, and open TorBox and Stremio Addons. Then open the same lists from the page of a movie and from an episode. Repeat in dark mode | In light mode the cards are light with black text from the Library and Explore, and dark with white text from the pages. In dark mode all are dark |
| A167 | In light mode with a dark wallpaper, open Folders, and search in the Library and in Folders, also for something that is not there | Every row has a light card with black text and a visible arrow. Headings and messages on the wallpaper are white |
| A168 | Play a Twitch stream on the iPad for 30 minutes, then share a problem report | The stream does not go black. A short break in the connection is not seen, or shows the loading icon briefly |
| A169 | During a Twitch stream, switch Wi-Fi off for 5 seconds and on again, then for 25 seconds | After 5 seconds the stream carries on. After 25 seconds the last picture stays until the stream is back |
| A170 | On the Apple TV, start a TorBox video, then hand one over from the iPad and one from the iPhone. Include a video with subtitles on and one in HDR, with Match Content on and off in the Apple TV's settings | Each plays with picture and sound, and AirTV stays open |
| A171 | If AirTV closes by itself on the Apple TV, open it again and go to Settings, Last crash | The page shows where it happened. Without a crash, the line is not there |
| A172 | On the iPhone, iPad, Apple TV and LG TV, hold a movie in Explore that is not in TorBox and choose Mark as watched | The poster gets the tick. The other devices show it too, and Trakt gets one play |
| A173 | Hold a show in Explore that is not in TorBox and choose Mark show as watched, then open it | Every episode that has come out has the tick, and none that is still to come. Specials have none. The poster has the tick |
| A174 | On that page, mark an episode as unwatched, then hold a later one and choose Mark all up to here as watched. Do the same with a season | The ticks follow, also on the other devices. The poster has the tick only when all are watched |
| A175 | Mark a season as watched of which TorBox has only some episodes | All its episodes that have come out have the tick |
| A176 | With the iPad offline, mark a show as watched that was never opened | AirTV says that nothing was marked |

## Version history

This document follows the same numbering as the design document. Drafts are 0.1, 0.2 and so on, and your approval makes it 1.0.

The handover of 2 Jan 2027 completed 15.13 before it was merged: it added Older iPads with B1 to B6, the Apple TV’s Last crash, how live streams wait, the list of builds, and what is merged.

| Version | Date | What changed | Reason |
| --- | --- | --- | --- |
| 15.13 | 29 Dec 2026 | Version 1.50 of every app. Titles, seasons and episodes that are not in TorBox can be marked as watched. A172 to A176 added. | You asked for it |
| 15.12 | 29 Dec 2026 | Apple TV: videos play, and Settings shows the last crash. A170 and A171 added. | Your report that the Apple TV app closes when a video starts |
| 15.11 | 29 Dec 2026 | Live streams that ask again after 4 seconds, keep 11 seconds ready, and keep their last picture while they are opened again. A168 and A169 added. | Your problem report on build 0.39 |
| 15.10 | 29 Dec 2026 | Light cards in every list in light mode. A166 and A167 added. | Your notes on build 0.38 |
| 15.9 | 29 Dec 2026 | The wallpaper of the places behind the lists of streams and files, the room above their filters, and lists of filters that fade in. A164 and A165 added. | Your notes on build 0.37 |
| 15.8 | 29 Dec 2026 | The bottom bar in the colours of the wallpaper, room for it at the end of every page, one see-through look for the lists of streams and files, 32 points above the stream filters, and the accent for the iPad’s search. A157 to A163 added. | Your notes on build 0.36 |
| 15.7 | 29 Dec 2026 | Titles and filters in the colour of Continue Watching, a title bar on the iPhone that keeps its mode, filters as wide as their text, YouTube paused in other places, and another Twitch quality without stopping the player. A152 to A156 added. | Your notes on build 0.35 |
| 15.6 | 29 Dec 2026 | One row of buttons, Settings, More and Twitch on the TVs. A147 to A151 added. | Your notes on build 0.34 |
| 15.5 | 29 Dec 2026 | YouTube’s desktop site and a button for picture in picture on YouTube’s page. A144 to A146 added. | Your notes on build 0.34 |
| 15.4 | 29 Dec 2026 | iPhones and iPads control each other’s YouTube page, and move its video. A140 to A143 added. | Your notes on build 0.34 |
| 15.3 | 29 Dec 2026 | Exporting and importing settings on the iPad and iPhone, as a text file that can be edited. A135 to A139 added. Less space below the filters of Explore. A larger title in the middle of the stream list. | You asked for it, and for a file that you can edit |
| 15.2 | 29 Dec 2026 | A movie or episode keeps its place across sources. Addons are shared between a main TV and the devices of a profile, with the new `addons` message. Less space around the stream filters. A130 to A134 added. | Your notes on build 0.34 |
| 15.1 | 29 Dec 2026 | Streams that are not torrents play from the addon’s own link, so MediaFusion, AIOStreams and Real-Debrid work. The stream list fills as addons answer, with filters for debrid service and addon. Languages and subtitles from more addons. IMDb IDs are asked first. A124 to A129 added, A45 changed. | You chose it after the stream provider investigation, and asked for the filters |
| 15.0 | 29 Dec 2026 | Profiles on the LG TV and the Apple TV: data, screens, linking, handing over, `profiles`, `profile.set`, `profile.done` and the new fields of other messages. Control between iPhones and iPads goes by profile. 20 devices instead of 10. A117 to A123 added. | You asked for it, and accepted the recommendations |
| 14.4 | 29 Dec 2026 | The version after 0.31 of all three apps. The local library, the choice between it and the TorBox library, Add to Library, and the `local` message. A113 to A116 added. | You asked for it, and chose to share it with the linked TV |
| 14.3 | 28 Dec 2026 | iPad and iPhone app 0.31, Apple TV app 0.6 and TV app 0.12.0. YouTube and Twitch as places in the bottom bar, each with a switch in Settings, and `online.set` for the TV’s YouTube button. A110 to A112 added. | You asked for it after testing build 0.29 |
| 14.2 | 28 Dec 2026 | iPad and iPhone app 0.30 and Apple TV app 0.5. Other iPhones and iPads: their bar, remote, volume buttons and moving a video between the TV, iPad and iPhone. The remote’s Play here icon became the wide Play on button. A105 to A109 added. | You asked for it after testing control between the iPhone and iPad |
| 14.1 | 28 Dec 2026 | iPad and iPhone app 0.23. On the iPad, titles start where the content does, and the top bar is 4 points lower within the same frosting. A frosted border around the watched tick on the iPad, iPhone and Apple TV. A104 added. | Your notes on build 0.22 |
| 14.0 | 28 Dec 2026 | The Apple TV app 0.1 and iPad and iPhone app 0.22. Main TV and connected TV, history with the main TV only, `matches` and `choices` messages. The title frosting of 13.5 on the Apple TV too. A100 to A103 added. | You asked for the Apple TV app, for the main TV and its menu, and for the frosting on the Apple TV |
| 13.5 | 28 Dec 2026 | The frosting of the top bar ends 8 points lower, and Continue Watching is closer to the Library title, on the iPad and iPhone only. A99 added. | Your notes on build 0.21 |
| 13.4 | 28 Dec 2026 | Providers in Explore, from build 0.21 and TV app 0.9.0. A98 added. | You asked for it |
| 13.3 | 28 Dec 2026 | Large titles of 30 points in full, a top bar at 70% of a card, a white border around the tick on the iPad and iPhone. A97 added. | Your notes on build 0.19 |
| 13.2 | 28 Dec 2026 | Top bar and filters exchange their frosting. Titles stay put. No shade behind text. Files and streams at full height. The wallpaper fills the whole window. A93 to A96 added. | Your notes on builds 0.17 and 0.18 |
| 13.1 | 28 Dec 2026 | Four items in the bottom bar, with Recently added, Folders and Settings under More. A91 and A92 added. | You asked for it for both the iPad and the iPhone |
| 13.0 | 28 Dec 2026 | The Liquid Glass design on the iPad, iPhone and TV, from build 0.17 and TV app 0.8.0. Look added, Settings in pages, `look.set` message, A85 to A90 added. | You accepted the proposal and asked for the TV in the same update |
| 12.11 | 28 Dec 2026 | Next episodes that are not out yet stand in Continue Watching with their release date. `release` in the `upnext` message. A83 added. | You asked for it after testing version 12.10 |
| 12.10 | 28 Dec 2026 | The last play also decides for shows that Up Next lacks: finished ones started again, and ones with a later episode left partway. A82 added. | You asked for it after testing version 12.7 |
| 12.9 | 28 Dec 2026 | Skip times also come from chapter names in the video, SkipDB and IntroDB. A78 to A80 added. | You approved it after the investigation of skip times |
| 12.8 | 28 Dec 2026 | English subtitles found online for movies and episodes, lined up with the video from its index, on the iPad, iPhone and TV. A73 to A77 added. | Your request for free English subtitles that stay in time |
| 12.7 | 28 Dec 2026 | The show’s last play in Trakt’s history overrides Up Next when it is an earlier episode. A81 added. | Your notes after testing Up Next |
| 12.6 | 28 Dec 2026 | Trakt’s Up Next decides the next episodes in Continue Watching, also while rewatching and for episodes that are not in TorBox. Up Next in Settings. The `upnext` message. A70 to A72 added. | You approved it after comparing AirTV with Trakt’s own shelf |
| 12.5 | 28 Dec 2026 | Continue Watching shows the next episode of a show after an episode is played on Trakt, whichever device watched it, as Trakt’s own shelf does. A69 added. | Your question about the next episode not showing after a Trakt play |
| 12.4 | 28 Dec 2026 | Explore title cards on the iPad and iPhone are all the same size again, with the name up to three lines and the details directly below it. A Next episode button shows for an episode whenever The Movie Database lists a later episode, even with no skip times, and hides with the player controls. A67 and A68 added. | Your notes after testing the Stremio build |
| 12.3 | 27 Dec 2026 | Bottom navigation on the iPad and iPhone with Settings as a place, and the iPhone search field above it. Pulling down refreshes Trakt and checks the TV. TorBox and Stremio Addons in the play button, card and episode menus. Icon-only remote buttons and trailer. Three-line Explore cards without blank lines. Always-dark addon streams and wait screen (replaces the 12.2 light-mode rule). Skip times for every video, a skip-times menu, only the skip button with the UI hidden, and Next episode from The Movie Database, TorBox and addons with carried tracks. Manual marks add a Trakt play at the current time. The TV has Refresh on Library and Explore, the same menus, the skip-times menu and Next episode. A56 to A66 added. | Your notes after testing the Stremio build |
| 12.2 | 27 Dec 2026 | The addon wait screen follows light and dark mode on the iPad. An episode in Continue Watching has **Go to show**. Shows list every season and episode, with a Specials section and a length filter. Episodes show their first release date. Explore cards are all one size. Streams show their languages and, when known, a subtitle icon. A49 to A55 added. | Your notes after testing the Stremio build |
| 12.1 | 26 Dec 2026 | A debrid resolve link from an addon is read as a torrent, so addons set up with a TorBox key show their streams. Explore cards keep one play mark, at the top right of the picture. On the TV, Play comes first and Back is on its right. | Your notes after testing the first build |
| 12.0 | 26 Dec 2026 | Stremio addons added: adding, testing and removing an addon in Settings on the iPad and iPhone and on the TV, synced to the TV, and playing a title that is not in TorBox through an addon’s streams. TorBox calls for cached and uncached torrents. A44 to A48 added. | Your request for read-only Stremio addon support |
| 11.1 | 26 Dec 2026 | Two details corrected to match the apps. The TV keeps the newest 3,000 watch positions, not 500. It learns its own start delay, beginning at 0.9 seconds, instead of using a fixed 0.4 seconds. | Found while writing the technical handover. The apps have not changed. |
| 11.0 | 25 Dec 2026 | Skip buttons in both players, Next episode by season and episode, five more kinds of lists in Explore, and Trakt as a second place to look titles up, from iPad build 0.16 and TV app 0.7.0. A40 to A43 added. | Your notes after testing build 0.14 |
| 10.0 | 25 Dec 2026 | The TV tells Trakt by itself, from iPad build 0.15 and TV app 0.6.0. Rules against double plays when a video moves between devices. A38 and A39 added. | You approved the plan and asked that handovers leave the history alone |
| 9.1 | 25 Dec 2026 | Trakt shows what is playing now, from build 0.14. A37 added. | You asked for it, as in Infuse |
| 9.0 | 25 Dec 2026 | Trakt section added: signing in, what is shared both ways, rewatching and when it syncs. A34 to A36 added. | You chose two-way Trakt sync and approved merging both histories |
| 8.0 | 25 Dec 2026 | Names from The Movie Database wherever a video is named. Filters in the library and Explore. Watched marks. Grouping of nearly equal names, subtitles without punctuation, and episodes that are movies. View all, Library button, wrapped names and the icon as loading screen on the TV. Swipe down closes the remote. Faster start on the iPad, and more time for a slow TV. A31 to A33 added. | Your list and problem report from testing build 0.11 |
| 7.0 | 25 Dec 2026 | Menus on episodes, seasons and title cards, on the iPad and the TV: browse files, mark as watched, mark all up to here. The problem report survives a freeze or crash. Holding Back on the TV goes back one page. A29 and A30 added. | Your request, and the freeze you saw when going back from a show in build 0.8. Everything else you tested in 0.8 passed. |
| 6.0 | 25 Dec 2026 | Control Centre resumes the TV, and shows the title, episode, series and poster. The volume buttons control the TV everywhere. A new video on the iPad replaces the one on the TV. Watched videos return to Continue Watching after 60 seconds. A26 to A28 added. | Your second list from testing, for build 0.11. The number goes up by 1.0 because what the app does changes. |
| 5.1 | 25 Dec 2026 | Seasons of one show that carry on in later years share a card | Your answer about shows with a year for each season |
| 5.0 | 25 Dec 2026 | Matching: partial names, cleaned names, names in other languages, and groups of similar names. Files with different years never share a card. Touch and hold changes a title, with suggestions. HDR colours stay right in the small window after locking. A24 and A25 added. | Your notes from testing build 0.8. The number goes up by 1.0 because what the app does changes. |
| 4.0 | 25 Dec 2026 | Explore added on the iPad, iPhone and TV: lists, genres, decades and a search of The Movie Database. App icon added for light and dark mode. A22 and A23 added. | Your request while testing build 0.8. The number goes up by 1.0 because what the app does changes. |
| 3.0 | 25 Dec 2026 | Movies and shows added, with a page for each title, choosing between files, and the same library on the TV. The TV can be controlled from Control Centre, the lock screen and the volume buttons. Locking pauses the small window. Play here is exact. The clock stays hidden in the player. T12, T13 and A19 to A21 added. | Your notes from testing the TV button (build 0.5 (18)) and your request for title cards |
| 2.1 | 25 Dec 2026 | The player moves to a build of MPVKit made for picture in picture. T11 now asks for no break at all and right HDR colours. A skip in the small window never pauses. Subtitles stay inside the picture. Search waits for a short pause in typing. | Your notes from testing build 0.5 (16): 4 seconds to switch, washed-out HDR, skips that paused, and hitching while searching |
| 2.0 | 25 Dec 2026 | Player: ripples, two-finger tap, volume and brightness swipes, Control Centre and lock screen controls, and picture in picture. T11, A17 and A18 added. Room for title cards noted under saved data. | Your notes from testing the library and player (build 0.3). The number goes up by 1.0 because what the app does changes. |
| 1.2 | 25 Dec 2026 | Folder names are tidied like titles. The library and positions are saved as files instead of a SwiftData database. The TV starts 0.4 seconds early to allow for its own delay. The rule for dots in names is clearer. | Found while building the library, and from your second TV test. Files are simpler and can be tested automatically. |
| 1.1 | 25 Dec 2026 | The TV’s started message also says how long the video took to load. No change to how AirTV behaves. | The iPad needs the real loading time to work out how far ahead to start, and could not see it when the TV was holding the video |
| 1.0 | 25 Dec 2026 | Approved, with no changes | Your approval of version 0.2 |
| 0.2 | 25 Dec 2026 | R5 changed: the iPad plays until the TV’s video starts. The wake shortcut runs from a notification, with opening Shortcuts as the backup. The TV can hold a loaded video to match the iPad. T3, A8 and the handoff updated; T10 added. | Your review of version 0.1 |
| 0.1 | 25 Dec 2026 | First draft; R1 to R5 raised | Design version 1.0 approved |
