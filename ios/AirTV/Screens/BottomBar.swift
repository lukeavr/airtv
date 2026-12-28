import SwiftUI

/// What stands in the bar: three places, and More for the others.
private enum BarItem: Hashable, CaseIterable {
    case library, explore, watching, more

    /// The choices of More, from top to bottom. Settings is nearest to the bar, so one swipe reaches it.
    static let choices: [LibrarySection] = [.recent, .folders, .online, .settings]

    init(_ section: LibrarySection) {
        switch section {
        case .library: self = .library
        case .explore: self = .explore
        case .continueWatching: self = .watching
        case .recent, .folders, .online, .settings: self = .more
        }
    }

    /// Nothing for More, which only opens its choices.
    var section: LibrarySection? {
        switch self {
        case .library: .library
        case .explore: .explore
        case .watching: .continueWatching
        case .more: nil
        }
    }

    var title: String { section?.title ?? "More" }
    var barTitle: String { section?.barTitle ?? "More" }
    var symbol: String { section?.symbol ?? "ellipsis" }
    var index: Double { Double(Self.allCases.firstIndex(of: self) ?? 0) }
}

/// Library, Explore, Watching and More, always along the bottom on both the iPad and the iPhone.
///
/// AirTV draws the bar itself, because Apple's tab bar moves to the top on the iPad. It has the same Liquid Glass and sliding disc: a tap
/// or a drag moves the disc, and the disc and the bar grow a little under a finger. Dragging the disc onto More opens its choices, and the
/// same finger can slide up onto one of them.
struct BottomBar: View {
    var selected: LibrarySection
    @Binding var showsMore: Bool
    /// Also called for the place that is already selected.
    var select: (LibrarySection) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where the disc is: 0 on the first place.
    @State private var disc = 0.0
    @State private var isDragging = false
    /// The place under a finger that has not moved.
    @State private var pressed: BarItem?
    /// The choice of More under a finger that came from the bar.
    @State private var hovered: LibrarySection?

    static let height = 62.0
    private static let items = BarItem.allCases
    private static let menu = MoreMenu(count: BarItem.choices.count)
    private static let space = "bottomBar"

    var body: some View {
        GeometryReader { space in
            let layout = BarLayout(width: space.size.width, count: Self.items.count)
            MovingDisc(disc: disc, layout: layout, isLifted: isHeld)
                .overlay { buttons }
                .coordinateSpace(.named(Self.space))
                // A finger that moves takes the disc along. That cancels the tap on the place it started on.
                .highPriorityGesture(drag(layout))
        }
        .frame(height: Self.height)
        .frame(maxWidth: 440)
        .scaleEffect(isHeld && !reduceMotion ? 1.04 : 1)
        .animation(.spring(duration: 0.3, bounce: 0.2), value: isHeld)
        .overlay(alignment: .bottomTrailing) {
            if showsMore {
                MoreChoices(selected: selected, hovered: hovered) { choose($0) } close: { showsMore = false }
                    .offset(y: -(Self.height + MoreMenu.gap))
                    .transition(opening)
            }
        }
        .animation(movement, value: showsMore)
        .sensoryFeedback(.selection, trigger: hovered) { _, new in new != nil }
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
        .onChange(of: resting, initial: true) { old, new in
            guard !isDragging else { return }
            if old == new { disc = new.index } else { withAnimation(movement) { disc = new.index } }
        }
    }

    /// Where the disc is without a finger. It stays on More while its choices are open.
    private var resting: BarItem { showsMore ? .more : BarItem(selected) }
    private var isHeld: Bool { isDragging || pressed != nil }
    private var movement: Animation { reduceMotion ? .easeInOut(duration: 0.15) : .spring(duration: 0.35, bounce: 0.2) }

    private var opening: AnyTransition {
        reduceMotion ? .opacity : AnyTransition.scale(scale: 0.6, anchor: .bottomTrailing).combined(with: .opacity)
    }

    private func choose(_ section: LibrarySection) {
        showsMore = false
        select(section)
    }

    private func drag(_ layout: BarLayout) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named(Self.space))
            .onChanged { value in
                let finger = self.finger(at: value.location, layout)
                hovered = if case .choice(let index) = finger { BarItem.choices[index] } else { nil }
                // On the choices, the disc waits at More.
                let place = finger == .bar ? layout.place(at: value.location.x) : BarItem.more.index
                if isDragging {
                    disc = place
                } else {
                    isDragging = true
                    withAnimation(.spring(duration: 0.2)) { disc = place }
                }
                let isOnMore = Self.items[Int(place.rounded())] == .more
                if showsMore != isOnMore { showsMore = isOnMore }
            }
            .onEnded { value in
                let finger = self.finger(at: value.location, layout)
                let item = Self.items[Int(layout.place(at: value.location.x).rounded())]
                var target = BarItem.more
                hovered = nil
                switch finger {
                case .choice(let index): choose(BarItem.choices[index])
                case .away:
                    showsMore = false
                    target = BarItem(selected)
                case .bar:
                    target = item
                    // On More itself, the choices stay open for a tap.
                    showsMore = item == .more
                    // Letting the disc go where it started is not a tap on the place.
                    if let section = item.section, section != selected { select(section) }
                }
                withAnimation(movement) {
                    isDragging = false
                    disc = target.index
                }
            }
    }

    /// The choices only take the finger while they are open.
    private func finger(at point: CGPoint, _ layout: BarLayout) -> MoreMenu.Finger {
        showsMore ? Self.menu.finger(x: point.x, y: point.y, barWidth: layout.width) : .bar
    }

    private func tap(_ item: BarItem) {
        if let section = item.section { choose(section) } else { showsMore.toggle() }
    }

    /// What is tapped, and what VoiceOver reads. Together they cover the whole bar.
    private var buttons: some View {
        HStack(spacing: 0) {
            ForEach(Self.items, id: \.self) { place in
                Button { tap(place) } label: { Color.clear.contentShape(.rect) }
                    .buttonStyle(PressReporting { isPressed in
                        withAnimation(.easeOut(duration: 0.15)) {
                            if isPressed { pressed = place } else if pressed == place { pressed = nil }
                        }
                    })
                    .accessibilityLabel(place.title)
                    .accessibilityValue(place == .more && BarItem(selected) == .more ? selected.title : "")
                    .accessibilityHint(place == .more ? "Recently added, Folders, Online and Settings" : "")
                    .accessibilityAddTraits(place == BarItem(selected) ? .isSelected : [])
                    // At large text sizes, holding a place shows it large in the middle of the screen, as Apple's bar does.
                    .accessibilityShowsLargeContentViewer { Label(place.title, systemImage: place.symbol) }
            }
        }
        .clipShape(.capsule)
    }
}

/// What More opens, on glass above the right end of the bar.
private struct MoreChoices: View {
    var selected: LibrarySection
    var hovered: LibrarySection?
    var choose: (LibrarySection) -> Void
    var close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(BarItem.choices, id: \.self) { choice in
                Button { choose(choice) } label: { row(choice) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(choice == selected ? .isSelected : [])
                    .accessibilityShowsLargeContentViewer { Label(choice.title, systemImage: choice.symbol) }
            }
        }
        .padding(MoreMenu.padding)
        .frame(width: MoreMenu.width)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, close)
    }

    private func row(_ choice: LibrarySection) -> some View {
        HStack(spacing: 12) {
            Image(systemName: choice.symbol).font(.system(size: 18, weight: .semibold)).frame(width: 28)
            Text(choice.title).font(.body.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .foregroundStyle(choice == hovered || choice == selected ? Color.accentLine : Color.primary)
        .padding(.horizontal, 12)
        // The rows have a fixed height, so that a finger from the bar finds them.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(height: MoreMenu.row)
        .background { Capsule().fill(Color.primary.opacity(choice == hovered ? 0.12 : 0)) }
        .contentShape(.capsule)
    }
}

/// Where everything in the bar goes.
private struct BarLayout {
    var width: Double
    var count: Int

    /// Apple's disc is 94 points wide. A narrow iPhone has a little less room.
    var disc: CGSize { CGSize(width: min(94, (width - 8) / Double(count)), height: 54) }

    func centre(_ place: Double) -> CGPoint { CGPoint(x: first + place * step, y: BottomBar.height / 2) }

    func place(at x: Double) -> Double { min(max((x - first) / step, 0), Double(count - 1)) }

    private var first: Double { 4 + disc.width / 2 }
    private var step: Double { max((width - 2 * first) / Double(count - 1), 1) }
}

/// Draws nothing itself, and says when the button is held down.
private struct PressReporting: ButtonStyle {
    var changed: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onChange(of: configuration.isPressed) { _, isPressed in changed(isPressed) }
    }
}

/// The bar for one place of the disc, drawn again for every step while the disc moves.
private struct MovingDisc: View, @MainActor Animatable {
    var disc: Double
    var layout: BarLayout
    /// The disc grows and turns to clear glass under a finger.
    var isLifted: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    var animatableData: Double {
        get { disc }
        set { disc = newValue }
    }

    private static let lifted = 1.12

    var body: some View {
        let centre = layout.centre(disc)
        ZStack {
            shape
                .foregroundStyle(Color.primary.opacity(isLifted ? 0.03 : contrast == .increased ? 0.16 : 0.09))
                .position(centre)
            places
                .foregroundStyle(Color.primary)
                .mask {
                    Rectangle()
                        .overlay { shape.position(centre).blendMode(.destinationOut) }
                        .compositingGroup()
                }
            if !isLifted { accentPlaces(at: centre) }
        }
        .frame(width: layout.width, height: BottomBar.height)
        .glassEffect(.regular, in: .capsule)
        .overlay {
            if isLifted {
                Color.clear
                    .frame(width: layout.disc.width, height: layout.disc.height)
                    .glassEffect(.clear, in: .capsule)
                    .scaleEffect(Self.lifted)
                    .position(centre)
                    .transition(.opacity)
                // Over the clear glass, because glass blurs and bends what lies under it.
                accentPlaces(at: centre)
            }
        }
        .accessibilityHidden(true)
    }

    private var shape: some View {
        Capsule().frame(width: layout.disc.width, height: layout.disc.height).scaleEffect(isLifted ? Self.lifted : 1)
    }

    /// The part of the places at the disc has the accent colour, so the colour moves with it.
    private func accentPlaces(at centre: CGPoint) -> some View {
        places.foregroundStyle(Color.accentLine).mask { shape.position(centre) }
    }

    private var places: some View {
        ZStack {
            ForEach(Array(BarItem.allCases.enumerated()), id: \.element) { index, place in
                VStack(spacing: 3) {
                    Image(systemName: place.symbol).font(.system(size: 18, weight: .semibold)).frame(height: 24)
                    Text(place.barTitle).font(.system(size: 10, weight: .semibold))
                }
                .fixedSize()
                .position(layout.centre(Double(index)))
            }
        }
    }
}
