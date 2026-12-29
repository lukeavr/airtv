import SwiftUI

/// The question who is watching, or the page where profiles are made, renamed and removed. They take the place of the other pages.
enum People { case who, list }

/// A circle in the profile's colour, with its first letter, or its number while it has no name of its own.
struct Avatar: View {
    var profile: Profile
    var size = 66.0

    var body: some View {
        Text(profile.initial).font(.system(size: size * 0.48, weight: .bold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Appearance.colour(profile.colour) ?? .gray, in: .circle)
            .accessibilityHidden(true)
    }
}

/// Shows whose library this is, at the top of the main pages, and opens the profiles.
struct ProfileButton: View {
    @Environment(TVNavigation.self) private var navigation
    private let hub = TVModel.shared

    var body: some View {
        if let profile = hub.active {
            Button { navigation.people = .list } label: { Avatar(profile: profile) }
                .buttonStyle(CircleButton())
                .accessibilityLabel("Profiles, \(profile.name)")
        }
    }
}

/// A picture with a ring around it while it has the focus.
private struct CircleButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration) }

    private struct Look: View {
        @Environment(\.isFocused) private var isFocused
        var configuration: Configuration

        var body: some View {
            configuration.label
                .overlay { if isFocused { Circle().inset(by: -Measure.ring).stroke(Color.chosen, lineWidth: Measure.ring) } }
                .scaleEffect(configuration.isPressed ? 0.94 : 1)
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}

struct PeopleScreen: View {
    @Environment(TVNavigation.self) private var navigation
    var start: People

    private enum Step: Equatable { case start, new, rename(Profile), remove(Profile) }
    @State private var step = Step.start
    @State private var name = ""
    @FocusState private var chosen: String?
    private let hub = TVModel.shared

    var body: some View {
        Group {
            switch step {
            case .start: if start == .who { who } else { list }
            case .new: naming("New profile") {
                // Whoever makes a profile wants to use it.
                if let new = hub.addProfile(name) { choose(new) } else { step = .start }
            }
            case .rename(let profile): naming("Rename profile") {
                hub.renameProfile(profile.id, name)
                step = .start
            }
            case .remove(let profile): removing(profile)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Wallpaper() }
        // A device can change the profiles meanwhile.
        .onChange(of: hub.profiles) { _, all in
            switch step {
            case .rename(let profile), .remove(let profile): if !all.contains(where: { $0.id == profile.id }) { step = .start }
            case .start, .new: break
            }
        }
    }

    private func choose(_ profile: Profile) {
        navigation.people = nil
        hub.chooseProfile(profile.id)
    }

    // MARK: Who is watching?

    private var who: some View {
        VStack(spacing: 80) {
            Text("Who is watching?").font(.system(size: 78, weight: .bold)).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(300), spacing: 40), count: min(5, hub.profiles.count + (hasRoom ? 1 : 0))), spacing: 60) {
                ForEach(hub.profiles) { profile in
                    person(profile.name, id: profile.id) { Avatar(profile: profile, size: 210) } choose: { choose(profile) }
                }
                if hasRoom {
                    person("Add profile", id: "add") {
                        Image(systemName: "plus").font(.system(size: 80, weight: .semibold)).frame(width: 210, height: 210).background(Color.card, in: .circle)
                    } choose: { edit(.new, "") }
                }
            }
            .focusSection()
        }
        .defaultFocus($chosen, hub.activeProfile)
    }

    private var hasRoom: Bool { hub.profiles.count < Profile.most }

    private func person(_ name: String, id: String, @ViewBuilder picture: () -> some View, choose: @escaping () -> Void) -> some View {
        VStack(spacing: 30) {
            Button(action: choose, label: picture).buttonStyle(CircleButton()).focused($chosen, equals: id).accessibilityLabel(name)
            Text(name).font(.system(size: 36, weight: .semibold)).lineLimit(1).accessibilityHidden(true)
        }
    }

    // MARK: The profiles

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                HStack {
                    Text("Profiles").font(.system(size: 56, weight: .bold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if hasRoom { Button("Add profile", systemImage: "plus") { edit(.new, "") } }
                    Button("Done") { navigation.people = nil }.focused($chosen, equals: "done")
                }
                .focusSection()
                Text("Each profile has its own library, history, Trakt and addons on this Apple TV, and its own iPhones and iPads.")
                    .font(.system(size: 32)).foregroundStyle(Color.quiet)
                ForEach(hub.profiles) { row($0) }
            }
            .buttonStyle(PillButton(height: 72))
            .padding(.bottom, Measure.rowRoom)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .defaultFocus($chosen, "done")
        .onExitCommand { navigation.people = nil }
    }

    private func row(_ profile: Profile) -> some View {
        let isCurrent = profile.id == hub.activeProfile
        let names = hub.linkedDevices(of: profile.id).map(\.name)
        let devices = names.isEmpty ? "No iPhone or iPad linked" : names.joined(separator: ", ")
        return HStack(spacing: 21) {
            Avatar(profile: profile, size: 84)
            VStack(alignment: .leading, spacing: 6) {
                Text(profile.name).font(.system(size: 38, weight: .semibold))
                Text(isCurrent ? "Watching now  ·  \(devices)" : devices).font(.system(size: 28)).foregroundStyle(Color.quiet)
            }
            .lineLimit(1)
            .padding(.leading, 15)
            Spacer(minLength: 30)
            if !isCurrent { Button("Switch to") { choose(profile) } }
            Button("Rename") { edit(.rename(profile), profile.name) }
            if hub.profiles.count > 1 { Button("Remove") { step = .remove(profile) } }
        }
        .focusSection()
    }

    // MARK: Names, and removing

    private func edit(_ new: Step, _ text: String) { (name, step) = (text, new) }

    private func naming(_ title: String, save: @escaping () -> Void) -> some View {
        VStack(spacing: 60) {
            Text(title).font(.system(size: 78, weight: .bold)).accessibilityAddTraits(.isHeader)
            TextField("Name", text: $name).frame(width: 900)
            HStack(spacing: 30) {
                Button("Save", action: save)
                Button("Cancel") { step = .start }
            }
            .buttonStyle(PillButton())
        }
        .onExitCommand { step = .start }
    }

    private func removing(_ profile: Profile) -> some View {
        VStack(spacing: 60) {
            Text("Remove \(profile.name)?").font(.system(size: 78, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text("Its history, library and sign-ins on this Apple TV are deleted, and its iPhones and iPads are unlinked from it. Nothing changes on those devices, in TorBox or on Trakt.")
                .font(.system(size: 38)).foregroundStyle(Color.quiet).multilineTextAlignment(.center).frame(maxWidth: 1400)
            HStack(spacing: 30) {
                Button("Remove") {
                    step = .start
                    hub.removeProfile(profile.id)
                }
                Button("Cancel") { step = .start }.focused($chosen, equals: "cancel")
            }
            .buttonStyle(PillButton())
        }
        .defaultFocus($chosen, "cancel")
        .onExitCommand { step = .start }
    }
}
