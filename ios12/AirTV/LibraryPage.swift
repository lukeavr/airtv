import UIKit

/// A poster with its name, and a mark when it has been watched.
final class PosterCell: UICollectionViewCell {
    static let textHeight: CGFloat = 44
    private let picture = PictureView(frame: .zero)
    private let tile = UILabel(.headline, Theme.faint, lines: 4)
    private let name = UILabel(.footnote)
    private let detail = UILabel(.caption2, Theme.faint)
    private let mark = UILabel(.caption1, Theme.onAccent)
    private let line = ProgressLine()

    override init(frame: CGRect) {
        super.init(frame: frame)
        picture.round()
        tile.textAlignment = .center
        (mark.text, mark.textAlignment, mark.backgroundColor) = ("✓", .center, Theme.accent)
        mark.round(11)
        for view in [picture, tile, name, detail, mark, line] { contentView.add(view) }
        NSLayoutConstraint.activate([
            picture.topAnchor.constraint(equalTo: contentView.topAnchor), picture.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            picture.trailingAnchor.constraint(equalTo: contentView.trailingAnchor), picture.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Self.textHeight),
            tile.leadingAnchor.constraint(equalTo: picture.leadingAnchor, constant: 8), tile.trailingAnchor.constraint(equalTo: picture.trailingAnchor, constant: -8),
            tile.centerYAnchor.constraint(equalTo: picture.centerYAnchor),
            name.topAnchor.constraint(equalTo: picture.bottomAnchor, constant: 6), name.leadingAnchor.constraint(equalTo: picture.leadingAnchor), name.trailingAnchor.constraint(equalTo: picture.trailingAnchor),
            detail.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 1), detail.leadingAnchor.constraint(equalTo: picture.leadingAnchor), detail.trailingAnchor.constraint(equalTo: picture.trailingAnchor),
            mark.topAnchor.constraint(equalTo: picture.topAnchor, constant: 6), mark.trailingAnchor.constraint(equalTo: picture.trailingAnchor, constant: -6),
            mark.widthAnchor.constraint(equalToConstant: 22), mark.heightAnchor.constraint(equalToConstant: 22),
            line.leadingAnchor.constraint(equalTo: picture.leadingAnchor, constant: 8), line.trailingAnchor.constraint(equalTo: picture.trailingAnchor, constant: -8),
            line.bottomAnchor.constraint(equalTo: picture.bottomAnchor, constant: -8),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isHighlighted: Bool { didSet { contentView.alpha = isHighlighted ? 0.6 : 1 } }

    func show(_ card: TitleCard) {
        picture.show(card.summary?.poster, .poster)
        tile.text = card.summary?.poster == nil ? card.name : nil
        name.text = card.name
        detail.text = card.isCollection ? (card.entries.count == 1 ? "1 video" : "\(card.entries.count) videos") : card.year.map(String.init) ?? (card.kind == .show ? "Show" : "")
        mark.isHidden = !Titles.shared.isDone(card)
        line.share = 0
    }

    /// A title that need not be in the library.
    func show(_ title: TitleSummary) {
        picture.show(title.poster, .poster)
        tile.text = title.poster == nil ? title.name : nil
        name.text = title.name
        detail.text = title.year.map(String.init) ?? (title.id.kind == .show ? "Show" : "")
        mark.isHidden = !Titles.shared.isDone(title)
        line.share = 0
    }

    func show(_ item: ShelfItem) {
        let (model, titles) = (Model.shared, Titles.shared)
        mark.isHidden = true
        switch item {
        case .video(let video, let isNext):
            let card = titles.catalogue.card(for: video.id)
            let caption = titles.caption(for: video)
            let path = card?.isCollection == false ? card?.summary?.backdrop : nil
            picture.show(path, .wide)
            tile.text = path == nil ? caption.title : nil
            let record = model.positions[video.id]
            name.text = caption.detail.isEmpty || card?.kind != .show ? caption.title : "\(caption.detail), \(caption.title)"
            detail.text = isNext ? "Next episode" : record.map { timeLeft($0.timeLeft) } ?? ""
            line.share = isNext ? 0 : record?.share ?? 0
        case .missing(let next):
            picture.show(next.backdrop, .wide)
            tile.text = next.backdrop == nil ? next.name : nil
            name.text = "\(next.name), S\(next.season) E\(next.episode)"
            detail.text = next.release.map { $0.isOut(nowInMilliseconds) ? "Not in TorBox yet" : $0.text() } ?? "Not in TorBox yet"
            line.share = 0
        }
    }
}

/// A layout that asks for its sizes again when the page gets another width, such as after a video that was watched with the iPad turned.
/// With the old sizes, posters would be too wide for the page, which can keep iOS busy for ever.
final class GridLayout: UICollectionViewFlowLayout {
    override func shouldInvalidateLayout(forBoundsChange bounds: CGRect) -> Bool {
        bounds.width != collectionView?.bounds.width || super.shouldInvalidateLayout(forBoundsChange: bounds)
    }

    override func invalidationContext(forBoundsChange bounds: CGRect) -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forBoundsChange: bounds)
        if bounds.width != collectionView?.bounds.width { (context as? UICollectionViewFlowLayoutInvalidationContext)?.invalidateFlowLayoutDelegateMetrics = true }
        return context
    }

    /// The room between the margins.
    static func width(in view: UICollectionView, _ layout: UICollectionViewFlowLayout) -> CGFloat {
        max(1, floor(view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right - layout.sectionInset.left - layout.sectionInset.right))
    }
}

extension PosterCell {
    static func size(in view: UICollectionView, _ layout: UICollectionViewFlowLayout) -> CGSize {
        let width = GridLayout.width(in: view, layout)
        let count = max(2, floor((width + 16) / ((view.bounds.width < 500 ? 100 : 140) + 16)))
        let one = max(1, floor((width - 16 * (count - 1)) / count))
        return CGSize(width: one, height: floor(one * 1.5) + textHeight)
    }
}

/// The library as posters, with Continue Watching above it.
final class LibraryPage: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UISearchResultsUpdating {
    private let layout = GridLayout()
    private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private let puller = UIRefreshControl()
    private let empty = UILabel(.body, Theme.faint, lines: 0)
    private let spinner = UIActivityIndicatorView(style: Theme.isDark ? .white : .gray)
    private let results = ResultsPage()
    private var search: UISearchController!
    private var listener: PageListener?
    private var cards: [TitleCard] = []
    private var shelf: [ShelfItem] = []
    private var isWaiting = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.dress()
        definesPresentationContext = true
        layout.sectionInset = UIEdgeInsets(top: 8, left: 20, bottom: 24, right: 20)
        (layout.minimumInteritemSpacing, layout.minimumLineSpacing) = (16, 18)
        grid.backgroundColor = .clear
        grid.alwaysBounceVertical = true
        grid.contentInsetAdjustmentBehavior = .always
        (grid.dataSource, grid.delegate) = (self, self)
        grid.register(PosterCell.self, forCellWithReuseIdentifier: "poster")
        grid.register(ShelfCell.self, forCellWithReuseIdentifier: "shelf")
        grid.register(GridHeading.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: "heading")
        grid.onHold { [weak self] index, cell in
            guard let self, index.section == 1 else { return }
            self.cardMenu(self.cards[index.item], from: cell)
        }
        puller.tintColor = Theme.faint
        puller.addTarget(self, action: #selector(pull), for: .valueChanged)
        grid.refreshControl = puller
        view.fill(with: grid)
        empty.textAlignment = .center
        view.add(empty)
        view.add(spinner)
        NSLayoutConstraint.activate([
            empty.centerYAnchor.constraint(equalTo: view.centerYAnchor), empty.centerXAnchor.constraint(equalTo: view.centerXAnchor), empty.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
            empty.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor), spinner.bottomAnchor.constraint(equalTo: empty.topAnchor, constant: -16),
        ])

        search = UISearchController(searchResultsController: results)
        search.searchResultsUpdater = self
        search.searchBar.placeholder = "Movies, shows and files"
        results.host = self
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Sort and filter", style: .plain, target: self, action: #selector(sort))
        listener = PageListener([.library, .titles, .positions], self) { [weak self] in self?.changed() }
        update()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        listener?.appears()
    }

    /// Many changes can come at once, and the page is only worth making again a few times a second.
    private func changed() {
        guard !isWaiting else { return }
        isWaiting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.isWaiting = false
            self?.update()
        }
    }

    private func update() {
        let (model, titles) = (Model.shared, Titles.shared)
        cards = Options.sort.sorted(titles.shown.filter { Options.kind == nil || !$0.isCollection && $0.kind == Options.kind })
        shelf = titles.isReady ? model.continueWatching : []
        grid.reloadData()
        if !model.isRefreshing, puller.isRefreshing { puller.endRefreshing() }
        let isLoading = !titles.isReady || cards.isEmpty && model.isRefreshing
        if isLoading, !model.key.isEmpty { spinner.startAnimating() } else { spinner.stopAnimating() }
        empty.isHidden = !cards.isEmpty
        empty.text = model.key.isEmpty ? "Welcome to AirTV.\n\nOpen Settings to add your TorBox key, or to import the settings of another iPad or iPhone."
            : isLoading ? "Loading your library" : Options.source == .local ? "Your local library is empty." : Options.kind != nil ? "Nothing here with this filter." : "No videos in TorBox yet."
        results.update()
    }

    @objc private func pull() {
        Model.shared.pullToRefresh { [weak self] in self?.puller.endRefreshing() }
    }

    @objc private func sort() {
        func kind(_ title: String, _ kind: Guess.Kind?) -> Choice {
            Choice(title: title, isChosen: Options.kind == kind) {
                Options.kind = kind
                self.update()
            }
        }
        let sorts = SortOrder.allCases.map { order in
            Choice(title: "Sort by \(order.title.lowercased())", isChosen: Options.sort == order) {
                Options.sort = order
                Change.library.post()
            }
        }
        let sources = LibrarySource.allCases.map { source in
            Choice(title: source.title, isChosen: Options.source == source) {
                Options.source = source
                self.update()
            }
        }
        let sheet = [kind("Movies and shows", nil), kind("Movies", .movie), kind("Shows", .show)] + sorts + sources
        let list = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.forEach { choice in list.addAction(UIAlertAction(title: (choice.isChosen ? "✓ " : "") + choice.title, style: .default) { _ in choice.action() }) }
        list.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        list.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        show(list)
    }

    func updateSearchResults(for controller: UISearchController) { results.search(controller.searchBar.text ?? "") }

    // MARK: The grid

    private var notice: String? {
        let (model, titles) = (Model.shared, Titles.shared)
        if let problem = model.problem { return problem }
        if titles.waiting > 0 { return "Finding details for \(titles.waiting) titles" }
        if titles.key.isEmpty, !cards.isEmpty { return "Add a free key from The Movie Database in Settings to see posters and descriptions." }
        return titles.problem
    }

    func numberOfSections(in view: UICollectionView) -> Int { 2 }
    func collectionView(_ view: UICollectionView, numberOfItemsInSection section: Int) -> Int { section == 0 ? (shelf.isEmpty ? 0 : 1) : cards.count }

    func collectionView(_ view: UICollectionView, cellForItemAt index: IndexPath) -> UICollectionViewCell {
        if index.section == 0 {
            let cell = view.dequeueReusableCell(withReuseIdentifier: "shelf", for: index) as! ShelfCell
            cell.show(shelf) { [weak self] in self?.open($0) } menu: { [weak self] in self?.menu($0, $1) }
            return cell
        }
        let cell = view.dequeueReusableCell(withReuseIdentifier: "poster", for: index) as! PosterCell
        cell.show(cards[index.item])
        return cell
    }

    func collectionView(_ view: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt index: IndexPath) -> CGSize {
        index.section == 0 ? CGSize(width: GridLayout.width(in: view, self.layout), height: ShelfCell.height) : PosterCell.size(in: view, self.layout)
    }

    func collectionView(_ view: UICollectionView, layout: UICollectionViewLayout, insetForSectionAt section: Int) -> UIEdgeInsets {
        section == 0 && shelf.isEmpty ? .zero : self.layout.sectionInset
    }

    func collectionView(_ view: UICollectionView, layout: UICollectionViewLayout, referenceSizeForHeaderInSection section: Int) -> CGSize {
        section == 0 ? CGSize(width: 1, height: shelf.isEmpty ? 0 : 36) : CGSize(width: 1, height: notice == nil ? 36 : 64)
    }

    func collectionView(_ view: UICollectionView, viewForSupplementaryElementOfKind kind: String, at index: IndexPath) -> UICollectionReusableView {
        let heading = view.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "heading", for: index) as! GridHeading
        if index.section == 0 { heading.show("Continue Watching", nil) } else {
            let name = Options.kind == .movie ? "Movies" : Options.kind == .show ? "Shows" : Options.source.title
            heading.show(cards.isEmpty ? "" : "\(name), \(cards.count)", notice)
        }
        return heading
    }

    func collectionView(_ view: UICollectionView, didSelectItemAt index: IndexPath) {
        guard index.section == 1 else { return }
        open(cards[index.item])
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { _ in self.layout.invalidateLayout() })
    }

    // MARK: Opening

    func open(_ card: TitleCard) {
        navigationController?.pushViewController(card.isCollection ? VideosPage(card.name, card.entries.map(\.video)) : TitlePage(card.id), animated: true)
    }

    private func open(_ item: ShelfItem) {
        switch item {
        case .video(let video, _): Player.play(video, on: self)
        case .missing(let next) where Addons.shared.isReady && next.release?.isOut(nowInMilliseconds) != false:
            findStreams(next.title, next.name, next.season, next.episode, prefer: Model.shared.provider(for: next.title))
        case .missing(let next):
            if let card = Titles.shared.catalogue.card(next.title.description) { open(card) } else {
                tell(next.name, "Season \(next.season), episode \(next.episode) is not in your TorBox library.")
            }
        }
    }

    private func menu(_ item: ShelfItem, _ source: UIView) {
        var choices: [Choice] = []
        if let video = item.video {
            choices = Player.choices(for: video, on: self)
            if let card = Titles.shared.catalogue.card(for: video.id) ?? video.id.linkedTitle.flatMap({ Titles.shared.catalogue.card($0.description) }) { choices.append(Choice(title: "Open \(card.name)") { self.open(card) }) }
        } else if case .missing(let next) = item {
            let card = Titles.shared.catalogue.card(next.title.description)
            if let card { choices.append(Choice(title: "Open \(card.name)") { self.open(card) }) }
            choices += marks(card ?? TitleCard(next), .place(.init(season: next.season, episode: next.episode)))
        }
        choices.append(Choice(title: "Remove from Continue Watching", isDestructive: true) { Model.shared.removeFromContinueWatching(item) })
        choose(item.video.map { Titles.shared.name(of: $0) }, from: source, choices)
    }
}

final class GridHeading: UICollectionReusableView {
    private let title = UILabel(.title3, bold: true)
    private let notice = UILabel(.footnote, Theme.faint, lines: 2)

    override init(frame: CGRect) {
        super.init(frame: frame)
        let stack = UIStackView(.vertical, 2, [title, notice])
        add(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 20), stack.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ title: String, _ notice: String?) { (self.title.text, self.notice.text, self.notice.isHidden) = (title, notice, notice == nil) }
}

/// A row of wide cards that scrolls sideways.
final class ShelfCell: UICollectionViewCell, UICollectionViewDataSource, UICollectionViewDelegate {
    private static let size = CGSize(width: 232, height: 131 + PosterCell.textHeight)
    static var height: CGFloat { size.height }
    private let layout = UICollectionViewFlowLayout()
    private lazy var row = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private var items: [ShelfItem] = []
    private var open: (ShelfItem) -> Void = { _ in }
    private var menu: (ShelfItem, UIView) -> Void = { _, _ in }

    override init(frame: CGRect) {
        super.init(frame: frame)
        (layout.scrollDirection, layout.itemSize, layout.minimumLineSpacing) = (.horizontal, Self.size, 16)
        (row.dataSource, row.delegate, row.backgroundColor, row.showsHorizontalScrollIndicator, row.clipsToBounds) = (self, self, .clear, false, false)
        row.register(PosterCell.self, forCellWithReuseIdentifier: "card")
        row.onHold { [weak self] index, cell in
            if let self { self.menu(self.items[index.item], cell) }
        }
        contentView.fill(with: row)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ items: [ShelfItem], open: @escaping (ShelfItem) -> Void, menu: @escaping (ShelfItem, UIView) -> Void) {
        (self.items, self.open, self.menu) = (items, open, menu)
        row.reloadData()
    }

    func collectionView(_ view: UICollectionView, numberOfItemsInSection section: Int) -> Int { items.count }
    func collectionView(_ view: UICollectionView, cellForItemAt index: IndexPath) -> UICollectionViewCell {
        let cell = view.dequeueReusableCell(withReuseIdentifier: "card", for: index) as! PosterCell
        cell.show(items[index.item])
        return cell
    }
    func collectionView(_ view: UICollectionView, didSelectItemAt index: IndexPath) { open(items[index.item]) }
}

// MARK: Menus of posters

/// Touch and hold on a card.
private final class Hold: UILongPressGestureRecognizer {
    private let action: (IndexPath, UIView) -> Void

    init(_ action: @escaping (IndexPath, UIView) -> Void) {
        self.action = action
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(held))
    }

    @objc private func held() {
        guard state == .began, let list = view as? UICollectionView, let index = list.indexPathForItem(at: location(in: list)), let cell = list.cellForItem(at: index) else { return }
        action(index, cell)
    }
}

extension UICollectionView {
    func onHold(_ action: @escaping (IndexPath, UIView) -> Void) { addGestureRecognizer(Hold(action)) }
}

extension UIViewController {
    /// Marks a movie, an episode, a season or a whole show. It does not have to be in TorBox.
    func marks(_ card: TitleCard, _ range: TitleCard.Range) -> [Choice] {
        guard card.canMark else { return [] }
        let marking = Titles.shared.marking(card, range)
        var choices: [Choice] = []
        func add(_ title: String, _ range: TitleCard.Range, _ watched: Bool) {
            choices.append(Choice(title: title) {
                Titles.shared.mark(card, range, watched: watched) { [weak self] in if let problem = $0 { self?.tell("Not everything was marked", problem) } }
            })
        }
        if marking.offersWatched { add(card.markName(range, "watched"), range, true) }
        if marking.offersUnwatched { add(card.markName(range, "unwatched"), range, false) }
        if let end = marking.end, Titles.shared.marking(card, .upTo(end)).offersWatched {
            if case .season(let season) = range { add("Mark all up to season \(season) as watched", .upTo(end), true) } else { add("Mark all up to here as watched", .upTo(end), true) }
        }
        return choices
    }

    /// The menu of a poster.
    func cardMenu(_ card: TitleCard, from source: UIView) {
        var choices = marks(card, .all)
        if let summary = card.summary {
            let isIn = Model.shared.local.contains(summary.id)
            choices.append(Choice(title: isIn ? "Remove from local library" : "Add to local library") { Model.shared.set(summary, isIn: !isIn) })
        }
        if !choices.isEmpty { choose(card.name, from: source, choices) }
    }
}
