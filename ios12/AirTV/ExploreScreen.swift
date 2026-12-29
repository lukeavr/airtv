import UIKit

/// Fetches a list of The Movie Database page by page. Used on the main thread.
final class ListLoader {
    let list: ExploreList
    private(set) var titles: [TitleSummary] = []
    private(set) var problem: String?
    private(set) var hasMore = true
    private(set) var isLoading = false
    private var page = 0
    var changed: () -> Void = {}

    init(_ list: ExploreList) { self.list = list }

    func more() {
        guard hasMore, !isLoading else { return }
        (isLoading, problem) = (true, nil)
        let (list, next) = (list, page + 1)
        Work.attempt({ try Titles.shared.explore(list, page: next) }) { result in
            self.isLoading = false
            switch result {
            case .success(let found):
                (self.page, self.hasMore) = (next, found.hasMore)
                // A title can move to the next page between two requests.
                let known = Set(self.titles.map(\.id))
                self.titles += found.titles.filter { !known.contains($0.id) }
                // The first page of a search can hold only people, which are left out.
                if self.titles.isEmpty, next < 3 { self.more() }
            case .failure(let error): self.problem = error.localizedDescription
            }
            self.changed()
        }
    }
}

/// Movies and shows to look around in, whether or not they are in TorBox. Each row scrolls sideways.
final class ExploreScreen: ListPage, UISearchBarDelegate {
    private var rows: [ListLoader] = []
    private let results = TitleGrid(.search(""))
    private var search: UISearchController!
    private var listener: Listener?
    private var isWaiting = false

    override func viewDidLoad() {
        super.viewDidLoad()
        definesPresentationContext = true
        tableView.register(PosterRow.self, forCellReuseIdentifier: "posters")
        tableView.separatorStyle = .none
        search = UISearchController(searchResultsController: results)
        search.searchBar.placeholder = "Any movie or show"
        search.searchBar.delegate = self
        results.host = self
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(title: "Browse", style: .plain, target: self, action: #selector(browse)), UIBarButtonItem(title: "Providers", style: .plain, target: self, action: #selector(providers)),
        ]
        let puller = UIRefreshControl()
        puller.tintColor = Theme.faint
        puller.addTarget(self, action: #selector(pull), for: .valueChanged)
        refreshControl = puller
        listener = Listener([.titles]) { [weak self] in self?.changed() }
        make(again: false)
    }

    private func changed() {
        guard !isWaiting else { return }
        isWaiting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.isWaiting = false
            self?.make(again: false)
        }
    }

    /// Rows that are there already keep what they hold.
    private func make(again: Bool) {
        guard !Titles.shared.key.isEmpty else {
            rows = []
            return tableView.reloadData()
        }
        let wanted = ExploreList.rows(watched: ExploreList.watched(Titles.shared.catalogue, Model.shared.positions))
        guard again || wanted != rows.map(\.list) || !Titles.shared.key.isEmpty && rows.contains(where: { $0.problem != nil }) else { return }
        rows = wanted.map { list in (again ? nil : rows.first { $0.list == list && $0.problem == nil }) ?? ListLoader(list) }
        tableView.reloadData()
    }

    @objc private func pull() {
        make(again: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.refreshControl?.endRefreshing() }
    }

    private func open(_ list: ExploreList) { navigationController?.pushViewController(TitleGrid(list), animated: true) }

    @objc private func browse(_ button: UIBarButtonItem) {
        choose(from: button, [Choice(title: "Browse movies") { self.open(.browse(.init(kind: .movie))) }, Choice(title: "Browse TV shows") { self.open(.browse(.init(kind: .show))) }])
    }

    @objc private func providers(_ button: UIBarButtonItem) {
        choose(from: button, Provider.all.map { provider in Choice(title: provider.name) { self.open(.browse(.init(kind: .show, provider: provider.id))) } })
    }

    func searchBarSearchButtonClicked(_ bar: UISearchBar) {
        let text = (bar.text ?? "").trimmingCharacters(in: .whitespaces)
        if !text.isEmpty { results.show(.search(text)) }
    }

    // MARK: The rows

    override func numberOfSections(in view: UITableView) -> Int { max(1, rows.count) }
    override func tableView(_ view: UITableView, numberOfRowsInSection section: Int) -> Int { rows.isEmpty ? 0 : 1 }
    override func tableView(_ view: UITableView, titleForFooterInSection section: Int) -> String? { rows.isEmpty ? "Add a free key from The Movie Database in Settings to look around here." : nil }
    override func tableView(_ view: UITableView, heightForRowAt index: IndexPath) -> CGFloat { PosterRow.height }
    override func tableView(_ view: UITableView, heightForHeaderInSection section: Int) -> CGFloat { rows.isEmpty ? 0.01 : 44 }
    override func tableView(_ view: UITableView, heightForFooterInSection section: Int) -> CGFloat { rows.isEmpty ? 60 : 0.01 }

    override func tableView(_ view: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard !rows.isEmpty else { return nil }
        let list = rows[section].list
        let title = UILabel(.title3, bold: true)
        title.text = list.title
        let row = UIStackView(.horizontal, 12, [title, ActionButton("See all", .plain) { [weak self] _ in self?.open(list) }])
        row.isLayoutMarginsRelativeArrangement = true
        row.layoutMargins = UIEdgeInsets(top: 8, left: 20, bottom: 4, right: 20)
        return row
    }

    override func tableView(_ view: UITableView, cellForRowAt index: IndexPath) -> UITableViewCell {
        let cell = view.dequeueReusableCell(withIdentifier: "posters", for: index) as! PosterRow
        cell.show(rows[index.section]) { [weak self] in self?.navigationController?.pushViewController(TitlePage($0), animated: true) } menu: { [weak self] in
            self?.cardMenu(Titles.shared.card($0), from: $1)
        }
        return cell
    }
}

/// Posters of one list, side by side.
final class PosterRow: UITableViewCell, UICollectionViewDataSource, UICollectionViewDelegate {
    private static let size = CGSize(width: 124, height: 186 + PosterCell.textHeight)
    static var height: CGFloat { size.height + 8 }
    private let layout = UICollectionViewFlowLayout()
    private lazy var row = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private let note = UILabel(.footnote, Theme.faint, lines: 0)
    private var loader: ListLoader?
    private var open: (TitleSummary) -> Void = { _ in }
    private var menu: (TitleSummary, UIView) -> Void = { _, _ in }
    private var listener: Listener?
    private var isStale = false

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: .default, reuseIdentifier: reuseIdentifier)
        (backgroundColor, selectionStyle) = (.clear, .none)
        (layout.scrollDirection, layout.itemSize, layout.minimumLineSpacing) = (.horizontal, Self.size, 14)
        layout.sectionInset = UIEdgeInsets(top: 0, left: 20, bottom: 0, right: 20)
        (row.dataSource, row.delegate, row.backgroundColor, row.showsHorizontalScrollIndicator) = (self, self, .clear, false)
        row.register(PosterCell.self, forCellWithReuseIdentifier: "card")
        row.onHold { [weak self] index, cell in
            if let self, let title = self.loader?.titles[index.item] { self.menu(title, cell) }
        }
        // The ticks follow what was marked. A row that is not on the screen waits until it is.
        listener = Listener([.positions, .titles]) { [weak self] in
            guard let self else { return }
            if self.window == nil { self.isStale = true } else { self.row.reloadData() }
        }
        contentView.fill(with: row)
        contentView.add(note)
        NSLayoutConstraint.activate([
            note.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20), note.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            note.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard isStale, window != nil else { return }
        isStale = false
        row.reloadData()
    }

    func show(_ loader: ListLoader, open: @escaping (TitleSummary) -> Void, menu: @escaping (TitleSummary, UIView) -> Void) {
        self.loader?.changed = {}
        (self.loader, self.open, self.menu) = (loader, open, menu)
        loader.changed = { [weak self] in self?.update() }
        row.contentOffset = .zero
        update()
        if loader.titles.isEmpty { loader.more() }
    }

    private func update() {
        guard let loader else { return }
        note.text = loader.titles.isEmpty ? loader.problem ?? (loader.isLoading || loader.hasMore ? "Loading" : "Nothing here now.") : nil
        row.reloadData()
    }

    func collectionView(_ view: UICollectionView, numberOfItemsInSection section: Int) -> Int { loader?.titles.count ?? 0 }
    func collectionView(_ view: UICollectionView, cellForItemAt index: IndexPath) -> UICollectionViewCell {
        let cell = view.dequeueReusableCell(withReuseIdentifier: "card", for: index) as! PosterCell
        if let title = loader?.titles[index.item] { cell.show(title) }
        return cell
    }
    func collectionView(_ view: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt index: IndexPath) {
        if let loader, index.item >= loader.titles.count - 6, loader.problem == nil { loader.more() }
    }
    func collectionView(_ view: UICollectionView, didSelectItemAt index: IndexPath) { if let title = loader?.titles[index.item] { open(title) } }
}

/// Every title of one list, with filters when it is for browsing.
final class TitleGrid: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    /// The page whose navigation the results of a search open in.
    weak var host: UIViewController?
    private var loader: ListLoader
    private var listener: PageListener?
    private let layout = GridLayout()
    private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: layout)

    init(_ list: ExploreList) {
        loader = ListLoader(list)
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.dress()
        navigationItem.largeTitleDisplayMode = .never
        (layout.minimumInteritemSpacing, layout.minimumLineSpacing) = (16, 18)
        layout.sectionInset = UIEdgeInsets(top: 8, left: 20, bottom: 24, right: 20)
        (grid.dataSource, grid.delegate, grid.backgroundColor, grid.alwaysBounceVertical) = (self, self, .clear, true)
        grid.contentInsetAdjustmentBehavior = .always
        grid.keyboardDismissMode = .onDrag
        grid.register(PosterCell.self, forCellWithReuseIdentifier: "poster")
        grid.register(GridHeading.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: "heading")
        grid.onHold { [weak self] index, cell in
            if let self { self.cardMenu(Titles.shared.card(self.loader.titles[index.item]), from: cell) }
        }
        listener = PageListener([.positions, .titles], self) { [weak self] in self?.grid.reloadData() }
        view.fill(with: grid)
        show(loader.list)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        listener?.appears()
    }

    func show(_ list: ExploreList) {
        loader.changed = {}
        loader = ListLoader(list)
        guard isViewLoaded else { return }
        loader.changed = { [weak self] in self?.grid.reloadData() }
        title = list.title
        if case .browse = list { navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Filters", style: .plain, target: self, action: #selector(filters)) }
        if case .search("") = list { return grid.reloadData() }
        loader.more()
        grid.reloadData()
        grid.setContentOffset(CGPoint(x: 0, y: -grid.adjustedContentInset.top), animated: false)
    }

    // MARK: Filters

    private func change(_ edit: (inout ExploreList.Filter) -> Void) {
        guard case .browse(var filter) = loader.list else { return }
        edit(&filter)
        show(.browse(filter))
    }

    private func names(_ filter: ExploreList.Filter) -> [String] {
        [
            filter.genre.flatMap { Titles.shared.genres[filter.kind]?[$0] }, filter.decade.map { "\($0)s" }, filter.theme?.capitalized, filter.rating.map { "\($0) or higher" },
            filter.language.flatMap(TrackChoice.name),
        ].compactMap { $0 }
    }

    @objc private func filters(_ button: UIBarButtonItem) {
        guard case .browse(let filter) = loader.list else { return }
        func pick<Value: Equatable>(_ title: String, _ now: Value?, _ any: String, _ all: [(name: String, value: Value)], _ set: @escaping (inout ExploreList.Filter, Value?) -> Void) -> Choice {
            let chosen = all.first { $0.value == now }?.name
            return Choice(title: chosen.map { "\(title): \($0)" } ?? title, isChosen: chosen != nil) {
                self.choose(from: button, [Choice(title: any, isChosen: now == nil) { self.change { set(&$0, nil) } }] + all.map { one in
                    Choice(title: one.name, isChosen: one.value == now) { self.change { set(&$0, one.value) } }
                })
            }
        }
        var choices: [Choice] = []
        let provider = filter.provider.flatMap(Provider.named)
        if provider?.has(.movie) ?? true {
            let other: Guess.Kind = filter.kind == .movie ? .show : .movie
            choices.append(Choice(title: other == .movie ? "Show movies" : "Show TV shows") { self.show(.browse(filter.with(other))) })
        }
        choices += [
            pick("Genre", filter.genre, "All genres", (Titles.shared.genres[filter.kind] ?? [:]).sorted { $0.value < $1.value }.map { ($0.value, $0.key) }) { $0.genre = $1 },
            pick("Year", filter.decade, "Any year", ExploreList.decades().map { ("\($0)s", $0) }) { $0.decade = $1 },
            pick("Theme", filter.theme, "All themes", ExploreList.themes.map { ($0.capitalized, $0) }) { $0.theme = $1 },
            pick("Rating", filter.rating, "Any rating", ExploreList.ratings.map { ("\($0) or higher", $0) }) { $0.rating = $1 },
            pick("Language", filter.language, "All languages", ExploreList.languages.map { (TrackChoice.name(of: $0) ?? $0, $0) }) { $0.language = $1 },
        ]
        if !names(filter).isEmpty { choices.append(Choice(title: "Clear the filters", isDestructive: true) { self.show(.browse(filter.cleared)) }) }
        choose(from: button, choices)
    }

    // MARK: The grid

    private var note: String? {
        if let problem = loader.problem { return problem }
        if loader.titles.isEmpty {
            if case .search("") = loader.list { return "Type a name, then tap Search." }
            return loader.isLoading ? "Loading" : "Nothing found."
        }
        guard case .browse(let filter) = loader.list else { return nil }
        let about = filter.provider.flatMap(Provider.named)?.note(filter.kind)
        let all = ([about ?? (filter.kind == .movie ? "Movies" : "TV shows")] + names(filter)).joined(separator: "  ·  ")
        return all
    }

    func collectionView(_ view: UICollectionView, numberOfItemsInSection section: Int) -> Int { loader.titles.count }
    func collectionView(_ view: UICollectionView, cellForItemAt index: IndexPath) -> UICollectionViewCell {
        let cell = view.dequeueReusableCell(withReuseIdentifier: "poster", for: index) as! PosterCell
        cell.show(loader.titles[index.item])
        return cell
    }
    func collectionView(_ view: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt index: IndexPath) {
        if index.item >= loader.titles.count - 12, loader.problem == nil { loader.more() }
    }
    func collectionView(_ view: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt index: IndexPath) -> CGSize { PosterCell.size(in: view, self.layout) }
    func collectionView(_ view: UICollectionView, layout: UICollectionViewLayout, referenceSizeForHeaderInSection section: Int) -> CGSize { CGSize(width: 1, height: note == nil ? 0 : 40) }
    func collectionView(_ view: UICollectionView, viewForSupplementaryElementOfKind kind: String, at index: IndexPath) -> UICollectionReusableView {
        let heading = view.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "heading", for: index) as! GridHeading
        heading.show("", note)
        return heading
    }
    func collectionView(_ view: UICollectionView, didSelectItemAt index: IndexPath) {
        (host ?? self).navigationController?.pushViewController(TitlePage(loader.titles[index.item]), animated: true)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { _ in self.layout.invalidateLayout() })
    }
}
