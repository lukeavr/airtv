import SwiftUI

/// The first screen: asks for the TorBox key.
struct WelcomeView: View {
    @State private var imports = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Image(systemName: "play.tv.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(Color.accentLine)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Welcome to AirTV").font(.largeTitle.bold())
                    Text("Watch your TorBox videos here, then carry on from the same place on your TV.")
                        .foregroundStyle(.secondary)
                }
                KeyForm(.torbox, button: "Continue") {}
                Button("Import settings from a file") { imports = true }
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("importSettings")
            }
            .frame(maxWidth: 480, alignment: .leading)
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .pageBackground(hasBar: false)
        .importsSettings(isPresented: $imports)
    }
}

/// Behind a field on a page of its own.
struct FieldCard: ViewModifier {
    func body(content: Content) -> some View {
        content.background(Appearance.shared.showsWallpaper ? Appearance.shared.card(.page) : Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
    }
}

/// A field for a key, which is checked before it is kept.
struct KeyForm: View {
    enum Service {
        case torbox, movieDatabase
    }

    private var service: Service
    private var button: String
    private var done: () -> Void
    @State private var text = ""
    @State private var problem: String?
    @State private var isChecking = false

    init(_ service: Service, button: String, done: @escaping () -> Void) { (self.service, self.button, self.done) = (service, button, done) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SecureField(service == .torbox ? "TorBox API key" : "API key or read access token", text: $text)
                .textContentType(.password)
                .submitLabel(.continue)
                .onSubmit(check)
                .padding()
                .modifier(FieldCard())
                .accessibilityIdentifier("key")
            if let problem {
                Text(problem).foregroundStyle(.red).accessibilityIdentifier("keyProblem")
            }
            switch service {
            case .torbox: Link("Find your key in TorBox settings", destination: URL(string: "https://torbox.app/settings")!)
            case .movieDatabase: Link("Get a free key from The Movie Database", destination: URL(string: "https://www.themoviedb.org/settings/api")!)
            }
            Button(action: check) {
                Group {
                    if isChecking { ProgressView() } else { Text(button).fontWeight(.semibold) }
                }
                .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Color.onAccent)
            .disabled(text.isEmpty || isChecking)
        }
        .tint(.accentFill)
    }

    private func check() {
        guard !text.isEmpty, !isChecking else { return }
        isChecking = true
        problem = nil
        Task {
            do {
                switch service {
                case .torbox: try await AppModel.shared.useKey(text)
                case .movieDatabase: try await TitleStore.shared.useKey(text)
                }
                done()
            } catch {
                problem = error.localizedDescription
            }
            isChecking = false
        }
    }
}
