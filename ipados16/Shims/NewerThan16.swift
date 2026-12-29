import SwiftUI
import UIKit

// What the main app uses from iOS 17 to 27, under the same names. Each does as much of it as iPadOS 16 can.

// MARK: A page without content

struct ContentUnavailableView<Title: View, Description: View, Actions: View>: View {
    private let label: Title
    private let description: Description
    private let actions: Actions

    init(
        @ViewBuilder label: () -> Title, @ViewBuilder description: () -> Description = { EmptyView() },
        @ViewBuilder actions: () -> Actions = { EmptyView() }
    ) {
        self.label = label()
        self.description = description()
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 8) {
                label.labelStyle(Tall())
                description.font(.subheadline).foregroundStyle(.secondary)
            }
            VStack(spacing: 12) { actions }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private struct Tall: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            VStack(spacing: 14) {
                configuration.icon.font(.system(size: 46)).foregroundStyle(.secondary)
                configuration.title.font(.title2.bold())
            }
        }
    }
}

extension ContentUnavailableView where Title == Label<Text, Image>, Description == EmptyView, Actions == EmptyView {
    init(_ title: String, systemImage: String) { self.init { Label(title, systemImage: systemImage) } }
}

extension ContentUnavailableView where Title == Label<Text, Image>, Description == Text, Actions == EmptyView {
    static func search(text: String) -> Self {
        .init { Label("No results for “\(text)”", systemImage: "magnifyingglass") } description: { Text("Check the spelling or try a new search.") }
    }
}

// MARK: Bars

enum ToolbarDefaultItemKind { case title }

extension View {
    /// The system's title is in the middle of the bar. Something empty takes its place there.
    func toolbar(removing kind: ToolbarDefaultItemKind) -> some View {
        toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) } }
    }

    func toolbarTitleDisplayMode(_ mode: NavigationBarItem.TitleDisplayMode) -> some View { navigationBarTitleDisplayMode(mode) }

    func safeAreaBar(edge: VerticalEdge, spacing: CGFloat? = nil, @ViewBuilder content: () -> some View) -> some View {
        safeAreaInset(edge: edge, spacing: spacing, content: content)
    }

    /// iPadOS 16 has a blurred bar where iOS 26 has an effect at the edge.
    func scrollEdgeEffectHidden(_ isHidden: Bool, for edges: Edge.Set) -> some View {
        toolbarBackground(isHidden ? .hidden : .automatic, for: .navigationBar)
    }
}

extension ToolbarContent {
    func sharedBackgroundVisibility(_ visibility: Visibility) -> some ToolbarContent { self }
}

// MARK: Backgrounds

enum NavigationBackgroundPlace { case navigation }

struct VisualShift {
    func offset(x: CGFloat = 0, y: CGFloat = 0) -> CGSize { CGSize(width: x, height: y) }
}

extension View {
    /// Not needed here: `SlidingPageWallpaper` already clears the backgrounds that UIKit gives a page.
    func containerBackground(for place: NavigationBackgroundPlace, @ViewBuilder content: () -> some View) -> some View { self }

    func containerBackground(_ style: some ShapeStyle, for place: NavigationBackgroundPlace) -> some View {
        background(style, ignoresSafeAreaEdges: .all)
    }

    /// Moves a view by where it is. Only an offset is used.
    func visualEffect(_ effect: @escaping (VisualShift, GeometryProxy) -> CGSize) -> some View {
        GeometryReader { space in offset(effect(VisualShift(), space)) }
    }
}

// MARK: Lists, sheets and scrolling

enum ContentMarginPlacement { case scrollContent }
enum SheetSizing { case page }

extension View {
    /// iPadOS 16 decides the room between the sections of a list and above the first one.
    func listSectionMargins(_ edges: Edge.Set, _ length: CGFloat) -> some View { self }
    func contentMargins(_ edges: Edge.Set, _ length: CGFloat, for place: ContentMarginPlacement) -> some View { self }

    /// Only room at the bottom is used.
    func safeAreaPadding(_ edge: VerticalEdge, _ length: CGFloat) -> some View {
        safeAreaInset(edge: edge, spacing: 0) { Color.clear.frame(height: length).allowsHitTesting(false).accessibilityHidden(true) }
    }

    /// Only for a page that is shorter than the screen, which starts at the top here.
    func defaultScrollAnchor(_ anchor: UnitPoint?) -> some View { self }

    /// A sheet on the iPad has the size of a page already.
    func presentationSizing(_ sizing: SheetSizing) -> some View { self }

    func scrollClipDisabled() -> some View { background { UnclippedScroll().allowsHitTesting(false).accessibilityHidden(true) } }
}

/// Lets a row that scrolls sideways be drawn past its edges. It finds UIKit's own scroll view, which has the same frame as this one.
private struct UnclippedScroll: UIViewRepresentable {
    func makeUIView(context: Context) -> Finder { Finder() }
    func updateUIView(_ view: Finder, context: Context) { view.setNeedsLayout() }

    final class Finder: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            DispatchQueue.main.async { [weak self] in self?.find() }
        }

        private func find() {
            guard window != nil else { return }
            let frame = convert(bounds, to: nil)
            var above = superview
            for _ in 0 ..< 4 {
                guard let view = above else { return }
                if let scroll = Self.scroll(in: view, at: frame, depth: 4) { return scroll.clipsToBounds = false }
                above = view.superview
            }
        }

        private static func scroll(in view: UIView, at frame: CGRect, depth: Int) -> UIScrollView? {
            if let scroll = view as? UIScrollView {
                let own = scroll.convert(scroll.bounds, to: nil)
                if abs(own.minX - frame.minX) < 2, abs(own.minY - frame.minY) < 2, abs(own.width - frame.width) < 2 { return scroll }
            }
            guard depth > 0 else { return nil }
            for part in view.subviews { if let found = scroll(in: part, at: frame, depth: depth - 1) { return found } }
            return nil
        }
    }
}

// MARK: Small effects

enum SymbolReplacement { case replace }
enum SelectionFeedback { case selection }

extension ContentTransition {
    static func symbolEffect(_ effect: SymbolReplacement) -> ContentTransition { .opacity }
}

extension View {
    func sensoryFeedback<Value: Equatable>(
        _ feedback: SelectionFeedback, trigger: Value, condition: @escaping (_ old: Value, _ new: Value) -> Bool
    ) -> some View {
        onChange(of: trigger) { old, new in if condition(old, new) { UISelectionFeedbackGenerator().selectionChanged() } }
    }
}

// MARK: Translation

/// iPadOS 16 has no translation for apps. `Translator` answers that no language is missing, so Settings never shows the button that uses this.
struct TranslationSession {
    struct Configuration {
        var source: Locale.Language?
        var target: Locale.Language?
    }

    func prepareTranslation() async throws {}
}

extension View {
    func translationTask(_ configuration: TranslationSession.Configuration?, action: @escaping (TranslationSession) async -> Void) -> some View { self }
}
