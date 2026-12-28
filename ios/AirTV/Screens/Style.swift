import SwiftUI

extension View {
    /// Keeps a screen dark in light mode too, with everything that opens from it. When off, it follows the device.
    func darkened(_ isDark: Bool = true) -> some View {
        // The first covers the menus and questions that the system draws, the second the views themselves.
        preferredColorScheme(isDark ? .dark : nil)
            .transformEnvironment(\.colorScheme) { if isDark { $0 = .dark } }
    }

    /// The look that the lists of streams and of TorBox files share. The colour is set in full, because a sheet can take over white text from the
    /// page that opened it.
    func pickerPage() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(Color.primary).pageBackground()
    }

    /// A half sheet that can be pulled up, or a form in the middle of an iPad.
    func pickerSheet() -> some View { presentationDetents([.medium, .large]).presentationSizing(.form) }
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
    /// Darkens a picture, with a tick in the accent colour with a black border in its corner.
    func watchedMark(_ isWatched: Bool) -> some View {
        overlay {
            if isWatched {
                ZStack(alignment: .topTrailing) {
                    Color.black.opacity(0.6)
                    ZStack {
                        Tick().stroke(.black, style: .init(lineWidth: 9, lineCap: .round, lineJoin: .round))
                        Tick().stroke(Color.accentFill, style: .init(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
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
                    Capsule().fill(Color.accentLine).frame(width: space.size.width * share)
                }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}
