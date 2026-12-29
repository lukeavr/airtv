# AirTV project handover

Version 2.0 · 29 Dec 2026 · For a Claude project coordinator on another account · Read this first, and open other files only when a task needs them.

AirTV plays TorBox, addon, YouTube and Twitch video on iPhone and iPad and hands it to an Apple TV or LG TV app. The owner is Luke (GitHub `lukeavr`).

You can't see the earlier project's chat, threads or `claude.ai` links. Everything needed is in the repository and the zip that came with this file.

## Set up first

1. Add the repository `lukeavr/airtv` to the project. Reading works for anyone; pushing and starting builds needs Luke's GitHub access.
2. Put the zip's files in the project files.
3. Copy "Luke's rules" below into the project instructions.
4. Make sure the earlier project has stopped pushing, so two coordinators don't change the same branch.

## Status

| App | Newest build | Next | State |
| --- | --- | --- | --- |
| iPhone and iPad | 0.40 | Next notes from Luke | 0.40 is a fix for Twitch streams that pause and go black on the iPad. On 29 Dec 2026 Luke asked to treat it as working; no test result was reported. If it returns, ask for a problem report |
| Apple TV | 0.12 | In `main` | Luke tested 0.12 on 29 Dec 2026: works correctly. It fixes 0.11, which closed whenever a video started |
| LG TV (webOS) | 0.16.0 | Next notes from Luke | Luke tested 0.16.0 on 29 Dec 2026, no problems: profiles, local library, stream filters, the row of buttons and Settings, followed Twitch channels, the Twitch app, Twitch quality from the remote, and volume and quality for YouTube |
| iPadOS 16 | 0.40 (12), run [52566085705](https://github.com/lukeavr/airtv/actions/runs/52566085705) | Check with the Apple TV | On 29 Dec 2026 Luke reported that 0.40 (12) is working on the first 12.9-inch iPad Pro. No separate result was reported for picture in picture or the close button. Using it with the Apple TV app is untested |
| iOS 12 test app | 0.2 | Decision on a port | Waiting for Luke's test |

- **0.34:** app run [52464932989](https://github.com/lukeavr/airtv/actions/runs/52464932989), LG run [52464935817](https://github.com/lukeavr/airtv/actions/runs/52464935817).
- **0.35:** built without errors from branch `next`, commit d72e6d9: app run [52482203173](https://github.com/lukeavr/airtv/actions/runs/52482203173), LG run [52482622506](https://github.com/lukeavr/airtv/actions/runs/52482622506). Waiting for Luke's test: `airtv-build-0.35-test.md`.
- **0.36:** five changes from Luke's notes on 0.35, on branch `claude/project-thread-5ou5q9` with a pull request to `next`. Test steps A152 to A156. Everything else in 0.35 passed, except import, which Luke tests with the iOS 12 port.
- **0.37:** eight changes from Luke's notes on 0.36, on the same branch and pull request. Test steps A157 to A163.
- **0.38:** the background, the room above the filters and the lists of filters, from Luke's recording of 0.37, on the same branch and pull request. Test steps A161, A162, A164 and A165.
- **0.39:** light cards in every list in light mode, from Luke's note on 0.38. Test steps A166 and A167.
- **0.40:** Twitch streams that survive a request without an answer, from Luke's problem report on 0.39. Test steps A168 and A169.
- **1.50:** titles outside TorBox can be marked as watched, in every app; iOS 12 on pull request 9. Test steps A172 to A176. Branch `claude/project-thread-6vnxly`, with a pull request to `main`. Not tested by Luke yet.
- **Apple TV 0.12:** run [52556699133](https://github.com/lukeavr/airtv/actions/runs/52556699133), built with Xcode 26.6 and holding the Twitch fix of 0.40. In `main`.
- Repository: `lukeavr/airtv`, **public**. Never commit keys, addon addresses or personal details.

## What 0.35 adds (nothing tried on a device)

- Progress kept across sources; addon sync between the main TV and its profile's devices.
- Settings export and import as editable text. It holds keys; Trakt sign-in and TV links are left out.
- iPhones and iPads control each other's YouTube; volume buttons, lock screen and Control Centre for YouTube on the TV; quality button on the remote.
- YouTube page: desktop site under More, picture in picture button (iOS doesn't start it by itself outside full screen).
- Stream menu title and spacing, Explore spacing, title bar frosting like the filters.
- TV top row: Search, Explore, YouTube, Twitch, Settings, More, with Refresh at the right end.
- Twitch on TV: followed live channels in AirTV, or open a Twitch app (LG: choose one or type its app ID). The list needs a free Twitch Client ID in the iPhone's settings, then a sign-in on each TV.

## Work streams

Start one thread for each only when there is work for it.

| Work | Where it is | To continue |
| --- | --- | --- |
| Builds and Twitch | `next` was merged into `main` on 29 Dec 2026, without the iOS 12 app (pull request 9) | Luke tests 0.35: `airtv-build-0.35-test.md` |
| YouTube | In `next` | Luke tests: `airtv-youtube-test.md` |
| Stream addons and filters | In `next` | Luke tests: `airtv-stream-providers-test.md` |
| Settings export and import | In `next` | Luke tests export, edit, import |
| Control between iPhone and iPad | In `next` | Luke tests YouTube control and the device menu |
| Title bars and spacing | In `next` | Luke checks the look. Lowering iPad titles once froze Settings, so check that first |
| Profiles, local library | Done, in 0.33 and later | Only if Luke reports a problem |
| Apple TV port | Separate feedback is on hold at Luke's request | Wait for Luke; the app itself still gets every change |
| iPadOS 16 port | `ipados16/`, made from the code in `ios/` | Read `ipados16/README.md`. Start its build by hand for each new version |
| iOS 12 port | Test app 0.2 built | See below |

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

- One version number for all apps, from 1.50 on (29 Dec 2026). A release has the same number on every device, later ones count up from there, and an app without changes skips it. See “Version numbers” in `Keeping the apps in sync.md`.
- Keep the Apple TV app in sync with the LG, iPhone and iPad apps.
- When a build is ready for Luke, mark that thread as waiting on Luke and start no more GitHub Mac jobs from it until Luke has tested.
- Give a recommendation with any decision.
- Keep token use low: short replies, few checks.
- Don't build while Luke says notes are still coming.

## Other files

Technical detail: [AirTV technical handover 1.4](archive/AirTV%20technical%20handover%201.4.md) (version 1.4, 26 Dec; older than profiles, YouTube, Twitch and the Apple TV app). History by branch: end of `airtv-status.md`. Behaviour and design: `AirTV functional spec.md` and `AirTV design document.md` in this folder, which are newer than the copies in the zip. The other files named `airtv-….md` are only in the zip.
