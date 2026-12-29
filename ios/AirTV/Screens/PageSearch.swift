import SwiftUI

extension View {
    /// The first page of a place: its large title is on the same line as the buttons at the top right.
    /// Over the wallpaper the bar has a frosted background of its own.
    /// - Parameters:
    ///   - isList: Whether the page is a list, whose cards the system places, instead of a page with our own margin.
    ///   - isSite: Whether the page is a website. It ends at the bar, so nothing scrolls under that, and a wallpaper there can take its taps.
    func placeTitle(_ title: String, depth: FrostDepth = .place, isList: Bool = false, isSite: Bool = false) -> some View {
        modifier(PlaceTitle(title: title, depth: depth, isList: isList, isSite: isSite))
    }

    /// Search at the top right: a button that opens a field on the iPhone, and the system search field on the iPad.
    func pageSearch(_ text: Binding<String>, prompt: String) -> some View { modifier(PageSearch(text: text, prompt: prompt)) }

    /// Lets a page opened from a place search that whole place on the iPhone. The results cover the page until the search is closed.
    func searchesPlace() -> some View { modifier(PlaceSearch()) }
}

private struct PlaceTitle: ViewModifier {
    var title: String
    var depth: FrostDepth
    var isList: Bool
    var isSite: Bool
    @Environment(\.horizontalSizeClass) private var width
    /// Read outside the bar, where iOS does not change it.
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .frostedTopBar(depth, covers: isSite ? false : nil)
            .background { if UIDevice.current.userInterfaceIdiom == .pad { LowerBarContent(colour: Appearance.shared.colours.uiLine).accessibilityHidden(true) } }
            .navigationTitle(title)
            .toolbarTitleDisplayMode(.inline)
            // Apple's large title shrinks to the middle when the page scrolls. This one stands among the buttons, so it stays as it is.
            .toolbar(removing: .title)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { TitleText(title: title, colour: Appearance.shared.barText(scheme), contentEdge: contentEdge) }
                    .sharedBackgroundVisibility(.hidden)
            }
    }

    /// Where the content below starts, on a wide iPad only. In a narrow window, as on the iPhone, the bar's own margin already matches it.
    private var contentEdge: CGFloat? {
        guard UIDevice.current.userInterfaceIdiom == .pad, width == .regular else { return nil }
        return isList ? 20 : 28
    }
}

/// Draws the title and the buttons of the iPad's top bar a little lower, half way between the status bar and the end of the frosting. The
/// iPhone's status bar is taller, which already puts them there. Pages opened from a place share its bar.
///
/// Only the drawing moves, and touches with it. The bar keeps its place and size, so nothing is laid out again. Moving the bar itself, with space
/// above it, is suspected of having frozen the app when the keyboard opened.
///
/// It also gives the system's search the accent, like the buttons beside it. SwiftUI has no way to colour its magnifying glass.
private struct LowerBarContent: UIViewControllerRepresentable {
    static let distance: CGFloat = 4
    var colour: UIColor

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.colour = colour
        controller.colourSearch()
    }

    final class Controller: UIViewController {
        var colour = UIColor.tintColor
        private var colouring: Task<Void, Never>?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            lower()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            lower()
            colourSearch()
        }

        /// Again a moment later, because the bar can make its search only after the page is there.
        func colourSearch() {
            colouring?.cancel()
            colouring = Task { [weak self] in
                for wait in [0, 300, 1_000] {
                    try? await Task.sleep(for: .milliseconds(wait))
                    guard !Task.isCancelled, let self, let stack = navigationController else { return }
                    stack.navigationBar.tintColor = colour
                    if let icon = stack.topViewController?.navigationItem.searchController?.searchBar.searchTextField.leftView { icon.tintColor = colour }
                    colourGlass(in: stack.navigationBar)
                }
            }
        }

        private func colourGlass(in view: UIView) {
            if let picture = view as? UIImageView, let image = picture.image, image.isSymbolImage, image.description.contains("magnifyingglass") {
                picture.tintColor = colour
            }
            view.subviews.forEach(colourGlass)
        }

        private func lower() {
            navigationController?.navigationBar.layer.sublayerTransform = CATransform3DMakeTranslation(0, LowerBarContent.distance, 0)
        }
    }
}

/// The title of a place. On the iPad it moves right, until its first letter is in line with the content below.
private struct TitleText: View {
    var title: String
    var colour: Color
    var contentEdge: CGFloat?
    /// Where the bar puts the title by itself on a wide iPad. It is not measured, because a title that moves by what it measures can go on forever.
    private static let barEdge: CGFloat = 20

    /// The empty space that the font has in front of the first letter.
    private static let bearing: CGFloat = 2

    var body: some View {
        Text(title)
            // A fixed size, because the longest title just fits beside the button on a narrow iPhone.
            .font(.system(size: 30, weight: .bold))
            .lineLimit(1)
            // The bar offers a toolbar item little room, and a text that accepts that is cut off after two letters.
            .fixedSize()
            .accessibilityShowsLargeContentViewer()
            .foregroundStyle(colour)
            .accessibilityAddTraits(.isHeader)
            .padding(.leading, contentEdge.map { max(0, $0 - Self.bearing - Self.barEdge) } ?? 0)
    }
}

/// The iPhone keeps its own layout when a large one is turned on its side.
@MainActor
private func isPhone(_ width: UserInterfaceSizeClass?) -> Bool { width == .compact || UIDevice.current.userInterfaceIdiom == .phone }

private struct PageSearch: ViewModifier {
    @Binding var text: String
    var prompt: String
    @Environment(\.horizontalSizeClass) private var width
    @State private var isOpen = false
    /// Set by the button only, so that coming back to a search does not open the keyboard.
    @State private var wantsKeyboard = false

    func body(content: Content) -> some View {
        if isPhone(width) {
            // Not the system's minimised search: in the top bar of iOS 27 it can stop opening or closing.
            content
                .safeAreaInset(edge: .top, spacing: 0) {
                    if isOpen { SearchBar(text: $text, wantsKeyboard: $wantsKeyboard, prompt: prompt) }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(isOpen ? "Close search" : "Search", systemImage: isOpen ? "xmark" : "magnifyingglass") {
                            text = ""
                            wantsKeyboard = !isOpen
                            isOpen.toggle()
                        }
                    }
                }
        } else {
            content.searchable(text: $text, prompt: prompt).autocorrectionDisabled()
        }
    }
}

private struct PlaceSearch: ViewModifier {
    @Environment(Navigation.self) private var navigation
    @Environment(\.horizontalSizeClass) private var width
    @State private var text = ""

    func body(content: Content) -> some View {
        if isPhone(width) {
            let isExplore = navigation.section == .explore
            let isSearching = !text.trimmingCharacters(in: .whitespaces).isEmpty
            content
                .accessibilityHidden(isSearching)
                .overlay {
                    if isSearching {
                        Group {
                            if isExplore { ExploreResults(text: text) } else { LibraryResults(text: text, isTorBox: navigation.section == .folders) }
                        }
                        .frostedTopBar(.page)
                        // Over the page, which would show through a clear background.
                        .background { if Appearance.shared.showsWallpaper { StillWallpaper(depth: .page) } else { Color(.systemBackground) } }
                        .environment(\.frostDepth, .page)
                    }
                }
                .pageSearch($text, prompt: isExplore ? ExploreResults.prompt : LibraryResults.prompt)
        } else {
            content
        }
    }
}

/// A search field in the same glass as the bottom bar.
private struct SearchBar: View {
    @Binding var text: String
    @Binding var wantsKeyboard: Bool
    var prompt: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .focused($isFocused)
                .accessibilityLabel(prompt)
            // Always there, only hidden without text: taking it out or putting it in rebuilt the glass around the field, which closed the
            // keyboard at the first letter.
            Button("Clear search", systemImage: "xmark.circle.fill") { text = "" }
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
                .opacity(text.isEmpty ? 0 : 1)
                .disabled(text.isEmpty)
                .accessibilityHidden(text.isEmpty)
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
        .frame(maxWidth: 560)
        // Behind the field instead of around it, for the same reason.
        .background { Color.clear.glassEffect(.regular, in: .capsule) }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .onAppear {
            guard wantsKeyboard else { return }
            wantsKeyboard = false
            isFocused = true
        }
        .onChange(of: text.isEmpty) {
            // The first letter swaps the page for the results, and the last one swaps it back. Typing goes on through both.
            Task {
                try? await Task.sleep(for: .milliseconds(30))
                if !isFocused { isFocused = true }
            }
        }
    }
}
