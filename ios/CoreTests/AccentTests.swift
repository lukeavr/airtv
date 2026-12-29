import Foundation
import Testing
@testable import AirTVCore

@Suite("Accent colour matched to the background")
struct AccentMatchTests {
    private func image(_ colors: [(RGBColor, Int)]) -> [RGBColor] {
        colors.flatMap { Array(repeating: $0.0, count: $0.1) }
    }

    @Test("The common, colourful part wins, and stands out in both modes")
    func matches() throws {
        let grey = RGBColor(red: 0.8, green: 0.8, blue: 0.8)
        let amber = RGBColor(red: 0.95, green: 0.55, blue: 0.2)
        let blue = RGBColor(red: 0.1, green: 0.3, blue: 0.9)
        let pixels = image([(grey, 2_400), (amber, 1_500), (blue, 196)])
        for level in FrostLevel.allCases {
            let frost = FrostPlan(pixels: pixels, width: 64, level: level)
            let accent = try #require(AccentMatcher.accent(pixels: pixels, frost: frost))
            #expect(accent.light.contrast(with: frost.lightCard) >= AccentMatcher.minimumContrast)
            #expect(accent.dark.contrast(with: frost.darkCard) >= AccentMatcher.minimumContrast)
            #expect(AccentPreset.nearest(to: accent.light) == .amber)
        }
    }

    @Test("An almost grey image gives no match, so Graphite is used")
    func grey() {
        let pixels = image([(RGBColor(red: 0.5, green: 0.5, blue: 0.51), 4_000), (RGBColor(red: 0.2, green: 0.21, blue: 0.2), 96)])
        #expect(AccentMatcher.accent(pixels: pixels, frost: FrostPlan(pixels: pixels, width: 64, level: .standard)) == nil)
    }

    @Test("Each preset is nearest to itself")
    func nearest() {
        for preset in AccentPreset.allCases {
            #expect(AccentPreset.nearest(to: preset.reference) == preset)
        }
    }

    @Test("The tint keeps text readable over black, white and strong colours")
    func frost() {
        for color in [RGBColor.black, .white, RGBColor(red: 0.9, green: 0.1, blue: 0.1), RGBColor(red: 0, green: 0, blue: 0.6)] {
            for level in FrostLevel.allCases {
                let plan = FrostPlan(pixels: image([(color, 4_096)]), width: 64, level: level)
                let light = RGBColor.white.over(color, opacity: plan.lightTint)
                let dark = RGBColor.black.over(color, opacity: plan.darkTint)
                #expect(RGBColor.black.contrast(with: light) >= 4.5)
                #expect(RGBColor.white.contrast(with: dark) >= 4.5)
            }
        }
    }

    @Test("Text on a fill of each preset can be read")
    func onTop() {
        for preset in AccentPreset.allCases {
            #expect(preset.reference.textOnTop.contrast(with: preset.reference) >= 3)
        }
        #expect(AccentPreset.amber.reference.textOnTop != .white && AccentPreset.indigo.reference.textOnTop == .white)
        #expect(AccentPreset.amber.reference.hex == "#FFB020")
    }
}

@Suite("The clear frosting on the main places")
struct ClearFrostTests {
    /// Half one colour and half another, in bands.
    private func image(_ first: RGBColor, _ second: RGBColor) -> [RGBColor] {
        (0..<4_096).map { ($0 / 64) % 16 < 8 ? first : second }
    }

    private static let grey = RGBColor(red: 0.45, green: 0.5, blue: 0.52)
    private static let night = RGBColor(red: 0.1, green: 0.16, blue: 0.22)
    private static let sea = RGBColor(red: 0.63, green: 0.7, blue: 0.72)
    private static let snow = RGBColor(red: 0.93, green: 0.95, blue: 0.97)

    @Test("A dark wallpaper gets white text in Light mode, and a light one black")
    func textColour() throws {
        #expect(try #require(FrostPlan(pixels: image(Self.night, Self.sea), width: 64, level: .standard).clear).whiteText)
        #expect(try !#require(FrostPlan(pixels: image(Self.snow, Self.sea), width: 64, level: .standard).clear).whiteText)
    }

    @Test("An accent beside white text is never darker than the wallpaper, and beside black text never lighter")
    func accentBesideText() {
        let orange = RGBColor(red: 0.95, green: 0.62, blue: 0.42), brown = RGBColor(red: 0.6, green: 0.3, blue: 0.1)
        for background in [orange, Self.night, Self.grey, Self.snow] {
            for accent in [orange, brown, Self.sea] {
                let light = accent.readable(on: background, besides: .white), dark = accent.readable(on: background, besides: .black)
                #expect(light == .white || light.luminance > background.luminance && light.contrast(with: background) >= 4.5)
                #expect(dark == .black || dark.luminance < background.luminance && dark.contrast(with: background) >= 4.5)
            }
        }
    }

    @Test("Text stays readable on a filter, with the accent over it", arguments: FrostLevel.allCases)
    func filter(level: FrostLevel) throws {
        for (a, b) in [(Self.night, Self.sea), (Self.snow, Self.sea), (Self.night, Self.snow), (Self.grey, Self.grey), (.black, .white)] {
            let pixels = image(a, b)
            let plan = FrostPlan(pixels: pixels, width: 64, level: level)
            guard let accent = AccentMatcher.accent(pixels: pixels, frost: plan) else { continue }
            let light = accent.light.over(plan.lightCard, opacity: FrostPlan.doneTint)
            #expect(RGBColor.black.contrast(with: light) >= 4.5)
            #expect(accent.light.readable(on: light, besides: .black).contrast(with: light) >= 4.45)
            let dark = accent.dark.over(plan.darkCard, opacity: FrostPlan.doneTint)
            #expect(RGBColor.white.contrast(with: dark) >= 4.5)
            #expect(accent.dark.readable(on: dark, besides: .white).contrast(with: dark) >= 4.45)
        }
    }

    @Test("A large title stays readable on the top bar, with any accent over it, on every part", arguments: FrostLevel.allCases)
    func topBar(level: FrostLevel) throws {
        for (a, b) in [(Self.night, Self.sea), (Self.snow, Self.sea), (Self.night, Self.snow), (Self.grey, Self.grey), (.black, .white)] {
            let clear = try #require(FrostPlan(pixels: image(a, b), width: 64, level: level).clear)
            for part in [a, b] {
                let light = RGBColor.white.over(.white.over(part, opacity: clear.lightTint), opacity: clear.lightCardOpacity)
                let dark = FrostPlan.darkCardColor.over(.black.over(part, opacity: clear.darkTint), opacity: clear.darkCardOpacity)
                for accent in AccentPreset.allCases.map(\.reference) {
                    #expect(RGBColor.black.contrast(with: accent.over(light, opacity: FrostPlan.doneTint)) >= 3)
                    #expect(RGBColor.white.contrast(with: accent.over(dark, opacity: FrostPlan.doneTint)) >= 3)
                }
            }
        }
    }

    @Test("White text is readable on the frosting of the filters and the top bar in Light mode, over a dark wallpaper", arguments: FrostLevel.allCases)
    func whiteText(level: FrostLevel) throws {
        let dusk = RGBColor(red: 0.42, green: 0.4, blue: 0.45)
        for wallpaper in [RGBColor.black, Self.night, dusk] {
            let plan = FrostPlan(pixels: image(wallpaper, wallpaper), width: 64, level: level)
            let clear = try #require(plan.clear)
            #expect(clear.whiteText)
            let settings = RGBColor.white.over(wallpaper, opacity: plan.lightTint)
            let backgrounds = [RGBColor.white.over(wallpaper, opacity: clear.lightTint), settings, RGBColor.white.over(settings, opacity: 0.35)]
            for background in backgrounds {
                for accent in AccentPreset.allCases.map(\.reference) {
                    for least in [WhiteTextFrosting.contrast, FrostPlan.textContrast] {
                        let frosting = WhiteTextFrosting(over: background, card: clear.lightCardOpacity, accent: accent, contrast: least)
                        #expect(RGBColor.white.contrast(with: frosting.result(over: background)) >= least)
                        #expect(frosting.card >= 0 && frosting.card <= clear.lightCardOpacity)
                    }
                }
            }
        }
    }

    @Test("The lists of streams and files are lighter than their title bar, and their text stays readable", arguments: FrostLevel.allCases)
    func sheet(level: FrostLevel) throws {
        for (a, b) in [(Self.night, Self.sea), (Self.snow, Self.sea), (Self.night, Self.snow), (.black, .white)] {
            let pixels = image(a, b)
            let plan = FrostPlan(pixels: pixels, width: 64, level: level)
            guard let accent = AccentMatcher.accent(pixels: pixels, frost: plan) else { continue }
            let dark = RGBColor.black.over(plan.darkBackground, opacity: FrostPlan.darkPageTint)
            let darkBar = accent.dark.over(FrostPlan.darkCardColor.over(dark, opacity: FrostPlan.cardOpacity), opacity: FrostPlan.doneTint)
            let darkSheet = RGBColor.white.over(darkBar, opacity: FrostPlan.darkSheetLift)
            #expect(darkSheet.luminance > darkBar.luminance)
            #expect(RGBColor.white.contrast(with: darkSheet) >= 4.4)
            let light = RGBColor.white.over(plan.lightBackground, opacity: FrostPlan.lightPageTint)
            let lightBar = accent.light.over(.white.over(light, opacity: FrostPlan.cardOpacity), opacity: FrostPlan.doneTint)
            #expect(RGBColor.black.contrast(with: .white.over(lightBar, opacity: FrostPlan.lightSheetLift)) >= 4.5)
        }
    }

    @Test("The matched accent also stands out on the cards of the main places")
    func accent() throws {
        let orange = RGBColor(red: 0.95, green: 0.55, blue: 0.2)
        for other in [Self.night, Self.snow] {
            let pixels = image(orange, other)
            let plan = FrostPlan(pixels: pixels, width: 64, level: .standard)
            let clear = try #require(plan.clear), accent = try #require(AccentMatcher.accent(pixels: pixels, frost: plan))
            for part in [orange, other] {
                let light = RGBColor.white.over(.white.over(part, opacity: clear.lightTint), opacity: clear.lightCardOpacity)
                #expect(accent.light.contrast(with: light) >= AccentMatcher.minimumContrast - 0.1)
                let dark = FrostPlan.darkCardColor.over(.black.over(part, opacity: clear.darkTint), opacity: clear.darkCardOpacity)
                #expect(accent.dark.contrast(with: dark) >= AccentMatcher.minimumContrast - 0.1)
            }
        }
    }

    @Test("The main places always have the lightest frosting")
    func order() throws {
        for level in FrostLevel.allCases {
            let plan = FrostPlan(pixels: image(Self.night, Self.sea), width: 64, level: level)
            let clear = try #require(plan.clear)
            #expect(clear.lightTint < plan.lightTint && clear.darkTint <= plan.darkTint)
            #expect(level.clearBlurShare < level.blurShare)
        }
    }
}
