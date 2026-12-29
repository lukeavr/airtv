import SwiftUI

/// The Stremio addons: their addresses, their names, and whether they answer.
struct StremioSettingsView: View {
    @State private var address = ""
    @State private var adding = false
    @State private var failure: String?
    @State private var removes: String?
    private let stremio = StremioStore.shared

    var body: some View {
        CardForm {
            Section {
                TextField("Addon address", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(add)
                Button(adding ? "Checking…" : "Add addon") { add() }
                    .disabled(adding || address.trimmingCharacters(in: .whitespaces).isEmpty)
                if let failure { Text(failure).foregroundStyle(.red) }
            } header: {
                Text("Add an addon")
            } footer: {
                Text("The address of a Stremio stream addon, such as the one Torrentio gives you. The addon's own name is shown once it answers. Addresses are kept in the Keychain and are never written to the log.")
            }
            Section {
                if stremio.addons.isEmpty {
                    Text("No addons yet").foregroundStyle(.secondary)
                }
                ForEach(stremio.addons, id: \.self) { addon in
                    row(addon)
                }
            } header: {
                Text("Your addons")
            } footer: {
                Text("Your main TV and the devices linked to it, or to your profile on it, have the same addons. Adding or removing one here does the same there.")
            }
        }
    }

    private func row(_ addon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(stremio.names[addon] ?? "Stremio addon").font(.headline)
                    Text(displayAddress(addon)).font(.footnote).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if stremio.checking.contains(addon) { ProgressView() }
            }
            if let problem = stremio.problems[addon] {
                Text(problem).font(.footnote).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 16) {
                Button("Test") { Task { await stremio.test(addon) } }
                    .disabled(stremio.checking.contains(addon))
                Button("Remove", role: .destructive) { removes = addon }
                    // On its own button, because the iPad opens the question beside what it is attached to.
                    .confirmationDialog("Remove this addon?", isPresented: Binding(get: { removes == addon }, set: { if !$0, removes == addon { removes = nil } }), titleVisibility: .visible) {
                        Button("Remove addon", role: .destructive) {
                            stremio.remove(addon)
                            removes = nil
                        }
                        Button("Cancel", role: .cancel) { removes = nil }
                    }
            }
            .buttonStyle(.bordered)
            .font(.subheadline)
        }
        .padding(.vertical, 2)
    }

    /// The address's host, because a configured addon's path often holds its own settings.
    private func displayAddress(_ address: String) -> String {
        guard let parts = URLComponents(string: address), let host = parts.host else { return address }
        if let port = parts.port { return "\(host):\(port)" }
        return host
    }

    private func add() {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !adding else { return }
        adding = true
        failure = nil
        Task {
            do {
                _ = try await stremio.add(text)
                address = ""
            } catch {
                failure = (error as? StremioError)?.errorDescription ?? "This addon is not responding."
            }
            adding = false
        }
    }
}
