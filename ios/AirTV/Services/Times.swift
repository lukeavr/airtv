import Foundation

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
