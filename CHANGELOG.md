# Changelog

## Stremio addons (read-only)

Adds read-only Stremio addon support to both the iPad/iPhone app and the TV app, so a title that is not in TorBox can be played from an addon.

### What changed

- **Settings, both apps.** A "Stremio addons" row on the iPad/iPhone (Settings → Stremio addons → Manage) and a "Stremio addons" page on the TV. Add an addon address, remove one, and Test it (fetches `/manifest.json` and shows the addon's name or why it did not answer). Addresses are kept in the Keychain on the iPad/iPhone and in the TV's database on the TV; they are never logged.
- **Synced to the TV.** The addon list is sent to the TV the same way the TMDB key is: on connect, when it changes, and it is kept in the TV's database so the TV works without the iPad/iPhone. Forgetting the last paired device clears it.
- **Addon client, both languages.** `ios/AirTV/Services/StremioAddon.swift` and `tv/service/src/stremio.ts` ask `stream/{movie|series}/tmdb:<id>[:S:E].json`. When the addon has nothing for the TMDB ID (Torrentio answers an empty list for `tmdb:` IDs), IMDb's ID is looked up through TMDB and tried. Only torrents (info hash or magnet) are kept; direct links are ignored.
- **Play from addons.** On a title page (and on Explore cards, and episode cards for shows not in TorBox), "Not in TorBox" is replaced by a Play button when an addon is configured. It lists the streams with title, quality, seeders and size.
- **TorBox flow.** The chosen stream's hash is checked with `checkcached`. Cached: `createtorrent` with `add_only_if_cached=true`, then `requestdl` and play at once. Not cached: `createtorrent` with `as_queued=true`, the queued torrent is started (`queued/controlqueued`), and the app waits for TorBox to have the video. Both show the exact splash "Adding to Torbox, please wait." A torrent already in the account is found by its hash instead of being added twice.
- **No secrets in logs.** Addon addresses, stream titles and links are never written to either app's log or problem report.

### Files

- New: `ios/AirTV/Core/StremioRules.swift`, `ios/AirTV/Services/StremioAddon.swift`, `ios/AirTV/Services/StremioStore.swift`, `ios/AirTV/Screens/StremioSettingsView.swift`, `ios/AirTV/Screens/StremioView.swift`, `ios/CoreTests/StremioTests.swift`, `tv/service/src/stremio.ts`, `tv/test/stremio.test.mjs`.
- Changed: `ios/AirTV/Core/Download.swift`, `ios/AirTV/Services/TorBox.swift`, `ios/AirTV/Services/MovieDatabase.swift`, `ios/AirTV/Services/AppModel.swift`, `ios/AirTV/TV/Messages.swift`, `ios/AirTV/TV/TVModel.swift`, `ios/AirTV/Screens/SettingsView.swift`, `ios/AirTV/Screens/TitleView.swift`, `ios/AirTV/Screens/ExploreView.swift`, `shared/protocol.ts`, `shared/internal.ts`, `tv/service/src/main.ts`, `tv/service/src/hub.ts`, `tv/service/src/torbox.ts`, `tv/service/src/moviedb.ts`, `tv/service/src/store.ts`, `tv/service/src/fetch.ts`, `tv/app/src/library.ts`, `tv/app/src/main.ts`, `tv/app/static/style.css`, `tv/package.json`, `tv/test/helpers/tv.mjs`, `tv/test/tv.test.mjs`.

### Test steps

1. **iPad/iPhone.** Settings → Stremio addons → Manage. Add a Torrentio address (for example `https://torrentio.strem.fun`). It should show the addon's name. Test it; remove it; add it again. The row in Settings should show the count and names.
2. **TV.** With the iPad/iPhone paired, open the TV app. Home shows "Stremio addons (1)". Open it: the addon is listed, with Test and Remove. The address field adds one on the TV too.
3. **Play a title that is not in TorBox.** Search for a movie or show that is not in TorBox, open it, and press Play ("Via Stremio addons"). The stream list should show title, quality, seeders and size. Choose a cached stream: the splash "Adding to Torbox, please wait." shows, then the video plays. Choose an uncached stream: the same splash shows while TorBox downloads it, then it plays.
4. **Already in TorBox.** Choose the same stream again: it plays without being added a second time.
5. **TV without the iPad/iPhone.** Close the iPad/iPhone app and play a title through the TV's addons page: it still works, because the addons are kept on the TV.
6. **Clear saved data.** On the iPad/iPhone, Settings → Clear saved data: the addons are forgotten, and the TV forgets them too.

### What has not run on a device

- **iOS:** no Swift compiler or Xcode is available in this environment, so the iPad/iPhone app, its Core tests (`swift test`) and the UI have **not been compiled or run**. The Swift changes were reviewed by hand only.
- **TV app UI:** the TV app's browser UI tests (`node --test test/tv.test.mjs`) could not run here because the sandbox blocks spawning Chrome and child processes. The TV service's Stremio methods were exercised in-process against the stand-ins (add/list/test/remove, TMDB→IMDb fallback, cached add, queued add, duplicate lookup, bad stream refusal), and the standalone Stremio rules were tested. The TV app's screens (addons page, title page Play, stream list, choosing a stream, failure message) were driven through a small DOM shim in a scratch harness, but the real browser test (`test/tv.test.mjs`) and the real TV have **not** run.
- **Real services:** no call was made to the real TorBox API or a real addon from this environment; the stand-ins model the documented responses. The real Torrentio was only checked for its manifest and its empty `tmdb:` answer.
- **Real devices:** nothing has run on an iPad, iPhone or LG TV.
