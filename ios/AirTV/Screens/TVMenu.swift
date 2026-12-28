import SwiftUI

/// Changes the TV that this device is connected to. It is among the buttons at the top right, once there is more than one TV to choose from.
struct TVMenu: View {
    /// Shows the TV's name, for the top of the remote.
    var showsName = false
    @Environment(Navigation.self) private var navigation: Navigation?
    private let tv = TVModel.shared

    var body: some View {
        if tv.allPaired.count > 1 {
            Menu {
                Section("Connected TV") {
                    ForEach(tv.allPaired) { one in
                        Toggle(isOn: Binding(get: { one.id == tv.paired?.id }, set: { _ in tv.choose(one.id) })) {
                            Label(one.name, systemImage: one.symbol)
                            if one.id == tv.main?.id { Text("Main TV") }
                        }
                    }
                }
                .disabled(tv.step != nil && tv.step != .stayedOff)
                if !showsName, let navigation {
                    Button("TV settings", systemImage: "slider.horizontal.3") {
                        navigation.section = .settings
                        navigation.path = [.settings(.tv)]
                    }
                }
            } label: {
                if showsName { name } else { Label("Connected TV", systemImage: tv.symbol) }
            }
            .accessibilityValue(tv.name)
        } else if showsName {
            name
        }
    }

    private var name: some View {
        HStack(spacing: 6) {
            Label(tv.isReconnecting ? "Reconnecting" : tv.name, systemImage: tv.symbol)
            if tv.allPaired.count > 1 { Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).accessibilityHidden(true) }
        }
    }
}
