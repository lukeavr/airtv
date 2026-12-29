import UIKit

/// What the Stremio addons offer for a movie or episode, as each of them answers, and the wait while a chosen stream is made ready.
final class StreamsPage: ListPage {
    private let id: TitleID
    private let name: String
    private var season: Int?
    private var episode: Int?
    /// The addon that the video before this one came from. When it has a stream too, that one is taken at once.
    private let prefer: String?
    private let use: (Video) -> Void

    private var found: StreamList?
    private var rows: [StreamList.Row] = []
    private var adding: StremioStream?
    private var isTouched = false
    private let asking = Job()
    private var working: Job?

    /// `use` gets the video once this has closed.
    init(_ id: TitleID, _ name: String, _ season: Int?, _ episode: Int?, prefer: String?, use: @escaping (Video) -> Void) {
        (self.id, self.name, self.season, self.episode, self.prefer, self.use) = (id, name, season, episode, prefer, use)
        super.init()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(leave))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Filter", style: .plain, target: self, action: #selector(filter))
        title = name
        guard id.kind == .show, season == nil else { return ask() }
        // A show without an episode starts at its first one.
        let id = id
        Work.run({ EpisodeLookup.first(id, using: Titles.shared) }) { [weak self] place in
            guard let self else { return }
            (self.season, self.episode) = (place?.season ?? 1, place?.episode ?? 1)
            self.ask()
        }
    }

    private func ask() {
        if let season { title = "\(name), S\(season) E\(episode ?? 1)" }
        found = Addons.shared.emptyList
        update()
        Addons.shared.streams(of: id, season: season, episode: episode, asking) { [weak self] list in
            guard let self else { return }
            self.found = list
            self.update()
            if let prefer = self.prefer, !self.isTouched, self.adding == nil, let match = list.next(from: prefer, Addons.shared.filter) { self.choose(match) }
        }
    }

    private func update() {
        rows = found?.rows(Addons.shared.filter) ?? []
        navigationItem.rightBarButtonItem?.title = found.map { $0.usable(Addons.shared.filter).count > 0 } == true ? "Filter ✓" : "Filter"
        tableView.reloadData()
    }

    @objc private func leave() {
        asking.cancel()
        working?.cancel()
        dismiss(animated: true)
    }

    @objc private func filter(_ button: UIBarButtonItem) {
        guard let found else { return }
        isTouched = true
        let addons = Addons.shared
        let now = found.usable(addons.filter)
        func set(_ service: DebridService?, _ addon: String?) {
            addons.filter = StreamFilter(service: service, addon: addon)
            update()
        }
        choose(from: button, [Choice(title: "Everything", isChosen: now.count == 0) { set(nil, nil) }]
            + found.services(addons.filter).map { service in Choice(title: service.name, isChosen: service == now.service) { set(service == now.service ? nil : service, now.addon) } }
            + (found.answers.count > 1 ? found.answers.map { answer in Choice(title: answer.name, isChosen: answer.address == now.addon) { set(now.service, answer.address == now.addon ? nil : answer.address) } } : []))
    }

    // MARK: The list

    override func numberOfSections(in view: UITableView) -> Int { 1 }
    override func tableView(_ view: UITableView, numberOfRowsInSection section: Int) -> Int { adding == nil ? rows.count : 0 }

    override func tableView(_ view: UITableView, titleForHeaderInSection section: Int) -> String? {
        if let adding { return adding.link == nil ? "Adding to TorBox, please wait" : "Opening the stream, please wait" }
        let count = rows.isEmpty ? nil : rows.count == 1 ? "1 stream" : "\(rows.count) streams"
        return [count, found?.waiting(Addons.shared.filter)].compactMap { $0 }.joined(separator: "  ·  ")
    }

    override func tableView(_ view: UITableView, titleForFooterInSection section: Int) -> String? {
        guard adding == nil, let found else { return nil }
        let filter = Addons.shared.filter
        return (found.problems(filter) + [found.nothing(filter)].compactMap { $0 }).joined(separator: "\n")
    }

    override func tableView(_ view: UITableView, cellForRowAt index: IndexPath) -> UITableViewCell {
        let (cell, item) = (row(index), rows[index.row])
        let stream = item.stream
        cell.show(stream.title, [
            stream.quality.isEmpty ? nil : stream.quality, stream.size.map(Old.size), stream.service?.name, item.addon, stream.seeders.map { $0 == 1 ? "1 seeder" : "\($0) seeders" },
            stream.languages.isEmpty ? nil : StremioRule.languageLine(stream.languages), stream.subtitles ? "Subtitles" : nil, stream.waits ? "Not ready yet" : nil,
        ].compactMap { $0 }.joined(separator: "  ·  "))
        return cell
    }

    override func tableView(_ view: UITableView, didSelectRowAt index: IndexPath) {
        view.deselectRow(at: index, animated: true)
        choose(rows[index.row].stream)
    }

    private func choose(_ stream: StremioStream) {
        let job = Job()
        (working, isTouched, adding) = (job, true, stream)
        update()
        let (id, name, season, episode) = (id, name, season, episode)
        Work.attempt({ try Addons.shared.playable(stream, name: name, id: id, season: season, episode: episode, job) }) { [weak self] result in
            guard let self, !job.isCancelled else { return }
            switch result {
            case .success(let video):
                self.asking.cancel()
                let use = self.use
                self.dismiss(animated: true) { use(video) }
            case .failure(let error):
                self.adding = nil
                self.update()
                EventLog.shared.add("Addon stream: failed, \((error as? TorBoxError)?.code ?? "error")")
                self.tell("That did not work", (error as? TorBoxError)?.localizedDescription ?? "The stream could not be opened.")
            }
        }
    }
}

extension UIViewController {
    /// Lists the streams of a movie or episode. Without `use`, the chosen one plays here, or on the TV when there is one and that is chosen.
    func findStreams(_ id: TitleID, _ name: String, _ season: Int?, _ episode: Int?, prefer: String? = nil, use: ((Video) -> Void)? = nil) {
        guard Addons.shared.isReady else { return tell("No addons yet", "Add a Stremio addon in Settings to play what is not in your TorBox library.") }
        let page = Navigation(rootViewController: StreamsPage(id, name, season, episode, prefer: prefer) { [weak self] video in
            guard let self else { return }
            if let use { return use(video) }
            guard TV.shared.paired != nil else { return Player.play(video, on: self) }
            self.choose(Titles.shared.name(of: video), from: nil, [
                Choice(title: "Play here") { Player.play(video, on: self) }, Choice(title: "Play on \(TV.shared.name)") { Player.playOnTV(video, on: self) },
            ])
        })
        page.modalPresentationStyle = .formSheet
        show(page)
    }

    /// The same, from a button in the bar at the top.
    func choose(from button: UIBarButtonItem, _ choices: [Choice]) {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        for choice in choices { sheet.addAction(UIAlertAction(title: (choice.isChosen ? "✓ " : "") + choice.title, style: choice.isDestructive ? .destructive : .default) { _ in choice.action() }) }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.barButtonItem = button
        show(sheet)
    }
}
