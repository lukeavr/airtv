import SwiftUI

/// The quality of what plays on the TV or on another iPhone or iPad. It is not there when that has no qualities to choose from.
struct QualityMenu: View {
    let source: any PlaybackSource

    var body: some View {
        if let quality = source.state?.quality {
            QualityPicker(names: quality.names, now: quality.now) { source.control("quality", .text($0)) }
        }
    }
}

/// The button and its list, for every remote. The names are shown as they are, such as "1080p60" or "Auto".
struct QualityPicker: View {
    var names: [String]
    var now: String
    var choose: (String) -> Void

    var body: some View {
        if !names.isEmpty {
            Menu {
                Picker("Quality", selection: Binding(get: { now }, set: choose)) {
                    ForEach(names, id: \.self) { Text($0).tag($0) }
                }
            } label: {
                Label("Quality", systemImage: "gearshape")
            }
            .accessibilityLabel("Quality")
            .accessibilityValue(now)
            .frame(width: 48, height: 48)
            .contentShape(.rect)
        }
    }
}
