import UIKit

/// A row with a title, a line below it, and how far it was watched.
final class RowCell: UITableViewCell {
    let title = UILabel(.body, lines: 2)
    let detail = UILabel(.footnote, Theme.faint, lines: 2)
    let line = ProgressLine()
    let picture = PictureView(frame: .zero)
    let more = UIButton(type: .system)
    var menu: (UIView) -> Void = { _ in }
    private var pictureWidth: NSLayoutConstraint!

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: .default, reuseIdentifier: reuseIdentifier)
        backgroundColor = Theme.card
        let chosen = UIView()
        chosen.backgroundColor = Theme.chosen
        selectedBackgroundView = chosen
        picture.round(6)
        more.setTitle("•••", for: .normal)
        more.addTarget(self, action: #selector(tapped), for: .touchUpInside)
        more.setContentHuggingPriority(.required, for: .horizontal)
        more.setContentCompressionResistancePriority(.required, for: .horizontal)
        more.accessibilityLabel = "More"
        let text = UIStackView(.vertical, 4, [title, detail, line])
        let row = UIStackView(.horizontal, 14, [picture, text, more], align: .center)
        contentView.add(row)
        pictureWidth = picture.widthAnchor.constraint(equalToConstant: 124)
        let bottom = row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10)
        bottom.priority = .init(999)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10), bottom,
            row.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor), row.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            pictureWidth, picture.heightAnchor.constraint(equalTo: picture.widthAnchor, multiplier: 9 / 16), more.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
            more.widthAnchor.constraint(greaterThanOrEqualToConstant: 40),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func tapped() { menu(more) }

    /// `still` is a picture's path. Nil leaves out its space, and an empty text keeps it.
    func show(_ title: String, _ detail: String, still: String? = nil, share: Double = 0, isWatched: Bool = false, menu: ((UIView) -> Void)? = nil) {
        self.title.text = (isWatched ? "✓ " : "") + title
        self.title.textColor = Theme.text
        self.detail.text = detail
        self.detail.isHidden = detail.isEmpty
        line.share = isWatched ? 0 : share
        picture.isHidden = still == nil
        picture.show(still?.isEmpty == false ? still : nil, .poster)
        more.isHidden = menu == nil
        self.menu = menu ?? { _ in }
        accessoryType = .none
    }

    func show(_ video: Video, menu: @escaping (UIView) -> Void) {
        let record = Model.shared.positions[video.id]
        show(video.title, video.detail + (record.map { !$0.watched && $0.position > 0 ? ", \(timeLeft($0.timeLeft))" : "" } ?? ""),
             share: record?.share ?? 0, isWatched: record?.watched == true, menu: menu)
    }
}

/// Tells a screen to look again, but only while it can be seen. One that is hidden, such as behind the player, does so when it appears.
final class PageListener {
    private var listener: Listener?
    private var isStale = false
    private let action: () -> Void

    init(_ changes: [Change], _ page: UIViewController, _ action: @escaping () -> Void) {
        self.action = action
        listener = Listener(changes) { [weak self, weak page] in
            if page?.viewIfLoaded?.window == nil { self?.isStale = true } else { action() }
        }
    }

    func appears() {
        guard isStale else { return }
        isStale = false
        action()
    }
}

/// A list in the app's look.
class ListPage: UITableViewController {
    init() { super.init(style: .grouped) }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.dress()
        tableView.register(RowCell.self, forCellReuseIdentifier: "row")
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 64
    }

    func row(_ index: IndexPath) -> RowCell { tableView.dequeueReusableCell(withIdentifier: "row", for: index) as! RowCell }

    override func tableView(_ view: UITableView, willDisplayHeaderView header: UIView, forSection section: Int) {
        (header as? UITableViewHeaderFooterView)?.textLabel?.textColor = Theme.faint
    }
    override func tableView(_ view: UITableView, willDisplayFooterView footer: UIView, forSection section: Int) {
        (footer as? UITableViewHeaderFooterView)?.textLabel?.textColor = Theme.faint
    }
}

/// What a folder in TorBox holds. Nil is the top.
final class FolderPage: ListPage {
    private let id: String?
    private var items: [LibraryItem] = []
    private var listener: PageListener?

    init(_ id: String?) {
        self.id = id
        super.init()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        if id == nil {
            let puller = UIRefreshControl()
            puller.tintColor = Theme.faint
            puller.addTarget(self, action: #selector(pull), for: .valueChanged)
            refreshControl = puller
        }
        listener = PageListener([.library, .positions], self) { [weak self] in self?.update() }
        update()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        listener?.appears()
    }

    private func update() {
        let library = Model.shared.library
        items = Options.sort.sorted(id.map { library.folder($0)?.items ?? [] } ?? library.items)
        if let id, let folder = library.folder(id) { title = folder.name }
        tableView.reloadData()
    }

    @objc private func pull() { Model.shared.pullToRefresh { [weak self] in self?.refreshControl?.endRefreshing() } }

    override func tableView(_ view: UITableView, numberOfRowsInSection section: Int) -> Int { items.count }
    override func tableView(_ view: UITableView, cellForRowAt index: IndexPath) -> UITableViewCell {
        let cell = row(index)
        cell.show(items[index.row], on: self)
        return cell
    }
    override func tableView(_ view: UITableView, didSelectRowAt index: IndexPath) {
        view.deselectRow(at: index, animated: true)
        open(items[index.row])
    }
}

extension RowCell {
    func show(_ item: LibraryItem, on page: UIViewController) {
        switch item {
        case .folder(let folder):
            show(folder.name, folder.videoCount == 1 ? "1 video" : "\(folder.videoCount) videos")
            accessoryType = .disclosureIndicator
        case .video(let video): show(video) { page.choose(video.title, from: $0, Player.choices(for: video, on: page)) }
        case .other(let file):
            show(file.name, Old.size(file.size))
            title.textColor = Theme.faint
        }
    }
}

extension UIViewController {
    func open(_ item: LibraryItem) {
        switch item {
        case .folder(let folder): navigationController?.pushViewController(FolderPage(folder.id), animated: true)
        case .video(let video): Player.play(video, on: self)
        case .other: break
        }
    }
}

/// Videos that belong to no movie or show, such as home videos.
final class VideosPage: ListPage {
    private let videos: [Video]
    private var listener: Listener?

    init(_ name: String, _ videos: [Video]) {
        self.videos = videos
        super.init()
        title = name
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        listener = Listener([.positions]) { [weak self] in self?.tableView.reloadData() }
    }

    override func tableView(_ view: UITableView, numberOfRowsInSection section: Int) -> Int { videos.count }
    override func tableView(_ view: UITableView, cellForRowAt index: IndexPath) -> UITableViewCell {
        let (cell, video) = (row(index), videos[index.row])
        cell.show(video) { [weak self] source in
            guard let self else { return }
            self.choose(video.title, from: source, Player.choices(for: video, on: self))
        }
        return cell
    }
    override func tableView(_ view: UITableView, didSelectRowAt index: IndexPath) {
        view.deselectRow(at: index, animated: true)
        Player.play(videos[index.row], on: self)
    }
}

/// What a search finds: titles first, then folders and files.
final class ResultsPage: ListPage {
    /// The page whose navigation the results open in.
    weak var host: LibraryPage?
    private var text = ""
    private var cards: [TitleCard] = []
    private var items: [LibraryItem] = []

    func search(_ text: String) {
        self.text = text.trimmingCharacters(in: .whitespaces)
        update()
    }

    func update() {
        guard !text.isEmpty else {
            (cards, items) = ([], [])
            return tableView.reloadData()
        }
        let wanted = text
        cards = Array(TitleCard.playableFirst(Catalogue.search(text, in: Titles.shared.shown)).prefix(60))
        tableView.reloadData()
        Model.shared.search(text) { [weak self] found in
            guard let self, self.text == wanted else { return }
            self.items = Array(found.prefix(100))
            self.tableView.reloadData()
        }
    }

    override func numberOfSections(in view: UITableView) -> Int { 2 }
    override func tableView(_ view: UITableView, numberOfRowsInSection section: Int) -> Int { section == 0 ? cards.count : items.count }
    override func tableView(_ view: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? (cards.isEmpty ? nil : "Movies and shows") : items.isEmpty ? (cards.isEmpty && !text.isEmpty ? "Nothing found" : nil) : "Folders and files"
    }
    override func tableView(_ view: UITableView, cellForRowAt index: IndexPath) -> UITableViewCell {
        let cell = row(index)
        if index.section == 0 {
            let card = cards[index.row]
            cell.show(card.name, [card.isCollection ? "Videos" : card.kind == .show ? "Show" : "Movie", card.year.map(String.init)].compactMap { $0 }.joined(separator: ", "),
                      still: card.summary?.backdrop ?? "", isWatched: card.isDone(Model.shared.positions))
        } else if let host { cell.show(items[index.row], on: host) }
        return cell
    }
    override func tableView(_ view: UITableView, didSelectRowAt index: IndexPath) {
        view.deselectRow(at: index, animated: true)
        if index.section == 0 { host?.open(cards[index.row]) } else { host?.open(items[index.row]) }
    }
}

private extension TitleCard {
    /// In name order they are already, so this keeps it, with what has files first.
    static func playableFirst(_ cards: [TitleCard]) -> [TitleCard] { cards.filter { !$0.entries.isEmpty } + cards.filter { $0.entries.isEmpty } }
}
