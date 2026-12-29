import UIKit

/// A movie or show: what it is about, its episodes and its files. It need not be in the library.
final class TitlePage: ListPage {
    private let id: String
    private var card: TitleCard
    private var details: TitleDetails?
    private var season: Int?
    private var episodes: [Int: EpisodeDetails] = [:]
    private var numbers: [Int] = []
    private var versions: [Video] = []
    private var listener: PageListener?
    private var like: ListLoader?

    init(_ id: String) {
        self.id = id
        card = TitlePage.card(id) ?? TitleCard(id: id, kind: .movie, name: "")
        super.init()
    }
    init(_ title: TitleSummary) {
        id = title.id.description
        card = TitlePage.card(id) ?? TitleCard(id: id, kind: title.id.kind, name: title.name, year: title.year, summary: title)
        super.init()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    private static func card(_ id: String) -> TitleCard? {
        Titles.shared.catalogue.card(id) ?? Titles.shared.localCards.first { $0.id == id }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        tableView.register(HeadCell.self, forCellReuseIdentifier: "head")
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "More", style: .plain, target: self, action: #selector(more))
        tableView.register(PosterRow.self, forCellReuseIdentifier: "like")
        season = newestLink?.video.id.linkedPlace?.season ?? card.current(Model.shared.positions)?.season ?? seasons.first
        if let title = whole, !Titles.shared.key.isEmpty { like = ListLoader(.like(title, name: card.name)) }
        listener = PageListener([.titles, .positions, .tv], self) { [weak self] in self?.update() }
        update()
        if let title = card.summary?.id {
            Titles.shared.details(title) { [weak self] in
                guard let self else { return }
                let old = self.season
                self.details = $0
                self.update()
                if self.season != old { self.loadEpisodes() }
            }
        }
        loadEpisodes()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        listener?.appears()
    }

    private func loadEpisodes() {
        guard card.kind == .show, let title = card.summary?.id, let season else { return }
        Titles.shared.episodes(title, season: season) { [weak self] found in
            guard let self, self.season == season else { return }
            self.episodes = Dictionary(found.map { ($0.number, $0) }) { first, _ in first }
            self.update()
        }
    }

    /// The Movie Database's own title, when this is all of it. Seasons of other years can have a card of their own, which holds only those.
    private var whole: TitleID? { card.summary?.id.description == id ? card.summary?.id : nil }

    /// Those of the library and of The Movie Database.
    private var seasons: [Int] {
        guard card.kind == .show else { return [] }
        let known = whole == nil ? [] : details?.seasons.map(\.number) ?? []
        return Set(card.seasons + known).sorted { ($0 == 0 ? .max : $0) < ($1 == 0 ? .max : $1) }
    }

    /// What was watched last of this title through an addon's own link.
    private var newestLink: (video: Video, record: PositionRecord)? {
        guard let whole else { return nil }
        let positions = Model.shared.positions
        return Model.shared.linkVideos.values.filter { $0.id.linkedTitle == whole }
            .compactMap { video -> (video: Video, record: PositionRecord)? in positions[video.id].map { (video: video, record: $0) } }.max { $0.record.changed < $1.record.changed }
    }

    private func update() {
        card = Self.card(id) ?? card
        if card.kind == .show, season == nil || !seasons.contains(season!) { season = seasons.first }
        numbers = card.kind == .show ? season.map { Set(card.episodes(in: $0) + (whole == nil ? [] : Array(episodes.keys))).sorted() } ?? [] : []
        // A show can have files without an episode number too.
        versions = card.kind == .show ? card.entries.filter { $0.place == nil }.map(\.video) : card.versions()
        tableView.reloadData()
    }

    private enum UpNow {
        case video(Video, name: String)
        /// Not in the library, so an addon has to have it.
        case find(TitleCard.Place?)
    }

    /// The episode or movie that the large button plays.
    private var upNow: UpNow? {
        let mine = inLibrary
        if let link = newestLink, link.record.changed > (mine?.changed ?? 0) {
            guard link.record.watched, let place = link.video.id.linkedPlace else { return .video(link.video, name: link.video.id.linkedPlace.map(short) ?? "") }
            let next = TitleCard.Place(season: place.season, episode: place.episode + 1)
            if let video = card.version(season: next.season, episode: next.episode, Model.shared.positions) { return .video(video, name: short(next)) }
            // The last one of a season is followed by the first of the next one.
            if season == place.season, !episodes.isEmpty, episodes[next.episode] == nil {
                return seasons.contains(place.season + 1) ? .find(.init(season: place.season + 1, episode: 1)) : .video(link.video, name: short(place))
            }
            return .find(next)
        }
        if let mine { return .video(mine.video, name: mine.name) }
        return whole == nil ? nil : .find(card.kind == .show ? .init(season: seasons.first ?? 1, episode: 1) : nil)
    }

    private func short(_ place: TitleCard.Place) -> String { "S\(place.season) E\(place.episode)" }

    private var inLibrary: (video: Video, name: String, changed: Double)? {
        let positions = Model.shared.positions
        let changed = card.entries.compactMap { positions[$0.video.id]?.changed }.max() ?? 0
        if card.kind == .show, let place = card.current(positions) {
            return card.version(season: place.season, episode: place.episode, positions).map { ($0, short(place), changed) }
        }
        return (card.version(positions) ?? versions.first).map { ($0, "", changed) }
    }

    private func find(_ place: TitleCard.Place?) {
        guard let whole else { return }
        findStreams(whole, card.name, place?.season, place?.episode, prefer: nil)
    }

    private func release(_ number: Int) -> Release? {
        episodes[number]?.aired.flatMap { Release.upcoming(time: nil, day: $0, now: nowInMilliseconds) }.flatMap { $0.isOut(nowInMilliseconds) ? nil : $0 }
    }

    // MARK: The list

    override func numberOfSections(in view: UITableView) -> Int { 4 }
    override func tableView(_ view: UITableView, numberOfRowsInSection section: Int) -> Int { [1, numbers.count, versions.count, like == nil ? 0 : 1][section] }
    override func tableView(_ view: UITableView, heightForRowAt index: IndexPath) -> CGFloat { index.section == 3 ? PosterRow.height : UITableView.automaticDimension }

    override func tableView(_ view: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard section == 1, let season else { return nil }
        let button = ActionButton((season == 0 ? "Specials" : "Season \(season)") + (seasons.count > 1 ? "  ▾" : ""), .plain) { [weak self] in self?.chooseSeason($0) }
        button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        let row = UIStackView(.horizontal, 0, [button, UIView()])
        row.isLayoutMarginsRelativeArrangement = true
        row.layoutMargins = UIEdgeInsets(top: 10, left: 20, bottom: 6, right: 20)
        return row
    }

    override func tableView(_ view: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        section == 1 ? (numbers.isEmpty ? 0.01 : 48) : section == 2 && !versions.isEmpty || section == 3 && like != nil ? 44 : 0.01
    }
    override func tableView(_ view: UITableView, heightForFooterInSection section: Int) -> CGFloat { 0.01 }
    override func tableView(_ view: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 3 ? (like == nil ? nil : "More like this") : section == 2 && !versions.isEmpty ? (card.kind == .show ? "Other videos" : versions.count == 1 ? "File" : "Files") : nil
    }

    override func tableView(_ view: UITableView, cellForRowAt index: IndexPath) -> UITableViewCell {
        switch index.section {
        case 0:
            let cell = view.dequeueReusableCell(withIdentifier: "head", for: index) as! HeadCell
            show(in: cell)
            return cell
        case 1:
            let (cell, number) = (row(index), numbers[index.row])
            let (episode, record) = (episodes[number], card.record(season: season, episode: number, Model.shared.positions))
            let name = episode?.name ?? ""
            let isHere = card.version(season: season, episode: number, Model.shared.positions) != nil
            let left = record.flatMap { !$0.watched && $0.position > 0 ? timeLeft($0.timeLeft) : nil } ?? episode?.minutes.map { "\($0) min" }
            let missing = isHere ? nil : release(number)?.text() ?? "Not in TorBox"
            cell.show(name.isEmpty || name == "Episode \(number)" ? "Episode \(number)" : "\(number). \(name)", [missing, left, episode?.overview].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                      still: episode?.still ?? "", share: record?.share ?? 0, isWatched: record?.watched == true) { [weak self] in self?.menu(number, $0) }
            if !isHere { cell.title.textColor = Theme.faint }
            return cell
        case 3:
            let cell = view.dequeueReusableCell(withIdentifier: "like", for: index) as! PosterRow
            if let like { cell.show(like) { [weak self] in self?.navigationController?.pushViewController(TitlePage($0), animated: true) } }
            return cell
        default:
            let (cell, video) = (row(index), versions[index.row])
            cell.show(video) { [weak self] source in
                guard let self else { return }
                self.choose(video.title, from: source, Player.choices(for: video, on: self))
            }
            if card.kind != .show {
                cell.title.text = video.detail
                cell.detail.text = video.fileName
                cell.detail.isHidden = false
            }
            return cell
        }
    }

    override func tableView(_ view: UITableView, shouldHighlightRowAt index: IndexPath) -> Bool { index.section == 1 || index.section == 2 }
    override func tableView(_ view: UITableView, didSelectRowAt index: IndexPath) {
        view.deselectRow(at: index, animated: true)
        guard index.section == 1 || index.section == 2 else { return }
        let video = index.section == 2 ? versions[index.row] : card.version(season: season, episode: numbers[index.row], Model.shared.positions)
        if let video { Player.play(video, on: self) } else if let season { find(.init(season: season, episode: numbers[index.row])) }
    }

    private func show(in cell: HeadCell) {
        let summary = details?.summary ?? card.summary
        cell.picture.show(summary?.backdrop ?? summary?.poster, .full)
        cell.picture.isHidden = summary?.backdrop == nil && summary?.poster == nil
        cell.name.text = card.name
        cell.about.text = [
            card.year.map(String.init), details?.certificate, details?.minutes.map { "\($0) min" }, summary?.rating.flatMap { $0 > 0 ? String(format: "%.1f ★", $0) : nil },
            (summary?.genres).flatMap { $0.isEmpty ? nil : $0.prefix(3).joined(separator: ", ") },
        ].compactMap { $0 }.joined(separator: "  ·  ")
        cell.overview.text = summary?.overview
        let (cast, makers) = (details?.cast.prefix(6).map(\.name) ?? [], details?.makers.prefix(3).map(\.name) ?? [])
        cell.people.text = [makers.isEmpty ? nil : "By \(makers.joined(separator: ", "))", cast.isEmpty ? nil : "With \(cast.joined(separator: ", "))"].compactMap { $0 }.joined(separator: "\n")
        cell.buttons.clear()
        guard let next = upNow else {
            say("Not in your TorBox library", in: cell)
            return
        }
        switch next {
        case .find(let place):
            guard Addons.shared.isReady else { return say("Not in your TorBox library. A Stremio addon, which you add in Settings, can play it.", in: cell) }
            cell.buttons.addArrangedSubview(ActionButton(["Find streams", place.map(short)].compactMap { $0 }.joined(separator: " "), .filled) { [weak self] _ in self?.find(place) })
        case .video(let video, let name):
            cell.buttons.addArrangedSubview(ActionButton([Titles.shared.start(of: video) > 0 ? "Resume" : "Play", name].filter { !$0.isEmpty }.joined(separator: " "), .filled) { [weak self] _ in
                if let self { Player.play(video, on: self) }
            })
            if TV.shared.paired != nil {
                cell.buttons.addArrangedSubview(ActionButton("Play on TV") { [weak self] _ in if let self { Player.playOnTV(video, on: self) } })
            }
            if Addons.shared.isReady, let item = Upcoming.item(for: video) {
                cell.buttons.addArrangedSubview(ActionButton("Find streams") { [weak self] _ in self?.find(item.place) })
            }
        }
        cell.buttons.addArrangedSubview(UIView())
    }

    private func say(_ text: String, in cell: HeadCell) {
        let label = UILabel(.callout, Theme.faint, lines: 0)
        label.text = text
        cell.buttons.addArrangedSubview(label)
    }

    // MARK: Menus

    private func chooseSeason(_ source: UIView) {
        guard seasons.count > 1 else { return }
        choose(nil, from: source, seasons.map { number in
            Choice(title: number == 0 ? "Specials" : "Season \(number)", isChosen: number == season) {
                self.season = number
                self.episodes = [:]
                self.update()
                self.loadEpisodes()
            }
        })
    }

    private func menu(_ number: Int, _ source: UIView) {
        guard let season else { return }
        let positions = Model.shared.positions
        let place = TitleCard.Place(season: season, episode: number)
        let all = card.versions(season: season, episode: number)
        guard let video = card.version(season: season, episode: number, positions) else {
            return choose("Episode \(number)", from: source, [Choice(title: "Find streams") { self.find(place) }])
        }
        var choices = Player.choices(for: video, on: self, marks: false)
        if all.count > 1 {
            choices.append(Choice(title: "Choose another file (\(all.count))") {
                self.choose("Files of this episode", from: source, all.map { file in Choice(title: file.detail, isChosen: file.id == video.id) { Player.play(file, on: self) } })
            })
        }
        let isWatched = card.record(season: season, episode: number, positions)?.watched == true
        choices.append(mark(isWatched ? "Mark as unwatched" : "Mark as watched", .place(place), !isWatched))
        if number != numbers.first { choices.append(mark("Mark everything up to here as watched", .upTo(place), true)) }
        choose("Episode \(number)", from: source, choices)
    }

    private func mark(_ title: String, _ range: TitleCard.Range, _ watched: Bool) -> Choice {
        Choice(title: title) { Model.shared.mark(self.card.files(toMark: range, watched: watched, Model.shared.positions), watched: watched) }
    }

    @objc private func more() {
        let positions = Model.shared.positions
        var choices: [Choice] = []
        if !card.entries.isEmpty {
            if card.kind == .show, let season {
                let isSeason = card.isWatched(.season(season), positions)
                choices.append(mark(season == 0 ? "Mark the specials as \(isSeason ? "unwatched" : "watched")" : "Mark season \(season) as \(isSeason ? "unwatched" : "watched")", .season(season), !isSeason))
            }
            let isAll = card.isWatched(.all, positions)
            choices.append(mark(card.kind == .show ? "Mark the whole show as \(isAll ? "unwatched" : "watched")" : "Mark as \(isAll ? "unwatched" : "watched")", .all, !isAll))
        }
        if let summary = card.summary {
            let isIn = Model.shared.local.contains(summary.id)
            choices.append(Choice(title: isIn ? "Remove from local library" : "Add to local library") { Model.shared.set(summary, isIn: !isIn) })
        }
        if !card.keys.isEmpty, !Titles.shared.key.isEmpty {
            choices.append(Choice(title: "Change this title") {
                self.navigationController?.pushViewController(MatchPage(self.card), animated: true)
            })
        }
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        choices.forEach { choice in sheet.addAction(UIAlertAction(title: choice.title, style: .default) { _ in choice.action() }) }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        show(sheet)
    }
}

/// The picture, name, buttons and text at the top of a title's page.
private final class HeadCell: UITableViewCell {
    let picture = PictureView(frame: .zero)
    let name = UILabel(.title1, lines: 0, bold: true)
    let about = UILabel(.subheadline, Theme.faint, lines: 0)
    let overview = UILabel(.body, lines: 0)
    let people = UILabel(.footnote, Theme.faint, lines: 0)
    let buttons = UIStackView(.horizontal, 12)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: .default, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        picture.round(12)
        let stack = UIStackView(.vertical, 12, [picture, name, about, buttons, overview, people])
        contentView.add(stack)
        let bottom = stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8)
        bottom.priority = .init(999)
        let shape = picture.heightAnchor.constraint(equalTo: picture.widthAnchor, multiplier: 0.45)
        shape.priority = .init(998)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12), bottom, shape,
            stack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor), stack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

/// Chooses by hand what a title is.
final class MatchPage: ListPage, UISearchBarDelegate {
    private let card: TitleCard
    private let bar = UISearchBar()
    private var found: [TitleSummary] = []
    private var note = "Searching"

    init(_ card: TitleCard) {
        self.card = card
        super.init()
        title = "Change this title"
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        (bar.text, bar.delegate, bar.barStyle) = (card.name, self, Theme.isDark ? .black : .default)
        bar.sizeToFit()
        tableView.tableHeaderView = bar
        search()
    }

    private func search() {
        note = "Searching"
        Titles.shared.search(bar.text ?? "") { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let found): (self.found, self.note) = (found, found.isEmpty ? "Nothing found. Try another name." : "")
            case .failure(let error): (self.found, self.note) = ([], error.localizedDescription)
            }
            self.tableView.reloadData()
        }
    }

    func searchBarSearchButtonClicked(_ bar: UISearchBar) {
        bar.resignFirstResponder()
        search()
    }

    override func numberOfSections(in view: UITableView) -> Int { 2 }
    override func tableView(_ view: UITableView, numberOfRowsInSection section: Int) -> Int { section == 0 ? found.count : 1 }
    override func tableView(_ view: UITableView, titleForFooterInSection section: Int) -> String? { section == 0 && !note.isEmpty ? note : nil }
    override func tableView(_ view: UITableView, cellForRowAt index: IndexPath) -> UITableViewCell {
        let cell = row(index)
        if index.section == 0 {
            let title = found[index.row]
            cell.show(title.name, [title.id.kind == .show ? "Show" : "Movie", title.year.map(String.init)].compactMap { $0 }.joined(separator: ", "), still: title.backdrop ?? "")
        } else { cell.show("None of these", "It keeps the name of its file.") }
        return cell
    }
    override func tableView(_ view: UITableView, didSelectRowAt index: IndexPath) {
        Titles.shared.choose(index.section == 0 ? found[index.row] : nil, for: card)
        navigationController?.popToRootViewController(animated: true)
    }
}
