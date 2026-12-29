import SwiftUI
import Translation

/// The pages of Settings.
enum SettingsPage: Hashable {
    case torBox, torBoxKey, details, detailsKey, trakt, traktSignIn, traktTVSignIn, stremio
    case appearance, background, dailyWallpaper, playing, tv, devices, online, library
    case backup, about

    var title: String {
        switch self {
        case .torBox: "TorBox"
        case .torBoxKey: "TorBox key"
        case .details: "Movie and show details"
        case .detailsKey: "The Movie Database key"
        case .trakt, .traktSignIn: "Trakt"
        case .traktTVSignIn: "Trakt on the TV"
        case .stremio: "Stremio addons"
        case .appearance: "Appearance"
        case .background: "Background"
        case .dailyWallpaper: "Daily wallpaper"
        case .playing: "Playing"
        case .tv: "TV"
        case .devices: "Other devices"
        case .online: "YouTube and Twitch"
        case .library: "Library"
        case .backup: "Export and import"
        case .about: "About"
        }
    }
}

/// The first page of Settings: a short list, with a page for each subject.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    @State private var asksClear = false
    private let titles = TitleStore.shared
    private let stremio = StremioStore.shared
    private let trakt = TraktStore.shared
    private let tv = TVModel.shared

    var body: some View {
        Form {
            Group {
                Section {
                    row(.torBox, "shippingbox", app.needsNewKey ? "Needs a new key" : "Connected")
                    row(.details, "photo.on.rectangle", titles.key.isEmpty ? "Not set up" : "On")
                    row(.trakt, "checkmark.arrow.trianglehead.counterclockwise", trakt.isSignedIn ? "Signed in" : "Not signed in")
                    row(.stremio, "puzzlepiece.extension", stremio.addons.isEmpty ? "None" : "\(stremio.addons.count)")
                }
                Section {
                    row(.appearance, "paintpalette", Appearance.shared.matchesBackground ? "Match background" : Appearance.shared.preset.title)
                    row(.playing, "play.rectangle")
                    row(.tv, "tv", tv.main?.name ?? "None")
                    row(.devices, "ipad.and.iphone", app.settings.sharesPlayback ? "On" : "Off")
                    row(.online, "play.tv", onlineSites)
                    row(.library, "square.stack", LocalStore.shared.source.title)
                }
                Section {
                    row(.backup, "arrow.up.arrow.down.square")
                    ReportShareButton()
                    Button("Clear saved data", systemImage: "trash", role: .destructive) { asksClear = true }
                        // On its own row, because the iPad opens the question beside what it is attached to.
                        .confirmationDialog("Clear all saved data?", isPresented: $asksClear, titleVisibility: .visible) {
                            Button("Clear saved data", role: .destructive) {
                                navigation.leaveSettings()
                                app.clearSavedData()
                            }
                        } message: {
                            Text("This removes your keys, your Trakt sign-in, the paired TVs, the local library, watch positions, the wallpaper and settings from this device. Files in TorBox are not changed.")
                        }
                    row(.about, "info.circle", EventLog.App.version)
                } footer: {
                    Text("A problem report has no titles, file names, links, keys, account names or network addresses.")
                }
            }
            .cardRows()
        }
        .listBackground()
        .placeTitle("Settings", depth: .list, isList: true)
    }

    private var onlineSites: String {
        let sites = OnlineSite.allCases.filter { app.settings.isOn($0) }
        return sites.isEmpty ? "Off" : sites.map(\.title).joined(separator: ", ")
    }

    private func row(_ page: SettingsPage, _ symbol: String, _ value: String = "") -> some View {
        NavigationLink(value: Route.settings(page)) {
            LabeledContent { Text(value) } label: { Label(page.title, systemImage: symbol) }
        }
    }
}

extension Navigation {
    /// Settings is a place of its own. Removing the key or clearing the data leaves it for the Library.
    func leaveSettings() {
        section = .library
        path = []
    }
}

struct SettingsPageView: View {
    @Environment(Navigation.self) private var navigation
    var page: SettingsPage

    var body: some View {
        Group {
            switch page {
            case .torBox: TorBoxPage()
            case .torBoxKey: form { KeyForm(.torbox, button: "Save", done: back) }
            case .details: DetailsPage()
            case .detailsKey: form { KeyForm(.movieDatabase, button: "Save", done: back) }
            case .trakt: CardForm { TraktSettings() }
            case .traktSignIn: form { TraktForm(done: back) }
            case .traktTVSignIn: form { TraktForm(isForTV: true, done: back) }
            case .stremio: StremioSettingsView()
            case .appearance: AppearancePage()
            case .background: BackgroundPage()
            case .dailyWallpaper: DailyWallpaperPage()
            case .playing: PlayingPage()
            case .tv: TVSettings()
            case .devices: DevicesPage()
            case .online: OnlinePage()
            case .library: LibraryPage()
            case .backup: BackupPage()
            case .about: AboutPage()
            }
        }
        .navigationTitle(page.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func form(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView { content().padding(24) }.pageBackground()
    }

    /// Closes this page, unless it has been left already.
    private func back() {
        if navigation.path.last == .settings(page) { navigation.path.removeLast() }
    }
}

private struct TorBoxPage: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    @State private var asksRemove = false

    var body: some View {
        CardForm {
            Section {
                LabeledContent("Key", value: "Ends in \(app.key.suffix(4))")
                NavigationLink("Change", value: Route.settings(.torBoxKey))
                Button("Remove", role: .destructive) { asksRemove = true }
                    .confirmationDialog("Remove the TorBox key?", isPresented: $asksRemove, titleVisibility: .visible) {
                        Button("Remove key", role: .destructive) {
                            navigation.leaveSettings()
                            app.removeKey()
                        }
                    } message: {
                        Text("Your watch positions stay on this device.")
                    }
            }
        }
    }
}

private struct DetailsPage: View {
    /// The language being downloaded.
    @State private var translation: TranslationSession.Configuration?
    private let titles = TitleStore.shared

    var body: some View {
        CardForm {
            Section {
                if titles.key.isEmpty {
                    NavigationLink("Add a key", value: Route.settings(.detailsKey))
                } else {
                    LabeledContent("Key", value: "Ends in \(titles.key.suffix(4))")
                    if titles.waiting > 0 { LabeledContent("Titles to look up", value: titles.waiting.formatted()) }
                    ForEach(titles.missingLanguages.sorted(), id: \.self) { language in
                        Button("Download \(TrackChoice.name(of: language) ?? language) to find more titles") {
                            translation = .init(source: Locale.Language(identifier: language), target: Locale.Language(identifier: "en"))
                        }
                    }
                    if let problem = titles.problem { Text(problem).foregroundStyle(.secondary) }
                    NavigationLink("Change", value: Route.settings(.detailsKey))
                    Button("Remove", role: .destructive) { titles.removeKey() }
                }
            } footer: {
                Text("Posters and descriptions come from The Movie Database. AirTV sends it the names of your movies and shows, never your files or links. Times for the skip buttons come from the video itself, TheIntroDB, SkipDB (skipdb.tv) and IntroDB (introdb.app). The data of the last two is available under the ODbL.")
            }
        }
        .translationTask(translation) { session in
            // iOS asks before it downloads anything.
            guard let language = translation?.source?.languageCode?.identifier, (try? await session.prepareTranslation()) != nil else { return }
            translation = nil
            await titles.canTranslate(language)
        }
    }
}

private struct PlayingPage: View {
    @Environment(AppModel.self) private var app

    private static let languages = ["en", "af", "ar", "zh", "da", "nl", "fi", "fr", "de", "el", "he", "hi", "it", "ja", "ko", "no", "pl", "pt", "ru", "es", "sv", "tr", "xh", "zu"]
        .map { (code: $0, name: TrackChoice.name(of: $0) ?? $0) }
        .sorted { $0.name < $1.name }

    var body: some View {
        @Bindable var settings = app.settings
        CardForm {
            Section {
                Picker("Audio language", selection: $settings.audioLanguage) { languages }
                    .onChange(of: settings.audioLanguage) { TVModel.shared.sendChoices() }
                Picker("Subtitle language", selection: $settings.subtitleLanguage) {
                    Text("Off").tag("")
                    languages
                }
                .onChange(of: settings.subtitleLanguage) { TVModel.shared.sendChoices() }
                if UIDevice.current.userInterfaceIdiom == .phone {
                    Picker("Mobile data", selection: $settings.mobileData) {
                        ForEach(Settings.MobileData.allCases) { Text($0.title).tag($0) }
                    }
                }
            } footer: {
                Text("With English chosen, a video without English subtitles gets them from OpenSubtitles, through a free service made for Stremio. Only the movie’s or episode’s IMDb number is sent.")
            }
        }
    }

    private var languages: some View {
        ForEach(Self.languages, id: \.code) { Text($0.name).tag($0.code) }
    }
}

private struct DevicesPage: View {
    @Environment(AppModel.self) private var app
    private let devices = OtherDevices.shared

    var body: some View {
        @Bindable var settings = app.settings
        CardForm {
            Section {
                Toggle("Control playback between devices", isOn: $settings.sharesPlayback)
                if settings.sharesPlayback {
                    ForEach(devices.connected, id: \.sourceID) { device in
                        LabeledContent { Text("Connected") } label: { Label(device.name, systemImage: device.symbol) }
                    }
                }
            } footer: {
                Text("iPhones and iPads that are linked to the same profile on the same TV can see and control what plays on each other, and move videos between them, also when the TV is off. Without a TV, the same TorBox key does this. They need the same Wi-Fi, and AirTV open on screen or playing in the small window. If another device does not appear, check on both that Local Network is on for AirTV in iOS Settings, under Privacy & Security.")
            }
        }
    }
}

private struct OnlinePage: View {
    @Environment(AppModel.self) private var app
    @State private var clientID = ""

    var body: some View {
        @Bindable var settings = app.settings
        CardForm {
            Section {
                Toggle("YouTube", isOn: $settings.youTube)
                Toggle("Twitch", isOn: $settings.twitch)
            } footer: {
                Text("Each one that is on has its own place in the bottom bar, and Continue Watching moves to More. They also show their buttons on your TV. Switching one off keeps you signed in to its site.")
            }
            if settings.twitch {
                Section {
                    TextField("Client ID", text: $clientID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit(saveClientID)
                        .onAppear { clientID = settings.twitchClientID }
                        .onDisappear(perform: saveClientID)
                    Link("Create the entry on Twitch\u{2019}s site", destination: URL(string: "https://dev.twitch.tv/console/apps/create")!)
                } header: {
                    Text("Twitch on your TV")
                } footer: {
                    Text("Only needed to see the live channels you follow on a TV. Create an entry with any name, http://localhost as the redirect address, and Public as the client type. Then sign in on the TV, in Settings, Twitch.")
                }
            }
        }
    }
}

extension OnlinePage {
    private func saveClientID() {
        let clean = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        if app.settings.twitchClientID != clean { app.settings.twitchClientID = clean }
    }
}

private struct LibraryPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = app.settings
        @Bindable var local = LocalStore.shared
        CardForm {
            Section {
                Picker("Show", selection: $local.source) {
                    ForEach(LibrarySource.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("The local library has the movies and shows that you add yourself. Your main TV and the devices linked to it share it. Adding or removing a title changes nothing in TorBox. The TorBox library has everything in your TorBox account.")
            }
            Section {
                Toggle("Show hidden files", isOn: $settings.showHidden)
                    .onChange(of: settings.showHidden) {
                        TVModel.shared.sendChoices()
                        Task { await app.rebuild() }
                    }
            }
        }
    }
}

private struct AboutPage: View {
    var body: some View {
        CardForm {
            Section {
                LabeledContent("AirTV", value: "\(EventLog.App.version) (\(EventLog.App.build))")
                LabeledContent("MPVKit", value: "1.1.1-av1")
            } footer: {
                Text("This product uses the TMDB API but is not endorsed or certified by TMDB. Where movies stream comes from JustWatch.")
            }
        }
    }
}
