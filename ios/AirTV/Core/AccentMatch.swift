import Foundation

/// A colour in sRGB, each part from 0 to 1.
struct RGBColor: Sendable, Hashable, Codable {
    var red: Double
    var green: Double
    var blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    static let white = RGBColor(red: 1, green: 1, blue: 1)
    static let black = RGBColor(red: 0, green: 0, blue: 0)

    private static func linear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private static func encoded(_ value: Double) -> Double {
        let v = min(max(value, 0), 1)
        return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
    }

    /// Text and symbols on a fill of this colour: white, unless that is hard to read there.
    var textOnTop: RGBColor { RGBColor.white.contrast(with: self) >= 3 ? .white : RGBColor(red: 0.114, green: 0.078, blue: 0) }

    /// Such as `#FFB020`, for the TV.
    var hex: String {
        "#" + [red, green, blue].map { String(format: "%02X", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
    }

    /// Relative luminance, as WCAG defines it.
    var luminance: Double {
        0.2126 * Self.linear(red) + 0.7152 * Self.linear(green) + 0.0722 * Self.linear(blue)
    }

    /// The contrast ratio with another colour, from 1 to 21.
    func contrast(with other: RGBColor) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// This colour, made just dark enough (or light enough, on a dark background) for small text on
    /// `background`. A colour that is already readable is returned unchanged.
    ///
    /// - Parameter text: The colour of the other text there, black or white. This colour then goes the same
    ///   way, and is `text` itself where no shade of it is readable. Nil for whichever is easier to read.
    func readable(on background: RGBColor, besides text: RGBColor? = nil, contrast least: Double = 4.5) -> RGBColor {
        let easier: RGBColor = RGBColor.black.contrast(with: background) >= RGBColor.white.contrast(with: background) ? .black : .white
        let end = text ?? easier
        let darker = end.luminance < 0.5
        func isReadable(_ colour: RGBColor) -> Bool {
            let isOnItsSide = text == nil || (colour.luminance < background.luminance) == darker
            return isOnItsSide && colour.contrast(with: background) >= least
        }
        guard !isReadable(self) else { return self }
        let own = oklch
        var lightness = own.lightness
        while lightness > 0 && lightness < 1 {
            lightness += darker ? -0.01 : 0.01
            let colour = RGBColor(lightness: min(max(lightness, 0), 1), chroma: own.chroma, hue: own.hue)
            if isReadable(colour) { return colour }
        }
        return end
    }

    /// This colour drawn over `background` at `opacity`.
    func over(_ background: RGBColor, opacity: Double) -> RGBColor {
        RGBColor(
            red: red * opacity + background.red * (1 - opacity),
            green: green * opacity + background.green * (1 - opacity),
            blue: blue * opacity + background.blue * (1 - opacity)
        )
    }

    /// Lightness, chroma (colour strength) and hue in radians, in the OKLCH colour space, where
    /// equal steps look equal.
    var oklch: (lightness: Double, chroma: Double, hue: Double) {
        let r = Self.linear(red), g = Self.linear(green), b = Self.linear(blue)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        return (lightness, (a * a + bb * bb).squareRoot(), atan2(bb, a))
    }

    /// The sRGB colour for an OKLCH one. Colours too strong for the screen are weakened until they
    /// fit, keeping their hue.
    init(lightness: Double, chroma: Double, hue: Double) {
        var c = chroma
        while true {
            let a = c * cos(hue), bb = c * sin(hue)
            let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * bb, 3)
            let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * bb, 3)
            let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * bb, 3)
            let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
            let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
            let b = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
            let fits = [r, g, b].allSatisfy { $0 >= -0.0005 && $0 <= 1.0005 }
            if fits || c <= 0.001 {
                self.init(red: Self.encoded(r), green: Self.encoded(g), blue: Self.encoded(b))
                return
            }
            c -= 0.004
        }
    }
}

/// The eight preset accent colours.
enum AccentPreset: String, Sendable, Hashable, Codable, CaseIterable {
    case amber, teal, blue, indigo, purple, pink, green, graphite

    /// The colour used to compare hues.
    var reference: RGBColor {
        switch self {
        case .amber: return RGBColor(red: 1, green: 0.69, blue: 0.125)
        case .teal: return RGBColor(red: 0, green: 0.588, blue: 0.533)
        case .blue: return RGBColor(red: 0, green: 0.533, blue: 1)
        case .indigo: return RGBColor(red: 0.380, green: 0.333, blue: 0.961)
        case .purple: return RGBColor(red: 0.796, green: 0.188, blue: 0.878)
        case .pink: return RGBColor(red: 1, green: 0.176, blue: 0.333)
        case .green: return RGBColor(red: 0.204, green: 0.780, blue: 0.349)
        case .graphite: return RGBColor(red: 0.557, green: 0.557, blue: 0.576)
        }
    }

    /// The preset closest in hue, for the app icon. A grey gives Graphite.
    static func nearest(to color: RGBColor) -> AccentPreset {
        let target = color.oklch
        guard target.chroma >= AccentMatcher.greyChroma else { return .graphite }
        func distance(_ preset: AccentPreset) -> Double {
            let difference = abs(preset.reference.oklch.hue - target.hue)
            return min(difference, 2 * .pi - difference)
        }
        return allCases.filter { $0 != .graphite }.min { distance($0) < distance($1) } ?? .amber
    }
}

/// An accent colour taken from the background image, in a version for Light and one for Dark mode.
struct MatchedAccent: Sendable, Hashable, Codable {
    var light: RGBColor
    var dark: RGBColor
}

/// Picks an accent colour from an image.
enum AccentMatcher {
    /// Below this colour strength a colour reads as grey.
    static let greyChroma = 0.035
    static let clusterCount = 5
    /// Lines, ticks and symbols need at least this contrast with the cards.
    static let minimumContrast = 3.0

    /// The accent for an image, or nil when the image is almost grey, which gives Graphite.
    ///
    /// The colours are grouped into five clusters, and the one with the largest share of the image
    /// multiplied by its colour strength is chosen. Its lightness is then adjusted so it stands out
    /// from the frosted cards in each mode.
    static func accent(pixels: [RGBColor], frost: FrostPlan) -> MatchedAccent? {
        guard let color = dominant(pixels) else { return nil }
        return MatchedAccent(
            light: adjusted(color, against: frost.lightCard, step: -0.01),
            dark: adjusted(color, against: frost.darkCard, step: 0.01)
        )
    }

    /// The colour of the most common colourful cluster, or nil for an almost grey image.
    static func dominant(_ pixels: [RGBColor]) -> RGBColor? {
        guard !pixels.isEmpty else { return nil }
        typealias Point = SIMD3<Double>
        let points = pixels.map { pixel -> Point in
            let c = pixel.oklch
            // Lightness counts for less, so light and dark parts of one colour stay together.
            return Point(c.lightness * 0.5, c.chroma * cos(c.hue), c.chroma * sin(c.hue))
        }
        func distance(_ a: Point, _ b: Point) -> Double {
            let d = a - b
            return (d * d).sum()
        }

        // Start from colours far apart from each other, so the result is the same every time.
        var centres = [points.reduce(Point.zero, +) / Double(points.count)]
        while centres.count < clusterCount {
            let farthest = points.max { a, b in
                (centres.map { distance(a, $0) }.min() ?? 0) < (centres.map { distance(b, $0) }.min() ?? 0)
            }
            centres.append(farthest ?? centres[0])
        }
        var sums = [Point](repeating: .zero, count: clusterCount)
        var sizes = [Int](repeating: 0, count: clusterCount)
        for _ in 0..<12 {
            sums = [Point](repeating: .zero, count: clusterCount)
            sizes = [Int](repeating: 0, count: clusterCount)
            for point in points {
                var nearest = 0
                var best = Double.infinity
                for (index, centre) in centres.enumerated() {
                    let d = distance(point, centre)
                    if d < best { best = d; nearest = index }
                }
                sums[nearest] += point
                sizes[nearest] += 1
            }
            for index in centres.indices where sizes[index] > 0 {
                centres[index] = sums[index] / Double(sizes[index])
            }
        }

        func chroma(_ centre: Point) -> Double { (centre.y * centre.y + centre.z * centre.z).squareRoot() }
        guard let winner = centres.indices.max(by: {
            Double(sizes[$0]) * chroma(centres[$0]) < Double(sizes[$1]) * chroma(centres[$1])
        }), chroma(centres[winner]) >= greyChroma else { return nil }
        let centre = centres[winner]
        return RGBColor(lightness: centre.x * 2, chroma: chroma(centre), hue: atan2(centre.z, centre.y))
    }

    /// Makes the colour darker (Light mode) or lighter (Dark mode) until it stands out from the card.
    static func adjusted(_ color: RGBColor, against card: RGBColor, step: Double) -> RGBColor {
        let base = color.oklch
        // A weak colour is strengthened a little, so it still reads as a colour in thin lines.
        let chroma = max(base.chroma, 0.09)
        var lightness = min(max(base.lightness, 0.45), 0.8)
        var result = RGBColor(lightness: lightness, chroma: chroma, hue: base.hue)
        while result.contrast(with: card) < minimumContrast, lightness > 0.05, lightness < 0.99 {
            lightness += step
            result = RGBColor(lightness: lightness, chroma: chroma, hue: base.hue)
        }
        return result
    }
}

/// How strongly the background image is frosted.
enum FrostLevel: String, Sendable, Hashable, Codable, CaseIterable {
    case light, standard, strong

    /// The least tint laid over the blurred image.
    var baseTint: Double {
        switch self {
        case .light: return 0.25
        case .standard: return 0.4
        case .strong: return 0.6
        }
    }

    /// The blur, as a share of the image's shorter side.
    var blurShare: Double {
        switch self {
        case .light: return 0.05
        case .standard: return 0.09
        case .strong: return 0.14
        }
    }
}

extension FrostLevel {
    /// The tint of the clear frosting on the main places, which looks like the panel of an open app folder.
    var clearTint: Double {
        switch self {
        case .light: return 0.06
        case .standard: return 0.1
        case .strong: return 0.18
        }
    }

    /// The blur of the clear frosting, as a share of the image's shorter side.
    var clearBlurShare: Double {
        switch self {
        case .light: return 0.006
        case .standard: return 0.01
        case .strong: return 0.02
        }
    }
}

/// The clear frosting behind the main places and how text stays readable on it.
///
/// The image is hardly blurred, so its light and dark parts stay. The frosting isn't made stronger for the
/// sake of the text. Instead the text is white or black, whichever is easier to read, and the cards become
/// a little more solid.
struct ClearFrost: Sendable, Hashable, Codable {
    /// White over the image in Light mode, black in Dark mode.
    var lightTint: Double
    var darkTint: Double
    /// Whether text that sits on the wallpaper is white in Light mode too, as on the Home Screen. In Dark
    /// mode it always is.
    var whiteText: Bool
    /// The opacity of the cards.
    var lightCardOpacity: Double
    var darkCardOpacity: Double

    /// The strength of small text on the wallpaper.
    static let textOpacity = 0.9
    /// An image lighter than this on average gets black text in Light mode. Around here black and white are
    /// equally easy to read.
    static let lightestForWhiteText = 0.2

    /// - Parameters:
    ///   - plan: The stronger frosting of Settings. The accent and the text on cards are
    ///     chosen for its cards, so the cards on the main places are made at least as light, or as dark, as those.
    init(pixels: [RGBColor], width: Int, level: FrostLevel, plan: FrostPlan) {
        // Smaller parts than for the strong blur, because this one leaves more of the image.
        let blocks = FrostPlan.blocks(pixels, width: width, across: 32)
        let darkest = blocks.min { $0.luminance < $1.luminance } ?? .white
        let lightest = blocks.max { $0.luminance < $1.luminance } ?? .black
        let usual = FrostPlan.average(blocks)

        whiteText = usual.luminance < Self.lightestForWhiteText
        lightTint = level.clearTint
        // Dark mode dims a light wallpaper, so that white text suits it.
        var dim = level.clearTint
        while dim < plan.darkTint, RGBColor.white.contrast(with: RGBColor.black.over(usual, opacity: dim)) < FrostPlan.textContrast { dim += 0.01 }
        darkTint = min(dim, max(plan.darkTint, level.clearTint))

        let hardLight = RGBColor.white.over(darkest, opacity: lightTint), hardDark = RGBColor.black.over(lightest, opacity: darkTint)
        lightCardOpacity = Self.opacity { RGBColor.white.over(hardLight, opacity: $0).luminance >= plan.lightCard.luminance }
        darkCardOpacity = Self.opacity { FrostPlan.darkCardColor.over(hardDark, opacity: $0).luminance <= plan.darkCard.luminance }
    }

    private static func opacity(_ isEnough: (Double) -> Bool) -> Double {
        var opacity = FrostPlan.cardOpacity
        while opacity < 0.96, !isEnough(opacity) { opacity += 0.01 }
        return opacity
    }
}

/// The frosting of the filters and of the top bar where their text is white in Light mode, as over a dark wallpaper.
///
/// It stays as light as white text allows: the white of the card gives way first, and only then the accent gets stronger.
struct WhiteTextFrosting: Sendable, Hashable {
    /// The opacity of the white card.
    var card: Double
    var tint: RGBColor
    var tintOpacity = FrostPlan.doneTint

    /// The least contrast for a title and for the medium weight of the filters.
    static let contrast = 3.0

    /// - Parameters:
    ///   - background: The average of the tinted wallpaper there.
    ///   - card: The opacity that the card has under black text.
    init(over background: RGBColor, card: Double, accent: RGBColor, contrast least: Double = WhiteTextFrosting.contrast) {
        (self.card, tint) = (card, accent)
        while self.card > 0, !isReadable(over: background, least) { self.card = max(0, self.card - 0.01) }
        guard !isReadable(over: background, least) else { return }
        tint = accent.readable(on: .white, besides: .black, contrast: least + 1.5)
        while tintOpacity < 1, !isReadable(over: background, least) { tintOpacity = min(1, tintOpacity + 0.01) }
    }

    /// What it looks like over `background`.
    func result(over background: RGBColor) -> RGBColor { tint.over(.white.over(background, opacity: card), opacity: tintOpacity) }

    private func isReadable(over background: RGBColor, _ least: Double) -> Bool { RGBColor.white.contrast(with: result(over: background)) >= least }
}

/// The tint over the frosted image: white in Light mode and black in Dark mode, just strong enough
/// to keep text readable over the image's hardest part.
struct FrostPlan: Sendable, Hashable, Codable {
    var lightTint: Double
    var darkTint: Double
    /// The darkest card in Light mode and the lightest card in Dark mode, which the matched accent
    /// has to stand out from.
    var lightCard: RGBColor
    var darkCard: RGBColor
    /// The clearer frosting behind the main places.
    var clear: ClearFrost?

    /// The least contrast for text over the frosted image. Secondary text is drawn at three quarters
    /// strength over it, instead of iOS's paler grey, and has to reach this too.
    static let textContrast = 4.5
    static let secondaryOpacity = 0.75
    /// The opacity of the cards laid over the frosted image.
    static let cardOpacity = 0.55
    /// How solid the top bar of the Apple TV is, as a share of a card.
    static let barShare = 0.7
    /// The opacity of the accent laid over the card of a filter, and over the top bar of the iPhone and iPad.
    static let doneTint = 0.3
    /// The extra black or white tint of opened pages and sheets.
    static let darkPageTint = 0.25
    static let lightPageTint = 0.35
    /// White over the frosting of the lists of streams and files, which makes them a little lighter than their title bar.
    static let darkSheetLift = 0.05
    static let lightSheetLift = 0.12
    /// The colour of a card in Dark mode before it is laid over the image.
    static let darkCardColor = RGBColor(red: 0.17, green: 0.17, blue: 0.18)

    /// - Parameters:
    ///   - pixels: The image shrunk to `width` pixels across, row by row.
    init(pixels: [RGBColor], width: Int, level: FrostLevel) {
        let blocks = Self.blocks(pixels, width: width, across: 8)
        let darkest = blocks.min { $0.luminance < $1.luminance } ?? .white
        let lightest = blocks.max { $0.luminance < $1.luminance } ?? .black
        lightTint = Self.tint(.white, over: darkest, text: .black, from: level.baseTint)
        darkTint = Self.tint(.black, over: lightest, text: .white, from: level.baseTint)
        lightCard = RGBColor.white.over(RGBColor.white.over(darkest, opacity: lightTint), opacity: Self.cardOpacity)
        darkCard = Self.darkCardColor.over(RGBColor.black.over(lightest, opacity: darkTint), opacity: Self.cardOpacity)
        clear = nil
        clear = ClearFrost(pixels: pixels, width: width, level: level, plan: self)
    }

    /// The hardest part of the tinted image to read dark text on in Light mode, and light text on in
    /// Dark mode: what the cards are laid over.
    var lightBackground: RGBColor { Self.under(lightCard, card: .white) }
    var darkBackground: RGBColor { Self.under(darkCard, card: Self.darkCardColor) }

    private static func under(_ result: RGBColor, card: RGBColor) -> RGBColor {
        func part(_ value: Double, _ card: Double) -> Double {
            min(max((value - card * cardOpacity) / (1 - cardOpacity), 0), 1)
        }
        return RGBColor(red: part(result.red, card.red), green: part(result.green, card.green), blue: part(result.blue, card.blue))
    }

    private static func tint(_ tint: RGBColor, over image: RGBColor, text: RGBColor, from base: Double) -> Double {
        var opacity = base
        while opacity < 0.96 {
            let background = tint.over(image, opacity: opacity)
            if text.over(background, opacity: secondaryOpacity).contrast(with: background) >= textContrast {
                return opacity
            }
            opacity += 0.01
        }
        return opacity
    }

    static func average(_ colours: [RGBColor]) -> RGBColor {
        let sum = colours.reduce(into: SIMD3<Double>.zero) { $0 += SIMD3($1.red, $1.green, $1.blue) } / Double(max(colours.count, 1))
        return RGBColor(red: sum.x, green: sum.y, blue: sum.z)
    }

    /// Averages the image in a grid. 8 × 8 is about what the strong blur leaves.
    static func blocks(_ pixels: [RGBColor], width: Int, across: Int) -> [RGBColor] {
        guard width > 0, pixels.count >= width else { return pixels }
        let height = pixels.count / width
        let columns = min(across, width), rows = min(across, height)
        return (0..<rows).flatMap { row in
            (0..<columns).map { column -> RGBColor in
                var sum = SIMD3<Double>.zero
                var count = 0.0
                for y in (row * height / rows)..<((row + 1) * height / rows) {
                    for x in (column * width / columns)..<((column + 1) * width / columns) {
                        let pixel = pixels[y * width + x]
                        sum += SIMD3(pixel.red, pixel.green, pixel.blue)
                        count += 1
                    }
                }
                sum /= max(count, 1)
                return RGBColor(red: sum.x, green: sum.y, blue: sum.z)
            }
        }
    }
}
