import PhotosUI
import SwiftUI

/// Settings, Appearance: the accent colour, the app icon, the background and the artwork of titles.
struct AppearancePage: View {
    var body: some View {
        @Bindable var appearance = Appearance.shared
        CardForm {
            Section {
                AccentSwatches().padding(.vertical, 6)
            } header: {
                Text("Accent colour")
            } footer: {
                Text(appearance.matchesBackground ? "Match background" : appearance.preset.title)
            }
            Section("App icon") {
                HStack(spacing: 14) {
                    IconPreview(color: Color(appearance.iconPreset.uiColor)).frame(width: 60, height: 60)
                    Text(appearance.iconFollowsWallpaper
                         ? "The app icon takes the closest of the eight colours to your background. iOS shows a short notice when it changes."
                         : "The app icon changes to match. iOS shows a short notice each time.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                NavigationLink(value: Route.settings(.background)) {
                    LabeledContent("Background", value: appearance.usesWallpaper ? "Wallpaper" : "Plain")
                }
            }
            Section {
                Toggle("Artwork on title pages", isOn: $appearance.showsTitleArt)
            } footer: {
                Text("The page of a movie or show, and the remote for the TV, continue the title's picture as a frosted background. Off makes them black.")
            }
        }
    }
}

/// The eight preset colours, and Match background while the wallpaper is on.
private struct AccentSwatches: View {
    var body: some View {
        let appearance = Appearance.shared
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 14) {
            ForEach(AccentPreset.allCases, id: \.self) { preset in
                swatch(preset.title, Color(preset.uiColor), isChosen: !appearance.matchesBackground && appearance.preset == preset) { appearance.choose(preset) }
            }
            if appearance.usesWallpaper {
                swatch("Match background", Color(appearance.matchedColor), symbol: "photo.fill", isChosen: appearance.matchesBackground) { appearance.chooseMatchBackground() }
            }
        }
    }

    private func swatch(_ name: String, _ color: Color, symbol: String? = nil, isChosen: Bool, choose: @escaping () -> Void) -> some View {
        Button { withAnimation(.easeInOut(duration: 0.3), choose) } label: {
            Circle().fill(color)
                .overlay { if let symbol { Image(systemName: symbol).font(.footnote.weight(.semibold)).foregroundStyle(.white) } }
                .frame(width: 40, height: 40)
                .padding(5)
                .overlay { if isChosen { Circle().strokeBorder(Color.primary, lineWidth: 2.5) } }
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The app icon, drawn small, from the same shape as design/icon.
private struct IconPreview: View {
    var color: Color

    private struct Play: Shape {
        func path(in space: CGRect) -> Path {
            func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: space.minX + (x - 34) / 1024 * space.width, y: space.minY + y / 1024 * space.height) }
            return Path { path in
                path.addLines([point(392, 300), point(744, 512), point(392, 724)])
                path.closeSubpath()
            }
        }
    }

    var body: some View {
        GeometryReader { space in
            let shape = RoundedRectangle(cornerRadius: space.size.width * 0.225, style: .continuous)
            ZStack {
                shape.fill(.white)
                Play().fill(color)
                Play().stroke(color, style: .init(lineWidth: space.size.width * 104 / 1024, lineJoin: .round))
                shape.strokeBorder(Color(.separator), lineWidth: 0.5)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Plain or a wallpaper, the photo and its frosting.
struct BackgroundPage: View {
    @State private var photo: PhotosPickerItem?
    @State private var isWorking = false
    @State private var failed = false

    var body: some View {
        @Bindable var appearance = Appearance.shared
        CardForm {
            Section {
                Picker("Background", selection: Binding(
                    get: { appearance.usesWallpaper }, set: { on in withAnimation(.easeInOut(duration: 0.3)) { appearance.useWallpaper(on) } }
                )) {
                    Text("Plain").tag(false)
                    Text("Wallpaper").tag(true)
                }
                .pickerStyle(.segmented)
            } footer: {
                if appearance.usesWallpaper, appearance.reduceTransparency {
                    Text("Reduce Transparency is on in iOS Settings, so the plain background is used.")
                }
            }
            if appearance.usesWallpaper {
                Section {
                    if let image = appearance.image { preview(image) }
                    PhotosPicker(selection: $photo, matching: .images) {
                        HStack {
                            Label("Choose photo…", systemImage: "photo.on.rectangle")
                            if isWorking {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isWorking)
                } header: {
                    Text("Image")
                } footer: {
                    Text("To match your Home Screen, choose the same photo as your wallpaper. The image stays on this device, apart from a small blurred copy for your own TV. Plain deletes it.")
                }
                Section("Look") {
                    Picker("Frost", selection: Binding(get: { appearance.frost }, set: { level in run { try await appearance.setFrost(level) } })) {
                        Text("Light").tag(FrostLevel.light)
                        Text("Standard").tag(FrostLevel.standard)
                        Text("Strong").tag(FrostLevel.strong)
                    }
                    AccentSwatches().padding(.vertical, 6)
                }
                // iPadOS has no Get Wallpaper action.
                if UIDevice.current.userInterfaceIdiom == .phone { daily($appearance.updatesDaily) }
            }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            run {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadCorruptFile) }
                try await appearance.setWallpaper(data)
            }
        }
        .alert("That photo couldn't be used", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try another one.")
        }
    }

    private func daily(_ isOn: Binding<Bool>) -> some View {
        Section {
            Toggle("Update daily with Shortcuts", isOn: isOn.animation(.snappy))
            if isOn.wrappedValue {
                if let last = Appearance.shared.missedUpdatesSince {
                    Label("No update since \(last.formatted(.dateTime.weekday(.wide).day().month())). Check the automation in Shortcuts.", systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                }
                NavigationLink("How to set it up", value: Route.settings(.dailyWallpaper))
            }
        } header: {
            Text("Every day")
        } footer: {
            Text("Follows your Home Screen: an automation sends your wallpaper to AirTV each day, even when AirTV is closed.")
        }
    }

    private func preview(_ image: UIImage) -> some View {
        Color.clear
            .frame(height: 150)
            .overlay { Image(uiImage: image).resizable().scaledToFill() }
            .clipShape(.rect(cornerRadius: 14))
            .overlay(alignment: .bottomLeading) {
                if let updated = Appearance.shared.updatedAt {
                    Text("Updated \(updated.formatted(.relative(presentation: .named)))")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.regularMaterial, in: .capsule)
                        .padding(8)
                }
            }
            .accessibilityElement(children: .combine)
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        isWorking = true
        Task {
            do { try await work() } catch { failed = true }
            isWorking = false
        }
    }
}

/// How to make the daily automation. Apps can't create automations themselves, so the steps are done once by hand.
struct DailyWallpaperPage: View {
    private static let steps: [LocalizedStringKey] = [
        "Open **Shortcuts** and tap **Automation**. If another app already gets your wallpaper every day, open that automation and go to step 5.",
        "Tap **+**, then **Time of Day**.",
        "Set the time to **10:15**, and choose **Daily** and **Run Immediately**. Tap **Next**.",
        "Tap **New Blank Automation**, and add the action **Get Wallpaper**.",
        "Add the action **Set AirTV Background**. If its image is not the wallpaper, tap the image and choose **Wallpaper**.",
        "Tap **✓**. To try it now, open the automation and tap the play button.",
    ]

    var body: some View {
        CardForm {
            Section {
                ForEach(Self.steps.indices, id: \.self) { step in
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text("\(step + 1)").font(.headline.monospacedDigit()).foregroundStyle(Color.accentLine)
                        Text(Self.steps[step])
                    }
                    .accessibilityElement(children: .combine)
                }
            } footer: {
                Text("You do this once. After that, AirTV's background changes with your wallpaper every day.")
            }
            if let shortcuts = URL(string: "shortcuts://") {
                Link("Open Shortcuts", destination: shortcuts)
            }
        }
    }
}
