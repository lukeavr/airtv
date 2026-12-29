# AirTV project handover

Version 1.0 · 29 Dec 2026, 10:45 SAST · Read this first, and open other files only when a task needs them.

## Status

| App | Newest build | Next | State |
| --- | --- | --- | --- |
| iPhone and iPad | 0.34 | 0.35 | 0.34 tested by Luke; the notes are in 0.35 |
| Apple TV | 0.9 | 0.10 | No Apple TV test results reported since 0.29 |
| LG TV (webOS) | 0.15.0 | 0.16.0 | YouTube, Twitch and streams used on a TV; Luke's notes don't say which |
| iOS 12 test app | 0.2 | Decision on a port | Waiting for Luke's test |

- **0.34:** app run [52464932989](https://github.com/lukeavr/airtv/actions/runs/52464932989), LG run [52464935817](https://github.com/lukeavr/airtv/actions/runs/52464935817).
- **0.35:** branch `next`, commit d72e6d9. Started on 29 Dec at about 10:35 SAST; its Mac job was waiting at GitHub when this was written. First compile of the new Swift screens, so it may need a fix. Check the result in the thread "Integrate Twitch live streams".
- Repository: `lukeavr/airtv`, **public**. Never commit keys, addon addresses or personal details.

## What 0.35 adds (nothing tried on a device)

- Progress kept across sources; addon sync between the main TV and its profile's devices.
- Settings export and import as editable text. It holds keys; Trakt sign-in and TV links are left out.
- iPhones and iPads control each other's YouTube; volume buttons, lock screen and Control Centre for YouTube on the TV; quality button on the remote.
- YouTube page: desktop site under More, picture in picture button (iOS doesn't start it by itself outside full screen).
- Stream menu title and spacing, Explore spacing, title bar frosting like the filters.
- TV top row: Search, Explore, YouTube, Twitch, Settings, More, with Refresh at the right end.
- Twitch on TV: followed live channels in AirTV, or open a Twitch app (LG: choose one or type its app ID). The list needs a free Twitch Client ID in the iPhone's settings, then a sign-in on each TV.

## Threads

| Thread | Where it is | To continue |
| --- | --- | --- |
| Integrate Twitch live streams | Makes all builds; 0.35 is running | Fix compile errors if any, send downloads and a short guide |
| Test YouTube videos and lives | Merged into `next` | Luke tests 0.35: `airtv-youtube-test.md` |
| Fix stream provider addons | Merged | Luke tests: `airtv-stream-providers-test.md` |
| Export and import settings | Merged | Luke tests export, edit, import |
| Control playback between iPhone and iPad | Merged | Luke tests YouTube control and the device menu |
| Adjust title frosting and spacing | Merged | Luke checks the look. Lowering iPad titles once froze Settings, so check that first |
| iOS 12 port | Test app 0.2 built | See below |
| Apple TV port | On hold at Luke's request | Do nothing until Luke says so; the Apple TV app itself is updated through the other threads |
| Add user profiles; Add a separate local library | Resolved, in 0.33 and later | Reopen only for a problem |

## iOS 12 port (first iPad Air, iOS 12.5.8)

A separate test app, not a port yet. The question is whether this iPad can play video well enough.

**Known from 0.1:** H.264 720p smooth. HEVC 1080p 8-bit stutters (71% of pictures shown, 77% with faster decoding). HEVC 10-bit is black. Finding, pairing and controlling the TV works. 0.2 has a newer decoder, a 10-bit warning and a speed test of Apple's decoder.

**Left to test in 0.2** ([download](https://github.com/lukeavr/airtv/actions/runs/52377316594/artifacts/18084862247), kept 30 days from 28 Dec; run marked failed only because a spare Mac never started):

1. Clear the report. Play the same 8-bit HEVC video for about 4.5 minutes; if it stutters, repeat with faster decoding.
2. Same video: Test Apple's decoder (MKV only).
3. A 10-bit HEVC video: does the warning show, and is there a picture?
4. Same 10-bit video: Test Apple's decoder. Any pictures?
5. 10-bit warning: Play on the TV.
6. Wake the TV after a night off. Waking from long standby is not proven.
7. Share the report.

H.264 1080p has never been measured. **Then:** compare with 0.1 and recommend a port, a port that sends HEVC to the TV, or no port. Luke decides. Steps: `airtv-ios12-test-app.md`. Findings: `airtv-ios12-ipad-investigation.md`.

## Open points

- iPhone app closed once after a Twitch stream moved to another device. Cause unknown, a safeguard was added, and Luke said to ignore it for now.
- Offered, not answered: a Hide option for titles or files in the TorBox library.
- Real-Debrid works only through an addon, not as a key in AirTV.

## Luke's rules

- Keep the Apple TV app in sync with the LG, iPhone and iPad apps.
- When a build is ready for Luke, mark that thread as waiting on Luke and start no more Mac jobs from it.
- Don't build while Luke says notes are still coming.

## Other files

Files named `airtv-….md` are in the project's files, not in this repository.

Technical detail: [AirTV technical handover 1.4](archive/AirTV%20technical%20handover%201.4.md) ( 26 Dec; older than profiles, YouTube, Twitch and the Apple TV app). History by branch: end of `airtv-status.md`. Behaviour and design: `airtv-functional-spec.md` and `airtv-design-document.md`; the newest ones are in this folder, as `AirTV functional spec.md` and `AirTV design document.md`.
