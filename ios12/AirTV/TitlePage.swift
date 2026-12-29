import UIKit

/// A movie or show: what it is about, its episodes and its files.
final class TitlePage: ListPage {
    private let id: String
    private var card: TitleCard
    private var details: TitleDetails?
    private var season: Int?
    private var episodes: [Int: EpisodeDetails] = [:]
    private var numbers: [Int] = []
    private var versions: [Video] = []
    private var listener: Listener?

    init(_ id: String) {
        self.id = id
        card = TitlePage.card(id) ?? TitleCard(id: id, kind: .movie, name: "")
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
        season = card.current(Model.shared.positions)?.season ?? card.seasons.first
        listener = Listener([.titles, .positions, .tv]) { [weak self] in self?.update() }
        update()
        if let title = card.summary?.id {
            Titles.shared.details(title) { [weak self] in
                self?.details = $0
                self?.tableView.reloadData()
            }
        }
        loadEpisodes()
    }

    private func loadEpisodes() {
        guard card.kind == .show, let title = card.summary?.id, let season else { return }
        Titles.shared.episodes(title, season: season) { [weak self] found in
            guard let self, self.season == season else { return }
            self.episodes = Dictionary(found.map { ($0.number, $0) }) { first, _ in first }
            self.tableView.reloadData()
        }
    }

    private func update() {
        card = Self.card(id) ?? card
        if card.kind == .show, season == nil || !card.seasons.contains(season!) { season = card.seasons.first }
        numbers = card.kind == .show ? season.map(card.episodes) ?? [] : []
        // A show can have files without an episode number too.
        versions = card.kind == .show ? card.entries.filter { $0.place == nil }.map(\.video) : card.versions()
        tableView.reloadData()
    }

    /// The episode or movie that the large button plays.
    private var upNow: (video: Video, name: String)? {
        let positions = Model.shared.positions
        if card.kind == .show, let place = card.current(positions) {
            return card.version(season: place.season, episode: place.episode, positions).map { ($0, "S\(place.season) E\(place.episode)") }
        }
        return (card.version(positions) ?? versions.first).map { ($0, "") }
    }

    // MARK: The list

    override func numberOfSections(in view: UITableView) -> Int { 3 }
    override func tableView(_ view: UITableView, numberOfRowsInSection section: Int) -> Int { [1, numbers.count, versions.count][section] }

    override func tableView(_ view: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard section == 1, let season else { return nil }
        let button = ActionButton((season == 0 ? "Specials" : "Season \(season)") + (card.seasons.count > 1 ? "  ▾" : ""), .plain) { [weak self] in self?.chooseSeason($0) }
        button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        let row = UIStackView(.horizontal, 0, [button, UIView()])
        row.isLayoutMarginsRelativeArrangement = true
        row.layoutMargins = UIEdgeInsets(top: 10, left: 20, bottom: 6, right: 20)
        return row
    }

    override func tableView(_ view: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        section == 1 ? (numbers.isEmpty ? 0.01 : 48) : section == 2 && !versions.isEmpty ? 44 : 0.01
    }
    override func tableView(_ view: UITableView, heightForFooterInSection section: Int) -> CGFloat { 0.01 }
    override func tableView(_ view: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 2 && !versions.isEmpty ? (card.kind == .show ? "Other videos" : versions.count == 1 ? "File" : "Files") : nil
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
            let left = record.flatMap { !$0.watched && $0.position > 0 ? timeLeft($0.timeLeft) : nil } ?? episode?.minutes.map { "\($0) min" }
            cell.show(name.isEmpty || name == "Episode \(number)" ? "Episode \(number)" : "\(number). \(name)", [left, episode?.overview].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                      still: episode?.still ?? "", share: record?.share ?? 0, isWatched: record?.watched == true) { [weak self] in self?.menu(number, $0) }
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

    override func tableView(_ view: UITableView, shouldHighlightRowAt index: IndexPath) -> Bool { index.section > 0 }
    override func tableView(_ view: UITableView, didSelectRowAt index: IndexPath) {
        view.deselectRow(at: index, animated: true)
        let video = index.section == 2 ? versions[index.row] : card.version(season: season, episode: numbers[index.row], Model.shared.positions)
        if let video { Player.play(video, on: self) }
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
            cell.buttons.addArrangedSubview(UILabel(.callout, Theme.faint))
            (cell.buttons.arrangedSubviews[0] as? UILabel)?.text = "Not in your TorBox library"
            return
        }
        let place = Titles.shared.start(of: next.video)
        cell.buttons.addArrangedSubview(ActionButton([place > 0 ? "Resume" : "Play", next.name].filter { !$0.isEmpty }.joined(separator: " "), .filled) { [weak self] _ in
            if let self { Player.play(next.video, on: self) }
        })
        if TV.shared.paired != nil {
            cell.buttons.addArrangedSubview(ActionButton("Play on TV") { [weak self] _ in if let self { Player.playOnTV(next.video, on: self) } })
        }
        cell.buttons.addArrangedSubview(UIView())
    }

    // MARK: Menus

    private func chooseSeason(_ source: UIView) {
        guard card.seasons.count > 1 else { return }
        choose(nil, from: source, card.seasons.map { number in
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
        guard let video = card.version(season: season, episode: number, positions) else { return }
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
