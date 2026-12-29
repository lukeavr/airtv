import Foundation

/// Imports a file into the app's own stores, with stand-ins for TorBox and The Movie Database, and looks at what they make of it.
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
        check(tries > 0, "an answer within 10 seconds")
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
        print("PASSED")
        exit(0)
    }
}
dispatchMain()
