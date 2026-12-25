import SwiftUI

/// The first screen: asks for the TorBox key.
struct WelcomeView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Image(systemName: "play.tv.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(Color.amberLine)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Welcome to AirTV").font(.largeTitle.bold())
                    Text("Watch your TorBox videos here, then carry on from the same place on your TV.")
                        .foregroundStyle(.secondary)
                }
                KeyForm(button: "Continue") {}
            }
            .frame(maxWidth: 480, alignment: .leading)
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .background(Color(.systemGroupedBackground))
    }
}

/// A field for the key, which is checked with TorBox before it is kept.
struct KeyForm: View {
    @Environment(AppModel.self) private var app
    var button: String
    var done: () -> Void
    @State private var text = ""
    @State private var problem: String?
    @State private var isChecking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SecureField("TorBox API key", text: $text)
                .textContentType(.password)
                .submitLabel(.continue)
                .onSubmit(check)
                .padding()
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
                .accessibilityIdentifier("key")
            if let problem {
                Text(problem).foregroundStyle(.red).accessibilityIdentifier("keyProblem")
            }
            Link("Find your key in TorBox settings", destination: URL(string: "https://torbox.app/settings")!)
            Button(action: check) {
                Group {
                    if isChecking { ProgressView() } else { Text(button).fontWeight(.semibold) }
                }
                .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Color.onAmber)
            .disabled(text.isEmpty || isChecking)
        }
        .tint(.amber)
    }

    private func check() {
        guard !text.isEmpty, !isChecking else { return }
        isChecking = true
        problem = nil
        Task {
            do {
                try await app.useKey(text)
                done()
            } catch {
                problem = error.localizedDescription
            }
            isChecking = false
        }
    }
}
