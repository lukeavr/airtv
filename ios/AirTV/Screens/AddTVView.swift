import SwiftUI

/// Finds a TV, asks it for permission, and pairs with the code it shows.
struct AddTVView: View {
    @Environment(\.dismiss) private var dismiss
    /// Runs after pairing, such as to hand over the video being watched.
    var paired: () -> Void = {}

    @StateObject private var finder = TVFinder()
    @State private var address = ""
    @State private var code = ""
    @State private var isBusy = false
    @State private var problem: String?
    /// The TV has several profiles, so it has to know whose device this is.
    @State private var choosesProfile = false
    @FocusState private var typesCode: Bool
    private let tv = TVModel.shared

    var body: some View {
        NavigationStack {
            CardForm {
                if choosesProfile {
                    ProfileChoice { finished() }
                } else if tv.needsCode {
                    codeSection
                } else {
                    findSections
                }
                if let problem { Section { Text(problem).foregroundStyle(.red) } }
            }
            .navigationTitle("Add a TV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .onAppear { finder.start() }
        .onDisappear {
            finder.stop()
            tv.cancelPairing()
        }
    }

    @ViewBuilder
    private var findSections: some View {
        Section {
            ForEach(finder.found) { found in
                Button { connect { try await tv.pair(with: found) } } label: { Label(found.name, systemImage: found.kind == PairedTV.appleTV ? "appletv" : "tv") }
            }
            if isBusy {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Look at the TV. Choose Allow if it asks.")
                }
            } else if finder.found.isEmpty {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Looking for TVs").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("On your network")
        } footer: {
            Text("Open AirTV on the TV first. If nothing appears, check that this device may use the local network, in the Settings app under AirTV.")
        }
        .disabled(isBusy)
        Section("Or type the TV's address") {
            TextField("Such as 192.0.2.10", text: $address)
                .keyboardType(.numbersAndPunctuation)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button("Connect") {
                let host = address.trimmingCharacters(in: .whitespaces)
                connect { try await tv.pair(host: host) }
            }
            .disabled(address.isEmpty)
        }
        .disabled(isBusy)
    }

    private var codeSection: some View {
        Section {
            TextField("Six digits", text: $code)
                .keyboardType(.numberPad)
                .font(.title.monospacedDigit())
                .focused($typesCode)
                .onAppear { typesCode = true }
                .onChange(of: code) {
                    code = String(code.filter(\.isNumber).prefix(6))
                    if code.count == 6 { finish() }
                }
            if isBusy { ProgressView() }
        } header: {
            Text("Code on the TV")
        } footer: {
            Text("Your TorBox key is then sent to the TV, so that it can keep playing without this device.")
        }
    }

    private func connect(_ work: @escaping () async throws -> Void) {
        run(work) { TVModel.explain($0, "The TV") }
    }

    private func finish() {
        run {
            try await tv.finishPairing(code: code)
            if tv.needsProfile { choosesProfile = true } else { finished() }
        } explain: { error in
            code = ""
            return switch error as? TVError {
            case .refused("wrongCode"): "That code is not right. Try again."
            case .refused("codeExpired"): "That code has run out. Go back and choose the TV again."
            default: TVModel.explain(error, "The TV")
            }
        }
    }

    private func finished() {
        dismiss()
        paired()
    }

    private func run(_ work: @escaping () async throws -> Void, explain: @escaping (Error) -> String) {
        guard !isBusy else { return }
        (isBusy, problem) = (true, nil)
        Task {
            do { try await work() } catch { problem = explain(error) }
            isBusy = false
        }
    }
}
