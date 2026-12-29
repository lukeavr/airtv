import SwiftUI

// The look of AirTV on a television. The sizes are the ones that the LG app has in style.css, and both use a screen of 1920 × 1080 points.

extension Color {
    static let base = Color(red: 0.071, green: 0.075, blue: 0.09)
    static let words = Color(red: 0.96, green: 0.96, blue: 0.97)
    static let quiet = Color(red: 0.79, green: 0.8, blue: 0.82)
    /// What has the focus is light, with dark words.
    static let chosen = Color(red: 0.96, green: 0.96, blue: 0.97)
    static let onChosen = Color(red: 0.086, green: 0.09, blue: 0.102)
    static let panel = Color(red: 0.078, green: 0.082, blue: 0.102)
    /// A plain card, or a light veil when there is a picture behind it.
    @MainActor static var card: Color { Appearance.shared.picture == nil ? Color(red: 0.141, green: 0.149, blue: 0.176) : .white.opacity(0.11) }
}

enum Measure {
    static let ring = 7.0
    static let corner = 24.0
    static let poster = CGSize(width: 222, height: 333)
    static let still = CGSize(width: 408, height: 230)
    static let gap = 25.0
    /// Room for the ring and the larger size of what has the focus.
    static let rowRoom = 20.0
    /// How far the frosting goes on below the title and the buttons beside it.
    static let barExtra = 16.0
    /// From the end of the frosting to the first heading. The frosting then ends half way between the letters of the title and those of the
    /// heading: the title's letters end 16 points above the end of its line, and a heading's letters start 10 points below the start of its own.
    static let topSpace = 22.0
}

/// The wallpaper of the paired iPad or iPhone, already frosted and darkened there.
struct Wallpaper: View {
    var body: some View {
        ZStack {
            Color.base
            if let picture = Appearance.shared.picture { Image(uiImage: picture).resizable().scaledToFill() }
        }
        .frame(width: 1920, height: 1080)
        .clipped()
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

extension View {
    func pageLook() -> some View { frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background { Wallpaper() } }
}

/// A glass button with words. It turns light when it has the focus.
struct PillButton: ButtonStyle {
    var isOn = false
    var height = 84.0

    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration, isOn: isOn, height: height) }

    private struct Look: View {
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled
        var configuration: Configuration
        var isOn: Bool
        var height: Double

        var body: some View {
            configuration.label
                .font(.system(size: height > 80 ? 34 : 30, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(isFocused ? Color.onChosen : isOn ? Color.onAccent : .words)
                .padding(.horizontal, height * 0.5)
                .frame(minHeight: height)
                .background { if isFocused { Capsule().fill(Color.chosen) } else if isOn { Capsule().fill(Color.accentFill) } }
                .glassEffect(isFocused || isOn ? .identity : .regular, in: .capsule)
                .overlay { if isFocused { Capsule().inset(by: -Measure.ring / 2).stroke(Color.accentLine, lineWidth: Measure.ring) } }
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .opacity(isEnabled ? 1 : 0.5)
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}

/// A line of a list. It turns light when it has the focus.
struct LineButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration) }

    private struct Look: View {
        @Environment(\.isFocused) private var isFocused
        var configuration: Configuration

        var body: some View {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 36)
                .padding(.vertical, 20)
                .foregroundStyle(isFocused ? Color.onChosen : .words)
                .background(isFocused ? Color.chosen : .card, in: .rect(cornerRadius: 27))
                .overlay { if isFocused { RoundedRectangle(cornerRadius: 30).inset(by: -Measure.ring / 2).stroke(Color.accentLine, lineWidth: Measure.ring) } }
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}

/// A card draws its own focus around its picture.
struct CardButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1) }
}

/// The picture of a card, with a ring while the card has the focus.
struct CardPicture<Empty: View, Over: View>: View {
    @Environment(\.isFocused) private var isFocused
    var url: URL?
    var size: CGSize
    var isWatched = false
    /// How much has been watched, when some of it has.
    var share: Double?
    @ViewBuilder var empty: Empty
    @ViewBuilder var over: Over

    var body: some View {
        Picture(url: url) { empty.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.card) }
            .frame(width: size.width, height: size.height)
            .overlay { if isWatched { WatchedMark() } }
            .overlay(alignment: .bottom) { if let share { ShareLine(share: share).padding(.horizontal, 18).padding(.bottom, 16) } }
            .overlay { over }
            .clipShape(.rect(cornerRadius: Measure.corner))
            .overlay {
                if isFocused { RoundedRectangle(cornerRadius: Measure.corner + 3).inset(by: -Measure.ring / 2).stroke(Color.accentLine, lineWidth: Measure.ring) }
            }
            .scaleEffect(isFocused ? 1.04 : 1)
            .animation(.easeOut(duration: 0.15), value: isFocused)
    }
}

extension CardPicture where Over == EmptyView {
    init(url: URL?, size: CGSize, isWatched: Bool = false, share: Double? = nil, @ViewBuilder empty: () -> Empty) {
        self.init(url: url, size: size, isWatched: isWatched, share: share, empty: empty, over: { EmptyView() })
    }
}

/// How much of a video has been watched.
struct ShareLine: View {
    var share: Double

    var body: some View {
        GeometryReader { space in
            Capsule().fill(Color(white: 0.6).opacity(0.6)).overlay(alignment: .leading) {
                Capsule().fill(Color.accentLine).frame(width: space.size.width * min(1, max(0, share)))
            }
        }
        .frame(height: 9)
        .accessibilityHidden(true)
    }
}

/// Darkens a picture, with a tick in the accent colour in its corner. The tick's border is frosted, and the picture isn't darkened under it, so
/// that its colours come through.
private struct WatchedMark: View {
    private struct Tick: Shape {
        func path(in space: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: space.minX, y: space.minY + space.height * 0.55))
                path.addLine(to: CGPoint(x: space.minX + space.width * 0.36, y: space.maxY))
                path.addLine(to: CGPoint(x: space.maxX, y: space.minY))
            }
        }
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            tick(.ultraThinMaterial, width: 15)
            ZStack(alignment: .topTrailing) {
                Color.black.opacity(0.6)
                tick(.black, width: 15).blendMode(.destinationOut)
            }
            .compositingGroup()
            tick(Color.accentFill, width: 7.5)
        }
        .accessibilityElement()
        .accessibilityLabel("Watched")
    }

    private func tick(_ style: some ShapeStyle, width: CGFloat) -> some View {
        Tick().stroke(style, style: .init(lineWidth: width, lineCap: .round, lineJoin: .round)).frame(width: 38, height: 29).padding(24)
    }
}

/// A heading with a line of cards below it.
struct CardRow<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !title.isEmpty { Text(title).font(.system(size: 39, weight: .semibold)) }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Measure.gap) { content }.padding(.vertical, Measure.rowRoom)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
        .focusSection()
    }
}

/// A page with its title at the top, among the buttons that belong to it, on a clearer strip of frosting up to the edges of the screen, as on the
/// iPad and iPhone. On a television the title moves away with the page, so that the buttons never stand in the way of the focus.
struct TitledPage<Buttons: View, Content: View>: View {
    var title: String
    var detail = ""
    /// Between the parts of the page.
    var spacing = 42.0
    var isLazy = false
    /// The main pages show whose library it is.
    var showsProfile = false
    /// Shows Refresh at the right end.
    var refresh: (() -> Void)?
    var isRefreshing = false
    @ViewBuilder var buttons: Buttons
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                bar
                Group {
                    if isLazy {
                        LazyVStack(alignment: .leading, spacing: spacing) { content }
                    } else {
                        // Not a lazy stack around rows that are lazy themselves: SwiftUI can get stuck there.
                        VStack(alignment: .leading, spacing: spacing) { content }
                    }
                }
                .padding(.top, Measure.topSpace)
            }
            .padding(.bottom, Measure.rowRoom)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private var bar: some View {
        HStack(spacing: 40) {
            Text(title).font(.system(size: 56, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
            HStack(spacing: 21) { buttons }.buttonStyle(PillButton(height: 72)).fixedSize()
            Spacer(minLength: 0)
            if !detail.isEmpty { Text(detail).font(.system(size: 30)).foregroundStyle(Color.quiet).lineLimit(1) }
            if let refresh {
                Button(action: refresh) {
                    if isRefreshing { ProgressView().accessibilityLabel("Refreshing") } else { Text("Refresh") }
                }
                .buttonStyle(PillButton(height: 72))
            }
            if showsProfile { ProfileButton() }
        }
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .focusSection()
        .padding(.bottom, Measure.barExtra)
        .background {
            if Appearance.shared.picture != nil {
                Rectangle().fill(.white.opacity(0.11 * FrostPlan.barShare)).padding(.top, -1200).padding(.horizontal, -400).accessibilityHidden(true)
            }
        }
    }
}

extension TitledPage where Buttons == EmptyView {
    init(title: String, detail: String = "", spacing: Double = 42, isLazy: Bool = false, showsProfile: Bool = false, @ViewBuilder content: () -> Content) {
        self.init(title: title, detail: detail, spacing: spacing, isLazy: isLazy, showsProfile: showsProfile, buttons: { EmptyView() }, content: content)
    }
}

/// AirTV's symbol, while something is on its way.
struct LoadingSymbol: View {
    @State private var isDim = false

    var body: some View {
        Image("Symbol").resizable().scaledToFit().frame(width: 420, height: 420)
            .opacity(isDim ? 0.55 : 1)
            .scaleEffect(isDim ? 0.96 : 1)
            .onAppear { withAnimation(.easeInOut(duration: 1.2).repeatForever()) { isDim = true } }
            .accessibilityHidden(true)
    }
}

func length(_ minutes: Int) -> String { minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min" }
