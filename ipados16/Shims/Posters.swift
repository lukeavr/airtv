import Perception
import SwiftUI
import UIKit

// The posters of the Library and Explore. SwiftUI builds every card from nothing when it scrolls into view, which takes the first iPad Pro longer
// than one picture on the screen lasts. Here UIKit draws them, and a card that leaves the screen is used again for the next one.
// `prepare.py` puts `LibraryPosters` and `ExplorePosters` in the place of the main app's grids and rows.

// MARK: What stands where

struct LibraryPosters: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    @Environment(\.colorScheme) private var scheme
    @Environment(\.cardScheme) private var cardScheme
    @State private var choice: StremioChoice?
    var cards: [TitleCard]
    var width: Double

    var body: some View {
        WithPerceptionTracking {
            let positions = app.positions
            let _ = TitleStore.shared.loadedLists
            PosterWall(
                shape: .grid(minimum: width, maximum: width * 1.5), count: cards.count, end: cards.last?.id, nameLines: 2,
                colours: PosterColours(scheme, card: cardScheme ?? scheme),
                look: { look(cards[$0], positions) },
                open: { navigation.path.append(cards[$0].route) },
                menu: { PosterMenu(app: app, navigation: navigation, card: cards[$0], showsMatch: true, choose: { choice = $0 }).made }
            )
            .stremioChoice($choice)
        }
    }

    private func look(_ card: TitleCard, _ positions: Positions) -> PosterLook {
        let isDone = TitleStore.shared.isDone(card)
        var share: Double?
        if card.kind == .movie, let record = card.record(positions), !record.watched, record.position >= 1 { share = record.share }
        return PosterLook(
            name: card.name, detail: PosterCard(card: card).detail, symbol: card.isCollection ? "folder" : card.kind == .show ? "tv" : "film",
            picture: card.summary?.poster.flatMap { MovieDatabase.picture($0, .poster) }, mark: isDone ? .watched : .none, share: share
        )
    }
}

struct ExplorePosters: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    @Environment(\.colorScheme) private var scheme
    @Environment(\.cardScheme) private var cardScheme
    @State private var choice: StremioChoice?
    var titles: [TitleSummary]
    var shape: PosterWall.Shape
    /// The last title is almost in view.
    var reachedEnd: () -> Void = {}

    var body: some View {
        WithPerceptionTracking {
            let positions = app.positions
            let _ = TitleStore.shared.loadedLists
            let catalogue = TitleStore.shared.catalogue
            PosterWall(
                shape: shape, count: titles.count, end: titles.last?.id, nameLines: 3, colours: PosterColours(scheme, card: cardScheme ?? scheme),
                look: { look(titles[$0], catalogue, positions) },
                open: { navigation.path.append(.title(titles[$0].id.description)) },
                menu: { index in
                    PosterMenu(app: app, navigation: navigation, card: card(titles[index], catalogue), showsMatch: false, choose: { choice = $0 }).made
                },
                reachedEnd: reachedEnd
            )
            .stremioChoice($choice)
        }
    }

    /// The same as in `ExploreCard`.
    private func card(_ title: TitleSummary, _ catalogue: Catalogue) -> TitleCard {
        CardIndex.card(title.id.description, in: catalogue)
            ?? CardIndex.card(of: title.id, in: catalogue)
            ?? TitleStore.shared.card(title.id.description)
            ?? TitleCard(id: title.id.description, kind: title.id.kind, name: title.name, year: title.year, summary: title)
    }

    private func look(_ title: TitleSummary, _ catalogue: Catalogue, _ positions: Positions) -> PosterLook {
        let card = card(title, catalogue)
        let isInTorBox = !card.entries.isEmpty || catalogue.known.contains(title.id)
        let isWatched = TitleStore.shared.isDone(card)
        let seasons = title.id.kind == .show ? card.seasons.count : 0
        let detail = [title.year.map { String($0) }, seasons > 0 ? (seasons == 1 ? "1 season" : "\(seasons) seasons") : nil, isInTorBox ? "In TorBox" : nil]
            .compactMap { $0 }.joined(separator: ", ")
        return PosterLook(
            name: title.name, detail: detail, symbol: title.id.kind == .show ? "tv" : "film",
            picture: title.poster.flatMap { MovieDatabase.picture($0, .poster) }, mark: isWatched ? .watched : isInTorBox ? .play : .none, share: nil
        )
    }
}

/// The same choices as `CardMenu`, made only when a finger rests on a poster.
@MainActor
private struct PosterMenu {
    var app: AppModel
    var navigation: Navigation
    var card: TitleCard
    var showsMatch: Bool
    var choose: (StremioChoice) -> Void

    var made: UIMenu? {
        let place = card.menuPlace(app.positions)
        var choices: [UIAction] = []
        if !card.entries.isEmpty, !card.isCollection, let video = card.version(season: place?.season, episode: place?.episode, app.positions) {
            choices.append(action("Play" + (place.map { " S\($0.season) E\($0.episode)" } ?? ""), "play") {
                navigation.play(card, video, season: place?.season, episode: place?.episode)
            })
        }
        if let title = card.summary {
            let isIn = LocalStore.shared.contains(title.id)
            choices.append(action(isIn ? "Remove from Library" : "Add to Library", isIn ? "bookmark.slash" : "bookmark") {
                LocalStore.shared.set(title, isIn: !isIn)
            })
        }
        if !card.entries.isEmpty {
            choices.append(action("TorBox", "shippingbox") { navigation.files = FilesChoice(card: card.id, place: place) })
        }
        if let streams = StremioChoice.of(card, place: place), StremioStore.shared.isReady {
            choices.append(action("Stremio Addons", "sparkles") { choose(streams) })
        }
        if card.canMark {
            let marking = TitleStore.shared.marking(card, .all)
            if marking.offersWatched { choices.append(action(card.markName(.all, "watched"), "checkmark.circle") { mark(true) }) }
            if marking.offersUnwatched { choices.append(action(card.markName(.all, "unwatched"), "circle") { mark(false) }) }
            if showsMatch, !card.entries.isEmpty, !TitleStore.shared.key.isEmpty {
                choices.append(action(card.summary == nil ? "Find this title" : "Change this title", "magnifyingglass") { navigation.matching = card })
            }
        }
        return choices.isEmpty ? nil : UIMenu(children: choices)
    }

    private func mark(_ watched: Bool) {
        Task { if let notice = await TitleStore.shared.mark(card, .all, watched: watched) { app.notice = notice } }
    }

    private func action(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> UIAction {
        UIAction(title: title, image: UIImage(systemName: symbol)) { _ in run() }
    }
}

// MARK: The wall

struct PosterLook: Equatable {
    enum Mark { case none, play, watched }

    var name: String
    var detail: String
    /// Stands in for a poster, with the name.
    var symbol: String
    var picture: URL?
    var mark: Mark
    /// How much of a movie has been watched.
    var share: Double?
}

/// Every colour as it is in the mode of the page.
struct PosterColours: Equatable {
    var text, detail, symbol, tile, onAccent, accent, line, border: UIColor

    @MainActor
    init(_ scheme: ColorScheme, card: ColorScheme) {
        let mode = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
        let cardMode = UITraitCollection(userInterfaceStyle: card == .dark ? .dark : .light)
        text = .label.resolvedColor(with: mode)
        symbol = .secondaryLabel.resolvedColor(with: mode)
        detail = Appearance.shared.showsWallpaper ? text.withAlphaComponent(ClearFrost.textOpacity) : symbol
        tile = .quaternaryLabel.resolvedColor(with: mode)
        onAccent = UIColor(Color.onAccent).resolvedColor(with: mode)
        accent = UIColor(Color.accentFill).resolvedColor(with: mode)
        line = UIColor(Color.accentLine).resolvedColor(with: mode)
        border = UIColor.systemBackground.resolvedColor(with: cardMode).withAlphaComponent(0.6)
    }
}

struct PosterWall: UIViewRepresentable {
    enum Shape: Equatable { case grid(minimum: CGFloat, maximum: CGFloat), row(width: CGFloat) }

    var shape: Shape
    var count: Int
    /// Which one is the last, so that more is asked for once for each.
    var end: AnyHashable?
    var nameLines: Int
    var colours: PosterColours
    var look: (Int) -> PosterLook
    var open: (Int) -> Void
    var menu: (Int) -> UIMenu?
    var reachedEnd: () -> Void = {}

    func makeUIView(context: Context) -> PosterWallView { PosterWallView(self) }
    func updateUIView(_ view: PosterWallView, context: Context) { view.show(self) }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PosterWallView, context: Context) -> CGSize? {
        let width = proposal.width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 700
        return PosterLayout(self, width: width).size(count)
    }
}

struct PosterLayout: Equatable {
    private(set) var columns: Int
    private(set) var tile: CGSize
    private(set) var picture: CGSize
    private var across: CGFloat
    private var start: CGFloat
    private var width: CGFloat?
    private static let down: CGFloat = 24
    static let gap: CGFloat = 8
    static let nameGap: CGFloat = 2

    static var nameFont: UIFont { .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .medium) }
    static var detailFont: UIFont { .preferredFont(forTextStyle: .footnote) }

    @MainActor
    init(_ wall: PosterWall, width: CGFloat) {
        let tileWidth: CGFloat
        switch wall.shape {
        case .grid(let minimum, let maximum):
            across = 20
            columns = max(1, Int((width + across) / (minimum + across)))
            tileWidth = min(max(1, (width - across * CGFloat(columns - 1)) / CGFloat(columns)), maximum)
            start = max(0, (width - tileWidth * CGFloat(columns) - across * CGFloat(columns - 1)) / 2)
            self.width = width
        case .row(let one):
            across = 18
            columns = max(1, wall.count)
            tileWidth = one
            start = 0
        }
        picture = CGSize(width: tileWidth, height: (tileWidth * 1.5).rounded())
        let text = Self.nameFont.lineHeight * CGFloat(wall.nameLines) + Self.nameGap + Self.detailFont.lineHeight
        tile = CGSize(width: tileWidth, height: (picture.height + Self.gap + text).rounded(.up))
    }

    func size(_ count: Int) -> CGSize {
        guard count > 0 else { return CGSize(width: width ?? 0, height: 0) }
        let rows = CGFloat((count + columns - 1) / columns)
        return CGSize(width: width ?? CGFloat(count) * (tile.width + across) - across, height: rows * (tile.height + Self.down) - Self.down)
    }

    func frame(_ index: Int) -> CGRect {
        CGRect(
            x: start + CGFloat(index % columns) * (tile.width + across), y: CGFloat(index / columns) * (tile.height + Self.down),
            width: tile.width, height: tile.height
        )
    }

    /// The posters in a part of the wall.
    func indexes(in part: CGRect, count: Int) -> [Int] {
        guard count > 0, !part.isNull, !part.isEmpty else { return [] }
        func places(_ from: CGFloat, _ to: CGFloat, _ step: CGFloat, last: Int) -> ClosedRange<Int>? {
            let (first, end) = (max(0, Int(from / step)), min(last, Int(to / step)))
            return first <= end ? first ... end : nil
        }
        guard let rows = places(part.minY, part.maxY, tile.height + Self.down, last: (count - 1) / columns),
              let cells = places(part.minX - start, part.maxX - start, tile.width + across, last: columns - 1) else { return [] }
        return rows.flatMap { row in cells.map { row * columns + $0 } }.filter { $0 < count && frame($0).intersects(part) }
    }
}

final class PosterWallView: UIView, UIContextMenuInteractionDelegate {
    private var wall: PosterWall
    private var layout: PosterLayout?
    /// Whether the layout has to be worked out again. A scroll does not need that.
    private var isStale = true
    /// Something changed while this was not on the screen.
    private var hasWaited = false
    private var tiles: [Int: PosterTile] = [:]
    private var spare: [PosterTile] = []
    /// Everything around this that scrolls: the page, and for a row the row itself.
    private var scrolls: [UIScrollView] = []
    private var watches: [NSKeyValueObservation] = []
    private var timer: Timer?
    private var askedAt: AnyHashable?
    private var shade: UIImage?

    /// How many posters that are not in view yet are made for one picture on the screen.
    private static let ahead = 2

    init(_ wall: PosterWall) {
        self.wall = wall
        super.init(frame: .zero)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        addInteraction(UIContextMenuInteraction(delegate: self))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ new: PosterWall) {
        if new.colours != wall.colours { shade = nil }
        if new.count != wall.count || new.shape != wall.shape { invalidateIntrinsicContentSize() }
        wall = new
        isStale = true
        // Behind the player, the library changes every time the position is saved. That work waits until the page can be seen again.
        hasWaited = window == nil
        if !hasWaited { fillAll() }
        arrange()
    }

    private func fillAll() { for (index, tile) in tiles where index < wall.count { fill(tile, index) } }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        watches = []
        scrolls = []
        guard window != nil else { return }
        if hasWaited { fillAll() }
        hasWaited = false
        var above = superview
        while let view = above {
            if let scroll = view as? UIScrollView {
                scrolls.append(scroll)
                watches.append(scroll.observe(\.contentOffset) { [weak self] _, _ in MainActor.assumeIsolated { self?.arrange() } })
                // Something above this one may have grown, which moves this one without a scroll.
                watches.append(scroll.observe(\.contentSize) { [weak self] _, _ in MainActor.assumeIsolated { self?.arrangeSoon() } })
            }
            above = view.superview
        }
        arrangeSoon()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        isStale = true
        arrange()
    }

    private func arrangeSoon() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1 / 60, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.timer = nil
                self?.arrange()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Puts a poster in every place that is in view or almost, and takes back the others.
    private func arrange() {
        guard window != nil, bounds.width > 0 else { return }
        let new = isStale ? PosterLayout(wall, width: bounds.width) : layout ?? PosterLayout(wall, width: bounds.width)
        isStale = false
        let isNew = new != layout
        if isNew {
            if new.picture != layout?.picture { shade = nil }
            layout = new
        }
        var (seen, near) = (bounds, bounds)
        for scroll in scrolls {
            let part = convert(scroll.bounds, from: scroll)
            seen = seen.intersection(part)
            near = near.intersection(part.insetBy(dx: -new.tile.width * 2, dy: -new.tile.height))
        }
        let wanted = new.indexes(in: near, count: wall.count)
        let kept = Set(wanted)

        UIView.performWithoutAnimation {
            for (index, tile) in tiles where !kept.contains(index) {
                tiles[index] = nil
                tile.leave()
                spare.append(tile)
            }
            if isNew {
                for (index, tile) in tiles {
                    tile.frame = new.frame(index)
                    fill(tile, index)
                }
            }
            var ahead = Self.ahead
            for index in wanted where tiles[index] == nil {
                let frame = new.frame(index)
                if !frame.intersects(seen) {
                    guard ahead > 0 else {
                        arrangeSoon()
                        continue
                    }
                    ahead -= 1
                }
                let tile = spare.popLast() ?? PosterTile()
                if tile.superview == nil { addSubview(tile) }
                tile.isHidden = false
                tile.frame = frame
                tiles[index] = tile
                fill(tile, index)
            }
        }

        if let last = wanted.last, last == wall.count - 1, askedAt != wall.end {
            askedAt = wall.end
            // Not in the middle of a layout.
            DispatchQueue.main.async { [weak self] in self?.wall.reachedEnd() }
        }
    }

    private func fill(_ tile: PosterTile, _ index: Int) {
        guard let layout else { return }
        let look = wall.look(index)
        if look.mark == .watched, shade == nil { shade = PosterTile.shade(layout.picture, wall.colours) }
        tile.show(look, picture: layout.picture, nameLines: wall.nameLines, colours: wall.colours, shade: shade)
    }

    // MARK: Touches

    private func index(at point: CGPoint) -> Int? { tiles.first { $0.key < wall.count && $0.value.frame.contains(point) }?.key }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        if let index = index(at: tap.location(in: self)) { wall.open(index) }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let index = index(at: location), let menu = wall.menu(index) else { return nil }
        return UIContextMenuConfiguration(identifier: NSNumber(value: index), previewProvider: nil) { _ in menu }
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier identifier: NSCopying
    ) -> UITargetedPreview? { preview(identifier) }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, dismissalPreviewForItemWithIdentifier identifier: NSCopying
    ) -> UITargetedPreview? { preview(identifier) }

    /// Only the poster is lifted, because its text has no background of its own.
    private func preview(_ identifier: NSCopying) -> UITargetedPreview? {
        guard let index = (identifier as? NSNumber)?.intValue, let tile = tiles[index], tile.window != nil, let layout else { return nil }
        let look = UIPreviewParameters()
        look.backgroundColor = .clear
        look.visiblePath = UIBezierPath(roundedRect: CGRect(origin: .zero, size: layout.picture), cornerRadius: PosterTile.corner)
        return UITargetedPreview(view: tile, parameters: look)
    }
}

// MARK: One poster

/// Nothing in here is clipped, masked or blurred while it moves. The corners are part of the picture itself.
final class PosterTile: UIView {
    static let corner: CGFloat = 12

    private let empty = UIView()
    private let symbol = UIImageView()
    private let emptyName = UILabel()
    private let poster = UIImageView()
    private let shadeView = UIImageView()
    private let play = UIImageView()
    private let line = UIView()
    private let lineShare = UIView()
    private let name = UILabel()
    private let detail = UILabel()

    private var shown: PosterLook?
    private var shownSize = CGSize.zero
    private var shownColours: PosterColours?
    private var shownShade: UIImage?
    private var loading: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        empty.layer.cornerRadius = Self.corner
        empty.layer.cornerCurve = .continuous
        empty.isUserInteractionEnabled = false
        symbol.contentMode = .center
        symbol.preferredSymbolConfiguration = .init(textStyle: .title1)
        emptyName.textAlignment = .center
        emptyName.numberOfLines = 5
        play.contentMode = .center
        for one in [line, lineShare] {
            one.isUserInteractionEnabled = false
            one.layer.cornerRadius = 2
        }
        line.addSubview(lineShare)
        empty.addSubview(symbol)
        empty.addSubview(emptyName)
        for one in [empty, poster, shadeView, play, line, name, detail] { addSubview(one) }
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func leave() {
        isHidden = true
        alpha = 1
        loading?.cancel()
        loading = nil
        // A picture that had not come yet is asked for again.
        if poster.image == nil { shown = nil }
    }

    func show(_ look: PosterLook, picture: CGSize, nameLines: Int, colours: PosterColours, shade: UIImage?) {
        guard look != shown || picture != shownSize || colours != shownColours || shade !== shownShade else { return }
        let isOther = look.picture != shown?.picture || picture != shownSize || shown == nil
        (shown, shownSize, shownColours, shownShade) = (look, picture, colours, shade)

        let whole = CGRect(origin: .zero, size: picture)
        poster.frame = whole
        shadeView.frame = whole
        shadeView.isHidden = look.mark != .watched
        shadeView.image = look.mark == .watched ? shade : nil

        play.isHidden = look.mark != .play
        if look.mark == .play {
            play.image = UIImage(systemName: "play.circle.fill", withConfiguration: UIImage.SymbolConfiguration(textStyle: .title2)
                .applying(UIImage.SymbolConfiguration(paletteColors: [colours.onAccent, colours.accent])))
            let size = play.image?.size ?? .zero
            play.frame = CGRect(x: picture.width - size.width - 8, y: 8, width: size.width, height: size.height)
        }

        line.isHidden = look.share == nil
        if let share = look.share {
            line.backgroundColor = colours.tile
            lineShare.backgroundColor = colours.line
            line.frame = CGRect(x: 10, y: picture.height - 14, width: picture.width - 20, height: 4)
            lineShare.frame = CGRect(x: 0, y: 0, width: line.bounds.width * min(max(share, 0), 1), height: 4)
        }

        name.font = PosterLayout.nameFont
        name.numberOfLines = nameLines
        name.textColor = colours.text
        name.text = look.name
        let top = picture.height + PosterLayout.gap
        let room = CGSize(width: picture.width, height: .greatestFiniteMagnitude)
        let nameHeight = min(name.sizeThatFits(room).height, name.font.lineHeight * CGFloat(nameLines)).rounded(.up)
        name.frame = CGRect(x: 0, y: top, width: picture.width, height: nameHeight)
        detail.font = PosterLayout.detailFont
        detail.textColor = colours.detail
        detail.text = look.detail
        detail.frame = CGRect(x: 0, y: top + nameHeight + PosterLayout.nameGap, width: picture.width, height: detail.font.lineHeight.rounded(.up))

        accessibilityLabel = [look.name, look.detail, look.mark == .watched ? "Watched" : ""].filter { !$0.isEmpty }.joined(separator: ", ")

        if isOther { load(look.picture, picture) }
        if poster.image == nil { showEmpty() }
    }

    private func load(_ url: URL?, _ size: CGSize) {
        loading?.cancel()
        loading = nil
        poster.image = url.flatMap { PosterPictures.ready($0, size) }
        empty.isHidden = poster.image != nil
        guard let url, poster.image == nil else { return }
        loading = Task(priority: .utility) { [weak self] in
            guard let made = await PosterPictures.load(url, size), !Task.isCancelled, let self else { return }
            poster.image = made
            empty.isHidden = true
        }
    }

    /// The name on a plain tile.
    private func showEmpty() {
        guard let look = shown, let colours = shownColours else { return }
        empty.frame = CGRect(origin: .zero, size: shownSize)
        empty.backgroundColor = colours.tile
        symbol.image = UIImage(systemName: look.symbol)
        symbol.tintColor = colours.symbol
        emptyName.font = .preferredFont(forTextStyle: .headline)
        emptyName.textColor = colours.text
        emptyName.text = look.name
        let width = shownSize.width - 24
        let (symbolHeight, textHeight) = (symbol.intrinsicContentSize.height, emptyName.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        let top = max(12, (shownSize.height - symbolHeight - 14 - textHeight) / 2)
        symbol.frame = CGRect(x: 12, y: top, width: width, height: symbolHeight)
        emptyName.frame = CGRect(x: 12, y: top + symbolHeight + 14, width: width, height: min(textHeight, shownSize.height - top - symbolHeight - 26))
    }

    /// What lies over a watched poster: a dark layer and a tick, as one picture that every watched poster shares.
    static func shade(_ size: CGSize, _ colours: PosterColours) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { drawing in
            let context = drawing.cgContext
            context.addPath(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: corner, style: .continuous).cgPath)
            context.setFillColor(UIColor.black.withAlphaComponent(0.6).cgColor)
            context.fillPath()
            let tick = CGMutablePath()
            let space = CGRect(x: size.width - 38, y: 14, width: 24, height: 18)
            tick.move(to: CGPoint(x: space.minX, y: space.minY + space.height * 0.55))
            tick.addLine(to: CGPoint(x: space.minX + space.width * 0.36, y: space.maxY))
            tick.addLine(to: CGPoint(x: space.maxX, y: space.minY))
            context.setLineCap(.round)
            context.setLineJoin(.round)
            func stroke(_ colour: UIColor, _ width: CGFloat, _ mode: CGBlendMode) {
                context.setBlendMode(mode)
                context.setStrokeColor(colour.cgColor)
                context.setLineWidth(width)
                context.addPath(tick)
                context.strokePath()
            }
            // The picture is not darkened under the tick's border.
            stroke(.black, 9, .clear)
            stroke(colours.border, 9, .normal)
            stroke(colours.accent, 4.5, .normal)
        }
    }

    // A poster under a finger is a little lighter, as a plain button is.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        alpha = 0.7
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        alpha = 1
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        alpha = 1
    }
}

// MARK: Pictures

/// Posters in the size they are shown in, with their corners cut off already.
@MainActor
enum PosterPictures {
    private static let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 150_000_000
        return cache
    }()

    private static let maker = PosterMaker()

    private static func key(_ url: URL, _ size: CGSize) -> NSString { "\(Int(size.width * 2)) \(url.absoluteString)" as NSString }

    static func ready(_ url: URL, _ size: CGSize) -> UIImage? { memory.object(forKey: key(url, size)) }

    static func load(_ url: URL, _ size: CGSize) async -> UIImage? {
        guard let data = await Pictures.data(url), !Task.isCancelled, let made = await maker.make(data, size) else { return nil }
        memory.setObject(made, forKey: key(url, size), cost: Int(size.width * size.height * 16))
        return made
    }

    static func clear() { memory.removeAllObjects() }
}

/// Makes one picture at a time, away from the main thread, and none that has scrolled away again.
private actor PosterMaker {
    func make(_ data: Data, _ size: CGSize) -> UIImage? {
        guard !Task.isCancelled, let picture = UIImage(data: data), picture.size.width > 0, picture.size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = false
        format.preferredRange = .standard
        let scale = max(size.width / picture.size.width, size.height / picture.size.height)
        let drawn = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
        return UIGraphicsImageRenderer(size: size, format: format).image { drawing in
            drawing.cgContext.addPath(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 12, style: .continuous).cgPath)
            drawing.cgContext.clip()
            picture.draw(in: CGRect(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2, width: drawn.width, height: drawn.height))
        }
    }
}
