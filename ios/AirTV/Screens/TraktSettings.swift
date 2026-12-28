import SwiftUI

/// The Trakt account in Settings.
struct TraktSettings: View {
    @Binding var signsIn: Bool
    @Binding var signsInTV: Bool
    private let trakt = TraktStore.shared
    private let tv = TVModel.shared

    var body: some View {
        Section {
            if trakt.isSignedIn {
                LabeledContent("Account", value: trakt.name.isEmpty ? "Signed in" : trakt.name)
                if trakt.isSyncing {
                    LabeledContent("Syncing") { ProgressView() }
                } else {
                    if let time = trakt.synced {
                        LabeledContent("Last synced") { Text(time, format: .relative(presentation: .named)) }
                    }
                    Button("Sync now") { Task { await trakt.syncNow() } }
                }
                if let next = AppModel.shared.upNext.episodes {
                    NavigationLink(value: Route.upNext) { LabeledContent("Up Next", value: next.count == 1 ? "1 show" : "\(next.count) shows") }
                }
                if let problem = trakt.problem { Text(problem).foregroundStyle(.secondary) }
                if let signedIn = tv.paired?.trakt {
                    LabeledContent(tv.name, value: signedIn ? "Signed in" : "Not signed in")
                    Button(signedIn ? "Sign the TV out" : "Sign the TV in") {
                        if signedIn { trakt.signOutTV() } else { signsInTV = true }
                    }
                    .disabled(tv.power != .ready)
                }
                Button("Sign out", role: .destructive) { trakt.signOut() }
            } else {
                if let problem = trakt.problem { Text(problem).foregroundStyle(.secondary) }
                Button("Sign in") { signsIn = true }
            }
        } header: {
            Text("Trakt")
        } footer: {
            Text("Keeps your watch history and the places where you stopped in step with Trakt. It also looks up names that The Movie Database does not know. Your files and links are never sent.")
        }
    }
}

/// What Trakt last answered for Up Next, to compare with the shelf in Trakt's own app.
struct UpNextView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        List {
            Section {
                ForEach((app.upNext.episodes ?? []).sorted { $0.time > $1.time }) { next in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(next.name)
                        Text(detail(next)).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Every show in Trakt\u{2019}s Up Next, with its next episode. When you watched an earlier episode last, the one after that comes next. AirTV adds shows that you went back to and Trakt does not list, and next episodes that are not out yet. Continue Watching shows the newest ones, together with what you started.")
            }
        }
        .navigationTitle("Up Next on Trakt")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func detail(_ next: UpNextEpisode) -> String {
        let cards = TitleStore.shared.catalogue.cards.filter { !$0.isCollection && $0.summary?.id == next.title }
        let isHere = cards.contains { !$0.versions(season: next.season, episode: next.episode).isEmpty }
        let isWatched = cards.contains { $0.record(season: next.season, episode: next.episode, app.positions)?.watched == true }
        let isRemoved = app.upNext.shown?.contains(next) == false
        return ["S\(next.season) E\(next.episode)", isHere ? nil : "not in TorBox", isWatched ? "watched before" : nil, next.listed.map { "Trakt has S\($0.season) E\($0.episode)" }, next.release?.text(), next.added == true ? "added by AirTV" : nil, isRemoved ? "removed by you" : nil]
            .compactMap(\.self).joined(separator: ", ")
    }
}

/// Asks for the Client ID, then shows the code to enter on Trakt's site.
struct TraktForm: View {
    var isForTV = false
    var done: () -> Void
    @State private var clientID = TraktStore.shared.clientID
    @State private var problem: String?
    @State private var isAsking = false
    @Environment(\.openURL) private var openURL

    private let trakt = TraktStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let code = trakt.code { enter(code) } else if isForTV { askForTV } else { ask }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tint(.amber)
        .onDisappear { trakt.cancelSignIn() }
    }

    @ViewBuilder private var ask: some View {
        Text("Trakt needs an app entry of your own. Create one called AirTV on Trakt\u{2019}s site. If it asks for a redirect URI, enter:")
        Text(TraktClient.redirect).font(.body.monospaced()).textSelection(.enabled)
        Link("Create the entry on Trakt\u{2019}s site", destination: URL(string: "https://app.trakt.tv/settings/apps/api/new")!)
        TextField("Client ID", text: $clientID)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.continue)
            .onSubmit(signIn)
            .padding()
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
            .accessibilityIdentifier("traktClient")
        if let problem { Text(problem).foregroundStyle(.red) }
        AmberButton(title: "Continue", isBusy: isAsking, action: signIn)
            .disabled(clientID.isEmpty || isAsking)
    }

    @ViewBuilder private var askForTV: some View {
        Text("The TV then tells Trakt by itself what you watch on it, also while this device is off. It needs its own approval on Trakt\u{2019}s site, with the same account.")
        if let problem { Text(problem).foregroundStyle(.red) }
        AmberButton(title: "Continue", isBusy: isAsking, action: signIn).disabled(isAsking)
    }

    @ViewBuilder private func enter(_ code: TraktCode) -> some View {
        Text("Enter this code on Trakt\u{2019}s site, then come back here.")
        Text(code.user)
            .font(.system(.largeTitle, design: .monospaced).bold())
            .textSelection(.enabled)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
            .accessibilityLabel(code.user.map(String.init).joined(separator: " "))
        AmberButton(title: "Copy the code and open Trakt") {
            UIPasteboard.general.string = code.user
            openURL(code.address)
        }
        HStack(spacing: 12) {
            ProgressView()
            Text("Waiting for Trakt").foregroundStyle(.secondary)
        }
        Text(code.address.absoluteString).font(.footnote).foregroundStyle(.secondary)
    }

    private func signIn() {
        guard isForTV || !clientID.isEmpty, !isAsking else { return }
        (isAsking, problem) = (true, nil)
        Task {
            do {
                if isForTV { try await trakt.signInTV() } else { try await trakt.signIn(clientID) }
                done()
            } catch is CancellationError {
                // The page was closed.
            } catch {
                problem = error.localizedDescription
            }
            isAsking = false
        }
    }
}

private struct AmberButton: View {
    var title: String
    var isBusy = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if isBusy { ProgressView() } else { Text(title).fontWeight(.semibold) }
            }
            .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.borderedProminent)
        .foregroundStyle(Color.onAmber)
    }
}
