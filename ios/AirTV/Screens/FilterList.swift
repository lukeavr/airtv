import SwiftUI

/// One line of the list that a filter opens.
struct FilterChoice {
    var name: String
    var isChosen = false
    var choose: () -> Void
}

/// Where a view is on the screen. It is only asked for at a tap, so nothing is measured or drawn again while a page scrolls.
@MainActor
final class ScreenPlace {
    fileprivate weak var view: UIView?
}

/// Marks the place of the view that it lies behind or over.
struct PlaceMarker: UIViewRepresentable {
    var place: ScreenPlace

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { place.view = view }
}

/// The open list of a filter.
///
/// AirTV draws it itself, because the system's menu grows out of a drop of glass that squashes the filter under it, and offers no other way.
@MainActor
@Observable
final class FilterList {
    struct Open {
        /// The filter that it belongs to.
        var owner: ScreenPlace
        var choices: [FilterChoice]
        /// The filter, in the view that the list is drawn over.
        var filter: CGRect
    }

    private(set) var open: Open?
    /// The view that the list is drawn over.
    let page = ScreenPlace()

    func show(_ choices: [FilterChoice], below filter: ScreenPlace) {
        guard let view = filter.view, let cover = page.view else { return }
        open = Open(owner: filter, choices: choices, filter: view.convert(view.bounds, to: cover))
    }

    func update(_ choices: [FilterChoice], for filter: ScreenPlace) {
        if open?.owner === filter { open?.choices = choices }
    }

    func close() { open = nil }
}

extension EnvironmentValues {
    @Entry var filterList: FilterList?
}

extension View {
    /// Draws the lists of the filters in this view over all of it.
    func filterLists() -> some View { modifier(FilterLists()) }
}

private struct FilterLists: ViewModifier {
    @State private var list = FilterList()

    func body(content: Content) -> some View {
        content
            .environment(\.filterList, list)
            .overlay {
                ZStack {
                    PlaceMarker(place: list.page).allowsHitTesting(false).accessibilityHidden(true)
                    if let open = list.open { OpenFilterList(open: open) { list.close() }.transition(.opacity) }
                }
                // Only here, so that the filters and the rows below them change at once. The list fades and does not move.
                .animation(.easeOut(duration: 0.15), value: list.open == nil)
            }
    }
}

private struct OpenFilterList: View {
    var open: FilterList.Open
    var close: () -> Void
    /// Read outside the glass, where iOS does not change it.
    @Environment(\.colorScheme) private var scheme

    private var text: Color { scheme == .dark ? .white : .black }

    var body: some View {
        GeometryReader { space in
            // A tap beside the list only closes it.
            Color.clear.contentShape(.rect).ignoresSafeArea()
                .onTapGesture(perform: close)
                .accessibilityHidden(true)
            BelowFilter(filter: open.filter) { panel }
                // The device was turned, or the window changed its size.
                .onChange(of: space.size) { close() }
        }
    }

    private var panel: some View {
        ViewThatFits(in: .vertical) {
            rows
            ScrollView { rows }
        }
        .clipShape(.rect(cornerRadius: 20))
        .padding(6)
        // Mostly white, or black, so that the text can be read over anything.
        .glassEffect(.regular.tint((scheme == .dark ? Color.black : .white).opacity(0.7)), in: .rect(cornerRadius: 26))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(open.choices.indices, id: \.self) { index in
                let choice = open.choices[index]
                Button {
                    choice.choose()
                    close()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark").font(.footnote.weight(.semibold)).opacity(choice.isChosen ? 1 : 0).accessibilityHidden(true)
                        Text(choice.name).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(ChoiceButton(colour: text))
                .accessibilityAddTraits(choice.isChosen ? .isSelected : [])
            }
        }
    }
}

private struct ChoiceButton: ButtonStyle {
    var colour: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background { RoundedRectangle(cornerRadius: 20).fill(colour.opacity(configuration.isPressed ? 0.12 : 0)) }
    }
}

/// Places the list below its filter, or above it where there is more room, and always inside the edges.
private struct BelowFilter: Layout {
    /// In the coordinates of the view that is laid out.
    var filter: CGRect

    private static let width = 260.0
    private static let gap = 8.0
    private static let edge = 12.0
    /// Four choices. With less room than this below the filter, the list can go above it.
    private static let enough = 190.0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let list = subviews.first else { return }
        let below = bounds.height - Self.edge - (filter.maxY + Self.gap)
        let above = filter.minY - Self.gap - Self.edge
        let goesAbove = below < Self.enough && above > below
        let width = min(Self.width, bounds.width - 2 * Self.edge)
        let room = ProposedViewSize(width: width, height: max(goesAbove ? above : below, 100))
        let height = list.sizeThatFits(room).height
        let x = max(min(filter.minX, bounds.width - Self.edge - width), Self.edge)
        let y = goesAbove ? filter.minY - Self.gap - height : filter.maxY + Self.gap
        list.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .topLeading, proposal: room)
    }
}
