import SwiftUI

/// The places of the app, always along the bottom on both the iPad and the iPhone.
///
/// AirTV draws the bar itself, because Apple's tab bar moves to the top on the iPad. It has the same Liquid Glass and sliding disc: a tap
/// or a drag moves the disc, and the disc and the bar grow a little under a finger.
struct BottomBar: View {
    var selected: LibrarySection
    /// Also called for the place that is already selected.
    var select: (LibrarySection) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where the disc is: 0 on the first place.
    @State private var disc = 0.0
    @State private var isDragging = false
    /// The place under a finger that has not moved.
    @State private var pressed: LibrarySection?

    static let height = 62.0
    private static let places = LibrarySection.allCases
    private static let space = "bottomBar"

    var body: some View {
        GeometryReader { space in
            let layout = BarLayout(width: space.size.width, count: Self.places.count)
            MovingDisc(disc: disc, layout: layout, isLifted: isHeld)
                .overlay { buttons }
                .coordinateSpace(.named(Self.space))
                // A finger that moves takes the disc along. That cancels the tap on the place it started on.
                .highPriorityGesture(drag(layout))
        }
        .frame(height: Self.height)
        .frame(maxWidth: 560)
        .scaleEffect(isHeld && !reduceMotion ? 1.04 : 1)
        .animation(.spring(duration: 0.3, bounce: 0.2), value: isHeld)
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
        .onChange(of: selected, initial: true) { old, new in
            guard !isDragging else { return }
            let place = Double(Self.places.firstIndex(of: new) ?? 0)
            if old == new { disc = place } else { withAnimation(movement) { disc = place } }
        }
    }

    private var isHeld: Bool { isDragging || pressed != nil }
    private var movement: Animation { reduceMotion ? .easeInOut(duration: 0.15) : .spring(duration: 0.35, bounce: 0.2) }

    private func drag(_ layout: BarLayout) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named(Self.space))
            .onChanged { value in
                let place = layout.place(at: value.location.x)
                if isDragging {
                    disc = place
                } else {
                    isDragging = true
                    withAnimation(.spring(duration: 0.2)) { disc = place }
                }
            }
            .onEnded { value in
                let index = Int(layout.place(at: value.location.x).rounded())
                withAnimation(movement) {
                    isDragging = false
                    disc = Double(index)
                }
                // Letting the disc go where it started is not a tap on the place.
                if Self.places[index] != selected { select(Self.places[index]) }
            }
    }

    /// What is tapped, and what VoiceOver reads. Together they cover the whole bar.
    private var buttons: some View {
        HStack(spacing: 0) {
            ForEach(Self.places, id: \.self) { place in
                Button { select(place) } label: { Color.clear.contentShape(.rect) }
                    .buttonStyle(PressReporting { isPressed in
                        withAnimation(.easeOut(duration: 0.15)) {
                            if isPressed { pressed = place } else if pressed == place { pressed = nil }
                        }
                    })
                    .accessibilityLabel(place.title)
                    .accessibilityAddTraits(place == selected ? .isSelected : [])
                    // At large text sizes, holding a place shows it large in the middle of the screen, as Apple's bar does.
                    .accessibilityShowsLargeContentViewer { Label(place.title, systemImage: place.symbol) }
            }
        }
        .clipShape(.capsule)
    }
}

/// Where everything in the bar goes.
private struct BarLayout {
    var width: Double
    var count: Int

    /// Apple's disc is 94 points wide. With six places on an iPhone there is less room.
    var disc: CGSize { CGSize(width: min(94, width * 0.183), height: 54) }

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
            ForEach(Array(LibrarySection.allCases.enumerated()), id: \.element) { index, place in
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
