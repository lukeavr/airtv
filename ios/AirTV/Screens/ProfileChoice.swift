import SwiftUI

/// A circle in the profile's colour, with its first letter, as on the TV.
struct Avatar: View {
    var profile: Profile
    var size = 36.0

    var body: some View {
        Text(profile.initial).font(.system(size: size * 0.48, weight: .bold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(colour, in: .circle)
            .accessibilityHidden(true)
    }

    private var colour: Color {
        guard profile.colour.count == 7, let value = Int(profile.colour.dropFirst(), radix: 16) else { return .gray }
        return Color(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

/// Links this device to one of the profiles on the TV in use, or to a new one.
struct ProfileChoice: View {
    /// Runs once the device is linked.
    var done: () -> Void = {}
    @State private var asksName = false
    @State private var name = ""
    /// The ID of the profile being chosen, or empty for a new one.
    @State private var choosing: String?
    @State private var problem: String?
    private let tv = TVModel.shared

    var body: some View {
        let profiles = tv.paired?.profiles ?? []
        Section {
            ForEach(profiles) { profile in
                Button {
                    if profile.id == tv.paired?.profile?.id { done() } else { choose(profile.id, nil) }
                } label: {
                    HStack(spacing: 14) {
                        Avatar(profile: profile)
                        Text(profile.name)
                        Spacer(minLength: 16)
                        if choosing == profile.id { ProgressView() } else if profile.id == tv.paired?.profile?.id { Image(systemName: "checkmark").foregroundStyle(Color.accentLine) }
                    }
                    .contentShape(.rect)
                }
                .accessibilityAddTraits(profile.id == tv.paired?.profile?.id ? .isSelected : [])
            }
            if profiles.count < Profile.most {
                Button {
                    name = ""
                    asksName = true
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "plus").frame(width: 36, height: 36)
                        Text("New profile")
                        Spacer(minLength: 16)
                        if choosing == "" { ProgressView() }
                    }
                    .contentShape(.rect)
                }
                .alert("New profile", isPresented: $asksName) {
                    TextField("Name", text: $name)
                    Button("Add") { choose(nil, name) }
                    Button("Cancel", role: .cancel) {}
                }
            }
        } header: {
            Text("Who uses this device?")
        } footer: {
            Text("Each profile on \(tv.name) has its own library, history, Trakt and addons. This device shares all of it with its profile, and brings along what it has now.")
        }
        .disabled(choosing != nil)
        if let problem { Section { Text(problem).foregroundStyle(.red) } }
    }

    private func choose(_ id: String?, _ name: String?) {
        guard choosing == nil else { return }
        (choosing, problem) = (id ?? "", nil)
        Task {
            do {
                try await tv.chooseProfile(id: id, name: name)
                done()
            } catch {
                problem = TVModel.explain(error, tv.name, isPlayingHere: false)
            }
            choosing = nil
        }
    }
}
