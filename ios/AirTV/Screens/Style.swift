import SwiftUI

extension View {
    /// Keeps a screen dark in light mode too, with everything that opens from it. When off, it follows the device.
    func darkened(_ isDark: Bool = true) -> some View {
        // The first covers the menus and questions that the system draws, the second the views themselves.
        preferredColorScheme(isDark ? .dark : nil)
            .transformEnvironment(\.colorScheme) { if isDark { $0 = .dark } }
    }

    /// The look that the lists of streams and of TorBox files share: the wallpaper as clear as in the places, below a frosted title bar. The colour
    /// is set in full, because a sheet can take over white text from the page that opened it.
    func pickerPage(_ title: String, close: @escaping () -> Void) -> some View { modifier(PickerPage(title: title, close: close)) }

    /// Opens at full height on the iPhone and the iPad.
    func pickerSheet() -> some View { filterLists().presentationDetents([.large]).presentationSizing(.page) }
}

extension EnvironmentValues {
    /// From the end of the frosting to the first row of the lists of streams and files.
    @Entry var pickerRoom: CGFloat = 16
}

/// What stands above the cards in the lists of streams and files: how many there are, with the filters above that for streams.
///
/// The room above it belongs to the row. A list does not always keep to the margin that it is given for that.
struct PickerTop<Content: View>: View {
    /// Whether it is at the top of the list, below the title, and not further down.
    var isFirst = true
    @ViewBuilder var content: Content
    @Environment(\.pickerRoom) private var room

    var body: some View {
        Section {
            // One row, so that the list adds no space of its own inside it.
            VStack(alignment: .leading, spacing: 0) { content }
                .onWallpaper()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, isFirst ? room : 24)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        .listSectionMargins(.vertical, 0)
        // The whole width of the menu. The system rounds the corners of a section, which cut into the filter at its edge.
        .listSectionMargins(.horizontal, 0)
    }
}

/// The title, the Close button and the room below them, for the lists of streams and of TorBox files.
private struct PickerPage: ViewModifier {
    var title: String
    var close: () -> Void
    @Environment(\.colorScheme) private var scheme

    /// The menu and the end of the word Close, across the window. They are measured, so that a long title stays clear of the button.
    @State private var menu: CGRect?
    @State private var closeEnd: CGFloat?
    /// The middle of the Close button and the end of the system's bar, from the top of the window. They are measured, because the bar's own
    /// height differs between devices. Neither depends on what is laid out with them here, so this cannot go round in circles.
    @State private var closeMiddle: CGFloat?
    @State private var barEnd: CGFloat?
    /// The system's round buttons in a bar.
    private static let buttonHeight: CGFloat = 44

    /// As much room is kept free on the right as the Close button takes on the left, so that the title is in the middle of the menu.
    private var titleWidth: CGFloat {
        guard let menu, let closeEnd else { return 180 }
        // The button goes on for about 14 points after its word, and 10 more keep the title off it.
        return max(120, menu.width - 2 * (closeEnd - menu.minX + 24))
    }

    /// From the bottom of the Close button to the end of the bar.
    private var belowClose: CGFloat {
        guard let closeMiddle, let barEnd else { return 4 }
        return min(max(barEnd - closeMiddle - Self.buttonHeight / 2, -8), 24)
    }

    /// From the Close button to the content: the usual gap above and below the end of the frosting, which is half way.
    private var room: CGFloat { max(2 * FilterRoom.gap, belowClose + FilterRoom.gap) }
    private var frostingEnd: CGFloat { room / 2 - belowClose }

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(Color.primary)
            // The list starts at the end of the bar, or of its frosting when that goes on below it. Its first row brings the room above it.
            .contentMargins(.top, 0, for: .scrollContent)
            .environment(\.pickerRoom, room - belowClose - max(0, frostingEnd))
            .environment(\.defaultMinListRowHeight, 1)
            .pickerBackground(frostingEnd: frostingEnd)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY.rounded() } action: { barEnd = $0 }
            .onGeometryChange(for: CGRect.self) {
                // Only its place from left to right, because the menu slides up when it opens.
                let frame = $0.frame(in: .global)
                return CGRect(x: frame.minX.rounded(), y: 0, width: frame.width.rounded(), height: 0)
            } action: { menu = $0 }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { closeButton }
                ToolbarItem(placement: .principal) { PickerTitle(text: title, colour: Appearance.shared.barText(scheme)).frame(width: titleWidth) }
            }
    }

    private var closeButton: some View {
        Button(action: close) {
            Text("Close")
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).midY.rounded() } action: { closeMiddle = $0 }
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxX.rounded() } action: { closeEnd = $0 }
        }
    }
}

/// The title of those lists, a little smaller than the 30 points of the page titles. A long one gets smaller, then takes two lines. If even
/// that is too short, its middle is left out, so that the season and episode at the end stay.
private struct PickerTitle: View {
    var text: String
    var colour: Color

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(26)
            line(23)
            line(20)
            Text(text).font(.system(size: 17, weight: .bold)).lineLimit(2).truncationMode(.middle).minimumScaleFactor(0.8)
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(colour)
        .accessibilityAddTraits(.isHeader)
    }

    private func line(_ size: CGFloat) -> some View { Text(text).font(.system(size: size, weight: .bold)).lineLimit(1) }
}

/// A tick, drawn as a line.
private struct Tick: Shape {
    func path(in space: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: space.minX, y: space.minY + space.height * 0.55))
            path.addLine(to: CGPoint(x: space.minX + space.width * 0.36, y: space.maxY))
            path.addLine(to: CGPoint(x: space.maxX, y: space.minY))
        }
    }
}

extension View {
    /// Darkens a picture, with a tick in the accent colour in its corner. The tick's border is frosted like the top bar, light or dark with the
    /// device. The picture isn't darkened under it, so that its colours come through.
    func watchedMark(_ isWatched: Bool) -> some View {
        overlay {
            if isWatched {
                ZStack(alignment: .topTrailing) {
                    tick(.ultraThinMaterial, width: 9).onCard()
                    ZStack(alignment: .topTrailing) {
                        Color.black.opacity(0.6)
                        tick(.black, width: 9).blendMode(.destinationOut)
                    }
                    .compositingGroup()
                    tick(Color.accentFill, width: 4.5)
                }
                .accessibilityElement()
                .accessibilityLabel("Watched")
            }
        }
    }

    private func tick(_ style: some ShapeStyle, width: CGFloat) -> some View {
        Tick().stroke(style, style: .init(lineWidth: width, lineCap: .round, lineJoin: .round)).frame(width: 24, height: 18).padding(14)
    }
}

/// How much of a video has been watched.
struct ProgressLine: View {
    var share: Double

    var body: some View {
        GeometryReader { space in
            Capsule().fill(.quaternary)
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.accentLine).frame(width: space.size.width * share)
                }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}
