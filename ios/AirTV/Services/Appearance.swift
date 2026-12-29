import ImageIO
import SwiftUI
import UIKit

extension AccentPreset {
    var title: String { rawValue.capitalized }

    /// Apple's system colours, with their own light and dark versions. Amber and teal are set here.
    var uiColor: UIColor {
        switch self {
        case .amber: reference.uiColor
        case .teal: UIColor { @Sendable traits in
            traits.userInterfaceStyle == .dark ? UIColor(red: 0.2, green: 0.76, blue: 0.7, alpha: 1) : UIColor(red: 0, green: 0.588, blue: 0.533, alpha: 1)
        }
        case .blue: .systemBlue
        case .indigo: .systemIndigo
        case .purple: .systemPurple
        case .pink: .systemPink
        case .green: .systemGreen
        case .graphite: .systemGray
        }
    }

    /// The app icon in this colour, or nil for amber, the main icon.
    var iconName: String? { self == .amber ? nil : "AppIcon-" + title }
}

extension RGBColor {
    var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }

    init(_ color: UIColor, dark: Bool) {
        var (red, green, blue) = (CGFloat.zero, CGFloat.zero, CGFloat.zero)
        color.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light)).getRed(&red, green: &green, blue: &blue, alpha: nil)
        self.init(red: min(max(red, 0), 1), green: min(max(green, 0), 1), blue: min(max(blue, 0), 1))
    }
}

/// How much the wallpaper is frosted behind a screen.
enum FrostDepth: Hashable {
    /// Library, Explore, Watching, Recent and Folders: like the panel of an open app folder.
    case place
    /// The list of Settings.
    case list
    /// The pages opened from those, and every sheet.
    case page
}

/// How AirTV looks: the accent colour, the app icon and the wallpaper. All of it belongs to this device.
@MainActor
@Observable
final class Appearance {
    static let shared = Appearance()

    /// What was worked out from the wallpaper when it was saved.
    private struct Details: Codable {
        var updatedAt: Date
        var matched: MatchedAccent?
        var plan: FrostPlan
    }

    private enum Keys {
        static let accent = "accent", wallpaper = "wallpaper", frost = "frost", matches = "matchBackground", iconFollows = "iconFollowsWallpaper"
        static let details = "wallpaperDetails", daily = "dailyWallpaper", dailySince = "dailyWallpaperSince", art = "titleArt", changed = "lookChanged"
    }

    @ObservationIgnored private let store = UserDefaults.standard
    @ObservationIgnored private let directory = URL.airTV.appending(path: "Background", directoryHint: .isDirectory)

    private init() {
        preset = store.string(forKey: Keys.accent).flatMap(AccentPreset.init) ?? .amber
        usesWallpaper = store.bool(forKey: Keys.wallpaper)
        frost = store.string(forKey: Keys.frost).flatMap(FrostLevel.init) ?? .standard
        matchesBackground = store.bool(forKey: Keys.matches)
        iconFollowsWallpaper = store.bool(forKey: Keys.iconFollows)
        updatesDaily = store.bool(forKey: Keys.daily)
        dailySince = store.object(forKey: Keys.dailySince) as? Date
        showsTitleArt = store.object(forKey: Keys.art) as? Bool ?? true
        changed = store.double(forKey: Keys.changed)
        details = store.data(forKey: Keys.details).flatMap { try? JSONDecoder().decode(Details.self, from: $0) }
        image = UIImage(contentsOfFile: file("image").path)
        frosted = UIImage(contentsOfFile: file("frosted").path)
        clear = UIImage(contentsOfFile: file("clear").path)
        updateColours()
        for name in [UIAccessibility.reduceTransparencyStatusDidChangeNotification, UIAccessibility.darkerSystemColorsStatusDidChangeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reduceTransparency = UIAccessibility.isReduceTransparencyEnabled
                    self?.increaseContrast = UIAccessibility.isDarkerSystemColorsEnabled
                }
            }
        }
    }

    // MARK: Accent colour

    /// The last preset chosen.
    private(set) var preset: AccentPreset
    /// The ninth choice, Match background. Only offered with a wallpaper.
    private(set) var matchesBackground: Bool { didSet { store.set(matchesBackground, forKey: Keys.matches) } }

    /// The accent in its three uses, worked out once for each change.
    struct Colours {
        /// Behind text and symbols.
        var fill = Color.clear
        /// Thin lines, ticks and small text. Darker in light mode where the fill would be hard to see.
        var line = Color.clear
        /// The same, for what UIKit draws.
        var uiLine = UIColor.clear
        /// Text and symbols on the fill.
        var onFill = Color.clear
    }

    private(set) var colours = Colours()

    /// Picks a preset, and changes the app icon to match.
    func choose(_ preset: AccentPreset) {
        matchesBackground = false
        self.preset = preset
        store.set(preset.rawValue, forKey: Keys.accent)
        iconFollowsWallpaper = false
        lookChanged()
    }

    func chooseMatchBackground() {
        guard usesWallpaper else { return }
        matchesBackground = true
        iconFollowsWallpaper = true
        lookChanged()
    }

    /// The colour matched to the current wallpaper. An almost grey one gives Graphite.
    var matchedColor: UIColor {
        guard let matched = details?.matched else { return AccentPreset.graphite.uiColor }
        return Self.pair(matched.light, matched.dark)
    }

    private var accent: UIColor { matchesBackground && usesWallpaper ? matchedColor : preset.uiColor }

    private func updateColours() {
        let (light, dark) = (RGBColor(accent, dark: false), RGBColor(accent, dark: true))
        let line = light.readable(on: details?.plan.lightCard ?? .white, besides: .black, contrast: AccentMatcher.minimumContrast)
        colours = Colours(fill: Color(accent), line: Color(Self.pair(line, dark)), uiLine: Self.pair(line, dark), onFill: Color(Self.pair(light.textOnTop, dark.textOnTop)))
    }

    /// The system can ask for a colour away from the main thread while it draws an animation, so the closure is @Sendable.
    private static func pair(_ light: RGBColor, _ dark: RGBColor) -> UIColor {
        let (light, dark) = (light.uiColor, dark.uiColor)
        return UIColor { @Sendable traits in traits.userInterfaceStyle == .dark ? dark : light }
    }

    // MARK: App icon

    /// Whether the icon takes the colour of the wallpaper: from the moment a wallpaper or Match background is chosen, until a preset is picked.
    private(set) var iconFollowsWallpaper: Bool { didSet { store.set(iconFollowsWallpaper, forKey: Keys.iconFollows) } }

    /// The colour the icon should have: the one closest in hue to the wallpaper, Graphite for an almost grey one, or else the preset.
    var iconPreset: AccentPreset {
        guard iconFollowsWallpaper, usesWallpaper, let details else { return preset }
        return details.matched.map { AccentPreset.nearest(to: $0.light) } ?? .graphite
    }

    @ObservationIgnored private var nextIcon: AccentPreset?
    @ObservationIgnored private var isChangingIcon = false
    /// The tests leave the icon alone, because the system shows a notice for each change.
    @ObservationIgnored var changesIcon = true

    /// Changes the icon when its colour is out of date. The system shows a notice, so this waits until AirTV is open.
    func updateIcon() {
        guard UIApplication.shared.applicationState != .background else { return }
        setIcon(iconPreset)
    }

    /// Changes one icon at a time. While the system waits for its notice to be closed, even asking for the current icon would freeze the app.
    private func setIcon(_ preset: AccentPreset) {
        let application = UIApplication.shared
        guard changesIcon, application.supportsAlternateIcons else { return }
        guard !isChangingIcon else { return nextIcon = preset }
        guard application.alternateIconName != preset.iconName else { return }
        isChangingIcon = true
        Task {
            try? await application.setAlternateIconName(preset.iconName)
            isChangingIcon = false
            if let next = nextIcon {
                nextIcon = nil
                setIcon(next)
            }
        }
    }

    // MARK: Wallpaper

    private(set) var usesWallpaper: Bool { didSet { store.set(usesWallpaper, forKey: Keys.wallpaper) } }
    private(set) var frost: FrostLevel { didSet { store.set(frost.rawValue, forKey: Keys.frost) } }
    private var details: Details? { didSet { store.set(details.flatMap { try? JSONEncoder().encode($0) }, forKey: Keys.details) } }

    /// The chosen picture, the blurred copy behind Settings and all pages, and the clearer copy behind the other places.
    private(set) var image: UIImage?
    private var frosted: UIImage?
    private var clear: UIImage?
    private(set) var reduceTransparency = UIAccessibility.isReduceTransparencyEnabled
    private var increaseContrast = UIAccessibility.isDarkerSystemColorsEnabled
    /// The size of the app's window, so that the wallpaper stays still while pages and sheets slide over it.
    var windowSize = CGSize.zero

    var updatedAt: Date? { image == nil ? nil : details?.updatedAt }

    /// With Reduce Transparency on, or before a picture is chosen, the plain background is used.
    var showsWallpaper: Bool { usesWallpaper && !reduceTransparency && frosted != nil }

    /// The page of a movie or show, and the remote, continue the title's picture as a frosted background.
    var showsTitleArt: Bool {
        didSet {
            store.set(showsTitleArt, forKey: Keys.art)
            lookChanged()
        }
    }

    private struct WallpaperKey: Hashable {
        var depth: FrostDepth
        var dark: Bool
        var source: ObjectIdentifier
    }

    @ObservationIgnored private var prepared: [WallpaperKey: UIImage] = [:]

    /// The system draws a wallpaper larger than the screen, by this much from the middle, so AirTV does too and the two line up.
    private static let zoom = 1.13

    /// The wallpaper with the frosting of one depth, tint included. It is prepared once, so that a screen that moves has only one picture to draw.
    func wallpaper(_ depth: FrostDepth, dark: Bool) -> UIImage? {
        guard let source = (depth == .place ? clear : nil) ?? frosted else { return nil }
        let key = WallpaperKey(depth: depth, dark: dark, source: ObjectIdentifier(source))
        if let ready = prepared[key] { return ready }
        let plan = details?.plan
        var tints: [Double]
        if depth == .place, clear != nil, let clear = plan?.clear {
            tints = [dark ? clear.darkTint : clear.lightTint]
        } else {
            tints = [(dark ? plan?.darkTint : plan?.lightTint) ?? 0.4]
        }
        if depth == .page { tints.append(Self.pageTint(dark: dark)) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = source.scale
        format.opaque = true
        let bounds = CGRect(origin: .zero, size: source.size)
        let picture = UIGraphicsImageRenderer(size: source.size, format: format).image { context in
            source.draw(in: bounds.insetBy(dx: -bounds.width * (Self.zoom - 1) / 2, dy: -bounds.height * (Self.zoom - 1) / 2))
            for tint in tints {
                (dark ? UIColor.black : .white).withAlphaComponent(tint).setFill()
                context.fill(bounds, blendMode: .normal)
            }
        }
        prepared[key] = picture
        return picture
    }

    /// Whether text that sits straight on the wallpaper is white: in dark mode, and over a dark wallpaper in light mode too, like the names on
    /// the Home Screen.
    func usesWhiteText(_ scheme: ColorScheme) -> Bool { scheme == .dark || showsWallpaper && details?.plan.clear?.whiteText == true }

    /// The colour of page titles and of the text on filters: that of text straight on a place's wallpaper, such as Continue Watching. It is one
    /// fixed colour over a wallpaper, because iOS changes the others in a bar to suit what scrolls under it.
    func barText(_ scheme: ColorScheme) -> Color {
        guard showsWallpaper else { return .primary }
        return usesWhiteText(scheme) ? .white : .black
    }

    /// The two layers of the frosting of the filters and the top bar. The colours are fixed too.
    func filterFrosting(_ depth: FrostDepth, dark: Bool) -> (card: Color, tint: Color) {
        let own = RGBColor(accent, dark: dark)
        if !dark, let plan = details?.plan, let clear = plan.clear, clear.whiteText, let average {
            var background = RGBColor.white.over(average, opacity: depth == .place ? clear.lightTint : plan.lightTint)
            if depth == .page { background = .white.over(background, opacity: Self.pageTint(dark: false)) }
            let frosting = WhiteTextFrosting(
                over: background, card: depth == .place ? clear.lightCardOpacity : FrostPlan.cardOpacity, accent: own,
                contrast: increaseContrast ? FrostPlan.textContrast : WhiteTextFrosting.contrast
            )
            return (Color.white.opacity(frosting.card), Color(frosting.tint.uiColor).opacity(frosting.tintOpacity))
        }
        return (Color(cardColour(depth, dark: dark)), Color(own.uiColor).opacity(FrostPlan.doneTint))
    }

    /// The layers over the wallpaper behind the lists of streams and files: the frosting of the title bar, a little lighter.
    func sheetFrosting(dark: Bool) -> [Color] {
        let tint = Color(RGBColor(accent, dark: dark).uiColor).opacity(FrostPlan.doneTint)
        let layers = [Color(cardColour(.page, dark: dark)), tint]
        // The title bar has less white where its text is white in light mode, so this is the lighter one already.
        if !dark, details?.plan.clear?.whiteText == true { return layers }
        return layers + [Color.white.opacity(dark ? FrostPlan.darkSheetLift : FrostPlan.lightSheetLift)]
    }

    /// The colours of the bottom bar. Over a wallpaper, its text has the colour of Continue Watching, and the glass takes the colour of the
    /// wallpaper, so that the text can be read whatever scrolls under it. The accent is made light or dark enough beside it.
    func bottomBar(_ scheme: ColorScheme) -> (text: Color, selected: Color, glass: Color?) {
        let dark = scheme == .dark
        guard showsWallpaper, let average, let clear = details?.plan.clear else { return (.primary, .accentLine, nil) }
        let background = dark ? RGBColor.black.over(average, opacity: clear.darkTint) : RGBColor.white.over(average, opacity: clear.lightTint)
        let selected = RGBColor(accent, dark: dark).readable(
            on: background, besides: usesWhiteText(scheme) ? .white : .black, contrast: AccentMatcher.minimumContrast
        )
        return (barText(scheme), Color(selected.uiColor), Color(background.uiColor).opacity(0.6))
    }

    /// The average colour of the wallpaper, measured once for each picture.
    private var average: RGBColor? {
        guard let frosted, let picture = frosted.cgImage else { return nil }
        if let measured, measured.source === frosted { return measured.colour }
        guard let pixels = Frosting.pixels(of: picture) else { return nil }
        let colour = FrostPlan.average(pixels)
        measured = (frosted, colour)
        return colour
    }

    @ObservationIgnored private var measured: (source: UIImage, colour: RGBColor)?

    /// Pages have a stronger tint, because the system draws the headings of their lists in grey.
    private static func pageTint(dark: Bool) -> Double { dark ? FrostPlan.darkPageTint : FrostPlan.lightPageTint }

    /// A card over the wallpaper. The places have a clearer wallpaper, so their cards are more solid.
    func card(_ depth: FrostDepth) -> Color {
        let (light, dark) = (cardColour(depth, dark: false), cardColour(depth, dark: true))
        return Color(UIColor { @Sendable traits in traits.userInterfaceStyle == .dark ? dark : light })
    }

    private func cardColour(_ depth: FrostDepth, dark: Bool) -> UIColor {
        let clear = depth == .place ? details?.plan.clear : nil
        let opacity = max((dark ? clear?.darkCardOpacity : clear?.lightCardOpacity) ?? FrostPlan.cardOpacity, increaseContrast ? 0.92 : 0)
        return (dark ? FrostPlan.darkCardColor.uiColor : .white).withAlphaComponent(opacity)
    }

    /// Plain deletes the picture, and the accent goes back to the last preset.
    func useWallpaper(_ on: Bool) {
        guard on != usesWallpaper else { return }
        usesWallpaper = on
        iconFollowsWallpaper = on
        guard !on else { return }
        matchesBackground = false
        updatesDaily = false
        removeImage()
        lookChanged()
    }

    /// Saves a new wallpaper: scales it to the screen, frosts it and matches the accent.
    func setWallpaper(_ data: Data) async throws {
        let level = frost
        let scale = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen.scale }.max() ?? 3
        let longest = max(windowSize.width, windowSize.height, 900) * scale
        let picture = try await Task.detached(priority: .userInitiated) { try WallpaperCopies(data, longestSide: longest, level: level) }.value
        try save(picture, updatedAt: .now)
    }

    /// Set AirTV Background, in Shortcuts. Match background stays on, and comes on when the shortcut is what switches the wallpaper on.
    /// A preset chosen while the wallpaper was on is kept.
    func setWallpaperFromShortcut(_ data: Data) async throws {
        try await setWallpaper(data)
        // The saved choices are read again, because the system can start AirTV for a shortcut before the device has first been unlocked,
        // when they can't be read yet.
        let wasOn = store.bool(forKey: Keys.wallpaper)
        let matches = store.bool(forKey: Keys.matches) || !wasOn
        let follows = !wasOn || (store.object(forKey: Keys.iconFollows) as? Bool ?? matches)
        if let saved = store.string(forKey: Keys.accent).flatMap(AccentPreset.init) { preset = saved }
        withAnimation(.easeInOut(duration: 0.3)) {
            usesWallpaper = true
            if matches { matchesBackground = true }
            iconFollowsWallpaper = follows
            lookChanged()
        }
    }

    func setFrost(_ level: FrostLevel) async throws {
        frost = level
        guard let data = try? Data(contentsOf: file("image")), let updatedAt else { return }
        let picture = try await Task.detached(priority: .userInitiated) { try WallpaperCopies(data, longestSide: nil, level: level) }.value
        // A newer choice may have been made while this one was being prepared.
        if frost == level { try save(picture, updatedAt: updatedAt) }
    }

    private func file(_ name: String) -> URL { directory.appending(path: name + ".jpg") }

    private func save(_ copies: WallpaperCopies, updatedAt: Date) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try copies.image.write(to: file("image"), options: .atomic)
        try copies.frosted.write(to: file("frosted"), options: .atomic)
        try copies.clear.write(to: file("clear"), options: .atomic)
        prepared = [:]
        withAnimation(.easeInOut(duration: 0.3)) {
            (image, frosted, clear) = (UIImage(data: copies.image), UIImage(data: copies.frosted), UIImage(data: copies.clear))
            details = Details(updatedAt: updatedAt, matched: copies.matched, plan: copies.plan)
            lookChanged()
        }
    }

    private func removeImage() {
        try? FileManager.default.removeItem(at: directory)
        (image, frosted, clear, details) = (nil, nil, nil, nil)
        prepared = [:]
    }

    // MARK: Daily update

    /// Whether a daily automation in Shortcuts has been set up, so that AirTV can say when it stops working.
    var updatesDaily: Bool {
        didSet {
            guard updatesDaily != oldValue else { return }
            store.set(updatesDaily, forKey: Keys.daily)
            dailySince = updatesDaily ? .now : nil
            store.set(dailySince, forKey: Keys.dailySince)
        }
    }

    private var dailySince: Date?

    /// The last update, when none has come for three days. Before the first one, it is when the option was switched on.
    var missedUpdatesSince: Date? {
        guard updatesDaily, usesWallpaper, let dailySince else { return nil }
        let last = max(updatedAt ?? dailySince, dailySince)
        return Date.now.timeIntervalSince(last) >= 3 * 24 * 60 * 60 ? last : nil
    }

    // MARK: The TV

    /// When the accent or the wallpaper last changed here, in milliseconds since 1970. The TV keeps the newest look of all paired devices.
    private(set) var changed: Double

    private func lookChanged() {
        updateColours()
        changed = (Date.now.timeIntervalSince1970 * 1000).rounded()
        store.set(changed, forKey: Keys.changed)
        updateIcon()
        TVModel.shared.sendLook()
    }

    /// The accent and a small still of the wallpaper as pages have it in dark mode. The TV draws no blur of its own.
    var forTV: Message.Look {
        let fill = RGBColor(accent, dark: true)
        return Message.Look(accent: fill.hex, onAccent: fill.textOnTop.hex, picture: tvPicture?.base64EncodedString() ?? "", art: showsTitleArt, changed: changed)
    }

    private var tvPicture: Data? {
        guard usesWallpaper, let picture = wallpaper(.page, dark: true) else { return nil }
        let size = CGSize(width: 640, height: 360)
        let scale = max(size.width / picture.size.width, size.height / picture.size.height)
        let drawn = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { _ in
            picture.draw(in: CGRect(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2, width: drawn.width, height: drawn.height))
        }
    }

    // MARK: A file with settings

    var known: (look: SettingsBackup.Look, picture: Data?) {
        (
            .init(
                accent: preset.rawValue, matchBackground: matchesBackground, iconFollowsWallpaper: iconFollowsWallpaper, frosting: frost.rawValue,
                titleArt: showsTitleArt, usesWallpaper: usesWallpaper
            ),
            usesWallpaper ? (try? Data(contentsOf: file("image"))) : nil
        )
    }

    /// Takes in the look of a file. A wallpaper that cannot be read is an error, and leaves everything as it was. Without the picture, this device
    /// keeps its own wallpaper.
    func restore(_ given: SettingsBackup.Look, picture: Data?) async throws {
        let (level, oldLevel) = (given.frosting.flatMap(FrostLevel.init) ?? frost, frost)
        if given.usesWallpaper == true, let picture {
            frost = level
            do { try await setWallpaper(picture) } catch {
                frost = oldLevel
                throw error
            }
            usesWallpaper = true
        } else {
            if given.usesWallpaper == false { useWallpaper(false) }
            if level != oldLevel { try await setFrost(level) }
        }
        if let accent = given.accent.flatMap(AccentPreset.init) {
            preset = accent
            store.set(accent.rawValue, forKey: Keys.accent)
        }
        matchesBackground = usesWallpaper && given.matchBackground ?? matchesBackground
        iconFollowsWallpaper = usesWallpaper && given.iconFollowsWallpaper ?? iconFollowsWallpaper
        if let art = given.titleArt { showsTitleArt = art }
        lookChanged()
    }

    /// Back to the first look, for Clear saved data and the tests.
    func reset() {
        usesWallpaper = false
        updatesDaily = false
        removeImage()
        frost = .standard
        showsTitleArt = true
        choose(.amber)
        changed = 0
        store.removeObject(forKey: Keys.changed)
    }

    #if DEBUG
    /// A made-up wallpaper, for the pictures that the tests take.
    func useSampleWallpaper() async {
        let size = CGSize(width: 900, height: 1950)
        let data = UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.9) { context in
            let colours = [UIColor(red: 0.07, green: 0.16, blue: 0.24, alpha: 1), UIColor(red: 0.1, green: 0.42, blue: 0.5, alpha: 1), UIColor(red: 0.9, green: 0.52, blue: 0.35, alpha: 1)]
            for band in 0..<13 {
                colours[band % 3].setFill()
                context.fill(CGRect(x: 0, y: band * 150, width: 900, height: 150))
                colours[(band + 1) % 3].setFill()
                context.cgContext.fillEllipse(in: CGRect(x: (band * 210) % 700, y: band * 150 - 60, width: 330, height: 260))
            }
        }
        try? await setWallpaperFromShortcut(data)
    }
    #endif
}

/// A wallpaper ready to use: scaled, frosted, and with its colours measured.
private struct WallpaperCopies: Sendable {
    var image: Data
    var frosted: Data
    var clear: Data
    var matched: MatchedAccent?
    var plan: FrostPlan

    /// `longestSide` is the most pixels to keep along the longer side, or nil to keep the picture as it is.
    init(_ data: Data, longestSide: Double?, level: FrostLevel) throws {
        // The blur hides all detail, so small copies are enough.
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let small = Frosting.scaled(source, to: 480), let medium = Frosting.scaled(source, to: 1200),
              let kept = longestSide.map({ Frosting.scaled(source, to: $0).flatMap { UIImage(cgImage: $0).jpegData(compressionQuality: 0.85) } }) ?? data,
              let frosted = Frosting.blurred(small, share: level.blurShare)?.jpegData(compressionQuality: 0.9),
              let clear = Frosting.blurred(medium, share: level.clearBlurShare)?.jpegData(compressionQuality: 0.9),
              let pixels = Frosting.pixels(of: small) else { throw CocoaError(.fileReadCorruptFile) }
        (image, self.frosted, self.clear) = (kept, frosted, clear)
        plan = FrostPlan(pixels: pixels, width: Frosting.sample, level: level)
        matched = AccentMatcher.accent(pixels: pixels, frost: plan)
    }
}
