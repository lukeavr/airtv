import SwiftUI

/// Stands in for Liquid Glass, which came with iOS 26.
struct Glass {
    fileprivate var isClear = false
    fileprivate var tint: Color?

    static let regular = Glass()
    /// For controls over a video.
    static let clear = Glass(isClear: true)

    func interactive(_ isOn: Bool = true) -> Glass { self }

    func tint(_ colour: Color?) -> Glass {
        var new = self
        new.tint = colour
        return new
    }
}

private struct GlassBackground<S: Shape>: View {
    var glass: Glass
    var shape: S

    var body: some View {
        // Blurring a moving video again for every picture is too much for an old iPad, so clear glass is only dark.
        ZStack {
            if glass.isClear { shape.fill(Color.black.opacity(0.45)) } else { shape.fill(.regularMaterial) }
            if let tint = glass.tint { shape.fill(tint) }
            shape.stroke(Color.white.opacity(0.18), lineWidth: 0.5)
        }
    }
}

extension View {
    func glassEffect(_ glass: Glass, in shape: some Shape) -> some View { background { GlassBackground(glass: glass, shape: shape) } }
}

struct GlassEffectContainer<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { content }
}

struct GlassLikeButtonStyle: ButtonStyle {
    enum Kind { case regular, clear, prominent }

    var kind: Kind

    func makeBody(configuration: Configuration) -> some View { Look(kind: kind, configuration: configuration) }

    private struct Look: View {
        var kind: Kind
        var configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var size

        var body: some View {
            configuration.label
                .padding(.horizontal, isLarge ? 20 : 14)
                .padding(.vertical, isLarge ? 14 : 8)
                .background {
                    if kind == .prominent { Capsule().fill(.tint) } else { GlassBackground(glass: kind == .clear ? .clear : .regular, shape: Capsule()) }
                }
                .contentShape(Capsule())
                .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
        }

        private var isLarge: Bool { size == .large }
    }
}

extension ButtonStyle where Self == GlassLikeButtonStyle {
    static var glass: GlassLikeButtonStyle { .init(kind: .regular) }
    static var glassProminent: GlassLikeButtonStyle { .init(kind: .prominent) }
    static func glass(_ glass: Glass) -> GlassLikeButtonStyle { .init(kind: glass.isClear ? .clear : .regular) }
}
