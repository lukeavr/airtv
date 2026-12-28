import SwiftUI

extension Color {
    static let amber = Color(red: 1, green: 0.69, blue: 0.125)
    /// Darker on a light background, so that thin lines stay easy to see.
    static let amberLine = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0.69, blue: 0.125, alpha: 1)
            : UIColor(red: 0.74, green: 0.45, blue: 0, alpha: 1)
    })
    /// Text and symbols on amber.
    static let onAmber = Color(red: 0.114, green: 0.078, blue: 0)
    /// Behind the lists of streams and of TorBox files: black in dark mode.
    static let listSheet = Color(UIColor { traits in traits.userInterfaceStyle == .dark ? .black : .systemGroupedBackground })
}

extension View {
    /// Keeps a screen dark in light mode too, with everything that opens from it. When off, it follows the device.
    func darkened(_ isDark: Bool = true) -> some View {
        // The first covers the menus and questions that the system draws, the second the views themselves.
        preferredColorScheme(isDark ? .dark : nil)
            .transformEnvironment(\.colorScheme) { if isDark { $0 = .dark } }
    }

    /// The look that the lists of streams and of TorBox files share. The colour is set in full, because a sheet can
    /// take over white text from the page that opened it.
    func listSheetStyle() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(Color.primary).background(Color.listSheet)
    }
}

/// 1:02:03 or 2:03.
func clock(_ time: Double) -> String {
    let whole = Int(max(0, time))
    return Duration.seconds(whole).formatted(.time(pattern: whole >= 3600 ? .hourMinuteSecond : .minuteSecond))
}

/// 1 h 05 min left.
func timeLeft(_ time: Double) -> String {
    let minutes = max(1, Int((time / 60).rounded()))
    return minutes < 60 ? "\(minutes) min left" : "\(minutes / 60) h \(String(format: "%02d", minutes % 60)) min left"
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
    /// Darkens a picture, with an amber tick with a black border in its corner.
    func watchedMark(_ isWatched: Bool) -> some View {
        overlay {
            if isWatched {
                ZStack(alignment: .topTrailing) {
                    Color.black.opacity(0.6)
                    ZStack {
                        Tick().stroke(.black, style: .init(lineWidth: 9, lineCap: .round, lineJoin: .round))
                        Tick().stroke(Color.amber, style: .init(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
                    }
                    .frame(width: 24, height: 18)
                    .padding(14)
                }
                .accessibilityElement()
                .accessibilityLabel("Watched")
            }
        }
    }
}

/// How much of a video has been watched.
struct ProgressLine: View {
    var share: Double

    var body: some View {
        GeometryReader { space in
            Capsule().fill(.quaternary)
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.amberLine).frame(width: space.size.width * share)
                }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}
