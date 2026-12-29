import Foundation

/// Imports a file into the app's own stores, with stand-ins for the services, and looks at what they make of it.
func check(_ isRight: Bool, _ what: String) {
    print(isRight ? "ok: \(what)" : "FAILED: \(what)")
    if !isRight { exit(1) }
}

let (model, titles) = (Model.shared, Titles.shared)
let file = try SettingsBackup(file: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
check(file.parts.map(\.part) == [.keys, .watching, .settings, .appearance], "the parts of the file")
titles.start {
    model.start()
    file.restore(Set(file.parts.map(\.part)))
}

func later(_ tries: Int = 100, until isReady: @escaping () -> Bool, _ next: @escaping () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
        if isReady() { return next() }
        if tries == 0 { check(false, "an answer in time") }
        later(tries - 1, until: isReady, next)
    }
}

later(until: { titles.waiting == 0 && titles.catalogue.card("show:11")?.summary != nil }) {
    check(titles.shown.map(\.name) == ["Drakensberg holiday", "Paper Lanterns", "The Quiet Harbour", "Tide Pools"], "the library")
    check(Options.accent == "teal", "the accent colour")
    let show = titles.catalogue.card("show:11")!
    check(show.seasons == [1, 2] && show.episodes(in: 1).count == 6, "the seasons")
    check(show.current(model.positions) == .init(season: 1, episode: 2), "the episode after the one watched")
    check(model.continueWatching.first?.video.map { titles.name(of: $0) } == "The Quiet Harbour", "Continue Watching")
    let video = show.version(season: 1, episode: 2, model.positions)!
    check(titles.following(video).count == 8, "the episodes after it")
    model.save(video, position: 60, duration: 300, watched: false)
    check(model.continueWatching.first?.video == video && titles.start(of: video) > 50, "an episode that was started")
    var (name, found, link) = ("", [LibraryItem](), "")
    titles.episodes(.init(.show, 11), season: 1) { _ in name = titles.name(of: video) }
    model.search("harbour") { found = $0 }
    Work.attempt({ try model.link(to: video.id) }) { link = (try? $0.get()) ?? "" }
    later(until: { !name.isEmpty && !found.isEmpty && !link.isEmpty }) {
        check(name == "Tide Pools, S1 E2 · The tide 2", "the name of an episode")
        check(found.count == 1, "the search")
        let again = try? SettingsBackup(file: SettingsBackup.here().text())
        check(again?.watching?.count == 3 && again?.titles?.titles.count == 3 && again?.keys?.torBox == model.key, "the export")
        addons(video)
    }
}

/// A movie that only an addon has, the next episode, and subtitles that are lined up.
func addons(_ episode: Video) {
    let subtitle = WebSubtitle(file: "1", shift: -1.5, speed: 1)
    check(OnlineSubtitles.moved("1\n00:01:00,000 --> 00:01:02,250\nHello", by: subtitle) == "1\n00:00:58,500 --> 00:01:00,750\nHello", "subtitles that are moved")
    let title = TitleID(.movie, 14)
    var (isAdded, page, list, next): (Bool, [String], StreamList?, Upcoming.Episode?) = (false, [], nil, nil)
    Addons.shared.add("http://localhost:9300/addon/manifest.json") { error in
        isAdded = error == nil
        Addons.shared.streams(of: title, season: nil, episode: nil, Job()) { list = $0 }
    }
    Work.attempt({ try titles.explore(.trending(.movie), page: 1).titles.map(\.name) }) { page = (try? $0.get()) ?? [] }
    let item = Upcoming.item(for: episode)!
    Work.run({ Upcoming.find(after: item, name: "Tide Pools").episode }) { next = $0 }
    later(until: { list != nil && !page.isEmpty && next != nil }) {
        check(page.contains("Far Orchard"), "Explore")
        check(next?.place == .init(season: 1, episode: 3) && next?.video?.id.description == "torrent:1:2", "the next episode")
        let rows = list!.rows(StreamFilter())
        check(isAdded && rows.count == 1, "the addon's streams")
        var made: Result<Video, Error>?
        Work.attempt({ try Addons.shared.playable(rows[0].stream, name: "Far Orchard", id: title, season: nil, episode: nil, Job()) }) { made = $0 }
        later(until: { made != nil }) {
            guard let video = try? made!.get() else { return check(false, "a stream that plays, \(made!)") }
            check(video.id.linkedTitle == title && model.canOpen(video) && model.provider(for: title) != nil, "a stream that plays")
            model.save(video, position: 90, duration: 300, watched: false)
            check(model.continueWatching.first?.video?.id == video.id, "Continue Watching with an addon's video")
            var link = ""
            Work.attempt({ try model.link(to: video.id, renew: true) }) { link = (try? $0.get()) ?? "failed" }
            later(until: { !link.isEmpty }) {
                check(link == "http://localhost:9300/padded/14", "the addon's link once more")
                trakt()
            }
        }
    }
}

/// Signs in, takes in a play from there, and tells it about one from here.
func trakt() {
    let account = TraktAccount.shared
    var failure: Error?
    account.signIn("sample") { failure = $0 }
    later(200, until: { account.synced != nil || failure != nil || account.problem != nil }) {
        check(failure == nil && account.problem == nil && account.name == "sample", "signing in to Trakt")
        let third = titles.catalogue.card("show:11")!.version(season: 1, episode: 3, model.positions)!
        check(model.positions[third.id]?.watched == true, "a play from Trakt")
        let told = (try? Data(contentsOf: URL(string: "http://localhost:9303/told")!)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        check(told.contains("sync/history") && told.contains("scrobble/stop"), "a play and a place that Trakt is told about")
        print("PASSED")
        exit(0)
    }
}
// The timers need this one, instead of `dispatchMain`.
RunLoop.main.run()
