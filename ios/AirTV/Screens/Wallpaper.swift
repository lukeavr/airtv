import SwiftUI
import UIKit

extension Color {
    // Views that read these are drawn again when the accent or the wallpaper changes.
    /// The accent behind text and symbols.
    @MainActor static var accentFill: Color { Appearance.shared.colours.fill }
    /// The accent for lines, ticks and small text.
    @MainActor static var accentLine: Color { Appearance.shared.colours.line }
    /// Text and symbols on `accentFill`.
    @MainActor static var onAccent: Color { Appearance.shared.colours.onFill }
    /// Small text that sits straight on the background of a place.
    @MainActor static var onBackground: Color { Appearance.shared.showsWallpaper ? .primary.opacity(ClearFrost.textOpacity) : .secondary }
}

/// Which page, if any, lies over the first page of a place. The wallpaper behind the screen has the
/// frosting of a page while one is there.
@MainActor
@Observable
final class OpenPage {
    private(set) var isOpen = false
    @ObservationIgnored private weak var owner: AnyObject?

    func arrived(_ page: AnyObject) {
        owner = page
        isOpen = true
    }

    /// Only the page that is there can take itself away: a page that is thrown away late changes nothing.
    func left(_ page: AnyObject) {
        guard owner === page || owner == nil else { return }
        owner = nil
        isOpen = false
    }

    func showsFirstPage() {
        owner = nil
        isOpen = false
    }
}

/// The wallpaper of a page opened from a list, shown only while the page slides in or out.
///
/// The first page of a place is clear, with the wallpaper of the screen behind it. A page that slides
/// over it can't be clear while it moves, or the first page would show through. So it carries a copy of the
/// wallpaper until it has arrived. Then the wallpaper of the screen takes the frosting of the page
///, which matches the copy exactly, and the copy is taken away.
private struct SlidingPageWallpaper: UIViewControllerRepresentable {
    let image: UIImage?
    let windowSize: CGSize
    let openPage: OpenPage?

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.picture.image = image
        controller.openPage = openPage
        controller.windowSize = windowSize
        controller.place()
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.restoreBackgrounds()
        controller.openPage?.left(controller)
    }

    final class Controller: UIViewController {
        let picture = UIImageView()
        var openPage: OpenPage?
        var windowSize: CGSize = .zero
        /// The backgrounds that iOS gave the navigation stack, to put back when the wallpaper is switched off.
        private var cleared: [(view: UIView, colour: UIColor)] = []
        /// Whether the page has arrived and isn't leaving.
        private var isInPlace = false

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
            view.clipsToBounds = true
            picture.contentMode = .scaleAspectFill
            picture.clipsToBounds = true
            view.addSubview(picture)
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            clearBackgrounds()
            place()
            if isFirstPage { showCopy(false) }
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            clearBackgrounds()
            place()
            showCopy(!isFirstPage)
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            clearBackgrounds()
            isInPlace = true
            guard navigationController != nil, !isFirstPage else {
                showCopy(false)
                if navigationController != nil { openPage?.showsFirstPage() }
                return
            }
            openPage?.arrived(self)
            // The copy goes once the wallpaper behind it has changed, so that nothing flashes.
            DispatchQueue.main.async { [weak self] in
                guard let self, isInPlace else { return }
                showCopy(false)
            }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            isInPlace = false
            showCopy(!isFirstPage)
            DispatchQueue.main.async { [weak self] in
                guard let self, !isInPlace else { return }
                openPage?.left(self)
            }
        }

        /// The first page of a stack never slides over another one, so it is always clear.
        private var isFirstPage: Bool {
            guard let first = navigationController?.viewControllers.first else { return false }
            var controller: UIViewController? = self
            while let current = controller {
                if current === first { return true }
                controller = current.parent
            }
            return false
        }

        private func showCopy(_ shown: Bool) {
            picture.isHidden = !shown
        }

        /// Lines the copy up with the still wallpaper, as seen once the page has arrived.
        func place() {
            // On iPad a page can start part of the way across the window. A screen that is off to the side is
            // a whole window width away, which is left out.
            let stack = navigationController?.view.convert(CGPoint.zero, to: nil) ?? .zero
            let width = max(windowSize.width, 1)
            let across = stack.x - (stack.x / width).rounded(.down) * width
            picture.frame = CGRect(origin: CGPoint(x: -across, y: -stack.y), size: windowSize)
        }

        /// UIKit gives a navigation stack and its pages an opaque background, which is white in Light mode.
        private func clearBackgrounds() {
            guard let stack = navigationController?.view else { return }
            var current: UIView? = view.superview
            while let ancestor = current {
                if let colour = ancestor.backgroundColor, colour.cgColor.alpha > 0 {
                    if !cleared.contains(where: { $0.view === ancestor }) { cleared.append((ancestor, colour)) }
                    ancestor.backgroundColor = .clear
                }
                if ancestor === stack { break }
                current = ancestor.superview
            }
        }

        func restoreBackgrounds() {
            for (view, colour) in cleared { view.backgroundColor = colour }
            cleared = []
        }
    }
}

extension EnvironmentValues {
    /// Whether the wallpaper of a place is behind this view. Sheets have none behind them, so they draw their own.
    @Entry var isOverWallpaper = false
    /// The open page of the place that this view belongs to.
    @Entry var openPage: OpenPage?
    /// Light or dark mode as it really is, where the text is white over a dark wallpaper.
    @Entry var cardScheme: ColorScheme?
    /// The mode of the text on the wallpaper, inside a list that has the mode of its cards.
    @Entry var wallpaperScheme: ColorScheme?
    /// How much the wallpaper behind this view is frosted.
    @Entry var frostDepth = FrostDepth.page
}

/// The wallpaper with the frosting of one depth, as large as the window.
struct WallpaperPicture: View {
    var depth: FrostDepth
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let appearance = Appearance.shared
        if let image = appearance.wallpaper(depth, dark: scheme == .dark) {
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: appearance.windowSize.width, height: appearance.windowSize.height)
                .clipped()
        }
    }
}

/// The same picture stretched over whatever room there is. It lies under the still wallpaper, so that a moment where the two sizes differ, as
/// while a window or sheet changes size, never shows the white or black of the system.
private struct StretchedWallpaper: View {
    var depth: FrostDepth
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let image = Appearance.shared.wallpaper(depth, dark: scheme == .dark) { Image(uiImage: image).resizable() } else { Color.clear }
    }
}

/// Reads the size of the window itself. Sizes that SwiftUI gives leave out the status bar and the Home indicator, and shrink for the keyboard.
struct WindowReader: UIViewRepresentable {
    func makeUIView(context: Context) -> Reader { Reader() }
    func updateUIView(_ view: Reader, context: Context) {}

    final class Reader: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            read()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            read()
        }

        private func read() {
            // Not in the middle of a layout, because every wallpaper is drawn again when this changes.
            DispatchQueue.main.async { [weak self] in
                guard let size = self?.window?.bounds.size, size != Appearance.shared.windowSize else { return }
                Appearance.shared.windowSize = size
            }
        }
    }
}

/// Behind the pages of one place: the wallpaper with the frosting of what the place shows.
struct PlaceBackground: View {
    var depth: FrostDepth
    var openPage: OpenPage

    var body: some View {
        if Appearance.shared.showsWallpaper {
            StillWallpaper(depth: openPage.isOpen ? .page : depth)
        }
    }
}

/// The wallpaper, held still from the top left of the window: while a sheet moves over the screen, and while the keyboard takes part of it.
struct StillWallpaper: View {
    var depth: FrostDepth
    var edges = Edge.Set.all

    var body: some View {
        StretchedWallpaper(depth: depth)
            .overlay(alignment: .topLeading) {
                WallpaperPicture(depth: depth).visualEffect { content, space in
                    let start = space.frame(in: .global).origin
                    return content.offset(x: -start.x, y: -start.y)
                }
            }
            .clipped()
            .ignoresSafeArea(edges: edges)
            .accessibilityHidden(true)
    }
}

private struct PageBackground: ViewModifier {
    var depth: FrostDepth
    var isGrouped: Bool
    @Environment(\.isOverWallpaper) private var isOverWallpaper
    @Environment(\.openPage) private var openPage
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let appearance = Appearance.shared
        let shows = appearance.showsWallpaper
        content
            .environment(\.frostDepth, depth)
            .scrollContentBackground(shows ? .hidden : .automatic)
            .background {
                if !shows {
                    if isGrouped { Color(.systemGroupedBackground).ignoresSafeArea() }
                } else if isOverWallpaper {
                    SlidingPageWallpaper(image: appearance.wallpaper(depth, dark: scheme == .dark), windowSize: appearance.windowSize, openPage: openPage)
                        .ignoresSafeArea()
                        .accessibilityHidden(true)
                } else {
                    StillWallpaper(depth: depth)
                }
            }
            .containerBackground(for: .navigation) {
                if shows, isOverWallpaper { Color.clear } else { Color(isGrouped ? .systemGroupedBackground : .systemBackground) }
            }
    }
}

/// White text over a dark wallpaper, in light mode too. Cards inside go back with `onCard()`.
private struct TextOnWallpaper: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .environment(\.cardScheme, scheme)
            .environment(\.colorScheme, Appearance.shared.usesWhiteText(scheme) ? .dark : .light)
    }
}

private struct OnCard: ViewModifier {
    @Environment(\.cardScheme) private var cardScheme
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View { content.environment(\.colorScheme, cardScheme ?? scheme) }
}

/// The top bar of a page over the wallpaper: frosted like the filters, up to the top of the screen, behind the title and the buttons.
struct FrostedTopBar: ViewModifier {
    /// How far the frosting goes on below the system's bar, so that it does not end close under the title.
    static let extra: CGFloat = 8

    var depth: FrostDepth
    var isShown = true
    /// Less than nothing ends the frosting above the end of the system's bar.
    var extra = Self.extra
    @Environment(\.cardScheme) private var cardScheme
    /// Whether the wallpaper lies under the frosting. Nil for what suits the device.
    var covers: Bool?
    @Environment(\.colorScheme) private var scheme

    /// On the iPhone, iOS puts a bar in dark or light mode by what scrolls under it, whatever the device is set to. So its effect is off there,
    /// and the wallpaper itself lies under the frosting.
    private var coversContent: Bool { isShown && Appearance.shared.showsWallpaper && (covers ?? (UIDevice.current.userInterfaceIdiom == .phone)) }

    func body(content: Content) -> some View {
        // Read here, outside the bar, where it is that of the device.
        let scheme = cardScheme ?? scheme
        content.scrollEdgeEffectHidden(coversContent, for: .top).safeAreaBar(edge: .top, spacing: 0) {
            Color.clear.frame(height: isShown ? max(0, extra) : 0).frame(maxWidth: .infinity)
                .background {
                    if isShown, Appearance.shared.showsWallpaper {
                        ZStack {
                            if coversContent { StillWallpaper(depth: depth, edges: [.top, .horizontal]).allowsHitTesting(false) }
                            FilterFrosting(shape: Rectangle(), depth: depth, isDark: scheme == .dark)
                        }
                        .padding(.bottom, max(0, -extra))
                        .ignoresSafeArea(edges: [.top, .horizontal])
                        .environment(\.colorScheme, scheme)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// The frosting of the filters and of the top bar: a card with a little of the accent over it.
private struct FilterFrosting<S: Shape>: View {
    var shape: S
    var depth: FrostDepth
    var isDark: Bool

    var body: some View {
        let frosting = Appearance.shared.filterFrosting(depth, dark: isDark)
        ZStack {
            shape.fill(frosting.card)
            shape.fill(frosting.tint)
        }
    }
}

/// A card or capsule that lists and filters sit on. Glass is only for controls that float over content.
private struct FrostedCard<S: Shape>: ViewModifier {
    var shape: S
    /// Adds a little of the accent, for filters.
    var isTinted = false
    @Environment(\.frostDepth) private var depth
    @Environment(\.cardScheme) private var cardScheme
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .background {
                if Appearance.shared.showsWallpaper {
                    if isTinted { FilterFrosting(shape: shape, depth: depth, isDark: (cardScheme ?? scheme) == .dark) } else { shape.fill(Appearance.shared.card(depth)) }
                } else {
                    shape.fill(Color(.tertiarySystemFill))
                }
            }
            .onCard()
    }
}

private struct CardRows: ViewModifier {
    @Environment(\.frostDepth) private var depth
    @Environment(\.cardScheme) private var cardScheme
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let isDark = (cardScheme ?? scheme) == .dark
        content.onCard().listRowBackground(Appearance.shared.showsWallpaper ? Appearance.shared.card(depth, isDark: isDark) : nil)
    }
}

/// A list of cards over the wallpaper. The system draws the cards, the lines between them and the arrows in the mode of the list, so the list has the
/// mode of its cards: that of the device, or dark when a dark page opened it. What stands on the wallpaper itself goes back with `onWallpaper()`.
private struct CardList: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View { content.onCard().environment(\.wallpaperScheme, scheme) }
}

private struct OnWallpaper: ViewModifier {
    @Environment(\.wallpaperScheme) private var wallpaperScheme
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View { content.environment(\.colorScheme, wallpaperScheme ?? scheme) }
}

/// A button on a frosted capsule, such as a filter.
struct CapsuleButton: ButtonStyle {
    /// A filter that is on has the accent itself behind it.
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.filterCapsule(isOn: isOn).opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// The text of a filter, in the colour of the page titles. Use this inside `filterCard`.
private struct FilterText: ViewModifier {
    var isOn: Bool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View { content.foregroundStyle(isOn ? Color.onAccent : Appearance.shared.barText(scheme)) }
}

/// The title of a page or sheet, in the colour of the titles of the places. iOS gives its own title another colour over a dark wallpaper in light mode.
private struct PageTitle: ViewModifier {
    var title: String
    @Environment(\.cardScheme) private var cardScheme
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .toolbar {
                if Appearance.shared.showsWallpaper {
                    ToolbarItem(placement: .principal) {
                        Text(title).font(.headline).lineLimit(1)
                            .foregroundStyle(Appearance.shared.barText(cardScheme ?? scheme))
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
    }
}

extension View {
    /// The background of one of the places in the bottom bar.
    func placeBackground(isGrouped: Bool = false) -> some View {
        modifier(PageBackground(depth: .place, isGrouped: isGrouped)).textOnWallpaper()
    }

    /// The background of a page that opens from a place, or of a sheet.
    /// The bar with its title and buttons gets the same frosting as that of the places.
    func pageBackground(isGrouped: Bool = true, hasBar: Bool = true) -> some View {
        modifier(FrostedTopBar(depth: .page, isShown: hasBar)).modifier(PageBackground(depth: .page, isGrouped: isGrouped))
    }

    /// The background of the lists of streams and files: that of the places, so that it is clearer than the title bar above it. A sheet this large
    /// can't show the page behind it, because iOS puts a solid white or black layer under it.
    /// `frostingEnd` is how far below the system's bar the frosting ends.
    func pickerBackground(frostingEnd: CGFloat) -> some View {
        textOnWallpaper()
            .modifier(FrostedTopBar(depth: .place, extra: frostingEnd))
            .modifier(PageBackground(depth: .place, isGrouped: true))
    }

    /// The background of the list of Settings.
    func listBackground() -> some View { modifier(PageBackground(depth: .list, isGrouped: true)) }

    func textOnWallpaper() -> some View { modifier(TextOnWallpaper()) }

    /// Back to the colours of light or dark mode, for a card inside `textOnWallpaper()`.
    func onCard() -> some View { modifier(OnCard()) }

    func frostedTopBar(_ depth: FrostDepth, covers: Bool? = nil) -> some View { modifier(FrostedTopBar(depth: depth, covers: covers)) }

    func frostedCard(_ shape: some Shape) -> some View { modifier(FrostedCard(shape: shape)) }

    /// The card of a filter: the same, with a little of the accent over it.
    func filterCard(_ shape: some Shape) -> some View { modifier(FrostedCard(shape: shape, isTinted: true)) }

    func filterText(isOn: Bool) -> some View { modifier(FilterText(isOn: isOn)) }

    /// The look of a filter.
    func filterCapsule(isOn: Bool) -> some View {
        font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .frame(minHeight: 38)
            .filterText(isOn: isOn)
            .background { if isOn { Capsule().fill(Color.accentFill) } }
            .filterCard(.capsule)
            .contentShape(.capsule)
    }

    /// The title of a page that opens from a place, or of a sheet.
    func pageTitle(_ title: String) -> some View { modifier(PageTitle(title: title)) }

    /// Rows of a list or form, as frosted cards over the wallpaper.
    func cardRows() -> some View { modifier(CardRows()) }

    /// A list whose rows are cards, on a page with `textOnWallpaper()`.
    func cardList() -> some View { modifier(CardList()) }

    /// For what stands on the wallpaper itself inside a `cardList()`: the colours of the text around the list.
    func onWallpaper() -> some View { modifier(OnWallpaper()) }

    /// What every sheet starts with: its own wallpaper, and light or dark like the page that opened it.
    func sheetLook(isDark: Bool = false) -> some View { modifier(SheetLook(isDark: isDark)).darkened(isDark) }
}

private struct SheetLook: ViewModifier {
    var isDark: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.cardScheme) private var cardScheme

    func body(content: Content) -> some View {
        content
            .environment(\.colorScheme, isDark ? .dark : cardScheme ?? scheme)
            .environment(\.cardScheme, nil)
            .environment(\.wallpaperScheme, nil)
            .environment(\.isOverWallpaper, false)
            .environment(\.openPage, nil)
            .tint(.accentLine)
    }
}

/// A form of Settings, with frosted cards over the wallpaper.
struct CardForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Form { Group { content }.cardRows() }.pageBackground()
    }
}

// MARK: A title's own picture

/// The title's picture, frosted and darkened, behind the page of a movie or show and behind the remote. Black without a picture, or when it is
/// switched off.
struct TitleArt: View {
    var path: String?
    @State private var art: UIImage?

    var body: some View {
        let appearance = Appearance.shared
        let url = appearance.showsTitleArt && !appearance.reduceTransparency ? path.flatMap { MovieDatabase.picture($0, .wide) } : nil
        Color.black
            .overlay {
                if url != nil, let art { Image(uiImage: art).resizable().scaledToFill().transition(.opacity) }
            }
            .clipped()
            .ignoresSafeArea()
            .accessibilityHidden(true)
            .task(id: url) {
                guard let url else { return }
                let made = await Pictures.frosted(url)
                if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.3)) { art = made } }
            }
    }
}
