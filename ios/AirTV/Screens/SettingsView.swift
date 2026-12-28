import SwiftUI
import Translation

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    @State private var changesKey = false
    @State private var addsMovieKey = false
    @State private var signsIn = false
    @State private var signsInTV = false
    @State private var asksRemove = false
    @State private var asksClear = false
    @State private var managesStremio = false
    /// The language being downloaded.
    @State private var translation: TranslationSession.Configuration?

    private let titles = TitleStore.shared
    private let stremio = StremioStore.shared

    private static let languages = ["en", "af", "ar", "zh", "da", "nl", "fi", "fr", "de", "el", "he", "hi", "it", "ja", "ko", "no", "pl", "pt", "ru", "es", "sv", "tr", "xh", "zu"]
        .map { (code: $0, name: TrackChoice.name(of: $0) ?? $0) }
        .sorted { $0.name < $1.name }

    var body: some View {
        @Bindable var settings = app.settings
        Form {
                Section("TorBox") {
                    LabeledContent("Key", value: "Ends in \(app.key.suffix(4))")
                    Button("Change") { changesKey = true }
                    Button("Remove", role: .destructive) { asksRemove = true }
                        // On its own row, because the iPad opens the question beside what it is attached to.
                        .confirmationDialog("Remove the TorBox key?", isPresented: $asksRemove, titleVisibility: .visible) {
                            Button("Remove key", role: .destructive) {
                                goBack()
                                app.removeKey()
                            }
                        } message: {
                            Text("Your watch positions stay on this device.")
                        }
                }
                Section {
                    if titles.key.isEmpty {
                        Button("Add a key") { addsMovieKey = true }
                    } else {
                        LabeledContent("Key", value: "Ends in \(titles.key.suffix(4))")
                        if titles.waiting > 0 { LabeledContent("Titles to look up", value: titles.waiting.formatted()) }
                        ForEach(titles.missingLanguages.sorted(), id: \.self) { language in
                            Button("Download \(TrackChoice.name(of: language) ?? language) to find more titles") {
                                translation = .init(source: Locale.Language(identifier: language), target: Locale.Language(identifier: "en"))
                            }
                        }
                        if let problem = titles.problem { Text(problem).foregroundStyle(.secondary) }
                        Button("Change") { addsMovieKey = true }
                        Button("Remove", role: .destructive) { titles.removeKey() }
                    }
                } header: {
                    Text("Movie and show details")
                } footer: {
                    Text("Posters and descriptions come from The Movie Database. AirTV sends it the names of your movies and shows, never your files or links. Times for the skip buttons come from the video itself, TheIntroDB, SkipDB (skipdb.tv) and IntroDB (introdb.app). The data of the last two is available under the ODbL.")
                }
                TraktSettings(signsIn: $signsIn, signsInTV: $signsInTV)
                Section {
                    if stremio.isReady {
                        LabeledContent("Addons", value: stremio.addons.compactMap { stremio.names[$0] }.joined(separator: ", "))
                    } else {
                        Text("None added").foregroundStyle(.secondary)
                    }
                    Button("Manage Stremio addons") { managesStremio = true }
                } header: {
                    Text("Stremio addons")
                } footer: {
                    Text("Addons are read-only. Only the names of titles are sent to them, never your TorBox key.")
                }
                Section {
                    Picker("Audio language", selection: $settings.audioLanguage) { languages }
                    Picker("Subtitle language", selection: $settings.subtitleLanguage) {
                        Text("Off").tag("")
                        languages
                    }
                    if UIDevice.current.userInterfaceIdiom == .phone {
                        Picker("Mobile data", selection: $settings.mobileData) {
                            ForEach(Settings.MobileData.allCases) { Text($0.title).tag($0) }
                        }
                    }
                } header: {
                    Text("Playing")
                } footer: {
                    Text("With English chosen, a video without English subtitles gets them from OpenSubtitles, through a free service made for Stremio. Only the movie’s or episode’s IMDb number is sent.")
                }
                TVSettings()
                Section("Library") {
                    Toggle("Show hidden files", isOn: $settings.showHidden)
                        .onChange(of: settings.showHidden) { Task { await app.rebuild() } }
                }
                Section {
                    ReportShareButton()
                    Button("Clear saved data", role: .destructive) { asksClear = true }
                        .confirmationDialog("Clear all saved data?", isPresented: $asksClear, titleVisibility: .visible) {
                            Button("Clear saved data", role: .destructive) {
                                goBack()
                                app.clearSavedData()
                            }
                        } message: {
                            Text("This removes your keys, your Trakt sign-in, the paired TV, watch positions and settings from this device. Files in TorBox are not changed.")
                        }
                } footer: {
                    Text("A problem report has no titles, file names, links, keys, account names or network addresses.")
                }
                Section("About") {
                    LabeledContent("AirTV", value: "\(EventLog.App.version) (\(EventLog.App.build))")
                    LabeledContent("MPVKit", value: "1.1.1-av1")
                    Text("This product uses the TMDB API but is not endorsed or certified by TMDB.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .translationTask(translation) { session in
                // iOS asks before it downloads anything.
                guard let language = translation?.source?.languageCode?.identifier, (try? await session.prepareTranslation()) != nil else { return }
                translation = nil
                await titles.canTranslate(language)
            }
            .placeTitle("Settings")
            .navigationDestination(isPresented: $changesKey) {
                ScrollView { KeyForm(.torbox, button: "Save") { changesKey = false }.padding(24) }
                    .navigationTitle("TorBox key")
                    .navigationBarTitleDisplayMode(.inline)
                    .background(Color(.systemGroupedBackground))
            }
            .navigationDestination(isPresented: $managesStremio) {
                StremioSettingsView()
                    .navigationTitle("Stremio addons")
                    .navigationBarTitleDisplayMode(.inline)
            }
            .navigationDestination(isPresented: $addsMovieKey) {
                ScrollView { KeyForm(.movieDatabase, button: "Save") { addsMovieKey = false }.padding(24) }
                    .navigationTitle("The Movie Database key")
                    .navigationBarTitleDisplayMode(.inline)
                    .background(Color(.systemGroupedBackground))
            }
            .navigationDestination(isPresented: $signsIn) {
                ScrollView { TraktForm { signsIn = false }.padding(24) }
                    .navigationTitle("Trakt")
                    .navigationBarTitleDisplayMode(.inline)
                    .background(Color(.systemGroupedBackground))
            }
            .navigationDestination(isPresented: $signsInTV) {
                ScrollView { TraktForm(isForTV: true) { signsInTV = false }.padding(24) }
                    .navigationTitle("Trakt on the TV")
                    .navigationBarTitleDisplayMode(.inline)
                    .background(Color(.systemGroupedBackground))
            }
    }

    /// Settings is a place of its own. Removing the key or clearing the data leaves it for the Library.
    private func goBack() {
        navigation.section = .library
        navigation.path = []
    }

    private var languages: some View {
        ForEach(Self.languages, id: \.code) { Text($0.name).tag($0.code) }
    }
}
