#!/usr/bin/env python3
"""Makes the iPadOS 16 app's project from the code of the main app.

The main app needs iOS 27. This copies its code to `build/` and changes what iPadOS 16 does not have, so that the code in `ios/` stays as it is
and every change there reaches both apps. What iPadOS 16 lacks is in `Shims/`, under the names that Apple gave it.

Every change below has to find its place. When the main app's code moves on, this stops with the name of the change instead of leaving it out.
"""
import re
import shutil
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
IOS = HERE.parent / "ios"
OUT = HERE / "build"
TARGET = "16.6"

# (file, old, new). `old` has to be in the file exactly once.
PATCHES = [
    # The bindings of a `@State` object, through the library that stands in for Observation.
    ("AirTV/Screens/RootView.swift", "    var body: some View {\n        Group {\n            if app.key.isEmpty {",
     "    var body: some View {\n        @Bindable var navigation = navigation; Group {\n            if app.key.isEmpty {"),
    # The bar has no blur of its own over a wallpaper, as on the iPhone, so the frosting covers what scrolls under it.
    ("AirTV/Screens/Wallpaper.swift",
     "(covers ?? (UIDevice.current.userInterfaceIdiom == .phone))", "(covers ?? true)"),
    # A list keeps the margins of the system, because iPadOS 16 cannot change them. Ours would come on top of those.
    ("AirTV/Screens/Filters.swift", "static let listMargin: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 20 : 16", "static let listMargin: CGFloat = 0"),
    # The older name for the same thing.
    ("AirTV/Screens/BottomBar.swift", ".coordinateSpace(.named(Self.space))", ".coordinateSpace(name: Self.space)"),
    # For HDR, which the screens of these iPads do not have.
    ("AirTV/Player/PlayerModel.swift", "        videoLayer.preferredDynamicRange = .high\n", "\n"),
    # The first tap on the picture shows the controls at once. Waiting for a second tap came on top of a slower screen, so that people tapped again.
    ("AirTV/Screens/PlayerView.swift", "side == .middle ? 0 : 280", "side == .middle || !isShowingControls ? 0 : 280"),
    # Buttons that are easier to hit: see `Shims/RoomyButton.swift`.
    ("AirTV/Screens/RemoteView.swift", "                    .frame(width: 48, height: 48)\n                    .glassEffect(.regular.interactive(), in: .circle)\n",
     "                    .frame(width: 48, height: 48).buttonStyle(RoomyButton()).foregroundStyle(Color.accentFill)\n                    .glassEffect(.regular.interactive(), in: .circle)\n"),
    ("AirTV/Screens/YouTubeControls.swift", "                    .frame(width: 48, height: 48)\n                    .glassEffect(.regular.interactive(), in: .circle)\n",
     "                    .frame(width: 48, height: 48).buttonStyle(RoomyButton()).foregroundStyle(Color.accentFill)\n                    .glassEffect(.regular.interactive(), in: .circle)\n"),
    # The first tap on the button at the top left closes the player: see `Shims/PlayerExit.swift`.
    ("AirTV/Screens/PlayerView.swift", "            Button(\"Close\", systemImage: \"xmark\") { dismiss() }\n",
     "            ExitButton { PlayerExit.close(dismiss) }\n"),
    ("AirTV/Screens/PlayerView.swift", "        .onDisappear {\n", "        .onDisappear { PlayerExit.closed()\n"),
    ("AirTV/Screens/PlayerView.swift", "        let share = place.x / max(1, width)\n",
     "        if isShowingControls, max(place.x, place.y) < PlayerExit.corner { return PlayerExit.close(dismiss, by: \"beside the button\") }\n"
     "        let share = place.x / max(1, width)\n"),
    ("AirTV/Screens/LivePlayerView.swift", "button(\"Close\", \"xmark\") { dismiss() }", "button(\"Close\", \"xmark\") { PlayerExit.close(dismiss) }"),
    ("AirTV/Screens/LivePlayerView.swift", "        .onDisappear {\n", "        .onDisappear { PlayerExit.closed()\n"),
    # The small window stayed empty. iPadOS 16 has one that AirTV fills itself: see `Shims/OwnSmallWindow.swift`. For that, the video's layer is the one of
    # its view, as in Apple's example. The main app's class stays, under another name, for the other kind of window.
    ("AirTV/Player/PictureInPicture.swift", "final class PictureInPicture: NSObject {", "final class SystemPictureInPicture: NSObject {"),
    ("AirTV/Player/PictureInPicture.swift", "extension PictureInPicture: AVPictureInPictureControllerDelegate", "extension SystemPictureInPicture: AVPictureInPictureControllerDelegate"),
    ("AirTV/Player/PictureInPicture.swift", "extension PictureInPicture: AVPictureInPictureSampleBufferPlaybackDelegate", "extension SystemPictureInPicture: AVPictureInPictureSampleBufferPlaybackDelegate"),
    ("AirTV/Player/PictureInPicture.swift", "    private var controller: AVPictureInPictureController?", "    private(set) var controller: AVPictureInPictureController?"),
    ("AirTV/Player/PictureInPicture.swift", "        CMTimebaseCreateWithSourceClock(", "        clock = layer.controlTimebase; if clock == nil { CMTimebaseCreateWithSourceClock("),
    ("AirTV/Player/PictureInPicture.swift", "            CMTimebaseSetRate(clock, rate: 1)\n        }\n", "            CMTimebaseSetRate(clock, rate: 1)\n        } }\n"),
    ("AirTV/Player/MPVCore.swift", "    var height = 0\n", "    var height = 0; var shape = 0.0\n"),
    ("AirTV/Player/MPVCore.swift", "            snapshot.height = Int(number(\"video-params/h\") ?? 0)\n",
     "            snapshot.height = Int(number(\"video-params/h\") ?? 0); snapshot.shape = number(\"video-params/aspect\") ?? 0\n"),
    ("AirTV/Screens/PlayerView.swift",
     "{ session.openSmallWindow() }\n                        .labelStyle(.iconOnly)\n                        .frame(width: buttonWidth, height: 48)\n                        .contentShape(.rect)\n",
     "{ session.openSmallWindow() }\n                        .labelStyle(.iconOnly)\n                        .frame(width: buttonWidth, height: 48)\n                        .contentShape(.rect)"
     ".contextMenu { Button(\"Try the window with pause and skip\", systemImage: \"pip.enter\") { player.pictureInPicture.startSystem() } }\n"),
    ("AirTV/Player/PlayerModel.swift", "    let videoLayer = AVSampleBufferDisplayLayer()\n",
     "    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }; var videoLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }\n"),
    ("AirTV/Player/PlayerModel.swift", "        videoLayer.frame = bounds\n        layer.addSublayer(videoLayer)\n", "\n\n"),
    ("AirTV/Player/PlayerModel.swift",
     "        CATransaction.begin()\n        CATransaction.setDisableActions(true)\n        videoLayer.frame = bounds\n        CATransaction.commit()\n", "\n\n\n\n"),
    ("AirTV/Player/PictureInPicture.swift", "        player.refresh()\n", "        player.refresh(); SmallWindow.opened(layer)\n"),
    # Xcode 26, which builds this app, is stricter about these two, and slower with a long page.
    ("AirTV/Screens/PlayerGestures.swift", "swipe = (.brightness, screen.brightness)", "swipe = (.brightness, Double(screen.brightness))"),
    ("AirTV/Screens/PlayerView.swift", "        ZStack {\n            Color.black\n", "        let picture = ZStack {\n            Color.black\n"),
    ("AirTV/Screens/PlayerView.swift", "        .statusBarHidden()\n", "        let watched = picture.statusBarHidden()\n"),
    ("AirTV/Screens/PlayerView.swift", "        .task(id: endKey) {", "        watched.task(id: endKey) {"),
    # Smooth scrolling. The menu of a card goes through every episode of a show, so it is made once the page stands still.
    ("AirTV/AirTVApp.swift", "        OtherDevices.shared.start()\n", "        OtherDevices.shared.start(); ScrollWatch.shared.start(); CrashNote.start()\n"),
    ("AirTV/Screens/Cards.swift", "    var showsMatch = true\n    @State private var choice: StremioChoice?\n",
     "    var showsMatch = true\n    @State private var choice: StremioChoice?; @State private var isStill = false\n"),
    ("AirTV/Screens/Cards.swift",
     "                    LibraryCardMenu(card: card, choice: $choice)\n"
     "                    if showsMatch, !card.entries.isEmpty { MatchButton(card: card) }\n"
     "                }\n                .stremioChoice($choice)\n",
     "                    if isStill { LibraryCardMenu(card: card, choice: $choice) }\n"
     "                    if isStill, showsMatch, !card.entries.isEmpty { MatchButton(card: card) }\n"
     "                }\n                .background { if isStill { Color.clear.stremioChoice($choice) } }.whenStill { isStill = true }\n"),
    # The same for the rows of Folders and of search.
    ("AirTV/Screens/LibraryView.swift", "    var continuing = false\n    @State private var showsFileName = false\n",
     "    var continuing = false\n    @State private var isStill = false; @State private var showsFileName = false\n"),
    ("AirTV/Screens/LibraryView.swift", "            .contextMenu {\n                let record = app.positions[video.id]\n",
     "            .contextMenu { if isStill {\n                let record = app.positions[video.id]\n"),
    ("AirTV/Screens/LibraryView.swift",
     "{ showsFileName = true }\n            }\n            .stremioChoice($choice)\n",
     "{ showsFileName = true }\n            } }\n            .background { if isStill { Color.clear.stremioChoice($choice) } }.whenStill { isStill = true }\n"),
    # The tick on a watched poster has a plain border here. Blurring what is behind each one is a lot of drawing for every step of a scroll.
    ("AirTV/Screens/Style.swift",
     "                    tick(.ultraThinMaterial, width: 9).onCard()\n"
     "                    ZStack(alignment: .topTrailing) {\n"
     "                        Color.black.opacity(0.6)\n"
     "                        tick(.black, width: 9).blendMode(.destinationOut)\n"
     "                    }\n                    .compositingGroup()\n",
     "                    Color.black.opacity(0.6)\n"
     "                    tick(Color(.systemBackground).opacity(0.6), width: 9).onCard()\n"),
    ("AirTV/Screens/Pictures.swift", "await UIImage(data: data)?.byPreparingForDisplay()", "await PictureDecoder.decode(data)"),
    # The posters of the Library and Explore are drawn by UIKit: see `Shims/Posters.swift`.
    ("AirTV/Screens/Cards.swift",
     "        LazyVGrid(columns: [GridItem(.adaptive(minimum: width, maximum: width * 1.5), spacing: 20, alignment: .top)], spacing: 24) {\n"
     "            ForEach(cards) { PosterCard(card: $0) }\n"
     "        }\n",
     "        LibraryPosters(cards: cards, width: width)\n\n\n"),
    ("AirTV/Screens/Cards.swift", "    private var detail: String {\n        if card.isCollection {", "    var detail: String {\n        if card.isCollection {"),
    ("AirTV/Screens/ExploreView.swift",
     "                    LazyHStack(alignment: .top, spacing: 18) {\n"
     "                        ForEach(loader.titles, id: \\.id) { ExploreCard(title: $0).frame(width: width) }\n"
     "                    }\n",
     "                    ExplorePosters(titles: loader.titles, shape: .row(width: width))\n\n\n"),
    ("AirTV/Screens/ExploreView.swift",
     "            LazyVGrid(columns: [GridItem(.adaptive(minimum: width, maximum: width), spacing: 20, alignment: .top)], spacing: 24) {\n"
     "                ForEach(loader.titles, id: \\.id) { title in\n"
     "                    ExploreCard(title: title).frame(width: width).onAppear {\n"
     "                        if title.id == loader.titles.last?.id { Task { await loader.more() } }\n"
     "                    }\n"
     "                }\n"
     "            }\n",
     "            ExplorePosters(titles: loader.titles, shape: .grid(minimum: width, maximum: width)) { Task { await loader.more() } }\n\n\n\n\n\n\n"),
    ("AirTV/Screens/Pictures.swift", "    static func load(_ url: URL) async -> UIImage? {\n",
     "    static func data(_ url: URL) async -> Data? { guard let (data, response) = try? await session.data(from: url), "
     "(response as? HTTPURLResponse)?.statusCode == 200 else { return nil }; return data }; static func load(_ url: URL) async -> UIImage? {\n"),
    ("AirTV/Screens/Pictures.swift", "        memory.removeAllObjects()\n", "        memory.removeAllObjects(); PosterPictures.clear()\n"),
    ("AirTV/Services/TitleStore.swift", "catalogue.card(id) ?? TitleID(id)", "CardIndex.card(id, in: catalogue) ?? TitleID(id)"),
    # Looks a record up by the ID itself. Making its text for every file of every card takes far longer than the search.
    ("AirTV/Core/Positions.swift", "    private(set) var linked: Set<Int> = []\n",
     "    private(set) var linked: Set<Int> = []; private var byID: [FileID: PositionRecord] = [:]\n"),
    ("AirTV/Core/Positions.swift", "        for file in records.keys { note(file) }\n",
     "        for (file, record) in records { note(file); if let id = FileID(file) { byID[id] = record } }\n"),
    ("AirTV/Core/Positions.swift", "{ records[id.description] }", "{ byID[id] }"),
    ("AirTV/Core/Positions.swift", "        records[record.file] = record\n",
     "        records[record.file] = record; if let id = FileID(record.file) { byID[id] = record }\n"),
    ("AirTV/Core/Positions.swift", "now - $0.value.changed < Self.keepMissingFor }\n",
     "now - $0.value.changed < Self.keepMissingFor }; byID = byID.filter { records[$0.key.description] != nil }\n"),
    ("AirTV/Services/SetBackgroundIntent.swift",
     "supportedContentTypes: [.image], inputConnectionBehavior: .connectToPreviousIntentResult", 'supportedTypeIdentifiers: ["public.image"]'),
    # iPadOS 16 cannot translate for an app. The Apple TV app goes without it in the same way.
    ("AirTV/Services/Translator.swift", "#if os(iOS)\nimport Translation", "#if false\nimport Translation"),
    ("AirTV/Services/Translator.swift", "        #if os(iOS)\n        let source", "        #if false\n        let source"),
    ("AirTV/Screens/SettingsView.swift", "import Translation\n", "\n"),
]

# Symbols that came after iPadOS 16. `check-symbols.py` finds the ones that are missing here.
SYMBOLS = {
    "10.arrow.trianglehead.counterclockwise": "gobackward.10",
    "10.arrow.trianglehead.clockwise": "goforward.10",
    "checkmark.arrow.trianglehead.counterclockwise": "arrow.triangle.2.circlepath",
    "movieclapper": "film",
    "checkmark.circle.badge.plus": "text.badge.checkmark",
}

# The screens where a plain button is a symbol with a frame around it.
ROOMY = [f"AirTV/Screens/{name}.swift" for name in ["PlayerView", "LivePlayerView", "RemoteView", "YouTubeControls"]]

BODY = re.compile(r"(?:var body: some View|func body\(content: Content\) -> some View|func makeBody\(configuration: Configuration\) -> some View) \{")


def end_of(text, start, opens="{", closes="}"):
    """The place of the bracket that closes the one at `start`, leaving out strings and comments."""
    depth, at = 0, start
    while at < len(text):
        if text.startswith("//", at):
            at = text.index("\n", at)
        elif text.startswith("/*", at):
            at = text.index("*/", at) + 1
        elif text[at] == '"':
            at = end_of_string(text, at)
        elif text[at] == opens:
            depth += 1
        elif text[at] == closes:
            depth -= 1
            if depth == 0:
                return at
        at += 1
    raise ValueError("a bracket is not closed")


def end_of_string(text, start):
    quote = '"""' if text.startswith('"""', start) else '"'
    at = start + len(quote)
    while not text.startswith(quote, at):
        if text.startswith("\\(", at):
            at = end_of(text, at + 1, "(", ")")
        elif text[at] == "\\":
            at += 1
        at += 1
    return at + len(quote) - 1


def track(text):
    """Draws a view again when something it read has changed. iOS 17 and later do this by themselves."""
    places = [(found.end() - 1, end_of(text, found.end() - 1)) for found in BODY.finditer(text)]
    inserts = []
    for start, end in places:
        inserts += [(start + 1, " WithPerceptionTracking {"), (end, "} ")]
    for at, new in sorted(inserts, reverse=True):
        text = text[:at] + new + text[at:]

    # What these are given runs later, outside the view that reads it, so it is watched by itself.
    for name in ["ForEach", "GeometryReader", "TimelineView", "ScrollViewReader"]:
        at = 0
        while found := re.compile(rf"(?<![\w.]){name}(?= ?[({{])").search(text, at):
            at = found.end()
            if name == "ForEach":
                start = text.index("{", end_of(text, text.index("(", at), "(", ")"))
                # A choice of a Picker is only a text with its tag. Nothing may come between the two.
                if ".tag(" in text[start:end_of(text, start)]:
                    continue
            text = text[:found.start()] + "Tracked" + text[found.start():]
            at += len("Tracked")
    return re.sub(r"\.(sheet|popover|fullScreenCover)\((?=isPresented:|item:)|\.(navigationDestination)\((?=for:)",
                  lambda m: f".tracked{(m[1] or m[2])[0].upper()}{(m[1] or m[2])[1:]}(", text)


def swift(name, text):
    for file, old, new in PATCHES:
        if file == name:
            if text.count(old) != 1:
                sys.exit(f"{name}: found {text.count(old)} times instead of once: {old!r}")
            text = text.replace(old, new)
    for old, new in SYMBOLS.items():
        text = text.replace(f'"{old}"', f'"{new}"')
    if name in ROOMY:
        if ".buttonStyle(.plain)" not in text:
            sys.exit(f"{name}: has no plain buttons any more")
        text = text.replace(".buttonStyle(.plain)", ".buttonStyle(RoomyButton())")
    text = re.sub(r"@Observable\b", "@Perceptible", text)
    text = re.sub(r"@ObservationIgnored\b", "@PerceptionIgnored", text)
    text = re.sub(r"@Bindable\b", "@Perception.Bindable", text)
    before = text
    if "import SwiftUI" in text:
        text = track(text)
    if text != before or "@Perceptible" in text or "import SwiftUI" in text:
        # On the first line that imports something, so that errors keep the line numbers of the main app.
        text = re.sub(r"^import ", "import Perception; import ", text, count=1, flags=re.M)
    return text


def project():
    text = (IOS / "project.yml").read_text()
    text = text[:text.index("  # The Apple TV app.")]
    for old, new in [
        ('    iOS: "27.0"\n    tvOS: "26.0"\n', f'    iOS: "{TARGET}"\n'),
        ("packages:\n", "packages:\n  Perception:\n    url: https://github.com/pointfreeco/swift-perception\n    exactVersion: 2.0.11\n"),
        ("      - AirTV\n", "      - AirTV\n      - Shims\n"),
        ("      - package: VideoEngine\n", "      - package: VideoEngine\n      - package: Perception\n"),
    ]:
        if text.count(old) != 1:
            sys.exit(f"project.yml: found {text.count(old)} times instead of once: {old!r}")
        text = text.replace(old, new)
    return text + "schemes:\n  AirTV:\n    build:\n      targets:\n        AirTV: all\n    run:\n      config: Debug\n"


def main():
    # What Xcode built stays, so that a second build is quick.
    for name in ["AirTV", "AppleTV", "Shims", "VideoEngine"]:
        shutil.rmtree(OUT / name, ignore_errors=True)
    shutil.copytree(IOS / "AirTV", OUT / "AirTV")
    shutil.copytree(HERE / "Shims", OUT / "Shims")
    shutil.copytree(IOS / "VideoEngine", OUT / "VideoEngine", ignore=shutil.ignore_patterns(".build", ".swiftpm"))
    (OUT / "AppleTV").mkdir()
    for name in ["HubIdentity", "HubLink", "HubListener"]:
        shutil.copy(IOS / "AppleTV" / f"{name}.swift", OUT / "AppleTV")

    for path in [*(OUT / "AirTV").rglob("*.swift"), *(OUT / "AppleTV").rglob("*.swift")]:
        name = path.relative_to(OUT).as_posix()
        path.write_text(swift(name, path.read_text()))

    package = OUT / "VideoEngine" / "Package.swift"
    text = package.read_text()
    if ".iOS(.v17)" not in text:
        sys.exit("VideoEngine/Package.swift: iOS 17 is not there to be changed")
    package.write_text(text.replace(".iOS(.v17)", ".iOS(.v16)"))
    (OUT / "project.yml").write_text(project())


main()
